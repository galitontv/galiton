# NoNameOS bridge: why a TV channel does not come ("No free tuner: Channel A is being recorded.").
# Enigma2 decides about its tuners; this file only asks it, and passes on the reason it gives when a channel fails
# (evTuneFailed). Without it a zap was answered "ok" and the viewer sat before a black picture.
#  - A recording is named only when it is certain: it is the only thing besides live TV that uses a tuner.
#  - A zap that would only stop the picture is refused before anything is closed, so the old channel stays.
from enigma import eDVBServicePMTHandler, eServiceCenter, eServiceReference, iPlayableService, iServiceInformation

from . import api
from .iptv_play import is_stream_ref, safe_name
from .log import get_logger

log = get_logger("tuners")

MAX_SHOWN = 3
PREPARED, RUNNING = 1, 2   # Enigma2's timer.TimerEntry states

_broadcast = None
_problem = None   # what the viewer is told now: { why, channel, recordings }
_playing = None   # the channel Enigma2 started last (its own reference is gone after a failure)


def _why(state):
	"""Enigma2's reason in one word for the UI, or None when it is none of these."""
	pmt = eDVBServicePMTHandler
	return {pmt.eventNoResources: "noTuner", pmt.eventMisconfiguration: "notSetUp", pmt.eventTuneFailed: "noSignal",
		pmt.eventNoPAT: "noData", pmt.eventNoPMT: "noData", pmt.eventNoPATEntry: "gone"}.get(state)


def _name(ref):
	"""The channel's name as it may be shown (never a link)."""
	try:
		info = eServiceCenter.getInstance().info(ref)
		return safe_name(ref.toString(), info and info.getName(ref) or "") or ""
	except Exception:
		return ""


def is_dvb(text):
	"""A channel that needs a tuner."""
	return text.startswith("1:") and not is_stream_ref(text) and "/" not in ":".join(text.split(":")[10:11])


def _holding():
	"""The recordings that hold a tuner now, and whether nothing else besides live TV can hold one."""
	nav = api.session.nav
	engine = getattr(nav, "RecordTimer", None)
	busy = [t for t in (engine.timer_list if engine else []) if t.state in (PREPARED, RUNNING) and getattr(t, "record_service", None)]
	held = [t for t in busy if is_dvb(t.service_ref.ref.toString())]
	alone = len(nav.getRecordings() or []) <= len(busy) and not getattr(api.session, "pipshown", False)
	if alone:
		try:   # someone watches a channel of this box over the network
			from enigma import eStreamServer
			alone = not eStreamServer.getInstance().getConnectedClients()
		except Exception:
			pass
	return held, alone


def _family(ref):
	"""Satellite, cable or terrestrial; None for a group of alternatives, which may mix them."""
	if ref.flags & eServiceReference.isGroup:
		return None
	position = ref.getUnsignedData(4) >> 16
	return position if position in (0xEEEE, 0xFFFF) else "satellite"


def recordings_in_the_way(ref):
	"""[{ channel, name }] of the recordings that hold the tuners `ref` needs; empty when that is not certain."""
	try:
		held, alone = _holding()
		kinds = {_family(t.service_ref.ref) for t in held} | {_family(ref)}
		if not alone or len(kinds - {None}) > 1:
			return []
		found = []
		for timer in held[:MAX_SHOWN]:
			ref = timer.service_ref.ref.toString()
			found.append({"channel": safe_name(ref, timer.service_ref.getServiceName() or "") or "", "name": str(timer.name or "")[:200]})
		return found
	except Exception:
		log.exception("the recordings on the tuners could not be read")
		return []


def _receivable(ref):
	"""Could a tuner of this box receive it at all? (False: the tuner is not set up; Enigma2 says that itself)"""
	from Components.NimManager import nimmanager
	position = ref.getUnsignedData(4) >> 16
	if position == 0xEEEE:
		return bool(nimmanager.hasNimType("DVB-T"))
	if position == 0xFFFF:
		return bool(nimmanager.hasNimType("DVB-C"))
	return bool(nimmanager.getNimListForSat(position))


def blocked(ref):
	"""Before a zap: { why, channel, recordings } when recordings leave no tuner for `ref`, else None.
	Asks only while something plays: with nothing on the screen there is no picture to keep. In doubt the zap goes
	ahead, and a failure is told then."""
	nav = api.session.nav
	try:
		live = nav.getCurrentlyPlayingServiceReference()
		if live is None or not live.valid() or not is_dvb(ref.toString()) or not _holding()[0]:
			return None
		from Components.config import config
		if config.usage.remote_fallback_enabled.value:
			return None   # another box may lend its tuner
		service = nav.getCurrentService()
		shift = service and service.timeshift()
		if shift and shift.isTimeshiftEnabled():
			return None   # Enigma2 counts the live channel twice then
		if ref.flags & eServiceReference.isGroup:
			from enigma import getBestPlayableServiceReference
			free = getBestPlayableServiceReference(ref, live) or not getBestPlayableServiceReference(ref, eServiceReference(), True)
		else:
			info = eServiceCenter.getInstance().info(ref)
			free = not info or info.isPlayable(ref, live) or not _receivable(ref)
		if free:
			return None
		log.info("no free tuner: the channel playing stays")
		return {"why": "noTuner", "channel": _name(ref), "recordings": recordings_in_the_way(ref)}
	except Exception:
		log.exception("the free tuners could not be checked")
		return None


# ---- After a zap ----
def problem():
	return _problem


def _tell(new):
	global _problem
	if new == _problem:
		return
	_problem = new
	if new:
		log.info("a channel does not come: %s", new["why"])
	if _broadcast:
		_broadcast({"type": "event", "event": "tuneProblem", "problem": new})


def failed_silently(ref):
	"""zap: alternatives without a free tuner stop the picture without any event."""
	now = api.session.nav.getCurrentlyPlayingServiceReference()
	if ref.flags & eServiceReference.isGroup and now is None and _problem is None:
		global _playing
		_playing = ref
		_tell({"why": "noTuner", "channel": _name(ref), "recordings": recordings_in_the_way(ref)})


def on_event(ev):
	"""Every event of the service that plays."""
	global _playing
	if ev == iPlayableService.evStart:
		nav = api.session.nav
		_playing = nav.getCurrentlyPlayingServiceReference()
		_tell(None)
	elif ev == iPlayableService.evTuneFailed:
		why = _why(_state())
		if why:
			_tell({"why": why, "channel": _name(_playing) if _playing else "", "recordings": recordings_in_the_way(_playing) if why == "noTuner" and _playing else []})
	elif _problem is not None and (ev in (iPlayableService.evEnd, iPlayableService.evTunedIn)
			or ev == iPlayableService.evUpdatedInfo and _why(_state()) is None):
		_tell(None)


def _state():
	service = api.session.nav.getCurrentService()
	info = service and service.info()
	return info.getInfo(iServiceInformation.sDVBState) if info else None


def _timer_changed(entry, *args):
	"""A recording has ended while its tuner was missed: the channel the viewer wanted is tried again. Anything
	else that played since then has cleared the problem."""
	if _problem is None or _problem["why"] != "noTuner" or _playing is None or entry.justplay or entry.state in (PREPARED, RUNNING):
		return
	if not is_dvb(entry.service_ref.ref.toString()):
		return   # an internet channel held no tuner
	log.info("a recording has ended: trying the channel again")
	api.session.nav.playService(_playing, forceRestart=True)


def start(broadcast):
	global _broadcast
	_broadcast = broadcast
	api.tune_problem = problem
	engine = getattr(api.session.nav, "RecordTimer", None)
	if engine is not None and _timer_changed not in engine.on_state_change:
		engine.on_state_change.append(_timer_changed)
