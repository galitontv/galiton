# NoNameOS bridge, IPTV app: the user's own picons (channel logos) for IPTV channels.
# Found the way Enigma2's skins find picons (Components/Renderer/Picon.py): the same folders (a
# "picon" folder in /usr/share/enigma2/, in / and on each USB stick or HDD, used when it holds .png
# files; Enigma2's own list is added when the bridge runs inside Enigma2) and the same names. A channel
# is looked up by its tvg-id first (an Enigma2 service reference gives the reference's file name,
# anything else the id itself), then by its name with Enigma2's channel-name rule. The UI falls back to
# the provider's logo, then to a tile with the name.
# Read-only and narrow: only .png files lying directly in a picon folder (also through a linked
# folder), names made only of letters, digits, '.', '_' and '-', a size cap. We ship no picons and offer
# no picon download (DECISIONS "IPTV module", legal rule). Plain Python, no Enigma2 imports at load.
# SECURITY-RELEVANT (audit F05, owner's OK 7 Dec): only folders and files on the box's own storage
# (localfs.local_real). A network share that stops answering froze Enigma2's main loop here; logos kept
# only on a share are not shown.
import base64
import os
import re
import time
import unicodedata

from . import localfs
from .log import get_logger

log = get_logger("iptv")

MAX_PICON_BYTES = 256 * 1024
FOLDERS_TTL = 60  # seconds the folder list and their file names are kept (a USB stick may come later)
ROOTS = ("/usr/share/enigma2", "/")
MEDIA_ROOT = "/media"
_SAFE = re.compile(r"^[A-Za-z0-9_][A-Za-z0-9._-]{0,199}$")
_REF = re.compile(r"^[0-9A-Fa-f]{1,8}(?::[0-9A-Fa-f]{1,8}){9}")
_SERIES = re.compile(r"s[0-9]*e[0-9]*$")


def enigma2_name(name):
	"""Enigma2's picon name for a channel name: 'Télé 5 HD' -> 'tele5hd' (Picon.getPiconName)."""
	text = unicodedata.normalize("NFKD", name or "").encode("ascii", "ignore").decode("ascii")
	return re.sub("[^a-z0-9]", "", text.replace("&", "and").replace("+", "plus").replace("*", "star").lower())


def candidates(tvg_id, name, tvg_name):
	"""File names (without .png) to try, best first."""
	found = []

	def add(text):
		if text and _SAFE.match(text) and text not in found:
			found.append(text)
	tvg_id = (tvg_id or "").strip()
	if _REF.match(tvg_id):
		fields = tvg_id.split(":")[:10]
		add("_".join(fields))
		add("_".join(fields).upper())
		if fields[2] != "1":
			fields[2] = "1"  # Enigma2's fallback for non-standard service types
			add("_".join(fields).upper())
	elif tvg_id:
		add(tvg_id)
		add(tvg_id.lower())
	for text in (name, tvg_name):
		snp = enigma2_name(text)
		add(snp)
		if len(snp) > 2 and snp.endswith("hd"):
			add(snp[:-2])
		if len(snp) > 6:
			add(_SERIES.sub("", snp))
	return found


def _mount_points(mounts_file="/proc/mounts"):
	try:
		with open(mounts_file) as handle:
			lines = handle.read().splitlines()
	except OSError:
		return []
	return [f[1].replace("\\040", " ") for f in (line.split() for line in lines)
		if len(f) > 1 and f[1].startswith(MEDIA_ROOT + "/")]


def _enigma2_folders():
	"""Enigma2's own picon folders (Picon.piconLocator.searchPaths; older Enigma2: Picon.searchPaths)."""
	try:
		from Components.Renderer import Picon
		locator = getattr(Picon, "piconLocator", None)
		paths = getattr(locator, "searchPaths", None) or getattr(Picon, "searchPaths", [])
		return [p for p in paths if isinstance(p, str)]
	except Exception:  # not inside Enigma2 (tests, PC tools)
		return []


class Finder(object):
	"""Looks up picons; folder contents are read once a minute, not per channel."""

	def __init__(self, folders=None, roots=ROOTS, mounts_file="/proc/mounts", resolve=None):
		self.fixed = folders  # tests: these folders instead of Enigma2's
		self.roots, self.mounts_file = roots, mounts_file
		# path -> real path, or None when it is not on the box's own storage. Tests with temp folders: realpath.
		self.resolve = resolve
		self._real = os.path.realpath
		self._at, self._folders = 0, []
		self._skipped = set()

	def _resolver(self):
		if self.resolve is not None:
			return self.resolve
		if self.fixed is not None:
			return os.path.realpath
		table = localfs.mount_table(self.mounts_file)
		return lambda path: localfs.local_real(path, table)

	def folders(self):
		"""[(folder real path, set of .png names)] in Enigma2's order."""
		if time.time() - self._at < FOLDERS_TTL:
			return self._folders
		if self.fixed is not None:
			paths = list(self.fixed)
		else:
			# Enigma2's list first, then the usual places (as before, in case Enigma2's list misses one)
			paths = _enigma2_folders() + [os.path.join(r, "picon") for r in
				list(self.roots) + _mount_points(self.mounts_file)]
		self._real = real_of = self._resolver()
		result, seen, skipped = [], set(), set()
		for path in paths:
			try:
				real = real_of(path)
				if real is None:
					skipped.add(path)
					continue
				if real in seen or not os.path.isdir(real):
					continue
				names = set(n for n in os.listdir(real) if n.endswith(".png"))
			except OSError:
				continue
			if names:
				seen.add(real)
				result.append((real, names))
		if skipped - self._skipped:
			log.info("picons: %d folder(s) missing or not on the box's own storage (network share): left out", len(skipped))
		self._skipped = skipped
		self._at, self._folders = time.time(), result
		return result

	def find(self, tvg_id, name, tvg_name=""):
		"""Path of the user's picon for this channel, or None."""
		folders = self.folders()
		for candidate in candidates(tvg_id, name, tvg_name):
			file_name = candidate + ".png"
			for real, names in folders:
				if file_name not in names:
					continue
				path = os.path.join(real, file_name)
				try:
					target = self._real(path)
					# a .png that links outside the picon folder (or to a share) is not used (picon packs
					# often link to their own sub-folder, which is fine)
					if target is None or not target.startswith(os.path.join(real, "")) or not target.endswith(".png") \
							or not os.path.isfile(target):
						continue
					if os.path.getsize(target) > MAX_PICON_BYTES:
						continue
				except OSError:
					continue
				return target
		return None


def data_uri(path):
	"""The picture itself (PC tests: the UI is not on the box). None when it cannot be read or is too big."""
	try:
		with open(path, "rb") as handle:
			raw = handle.read(MAX_PICON_BYTES + 1)
	except OSError:
		return None
	if len(raw) > MAX_PICON_BYTES or not raw.startswith(b"\x89PNG"):
		return None
	return "data:image/png;base64," + base64.b64encode(raw).decode("ascii")
