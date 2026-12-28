# NoNameOS bridge: step 3a. Zapping and signal/picture info for the infobar.
# Zapping only goes to channels found in the box's bouquets, so no client can make the box play any address.
from enigma import eServiceReference, iPlayableService, iServiceInformation

from . import api, resume, tuners
from .tunerdata import frame_rate, freq_mhz, pid, polarity, sat_name, symbol_rate, tuner_kind
from .iptv_play import real_ref
from .log import get_logger

log = get_logger("control")

ECM_FILE = "/tmp/ecm.info"


def _in_bouquets(ref):
	"""SECURITY-CRITICAL: the real reference in the box's bouquets that `ref` means, or None. The UI
	only knows internet channels by their hidden reference (iptv_play.safe_ref); the link stays here."""
	for bouquet, _ in api._list(api.BOUQUETS_TV):
		found = real_ref(ref, (r for r, _ in api._list(bouquet)))
		if found:
			return found
	return None


def zap(msg):
	ref = msg.get("ref")
	if not isinstance(ref, str) or not ref:
		return {"error": "ref missing"}
	real = _in_bouquets(ref)
	if not real:
		log.warning("zap refused: channel not in any bouquet")
		return {"error": "not in bouquets"}
	service = eServiceReference(real)
	blocked = tuners.blocked(service)
	if blocked:
		return dict(blocked, error="no tuner")
	# playService stops the old service first, so only one stream is open at a time
	api.session.nav.playService(service)
	tuners.failed_silently(service)
	resume.note_tv(real)  # the last channel, played again after a reboot (stored without a link)
	log.info("zapped")
	return {"ok": True}


def play_last(ref):
	"""SECURITY-CRITICAL: resume.py at start. Same rule as zap: only a channel in the box's bouquets.
	-> None when it plays, or a short reason."""
	real = _in_bouquets(ref)
	if not real:
		return "channel no longer in the channel lists"
	now = api.session.nav.getCurrentlyPlayingServiceReference()
	if now is not None and now.valid() and now.toString() == real:
		return None  # Enigma2 already started it
	api.session.nav.playService(eServiceReference(real))
	return None


def _ecm():
	# Only the coding system and decode time. Reader, server and address lines are left out on purpose.
	info = {}
	try:
		with open(ECM_FILE) as f:
			for line in f:
				k, _, v = line.partition(":")
				k = k.strip().lower()
				if k == "caid":
					info["caid"] = v.strip()
				elif k in ("ecm time", "ecmtime"):
					info["time"] = v.strip()
				elif line.startswith("====="):
					info["system"] = line.strip("= \n")
	except OSError:
		return None
	return info or None


DECODER_RATE = "/proc/stb/vmpeg/0/framerate"


def _video_rate(info):
	"""Frames per second from the box's decoder; exteplayer3 tells Enigma2 a wrong one (Trio: 100 for 50)."""
	try:
		with open(DECODER_RATE) as f:
			rate = frame_rate(int(f.read(16).strip()))
	except (OSError, ValueError):
		rate = None
	return rate or frame_rate(info.getInfo(iServiceInformation.sFrameRate))


def signal(msg):
	service = api.session.nav.getCurrentService() if api.session else None
	if not service:
		return {"playing": False}
	info = service.info()
	reply = {"playing": True, "snr": None, "snrDb": None, "agc": None, "ber": None, "video": None, "ecm": None}
	fe = service.frontendInfo()
	status = fe and fe.getFrontendStatus()
	if status:
		q = status.get("tuner_signal_quality")
		reply["snr"] = round(q * 100 / 65536) if q is not None else None
		db = status.get("tuner_signal_quality_db")
		reply["snrDb"] = round(db / 100.0, 1) if db not in (None, 0x12345678) else None
		p = status.get("tuner_signal_power")
		reply["agc"] = round(p * 100 / 65536) if p is not None else None
		reply["ber"] = status.get("tuner_bit_error_rate")
	if info:
		w, h = info.getInfo(iServiceInformation.sVideoWidth), info.getInfo(iServiceInformation.sVideoHeight)
		aspect = info.getInfo(iServiceInformation.sAspect)
		if w > 0 and h > 0:
			reply["video"] = {"width": w, "height": h,
				"wide": aspect in (3, 4, 7, 8, 0xB, 0xC, 0xF, 0x10) if aspect >= 0 else None,
				"fps": _video_rate(info)}
		if info.getInfo(iServiceInformation.sIsCrypted) == 1:
			reply["ecm"] = _ecm()
	return reply


def orbital(pos):
	"""Enigma2 keeps west positions as 3600 - x; we send them negative (192 = 19.2E, -80 = 8.0W)."""
	return pos - 3600 if pos > 1800 else pos


_sat_names = {}


def _sat_name(pos):
	"""Satellite name from the box's own satellite list, once per position."""
	if pos not in _sat_names:
		try:
			from Components.NimManager import nimmanager
			_sat_names[pos] = sat_name(nimmanager.getSatName(pos))
		except Exception:  # an older Enigma2 or no list: the line keeps the position only
			_sat_names[pos] = ""
	return _sat_names[pos]


# Setup wizard step 4 (Signal) and the infobar, read-only: the signal of the tuner the channel playing now uses.
# Polled about once a second while the step shows, so it logs nothing.
# { source: "tuner" | "internet" | "none", slot ("A"), orbpos (tenths of a degree, west negative),
#   locked, quality (0-100), snrDb, tunerType ("DVB-S"/"DVB-T"/"DVB-C"/""), frequency (MHz or null), pol ("H"/"V"/""),
#   satName ("Astra 1KR/1L/1M/1N", satellite only), symbolRate (kS/s, satellite only),
#   vpid, apid, sid (numbers or null), fps (25, 29.97 or null) }
def tuner_signal(msg):
	service = api.session.nav.getCurrentService() if api.session else None
	ref = api.session.nav.getCurrentlyPlayingServiceReference() if api.session else None
	if not service or not ref or not ref.valid():
		return {"source": "none"}
	if ref.toString().split(":")[0] in ("4097", "5001", "5002", "5003"):
		return {"source": "internet"}
	reply = {"source": "tuner", "slot": None, "orbpos": None, "locked": None, "quality": None, "snrDb": None,
		"tunerType": "", "frequency": None, "pol": ""}
	ns = ref.getUnsignedData(4)
	pos = ns >> 16
	if 0 < pos < 3600:
		reply["orbpos"] = orbital(pos)
	fe = service.frontendInfo()
	data = fe and fe.getFrontendData()
	if data and data.get("tuner_number") is not None:
		reply["slot"] = chr(ord("A") + data["tuner_number"])
	if data:
		# Read-only details for the infobar's tuner line (type, frequency in MHz, satellite polarity)
		reply["tunerType"] = tuner_kind(data.get("tuner_type"))
		reply["frequency"] = freq_mhz(data.get("frequency"))
		reply["pol"] = polarity(data.get("polarization")) if reply["tunerType"] == "DVB-S" else ""
		if reply["tunerType"] == "DVB-S":
			reply["symbolRate"] = symbol_rate(data.get("symbol_rate"))
	if reply["orbpos"] is not None:
		reply["satName"] = _sat_name(pos)
	# Channel details for the Broadcast infobar (read-only, already known to Enigma2)
	info = service.info()
	if info:
		reply["vpid"] = pid(info.getInfo(iServiceInformation.sVideoPID))
		reply["apid"] = pid(info.getInfo(iServiceInformation.sAudioPID))
		reply["sid"] = pid(info.getInfo(iServiceInformation.sSID))
		reply["fps"] = frame_rate(info.getInfo(iServiceInformation.sFrameRate))
	status = fe and fe.getFrontendStatus()
	if status:
		q = status.get("tuner_signal_quality")
		reply["quality"] = round(q * 100 / 65536) if q is not None else None
		db = status.get("tuner_signal_quality_db")
		reply["snrDb"] = round(db / 100.0, 1) if db not in (None, 0x12345678) else None
		if "tuner_locked" in status:
			reply["locked"] = bool(status["tuner_locked"])
		elif "tuner_state" in status:
			reply["locked"] = status["tuner_state"] == "LOCKED"
	return reply


def watch_service_changes(broadcast):
	# Tell signed-in clients when the channel changes, whoever changed it (us, the remote, a timer)
	def on_event(ev):
		if ev == iPlayableService.evStart:
			broadcast({"type": "event", "event": "serviceChanged"})
		tuners.on_event(ev)
	api.session.nav.event.append(on_event)


api.HANDLERS.update({"zap": zap, "signal": signal, "tunerSignal": tuner_signal})
