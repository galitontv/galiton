# NoNameOS bridge: the user's own feeds, fetched and indexed in a process of its own (docs/DECISIONS.md
# "User feeds in the Store"). SECURITY-CRITICAL (human review): reads lists from servers we do not control.
#
# plugins.py starts this file as a separate low-priority process (nice), so Enigma2 and the TV picture
# never wait for the network or for parsing:
#   python3 plugin_index.py fetch <job.json>   download each feed that is on, write its list where opkg
#                                              reads it, then build the index
#   python3 plugin_index.py index <job.json>   only build the index (lists changed by someone else)
# job.json: {"feeds": [{"id", "url", "on"}], "lists": opkg's lists folder, "index": index file,
#            "result": result file, "cafile": certificates for https or ""}
# Limits: one feed at a time, FEED_TIMEOUT per feed, MAX_LIST bytes per list (compressed and
# unpacked), MAX_PACKAGES plugins per feed. A feed that fails is marked with the reason and skipped.
# User feeds are listed as they are (every package, softcam programs too); only keys, server lines,
# card-sharing presets and ready-made IPTV lists are left out (legal rule; see shared() below).
# No imports from the bridge package: this file runs on its own (and is imported by the PC tests).
import json
import os
import re
import socket
import ssl
import sys
import time
import urllib.error
import urllib.request
import zlib

MAX_LIST = 20 * 1024 * 1024
MAX_PACKAGES = 20000
FEED_TIMEOUT = 120
READ_TIMEOUT = 30
CHUNK = 64 * 1024
LIST_PREFIX = "galiton-user-"   # opkg source name of a user feed: galiton-user-<id>
PLUGIN_PREFIX = "enigma2-plugin-"
NAME_OK = re.compile(r"^[a-z0-9][a-z0-9.+-]{0,99}$")
VERSION_OK = re.compile(r"^[A-Za-z0-9.+~:_-]{1,64}$")
SECTION_OK = re.compile(r"[^a-z0-9/_-]")
AGENT = "Galiton-receiver"

# Softcam and card-sharing packages are never listed (AGENTS.md legal rule). Same name rule as
# build/tools/softcam_policy.py (the image and feed check); tests/test_plugins.py keeps both equal.
NAME_PREFIXES = ("softcam", "oscam", "ncam", "cccam", "mgcamd", "gbox", "evocamd", "newcs", "rqcamd",
	"wicardd", "cardserver")
NAME_PARTS = ("icam", "camd", "sbox")
SECTION_PREFIXES = ("softcam", "cardserver", "cardshar")
SECTION_WORDS = ("cam", "cams", "emu", "emus")
_SPLIT = re.compile(r"[-_.+/]")


def banned_name(name):
	for part in _SPLIT.split(name.lower()):
		if part in NAME_PARTS or part.startswith(NAME_PREFIXES):
			return True
	return False


def banned_section(section):
	return any(part in SECTION_WORDS or part.startswith(SECTION_PREFIXES) for part in _SPLIT.split(section.lower()))


# User feeds as they are (owner, 12 Dec; DECISIONS "User feeds as they are"): every package of a feed the
# user added is listed, softcam programs included; the user is responsible for what they install. Left out
# (AGENTS.md legal rule): packages that carry the means around encryption or subscriptions (keys, server
# lines, card-sharing presets) and ready-made IPTV lists. Developer packages are left out as noise.
# Our own feed keeps the stricter rule above (enigma2-plugin-* only, no softcams at all).
SHARED_ALWAYS = ("keyadder", "keyupdater", "softcamkey", "softcamkeys", "bisskey", "bisskeys", "constantcw",
	"freecccam", "freeserver", "freeservers", "freeline", "freelines", "cardsharing", "cardshare",
	"iptvlist", "iptvlists", "freeiptv", "m3ulist", "m3ulists")
CAM_WORDS = ("softcam", "softcams", "oscam", "ncam", "cccam", "mgcamd", "gbox", "wicardd", "cardserver",
	"camd", "cam", "cams", "emu", "biss")
SHARE_WORDS = ("key", "keys", "line", "lines", "cline", "clines", "nline", "nlines", "server", "servers",
	"config", "configs", "conf", "preset", "presets", "account", "accounts", "reader", "readers", "free")
IPTV_LIST_WORDS = ("list", "lists", "bouquet", "bouquets", "playlist", "playlists", "channels", "free")
SHARED_SECTIONS = ("keys", "softcamkeys", "lines", "cardsharing", "cardshare")
DEV_SUFFIXES = ("-dev", "-dbg", "-staticdev", "-src")


def shared(name, section=""):
	"""True for a package of a user feed that is never listed: keys, lines, card-sharing presets, IPTV lists."""
	parts = set(_SPLIT.split(name.lower()))
	if parts & set(SHARED_ALWAYS):
		return True
	if parts & set(CAM_WORDS) and parts & set(SHARE_WORDS):
		return True
	if "iptv" in parts and parts & set(IPTV_LIST_WORDS):
		return True
	return any(p in SHARED_SECTIONS or p.startswith("cardshar") for p in _SPLIT.split(section.lower()))


def clean_text(text, limit):
	"""One line of printable text from a list field, at most limit characters."""
	text = "".join(c if c.isprintable() else " " for c in text)
	return " ".join(text.split())[:limit]


def entries(text, limit=MAX_PACKAGES, user=False):
	"""[[name, version, size, description, section, depends]] of the listed packages in a Packages text,
	every field checked or cut; the newest version of a name wins. Our feed (user False): enigma2-plugin-*
	only, softcam and card-sharing packages left out. A user feed (user True): every package except the
	shared() ones and developer packages."""
	found = {}
	for stanza in text.split("\n\n"):
		fields = {}
		key = None
		for line in stanza.splitlines():
			if line[:1] in (" ", "\t"):
				continue   # continued description lines: the first line is enough
			k, sep, v = line.partition(":")
			if sep:
				key = k.strip()
				fields[key] = v.strip()
		name, version = fields.get("Package", ""), fields.get("Version", "")
		section = SECTION_OK.sub("", fields.get("Section", "").lower())[:40]
		if not NAME_OK.match(name) or not VERSION_OK.match(version):
			continue
		if user:
			if shared(name, section) or name.endswith(DEV_SUFFIXES):
				continue
		elif not name.startswith(PLUGIN_PREFIX) or banned_name(name) or banned_section(section):
			continue
		try:
			size = max(0, min(int(fields.get("Size", "0")), 1 << 40))
		except ValueError:
			size = 0
		entry = [name, version, size, clean_text(fields.get("Description", ""), 200), section,
			clean_text(fields.get("Depends", ""), 400)]
		if name not in found:
			if len(found) >= limit:
				break
			found[name] = entry
		elif _newer(version, found[name][1]):
			found[name] = entry
	return list(found.values())


def _newer(a, b):
	"""a > b in opkg's order (kept here so this file needs nothing from the bridge)."""
	def order(c):
		return -1 if c == "~" else 0 if c.isdigit() else ord(c) if c.isalpha() else ord(c) + 256

	def part(x, y):
		i = j = 0
		while i < len(x) or j < len(y):
			first = 0
			while (i < len(x) and not x[i].isdigit()) or (j < len(y) and not y[j].isdigit()):
				xc = order(x[i]) if i < len(x) else 0
				yc = order(y[j]) if j < len(y) else 0
				if xc != yc:
					return xc - yc
				i += 1
				j += 1
			while i < len(x) and x[i] == "0":
				i += 1
			while j < len(y) and y[j] == "0":
				j += 1
			while i < len(x) and x[i].isdigit() and j < len(y) and y[j].isdigit():
				first = first or (ord(x[i]) - ord(y[j]))
				i += 1
				j += 1
			if i < len(x) and x[i].isdigit():
				return 1
			if j < len(y) and y[j].isdigit():
				return -1
			if first:
				return first
		return 0

	def split(v):
		e, _, rest = v.partition(":") if ":" in v else ("0", "", v)
		u, _, r = rest.rpartition("-") if "-" in rest else (rest, "", "")
		return (int(e) if e.isdigit() else 0), u, r
	ea, ua, ra = split(a)
	eb, ub, rb = split(b)
	return (ea - eb or part(ua, ub) or part(ra, rb)) > 0


# --- fetching ---------------------------------------------------------------------------------------

class FetchError(Exception):
	pass


def _read_capped(response, deadline, cap=MAX_LIST):
	data = bytearray()
	while True:
		if time.monotonic() > deadline:
			raise FetchError("timeout")
		chunk = response.read(CHUNK)
		if not chunk:
			return bytes(data)
		data += chunk
		if len(data) > cap:
			raise FetchError("tooBig")


def _gunzip_capped(data, cap=MAX_LIST):
	d = zlib.decompressobj(16 + zlib.MAX_WBITS)
	try:
		out = d.decompress(data, cap + 1)
	except zlib.error:
		raise FetchError("broken")
	if len(out) > cap or d.unconsumed_tail:
		raise FetchError("tooBig")
	return out


def fetch(url, cafile="", deadline=None, opener=urllib.request.urlopen):
	"""The feed's Packages text (Packages.gz, else Packages). Raises FetchError(reason): unreachable,
	notFound, notTrusted, timeout, tooBig, broken."""
	deadline = deadline or (time.monotonic() + FEED_TIMEOUT)
	ctx = None
	if url.startswith("https://"):
		ctx = ssl.create_default_context(cafile=cafile or None)
	for name, packed in (("Packages.gz", True), ("Packages", False)):
		request = urllib.request.Request(url.rstrip("/") + "/" + name, headers={"User-Agent": AGENT})
		try:
			with opener(request, timeout=READ_TIMEOUT, context=ctx) as response:
				data = _read_capped(response, deadline)
		except urllib.error.HTTPError as e:
			if e.code == 404:
				continue
			raise FetchError("unreachable")
		except ssl.SSLError:
			raise FetchError("notTrusted")
		except urllib.error.URLError as e:
			raise FetchError("notTrusted" if isinstance(getattr(e, "reason", None), ssl.SSLError) else "unreachable")
		except (socket.timeout, TimeoutError):
			raise FetchError("timeout")
		except OSError:
			raise FetchError("unreachable")
		text = (_gunzip_capped(data) if packed else data).decode("utf-8", "replace")
		if "Package:" not in text:
			raise FetchError("broken")
		return text
	raise FetchError("notFound")


def list_path(lists, feed_id):
	return os.path.join(lists, "%s%d" % (LIST_PREFIX, feed_id))


def _write(path, text):
	os.makedirs(os.path.dirname(path), exist_ok=True)   # a fresh box has no plugins folder yet
	with open(path + ".new", "w", encoding="utf-8") as f:
		f.write(text)
	os.replace(path + ".new", path)


def _read(path, cap=MAX_LIST):
	try:
		with open(path, encoding="utf-8", errors="replace") as f:
			return f.read(cap)
	except OSError:
		return None


def run_fetch(job, fetcher=fetch):
	"""Each feed that is on, one after the other; lists of removed feeds are deleted. A feed that is off
	keeps its list (opkg reads only the feeds in its settings), so switching it on shows its plugins at
	once (security review, 8 Dec, finding B). -> {id: {"ok", "error", "count", "time"}}."""
	results = {}
	known = set(int(f["id"]) for f in job["feeds"])
	for feed in job["feeds"]:
		if not feed.get("on"):
			continue
		fid = int(feed["id"])
		try:
			text = fetcher(feed["url"], job.get("cafile", ""))
			_write(list_path(job["lists"], fid), text)
			results[fid] = {"ok": True, "error": "", "count": len(entries(text, user=True)), "time": int(time.time())}
		except FetchError as e:
			results[fid] = {"ok": False, "error": str(e), "count": 0, "time": int(time.time())}
	for name in os.listdir(job["lists"]):
		if name.startswith(LIST_PREFIX) and name[len(LIST_PREFIX):].isdigit() and int(name[len(LIST_PREFIX):]) not in known:
			os.remove(os.path.join(job["lists"], name))
	return results


def sources(lists, feed_ids):
	"""{id: [mtime, size]} of the lists the index is built from (to see when they changed)."""
	out = {}
	for fid in feed_ids:
		try:
			st = os.stat(list_path(lists, fid))
			out[str(fid)] = [int(st.st_mtime), st.st_size]
		except OSError:
			pass
	return out


def build_index(job):
	ids = [int(f["id"]) for f in job["feeds"] if f.get("on")]
	index = {"time": int(time.time()), "sources": sources(job["lists"], ids), "user": {}}
	for fid in ids:
		text = _read(list_path(job["lists"], fid))
		if text:
			index["user"][str(fid)] = entries(text, user=True)
	_write(job["index"], json.dumps(index, separators=(",", ":")))
	return index


def main(argv):
	if len(argv) != 3 or argv[1] not in ("fetch", "index"):
		sys.exit("usage: plugin_index.py fetch|index <job.json>")
	with open(argv[2], encoding="utf-8") as f:
		job = json.load(f)
	results = run_fetch(job) if argv[1] == "fetch" else {}
	build_index(job)
	_write(job["result"], json.dumps({str(k): v for k, v in results.items()}))


if __name__ == "__main__":
	main(sys.argv)
