# NoNameOS bridge: Settings -> Software update (docs/DECISIONS.md "Software update").
# SECURITY-CRITICAL (human review): installs software as root through opkg.
#   updateStatus   read-only, any signed-in client: installed versions, whether this box can check,
#                  what the last check or install found
#   updateCheck    UI owner only (server.py): refresh our feed's list, find newer versions
#   updateInstall  UI owner only: upgrade our installed packages (and base packages) from our feed
#   updateRestart  UI owner only: restart Enigma2's TV software after the bridge itself was updated
#   updateEarly    UI owner only: "Get early updates" on or off (DECISIONS "Early updates and the daily
#                  update check"): the same server's candidate folder, never an address from a client
#   (no request)   the bridge itself runs the same check once a night at 04:30 (nightly), and when its
#                  hourly look at one tiny file says the feed changed (look); never installs
# Only installed packages, never a name from a client: ours (NAMES, store styles) and the OpenPLi
# base packages we rebuilt at our pinned commits and put in our signed feed (base_allowed; DECISIONS
# "Base (OpenPLi) updates reach users through our feed"). Kernel, drivers, bootloader and opkg itself
# change only with a new image. opkg runs with
# a private config folder (OPKG_CONF_DIR) that holds the box's own opkg settings, the signing rules
# and our feed only, so no other feed is used. Checks and installs run in a worker thread: Enigma2's
# main loop (and the TV picture) never waits for the network or opkg. Progress goes out as events.
import hashlib
import json
import os
import random
import re
import shutil
import signal
import socket
import ssl
import subprocess
import threading
import time
from urllib.parse import urlsplit

from .log import get_logger

log = get_logger("updates")

NAMES = ("nonameos-ui", "enigma2-plugin-extensions-nonameosbridge", "nonameos-branding", "nonameos-plugin-logos", "qt6-eglfs-broadcom")
BRIDGE = "enigma2-plugin-extensions-nonameosbridge"
# Style packages from the store (store.py PREFIXES): once installed, updated like our other packages
STYLE_PREFIXES = ("nonameos-infobar-",)


def ours(name):
	return name in NAMES or (name.startswith(STYLE_PREFIXES) and name.split("-", 2)[-1] != "")


# Only a new image may change these, even when our feed has them (a half-done or wrong change here
# can stop the box from starting, or the update tool itself).
IMAGE_ONLY_PREFIXES = ("kernel", "linux-", "u-boot", "opkg", "libopkg", "update-alternatives", "base-files",
	"nonameos-feed-key", "initramfs", "vuplus-", "gigablue-", "gb-", "hisi", "brcm", "bcm", "mali", "libgles",
	"libegl", "packagegroup-")
IMAGE_ONLY_PARTS = ("dvb-modules", "dvb-proxy", "-modules-", "-drivers", "bootloader", "firmware", "-platform-util",
	"-initrd", "-partitions")
NAME_OK = re.compile(r"^[a-z0-9][a-z0-9.+-]*$")


def base_allowed(name):
	"""An OpenPLi base package Software update may upgrade when our signed feed has a newer version."""
	return (bool(NAME_OK.match(name or "")) and not ours(name) and not name.startswith(IMAGE_ONLY_PREFIXES)
		and not any(part in name for part in IMAGE_ONLY_PARTS))
OPKG = "/usr/bin/opkg"
OPKG_DIR = "/etc/opkg"
# Images with user feeds (DECISIONS "User feeds in the Store"): our feed and the signing rules live in
# this folder, read only by our updater; the box's normal /etc/opkg holds only the feeds the user added,
# and every image package is held there. Older images keep both files in /etc/opkg (no user feeds).
OURS_DIR = "/etc/nonameos/opkg"
# Packages our updater unheld for its run: held again at the next bridge start if it stopped part-way.
REHOLD_FILE = "/etc/enigma2/nonameos/opkg-rehold"
BASE_CONFS = ("opkg.conf", "arch.conf")   # the box's own opkg settings and architectures
SIGNING_CONF = "nonameos-signing.conf"    # signature checks and the CA (nonameos-feed-key)
FEED_CONF = "nonameos-feed.conf"          # our feed (test images: the signed HTTPS test feed)
# The certificates opkg trusts for our feed: the box's public list, in every image (the LAN test feed's
# own CA, /etc/opkg/nonameos-feed-ca.crt, was removed on 10 Dec; signing rules naming it count as off).
PUBLIC_CA_FILE = "/etc/ssl/certs/ca-certificates.crt"
STATUS_FILE = "/var/lib/opkg/status"
PRIVATE = "/tmp/nonameos-opkg"
# The Store's OpenPLi plugin folders (DECISIONS "OpenPLi's plugin feed, built by us"): their own private
# folder, so Software update never reads them and a missing plugin folder never stops our feed.
PLUGINS_PRIVATE = "/tmp/nonameos-opkg-plugins"
PLUGIN_LIST_PREFIX = "galiton-plugins-"
# Test mode for the first TV checks: install runs everything up to the trial, then stops.
TEST_FLAG = "/etc/enigma2/nonameos/update-test-mode"
# "Get early updates" (owner, 7 Dec): present = this box takes pre-release versions from the candidate
# folder of the same server (<server>/candidate/<box>/...). Same key, same checks; off never downgrades.
EARLY_FILE = "/etc/enigma2/nonameos/early-updates"
CANDIDATE = "candidate"
# The bridge's build date (21 Nov 2026 00:00 UTC): a clock before it cannot be right.
MIN_TIME = 1795219200
PROBE_TIMEOUT = 10
TIMEOUTS = {"update": 180, "list": 60, "trial": 180, "upgrade": 900}
POLL_MS = 300
# Nightly check (DECISIONS "Early updates and the daily update check"; owner 10 Dec: 04:30, no setting):
# the same check as the button, once a night, never an install. The UI turns a found update into a
# bell message. A box that was off at 04:30 checks at the first look after its next start (10 min).
NIGHTLY = "04:30"
NIGHTLY_FILE = "/etc/enigma2/nonameos/update-nightly.json"   # {"slot": <the 04:30 last checked for>}
NIGHTLY_EVERY_MS = 10 * 60 * 1000
# Hourly look (DECISIONS "Sliding update notice"): reads one signature file of our feed (119 bytes, made
# new by every upload). Only when it differs from the one of the last good check, the normal check runs.
LOOK_FILE = "/etc/enigma2/nonameos/update-look.json"   # {"mark": <that signature's mark>}
LOOK_FIRST_MS = 3 * 60 * 1000      # after Enigma2's start, plus up to 2 min so boxes do not all ask at once
LOOK_EVERY_MS = 60 * 60 * 1000
LOOK_AGAIN_MS = 10 * 60 * 1000     # something was in the way (a recording, a job, no network time yet)
LOOK_WAIT_MS = 30 * 1000           # the file is being read in a worker thread
LOOK_MAX_BYTES = 4096

_lock = threading.Lock()
# job: "", "check", "install". blocked: "" or why no new job may start until Enigma2 restarts
# ("interrupted": an install hit its time limit; "restarting": a restart is on its way).
# storeJob: while job is "store", what the store does ("list", "install", "remove").
_state = {"job": "", "stage": "", "result": None, "seq": 0, "blocked": "", "storeJob": ""}
_broadcast = None
_timer = None
_sent_seq = 0
_restart_timer = None
_night_timer = None
_look_timer = None
# step: "" (nothing asked), "reading" (the worker thread runs), "read" (changed says what it found)
_look = {"step": "", "changed": False}
session = None   # set by plugin.py (recordings check)


# --- reading the box (pure, tested on the PC) ---------------------------------------------------

def installed_versions(text, extra=()):
	"""{name: version} for our installed packages (and installed store styles), and the ones named in
	extra (base packages being upgraded), from opkg's status file."""
	found = {}
	for stanza in text.split("\n\n"):
		fields = {}
		for line in stanza.splitlines():
			if ": " in line and not line.startswith(" "):
				k, v = line.split(": ", 1)
				fields[k] = v.strip()
		name = fields.get("Package")
		if (ours(name or "") or name in extra) and fields.get("Status", "").endswith(" installed"):
			found[name] = fields.get("Version", "")
	return found


def feed_urls(text):
	"""The URLs of the src lines in our feed file."""
	urls = []
	for line in text.splitlines():
		parts = line.split()
		if len(parts) >= 3 and parts[0] in ("src", "src/gz"):
			urls.append(parts[-1])
	return urls


def candidate_feed(text):
	"""Our feed file with every address moved to the early folder of the same server:
	https://<server>/<box>/<part> becomes https://<server>/candidate/<box>/<part>. None when a line has
	another shape (then the normal folder is used): the image writes exactly this shape."""
	out = []
	for line in text.splitlines():
		parts = line.split()
		if len(parts) >= 3 and parts[0] in ("src", "src/gz"):
			u = urlsplit(parts[-1])
			segs = u.path.split("/")[1:]
			if (u.scheme != "https" or not u.hostname or u.username or u.password or u.query or u.fragment
					or len(segs) != 2 or not all(segs) or CANDIDATE in segs):
				return None
			line = " ".join(parts[:-1] + ["https://%s/%s/%s/%s" % (u.netloc, CANDIDATE, segs[0], segs[1])])
		out.append(line)
	return "\n".join(out) + "\n"


def early_on():
	return os.path.isfile(EARLY_FILE)


def _with_early(text):
	"""The feed file as this box uses it: moved to the early folder while early updates are on."""
	if not text or not early_on():
		return text
	early = candidate_feed(text)
	if early is None:
		log.warning("early updates on, but the feed file has another shape: the normal folder is used")
		return text
	return early


def feed_endpoint(urls):
	"""(host, port) when every URL is HTTPS on one server, else None (we never update over plain HTTP)."""
	ends = set()
	for url in urls:
		u = urlsplit(url)
		if u.scheme != "https" or not u.hostname or u.username or u.password:
			return None
		ends.add((u.hostname, u.port or 443))
	return ends.pop() if len(ends) == 1 else None


def trusted_ca(text):
	"""The certificate file opkg uses for our feed: the single ssl_ca_file line, when it names the
	box's public list (PUBLIC_CA_FILE). Else None."""
	named = [w for w in (l.split() for l in text.splitlines()) if w[:2] == ["option", "ssl_ca_file"]]
	if len(named) != 1 or len(named[0]) != 3 or named[0][2] != PUBLIC_CA_FILE:
		return None
	return named[0][2]


def signing_on(text):
	lines = {l.strip() for l in text.splitlines()}
	return {"option check_signature 1", "option check_pkg_signature 1"} <= lines and trusted_ca(text) is not None


def _order(c):
	if c == "~":
		return -1
	if c.isdigit():
		return 0
	if c.isalpha():
		return ord(c)
	return ord(c) + 256


def _verrevcmp(a, b):
	"""opkg's (and dpkg's) comparison of one version part: text runs by _order, number runs by value."""
	i = j = 0
	while i < len(a) or j < len(b):
		first_diff = 0
		while (i < len(a) and not a[i].isdigit()) or (j < len(b) and not b[j].isdigit()):
			ac = _order(a[i]) if i < len(a) else 0
			bc = _order(b[j]) if j < len(b) else 0
			if ac != bc:
				return ac - bc
			i += 1
			j += 1
		while i < len(a) and a[i] == "0":
			i += 1
		while j < len(b) and b[j] == "0":
			j += 1
		while i < len(a) and a[i].isdigit() and j < len(b) and b[j].isdigit():
			if not first_diff:
				first_diff = ord(a[i]) - ord(b[j])
			i += 1
			j += 1
		if i < len(a) and a[i].isdigit():
			return 1
		if j < len(b) and b[j].isdigit():
			return -1
		if first_diff:
			return first_diff
	return 0


def _split_version(v):
	epoch, _, rest = v.partition(":") if ":" in v else ("0", "", v)
	upstream, _, revision = rest.rpartition("-") if "-" in rest else (rest, "", "")
	try:
		epoch = int(epoch)
	except ValueError:
		epoch = 0
	return epoch, upstream, revision


def compare_versions(a, b):
	"""<0, 0, >0 like opkg's pkg_compare_versions: epoch, then version, then revision."""
	ea, ua, ra = _split_version(a)
	eb, ub, rb = _split_version(b)
	if ea != eb:
		return ea - eb
	return _verrevcmp(ua, ub) or _verrevcmp(ra, rb)


def _stanzas(text):
	for stanza in (text or "").split("\n\n"):
		fields = {}
		for line in stanza.splitlines():
			if ": " in line and not line.startswith(" "):
				k, v = line.split(": ", 1)
				fields[k] = v.strip()
		if fields.get("Package"):
			yield fields


def feed_versions(texts):
	"""{name: newest version} from our feed's package lists (opkg's downloaded Packages files)."""
	found = {}
	for text in texts:
		for f in _stanzas(text):
			name, version = f["Package"], f.get("Version", "")
			if version and (name not in found or compare_versions(version, found[name]) > 0):
				found[name] = version
	return found


def installed_all(text):
	"""{name: (version, held)} for every installed package, from opkg's status file."""
	found = {}
	for f in _stanzas(text):
		words = f.get("Status", "").split()
		if len(words) == 3 and words[2] == "installed":
			found[f["Package"]] = (f.get("Version", ""), words[1] == "hold")
	return found


def upgradable_from(feed, installed):
	"""[{name, installed, available[, base]}]: installed packages our feed has newer, ours and the base
	packages base_allowed accepts. Works out what "opkg list-upgradable" would say, which hides held
	packages (and on images with user feeds every image package is held)."""
	out = []
	for name in sorted(installed):
		have, available = installed[name][0], feed.get(name)
		if not available or compare_versions(available, have) <= 0:
			continue
		if ours(name):
			out.append({"name": name, "installed": have, "available": available})
		elif base_allowed(name):
			out.append({"name": name, "installed": have, "available": available, "base": True})
	return out


def trial_ok(text, names):
	"""True when opkg's trial run touches some of names and nothing else."""
	touched = set(re.findall(r"^(?:Upgrading|Installing|Downgrading|Removing|Configuring) (\S+)", text, re.M))
	return bool(touched) and touched <= set(names)


def classify(output):
	"""A short reason for a failed opkg run (opkg prints only "Error" for download problems)."""
	o = output.lower()
	if "could not lock" in o:
		return "busy"
	if any(s in o for s in ("signature verification failed", "signature file is missing", "failed to download signature",
			"removed the package list", "no sufficently trusted", "no sufficiently trusted", "signature status returned error",
			"file size mismatch", "corrupt package", "checksum")):
		return "notGenuine"
	if "no space left" in o:
		return "noSpace"
	if "satisfy" in o or "dependenc" in o:
		return "dependencies"
	if "failed to download" in o or o.strip() == "timed out":
		return "unreachable"
	return "failed"


def restart_need(before, after):
	changed = sorted(n for n in after if after.get(n) != before.get(n))
	if BRIDGE in changed or any(not ours(n) for n in changed):   # the bridge, or Enigma2 and its parts
		return changed, "enigma2"
	return changed, ("ui" if changed else "")


# --- what this box allows -------------------------------------------------------------------------

def _read(path):
	try:
		with open(path, encoding="utf-8", errors="replace") as f:
			return f.read()
	except OSError:
		return None


def ours_dir():
	"""The folder with our feed and signing rules: the private one (images with user feeds), else
	/etc/opkg (older images)."""
	return OURS_DIR if os.path.isfile(os.path.join(OURS_DIR, SIGNING_CONF)) else OPKG_DIR


def user_feeds_possible():
	"""Only when our signed feed is out of /etc/opkg: there, signature checks would refuse any user feed,
	and the image's packages are held only in images that moved it."""
	return ours_dir() == OURS_DIR


def feed_text():
	"""Our feed as this box uses it (updates, store, plugins): the early folder while the switch is on."""
	return _with_early(_read(os.path.join(ours_dir(), FEED_CONF)) or "")


def readiness(now=None):
	"""("", endpoint) when this box can check, else (reason, None)."""
	signing = _read(os.path.join(ours_dir(), SIGNING_CONF))
	if signing is None or not signing_on(signing) or not os.path.exists(trusted_ca(signing)):
		return "unsigned", None
	feed = feed_text()
	end = feed_endpoint(feed_urls(feed)) if feed else None
	if end is None:
		return "noFeed", None
	if (now if now is not None else time.time()) < MIN_TIME:
		return "clock", None
	return "", end


def feed_ca():
	"""The certificate file named in the box's signing rules (checked by readiness), or None."""
	return trusted_ca(_read(os.path.join(ours_dir(), SIGNING_CONF)) or "")


def probe(host, port, cafile=PUBLIC_CA_FILE, timeout=PROBE_TIMEOUT):
	"""A TLS connection to the feed trusting only cafile (the same file opkg uses). "" when fine, else a reason."""
	ctx = ssl.create_default_context(cafile=cafile)   # cafile given: no other CA is loaded
	ctx.minimum_version = ssl.TLSVersion.TLSv1_2
	try:
		with socket.create_connection((host, port), timeout=timeout) as sock:
			with ctx.wrap_socket(sock, server_hostname=host):
				return ""
	except ssl.SSLCertVerificationError as e:
		code = getattr(e, "verify_code", 0)
		if code == 9:     # X509_V_ERR_CERT_NOT_YET_VALID: the box's clock is behind
			return "clock"
		if code == 10:    # X509_V_ERR_CERT_HAS_EXPIRED: the certificate ended, or the clock is ahead
			return "expired"
		return "notTrusted"
	except ssl.SSLError:
		return "notTrusted"
	except OSError:
		return "unreachable"


PRIVATE_CONF = "nonameos-private.conf"


PRIVATE_OPTIONS = ("lists_dir", "cache_dir")   # set by us inside the private folder, never copied


def _keep_base_line(line):
	"""Base file lines we copy: not sources (only our feed file names them) and not lists_dir or
	cache_dir (ours are private; opkg keeps the first value it sees, so the box's own must not come first)."""
	words = line.split()
	if not words:
		return True
	if words[0] in ("src", "src/gz", "dist"):
		return False
	return not (words[0] == "option" and len(words) > 1 and words[1] in PRIVATE_OPTIONS)


def plugin_feed_text(text):
	"""Our feed's source lines turned into the plugin folders, shared by every model as in OpenPLi's feed
	(owner, 22 Dec): "src/gz nonameos-all <url>/<box>/all" gives "src/gz galiton-plugins-all <url>/plugins/all",
	and the same for the processor type and the box's own small folder. Bridges up to 0.72.0 read
	<url>/<box>/plugins/, which stays online for them. Only HTTPS lines of that exact shape; the normal
	folder (never the early one: plugins have none). "" when there is none."""
	out = []
	for line in (text or "").splitlines():
		m = re.match(r"^src/gz nonameos-([a-z0-9_-]+) (https://\S+)/([a-z0-9_-]+)$", line.strip())
		if m and m.group(1) == m.group(3) and "/candidate/" not in m.group(2) + "/":
			root = re.sub(r"^(https://[^/]+(?:/[^/]+)*)/[^/]+$", r"\1", m.group(2))   # without the box's folder
			out.append("src/gz %s%s %s/plugins/%s" % (PLUGIN_LIST_PREFIX, m.group(1), root, m.group(1)))
	return "\n".join(out) + "\n" if out else ""


# The command line (owner, 21 Dec): `opkg update` / `opkg install` over telnet or SSH read the box's normal
# /etc/opkg, which on images with user feeds named none of our folders, so install scripts that need a
# package from a feed failed. This file names our feed there too, as other images do with theirs: the system
# and plugin folders, always the normal ones (never the early folder). Plain lists, no signature options
# (they apply to every feed in /etc/opkg and would refuse the user's own feeds); HTTPS with the box's public
# certificate list. Our core stays safe: every image package is held, Software update and the Store keep
# their own private signed settings (make_private_conf never copies /etc/opkg sources; the Store's user-feed
# jobs copy only the user-feeds file). SECURITY-CRITICAL (update path): needs human review.
CLI_CONF = "galiton-feed.conf"
CLI_PREFIX = "galiton-"


def cli_feed_text(text, cafile=""):
	"""/etc/opkg/galiton-feed.conf from our feed file: "src/gz nonameos-all <url>/<box>/all" gives
	"src/gz galiton-all <url>/<box>/all" and "src/gz galiton-plugins-all <url>/plugins/all". Only
	HTTPS lines of that exact shape, never the early folder. "" when there is none."""
	ours = []
	for line in (text or "").splitlines():
		m = re.match(r"^src/gz nonameos-([a-z0-9_-]+) (https://\S+)/([a-z0-9_-]+)$", line.strip())
		if m and m.group(1) == m.group(3) and "/candidate/" not in m.group(2) + "/":
			ours.append("src/gz %s%s %s/%s" % (CLI_PREFIX, m.group(1), m.group(2), m.group(1)))
	if not ours:
		return ""
	lines = ["# Galiton: our feed for the command line (opkg update, opkg install). Written by the bridge at",
		"# every start from /etc/nonameos/opkg/nonameos-feed.conf; changes here are replaced."]
	lines += ours + plugin_feed_text(text).splitlines()
	if cafile:
		lines.append("option ssl_ca_file " + cafile)
	return "\n".join(lines) + "\n"


def write_cli_feed():
	"""Writes /etc/opkg/galiton-feed.conf (images with user feeds only: older images keep our signed feed
	in /etc/opkg). True when the file changed. Our feed file gone: the file goes too."""
	if not user_feeds_possible():
		return False
	cafile = PUBLIC_CA_FILE if os.path.exists(PUBLIC_CA_FILE) else ""
	text = cli_feed_text(_read(os.path.join(OURS_DIR, FEED_CONF)) or "", cafile)
	path = os.path.join(OPKG_DIR, CLI_CONF)
	old = _read(path)
	if not text:
		if old is not None:
			os.remove(path)
			log.warning("command line feed removed: no feed file")
			return True
		return False
	if old == text:
		return False
	with open(path + ".new", "w") as f:
		f.write(text)
	os.chmod(path + ".new", 0o644)
	os.replace(path + ".new", path)
	log.info("command line feed written (%d folders)", text.count("\nsrc/gz "))
	return True


def make_private_conf(dest=PRIVATE, src=None, ours_src=None, plugins=False):
	"""Fresh root-only folder with only our feed, the signing rules and the box's own settings, and
	its own package lists: Enigma2's updater refreshing the shared lists between our trial run and
	the real install cannot change what we install (Codex review finding 3).
	src: the box's opkg folder (base settings, never its feeds); ours_src: where our feed and signing
	rules are (ours_dir()). The user's feed files are never copied. plugins=True: the feed file holds
	only our OpenPLi plugin folders (plugin_feed_text), with the same signing rules.
	Downloaded packages also go into this folder, not opkg's shared /var/cache/opkg (RAM on these
	boxes, never emptied until a restart: about 3 MB lost per update, 37 MB on the Trio by 5 Dec).
	The folder is deleted after every job, so nothing stays in RAM."""
	shutil.rmtree(dest, ignore_errors=True)
	os.makedirs(dest, mode=0o700)
	os.chmod(dest, 0o700)
	lists = os.path.join(dest, "lists")
	os.makedirs(lists, mode=0o700)
	cache = os.path.join(dest, "cache")
	os.makedirs(cache, mode=0o700)
	src = src or OPKG_DIR
	ours_src = ours_src or ours_dir()
	for name in BASE_CONFS + (SIGNING_CONF, FEED_CONF):
		text = _read(os.path.join(src if name in BASE_CONFS else ours_src, name))
		if text is None:
			if name in BASE_CONFS:
				continue
			raise OSError("missing " + name)
		if name in BASE_CONFS:
			text = "".join(l for l in text.splitlines(True) if _keep_base_line(l))
		elif name == FEED_CONF and plugins:
			text = plugin_feed_text(text)
			if not text:
				raise OSError("no plugin folders for this feed")
		elif name == FEED_CONF:
			text = _with_early(text)
		with open(os.path.join(dest, name), "w") as f:
			f.write(text)
	with open(os.path.join(dest, PRIVATE_CONF), "w") as f:
		f.write("# NoNameOS software update: this job's own package lists and downloads\n"
			"option lists_dir %s\noption cache_dir %s\n" % (lists, cache))
	return dest


TIMED_OUT = -9   # _opkg's exit code when it hit its time limit


def _stop_group(proc):
	"""Stops opkg and everything it started (package scripts): opkg runs in its own session, so its
	process group holds them all. Killing only opkg could leave a script running as root while the
	next job starts (Codex review finding 2). Waits until opkg itself is gone."""
	try:
		os.killpg(proc.pid, signal.SIGKILL)
	except (AttributeError, OSError):   # no process groups (not Linux) or already gone
		try:
			proc.kill()
		except OSError:
			pass
	try:
		proc.communicate(timeout=10)
	except Exception:
		pass


def _opkg(args, timeout, conf_dir=PRIVATE):
	env = {"PATH": "/usr/sbin:/usr/bin:/sbin:/bin", "OPKG_CONF_DIR": conf_dir, "LANG": "C", "LC_ALL": "C"}
	try:
		proc = subprocess.Popen([OPKG] + args, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, env=env,
			start_new_session=True)
	except OSError as e:
		return -1, "cannot start opkg: %s" % e
	try:
		out, _ = proc.communicate(timeout=timeout)
		return proc.returncode, out.decode("utf-8", "replace")
	except subprocess.TimeoutExpired:
		_stop_group(proc)
		return TIMED_OUT, "timed out"


# --- holds (DECISIONS "User feeds in the Store": a user feed can never replace a system package) --------

def _flag(state, names, conf_dir=PRIVATE):
	"""opkg flag hold|user for names. True when opkg said yes."""
	if not names:
		return True
	code, out = _opkg(["flag", state] + list(names), TIMEOUTS["list"], conf_dir)
	if code != 0:
		log.warning("opkg flag %s failed for %s: %s", state, ", ".join(names), _first_error(out))
	return code == 0


def held(names):
	"""The ones of names that are installed and held now."""
	found = installed_all(_status_text())
	return [n for n in names if found.get(n, ("", False))[1]]


def unhold(names, conf_dir=PRIVATE):
	"""Lifts the hold of names for one job, written down first: a bridge that stops part-way holds them
	again at its next start (rehold_pending). Returns the ones that were held: give them to rehold()."""
	names = held(names)
	if names:
		os.makedirs(os.path.dirname(REHOLD_FILE), exist_ok=True)
		with open(REHOLD_FILE, "w") as f:
			f.write("\n".join(names) + "\n")
		_flag("user", names, conf_dir)
	return names


def rehold(names, conf_dir=PRIVATE):
	"""Holds names again (installed ones only; a removed package has nothing to hold)."""
	installed = installed_all(_status_text())
	names = [n for n in names if n in installed]
	if _flag("hold", names, conf_dir):
		try:
			os.remove(REHOLD_FILE)
		except OSError:
			pass
		return True
	return False


def rehold_pending():
	"""At bridge start: holds again what an interrupted job had unheld (REHOLD_FILE)."""
	text = _read(REHOLD_FILE)
	if text is None:
		return
	names = [n for n in text.split() if NAME_OK.match(n)]
	log.warning("holding again after an interrupted job: %s", ", ".join(names) or "nothing")
	rehold(names, conf_dir=OPKG_DIR)


def _feed_lists(lists_dir=None):
	"""The text of our feed's package lists in this job's private folder (opkg update wrote them)."""
	lists_dir = lists_dir or os.path.join(PRIVATE, "lists")
	texts = []
	for name in sorted(os.listdir(lists_dir)):
		if not name.endswith(".sig"):
			texts.append(_read(os.path.join(lists_dir, name)) or "")
	return texts


# --- the worker -----------------------------------------------------------------------------------

def _set(stage=None, result=None, job=None):
	with _lock:
		if job is not None:
			_state["job"] = job
		if stage is not None:
			_state["stage"] = stage
		if result is not None:
			_state["result"] = result
		_state["seq"] += 1


def _status_text():
	return _read(STATUS_FILE) or ""


def _installed(extra=()):
	return installed_versions(_status_text(), extra)


BASE_TEXT = re.compile(r"^[A-Za-z0-9.+~_-]{1,64}$")
ENIGMA_INFO = "/usr/lib/enigma.info"
BASE_KEYS = ("basedistro", "displaydistro", "imgrevision", "imagebuild", "compiledate")
_image_info = None


def image_info(text):
	"""The keys of Enigma2's /usr/lib/enigma.info the base line needs (key='value' lines)."""
	found = {}
	for line in (text or "").splitlines():
		k, _, v = line.strip().partition("=")
		if k in BASE_KEYS:
			found[k] = v.strip().strip("'\"")
	return found


def _image():
	global _image_info
	if _image_info is None:   # written when the image is built: read once
		_image_info = image_info(_read(ENIGMA_INFO))
	return _image_info


def base_info(info, enigma2):
	"""The OpenPLi base this box runs, for the Software update screen: the OpenPLi commit and date its
	image was built from (Enigma2's own /usr/lib/enigma.info: imgrevision, compiledate) and the
	Enigma2 version installed now (base updates from our feed can move it past the image's).
	Values that are missing or look wrong are sent as ""; the screen then says "unknown"."""
	def clean(v):
		v = (v or "").strip()
		return v if BASE_TEXT.match(v) else ""
	# Our image names itself Galiton in displaydistro (Enigma2's slot list, About); the base it is built
	# on is in basedistro (meta-nonameos enigma-info.bbappend). Older images: displaydistro.
	return {"distro": clean(info.get("basedistro") or info.get("displaydistro")) or "OpenPLi",
		"revision": clean(info.get("imgrevision") or info.get("imagebuild")),
		"built": clean(info.get("compiledate")), "enigma2": clean(enigma2)}


def _fail(kind, reason, detail=""):
	log.warning("%s stopped: %s%s", kind, reason, (" (" + detail + ")") if detail else "")
	return {"kind": kind, "ok": False, "error": reason, "time": int(time.time())}


def _first_error(output):
	for line in output.splitlines():
		if "error" in line.lower() or "fail" in line.lower():
			return line.strip()[:160]
	return output.strip().splitlines()[0][:160] if output.strip() else ""


def _refresh(kind):
	"""Probe, private config, opkg update, list upgradable. (result or None, updates, installed)."""
	reason, end = readiness()
	if reason:
		return _fail(kind, reason), [], {}
	_set(stage="connect")
	cafile = feed_ca()
	if not cafile:
		return _fail(kind, "unsigned"), [], {}
	reason = probe(end[0], end[1], cafile)
	if reason:
		return _fail(kind, reason), [], {}
	make_private_conf()
	_set(stage="list")
	code, out = _opkg(["update"], TIMEOUTS["update"])
	if code != 0:
		return _fail(kind, classify(out), _first_error(out)), [], {}
	installed = _installed()
	# Not "opkg list-upgradable": it hides held packages (every image package on new images).
	return None, upgradable_from(feed_versions(_feed_lists()), installed_all(_status_text())), installed


def run_check():
	failed, updates, _ = _refresh("check")
	if failed:
		return failed
	log.info("check: %d update(s): %s", len(updates), ", ".join("%s %s" % (u["name"], u["available"]) for u in updates) or "none")
	return {"kind": "check", "ok": True, "error": "", "updates": updates, "time": int(time.time())}


def run_install():
	failed, updates, before = _refresh("install")
	if failed:
		return failed
	if not updates:
		return {"kind": "install", "ok": True, "error": "", "updates": [], "changed": [], "restart": "", "time": int(time.time())}
	names = [u["name"] for u in updates]
	base = [u["name"] for u in updates if u.get("base")]
	if base:
		before = _installed(base)
	# Held packages cannot change: lift the hold of exactly these for this run, then hold them again.
	lifted = unhold(names)
	try:
		return _upgrade(updates, names, base, before)
	finally:
		rehold(lifted)


def _upgrade(updates, names, base, before):
	_set(stage="trial")
	code, out = _opkg(["upgrade", "--noaction"] + names, TIMEOUTS["trial"])
	if code != 0:
		return _fail("install", classify(out), _first_error(out))
	if not trial_ok(out, names):
		return _fail("install", "otherPackages", _first_error(out))
	if os.path.exists(TEST_FLAG):
		log.info("TEST MODE: trial passed for %s, nothing installed", ", ".join(names))
		return {"kind": "install", "ok": True, "error": "", "testMode": True, "updates": updates, "changed": [],
			"restart": "", "time": int(time.time())}
	_set(stage="install")
	log.info("installing %s", ", ".join("%s %s" % (u["name"], u["available"]) for u in updates))
	code, out = _opkg(["upgrade"] + names, TIMEOUTS["upgrade"])
	after = _installed(base)
	changed, restart = restart_need(before, after)
	if code == TIMED_OUT:
		# opkg and its scripts were stopped part-way: the box may be half updated. No new job until
		# Enigma2 restarts (the screen says so); rollback_feed.py stays the way back.
		with _lock:
			_state["blocked"] = "interrupted"
		result = _fail("install", "interrupted", "install hit its time limit")
		result.update({"changed": changed, "restart": restart})
		return result
	if code != 0:
		result = _fail("install", classify(out), _first_error(out))
		result.update({"changed": changed, "restart": restart})
		return result
	log.info("installed: %s; restart: %s", ", ".join("%s %s" % (n, after[n]) for n in changed) or "nothing", restart or "none")
	return {"kind": "install", "ok": True, "error": "", "updates": updates, "changed": changed, "restart": restart,
		"time": int(time.time())}


def _work(kind):
	try:
		mark = feed_mark() if kind == "check" else ""   # read first: an upload during the check is seen next hour
		result = run_check() if kind == "check" else run_install()
		if mark and result.get("ok"):
			_write_mark(mark)
	except Exception:
		log.exception("%s failed", kind)
		result = {"kind": kind, "ok": False, "error": "failed", "time": int(time.time())}
	finally:
		shutil.rmtree(PRIVATE, ignore_errors=True)
	_set(stage="", result=result, job="")


# --- requests ---------------------------------------------------------------------------------------

def status(msg=None):
	reason, end = readiness()
	with _lock:
		job, stage, result, blocked = _state["job"], _state["stage"], _state["result"], _state["blocked"]
	if not reason and blocked:
		reason = blocked   # "interrupted" or "restarting": no new job until Enigma2 restarts
	installed = _installed(("enigma2",))
	enigma2 = installed.pop("enigma2", "")   # not one of ours: shown only in the base line
	return {"canCheck": reason == "", "reason": reason, "server": "%s:%d" % end if end else "",
		"installed": installed, "job": job, "stage": stage, "result": result,
		"testMode": os.path.exists(TEST_FLAG), "base": base_info(_image(), enigma2), "early": early_on()}


def _start(kind):
	reason, _ = readiness()
	if reason:
		return {"error": reason}
	with _lock:
		if _state["blocked"]:
			return {"error": _state["blocked"]}
		if _state["job"]:
			return {"error": "busy"}
		_state.update(job=kind, stage="start", result=None)
		_state["seq"] += 1
	log.info("%s started", kind)
	threading.Thread(target=_work, args=(kind,), name="nonameos-" + kind, daemon=True).start()
	_poll()
	return {"started": True}


def check(msg):
	return _start("check")


def install(msg):
	return _start("install")


def set_early(msg):
	"""Get early updates on or off. Not while a check, install or store job runs (its feed must not change
	under it), and not while an install waits for its Enigma2 restart (clearing its result would take away
	Restart now; Codex review 11 Dec, G04). The last result is cleared: it came from the other folder.
	Turning it off never downgrades: a check only offers versions newer than the installed ones."""
	on = msg.get("on")
	if not isinstance(on, bool):
		return {"error": "badRequest"}
	with _lock:
		if _state["job"] or _state["blocked"]:
			return {"error": "busy"}
		if waits_for_restart(_state["result"]):
			return {"error": "restartPending"}
		if on:
			os.makedirs(os.path.dirname(EARLY_FILE), exist_ok=True)
			with open(EARLY_FILE, "w") as f:
				f.write("1\n")
		elif os.path.exists(EARLY_FILE):
			os.remove(EARLY_FILE)
		_state["result"] = None
		_state["seq"] += 1
	log.info("early updates %s", "on" if on else "off")
	_poll()
	return {"early": on}


def _recording():
	nav = getattr(session, "nav", None)
	return bool(nav is not None and nav.getRecordings())


def restart(msg):
	"""Restart Enigma2 after an update of the bridge or of Enigma2 and its parts. The restart is reserved under the same lock that starts
	jobs, so no job can start in the 1.5 s before it, and checked again just before it happens
	(Codex review finding 4)."""
	if _recording():
		return {"error": "recording"}
	with _lock:
		result, job, blocked = _state["result"], _state["job"], _state["blocked"]
		if blocked == "restarting":
			return {"error": "restarting"}
		if job:
			return {"error": "busy"}
		if not result or result.get("kind") != "install" or result.get("restart") != "enigma2":
			return {"error": "nothing to restart"}
		_state["blocked"] = "restarting"
		_state["seq"] += 1
	log.info("restarting Enigma2 for the new versions in 1.5 s")
	global _restart_timer
	from enigma import eTimer
	_restart_timer = eTimer()
	_restart_timer.callback.append(_restart_now)
	_restart_timer.start(1500, True)   # the reply reaches the UI first
	_poll()   # the UI hears "restarting" at once
	return {"restarting": True}


def _restart_now():
	"""The delayed half of restart(): only when still safe, else cancelled with the reason."""
	with _lock:
		if _state["blocked"] != "restarting":
			return
		why = "busy" if _state["job"] else ("recording" if _recording() else "")
		if why:
			_state["blocked"] = ""
			if _state["result"]:
				_state["result"] = dict(_state["result"], restartError=why)
			_state["seq"] += 1
	if why:
		log.warning("restart cancelled: %s", why)
		_poll()
		return
	from enigma import quitMainloop
	quitMainloop(3)   # 3 = restart the TV software


def installing():
	"""True while opkg may be changing packages: a software update, or a store item being installed or
	removed. Reading a list (a check, the store's list) changes nothing. Call with _lock held."""
	return _state["job"] == "install" or (_state["job"] == "store" and _state["storeJob"] not in ("list", "pluginFetch", "pluginIndex"))


def reserve_restart():
	"""For the restarts in Settings -> System (power.py; owner's review 6 Dec): ("", what blocked jobs
	before) when the restart may go ahead, no job can start from now on; else ("installing" or
	"restarting", ""). An interrupted install does not refuse it: that one needs the restart."""
	with _lock:
		before = _state["blocked"]
		if before == "restarting":
			return "restarting", ""
		if installing():
			return "installing", ""
		_state["blocked"] = "restarting"
		_state["seq"] += 1
	_poll()
	return "", before


def release_restart(before):
	"""The reserved restart does not happen after all: jobs as before."""
	with _lock:
		_state["blocked"] = before
		_state["seq"] += 1
	_poll()


# --- nightly check -----------------------------------------------------------------------------------

def nightly_slot(now, done, localtime=time.localtime, mktime=time.mktime):
	"""The 04:30 a nightly check is due for now, or 0. done: the slot already checked for (file)."""
	if now < MIN_TIME:   # the box does not have the right time yet
		return 0
	from .iptv_daily import last_slot
	slot = last_slot(now, NIGHTLY, localtime=localtime, mktime=mktime)
	return slot if slot > done else 0


def waits_for_restart(result):
	"""An install that needs Enigma2 restarted: a check would replace its result and its Restart button."""
	return bool(result) and result.get("kind") == "install" and result.get("restart") == "enigma2"


def _read_done():
	try:
		with open(NIGHTLY_FILE, encoding="utf-8") as f:
			slot = json.load(f).get("slot", 0)
		return slot if isinstance(slot, (int, float)) else 0
	except (OSError, ValueError, AttributeError):
		return 0


def _write_done(slot):
	os.makedirs(os.path.dirname(NIGHTLY_FILE), exist_ok=True)
	fd = os.open(NIGHTLY_FILE + ".new", os.O_CREAT | os.O_WRONLY | os.O_TRUNC, 0o600)
	with os.fdopen(fd, "w") as f:
		json.dump({"slot": int(slot)}, f)
	os.replace(NIGHTLY_FILE + ".new", NIGHTLY_FILE)


def _in_the_way(now):
	"""True while the box must not check by itself: Software update cannot check (off, not signed, no network
	time), a recording runs, a job is busy or an install waits for its restart."""
	if readiness(now)[0] or _recording():
		return True
	with _lock:
		return bool(_state["job"] or _state["blocked"] or waits_for_restart(_state["result"]))


def nightly():
	"""Every 10 min: when a nightly check is due, start the normal check (the UI hears the result as
	usual). Waits, and looks again 10 min later, while something is in the way."""
	try:
		now = time.time()
		slot = nightly_slot(now, _read_done())
		if not slot or _in_the_way(now):
			return
		_write_done(slot)
		log.info("nightly check")
		_start("check")
	except Exception:
		log.exception("nightly check")
	finally:
		if _night_timer is not None:
			_night_timer.start(NIGHTLY_EVERY_MS, True)


# --- hourly look: did the feed change? ------------------------------------------------------------

def feed_mark():
	"""A short mark of our feed as it is now (its address and the first list's signature), or "" when it
	cannot be read. Only a hint to run the normal check, which proves everything itself. Worker threads only."""
	try:
		if readiness()[0]:
			return ""
		from .store_catalog import fetch   # HTTPS with opkg's certificate file only, no redirects
		url = feed_urls(feed_text())[0].rstrip("/") + "/Packages.sig"
		data, _ = fetch(url, feed_ca(), LOOK_MAX_BYTES, timeout=PROBE_TIMEOUT)
		return hashlib.sha256(url.encode() + b"\n" + data).hexdigest() if data else ""
	except Exception:
		log.exception("feed mark")
		return ""


def _read_mark():
	try:
		with open(LOOK_FILE, encoding="utf-8") as f:
			return str(json.load(f).get("mark", ""))
	except (OSError, ValueError, AttributeError):
		return ""


def _write_mark(mark):
	"""After a good check only, so a failed one is tried again an hour later. Written only when it changed."""
	try:
		if mark == _read_mark():
			return
		os.makedirs(os.path.dirname(LOOK_FILE), exist_ok=True)
		with open(LOOK_FILE + ".new", "w", encoding="utf-8") as f:
			json.dump({"mark": mark}, f)
		os.replace(LOOK_FILE + ".new", LOOK_FILE)
	except OSError:
		log.exception("feed mark not kept")


def _look_work():
	mark = feed_mark()   # never raises
	_look["changed"] = bool(mark) and mark != _read_mark()
	_look["step"] = "read"


def look():
	"""Every hour: read the feed's mark in a worker thread, and half a minute later start the normal check
	when it changed (the UI hears the result as usual). Never installs. No network: quiet, next hour."""
	wait = LOOK_EVERY_MS
	try:
		if _look["step"] == "reading":
			wait = LOOK_WAIT_MS
		elif _in_the_way(time.time()):
			wait = LOOK_AGAIN_MS
		elif _look["step"] == "":
			_look["step"] = "reading"
			threading.Thread(target=_look_work, name="nonameos-look", daemon=True).start()
			wait = LOOK_WAIT_MS
		else:
			_look["step"] = ""
			if _look["changed"]:
				log.info("the feed changed")
				_start("check")
	except Exception:
		_look["step"] = ""
		log.exception("hourly look")
	finally:
		if _look_timer is not None:
			_look_timer.start(wait, True)


# --- events ---------------------------------------------------------------------------------------

def _poll():
	"""While a job runs, send the status out whenever it changed (Enigma2's own timer, main loop)."""
	global _sent_seq
	with _lock:
		seq, busy = _state["seq"], bool(_state["job"])
	if seq != _sent_seq and _broadcast:
		_sent_seq = seq
		_broadcast({"type": "event", "event": "softwareUpdate", "update": status()})
	if _timer is not None:
		if busy:
			_timer.start(POLL_MS, True)


def start(broadcast):
	global _broadcast, _timer, _night_timer, _look_timer
	from enigma import eTimer
	_broadcast = broadcast
	_timer = eTimer()
	_timer.callback.append(_poll)
	_night_timer = eTimer()
	_night_timer.callback.append(nightly)
	_night_timer.start(NIGHTLY_EVERY_MS, True)
	_look_timer = eTimer()
	_look_timer.callback.append(look)
	_look_timer.start(LOOK_FIRST_MS + random.randrange(2 * 60 * 1000), True)
	try:
		rehold_pending()   # only after a job stopped part-way (the file is normally absent: no opkg run)
	except Exception:
		log.exception("holding again failed")
	try:
		write_cli_feed()
	except Exception:
		log.exception("command line feed not written")


def register(handlers):
	handlers.update({"updateStatus": status, "updateCheck": check, "updateInstall": install, "updateRestart": restart,
		"updateEarly": set_early})
