# NoNameOS bridge: OpenWebif's own Screenshot and web remote work with our UI (owner, 12 Dec;
# docs/DECISIONS.md "OpenWebif screenshot and web remote").
#   Screenshot  while our UI is on screen, OpenWebif's normal screenshot (/grab: its Screenshot page,
#               the picture in its web remote, phone apps) is the TV picture with our UI over it, the
#               same picture as our debug page. Everything else (an Enigma2 screen open, our UI not
#               running, standby, "video only", PNG/BMP, the front display) stays OpenWebif's own.
#   Web remote  while our UI owns the remote, a key from OpenWebif's web remote (and phone apps, same
#               web address) is pressed on the box's remote input, as our send_key.py test tool does,
#               so our UI gets it like a real remote key (Menu opens our menu). During an Enigma2
#               screen our UI already passes keys on. Typed text, "ascii" keys and keys the remote
#               does not have stay OpenWebif's own (pressed inside Enigma2, as before).
#
# SECURITY-CRITICAL (human review): remote keys.
#   - Nothing new can be reached: both hooks sit behind OpenWebif's own pages, port and login (the
#     wizard sets the password). The keys are the same ones the web remote already pressed inside
#     Enigma2; now our UI receives them instead of the hidden Enigma2 screen behind it.
#   - Only key codes the remote input itself has are written (the kernel would drop others); one key,
#     press and release, held at most 1 s for a "long" press.
#   - OpenWebif's files are not changed: its two functions are swapped in memory when Enigma2 starts
#     (sessionstart). If OpenWebif is missing or its code looks different, nothing is swapped.
#
# Cost: nothing while unused; one small file write per web remote key.
#
# Everything above the "on the box" line has no Enigma2 or Twisted import and is tested on the PC.

import os
import struct
import time

from .log import get_logger

log = get_logger("owif")

INPUT = "/dev/input/event0"       # the box's remote (same device as bridge/tools/send_key.py)
DEVICES = "/proc/bus/input/devices"
LONG_HOLD_S = 1.0
EV_SYN, EV_KEY = 0, 1


def our_shot(fmt, mode, ui_on_screen):
	"""True when OpenWebif's screenshot should be ours (video + our UI): only JPEG (its default),
	only the whole picture or the on-screen graphics, only while our UI is on screen."""
	return bool(ui_on_screen) and (fmt or "jpg") == "jpg" and (mode or "all") in ("all", "osd")


def key_route(key, rctype, owned, has_key):
	"""Where a web remote key goes: "ui" (pressed on the remote input, our UI gets it) or "e2"
	(OpenWebif's own way, inside Enigma2). has_key(code) says if the remote input has that key."""
	if not owned or rctype in ("text", "ascii"):
		return "e2"
	try:
		key = int(key)
	except (TypeError, ValueError):
		return "e2"
	if key <= 0 or key > 767 or not has_key(key):
		return "e2"
	return "ui"


def key_mask(devices_text, event="event0", word=struct.calcsize("@l") * 2):
	"""The KEY bits of one input device from /proc/bus/input/devices, as an int (0 if not found).
	`word`: hex digits per kernel word (8 on our 32-bit boxes; read from the running system)."""
	for block in devices_text.split("\n\n"):
		names = [line for line in block.splitlines() if line.startswith("H: Handlers=")]
		if not names or event not in names[0].split("=", 1)[1].split():
			continue
		for line in block.splitlines():
			if line.startswith("B: KEY="):
				words = line.split("=", 1)[1].split()
				size = 16 if any(len(w) > word for w in words) else word
				return int("".join(w.rjust(size, "0") for w in words), 16)
	return 0


def event(kind, code, value, now=None):
	"""One input_event record in the box's own layout (as send_key.py)."""
	now = time.time() if now is None else now
	return struct.pack("@llHHi", int(now), int((now % 1) * 1000000), kind, code, value)


def press(code, down, path=INPUT):
	"""Writes key down (or up) plus the sync record to the remote input."""
	fd = os.open(path, os.O_WRONLY)
	try:
		os.write(fd, event(EV_KEY, code, 1 if down else 0) + event(EV_SYN, 0, 0))
	finally:
		os.close(fd)


def has_key(code):
	try:
		with open(DEVICES) as f:
			return bool(key_mask(f.read()) >> code & 1)
	except OSError:
		return False


# ---------------------------------------------------------------- on the box
# Needs Enigma2, OpenWebif and Twisted; loaded only there.

_keep = []


def _ui_on_screen():
	from . import debugpage, handover, ownership
	import Screens.Standby
	return (Screens.Standby.inStandby is None and debugpage.find_pid() is not None
		and ownership.status().get("owned") and not handover.active())


def _arg(request, name):
	try:
		value = request.args.get(name.encode())
		return value[0].decode() if value else None
	except Exception:
		return None


def _hook_grab():
	from Plugins.Extensions.OpenWebif.controllers.models import grab
	from twisted.web import server as twserver
	from . import debugpage
	grab.GrabRequest   # noqa: B018 (the fallback below needs it: no swap without it)
	original = grab.GrabScreenshot.render

	def render(self, request):
		try:
			mine = our_shot(_arg(request, "format"), _arg(request, "mode"), _ui_on_screen()) and not debugpage._busy["shot"]
		except Exception:
			mine = False
		if not mine:
			return original(self, request)
		debugpage._busy["shot"] = True
		gone = {"yes": False}
		request.notifyFinish().addErrback(lambda _e: gone.update(yes=True))

		def sent(result):
			debugpage._busy["shot"] = False
			if gone["yes"]:
				return
			name = "screenshot_%s.jpg" % time.strftime("%Y%m%d%H%M%S")
			request.setHeader("Content-Type", "image/jpeg")
			request.setHeader("Content-Disposition", "inline; filename=%s;" % name)
			request.write(result[0])
			request.finish()

		def failed(err):
			debugpage._busy["shot"] = False
			log.error("OpenWebif screenshot with the UI failed (%s): OpenWebif's own instead", err.getErrorMessage())
			if not gone["yes"]:
				request.grab_in_progress = grab.GrabRequest(request, self.session)

		debugpage._shot().addCallbacks(sent, failed)
		return twserver.NOT_DONE_YET

	grab.GrabScreenshot.render = render


def _hook_remote():
	from Plugins.Extensions.OpenWebif.controllers import web
	from enigma import eTimer
	from . import ownership
	original = web.remoteControl

	def remote(key, rctype="", rcu="", *args, **kwargs):
		try:
			route = key_route(key, rctype, ownership.status().get("owned"), has_key)
		except Exception:
			route = "e2"
		if route == "e2":
			return original(key, rctype, rcu, *args, **kwargs)
		code = int(key)
		try:
			press(code, True)
			if rctype == "long":
				timer = eTimer()
				_keep.append(timer)

				def release():
					if timer in _keep:
						_keep.remove(timer)
					press(code, False)
				timer.callback.append(release)
				timer.start(int(LONG_HOLD_S * 1000), True)
			else:
				press(code, False)
		except OSError as e:
			log.error("web remote key %d could not reach the UI (%s): OpenWebif's own instead", code, e)
			return original(key, rctype, rcu, *args, **kwargs)
		return {"result": True, "message": "RC command '%d' has been issued" % code}

	web.remoteControl = remote


def install():
	"""Swaps OpenWebif's screenshot and web remote for ours (sessionstart). Without OpenWebif, or
	with OpenWebif code that looks different, that part keeps OpenWebif's own."""
	for name, hook in (("screenshot", _hook_grab), ("web remote", _hook_remote)):
		try:
			hook()
			log.info("OpenWebif %s now works with the UI", name)
		except Exception as e:
			log.info("OpenWebif %s left as it is (%s)", name, e)
