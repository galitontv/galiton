# NoNameOS bridge: the remote's Power button. Where our UI holds the remote (Zero 4K), Enigma2 never
# sees Power, so the UI asks here to go to standby or wake up. Clients get "standbyStarted" and
# "standbyEnded", also when Enigma2 goes to standby by itself (sleep timer, end of a recording).
# SECURITY-CRITICAL (human review): puts the box in standby / wakes it for a signed-in client.
# Also (bridge 0.31.0, Settings -> System, owner 25 Nov "five simple settings"): the sleep timer and
# restarting Enigma2 or the whole box. SECURITY-CRITICAL too: a restart ends live TV and recordings,
# so it is refused while a recording runs or starts within SOON_S, and only the remote's owner may ask
# (server.py STRICT_OWNER). Also refused ("installing") while an update or a store item is being installed
# or removed: a package could stay half installed (owner's review 6 Dec, updates.reserve_restart).
import time

from Components.config import config
import Screens.Standby

from . import api, updates
from .log import get_logger

log = get_logger("power")

_broadcast = None

# ---- Sleep timer: the bridge counts down itself (Enigma2's own sleep timer can ask a question on
# screen, which our UI would cover), sends "sleepTimerSoon" a minute before, then puts the box in
# standby like the Power button. It goes off when the box goes to standby another way. ----
SLEEP_CHOICES = (0, 30, 60, 90, 120)   # minutes; 0 = off
WARN_S = 60
TICK_MS = 5000
_sleep = {"ends": 0.0, "minutes": 0, "warned": False}   # ends: a time.monotonic() deadline
_sleep_timer = None
_clock = time.monotonic   # the tests replace both clocks
_wall = time.time

# ---- Restart: Enigma2's own codes for quitMainloop ----
RESTARTS = {"enigma2": 3, "box": 2}
SOON_S = 360   # Enigma2's own restart question also counts a recording due within 6 minutes
_restart_timer = None


def _in_standby():
	return Screens.Standby.inStandby is not None


def _ended(*args):
	log.info("standby ended")
	if _broadcast:
		_broadcast({"type": "event", "event": "standbyEnded"})


def _started(*args):
	# standbyCounter goes up when the Standby screen starts, whoever opened it
	if not _in_standby():
		return
	log.info("standby started")
	Screens.Standby.inStandby.onClose.append(_ended)
	_sleep_clear("standby")
	if _broadcast:
		_broadcast({"type": "event", "event": "standbyStarted"})


def _viewer_is_there():
	# A box woken by a timer waits for one key press; without it Enigma2 goes back to standby when the
	# recording starts, and may switch off after it. Our UI holds the remote, so that key never came.
	try:
		from RecordTimer import RecordTimerEntry
		RecordTimerEntry.keypress()
	except Exception as error:
		log.warning("Enigma2 not told that someone woke the box: %s", error)


def power(msg):
	# {"standby": true|false} switches; without it, only tells the state
	want = msg.get("standby")
	if want not in (None, True, False):
		return {"error": "standby must be true or false"}
	if want is True and not _in_standby():
		log.info("standby requested")
		api.session.open(Screens.Standby.Standby)
	elif want is False and _in_standby():
		log.info("wake up requested")
		_viewer_is_there()
		Screens.Standby.inStandby.Power()
	# the Standby screen starts on the next main loop turn, so report what was asked
	return {"standby": want if want is not None else _in_standby()}


def _sleep_state():
	if not _sleep["minutes"]:
		return {"minutes": 0, "endsAt": 0, "left": 0}
	left = max(0, int(round(_sleep["ends"] - _clock())))
	return {"minutes": _sleep["minutes"], "endsAt": int(_wall() + left), "left": left}


def _sleep_send(event="sleepTimer"):
	if _broadcast:
		_broadcast({"type": "event", "event": event, "sleepTimer": _sleep_state()})


def _sleep_clear(reason):
	was = _sleep["minutes"]
	_sleep.update(ends=0.0, minutes=0, warned=False)
	if _sleep_timer is not None:
		_sleep_timer.stop()
	if was:
		log.info("sleep timer off (%s)", reason)
		_sleep_send()


def sleep_tick():
	if not _sleep["minutes"]:
		return
	left = _sleep["ends"] - _clock()
	if left <= 0:
		log.info("sleep timer: time is up, standby")
		_sleep_clear("time is up")
		if not _in_standby():
			api.session.open(Screens.Standby.Standby)
	elif left <= WARN_S and not _sleep["warned"]:
		_sleep["warned"] = True
		_sleep_send("sleepTimerSoon")


def sleep_timer(msg):
	# {"minutes": 0|30|60|90|120} sets or clears it; without "minutes", only tells the state
	if "minutes" not in msg:
		return {"sleepTimer": _sleep_state()}
	minutes = msg.get("minutes")
	if isinstance(minutes, bool) or not isinstance(minutes, int) or minutes not in SLEEP_CHOICES:
		return {"error": "minutes must be one of 0, 30, 60, 90, 120"}
	if minutes == 0:
		_sleep_clear("asked")
	elif _in_standby():
		return {"error": "in standby"}
	else:
		_sleep.update(ends=_clock() + minutes * 60, minutes=minutes, warned=False)
		_sleep_timer.start(TICK_MS, False)
		log.info("sleep timer: standby in %d min", minutes)
		_sleep_send()
	return {"sleepTimer": _sleep_state()}


def _recording_reason():
	nav = getattr(api.session, "nav", None)
	if nav is None:
		return ""
	if nav.getRecordings():
		return "recording"
	timer = getattr(nav, "RecordTimer", None)
	next_time = timer.getNextRecordingTime() if timer is not None else -1
	if next_time and next_time > 0 and next_time - _wall() < SOON_S:
		return "recording soon"
	return ""


def power_restart(msg):
	# {"restart": "enigma2"} restarts the TV software, {"restart": "box"} reboots the receiver
	what = msg.get("restart")
	if what not in RESTARTS:
		return {"error": "restart must be enigma2 or box"}
	why = _recording_reason()
	if why:
		log.info("restart of %s refused: %s", what, why)
		return {"error": why}
	global _restart_timer
	from enigma import eTimer
	why, before = updates.reserve_restart()   # from here no update or store job can start
	if why:
		log.info("restart of %s refused: %s", what, why)
		return {"error": why}
	log.info("restart of %s in 1.5 s", what)
	_restart_timer = eTimer()
	_restart_timer.callback.append(lambda: _restart_now(what, before))
	_restart_timer.start(1500, True)   # the reply reaches the UI first
	return {"restarting": what}


def _restart_now(what, before=""):
	why = _recording_reason()   # checked again: a recording may have started in between
	if why:
		log.warning("restart of %s cancelled: %s", what, why)
		updates.release_restart(before)
		return
	from enigma import quitMainloop
	quitMainloop(RESTARTS[what])


def start(broadcast):
	global _broadcast, _sleep_timer
	_broadcast = broadcast
	config.misc.standbyCounter.addNotifier(_started, initial_call=False)
	from enigma import eTimer
	_sleep_timer = eTimer()
	_sleep_timer.callback.append(sleep_tick)


api.HANDLERS.update({"power": power, "sleepTimer": sleep_timer, "powerRestart": power_restart})
