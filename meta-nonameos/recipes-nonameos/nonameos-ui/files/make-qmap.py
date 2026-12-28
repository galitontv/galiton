#!/usr/bin/env python3
# Writes the Qt key tables (.qmap) for box remotes: Linux remote codes -> Qt keys
# (docs/DECISIONS.md "More box models"). The UI's BoxRemote reads them; Qt's evdev keyboard reads
# the same format (software start). Qt's own built-in table has no KEY_OK, so OK never arrived
# without this.
#   remote.qmap    the shared table below: standard Linux key codes, for every box (unknown boxes too)
#   <brand>.qmap   the shared table with one brand's quirks from remote/<brand>.keys
# Usage: make-qmap.py <output folder> [remote/<brand>.keys ...]
#
# Brand file: one change per line, "<Linux key> <Qt key>" (replaces or adds) or "<Linux key> none"
# (drops it); "#" starts a comment. Names as in the tables below, or numbers.
import os
import struct
import sys

# Linux codes (linux/input-event-codes.h)
LINUX = {
    "KEY_ENTER": 28, "KEY_UP": 103, "KEY_PAGEUP": 104, "KEY_LEFT": 105, "KEY_RIGHT": 106,
    "KEY_DOWN": 108, "KEY_PAGEDOWN": 109, "KEY_MUTE": 113, "KEY_VOLUMEDOWN": 114, "KEY_VOLUMEUP": 115,
    "KEY_POWER": 116, "KEY_STOP": 128, "KEY_HELP": 138, "KEY_MENU": 139, "KEY_BACK": 158,
    "KEY_PLAYPAUSE": 164, "KEY_RECORD": 167, "KEY_REWIND": 168, "KEY_EXIT": 174, "KEY_PLAY": 207,
    "KEY_FASTFORWARD": 208, "KEY_OK": 352, "KEY_INFO": 358, "KEY_EPG": 365, "KEY_PVR": 366,
    "KEY_SUBTITLE": 370, "KEY_TV": 377, "KEY_RADIO": 385, "KEY_TEXT": 388, "KEY_AUDIO": 392,
    "KEY_VIDEO": 393, "KEY_RED": 398, "KEY_GREEN": 399, "KEY_YELLOW": 400, "KEY_BLUE": 401,
    "KEY_CHANNELUP": 402, "KEY_CHANNELDOWN": 403, "KEY_HOME": 102, "KEY_PAUSE": 119,
    "KEY_FILE": 144, "KEY_ARCHIVE": 361, "KEY_PROGRAM": 362, "KEY_LIST": 395, "KEY_NEXT": 407,
    "KEY_PREVIOUS": 412, "KEY_SCREEN": 375, "KEY_BOOKMARKS": 156, "KEY_F1": 59, "KEY_F2": 60,
}
LINUX.update({"KEY_%d" % (i + 1): 2 + i for i in range(9)})
LINUX["KEY_0"] = 11

# Qt keys (qnamespace.h)
QT = {
    "Key_Up": 0x01000013, "Key_Down": 0x01000015, "Key_Left": 0x01000012, "Key_Right": 0x01000014,
    "Key_Select": 0x01010000, "Key_Return": 0x01000004, "Key_Exit": 0x0102000a, "Key_Back": 0x01000061,
    "Key_Menu": 0x01000055, "Key_Guide": 0x0100011a, "Key_Info": 0x0100011b,
    "Key_Red": 0x01000114, "Key_Green": 0x01000115, "Key_Yellow": 0x01000116, "Key_Blue": 0x01000117,
    "Key_ChannelUp": 0x01000118, "Key_ChannelDown": 0x01000119, "Key_VolumeUp": 0x01000072,
    "Key_VolumeDown": 0x01000070, "Key_VolumeMute": 0x01000071, "Key_PowerOff": 0x010000b7,
    "Key_T": 0x54, "Key_Help": 0x01000058, "Key_AudioCycleTrack": 0x01000106, "Key_Subtitle": 0x01000105,
    "Key_MediaPlay": 0x01000080, "Key_MediaTogglePlayPause": 0x01000086, "Key_MediaStop": 0x01000081,
    "Key_MediaRecord": 0x01000084, "Key_AudioRewind": 0x010000c5, "Key_AudioForward": 0x01000102,
    "Key_Video": 0x010000f3, "Key_MediaPause": 0x01000085, "Key_HomePage": 0x01000090,
}
QT.update({"Key_%d" % i: 0x30 + i for i in range(10)})

# The shared table: (Linux key, Qt key, text). Its order is the file order.
SHARED = [
    ("KEY_UP", "Key_Up", ""),
    ("KEY_DOWN", "Key_Down", ""),
    ("KEY_LEFT", "Key_Left", ""),
    ("KEY_RIGHT", "Key_Right", ""),
    ("KEY_OK", "Key_Select", ""),
    ("KEY_ENTER", "Key_Return", ""),
    ("KEY_EXIT", "Key_Exit", ""),
    ("KEY_BACK", "Key_Back", ""),
    ("KEY_MENU", "Key_Menu", ""),
    ("KEY_INFO", "Key_Info", ""),        # Vu+ quirk: remote/vuplus.keys
    ("KEY_EPG", "Key_Guide", ""),
    ("KEY_RED", "Key_Red", ""),
    ("KEY_GREEN", "Key_Green", ""),
    ("KEY_YELLOW", "Key_Yellow", ""),
    ("KEY_BLUE", "Key_Blue", ""),
    ("KEY_CHANNELUP", "Key_ChannelUp", ""),
    ("KEY_CHANNELDOWN", "Key_ChannelDown", ""),
    ("KEY_PAGEUP", "Key_ChannelUp", ""),     # some remotes send these for P+ / P-
    ("KEY_PAGEDOWN", "Key_ChannelDown", ""),
    ("KEY_VOLUMEUP", "Key_VolumeUp", ""),
    ("KEY_VOLUMEDOWN", "Key_VolumeDown", ""),
    ("KEY_MUTE", "Key_VolumeMute", ""),
    ("KEY_POWER", "Key_PowerOff", ""),
    ("KEY_TEXT", "Key_T", ""),           # Qt has no teletext key; T is "text" on the PC too
    # Found on the Solo2's remote with bridge/tools/remote_keys.py; no UI action yet.
    # TV (377) and Radio (385) are left out: Qt has no keys for them.
    ("KEY_HELP", "Key_Help", ""),
    ("KEY_AUDIO", "Key_AudioCycleTrack", ""),
    ("KEY_SUBTITLE", "Key_Subtitle", ""),
    ("KEY_PLAY", "Key_MediaPlay", ""),
    ("KEY_PLAYPAUSE", "Key_MediaTogglePlayPause", ""),   # the remote's Pause button
    ("KEY_PAUSE", "Key_MediaPause", ""),
    ("KEY_STOP", "Key_MediaStop", ""),
    ("KEY_RECORD", "Key_MediaRecord", ""),
    ("KEY_REWIND", "Key_AudioRewind", ""),
    ("KEY_FASTFORWARD", "Key_AudioForward", ""),
    ("KEY_VIDEO", "Key_Video", ""),      # the Recording list button
] + [("KEY_%d" % (i + 1), "Key_%d" % (i + 1), str(i + 1)) for i in range(9)] + [("KEY_0", "Key_0", "0")]


def code_of(name, table, what):
	if name in table:
		return table[name]
	try:
		return int(name, 0)
	except ValueError:
		sys.exit("make-qmap: unknown %s '%s'" % (what, name))


def table_for(changes):
	"""changes: [(linux name, qt name or 'none')] -> [(code, qt, text)], shared order kept."""
	rows = [(LINUX[l], QT[q], t) for l, q, t in SHARED]
	for linux, qt in changes:
		code = code_of(linux, LINUX, "Linux key")
		rows = [r for r in rows if r[0] != code] if qt == "none" else (
			[(code, code_of(qt, QT, "Qt key"), r[2]) if r[0] == code else r for r in rows]
			if any(r[0] == code for r in rows) else rows + [(code, code_of(qt, QT, "Qt key"), "")])
	return rows


def read_brand(path):
	changes = []
	with open(path, encoding="utf-8") as f:
		for n, line in enumerate(f, 1):
			words = line.split("#", 1)[0].split()
			if not words:
				continue
			if len(words) != 2:
				sys.exit("make-qmap: %s line %d: expected '<Linux key> <Qt key>'" % (path, n))
			changes.append((words[0], words[1]))
	return changes


def write(path, rows):
	MAGIC = 0x514D4150  # "QMAP"
	out = struct.pack(">IIII", MAGIC, 1, len(rows), 0)
	for code, qt, text in rows:
		# keycode, unicode (0xffff = no text), Qt key, modifiers, flags, special
		out += struct.pack(">HHIBBH", code, ord(text) if text else 0xFFFF, qt, 0, 0, 0)
	with open(path, "wb") as f:
		f.write(out)


def main(argv):
	if not argv:
		sys.exit("Usage: make-qmap.py <output folder> [remote/<brand>.keys ...]")
	folder = argv[0]
	write(os.path.join(folder, "remote.qmap"), table_for([]))
	for brand_file in argv[1:]:
		brand = os.path.splitext(os.path.basename(brand_file))[0]
		write(os.path.join(folder, brand + ".qmap"), table_for(read_brand(brand_file)))


if __name__ == "__main__":
	main(sys.argv[1:])
