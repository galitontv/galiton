#!/usr/bin/env python3
# The plugin tile pack may hold nothing but these files (docs/DECISIONS.md "Plugin tile pictures: one pack"):
#   full/<plugin folder>.jpg   the finished tile, 640 x 360
#   logo/<plugin folder>.png   the logo alone, see-through, 640 x 360 (optional; only next to a full tile)
#   glow.json                  {"<plugin folder>": "#rrggbb"}, the glow colour (only for a full tile)
# <plugin folder>: the plugin's folder name on the box in small letters.
# SECURITY-CRITICAL (human review): the recipe runs this before and after it copies the files, and stops the
# build when it finds anything else: another name or folder, a link, a file that is not the picture its name
# says, a wrong or too big picture, a colour that is not a colour, or a softcam / illegal IPTV plugin.
# Usage: python3 check-tiles.py <folder>   (exit 1 and one line per problem)
import json
import os
import re
import struct
import sys

SIZE = (640, 360)
MAX_FULL = 100 * 1024
MAX_LOGO = 60 * 1024
MAX_GLOW = 64 * 1024
NAME = re.compile(r"^[a-z0-9][a-z0-9_-]{0,59}$")
COLOUR = re.compile(r"^#[0-9a-f]{6}$")
# The softcam names of build/tools/softcam_policy.py (that folder is not in the public source; a test keeps
# both lists the same)
SOFTCAM_PREFIXES = ("softcam", "oscam", "ncam", "cccam", "mgcamd", "gbox", "evocamd", "newcs", "rqcamd",
	"wicardd", "cardserver")
SOFTCAM_PARTS = ("icam", "camd", "sbox")
# Plugins that bring streams without rights, and the adult one (build/plugin-feed-exclude.txt, legal rule)
NO_TILE = ("e2iplayer", "iptvplayer", "vavoo", "porncenter")


def refused_name(name):
	return name.startswith(NO_TILE) or any(
		part in SOFTCAM_PARTS or part.startswith(SOFTCAM_PREFIXES) for part in re.split(r"[-_]", name))


def jpeg_size(raw):
	"""(width, height) from the picture's own header, or None when it is not a JPEG."""
	if not raw.startswith(b"\xff\xd8\xff"):
		return None
	at = 2
	while at + 9 < len(raw) and raw[at] == 0xFF:
		marker = raw[at + 1]
		if marker in (0xC0, 0xC1, 0xC2):
			height, width = struct.unpack(">HH", raw[at + 5:at + 9])
			return width, height
		length = struct.unpack(">H", raw[at + 2:at + 4])[0]
		if length < 2:
			return None
		at += 2 + length
	return None


def png_size(raw):
	if not raw.startswith(b"\x89PNG\r\n\x1a\n") or raw[12:16] != b"IHDR" or len(raw) < 24:
		return None
	return struct.unpack(">II", raw[16:24])


def check(folder):
	"""[problem] for the pack in this folder; empty when it is fine."""
	bad = []
	names = {"full": set(), "logo": set()}
	rules = {"full": (".jpg", MAX_FULL, jpeg_size), "logo": (".png", MAX_LOGO, png_size)}
	if not os.path.isdir(folder):
		return ["no folder " + folder]
	for entry in sorted(os.listdir(folder)):
		path = os.path.join(folder, entry)
		if os.path.islink(path) or not (entry == "glow.json" and os.path.isfile(path)
				or entry in rules and os.path.isdir(path)):
			bad.append(entry + ": not allowed here")
	for kind, (ending, limit, size_of) in rules.items():
		sub = os.path.join(folder, kind)
		if os.path.islink(sub) or not os.path.isdir(sub):
			continue
		for entry in sorted(os.listdir(sub)):
			path, label = os.path.join(sub, entry), kind + "/" + entry
			name, ext = os.path.splitext(entry)
			if os.path.islink(path) or not os.path.isfile(path) or ext != ending or not NAME.match(name):
				bad.append(label + ": not allowed here")
				continue
			if refused_name(name):
				bad.append(label + ": no tile for this plugin (legal rule)")
			if os.path.getsize(path) > limit:
				bad.append("%s: more than %d KB" % (label, limit // 1024))
				continue
			with open(path, "rb") as f:
				size = size_of(f.read())
			if size != SIZE:
				bad.append("%s: not a %d x %d %s picture" % ((label,) + SIZE + (ending[1:],)))
			names[kind].add(name)
	if not names["full"]:
		bad.append("no full tiles")
	for name in sorted(names["logo"] - names["full"]):
		bad.append("logo/%s.png: no full tile for it" % name)
	glow = os.path.join(folder, "glow.json")
	if not os.path.isfile(glow) or os.path.islink(glow) or os.path.getsize(glow) > MAX_GLOW:
		return bad + ["glow.json: missing or too big"]
	try:
		with open(glow, encoding="utf-8") as f:
			colours = json.load(f)
	except ValueError:
		return bad + ["glow.json: cannot be read"]
	if not isinstance(colours, dict):
		return bad + ["glow.json: not a list of colours"]
	for name, colour in colours.items():
		if name not in names["full"]:
			bad.append("glow.json: %s has no full tile" % name)
		if not isinstance(colour, str) or not COLOUR.match(colour):
			bad.append("glow.json: %s: not a colour" % name)
	return bad


if __name__ == "__main__":
	if len(sys.argv) != 2:
		sys.exit("Usage: check-tiles.py <folder>")
	problems = check(sys.argv[1])
	for line in problems:
		print("Plugin tile pack: " + line)
	sys.exit(1 if problems else 0)
