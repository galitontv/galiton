#!/usr/bin/env python3
# SECURITY-CRITICAL (human review): changes GigaBlue's closed screen driver (hi_fb.ko) of the UHD Trio 4K.
# DECISIONS "Interface sharpness WQHD on the Trio" (owner, 9 Dec): the one exception to "no driver work".
# Same place and method as OE-Alliance/OpenATV (hisi-hifb-wqhd.bbclass, "hifb_set_par adjacent width/height
# limit"), other numbers: the driver's size check "movw r3,#1080 ; cmp r2,#1920" becomes
# "movw r3,#2160 ; cmp r2,#2560", so the screen layer may be up to 2560 wide and 2160 high (OpenATV: 2560x1440).
# Interface sharpness choices (owner, 10 Dec): 1920x1620, 1920x1920, 2560x1440 and 2560x2160, all with two
# pictures in the driver's own 48 MB. Nothing else changes (4 bytes). Applied only when those exact 8 bytes
# are found exactly once; otherwise the file is left untouched and the exit code is 3 (Full HD only).
# Checked on driver bundle 20250507: found once at 0x14c18. "movw r3,#2160" = 70 38 00 e3, the same bytes as
# the 4K copy tested on the Trio (10 Dec); "cmp r2,#2560" = OpenATV's.
# Usage: hifb-wqhd.py <path to hi_fb.ko>    exit 0 = patched, 3 = not patched (file unchanged)
import sys

OLD = bytes.fromhex("383400e31e0d52e3")   # movw r3,#1080 ; cmp r2,#1920
NEW = bytes.fromhex("703800e30a0c52e3")   # movw r3,#2160 ; cmp r2,#2560


def main(path):
	with open(path, "rb") as f:
		data = f.read()
	found = data.count(OLD)
	if found != 1:
		print("hi_fb.ko screen size patch NOT applied: expected bytes found %d times (need exactly 1)" % found)
		return 3
	at = data.find(OLD)
	with open(path, "wb") as f:
		f.write(data[:at] + NEW + data[at + len(OLD):])
	print("hi_fb.ko screen size patch (2560x2160) applied at 0x%x" % at)
	return 0


if __name__ == "__main__":
	if len(sys.argv) != 2:
		sys.exit("usage: hifb-wqhd.py <hi_fb.ko>")
	sys.exit(main(sys.argv[1]))
