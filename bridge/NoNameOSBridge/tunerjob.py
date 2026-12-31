# NoNameOS bridge: borrows one tuner for one job at a time: the dish test, the signal finder or a channel scan.
# SECURITY-CRITICAL (human review; docs/DECISIONS.md "Plan for our own dish, signal finder and scan screens"). Rules:
#  - Enigma2 owns the tuners and does the tuning. A job never starts while something records or is about to, during
#    time shift or picture in picture, while another device watches over the network, in standby, or over a screen
#    of Enigma2.
#  - One way out for everything (end): Back, Save, a recording, standby, another channel started from outside, the
#    interface gone, an error, the time limit. It gives the tuner back, builds the SAVED dish setup again and plays
#    the channel from before.
#  - Enigma2 asks us before it starts a channel or a recording (its own extension lists): the job ends first, so
#    neither ever meets a borrowed tuner or a dish setup that is only being tried.
#  - Nothing is written here: a restart or a power cut in the middle needs no repair.
#  - An internet channel plays on: it needs no tuner, so it is never stopped and never opened again by us.
# A job is a generator: it yields the seconds until it wants to go on, so nothing ever waits inside Enigma2's main loop.
from time import monotonic

from enigma import eDVBResourceManager, eTimer, iFrontendInformation

from . import api
from .log import get_logger
from .tuners import is_dvb

log = get_logger("tuner")

LATER_MS = 3000
CHECK_S = 1.0   # how often a job that waits longer is looked at (a recording may come near)

_job = None     # { kind, steps, ended, until, wake }
_held = {"old": None, "stopped": False, "undo": []}
_timer = None
_later = None   # the channel from before, after a recording took the tuner


class Busy(Exception):
	"""Enigma2 gives no tuner."""


class Tuner:
	"""One borrowed tuner. close() gives it back completely: every reference to it must go, or it stays busy."""

	def __init__(self, slot):
		self.channel = eDVBResourceManager.getInstance().allocateRawChannel(slot)
		self.frontend = self.channel.getFrontend() if self.channel else None
		self.demux = None
		self.names = None   # (tsid, onid) of what is received
		if not self.frontend:
			self.channel = None
			raise Busy()
		self.channel.receivedTsidOnid.get().append(self._named)

	def _named(self, tsid, onid):
		self.names = (tsid, onid)

	def tune(self, parameters):
		self.names = None
		self.frontend.tune(parameters)

	def ask_names(self):
		self.names = None
		self.channel.requestTsidOnid()

	def reserve_demux(self):
		if self.demux is None:
			self.demux = self.channel.reserveDemux()
		return self.demux

	def state(self):
		"""{ state ("LOCKED", "TUNING", "FAILED", ...), locked, quality %, snr dB or None, strength %, errors }"""
		data = {}
		self.frontend.getFrontendStatus(data)
		locked = data.get("tuner_state") == "LOCKED"
		db = data.get("tuner_signal_quality_db")
		power = data.get("tuner_signal_power")
		if not power:   # Enigma2 hides it until there is a lock, but it helps to turn the dish
			power = self.frontend.readFrontendData(iFrontendInformation.signalPower)
		return {"state": data.get("tuner_state", ""), "locked": locked,
			"quality": _percent(data.get("tuner_signal_quality")) if locked else 0,
			"snr": round(db / 100.0, 1) if locked and isinstance(db, int) and 0 < db < 10000 else None,
			"strength": _percent(power), "errors": max(0, data.get("tuner_bit_error_rate") or 0) if locked else None}

	def close(self):
		channel, frontend = self.channel, self.frontend
		self.channel = self.frontend = None
		if channel is None:
			return
		try:
			channel.receivedTsidOnid.get().remove(self._named)
		except Exception:
			pass
		frontend.closeFrontend()


def _percent(value):
	return max(0, min(100, int(round(value * 100 / 65535.0)))) if isinstance(value, int) else 0


def kind():
	"""What runs now: "test", "finder", "scan" or ""."""
	return _job["kind"] if _job else ""


def _standby():
	from Screens import Standby
	return Standby.inStandby


def _due():
	from .power import _recording_reason
	return _recording_reason()


def refused():
	"""Why no job can start now, in one word for the UI, or ""."""
	from . import handover
	if _standby() is not None:
		return "standby"
	why = _due()
	if why:
		return why
	if handover._open is not None:
		return "busy"
	if getattr(api.session, "pipshown", False):
		return "pip"
	if api.session.nav.getClientsStreaming():
		return "streaming"
	service = api.session.nav.getCurrentService()
	shift = service and service.timeshift()
	if shift and shift.isTimeshiftEnabled():
		return "timeshift"
	return ""


def take():
	"""Live TV from a tuner stops; the channel is remembered until end(). A job that runs hands over what it holds."""
	nav = api.session.nav
	if _job is not None:
		_drop()
	elif not _held["stopped"]:
		playing = nav.getCurrentlyPlayingServiceReference()
		if playing is not None and playing.valid() and is_dvb(playing.toString()):
			_held.update(old=nav.getCurrentlyPlayingServiceOrGroup(), stopped=True)
			nav.stopService()


def begin(name, steps, ended, limit):
	"""steps: a generator. ended(why): told once, after everything has been given back; why is "done", "stop",
	"time", "error", "busy", "channel", "standby", "recording", "recording soon" or a word given to stop().
	-> "" or why it was refused."""
	global _job, _timer
	why = refused()
	if why:
		return why
	take()
	_job = {"kind": name, "steps": steps, "ended": ended, "until": monotonic() + limit, "wake": 0}
	log.info("%s starts%s", name, ", live TV stops" if _held["stopped"] else "")
	if _timer is None:
		_timer = eTimer()
		_timer.callback.append(_go_on)
	_timer.start(10, True)
	return ""


def undo_later(restore):
	"""restore() runs when the job ends, whatever ends it (the saved dish setup is built again)."""
	if restore not in _held["undo"]:
		_held["undo"].append(restore)


def _go_on():
	job = _job
	if job is None:
		return
	now = monotonic()
	why = "standby" if _standby() is not None else _due() or ("time" if now > job["until"] else "")
	if not why and now >= job["wake"]:
		try:
			job["wake"] = monotonic() + next(job["steps"])
		except StopIteration:
			why = "done"
		except Busy:
			why = "busy"
		except Exception:
			log.exception("%s failed", job["kind"])
			why = "error"
	if job is not _job:
		return   # it ended itself
	if why:
		end(why)
	else:
		_timer.start(max(10, int(min(CHECK_S, job["wake"] - monotonic()) * 1000)), True)


def _drop():
	"""The job stops where it is: its own "finally" gives the tuner back, then what it tried is undone."""
	global _job
	job, _job = _job, None
	if _timer is not None:
		_timer.stop()
	if job is not None:
		try:
			job["steps"].close()
		except Exception:
			log.exception("%s did not close cleanly", job["kind"])
	while _held["undo"]:
		try:
			_held["undo"].pop()()
		except Exception:
			log.exception("the saved tuner setup could not be built again")
	return job


def end(why, resume=True):
	"""The one way out. Safe to call at any time, also when nothing runs."""
	job = _drop()
	old, stopped = _held["old"], _held["stopped"]
	_held.update(old=None, stopped=False)
	if stopped and resume and old is not None:
		try:
			_resume(old)
		except Exception:
			log.exception("the channel from before could not be played again")
	if job is not None:
		log.info("%s ended: %s", job["kind"], why)
		job["ended"](why)


def _resume(ref):
	standby = _standby()
	if standby is not None:
		standby.standbyStopServiceTimer.stop()   # it would forget the channel again after 5 seconds
		standby.prev_running_service = ref   # Enigma2 plays it when the box wakes up
	else:
		api.session.nav.playService(ref)


def stop(why="stop"):
	"""Back, the interface gone, another screen opens."""
	if _job is not None or _held["stopped"]:
		end(why)


def _before_channel(nav, ref, *args):
	"""Enigma2 is about to start a channel that is not ours (web remote, a timer that switches over): the tuner is
	theirs, and the channel from before does not come back over it."""
	if _job is not None and (_held["stopped"] or is_dvb(ref.toString())):
		end("channel", resume=False)
	return ref


def _before_recording(nav, ref):
	"""An instant recording, or a timer added this minute: the recording gets the tuner first, the channel from
	before a little later, if Enigma2 still has a tuner for it."""
	global _later
	if _job is not None:
		old = _held["old"] if _held["stopped"] else None
		end("recording", resume=False)
		if old is not None:
			_later = eTimer()
			_later.callback.append(lambda: _play_if_quiet(old))
			_later.start(LATER_MS, True)
	return ref


def _play_if_quiet(ref):
	nav = api.session.nav
	if _job is None and nav.getCurrentlyPlayingServiceReference() is None:
		_resume(ref)


def start():
	api.free_tuner = stop
	from Navigation import Navigation
	Navigation.playServiceExtensions.insert(0, _before_channel)
	Navigation.recordServiceExtensions.insert(0, _before_recording)
