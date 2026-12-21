# NoNameOS bridge: the store's catalog (docs/DECISIONS.md "Store catalog for infobar styles, Part 2").
# SECURITY-CRITICAL (human review): downloads files as root and hands pictures to the UI.
# What the store shows before anything is installed: names, descriptions, author, size, a tile picture and a
# preview, from catalog.json next to our feed (<feed base>/store/), made and signed on the PC
# (build/tools/store_catalog.py). Installing still goes only through opkg and the signed feed (store.py).
# Rules:
# - The address is never a client's: the folder that holds our feed's folders (opkg's feed file), + "store/".
#   HTTPS only, the feed's own host, trusting only the certificate file opkg uses (updates.feed_ca), TLS 1.2+,
#   no redirects, time and size limits.
# - catalog.json must carry a good signature (catalog.json.sig) by a key opkg itself trusts: gpg checks it
#   with a copy of opkg's key store (/etc/opkg/gpg). Like opkg (gpg_trust_level TrustOnly), the key counts
#   when its owner trust there is full or ultimate (the image sets full for our pinned key): VALIDSIG whose
#   primary key is such a key, and no bad status line.
# - The catalog pins every picture's SHA-256 and size; a picture is used only if it matches, is a PNG (by its
#   first bytes) and within its size (read from the header). Nothing else is ever downloaded.
# - A catalog older than the saved one is refused (an old list cannot be replayed).
# - Each item may describe its banner in Apps > Infobars ("banner": layout, eight #RRGGBB colours, the "What it
#   shows" chips per language). Only data our own UI draws, never code: the layout must be a known name, every
#   colour exactly #RRGGBB, chips short plain text without control characters. A wrong layout or colour leaves
#   the whole banner out (the UI then uses the theme's colours); a wrong chip list leaves that language out.
# - "plugins": the Store's texts for OpenPLi's plugins built by us ({package: {title, text per language,
#   where}}): plain text only, checked like the rest (name, lengths, no control characters, where a known word);
#   a broken entry is left out. Shown only for our own sources (Galiton and OpenPLi plugins), never for a
#   user's feed.
# - The last good catalog and its pictures are saved in CACHE (root only, at most MAX_CACHE bytes) and shown
#   when the store cannot be reached; its signature is checked again when it is read.
import base64
import hashlib
import json
import os
import re
import shutil
import ssl
import struct
import subprocess
import tempfile
import urllib.error
import urllib.request
from urllib.parse import urlsplit

from . import updates
from .log import get_logger

log = get_logger("store")

CACHE = "/etc/enigma2/nonameos/store"
GPG = "/usr/bin/gpg"
GPG_HOME = "/etc/opkg/gpg"
FORMAT = 1
PREFIXES = {"infobar": "nonameos-infobar-"}   # the same as store.PREFIXES
ID_RE = re.compile(r"^[a-z0-9][a-z0-9-]{0,31}$")
FILE_RE = re.compile(r"^[a-z0-9-]{1,40}\.png$")
SHA_RE = re.compile(r"^[0-9a-f]{64}$")
LANGUAGES = ("en", "fr", "ar")
MAX_CATALOG = 256 * 1024
MAX_SIG = 4096
MAX_ITEMS = 100
MAX_TEXT = 300
LIMITS = {"tile": (200 * 1024, 480, 300), "preview": (1024 * 1024, 1280, 720)}   # bytes, width, height
BANNER_LAYOUTS = ("cards", "fade")
BANNER_COLOURS = ("background", "accent", "frame", "hotFrom", "hotTo", "cold", "soft", "mark")
COLOUR_RE = re.compile(r"^#[0-9a-fA-F]{6}$")
CONTROL_RE = re.compile(r"[\x00-\x1f\x7f-\x9f]")
MAX_CHIPS = 8
MAX_CHIP = 40
MAX_CACHE = 5 * 1024 * 1024
PLUGIN_RE = re.compile(r"^enigma2-plugin-[a-z0-9][a-z0-9.+-]{0,80}$")
PLUGIN_WHERE = ("menu", "other")
MAX_PLUGINS = 400
MAX_TITLE = 60
TIMEOUT = 15
GPG_TIMEOUT = 30
PNG = b"\x89PNG\r\n\x1a\n"


# --- pure checks (tested on the PC) -----------------------------------------------------------------

def base_url(feed_text):
	"""https://host[:port]/<folder>/ that holds every src line of our feed, or None (other hosts, HTTP...)."""
	urls = updates.feed_urls(feed_text or "")
	if not urls or updates.feed_endpoint(urls) is None:
		return None
	parents = set()
	for url in urls:
		u = urlsplit(url)
		if u.query or u.fragment:
			return None
		path = u.path.rstrip("/")
		parents.add("%s://%s%s/" % (u.scheme, u.netloc, path.rsplit("/", 1)[0]))
	return parents.pop() if len(parents) == 1 else None


def trusted_keys(ownertrust_text):
	"""Fingerprints with full (5) or ultimate (6) owner trust, from "gpg --export-ownertrust"."""
	keys = set()
	for line in ownertrust_text.splitlines():
		parts = line.strip().split(":")
		if len(parts) >= 2 and re.fullmatch(r"[0-9A-F]{40}", parts[0]) and parts[1] in ("5", "6"):
			keys.add(parts[0])
	return keys


def signature_ok(status_text, trusted):
	"""True when gpg's status lines show exactly one good signature whose primary key is in trusted, and nothing bad."""
	lines = [l.split() for l in status_text.splitlines() if l.startswith("[GNUPG:] ")]
	words = [l[1] for l in lines if len(l) > 1]
	if set(words) & {"BADSIG", "ERRSIG", "EXPSIG", "EXPKEYSIG", "REVKEYSIG", "NO_PUBKEY", "NODATA", "FAILURE"}:
		return False
	valid = [l for l in lines if len(l) > 2 and l[1] == "VALIDSIG"]
	if len(valid) != 1 or words.count("GOODSIG") != 1:
		return False
	return valid[0][-1] in trusted   # the last field is the primary key's fingerprint


def png_size(blob):
	if len(blob) < 24 or not blob.startswith(PNG) or blob[12:16] != b"IHDR":
		return None
	return struct.unpack(">II", blob[16:24])


def picture_ok(blob, entry, which):
	"""True when blob is the picture the catalog names: same SHA-256 and size, a PNG within its limits."""
	max_bytes, max_w, max_h = LIMITS[which]
	if not blob or len(blob) > max_bytes or len(blob) != entry["bytes"]:
		return False
	if hashlib.sha256(blob).hexdigest() != entry["sha256"]:
		return False
	size = png_size(blob)
	return size is not None and 0 < size[0] <= max_w and 0 < size[1] <= max_h


def _texts(value):
	value = value if isinstance(value, dict) else {}
	return {c: value[c][:MAX_TEXT] for c in LANGUAGES if isinstance(value.get(c), str) and value[c].strip()}


def _chips(value):
	"""A "What it shows" list: 1..MAX_CHIPS plain strings of 1..MAX_CHIP characters, or None."""
	if not isinstance(value, list) or not 0 < len(value) <= MAX_CHIPS:
		return None
	out = []
	for chip in value:
		if not isinstance(chip, str) or CONTROL_RE.search(chip):
			return None
		chip = chip.strip()
		if not 0 < len(chip) <= MAX_CHIP:
			return None
		out.append(chip)
	return out


def banner(value):
	"""The banner description ({layout, colours, shows}) when it keeps every rule, else None."""
	if not isinstance(value, dict) or value.get("layout") not in BANNER_LAYOUTS:
		return None
	colours = value.get("colours")
	if not isinstance(colours, dict):
		return None
	picked = {}
	for key in BANNER_COLOURS:
		colour = colours.get(key)
		if not isinstance(colour, str) or not COLOUR_RE.match(colour):
			return None
		picked[key] = colour.lower()
	shows = value.get("shows") if isinstance(value.get("shows"), dict) else {}
	chips = {c: _chips(shows.get(c)) for c in LANGUAGES}
	return {"layout": value["layout"], "colours": picked, "shows": {c: v for c, v in chips.items() if v}}


def plugin_texts(value):
	"""{package: {title, text, where}} from the catalog's "plugins"; entries that break a rule are left out."""
	out = {}
	if not isinstance(value, dict):
		return out
	for name, entry in list(value.items())[:MAX_PLUGINS]:
		if not isinstance(name, str) or not PLUGIN_RE.match(name) or not isinstance(entry, dict):
			continue
		title, where = entry.get("title"), entry.get("where", "")
		text = {c: t for c, t in _texts(entry.get("text")).items() if not CONTROL_RE.search(t)}
		if not isinstance(title, str) or not 0 < len(title.strip()) <= MAX_TITLE or CONTROL_RE.search(title):
			continue
		if "en" not in text or where not in PLUGIN_WHERE + ("",):
			continue
		out[name] = {"title": title.strip(), "text": text, "where": where}
	return out


def _picture_entry(value, which):
	if not isinstance(value, dict):
		return None
	name, sha, size = value.get("file"), value.get("sha256"), value.get("bytes")
	if not isinstance(name, str) or not FILE_RE.match(name) or not isinstance(sha, str) or not SHA_RE.match(sha):
		return None
	if not isinstance(size, int) or isinstance(size, bool) or not 0 < size <= LIMITS[which][0]:
		return None
	return {"file": name, "sha256": sha, "bytes": size}


def parse(blob):
	"""(catalog, "") from catalog.json's bytes, or (None, reason). Items that break a rule are left out."""
	if len(blob) > MAX_CATALOG:
		return None, "tooLarge"
	try:
		doc = json.loads(blob.decode("utf-8"))
	except (UnicodeDecodeError, ValueError):
		return None, "notJson"
	if not isinstance(doc, dict) or doc.get("format") != FORMAT:
		return None, "format"
	generated = doc.get("generated")
	items = doc.get("items")
	if not isinstance(generated, int) or isinstance(generated, bool) or generated <= 0 or not isinstance(items, list):
		return None, "format"
	out, seen, files = [], set(), set()
	for raw in items[:MAX_ITEMS]:
		if not isinstance(raw, dict):
			continue
		kind, style_id = raw.get("kind"), raw.get("id")
		if kind not in PREFIXES or not isinstance(style_id, str) or not ID_RE.match(style_id) or (kind, style_id) in seen:
			continue
		if raw.get("package") != PREFIXES[kind] + style_id:
			continue
		names = _texts(raw.get("name"))
		tile, preview = _picture_entry(raw.get("tile"), "tile"), _picture_entry(raw.get("preview"), "preview")
		if "en" not in names or tile is None or preview is None or tile["file"] in files or preview["file"] in files \
				or tile["file"] == preview["file"]:
			continue
		ints = [raw.get(k, 0) for k in ("minUi", "contract", "size")]
		if not all(isinstance(v, int) and not isinstance(v, bool) and 0 <= v < 2 ** 31 for v in ints):
			continue
		languages = raw.get("languages") if isinstance(raw.get("languages"), list) else []
		look = banner(raw.get("banner"))
		if look is None and "banner" in raw:
			log.warning("store item %s: banner breaks a rule, left out", style_id)
		seen.add((kind, style_id))
		files.update((tile["file"], preview["file"]))
		out.append({"kind": kind, "id": style_id, "package": raw["package"],
			"version": str(raw.get("version", ""))[:32], "minUi": ints[0], "contract": ints[1], "size": ints[2],
			"name": names, "description": _texts(raw.get("description")),
			"author": str(raw.get("author", ""))[:80], "licence": str(raw.get("licence", ""))[:80],
			"languages": [c for c in LANGUAGES if c in languages], "tile": tile, "preview": preview,
			"banner": look})
	return {"generated": generated, "items": out, "plugins": plugin_texts(doc.get("plugins"))}, ""


# --- network, gpg and files (worker thread only) ----------------------------------------------------

class _NoRedirect(urllib.request.HTTPRedirectHandler):
	def redirect_request(self, req, fp, code, msg, headers, newurl):
		return None   # a redirect is an error (urllib raises HTTPError)


def fetch(url, cafile, max_bytes, timeout=TIMEOUT):
	"""(bytes, "") or (None, reason): unreachable, clock, expired, notTrusted, server, tooLarge."""
	ctx = ssl.create_default_context(cafile=cafile)   # cafile given: no other CA is loaded
	ctx.minimum_version = ssl.TLSVersion.TLSv1_2
	if urlsplit(url).scheme != "https":   # only ever an address built from our HTTPS feed
		return None, "notTrusted"
	opener = urllib.request.build_opener(urllib.request.HTTPSHandler(context=ctx), _NoRedirect)
	try:
		with opener.open(urllib.request.Request(url, headers={"User-Agent": "nonameos-store"}), timeout=timeout) as resp:
			data = resp.read(max_bytes + 1)
	except urllib.error.HTTPError as e:
		return None, "server" if e.code != 404 else "missing"
	except urllib.error.URLError as e:
		reason = e.reason
		if isinstance(reason, ssl.SSLCertVerificationError):
			code = getattr(reason, "verify_code", 0)
			return None, "clock" if code == 9 else "expired" if code == 10 else "notTrusted"
		if isinstance(reason, ssl.SSLError):
			return None, "notTrusted"
		return None, "unreachable"
	except (OSError, ValueError):
		return None, "unreachable"
	if len(data) > max_bytes:
		return None, "tooLarge"
	return data, ""


def verify(blob, sig, gpg=GPG, home=GPG_HOME):
	"""True when sig is a good signature of blob by a key opkg trusts (gpg on a copy of opkg's key store)."""
	tmp = tempfile.mkdtemp(prefix="nonameos-catalog-")
	try:
		keys = os.path.join(tmp, "gpg")
		os.mkdir(keys, 0o700)
		for name in os.listdir(home):
			src = os.path.join(home, name)
			if name in ("pubring.kbx", "pubring.gpg", "trustdb.gpg") and os.path.isfile(src) and not os.path.islink(src):
				shutil.copyfile(src, os.path.join(keys, name))
		data, sigfile = os.path.join(tmp, "catalog.json"), os.path.join(tmp, "catalog.json.sig")
		with open(data, "wb") as f:
			f.write(blob)
		with open(sigfile, "wb") as f:
			f.write(sig)
		base = [gpg, "--homedir", keys, "--batch", "--no-tty", "--no-autostart"]
		trust = subprocess.run(base + ["--export-ownertrust"], stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=GPG_TIMEOUT)
		proc = subprocess.run(base + ["--status-fd", "1", "--verify", sigfile, data], stdout=subprocess.PIPE,
			stderr=subprocess.PIPE, timeout=GPG_TIMEOUT)
		ok = proc.returncode == 0 and signature_ok(proc.stdout.decode("utf-8", "replace"),
			trusted_keys(trust.stdout.decode("utf-8", "replace")))
		if not ok:
			log.warning("catalog signature refused (gpg exit %d)", proc.returncode)
		return ok
	except (OSError, subprocess.SubprocessError):
		log.exception("catalog signature check failed")
		return False
	finally:
		shutil.rmtree(tmp, ignore_errors=True)


def _read(path, max_bytes):
	try:
		if os.path.islink(path) or not os.path.isfile(path) or os.path.getsize(path) > max_bytes:
			return None
		with open(path, "rb") as f:
			return f.read()
	except OSError:
		return None


def _write(path, blob):
	"""Atomic write of a root-only file."""
	tmp = path + ".new"
	fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
	with os.fdopen(fd, "wb") as f:
		f.write(blob)
	os.replace(tmp, path)


def _cache_dir(cache=CACHE):
	os.makedirs(cache, 0o700, exist_ok=True)
	if os.path.islink(cache):
		raise OSError("store cache is a link")
	os.chmod(cache, 0o700)
	return cache


def load_saved(cache=CACHE, verifier=None):
	"""The saved catalog (signature checked again), or None."""
	blob, sig = _read(os.path.join(cache, "catalog.json"), MAX_CATALOG), _read(os.path.join(cache, "catalog.json.sig"), MAX_SIG)
	if not blob or not sig or not (verifier or verify)(blob, sig):
		return None
	catalog, _ = parse(blob)
	return catalog


def picture_path(catalog, style_id, which, cache=CACHE):
	"""The saved picture of a catalog item, if it is there and still matches, else ""."""
	for item in (catalog or {}).get("items", []):
		if item["id"] == style_id:
			path = os.path.join(cache, item[which]["file"])
			blob = _read(path, LIMITS[which][0])
			return path if blob and picture_ok(blob, item[which], which) else ""
	return ""


def _get_picture(base, cafile, item, which, cache, getter):
	"""Downloads one picture unless the saved one matches; "" or a reason."""
	entry = item[which]
	path = os.path.join(cache, entry["file"])
	blob = _read(path, LIMITS[which][0])
	if blob and picture_ok(blob, entry, which):
		return ""
	blob, reason = getter(base + "store/" + entry["file"], cafile, LIMITS[which][0])
	if reason:
		return reason
	if not picture_ok(blob, entry, which):
		log.warning("store picture %s does not match the catalog: not used", entry["file"])
		return "notGenuine"
	_write(path, blob)
	return ""


def _tidy(catalog, cache):
	"""Removes saved files the catalog does not name; previews go first when over MAX_CACHE."""
	keep = {"catalog.json", "catalog.json.sig"}
	for item in catalog["items"]:
		keep.update((item["tile"]["file"], item["preview"]["file"]))
	for name in os.listdir(cache):
		if name not in keep:
			os.remove(os.path.join(cache, name))
	sizes = {n: os.path.getsize(os.path.join(cache, n)) for n in os.listdir(cache)}
	total = sum(sizes.values())
	for item in catalog["items"]:
		if total <= MAX_CACHE:
			break
		name = item["preview"]["file"]
		if name in sizes:
			os.remove(os.path.join(cache, name))
			total -= sizes.pop(name)


def refresh(feed_text, cafile, cache=CACHE, verifier=None, getter=None):
	"""Downloads and checks the catalog and its tiles. -> (catalog or None, "live"|"saved"|"none", reason)."""
	verifier, getter = verifier or verify, getter or fetch
	saved = load_saved(cache, verifier)

	def fallback(reason):
		log.warning("store catalog not refreshed: %s%s", reason, " (showing the saved one)" if saved else "")
		return saved, ("saved" if saved else "none"), reason

	base = base_url(feed_text)
	if base is None or not cafile:
		return fallback("noFeed")
	blob, reason = getter(base + "store/catalog.json", cafile, MAX_CATALOG)
	if reason:
		return fallback(reason)
	sig, reason = getter(base + "store/catalog.json.sig", cafile, MAX_SIG)
	if reason:
		return fallback(reason)
	if not verifier(blob, sig):
		return fallback("notGenuine")
	catalog, reason = parse(blob)
	if catalog is None:
		return fallback("notGenuine")
	if saved and catalog["generated"] < saved["generated"]:
		return fallback("old")
	cache = _cache_dir(cache)
	_write(os.path.join(cache, "catalog.json"), blob)
	_write(os.path.join(cache, "catalog.json.sig"), sig)
	_tidy(catalog, cache)
	missing = [i["id"] for i in catalog["items"] if _get_picture(base, cafile, i, "tile", cache, getter)]
	if missing:
		log.warning("store tiles not available: %s", ", ".join(missing))
	log.info("store catalog: %d items (made %d)", len(catalog["items"]), catalog["generated"])
	return catalog, "live", ""


def get_preview(feed_text, cafile, catalog, style_id, cache=CACHE, getter=None):
	"""Downloads one item's preview (if not saved yet). -> "" or a reason."""
	item = next((i for i in (catalog or {}).get("items", []) if i["id"] == style_id), None)
	if item is None:
		return "notInCatalog"
	base = base_url(feed_text)
	if picture_path(catalog, style_id, "preview", cache):
		return ""
	if base is None or not cafile:
		return "noFeed"
	return _get_picture(base, cafile, item, "preview", _cache_dir(cache), getter or fetch)


def for_ui(catalog, cache=CACHE):
	"""The catalog as the UI shows it: display fields and the saved pictures' paths ("" when not saved)."""
	out = []
	for item in (catalog or {}).get("items", []):
		shown = {k: item[k] for k in ("kind", "id", "package", "version", "minUi", "contract", "size", "name",
			"description", "author", "licence", "languages", "banner")}
		shown["tile"] = picture_path(catalog, item["id"], "tile", cache)
		shown["preview"] = picture_path(catalog, item["id"], "preview", cache)
		out.append(shown)
	return out


def data_url(catalog, style_id, which, cache=CACHE):
	"""A saved picture as a data URL (the PC UI talking to a box), or ""."""
	path = picture_path(catalog, style_id, which, cache)
	blob = _read(path, LIMITS[which][0]) if path else None
	return "data:image/png;base64," + base64.b64encode(blob).decode("ascii") if blob else ""
