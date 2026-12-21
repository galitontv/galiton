# NoNameOS bridge, IPTV app: the provider's guide (XMLTV) for IPTV channels, from the user's own link
# or USB file, or the Xtream provider's xmltv.php. Never written to Enigma2's epg.dat.
# Streaming read (big files never sit in memory), .gz detected by its first bytes, a cap on the
# unpacked size (stops gzip bombs), files declaring XML entities refused (stops entity tricks).
# Matching: tvg-id (any case), then the display name against the channel's name or tvg-name.
# Plain Python, no Enigma2 imports.
import calendar
import gzip
import io
import re
import zlib
import xml.etree.ElementTree as ET

from .iptv_m3u import MAX_NAME, _clean

MAX_UNPACKED = 300 * 1024 * 1024
MAX_DESC = 1000
HEAD_LIMIT = 64 * 1024  # the <tv> element must start within this, after any <?xml?> / <!DOCTYPE>
MAX_NAMES = 50000  # guide channel names kept for matching by hand
NO_STOP_S = 4 * 3600  # a programme without stop time ends at the next one, or after this
_TIME = re.compile(r"^(\d{12}|\d{14})\s*(?:([+-])(\d{2}):?(\d{2}))?\s*$")


class EpgError(Exception):
	"""Message is safe to show and log."""


class _Guard(io.RawIOBase):
	"""Unpacked guide bytes: size cap, and no entity declarations before <tv>."""

	def __init__(self, src, max_unpacked):
		io.RawIOBase.__init__(self)
		self.src, self.max, self.total = src, max_unpacked, 0
		self.head, self.head_done = b"", False

	def readable(self):
		return True

	def readinto(self, buf):
		try:
			data = self.src.read(len(buf))
		except (OSError, EOFError, zlib.error):
			raise EpgError("guide file is broken")
		self.total += len(data)
		if self.total > self.max:
			raise EpgError("guide too large")
		if not self.head_done:
			self.head += data
			if b"<!ENTITY" in self.head:
				raise EpgError("guide file refused (it declares XML entities)")
			if b"<tv" in self.head:
				self.head_done, self.head = True, b""
			elif len(self.head) > HEAD_LIMIT or (not data and self.head):
				raise EpgError("not an XMLTV guide")
		buf[:len(data)] = data
		return len(data)


def open_guide(raw, max_unpacked=MAX_UNPACKED):
	"""raw: a buffered binary stream with peek (iptv_fetch.open_stream). Unpacks .gz on the fly."""
	src = gzip.GzipFile(fileobj=raw, mode="rb") if raw.peek(2)[:2] == b"\x1f\x8b" else raw
	return io.BufferedReader(_Guard(src, max_unpacked), 64 * 1024)


def parse_time(text):
	"""'20261123120000 +0100' -> UTC seconds. No offset counts as UTC. None when unusable."""
	m = _TIME.match(text or "")
	if not m:
		return None
	digits, sign, oh, om = m.groups()
	y, mo, d, h, mi = int(digits[0:4]), int(digits[4:6]), int(digits[6:8]), int(digits[8:10]), int(digits[10:12])
	s = int(digits[12:14]) if len(digits) == 14 else 0
	if not (1970 <= y <= 2100 and 1 <= mo <= 12 and 1 <= d <= 31 and h < 24 and mi < 60 and s < 61):
		return None
	t = calendar.timegm((y, mo, d, h, mi, s, 0, 0, 0))
	if sign:
		oh, om = int(oh), int(om)
		if oh > 14 or om > 59:
			return None
		offset = oh * 3600 + om * 60
		t = t - offset if sign == "+" else t + offset
	return t


def _norm(name):
	return "".join(ch for ch in (name or "").casefold() if ch.isalnum())


class Matcher(object):
	"""Guide channel -> our channel keys. channels: (key, tvg_id, name, tvg_name) of one account.
	manual: {channel key: guide id} matched by hand on the IPTV app page; such a channel takes its
	guide only from that guide channel (never also from an automatic match)."""

	def __init__(self, channels, manual=None):
		self.by_id, self.by_name = {}, {}
		manual = manual or {}
		self.manual = {}
		for key, gid in manual.items():
			self.manual.setdefault(gid.casefold(), []).append(key)
		for key, tvg_id, name, tvg_name in channels:
			if key in manual:
				continue
			if tvg_id:
				self.by_id.setdefault(tvg_id.casefold(), []).append(key)
			for text in set([_norm(name), _norm(tvg_name)]):
				if text:
					self.by_name.setdefault(text, []).append(key)

	def resolve(self, guide_id, names):
		return self._automatic(guide_id, names) + self.manual.get((guide_id or "").casefold(), [])

	def _automatic(self, guide_id, names):
		keys = self.by_id.get((guide_id or "").casefold())
		if keys:
			return list(keys)
		for name in list(names) + [guide_id]:
			keys = self.by_name.get(_norm(name))
			if keys:
				return list(keys)
		return []


def _first_text(elem, tag, limit):
	child = elem.find(tag)
	return _clean(child.text or "", limit) if child is not None else ""


def read_guide(stream, matcher, now, days, stats, names=None):
	"""Yields (channel key, start, stop, title, description) inside now .. now + days.
	stats (a dict) gets: matched (our channels with programmes), unknown (guide channels not in the
	list), bad (unusable programmes). names (a dict, optional) gets {guide id: display name} of every
	guide channel, for matching by hand. Raises EpgError for a broken file."""
	ids, unknown, matched = {}, set(), set()
	stats.update(matched=0, unknown=0, bad=0, programmes=0)
	end = now + days * 86400
	root = None
	try:
		for event, elem in ET.iterparse(stream, events=("start", "end")):
			if root is None:
				root = elem
				if elem.tag != "tv":
					raise EpgError("not an XMLTV guide")
				continue
			if event != "end":
				continue
			if elem.tag == "channel":
				gid = elem.get("id") or ""
				shown = [d.text or "" for d in elem.findall("display-name")]
				ids[gid] = matcher.resolve(gid, shown)
				if names is not None and gid and len(names) < MAX_NAMES:
					names.setdefault(gid, _clean(shown[0] if shown else gid, MAX_NAME))
				root.clear()
			elif elem.tag == "programme":
				gid = elem.get("channel") or ""
				keys = ids.get(gid)
				if keys is None:
					keys = ids[gid] = matcher.resolve(gid, [])
					if names is not None and gid and len(names) < MAX_NAMES:
						names.setdefault(gid, _clean(gid, MAX_NAME))
				if not keys:
					unknown.add(gid)
				else:
					start, stop = parse_time(elem.get("start")), parse_time(elem.get("stop"))
					title = _first_text(elem, "title", MAX_NAME)
					if start is None or not title or (elem.get("stop") and (stop is None or stop <= start)):
						stats["bad"] += 1
					else:
						stop = stop or start + NO_STOP_S
						if stop > now and start < end:
							desc = _first_text(elem, "desc", MAX_DESC)
							for key in keys:
								matched.add(key)
								stats["programmes"] += 1
								yield key, start, stop, title, desc
				root.clear()
	except ET.ParseError:
		raise EpgError("guide file is broken")
	finally:
		stats["matched"], stats["unknown"] = len(matched), len(unknown)
