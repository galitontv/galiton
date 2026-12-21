# NoNameOS bridge: audio tracks and subtitles of the channel playing now (Audio & subtitles panel).
# Same calls as Enigma2's own Audio screen (Screens/AudioSelection.py): audioTracks() for sound,
# the infobar's enableSubtitle() for subtitles, so Enigma2 keeps drawing them in its own window.
# Only the channel playing now can be changed; nothing is saved to settings or bouquets.
from . import api
from .log import get_logger

log = get_logger("tracks")

# First field of an Enigma2 subtitle entry
SUB_KINDS = {0: "dvb", 1: "teletext", 2: "file", 3: "text", 4: "srt", 5: "ass", 6: "ssa"}


def _service():
	return api.session.nav.getCurrentService() if api.session else None


def _infobar():
	try:
		from Screens.InfoBar import InfoBar
		return InfoBar.instance
	except Exception:
		return None


def _audio(service):
	tracks = service.audioTracks()
	count = tracks.getNumberOfTracks() if tracks else 0
	current = tracks.getCurrentTrack() if count else -1
	items = []
	for i in range(count):
		info = tracks.getTrackInfo(i)
		items.append({"index": i, "language": info.getLanguage() or "",
			"description": (info.getDescription() or "").strip(), "active": i == current})
	return tracks, items


def _subtitle_list(service):
	sub = service.subtitle()
	return [tuple(x) for x in ((sub and sub.getSubtitleList()) or [])]


def tracks(msg):
	service = _service()
	if not service:
		return {"playing": False, "audio": [], "subtitles": []}
	_, audio = _audio(service)
	infobar = _infobar()
	selected = getattr(infobar, "selected_subtitle", None)
	selected = tuple(selected) if selected else None
	subtitles = []
	for i, x in enumerate(_subtitle_list(service)):
		subtitles.append({"index": i, "kind": SUB_KINDS.get(x[0], "other"),
			"language": x[4] if len(x) > 4 and isinstance(x[4], str) else "",
			"active": selected is not None and selected[:4] == x[:4]})
	return {"playing": True, "audio": audio, "subtitles": subtitles, "canSubtitle": infobar is not None}


def set_audio(msg):
	index = msg.get("index")
	service = _service()
	if not service or not isinstance(index, int) or isinstance(index, bool):
		return {"error": "index missing"}
	tracks, audio = _audio(service)
	if not 0 <= index < len(audio):
		return {"error": "no such track"}
	tracks.selectTrack(index)
	log.info("audio track %d of %d", index + 1, len(audio))
	return {"ok": True}


def set_subtitle(msg):
	# index -1 turns subtitles off
	index = msg.get("index")
	service = _service()
	infobar = _infobar()
	if not service or not isinstance(index, int) or isinstance(index, bool):
		return {"error": "index missing"}
	if infobar is None or not hasattr(infobar, "enableSubtitle"):
		return {"error": "subtitles not available"}
	if index == -1:
		infobar.enableSubtitle(None)
		log.info("subtitles off")
		return {"ok": True}
	entries = _subtitle_list(service)
	if not 0 <= index < len(entries):
		return {"error": "no such subtitle"}
	infobar.enableSubtitle(entries[index])
	log.info("subtitle %d of %d (%s)", index + 1, len(entries), SUB_KINDS.get(entries[index][0], "other"))
	return {"ok": True}


api.HANDLERS.update({"tracks": tracks, "setAudio": set_audio, "setSubtitle": set_subtitle})
