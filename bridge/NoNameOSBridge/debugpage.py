# NoNameOS bridge: beta debug toolbox, a small web page inside OpenWebif (docs/DECISIONS.md
# "Beta debug toolbox web page"). http://<box>/tools (until 14 Dec /nonameos), made for phones first:
#   Screenshot  the TV picture with our UI over it, one JPEG (shown in the page and downloadable)
#   Logs        one zip: UI and bridge logs, start-up logs, settings.json, Enigma2's last crash log,
#               every file masked like the UI's Export logs
#   Box info    model, image, UI and bridge versions, uptime, memory, UI running and holding the remote
#
# SECURITY-CRITICAL (human review): serves box data over the home network.
#   - Registered with OpenWebif (addExternalChild), so it uses OpenWebif's own port and login. The
#     bridge's own server stays on 127.0.0.1.
#   - Refuses to work when OpenWebif's login is off (over HTTPS: when its HTTPS login is off), so the
#     logs never go to anyone on the network without the box's password.
#   - Read-only: nothing here changes a setting, restarts anything or presses a key. The only action
#     is a screenshot (one at a time, POST, and refused from another web site's Origin).
#   - Every log line is masked (log.mask_export: also every web link, whole); nothing is sent anywhere, the browser downloads it.
# Limits (audit F12, owner 7 Dec, lightweight: a TV box, not a public server): one log zip at a time, nothing
# written to a phone that left, a log read at most up to its limit also while it grows, crash logs only from
# the box's own drives (a dead network share cannot hang the worker).
# Beta only: DEBUG_PAGE = False (or removing the file) takes it away for the public release.
#
# Cost: nothing while unused (no timer, no thread); a screenshot runs grab at low priority for a few
# seconds, the log zip is built in a worker thread so Enigma2's screen never freezes. Temporary files
# live in RAM (/tmp) and are deleted at once.
#
# Everything above the "on the box" line has no Enigma2 or Twisted import and is tested on the PC.

import io
import html
import json
import os
import signal
import time
import zipfile

from .branding import product_name
from . import localfs
from .log import LOG_FILE, get_logger, mask_export

log = get_logger("debugpage")

DEBUG_PAGE = True                 # beta only (docs/DECISIONS.md): False for the public release
PATH = "tools"                    # http://<box>/tools (owner 14 Dec; OpenWebif has no page of that name)
NAME = product_name()             # visible name from the branding file (internal paths keep nonameos)
MENU_NAME = NAME + " debug"

# Shared with the UI (ui/src/main.cpp): the bridge leaves the video picture here, the UI draws its
# own layer over it and saves the combined picture.
SHOT_VIDEO = "/tmp/nonameos-shot-video.jpg"
SHOT_FULL = "/tmp/nonameos-shot-full.jpg"
SHOT_UI_ONLY = "/tmp/nonameos-shot.png"      # what an older UI writes instead (ignored, deleted)
GRAB_DIR = "/tmp/nonameos-debug-grab"        # grab's working folder (the Trio's grab leaves a 3 MB file in it)
GRAB_TIMEOUT_S = 20
UI_TIMEOUT_S = 8
MAX_LOG_BYTES = 1024 * 1024       # per file: the end of a longer file
MAX_CRASH_BYTES = 256 * 1024

UI_DATA = "/home/root/.local/share/NoNameOS/nonameos"
CRASH_GLOBS = ("/home/root/enigma2_crash*.log", "/home/root/logs/enigma2_crash*.log",
               "/media/hdd/enigma2_crash*.log", "/media/usb/enigma2_crash*.log")


def allowed(auth, https_auth, secure):
	"""The page works only behind OpenWebif's login: plain HTTP needs "auth", HTTPS needs "https_auth"."""
	return bool(https_auth if secure else auth)


def same_origin(origin, host):
	"""A POST from a page of another web site (its Origin names another host) is refused.
	No Origin (curl, older browsers) is accepted: the login still applies."""
	if not origin:
		return True
	origin = origin.strip().lower()
	if origin == "null":
		return False
	return origin.split("://", 1)[-1].rstrip("/") == (host or "").strip().lower()


def grab_command(video_only, folder=GRAB_DIR):
	"""Shell command for grab. The Zero 4K's grab writes the file it is given; the Trio's writes the
	picture to its output (and a test.yuv into the current folder): both are caught in `folder`."""
	return "cd %s && exec nice -n 10 grab %s-j 85 %s/grab.jpg > %s/out.jpg 2>/dev/null" % (
		folder, "-v " if video_only else "", folder, folder)


def pick_grab(folder):
	"""The picture grab made in `folder` (out.jpg or grab.jpg, whichever is a JPEG), or None."""
	for name in ("out.jpg", "grab.jpg"):
		path = os.path.join(folder, name)
		try:
			with open(path, "rb") as f:
				if f.read(3) == b"\xff\xd8\xff":
					return path
		except OSError:
			pass
	return None


def tail(path, limit):
	"""The last `limit` bytes of a file (a log keeps its newest lines), or None."""
	try:
		with open(path, "rb") as f:
			f.seek(0, 2)
			size = f.tell()
			f.seek(max(0, size - limit))
			data = f.read(limit)   # never more, also when the file grows meanwhile
	except OSError:
		return None
	if size > limit:
		data = b"[... first %d bytes left out ...]\n" % (size - limit) + data.split(b"\n", 1)[-1]
	return data


def media_local(folder, mounts_file="/proc/mounts", lstat=os.lstat):
	"""False for a folder under /media that is not on the box's own drive (a network share that may not
	answer): it is never looked at. Everything outside /media is the box's own memory."""
	if not folder.startswith("/media/"):
		return True
	return localfs.local_real(folder, localfs.mount_table(mounts_file), lstat=lstat) is not None


def log_sources(ui_data=UI_DATA, bridge_log=LOG_FILE, crash_globs=CRASH_GLOBS, local=media_local):
	"""[(name in the zip, path, byte limit)] of the files that exist now."""
	import glob
	wanted = [
		("nonameos-ui.log.1", ui_data + "/logs/nonameos-ui.log.1", MAX_LOG_BYTES),
		("nonameos-ui.log", ui_data + "/logs/nonameos-ui.log", MAX_LOG_BYTES),
		("nonameos-bridge.log.2", bridge_log + ".2", MAX_LOG_BYTES),
		("nonameos-bridge.log.1", bridge_log + ".1", MAX_LOG_BYTES),
		("nonameos-bridge.log", bridge_log, MAX_LOG_BYTES),
		("nonameos-ui-try.log", "/tmp/nonameos-ui-try.log", MAX_LOG_BYTES),
		("nonameos-boot.log", "/tmp/nonameos-boot.log", MAX_LOG_BYTES),
		("settings.json", ui_data + "/settings.json", MAX_LOG_BYTES),
	]
	crashes = []
	for pattern in crash_globs:
		if not local(os.path.dirname(pattern)):
			continue
		for path in glob.glob(pattern):
			try:
				crashes.append((os.path.getmtime(path), path))
			except OSError:
				pass
	if crashes:
		newest = max(crashes)[1]
		wanted.append(("enigma2-crash-" + os.path.basename(newest), newest, MAX_CRASH_BYTES))
	return [w for w in wanted if os.path.isfile(w[1])]


def build_zip(info_text, sources):
	"""The log zip (bytes): info.txt first, then every file masked line by line."""
	buf = io.BytesIO()
	with zipfile.ZipFile(buf, "w", zipfile.ZIP_DEFLATED) as z:
		z.writestr("info.txt", mask_export(info_text))
		for name, path, limit in sources:
			data = tail(path, limit)
			if data is None:
				continue
			z.writestr(name, mask_export(data.decode("utf-8", "replace")))
	return buf.getvalue()


def package_version(name, info_dir="/var/lib/opkg/info"):
	try:
		with open("%s/%s.control" % (info_dir, name)) as f:
			for line in f:
				if line.startswith("Version:"):
					return line.split(":", 1)[1].strip()
	except OSError:
		pass
	return ""


def info_text(info):
	"""The box info as plain lines, to paste into a bug report."""
	order = [("Box", "box"), ("Image", "image"), ("Interface", "ui"), ("Bridge", "bridge"),
	         ("Uptime", "uptime"), ("Memory free", "memory"), ("Temperature", "temperature"),
	         ("Our UI", "uiState"), ("Time", "time")]
	return "".join("%s: %s\n" % (label, info[key]) for label, key in order if info.get(key) not in (None, ""))


def duration(seconds):
	if seconds is None:
		return ""
	d, rest = divmod(int(seconds), 86400)
	h, rest = divmod(rest, 3600)
	m = rest // 60
	return ("%dd " % d if d else "") + "%dh %02dmin" % (h, m)


def ui_state(running, owned, ready, handover_open, standby):
	if standby:
		return "box in standby"
	if not running:
		return "not running"
	if handover_open:
		return "running, an Enigma2 screen is open"
	if owned and ready:
		return "running, holds the remote"
	return "running, starting"


def find_pid(name="nonameos", proc="/proc"):
	"""Process id of our UI (by its process name), or None."""
	try:
		entries = os.listdir(proc)
	except OSError:
		return None
	for entry in entries:
		if entry.isdigit():
			try:
				with open("%s/%s/comm" % (proc, entry)) as f:
					if f.read().strip() == name:
						return int(entry)
			except OSError:
				pass
	return None


# One log zip at a time. Free again only when the worker has really finished, so a worker that is stuck
# is never piled on (the page then says so until Enigma2 restarts).
_logs_busy = {"yes": False}


def claim_logs():
	if _logs_busy["yes"]:
		return False
	_logs_busy["yes"] = True
	return True


def run_exclusive(work):
	"""Runs work() (in the worker) and frees the log slot afterwards, whatever happens."""
	try:
		return work()
	finally:
		_logs_busy["yes"] = False


def remove(*paths):
	for path in paths:
		try:
			os.remove(path)
		except OSError:
			pass


def clear_folder(folder):
	try:
		for name in os.listdir(folder):
			remove(os.path.join(folder, name))
		os.rmdir(folder)
	except OSError:
		pass


SECURITY_HEADERS = {
	"Cache-Control": "no-store",
	"X-Content-Type-Options": "nosniff",
	"X-Frame-Options": "DENY",
	"Referrer-Policy": "no-referrer",
	"Content-Security-Policy": "default-src 'none'; script-src 'self'; style-src 'unsafe-inline'; "
	                           "img-src 'self' blob:; connect-src 'self'; form-action 'none'; frame-ancestors 'none'",
}

# --- the page (English only, testers' tool) --------------------------------------------------------
# Phone first: one column, large buttons, nothing loaded from the internet. Colours from the default
# skin (ui/skins/default/theme.json) written once here, as the page cannot read the theme.

PAGE = """<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="color-scheme" content="dark">
<title>@NAME@ debug toolbox</title>
<style>
:root { --bg:#07121a; --card:#0f1f2b; --card2:#16293a; --line:#ffffff1a; --text:#f3f6f8; --sub:#a3b3bf;
  --accent:#2f7fd6; --accentHi:#7db8f3; --ok:#43c98f; --warn:#f2b13d; --alert:#ef5a5a; }
* { box-sizing:border-box; }
body { margin:0; background:var(--bg); color:var(--text); font:16px/1.45 system-ui,-apple-system,"Segoe UI",Roboto,sans-serif; }
main { max-width:760px; margin:0 auto; padding:16px 14px 40px; }
header { display:flex; align-items:center; gap:10px; margin:4px 2px 18px; }
h1 { font-size:22px; margin:0; font-weight:650; }
h1 b { color:var(--accentHi); font-weight:650; }
.badge { font-size:12px; padding:3px 9px; border-radius:99px; background:var(--card2); color:var(--sub); }
section { background:var(--card); border:1px solid var(--line); border-radius:16px; padding:16px; margin-bottom:14px; }
h2 { font-size:17px; margin:0 0 4px; }
p.hint { margin:0 0 14px; color:var(--sub); font-size:14px; }
button, a.button { display:flex; align-items:center; justify-content:center; width:100%; min-height:52px;
  border:0; border-radius:12px; background:var(--accent); color:#fff; font-family:inherit; font-size:17px; font-weight:600; line-height:1.2; padding:0 16px;
  text-decoration:none; cursor:pointer; -webkit-tap-highlight-color:transparent; }
button.secondary, a.secondary { background:var(--card2); color:var(--text); }
button:disabled { opacity:.55; cursor:wait; }
.row { display:flex; gap:10px; margin-top:10px; }
.row > * { flex:1; }
.row[hidden] { display:none; }
.status { min-height:22px; margin:10px 2px 0; font-size:14px; color:var(--sub); }
.status.bad { color:var(--alert); } .status.good { color:var(--ok); }
#shot { display:none; margin-top:12px; width:100%; border-radius:10px; border:1px solid var(--line); background:#000; }
dl { display:grid; grid-template-columns:max-content 1fr; gap:6px 14px; margin:0 0 4px; font-size:15px; }
dt { color:var(--sub); } dd { margin:0; word-break:break-word; }
textarea { position:absolute; left:-9999px; }
footer { color:var(--sub); font-size:13px; text-align:center; margin-top:18px; }
@media (min-width:600px) { .row.wide-split > * { flex:0 1 50%; } }
</style>
</head>
<body>
<main>
<header><h1><b>@NAME@</b> debug toolbox</h1><span class="badge">Beta</span></header>

<section>
<h2>Screenshot</h2>
<p class="hint">The TV picture with the @NAME@ screen over it, as on your TV. Takes a few seconds.</p>
<button id="take">Take screenshot</button>
<img id="shot" alt="Screenshot of the TV">
<div class="row" id="saveRow" hidden><a id="save" class="button secondary" download>Download picture</a></div>
<div id="shotStatus" class="status" role="status"></div>
</section>

<section>
<h2>Logs</h2>
<p class="hint">One zip file with the @NAME@ logs and Enigma2's last crash log. Passwords and tokens
are hidden, but look through the files before posting them in public.</p>
<a id="logs" class="button" href="/tools/logs">Download logs (zip)</a>
</section>

<section>
<h2>Box info</h2>
<p class="hint">Copy this into your bug report.</p>
<dl id="info"><dt>Loading…</dt><dd></dd></dl>
<div class="row"><button id="copy" class="secondary">Copy</button><button id="refresh" class="secondary">Refresh</button></div>
<div id="infoStatus" class="status" role="status"></div>
<textarea id="clip" aria-hidden="true" tabindex="-1"></textarea>
</section>

<footer>Read-only testing tool: it changes nothing on the box.</footer>
</main>
<script src="/tools/app.js"></script>
</body>
</html>
"""

APP_JS = """'use strict';
const $ = (id) => document.getElementById(id);
let infoText = '';
let shotUrl = null;

function say(el, text, kind) { el.textContent = text; el.className = 'status' + (kind ? ' ' + kind : ''); }
function stamp() { const d = new Date(), p = (n) => String(n).padStart(2, '0');
  return d.getFullYear() + p(d.getMonth() + 1) + p(d.getDate()) + '-' + p(d.getHours()) + p(d.getMinutes()) + p(d.getSeconds()); }

async function takeShot() {
  const button = $('take');
  button.disabled = true; button.textContent = 'Taking screenshot…';
  say($('shotStatus'), 'Please wait, this takes a few seconds.');
  try {
    const r = await fetch('/tools/shot', { method: 'POST', cache: 'no-store', credentials: 'same-origin' });
    if (!r.ok) throw new Error((await r.text()) || ('Error ' + r.status));
    const blob = await r.blob();
    if (shotUrl) URL.revokeObjectURL(shotUrl);
    shotUrl = URL.createObjectURL(blob);
    $('shot').src = shotUrl; $('shot').style.display = 'block';
    const save = $('save'); save.href = shotUrl; save.download = 'nonameos-screenshot-' + stamp() + '.jpg'; $('saveRow').hidden = false;
    const note = r.headers.get('X-NoNameOS-Note');
    say($('shotStatus'), note || 'Done.', note ? '' : 'good');
  } catch (e) {
    say($('shotStatus'), String(e.message || e), 'bad');
  } finally {
    button.disabled = false; button.textContent = 'Take screenshot again';
  }
}

async function loadInfo() {
  say($('infoStatus'), '');
  try {
    const r = await fetch('/tools/info', { cache: 'no-store', credentials: 'same-origin' });
    if (!r.ok) throw new Error((await r.text()) || ('Error ' + r.status));
    const data = await r.json();
    const dl = $('info'); dl.textContent = '';
    for (const [label, value] of data.rows) {
      const dt = document.createElement('dt'); dt.textContent = label;
      const dd = document.createElement('dd'); dd.textContent = value;
      dl.append(dt, dd);
    }
    infoText = data.text;
  } catch (e) {
    say($('infoStatus'), String(e.message || e), 'bad');
  }
}

async function copyInfo() {
  if (!infoText) return;
  try {
    if (navigator.clipboard && window.isSecureContext) await navigator.clipboard.writeText(infoText);
    else { const t = $('clip'); t.value = infoText; t.select(); if (!document.execCommand('copy')) throw new Error(); }
    say($('infoStatus'), 'Copied.', 'good');
  } catch (e) {
    say($('infoStatus'), 'Could not copy: select the lines above and copy them by hand.', 'bad');
  }
}

$('take').addEventListener('click', takeShot);
$('copy').addEventListener('click', copyInfo);
$('refresh').addEventListener('click', loadInfo);
loadInfo();
"""

REFUSED = """<!DOCTYPE html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<title>@NAME@ debug toolbox</title>
<style>body{margin:0;background:#07121a;color:#f3f6f8;font:16px/1.5 system-ui,sans-serif}
main{max-width:620px;margin:0 auto;padding:28px 18px}h1{font-size:22px}p{color:#a3b3bf}</style></head>
<body><main><h1>Web interface login is off</h1>
<p>This page shows the box's logs, so it only works when the web interface asks for the box's
password. On the TV, open Settings, Run setup again, and switch on "Web interface login" at the
Password step. Then open this page again.</p></main></body></html>
"""

# The name goes in once, escaped, so the pages stay plain strings (their CSS has braces).
PAGE = PAGE.replace("@NAME@", html.escape(NAME))
REFUSED = REFUSED.replace("@NAME@", html.escape(NAME))


# --- on the box ------------------------------------------------------------------------------------
# Needs Enigma2, OpenWebif and Twisted; loaded only there.

_busy = {"shot": False}


def register():
	"""Adds the page to OpenWebif (called while Enigma2 reads its plugins, before OpenWebif starts its
	web server). Without OpenWebif nothing happens."""
	if not DEBUG_PAGE:
		return
	try:
		from Plugins.Extensions.WebInterface.WebChilds.Toplevel import addExternalChild
	except ImportError:
		log.info("debug page not added: OpenWebif's plugin hook is missing")
		return
	try:
		if addExternalChild((PATH, _Root(), MENU_NAME, "1", True)):
			log.info("debug page added to OpenWebif at /%s", PATH)
	except Exception:
		log.exception("debug page could not be added")


def _login_on(request):
	try:
		from Components.config import config
		web = config.OpenWebif
		return allowed(web.auth.value, getattr(web, "https_auth", web.auth).value, request.isSecure())
	except Exception:
		return False


def _headers(request, content_type):
	request.setHeader("Content-Type", content_type)
	for k, v in SECURITY_HEADERS.items():
		request.setHeader(k, v)


def _text(request, code, message):
	request.setResponseCode(code)
	_headers(request, "text/plain; charset=utf-8")
	return message.encode("utf-8")


def _in_standby():
	try:
		import Screens.Standby
		return Screens.Standby.inStandby is not None
	except Exception:
		return False


def _info():
	from . import boxinfo, handover, health, ownership
	from .server import VERSION
	e2 = boxinfo._enigma_info()
	mem = boxinfo._memory() or {}
	temps = []
	try:
		temps = health._temps()
	except Exception:
		pass
	state = ownership.status()
	info = {
		"box": " ".join(x for x in (e2.get("displaybrand"), e2.get("displaymodel")) if x),
		"image": " ".join(x for x in (e2.get("displaydistro"), e2.get("imgversion"), e2.get("compiledate")) if x),
		"ui": package_version("nonameos-ui"),
		"bridge": VERSION,
		"uptime": duration(boxinfo._uptime()),
		"memory": "%d of %d MB" % (mem["available"] // 1048576, mem["total"] // 1048576) if mem.get("total") and mem.get("available") else "",
		"temperature": ", ".join("%.0f °C" % t["c"] for t in temps[:2]),
		"uiState": ui_state(find_pid() is not None, state.get("owned"), state.get("ready"), handover.active(), _in_standby()),
		"time": time.strftime("%Y-%m-%d %H:%M:%S %Z"),
	}
	text = info_text(info)
	rows = [line.split(": ", 1) for line in text.splitlines()]
	return {"rows": rows, "text": text}


# Inside Enigma2, Twisted's own process, timer and thread hooks answered up to a minute late (Trio,
# 5 Dec), so the slow work below uses Enigma2's main-loop objects only: eConsoleAppContainer (as
# OpenWebif does) and eTimer. They are kept in _keep until the work ends.
_keep = []


def _run(command, timeout):
	"""Runs a shell command without blocking Enigma2; killed after `timeout` s.
	Deferred: exit code (-1 when it could not start)."""
	from enigma import eConsoleAppContainer, eTimer
	from twisted.internet import defer
	done = defer.Deferred()
	container, killer = eConsoleAppContainer(), eTimer()
	work = (container, killer)
	_keep.append(work)

	def closed(code):
		killer.stop()
		if work in _keep:
			_keep.remove(work)
		if not done.called:
			done.callback(code)

	container.appClosed.append(closed)
	killer.callback.append(container.kill)
	killer.start(timeout * 1000, True)
	if container.execute(command):
		closed(-1)
	return done


def _poll(test, every_ms, timeout):
	"""Deferred: True once test() is true (checked every `every_ms`), False after `timeout` s."""
	from enigma import eTimer
	from twisted.internet import defer
	done = defer.Deferred()
	end = time.monotonic() + timeout
	timer = eTimer()
	_keep.append(timer)

	def check():
		if done.called:
			return
		ok = test()
		if ok or time.monotonic() >= end:
			timer.stop()
			if timer in _keep:
				_keep.remove(timer)
			done.callback(bool(ok))

	timer.callback.append(check)
	timer.start(every_ms, False)
	return done


def _wait_for(path, timeout):
	"""Deferred: True once `path` exists, False after `timeout` s."""
	return _poll(lambda: os.path.exists(path), 200, timeout)


def _in_thread(work, timeout=60):
	"""Runs work() in a plain thread (Enigma2 stays responsive). Deferred: its result, or a failure."""
	import threading
	from twisted.internet import defer
	result = {}

	def run():
		try:
			result["value"] = work()
		except Exception as e:
			result["error"] = e

	threading.Thread(target=run, name="nonameos-debug", daemon=True).start()
	d = _poll(lambda: bool(result), 100, timeout)

	def finished(ok):
		if "value" in result:
			return result["value"]
		raise result.get("error") or RuntimeError("took too long")

	return d.addCallback(finished)


def _shot():
	"""Deferred: (jpeg bytes, note). Video + our UI when the UI is on screen, otherwise the box's
	normal full picture (Enigma2's screen and the video)."""
	from twisted.internet import defer
	from . import handover, ownership

	@defer.inlineCallbacks
	def work():
		pid = find_pid()
		with_ui = pid is not None and ownership.status().get("owned") and not handover.active()
		clear_folder(GRAB_DIR)
		remove(SHOT_VIDEO, SHOT_FULL, SHOT_UI_ONLY)
		os.mkdir(GRAB_DIR, 0o700)
		try:
			started = time.monotonic()
			yield _run(grab_command(video_only=with_ui), GRAB_TIMEOUT_S)
			picture = pick_grab(GRAB_DIR)
			if picture is None:
				raise RuntimeError("The box could not take a picture of the screen.")
			if not with_ui:
				with open(picture, "rb") as f:
					data = f.read()
				note = ("An Enigma2 screen was open: this is the box's normal screenshot." if pid
					else NAME + " was not running: this is the box's normal screenshot.")
				return data, note
			os.rename(picture, SHOT_VIDEO)
			os.kill(pid, signal.SIGUSR1)    # the UI draws itself over the video picture (ui/src/main.cpp)
			if (yield _wait_for(SHOT_FULL, UI_TIMEOUT_S)):
				with open(SHOT_FULL, "rb") as f:
					data = f.read()
				log.info("debug page: screenshot with the UI in %.1f s", time.monotonic() - started)
				return data, ""
			# An older UI saves only its own layer (or none): give the video picture alone.
			with open(SHOT_VIDEO, "rb") as f:
				data = f.read()
			return data, "TV picture only: this interface version cannot add its screen (update " + NAME + ")."
		finally:
			remove(SHOT_VIDEO, SHOT_FULL, SHOT_UI_ONLY)
			clear_folder(GRAB_DIR)

	return work()


def _logs():
	"""Deferred: the zip bytes, built in a worker thread."""
	info = _info()["text"]
	return _in_thread(lambda: run_exclusive(lambda: build_zip(NAME + " debug toolbox logs\n" + info, log_sources())))


try:
	from twisted.web import resource, server as twserver

	class _Root(resource.Resource):
		def getChild(self, path, request):
			if path in (b"", b"index.html"):
				return self
			child = {b"app.js": _Script, b"info": _InfoPage, b"logs": _LogsPage, b"shot": _ShotPage}.get(path)
			return child() if child else resource.NoResource()

		def render_GET(self, request):
			if not _login_on(request):
				request.setResponseCode(403)
				_headers(request, "text/html; charset=utf-8")
				return REFUSED.encode("utf-8")
			_headers(request, "text/html; charset=utf-8")
			return PAGE.encode("utf-8")

	class _Guarded(resource.Resource):
		isLeaf = True

		def render(self, request):
			if not _login_on(request):
				return _text(request, 403, "Web interface login is off: turn it on to use this page.")
			return resource.Resource.render(self, request)

	class _Script(_Guarded):
		def render_GET(self, request):
			_headers(request, "application/javascript; charset=utf-8")
			return APP_JS.encode("utf-8")

	class _InfoPage(_Guarded):
		def render_GET(self, request):
			try:
				body = json.dumps(_info()).encode("utf-8")
			except Exception:
				log.exception("debug page: box info failed")
				return _text(request, 500, "Box info could not be read.")
			_headers(request, "application/json; charset=utf-8")
			return body

	class _LogsPage(_Guarded):
		def render_GET(self, request):
			if not claim_logs():
				return _text(request, 429, "Logs are already being collected: wait a moment.")
			gone = {"yes": False}
			request.notifyFinish().addErrback(lambda _e: gone.update(yes=True))

			def sent(data):
				if gone["yes"]:
					return   # the phone left: nothing to write
				name = "nonameos-logs-%s.zip" % time.strftime("%Y%m%d-%H%M%S")
				_headers(request, "application/zip")
				request.setHeader("Content-Disposition", 'attachment; filename="%s"' % name)
				request.write(data)
				request.finish()
				log.info("debug page: logs downloaded (%d KB)", len(data) // 1024)

			def failed(err):
				log.error("debug page: log zip failed: %s", err.getErrorMessage())
				if not gone["yes"]:
					request.write(_text(request, 500, "The logs could not be collected."))
					request.finish()

			try:
				_logs().addCallbacks(sent, failed)
			except Exception:
				_logs_busy["yes"] = False   # the worker never started
				raise
			return twserver.NOT_DONE_YET

	class _ShotPage(_Guarded):
		def render_GET(self, request):
			return _text(request, 405, "Use the Take screenshot button.")

		def render_POST(self, request):
			host = (request.getHeader("host") or "")
			if not same_origin(request.getHeader("origin"), host):
				return _text(request, 403, "Refused: the request came from another web site.")
			if _in_standby():
				return _text(request, 409, "The box is in standby: switch it on, then try again.")
			if _busy["shot"]:
				return _text(request, 429, "A screenshot is already being taken: wait a moment.")
			_busy["shot"] = True
			gone = {"yes": False}
			request.notifyFinish().addErrback(lambda _e: gone.update(yes=True))

			def sent(result):
				_busy["shot"] = False
				if gone["yes"]:
					return
				data, note = result
				_headers(request, "image/jpeg")
				if note:
					request.setHeader("X-NoNameOS-Note", note)
				request.write(data)
				request.finish()

			def failed(err):
				_busy["shot"] = False
				log.error("debug page: screenshot failed: %s", err.getErrorMessage())
				if not gone["yes"]:
					request.write(_text(request, 500, "Screenshot failed: %s" % err.getErrorMessage()))
					request.finish()

			try:
				_shot().addCallbacks(sent, failed)
			except Exception as e:
				_busy["shot"] = False
				return _text(request, 500, "Screenshot failed: %s" % e)
			return twserver.NOT_DONE_YET
except ImportError:
	# On the PC (no Twisted) only the parts above are used and tested.
	_Root = None
