# NoNameOS bridge: step 3b. Handover: Enigma2 opens one of its own screens for a feature our UI
# has not rebuilt yet; when that screen closes (Exit), clients get "handoverEnded" and the UI comes back.
# Only screens from the list below can be opened, and only the remote keys below can be pressed.
# SECURITY-CRITICAL (human review): "key" presses remote keys on the box for a signed-in client.
from enigma import eActionMap, eTimer

from . import api
from .log import get_logger

log = get_logger("handover")

# Remote key names (the UI's actions) -> Linux key codes, as Enigma2's own remote sends them
KEYS = {
	"up": 103, "down": 108, "left": 105, "right": 106, "ok": 352, "back": 174, "menu": 139,
	"info": 358, "guide": 365, "text": 388, "red": 398, "green": 399, "yellow": 400, "blue": 401,
	"channelUp": 402, "channelDown": 403, "volumeUp": 115, "volumeDown": 114, "mute": 113,
	"digit1": 2, "digit2": 3, "digit3": 4, "digit4": 5, "digit5": 6,
	"play": 207, "playPause": 164, "pause": 119, "stop": 128, "rewind": 168, "forward": 208,
	"digit6": 7, "digit7": 8, "digit8": 9, "digit9": 10, "digit0": 11,
}
REMOTE = "dreambox remote control (native)"
POLL_MS = 500
# The look after each key: a plugin closed with Exit gives our UI back at once, not at the next 2 s look
KEY_CHECK_MS = 300

# Enigma2 screens a client may open
# SECURITY-CRITICAL (human review): "menu" is Enigma2's whole main menu (every box setting, also
# factory reset and the plugin browser), as the remote's Menu key opens it; added for Settings ->
# System -> "Enigma2 menu (advanced)" (owner, 25 Nov; approved for the test box, review before beta).
SCREENS = ("teletext", "cimenu", "plugins", "tuners", "satfinder", "scan", "manualscan", "channels",
	"menu", "network", "recordings", "timers", "mediaplayer", "epgsources", "multiboot")

# Screens opened through Enigma2's own infobar, exactly as the remote's keys open them (Menu, PVR).
# Like teletext and the channel list they have ended when Enigma2 is back at the screen it started
# from: a recording picked in the movie list plays in Enigma2's movie player first, and the menu
# opens further screens, and all of that counts as the same handover.
INFOBAR_SCREENS = {"menu": "mainMenu", "recordings": "showMovies"}
# Screens that end by being back at the starting screen (checked every POLL_MS * 4)
WATCHED = ("teletext", "channels") + tuple(INFOBAR_SCREENS)

# Rescue (holding Exit on the remote for 3 s, the UI asks with handoverEnd {"force": true}): the screens
# above the one the handover started from are closed one by one (Enigma2 closes a screen on its next
# loop turn, so one per step), at most RESCUE_TRIES, and the UI gets the screen back either way.
RESCUE_TRIES = 10
RESCUE_STEP_MS = 300

# Enigma2 screens opened from outside our UI (DECISIONS "Enigma2 screens opened from outside our UI",
# step 1, bridge 0.38.0): OpenWebif's web remote or a phone app pressing Menu, a web message, a plugin's
# popup, a timer question. Twice a second the bridge looks at the screen on top; when it is not Enigma2's
# channel screen (the infobar under our UI) and none of our handovers is open, it starts the handover
# "outside": our UI steps aside, the remote controls that screen, and it ends when Enigma2 is back at its
# channel screen (like the menu handover). Hold-Exit rescue as for every handover.
# SECURITY-CRITICAL (human review): only watches; opens nothing and presses no key by itself.
OUTSIDE = "outside"
OUTSIDE_POLL_MS = 500
# Enigma2's own standby and restart screens: our UI already follows those (power.py), never a handover
OUTSIDE_IGNORED = ("Standby", "TryQuitMainloop")

_broadcast = None
_open = None      # {"screen": name, "dialog": Screen or None, "base": dialog under it}
_timer = None
_rescue_timer = None
_key_timer = None
_rescue = {"left": 0}
_outside_timer = None
# After a rescue that could not close every screen: no new "outside" handover until Enigma2 is back at its
# channel screen (otherwise our UI would step aside again at once and could not offer "Restart Enigma2")
_outside = {"quiet": False}


def active():
	return _open is not None


def _teletext():
	from Plugins.Plugin import PluginDescriptor
	from Components.PluginComponent import plugins
	found = plugins.getPlugins(PluginDescriptor.WHERE_TELETEXT)
	if not found:
		return "no teletext on this box"
	found[0](session=api.session, service=api.session.nav.getCurrentService())
	return None


def _channels():
	# Setup wizard step 6 (Channel lists): Enigma2's own channel list, the one its OK key opens
	# (Menu there has the bouquet editor). It is a dialog Enigma2 keeps, not a new screen, so like
	# teletext it has ended when Enigma2 is back at the screen it started from.
	from Screens.InfoBar import InfoBar
	infobar = InfoBar.instance
	servicelist = getattr(infobar, "servicelist", None)
	if servicelist is None:
		return "no channel list"
	if api.session.current_dialog is servicelist:
		return "busy"
	api.session.execDialog(servicelist)
	return None


def _infobar_screen(name):
	# Settings -> System -> Enigma2 menu, Settings -> Recordings & media -> Recordings
	from Screens.InfoBar import InfoBar
	infobar = InfoBar.instance
	if infobar is None:
		return "no infobar"
	getattr(infobar, INFOBAR_SCREENS[name])()
	return None


def _screen(name):
	if name == "cimenu":
		from Screens.Ci import CiSelection
		return CiSelection
	if name == "plugins":
		from Screens.PluginBrowser import PluginBrowser
		return PluginBrowser
	if name == "tuners":
		# Setup wizard step 3 (Dish): Enigma2's own tuner setup, until we build ours
		from Screens.Satconfig import NimSelection
		return NimSelection
	if name == "satfinder":
		# Setup wizard step 4 (Signal): Enigma2's signal finder. It tunes by itself (live TV stops
		# while it is open and comes back when it closes); only opened when the viewer asks.
		from Plugins.SystemPlugins.Satfinder.plugin import Satfinder
		return Satfinder
	if name == "scan":
		# Setup wizard step 5 (Scan): Enigma2's automatic scan. Its scan stops live TV while it
		# runs and plays the channel again afterwards; we keep Enigma2's own scan options.
		from Screens.ScanSetup import ScanSimple
		return ScanSimple
	if name == "manualscan":
		from Screens.ScanSetup import ScanSetup
		return ScanSetup
	if name == "network":
		# Settings -> Network: Enigma2's network adapters (wired and Wi-Fi setup). The bridge listens
		# on 127.0.0.1, so a network restart there does not cut the UI off.
		from Screens.NetworkSetup import NetworkAdapterSelection
		return NetworkAdapterSelection
	if name == "timers":
		# Settings -> Recordings & media -> Timers: Enigma2's timer list (the viewer may change timers
		# there; our UI never does)
		from Screens.TimerEdit import TimerEditList
		return TimerEditList
	if name == "epgsources":
		# Settings -> Channels & tuner -> Programme guide -> Guide sources: EPG Import's own list of
		# sources (the user chooses them; Green saves them in EPG Import's own file). Bridge 0.43.0.
		from Plugins.Extensions.EPGImport.plugin import EPGImportSources
		return EPGImportSources
	if name == "mediaplayer":
		# Settings -> Recordings & media -> Media player: Enigma2's media player plugin. It stops the
		# channel while a file plays and plays the channel again when it closes.
		from Plugins.Extensions.MediaPlayer.plugin import MediaPlayer
		return MediaPlayer
	if name == "multiboot":
		# Settings -> System -> Power -> Start another image: OpenPLi's own list of the images on a box
		# with multiboot. Enigma2 writes the start file and restarts the box; the bridge only opens it.
		from Screens.FlashImage import MultibootSelection
		return MultibootSelection
	return None


def _ended(*args, stuck=False):
	global _open
	if _open is None:
		return
	log.info("handover ended: %s%s", _open["screen"], " (Enigma2 screens still open)" if stuck else "")
	if stuck:
		_outside["quiet"] = True
	_restore(_open)
	_open = None
	_timer.stop()
	if _key_timer is not None:
		_key_timer.stop()
	_rescue["left"] = 0
	if _rescue_timer is not None:
		_rescue_timer.stop()
	if _broadcast:
		event = {"type": "event", "event": "handoverEnded"}
		if stuck:
			event["stuck"] = True
		_broadcast(event)


def check():
	"""A screen opened through open_watched has just closed: no need to wait for the next look."""
	_check()


def _check():
	# Teletext is not a normal screen: it has ended when Enigma2 is back at the screen it started from
	if _open and _open["dialog"] is None and api.session.current_dialog is _open["base"]:
		_ended()


def _restore(entry):
	# Satfinder: the internet channel we paused before opening it plays again
	ref = entry.get("restore")
	if ref is not None:
		log.info("playing the paused channel again")
		api.session.nav.playService(ref)
	# A plugin (My apps) that played a file and stopped: the channel from before plays again. Only when
	# nothing plays: a plugin that switched channel on purpose keeps it.
	replay = entry.get("replay")
	if replay is not None:
		try:
			now = api.session.nav.getCurrentlyPlayingServiceReference()
			if now is None or not now.valid():
				log.info("nothing plays after the plugin: playing the channel from before again")
				api.session.nav.playService(replay)
		except Exception:
			log.exception("could not play the channel from before again")


def _tuner_ready():
	# Satfinder only offers tuners that can tune somewhere; a satellite tuner without any satellite
	# chosen (the Zero 4K's "automatic" default) is left out, and with none left Satfinder failed
	# while opening (int('') in its createConfig). Same rule, checked before opening it. The manual
	# scan builds the same satellite lists, so it is checked the same way.
	from Components.NimManager import nimmanager
	for nim in nimmanager.nim_slots:
		mode = getattr(nim, "config_mode", "")
		if mode in ("loopthrough", "satposdepends", "nothing"):
			continue
		if nim.isCompatible("DVB-S"):
			if mode in ("simple", "advanced") and not nimmanager.getSatListForNim(nim.slot):
				continue
			return True
		if any(nim.isCompatible(kind) for kind in ("DVB-T", "DVB-C", "ATSC")):
			return True
	return False


def _internet_playing():
	ref = api.session.nav.getCurrentlyPlayingServiceReference()
	if ref and ref.valid() and ref.toString().split(":")[0] in ("4097", "5001", "5002", "5003"):
		return ref
	return None


def handover(msg):
	global _open
	name = msg.get("screen")
	if name not in SCREENS:
		return {"error": "unknown screen"}
	if _open is not None:
		return {"error": "busy"}
	api.free_tuner("screen")   # that screen may want the tuner of our dish test or signal finder
	if name in ("satfinder", "manualscan"):
		try:
			ready = _tuner_ready()
		except Exception:
			log.exception("%s check failed", name)
			ready = True   # let it try; a failure to open is handled below
		if not ready:
			log.info("%s not opened: no tuner with a satellite set up", name)
			return {"error": "no tuner set up"}
	if name == "multiboot":
		# It restarts the box: not in the middle of an install (the rule of the restart rows, power.py)
		from . import updates
		if updates.installing():
			log.info("multiboot not opened: installing")
			return {"error": "installing"}
	base = api.session.current_dialog
	if name in WATCHED:
		try:
			error = _teletext() if name == "teletext" else _channels() if name == "channels" else _infobar_screen(name)
		except Exception:
			log.exception("handover to %s failed to open", name)
			error = "could not open"
		if error:
			return {"error": error}
		_open = {"screen": name, "dialog": None, "base": base}
		# give the screen time to show before checking whether it closed again
		_timer.start(POLL_MS * 4, False)
	else:
		_open = {"screen": name, "dialog": None, "base": base, "restore": None}
		if name in ("satfinder", "manualscan"):
			# Satfinder reads satellite details from the channel playing and failed on an internet
			# channel (ValueError in its createConfig): pause that channel while it is open. The
			# manual scan reads the same details, so it gets the same care.
			_open["restore"] = _internet_playing()
			if _open["restore"] is not None:
				api.session.nav.stopService()
		try:
			_open["dialog"] = api.session.openWithCallback(_ended, _screen(name))
		except Exception:
			# Never stay "busy" after a screen failed to open (that blocked every later handover)
			log.exception("handover to %s failed to open", name)
			failed, _open = _open, None
			_bring_back(base)
			_restore(failed)
			return {"error": "could not open"}
	log.info("handover to %s", name)
	return {"ok": True}


def _bring_back(base):
	"""A screen failed while opening: Session.open had already put the one below aside (dialog stack)."""
	session = api.session
	if session.current_dialog is base and not session.in_exec and session.dialog_stack and session.dialog_stack[-1][0] is base:
		session.popCurrent()


def open_watched(name, opener, replay=True):
	"""Another module's way into Enigma2 (apps.py: a plugin) under the handover's rules: one at a time,
	ended when Enigma2 is back at the screen it started from (the plugin may open further screens), the
	channel from before played again if nothing plays then (replay). opener() returns an error text or None."""
	global _open
	if _open is not None:
		return {"error": "busy"}
	session = api.session
	base = session.current_dialog
	try:
		playing = session.nav.getCurrentlyPlayingServiceReference()
	except Exception:
		playing = None
	_open = {"screen": name, "dialog": None, "base": base, "replay": playing if replay else None}
	try:
		error = opener()
	except Exception:
		log.exception("handover to %s failed to open", name)
		error = "could not open"
		_bring_back(base)
	if error and session.current_dialog is base:
		# nothing is open: never stay "busy"
		_open = None
		return {"error": error}
	if error:
		# it failed after opening a screen: that screen is up, so it stays a handover (Exit closes it)
		log.warning("handover to %s: an error after its screen opened; kept as a handover", name)
	_timer.start(POLL_MS * 4, False)
	log.info("handover to %s", name)
	return {"ok": True}


def _ui_ready():
	from . import ownership
	status = ownership.status()
	return status.get("owned") and status.get("ready")


def in_standby():
	try:
		from Screens import Standby
		return Standby.inStandby is not None
	except Exception:
		return False


def outside_screen():
	"""The Enigma2 screen our UI can step aside for, or None: on top, showing, above Enigma2's channel screen,
	not in standby and not one of Enigma2's own standby and restart screens."""
	from Screens.InfoBar import InfoBar
	bar = InfoBar.instance
	session = api.session
	dialog = session.current_dialog
	if bar is None or dialog is None or dialog is bar or in_standby():
		return None
	if type(dialog).__name__ in OUTSIDE_IGNORED or not getattr(dialog, "shown", True):
		return None
	if not any(entry[0] is bar for entry in getattr(session, "dialog_stack", None) or []):
		return None
	return dialog


def _outside_check():
	"""Starts the "outside" handover when an Enigma2 screen we did not open is on top (see OUTSIDE)."""
	global _open
	if _open is not None or not _ui_ready():
		return
	from Screens.InfoBar import InfoBar
	bar = InfoBar.instance
	if bar is None or api.session.current_dialog in (None, bar):
		_outside["quiet"] = False   # Enigma2 is back at its channel screen: watch again
		return
	dialog = None if _outside["quiet"] else outside_screen()
	if dialog is None:
		return
	name = type(dialog).__name__
	api.free_tuner("screen")   # that screen may want the tuner of our dish test or signal finder
	_open = {"screen": OUTSIDE, "dialog": None, "base": bar}
	_timer.start(POLL_MS * 4, False)
	# The class name only in our log on the box; clients get "outside" and nothing about the screen
	log.info("Enigma2 screen opened from outside our UI (%s): handover %s", name, OUTSIDE)
	if _broadcast:
		_broadcast({"type": "event", "event": "handoverStarted", "screen": OUTSIDE})


def redraw(msg):
	"""Our UI stepped aside for an "outside" screen (Trio 4K: it cleared the picture memory they share, which
	wiped the screen Enigma2 had already drawn): Enigma2 draws the screen on top again.
	SECURITY-CRITICAL (human review): only during the "outside" handover, only the screen on top, only hidden
	and shown again (nothing opened, closed or pressed)."""
	if _open is None or _open["screen"] != OUTSIDE:
		return {"error": "no outside handover"}
	dialog = api.session.current_dialog
	if dialog is None or dialog is _open["base"]:
		return {"ok": True}
	try:
		dialog.hide()
		dialog.show()
	except Exception:
		log.exception("could not draw %s again", type(dialog).__name__)
		return {"error": "could not redraw"}
	log.info("drew %s again after our UI stepped aside", type(dialog).__name__)
	return {"ok": True}


def _safe_callback(dialog):
	# Closing a screen calls its own "when closed" function with no answer. Some screens (Media player)
	# need an answer and then crash Enigma2 (found on the box 26 Nov). So the function is wrapped: a call
	# that does not fit is dropped, any other error is logged, nothing reaches Enigma2.
	callback = getattr(dialog, "callback", None)
	if callback is None or getattr(callback, "_nonameos_safe", False):
		return

	def safe(*args):
		try:
			callback(*args)
		except TypeError:
			log.warning("rescue: the closing function of %s needs an answer; skipped", type(dialog).__name__)
		except Exception:
			log.exception("rescue: the closing function of %s failed", type(dialog).__name__)
	safe._nonameos_safe = True
	dialog.callback = safe


def _rescue_step():
	# SECURITY-CRITICAL (human review): closes Enigma2 screens. Only screens above the one the handover
	# started from, only the one on top, and never when that start screen is no longer under it.
	if _open is None:
		return
	session = api.session
	base = _open["base"]
	if session.current_dialog is base:
		log.info("rescue: back at the start screen")
		_ended()
		return
	below = [entry[0] for entry in getattr(session, "dialog_stack", [])]
	if _rescue["left"] <= 0 or base not in below:
		log.warning("rescue: Enigma2 screens could not all be closed; giving the screen back to the UI")
		_ended(stuck=True)
		return
	_rescue["left"] -= 1
	dialog = session.current_dialog
	try:
		log.info("rescue: closing %s", type(dialog).__name__)
		_safe_callback(dialog)
		dialog.close()
	except Exception:
		log.exception("rescue: a screen refused to close")
	if _rescue_timer is not None:
		_rescue_timer.start(RESCUE_STEP_MS, True)


def handover_end(msg):
	# The UI wants its screen back (for example the bridge connection came back): close ours if on top
	if _open is None:
		return {"ok": True}
	if msg.get("force") is True:
		# the rescue: the answer comes as the handoverEnded event (with "stuck" when screens stayed)
		log.info("rescue asked for during %s", _open["screen"])
		_rescue["left"] = RESCUE_TRIES
		_rescue_step()
		return {"ok": True}
	dialog = _open["dialog"]
	if dialog is not None and api.session.current_dialog is dialog:
		_safe_callback(dialog)
		dialog.close()
		return {"ok": True}
	return {"error": "another screen is open"}


def key(msg):
	code = KEYS.get(msg.get("key"))
	if code is None:
		return {"error": "unknown key"}
	if _open is None:
		# keys only go to Enigma2 while one of its screens is in control
		return {"error": "no handover"}
	# SECURITY-CRITICAL (human review): Enigma2 is back at the screen we started from and our UI does not know
	# yet. The key would open Enigma2's own menu or channel list there (a user, 26 Dec): it is not passed on.
	if _open["dialog"] is None and api.session.current_dialog is _open["base"]:
		if _open.get("shown"):
			_ended()
		return {"ok": True}
	_open["shown"] = True   # its screen has been on top, so back at the start screen means closed
	amap = eActionMap.getInstance()
	amap.keyPressed(REMOTE, code, 0)
	amap.keyPressed(REMOTE, code, 1)
	if _key_timer is not None:
		_key_timer.start(KEY_CHECK_MS, True)
	return {"ok": True}


def start(broadcast):
	global _broadcast, _timer, _rescue_timer, _key_timer, _outside_timer
	_broadcast = broadcast
	_timer = eTimer()
	_timer.callback.append(_check)
	_rescue_timer = eTimer()
	_rescue_timer.callback.append(_rescue_step)
	_key_timer = eTimer()
	_key_timer.callback.append(_check)
	_outside["quiet"] = False
	_outside_timer = eTimer()
	_outside_timer.callback.append(_outside_watch)
	_outside_timer.start(OUTSIDE_POLL_MS, False)


def ui_ready():
	"""A new UI has just taken the remote. An Enigma2 screen that is already open gets the keys at once, not at
	the next look; and "quiet" (a rescue that could not close every screen) was for the UI before this one
	(Codex review, 27 Dec: otherwise a question opened in between could not be answered)."""
	_outside["quiet"] = False
	_outside_watch()


def _outside_watch():
	# never let a surprise in one check stop the watching (the timer keeps running)
	try:
		_outside_check()
	except Exception:
		log.exception("watching for Enigma2 screens opened from outside failed")


api.HANDLERS.update({"handover": handover, "handoverEnd": handover_end, "key": key, "handoverRedraw": redraw})
