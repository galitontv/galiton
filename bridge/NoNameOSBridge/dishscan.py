# NoNameOS bridge: our own channel search, automatic and manual (Settings -> Channels & tuner).
# SECURITY-CRITICAL (human review; docs/DECISIONS.md "Plan for our own dish, signal finder and scan screens"). Rules:
#  - Enigma2's own scan does the work and writes the channel list (eComponentScan, the part under its scan screens).
#  - Nothing is ever deleted: the pass runs without Enigma2's "delete" flags. Known channels get their newest name and
#    technical details, new ones are added, bouquets stay. Enigma2 empties its own list "Last Scanned" at each pass:
#    what the earlier passes of this search found is added to it again, and so is what it held before: for a viewer
#    without lists of their own it is the only place where the channels show, and with a weak signal some do not
#    answer today. Only Enigma2's own scan ("delete old channels") tidies up.
#  - No channel twice: Enigma2 takes a transponder for another one, and stores its channels again, as soon as the
#    frequency differs at all from the stored one (eDVBScan::channelDone, "collision"). So a transponder the channel
#    list knows is searched with exactly the stored numbers.
#  - One pass for each satellite and each aerial region, never the same one twice over two tuners. No motor is moved.
#  - Stopped in the middle: finished passes stay, the running one is dropped as if it had never been. Enigma2 writes a
#    pass at the moment it ends, which may be just before a stop: then it counts as finished.
#   dishScanPlaces  any signed-in client, read-only: what can be searched
#   dishScan        { places: [id] }, or one place with manual: { mhz, pol, rate, system }. UI owner only
#                   (server.py); live TV stops meanwhile, dishStop cancels. Progress and result: event "dish", "scan".
import re

from enigma import eComponentScan, eDVBDB, eServiceCenter, eServiceReference, iServiceInformation

from . import api, dish, tunerjob
from .log import get_logger

log = get_logger("scan")

LIMIT_S = 3600       # for each satellite; a big one needs about 15 minutes
POLL_S = 0.5
FREE_S = 5.0         # how long Enigma2 may take to let go of the channel from before
NAMES = 6
AERIAL_HZ = 1000000  # a channel is 6 MHz wide or more
LAST_FILE = "userbouquet.LastScanned.tv"
LAST = '1:7:1:0:0:0:0:0:0:0:FROM BOUQUET "%s" ORDER BY bouquet' % LAST_FILE

_state, _total = None, None


def _places():
	"""{ id: (tuner, pos or None, what the UI shows) }, each satellite and aerial region once. A tuner that receives
	multistream comes first: Enigma2 leaves those transponders out for the others."""
	found, seen = {}, set()
	for nim in sorted(dish._nims().nim_slots, key=lambda n: not n.isMultistream()):
		if dish._nim(nim.slot) is None:
			continue
		try:
			setup = dish._setup(nim)
			common = {"slot": nim.slot, "letter": chr(ord("A") + nim.slot), "kind": setup["kind"]}
			if setup["how"] == "aerial":
				if setup["region"] and setup["region"] not in seen:
					seen.add(setup["region"])
					found["T%d" % nim.slot] = nim, None, dict(common, region=setup["region"])
			elif setup["kind"] == "satellite" and setup["how"] not in ("new", "nothing") and not dish._has_motor(nim):
				for entry in dish._nims().getSatListForNim(nim.slot):
					if entry[0] not in seen and entry[0] < dish.AUTOMATIC:
						seen.add(entry[0])
						found["S%d:%d" % (nim.slot, entry[0])] = nim, entry[0], dict(common, **dish._satellite(entry[0]))
		except Exception:
			log.exception("tuner %d: what it can search is not readable", nim.slot)
	return found


def scan_places(msg):
	"""{ places: [{ id, slot, letter, kind, and pos, at, name, short | region }], tv, radio }"""
	return dict(api.service_counts({}), places=[dict(shown, id=key) for key, (_, _, shown) in _places().items()])


def _transponders(nim, pos):
	if pos is None:
		return dish._aerial_list(dish._setup(nim)["region"])
	from Screens.ScanSetup import getInitialTransponderList
	listed = []
	getInitialTransponderList(listed, pos, nim.slot)
	return listed


def _stored():
	"""The transponders of the box's channel list: [(satellite or None, polarisation or None, frequency, symbol rate)]"""
	center, seen, found = eServiceCenter.getInstance(), set(), []
	for ref, _ in api._list(api.ALL_TV) + api._list(api.ALL_RADIO):
		key = tuple(ref.split(":")[4:7])
		if key in seen or not ref.startswith("1:"):
			continue
		seen.add(key)
		try:
			ref = eServiceReference(ref)
			data = center.info(ref).getInfoObject(ref, iServiceInformation.sTransponderData)
			if data["tuner_type"] == "DVB-S":
				found.append((data["orbital_position"], data["polarization"], data["frequency"], data["symbol_rate"]))
			elif data["tuner_type"] == "DVB-T":
				found.append((None, None, data["frequency"], 0))
		except (AttributeError, KeyError, TypeError):   # a channel without a transponder
			pass
	return found


def _as_stored(listed, pos, stored):
	for p in listed:
		if pos is None:
			close = [(abs(f - p.frequency), f, 0) for at, _, f, _ in stored if at is None and abs(f - p.frequency) <= AERIAL_HZ]
		else:   # narrow transponders lie close together
			reach = min(2000, p.symbol_rate // 4000)
			close = [(abs(f - p.frequency), f, rate) for at, pol, f, rate in stored if at == pos and pol == p.polarisation
				and abs(f - p.frequency) <= reach and abs(rate - p.symbol_rate) <= p.symbol_rate // 100]
		if close:
			_, p.frequency, rate = min(close)
			if pos is not None:
				p.symbol_rate = rate
	return listed


def _pass(nim, listed, mine, written):
	"""One pass of Enigma2's scan. Yields while it runs. written(): called when Enigma2 has written what it found, also
	when that happened just before somebody stopped us."""
	waited = 0.0
	while True:
		scan = eComponentScan()   # a new one each time: it runs once only
		for parameters in listed:
			scan.addInitial(parameters)
		if not scan.start(nim.slot, 0, 0):
			break
		scan = None
		waited += POLL_S
		if waited > FREE_S:
			raise tunerjob.Busy()
		yield POLL_S
	try:
		last = ""
		while not scan.isDone():
			yield POLL_S
			mine.update(percent=min(99, scan.getProgress()), found=scan.getNumServices())
			name = re.sub("[\x00-\x1f\x7f-\x9f]", "", scan.getLastServiceName() or "").strip()[:60]   # DVB hides marks in names
			if name and name != last:
				last = name
				_state["names"] = [name] + [n for n in _state["names"] if n != name][:NAMES - 1]
			_count()
	finally:
		if scan.isDone() == 1 and scan.getError() == 0:
			mine.update(state="done", percent=100, found=scan.getNumServices())
			written()
		scan = None   # the tuner is free as soon as nobody holds it


def _count():
	places = _state["places"]
	_state.update(percent=sum(p["percent"] for p in places) // len(places), found=sum(p["found"] for p in places))
	dish._changed()


def _last_scanned():
	listed = eServiceCenter.getInstance().list(eServiceReference(LAST))
	return listed.getContent("S") if listed else []


def _scan(jobs):
	places, before, earlier = _state["places"], _last_scanned(), []

	def written():
		"""Behind the channels of this pass come those of the earlier ones, and what the list held before. In one go:
		one channel after the other would take Enigma2 long with thousands, and a stop could come in between."""
		found = _last_scanned()
		together = list(dict.fromkeys(found + earlier + before))
		if len(together) > len(found):
			eDVBDB.getInstance().addOrUpdateBouquet("Last Scanned", LAST_FILE, together, False)
		earlier.extend(found)

	for (nim, listed), mine in zip(jobs, places):
		mine["state"] = "running"
		_count()
		if listed:
			yield from _pass(nim, listed, mine, written)
		if mine["state"] != "done":
			mine.update(state="failed", percent=100, found=0)
		log.info("%s: %s, %d services", mine["id"], mine["state"], mine["found"])
		_count()


def finished(why):
	"""The search is over, whatever ended it: what the box has now, and how much of it is new."""
	for place in _state["places"]:
		if place["state"] == "running":   # dropped: nothing of it was written
			place.update(state="failed", found=0)
	now = api.service_counts({})
	_state.update(found=sum(p["found"] for p in _state["places"]), done={"tv": now["tv"], "radio": now["radio"],
		"newTv": max(0, now["tv"] - _total["tv"]), "newRadio": max(0, now["radio"] - _total["radio"])})
	log.info("search ended (%s): %s", why, _state["done"])


def _number(value, low, high):
	return value if isinstance(value, (int, float)) and not isinstance(value, bool) and low <= value <= high else None


def _typed(nim, pos, typed):
	"""One transponder from typed numbers -> ([parameters], None) or (None, which one is wrong). Several only when the
	box knows several streams with these numbers."""
	if not isinstance(typed, dict):
		return None, "frequency"
	if pos is None:
		mhz = _number(typed.get("mhz"), 47, 870)
		if mhz is None:
			return None, "frequency"
		hz = int(round(mhz * 1000000))
		listed = [p for p in dish._aerial_list(dish._setup(nim)["region"]) if abs(p.frequency - hz) <= AERIAL_HZ]
		if listed:   # the box knows more about it than was typed
			return listed[:1], None
		from enigma import eDVBFrontendParametersTerrestrial as T
		from Screens.ScanSetup import buildTerTransponder
		return [buildTerTransponder(hz, T.Inversion_Unknown, 7000000 if mhz < 300 else 8000000, T.FEC_Auto, T.FEC_Auto,
			T.Modulation_Auto, T.TransmissionMode_Auto, T.GuardInterval_Auto, T.Hierarchy_Auto, T.System_DVB_T_T2, 0)], None
	mhz, rate, pol, system = (typed.get(k) for k in ("mhz", "rate", "pol", "system"))
	if _number(mhz, 3400, 4200) is None and _number(mhz, 10700, 12750) is None:
		return None, "frequency"
	if _number(rate, 1000, 60000) is None:
		return None, "rate"
	if pol not in ("H", "V", "L", "R"):
		return None, "polarisation"
	if system not in ("DVB-S", "DVB-S2"):
		return None, "system"
	polarisation = "HVLR".index(pol)
	from enigma import eDVBFrontendParametersSatellite as S
	wanted = S.System_DVB_S2 if system == "DVB-S2" else S.System_DVB_S
	listed = [p for f, q, p in dish._finder_list(nim, pos) if abs(f - mhz) <= 2 and q == polarisation and abs(p.symbol_rate // 1000 - rate) <= 5
		and p.system == wanted]   # another system: the box's list may be the old one
	if listed:
		return listed, None
	p = S()
	p.frequency, p.symbol_rate, p.polarisation, p.orbital_position = int(mhz) * 1000, int(rate) * 1000, polarisation, pos
	p.system = wanted
	p.modulation = S.Modulation_Auto if system == "DVB-S2" else S.Modulation_QPSK
	p.fec, p.inversion, p.rolloff, p.pilot = S.FEC_Auto, S.Inversion_Unknown, S.RollOff_auto, S.Pilot_Unknown
	p.is_id, p.pls_mode, p.pls_code = S.No_Stream_Id_Filter, S.PLS_Gold, S.PLS_Default_Gold_Code
	p.t2mi_plp_id, p.t2mi_pid = S.No_T2MI_PLP_Id, S.T2MI_Default_Pid
	return [p], None


def scan(msg):
	global _state, _total
	known, wanted = _places(), msg.get("places")
	if not isinstance(wanted, list) or not wanted or any(not isinstance(k, str) or k not in known for k in wanted) or len(set(wanted)) != len(wanted):
		return {"error": "satellite"}
	if msg.get("manual") is not None:
		nim, pos, _ = known[wanted[0]]
		listed, wrong = _typed(nim, pos, msg["manual"]) if len(wanted) == 1 else (None, "satellite")
		if wrong:
			return {"error": wrong}
		jobs = [(nim, listed)]
	else:
		jobs = [(known[k][0], _transponders(known[k][0], known[k][1])) for k in wanted]
	why = tunerjob.refused()
	if why:
		return {"error": why}
	stored = _stored()
	for key, (_, listed) in zip(wanted, jobs):
		_as_stored(listed, known[key][1], stored)
	_total = api.service_counts({})
	_state = {"places": [{"id": k, "state": "waiting", "percent": 0, "found": 0} for k in wanted], "percent": 0, "found": 0, "names": [], "done": None}
	return dish._start("scan", jobs[0][0], _scan(jobs), LIMIT_S * len(jobs), scan=_state)


dish.scan_finished = finished
api.HANDLERS.update({"dishScanPlaces": scan_places, "dishScan": scan})
