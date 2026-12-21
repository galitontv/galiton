# NoNameOS bridge, IPTV app: reads an M3U playlist the user brings (link or USB file).
# Plain Python, no Enigma2 imports, so it runs and is tested on the PC.
# Tolerant: broken lines are skipped and counted, never fatal. Never logs stream links (they often
# contain the user's login).
import re

MAX_CHANNELS = 100000  # stop there and report "truncated" (protects flash and memory)
MAX_NAME = 200  # characters kept for a name or group
MAX_ATTR = 1000  # characters kept for tvg-id / tvg-logo
MAX_URL = 2048
STREAM_SCHEMES = ("http://", "https://", "rtmp://", "rtmps://", "rtsp://")
LOGO_SCHEMES = ("http://", "https://")

# (?<!...): start only at the beginning of a word. Without it a long run of letters is tried again from
# every letter: 46 s for 64 KB on a PC, with Enigma2 frozen meanwhile.
_ATTR = re.compile(r'(?<![A-Za-z0-9_-])([A-Za-z0-9_-]+)\s*=\s*"([^"]*)"')


class Result(object):
	def __init__(self):
		self.channels = []  # dicts: name, tvgId, tvgName, logo, group, url
		self.broken = 0  # lines or entries skipped
		self.truncated = False
		self.epgUrl = ""  # x-tvg-url / url-tvg from the #EXTM3U header (user's own EPG link)


def _clean(text, limit):
	# One line, no control characters, trimmed and cut at a safe length.
	text = "".join(ch if ch >= " " else " " for ch in text).strip()
	return " ".join(text.split())[:limit]


def _split_extinf(body):
	"""'-1 tvg-id="a" group-title="x, y",Name' -> (attribute text, name).
	The name starts after the first comma outside quotes (group titles may contain commas)."""
	quoted = False
	for i, ch in enumerate(body):
		if ch == '"':
			quoted = not quoted
		elif ch == "," and not quoted:
			return body[:i], body[i + 1:]
	cut = body.rfind(",")  # unbalanced quotes: fall back to the last comma
	return (body[:cut], body[cut + 1:]) if cut >= 0 else (body, "")


def parse_extinf(line):
	"""Returns the channel fields of one #EXTINF line (without url), or None when it is unusable."""
	body = line[len("#EXTINF:"):]
	attrs_text, name = _split_extinf(body)
	attrs = {}
	for key, value in _ATTR.findall(attrs_text):
		attrs[key.lower()] = value
	logo = _clean(attrs.get("tvg-logo", ""), MAX_ATTR)
	if logo and not logo.lower().startswith(LOGO_SCHEMES):
		logo = ""  # never a local path or a script link from someone else's list
	return {
		"name": _clean(name, MAX_NAME) or _clean(attrs.get("tvg-name", ""), MAX_NAME),
		"tvgId": _clean(attrs.get("tvg-id", ""), MAX_ATTR),
		"tvgName": _clean(attrs.get("tvg-name", ""), MAX_NAME),
		"logo": logo,
		"group": _clean(attrs.get("group-title", ""), MAX_NAME),
	}


def _text(line):
	if isinstance(line, bytes):
		line = line.decode("utf-8", "replace")
	return line.strip("\r\n").strip()


def parse(lines, max_channels=MAX_CHANNELS):
	"""lines: any iterable of str or bytes lines (open file, download in pieces, list in tests)."""
	result = Result()
	pending = None  # channel waiting for its link
	group_line = ""  # #EXTGRP applies to the next entry only
	first = True
	for raw in lines:
		line = _text(raw)
		if first:
			line = line.lstrip("﻿")
			first = False
		if not line:
			continue
		if line.startswith("#EXTM3U"):
			attrs = dict((k.lower(), v) for k, v in _ATTR.findall(line))
			url = attrs.get("x-tvg-url") or attrs.get("url-tvg") or ""
			result.epgUrl = url.strip()[:MAX_URL] if url.strip().lower().startswith(LOGO_SCHEMES) else ""
			continue
		if line.startswith("#EXTINF:"):
			if pending is not None:
				result.broken += 1  # previous entry had no link
			pending = parse_extinf(line)
			continue
		if line.startswith("#EXTGRP:"):
			group_line = _clean(line[len("#EXTGRP:"):], MAX_NAME)
			continue
		if line.startswith("#"):
			continue  # #EXTVLCOPT, #KODIPROP and comments: not needed for live TV
		# a link line
		if pending is None:
			result.broken += 1  # link without #EXTINF
			continue
		if len(line) > MAX_URL or not line.lower().startswith(STREAM_SCHEMES) or any(c.isspace() for c in line):
			result.broken += 1
			pending, group_line = None, ""
			continue
		if not pending["group"] and group_line:
			pending["group"] = group_line
		pending["url"] = line
		if len(result.channels) >= max_channels:
			result.truncated = True
			break
		result.channels.append(pending)
		pending, group_line = None, ""
	if pending is not None:
		result.broken += 1
	return result
