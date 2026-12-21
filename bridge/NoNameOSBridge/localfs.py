# NoNameOS bridge: is a path on the box's own storage (its memory, a USB stick, a hard disk, a card)?
# A network share (NAS, PC) that stops answering makes every look at it wait, maybe for minutes, and the
# bridge runs in Enigma2's main loop: the whole box would freeze (Codex audit F05, reproduced on the Trio
# 7 Dec). So the channel logo searches only use folders that local_real() accepts.
# local_real() never touches a share: each step of the path is checked against the mount table (read from
# /proc/mounts, which the kernel answers itself) BEFORE it is looked at, and links are followed one by one.
# Plain Python, no Enigma2 imports, so it is tested on the PC.
import os
import posixpath
import stat

# Kinds of storage that are in the box itself even though their source is not a /dev/ device
LOCAL_TYPES = ("rootfs", "tmpfs", "ramfs", "ubifs", "jffs2", "squashfs", "overlay", "devtmpfs")
MAX_LINKS = 40


def _unescape(text):
	# /proc/mounts writes a space as \040, a tab as \011, a new line as \012 and a backslash as \134
	return text.replace("\\040", " ").replace("\\011", "\t").replace("\\012", "\n").replace("\\134", "\\")


def mount_table(mounts_file="/proc/mounts"):
	"""{mount point: True when it is the box's own storage}, or None when the table cannot be read (then
	nothing counts as local). Local: a /dev/ device (USB sticks with NTFS too: fuseblk on /dev/sdX) or one of
	LOCAL_TYPES. Not local: nfs, cifs, autofs, sshfs, other fuse mounts, anything unknown. The last mount on
	a point is the one in use."""
	try:
		with open(mounts_file) as handle:
			lines = handle.read().splitlines()
	except OSError:
		return None
	table = {}
	for line in lines:
		fields = line.split()
		if len(fields) < 3:
			continue
		table[_unescape(fields[1])] = fields[0].startswith("/dev/") or fields[2] in LOCAL_TYPES
	return table


def on_local(path, table):
	"""True when the mount holding this (absolute, already resolved) path is local. Only the table is read."""
	if not table:
		return False
	best = None
	for point in table:
		if path == point or path.startswith(point.rstrip("/") + "/"):
			if best is None or len(point) > len(best):
				best = point
	return best is not None and table[best]


def local_real(path, table, lstat=os.lstat, readlink=os.readlink):
	"""The real path when every step of the way (links included) is on the box's own storage, else None:
	a share, a missing step, too many links, no mount table. A step on a share is never looked at."""
	if table is None or not isinstance(path, str) or not path.startswith("/"):
		return None
	parts = [p for p in path.split("/") if p]
	done = "/"
	links = 0
	while parts:
		name = parts.pop(0)
		if name == ".":
			continue
		if name == "..":
			done = posixpath.dirname(done) or "/"
			continue
		step = posixpath.join(done, name)
		if not on_local(step, table):
			return None
		try:
			if not stat.S_ISLNK(lstat(step).st_mode):
				done = step
				continue
			links += 1
			if links > MAX_LINKS:
				return None
			target = readlink(step)
		except (OSError, ValueError):
			return None
		if target.startswith("/"):
			done = "/"
		parts = [p for p in target.split("/") if p] + parts
	return done
