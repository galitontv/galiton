# SECURITY-CRITICAL (human review): IPTV commands for the UI and the background refresh.
# NoNameOS bridge, IPTV app step 2. Replies come only from the store's UI-safe functions: never a
# password, an M3U link or a stream link. Who may call what is decided in server.py (STRICT_OWNER:
# add/remove/refresh, play/stop; OWNER_ONLY: favorites, hidden, visible groups; reads: any signed-in client).
# Playback (step 4) goes only through iptv_play.Player: one stream, the old one closed first, the
# provider's limit per account, main picture only.
# Refresh runs in a worker thread with its own SQLite connection, one job at a time, with a time
# limit; progress goes out as "iptvRefresh" events from Enigma2's own timer (main loop).
# After an EPG Import run the IPTV channels are matched to Enigma2's guide again, without a download
# (check_import); an "iptvGuideChanged" event tells the UIs to read the guide again.
# Once a day every account is refreshed by itself (refresh_if_daily, iptv_daily).
import json
import os
import sqlite3
import threading
import time

from . import iptv_daily, iptv_e2guide, iptv_epg, iptv_fetch, iptv_m3u, iptv_picons, iptv_play, iptv_record, iptv_store, iptv_xtream, profiles, resume
from .log import get_logger

log = get_logger("iptv")

POLL_MS = 300
AGAIN_MS = 200  # a stream that ended at once: the second try a moment later
RECONNECT_MS = 1500  # a stream that dropped: opened again a little later (the provider frees its connection)
JOB_LIMIT_S = 300  # a whole refresh (download, read, save); downloads stop at this deadline too
READ_BUSY_MS = 300  # main loop: answer "busy" rather than hold Enigma2 up while the worker saves
WORKER_BUSY_MS = 15000
GUIDE_MAX_BYTES = 150 * 1024 * 1024  # guides are often sent unpacked; read in pieces, never held whole
PROFILES = (iptv_store.DEFAULT_PROFILE,)  # until profiles exist
MAX_TEXT = 2048
MAX_EPG_KEYS = 200  # channels per iptvNowNext (one screen of the channel list)
MAX_GUIDE_KEYS = 100  # channels per iptvGuide (one page of the Guide's rows)
MAX_GUIDE_WINDOW_S = 26 * 3600  # the Guide asks for 3-hour blocks; a day and a bit at most
MAX_GUIDE_PER_CHANNEL = 60
NEXT_WINDOW_S = 12 * 3600  # "next" is looked for this far ahead

_lock = threading.Lock()
# job: account id being refreshed or None; stopping: the time limit passed, the worker is told to
# stop and its result is thrown away; result: last finished job (UI-safe).
_state = {"job": None, "stage": "", "result": None, "seq": 0, "started": 0.0, "stopping": False}
_broadcast = None
_timer = None
_sent_seq = 0
_store = None
open_store = iptv_store.Store  # tests replace this with a factory using temp folders
picon_finder = iptv_picons.Finder()  # the user's own picon folders (Enigma2's); tests replace it
MAX_PICON_KEYS = 100
MAX_PICON_DATA_KEYS = 50  # with the pictures inside (a UI on the PC)
_player = None
make_player = None  # tests: a function(store) -> Player with a fake Enigma2 player
# Enigma2's own guide (DECISIONS "IPTV channels use Enigma2's own guide"); tests replace these
e2_guide = iptv_e2guide.Guide()
read_services = iptv_e2guide.read_lamedb
read_listed = iptv_e2guide.read_listed
pairs_copy = None  # iptv_e2guide.PairsCopy next to the accounts file, made at first use
PAIRS_CHECK_MS = 10 * 60 * 1000  # how often EPG Import's memory is looked at for a new channel list
_pairs_timer = None
# Re-match after an EPG Import run (DECISIONS "Automatic guide updates", step 1)
read_last_import = iptv_e2guide.last_import  # tests replace this
IMPORT_CHECK_MS = 60 * 1000  # how often EPG Import's record of its last import is looked at
IMPORTED_FILE = "relink.json"  # the last import already matched, next to the accounts file
IMPORT_TRIES = 3  # a re-match that keeps failing is given up until the next import
_import_timer = None
_again_timer = None
_start_timer = None
# The stall check (iptv_play.picture): every STALL_CHECK_MS while our stream plays, only on boxes whose video
# chip counts its pictures (iptv_play.VDEC_FILE: HiSilicon, the Trio); tests replace these
STALL_CHECK_MS = 2000
_stall_timer = None
picture_count = iptv_play.picture_count
screen_open = lambda: False  # the box: handover.active (an Enigma2 screen is open over our UI)
_e2_lock = threading.Lock()  # one writer of the Enigma2 matches at a time (a refresh, or a re-match)
# thread: the running re-match; failed: (record, tries) of one that did not work
_relink = {"thread": None, "done": 0, "failed": ("", 0)}
_sent_relink = 0
# Daily refresh (DECISIONS "Automatic guide updates", step 2): when the bridge started, tries per account
# asked: when Settings' "Update now" was pressed (0: not since the start)
_daily = {"started": time.time(), "tries": {}, "asked": 0}


def _main_store():
	global _store
	if _store is None:
		_store = open_store(busy_ms=READ_BUSY_MS)
	return _store


def _pairs_copy():
	global pairs_copy
	if pairs_copy is None:
		pairs_copy = iptv_e2guide.PairsCopy(_main_store().flash_dir)
	return pairs_copy


def check_pairs():
	"""Main loop, now and then: copies EPG Import's channel list while it is in its memory (it is gone
	after an Enigma2 restart). Never raises."""
	try:
		_pairs_copy().capture()
	except Exception:
		log.warning("EPG Import pairs check failed")
	if _pairs_timer is not None:
		_pairs_timer.start(PAIRS_CHECK_MS, True)


MAX_PAIR_CHECKS = 20000  # EPG Import ids checked against Enigma2's guide at a refresh (main loop, fast lookups)


def _with_programmes(pairs):
	"""Only the EPG Import ids Enigma2's guide has programmes for in the next 24 hours: its channel list
	often names many more channels than its guide fills (on the test box 180 ids, 53 with programmes), and
	a match to an empty one would show nothing and hide the channel from "Match guide"."""
	now = int(time.time())
	kept = {}
	for gid, codes in list(pairs.items())[:MAX_PAIR_CHECKS]:
		if e2_guide.programmes(codes, now, now + 86400, 1):
			kept[gid] = codes
	log.info("EPG Import ids with programmes in Enigma2's guide: %d of %d", len(kept), len(pairs))
	return kept


def guide_runs_out(now, within, enough=3):
	"""Main loop: do IPTV channels whose guide EPG Import fills run out of programmes within so many seconds?
	One or two among many may just be a broken source: enough of them must (or all, when there are fewer)."""
	linked, filled = _main_store().e2_codes()
	filled = set(iptv_e2guide.guide_key(code) for codes in filled for code in codes)
	found = [codes for codes in linked if any(iptv_e2guide.guide_key(code) in filled for code in codes)]
	short, at = 0, int(now) + within
	for codes in found:
		# the short look first: only a channel with nothing on at that moment is asked for the whole day
		if not e2_guide.programmes(codes, at, at + 60, 1) and not e2_guide.programmes(codes, at, at + 86400, 1):
			short += 1
			if short >= min(enough, len(found)):
				return True
	return False


def _with_e2(store, account, keys, start, end, limit):
	"""{key: programmes} from Enigma2's own guide, for the channels that take it (a match by hand to one of
	its guide channels; or an automatic match, used when the provider's guide has nothing for the channel)."""
	refs = store.e2_refs(account, keys)
	return refs, dict((key, e2_guide.programmes(codes, start, end, limit)) for key, (codes, _) in refs.items())


def _the_player():
	"""The box's one IPTV player (made at the first play request)."""
	global _player
	if _player is None:
		if make_player is not None:
			_player = make_player(_main_store())
		else:
			from enigma import eServiceReference
			from . import api
			_player = iptv_play.Player(_main_store(), api.session.nav, eServiceReference,
				serviceapp=iptv_play.serviceapp_installed(),  # else GStreamer only, with a warning
				choices=iptv_play.Choices(_main_store().flash_dir))
		_player.on_open = _watch_start
		_player.recording = lambda account: len(iptv_record.holders(account))
	return _player


def _watch_start():
	"""After every stream that opened: GStreamer's start is checked START_WAIT_S later."""
	if _start_timer is not None:
		_start_timer.start(iptv_play.START_WAIT_S * 1000, True)
	if _stall_timer is not None:
		_stall_timer.start(STALL_CHECK_MS, False)  # again and again until nothing of ours plays


# --- checking requests -----------------------------------------------------------------------------

class BadRequest(Exception):
	pass


def _account(msg):
	value = msg.get("account")
	if not isinstance(value, int) or isinstance(value, bool) or value <= 0:
		raise BadRequest("account missing")
	return value


def _text(msg, key, required=False, limit=MAX_TEXT):
	value = msg.get(key)
	if value is None or value == "":
		if required:
			raise BadRequest("%s missing" % key)
		return None
	if not isinstance(value, str) or len(value) > limit:
		raise BadRequest("bad %s" % key)
	return value


def _profile(msg):
	"""SECURITY-CRITICAL: a well-formed id (profiles.py) of a profile the box has (only "default" now)."""
	profile = msg.get("profile", iptv_store.DEFAULT_PROFILE)
	if not profiles.valid(profile) or profile not in PROFILES:
		raise BadRequest("unknown profile")
	return profile


def _flag(msg, key):
	value = msg.get(key)
	if not isinstance(value, bool):
		raise BadRequest("%s must be true or false" % key)
	return value


def _int(msg, key, default):
	value = msg.get(key, default)
	if not isinstance(value, int) or isinstance(value, bool):
		raise BadRequest("bad %s" % key)
	return value


def _safe(fn):
	"""Turns expected problems into short, safe error replies (never a login or link)."""
	def run(msg):
		try:
			return fn(msg)
		except BadRequest as err:
			return {"error": str(err)}
		except (iptv_store.StoreError, iptv_play.PlayError) as err:
			return {"error": str(err)}
		except sqlite3.OperationalError as err:
			if "locked" in str(err) or "busy" in str(err):
				return {"error": "busy"}  # the worker is saving; the UI asks again
			log.warning("database problem: %s", err.__class__.__name__)
			return {"error": "storage problem"}
	return run


# --- requests --------------------------------------------------------------------------------------

def accounts(msg):
	return {"accounts": _main_store().accounts(), "refresh": status()}


def groups(msg):
	account = _account(msg)
	return {"account": account, "groups": _main_store().groups(account, _profile(msg))}


def channels(msg):
	account = _account(msg)
	group = msg.get("group")
	if group is not None and (not isinstance(group, str) or len(group) > iptv_m3u.MAX_NAME):
		raise BadRequest("bad group")
	offset, limit = _int(msg, "offset", 0), _int(msg, "limit", 500)
	only = msg.get("only")
	if only not in (None, "favorites", "hidden", "noguide"):
		raise BadRequest("bad filter")
	items = _main_store().channels(account, group=group, profile=_profile(msg),
		include_hidden=bool(msg.get("includeHidden")), offset=offset, limit=limit, only=only)
	return {"account": account, "group": group, "only": only, "offset": max(0, offset), "channels": items}


def now_next(msg):
	"""Guide for the channel list and infobar: the programme on now and the next one, per channel key.
	{epg: {key: {now: {start, stop, title, desc} or None, next: ... or None}}}"""
	account = _account(msg)
	keys = msg.get("keys")
	if not isinstance(keys, list) or not keys or len(keys) > MAX_EPG_KEYS:
		raise BadRequest("keys missing or too many")
	store = _main_store()
	store._schema(account)  # "no such account"
	now = int(time.time())
	keys = [k for k in keys if isinstance(k, str) and k and len(k) <= 1500]
	refs, e2 = _with_e2(store, account, keys, now, now + NEXT_WINDOW_S, 2)
	result = {}
	for key in keys:
		found = [] if key in refs and refs[key][1] else store.programmes(account, key, now, now + NEXT_WINDOW_S)[:2]
		if not found:
			found = e2.get(key, [])[:2]
		if found and found[0]["start"] > now:
			found = [None] + found[:1]  # a gap: nothing on now
		result[key] = {"now": found[0] if found else None, "next": found[1] if len(found) > 1 else None}
	return {"account": account, "epg": result}


def guide(msg):
	"""Guide grid: each channel's programmes overlapping from .. to (seconds). Read-only, capped.
	{guide: {key: [{start, stop, title, desc}]}}"""
	account = _account(msg)
	keys = msg.get("keys")
	if not isinstance(keys, list) or not keys or len(keys) > MAX_GUIDE_KEYS:
		raise BadRequest("keys missing or too many")
	start, end = msg.get("from"), msg.get("to")
	if (not isinstance(start, int) or isinstance(start, bool) or not isinstance(end, int) or isinstance(end, bool)
			or end <= start or end - start > MAX_GUIDE_WINDOW_S):
		raise BadRequest("bad time window")
	store = _main_store()
	store._schema(account)  # "no such account"
	keys = [k for k in keys if isinstance(k, str) and k and len(k) <= 1500]
	refs, e2 = _with_e2(store, account, keys, start, end, MAX_GUIDE_PER_CHANNEL)
	result = {}
	for key in keys:
		found = [] if key in refs and refs[key][1] else store.programmes(account, key, start, end)[:MAX_GUIDE_PER_CHANNEL]
		result[key] = found or e2.get(key, [])
	return {"account": account, "from": start, "to": end, "guide": result}


def picons(msg):
	"""The user's own picons for IPTV channels, found like Enigma2's (tvg-id, then name). On the box the
	UI reads the file; a UI on the PC gets the picture (data: true). {picons: {key: path or data}}.
	Read-only: only .png files in the picon folders, capped size."""
	account = _account(msg)
	keys = msg.get("keys")
	data = msg.get("data") is True
	if not isinstance(keys, list) or not keys or len(keys) > (MAX_PICON_DATA_KEYS if data else MAX_PICON_KEYS):
		raise BadRequest("keys missing or too many")
	found = {}
	for key, tvg_id, name, tvg_name in _main_store().channel_rows(account, keys):
		path = picon_finder.find(tvg_id, name, tvg_name)
		if path:
			value = iptv_picons.data_uri(path) if data else path
			if value:
				found[key] = value
	return {"account": account, "picons": found}


def account_set(msg):
	"""IPTV app page, "EPG and picons": the account's own guide link (epg; "" removes it), guide days and
	insecure (accept the provider's certificate as it is). Only the UI holding the remote (a guide link
	makes the box connect to a typed address)."""
	account = _account(msg)
	if "epg" not in msg and "guideDays" not in msg and "insecure" not in msg and "connections" not in msg:
		raise BadRequest("nothing to change")
	if "connections" in msg:   # SECURITY-CRITICAL: how many streams may be open together
		number = msg["connections"]
		if not isinstance(number, int) or isinstance(number, bool):
			raise BadRequest("bad number of connections")
		_main_store().set_connections(account, number)
	if "insecure" in msg and not isinstance(msg["insecure"], bool):
		raise BadRequest("bad insecure")
	epg = iptv_store.Store.KEEP
	if "epg" in msg:
		if not isinstance(msg["epg"], str) or len(msg["epg"]) > iptv_store.MAX_SOURCE:
			raise BadRequest("bad epg")
		epg = msg["epg"]
	days = None
	if "guideDays" in msg:
		days = msg["guideDays"]
		if not isinstance(days, int) or isinstance(days, bool) or not 1 <= days <= iptv_store.MAX_ASKED_DAYS:
			raise BadRequest("bad guide days")
	if "insecure" in msg:
		_main_store().set_account_insecure(account, msg["insecure"])
	if "epg" in msg or "guideDays" in msg:
		_main_store().set_account_guide(account, epg=epg, days=days)
	return {"ok": True, "account": account}


def guide_channels(msg):
	"""IPTV app page, "Match guide": the channels the account's guide names, by name, optionally
	containing query. {channels: [{id, name}], total}. Read-only, at most 100 per request."""
	account = _account(msg)
	query = _text(msg, "query", False, iptv_store.MAX_QUERY) or ""
	offset, limit = _int(msg, "offset", 0), _int(msg, "limit", 100)
	if offset < 0 or not 1 <= limit <= 100:
		raise BadRequest("bad offset or limit")
	rows, total = _main_store().guide_channel_list(account, query, offset, limit)
	return {"account": account, "channels": rows, "total": total, "offset": offset}


def set_guide_match(msg):
	"""Match a channel to a guide channel by hand (guideId "" removes it). Stored and shared by the box;
	used at the next guide refresh. Same owner rule as favourites."""
	account = _account(msg)
	key = _text(msg, "key", True, 1500)
	guide_id = msg.get("guideId")
	if not isinstance(guide_id, str) or len(guide_id) > iptv_store.MAX_GUIDE_ID:
		raise BadRequest("bad guideId")
	store = _main_store()
	before = store.guide_matches(account).get(key, "")
	store.set_guide_match(account, key, guide_id)
	# now: a match to (or from) Enigma2's own guide works at once; provider guide matches at the next refresh
	now = guide_id.startswith(iptv_e2guide.PREFIX) or (not guide_id and before.startswith(iptv_e2guide.PREFIX))
	return {"ok": True, "now": now}


def favorites(msg):
	"""Home's "IPTV favourites" row: the profile's favourites across accounts, oldest first, hidden
	ones left out. {favorites: [{account, key, name, logo, group, tvgId}]}. Read-only, capped."""
	limit = _int(msg, "limit", iptv_store.MAX_FAVORITES)
	if not 1 <= limit <= iptv_store.MAX_FAVORITES:
		raise BadRequest("bad limit")
	return {"favorites": _main_store().favorites(_profile(msg), limit)}


def recent(msg):
	"""Home's Recently watched: the UI saves channels only as fingerprints (settings.json goes into
	log exports, and IPTV references must never be saved there), so the box finds which IPTV channels
	they are. {keys: [up to 12 fingerprints]} -> {channels: [{fingerprint, account, key, name, logo,
	group, tvgId}]} in the order asked. Read-only, capped, no links."""
	keys = msg.get("keys")
	if not isinstance(keys, list) or not 1 <= len(keys) <= iptv_store.MAX_RECENT:
		raise BadRequest("bad keys")
	if not all(iptv_store.valid_fingerprint(k) for k in keys):
		raise BadRequest("bad keys")
	return {"channels": _main_store().recent(keys, _profile(msg))}


def search(msg):
	"""Search screen: IPTV channels of every account by name (same rules as satellite channels).
	{results: [{account, key, name, logo, group, groupIndex}], more}. Read-only, capped, no links."""
	query = _text(msg, "query", True, iptv_store.MAX_QUERY)
	limit = _int(msg, "limit", 50)
	if not 1 <= limit <= iptv_store.MAX_SEARCH_RESULTS:
		raise BadRequest("bad limit")
	results, more = _main_store().search(query, _profile(msg), limit)
	return {"query": query, "results": results, "more": more}


def account_add(msg):
	kind = msg.get("kind")
	if kind not in iptv_store.KINDS:
		raise BadRequest("unknown account type")
	if not isinstance(msg.get("insecure", False), bool):
		raise BadRequest("bad insecure")
	account = _main_store().add_account(
		_text(msg, "name", True, 200), kind,
		server=_text(msg, "server", kind == "xtream"), username=_text(msg, "username", kind == "xtream", 200),
		password=_text(msg, "password", kind == "xtream", 200), source=_text(msg, "source", kind == "m3u"),
		epg=_text(msg, "epg"), insecure=msg.get("insecure", False))
	return {"account": account}


def account_remove(msg):
	account = _account(msg)
	with _lock:
		if _state["job"] == account:
			return {"error": "busy"}
	if iptv_record.holders(account):
		return {"error": "recording now"}  # its timers stay; what is still to come cannot record then ("gone")
	if _player is not None and _player.current and _player.current[0] == account:
		_player.stop()  # its stream goes with it
	_main_store().remove_account(account)
	choices = _player.choices if _player is not None else iptv_play.Choices(_main_store().flash_dir)
	choices.forget_account(account)  # its channels' players
	if _player is not None:
		_player.forget_events(account)
	return {"removed": account}


def refresh(msg):
	account = _account(msg)
	_main_store()._schema(account)  # "no such account" before starting anything
	return _start(account)


def set_favorite(msg):
	account = _account(msg)
	_main_store().set_favorite(account, _text(msg, "key", True, 1500), _flag(msg, "on"), _profile(msg))
	return {"ok": True}


def set_hidden(msg):
	account = _account(msg)
	_main_store().set_hidden(account, _text(msg, "key", True, 1500), _flag(msg, "on"), _profile(msg))
	return {"ok": True}


def set_group_visible(msg):
	account = _account(msg)
	group = msg.get("group")
	if not isinstance(group, str) or len(group) > iptv_m3u.MAX_NAME:
		raise BadRequest("bad group")
	_main_store().set_group_visible(account, group, _flag(msg, "visible"), _profile(msg))
	return {"ok": True}


# SECURITY-CRITICAL: playback. Only {account, key} come in; the player reads the link from the store
# itself and never sends or logs it. Replies: {ok, account, key} or a short reason the UI words:
# "account expired", "connection limit for this account", "the stream could not be started",
# "no such channel", "no such account" ("not UI owner" comes from server.py).
def play(msg):
	account = _account(msg)
	key = _text(msg, "key", True, 1500)
	purpose = msg.get("purpose", "main")
	if not isinstance(purpose, str):
		raise BadRequest("bad purpose")
	store = _main_store()
	info = store.channel_info(account, key)
	if info is None:
		store.login(account)  # "no such account" first
		raise BadRequest("no such channel")
	busy = iptv_record.refusal(account)   # SECURITY-CRITICAL: the recordings that use its connections
	if busy:
		log.info("account %d: play refused, recordings use its connections", account)
		return busy   # the UI offers to stop one; what plays stays
	reply = _the_player().play(account, key, info["name"], purpose)
	resume.note_iptv(account, key)  # the last channel, played again after a reboot (never the link)
	return reply


def watching():
	"""(account, key) of our stream on the main picture, also one that waits for its reconnect, or None."""
	return _player.playing() if _player is not None else None


def close_for_recording(account):
	"""SECURITY-CRITICAL (iptv_record.py): a recording of this account needs the connection: our stream closes first,
	and the UIs are told why. -> False when none of ours is open on it."""
	found = watching()
	if found is None or found[0] != account:
		return False
	_player.stop()
	if _broadcast:
		_broadcast({"type": "event", "event": "iptvEnded", "account": found[0], "key": found[1], "why": "recording"})
	return True


def set_aside():
	"""A recording is about to play (recordings_play.py): our stream is closed first. -> (account, key) to give
	to play_last afterwards, or None when none of ours plays."""
	found = _player.playing() if _player is not None else None
	if _player is not None:
		_player.stop()   # also one that waits for its reconnect
	return found


def play_last(account, key):
	"""SECURITY-CRITICAL: resume.py at start, and after a recording. The same checks as iptvPlay (account exists and is not
	expired, connection limit, channel still in the list). -> None when it plays, or a short reason."""
	try:
		store = _main_store()
		store.login(account)  # "no such account"
		info = store.channel_info(account, key)
		if info is None:
			return "no such channel"
		_the_player().play(account, key, info["name"], "main")
	except (iptv_store.StoreError, iptv_play.PlayError) as err:
		return str(err)
	return None


# --- Settings > Channels & tuner > IPTV playback, and the infobar's Player panel ----------------------------
# Reads are open (no link, no login); changes only the actual owner (server.py STRICT_OWNER): a change for
# the channel playing opens it again, which uses the account's connection like iptvPlay.

def player_status(msg):
	return {"player": _the_player().status()}


def player_set(msg):
	mode = msg.get("mode")
	if mode not in iptv_play.MODES:
		raise BadRequest("bad mode")
	_the_player().set_general(mode, _flag(msg, "remember"))
	return {"player": _the_player().status()}


def channel_player(msg):
	account = _account(msg)
	key = _text(msg, "key", True, 1500)
	player = msg.get("player")
	if player not in ("",) + iptv_play.PLAYERS:
		raise BadRequest("bad player")
	if _main_store().channel_info(account, key) is None:
		_main_store().login(account)  # "no such account" first
		raise BadRequest("no such channel")
	try:
		_the_player().set_channel(account, key, player)
	finally:
		_tell_phase()  # the channel may have been opened again with the new player
	return {"player": _the_player().status()}


def player_reset(msg):
	_the_player().reset_all()
	return {"player": _the_player().status()}


def stop(msg):
	return {"ok": True, "stopped": _player.stop() if _player is not None else False}


def now_playing(ref=iptv_play.KEEP_ASKING):
	"""The IPTV channel on the main picture, UI-safe ({account, key, name, logo, group, groupIndex, tvgId, phase}),
	or None. groupIndex: its row in its group (hidden channels not counted), None if unknown.
	ref: what Enigma2 plays now (api.current passes it). Used by iptvPlaying and api.current, so a UI
	that starts again finds what plays."""
	if _player is None:
		return None
	found = _player.playing(ref)
	if found is None:
		return None
	account, key = found
	try:
		store = _main_store()
		info = store.channel_info(account, key)
		if info is not None:
			info["groupIndex"] = store.group_index(account, key)  # the channel list opens right on it
	except iptv_store.StoreError:
		info = None
	info = info or {"key": key, "name": "", "logo": "", "group": "", "tvgId": "", "groupIndex": None}
	info["account"] = account
	info["phase"] = _player.phase()  # "starting", "reconnecting" or "" (really playing)
	return info


def playing(msg):
	return {"playing": now_playing()}


def service_event(kind):
	"""Enigma2's service events, as "start" (a service started, whoever asked: our stream may have been
	replaced) or "end" (the service playing reached its end: if it is our stream, it is closed and the
	UIs get an "iptvEnded" event with the account and channel key only)."""
	if _player is None:
		return
	if kind == "start":
		if _player.started() is not None:
			_tell_phase()  # "Playing" instead of "Starting…"
	elif kind == "end":
		_after(_player.ended())


def _after(ended):
	"""After ended() or start_check(): the switch a moment later (not from inside Enigma2's own event), or
	the UIs told that the stream is gone."""
	if _player.again is not None:
		if _again_timer is not None:
			_again_timer.start(RECONNECT_MS if _player.again[4] is not None else AGAIN_MS, True)
		_tell_phase()  # "Reconnecting…" (the switch keeps "Starting…")
	_tell_ended(ended)


def start_check():
	"""START_WAIT_S after a stream opened (iptv_play.START_WAIT_S): GStreamer that never started."""
	if _player is not None:
		_after(_player.start_check())


def stall_check():
	"""Every STALL_CHECK_MS while our stream plays (boxes with iptv_play.VDEC_FILE): a picture that stood
	still is taken as a drop (iptv_play.Player.picture). Stops itself once nothing of ours plays."""
	if _player is None or _player.current is None:
		if _stall_timer is not None:
			_stall_timer.stop()
		return
	due = _player.again
	ended = _player.picture(picture_count(), screen_open())
	if ended is not None or (_player.again is not None and due is None):
		_after(ended)  # the reconnect a moment later ("Reconnecting…"), or the UIs told it ended


def _tell_ended(ended):
	"""why: "end" (the stream ended) or "start" (it never played, with either player)."""
	if ended is not None and _broadcast:
		_broadcast({"type": "event", "event": "iptvEnded", "account": ended[0], "key": ended[1], "why": _player.end_why})


def _tell_phase():
	"""The channel playing is starting, reconnecting or really playing (phase ""): an "iptvPhase" event with
	the account and channel key only."""
	found = _player.current if _player is not None else None
	if found is not None and _broadcast:
		_broadcast({"type": "event", "event": "iptvPhase", "account": found[0], "key": found[1], "phase": _player.phase()})


def second_try():
	"""The stream did not play: opened once more with the other player (iptv_play: the switch), or it
	dropped: opened once more with the same one (a reconnect)."""
	if _player is not None:
		ended = _player.second_try()
		if ended is None:
			_tell_phase()
		_tell_ended(ended)


def service_started():
	service_event("start")


# --- the refresh worker ----------------------------------------------------------------------------

def status():
	with _lock:
		return {"job": _state["job"], "stage": "stopping" if _state["stopping"] else _state["stage"],
			"result": _state["result"]}


def _set_stage(stage):
	with _lock:
		_state["stage"] = stage
		_state["seq"] += 1
		return not _state["stopping"]


def _start(account):
	with _lock:
		if _state["job"] is not None:
			return {"error": "busy"}
		_state.update(job=account, stage="start", result=None, started=time.time(), stopping=False)
		_state["seq"] += 1
	log.info("refresh of account %d started", account)
	main = _main_store()
	try:  # main loop: EPG Import's memory and Enigma2's guide are read here, never from the worker
		pairs = _with_programmes(_pairs_copy().pairs())
	except Exception:
		log.warning("EPG Import pairs not read")
		pairs = {}
	threading.Thread(target=_work, args=(account, main.flash_dir, main.lists_dir, main.flash_limit, pairs),
		name="nonameos-iptv", daemon=True).start()
	_poll()
	return {"started": True, "account": account}


def _download(store, account, deadline):
	"""-> (groups, channels, broken, truncated, extra fields for replace_list). Bridge only: uses the login."""
	login = store.login(account)
	if login["kind"] == "xtream":
		server, user, password = login["server"], login["username"], login["password"]
		insecure = login["insecure"]
		info = iptv_xtream.parse_account(iptv_fetch.get_json(iptv_xtream.api_url(server, user, password), deadline=deadline,
			insecure=insecure))
		if not info["ok"]:
			raise iptv_store.StoreError("provider says: %s" % (info["status"] or "not signed in"))
		cats = iptv_fetch.get_json(iptv_xtream.api_url(server, user, password, "get_live_categories"), deadline=deadline,
			insecure=insecure)
		if not _set_stage("channels"):
			return None
		streams = iptv_fetch.get_json(iptv_xtream.api_url(server, user, password, "get_live_streams"), deadline=deadline,
			insecure=insecure)
		groups, items, broken, truncated = iptv_xtream.parse_live(cats, streams)
		extra = {"status": info["status"], "max_connections": info["maxConnections"]}
	else:
		source = login["source"]
		if source.startswith(iptv_store.MEDIA_ROOT + "/"):
			lines = iptv_fetch.file_lines(source, deadline=deadline)
		else:
			lines = iptv_fetch.url_lines(source, deadline=deadline, insecure=login["insecure"])
		result = iptv_m3u.parse(lines)  # reads while downloading
		groups, items, broken, truncated = [], result.channels, result.broken, result.truncated
		extra = {"status": "", "epg_url": result.epgUrl}
	return groups, items, broken, truncated, extra


def _refresh_epg(store, account, deadline):
	"""Guide for one account: the user's own guide link first, then the M3U header link, then the Xtream
	provider's xmltv.php. -> counts, or None when there is no guide source or no channels."""
	login = store.login(account)
	source = login["epgSource"] or login["epgUrl"]
	if not source and login["kind"] == "xtream":
		source = iptv_xtream.xmltv_url(login["server"], login["username"], login["password"])
	channels = store.guide_channels(account)
	if not source or not channels:
		return None
	stats, names = {}, {}
	matcher = iptv_epg.Matcher(channels, store.guide_matches(account))
	raw = iptv_fetch.open_stream(source, deadline=deadline, max_bytes=GUIDE_MAX_BYTES, insecure=login["insecure"])
	try:
		rows = iptv_epg.read_guide(iptv_epg.open_guide(raw), matcher, time.time(), store.account_guide_days(account),
			stats, names)
		saved = store.replace_epg(account, rows)
	finally:
		raw.close()
	store.replace_guide_channels(account, names)
	return {"programmes": saved, "matched": stats["matched"], "unknown": stats["unknown"], "bad": stats["bad"]}


def _refresh_e2(store, account, pairs, services=None):
	"""Enigma2's own guide for one account (worker): matches for the channels the provider's guide left
	empty and not matched by hand, and the Enigma2 guide channels "Match guide" offers. -> counts"""
	services = read_services() if services is None else services
	listed = read_listed(pairs)
	matcher = iptv_e2guide.Matcher(pairs, services, listed)
	skip = store.keys_with_programmes(account) | set(store.guide_matches(account))
	matches, how = [], {}
	for key, tvg_id, name, tvg_name in store.guide_channels(account):
		if key in skip:
			continue
		found = matcher.match(tvg_id, name, tvg_name)
		if found:
			matches.append((key, found[0], found[1]))
			how[found[1]] = how.get(found[1], 0) + 1
	entries = iptv_e2guide.guide_entries(pairs, services + listed)
	store.replace_e2_guide(account, matches, entries)
	log.info("account %d: %d channels take Enigma2's guide (%s); %d Enigma2 guide channels offered", account,
		len(matches), ", ".join("%s %d" % kv for kv in sorted(how.items())) or "none", len(entries))
	return {"matched": len(matches), "channels": len(entries)}


def _work(account, flash_dir, lists_dir, flash_limit, pairs=None):
	started = time.time()
	result = {"account": account, "ok": False, "error": "", "time": 0}
	store = None
	try:
		store = open_store(flash_dir=flash_dir, lists_dir=lists_dir, flash_limit=flash_limit, busy_ms=WORKER_BUSY_MS)
		_set_stage("download")
		got = _download(store, account, started + JOB_LIMIT_S)
		if got is None or not _set_stage("store"):
			raise iptv_fetch.FetchError("took too long")
		groups, items, broken, truncated, extra = got
		counts = store.replace_list(account, groups, items, **extra)
		result.update(ok=True, channels=counts["channels"], groups=counts["groups"], broken=broken, truncated=truncated)
		if _set_stage("guide"):
			try:  # a guide problem never undoes a good channel list
				result["guide"] = _refresh_epg(store, account, started + JOB_LIMIT_S)
			except (iptv_fetch.FetchError, iptv_store.StoreError, iptv_epg.EpgError) as err:
				result["guide"] = {"error": str(err)}
			if _set_stage("guide"):
				try:  # Enigma2's own guide: never undoes a good list or provider guide either
					with _e2_lock:
						result["enigma2"] = _refresh_e2(store, account, pairs or {})
				except (iptv_store.StoreError, sqlite3.DatabaseError) as err:
					log.warning("account %d: Enigma2 guide matching failed: %s", account, err.__class__.__name__)
					result["enigma2"] = {"error": "failed"}
	except (iptv_fetch.FetchError, iptv_store.StoreError) as err:
		result["error"] = str(err)
	except sqlite3.OperationalError as err:
		log.warning("refresh of account %d: database problem %s", account, err.__class__.__name__)
		result["error"] = "busy" if "locked" in str(err) else "storage problem"
	except Exception:
		log.exception("refresh of account %d failed", account)
		result["error"] = "failed"
	finally:
		if store is not None:
			store.close()
	result["time"] = round(time.time() - started, 2)
	with _lock:
		if _state["stopping"]:
			result = {"account": account, "ok": False, "error": "took too long", "time": result["time"]}
		_state.update(job=None, stage="", result=result, stopping=False)
		_state["seq"] += 1
	if result["ok"]:
		log.info("refresh of account %d done: %d channels, %d groups, %d broken lines%s, %.2f s", account,
			result["channels"], result["groups"], result["broken"], " (cut at the limit)" if result["truncated"] else "",
			result["time"])
	else:
		log.info("refresh of account %d failed: %s", account, result["error"])


# --- after an EPG Import run -------------------------------------------------------------------------

def _imported_path():
	return os.path.join(_main_store().flash_dir, IMPORTED_FILE)


def _matched_import():
	try:
		with open(_imported_path(), encoding="utf-8") as handle:
			return json.load(handle).get("import", "")
	except (OSError, ValueError, AttributeError):
		return ""


def _save_matched(record):
	path = _imported_path()
	try:
		fd = os.open(path + ".new", os.O_CREAT | os.O_WRONLY | os.O_TRUNC, 0o600)
		with os.fdopen(fd, "w") as handle:
			json.dump({"import": record}, handle)
		os.replace(path + ".new", path)
	except OSError as err:
		log.warning("last matched import not saved: %s", err.__class__.__name__)


def _relinking():
	thread = _relink["thread"]
	return thread is not None and thread.is_alive()


def relink_if_imported():
	"""Main loop: when EPG Import finished an import that was not matched yet, matches every account's
	channels to Enigma2's guide again in a worker thread. Nothing is downloaded; hand matches stay.
	-> True when a re-match was started."""
	record = read_last_import()
	if not record or _relinking() or record == _matched_import():
		return False
	with _lock:
		if _state["job"] is not None:  # a refresh is running: look again later
			return False
	if iptv_e2guide.loaded_nothing(record):
		log.info("EPG Import loaded no programme: IPTV guide matches kept")
		_save_matched(record)
		return False
	main = _main_store()
	accounts = [a["id"] for a in main.accounts() if a["channels"]]
	if not accounts:
		_save_matched(record)  # a refresh matches by itself
		return False
	found = _pairs_copy().pairs()
	pairs = _with_programmes(found)
	if found and not pairs:  # an empty guide must never take away the matches there are
		log.info("Enigma2's guide has nothing for EPG Import's channels: IPTV guide matches kept")
		_save_matched(record)
		return False
	log.info("EPG Import ran: matching %d IPTV account(s) to Enigma2's guide again", len(accounts))
	thread = threading.Thread(target=_relink_work, args=(record, accounts, main.flash_dir, main.lists_dir,
		main.flash_limit, pairs), name="nonameos-iptv-relink", daemon=True)
	_relink["thread"] = thread
	thread.start()
	_poll()
	return True


def _relink_work(record, accounts, flash_dir, lists_dir, flash_limit, pairs):
	ok, store = True, None
	try:
		store = open_store(flash_dir=flash_dir, lists_dir=lists_dir, flash_limit=flash_limit, busy_ms=WORKER_BUSY_MS)
		services = read_services()
		for account in accounts:
			try:
				with _e2_lock:
					_refresh_e2(store, account, pairs, services)
			except iptv_store.StoreError as err:  # removed meanwhile
				log.info("account %d not matched: %s", account, err)
			except sqlite3.DatabaseError as err:
				log.warning("account %d: Enigma2 guide matching failed: %s", account, err.__class__.__name__)
				ok = False
	except Exception:
		log.exception("matching after an EPG Import run failed")
		ok = False
	finally:
		if store is not None:
			store.close()
	tries = 0
	if not ok:
		failed, tries = _relink["failed"]
		tries = tries + 1 if failed == record else 1
		_relink["failed"] = (record, tries)
	if ok or tries >= IMPORT_TRIES:
		_save_matched(record)
	with _lock:
		_relink["done"] += 1


def refresh_if_daily(now=None):
	"""Main loop: starts the daily refresh of one account when it is due (iptv_daily). Waits while a
	refresh or a re-match runs and while an IPTV channel plays. -> the account started, or None."""
	now = time.time() if now is None else now
	with _lock:
		if _state["job"] is not None:
			return None
	if _relinking() or (_player is not None and _player.current):
		return None
	main = _main_store()
	settings = iptv_daily.read_settings(main.flash_dir)
	uptime, asked = now - _daily["started"], _daily.get("asked", 0)
	account = iptv_daily.due(main.accounts(), now, settings, uptime, _daily["tries"], asked)
	if account is None:
		return None
	iptv_daily.note_try(_daily["tries"], account, now, settings, uptime, asked)
	if asked and iptv_daily.current_slot(now, settings, uptime, asked) == asked:
		log.info("refresh of account %d (Update now)", account)
	else:
		log.info("daily refresh of account %d (set for %s)", account, settings["time"])
	return account if _start(account).get("started") else None


# --- Settings > Channels & tuner > Programme guide (guide_settings.py) ---------------------------------

def daily_settings():
	"""{on, time} of the daily refresh."""
	return iptv_daily.read_settings(_main_store().flash_dir)


def set_daily(on, hhmm):
	saved = iptv_daily.write_settings(_main_store().flash_dir, on, hhmm)
	log.info("daily IPTV refresh set %s at %s", "on" if on else "off", hhmm)
	return saved


def guide_status():
	"""For the Programme guide rows: how many accounts, the newest good refresh (0: never), whether a
	refresh runs now, and whether "Update now" still has accounts to do."""
	main = _main_store()
	found = main.accounts()
	newest = max([a.get("refreshed") or 0 for a in found] or [0])
	asked = _daily.get("asked", 0)
	# An account is waiting until its try: a refresh that was tried since "Update now" (even a failed one,
	# which only the hourly retry will repeat) no longer keeps "Updating..." on (4 Dec, owner's TV check).
	tries = _daily["tries"]
	waiting = bool(asked) and any((a.get("refreshed") or a.get("created") or 0) < asked
		and not (tries.get(a["id"]) and tries[a["id"]][2] >= asked) for a in found)
	with _lock:
		busy = _state["job"] is not None
	return {"accounts": len(found), "refreshed": newest, "busy": busy, "waiting": waiting}


def update_all(now=None):
	"""Update now: every account is refreshed, one after another (the daily refresh's queue: not while
	an IPTV channel plays). -> the account started now, or None (started later by check_import)."""
	now = time.time() if now is None else now
	_daily["asked"] = int(now)  # whole seconds, like the store's refresh times
	log.info("Update now: every IPTV account will be refreshed")
	return refresh_if_daily(now)


guide_top_up = None  # guide_settings.top_up: loads the guide again before it runs out


def check_import():
	"""Main loop, every minute. Never raises."""
	try:
		relink_if_imported()
	except Exception:
		log.warning("EPG Import check failed")
	try:
		refresh_if_daily()
	except Exception:
		log.warning("daily IPTV refresh check failed")
	try:
		if guide_top_up is not None:
			guide_top_up()
	except Exception:
		log.warning("guide top-up check failed")
	if _import_timer is not None:
		_import_timer.start(IMPORT_CHECK_MS, True)


# --- events ----------------------------------------------------------------------------------------

def _poll():
	"""Main loop (Enigma2's timer): enforce the time limit and send status changes to the UI."""
	global _sent_seq, _sent_relink
	with _lock:
		if _state["job"] is not None and not _state["stopping"] and time.time() - _state["started"] > JOB_LIMIT_S:
			_state["stopping"] = True  # the worker sees it at its next step; downloads stop at the deadline
			_state["seq"] += 1
			log.warning("refresh of account %d hit the time limit", _state["job"])
		seq, busy = _state["seq"], _state["job"] is not None
		relinking, done = _relinking(), _relink["done"]
	if seq != _sent_seq and _broadcast:
		_sent_seq = seq
		_broadcast({"type": "event", "event": "iptvRefresh", "refresh": status()})
	if done != _sent_relink and _broadcast:
		_sent_relink = done
		_broadcast({"type": "event", "event": "iptvGuideChanged"})
	if _timer is not None and (busy or relinking):
		_timer.start(POLL_MS, True)


def start(broadcast):
	global _broadcast, _timer, _pairs_timer, _import_timer, _again_timer, _start_timer, _stall_timer, screen_open
	from enigma import eTimer, iPlayableService
	from . import api
	_broadcast = broadcast
	_timer = eTimer()
	_timer.callback.append(_poll)
	_pairs_timer = eTimer()
	_pairs_timer.callback.append(check_pairs)
	_pairs_timer.start(PAIRS_CHECK_MS, True)
	_import_timer = eTimer()  # the first look a minute after the start: Enigma2's guide is loaded by then
	_import_timer.callback.append(check_import)
	_import_timer.start(IMPORT_CHECK_MS, True)

	_again_timer = eTimer()
	_again_timer.callback.append(second_try)
	_start_timer = eTimer()
	_start_timer.callback.append(start_check)
	if os.path.isdir(os.path.dirname(iptv_play.VDEC_FILE)):  # HiSilicon: the stall check (iptv_play.picture)
		from . import handover
		screen_open = handover.active
		_stall_timer = eTimer()
		_stall_timer.callback.append(stall_check)
		log.info("IPTV stall check on (the video chip counts its pictures)")

	# evEOF: the end of a stream (ServiceApp sends it at once for a broken link; GStreamer sends nothing then,
	# Trio 18 Dec, hence the start check). evStart: ServiceApp sends it at once, GStreamer only when the stream
	# really plays; evGstreamerPlayStarted follows it.
	started = (iPlayableService.evStart, getattr(iPlayableService, "evGstreamerPlayStarted", iPlayableService.evStart))

	def on_event(ev):
		if ev in started:
			service_event("start")
		elif ev == iPlayableService.evEOF:
			service_event("end")
	api.session.nav.event.append(on_event)


HANDLERS = {
	"iptvAccounts": accounts, "iptvGroups": groups, "iptvChannels": channels, "iptvNowNext": now_next,
	"iptvSearch": search, "iptvGuide": guide, "iptvFavorites": favorites, "iptvRecent": recent,
	"iptvPicons": picons, "iptvGuideChannels": guide_channels,
	"iptvAccountSet": account_set, "iptvSetGuideMatch": set_guide_match,
	"iptvAccountAdd": account_add, "iptvAccountRemove": account_remove, "iptvRefresh": refresh,
	"iptvSetFavorite": set_favorite, "iptvSetHidden": set_hidden, "iptvSetGroupVisible": set_group_visible,
	"iptvPlay": play, "iptvStop": stop, "iptvPlaying": playing,
	"iptvPlayer": player_status, "iptvPlayerSet": player_set, "iptvChannelPlayer": channel_player,
	"iptvPlayerReset": player_reset,
}


def register(handlers):
	handlers.update(dict((name, _safe(fn)) for name, fn in HANDLERS.items()))
