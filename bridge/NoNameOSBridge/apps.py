# NoNameOS bridge: My apps (DECISIONS "My apps row over live TV, and the apps screen", bridge 0.33.0).
# The box's own Enigma2 plugins for the UI's apps row:
#   plugins      {}                     -> {plugins: [{id, name, description, hasIcon[, hideFirst]
#                                                       [, tile[, logo][, glow]]}]}
#   pluginIcons  {ids: [...], data}     -> {icons: {id: file path | data URL}}
#   pluginOpen   {plugin: id}           -> {ok} | {error}; UI holding the remote only (server.py OWNER_ONLY)
# ("plugin", not "id": every message's "id" is its request number, server.py)
# SECURITY-CRITICAL (human review):
# - The list is read, never written, from Enigma2's plugin registry: the plugins its own Plugin browser
#   lists (WHERE_PLUGINMENU), read again on every request. Our own bridge entry is left out.
# - An id is a short hash of the plugin's folder and name. Opening takes an id that must be in the list
#   read at that moment; nothing else can be opened. A plugin opens the way Enigma2's Plugin browser opens
#   it, through the handover (handover.open_watched): one at a time, keys passed on, the UI comes back when
#   Enigma2 is back at its start screen, or by the rescue (holding Exit: handover_end with "force").
# - Icons: no path ever comes from the client. Only the file the plugin itself names (its iconstr), only
#   if it really lies inside that plugin's own folder under the Plugins folder (".." and links out are
#   refused), a regular PNG or JPEG file (by name and by its first bytes), at most MAX_ICON_BYTES, a PNG
#   at most MAX_ICON_SIDE pixels wide and high. SVG is refused (a name tile is shown instead). A sharp copy
#   "<icon>_hd.png" next to it (our nonameos-plugin-logos package) is used first, under the same rules.
# - Tile pictures (DECISIONS "Plugin tile pictures: one pack"): only from our own folder TILES_ROOT, by the
#   name of the plugin's folder (small letters, digits, - and _ only: never a path), under the same rules as
#   icons; the glow colour from the pack's glow.json only when it is a plain "#rrggbb". Nothing a plugin or a
#   client says can name another file.
import base64
import hashlib
import json
import os
import re
import struct

from . import api, handover
from .log import get_logger

log = get_logger("apps")

PLUGINS_ROOT = "/usr/lib/enigma2/python/Plugins"
TILES_ROOT = "/usr/share/nonameos/plugin-tiles"   # package nonameos-plugin-logos
OWN_FOLDER = os.path.join("Extensions", "NoNameOSBridge")
# Not on Home's Apps row until the viewer adds them ("hideFirst"; owner's review 6 Dec): a wrong choice in
# RemoteControlCode can stop the remote working. By folder: the name can be translated.
HIDE_FIRST = (os.path.join("SystemPlugins", "RemoteControlCode"),)
MAX_NAME = 120
MAX_DESCRIPTION = 200
MAX_ICON_IDS = 50
MAX_ICON_BYTES = 256 * 1024
MAX_ICON_SIDE = 1024
MAX_GLOW_BYTES = 64 * 1024
TILE_NAME = re.compile(r"[a-z0-9][a-z0-9_-]{0,59}")
COLOUR = re.compile(r"#[0-9a-f]{6}")
PNG = b"\x89PNG\r\n\x1a\n"
JPEG = b"\xff\xd8\xff"


def _registry():
	from Plugins.Plugin import PluginDescriptor
	from Components.PluginComponent import plugins
	return plugins.getPlugins(PluginDescriptor.WHERE_PLUGINMENU)


def folder_names():
	"""{plugin folder under the Plugins folder ("Extensions/OpenWebif"): the name the plugin gives itself},
	read-only, for the Store's titles (plugins.py). The Plugin browser's name first, else any other name the
	plugin registers. Our bridge is included here."""
	from Components.PluginComponent import plugins as registry
	root = os.path.realpath(PLUGINS_ROOT)
	names = {}
	for p in list(_registry()) + list(getattr(registry, "pluginList", [])):
		name = _text(getattr(p, "name", ""), MAX_NAME).strip()
		folder = getattr(p, "path", None)
		if not name or not isinstance(folder, str) or not folder:
			continue
		folder = os.path.realpath(folder)
		if _inside(folder, root):
			names.setdefault(os.path.relpath(folder, root), name)
	return names


def _inside(path, folder):
	return path.startswith(folder + os.sep)


def _text(value, limit):
	return value[:limit] if isinstance(value, str) else ""


def _listed():
	"""[(id, descriptor, real plugin folder or None)] in Enigma2's order."""
	root = os.path.realpath(PLUGINS_ROOT)
	out = []
	seen = set()
	for p in _registry():
		name = _text(getattr(p, "name", ""), MAX_NAME)
		folder = getattr(p, "path", None)
		folder = os.path.realpath(folder) if isinstance(folder, str) and folder else None
		if folder is not None and not _inside(folder, root):
			folder = None   # still listed, but no icon is ever read from there
		rel = os.path.relpath(folder, root) if folder else ""
		if rel == OWN_FOLDER:
			continue
		key = rel + "\0" + name
		pid = hashlib.sha1(key.encode("utf-8", "replace")).hexdigest()[:16]
		n = 1
		while pid in seen:
			n += 1
			pid = hashlib.sha1((key + "\0" + str(n)).encode("utf-8", "replace")).hexdigest()[:16]
		seen.add(pid)
		out.append((pid, p, folder))
	return out


def hd_name(name):
	"""The sharp copy of an icon file name: "plugin.png" -> "plugin_hd.png" (nonameos-plugin-logos puts it
	next to the plugin's own icon; Enigma2 keeps using the original)."""
	base, ext = os.path.splitext(name)
	return base + "_hd" + ext


def _icon(p, folder):
	"""(mime type, bytes, real path) of the plugin's icon: its sharp copy when there is a usable one
	(<icon>_hd.png, DECISIONS "Sharp plugin logos"), else its own icon file; None when neither is a safe
	usable picture."""
	name = getattr(p, "iconstr", None)
	if folder is None or not isinstance(name, str) or not name:
		return None
	return _icon_file(p, folder, hd_name(name), quiet=True) or _icon_file(p, folder, name)


def _icon_file(p, folder, name, quiet=False):
	real = os.path.realpath(os.path.join(folder, name))
	if not _inside(real, folder):
		if not quiet:
			log.warning("icon of %s points outside its folder: not read", _text(getattr(p, "name", ""), MAX_NAME))
		return None
	ext = os.path.splitext(real)[1].lower()
	if ext not in (".png", ".jpg", ".jpeg") or not os.path.isfile(real):
		return None
	try:
		if os.path.getsize(real) > MAX_ICON_BYTES:
			return None
		with open(real, "rb") as f:
			raw = f.read(MAX_ICON_BYTES + 1)
	except OSError:
		return None
	if len(raw) > MAX_ICON_BYTES:
		return None
	if ext == ".png":
		if not raw.startswith(PNG) or len(raw) < 24 or raw[12:16] != b"IHDR":
			return None
		width, height = struct.unpack(">II", raw[16:24])
		if not (0 < width <= MAX_ICON_SIDE and 0 < height <= MAX_ICON_SIDE):
			return None
		return ("image/png", raw, real)
	if not raw.startswith(JPEG):
		return None
	return ("image/jpeg", raw, real)


def _glow_colours():
	"""{plugin folder: colour} of the tile pack; {} without a usable file."""
	root = os.path.realpath(TILES_ROOT)
	real = os.path.realpath(os.path.join(root, "glow.json"))
	if not _inside(real, root) or not os.path.isfile(real):
		return {}
	try:
		with open(real, "rb") as f:
			raw = f.read(MAX_GLOW_BYTES + 1)
		colours = json.loads(raw.decode("utf-8")) if len(raw) <= MAX_GLOW_BYTES else {}
	except (OSError, ValueError, RecursionError):
		log.warning("plugin tile colours not read")
		return {}
	return colours if isinstance(colours, dict) else {}


def _tile(p, folder, colours):
	"""What the tile pack has for the plugin in this folder: {tile, logo, glow}, each only when usable;
	{} when the pack does not know the plugin."""
	name = os.path.basename(folder).lower()
	if not TILE_NAME.fullmatch(name):
		return {}
	root = os.path.realpath(TILES_ROOT)
	found = {}
	for key, part in (("tile", os.path.join("full", name + ".jpg")), ("logo", os.path.join("logo", name + ".png"))):
		picture = _icon_file(p, root, part, quiet=True)
		if picture is not None:
			found[key] = picture[2]
	colour = colours.get(name)
	if found and isinstance(colour, str) and COLOUR.fullmatch(colour):
		found["glow"] = colour
	return found


def _hide_first(folder):
	return folder is not None and os.path.relpath(folder, os.path.realpath(PLUGINS_ROOT)) in HIDE_FIRST


def plugins(msg):
	try:
		listed = _listed()
	except Exception:
		log.exception("plugin list not available")
		return {"error": "plugin list not available"}
	result = [{"id": pid, "name": _text(getattr(p, "name", ""), MAX_NAME),
		"description": _text(getattr(p, "description", ""), MAX_DESCRIPTION),
		"hasIcon": _icon(p, folder) is not None} for pid, p, folder in listed]
	colours = _glow_colours()
	for entry, (_, p, folder) in zip(result, listed):
		if folder is not None:
			entry["folder"] = os.path.basename(folder).lower()   # test builds look a tile up by it
			entry.update(_tile(p, folder, colours))
		if _hide_first(folder):
			entry["hideFirst"] = True
	log.info("plugins: %d listed, %d with a tile picture", len(result), sum("tile" in e for e in result))
	return {"plugins": result}


def plugin_icons(msg):
	ids = msg.get("ids")
	if not isinstance(ids, list) or not ids or len(ids) > MAX_ICON_IDS:
		return {"error": "ids missing or too many"}
	data = msg.get("data") is True
	try:
		listed = {pid: (p, folder) for pid, p, folder in _listed()}
	except Exception:
		log.exception("plugin list not available")
		return {"error": "plugin list not available"}
	found = {}
	for pid in ids:
		if not isinstance(pid, str) or pid not in listed:
			continue
		icon = _icon(*listed[pid])
		if icon is None:
			continue
		mime, raw, real = icon
		found[pid] = ("data:%s;base64,%s" % (mime, base64.b64encode(raw).decode("ascii"))) if data else real
	log.info("plugin icons: %d asked, %d found", len(ids), len(found))
	return {"icons": found}


def plugin_open(msg):
	pid = msg.get("plugin")
	try:
		listed = {i: p for i, p, _ in _listed()} if isinstance(pid, str) else {}
	except Exception:
		log.exception("plugin list not available")
		return {"error": "plugin list not available"}
	descriptor = listed.get(pid)
	if descriptor is None:
		return {"error": "unknown plugin"}
	name = _text(getattr(descriptor, "name", ""), MAX_NAME)

	def opener():
		# the way Enigma2's Plugin browser opens a plugin
		log.info("opening plugin %s", name)
		descriptor(session=api.session)
		return None

	return handover.open_watched("plugin", opener)


api.HANDLERS.update({"plugins": plugins, "pluginIcons": plugin_icons, "pluginOpen": plugin_open})
