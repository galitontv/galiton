# SECURITY-CRITICAL (human review): exclusive remote ownership for the local UI.
# The lease belongs to the authenticated WebSocket, never a caller-supplied id.
import time

from enigma import eRCInput, eTimer

from . import api
from .log import get_logger

log = get_logger("ownership")
STARTUP_MS = 10000
# Our UI went away and its start-up script still runs, so it comes back in a few seconds (Restart interface, a
# crash): the remote stays held HOLD_S seconds at most, looked at every HOLD_STEP_MS. Otherwise a key pressed
# meanwhile opened Enigma2's menu, and the new UI was refused the remote again and again (owner, 26 Dec).
HOLD_S = 20
HOLD_STEP_MS = 1000
_owner = None
_ready = False
_timer = None
_hooks = []
_locked = False
_hold = {"timer": None, "until": None}   # until: time.monotonic() of the latest end, None = not held


# The start-up cover is optional and must never break remote ownership, so every call is guarded.
def _bootcover_before_acquire():
	try:
		from . import bootcover
		bootcover.before_acquire()
	except Exception:
		log.exception("start-up cover before_acquire failed")


def _bootcover_note(stage):
	try:
		from . import bootcover
		bootcover.note(stage)
	except Exception:
		pass


def _bootcover_close():
	try:
		from . import bootcover
		bootcover.close("ui ready")
	except Exception:
		pass


def _handover_ui_ready():
	try:
		from . import handover
		handover.ui_ready()
	except Exception:
		log.exception("looking for an open Enigma2 screen failed")


def active():
	return _owner is not None


def allowed(client):
	"""Keys and handover: the owner, or anyone while there is no owner (PC handover, approved)."""
	return _owner is None or client is _owner


def owns(client):
	"""Password and software update: only an actual owner, and only that connection. With no owner
	(UI stopped) nobody may, so another signed-in client can never use these (Codex review, 21 Nov)."""
	return _owner is not None and client is _owner


def status():
	return {"owned": active(), "ready": _ready}


def _suppress(screen):
	# Hide only known InfoBar windows, never a handover dialog or standby screen.
	def hide():
		if active():
			screen.hide()
	# While the UI owns the screen, Enigma2's bar is not even shown: a show then hide after each zap made
	# Enigma2 redraw that area, and on the Trio (shared layer) our menus were gone for seconds (owner, 7 and
	# 19 Dec). The onShow hook stays as a safety net. release() removes this override.
	original = screen.show
	def show(*args, **kwargs):
		if active():
			return None
		return original(*args, **kwargs)
	show.nonameos_original = original
	screen.show = show
	_hooks.append((screen, hide))
	screen.onShow.append(hide)
	screen.hide()


def _unsuppress(screen, hook):
	if hook in screen.onShow:
		screen.onShow.remove(hook)
	if hasattr(getattr(screen, "show", None), "nonameos_original"):
		try:
			del screen.show   # the instance override: the class's own show() is back
		except AttributeError:
			screen.show = screen.show.nonameos_original


# Interface sharpness WQHD on the Trio: Enigma2 needs its 1920x1080 screen layer back. Optional, guarded.
def _screen_layer_back():
	try:
		from . import screenlayer
		screenlayer.back_to_full_hd()
	except Exception:
		log.exception("screen layer check failed")


def _may_hold():
	"""Hold the remote for the next UI only while Enigma2 shows its plain channel screen (nothing that needs an
	answer, no plugin, no standby) and our start-up script runs. Any doubt: the remote goes back to Enigma2."""
	try:
		from Screens import Standby
		from Screens.InfoBar import InfoBar
		from . import handover, startfail
		bar = InfoBar.instance
		return (bar is not None and api.session.current_dialog is bar and Standby.inStandby is None
			and not handover.active() and bool(startfail.helper_running()))
	except Exception:
		log.exception("could not tell whether the UI comes back")
		return False


def _start_hold():
	"""False when the timer that ends the hold could not start: then nothing may stay locked."""
	try:
		_hold["timer"] = eTimer()
		_hold["timer"].callback.append(_hold_step)
		_hold["timer"].start(HOLD_STEP_MS, False)
		_hold["until"] = time.monotonic() + HOLD_S
		return True
	except Exception:
		log.exception("could not hold the remote for the next UI")
		return False


def _end_hold():
	if _hold["until"] is None:
		return
	_hold["until"] = None
	eRCInput.getInstance().unlock()   # first: nothing after it may keep the remote locked
	try:
		_hold["timer"].stop()
	except Exception:
		log.exception("could not stop the hold timer")


def _hold_step():
	if _hold["until"] is None:
		return
	# the clock, not the number of looks: Enigma2 can be too busy to look every second
	if time.monotonic() >= _hold["until"] or not _may_hold():
		_end_hold()
		log.info("no UI took the remote; Enigma2 remote restored")


def release(client=None):
	global _owner, _ready, _locked
	if client is None:
		_end_hold()
	if client is not None and _owner is not None and client is not _owner:
		return {"error": "not UI owner"}
	had_owner = _owner is not None
	if _timer:
		_timer.stop()
	_owner = None
	_ready = False
	for screen, hook in _hooks:
		_unsuppress(screen, hook)
	_hooks[:] = []
	if _locked:
		_locked = False
		if client is not None and _may_hold() and _start_hold():
			log.info("UI ownership released; the UI comes back, remote held for it")
		else:
			eRCInput.getInstance().unlock()
			log.info("UI ownership released; Enigma2 remote restored")
	if had_owner:
		_screen_layer_back()
		api.free_tuner("ui")   # a dish test or signal finder never outlives the UI that shows it: live TV comes back
	# Do not re-show stale infobars: their normal key/service behavior is restored.
	return {"ok": True}


def _normal_standby(bar):
	"""The box is in a normal standby: Enigma2's running standby screen on top, its channel screen directly
	under it. The UI may then take the remote as when the box is awake (audit F08, approved 7 Dec): it is the
	state of every standby while the UI runs. Taking it does not wake the box; the UI's Power key does.
	Anything else on top or in between (a menu, a message, a recording question) stays refused."""
	try:
		from Screens import Standby
		standby = Standby.inStandby
		stack = api.session.dialog_stack
		return (standby is not None and api.session.current_dialog is standby
			and bool(stack) and stack[-1][0] is bar)
	except Exception:
		log.exception("could not read the standby state")
		return False


def _screen_names():
	"""Class names of Enigma2's screen on top and the stack under it (top last), for the log only."""
	try:
		stack = [type(s).__name__ for s, _ in (api.session.dialog_stack or [])]
		return type(api.session.current_dialog).__name__, stack
	except Exception:
		return "unknown", []


def _refused(bar):
	"""A start refused because Enigma2 is not showing its channel screen (Keep -> restart bug, 11 Dec).
	Log which screen is in the way, and give Enigma2 back its Full HD screen layer: after a sharper-size
	restart our UI's last picture stays on the bigger layer and hides that screen, so the remote seems dead."""
	from . import handover
	top, stack = _screen_names()
	log.warning("UI start refused: Enigma2 shows %s (stack %s, channel screen %s, handover %s)",
		top, " > ".join(stack) or "empty", "missing" if bar is None else "present", handover.active())
	_screen_layer_back()


def _expired():
	client = _owner
	if client is not None:
		log.warning("UI startup did not complete in 10 seconds")
		# Close the owning socket: the UI releases its fd on connection loss.
		client.close(1008, "UI startup timeout")
		release(client)


def handle(client, msg):
	global _owner, _ready, _timer, _locked
	kind = msg.get("type")
	if kind == "uiStatus":
		return status()
	if client.peer not in ("127.0.0.1", "::1"):
		return {"error": "UI ownership requires a local connection"}
	if kind == "uiRelease":
		return release(client)
	if kind == "uiReady":
		if client is not _owner:
			return {"error": "not UI owner"}
		first = not _ready
		_ready = True
		_timer.stop()
		_bootcover_close()
		log.info("UI ownership ready; remote grab confirmed by UI")
		if first:
			_handover_ui_ready()
		return {"ok": True, **status()}
	if _owner is not None:
		return {"error": "UI already owns the remote"}
	# The start-up cover (if up) holds the remote: let it go so the UI can take it, and move its bar.
	_bootcover_before_acquire()
	from Screens.InfoBar import InfoBar
	from . import handover
	bar = InfoBar.instance
	in_standby = bar is not None and _normal_standby(bar)
	# An Enigma2 screen is open over its channel screen (a menu opened while no UI ran): the UI takes the remote
	# and steps aside for it at once (handover "outside"), instead of being refused with a dead picture.
	over = bar is not None and not in_standby and handover.outside_screen() is not None
	if bar is None or handover.active() or not (in_standby or over or api.session.current_dialog is bar):
		_refused(bar)
		return {"error": "Close the Enigma2 menu and wake the box before starting the UI"}
	_end_hold()   # held for this UI
	# Respect an input lock held by another Enigma2 feature.
	if eRCInput.getInstance().islocked():
		return {"error": "Enigma2 remote is locked by another feature"}
	try:
		_owner = client
		_locked = True
		eRCInput.getInstance().lock()
		for screen in (bar, getattr(bar, "secondInfoBarScreen", None),
		               getattr(bar, "secondInfoBarScreenSimple", None), getattr(bar, "InfoBarAdds", None)):
			if screen is not None and not any(s is screen for s, _ in _hooks):
				_suppress(screen)
		_timer = eTimer()
		_timer.callback.append(_expired)
		_timer.start(STARTUP_MS, True)
		_bootcover_note("loading")
		log.info("UI ownership acquired%s; Enigma2 remote released",
			" in standby" if in_standby else " over an open Enigma2 screen" if over else "")
		return {"ok": True, **status()}
	except Exception:
		log.exception("UI acquisition failed")
		release(client)
		return {"error": "UI acquisition failed"}
