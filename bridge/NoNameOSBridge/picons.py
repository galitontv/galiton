# NoNameOS bridge: the user's own channel logos (picons) for our logo tiles.
# Found the way Enigma2's own skins find them (same folders, same names), so whatever picons the
# user installed work. Only picons for channels in the box's bouquets are read: no other files.
# SECURITY-RELEVANT (audit F05, owner's OK 7 Dec): Enigma2's search runs on a copy of its folder list
# without the folders on network shares (localfs), so a dead share cannot freeze Enigma2's main loop here.
# Enigma2's own list is never changed. Logos kept only on a share are not shown in our UI.
import base64
import copy
import time

from . import api, localfs
from .iptv_play import safe_ref
from .log import get_logger

log = get_logger("picons")

MAX_REFS = 200
MAX_DATA_REFS = 50        # with the picture inside (PC tests), fewer per request
MAX_PICON_BYTES = 256 * 1024
KNOWN_TTL = 60            # seconds the list of bouquet channels is kept (a big box has thousands)

try:
	from Components.Renderer import Picon as _picon
except ImportError:
	_picon = None


def _locator(mounts_file="/proc/mounts"):
	"""Enigma2's picon finder with only the folders on the box's own storage, or None (no finder)."""
	original = getattr(_picon, "piconLocator", None)
	if original is None:
		return None
	table = localfs.mount_table(mounts_file)
	mine = copy.copy(original)
	mine.searchPaths = [p for p in list(getattr(original, "searchPaths", []))
		if isinstance(p, str) and localfs.local_real(p, table) is not None]
	# Enigma2 then only searches the folder where it found the last picon: kept only when it is one of ours
	active = getattr(original, "activePiconPath", None)
	mine.activePiconPath = active if active in mine.searchPaths else None
	return mine


_known = {"at": 0, "refs": {}}


def _bouquet_refs():
	"""{reference as the UI knows it (internet links hidden): real reference}"""
	if time.time() - _known["at"] > KNOWN_TTL:
		refs = {}
		for bouquet, _ in api._list(api.BOUQUETS_TV):
			refs.update((safe_ref(r), r) for r, _ in api._list(bouquet))
		_known.update(at=time.time(), refs=refs)
	return _known["refs"]


def picons(msg):
	refs = msg.get("refs")
	data = msg.get("data") is True
	if not isinstance(refs, list) or not refs or len(refs) > (MAX_DATA_REFS if data else MAX_REFS):
		return {"error": "refs missing or too many"}
	locator = _locator()
	if locator is None:
		return {"error": "picon lookup not available"}
	known = _bouquet_refs()
	found = {}
	for ref in refs:
		if not isinstance(ref, str) or ref not in known:
			continue
		path = locator.getPiconName(known[ref])
		if not path:
			continue
		if not data:
			found[ref] = path
			continue
		try:
			with open(path, "rb") as f:
				raw = f.read(MAX_PICON_BYTES + 1)
		except OSError:
			continue
		if len(raw) <= MAX_PICON_BYTES:
			found[ref] = "data:image/png;base64," + base64.b64encode(raw).decode("ascii")
	log.info("picons: %d asked, %d found", len(refs), len(found))
	return {"picons": found}


api.HANDLERS.update({"picons": picons})
