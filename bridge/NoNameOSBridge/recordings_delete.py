# NoNameOS bridge: deletes, restores, erases and stops one recording for our Recordings screen
# (DECISIONS "Our own Recordings screen", step 3). The actual UI owner only (server.py STRICT_OWNER).
#   recordingDelete   {recording: id, stop: bool}  into "Recently deleted", Enigma2's own trash on the same drive
#   recordingRestore  {recording: id}              from there back to the recordings
#   recordingErase    {recording: id}              for good, only something that is in "Recently deleted"; or a recording
#                                                  when "drive full" was the answer to deleting it (see below)
#   recordingStop     {recording: id}              ends the recording that runs, keeps the file
# Answers {ok}, {error} or {working}: a sleeping disk or a network drive may take its time, so the files are moved
# by a worker thread, and the event recordingDone {what, recording, error} tells how it ended.
# SECURITY-CRITICAL (human review): this is where a recording can be lost. Rules:
#  - Only numbers the list gave out (recordings.py), never a path from a client: a number from the recordings can
#    only be moved to the trash, only a number from the trash can be erased.
#  - One way around the trash: a drive without one free byte has no room for the trash folder itself, so nothing
#    could ever be deleted to make room. Deleting answers "drive full", our screen asks "Delete for good?", and only
#    while the drive is that full and has no trash folder that one recording is erased directly.
#  - A recording that is running is refused, unless the viewer said "stop and delete"; it is moved only when
#    Enigma2 no longer records into it.
#  - Moving never replaces a file: when the name is taken, it gets another one. When one file of a recording
#    cannot be moved, those already moved go back.
#  - One at a time. Enigma2 empties the trash by its own rules (Tools/Trashcan.py); there is none of ours.
#  - Titles and paths are never logged.
import errno
import os
import stat
import threading

from enigma import eTimer

from . import api, recordings, timers
from .log import get_logger

log = get_logger("recordings")

SMALL_FILES = (".ap", ".cuts", ".meta", ".sc")   # next to "x.ts" (or "x.stream"): "x.ts.meta"...; and the guide text, "x.eit"
LOOK_MS = 100
MAX_NAMES = 100

_broadcast = None
_full = None             # the recording whose deleting ended with "drive full" just now: only that one may be erased directly
_job = None              # {"what", "recording", "error": None while it runs}
_timer = None


class Failed(Exception):
	"""Not done, nothing lost: the words of the answer."""


# ---- In the worker ----
def _ends(video):
	return [video, ".eit"] + [video + small for small in SMALL_FILES]


def _files(path):
	"""The files of a recording that are there: [(path, what follows the name)], the video first."""
	base, video = recordings.split(path)
	return [(base + end, end) for end in _ends(video) if os.path.lexists(base + end)]


def _free_name(folder, name):
	"""The name itself, or name_001, name_002...: one no file in the folder has, not even a small one left behind."""
	for number in range(MAX_NAMES):
		base = os.path.join(folder, "%s_%03d" % (name, number) if number else name)
		if not any(os.path.lexists(base + end) for video in recordings.VIDEOS for end in _ends(video)):
			return base
	raise Failed("failed")


def _check(path):
	try:
		if stat.S_ISREG(os.lstat(path).st_mode):
			return
	except OSError:
		pass
	raise Failed("recording not found")


def _move(path, folder, video_first):
	"""All files of one recording into another folder of the same drive, or none. If the power goes off in the
	middle, the video is still (or already) among the recordings, never alone in the trash."""
	base = _free_name(folder, recordings.split(os.path.basename(path))[0])
	files, moved = _files(path), []
	try:
		for old, end in files if video_first else reversed(files):
			os.rename(old, base + end)
			moved.append((old, base + end))
	except OSError:
		for old, new in reversed(moved):
			try:
				os.rename(new, old)
			except OSError as e:
				log.error("a file of a recording could not go back: %s", type(e).__name__)
		raise
	return [new for _, new in moved]


def _to_trash(path):
	_check(path)
	trash = recordings.trash_folder(path)
	if os.path.islink(trash) or os.path.dirname(path) == trash:
		raise Failed("failed")
	if not os.path.isdir(trash):
		try:
			os.mkdir(trash)
		except OSError as e:
			if e.errno == errno.ENOSPC:
				raise Failed("drive full")
			raise
	for new in _move(path, trash, False):
		# Enigma2 counts the days from the file's last change (ctime). Not every drive notes a move as one:
		# without this, an old recording would be erased at once. The other times stay as they were.
		try:
			info = os.stat(new)
			os.utime(new, ns=(info.st_atime_ns, info.st_mtime_ns))
		except OSError:
			pass


def _restore(path, folder):
	_check(path)
	if not os.path.isdir(folder):
		raise Failed("failed")
	_move(path, folder, True)


def _erase(path):
	"""For good, by Enigma2's own eraser: slowly in the background, so a recording that runs is not disturbed."""
	from enigma import eBackgroundFileEraser
	_check(path)
	for name, _ in _files(path):
		eBackgroundFileEraser.getInstance().erase(name)
	if os.path.lexists(path):   # it takes the name away at once, the space follows
		raise Failed("failed")


def _erase_full(path):
	"""A recording that cannot go to the trash: no trash folder, and not one free byte to make it."""
	if os.path.lexists(recordings.trash_folder(path)) or os.statvfs(os.path.dirname(path)).f_bavail:
		raise Failed("failed")
	_erase(path)


def _run(job, work, args):
	try:
		work(*args)
		job["error"] = ""
	except Failed as e:
		job["error"] = str(e)
	except Exception as e:   # its words hold the path
		log.warning("recording %s failed: %s", job["what"], type(e).__name__)
		job["error"] = "failed"


# ---- In Enigma2's main loop ----
def _look():
	global _job, _full
	if _job is None or _job["error"] is None:
		return
	job, _job = _job, None
	_full = job["recording"] if job["error"] == "drive full" else None
	_timer.stop()
	log.info("recording %s %s", job["what"], job["error"] or "done")
	if _broadcast:
		_broadcast({"type": "event", "event": "recordingDone", "what": job["what"], "recording": job["recording"], "error": job["error"]})


def _start(what, number, work, *args):
	global _job, _timer
	if _timer is None:
		_timer = eTimer()
		_timer.callback.append(_look)
	_job = {"what": what, "recording": number, "error": None}
	threading.Thread(target=_run, args=(_job, work, args), name="nonameos-recording-files", daemon=True).start()
	_timer.start(LOOK_MS, False)
	return {"working": True}


def _running(path):
	"""Enigma2's timers that record into this file now. Only these are stopped."""
	engine = timers._engine()
	return [entry for entry in list(engine.timer_list) if entry.state == timers.RUNNING and not entry.justplay
		and recordings.records_into(entry, path)] if engine else []


def _in_use(path):
	"""May Enigma2 be writing into it? Already when only the name is the same, on whatever drive, and from the moment
	Enigma2 has made the file, seconds before the start: in doubt nothing is moved or erased."""
	engine, name = timers._engine(), os.path.basename(path)
	return bool(engine) and any(entry.state in (timers.PREPARED, timers.RUNNING) and not entry.justplay
		and recordings.file_of(entry) == name for entry in list(engine.timer_list))


def _end(path):
	"""Stops recording into this file; None, or the words of the answer."""
	try:
		for entry in _running(path):
			timers.stop_entry(timers._engine(), entry)
	except Exception as e:
		log.warning("a recording could not be stopped: %s", type(e).__name__)
	timers._changed()
	return "not stopped" if _running(path) else None


def stop(msg):
	path = recordings.known(msg.get("recording"))[0]
	if path is None:
		return {"error": "recording not found"}
	if not _running(path):
		return {"error": "not running"}
	error = _end(path)
	log.info("recording stop %s", error or "done")
	return {"error": error} if error else {"ok": True}


def delete(msg):
	number = msg.get("recording")
	path = recordings.known(number)[0]
	if path is None:
		return {"error": "recording not found"}
	if _job is not None:
		return {"error": "busy"}
	if _running(path):
		if msg.get("stop") is not True:
			return {"error": "recording now"}
		error = _end(path)
		if error:
			return {"error": error}
	if _in_use(path):
		return {"error": "recording now"}
	return _start("delete", number, _to_trash, path)


def _deleted(what, work):
	def handler(msg):
		number = msg.get("recording")
		path, folder = recordings.known_deleted(number)
		if path is None and work is _erase:
			path = recordings.known(number)[0]
			if path is not None:
				if _job is not None or _in_use(path):
					return {"error": "busy" if _job is not None else "recording now"}
				if number != _full:
					return {"error": "failed"}
				return _start(what, number, _erase_full, path)
		if path is None:
			return {"error": "recording not found"}
		if _job is not None:
			return {"error": "busy"}
		return _start(what, number, work, *((path, folder) if work is _restore else (path,)))
	return handler


def start(broadcast):
	global _broadcast
	_broadcast = broadcast


api.HANDLERS.update({"recordingDelete": delete, "recordingStop": stop,
	"recordingRestore": _deleted("restore", _restore), "recordingErase": _deleted("erase", _erase)})
