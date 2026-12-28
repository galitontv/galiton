# NoNameOS bridge: Enigma2's timers for our UI (Record, Remind and the Timers screen; owner's yes 25 Dec).
# Enigma2 keeps the timers, does the recording and decides about tuner conflicts; this file only asks it and
# passes its answer on. There is no timer engine of our own.
# SECURITY-CRITICAL (human review): timers can be added, changed and deleted here. Rules:
#  - Enigma2's timers have no number of their own. Each gets one while Enigma2 runs ("<start>-<n>", in memory
#    only), and a change must name that number AND the channel and start time the viewer saw: anything else is
#    refused, so a timer the viewer did not choose is never changed or deleted.
#  - No links leave the box: channel references and names go through iptv_play.safe_ref / safe_name.
#  - Titles and channels are never logged, only counts and what was done.
import os
import time

from . import api, iptv_record, localfs
from .iptv_play import is_hidden_ref, is_stream_ref, safe_name, safe_ref
from .log import get_logger

log = get_logger("timers")

MAX_TIMERS = 300          # what one answer holds
MAX_NAME = 200
MAX_DESCRIPTION = 400
MAX_LENGTH_S = 24 * 3600   # one recording
MAX_AHEAD_S = 366 * 24 * 3600
MAX_TURN_OFF = 20
SOON_S = 60               # starts within a minute: a drive must be there now
LATE_S = 10               # a recording that has not started this long after its time is told as "late"
WAITING, PREPARED, RUNNING, ENDED = 0, 1, 2, 3   # Enigma2's timer.TimerEntry states

_broadcast = None
_notices = False          # we tell when a timer starts (Enigma2's own message is off)
_boot = "%x" % int(time.time() * 1000)   # so a number from before an Enigma2 restart never fits again
_next = [0]
_now = time.time                         # the tests replace the clock


def _engine():
	nav = getattr(api.session, "nav", None)
	return getattr(nav, "RecordTimer", None)


def _id(entry):
	number = getattr(entry, "_nonameos_id", None)
	if number is None:
		_next[0] += 1
		number = "%s-%d" % (_boot, _next[0])
		entry._nonameos_id = number
	return number


def _all(engine):
	"""Every timer of this box: the active ones, then the finished and turned off ones."""
	found = {}
	for entry in list(engine.timer_list) + list(engine.processed_timers):
		found[id(entry)] = entry
	return list(found.values())


def _ref(entry):
	return entry.service_ref.ref.toString() if entry.service_ref else ""


def _shown_ref(entry):
	"""The channel as the UI knows it: never a link."""
	return iptv_record.shown_ref(entry) or safe_ref(_ref(entry))


def _kind(entry):
	return "remind" if entry.justplay else "record"


def _state(entry):
	if entry.state in (PREPARED, RUNNING):
		return "running" if entry.state == RUNNING else "prepared"
	if entry.disabled:
		return "off"
	# Enigma2 notices up to 100 s late that the time of one it could not start is over
	over = not entry.justplay and not entry.repeated and entry.end <= _now()
	return "done" if entry.state == ENDED or over else "waiting"


def view(entry):
	"""One timer as the UI gets it."""
	ref = _ref(entry)
	try:
		channel = entry.service_ref.getServiceName() or ""
	except Exception:
		channel = ""
	state = _state(entry)
	begin, end = int(entry.begin), int(entry.end)
	return {
		"id": _id(entry), "kind": _kind(entry), "state": state,
		"name": str(entry.name or "")[:MAX_NAME], "description": str(entry.description or "")[:MAX_DESCRIPTION],
		"ref": _shown_ref(entry), "channel": safe_name(ref, channel) or "",
		# an IPTV recording that is due but gets no data: "starting", or why not (iptv_record.py)
		"problem": iptv_record.problem(entry) if state in ("waiting", "prepared", "running") else "",
		"begin": begin, "end": end, "repeated": int(entry.repeated) & 127, "eit": entry.eit,
		# Enigma2 could not start it: no drive, no tuner, no signal. It keeps trying until the end.
		# Of a finished one: it never started
		"late": state in ("waiting", "prepared") and not entry.justplay and begin + LATE_S < _now() < end
			or state == "done" and (entry.state == WAITING or getattr(entry, "_nonameos_missed", False)),
		"wake": entry.zap_wakeup in ("always", "from_standby"),
	}


# ---- Where recordings go ----
def _mounts(mounts_file="/proc/mounts"):
	"""[(mount point, on the box itself?, kind, read-only?)]"""
	table = localfs.mount_table(mounts_file) or {}
	rows = []
	try:
		with open(mounts_file) as handle:
			lines = handle.read().splitlines()
	except OSError:
		return rows
	for line in lines:
		fields = line.split()
		if len(fields) >= 4:
			point = localfs._unescape(fields[1])
			rows.append((point, table.get(point, False), fields[2], "ro" in fields[3].split(",")))
	return rows


def _mount_of(path, rows):
	best = None
	for row in rows:
		if path == row[0] or path.startswith(row[0].rstrip("/") + "/"):
			if best is None or len(row[0]) >= len(best[0]):
				best = row
	return best


def record_path():
	"""Enigma2's own choice of folder for a new timer: (folder of the timer or None, folder to look at)."""
	from Components.UsageConfig import defaultMoviePath, preferredTimerPath
	own = preferredTimerPath()
	return own, own or defaultMoviePath()


def full_drive(rows):
	"""Without a hard disk Enigma2 looks for the largest drive with room, and passes over one without a free byte:
	it is there all the same. -> its row or None."""
	for row in rows:
		if row[1] and not row[3] and row[0].startswith("/media/"):
			space = os.statvfs(row[0])
			if space.f_blocks and not space.f_bavail:
				return row
	return None


def drive(mounts_file="/proc/mounts"):
	"""Is there somewhere to record? { state: "ok" | "none" | "unknown", free, total (bytes), fat }.
	"unknown" when recordings may go to a network share: one that stopped answering would freeze the whole
	box, so it is not looked at (localfs.py); Enigma2 decides when the recording starts."""
	try:
		rows = _mounts(mounts_file)
		if any(not row[1] and row[0].startswith("/media") for row in rows):
			from Components.config import config
			from Components.UsageConfig import preferredTimerPath
			first = preferredTimerPath() or config.usage.default_path.value or "/hdd"
			if not localfs.local_real(first, localfs.mount_table(mounts_file)):
				return {"state": "unknown"}
		path = record_path()[1]
		mount = _mount_of(os.path.realpath(path), rows) if path else None
		# Enigma2's own rule (RecordTimer.findSafeRecordPath): never into the box's own memory
		if mount is None or mount[0] in ("/", "/media") or mount[3]:
			mount = full_drive(rows)
		if mount is None:
			return {"state": "none"}
		if not mount[1]:
			return {"state": "unknown"}
		space = os.statvfs(mount[0])
		return {"state": "ok", "free": space.f_bavail * space.f_frsize, "total": space.f_blocks * space.f_frsize,
			"fat": mount[2] in ("vfat", "msdos")}
	except Exception:
		log.exception("where recordings go could not be read")
		return {"state": "unknown"}


def _margins():
	try:
		from Components.config import config
		recording = config.recording
		return {"before": int(recording.margin_before.value), "after": int(recording.margin_after.value)}
	except Exception:
		return {"before": 0, "after": 0}


def timers(msg=None):
	engine = _engine()
	if engine is None:
		return {"error": "no timers on this box"}
	found = []
	for entry in _all(engine)[:MAX_TIMERS]:
		try:
			found.append(view(entry))
		except Exception:
			log.exception("a timer could not be read")
	return {"timers": found, "drive": drive(), "margins": _margins()}


def _remember(entry):
	"""Enigma2 calls every timer whose time is over "done", also one it could never start."""
	data = iptv_record.recorded(entry) if entry is not None else None
	if data is not None:   # an IPTV one: Enigma2 says "running" before any data comes
		entry._nonameos_missed = entry.state == ENDED and not data
	elif entry is not None and entry.state == RUNNING:
		entry._nonameos_ran = True
	elif entry is not None and entry.state == ENDED and not entry.justplay:
		entry._nonameos_missed = not getattr(entry, "_nonameos_ran", False)


def _changed(entry=None, *args):
	"""Something about the timers changed (a recording started or ended, or we changed one): clients read again.
	One that just started: our own small notice in place of Enigma2's message box (owner, 25 Dec)."""
	_remember(entry)
	if not _broadcast:
		return
	_broadcast({"type": "event", "event": "timersChanged"})
	if entry is not None and entry.state == RUNNING and iptv_record.recorded(entry) is None:
		_tell_started(entry)


def _tell_started(entry, again=False):
	try:
		if _notices and _broadcast and (again or getattr(entry, "_nonameos_told", None) != entry.begin):
			entry._nonameos_told = entry.begin
			seen = view(entry)
			_broadcast({"type": "event", "event": "timerStarted", "kind": seen["kind"], "name": seen["name"], "channel": seen["channel"],
				"ref": seen["ref"]})
	except Exception:
		log.exception("the notice of a started timer could not be sent")


def really_started(entry):
	"""iptv_record.py: data comes (for the first time, or again)."""
	_changed()
	_tell_started(entry, True)


# ---- Changes ----
class Refused(Exception):
	"""A request that is not carried out: the words of the answer, and the timers in the way."""

	def __init__(self, error, conflict=None, **more):
		Exception.__init__(self, error)
		self.reply = dict(more, error=error)
		if conflict is not None:
			self.reply["conflict"] = [view(entry) for entry in conflict]


def _text(value, limit):
	"""SECURITY-CRITICAL: a title for timers.xml. One control character in it would make the file unreadable
	for Enigma2 at the next start, and every timer would be lost."""
	if value is None:
		return ""
	if not isinstance(value, str):
		raise Refused("bad request")
	kept = "".join(c if c.isprintable() else " " for c in value[:limit * 2])
	return " ".join(kept.split())[:limit]


def _number(value, low, high):
	if isinstance(value, float) and value.is_integer():
		value = int(value)   # the UI's numbers arrive as 1.7e9
	if isinstance(value, bool) or not isinstance(value, int) or not low <= value <= high:
		raise Refused("bad request")
	return value


def _find(engine, wanted):
	"""SECURITY-CRITICAL: the timer the viewer chose: its number, channel and start time must all still fit."""
	if isinstance(wanted, dict) and isinstance(wanted.get("id"), str):
		for entry in _all(engine):
			if getattr(entry, "_nonameos_id", None) == wanted["id"]:
				if _shown_ref(entry) == wanted.get("ref") and int(entry.begin) == wanted.get("begin"):
					return entry
				break
	raise Refused("timer not found")


def _times(msg, kind):
	"""(begin, end, repeat days, wake) of a request, checked."""
	now = int(_now())
	begin = _number(msg.get("begin"), now - MAX_LENGTH_S, now + MAX_AHEAD_S)
	repeated = _number(msg.get("repeated", 0), 0, 127)
	if kind == "remind":
		if begin <= now and not repeated:
			raise Refused("past")
		return begin, begin, repeated
	end = _number(msg.get("end"), begin + 60, begin + MAX_LENGTH_S)
	if end <= now and not repeated:
		raise Refused("past")
	return begin, end, repeated


def _set_times(entry, begin, end, repeated):
	entry.begin, entry.end, entry.repeatedbegindate = begin, end, begin
	entry.resetRepeated()
	entry.repeated = repeated
	entry.processRepeated()   # a repeating one: on to its first day


def _to_turn_off(engine, wanted, but=None):
	"""The other timers the viewer gives up for this one. Never one that is recording or about to."""
	if not isinstance(wanted, list) or len(wanted) > MAX_TURN_OFF:
		raise Refused("bad request")
	found = []
	for one in wanted:
		entry = _find(engine, one)
		if entry is but or entry.state in (PREPARED, RUNNING):
			raise Refused("running")
		if entry not in found and not entry.disabled:
			found.append(entry)
	return found


def _check(engine, entry, giving_up, double=True):
	"""Enigma2's own check with the other timers, before anything is changed."""
	from Components.TimerSanityCheck import TimerSanityCheck
	rest = [t for t in engine.timer_list if t is not entry and t not in giving_up]
	check = TimerSanityCheck(rest, entry)
	if not check.check():
		raise Refused("conflict", [t for t in check.getSimulTimerList() if t is not entry])
	if double and check.doubleCheck():
		raise Refused("double")
	busy = iptv_record.in_the_way(entry, rest)   # an internet channel needs no tuner, but a connection of its account
	if busy:
		raise Refused("conflict", busy[0], connections=busy[1])


def _connection(entry, msg):
	"""SECURITY-CRITICAL: a recording that starts now and needs the connection of the stream on the screen: only when
	the viewer has said so (closeLive). For a later one the viewer is asked a minute before (takeover.py)."""
	if entry.justplay or entry.disabled or entry.begin > _now() + SOON_S or not iptv_record.live_in_the_way(entry):
		return
	if msg.get("closeLive") is not True:
		raise Refused("connection", connections=iptv_record.limit(iptv_record.account_of(entry)))
	entry._nonameos_asked = entry.begin   # takeover.py has nothing more to say


def _turn_off(engine, entries):
	for entry in entries:
		entry.disable()
		engine.timeChanged(entry)


def _instead(engine, giving_up, work, undo):
	"""Turns off what the viewer gives up and does the change. When something fails on the way (the timer file cannot be
	written), everything is as before: no timer stays off for a recording that is not there."""
	try:
		_turn_off(engine, giving_up)
		return work()
	except Exception:
		undo()
		for other in giving_up:
			if other.disabled:
				other.enable()
				engine.timeChanged(other)
		raise


def _service(ref, kind):
	"""SECURITY-CRITICAL: the channel to record or switch to -> (service, flag or None). Only one of the box's own
	lists, or a channel of an IPTV account to record (iptv_record.py keeps its connections). Never an internet
	channel of Enigma2's own lists: which account it would use is not known."""
	from enigma import eServiceReference
	from ServiceReference import ServiceReference
	from .control import _in_bouquets
	if not isinstance(ref, str) or not ref or len(ref) > 1000:
		raise Refused("bad request")
	if ref.startswith("iptv:") and kind == "record":
		account, _, key = ref[5:].partition(":")
		try:
			if not account.isdigit():
				raise ValueError("bad request")
			return iptv_record.service(int(account), key)
		except ValueError as error:
			raise Refused(str(error))
	if ref.startswith("iptv:") or is_stream_ref(ref) or is_hidden_ref(ref):
		raise Refused("iptv")
	real = _in_bouquets(ref)
	if not real:
		raise Refused("not in bouquets")
	service = eServiceReference(real)
	if not service.flags & eServiceReference.isGroup and service.getPath():
		raise Refused("iptv" if "//" in service.getPath() else "not in bouquets")
	return ServiceReference(service), None


def _add(engine, msg):
	from Components.UsageConfig import preferredTimerPath
	from RecordTimer import AFTEREVENT, RecordTimerEntry
	kind = msg.get("kind")
	if kind not in ("record", "remind"):
		raise Refused("bad request")
	if len(_all(engine)) >= MAX_TIMERS:
		raise Refused("too many")
	service, flag = _service(msg.get("ref"), kind)
	begin, end, repeated = _times(msg, kind)
	if kind == "record" and not repeated:
		begin = max(begin, int(_now()))   # already on: Enigma2 keeps this time as the recording's own beginning
	eit = msg.get("eit")
	eit = None if eit is None else _number(eit, 0, 65535)
	if kind == "record" and drive()["state"] == "none" and (begin <= _now() + SOON_S or msg.get("saveAnyway") is not True):
		raise Refused("no drive")
	name = _text(msg.get("name"), MAX_NAME) or _text(service.getServiceName(), MAX_NAME)
	description = _text(msg.get("description"), MAX_DESCRIPTION)
	remind = kind == "remind"
	entry = RecordTimerEntry(service, begin, end, name, description, eit, justplay=remind,
		afterEvent=AFTEREVENT.NONE if remind else AFTEREVENT.AUTO, dirname=None if remind else preferredTimerPath(),
		zap_wakeup="always" if not remind or msg.get("wake") is True else "never")
	if flag:
		entry.flags.add(flag)
	_set_times(entry, begin, end, repeated)
	giving_up = _to_turn_off(engine, msg.get("turnOff") or [])
	_check(engine, entry, giving_up)
	_connection(entry, msg)

	def add():
		conflict = engine.record(entry)   # saves the timers itself
		if entry not in _all(engine):   # cannot happen after the check
			raise Refused("conflict" if conflict else "double", conflict and [t for t in conflict if t is not entry])
		return entry

	def undo():
		if entry in _all(engine):
			from RecordTimer import AFTEREVENT
			entry.afterEvent = AFTEREVENT.NONE
			try:
				engine.removeEntry(entry)   # closes its recorder too, when it was to begin right now
			except Exception:
				pass   # the timer file again; the entry is off the list by then
	return _instead(engine, giving_up, add, undo)


def _change(engine, msg):
	"""Times, repeat days and "wake up" of a timer. Of one that is recording only the end."""
	entry = _find(engine, msg.get("timer"))
	if _state(entry) == "done":
		raise Refused("past")
	busy = entry.state in (PREPARED, RUNNING)
	old = (entry.begin, entry.end, entry.repeated, entry.repeatedbegindate, entry.zap_wakeup, entry.findRunningEvent)

	def undo():
		entry.begin, entry.end, entry.repeated, entry.repeatedbegindate, entry.zap_wakeup, entry.findRunningEvent = old
		entry.timeChanged()

	def save():
		engine.timeChanged(entry)
		engine.saveTimer()
	giving_up = _to_turn_off(engine, msg.get("turnOff") or [], entry)
	if busy:
		if entry.justplay:
			raise Refused("running")
		end = _number(msg.get("end"), int(entry.begin) + 60, int(entry.begin) + MAX_LENGTH_S)
		if end <= _now():
			raise Refused("past")
	else:
		begin, end, repeated = _times(msg, _kind(entry))
	try:
		if busy:
			entry.end = end
		else:
			_set_times(entry, begin, end, repeated)
			if entry.justplay:
				entry.zap_wakeup = "always" if msg.get("wake") is True else "never"
		if not entry.disabled:
			_check(engine, entry, giving_up, double=False)
			if not busy:
				_connection(entry, msg)
	except Exception:
		undo()
		raise

	def back():
		undo()
		engine.timeChanged(entry)
	_instead(engine, giving_up, save, back)
	return entry


def _delete(engine, msg):
	"""Off the list. One that is recording stops; what it recorded stays on the drive."""
	from RecordTimer import AFTEREVENT
	entry = _find(engine, msg.get("timer"))
	entry.afterEvent = AFTEREVENT.NONE   # stopping by hand never puts the box to sleep
	engine.removeEntry(entry)            # saves the timers itself


def _stop(engine, msg):
	stop_entry(engine, _find(engine, msg.get("timer")))


def stop_entry(engine, entry):
	"""Stops the recording that runs. A repeating one waits for its next day (as Enigma2's own timer list does)."""
	from RecordTimer import AFTEREVENT
	if entry.state != RUNNING:
		raise Refused("not running")
	after, entry.afterEvent = entry.afterEvent, AFTEREVENT.NONE   # stopping by hand never puts the box to sleep
	if not entry.repeated:
		return engine.removeEntry(entry)   # saves the timers itself
	try:
		entry.enable()
		entry.processRepeated(findRunningEvent=False)
		engine.doActivate(entry)
	finally:
		entry.afterEvent = after
	engine.timeChanged(entry)
	engine.saveTimer()


def _turn(engine, msg):
	entry = _find(engine, msg.get("timer"))
	if entry.state in (PREPARED, RUNNING):
		raise Refused("running")
	if msg.get("on") is not True:
		if not entry.disabled:
			_turn_off(engine, [entry])
			engine.saveTimer()
		return entry
	if not entry.disabled:
		return entry
	if not entry.repeated and (entry.begin if entry.justplay else entry.end) <= _now():
		raise Refused("past")
	giving_up = _to_turn_off(engine, msg.get("turnOff") or [], entry)
	old = (entry.begin, entry.end)

	def undo():
		entry.disable()
		entry.begin, entry.end = old
		entry.timeChanged()

	def save():
		engine.timeChanged(entry)
		engine.saveTimer()
	entry.enable()
	try:
		entry.processRepeated()
		_check(engine, entry, giving_up)
		_connection(entry, msg)
	except Exception:
		undo()
		raise

	def back():
		undo()
		engine.timeChanged(entry)
	_instead(engine, giving_up, save, back)
	return entry


def _asked(what, work):
	def handler(msg):
		engine = _engine()
		if engine is None:
			return {"error": "no timers on this box"}
		try:
			entry = work(engine, msg)
		except Refused as refused:
			log.info("timer %s refused: %s", what, refused)
			return refused.reply
		except Exception:
			log.exception("timer %s failed", what)
			_changed()
			return {"error": "failed"}
		_changed()
		log.info("timer %s done, %d timers", what, len(_all(engine)))
		return {"ok": True, "timer": view(entry)} if entry is not None else {"ok": True}
	return handler


def start(broadcast):
	global _broadcast, _notices
	_broadcast = broadcast
	engine = _engine()
	if engine is None or _changed in engine.on_state_change:
		return
	engine.on_state_change.append(_changed)
	for entry in engine.timer_list:   # recording since before the bridge
		_remember(entry)
	try:
		# Our own notice instead of Enigma2's message box over our UI. Only in memory: the box's settings file
		# keeps the viewer's choice, and who turned the message off gets no notice from us either.
		from Components.config import config
		_notices = bool(config.usage.show_message_when_recording_starts.value)
		config.usage.show_message_when_recording_starts.value = False
	except Exception:
		log.exception("Enigma2's own recording message could not be turned off")


# Changes: only for the client that holds the remote (server.STRICT_OWNER)
api.HANDLERS.update({"timers": timers, "timerAdd": _asked("add", _add), "timerChange": _asked("change", _change),
	"timerDelete": _asked("delete", _delete), "timerStop": _asked("stop", _stop), "timerTurn": _asked("turn", _turn)})
