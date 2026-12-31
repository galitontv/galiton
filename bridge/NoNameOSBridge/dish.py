# NoNameOS bridge: our own Dish & tuners pages and the signal finder (Settings -> Channels & tuner).
# SECURITY-CRITICAL (human review; docs/DECISIONS.md "Plan for our own dish, signal finder and scan screens"). Rules:
#  - Trying a setup never touches Enigma2's settings: it goes straight into Enigma2's dish control, one input at a
#    time, and the saved setup is built again at the end (tunerjob.py).
#  - Only dishSave and dishPutBack write, and only the few fields of one tuner. The fields from before are kept.
#  - A setup these pages do not know (motor, one-cable system, special parts, several kinds in one tuner) is shown
#    and never written over: Enigma2's own screen changes it.
#  - Tuners, satellites, transponders and regions come from Enigma2's lists; anything else is refused.
#  - A satellite is "found" only when it names itself. Without a name: "signal", never "wrong satellite".
#   dishInfo         any signed-in client, read-only (see dish_info)
#   dishLists        { slot }: the satellites and regions to choose from, read-only
#   dishTransponders { slot, pos }: for the finder, read-only
#   dishTest         { slot, how, inputs | sameAs | region }: tries it, live TV stops meanwhile
#   dishFinder       { slot, pos, index }: shows the signal until dishStop
#   dishSave         { slot, how, inputs | sameAs | region }, dishPutBack, dishStop
# The last five: UI owner only (server.py). Every step sends the event "dish" with the whole state (dish_state).
import json
import os
import re

from . import api, dishnit, tunerjob
from .log import get_logger

log = get_logger("dish")

BEFORE = "/etc/enigma2/nonameos/dish-before.json"
AUTOMATIC, NOTHING = 3600, 3601   # Enigma2's own two entries in a satellite list
PORTS = {"one": "A", "two": "AB", "four": "ABCD"}
MODES = {"single": "one", "diseqc_a_b": "two", "diseqc_a_b_c_d": "four"}
# configMode is written last: the two kinds of an aerial and cable tuner set it by themselves
FIELDS = ("configModeDVBT", "configModeDVBC", "diseqcMode", "diseqcA", "diseqcB", "diseqcC", "diseqcD",
	"simpleSingleSendDiSEqC", "connectedTo", "terrestrial", "configMode")
# The satellites most homes around us receive, first in the list
USUAL = (192, 130, 282, 235, 420, 260, 3530, 3520, 90, 160, 48, 3592, 3550, 3300, 360, 390)
NEAR = 7            # tenths of a degree: 28.2 and 28.5 East are one place, 7.0 and 8.0 West are two
REFERENCES = 4      # transponders tried for the satellite chosen on an input
OTHERS = 2          # and for each other satellite, when the chosen one does not answer
# The first one also switches the dish's power on, and has the time Enigma2 itself gives a tuner (5 seconds and the
# commands before); Enigma2's FAILED ends it sooner
FIRST_LOCK_S, LOCK_S, AERIAL_LOCK_S = 7.0, 3.0, 2.0
NUMBERS_S = 2.0     # how long the numbers after a lock may stay 0
NAME_S = 8.0        # a satellite repeats its table every few seconds, at most every 10
IDS_S = 3.0         # and how long the two numbers of the transponder may come after that table
TEST_LIMIT_S, FINDER_LIMIT_S = 180, 30 * 60
POLL_S, FINDER_S = 0.1, 0.5
RETUNE_S, FAILED_S, TUNING_S = 5.0, 2.0, 25.0   # the finder tries again: signal lost; Enigma2 gave up; still trying (its longest time is 20)

_broadcast = None
_aerial_hz = 0   # the aerial frequency that had a signal last
_state = {"job": "", "slot": None, "inputs": [], "suggest": None, "crossed": False, "signal": None, "last": None, "scan": None}


def _nims():
	from Components.NimManager import nimmanager
	return nimmanager


def _changed():
	if _broadcast:
		_broadcast({"type": "event", "event": "dish", "state": dish_state()})


def dish_state():
	"""{ job ("", "test", "finder", "scan"), slot, inputs: [{ input, state ("waiting", "testing", "found", "signal", "other",
	"none"), quality, snr, other: { pos, at, name, short }, and for an aerial done, total, mhz }], suggest:
	{ input: pos } (a better order, or null), crossed, signal: { locked, quality, snr, strength, errors, sat
	("" not known yet, "found", "unknown", "other"), other }, last: { job, why }, scan: null or { places: [{ id, state
	("waiting", "running", "done", "failed"), percent, found }], percent, found, names: [the last ones], done: null or
	{ tv, radio, newTv, newRadio } } (dishscan.py) }"""
	return dict(_state, inputs=[dict(i) for i in _state["inputs"]])


# ---- Names ----

def _satellite(pos):
	"""How a satellite is shown. Enigma2 writes "19.2E Astra 1N/1P" or "7.0W Ku-band Nilesat 201/301 & ..."."""
	text = str(_nims().satellites.get(pos, ""))
	m = re.match(r"\s*(\d+(?:\.\d+)?)\s*°?\s*([EW])\s+(.*)$", text)
	if m:
		at, name = m.group(1) + "°" + m.group(2), m.group(3)
	else:
		at, name = "%.1f°%s" % ((pos if pos <= 1800 else 3600 - pos) / 10.0, "E" if pos <= 1800 else "W"), text
	name = re.sub(r"^(Ku|Ka|C)-band\s+", "", name).strip()[:80]
	words = []
	for word in name.split():   # "Astra 1N/1P" -> "Astra", "Hellas Sat 3/4" -> "Hellas Sat"
		if any(c.isdigit() for c in word) or word == "&":
			break
		words.append(word)
	return {"pos": pos, "at": at, "name": name, "short": " ".join(words) or name.split(" & ")[0]}


def _reachable(entry):
	"""A usual dish receives the Ku band only; the other bands need another kind of head."""
	return not re.search(r"\b(Ka|C)-band\b", str(entry[1]))


def near(a, b):
	apart = abs(a - b) % 3600
	return min(apart, 3600 - apart) <= NEAR


def _nearest(pos):
	"""The satellite of Enigma2's list at the position the signal names, or the bare position."""
	best = sorted((abs(s[0] - pos), s[0]) for s in _nims().satList if _reachable(s) and near(s[0], pos))
	return best[0][1] if best else pos


# ---- What the box has now ----

def _nim(slot):
	"""A tuner of its own. The extra demodulators of a big tuner (FBC) follow it by themselves and are not offered."""
	if isinstance(slot, bool) or not isinstance(slot, int):
		return None
	return next((n for n in _nims().nim_slots if n.slot == slot and not n.empty and not n.isFBCLink()), None)


def _kind(nim):
	"""satellite, aerial, cable, or "" (several kinds in one tuner, or one we do not know)."""
	satellite, aerial, cable = (nim.canBeCompatible(k) for k in ("DVB-S", "DVB-T", "DVB-C"))
	if nim.isMultiType() or nim.canBeCompatible("ATSC") or satellite and (aerial or cable):
		return ""
	return "satellite" if satellite else "aerial" if aerial else "cable" if cable else ""


def _followers(slot):
	"""The tuners whose setup says "as tuner <slot>"."""
	return [n.slot for n in _nims().nim_slots if n.slot != slot and not n.empty and not n.isFBCLink() and n.isCompatible("DVB-S")
		and n.config.configMode.value in ("equal", "loopthrough", "satposdepends") and str(n.config.connectedTo.value) == str(slot)]


def _source(nim):
	"""The tuner whose dish setup counts: itself, or the one it follows."""
	for _ in range(8):
		c = nim.config
		if not nim.isCompatible("DVB-S") or c.configMode.value not in ("equal", "loopthrough", "satposdepends"):
			break
		follows = next((n for n in _nims().nim_slots if str(n.slot) == str(c.connectedTo.value)), None)
		if follows is None or follows is nim:
			break
		nim = follows
	return nim


def _has_motor(nim):
	return nim.config.configMode.value == "satposdepends" or bool(_nims().getRotorSatListForNim(_source(nim).slot, only_first=True))


def _setup(nim):
	"""{ kind, how, inputs: { port: pos }, sameAs, region, country, special }. how: "one", "two", "four", "same",
	"nothing", "new" (nobody has set it up), "aerial", "cable", "special" (changed only in Enigma2's own screen)."""
	c, kind = nim.config, _kind(nim)
	mode = c.configMode.value
	setup = {"kind": kind, "how": "special", "inputs": {}, "sameAs": None, "region": "", "country": "", "special": ""}
	if kind == "satellite":
		if mode == "nothing":
			setup["how"] = "nothing"
		elif mode == "equal" and str(c.connectedTo.value).isdigit():
			setup.update(how="same", sameAs=int(c.connectedTo.value))
			source = next((n for n in _nims().nim_slots if n.slot == setup["sameAs"] and n is not nim), None)
			if source is not None and source.isCompatible("DVB-S"):   # the same cable: a special setup is special here too
				linked = source.config.configMode.value in ("equal", "loopthrough", "satposdepends")
				theirs = {"how": "special", "special": "other"} if linked else _setup(source)
				if theirs["how"] == "special":
					setup.update(how="special", special=theirs["special"] if theirs["special"] in ("motor", "unicable") else "other")
		elif mode == "simple" and c.diseqcMode.value in MODES:
			how = MODES[c.diseqcMode.value]
			chosen = {p: getattr(c, "diseqc" + p).orbital_position for p in PORTS[how]}
			setup["inputs"] = {p: pos for p, pos in chosen.items() if pos not in (None, AUTOMATIC, NOTHING)}
			setup["how"] = how if setup["inputs"] else "new"
		elif _nims().isUnicableLNBmode(nim.slot):
			setup["special"] = "unicable"
		elif mode == "satposdepends" or _nims().getRotorSatListForNim(nim.slot, only_first=True):
			setup["special"] = "motor"
		else:
			setup["special"] = "other"
	elif kind == "aerial":
		both = nim.isCombined()   # aerial and cable in one tuner, each switched on by itself, both off from the factory
		if c.configModeDVBT.value if both else mode != "nothing":
			setup.update(how="aerial", region=c.terrestrial.value, country=_nims().getTerrestrialCountrycode(nim.slot) or "")
		elif both and c.configModeDVBC.value:
			setup["how"] = "cable"
		else:
			setup["how"] = "new" if both else "nothing"
	elif kind == "cable":
		setup["how"] = "nothing" if mode == "nothing" else "cable"
	else:
		setup["special"] = "kinds"
	return setup


def _country(code):
	try:
		from Tools.CountryCodes import ISO3166
		return next((row[0].split(";")[0].strip() for row in ISO3166 if code.upper() in row), code)
	except Exception:
		return code


def dish_info(msg):
	"""{ tuners: [{ slot, letter, name, kind, how, inputs: [{ input, pos, at, name, short }], sameAs, region, country,
	countryName, special, canSame: [slot], followers: [slot] }], before: { slot } or null, state }"""
	items = []
	for nim in _nims().nim_slots:
		if _nim(nim.slot) is None:
			continue
		try:
			setup = _setup(nim)
			setup["inputs"] = [dict(_satellite(pos), input=p) for p, pos in sorted(setup["inputs"].items())]
			setup["countryName"] = _country(setup["country"]) if setup["country"] else ""
			setup["canSame"] = [s for s in _nims().canEqualTo(nim.slot) if _setup(_nims().nim_slots[s])["how"] in PORTS] \
				if setup["kind"] == "satellite" else []
			setup["followers"] = _followers(nim.slot)
		except Exception:
			log.exception("tuner %d: setup not readable", nim.slot)
			setup = {"kind": "", "how": "special", "special": "other", "inputs": [], "canSame": [], "followers": []}
		items.append(dict(setup, slot=nim.slot, letter=chr(ord("A") + nim.slot), name=str(nim.description)))
	before = _read_before()
	return {"tuners": items, "before": {"slot": before["slot"]} if before else None, "state": dish_state()}


def dish_lists(msg):
	"""{ slot, satellites: [{ pos, at, name, short }], usual: [pos], regions: [{ country, countryName, region }] }"""
	nim = _nim(msg.get("slot"))
	if nim is None:
		return {"error": "tuner"}
	satellites, regions = [], []
	if _kind(nim) == "satellite":
		satellites = [_satellite(s[0]) for s in _nims().satList if _reachable(s)]
	if _kind(nim) == "aerial":
		regions = [{"country": r[2] or "", "countryName": _country(r[2]) if r[2] else "", "region": r[0]} for r in _nims().getTerrestrialsList()]
	known = {s["pos"] for s in satellites}
	return {"slot": nim.slot, "satellites": satellites, "usual": [p for p in USUAL if p in known], "regions": regions}


# ---- Checking what the viewer chose ----

def _can_follow(nim, slot):
	"""Only a tuner with an ordinary setup of its own can be copied: no chain, no motor, no one-cable system."""
	source = _nim(slot)
	return source is not None and source.slot in _nims().canEqualTo(nim.slot) and _setup(source)["how"] in PORTS


def _wanted(msg):
	"""(nim, values, None) or (None, None, why). values: { how, inputs: { port: pos }, sameAs, region }"""
	nim, how = _nim(msg.get("slot")), msg.get("how")
	if nim is None:
		return None, None, "tuner"
	now = _setup(nim)
	if now["how"] == "special" or now["kind"] not in ("satellite", "aerial"):
		return None, None, "special"
	values = {"how": how, "inputs": {}, "sameAs": None, "region": ""}
	if how == "nothing":
		return nim, values, None
	if now["kind"] == "aerial":
		if how != "aerial" or not any(r[0] == msg.get("region") for r in _nims().getTerrestrialsList()):
			return None, None, "region"
		values["region"] = msg["region"]
		return nim, values, None
	if how == "same":
		if not _can_follow(nim, msg.get("sameAs")):
			return None, None, "sameAs"
		values["sameAs"] = msg["sameAs"]
		return nim, values, None
	if not isinstance(how, str) or how not in PORTS:
		return None, None, "how"
	inputs = msg.get("inputs")
	known = {s[0] for s in _nims().satList}
	if not isinstance(inputs, dict) or not inputs or any(p not in tuple(PORTS[how]) for p in inputs):
		return None, None, "inputs"
	if any(isinstance(pos, bool) or not isinstance(pos, int) or pos not in known for pos in inputs.values()):
		return None, None, "satellite"
	if len(set(inputs.values())) != len(inputs):
		return None, None, "twice"
	values["inputs"] = dict(inputs)
	return nim, values, None


# ---- Trying a dish ----

def _try_input(nim, port, pos, source=None):
	"""Puts one input into Enigma2's dish control, and only that: nothing in the settings changes. source: the tuner
	whose dish this one shares; its voltage and tone settings count, as they will after Save."""
	from enigma import eDVBSatelliteDiseqcParameters as DiSEqC, eDVBSatelliteEquipmentControl
	control, sec, c = eDVBSatelliteEquipmentControl.getInstance(), _nims().sec, (source or nim).config
	kept = sec.equal, sec.linked, sec.satposdepends, sec.configuredSatellites
	tunerjob.undo_later(sec.update)
	try:
		sec.equal, sec.linked, sec.satposdepends, sec.configuredSatellites = {}, {}, {}, set()
		control.clear()
		control.setSlotNotLinked(nim.slot)
		how = {"slotid": nim.slot, "orbpos": pos, "toneburstmode": DiSEqC.NO, "diseqc13V": c.diseqc13V.value}
		circular = port is None and pos in (360, 560) and c.simpleDiSEqCSetCircularLNB.value
		# As Enigma2 builds the saved setup: only a switch has the options for voltage and tone and for fewer commands
		more = {} if port is None else {"setVoltageTone": c.simpleDiSEqCSetVoltageTone.value, "fastDiSEqC": c.simpleDiSEqCOnlyOnSatChange.value}
		if port is None and c.simpleSingleSendDiSEqC.value:   # Enigma2's option for one cable from a switch: stays as it is
			port = "A"
		if port is None:
			sec.addLNBSimple(control, diseqcmode=DiSEqC.NONE, diseqcpos=DiSEqC.SENDNO, CircularLNB=circular, **how)
		else:
			command = {"A": DiSEqC.AA, "B": DiSEqC.AB, "C": DiSEqC.BA, "D": DiSEqC.BB}[port]
			sec.addLNBSimple(control, diseqcmode=DiSEqC.V1_0, diseqcpos=command, CircularLNB=circular, **more, **how)
	finally:
		sec.equal, sec.linked, sec.satposdepends, sec.configuredSatellites = kept


def _well_known(pos):
	"""Enigma2's own test transponder of a satellite, with the two numbers it sends; or None."""
	try:
		from Screens.AutoDiseqc import AutoDiseqc
		every = AutoDiseqc.universal_central_sats_frequencies + AutoDiseqc.universal_east_sats_frequencies \
			+ AutoDiseqc.universal_west_sats_frequencies + AutoDiseqc.circular_sats_frequencies
		return min((t for t in every if near(t[5], pos)), key=lambda t: abs(t[5] - pos), default=None)
	except Exception:
		log.exception("Enigma2's test transponders could not be read")
		return None


def references(pos, slot, count):
	"""[(MHz, pol, parameters, the two numbers or None)] to look for a satellite: Enigma2's own test transponder,
	then a strong one of each half of the band and each polarisation, so one weak corner does not hide the rest."""
	from enigma import eDVBFrontendParametersSatellite
	from Screens.ScanSetup import getInitialTransponderList
	found, t = [], _well_known(pos)
	if t:
		p = eDVBFrontendParametersSatellite()
		p.frequency, p.symbol_rate, p.polarisation, p.fec, p.inversion = t[0] * 1000, t[1] * 1000, t[2], t[3], t[4]
		p.orbital_position, p.system, p.modulation, p.rolloff, p.pilot = pos, t[6], t[7], t[8], t[9]
		p.is_id, p.pls_mode, p.pls_code, p.t2mi_plp_id, p.t2mi_pid = t[10], t[11], t[12], t[13], t[14]
		found.append((t[0], t[2], p, (t[15], t[16])))
	listed = []
	getInitialTransponderList(listed, pos, slot)
	usual = [p for p in listed if 10700000 <= p.frequency <= 12750000 and p.symbol_rate >= 20000000 and p.t2mi_plp_id < 0]
	corners, rest = {}, []
	for p in usual or listed:
		corner = p.polarisation, p.frequency > 11700000
		if corner in corners:
			rest.append(p)
		else:
			corners[corner] = p
	tried = [corners.pop((f[1], f[0] > 11700)) for f in found if (f[1], f[0] > 11700) in corners]   # the other corners first
	for p in list(corners.values()) + tried + rest:
		if len(found) >= count:
			break
		if not any(abs(f[0] - p.frequency // 1000) <= dishnit.SAME_MHZ and f[1] == p.polarisation for f in found):
			found.append((p.frequency // 1000, p.polarisation, p, None))
	return found[:count]


def _tune(tuner, parameters, satellite=True):
	from enigma import eDVBFrontendParameters
	p = eDVBFrontendParameters()
	if satellite:
		p.setDVBS(parameters, False)
	else:
		p.setDVBT(parameters)
	tuner.tune(p)


def _wait_lock(tuner, seconds):
	"""Yields until there is a lock that stays (returns the reading) or none comes (returns None). The first numbers
	after a lock are 0 or still climbing on some boxes: it waits for them a moment."""
	waited, held = 0.0, 0.0
	while True:
		yield POLL_S
		waited += POLL_S
		now = tuner.state()
		if now["locked"]:
			held += POLL_S
			if held > 0.4 and (now["quality"] or held >= NUMBERS_S):
				return now
			continue
		held = 0.0
		if waited >= seconds or (now["state"] == "FAILED" and waited > 0.5):
			return None


def _who_is_it(tuner, mhz, pol, expected, pos, every=POLL_S):
	"""Yields while listening. Returns the position the satellite names itself, or None. The two numbers Enigma2
	knows for a test transponder are quicker, but only good for a yes."""
	try:
		reader = dishnit.Reader(tuner.reserve_demux(), mhz, pol)
	except Exception:
		log.exception("the network table could not be opened")
		return None
	try:
		tuner.ask_names()
		waited = 0.0
		while waited < NAME_S:
			answered = tuner.names is not None   # (-1, -1): the transponder sends none
			names = tuner.names if tuner.names != (-1, -1) else None
			if expected and names == expected:
				return pos
			answer = reader.poll(names)
			if answer is not None and (answered or waited >= IDS_S):
				if answer is False or names and not near(answer, pos) and not reader.lists(names):
					return None   # a table that does not know this transponder is no proof of another satellite
				return answer
			yield every
			waited += every
		return None
	finally:
		reader.close()


def _listen(nim, port, pos, count, source=None):
	"""One satellite on one input. Returns ("found" / "signal" / "none", the best reading, what it named instead)."""
	_try_input(nim, port, pos, source)
	tuner = tunerjob.Tuner(nim.slot)
	best, elsewhere = None, None
	try:
		for i, (mhz, pol, parameters, expected) in enumerate(references(pos, nim.slot, count)):
			_tune(tuner, parameters)
			reading = yield from _wait_lock(tuner, FIRST_LOCK_S if i == 0 else LOCK_S)
			if reading is None:
				continue
			named = yield from _who_is_it(tuner, mhz, pol, expected, pos)
			log.info("input %s, satellite %d: lock on %d %s, %d %%, %s", port or "-", pos, mhz, "HVLR"[pol & 3], reading["quality"],
				"no name" if named is None else "names itself %d" % named)
			if named is not None and near(named, pos):
				return "found", reading, None
			if best is None or reading["quality"] > best["quality"]:
				best = reading
			elsewhere = named if elsewhere is None else elsewhere
		return "signal" if best else "none", best, elsewhere
	finally:
		tuner.close()


def _test_dish(nim, inputs, switch, source=None):
	for port, pos in sorted(inputs.items()):
		mine = next(i for i in _state["inputs"] if i["input"] == port)
		mine["state"] = "testing"
		_changed()
		result, reading, elsewhere = yield from _listen(nim, port if switch else None, pos, REFERENCES, source)
		other = None
		if result != "found":
			# Another satellite? The one it named, then the ones chosen for the other inputs. It counts only when it
			# answers on a transponder of its own and names itself there too.
			candidates = [_nearest(elsewhere)] if elsewhere is not None else []
			candidates += [p for p in inputs.values() if not near(p, pos) and p not in candidates]
			for candidate in candidates:
				answer, seen, _ = yield from _listen(nim, port if switch else None, candidate, OTHERS, source)
				if answer == "found":
					result, reading, other = "other", seen, candidate
					break
				if answer == "signal" and result == "none":   # something is there, only without a name
					result, reading = "signal", seen
		mine.update(state=result, quality=reading["quality"] if reading else 0, snr=reading["snr"] if reading else None,
			other=_satellite(other) if other is not None else None)
		log.info("input %s: %s", port, result)
		_changed()
	_state["suggest"], _state["crossed"] = better_order(inputs, {i["input"]: i["other"]["pos"] for i in _state["inputs"] if i["other"]})


def better_order(inputs, others):
	"""({ port: pos } or None, crossed). Only a clear answer is offered: no satellite on two inputs."""
	if not others:
		return None, False
	order = {p: others.get(p, pos) for p, pos in inputs.items()}
	places = list(order.values())
	if any(near(a, b) for i, a in enumerate(places) for b in places[i + 1:]):
		return None, False
	return order, sorted(places) == sorted(inputs.values())


# ---- Trying an aerial ----

def _aerial_on(nim):
	"""An aerial and cable tuner that is off, or set to cable, listens to the aerial during the test only."""
	if not nim.isCombined() or nim.config.configModeDVBT.value:
		return
	from enigma import eDVBResourceManager
	manager = eDVBResourceManager.getInstance()
	before = ",".join(nim.getTunerTypesEnabled()) if nim.config.configModeDVBC.value else "UNDEFINED"   # as Enigma2 does it
	tunerjob.undo_later(lambda: manager.setFrontendType(nim.frontend_id, before))
	manager.setFrontendType(nim.frontend_id, ",".join(k for k in nim.multi_type.values() if k.startswith("DVB-T")))


def _aerial_list(region):
	from Screens.ScanSetup import getInitialTerrestrialTransponderList
	listed = []
	getInitialTerrestrialTransponderList(listed, region)
	return listed


def _test_aerial(nim, region):
	global _aerial_hz
	mine = _state["inputs"][0]
	_aerial_on(nim)
	tuner = tunerjob.Tuner(nim.slot)
	try:
		listed = _aerial_list(region)
		mine.update(state="testing", total=len(listed), done=0)
		for parameters in listed:
			_changed()
			_tune(tuner, parameters, False)
			reading = yield from _wait_lock(tuner, AERIAL_LOCK_S)
			mine["done"] += 1
			if reading:
				mine.update(state="found", quality=reading["quality"], snr=reading["snr"], mhz=parameters.frequency // 1000000)
				_aerial_hz = parameters.frequency
				log.info("aerial: signal on %d MHz, %d %%", mine["mhz"], reading["quality"])
				return
		mine["state"] = "none"
		log.info("aerial: no signal on %d frequencies", len(listed))
	finally:
		tuner.close()


# ---- Test and finder ----

scan_finished = None   # dishscan.py


def _job_ended(why):
	if _state["job"] == "scan":
		try:
			scan_finished(why)
		except Exception:
			log.exception("the search's result could not be counted")
	for i in _state["inputs"]:
		if i["state"] == "testing":
			i["state"] = "waiting"
	_state.update(last={"job": _state["job"], "why": why}, job="", signal=None)
	_changed()


def _start(job, nim, steps, limit, inputs=(), scan=None):
	why = tunerjob.begin(job, steps, _job_ended, limit)
	if why:
		log.info("%s refused: %s", job, why)
		return {"error": why}
	_state.update(job=job, slot=nim.slot, suggest=None, crossed=False, signal=None, last=None, scan=scan,
		inputs=[{"input": p, "state": "waiting", "quality": 0, "snr": None, "other": None} for p in inputs])
	_changed()
	return {"ok": True}


def dish_test(msg):
	nim, values, wrong = _wanted(msg)
	if wrong:
		return {"error": wrong}
	if values["how"] == "nothing":
		return {"error": "how"}
	if values["how"] == "aerial":
		return _start("test", nim, _test_aerial(nim, values["region"]), TEST_LIMIT_S, ["aerial"])
	inputs, switch, source = values["inputs"], values["how"] != "one", None
	if values["how"] == "same":
		source = _nim(values["sameAs"])
		theirs = _setup(source)
		inputs, switch = theirs["inputs"], theirs["how"] != "one"
	return _start("test", nim, _test_dish(nim, inputs, switch, source), TEST_LIMIT_S, sorted(inputs))


def _finder_list(nim, pos):
	"""[(MHz, pol, parameters)] of a satellite this tuner is set up for, or of its aerial region (pos None)."""
	setup = _setup(nim)
	if pos is None:
		return [(p.frequency / 1000000.0, None, p) for p in _aerial_list(setup["region"])] if setup["how"] == "aerial" else []
	if setup["kind"] != "satellite" or _has_motor(nim) or pos not in [s[0] for s in _nims().getSatListForNim(nim.slot)]:
		return []
	from Screens.ScanSetup import getInitialTransponderList
	listed = []
	getInitialTransponderList(listed, pos, nim.slot)
	return [(p.frequency // 1000, p.polarisation, p) for p in listed]


def _aerial_best(listed):
	"""Where the aerial's finder begins: the frequency of the channel that plays, or the last one with a signal. Most
	frequencies of a region are empty and would only say "no signal"."""
	global _aerial_hz
	try:
		from enigma import iServiceInformation
		playing = api.session.nav.getCurrentService().info().getInfoObject(iServiceInformation.sTransponderData)
		if playing.get("tuner_type") == "DVB-T":
			_aerial_hz = playing["frequency"]
	except Exception:   # nothing plays, or no channel from a tuner
		pass
	return min(range(len(listed)), key=lambda i: abs(listed[i][2].frequency - _aerial_hz)) if listed and _aerial_hz else 0


def dish_transponders(msg):
	"""{ transponders: [{ mhz, pol, rate, system }], best: index of the one to begin with }"""
	nim, pos = _nim(msg.get("slot")), msg.get("pos")
	if nim is None:
		return {"error": "tuner"}
	listed = _finder_list(nim, pos)
	items = []
	for mhz, pol, p in listed:
		if pol is None:
			items.append({"mhz": round(mhz, 1), "pol": "", "rate": 0, "system": "DVB-T"})
		else:
			items.append({"mhz": mhz, "pol": "HVLR"[pol & 3], "rate": p.symbol_rate // 1000, "system": "DVB-S2" if p.system else "DVB-S"})
	best = 0 if pos is not None else _aerial_best(listed)
	if listed and pos is not None:
		wanted = [(f[0], f[1]) for f in references(pos, nim.slot, REFERENCES)]
		best = next((i for w in wanted for i, t in enumerate(listed) if abs(t[0] - w[0]) <= dishnit.SAME_MHZ and t[1] == w[1]), 0)
	return {"transponders": items, "best": best}


def _find(nim, pos, mhz, pol, parameters):
	"""The signal of one transponder, twice a second, until somebody stops it."""
	satellite = pol is not None
	tuner, naming = tunerjob.Tuner(nim.slot), None
	try:
		quiet, sat, other = 0.0, "", None
		_tune(tuner, parameters, satellite)
		while True:
			yield FINDER_S
			now = tuner.state()
			if now["locked"]:
				quiet = 0.0
			if not now["locked"]:   # the dish moved: whatever comes next may be another satellite
				if naming is not None:
					naming.close()
				naming, sat, other = None, "", None
				quiet += FINDER_S
				if quiet >= {"FAILED": FAILED_S, "TUNING": TUNING_S}.get(now["state"], RETUNE_S):
					quiet = 0.0
					_tune(tuner, parameters, satellite)
			elif satellite and not sat:
				naming = naming or _who_is_it(tuner, mhz, pol, None, pos, FINDER_S)
				try:
					next(naming)
				except StopIteration as answer:
					naming, named = None, answer.value
					sat = "unknown" if named is None else "found" if near(named, pos) else "other"
					other = _satellite(_nearest(named)) if sat == "other" else None
			_state["signal"] = dict(now, sat=sat, other=other)
			_changed()
	finally:
		if naming is not None:
			naming.close()
		tuner.close()


def dish_finder(msg):
	nim, index = _nim(msg.get("slot")), msg.get("index")
	if nim is None:
		return {"error": "tuner"}
	listed = _finder_list(nim, msg.get("pos"))
	if isinstance(index, bool) or not isinstance(index, int) or not 0 <= index < len(listed):
		return {"error": "transponder"}
	return _start("finder", nim, _find(nim, msg.get("pos"), *listed[index]), FINDER_LIMIT_S)


def dish_stop(msg):
	tunerjob.stop()
	return {"ok": True}


# ---- Saving ----

def _read_before():
	try:
		with open(BEFORE) as f:
			before = json.load(f)
		return before if _nim(before["slot"]) is not None and isinstance(before["fields"], dict) else None
	except (OSError, ValueError, KeyError, TypeError):
		return None


def _write_before(before):
	os.makedirs(os.path.dirname(BEFORE), exist_ok=True)
	with open(BEFORE + ".new", "w") as f:
		json.dump(before, f)
		f.flush()
		os.fsync(f.fileno())
	os.replace(BEFORE + ".new", BEFORE)


def _fields(nim):
	fields = {name: getattr(nim.config, name).value for name in FIELDS if hasattr(nim.config, name)}
	if not str(fields.get("connectedTo")).isdigit():
		fields.pop("connectedTo", None)   # a box with one satellite tuner has nothing to choose there
	return fields


def _put(nim, fields):
	"""The fields into Enigma2's settings and onto the disk. Raises when Enigma2 does not take a value (its lists
	silently choose another one) or when the disk did not (Enigma2 only prints that)."""
	from Components.config import configfile
	if "connectedTo" in fields and hasattr(nim.config, "connectedTo"):   # Enigma2's own screen may have shortened this list
		nim.config.connectedTo.setChoices([(str(i), _nims().getNimDescription(i)) for i in _nims().getNimListOfType("DVB-S", nim.slot)])
	for name in FIELDS:
		if name in fields and hasattr(nim.config, name):
			field = getattr(nim.config, name)
			field.value = fields[name]
			if field.value != fields[name]:
				raise ValueError(name)
	for name in fields:
		if hasattr(nim.config, name):
			getattr(nim.config, name).save()
	_nims().sec.update()
	if any(getattr(nim.config, name).value != value for name, value in fields.items() if hasattr(nim.config, name)):
		raise ValueError("Enigma2 changed the setup by itself")
	configfile.save()
	if not _on_disk(nim, fields, configfile.CONFIG_FILE):
		raise OSError("not in the settings file")


def _on_disk(nim, fields, path):
	"""Enigma2 leaves a field out of the file when it has its factory value."""
	start = "config.Nims.%d." % nim.slot
	with open(path, encoding="utf-8", errors="replace") as f:
		lines = dict(line[len(start):].rstrip("\n").split("=", 1) for line in f if line.startswith(start) and "=" in line)
	for name in fields:
		if hasattr(nim.config, name):
			saved = getattr(nim.config, name).saved_value
			if lines.get(name) != (None if saved is None else str(saved)):
				return False
	return True


def _new_fields(nim, values):
	how, both = values["how"], nim.isCombined()
	if how == "nothing":
		return {"configMode": "nothing", **({"configModeDVBT": False, "configModeDVBC": False} if both else {})}
	if how == "aerial":
		return {"configMode": "enabled", "terrestrial": values["region"], **({"configModeDVBT": True} if both else {})}
	if how == "same":
		return {"configMode": "equal", "connectedTo": str(values["sameAs"])}
	fields = {"configMode": "simple", "diseqcMode": next(m for m, h in MODES.items() if h == how)}
	fields.update({"diseqc" + p: str(values["inputs"].get(p, NOTHING)) for p in PORTS[how]})
	return fields


def _save(nim, fields, keep):
	"""Live TV stops for a moment, so the tuner starts again with the new setup. -> None or why it failed."""
	before = {"slot": nim.slot, "fields": _fields(nim)}
	why = tunerjob.refused()
	if why:
		return why
	if keep and any(before["fields"].get(name) != value for name, value in fields.items()):   # the same again: keep the older one
		try:
			_write_before(before)
		except OSError:
			log.exception("could not keep the setup from before, nothing changed")
			return "not saved"
	testing = _state["job"]
	tunerjob.take()
	try:
		_put(nim, fields)
	except Exception:
		log.exception("tuner %d: not saved, the setup from before stays", nim.slot)
		try:
			_put(nim, before["fields"])
		except Exception:
			log.exception("tuner %d: the setup from before could not be written", nim.slot)
		return "not saved"
	finally:
		tunerjob.end("saved")
		if testing:
			_job_ended("saved")
	return None


def dish_save(msg):
	nim, values, wrong = _wanted(msg)
	if wrong:
		return {"error": wrong}
	if values["how"] in ("nothing", "same") and _followers(nim.slot):
		return {"error": "followers", "followers": _followers(nim.slot)}
	why = _save(nim, _new_fields(nim, values), True)
	if why:
		return {"error": why}
	log.info("tuner %d saved: %s %s", nim.slot, values["how"], values["inputs"] or values["region"] or values["sameAs"])
	return dish_info({})


def dish_put_back(msg):
	before = _read_before()
	if before is None:
		return {"error": "nothing to put back"}
	nim = _nim(before["slot"])
	if _setup(nim)["how"] == "special":   # changed in Enigma2's own screen since then
		return {"error": "special"}
	if before["fields"].get("configMode") in ("nothing", "equal") and _followers(nim.slot):   # they would lose their dish
		return {"error": "followers", "followers": _followers(nim.slot)}
	follows = str(before["fields"].get("connectedTo"))
	if before["fields"].get("configMode") == "equal" and not (follows.isdigit() and _can_follow(nim, int(follows))):
		return {"error": "source"}   # the tuner it copied was changed since then; the file stays
	why = _save(nim, {k: v for k, v in before["fields"].items() if k in FIELDS}, False)
	if why:
		return {"error": why}
	try:
		os.remove(BEFORE)
	except OSError:
		pass
	log.info("tuner %d: the setup from before is back", nim.slot)
	return dish_info({})


def start(broadcast):
	global _broadcast
	_broadcast = broadcast
	tunerjob.start()


api.HANDLERS.update({"dishInfo": dish_info, "dishLists": dish_lists, "dishTransponders": dish_transponders, "dishTest": dish_test,
	"dishFinder": dish_finder, "dishStop": dish_stop, "dishSave": dish_save, "dishPutBack": dish_put_back})
