# SECURITY-CRITICAL (human review): IPTV account storage (provider logins).
# NoNameOS bridge, IPTV app. Three SQLite files on one connection:
#   accounts file  FLASH_DIR/iptv.db        always on flash (folder 0700, file 0600): accounts with
#                  their logins, plus per-profile choices (visible groups, favorites, hidden channels)
#   M3U lists      FLASH_DIR/iptv-m3u.db    groups and channels of M3U accounts (their stream links often
#                  hold the login)
#   Xtream lists   FLASH_DIR/iptv-lists.db  groups and channels of Xtream accounts (no login in them) and
#                  every account's guide
# Everything stays in the box's own memory, never on a USB stick or hard disk (owner, 29 Nov: a pulled
# stick broke the guide); each lists file has a size limit (size_limit).
# Rules: passwords and stream links never leave this module except through stream_target() (play
# time, bridge only) and are never logged; deleted logins are overwritten on disk (secure_delete);
# removing an account removes all its data in one transaction; Enigma2 bouquets and epg.dat are
# never touched. Plain Python, no Enigma2 imports.
import bisect
import hashlib
import os
import shutil
import sqlite3
import threading
import time
import unicodedata
from array import array
from urllib.parse import parse_qsl, unquote, urlsplit

from . import iptv_fetch, iptv_xtream, profiles
from .iptv_m3u import MAX_NAME, STREAM_SCHEMES, _clean
from .log import get_logger

log = get_logger("iptv")

FLASH_DIR = "/etc/enigma2/nonameos/iptv"
ACCOUNTS_FILE = "iptv.db"
LISTS_FILE = "iptv-lists.db"  # Xtream lists and every account's guide
M3U_FILE = "iptv-m3u.db"  # M3U lists
MEDIA_ROOT = "/media"  # the user's own M3U or guide file on a stick may be read at a refresh
LIST_LIMIT = 150 * 1024 * 1024  # the most each lists file, and the guide being built, may grow to
LIST_FLOOR = 20 * 1024 * 1024  # always allowed, also on a box with little memory left
FREE_RESERVE = 500 * 1024 * 1024  # box memory left free
# SECURITY-CRITICAL (owner review 29 Nov 2026): never taken, not even by LIST_FLOOR. A full flash stops
# Enigma2 saving its settings and channel lists (they can come back empty). Three files (Xtream lists,
# M3U lists, the guide being built) each get a limit, so a box with less than 3 x 20 MB free could
# otherwise be filled to zero by one refresh.
HARD_RESERVE = 64 * 1024 * 1024
LIMITED_FILES = 3  # LISTS_FILE, M3U_FILE and STAGE_FILE, each with its own size_limit()
MAX_ACCOUNTS = 20
MAX_CONNECTIONS = 10  # what the user may say for a playlist
MAX_LOGIN = 200
MAX_SOURCE = 2048
DEFAULT_PROFILE = profiles.DEFAULT
KINDS = ("m3u", "xtream")


def connections(kind, reported, own):
	"""SECURITY-CRITICAL: how many streams of one account may be open together, watching and recording: what the
	provider reports, or less when the user says so. A playlist reports nothing: 1, or the user's own number."""
	if kind == "xtream":
		return max(1, min(reported or 1, own or reported or 1))
	return max(1, min(own or reported or 1, MAX_CONNECTIONS))


class StoreError(Exception):
	"""Message is safe to show and log: never contains a login or link."""


def _private_dir(path):
	os.makedirs(path, mode=0o700, exist_ok=True)
	try:
		os.chmod(path, 0o700)
	except OSError:
		pass


def _private_file(path):
	# Create it 0600 before SQLite opens it, so it is never readable by others, even for a moment.
	os.close(os.open(path, os.O_CREAT | os.O_RDWR, 0o600))
	try:
		os.chmod(path, 0o600)
	except OSError:
		pass


def size_limit(path, free_bytes=None):
	"""The most the database file at path may grow to: LIST_LIMIT, less when that would leave under
	FREE_RESERVE of the box's memory free, at least LIST_FLOOR, but never into the last HARD_RESERVE
	(then the file may not grow at all: the refresh fails with "too large for the box memory" and the
	old list stays). Free space unknown: LIST_FLOOR."""
	free_bytes = free_bytes or (lambda p: shutil.disk_usage(p).free)
	try:
		own = os.path.getsize(path)
	except OSError:
		own = 0
	try:
		free = free_bytes(os.path.dirname(path))
	except OSError:
		return LIST_FLOOR
	wanted = max(LIST_FLOOR, min(LIST_LIMIT, own + free - FREE_RESERVE))
	# each of the three files a third of the room above HARD_RESERVE, so together they never reach it
	return max(0, min(wanted, own + (free - HARD_RESERVE) // LIMITED_FILES))


# Search (the UI's Search screen): the same rules as Backend::searchKey in the UI, so IPTV channels are
# found like satellite ones: capitals, accents and Arabic vowel marks ignored, Arabic letter forms unified.
_ARABIC_FORMS = {0x0623: 0x0627, 0x0625: 0x0627, 0x0622: 0x0627, 0x0671: 0x0627,  # alef forms -> ا
	0x0629: 0x0647, 0x0649: 0x064A}  # ة -> ه, ى -> ي
MAX_SEARCH_RESULTS = 100
MAX_FAVORITES = 200
MAX_QUERY = 100
MAX_RECENT = 12  # Home's Recently watched keeps 12 channels (Session.qml)


def fingerprint(account_id, key):
	"""Home's Recently watched saves channels only as fingerprints: the first 16 hex characters of
	SHA-256 of the UI's reference "iptv:<account>:<key>" (Backend::channelKey in the UI). Keys are
	Xtream stream ids or M3U tvg-id + name, never a link or a login."""
	return hashlib.sha256(("iptv:%d:%s" % (account_id, key)).encode("utf-8")).hexdigest()[:16]


def valid_fingerprint(text):
	return isinstance(text, str) and len(text) == 16 and all(c in "0123456789abcdef" for c in text)


def search_key(text):
	out = []
	for ch in unicodedata.normalize("NFKD", text or "").casefold():
		if ch == "ـ" or unicodedata.category(ch) == "Mn":  # Arabic tatweel, accents and vowel marks
			continue
		out.append(chr(_ARABIC_FORMS.get(ord(ch), ord(ch))))
	return " ".join("".join(out).split())


def _word_start(key, at):
	"""Qt's rule: a word starts at `at` when the character before it is not a letter or digit."""
	return at > 0 and not key[at - 1].isalnum()


def _profile(profile):
	"""SECURITY-CRITICAL: only a well-formed profile id (profiles.py) reaches the database."""
	profile = DEFAULT_PROFILE if profile is None else profile
	if not profiles.valid(profile):
		raise StoreError("bad profile")
	return profile


def _channel_keys(kind, channels):
	"""Stable keys so favorites and hidden channels survive a list refresh."""
	seen, keys = {}, []
	for ch in channels:
		if kind == "xtream":
			base = "x%d" % ch["streamId"]
		elif ch.get("name") or ch.get("tvgId"):
			base = "%s|%s" % (ch.get("tvgId", ""), ch.get("name", ""))
		else:
			# no name, no tvg-id: can never get guide data, so this key never leaves the flash file
			base = "u" + hashlib.sha1(ch.get("url", "").encode("utf-8")).hexdigest()[:16]
		count = seen.get(base, 0) + 1
		seen[base] = count
		keys.append(base if count == 1 else "%s#%d" % (base, count))
	return keys


_SCHEMA_MAIN = """
CREATE TABLE IF NOT EXISTS accounts (
	id INTEGER PRIMARY KEY, name TEXT NOT NULL, kind TEXT NOT NULL,
	server TEXT, username TEXT, password TEXT, source TEXT,
	max_connections INTEGER NOT NULL DEFAULT 1, created INTEGER, refreshed INTEGER,
	status TEXT NOT NULL DEFAULT '', epg_url TEXT NOT NULL DEFAULT '', epg_source TEXT, guide_days INTEGER,
	insecure INTEGER NOT NULL DEFAULT 0, own_connections INTEGER);
CREATE TABLE IF NOT EXISTS guide_matches (
	account_id INTEGER NOT NULL, channel_key TEXT NOT NULL, guide_id TEXT NOT NULL,
	PRIMARY KEY (account_id, channel_key));
CREATE TABLE IF NOT EXISTS profile_groups (
	profile TEXT NOT NULL, account_id INTEGER NOT NULL, group_name TEXT NOT NULL, visible INTEGER NOT NULL,
	PRIMARY KEY (profile, account_id, group_name));
CREATE TABLE IF NOT EXISTS favorites (
	profile TEXT NOT NULL, account_id INTEGER NOT NULL, channel_key TEXT NOT NULL, added INTEGER,
	PRIMARY KEY (profile, account_id, channel_key));
CREATE TABLE IF NOT EXISTS hidden_channels (
	profile TEXT NOT NULL, account_id INTEGER NOT NULL, channel_key TEXT NOT NULL,
	PRIMARY KEY (profile, account_id, channel_key));
"""
# Same tables in both lists files; {s} is the schema name ("lists" or "m3u"), never user input.
_SCHEMA_LISTS = """
CREATE TABLE IF NOT EXISTS {s}.groups (
	account_id INTEGER NOT NULL, position INTEGER NOT NULL, name TEXT NOT NULL,
	PRIMARY KEY (account_id, name));
CREATE TABLE IF NOT EXISTS {s}.channels (
	account_id INTEGER NOT NULL, key TEXT NOT NULL, position INTEGER NOT NULL, name TEXT NOT NULL,
	tvg_id TEXT NOT NULL, tvg_name TEXT NOT NULL, logo TEXT NOT NULL, group_name TEXT NOT NULL,
	url TEXT, stream_id INTEGER, search TEXT NOT NULL DEFAULT '', PRIMARY KEY (account_id, key));
CREATE INDEX IF NOT EXISTS {s}.channels_group ON channels (account_id, group_name, position);
"""
# Guide (programmes) for every account lives in the Xtream lists file: it has
# no logins in it, only channel keys built from tvg-id and name, times and titles.
_SCHEMA_EPG = """
CREATE TABLE IF NOT EXISTS lists.epg (
	account_id INTEGER NOT NULL, channel_key TEXT NOT NULL, start INTEGER NOT NULL, stop INTEGER NOT NULL,
	title TEXT NOT NULL, descr TEXT NOT NULL);
CREATE INDEX IF NOT EXISTS lists.epg_channel ON epg (account_id, channel_key, start);
CREATE TABLE IF NOT EXISTS lists.epg_channels (
	account_id INTEGER NOT NULL, guide_id TEXT NOT NULL, name TEXT NOT NULL, search TEXT NOT NULL,
	source TEXT NOT NULL DEFAULT '', refs TEXT NOT NULL DEFAULT '', PRIMARY KEY (account_id, guide_id));
CREATE TABLE IF NOT EXISTS lists.e2_guide (
	account_id INTEGER NOT NULL, channel_key TEXT NOT NULL, refs TEXT NOT NULL, how TEXT NOT NULL,
	PRIMARY KEY (account_id, channel_key));
"""
# Enigma2's own guide (iptv_e2guide.py): epg_channels rows with source "enigma2" are its guide channels
# offered in "Match guide" (refs: their service codes, space-separated); e2_guide holds the automatic
# matches of channels the provider's guide left empty. Only service codes and names, no logins.
SOURCE_ENIGMA2 = "enigma2"
_SCHEMA_STAGE = """
CREATE TABLE epg (channel_key TEXT NOT NULL, start INTEGER NOT NULL, stop INTEGER NOT NULL,
	title TEXT NOT NULL, descr TEXT NOT NULL, UNIQUE (channel_key, start));
"""
STAGE_FILE = "iptv-guide-new.db"
GUIDE_DAYS = 3  # days of guide kept
MAX_ASKED_DAYS = 7  # an older UI may still ask for up to this many; GUIDE_DAYS is what is kept
MAX_PROGRAMMES = 500  # per programmes() call
MAX_GUIDE_CHANNELS = 50000  # guide channel names kept per account (for matching by hand)
MAX_GUIDE_ID = 500
E2_PREFIX = "enigma2:"  # = iptv_e2guide.PREFIX (kept here so the store needs no import of it)
_PROFILE_TABLES = ("profile_groups", "favorites", "hidden_channels")
SCHEMAS = ("lists", "m3u")


def _schema_for(kind):
	return "m3u" if kind == "m3u" else "lists"


class Store(object):
	def __init__(self, flash_dir=FLASH_DIR, lists_dir=None, flash_limit=None, busy_ms=5000, free_bytes=None):
		"""busy_ms: how long SQLite waits for another connection (the refresh worker) before
		"database is locked". Enigma2's main loop uses a short wait, the worker a long one.
		lists_dir: where the Xtream lists and guides go (flash_dir; tests may separate them).
		flash_limit: a fixed size limit instead of size_limit() (tests)."""
		lists_dir = lists_dir or flash_dir
		self.flash_dir, self.lists_dir, self.flash_limit = flash_dir, lists_dir, flash_limit
		self.free_bytes = free_bytes
		self._lock = threading.RLock()
		_private_dir(flash_dir)
		_private_dir(lists_dir)
		main_path = os.path.join(flash_dir, ACCOUNTS_FILE)
		self.lists_path = os.path.join(lists_dir, LISTS_FILE)
		self.m3u_path = os.path.join(flash_dir, M3U_FILE)
		_private_file(main_path)
		self._db = sqlite3.connect(main_path, timeout=busy_ms / 1000.0, isolation_level=None, check_same_thread=False)
		self._db.execute("PRAGMA main.secure_delete = ON")  # overwrite removed logins on disk
		self._db.executescript(_SCHEMA_MAIN)
		columns = [row[1] for row in self._db.execute("PRAGMA main.table_info(accounts)")]
		if "guide_days" not in columns:
			self._db.execute("ALTER TABLE accounts ADD COLUMN guide_days INTEGER")  # files from bridge 0.22
		if "insecure" not in columns:
			self._db.execute("ALTER TABLE accounts ADD COLUMN insecure INTEGER NOT NULL DEFAULT 0")  # files from bridge 0.46
		if "own_connections" not in columns:
			self._db.execute("ALTER TABLE accounts ADD COLUMN own_connections INTEGER")  # files from bridge 0.75
		self._attach("lists", self.lists_path)
		self._attach("m3u", self.m3u_path)
		self._db.executescript(_SCHEMA_EPG)
		columns = [row[1] for row in self._db.execute("PRAGMA lists.table_info(epg_channels)")]
		for column in ("source", "refs"):  # files from bridge 0.33 and older
			if column not in columns:
				self._db.execute("ALTER TABLE lists.epg_channels ADD COLUMN %s TEXT NOT NULL DEFAULT ''" % column)
		self.guide_days = GUIDE_DAYS
		limits = []
		for schema, path in (("lists", self.lists_path), ("m3u", self.m3u_path)):
			page = self._db.execute("PRAGMA %s.page_size" % schema).fetchone()[0]
			limits.append(self._limit(path))
			self._db.execute("PRAGMA %s.max_page_count = %d" % (schema, max(16, limits[-1] // page)))
		log.info("store open: lists in the box's memory, limits %d and %d MB", limits[0] >> 20, limits[1] >> 20)

	def _limit(self, path):
		return self.flash_limit or size_limit(path, self.free_bytes)

	def _attach(self, schema, path):
		_private_file(path)
		try:
			self._db.execute("ATTACH DATABASE ? AS %s" % schema, (path,))
			self._db.execute("PRAGMA %s.secure_delete = ON" % schema)
			self._db.executescript(_SCHEMA_LISTS.format(s=schema))
		except sqlite3.DatabaseError:
			# Lists can be downloaded again; logins are in the accounts file and are kept.
			log.warning("%s lists file damaged, starting a new one", schema)
			try:
				self._db.execute("DETACH DATABASE %s" % schema)
			except sqlite3.DatabaseError:
				pass
			os.replace(path, path + ".broken")
			_private_file(path)
			self._db.execute("ATTACH DATABASE ? AS %s" % schema, (path,))
			self._db.execute("PRAGMA %s.secure_delete = ON" % schema)
			self._db.executescript(_SCHEMA_LISTS.format(s=schema))
		self._add_search_column(schema)

	def _add_search_column(self, schema):
		"""Lists saved before search existed (bridge 0.22): add the column and fill it once."""
		columns = [row[1] for row in self._db.execute("PRAGMA %s.table_info(channels)" % schema)]
		if "search" in columns:
			return
		self._db.execute("ALTER TABLE %s.channels ADD COLUMN search TEXT NOT NULL DEFAULT ''" % schema)
		rows = self._db.execute("SELECT rowid, name FROM %s.channels" % schema).fetchall()
		self._db.execute("BEGIN")
		self._db.executemany("UPDATE %s.channels SET search = ? WHERE rowid = ?" % schema,
			[(search_key(name), rowid) for rowid, name in rows])
		self._db.execute("COMMIT")
		log.info("%s lists: search filled for %d channels", schema, len(rows))

	def _schema(self, account_id):
		"""(kind, schema): which lists file holds this account's channels."""
		with self._lock:
			row = self._db.execute("SELECT kind FROM accounts WHERE id = ?", (account_id,)).fetchone()
		if not row:
			raise StoreError("no such account")
		return row[0], _schema_for(row[0])

	def close(self):
		with self._lock:
			self._db.close()

	def _tx(self):
		return _Transaction(self._db, self._lock)

	# --- accounts ------------------------------------------------------------------------------

	@staticmethod
	def _check_source(text, what):
		"""An http(s) link (not pointing at the box) or a file on USB/HDD; None when empty."""
		text = (text or "").strip()
		if not text:
			return None
		if len(text) > MAX_SOURCE:
			raise StoreError("%s too long" % what)
		if text.startswith(MEDIA_ROOT + "/"):
			return text
		try:
			iptv_fetch.check_url(text, resolve=False)  # names are checked again before each download
		except iptv_fetch.FetchError as err:
			raise StoreError("%s: %s" % (what, err))
		return text

	def add_account(self, name, kind, server=None, username=None, password=None, source=None, epg=None, insecure=False):
		name = _clean(name or "", 60)
		if not name:
			raise StoreError("account name missing")
		if kind not in KINDS:
			raise StoreError("unknown account type")
		epg = self._check_source(epg, "guide link")
		if kind == "xtream":
			try:
				server = iptv_xtream.normalize_server(server)
				iptv_fetch.check_url(server + "/", resolve=False)
			except ValueError as err:
				raise StoreError(str(err))
			except iptv_fetch.FetchError as err:
				raise StoreError("server: %s" % err)
			username, password = (username or "").strip(), password or ""
			if not username or not password:
				raise StoreError("user and password needed")
			if len(username) > MAX_LOGIN or len(password) > MAX_LOGIN:
				raise StoreError("user or password too long")
			source = None
		else:
			if not (source or "").strip():
				raise StoreError("M3U link or file needed")
			source = self._check_source(source, "M3U")
			server = username = password = None
		with self._tx() as db:
			if db.execute("SELECT COUNT(*) FROM accounts").fetchone()[0] >= MAX_ACCOUNTS:
				raise StoreError("too many accounts")
			# twice the same subscription would count its connections twice (SECURITY-CRITICAL: the connection rule)
			if db.execute("SELECT 1 FROM accounts WHERE kind = ? AND server IS ? AND username IS ? AND password IS ? AND source IS ?",
					(kind, server, username, password, source)).fetchone():
				raise StoreError("account already there")
			cur = db.execute("INSERT INTO accounts (name, kind, server, username, password, source, epg_source, created,"
				" insecure) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)", (name, kind, server, username, password, source, epg,
				int(time.time()), 1 if insecure else 0))
			account_id = cur.lastrowid
		log.info("account %d added (%s%s)", account_id, kind, ", certificate not checked" if insecure else "")
		return account_id

	def accounts(self):
		"""For the UI: no password, no M3U link, no stream links."""
		with self._lock:
			rows = self._db.execute("SELECT id, name, kind, server, password, source, max_connections, created,"
				" refreshed, status, COALESCE(epg_source, '') || epg_url, epg_source IS NOT NULL AND epg_source != '',"
				" guide_days, insecure, own_connections FROM accounts ORDER BY id").fetchall()
			counts = dict((r[0], r[1:]) for r in self._db.execute(
				"SELECT account_id, COUNT(*), COUNT(DISTINCT group_name) FROM lists.channels GROUP BY account_id"
				" UNION ALL SELECT account_id, COUNT(*), COUNT(DISTINCT group_name) FROM m3u.channels GROUP BY account_id"))
		result = []
		for (aid, name, kind, server, password, source, max_cons, created, refreshed, status, epg, own_epg, days, insecure, own) in rows:
			channels, groups = counts.get(aid, (0, 0))
			result.append({
				"id": aid, "name": name, "kind": kind,
				"server": server if kind == "xtream" else None,  # normalized: never holds a login
				"hasPassword": bool(password),
				"source": None if kind == "xtream" else ("file" if source.startswith(MEDIA_ROOT + "/") else "link"),
				# maxConnections: what counts (watching and recording together); connectionsMax: what the user may choose
				"maxConnections": connections(kind, max_cons, own),
				"connectionsMax": max(1, max_cons) if kind == "xtream" else MAX_CONNECTIONS,
				"created": created, "refreshed": refreshed,
				"status": status, "hasEpgLink": bool(epg), "channels": channels, "groups": groups,
				"needsRefresh": channels == 0,
				# the user's own guide link is never sent back, only whether there is one
				"hasOwnGuideLink": bool(own_epg), "guideDays": min(days or self.guide_days, self.guide_days),
				"guideDaysMax": self.guide_days,
				"insecure": bool(insecure),
			})
		return result

	def login(self, account_id):
		"""Bridge only (refresh, playback): the account's secrets. Never send this to the UI or a log."""
		with self._lock:
			row = self._db.execute("SELECT kind, server, username, password, source, epg_source, epg_url, max_connections,"
				" status, insecure, own_connections FROM accounts WHERE id = ?", (account_id,)).fetchone()
		if not row:
			raise StoreError("no such account")
		info = dict(zip(("kind", "server", "username", "password", "source", "epgSource", "epgUrl", "maxConnections",
			"status", "insecure", "own"), row))
		info["maxConnections"] = connections(info["kind"], info["maxConnections"], info.pop("own"))
		info["insecure"] = bool(info["insecure"])
		return info

	def account_created(self, account_id):
		"""When the account was added, None when it is not there: a removed account's number can be given again."""
		with self._lock:
			row = self._db.execute("SELECT created FROM accounts WHERE id = ?", (account_id,)).fetchone()
		return (row[0] or 0) if row else None

	def account_of_link(self, link):
		"""Bridge only: the account a stream link belongs to (it uses one of its connections), or None. By the login in
		it on the same server; a playlist without one in its address: by the exact link. Never log the link."""
		try:
			parts = urlsplit(link)
			host = (parts.hostname or "").lower()
		except ValueError:
			return None
		if not host:
			return None
		words = set(unquote(p) for p in parts.path.split("/")) | set(v for _, v in parse_qsl(parts.query))
		with self._lock:
			rows = self._db.execute("SELECT id, kind, server, username, password, source FROM accounts ORDER BY id").fetchall()
		for account_id, kind, server, user, password, source in rows:
			try:
				home = urlsplit(server if kind == "xtream" else source)
				if (home.hostname or "").lower() != host:
					continue
			except ValueError:
				continue
			if kind == "m3u":
				query = dict(parse_qsl(home.query))
				user, password = query.get("username"), query.get("password")
			if user and password and user in words and password in words:
				return account_id
		with self._lock:
			row = self._db.execute("SELECT account_id FROM m3u.channels WHERE url = ? ORDER BY account_id LIMIT 1", (link,)).fetchone()
		return row[0] if row else None

	def set_connections(self, account_id, number):
		"""SECURITY-CRITICAL: the user's own number of connections, never more than an Xtream provider reports."""
		with self._tx() as db:
			self._check_account(db, account_id)
			kind, reported = db.execute("SELECT kind, max_connections FROM accounts WHERE id = ?", (account_id,)).fetchone()
			if not 1 <= number <= (max(1, reported) if kind == "xtream" else MAX_CONNECTIONS):
				raise StoreError("bad number of connections")
			own = None if kind == "xtream" and number >= reported else number   # follows the provider then
			db.execute("UPDATE accounts SET own_connections = ? WHERE id = ?", (own, account_id))
		log.info("account %d: up to %d connections", account_id, number)

	def lower_connections(self, account_id, reported):
		"""The provider allows fewer than it said at the last refresh: from now on. -> True when that changed what counts.
		More is only taken over by a refresh."""
		before = self.login(account_id)["maxConnections"]
		with self._tx() as db:
			db.execute("UPDATE accounts SET max_connections = ? WHERE id = ? AND kind = 'xtream' AND max_connections > ?",
				(reported, account_id, reported))
		return self.login(account_id)["maxConnections"] < before

	def remove_account(self, account_id):
		with self._tx() as db:
			if not db.execute("DELETE FROM accounts WHERE id = ?", (account_id,)).rowcount:
				raise StoreError("no such account")
			for table in _PROFILE_TABLES:
				db.execute("DELETE FROM %s WHERE account_id = ?" % table, (account_id,))
			for schema in SCHEMAS:  # both files, whatever the kind: nothing may stay behind
				db.execute("DELETE FROM %s.groups WHERE account_id = ?" % schema, (account_id,))
				db.execute("DELETE FROM %s.channels WHERE account_id = ?" % schema, (account_id,))
			db.execute("DELETE FROM lists.epg WHERE account_id = ?", (account_id,))
			db.execute("DELETE FROM lists.epg_channels WHERE account_id = ?", (account_id,))
			db.execute("DELETE FROM lists.e2_guide WHERE account_id = ?", (account_id,))
			db.execute("DELETE FROM guide_matches WHERE account_id = ?", (account_id,))
		with self._lock:
			for schema in SCHEMAS:
				pages, free = (self._db.execute("PRAGMA %s.%s" % (schema, p)).fetchone()[0]
					for p in ("page_count", "freelist_count"))
				if free * 4 > pages:
					self._db.execute("VACUUM %s" % schema)  # give the space back (matters most on flash)
		log.info("account %d removed with all its data", account_id)

	# --- lists ---------------------------------------------------------------------------------

	def replace_list(self, account_id, groups, channels, status="", epg_url="", max_connections=None):
		"""Swap an account's whole list in one step; on any failure the old list stays."""
		started = time.time()
		kind, s = self._schema(account_id)
		order = []
		for name in list(groups or []) + [c.get("group", "") for c in channels]:
			if name not in order:
				order.append(name)
		keys = _channel_keys(kind, channels)
		ch_rows = [(account_id, key, pos, c.get("name", ""), c.get("tvgId", ""), c.get("tvgName", ""),
			c.get("logo", ""), c.get("group", ""),
			c.get("url") if kind == "m3u" else None, c.get("streamId") if kind == "xtream" else None,
			search_key(c.get("name", "")))
			for pos, (key, c) in enumerate(zip(keys, channels))]
		try:
			with self._tx() as db:
				db.execute("DELETE FROM %s.groups WHERE account_id = ?" % s, (account_id,))
				db.execute("DELETE FROM %s.channels WHERE account_id = ?" % s, (account_id,))
				db.executemany("INSERT INTO %s.groups (account_id, position, name) VALUES (?, ?, ?)" % s,
					[(account_id, pos, name) for pos, name in enumerate(order)])
				db.executemany("INSERT INTO %s.channels (account_id, key, position, name, tvg_id, tvg_name, logo,"
					" group_name, url, stream_id, search) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)" % s, ch_rows)
				db.execute("UPDATE accounts SET refreshed = ?, status = ?, epg_url = ?,"
					" max_connections = COALESCE(?, max_connections) WHERE id = ?",
					(int(time.time()), _clean(status or "", 40), epg_url or "", max_connections, account_id))
		except sqlite3.OperationalError as err:
			if "full" in str(err).lower():
				log.warning("account %d: list too large for flash (%d channels)", account_id, len(channels))
				raise StoreError("list too large for the box memory")
			raise
		log.info("account %d refreshed: %d channels, %d groups, %.2f s", account_id, len(ch_rows), len(order),
			time.time() - started)
		return {"channels": len(ch_rows), "groups": len(order)}

	def groups(self, account_id, profile=DEFAULT_PROFILE):
		profile = _profile(profile)
		_, s = self._schema(account_id)
		with self._lock:
			rows = self._db.execute(
				("SELECT g.name, (SELECT COUNT(*) FROM {s}.channels c WHERE c.account_id = g.account_id"
				" AND c.group_name = g.name), COALESCE(p.visible, 1) FROM {s}.groups g").format(s=s) +
				" LEFT JOIN profile_groups p ON p.profile = ? AND p.account_id = g.account_id AND p.group_name = g.name"
				" WHERE g.account_id = ? ORDER BY g.position", (profile, account_id)).fetchall()
		return [{"name": n, "channels": c, "visible": bool(v)} for n, c, v in rows]

	def channels(self, account_id, group=None, profile=DEFAULT_PROFILE, include_hidden=False, offset=0, limit=500, only=None):
		"""For the UI: names, logos, ids; never the stream link. only: None, "favorites" or "hidden"."""
		if only not in (None, "favorites", "hidden", "noguide"):
			raise StoreError("bad filter")
		profile = _profile(profile)
		_, s = self._schema(account_id)
		sql = ("SELECT c.key, c.name, c.tvg_id, c.tvg_name, c.logo, c.group_name,"
			" f.channel_key IS NOT NULL, h.channel_key IS NOT NULL, COALESCE(m.guide_id, ''), COALESCE(gc.name, '')"
			" FROM %s.channels c" % s +
			" LEFT JOIN favorites f ON f.profile = ? AND f.account_id = c.account_id AND f.channel_key = c.key"
			" LEFT JOIN hidden_channels h ON h.profile = ? AND h.account_id = c.account_id AND h.channel_key = c.key"
			" LEFT JOIN guide_matches m ON m.account_id = c.account_id AND m.channel_key = c.key"
			" LEFT JOIN lists.epg_channels gc ON gc.account_id = c.account_id AND gc.guide_id = m.guide_id"
			" WHERE c.account_id = ?")
		args = [profile, profile, account_id]
		if group is not None:
			sql += " AND c.group_name = ?"
			args.append(group)
		if only == "favorites":
			sql += " AND f.channel_key IS NOT NULL"
		if only == "noguide":  # "Match guide": no programmes, or matched by hand (so it can be undone)
			sql += (" AND (m.guide_id IS NOT NULL OR (NOT EXISTS (SELECT 1 FROM lists.epg e"
				" WHERE e.account_id = c.account_id AND e.channel_key = c.key) AND NOT EXISTS (SELECT 1"
				" FROM lists.e2_guide x WHERE x.account_id = c.account_id AND x.channel_key = c.key)))")
		if only == "hidden":
			sql += " AND h.channel_key IS NOT NULL"
		elif not include_hidden:
			sql += " AND h.channel_key IS NULL"  # a hidden favourite stays hidden
		sql += " ORDER BY c.position LIMIT ? OFFSET ?"
		args += [max(1, min(int(limit), 5000)), max(0, int(offset))]
		with self._lock:
			rows = self._db.execute(sql, args).fetchall()
		result = []
		for k, n, t, tn, lg, g, f, h, match, match_name in rows:
			row = {"key": k, "name": n, "tvgId": t, "tvgName": tn, "logo": lg, "group": g,
				"favorite": bool(f), "hidden": bool(h)}
			if only == "noguide":
				row.update(guideMatch=match, guideName=match_name)
			result.append(row)
		return result

	def channel_info(self, account_id, key):
		"""For the UI and the player's name: one channel's {key, name, logo, group, tvgId}, or None.
		Never the stream link."""
		_, s = self._schema(account_id)
		with self._lock:
			row = self._db.execute("SELECT key, name, logo, group_name, tvg_id FROM %s.channels"
				" WHERE account_id = ? AND key = ?" % s, (account_id, key)).fetchone()
		return dict(zip(("key", "name", "logo", "group", "tvgId"), row)) if row else None

	def channel_rows(self, account_id, keys):
		"""(key, tvg_id, name, tvg_name) of these channels (picon lookup). Never the stream link."""
		_, s = self._schema(account_id)
		keys = [k for k in keys if isinstance(k, str)][:500]
		if not keys:
			return []
		with self._lock:
			return self._db.execute("SELECT key, tvg_id, name, tvg_name FROM %s.channels WHERE account_id = ?"
				" AND key IN (%s)" % (s, ",".join("?" * len(keys))), [account_id] + keys).fetchall()

	def search(self, query, profile=DEFAULT_PROFILE, limit=50):
		"""For the UI's Search: channels of every account whose name contains the query (search_key
		rules), best first: the name starts with it, a word starts with it, then anywhere; then by
		account and list order. Hidden channels are left out. -> (results, more). Each result:
		{account, key, name, logo, group, groupIndex (its row in its group, hidden channels not
		counted, so the channel list can open right on it)}. Never a stream link."""
		profile = _profile(profile)
		q = search_key(str(query or "")[:MAX_QUERY])
		limit = max(1, min(int(limit), MAX_SEARCH_RESULTS))
		if not q:
			return [], False
		found = []
		with self._lock:
			for s in SCHEMAS:
				rows = self._db.execute(
					("SELECT c.account_id, c.key, c.name, c.logo, c.group_name, c.position, c.search,"
					" CASE WHEN instr(c.search, ?1) = 1 THEN 1 WHEN instr(' ' || c.search, ' ' || ?1) > 0 THEN 2"
					" ELSE 3 END AS rank FROM {s}.channels c JOIN accounts a ON a.id = c.account_id"
					" WHERE instr(c.search, ?1) > 0 AND NOT EXISTS (SELECT 1 FROM hidden_channels h"
					" WHERE h.profile = ?2 AND h.account_id = c.account_id AND h.channel_key = c.key)"
					" ORDER BY rank, c.account_id, c.position LIMIT ?3").format(s=s), (q, profile, limit + 1)).fetchall()
				found.extend(rows)
		ranked = []
		for account, key, name, logo, group, position, skey, _ in found:
			at = skey.find(q)
			rank = 1 if at == 0 else 2 if _word_start(skey, at) else 3
			ranked.append((rank, account, position, key, name, logo, group))
		ranked.sort(key=lambda r: r[:3])
		more = len(ranked) > limit
		results = []
		with self._lock:
			for rank, account, position, key, name, logo, group in ranked[:limit]:
				results.append({"account": account, "key": key, "name": name, "logo": logo, "group": group,
					"groupIndex": self._row_in_group(account, group, position, profile)})
		return results, more

	def _row_in_group(self, account, group, position, profile):
		"""The channel's row in its group as the channel list shows it (hidden channels not counted).
		Caller holds the lock."""
		_, s = self._schema(account)
		before = self._db.execute(
			"SELECT COUNT(*) FROM %s.channels WHERE account_id = ? AND group_name = ? AND position < ?" % s,
			(account, group, position)).fetchone()[0]
		hidden = self._db.execute(
			"SELECT COUNT(*) FROM hidden_channels h JOIN %s.channels c ON c.account_id = h.account_id"
			" AND c.key = h.channel_key WHERE h.profile = ? AND h.account_id = ? AND c.group_name = ?"
			" AND c.position < ?" % s, (profile, account, group, position)).fetchone()[0]
		return before - hidden

	def group_index(self, account_id, key, profile=DEFAULT_PROFILE):
		"""Bug 5: the channel's row in its group (as in search results), so the channel list can open
		right on the channel playing. None when the channel is not in the list."""
		profile = _profile(profile)
		_, s = self._schema(account_id)
		with self._lock:
			row = self._db.execute("SELECT group_name, position FROM %s.channels WHERE account_id = ? AND key = ?" % s,
				(account_id, key)).fetchone()
			if not row:
				return None
			return self._row_in_group(account_id, row[0], row[1], profile)

	def stream_target(self, account_id, key):
		"""Bridge only, at play time (step 2+): the link Enigma2 should play. Never log or return to the UI."""
		_, s = self._schema(account_id)
		with self._lock:
			row = self._db.execute(
				"SELECT a.kind, a.server, a.username, a.password, c.url, c.stream_id FROM %s.channels c"
				" JOIN accounts a ON a.id = c.account_id WHERE c.account_id = ? AND c.key = ?" % s,
				(account_id, key)).fetchone()
		if not row:
			raise StoreError("no such channel")
		kind, server, user, password, url, stream_id = row
		if kind == "xtream":
			return iptv_xtream.stream_url(server, user, password, stream_id)
		if not url or not url.lower().startswith(STREAM_SCHEMES):
			raise StoreError("channel has no playable link")
		return url

	# --- guide ---------------------------------------------------------------------------------

	def guide_channels(self, account_id):
		"""(key, tvg_id, name, tvg_name) of channels that can get guide data (bridge only, for matching)."""
		_, s = self._schema(account_id)
		with self._lock:
			return self._db.execute("SELECT key, tvg_id, name, tvg_name FROM %s.channels WHERE account_id = ?"
				" AND (tvg_id != '' OR name != '' OR tvg_name != '')" % s, (account_id,)).fetchall()

	def replace_epg(self, account_id, rows):
		"""rows: iterable of (key, start, stop, title, desc), e.g. iptv_epg.read_guide while it downloads.
		Built in a staging file first (the main files stay readable meanwhile), duplicates dropped and
		overlaps trimmed there, then swapped in one short transaction. On any failure the old guide stays."""
		started = time.time()
		self._schema(account_id)
		stage_path = os.path.join(self.lists_dir, STAGE_FILE)
		if os.path.exists(stage_path):
			os.remove(stage_path)
		_private_file(stage_path)
		stage = sqlite3.connect(stage_path, isolation_level=None)
		try:
			try:
				page = stage.execute("PRAGMA page_size").fetchone()[0]
				stage.execute("PRAGMA max_page_count = %d" % max(16, self._limit(stage_path) // page))
				stage.execute("PRAGMA journal_mode = OFF")  # throw-away file: no journal needed
				stage.executescript(_SCHEMA_STAGE)
				stage.execute("BEGIN")
				batch = []
				for row in rows:
					batch.append(row)
					if len(batch) >= 5000:
						stage.executemany("INSERT OR IGNORE INTO epg VALUES (?, ?, ?, ?, ?)", batch)
						batch = []
				stage.executemany("INSERT OR IGNORE INTO epg VALUES (?, ?, ?, ?, ?)", batch)
				# overlaps: a programme ends where the next one on the same channel starts
				stage.execute("UPDATE epg SET stop = (SELECT MIN(n.start) FROM epg n WHERE n.channel_key = epg.channel_key"
					" AND n.start > epg.start) WHERE stop > (SELECT MIN(n.start) FROM epg n"
					" WHERE n.channel_key = epg.channel_key AND n.start > epg.start)")
				stage.execute("COMMIT")
				count = stage.execute("SELECT COUNT(*) FROM epg").fetchone()[0]
			finally:
				stage.close()
			with self._lock:
				self._db.execute("ATTACH DATABASE ? AS stage", (stage_path,))
				try:
					with self._tx() as db:
						db.execute("DELETE FROM lists.epg WHERE account_id = ?", (account_id,))
						db.execute("INSERT INTO lists.epg (account_id, channel_key, start, stop, title, descr)"
							" SELECT ?, channel_key, start, stop, title, descr FROM stage.epg ORDER BY channel_key, start",
							(account_id,))
				finally:
					self._db.execute("DETACH DATABASE stage")
		except sqlite3.OperationalError as err:
			if "full" in str(err).lower():
				log.warning("account %d: guide too large for flash", account_id)
				raise StoreError("guide too large for the box memory")
			raise
		finally:
			try:
				os.remove(stage_path)
			except OSError:
				pass
		log.info("account %d guide saved: %d programmes, %.2f s", account_id, count, time.time() - started)
		return count

	def programmes(self, account_id, key, start, end):
		"""For the UI: one channel's programmes overlapping start .. end."""
		with self._lock:
			rows = self._db.execute("SELECT start, stop, title, descr FROM lists.epg WHERE account_id = ?"
				" AND channel_key = ? AND start < ? AND stop > ? ORDER BY start LIMIT ?",
				(account_id, key, int(end), int(start), MAX_PROGRAMMES)).fetchall()
		return [{"start": a, "stop": b, "title": t, "desc": d} for a, b, t, d in rows]

	def account_guide_days(self, account_id):
		"""Days of guide kept for this account: its own choice, at most what the storage allows."""
		with self._lock:
			row = self._db.execute("SELECT guide_days FROM accounts WHERE id = ?", (account_id,)).fetchone()
		if not row:
			raise StoreError("no such account")
		return min(row[0] or self.guide_days, self.guide_days)

	KEEP = object()

	def set_account_insecure(self, account_id, insecure):
		"""Accept the provider's certificate as it is (True) or check it (False), from the next refresh."""
		with self._tx() as db:
			self._check_account(db, account_id)
			db.execute("UPDATE accounts SET insecure = ? WHERE id = ?", (1 if insecure else 0, account_id))
		log.info("account %d: certificate %s", account_id, "not checked" if insecure else "checked")

	def set_account_guide(self, account_id, epg=KEEP, days=None):
		"""The user's own guide link (None or "" removes it; KEEP leaves it) and guide days (1-7, of which
		GUIDE_DAYS are kept; None leaves them). The new link is used from the next refresh."""
		if epg is not Store.KEEP:
			epg = self._check_source(epg, "guide link")
		if days is not None and not 1 <= int(days) <= MAX_ASKED_DAYS:
			raise StoreError("bad guide days")
		with self._tx() as db:
			self._check_account(db, account_id)
			if epg is not Store.KEEP:
				db.execute("UPDATE accounts SET epg_source = ? WHERE id = ?", (epg, account_id))
			if days is not None:
				db.execute("UPDATE accounts SET guide_days = ? WHERE id = ?", (int(days), account_id))
		log.info("account %d guide settings changed%s%s", account_id,
			"" if epg is Store.KEEP else (": own guide link set" if epg else ": own guide link removed"),
			"" if days is None else ", %d days" % int(days))

	def guide_matches(self, account_id):
		"""{channel key: guide channel id} matched by hand (shared by the box, not per profile)."""
		with self._lock:
			return dict(self._db.execute("SELECT channel_key, guide_id FROM guide_matches WHERE account_id = ?",
				(account_id,)).fetchall())

	def set_guide_match(self, account_id, key, guide_id):
		"""Match a channel to a guide channel by hand ("" or None removes the match). Used at the next
		guide refresh. The guide channel must be one the last guide download named."""
		_, s = self._schema(account_id)
		key = str(key or "")
		guide_id = str(guide_id or "")
		if len(guide_id) > MAX_GUIDE_ID:
			raise StoreError("bad guide channel")
		with self._tx() as db:
			if not db.execute("SELECT 1 FROM %s.channels WHERE account_id = ? AND key = ?" % s, (account_id, key)).fetchone():
				raise StoreError("no such channel")
			if not guide_id:
				db.execute("DELETE FROM guide_matches WHERE account_id = ? AND channel_key = ?", (account_id, key))
			else:
				if not db.execute("SELECT 1 FROM lists.epg_channels WHERE account_id = ? AND guide_id = ?",
						(account_id, guide_id)).fetchone():
					raise StoreError("unknown guide channel")
				db.execute("INSERT OR REPLACE INTO guide_matches (account_id, channel_key, guide_id) VALUES (?, ?, ?)",
					(account_id, key, guide_id))
		log.info("account %d: guide match %s", account_id, "set" if guide_id else "removed")

	def replace_guide_channels(self, account_id, channels):
		"""channels: {guide id: display name} from the last guide download (kept for matching by hand).
		Enigma2's guide channels (replace_e2_guide) stay; a provider id that looks like one is left out."""
		rows = [(account_id, gid[:MAX_GUIDE_ID], _clean(name or gid, MAX_NAME), search_key("%s %s" % (name, gid)))
			for gid, name in list(channels.items())[:MAX_GUIDE_CHANNELS] if gid and not gid.startswith(E2_PREFIX)]
		with self._tx() as db:
			db.execute("DELETE FROM lists.epg_channels WHERE account_id = ? AND source = ''", (account_id,))
			db.executemany("INSERT OR IGNORE INTO lists.epg_channels (account_id, guide_id, name, search)"
				" VALUES (?, ?, ?, ?)", rows)
		return len(rows)

	def replace_e2_guide(self, account_id, matches, entries):
		"""Enigma2's own guide for one account, swapped in one step. matches: [(channel key, [codes], how)]
		(automatic matches); entries: {guide id: (name, [codes])} offered in "Match guide"."""
		self._schema(account_id)
		match_rows = [(account_id, key, " ".join(codes[:5]), how) for key, codes, how in matches if codes]
		entry_rows = [(account_id, gid[:MAX_GUIDE_ID], _clean(name or gid, MAX_NAME), search_key(name or gid),
			SOURCE_ENIGMA2, " ".join(codes[:5])) for gid, (name, codes) in list(entries.items())[:MAX_GUIDE_CHANNELS]
			if gid.startswith(E2_PREFIX) and codes]
		with self._tx() as db:
			self._check_account(db, account_id)
			db.execute("DELETE FROM lists.e2_guide WHERE account_id = ?", (account_id,))
			db.execute("DELETE FROM lists.epg_channels WHERE account_id = ? AND source = ?", (account_id, SOURCE_ENIGMA2))
			db.executemany("INSERT OR IGNORE INTO lists.e2_guide (account_id, channel_key, refs, how) VALUES (?, ?, ?, ?)",
				match_rows)
			db.executemany("INSERT OR IGNORE INTO lists.epg_channels (account_id, guide_id, name, search, source, refs)"
				" VALUES (?, ?, ?, ?, ?, ?)", entry_rows)
		return len(match_rows)

	def keys_with_programmes(self, account_id):
		"""Channel keys the provider's guide gave programmes to (bridge only, for matching)."""
		with self._lock:
			return set(r[0] for r in self._db.execute("SELECT DISTINCT channel_key FROM lists.epg WHERE account_id = ?",
				(account_id,)))

	def e2_refs(self, account_id, keys):
		"""{channel key: ([codes], by hand)} of these channels that take Enigma2's guide: a match by hand to
		one of its guide channels, else an automatic match (only while no match by hand to a provider's
		guide channel exists)."""
		keys = [k for k in keys if isinstance(k, str)][:500]
		if not keys:
			return {}
		marks = ",".join("?" * len(keys))
		with self._lock:
			manual = self._db.execute("SELECT m.channel_key, COALESCE(gc.refs, ''), COALESCE(gc.source, '')"
				" FROM guide_matches m LEFT JOIN lists.epg_channels gc ON gc.account_id = m.account_id"
				" AND gc.guide_id = m.guide_id WHERE m.account_id = ? AND m.channel_key IN (%s)" % marks,
				[account_id] + keys).fetchall()
			auto = self._db.execute("SELECT channel_key, refs FROM lists.e2_guide WHERE account_id = ?"
				" AND channel_key IN (%s)" % marks, [account_id] + keys).fetchall()
		found, hand = {}, set()
		for key, refs, source in manual:
			hand.add(key)
			if source == SOURCE_ENIGMA2 and refs:
				found[key] = (refs.split(), True)
		for key, refs in auto:
			if key not in hand and refs:
				found[key] = (refs.split(), False)
		return found

	def e2_codes(self):
		"""Over all accounts: ([[codes]] of the channels that take Enigma2's guide, automatic or by hand, and
		[[codes]] EPG Import had programmes for at the last match)."""
		with self._lock:
			rows = self._db.execute("SELECT refs FROM lists.e2_guide UNION SELECT gc.refs FROM guide_matches m"
				" JOIN lists.epg_channels gc ON gc.account_id = m.account_id AND gc.guide_id = m.guide_id"
				" WHERE gc.source = ?", (SOURCE_ENIGMA2,)).fetchall()
			# "enigma2:1:0:..." is a channel by its name (tuner, lists), everything else an EPG Import id
			filled = self._db.execute("SELECT DISTINCT refs FROM lists.epg_channels WHERE source = ?"
				" AND guide_id NOT LIKE ?", (SOURCE_ENIGMA2, E2_PREFIX + "1:0:%")).fetchall()
		return [r.split() for (r,) in rows if r], [r.split() for (r,) in filled if r]

	def guide_channel_list(self, account_id, query="", offset=0, limit=100):
		"""For "Match guide": the guide's channels by name, optionally containing query. -> (rows, total)"""
		self._schema(account_id)
		q = search_key(str(query or "")[:MAX_QUERY])
		where, args = "account_id = ?", [account_id]
		if q:
			where += " AND instr(search, ?) > 0"
			args.append(q)
		with self._lock:
			total = self._db.execute("SELECT COUNT(*) FROM lists.epg_channels WHERE " + where, args).fetchone()[0]
			rows = self._db.execute("SELECT guide_id, name, source FROM lists.epg_channels WHERE " + where +
				" ORDER BY name COLLATE NOCASE, guide_id LIMIT ? OFFSET ?",
				args + [max(1, min(int(limit), 100)), max(0, int(offset))]).fetchall()
		return [dict({"id": g, "name": n}, **({"source": src} if src else {})) for g, n, src in rows], total

	def guide_count(self, account_id):
		with self._lock:
			return self._db.execute("SELECT COUNT(*) FROM lists.epg WHERE account_id = ?", (account_id,)).fetchone()[0]

	# --- per-profile choices -------------------------------------------------------------------

	def _check_account(self, db, account_id):
		if not db.execute("SELECT 1 FROM accounts WHERE id = ?", (account_id,)).fetchone():
			raise StoreError("no such account")

	def set_group_visible(self, account_id, group, visible, profile=DEFAULT_PROFILE):
		profile = _profile(profile)
		with self._tx() as db:
			self._check_account(db, account_id)
			db.execute("INSERT OR REPLACE INTO profile_groups (profile, account_id, group_name, visible)"
				" VALUES (?, ?, ?, ?)", (profile, account_id, _clean(group or "", MAX_NAME), 1 if visible else 0))

	def set_favorite(self, account_id, key, on, profile=DEFAULT_PROFILE):
		self._set_mark("favorites", account_id, key, on, profile)

	def set_hidden(self, account_id, key, on, profile=DEFAULT_PROFILE):
		self._set_mark("hidden_channels", account_id, key, on, profile)

	def _set_mark(self, table, account_id, key, on, profile):
		profile = _profile(profile)
		key = str(key or "")[:2 * MAX_NAME + 1100]
		with self._tx() as db:
			self._check_account(db, account_id)
			if on and table == "favorites":
				db.execute("INSERT OR IGNORE INTO favorites (profile, account_id, channel_key, added) VALUES (?, ?, ?, ?)",
					(profile, account_id, key, int(time.time())))
			elif on:
				db.execute("INSERT OR IGNORE INTO hidden_channels (profile, account_id, channel_key) VALUES (?, ?, ?)",
					(profile, account_id, key))
			else:
				db.execute("DELETE FROM %s WHERE profile = ? AND account_id = ? AND channel_key = ?" % table,
					(profile, account_id, key))

	def favorites(self, profile=DEFAULT_PROFILE, limit=MAX_FAVORITES):
		"""Favorites of one profile across accounts that still exist in the current lists, oldest first
		(Home's "IPTV favourites" row). Hidden channels are left out: a hidden favourite stays hidden."""
		profile = _profile(profile)
		limit = max(1, min(int(limit), MAX_FAVORITES))
		part = ("SELECT f.account_id, c.key, c.name, c.logo, c.group_name, c.tvg_id, f.added, f.rowid AS seq"
			" FROM favorites f JOIN {s}.channels c ON c.account_id = f.account_id AND c.key = f.channel_key"
			" WHERE f.profile = ?1 AND NOT EXISTS (SELECT 1 FROM hidden_channels h WHERE h.profile = ?1"
			" AND h.account_id = f.account_id AND h.channel_key = f.channel_key)")
		with self._lock:
			rows = self._db.execute("SELECT * FROM (" + part.format(s="lists") + " UNION ALL " + part.format(s="m3u") +
				") ORDER BY added, seq LIMIT ?2", (profile, limit)).fetchall()
		return [{"account": a, "key": k, "name": n, "logo": lg, "group": g, "tvgId": t} for a, k, n, lg, g, t, _, _ in rows]

	def recent(self, fingerprints, profile=DEFAULT_PROFILE):
		"""Home's Recently watched, IPTV part: the channels with these fingerprints (see fingerprint()),
		in the order asked, each {fingerprint, account, key, name, logo, group, tvgId}. Unknown ones
		(satellite channels, removed channels or accounts) and hidden ones are left out.
		SECURITY-CRITICAL (owner review 29 Nov 2026): the first call after an account is added, removed
		or refreshed reads every channel key once and keeps a table of all fingerprints (16 bytes per
		channel); every later call, also with fingerprints nobody has, only looks in that table, so a
		client can never make the bridge read every channel again and again."""
		profile = _profile(profile)
		wanted = []
		for f in fingerprints:
			if valid_fingerprint(f) and f not in wanted:
				wanted.append(f)
		wanted = wanted[:MAX_RECENT]
		with self._lock:
			version = tuple(self._db.execute("SELECT id, refreshed FROM accounts ORDER BY id").fetchall())
			if getattr(self, "_recent_version", None) != version:
				self._recent_index()
				self._recent_version = version
			result = []
			for f in wanted:
				found = self._recent_find(f)
				if found is None:
					continue
				account_id, key = found
				if self._db.execute("SELECT 1 FROM hidden_channels WHERE profile = ? AND account_id = ? AND channel_key = ?",
						(profile, account_id, key)).fetchone():
					continue
				info = self.channel_info(account_id, key)
				if info:
					info.update({"fingerprint": f, "account": account_id})
					result.append(info)
		return result

	def _recent_index(self):
		"""Under the lock: every channel's fingerprint (its first 15 hex characters as a number),
		sorted by SQLite (so Python never holds a big list), with where it is (list number, row id):
		about 17 bytes per channel."""
		started = time.time()
		self._db.create_function("nonameos_fp", 2, lambda a, k: int(fingerprint(a, k)[:15], 16))
		query = " UNION ALL ".join("SELECT nonameos_fp(account_id, key) AS f, %d, rowid FROM %s.channels" % (n, s)
			for n, s in enumerate(SCHEMAS)) + " ORDER BY f"
		fps, lists, rows = array("q"), array("B"), array("q")
		for f, number, rowid in self._db.execute(query):
			fps.append(f)
			lists.append(number)
			rows.append(rowid)
		self._recent_fps, self._recent_lists, self._recent_rows = fps, lists, rows
		log.debug("recently watched: table of %d channels, %.2f s", len(fps), time.time() - started)

	def _recent_find(self, f):
		"""Under the lock: (account, key) for fingerprint f, or None. The row is read again and its
		fingerprint checked, so a changed list never gives the wrong channel."""
		wanted = int(f[:15], 16)
		fps = self._recent_fps
		i = bisect.bisect_left(fps, wanted)
		while i < len(fps) and fps[i] == wanted:
			row = self._db.execute("SELECT account_id, key FROM %s.channels WHERE rowid = ?"
				% SCHEMAS[self._recent_lists[i]], (self._recent_rows[i],)).fetchone()
			if row and fingerprint(row[0], row[1]) == f:
				return row[0], row[1]
			i += 1
		return None


class _Transaction(object):
	def __init__(self, db, lock):
		self.db, self.lock = db, lock

	def __enter__(self):
		self.lock.acquire()
		try:
			self.db.execute("BEGIN IMMEDIATE")
		except Exception:
			self.lock.release()
			raise
		return self.db

	def __exit__(self, kind, value, tb):
		try:
			if kind is None:
				try:
					self.db.execute("COMMIT")
				except Exception:
					self._rollback()
					raise
			else:
				self._rollback()
		finally:
			self.lock.release()
		return False

	def _rollback(self):
		# SQLite already rolls back by itself on some errors (e.g. "database or disk is full").
		if self.db.in_transaction:
			self.db.execute("ROLLBACK")
