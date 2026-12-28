# SECURITY-CRITICAL (human review): IPTV playback and the connection rule.
# NoNameOS bridge, IPTV app. Step 4: iptv_api registers iptvPlay/iptvStop (STRICT_OWNER) and iptvPlaying.
# Rules (DECISIONS "IPTV module"): one connection per account for the whole box, or the provider's
# max_connections; the old IPTV stream is always closed before a new one opens; only the main picture
# ("main"), never background or second streams. store.stream_target() is called only from here.
# Players (18 Dec): GStreamer first, one switch to exteplayer3 when it does not play (Player._first, _failed);
# the viewer can pick one player for everything or for one channel (Choices, Settings > IPTV playback).
# The Enigma2 service reference holds the stream link (often with the login), so it is never logged
# and must never reach the UI: safe_ref() hides it. api.current, api.channels, control.zap and
# picons use it (also for internet channels in the user's own Enigma2 bouquets).
import hashlib
import hmac
import json
import os
import re
import secrets
import time
from urllib.parse import quote, unquote

from .log import get_logger, mask

log = get_logger("iptv")

SERVICEAPP_EXTEPLAYER3 = "5002"  # ServiceApp with exteplayer3 (in our image)
GSTREAMER = "4097"  # Enigma2's own player: the first choice since 18 Dec (plays more kinds of stream, see JOURNAL)
GST, EXTE = "gst", "exte"  # the two players, as the settings and the UI name them
PLAYERS = (GST, EXTE)
MODES = ("auto", GST, EXTE)  # "auto": GStreamer first, one switch to exteplayer3
CHOICES_FILE = "iptv-player.json"
MAX_SAVED = 2000  # channels with a player kept; the oldest go first
MAX_FILE = 512 * 1024  # a bigger settings file is not ours: defaults (Codex audit 18 Dec)
MAX_KEY = 1500  # as iptv_api's channel keys
# Image safety (2026-11-24): the first beta image lacked ServiceApp, and every channel failed as 5002.
SERVICEAPP_PLUGIN = "/usr/lib/enigma2/python/Plugins/SystemPlugins/ServiceApp/serviceapp.so"
EXTEPLAYER3 = "/usr/bin/exteplayer3"
# The Player panel's "On this channel": the last events of the last channels, in memory only (gone with Enigma2)
MAX_EVENTS = 4
MAX_EVENT_CHANNELS = 30
STREAM_TYPES = ("4097", "5001", "5002", "5003")
# A stream that ends within this many seconds of its start did not really play: exteplayer3 gives up at once on
# some HLS links (pieces without a known ending, FFmpeg's extension_picky; WaterBear, 17 Dec). In "auto" it is
# opened once more with the other player, after the first one is closed: still one connection at a time.
EARLY_END_S = 5
# exteplayer3 says "started" at once, even for a server that sends nothing: an exteplayer3 stream that ends by
# itself within PROVEN_S never really played (Trio, 18 Dec: a silent server "played" 20 s, then ended).
PROVEN_S = 60
# GStreamer sends no event at all for a broken link (404, 403, junk, silent server: Trio, 18 Dec); its evStart
# comes only when the stream really plays (0.3-3.1 s on ten kinds of stream). No start after this long = it
# does not play: the switch (or the stream is closed and the UI told).
START_WAIT_S = 8
# A stream that really played and then ended by itself (the provider dropped it) is opened once more with the
# same player; after such a reconnect, the next one only once it played RECONNECT_GAP_S again (no endless loop).
RECONNECT_GAP_S = 30
# The Trio's GStreamer sends nothing at all when the provider drops a stream: the last picture just stays,
# "Playing" (18 Dec). Its video chip (HiSilicon) counts the pictures it decodes in VDEC_FILE: a counter that
# moved and then stands still STALL_S means the stream dropped (box tests 18 Dec: frozen 10-15 s after the
# server stopped or went silent; normal viewing, six channels for 10 minutes: never still more than 1.8 s).
# Boxes without that file (Broadcom: the Zero 4K, whose players do send the end) have no such check.
VDEC_FILE = "/proc/msp/vdec00"
STALL_S = 10
_PICTURES = re.compile(r"VFMW->VPSS\s+AcquireFrame\(Try/OK\)\s*:\s*\d+/(\d+)")
PURPOSES = ("main",)  # PiP would be a new purpose, counted against the limit; recordings: Player.recording


def picture_count(path=VDEC_FILE):
	"""The video chip's count of decoded pictures (HiSilicon), or None: no such file (another chip, or
	nothing decoding) or nothing readable in it. A small /proc file, read every few seconds while our
	stream plays."""
	try:
		with open(path) as f:
			text = f.read(16384)
	except (IOError, OSError, UnicodeDecodeError):
		return None
	found = _PICTURES.search(text)
	return int(found.group(1)) if found else None


def serviceapp_installed(plugin=SERVICEAPP_PLUGIN, player=EXTEPLAYER3):
	"""True when ServiceApp's player module and exteplayer3 are both on the box. Otherwise IPTV plays
	with Enigma2's own GStreamer player only (type 4097, no switch), with a warning in the log."""
	if os.path.isfile(plugin) and os.path.isfile(player):
		log.info("IPTV players: GStreamer (type %s) and ServiceApp with exteplayer3 (type %s)", GSTREAMER, SERVICEAPP_EXTEPLAYER3)
		return True
	log.warning("ServiceApp or exteplayer3 is not installed: IPTV plays with Enigma2's own GStreamer player"
		" only (type %s), without the switch to exteplayer3", GSTREAMER)
	return False


def service_ref(url, name, serviceapp=True):
	"""Enigma2 reference for a stream: '5002:0:1:0:0:0:0:0:0:0:<url with ':' as %3a>:<name>'."""
	kind = SERVICEAPP_EXTEPLAYER3 if serviceapp else GSTREAMER
	link = quote(url, safe=":/?&=%@+,;~!$'()*[]-._").replace(":", "%3a")  # Enigma2 reads %3a as ':'
	label = " ".join((name or "IPTV").replace(":", " ").split())[:200] or "IPTV"
	return "%s:0:1:0:0:0:0:0:0:0:%s:%s" % (kind, link, label)


def is_stream_ref(ref):
	parts = (ref or "").split(":")
	return len(parts) > 10 and parts[0] in STREAM_TYPES and "%3a//" in parts[10].lower()


# SECURITY-CRITICAL: the key behind hidden links. A hidden reference is "hidden-" + the first 16 hex
# characters of HMAC-SHA256(key, link): the same link always gives the same hidden reference (so the
# UI can match channels, keep Recently watched and zap), different links give different ones, and
# without the key nobody can test password guesses against it. Kept on flash 0600 next to the token,
# so hidden references stay the same after a restart.
REF_KEY_FILE = "/etc/enigma2/nonameos/iptv-refkey"
HIDDEN = "hidden-"
_ref_key = None


def _load_ref_key(path):
	try:
		with open(path, "rb") as f:
			data = f.read(64)
		if len(data) >= 32:
			return data[:32]
	except OSError:
		pass
	key = secrets.token_bytes(32)
	try:
		os.makedirs(os.path.dirname(path), mode=0o700, exist_ok=True)
		fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
		with os.fdopen(fd, "wb") as f:
			f.write(key)
		os.chmod(path, 0o600)
	except OSError:
		log.warning("hidden-link key not saved: hidden references change after a restart")
	return key


def set_ref_key(key):
	"""Tests: use this key instead of the file."""
	global _ref_key
	_ref_key = key


def _key():
	global _ref_key
	if _ref_key is None:
		_ref_key = _load_ref_key(REF_KEY_FILE)
	return _ref_key


def safe_ref(ref):
	"""The reference with its stream link replaced by a keyed fingerprint (the name stays).
	Anything that is not an internet stream (satellite, cable, bouquets) comes back unchanged."""
	if not isinstance(ref, str) or not is_stream_ref(ref):
		return ref
	parts = ref.split(":")
	digest = hmac.new(_key(), parts[10].encode("utf-8"), hashlib.sha256).hexdigest()[:16]
	parts[10] = HIDDEN + digest
	return ":".join(parts)


def is_hidden_ref(ref):
	parts = (ref or "").split(":")
	return len(parts) > 10 and parts[0] in STREAM_TYPES and parts[10].startswith(HIDDEN)


def real_ref(given, candidates):
	"""The real reference among candidates (references from the box's bouquets) that the UI means by
	`given` (a hidden reference, or any reference as it is). None when it is not among them."""
	if not isinstance(given, str) or not given:
		return None
	wanted = safe_ref(given)
	for ref in candidates:
		if ref == given or (is_stream_ref(ref) and safe_ref(ref) == wanted):
			return ref
	return None


def safe_name(ref, name):
	"""A stream's name as Enigma2 gives it: without a name in the reference, Enigma2 uses the end of
	the link (for M3U links often 'get.php?username=...&password=...'). Logins in it are masked."""
	if not isinstance(name, str) or not (is_stream_ref(ref) or is_hidden_ref(ref)):
		return name
	return mask(name)


KEEP_ASKING = object()


class PlayError(Exception):
	"""Message is safe to show and log."""


def _stream_key(ref):
	"""The fields that name a stream (type .. link) with the link decoded, so Enigma2's own way of
	writing it back (%3a or %3A, other escapes) still names the same stream. Compared, never logged."""
	parts = (ref or "").split(":")
	if len(parts) < 11:
		return None
	return ":".join(parts[:10] + [unquote(parts[10])])


class Choices(object):
	"""Settings > Channels & tuner > IPTV playback, for the whole box (the player depends on the stream and the
	box, not on who watches): mode ("auto": GStreamer first, one switch to exteplayer3; or one player for every
	channel), remember (keep a channel's player: the one the switch found, or the viewer's pick in the
	infobar's Player panel) and the saved channels {(account, key): (player, how)}, how "user" or "auto".
	Kept in flash_dir/iptv-player.json (0600). Without a folder (tests) nothing is written."""

	def __init__(self, folder=None):
		self.path = os.path.join(folder, CHOICES_FILE) if folder else None
		self.mode, self.remember, self.channels = "auto", True, {}
		if self.path:
			self._load()

	def _load(self):
		"""Anything damaged or too big: the defaults (IPTV must still play)."""
		try:
			if os.path.getsize(self.path) > MAX_FILE:
				raise ValueError("too big")
			with open(self.path, encoding="utf-8") as handle:
				saved = json.load(handle)
			rows = saved.get("channels") or []
			if not isinstance(rows, list):
				raise ValueError("channels")
			mode, remember, channels = self.mode, self.remember, {}
			if saved.get("mode") in MODES:
				mode = saved["mode"]
			if isinstance(saved.get("remember"), bool):
				remember = saved["remember"]
			for row in rows[-MAX_SAVED:]:
				if (isinstance(row, list) and len(row) == 4 and type(row[0]) is int and 0 < row[0] < 1000000
						and isinstance(row[1], str) and 0 < len(row[1]) <= MAX_KEY
						and row[2] in PLAYERS and row[3] in ("user", "auto")):
					channels[(row[0], row[1])] = (row[2], row[3])
		except FileNotFoundError:
			return
		except Exception as err:  # bad JSON, wrong types, too deep (RecursionError), unreadable
			log.warning("IPTV player settings ignored (%s)", err.__class__.__name__)
			return
		self.mode, self.remember, self.channels = mode, remember, channels

	def save(self):
		"""-> False when it could not be written (flash full): the setting holds until Enigma2 restarts."""
		if not self.path:
			return True
		try:
			fd = os.open(self.path + ".new", os.O_CREAT | os.O_WRONLY | os.O_TRUNC, 0o600)
			with os.fdopen(fd, "w", encoding="utf-8") as handle:
				json.dump({"mode": self.mode, "remember": self.remember,
					"channels": [[a, k, p, h] for (a, k), (p, h) in self.channels.items()]}, handle)
			os.replace(self.path + ".new", self.path)
		except OSError as err:
			log.warning("IPTV player settings not saved (%s)", err.__class__.__name__)
			return False
		return True

	def get(self, account, key):
		"""(player, how) saved for the channel, or None (also when remembering is off)."""
		return self.channels.get((account, key)) if self.remember else None

	def put(self, account, key, player, how):
		"""-> False when the file could not be written."""
		if not self.remember:
			return True
		self.channels.pop((account, key), None)
		if player:
			self.channels[(account, key)] = (player, how)  # newest last: the oldest go first past MAX_SAVED
			while len(self.channels) > MAX_SAVED:
				del self.channels[next(iter(self.channels))]
		return self.save()

	def forget_account(self, account):
		gone = [k for k in self.channels if k[0] == account]
		for k in gone:
			del self.channels[k]
		if gone:
			self.save()


class Player(object):
	"""nav: Enigma2's session.nav (playService, stopService, getCurrentlyPlayingServiceReference);
	make_ref: eServiceReference. Used by iptv_api (iptvPlay, iptvStop, iptvPlaying, the player settings).
	Which player opens a channel (_first): the viewer's pick for it, else the general setting; in "auto"
	GStreamer (or the player the switch found before), and one switch to the other player when the first one
	does not start: Enigma2 could not open it, it ended within EARLY_END_S, or GStreamer did not say it
	started within START_WAIT_S (it sends nothing at all on a broken link, 18 Dec). Always one connection:
	the first stream is closed before the second opens."""

	def __init__(self, store, nav, make_ref, serviceapp=True, choices=None):
		self.store, self.nav, self.make_ref, self.serviceapp = store, nav, make_ref, serviceapp
		self.choices = choices if choices is not None else Choices()
		self.slots = {}  # account -> list of purposes holding a connection
		self.current = None  # (account, key) on the main picture
		self._keys = ()  # what names our stream (holds the link): never logged or sent
		self.again = None  # (account, key, name, player, retry) waiting for its switch or its reconnect (retry:
		# the attempt being reconnected, None for the switch to the other player)
		self.attempt = None  # the stream on the main picture: {at, name, player, switch, switched, started, retry}
		# (+ pictures, still, moving: the stall check's view of the video chip, picture())
		self._viewing = None  # (account, key, player): the viewer's pick while remembering is off
		self.events = {}  # (account, key) -> [(clock time, what, player)], the last MAX_EVENTS; never a link or a name
		self.on_open = None  # called after every stream that opened (iptv_api: the start check timer)
		self.end_why = "end"  # why the last stream we closed went: "end" (it ended) or "start" (it never played)
		self.recording = lambda account: 0  # connections held by recordings (iptv_record.py): they count too

	def _limit(self, account):
		limit = self.store.login(account).get("maxConnections") or 1
		return max(1, int(limit))

	def open_count(self, account):
		return len(self.slots.get(account, []))

	def _release(self, account, purpose):
		held = self.slots.get(account, [])
		if purpose in held:
			held.remove(purpose)
		if not held:
			self.slots.pop(account, None)

	def _leaving(self, keep_viewing=False):
		"""Our stream closes. An automatic switch to exteplayer3 is kept for the channel only if it played
		PROVEN_S (it says "started" at once, even on a dead server; Codex audit 18 Dec). The viewer's pick
		with remembering off ends with the channel, except when it is opened again at once (keep_viewing)."""
		attempt = self.attempt
		if (attempt and attempt["player"] == EXTE and attempt["switched"]
				and time.monotonic() - attempt["at"] >= PROVEN_S):
			self._learnt(self.current[0], self.current[1], EXTE)
		if not keep_viewing:
			self._viewing = None

	def _note(self, account, key, what, player):
		"""One line for the Player panel's history. what: "started" (GStreamer really plays), "opened"
		(exteplayer3, which never says so), "failed" (that player did not play it), "stopped" (the stream
		dropped), "reconnected" or "lost" (the reconnect did not work)."""
		events = self.events.pop((account, key), [])
		self.events[(account, key)] = (events + [(int(time.time()), what, player)])[-MAX_EVENTS:]  # newest channel last
		while len(self.events) > MAX_EVENT_CHANNELS:
			del self.events[next(iter(self.events))]

	def forget_events(self, account):
		for found in [k for k in self.events if k[0] == account]:
			del self.events[found]

	def _forget(self, why):
		account, _ = self.current
		self._leaving()
		self.current, self._keys, self.attempt = None, (), None
		self._release(account, "main")
		log.info("account %d stream closed (%s)", account, why)

	def _playing_text(self):
		get = getattr(self.nav, "getCurrentlyPlayingServiceReference", None)
		ref = get() if get else None
		return ref.toString() if ref is not None and ref.valid() else None

	def _first(self, account, key):
		"""-> (player, switch allowed) for a channel opened by the viewer."""
		if not self.serviceapp:
			return GST, False  # exteplayer3 is not on the box
		if self._viewing and self._viewing[:2] == (account, key):
			return self._viewing[2], False
		saved = self.choices.get(account, key)
		if saved and saved[1] == "user":
			return saved[0], False
		if self.choices.mode != "auto":
			return self.choices.mode, False
		return (saved[0] if saved else GST), True

	def play(self, account, key, name="", purpose="main", _player=None, _retry=None):
		"""Refusals that are known before anything changes (main picture only, expired account, the
		provider's limit, an unknown channel) leave what plays alone; then the old IPTV stream is closed
		and the new one opened. _player: the switch's second player, or the same player for a reconnect
		(second_try); _retry: the attempt being reconnected."""
		if purpose not in PURPOSES:
			raise PlayError("only the main picture can play IPTV")
		login = self.store.login(account)  # "no such account"
		if (login.get("status") or "").strip().lower() == "expired":
			log.info("account %d: play refused, account expired", account)
			raise PlayError("account expired")
		held = self.open_count(account) - (1 if self.current and self.current[0] == account else 0)
		if held >= self._limit(account):
			log.warning("account %d: connection limit reached", account)
			raise PlayError("connection limit for this account")
		if held + self.recording(account) >= self._limit(account):
			log.info("account %d: play refused, recordings use its connections", account)
			raise PlayError("recording")
		url = self.store.stream_target(account, key)  # the only place the link is read; "no such channel"
		if _player is None:
			player, switch = self._first(account, key)
			if not (self._viewing and self._viewing[:2] == (account, key)):
				self._viewing = None  # the viewer's pick lasts while they watch that channel
		else:
			player, switch = _player, False
		if self._open(account, key, name, purpose, url, player):
			self.attempt = {"at": time.monotonic(), "name": name, "player": player, "switch": switch,
				"switched": _retry["switched"] if _retry else _player is not None, "started": False,
				"retry": _retry is not None, "since": time.monotonic() if player == EXTE else None}
			if player == EXTE:
				self._note(account, key, "reconnected" if _retry else "opened", player)
			log.info("%s account %d channel %s with %s", "reconnected" if _retry else "playing", account, key, player)
			if self.on_open:
				self.on_open()
			return {"ok": True, "account": account, "key": key, "phase": self.phase()}
		self._note(account, key, "lost" if _retry else "failed", player)
		if switch:  # Enigma2 could not open it at all: the other player at once (still one stream at a time)
			other = EXTE if player == GST else GST
			log.info("account %d channel %s: %s could not open it, switching to %s", account, key, player, other)
			return self.play(account, key, name, purpose, other)
		if _player is not None and _retry is None:
			self._learnt(account, key, None)
		raise PlayError("the stream could not be started")

	def _open(self, account, key, name, purpose, url, player):
		ref = service_ref(url, name, player == EXTE)
		self.stop(keep_viewing=True)  # close the old IPTV stream first, whatever account it was on
		self.slots.setdefault(account, []).append(purpose)
		try:
			before = self._playing_text()  # a satellite channel, or nothing
			self.nav.playService(self.make_ref(ref))
			seen = self._playing_text()  # Enigma2 plays nothing after a failed start
			# a refused zap can leave the old channel playing: never take it for ours (Codex audit 18 Dec)
			started = seen is not None and (seen != before or _stream_key(seen) == _stream_key(ref))
		except Exception as err:
			started = False
			log.warning("account %d: player error (%s)", account, err.__class__.__name__)
		if not started:
			self._release(account, purpose)
			log.warning("account %d: the stream did not start (%s)", account, player)
			return False
		self.current, self._keys = (account, key), (_stream_key(ref), _stream_key(seen))
		return True

	def _learnt(self, account, key, player):
		"""What the switch found, kept for the channel in "auto" (GStreamer, the first choice, needs nothing
		kept). Never over the viewer's own pick."""
		saved = self.choices.get(account, key)
		if saved and saved[1] == "user":
			return
		if player == EXTE:
			if saved != (EXTE, "auto"):
				self.choices.put(account, key, EXTE, "auto")
		elif saved:
			self.choices.put(account, key, None, "auto")

	def stop(self, keep_viewing=False):
		self.again = None
		if self.current is None:
			if not keep_viewing:
				self._viewing = None
			return False
		account, key = self.current
		self._leaving(keep_viewing)
		self.current, self._keys, self.attempt = None, (), None
		try:
			self.nav.stopService()
		finally:
			self._release(account, "main")
		log.info("stopped account %d channel %s", account, key)
		return True

	def service_changed(self, ref):
		"""Enigma2 plays something else now (a satellite channel, an internet channel of the user's own
		bouquets, standby): our stream is closed and its connection freed."""
		if self.current is not None and _stream_key(ref) not in self._keys:
			self._forget("channel changed")

	def started(self):
		"""Enigma2 says a service started. Only GStreamer's start means it really plays (ServiceApp says it
		at once, even for a broken link). -> (account, key) when our GStreamer stream really plays now
		(the UI shows "Playing" instead of "Starting…"), else None."""
		found = self.playing()
		if found is not None and self.attempt and self.attempt["player"] == GST and not self.attempt["started"]:
			self.attempt["started"], self.attempt["since"] = True, time.monotonic()
			self._note(found[0], found[1], "reconnected" if self.attempt["retry"] else "started", GST)
			if self.again is not None and self.again[:2] == found and self.again[4] is None:
				self.again = None  # it started in the moment before the switch: keep it
				log.info("account %d channel %s: GStreamer started after all, no switch", found[0], found[1])
			if self.attempt["switched"] and not self.attempt["retry"]:
				self._learnt(found[0], found[1], GST)
			return found
		return None

	def phase(self):
		"""For the UI, while our stream is not really playing yet: "starting" (GStreamer has not started it,
		or the switch to the other player is due) or "reconnecting" (the stream dropped and is opened once
		more). "" otherwise, and always with exteplayer3 once opened (it gives no such signal)."""
		attempt = self.attempt
		if self.current is None or not attempt:
			return ""
		if self.again is not None:
			return "reconnecting" if self.again[4] is not None else "starting"
		if attempt["player"] == GST and not attempt["started"]:
			return "reconnecting" if attempt["retry"] else "starting"
		return ""

	def _failed(self, found, why):
		"""Our stream did not really play: the switch is due (self.again, -> None) or it is closed (-> found)."""
		attempt = self.attempt
		self._note(found[0], found[1], "lost" if attempt["retry"] else "failed", attempt["player"])
		if attempt["switch"] and not attempt["switched"] and self.serviceapp:
			other = EXTE if attempt["player"] == GST else GST
			log.info("account %d channel %s: %s, switching to %s", found[0], found[1], why, other)
			self.again = found + (attempt["name"], other, None)  # it stays our one open stream until then
			return None
		if attempt["switched"] and not attempt["retry"]:
			self._learnt(found[0], found[1], None)
		log.info("account %d channel %s: %s%s", found[0], found[1], why, " after a reconnect" if attempt["retry"] else "")
		self.stop()
		self.end_why = "end" if attempt["retry"] else "start"  # a reconnect that failed: it did play before
		return found

	def ended(self):
		"""Enigma2 says the service playing reached its end. If that is our stream (the provider dropped
		it), it is closed, so no player is left trying again in the background, and its connection is
		freed. -> (account, key) of the stream that ended, or None (something else ended, or the switch or a
		reconnect is due: self.again is set and the caller calls second_try() a moment later)."""
		found = self.playing()
		if found is None or self.again is not None:
			return None  # not ours, or the same end told twice
		attempt = self.attempt
		elapsed = time.monotonic() - attempt["at"]
		if elapsed < EARLY_END_S:
			return self._failed(found, "ended at once")
		never = not attempt["started"] if attempt["player"] == GST else elapsed < PROVEN_S
		if not never and (not attempt["retry"] or elapsed >= RECONNECT_GAP_S):
			# it really played, then the provider dropped it: once more with the same player, a moment later
			# (iptv_api's timer); it stays our one open stream until then, and play() closes it first
			log.info("account %d channel %s: the stream dropped, reconnecting once", found[0], found[1])
			self._note(found[0], found[1], "stopped", attempt["player"])
			self.again = found + (attempt["name"], attempt["player"], attempt)
			return None
		self._note(found[0], found[1], "failed" if never and not attempt["retry"] else "stopped", attempt["player"])
		if (never and not attempt["retry"] and attempt["player"] == EXTE
				and self.choices.get(found[0], found[1]) == (EXTE, "auto")):
			self.choices.put(found[0], found[1], None, "auto")  # the switch found nothing: GStreamer first again
		log.info("account %d channel %s: the stream ended by itself%s", found[0], found[1], " (it never played)" if never else "")
		self.stop()
		self.end_why = "start" if never and not attempt["retry"] else "end"
		return found

	def picture(self, count, held=False):
		"""iptv_api's stall timer (boxes with VDEC_FILE), every few seconds while our stream plays: count =
		the video chip's picture counter (None: not readable). Once it moved, a counter that stood still
		STALL_S means the stream dropped without a word (the Trio's GStreamer sends no end): the stream is
		opened once more with the same player, as after an end (ended()). held: an Enigma2 screen is open
		over our UI, the picture is not judged then. -> (account, key) when the stream is closed, else None
		(also when the reconnect is due: self.again is set and the caller calls second_try() a moment later)."""
		attempt = self.attempt
		if self.current is None or not attempt or self.again is not None:
			return None
		if attempt["player"] == GST and not attempt["started"]:
			return None  # not playing yet: the start check's job
		now = time.monotonic()
		last = attempt.get("pictures")
		if count is None or held or count != last:
			if count is not None and last is not None and count != last:
				attempt["moving"] = True  # real pictures from this stream: it played
			attempt["pictures"], attempt["still"] = count, now
			return None
		if not attempt.get("moving") or now - attempt["still"] < STALL_S:
			return None
		found = self.playing()
		if found is None:
			return None
		if not attempt["retry"] or now - attempt["at"] >= RECONNECT_GAP_S:
			log.info("account %d channel %s: the picture stood still %d s, reconnecting once", found[0], found[1], STALL_S)
			self._note(found[0], found[1], "stopped", attempt["player"])
			self.again = found + (attempt["name"], attempt["player"], attempt)
			return None
		log.info("account %d channel %s: the picture stood still %d s after a reconnect", found[0], found[1], STALL_S)
		self._note(found[0], found[1], "stopped", attempt["player"])
		self.stop()
		self.end_why = "end"
		return found

	def start_check(self):
		"""START_WAIT_S after a GStreamer stream opened (iptv_api's timer): no start yet means it is not
		going to play. -> as ended()."""
		found = self.playing()
		attempt = self.attempt
		if (found is None or self.again is not None or attempt["player"] != GST or attempt["started"]
				or time.monotonic() - attempt["at"] < START_WAIT_S - 0.5):
			return None
		return self._failed(found, "GStreamer did not start it in %d s" % START_WAIT_S)

	def second_try(self):
		"""Opens the stream again: with the other player (the switch) or the same one (a reconnect); play()
		closes the first one. Nothing when the viewer chose something else meanwhile. -> (account, key) when
		that failed too."""
		again, self.again = self.again, None
		if again is None or self.playing() != again[:2]:
			return None
		try:
			self.play(again[0], again[1], again[2], "main", again[3], again[4])
		except Exception as err:  # PlayError, or the store's "no such channel" after a refresh
			log.warning("account %d: no %s (%s)", again[0], "reconnect" if again[4] else "second try",
				err if isinstance(err, PlayError) else err.__class__.__name__)
			self.stop()
			self.end_why = "end" if again[4] else "start"
			return again[:2]
		return None  # exteplayer3 is kept for the channel only once it played PROVEN_S (_leaving)

	def playing(self, ref=KEEP_ASKING):
		"""(account, key) of our stream if Enigma2 still plays it, else None. ref: what Enigma2 plays
		(asked from nav when not given)."""
		if self.current is None:
			return None
		self.service_changed(self._playing_text() if ref is KEEP_ASKING else ref)
		return self.current

	# --- Settings > IPTV playback and the infobar's Player panel ---------------------------------------

	def status(self):
		"""For the UI: the general setting, how many channels have a player kept, and the channel playing
		({account, key, player, switched, choice, seconds, events}: choice is the viewer's pick, "" for the
		general one; seconds it has played since its start or reconnect, None while it does not play yet;
		events: the last ones on this channel, newest first, {at, what, player} as in _note())."""
		reply = {"mode": self.choices.mode, "remember": self.choices.remember, "saved": len(self.choices.channels),
			"exteplayer3": bool(self.serviceapp), "channel": None}
		found = self.current
		if found is not None and self.attempt:
			since = self.attempt["since"] if self.again is None else None
			reply["channel"] = {"account": found[0], "key": found[1], "player": self.attempt["player"],
				"switched": self.attempt["switched"], "choice": self._choice(found[0], found[1]),
				"seconds": None if since is None else int(time.monotonic() - since),
				"events": [{"at": at, "what": what, "player": player}
					for at, what, player in reversed(self.events.get(found, []))]}
		return reply

	def _choice(self, account, key):
		"""The viewer's pick for the channel, "" for the general setting."""
		if self._viewing and self._viewing[:2] == (account, key):
			return self._viewing[2]
		saved = self.choices.get(account, key)
		return saved[0] if saved and saved[1] == "user" else ""

	def set_general(self, mode, remember):
		if mode not in MODES or not isinstance(remember, bool):
			raise PlayError("bad player setting")
		self.choices.mode, self.choices.remember = mode, remember
		log.info("IPTV player: %s, remember per channel %s", mode, "on" if remember else "off")
		if not self.choices.save():
			raise PlayError("the setting could not be saved")

	def set_channel(self, account, key, player):
		"""The viewer's pick for one channel ("" = the general setting again). Kept when remembering is
		on, else only while they watch it. The channel playing is opened again with it at once."""
		if player and player not in PLAYERS:
			raise PlayError("bad player")
		if player == EXTE and not self.serviceapp:
			raise PlayError("exteplayer3 is not installed")
		changed = self._choice(account, key) != player  # OK pressed twice: nothing to open again
		saved = True
		if self.choices.remember:
			self._viewing = None
			saved = self.choices.put(account, key, player or None, "user")
		else:
			self._viewing = (account, key, player) if player else None
		log.info("account %d channel %s: player %s", account, key, player or "from the general setting")
		# only the channel Enigma2 really plays now (the viewer may have zapped meanwhile; Codex audit 18 Dec)
		if changed and self.playing() == (account, key) and self.attempt:
			self.play(account, key, self.attempt["name"])
		if not saved:
			raise PlayError("the setting could not be saved")

	def reset_all(self):
		self.choices.channels.clear()
		self._viewing = None
		if not self.choices.save():
			raise PlayError("the setting could not be saved")
		log.info("IPTV player: every channel back to the general setting")
