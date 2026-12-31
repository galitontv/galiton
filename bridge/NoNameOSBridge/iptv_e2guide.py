# NoNameOS bridge, IPTV app: Enigma2's own guide (filled by EPG Import or by the satellite) for IPTV
# channels that the provider's guide and the user's own link leave empty (DECISIONS "IPTV channels use
# Enigma2's own guide").
# Matching, first hit wins: a match by hand (iptv_store), a tvg-id that is an Enigma2 service code, a
# tvg-id in EPG Import's channel list (ids like "DasErste.de" paired with service codes), then the name
# when exactly one Enigma2 channel fits (satellite names from lamedb, EPG Import ids without their country
# ending), and last the names in the box's own channel lists (bridge 0.70: EPG Import ids can be codes like
# "FRBB4900002D4", and only the list says it is "NatureTime France"), or written behind a channel in the
# user's own EPG Import channel files (<!-- NatureTime France -->), so no channel list is needed for it.
# Two candidates or more: no match, never a wrong guide.
# EPG Import keeps its channel list only in memory (it deletes the downloaded file), so the bridge copies
# the pairs (ids and service codes, nothing else) into a small file on flash when it sees them.
# Read-only: nothing is written to Enigma2's guide, epg.dat, bouquets or EPG Import's settings; no download
# of our own. Plain Python; Enigma2 is only imported inside enigma2_lookup().
import glob
import hashlib
import html
import json
import os
import re
import sys
import time
import unicodedata
import xml.etree.ElementTree as ET

from .iptv_m3u import MAX_NAME, _clean
from .log import get_logger

log = get_logger("iptv")

PREFIX = "enigma2:"  # guide ids of Enigma2's guide channels in "Match guide" (provider ids never use it)
PAIRS_FILE = "epgimport-pairs.json"
EPGIMPORT_DIR = "/etc/epgimport"
EPGCONFIG_MODULE = "Plugins.Extensions.EPGImport.EPGConfig"
BOUQUET_FILES = "/etc/enigma2/userbouquet.*.tv"
LAMEDB_FILES = ("/etc/enigma2/lamedb5", "/etc/enigma2/lamedb")
MAX_FILE = 20 * 1024 * 1024  # lamedb, a channels.xml or our pairs file
MAX_PAIRS = 100000
MAX_REFS = 5  # service codes kept per EPG Import id (an id often lists the SD and HD channel)
MAX_SERVICES = 50000
MAX_DESC = 1000
HEAD_LIMIT = 64 * 1024
TV_TYPES = (1, 17, 22, 25, 31, 32)  # TV service types (SD, MPEG-2 HD, H.264 SD/HD, HEVC...)
_REF = re.compile(r"^\s*([0-9A-Fa-f]{1,8})((?::[0-9A-Fa-f]{1,8}){9})")
_COUNTRY = re.compile(r"\.[a-z]{2,3}$")
_NAMED = re.compile(r"""<channel\s[^<>]*>([^<>]*)</channel>[ \t]*<!--([^\r\n]*?)-->""")
_LOOSE = ("uhd", "fhd", "hd", "4k")


# --- service codes and names -------------------------------------------------------------------------

def clean_ref(text):
	"""An Enigma2 service code -> the plain DVB code the guide is kept under ("1:0:19:283D:3FB:1:C00000:0:0:0"),
	or None. Anything after the 10th field (a stream link, a name) is dropped, so no login ever stays in it.
	Enigma2 keeps a channel's guide under its service id, transport stream id and network id."""
	m = _REF.match(text or "") if isinstance(text, str) else None
	if not m:
		return None
	fields = [int(f, 16) for f in (m.group(1) + m.group(2)).split(":")]
	stype, sid, tsid, onid, ns = fields[2], fields[3], fields[4], fields[5], fields[6]
	if not (sid or tsid or onid):
		return None
	return "1:0:%X:%X:%X:%X:%X:0:0:0" % (stype or 1, sid, tsid, onid, ns)


def guide_key(ref):
	"""(sid, tsid, onid): what Enigma2's guide is keyed by, so two codes of the same channel count as one."""
	f = ref.split(":")
	return int(f[3], 16), int(f[4], 16), int(f[5], 16)


def name_key(text):
	"""'Télé 5 HD' -> 'tele5hd'; Arabic letters are kept, accents and vowel marks dropped."""
	text = unicodedata.normalize("NFKD", text or "").casefold().replace("&", "and").replace("+", "plus")
	return "".join(ch for ch in text if ch.isalnum() and unicodedata.category(ch) != "Mn")


def loose_key(key):
	"""'bbconehd' -> 'bbcone' (an HD/UHD/4K ending dropped), else the key itself."""
	for end in _LOOSE:
		if key.endswith(end) and len(key) > len(end) + 1:
			return key[:-len(end)]
	return key


def id_name(guide_id):
	"""EPG Import id -> the name it stands for: 'DasErste.de' -> 'daserste'."""
	return name_key(_COUNTRY.sub("", (guide_id or "").strip().lower()))


# --- EPG Import's channel list -----------------------------------------------------------------------

def _add_pair(pairs, gid, ref):
	gid = (gid or "").strip().lower()[:200]
	ref = clean_ref(ref)
	if not gid or not ref or (gid not in pairs and len(pairs) >= MAX_PAIRS):
		return
	refs = pairs.setdefault(gid, [])
	if ref not in refs and len(refs) < MAX_REFS:
		refs.append(ref)


def live_pairs(modules=None):
	"""EPG Import's channel list from its memory ({id: [codes]}), {} when it has none (Enigma2 restarted
	since its last run, or EPG Import is not installed). Defensive: another plugin's data, read only."""
	mod = (modules if modules is not None else sys.modules).get(EPGCONFIG_MODULE)
	cache = getattr(mod, "channelCache", None)
	pairs = {}
	if not isinstance(cache, dict):
		return pairs
	for _ in range(2):  # EPG Import may be filling it in its own thread right now: try again once
		try:
			pairs = {}
			for channel in list(cache.values()):
				items = getattr(channel, "items", None)
				if isinstance(items, dict):
					for gid, refs in list(items.items()):
						for ref in (list(refs) if isinstance(refs, (list, tuple, set)) else [refs])[:MAX_REFS]:
							_add_pair(pairs, gid if isinstance(gid, str) else "", ref if isinstance(ref, str) else "")
			return pairs
		except RuntimeError:  # "dictionary changed size during iteration"
			continue
		except Exception:
			log.warning("EPG Import's channel list could not be read")
			return {}
	return {}


def _safe_xml(path):
	"""A local XML file opened for reading, or None (too big, missing, or declaring entities)."""
	try:
		if os.path.getsize(path) > MAX_FILE:
			return None
		handle = open(path, "rb")
	except OSError:
		return None
	head = handle.read(HEAD_LIMIT)
	if b"<!ENTITY" in head:
		handle.close()
		return None
	handle.seek(0)
	return handle


def file_pairs(folder=EPGIMPORT_DIR):
	"""The user's own channel files in /etc/epgimport (*.channels.xml, e.g. custom.channels.xml)."""
	pairs = {}
	try:
		names = sorted(n for n in os.listdir(folder) if n.endswith(".channels.xml"))
	except OSError:
		return pairs
	for name in names:
		handle = _safe_xml(os.path.join(folder, name))
		if handle is None:
			continue
		try:
			for _, elem in ET.iterparse(handle, events=("end",)):
				if elem.tag == "channel":
					_add_pair(pairs, elem.get("id"), elem.text or "")
					elem.clear()
		except ET.ParseError:
			log.warning("EPG Import channel file %s is broken", name)
		finally:
			handle.close()
	return pairs


class PairsCopy(object):
	"""Our copy of EPG Import's pairs on flash, kept up to date from its memory (main loop only)."""

	def __init__(self, folder, modules=None, channel_dir=EPGIMPORT_DIR):
		self.path = os.path.join(folder, PAIRS_FILE)
		self.modules, self.channel_dir = modules, channel_dir
		self._digest = None

	def capture(self):
		"""Copies EPG Import's pairs when it has them and they changed. -> True when the copy was written."""
		live = live_pairs(self.modules)
		if not live:
			return False
		text = json.dumps(live, sort_keys=True, separators=(",", ":"))
		digest = hashlib.sha1(text.encode("utf-8")).hexdigest()
		if self._digest is None:
			self._digest = self._saved_digest()
		if digest == self._digest:
			return False
		tmp = self.path + ".new"
		try:
			fd = os.open(tmp, os.O_CREAT | os.O_WRONLY | os.O_TRUNC, 0o600)
			with os.fdopen(fd, "w") as handle:
				handle.write(text)
			os.replace(tmp, self.path)
		except OSError as err:
			log.warning("EPG Import pairs not saved: %s", err.__class__.__name__)
			return False
		self._digest = digest
		log.info("EPG Import channel list copied: %d ids", len(live))
		return True

	def _saved_digest(self):
		try:
			with open(self.path, "rb") as handle:
				return hashlib.sha1(handle.read(MAX_FILE)).hexdigest()
		except OSError:
			return ""

	def saved(self):
		"""{id: [codes]} from our copy, checked again entry by entry (the file could have been edited)."""
		pairs = {}
		try:
			if os.path.getsize(self.path) > MAX_FILE:
				return pairs
			with open(self.path, encoding="utf-8") as handle:
				data = json.load(handle)
		except (OSError, ValueError):
			return pairs
		if isinstance(data, dict):
			for gid, refs in data.items():
				for ref in (refs if isinstance(refs, list) else [])[:MAX_REFS]:
					_add_pair(pairs, gid if isinstance(gid, str) else "", ref if isinstance(ref, str) else "")
		return pairs

	def pairs(self):
		"""Everything known now: our copy (fresh from EPG Import's memory first), plus the user's own files."""
		self.capture()
		pairs = self.saved() or live_pairs(self.modules)
		for gid, refs in file_pairs(self.channel_dir).items():
			for ref in refs:
				_add_pair(pairs, gid, ref)
		return pairs


def last_import():
	"""EPG Import's own record of its last finished import ("29.11.2026 - 04:55:49, 31782": when, and how
	many programmes it loaded), or "" (not installed, or never ran). Read only."""
	try:
		from Components.config import config
		value = str(config.plugins.extra_epgimport.last_import.value)
	except Exception:
		return ""
	return "" if value in ("", "0", "none") else value[:100]


def import_time(record):
	"""When that import finished (its record holds the box's local time), or 0."""
	try:
		return time.mktime(time.strptime(record.split(",")[0].strip(), "%d.%m.%Y - %H:%M:%S"))
	except (ValueError, OverflowError):
		return 0


def loaded_nothing(record):
	"""True when that record says the import loaded no programme (a failed download, for example)."""
	return re.search(r",\s*0+\s*$", record) is not None


# --- satellite channels (lamedb) ---------------------------------------------------------------------

def _service_ref(fields):
	"""lamedb 'sid:ns:tsid:onid:type:number' fields (hex, the type in decimal) -> (code, is TV) or None."""
	try:
		sid, ns, tsid, onid = (int(f, 16) for f in fields[:4])
		stype = int(fields[4])
	except (ValueError, IndexError):
		return None
	return clean_ref("1:0:%X:%X:%X:%X:%X:0:0:0" % (stype, sid, tsid, onid, ns)), stype in TV_TYPES


def read_lamedb(paths=LAMEDB_FILES):
	"""[(code, name)] of the box's TV channels (lamedb version 4 or 5), at most MAX_SERVICES."""
	found, seen = [], set()

	def add(fields, name):
		got = _service_ref(fields)
		name = _clean(name or "", MAX_NAME)
		if got and got[0] and got[1] and name and got[0] not in seen and len(found) < MAX_SERVICES:
			seen.add(got[0])
			found.append((got[0], name))
	for path in paths:
		try:
			if os.path.getsize(path) > MAX_FILE:
				continue
			with open(path, encoding="utf-8", errors="replace") as handle:
				lines = handle.read().splitlines()
		except OSError:
			continue
		if lines and "/5/" in lines[0]:
			for line in lines:
				if line.startswith("s:"):
					head, _, rest = line[2:].partition(",")
					name = rest[1:rest.find('"', 1)] if rest.startswith('"') else ""
					add(head.split(":"), name)
		else:
			try:
				i = lines.index("services") + 1
			except ValueError:
				continue
			while i + 1 < len(lines) and lines[i] != "end":
				add(lines[i].split(":"), lines[i + 1])
				i += 3
	return found


def read_bouquets(pairs, pattern=BOUQUET_FILES):
	"""[(code, name)] of the channels in the box's TV lists that EPG Import fills (pairs), at most MAX_SERVICES.
	Only the name and the plain code are kept: the stream link in the line (it can hold a login) is dropped."""
	filled = set(guide_key(code) for codes in pairs.values() for code in codes)
	found, seen = [], set()
	for path in sorted(glob.glob(pattern)) if filled else []:
		try:
			if os.path.getsize(path) > MAX_FILE:
				continue
			with open(path, encoding="utf-8", errors="replace") as handle:
				lines = handle.read().splitlines()
		except OSError:
			continue
		for i, line in enumerate(lines):
			if not line.startswith("#SERVICE"):
				continue
			text = line[8:].lstrip(": ")
			code = clean_ref(text)
			if not code or code in seen or guide_key(code) not in filled:
				continue
			after = lines[i + 1] if i + 1 < len(lines) else ""
			fields = text.split(":", 11)
			name = after[12:].lstrip(": ") if after.startswith("#DESCRIPTION") else fields[11] if len(fields) > 11 else ""
			name = _clean(name, MAX_NAME)
			if name and "://" not in name and len(found) < MAX_SERVICES:
				seen.add(code)
				found.append((code, name))
	return found


def read_file_names(pairs, folder=EPGIMPORT_DIR):
	"""[(code, name)] from the user's own channel files: the name written behind a channel that EPG Import fills
	(<channel id="...">code</channel> <!-- BBC Earth -->). A comment on its own line is a heading, not a name."""
	filled = set(guide_key(code) for codes in pairs.values() for code in codes)
	found, seen = [], set()
	for path in sorted(glob.glob(os.path.join(folder, "*.channels.xml"))) if filled else []:
		handle = _safe_xml(path)
		if handle is None:
			continue
		with handle:
			text = handle.read(MAX_FILE).decode("utf-8", "replace")
		for m in _NAMED.finditer(text):
			code, name = clean_ref(m.group(1)), _clean(html.unescape(m.group(2)), MAX_NAME)
			if (code and name and "://" not in name and code not in seen and guide_key(code) in filled
					and len(found) < MAX_SERVICES):
				seen.add(code)
				found.append((code, name))
	return found


def read_listed(pairs, pattern=BOUQUET_FILES, folder=EPGIMPORT_DIR):
	"""The names Enigma2's tuner list does not know: from the box's channel lists first, then the channel files."""
	found = read_bouquets(pairs, pattern)
	seen = set(guide_key(code) for code, _ in found)
	return found + [(code, name) for code, name in read_file_names(pairs, folder) if guide_key(code) not in seen]


# --- matching ----------------------------------------------------------------------------------------

class Matcher(object):
	"""One IPTV channel -> Enigma2 guide codes. pairs: {EPG Import id: [codes]}; services: [(code, name)];
	listed: the same from the box's channel lists and channel files, asked only when nothing else has the name."""

	def __init__(self, pairs, services, listed=()):
		self.listed = Matcher({}, listed) if listed else None
		self.pairs = pairs
		self.exact, self.loose = {}, {}
		for code, name in services:
			self._index(name_key(name), [code], name)
		for gid, codes in pairs.items():
			self._index(id_name(gid), codes, gid)

	def _index(self, key, codes, label):
		"""Each name -> its candidates [(guide keys, codes, label)]; entries sharing a guide key are the same
		channel (an id listing the SD and the HD code, the satellite list and EPG Import's) and become one."""
		if not key or not codes:
			return
		for index, k in ((self.exact, key), (self.loose, loose_key(key))):
			keys, merged, first = set(guide_key(c) for c in codes), list(codes), label
			rest = []
			for cand in index.get(k, []):
				if cand[0] & keys:
					keys |= cand[0]
					merged = cand[1] + [c for c in merged if c not in cand[1]]
					first = cand[2]
				else:
					rest.append(cand)
			index[k] = rest + [(keys, merged[:MAX_REFS], first)]

	def match(self, tvg_id, name, tvg_name):
		"""-> (codes, how, label) or None. how: "tvg-id", "epgimport" or "name"."""
		tvg_id = (tvg_id or "").strip()
		ref = clean_ref(tvg_id)
		if ref:
			return [ref], "tvg-id", tvg_id
		codes = self.pairs.get(tvg_id.lower()) if tvg_id else None
		if codes:
			return list(codes), "epgimport", tvg_id
		for text in (name, tvg_name):
			key = name_key(text)
			if not key:
				continue
			for index, k in ((self.exact, key), (self.loose, loose_key(key))):
				found = index.get(k)
				if found:
					if len(found) == 1:  # exactly one Enigma2 channel fits
						return list(found[0][1]), "name", found[0][2]
					return None  # two or more: no match rather than a wrong guide
		return self.listed.match("", name, tvg_name) if self.listed else None


def guide_entries(pairs, services):
	"""The Enigma2 guide channels "Match guide" offers: {guide id: (name, [codes])}, sorted out by the store."""
	entries = {}
	for code, name in services:
		entries[PREFIX + code] = (name, [code])
	for gid, codes in pairs.items():
		if len(entries) >= MAX_PAIRS:
			break
		entries.setdefault(PREFIX + gid, (gid, list(codes)))
	return entries


# --- reading Enigma2's guide (main loop) -------------------------------------------------------------

def enigma2_lookup(ref, start, minutes):
	"""Enigma2's guide: the programme on at start and the following ones within minutes.
	-> [(begin, duration, title, short description, extended description)]"""
	from enigma import eEPGCache
	rows = eEPGCache.getInstance().lookupEvent(["BDTSE", (ref, 0, int(start), int(minutes))]) or []
	return [r for r in rows if isinstance(r, tuple) and len(r) == 5]


class Guide(object):
	"""Programmes from Enigma2's guide in the store's format ({start, stop, title, desc})."""

	def __init__(self, lookup=None):
		self.lookup = lookup or enigma2_lookup
		self._warned = False

	def programmes(self, codes, start, end, limit):
		minutes = max(1, (int(end) - int(start) + 59) // 60)
		for code in codes[:MAX_REFS]:
			try:
				rows = self.lookup(code, start, minutes)
			except Exception:
				if not self._warned:
					self._warned = True
					log.warning("Enigma2's guide could not be read")
				return []
			found = []
			for row in rows:
				begin, duration, title, short, extended = row
				if not isinstance(begin, int) or not isinstance(duration, int) or duration <= 0:
					continue
				title = _clean(title if isinstance(title, str) else "", MAX_NAME)
				stop = begin + duration
				if not title or stop <= start or begin >= end:
					continue
				desc = extended if isinstance(extended, str) and extended.strip() else short
				found.append({"start": begin, "stop": stop, "title": title,
					"desc": _clean(desc if isinstance(desc, str) else "", MAX_DESC)})
			if found:
				found.sort(key=lambda p: p["start"])
				return found[:limit]
		return []
