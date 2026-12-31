# NoNameOS bridge: read-only requests (step 2). Nothing here changes the box; zapping is in control.py.
# Channel references can hold IPTV addresses with logins: never log them, only counts.
# SECURITY-CRITICAL (human review): every reference sent to a client goes through
# iptv_play.safe_ref, which hides internet stream links (the UI gets "hidden-<fingerprint>").
import time

from enigma import eEPGCache, eServiceCenter, eServiceReference

from .iptv_play import is_stream_ref, safe_name, safe_ref
from .log import get_logger

log = get_logger("api")

BOUQUETS_TV = '1:7:1:0:0:0:0:0:0:0:FROM BOUQUET "bouquets.tv" ORDER BY bouquet'
MAX_EPG_REFS = 200
MAX_RANGE_HOURS = 24
MAX_RANGE_EVENTS = 100   # per channel

session = None
# IPTV step 4: iptv_api.now_playing (set in plugin.py). For an internet stream it gives the IPTV channel
# our player plays (UI-safe fields), so a UI that starts again finds it; None for anything else.
iptv_now = None
# tuners.problem: why the channel chosen last does not come, for a UI that starts again
tune_problem = None
# tunerjob.stop: a dish test, signal finder or scan of ours gives its tuner back (the UI is gone, a screen of
# Enigma2 opens). Until tunerjob starts there is nothing to give back.
def free_tuner(why):
	pass


def _list(ref_str):
	services = eServiceCenter.getInstance().list(eServiceReference(ref_str))
	return services.getContent("SN", True) if services else []


def bouquets(msg):
	items = [{"ref": safe_ref(ref), "name": name} for ref, name in _list(BOUQUETS_TV)]
	log.info("bouquets: %d", len(items))
	return {"bouquets": items}


def channels(msg):
	bouquet = msg.get("bouquet")
	if not isinstance(bouquet, str) or not bouquet:
		return {"error": "bouquet missing"}
	# Only the box's own TV bouquets: a reference can also name a folder, and listing it would show file names
	if bouquet not in (ref for ref, _ in _list(BOUQUETS_TV)):
		log.warning("channels refused: not a bouquet")
		return {"error": "not a bouquet"}
	items = []
	for ref, name in _list(bouquet):
		sref = eServiceReference(ref)
		if sref.flags & (eServiceReference.isMarker | eServiceReference.isDirectory):
			continue
		num = sref.getChannelNum() if hasattr(sref, "getChannelNum") else 0
		items.append({"ref": safe_ref(ref), "name": safe_name(ref, name), "number": num or None})
	log.info("channels: %d", len(items))
	return {"channels": items}


def current(msg):
	ref = session.nav.getCurrentlyPlayingServiceReference() if session else None
	problem = tune_problem() if tune_problem else None
	told = {"tuneProblem": problem} if problem else {}
	if not ref or not ref.valid():
		return dict(told, ref=None, name=None)
	service = session.nav.getCurrentService()
	info = service and service.info()
	name = info.getName() if info else None
	text = ref.toString()
	if text.startswith("1:") and ":".join(text.split(":")[10:]).startswith("/"):
		return {"ref": None, "name": None}   # a recording: not a channel, and its path stays here
	reply = dict(told, ref=safe_ref(text), name=safe_name(text, name))
	if iptv_now is not None and is_stream_ref(text):
		try:
			info = iptv_now(text)
		except Exception:
			log.exception("IPTV channel playing now not read")
			info = None
		if info:
			reply["iptv"] = info
	return reply


def _event(e):
	# fields: I event id, B begin, D duration, T title, S short text, E extended text
	if not e or e[0] is None:
		return None
	return {"id": e[0], "begin": e[1], "duration": e[2], "title": e[3] or "",
		"short": e[4] or "", "extended": e[5] or ""}


def _epg_key(ref):
	# Internet-stream channels (4097, 5001-5003) keep their guide data under the
	# satellite-style key: "1:" plus the next 9 fields, without the address and name.
	parts = ref.split(":")
	if parts[0] in ("4097", "5001", "5002", "5003") and len(parts) >= 10:
		return "1:" + ":".join(parts[1:10]) + ":"
	return ref


def epg_now(msg):
	refs = msg.get("refs")
	if not isinstance(refs, list):
		return {"error": "refs missing"}
	refs = [r for r in refs if isinstance(r, str)][:MAX_EPG_REFS]
	cache = eEPGCache.getInstance()
	now = int(time.time())
	result = {}
	for ref in refs:
		# (ref, 0, -1) = event on now, (ref, 1, -1) = the one after it
		key = _epg_key(ref)
		events = cache.lookupEvent(["IBDTSE", (key, 0, -1), (key, 1, -1)]) or []
		events = [e for e in map(_event, events) if e and e["begin"] + e["duration"] > now]
		result[ref] = {"now": events[0] if events else None, "next": events[1] if len(events) > 1 else None}
	log.info("epg now/next: %d channels, %d with info", len(result), sum(1 for v in result.values() if v["now"]))
	return {"epg": result}


def epg_range(msg):
	# Programmes overlapping [from, to) per channel: the TV guide and the infobar's next programmes
	refs, start, end = msg.get("refs"), msg.get("from"), msg.get("to")
	if not isinstance(refs, list) or not isinstance(start, int) or not isinstance(end, int) or end <= start:
		return {"error": "refs, from or to missing"}
	end = min(end, start + MAX_RANGE_HOURS * 3600)
	refs = [r for r in refs if isinstance(r, str)][:MAX_EPG_REFS]
	cache = eEPGCache.getInstance()
	minutes = (end - start + 59) // 60
	result = {}
	for ref in refs:
		# (ref, 0, begin, minutes) = every event overlapping that window
		events = cache.lookupEvent(["IBDTSE", (_epg_key(ref), 0, start, minutes)]) or []
		events = [e for e in map(_event, events) if e and e["begin"] < end and e["begin"] + e["duration"] > start]
		result[ref] = events[:MAX_RANGE_EVENTS]
	log.info("epg range: %d channels, %d programmes", len(result), sum(len(v) for v in result.values()))
	return {"epg": result}


# Setup wizard step 5 (Scan), read-only: how many TV and radio channels the tuners have found so
# far (Enigma2's channel database; internet channels live only in bouquets and are not counted).
ALL_TV = "1:7:1:0:0:0:0:0:0:0:(type == 1) || (type == 17) || (type == 22) || (type == 25) || (type == 31) || (type == 134) || (type == 195)"
ALL_RADIO = "1:7:2:0:0:0:0:0:0:0:(type == 2) || (type == 10)"


def service_counts(msg):
	tv, radio = len(_list(ALL_TV)), len(_list(ALL_RADIO))
	log.info("service counts: %d TV, %d radio", tv, radio)
	return {"tv": tv, "radio": radio}


HANDLERS = {"bouquets": bouquets, "channels": channels, "current": current, "epgNow": epg_now, "epgRange": epg_range,
	"serviceCounts": service_counts}


def handle(msg):
	fn = HANDLERS.get(msg.get("type"))
	if not fn:
		return {"type": "error", "error": "unknown type"}
	try:
		reply = fn(msg)
	except Exception:
		log.exception("request %s failed", msg.get("type"))
		reply = {"error": "internal"}
	reply["type"] = "error" if "error" in reply else msg["type"]
	return reply
