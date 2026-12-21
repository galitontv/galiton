# HUMAN REVIEW (graphics): safety net for interface sharpness WQHD on the Trio (DECISIONS 9 Dec).
# Our UI may make the shared screen layer (/dev/fb0) bigger than 1920x1080 (2560x1440, or taller sizes such
# as 1920x1620 and 2560x2160: five sharpness choices, owner 10 Dec); Enigma2 draws for 1920x1080 and is
# garbled on a bigger layer. When our UI lets go of the remote (stop, crash, start-up timeout) the layer
# goes back to 1920x1080 and is cleared (our UI's last picture would show as stripes). A layer of
# 1920x1080 or smaller (every box without the sharper sizes, the Zero 4K) is never touched.
import os
import struct

try:
	import fcntl   # Linux only: the box has it, the PC tests put a fake in its place
except ImportError:
	fcntl = None

from .log import get_logger

log = get_logger("screenlayer")
FBIOGET_VSCREENINFO = 0x4600
FBIOPUT_VSCREENINFO = 0x4601
FBIOGET_FSCREENINFO = 0x4602
FBIOPAN_DISPLAY = 0x4606
VAR_SIZE = 160   # struct fb_var_screeninfo
FIX_SIZE = 80    # struct fb_fix_screeninfo (32-bit ARM)
# id[16], smem_start, smem_len (20), type, type_aux, visual, xpanstep, ypanstep, ywrapstep, 2 bytes padding
SMEM_LEN_AT = 20
LINE_LENGTH_AT = 44
CHUNK = 256 * 1024


def back_to_full_hd(path="/dev/fb0"):
	"""1920x1080 (two pictures) and cleared when the layer is wider than 1920 or taller than 1080.
	Returns True if changed."""
	if fcntl is None:
		return False
	try:
		fd = os.open(path, os.O_RDWR)
	except OSError:
		return False
	try:
		var = bytearray(fcntl.ioctl(fd, FBIOGET_VSCREENINFO, bytes(VAR_SIZE)))
		width, height = struct.unpack_from("2I", var, 0)
		if width <= 1920 and height <= 1080:
			return False
		struct.pack_into("6I", var, 0, 1920, 1080, 1920, 2160, 0, 0)
		fcntl.ioctl(fd, FBIOPUT_VSCREENINFO, bytes(var))
		fix = fcntl.ioctl(fd, FBIOGET_FSCREENINFO, bytes(FIX_SIZE))
		smem_len = struct.unpack_from("I", fix, SMEM_LEN_AT)[0]
		line = struct.unpack_from("I", fix, LINE_LENGTH_AT)[0]
		size = line * 2160 if 0 < line * 2160 <= smem_len else smem_len
		zeros = bytes(CHUNK)
		done = 0
		while done < size:
			n = min(CHUNK, size - done)
			os.pwrite(fd, zeros[:n], done)
			done += n
		var = bytearray(fcntl.ioctl(fd, FBIOGET_VSCREENINFO, bytes(VAR_SIZE)))
		struct.pack_into("2I", var, 16, 0, 0)   # xoffset, yoffset: show the first picture
		fcntl.ioctl(fd, FBIOPAN_DISPLAY, bytes(var))
		log.info("screen layer was %dx%d: back to 1920x1080 for Enigma2", width, height)
		return True
	except Exception:
		log.exception("could not put the screen layer back to 1920x1080")
		return False
	finally:
		os.close(fd)
