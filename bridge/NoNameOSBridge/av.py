# NoNameOS bridge: picture and sound output (Settings -> Picture & sound).
# SECURITY-CRITICAL (human review): changes the box's output. Rules:
#  - Enigma2's own objects are used (VideoHardware.video_hw, config.av); the one /proc write is the
#    active mode, with the value from Enigma2's own table (see _apply).
#  - Only values from Enigma2's own lists are accepted.
#  - A new resolution is a PREVIEW: it is not saved, and a timer here in the bridge puts the old
#    mode back after PREVIEW_SECONDS unless the UI sends avKeep. So a picture the TV cannot show
#    comes back by itself, even if our UI is invisible or has crashed.
from enigma import eTimer
from time import time

from . import api
from .log import get_logger

log = get_logger("av")

PREVIEW_SECONDS = 15
SIMPLE_KEYS = ("aspect", "policy_169", "policy_43", "downmix_ac3", "downmix_aac")

_preview = {"old": None, "until": 0}
_timer = None
# Safe start (DECISIONS.md "Safe resolution", 22 Nov): the screen gave no list of its modes and the
# saved resolution is above 1080p, so the box started at 1080p. Holds the saved (port, mode, rate)
# and the safe one actually shown; the saved settings are not touched.
_safe = None
SAFE_MODE = "1080p"
RESCUE_MODE = "720p"
_broadcast = None
# Resolutions whose preview ran out with no answer: the TV most likely showed nothing. The UI skips
# them. Kept in memory only, so a restart (for example after moving the box to another TV) offers
# them again. Undo does not count; Keep takes a mode off the list.
_failed = set()


def _tv_modes():
	"""'known' when the TV told the box its resolutions (Enigma2 then offers only those)."""
	try:
		with open("/proc/stb/video/videomode_preferred") as f:
			preferred = f.read().split()
	except IOError:
		return "unknown"
	override = getattr(_config().av, "edid_override", None)
	if override is not None and override.value:
		return "unknown"
	return "known" if len(preferred) > 1 else "unknown"


def _hw():
	from Plugins.SystemPlugins.Videomode.VideoHardware import video_hw
	return video_hw


def _config():
	from Components.config import config
	return config


def _choices(element):
	if isinstance(element.value, bool):
		return [True, False]
	try:
		return [c[0] if isinstance(c, (tuple, list)) else c for c in element.choices.choices]
	except Exception:
		return [element.value]


def _current():
	config = _config()
	port = config.av.videoport.value
	mode = config.av.videomode[port].value
	rate = config.av.videorate[mode].value if mode in config.av.videorate else ""
	return port, mode, rate


def _apply(port, mode, rate):
	hw = _hw()
	hw.setMode(port, mode, rate)
	# On this box setMode only writes the preferred modes (videomode_50hz/_60hz), which the output
	# follows at the next video change. For a preview the viewer must see now, write the active
	# mode once too, with the exact value from Enigma2's own table (as Enigma2's fallback does).
	value = hw.rates.get(mode, {}).get(rate, {})
	value = value.get(50) or value.get(60) if isinstance(value, dict) else None
	if value:
		try:
			with open("/proc/stb/video/videomode", "w") as f:
				f.write(value)
		except IOError:
			log.warning("could not switch the picture mode at once")


def _wanted_values(port, mode, rate):
	"""The /proc/stb/video/videomode values that match a mode and rate in Enigma2's own table."""
	value = _hw().rates.get(mode, {}).get(rate, {})
	return [v for v in value.values() if isinstance(v, str)] if isinstance(value, dict) else []


_sync_timer = None


def _pick_rate(port, mode, wanted="50Hz"):
	"""A rate Enigma2 offers for mode on this port: 50 Hz when there is one (as the box's own list)."""
	rates = dict((m, list(r)) for m, r in _hw().getModeList(port)).get(mode, [])
	if not rates:
		return None
	return wanted if wanted in rates else rates[0]


def _above_1080p(mode):
	return mode.startswith("2160") or mode.startswith("4320")


def sync_output_at_start(delay_ms=3000, broadcast=None):
	"""After a power-on Enigma2 only stores the chosen mode (videomode_50hz/_60hz); this box's
	output keeps its start-up mode (720p50) until the next video change, which an internet channel
	may never cause. A few seconds after start, once, write the chosen mode as the active one if the
	output differs. Never during a Resolution preview; only modes the box lists as possible."""
	global _sync_timer, _broadcast
	_broadcast = broadcast
	_sync_timer = eTimer()
	_sync_timer.callback.append(_sync_output)
	_sync_timer.start(delay_ms, True)


def _sync_output():
	global _safe
	try:
		if _preview["old"]:
			return
		port, mode, rate = _current()
		# A screen that gives no list of its modes may not show a high resolution chosen on another
		# screen (the Dell went black at 2160p): start at 1080p and let the viewer switch with Keep.
		if _tv_modes() == "unknown" and _above_1080p(mode):
			safe_rate = _pick_rate(port, SAFE_MODE)
			if safe_rate:
				_apply(port, SAFE_MODE, safe_rate)
				_safe = {"saved": (port, mode, rate), "shown": (port, SAFE_MODE, safe_rate)}
				log.info("screen gave no list of modes: started at %s %s instead of the saved %s %s",
				         SAFE_MODE, safe_rate, mode, rate)
				if _broadcast:
					_broadcast({"type": "event", "event": "avSafeStart"})
				return
		wanted = _wanted_values(port, mode, rate)
		with open("/proc/stb/video/videomode") as f:
			active = f.read().strip()
		with open("/proc/stb/video/videomode_choices") as f:
			possible = f.read().split()
		if not wanted or active in wanted:
			return
		if not [v for v in wanted if v in possible]:
			log.info("output %s, chosen %s %s is not offered by the box: left as it is", active, mode, rate)
			return
		log.info("output is %s after start, chosen %s %s: switching once", active, mode, rate)
		_apply(port, mode, rate)
	except Exception:
		log.exception("could not check the output mode after start")


def _revert(reason):
	global _timer
	old = _preview["old"]
	if _timer:
		_timer.stop()
	if old and reason == "no answer" and _preview.get("mode"):
		if _preview.get("remember", True):
			_failed.add(_preview["mode"])
			log.info("%s did not get an answer: skipped from now on until the box restarts", _preview["mode"])
		else:
			# the wizard's automatic first try: a slow reader is not a black screen (owner, 24 Nov)
			log.info("%s did not get an answer (wizard's first try): not remembered", _preview["mode"])
	_preview["old"], _preview["until"] = None, 0
	if old:
		try:
			_apply(*old)
			log.info("picture mode back to %s %s (%s)", old[1], old[2], reason)
		except Exception:
			log.exception("could not put the picture mode back")
		# Ran out by itself: tell the UI now, so it never shows the try as still in use
		if reason == "no answer" and _broadcast:
			_broadcast({"type": "event", "event": "avChanged"})


def av_settings(msg):
	config = _config()
	port, mode, rate = _current()
	modes = [{"mode": m, "rates": list(r), "failed": m in _failed} for m, r in _hw().getModeList(port)]
	showing = None
	if _preview["old"]:
		showing = {"mode": _preview.get("mode"), "rate": _preview.get("rate")}
	safe = None
	if _safe:
		safe = {"savedMode": _safe["saved"][1], "savedRate": _safe["saved"][2],
		        "mode": _safe["shown"][1], "rate": _safe["shown"][2]}
	reply = {"port": port, "mode": mode, "rate": rate, "modes": modes, "preview": showing, "tvModes": _tv_modes(),
	         "safeStart": safe,
	         "pending": max(0, int(round(_preview["until"] - time()))) if _preview["old"] else 0}
	for key in SIMPLE_KEYS:
		element = getattr(config.av, key, None)
		if element is not None:
			reply[key] = {"value": element.value, "choices": _choices(element)}
	return reply


def av_preview(msg):
	global _timer
	mode, rate = msg.get("mode"), msg.get("rate")
	port, _, _ = _current()
	allowed = dict((m, list(r)) for m, r in _hw().getModeList(port))
	if mode not in allowed or rate not in allowed[mode]:
		return {"error": "mode not offered by this box"}
	if not _preview["old"]:
		# what the box shows now and keeps if nobody confirms (during a safe start: the safe mode)
		_preview["old"] = _safe["shown"] if _safe else _current()
	_preview["mode"], _preview["rate"] = mode, rate
	# "remember": False = the wizard's automatic first try; a size it gets no answer for is not skipped
	_preview["remember"] = msg.get("remember") is not False
	_preview["until"] = time() + PREVIEW_SECONDS
	_apply(port, mode, rate)
	if _timer is None:
		_timer = eTimer()
		_timer.callback.append(lambda: _revert("no answer"))
	_timer.start(PREVIEW_SECONDS * 1000, True)
	log.info("picture mode preview %s %s (back in %d s unless kept)", mode, rate, PREVIEW_SECONDS)
	return {"ok": True, "pending": PREVIEW_SECONDS}


def av_keep(msg):
	if not _preview["old"]:
		return {"error": "nothing to keep"}
	if _timer:
		_timer.stop()
	port, mode, rate = _preview["old"][0], _preview["mode"], _preview["rate"]
	_preview["old"], _preview["until"] = None, 0
	_failed.discard(mode)
	global _safe
	_safe = None
	_hw().saveMode(port, mode, rate)
	from Components.config import configfile
	configfile.save()
	log.info("picture mode kept: %s %s", mode, rate)
	return {"ok": True}


def av_revert(msg):
	if not _preview["old"]:
		return {"ok": True}
	_revert("undo")
	return {"ok": True}


def av_set(msg):
	key, value = msg.get("key"), msg.get("value")
	if key not in SIMPLE_KEYS:
		return {"error": "unknown setting"}
	element = getattr(_config().av, key, None)
	if element is None or value not in _choices(element):
		return {"error": "value not offered by this box"}
	if element.value != value:
		element.value = value   # Enigma2's own notifier applies it to the hardware
		element.save()
		from Components.config import configfile
		configfile.save()
		log.info("%s set to %s", key, value)
	return {"ok": True}


def av_rescue(msg):
	"""Rescue key (0 five times quickly in our UI): 720p, saved, because the viewer most likely sees
	nothing. Saved on purpose: a preview would go back to the black picture after 15 s."""
	global _safe
	port, _, _ = _current()
	rate = _pick_rate(port, RESCUE_MODE)
	if not rate:
		return {"error": "mode not offered by this box"}
	if _timer:
		_timer.stop()
	_preview["old"], _preview["until"] = None, 0
	_safe = None
	_hw().saveMode(port, RESCUE_MODE, rate)
	_apply(port, RESCUE_MODE, rate)
	from Components.config import configfile
	configfile.save()
	log.info("picture rescue (0 pressed five times): %s %s set and saved", RESCUE_MODE, rate)
	return {"ok": True, "mode": RESCUE_MODE, "rate": rate}


api.HANDLERS.update({"avSettings": av_settings, "avPreview": av_preview, "avKeep": av_keep,
                     "avRevert": av_revert, "avSet": av_set, "avRescue": av_rescue})
