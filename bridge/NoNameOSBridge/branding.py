# Galiton bridge: the product name for the bridge's own screens (start-up cover, debug page,
# plugin list). Read from the single branding file that the nonameos-branding package installs
# (branding/branding.json in the source), so a rename never touches the bridge's code.
# Internal names (nonameos packages, folders, the NoNameOSBridge plugin folder) stay as they are.
import json

BRANDING_FILE = "/usr/share/nonameos/branding.json"
FALLBACK_NAME = "Galiton"   # used when the file is missing or broken

_cache = {}


def product_name(path=BRANDING_FILE):
	"""The product name, e.g. "Galiton". Never raises; read once per path."""
	if path not in _cache:
		name = FALLBACK_NAME
		try:
			with open(path, "rb") as f:
				data = json.loads(f.read().decode("utf-8"))
			value = data.get("name") if isinstance(data, dict) else None
			if isinstance(value, str) and value.strip() and len(value.strip()) <= 40:
				name = value.strip()
		except Exception:
			pass
		_cache[path] = name
	return _cache[path]


_tested = {}


def tested_boxes(path=BRANDING_FILE):
	"""OpenPLi machine names we have tested on a real box ("testedBoxes"), for the start failure message.
	Empty when the file is missing or broken (then every model counts as untested). Read once per path."""
	if path not in _tested:
		boxes = ()
		try:
			with open(path, "rb") as f:
				data = json.loads(f.read().decode("utf-8"))
			value = data.get("testedBoxes") if isinstance(data, dict) else None
			if isinstance(value, list):
				boxes = tuple(v for v in value if isinstance(v, str) and v)
		except Exception:
			pass
		_tested[path] = boxes
	return _tested[path]
