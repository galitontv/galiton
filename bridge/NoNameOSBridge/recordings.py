# NoNameOS bridge: the TV recordings on the box's drives, for our Recordings screen (owner's yes 25 Dec).
# Reading only (playing: recordings_play.py; deleting, restoring and stopping: recordings_delete.py). Enigma2 records and plays; this file lists what its small files next to each recording
# say (.meta: title, channel, time, length; .cuts: where the viewer stopped). The video itself is never read.
# A drive that sleeps, or a network share that stopped answering, makes every look at it wait. So each folder is
# read by its own short worker thread and Enigma2 never waits: a client asks, and asks again until it is there.
# A worker that hangs on a dead share stays alone: no second one starts for that folder.
# SECURITY-CRITICAL (human review):
#  - Only Enigma2's own recording folders (its settings, never a path from a client), without their subfolders.
#    "Recently deleted" is Enigma2's own trash folder on the same drive (Tools/Trashcan.py), read the same way.
#  - A client gets a number per recording, never a path; recordingInfo only knows the numbers given out.
#  - Channel references and names go through iptv_play.safe_ref / safe_name. Titles are never logged.
import hashlib
import os
import stat
import struct
import threading
import time
from urllib.parse import unquote

from . import api, iptv_record, localfs
from .iptv_play import is_stream_ref, safe_name, safe_ref
from .log import get_logger
from .timers import RUNNING, _engine, _mount_of, _mounts, full_drive

log = get_logger("recordings")

MAX_SHOWN = 500          # newest first; the answer says how many there are
MAX_NAME = 200
MAX_DESCRIPTION = 300
MAX_TEXT = 4000          # the guide text of one recording
MAX_META = 16 * 1024
MAX_CUTS = 256 * 1024
MAX_LENGTH_S = 24 * 3600
SILENT_S = 12            # a folder that takes longer: show the others and say so
PTS = 90000              # Enigma2 counts video time in 1/90000 s
VIDEOS = (".ts", ".stream")   # what Enigma2 calls a recording of a TV channel, and of an internet channel
LAST_POSITION = 3        # .cuts: the mark where the viewer stopped

_jobs = {}               # folder as in Enigma2's settings -> {"since": time or None, "result": {...} or None, "again": bool}
_known = {}              # number of a recording -> (path, on the box's own drive?, where the viewer stopped in 1/90000 s)
_deleted = {}            # number of a deleted one -> (path, the recording folder of its drive)
_mounts_file = "/proc/mounts"
_clock = time.monotonic


def split(path):
	"""(path without its ending, ".ts" or ".stream")"""
	return os.path.splitext(path)


# ---- In the worker: small files only ----
def _text(raw, limit):
	text = raw.decode("utf-8", "replace") if isinstance(raw, bytes) else str(raw or "")
	return " ".join("".join(c if c.isprintable() else " " for c in text[:limit * 2]).split())[:limit]


def _head(path, limit):
	try:
		with open(path, "rb") as f:
			return f.read(limit)
	except OSError:
		return None


def _count(line):
	try:
		return max(0, int(line))
	except ValueError:
		return 0


def _position(base):
	"""Where the viewer stopped (1/90000 s), or None: Enigma2's last mark of that kind."""
	data = _head(base + ".cuts", MAX_CUTS) or b""
	found = None
	for at, kind in struct.iter_unpack(">QI", data[:len(data) - len(data) % 12]):
		if kind == LAST_POSITION:
			found = at
	return found


def _measured(base):
	"""Length in seconds from the first and last entry of Enigma2's jump table (.ap), 0 when there is none."""
	try:
		with open(base + ".ap", "rb") as f:
			size = os.fstat(f.fileno()).st_size // 16 * 16
			if size < 32:
				return 0
			first = struct.unpack(">QQ", f.read(16))[1]
			f.seek(size - 16)
			last = struct.unpack(">QQ", f.read(16))[1]
		return (last - first) % (1 << 33) // PTS
	except (OSError, struct.error):
		return 0


def _one(path, info, resume):
	"""One recording, or None when it is a video that Enigma2 did not record (no .meta)."""
	meta = _head(path + ".meta", MAX_META)
	if meta is None:
		return None
	lines = meta.split(b"\n")
	lines += [b""] * (7 - len(lines))
	parts = lines[0].decode("utf-8", "replace").strip().split(":")
	ref = ":".join(parts[:10]) + ":" if len(parts) >= 10 else ""
	if len(parts) > 10 and parts[10]:   # an internet channel: its link is part of the reference
		ref += parts[10]
	channel = _text(unquote(":".join(parts[11:])), MAX_NAME)
	begin = _count(lines[3]) or int(info.st_mtime)
	# Enigma2 writes the length only after its own list was opened, and with the size it was measured at
	length = _count(lines[5]) // PTS if _count(lines[6]) == info.st_size else 0
	if not length:
		started = begin
		if path.endswith(".stream"):   # after a break in the stream Enigma2 goes on in a new file, with the same begin
			try:
				made = int(os.stat(path + ".meta").st_mtime)
				started = max(begin, made) if made <= info.st_mtime else begin
			except OSError:
				pass
		written = max(0, int(info.st_mtime) - started)
		length = _measured(path)
		if not length or written and length > written + 120:
			length = written
	position = _position(path)
	played = resume.get(os.path.basename(path))   # Enigma2's own memory is newer than the file
	if played:
		position = played[0]
		length = length or played[1] // PTS
	return {
		"id": hashlib.sha1(path.encode("utf-8", "surrogateescape")).hexdigest()[:16],
		"name": _text(lines[1], MAX_NAME) or _text(split(os.path.basename(path))[0], MAX_NAME),
		"description": _text(lines[2], MAX_DESCRIPTION),
		"ref": safe_ref(ref), "channel": safe_name(ref, channel) or "",
		"begin": begin, "length": length if 0 < length <= MAX_LENGTH_S else 0, "size": info.st_size,
		"position": -1 if position is None else int(position // PTS),
		"_path": path, "_position": position or 0, "_changed": int(info.st_ctime),
	}


def _list(folder, resume):
	"""([the newest recordings in one folder], are there more?)"""
	files = []
	with os.scandir(folder) as entries:
		for entry in entries:
			if entry.name.endswith(VIDEOS) and not entry.name.startswith("."):
				try:
					info = entry.stat(follow_symlinks=False)
				except OSError:
					continue
				if stat.S_ISREG(info.st_mode):
					files.append((info.st_mtime, os.path.join(folder, entry.name), info))
	files.sort(key=lambda f: f[0], reverse=True)
	items = []
	for _, path, info in files:
		if len(items) >= MAX_SHOWN:
			return items, True
		try:
			item = _one(path, info, resume)
			if item:
				items.append(item)
		except Exception as e:   # its words could hold the title
			log.warning("a recording could not be read: %s", type(e).__name__)
	return items, False


def trash_folder(folder):
	"""Enigma2's trash for a recording folder: on the same drive, there or not. Only in a worker."""
	from Tools.Trashcan import getTrashFolder
	return getTrashFolder(folder)


def _deleted_ones(real, resume):
	"""(trash folder, [what is in it])"""
	trash = ""
	try:
		trash = trash_folder(real)
		if os.path.isdir(trash) and not os.path.islink(trash):
			return trash, _list(trash, resume)[0]
	except Exception as e:
		log.warning("the deleted recordings could not be read: %s", type(e).__name__)
	return trash, []


def _read_folder(wanted, find, resume, reserve=0):
	"""What is in one recording folder and in its drive's trash. `find` is Enigma2's own way from its setting to a
	folder that is there. reserve: with less free than this, Enigma2 empties the trash after the next recording."""
	folder, rows = find(wanted), _mounts(_mounts_file)
	if not folder:   # not one drive with room: a full one still shows what is on it, to make room
		full = full_drive(rows)
		if full is None:
			return {"state": "none"}
		folder = os.path.join(full[0], "movie")
		folder = folder if os.path.isdir(folder) else full[0]
	real = os.path.realpath(folder)
	mount = _mount_of(real, rows)
	# Enigma2's own rule: never into the box's own memory
	if mount is None or mount[0] in ("/", "/media") or not os.path.isdir(real):
		return {"state": "none"}
	space = os.statvfs(real)
	items, more = _list(real, resume)
	trash, deleted = _deleted_ones(real, resume)
	for item in items + deleted:
		item["tight"] = space.f_bfree * space.f_bsize < reserve
	return {"state": "ok", "real": real, "items": items, "more": more, "trash": trash, "deleted": deleted,
		"drive": {"state": "ok", "network": not mount[1], "mount": mount[0] if mount[1] else "",
			"free": space.f_bavail * space.f_frsize, "total": space.f_blocks * space.f_frsize}}


def _work(job, wanted, find, resume, reserve, folders=()):
	started = _clock()
	try:
		result = _read_folder(wanted, find, resume, reserve)
	except Exception as e:   # unplugged while reading, no rights...: never with the path in the log
		log.warning("a recording folder could not be read: %s", type(e).__name__)
		result = {"state": "failed"}
	log.info("recordings read: %d in %.1f s (%s)", len(result.get("items", ())), _clock() - started, result["state"])
	job["result"] = result
	job["since"] = None
	_resolve(folders)   # last: one of them may be on a share that does not answer


# ---- In Enigma2's main loop: nothing here looks at a drive ----
def _wanted():
	"""[(folder in Enigma2's settings, Enigma2 looks for another one when it is missing?)], the usual one first."""
	from Components.config import config
	from Components.UsageConfig import preferredInstantRecordPath, preferredTimerPath
	default = config.usage.default_path.value or ""
	own = [p for p in (preferredTimerPath(), preferredInstantRecordPath()) if p and p != default]
	return [(default, True)] + [(p, False) for p in dict.fromkeys(own)]


def _resume_points():
	"""{file name: (position, length)} from Enigma2's memory of what was played."""
	found = {}
	try:
		from Screens.InfoBarGenerics import resumePointsInstance
		for ref, point in sorted(resumePointsInstance.resumePointCache.items(), key=lambda item: item[1][0]):   # the newest wins
			parts = ref.split(":")
			if len(parts) > 10 and parts[10].startswith("/"):
				found[os.path.basename(unquote(parts[10]))] = (int(point[1] or 0), int(point[2] or 0))
	except Exception:
		log.exception("resume points not read")
	return found


def _trash_rules():
	"""(days until Enigma2 erases a deleted recording, bytes that must be free or it erases them sooner)"""
	try:
		from Components.config import config
		return max(0, int(config.usage.movielist_trashcan_days.value)), int(config.usage.movielist_trashcan_reserve.value) << 30
	except Exception:
		log.exception("the rules of Enigma2's trash could not be read")
		return 8, 40 << 30


def _start_reading():
	from Tools.Directories import defaultRecordingLocation
	wanted, resume, reserve = _wanted(), _resume_points(), _trash_rules()[1]
	folders = {os.path.dirname(entry.Filename) for entry in _recording_now()}
	for gone in set(_jobs) - {folder for folder, _ in wanted}:
		del _jobs[gone]
	for folder, look_further in wanted:
		job = _jobs.setdefault(folder, {"since": None, "result": None, "again": False})
		if job["since"] is not None:
			job["again"] = True   # still at it, maybe on a share that does not answer: once more after that
			continue
		job["since"], job["again"] = _clock(), False
		find = defaultRecordingLocation if look_further else (lambda path: path)
		threading.Thread(target=_work, args=(job, folder, find, resume, reserve, folders), name="nonameos-recordings", daemon=True).start()


_dirs = {}               # folder as in a timer -> where it really is (links resolved); filled by the workers


def _resolve(folders):
	for folder in folders:
		_dirs[folder] = os.path.realpath(folder)


def records_into(entry, path):
	"""Is this the file the timer records into? Two drives may hold files of one name. A folder that is not resolved
	yet counts as the same."""
	real = _dirs.get(os.path.dirname(getattr(entry, "Filename", None) or ""))
	return file_of(entry) == os.path.basename(path) and real in (None, os.path.dirname(path))


def file_of(entry):
	"""The name of the file a timer records into."""
	name = getattr(entry, "Filename", None)
	stream = entry.service_ref and is_stream_ref(entry.service_ref.ref.toString())
	return os.path.basename(name) + (".stream" if stream else ".ts") if name else ""


def service(path):
	"""Enigma2's reference for playing a recording: its own player for TV, GStreamer for an internet stream."""
	from enigma import eServiceReference
	return eServiceReference(4097 if path.endswith(".stream") else eServiceReference.idDVB, 0, path)


def _recording_now():
	"""The timers that record now."""
	engine = _engine()
	return [entry for entry in list(engine.timer_list) if entry.state == RUNNING and not entry.justplay
		and getattr(entry, "Filename", None)] if engine else []


def recordings(msg):
	"""{ reading } while the folders are read (fresh: true starts that), then { recordings, deleted, days, drive, more,
	silent }. silent: a folder has not answered for a while; the list then holds the others.
	days: how long a deleted one is kept; until: when it is erased; tight: sooner, after the next recording."""
	if msg.get("fresh") is True or not _jobs or any(job["again"] and job["since"] is None for job in _jobs.values()):
		_start_reading()
	since = [job["since"] for job in list(_jobs.values()) if job["since"] is not None]
	silent = bool(since) and _clock() - min(since) >= SILENT_S
	if since and not silent:
		return {"reading": True}
	results = [job["result"] for job in _jobs.values() if job["since"] is None and job["result"]]
	items, seen = [], set()
	for result in results:
		if result.get("real") and result["real"] not in seen:   # two settings may name the same folder
			seen.add(result["real"])
			items += [(item, result["drive"]) for item in result["items"]]
	items.sort(key=lambda i: (-i[0]["begin"], i[0]["name"]))   # two that began together keep their places
	now = _recording_now()
	_known.clear()
	shown = []
	for item, where in items[:MAX_SHOWN]:
		_known[item["id"]] = (item["_path"], not where["network"], item["_position"])
		one = {key: value for key, value in item.items() if key[0] != "_"}
		live = next((entry for entry in now if records_into(entry, item["_path"])), None)
		one["until"] = int(live.end) if live else 0   # being recorded until then
		one["problem"] = iptv_record.problem(live) if live else ""   # an internet channel: no data comes, and why
		shown.append(one)
	days = _trash_rules()[0]
	_deleted.clear()
	deleted = []
	for result in results:
		for item in result.get("deleted", ()):
			if item["id"] not in _deleted and len(deleted) < MAX_SHOWN:   # two folders on one drive share its trash
				_deleted[item["id"]] = (item["_path"], result["real"])
				one = {key: value for key, value in item.items() if key[0] != "_"}
				one["until"] = item["_changed"] + days * 86400
				deleted.append(one)
	deleted.sort(key=lambda one: one["until"], reverse=True)
	drives = [r["drive"] for r in results if r["state"] == "ok"]
	state = "failed" if silent or any(r["state"] == "failed" for r in results) else "none"
	return {"reading": bool(since), "silent": silent, "recordings": shown, "deleted": deleted, "days": days, "drive": drives[0] if drives else {"state": state},
		"more": len(items) > MAX_SHOWN or any(r.get("more") for r in results)}


def known(number):
	"""(path, on the box's own drive?, position) of a number we gave out, else (None, False, 0)."""
	return _known.get(number, (None, False, 0)) if isinstance(number, str) else (None, False, 0)


def known_deleted(number):
	"""(path in the trash, recording folder on the same drive) of a number we gave out, else (None, None)."""
	return _deleted.get(number, (None, None)) if isinstance(number, str) else (None, None)


def recording_info(msg):
	"""The guide text of one recording, read by Enigma2 from its .eit file. Not on a share: that could wait."""
	path, local, _ = known(msg.get("recording"))   # "id" is the request's own number (server.py)
	if path is None:
		return {"error": "recording not found"}
	if not local or not localfs.local_real(path, localfs.mount_table(_mounts_file)):
		return {"text": ""}
	from enigma import eServiceCenter
	ref = service(path)
	info = eServiceCenter.getInstance().info(ref)
	event = info and info.getEvent(ref)
	if not event:
		return {"text": ""}
	return {"text": (event.getExtendedDescription() or event.getShortDescription() or "").strip()[:MAX_TEXT]}


api.HANDLERS.update({"recordings": recordings, "recordingInfo": recording_info})
