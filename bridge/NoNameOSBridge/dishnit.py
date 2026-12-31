# NoNameOS bridge: which satellite is it? Reads the network's own table (NIT, PID 0x10) from a borrowed tuner; every
# entry holds the satellite's position. Read-only: nothing is stored, Enigma2's lists are not touched.
# (docs/DECISIONS.md "Plan for our own dish, signal finder and scan screens")
import fcntl
import os
import struct

DMX_SET_BUFFER_SIZE = 0x6F2D
DMX_SET_FILTER = 0x403C6F2B
CHECK_CRC, START_NOW = 1, 4
NIT_PID, NIT_ACTUAL = 0x10, 0x40
SATELLITE = 0x43   # satellite_delivery_system_descriptor
SAME_MHZ = 4       # a transponder in the list and in the table may differ by a few MHz


def _bcd(data):
	"""b"\\x19\\x20" -> 1920; None when it is no such number."""
	text = bytes(data).hex()
	return int(text) if text.isdigit() else None


def parse(section):
	"""(section number, last number, [(MHz, polarisation 0-3, position as Enigma2 writes it, (tsid, onid))]) or None.
	West = 3600 - x."""
	if len(section) < 16 or section[0] != NIT_ACTUAL:
		return None
	end = min(len(section), 3 + ((section[1] & 15) << 8 | section[2])) - 4   # without the checksum
	at = 10 + ((section[8] & 15) << 8 | section[9]) + 2
	found = []
	while at + 6 <= end:
		names = section[at] << 8 | section[at + 1], section[at + 2] << 8 | section[at + 3]
		stop = at + 6 + ((section[at + 4] & 15) << 8 | section[at + 5])
		at += 6
		while at + 2 <= min(stop, end):
			body = section[at + 2:at + 2 + section[at + 1]]
			if section[at] == SATELLITE and len(body) >= 7:
				frequency, position = _bcd(body[0:4]), _bcd(body[4:6])
				if frequency and position is not None and position <= 1800:
					east = body[6] & 0x80
					found.append((frequency // 100, body[6] >> 5 & 3, position if east or not position else 3600 - position, names))
			at += 2 + section[at + 1]
		at = stop
	return section[6], section[7], found


def _named(entries, names):
	return [e for e in entries if e[3] == names] if names else []


def _own_lines(entries, mhz, pol, names):
	"""The lines about the transponder we are on: by the two numbers it sends itself, else by its frequency."""
	return _named(entries, names) or [e for e in entries if abs(e[0] - mhz) <= SAME_MHZ and e[1] == pol]


def position_of(entries, mhz, pol, names=None):
	"""The satellite of the transponder we are on, from its own line; else the one all lines agree on; else None.
	Some networks list the transponders of several satellites in one table."""
	places = {e[2] for e in _own_lines(entries, mhz, pol, names) or entries}
	return places.pop() if len(places) == 1 else None


class Reader:
	"""Asked again and again (poll) without ever waiting; close() is safe at any time."""

	def __init__(self, demux, mhz, pol):
		self.mhz, self.pol = mhz, pol
		self.parts, self.entries, self.last = set(), [], None
		self.fd = os.open("/dev/dvb/adapter0/demux%d" % demux, os.O_RDWR | os.O_NONBLOCK)
		try:
			fcntl.ioctl(self.fd, DMX_SET_BUFFER_SIZE, 65536)
			match = struct.pack("H16s16s16sII", NIT_PID, bytes([NIT_ACTUAL]) + bytes(15), b"\xff" + bytes(15), bytes(16), 0,
				CHECK_CRC | START_NOW)
			fcntl.ioctl(self.fd, DMX_SET_FILTER, match.ljust(60, b"\0"))
		except OSError:
			self.close()
			raise

	def poll(self, names=None):
		"""A position, None (not yet), or False: the whole table has been read and names no single satellite. The answer
		may change when names come later."""
		while self.fd is not None:
			# A frequency alone may stand there for two satellites: it counts only once the whole table has been read
			if self.last is not None and (self.lists(names) or len(self.parts) > self.last):
				position = position_of(self.entries, self.mhz, self.pol, names)
				return False if position is None else position
			try:
				section = os.read(self.fd, 4096)
			except OSError:   # nothing there yet, or an overflow: the next one is whole again
				return None
			part = parse(section) if section else None
			if part is None:
				return None
			if part[0] not in self.parts:
				self.parts.add(part[0])
				self.entries += part[2]
				self.last = part[1]
		return False

	def lists(self, names):
		"""Is the transponder with these two numbers in the table?"""
		return bool(_named(self.entries, names))

	def close(self):
		fd, self.fd = self.fd, None
		if fd is not None:
			os.close(fd)
