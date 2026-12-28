# SECURITY-CRITICAL (human review): recording IPTV channels, and the connection rule for recordings.
# NoNameOS bridge (DECISIONS "Recording IPTV channels"). Enigma2 records: its own timers, and its own recorder for
# internet streams (type 4097, servicemp3record.cpp). This file only stands beside a timer of an IPTV account:
#  1. The connection rule. Watching and recording count together, for the whole box, against the account's limit.
#     A recording opens its connection only after ours for watching is closed (when both do not fit), and only when
#     the provider does not say that the account is full. Nothing else opens one that a recording holds (before_play).
#  2. The truth. Enigma2 says "recording" before any data comes, and says nothing when none comes. So the size of the
#     file is looked at: when it does not grow, the viewer is told, and the recording is started again after a pause
#     (5 s, then longer, at most 100 s). Enigma2's own restart at the end of a stream has no pause and never gives up:
#     it is stopped as soon as its second file shows.
# There is no timer engine and no recorder of our own: Enigma2's RecordTimerEntry gets four small additions, which do
# nothing for any other timer. If one of them fails, Enigma2's own way goes on, except that nothing is opened.
# The link with the login is in Enigma2's timer file (owner, 26 Dec: accepted); it is read again from the account
# before every recording. It is never logged, and never sent to the UI: it gets "iptv:<account>:<key>".
import hashlib
import os
import shutil
import sys
import threading
import time
import traceback
from urllib.parse import quote, unquote

from . import iptv_fetch, iptv_xtream
from .iptv_play import is_stream_ref
from .log import get_logger

log = get_logger("iptvrecord")

FLAG = "iptv="           # in the timer's flags (Enigma2 keeps them in timers.xml): iptv=<account>.<when it was added>=<key>
WAITING, PREPARED, RUNNING = 0, 1, 2   # Enigma2's timer.TimerEntry states
EXT = ".stream"          # what Enigma2 calls these recordings
AHEAD_S = 6              # so long before the start the connection is made free
GAP_S = 2                # between closing one stream and opening the next
ASK_S = 5                # how long the provider has to say how many connections are in use
LAG_S = 25               # a provider may count a stream that was just closed for a while: not told before
LOOK_MS = 5000           # how often the files are looked at
SOON_MS = 300            # Enigma2 told something about a recording: look at once
STILL_S = 20             # a file that does not grow for so long: "Not recording"
STUCK_S = 40             # ... and for so long: started again
FINE_S = 60              # recorded for so long: the next pause is a short one again
FIRST_PAUSE_S, MAX_PAUSE_S = 5, 100
RETRY_S = 30             # the account is full, or a recording is in the way: asked again
MIN_FREE = 50 * 1000 * 1000

_broadcast = None
_timer = None
_jobs = {}               # recording folder -> the worker that looks at its files: {"since", "result"}
_starting = None         # Enigma2 opens this one right now (it is not in its own list at that moment)
_closed = {}             # account -> when one of its streams was closed (monotonic)
_tidying = set()         # recordings (path without the ending) whose empty files are being removed
_now = time.time         # the tests replace the clocks
_mono = time.monotonic


def _failed(what, *args):
	"""Into the log: what failed and where, never the words of the error: they may hold a link or a title."""
	kind, _, trace = sys.exc_info()
	places = " < ".join("%s:%d" % (os.path.basename(f.filename), f.lineno) for f in reversed(traceback.extract_tb(trace)[-4:]))
	log.error(what + " (%s at %s)", *(args + (kind.__name__, places)))


def _nav():
	try:
		import NavigationInstance   # there before our session is
	except ImportError:
		return None
	return NavigationInstance.instance


def _engine():
	return getattr(_nav(), "RecordTimer", None)


def _store():
	from . import iptv_api
	return iptv_api._main_store()


# ---- Which account a timer belongs to ----
def identity(entry):
	"""(account, key, when the account was added) that we wrote into a timer of ours, or None."""
	for flag in getattr(entry, "flags", None) or ():
		if flag.startswith(FLAG):
			who, _, key = flag[len(FLAG):].partition("=")
			account, _, created = who.partition(".")
			if account.isdigit() and created.isdigit() and key:
				return int(account), unquote(key), int(created)
	return None


def shown_ref(entry):
	"""How the UI knows the channel of such a timer, or None for any other timer."""
	found = identity(entry)
	return "iptv:%d:%s" % found[:2] if found else None


def _alive(found):
	"""Is it still that account? Its number can be given again after it was removed."""
	return _store().account_created(found[0]) == found[2]


def account_of(entry):
	"""The IPTV account a recording uses, or None. Also for a timer made with Enigma2's own screens from a channel
	list, when its link is one of the account's."""
	if entry.justplay:
		return None
	found = identity(entry)
	if found:
		return found[0]
	text = entry.service_ref.ref.toString() if entry.service_ref else ""
	if not is_stream_ref(text):
		return None
	known = getattr(entry, "_nonameos_account", None)
	if known is None or known[0] != text:
		known = entry._nonameos_account = (text, _account_of_ref(text))
	return known[1]


def _account_of_ref(text):
	if not is_stream_ref(text):
		return None
	return _store().account_of_link(unquote(text.split(":")[10]))


def _run(entry):
	"""What we remember about the recording that is due now (a repeating timer gets a new one every time)."""
	run = getattr(entry, "_nonameos_run", None)
	if run is None or run["begin"] != entry.begin:
		run = entry._nonameos_run = {"begin": entry.begin, "next": 0, "opening": False, "ask": None, "problem": "",
			"told": "", "tries": 0, "file": "", "size": 0, "grew": 0, "since": 0, "any": False, "full": 0}
	return run


# ---- Counting ----
def holders(account, but=None):
	"""The recordings that hold a connection of this account, or are just opening one."""
	engine = _engine()
	return [t for t in list(engine.timer_list) + ([_starting] if _starting else []) if t is not but and not t.justplay and account_of(t) == account
		and (t.state == RUNNING or t.state == PREPARED and _run(t)["opening"])] if engine else []


def _any_open():
	engine = _engine()
	return _starting is not None or bool(engine) and any(t.state in (PREPARED, RUNNING) and account_of(t) is not None for t in list(engine.timer_list))


def limit(account):
	return max(1, int(_store().login(account).get("maxConnections") or 1))


def _live_account():
	"""The account whose stream is on the screen, or None."""
	from . import iptv_api
	found = iptv_api.watching()
	if found:
		return found[0]
	ref = _nav().getCurrentlyPlayingServiceReference()
	return _account_of_ref(ref.toString()) if ref is not None and ref.valid() else None


def _due_first(entry, account):
	"""The recordings of the account that get their connection before this one, and still have it when it begins."""
	engine, found = _engine(), []
	for t in list(engine.timer_list) if engine else ():
		if t is entry:
			break   # Enigma2 starts them in the order of its list
		if (t.state in (WAITING, PREPARED) and not t.justplay and not t.disabled and t.begin <= entry.begin < t.end
				and account_of(t) == account):
			found.append(t)
	return found


def live_in_the_way(entry, by_this_one=False):
	"""Must the stream on the screen be closed for this recording? by_this_one: not for an earlier one already."""
	account = account_of(entry)
	if account is None or _live_account() != account:
		return False
	first = holders(account, but=entry)
	first += [t for t in _due_first(entry, account) if t not in first]
	return len(first) + 1 == limit(account) if by_this_one else len(first) + 2 > limit(account)


def refusal(account):
	"""None when a stream of this account may be opened for watching, else what is said about it."""
	busy = holders(account)
	allowed = limit(account)
	if len(busy) < allowed:
		return None
	from . import timers
	return {"error": "recording", "connections": allowed, "recordings": [timers.view(t) for t in busy]}


def before_play(nav, ref, event=None, infobar=None):
	"""Enigma2 asks this before it plays anything (Navigation.playServiceExtensions): the last guard, for every way
	to a stream that is not ours (leaving standby, a channel list, a plugin). (ref, True) = nothing is opened."""
	try:
		if not _any_open():   # nearly always: nothing to look up
			return ref
		account = _account_of_ref(ref.toString())
		no = refusal(account) if account is not None else None
	except Exception:   # a recording runs, and whose stream this is is not known: rather no picture than one too many
		_failed("a stream could not be checked")
		if not is_stream_ref(ref.toString()):
			return ref
		_later(lambda: _nothing_plays(ref))
		return ref, True
	if no is None:
		return ref
	log.warning("account %d: not opened, a recording uses the connection", account)
	_later(lambda: _nothing_plays(ref))
	if _broadcast:
		_broadcast(dict(no, type="event", event="iptvRefused"))
	return ref, True


def _nothing_plays(ref):
	now = _nav().getCurrentlyPlayingServiceReference()
	if now is not None and now.toString() == ref.toString():
		_nav().stopService()   # Enigma2 still thinks it plays it


_soon = []


def _later(work):
	"""Out of Enigma2's own call."""
	from enigma import eTimer
	timer = eTimer()

	def go():
		_soon.remove(timer)
		work()
	timer.callback.append(go)
	_soon.append(timer)
	timer.start(0, True)


# ---- Saving a timer ----
def service(account, key):
	"""The channel for a new timer -> (ServiceReference, the flag that names it). ValueError(words) when it cannot be."""
	from Components.config import config
	from enigma import eServiceReference
	from ServiceReference import ServiceReference
	store = _store()
	created = store.account_created(account)
	info = store.channel_info(account, key) if created is not None else None
	if info is None:
		raise ValueError("not in bouquets")
	if _replaced(config):
		raise ValueError("player")
	ref = eServiceReference(_ref_text(account, key, store.stream_target(account, key), info["name"]))
	return ServiceReference(ref), "%s%d.%d=%s" % (FLAG, account, created, quote(key, safe=""))


def _replaced(config):
	"""ServiceApp may take the place of Enigma2's own player; it cannot record."""
	try:
		return bool(config.plugins.serviceapp.servicemp3.replace.value)
	except AttributeError:
		return False


def _ref_text(account, key, link, name):
	"""Three numbers of the reference come from the channel: Enigma2 tells two timers apart by them."""
	digest = hashlib.sha1(("%d:%s" % (account, key)).encode("utf-8", "surrogatepass")).hexdigest()
	numbers = ":".join("%X" % (int(digest[at:at + 4], 16) or 1) for at in (0, 4, 8))
	path = quote(link, safe=":/?&=%@+,;~!$'()*[]-._").replace(":", "%3a")
	label = " ".join((name or "IPTV").replace(":", " ").split())[:200] or "IPTV"
	return "4097:0:1:%s:0:0:0:0:%s:%s" % (numbers, path, label)


def _runs(entry, first, last):
	"""The times a timer records between two moments."""
	begin, end = int(entry.begin), int(entry.end)
	if not entry.repeated:
		return [(begin, end)] if begin < last and end > first else []
	found, start = [], time.localtime(begin)
	day = time.localtime(max(begin, first - 86400))
	for n in range(int((last - first) // 86400) + 4):
		b = int(time.mktime((day.tm_year, day.tm_mon, day.tm_mday + n, start.tm_hour, start.tm_min, start.tm_sec, 0, 0, -1)))
		if entry.repeated >> time.localtime(b).tm_wday & 1 and b >= begin and b < last and b + end - begin > first:
			found.append((b, b + end - begin))
	return found


def in_the_way(entry, others):
	"""The other recordings of the account that would need more connections together with this one than it has:
	(those recordings, the limit), or None."""
	account = account_of(entry)
	if account is None:
		return None
	allowed = limit(account)
	others = [t for t in others if t is not entry and not t.justplay and not t.disabled and account_of(t) == account]
	start, week = int(entry.begin), 8 * 86400
	spans = [(start, start + week if entry.repeated else int(entry.end))]
	if entry.repeated:   # later than its first week: the days of the others, and the first week of those that repeat
		spans += [(int(t.begin) - 86400, int(t.begin) + week if t.repeated else int(t.end)) for t in others if t.end > start + week]
	for first, last in spans:
		same = [(b, e, t) for t in others for b, e in _runs(t, first, last + 86400)]
		for begin, end in _runs(entry, first, last):
			near = [run for run in same if run[0] < end and run[1] > begin]
			for at in [begin] + [run[0] for run in near if run[0] > begin]:
				together = [run[2] for run in near if run[0] <= at < run[1]]
				if len(together) + 1 > allowed:
					return list(dict.fromkeys(together)), allowed
	return None


# ---- Enigma2's timer entry: what is added to it ----
def install():
	"""When Enigma2 loads its plugins: before it reads its timers, so a recording that goes on after a restart is
	counted too."""
	try:
		from Navigation import Navigation
		from RecordTimer import RecordTimerEntry as Entry
		if getattr(Entry, "_nonameos_iptv", False):
			return
		Entry._nonameos_iptv = True
		Entry.activate = _wrap(Entry.activate, _activate)
		Entry.getNextActivation = _wrap(Entry.getNextActivation, _next_activation)
		Entry.calculateFilename = _wrap(Entry.calculateFilename, _calculate_filename)
		if before_play not in Navigation.playServiceExtensions:
			Navigation.playServiceExtensions.append(before_play)
	except Exception:
		_failed("IPTV recording is not possible on this image")


def _wrap(original, ours):
	def method(self, *args, **more):
		try:
			account = account_of(self)
		except Exception as e:   # only for a timer that is not ours (its link could not be looked up)
			log.warning("a timer's account could not be read (%s)", type(e).__name__)
			account = None
		if account is None:
			return original(self, *args, **more)
		return ours(self, account, original, *args, **more)
	method.__name__ = original.__name__
	return method


def _next_activation(entry, account, original):
	when = original(entry)
	if entry.cancelled or entry.state not in (WAITING, PREPARED):
		return when
	if entry.state == PREPARED:
		when = entry.begin - AHEAD_S
	return min(max(when, _run(entry)["next"]), max(entry.end, when))


def _calculate_filename(entry, account, original, *args, **more):
	"""Enigma2 looks only for a ".ts" of that name: a second recording would write over the first one's ".stream"."""
	path = original(entry, *args, **more)
	if not path:
		return path
	base, number = path, 1   # "_001" is what Enigma2 calls the second file of a stream that ended
	while path in _tidying or any(os.path.lexists(path + end) for end in (EXT, ".ts", "_001" + EXT)):
		number += 1
		path = "%s_%03d" % (base, number)
	entry.Filename = path
	return path


def _activate(entry, account, original):
	"""Enigma2 moves the timer to its next state when this says True."""
	try:
		if entry.state == WAITING:
			return _prepare(entry, original)
		if entry.state == PREPARED and not entry.cancelled:
			return _start(entry, account, original)
	except Exception:
		_failed("account %d: a recording could not be started", account)
		_run(entry)["opening"] = False
		_pause(entry, RETRY_S)
		return False
	was_running = entry.state == RUNNING
	done = original(entry)
	if done and was_running:
		_ended(entry, account)
	return done


def _pause(entry, seconds):
	"""The next try. Never in the past: Enigma2 would try again at once, without end."""
	_run(entry)["next"] = _now() + max(1, seconds)
	if entry.state == WAITING:
		entry.start_prepare = _run(entry)["next"]


def _prepare(entry, original):
	"""Enigma2 chooses the file name and makes its recorder ready; no connection yet."""
	found = identity(entry)
	if found:
		from Components.config import config
		store, why = _store(), ""
		info = store.channel_info(found[0], found[1]) if _alive(found) else None
		if info is None:
			why = "gone"
		elif _replaced(config):
			why = "player"
		if why:
			_tell(entry, why)
			_pause(entry, 60)
			return False
		# the account's link of today: its password or server may have changed since the timer was made
		text = _ref_text(found[0], found[1], store.stream_target(found[0], found[1]), info["name"])
		if entry.service_ref.ref.toString() != text:
			from enigma import eServiceReference
			from ServiceReference import ServiceReference
			entry.service_ref = ServiceReference(eServiceReference(text))
	# Enigma2 would take the channel on the screen away when this fails, and an internet stream needs no tuner
	entry.first_try_prepare = False
	zap, entry.always_zap = entry.always_zap, False
	try:
		done = original(entry)
	finally:
		entry.always_zap = zap
	if not done and entry.start_prepare <= _now():
		_pause(entry, RETRY_S)
	return done


def _start(entry, account, original):
	"""True when Enigma2 may open the stream now. Asked again every second until then."""
	global _starting
	run, now = _run(entry), _now()
	if now >= entry.end:   # it never got its connection
		_let_go(entry, account)
		entry.start_prepare = entry.end
		return False
	found = identity(entry)
	if found and not _alive(found):   # removed after Enigma2 made its recorder ready: its number may be another account's now
		_let_go(entry, account)
		_pause(entry, 1)   # _prepare says "gone"
		return False
	if _engine() is None:   # Enigma2 is still starting: the other recordings are not known yet
		_pause(entry, 2)
		return False
	busy, allowed = holders(account, but=entry), limit(account)
	if len(busy) >= allowed:
		run["opening"] = False
		if min(t.end for t in busy) > now + 10:
			_tell(entry, "busy")
			_pause(entry, RETRY_S)
		else:
			_pause(entry, 1)   # that one is about to end
		return False
	run["opening"] = True   # from here on nothing else gets this connection
	if _live_account() == account and len(busy) + 2 > allowed:
		_close_live(account)
	if _mono() - _closed.get(account, -GAP_S) < GAP_S or now < entry.begin - 2:
		_pause(entry, 1)
		return False
	answer = _provider(entry, account)
	if answer is None:
		_pause(entry, 1)
		return False
	fewer, run["ask"] = run["ask"].get("max"), None
	if fewer and _store().lower_connections(account, fewer):   # the provider allows fewer than at the last refresh
		_pause(entry, 1)
		return False   # counted again with the new number
	if answer == "taken":
		run["full"] = run["full"] or now
		if now - run["full"] >= LAG_S:
			_tell(entry, "taken")
			_pause(entry, RETRY_S)
		else:
			_pause(entry, 5)
		return False
	run["full"] = 0
	if answer:   # expired, refused, no room on the drive, no drive: the connection is not needed now
		run["opening"] = False
		_tell(entry, answer)
		_pause(entry, 60)
		return False
	begin, _starting = entry.begin, entry
	try:
		done = original(entry)
	finally:
		_starting = None
	if not done:   # Enigma2 moves the beginning to its next try; the viewer's own time stays
		wait, entry.begin = entry.begin - _now(), begin
		run["opening"] = False
		_pause(entry, wait)
		return False
	run.update(file=entry.Filename, size=0, grew=_mono(), since=0, problem=run["problem"] or "starting")
	log.info("account %d: a recording has the connection, %d of %d in use", account, len(busy) + 1, allowed)
	_watch(LOOK_MS)
	return True


def _close_live(account):
	from . import iptv_api
	log.info("account %d: the stream on the screen is closed for a recording", account)
	if not iptv_api.close_for_recording(account):
		_nav().stopService()   # a channel of the account in one of Enigma2's own lists
		if _broadcast:
			_broadcast({"type": "event", "event": "iptvEnded", "account": account, "key": "", "why": "recording"})
	_closed[account] = _mono()


# ---- Asking the provider, and the drive ----
def _provider(entry, account):
	"""None while it is asked, then "" (go on), "taken", "expired", "refused" or "full" (the drive)."""
	run = _run(entry)
	ask = run["ask"]
	if ask is None:
		ask = run["ask"] = {"since": _mono(), "answer": None}
		login = _store().login(account)
		threading.Thread(target=_ask, args=(ask, login, os.path.dirname(entry.Filename)), name="nonameos-iptv-ask", daemon=True).start()
	if ask["answer"] is None and _mono() - ask["since"] > ASK_S + 1:
		return ""   # it does not tell: carry on (owner)
	return ask["answer"]


def _ask(ask, login, folder):
	try:
		space = os.statvfs(folder)
	except OSError:
		ask["answer"] = "drive"   # nothing can be written there now
		return
	answer = ""
	try:
		if space.f_bavail * space.f_frsize < MIN_FREE:
			answer = "full"
		elif login["kind"] == "xtream":
			info = iptv_xtream.parse_account(iptv_fetch.get_json(iptv_xtream.api_url(login["server"], login["username"], login["password"]),
				timeout=ASK_S, max_bytes=64 * 1024, deadline=time.time() + ASK_S, insecure=login["insecure"]))
			if info["status"] == "bad answer":
				answer = ""
			elif not info["ok"]:
				answer = "expired" if info["status"].lower() == "expired" else "refused"
			else:
				ask["max"] = info["maxConnections"]
				if info["active"] is not None and info["active"] >= info["maxConnections"]:
					answer = "taken"
	except Exception as e:   # its words could hold the link
		log.info("the provider did not say how many connections are in use (%s)", type(e).__name__)
	ask["answer"] = answer


# ---- While it records ----
def _records(entry):
	return entry.state == RUNNING and not entry.justplay and getattr(entry, "_nonameos_run", None) is not None and _run(entry)["file"]


def _watch(ms):
	global _timer
	if _timer is None:
		from enigma import eTimer
		_timer = eTimer()
		_timer.callback.append(_look)
	_timer.start(ms, True)


def _recorder_told(recorder, event):
	"""Something happened to one of Enigma2's recordings: the end of a stream is seen at once, not in 5 seconds."""
	if all(job["result"] is None for job in _jobs.values()) and _engine() and any(_records(t) for t in _engine().timer_list):
		_watch(SOON_MS)


def _look():
	"""One worker for each recording folder: a drive that does not answer never hides how the others do."""
	busy, judged, wait = {}, set(), LOOK_MS
	for entry in _engine().timer_list:
		if _records(entry):
			busy.setdefault(os.path.dirname(_run(entry)["file"]), []).append(entry)
	for folder, job in list(_jobs.items()):
		if job["result"] is not None:
			del _jobs[folder]
			judged.add(folder)
			for entry in busy.get(folder, ()):
				try:
					seen = job["result"].get(_run(entry)["file"])
					if seen:
						_judge(entry, account_of(entry), *seen)
				except Exception:
					_failed("a recording could not be checked")
		elif _mono() - job["since"] >= STILL_S:
			for entry in busy.get(folder, ()):   # nobody knows whether it is written. The stream is left alone
				_tell(entry, "drive")
		else:
			wait = 500   # a drive that sleeps
	for folder in busy:
		if folder not in _jobs and folder not in judged:
			job = _jobs[folder] = {"since": _mono(), "result": None}
			threading.Thread(target=_measure, args=(job, [_run(t)["file"] for t in busy[folder]]), name="nonameos-iptv-files", daemon=True).start()
			wait = 200
	if busy:
		_watch(wait)


def _measure(job, files):
	"""{ path: (size, did Enigma2 begin a second file by itself?, free bytes) }"""
	found = {}
	for path in files:
		try:
			space = os.statvfs(os.path.dirname(path))
			size = os.stat(path + EXT).st_size
			found[path] = (size, os.path.lexists(path + "_001" + EXT), space.f_bavail * space.f_frsize)
		except OSError:
			found[path] = (0, False, None)   # the drive is gone
	job["result"] = found


def _judge(entry, account, size, restarted, free):
	run, now = _run(entry), _mono()
	if size > run["size"]:
		run["size"], run["grew"] = size, now
		run["since"] = run["since"] or now
		if now - run["since"] >= FINE_S:
			run["tries"] = 0
		if run["problem"]:   # data comes: now it is true that it records
			run["problem"] = run["told"] = ""
			run["any"] = True
			from . import timers
			timers.really_started(entry)
	still = now - run["grew"]
	full = free is not None and free < MIN_FREE
	if restarted:
		_again(entry, account, "ended")
	elif still >= STILL_S:
		_tell(entry, "full" if full else "drive" if free is None else "silent")
		if still >= STUCK_S:
			_again(entry, account, "silent")


def _again(entry, account, why):
	"""The stream has ended or gives nothing: closed, and opened again after a pause as a new file."""
	run = _run(entry)
	pause = min(MAX_PAUSE_S, FIRST_PAUSE_S * 2 ** run["tries"])
	run["tries"] = min(run["tries"] + 1, 10)
	log.info("account %d: a recording gets no data (%s), again in %d s", account, why, pause)
	run["problem"] = run["problem"] if run["problem"] not in ("", "starting") else "ended"
	entry.start_prepare = run["next"] = _now() + pause   # first: Enigma2 looks for the next one when one stops
	_let_go(entry, account)
	engine = _engine()
	engine.timer_list.sort()
	engine.calcNextActivation()
	from . import timers
	timers._changed()


def _let_go(entry, account):
	"""Back to waiting: the recorder is closed; what it wrote stays, empty files go."""
	run, recorder = _run(entry), entry.record_service
	entry.state = WAITING
	run["opening"], run["ask"], run["since"] = False, None, 0
	if recorder:
		_nav().stopRecordService(recorder)
		entry.record_service = None
		entry.rec_ref = None
	_closed[account] = _mono()
	run["file"] = ""
	_tidy(entry.Filename)


def release(entry):
	"""takeover.py: a recording that is ready to start is not wanted: back to waiting, without its empty file."""
	account = account_of(entry)
	if account is not None:
		return _let_go(entry, account)
	recorder, entry.state = entry.record_service, WAITING
	if recorder:
		_nav().stopRecordService(recorder)
		entry.record_service = None
		entry.rec_ref = None
	_tidy(entry.Filename, ".ts")


def _ended(entry, account):
	run = _run(entry)
	run["opening"] = False
	_closed[account] = _mono()
	if run["file"]:
		_tidy(run["file"])
	if not run["any"] and not entry.cancelled:
		log.info("account %d: nothing was recorded", account)


def recorded(entry):
	"""Did data come? None for a timer that is not ours."""
	run = getattr(entry, "_nonameos_run", None)
	return None if run is None else run["any"]


def problem(entry):
	"""Why a recording that is due does not record: "" or one word for the UI."""
	run = getattr(entry, "_nonameos_run", None)
	return run["problem"] if run and run["begin"] == entry.begin else ""


def _tell(entry, why):
	run = _run(entry)
	run["problem"] = why
	if run["told"] == why:
		return
	run["told"] = why
	log.info("an IPTV recording does not record: %s", why)
	from . import timers
	timers._changed()
	if _broadcast:
		seen = timers.view(entry)
		_broadcast({"type": "event", "event": "recordingProblem", "why": why, "name": seen["name"], "channel": seen["channel"]})


# ---- Empty files ----
def _tidy(path, ext=EXT):
	if path and path not in _tidying:
		_tidying.add(path)
		threading.Thread(target=_tidy_work, args=(path, ext), name="nonameos-iptv-tidy", daemon=True).start()


def _tidy_work(path, ext):
	try:
		tidy(path, ext)
	except Exception as e:
		log.warning("empty files of a recording stay (%s)", type(e).__name__)
	finally:
		_tidying.discard(path)


def tidy(path, ext=EXT):
	"""Of this one recording only: the file Enigma2 made before any data came, and the pieces it began by itself.
	A piece with something in it stays, and gets the title of the recording; only empty files are deleted."""
	base, meta = path, path + ext + ".meta"
	while os.path.lexists(base + ext) or os.path.lexists(base + ext + ".meta"):
		video = base + ext
		if os.path.exists(video) and os.path.getsize(video) > 0:
			if base != path and os.path.exists(meta) and not (os.path.exists(video + ".meta") and os.path.getsize(video + ".meta")):
				shutil.copyfile(meta, video + ".meta")
				written = os.path.getmtime(video)
				os.utime(video + ".meta", (written, written))   # the list reads the length of a piece from these times
		else:
			for name in (video, base + ".eit"):
				if os.path.lexists(name):
					os.remove(name)
			if base != path and os.path.lexists(video + ".meta"):
				os.remove(video + ".meta")
		# Enigma2 writes the guide text of a piece under these odd names
		for name in (base + ".streameit", video + ".metaeit"):
			if base != path and os.path.lexists(name):
				os.remove(name)
		base += "_001"
		if ext != EXT:
			break   # only the recorder for internet streams begins pieces by itself
	if os.path.lexists(meta) and not os.path.lexists(path + ext):
		os.remove(meta)


def start(broadcast):
	global _broadcast
	_broadcast = broadcast
	events = getattr(_nav(), "record_event", None)
	if events is not None and _recorder_told not in events:
		events.append(_recorder_told)
	_watch(LOOK_MS)   # recording since before the bridge
