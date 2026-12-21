# SECURITY-CRITICAL (human review): the bridge plays a channel by itself once, at start.
# NoNameOS bridge: resume the last channel after a reboot (bug 7, 2026-11-24).
# Enigma2 saves its own last channel only when its own channel list zaps, never when the bridge
# zaps, and an IPTV stream is never saved anywhere with its link ("hidden stream links" rule). So the
# bridge remembers the last channel itself, per profile, in a small root-only file:
#   {"default": {"kind": "tv", "ref": "1:0:19:..."}}            satellite/cable/antenna channel
#   {"default": {"kind": "iptv", "account": 2, "key": "..."}}   IPTV app channel
# A TV reference of an internet channel from the user's own bouquets is stored hidden (safe_ref),
# so the file never holds a stream link or a login. At start, once Enigma2's infobar is up and the
# box is awake, it is played again through the same checks as a normal zap (only channels in the
# box's bouquets) or IPTV play (account exists and not expired, connection limit, channel exists).
# A removed channel or account means the bridge plays nothing (Enigma2's own start channel stays).
# The bridge never retries and never plays anything else instead.
import json
import os

from . import profiles
from .iptv_play import is_stream_ref, safe_ref
from .log import get_logger

log = get_logger("resume")

STATE_FILE = "/etc/enigma2/nonameos/last-channel.json"
DEFAULT_PROFILE = profiles.DEFAULT  # until profiles exist
MAX_KEY = 1500
WAIT_INFOBAR_TICKS = 120  # 1 s ticks: resume anyway if Enigma2's infobar never shows
SETTLE_TICKS = 2  # awake this many ticks in a row first (Enigma2 plays its own start channel)


def is_tv_ref(ref):
	"""A channel from a tuner (type 1, no file path): not a recording, a media file or a stream."""
	parts = (ref or "").split(":")
	return len(parts) > 10 and parts[0] == "1" and not parts[10] and not is_stream_ref(ref)


class LastChannel(object):
	"""The file. Written only when the value changes (flash), atomically, 0600."""

	def __init__(self, path=STATE_FILE):
		self.path = path
		self.data = self._read()

	def _read(self):
		try:
			with open(self.path, "r") as f:
				data = json.load(f)
		except (OSError, ValueError):
			return {}
		# Only well-formed profile ids (profiles.py) are kept; anything else in the file is dropped
		return {k: v for k, v in data.items() if profiles.valid(k)} if isinstance(data, dict) else {}

	def get(self, profile=DEFAULT_PROFILE):
		"""The saved entry if it is well formed, else None."""
		if not profiles.valid(profile):
			return None
		entry = self.data.get(profile)
		if not isinstance(entry, dict):
			return None
		if entry.get("kind") == "tv" and isinstance(entry.get("ref"), str) and entry["ref"] and len(entry["ref"]) <= 4096:
			return {"kind": "tv", "ref": entry["ref"]}
		account, key = entry.get("account"), entry.get("key")
		if (entry.get("kind") == "iptv" and isinstance(account, int) and not isinstance(account, bool) and account > 0
				and isinstance(key, str) and key and len(key) <= MAX_KEY):
			return {"kind": "iptv", "account": account, "key": key}
		return None

	def _set(self, profile, entry):
		if not profiles.valid(profile):
			log.warning("last channel not saved (bad profile id)")
			return
		if self.data.get(profile) == entry:
			return
		self.data[profile] = entry
		tmp = self.path + ".tmp"
		try:
			os.makedirs(os.path.dirname(self.path), mode=0o700, exist_ok=True)
			fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
			with os.fdopen(fd, "w") as f:
				json.dump(self.data, f)
			os.chmod(tmp, 0o600)
			os.replace(tmp, self.path)
		except OSError as err:
			log.warning("last channel not saved (%s)", err.__class__.__name__)

	def note_tv(self, ref, profile=DEFAULT_PROFILE):
		if isinstance(ref, str) and ref:
			self._set(profile, {"kind": "tv", "ref": safe_ref(ref)})  # never a stream link

	def note_iptv(self, account, key, profile=DEFAULT_PROFILE):
		self._set(profile, {"kind": "iptv", "account": account, "key": key})


class Resumer(object):
	"""play_tv(ref) and play_iptv(account, key) play it and return None, or a short reason why not
	(they do every check). tick() is called about once a second until it returns True.
	stop() stops what Enigma2 started by itself; it is called only when a saved channel can no longer
	play (owner 2026-11-24: then really nothing plays). With nothing saved, Enigma2 is left alone."""

	def __init__(self, last, play_tv, play_iptv, profile=DEFAULT_PROFILE, stop=None):
		self.last, self.play_tv, self.play_iptv, self.profile = last, play_tv, play_iptv, profile
		self.stop = stop
		self.pending = True
		self.ticks = 0
		self.awake = 0
		self.outcome = None

	def cancel(self, why):
		"""Someone chose a channel before the resume ran: that choice wins."""
		if self.pending:
			self.pending = False
			self.outcome = why
			log.info("last channel not resumed: %s", why)

	def tick(self, infobar_ready, in_standby, standby_coming, timer_wakeup):
		if not self.pending:
			return True
		if timer_wakeup:
			self.cancel("the box woke up for a timer")
			return True
		self.ticks += 1
		if not infobar_ready and self.ticks < WAIT_INFOBAR_TICKS:
			return False
		if in_standby or standby_coming:
			self.awake = 0  # resumed after the viewer wakes the box, not into standby
			return False
		self.awake += 1
		if self.awake < SETTLE_TICKS:
			return False
		self.resume()
		return True

	def resume(self):
		self.pending = False
		try:
			from . import bootcover
			bootcover.note("tuning")
		except Exception:
			pass
		entry = self.last.get(self.profile)
		if entry is None:
			self.outcome = "nothing saved"
			log.info("no last channel saved")
			return self.outcome
		try:
			if entry["kind"] == "tv":
				why = self.play_tv(entry["ref"])
			else:
				why = self.play_iptv(entry["account"], entry["key"])
		except Exception as err:
			why = "error (%s)" % err.__class__.__name__
		if why is None:
			self.outcome = "resumed"
			if entry["kind"] == "iptv":
				log.info("resumed the last channel: IPTV account %d", entry["account"])
			else:
				log.info("resumed the last channel: TV")
		else:
			self.outcome = why
			log.info("last channel not resumed: %s", why)
			if self.stop is not None:
				try:
					self.stop()
					log.info("stopped the channel Enigma2 started by itself: nothing plays")
				except Exception:
					log.exception("could not stop the channel Enigma2 started")
		return self.outcome


last = None
resumer = None
_timer = None


def _last():
	global last
	if last is None:
		last = LastChannel()
	return last


# --- called by the bridge when a channel is chosen -------------------------------------------------

def note_tv(ref):
	"""control.zap (the UI chose a TV channel; ref is the real one from the bouquets)."""
	if resumer is not None:
		resumer.cancel("a channel was chosen")
	_last().note_tv(ref)


def note_iptv(account, key):
	"""iptv_api.play after the stream started."""
	if resumer is not None:
		resumer.cancel("a channel was chosen")
	_last().note_iptv(account, key)


def service_started(ref):
	"""Enigma2 started a service, whoever asked (its own channel list in handover, a timer). Only tuner
	channels are noted here; streams and IPTV are noted where they are played. Nothing is noted before
	the resume ran: Enigma2's own start channel must not replace the saved one."""
	if resumer is not None and resumer.pending:
		return
	if is_tv_ref(ref):
		_last().note_tv(ref)


WAKEUP_WINDOW = 10 * 60  # s: a timer start this close to now means the box woke up for it


def real_timer_wakeup(nav, now=None):
	"""True only when Enigma2 started for a timer: the front panel's wake-up flag AND the timer start
	Enigma2 saved when it went off (Navigation.prevWakeupTime) is close to now. Enigma2 sets the box to
	wake 240 s before that start (30 s after going off when the start is nearer), so a real timer
	wake-up is always within minutes of it. The flag alone is not enough: on the GigaBlue Trio 4K it
	stays at 1 (the driver ignores Enigma2's reset), and every Enigma2 exit saves the next start (EPG
	Import's daily import, a plugin wake-up), so every restart looked like a timer wake-up and the last
	channel was never played again (29 Nov 2026). An Enigma2 without prevWakeupTime: the flag alone.
	When unsure (no answer, a clock before 2020): True, the old careful answer (play nothing)."""
	import time
	flag = getattr(nav, "wasTimerWakeup", None)
	try:
		if not (flag and flag()):
			return False
	except Exception:
		return False
	saved = getattr(nav, "prevWakeupTime", None)
	if saved is None:
		return True
	try:
		start = int(saved() or 0)
	except Exception:
		return True
	if start <= 0:
		return False  # no timer was waiting: the flag is stale
	now = time.time() if now is None else now
	if now < 1577836800:  # clock not set yet (before 2020): cannot tell
		return True
	return abs(start - now) <= WAKEUP_WINDOW


# --- on the box ------------------------------------------------------------------------------------

def start():
	global resumer, _timer
	from enigma import eTimer, iPlayableService
	import Screens.Standby
	from . import api, control, iptv_api

	nav = api.session.nav
	resumer = Resumer(_last(), control.play_last, iptv_api.play_last, stop=nav.stopService)

	def standby_coming():
		timer = getattr(nav, "standbytimer", None)  # Navigation's "start in standby" timer
		return bool(timer is not None and timer.isActive())

	def infobar_ready():
		try:
			from Screens.InfoBar import InfoBar
			return InfoBar.instance is not None
		except Exception:
			return False

	def timer_wakeup():
		return real_timer_wakeup(nav)

	def tick():
		if resumer.tick(infobar_ready(), Screens.Standby.inStandby is not None, standby_coming(), timer_wakeup()):
			_timer.stop()

	def on_event(ev):
		if ev == iPlayableService.evStart:
			ref = nav.getCurrentlyPlayingServiceReference()
			service_started(ref.toString() if ref is not None and ref.valid() else None)

	nav.event.append(on_event)
	_timer = eTimer()
	_timer.callback.append(tick)
	_timer.start(1000, False)
