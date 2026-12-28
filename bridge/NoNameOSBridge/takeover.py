# NoNameOS bridge: a word before a recording takes the TV (DECISIONS "Recording IPTV channels", owner 26 Dec).
# Enigma2 changes the channel when a recording needs the tuner, and a recording of an IPTV account may need the
# connection of the stream on the screen. About a minute before that the UI gets "recordingSoon" and asks: OK, or
# "Cancel the recording" (timerSkip). Without an answer the recording wins. Nothing is said when nothing changes for
# the viewer, nor in standby. When Enigma2 then does change the channel, "tvSwitched" says so in our UI, in place of
# Enigma2's own box over it.
# SECURITY-CRITICAL (human review): timerSkip leaves out one recording. Only the UI that holds the remote
# (server.STRICT_OWNER), only the timer the viewer saw (timers._find). A repeating timer loses this one time only; any
# other is turned off and stays in the list, so it can be turned on again. One that records already is refused.
from . import api, handover, iptv_record, ownership, timers, tuners
from .log import get_logger

log = get_logger("timers")

LOOK_MS = 10000
FIRST_S, LAST_S = 70, 25   # told between these seconds before the start; Enigma2 changes the channel 20 s before it

_broadcast = None
_timer = None
_swallowed = False


def answered(entry):
	"""The viewer knows about this one."""
	entry._nonameos_asked = entry.begin


def changes(entry):
	"""What this recording takes away from the screen: "channel", "stream" or ""."""
	from enigma import eServiceCenter, eServiceReference, getBestPlayableServiceReference
	live = api.session.nav.getCurrentlyPlayingServiceReference()
	if live is None or not live.valid() or not entry.service_ref:
		return ""
	if iptv_record.account_of(entry) is not None:
		return "stream" if iptv_record.live_in_the_way(entry, by_this_one=True) else ""
	ref, text = entry.service_ref.ref, live.toString()
	if not tuners.is_dvb(text) or not tuners.is_dvb(ref.toString()) or text == ref.toString():
		return ""   # Enigma2 leaves a recording or an internet channel on the screen alone
	if entry.always_zap:
		return "channel"
	nothing = eServiceReference()
	if ref.flags & eServiceReference.isGroup:
		free = getBestPlayableServiceReference(ref, nothing)
	else:
		info = eServiceCenter.getInstance().info(ref)
		free = not info or info.isPlayable(ref, nothing)
	return "" if free else "channel"


def look():
	try:
		engine = timers._engine()
		if engine is None or not _ours() or handover.in_standby():   # one of Enigma2's own screens: told when it closes in time
			return
		now = timers._now()
		for entry in list(engine.timer_list):
			left = entry.begin - now
			if (entry.justplay or entry.disabled or entry.state != timers.WAITING or not LAST_S <= left <= FIRST_S
					or getattr(entry, "_nonameos_asked", None) == entry.begin):
				continue
			what = changes(entry)
			if what:
				answered(entry)
				log.info("a recording takes the screen soon (%s): the viewer is told", what)
				_broadcast({"type": "event", "event": "recordingSoon", "timer": timers.view(entry), "seconds": int(left), "changes": what})
	except Exception:
		iptv_record._failed("the coming recordings could not be checked")


def skip(engine, msg):
	entry = timers._find(engine, msg.get("timer"))
	if entry.state == timers.RUNNING:
		raise timers.Refused("running")
	if timers._state(entry) in ("off", "done"):
		return entry
	if entry.state == timers.PREPARED:
		iptv_record.release(entry)
	if entry.repeated:
		entry.processRepeated(findRunningEvent=False, findNextEvent=True)
		engine.timeChanged(entry)
	else:
		timers._turn_off(engine, [entry])
	engine.saveTimer()
	return entry


# ---- Enigma2 changes the channel ----
def install():
	"""With iptv_record.install(). Enigma2 says "the TV was switched" in a box of its own, over our UI: while our UI
	is on the screen, it tells it instead."""
	try:
		import RecordTimer
		if getattr(RecordTimer, "_nonameos_takeover", False):
			return
		RecordTimer._nonameos_takeover = True
		add, failure = RecordTimer.AddNotification, RecordTimer.RecordTimerEntry.failureCB

		def add_notification(screen, *args, **more):
			global _swallowed
			try:
				if args and args[0] == _("In order to record a timer, the TV was switched to the recording service!\n") and _ours():
					_swallowed = True
					return None
			except Exception:
				iptv_record._failed("Enigma2's notice could not be read")
			return add(screen, *args, **more)

		def failure_callback(self, *args, **more):
			global _swallowed
			if _swallowed:
				_swallowed = False
				try:
					seen = timers.view(self)
					_broadcast({"type": "event", "event": "tvSwitched", "name": seen["name"], "channel": seen["channel"]})
				except Exception:
					iptv_record._failed("the notice of a changed channel could not be sent")
			return failure(self, *args, **more)
		RecordTimer.AddNotification = add_notification
		RecordTimer.RecordTimerEntry.failureCB = failure_callback
	except Exception:
		iptv_record._failed("Enigma2's own notice stays")


def _ours():
	return _broadcast is not None and ownership.active() and not handover.active()


def start(broadcast):
	global _broadcast, _timer
	from enigma import eTimer
	_broadcast = broadcast
	_timer = eTimer()
	_timer.callback.append(look)
	_timer.start(LOOK_MS, False)


api.HANDLERS["timerSkip"] = timers._asked("skip", skip)
