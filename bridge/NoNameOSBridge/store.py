# NoNameOS bridge: the store, phase 1 = infobar styles only (docs/DECISIONS.md "Styles shipped separately
# in the store").
# SECURITY-CRITICAL (human review): installs and removes software as root through opkg.
#   storeStatus   read-only, any signed-in client: the last list, the job running, its result
#   storeList     UI owner only (server.py): refresh our feed's list, the styles it offers
#   storeInstall  UI owner only: install one style package {kind: "infobar", style: <id>} ("id" is the
#                 request number in every message)
#   storeRemove   UI owner only: remove one installed style package
#   storePreview  UI owner only: download one catalog item's preview picture {style: <id>} (store_catalog.py)
#   storeArt      read-only: a saved catalog picture as a data URL {style, which: "tile"|"preview"} (PC tests)
# The catalog (names, descriptions, pictures; store_catalog.py, SECURITY-CRITICAL) is refreshed with every
# list; the last good one is saved and shown, with the reason, when the store cannot be reached.
# A client never sends a package name: it sends a kind and an id. The id must match ID_RE, the package
# name is built here (PREFIXES), it must be in our signed feed's list (install) or installed (remove),
# and opkg's trial run must touch only that package. opkg runs exactly as for software updates
# (updates.py: private config with the box's own settings, the signing rules and our feed only, the TLS
# probe, time limits), in a worker thread, and never at the same time as an update: a store job takes
# the update job slot ("store") under the same lock.
import os
import re
import shutil
import threading
import time

from . import store_catalog, updates
from .log import get_logger

log = get_logger("store")

PREFIXES = {"infobar": "nonameos-infobar-"}   # later: "skin": "nonameos-skin-" (also in updates.STYLE_PREFIXES)
ID_RE = re.compile(r"^[a-z0-9][a-z0-9-]{0,31}$")
TIMEOUTS = {"install": 300, "remove": 120}
POLL_MS = 300

_lock = threading.Lock()
_state = {"job": "", "stage": "", "result": None, "styles": [], "seq": 0, "target": "",
	"catalog": None, "catalogItems": [], "catalogFrom": "none", "catalogError": "", "catalogTime": 0}
_broadcast = None
_timer = None
_sent_seq = 0


# --- reading opkg's answers (pure, tested on the PC) ------------------------------------------------

def package_name(kind, style_id):
	"""The package for a kind and id, or None when either is not allowed."""
	prefix = PREFIXES.get(kind)
	if not prefix or not isinstance(style_id, str) or not ID_RE.match(style_id):
		return None
	return prefix + style_id


def split_name(name):
	"""(kind, id) for one of our style packages, else (None, None)."""
	for kind, prefix in PREFIXES.items():
		if name.startswith(prefix) and ID_RE.match(name[len(prefix):]):
			return kind, name[len(prefix):]
	return None, None


def installed_styles(text):
	"""{package: version} for our installed style packages, from opkg's status file."""
	found = {}
	for stanza in text.split("\n\n"):
		fields = {}
		for line in stanza.splitlines():
			if ": " in line and not line.startswith(" "):
				k, v = line.split(": ", 1)
				fields[k] = v.strip()
		name = fields.get("Package", "")
		if split_name(name)[0] and fields.get("Status", "").endswith(" installed"):
			found[name] = fields.get("Version", "")
	return found


def offered(text, installed):
	"""[{kind, id, package, version, name, installed}] from "opkg list" ("name - version - description"),
	our style packages only. name: the description's first part (the style's English name)."""
	out = []
	seen = set()
	for line in text.splitlines():
		parts = [p.strip() for p in line.split(" - ", 2)]
		if len(parts) < 2 or parts[0] in seen:
			continue
		kind, style_id = split_name(parts[0])
		if not kind:
			continue
		seen.add(parts[0])
		description = parts[2] if len(parts) == 3 else ""
		out.append({"kind": kind, "id": style_id, "package": parts[0], "version": parts[1][:32],
			"name": description.split(":")[0].strip()[:40] or style_id, "description": description[:200],
			"installed": installed.get(parts[0], "")})
	return out


# --- the worker -------------------------------------------------------------------------------------

def _set(stage=None, result=None, job=None, styles=None, catalog=None):
	"""catalog: (catalog, from, reason) after a refresh, or (catalog, None, None) when only pictures changed."""
	items = store_catalog.for_ui(catalog[0]) if catalog is not None else None   # reads files: never under the lock
	with _lock:
		if catalog is not None:
			_state["catalog"], _state["catalogItems"] = catalog[0], items
			if catalog[1] is not None:
				_state["catalogFrom"], _state["catalogError"] = catalog[1], catalog[2]
				_state["catalogTime"] = catalog[0]["generated"] if catalog[0] else 0
		if job is not None:
			_state["job"] = job
		if stage is not None:
			_state["stage"] = stage
		if result is not None:
			_state["result"] = result
		if styles is not None:
			_state["styles"] = styles
		_state["seq"] += 1


def _fail(kind, reason, detail="", **extra):
	log.warning("%s stopped: %s%s", kind, reason, (" (" + detail + ")") if detail else "")
	result = {"kind": kind, "ok": False, "error": reason, "time": int(time.time())}
	result.update(extra)
	return result


def _installed():
	return installed_styles(updates._read(updates.STATUS_FILE) or "")


def _feed_text():
	return updates.feed_text()


def _catalog_fallback(reason):
	"""The list could not be refreshed: keep showing the saved catalog, with the reason."""
	with _lock:
		catalog = _state["catalog"]
	if catalog is None:
		catalog = store_catalog.load_saved()
	_set(catalog=(catalog, "saved" if catalog else "none", reason))


def _refresh(kind):
	"""Probe, private config, opkg update, list (and for a list job, the catalog). (failed result or None, styles)."""
	failed, styles = _refresh_list(kind)
	if kind == "list":
		if failed:
			_catalog_fallback(failed["error"])
		else:
			_set(stage="catalog")
			_set(catalog=store_catalog.refresh(_feed_text(), updates.feed_ca()))
	return failed, styles


def _refresh_list(kind):
	reason, end = updates.readiness()
	if reason:
		return _fail(kind, reason), []
	_set(stage="connect")
	cafile = updates.feed_ca()
	if not cafile:
		return _fail(kind, "unsigned"), []
	reason = updates.probe(end[0], end[1], cafile)
	if reason:
		return _fail(kind, reason), []
	updates.make_private_conf()
	_set(stage="list")
	code, out = updates._opkg(["update"], updates.TIMEOUTS["update"])
	if code != 0:
		return _fail(kind, updates.classify(out), updates._first_error(out)), []
	code, out = updates._opkg(["list"], updates.TIMEOUTS["list"])
	if code != 0:
		return _fail(kind, updates.classify(out), updates._first_error(out)), []
	if kind == "list" and updates.user_feeds_possible():
		try:   # our feed's plugins for the Plugins tab (signed lists, just checked by opkg)
			from . import plugins
			plugins.save_galiton(updates._feed_lists())
		except Exception:
			log.exception("our feed's plugins not saved")
		try:   # OpenPLi's plugins built by us (<our feed>/<box>/plugins/, signed the same way)
			from . import plugins
			plugins.refresh_openpli()
		except Exception:
			log.exception("OpenPLi plugins not saved")
	styles = offered(out, _installed())
	_set(styles=styles)
	return None, styles


def run_list():
	failed, styles = _refresh("list")
	if failed:
		return failed
	log.info("list: %s", ", ".join("%s %s" % (s["package"], s["version"]) for s in styles) or "none")
	return {"kind": "list", "ok": True, "error": "", "time": int(time.time())}


def run_install(style_kind, style_id):
	package = package_name(style_kind, style_id)
	failed, styles = _refresh("install")
	if failed:
		failed["id"] = style_id
		return failed
	if not any(s["package"] == package for s in styles):
		return _fail("install", "notInFeed", package, id=style_id)
	before = _installed()
	if package in before:
		return {"kind": "install", "ok": True, "error": "", "id": style_id, "version": before[package],
			"time": int(time.time())}
	_set(stage="trial")
	code, out = updates._opkg(["install", "--noaction", package], updates.TIMEOUTS["trial"])
	if code != 0:
		return _fail("install", updates.classify(out), updates._first_error(out), id=style_id)
	if not updates.trial_ok(out, [package]):
		return _fail("install", "otherPackages", updates._first_error(out), id=style_id)
	_set(stage="install")
	log.info("installing %s", package)
	code, out = updates._opkg(["install", package], TIMEOUTS["install"])
	if code != 0:
		# Keep opkg's own words in the log (4 Dec: one download was refused as "not genuine", cause unknown).
		log.warning("install of %s failed (exit %s): %s", package, code, " | ".join(out.strip().splitlines()[-12:])[:1200])
	installed = _installed()
	_set(styles=[dict(s, installed=installed.get(s["package"], "")) for s in styles])
	if code != 0 or package not in installed:
		return _fail("install", updates.classify(out) if code != 0 else "failed", updates._first_error(out), id=style_id)
	if updates.user_feeds_possible():
		updates.rehold([package])   # from our signed feed: a user feed may never replace it
	log.info("installed %s %s", package, installed[package])
	return {"kind": "install", "ok": True, "error": "", "id": style_id, "version": installed[package],
		"time": int(time.time())}


def run_remove(style_kind, style_id):
	package = package_name(style_kind, style_id)
	if package not in _installed():
		return _fail("remove", "notInstalled", package, id=style_id)
	updates.make_private_conf()
	_set(stage="remove")
	log.info("removing %s", package)
	lifted = updates.unhold([package])   # opkg refuses to remove a held package
	code, out = updates._opkg(["remove", package], TIMEOUTS["remove"])
	installed = _installed()
	updates.rehold(lifted)   # held again if the remove failed; clears the note either way
	with _lock:
		styles = _state["styles"]
	_set(styles=[dict(s, installed=installed.get(s["package"], "")) for s in styles])
	if code != 0 or package in installed:
		return _fail("remove", updates.classify(out) if code != 0 else "failed", updates._first_error(out), id=style_id)
	return {"kind": "remove", "ok": True, "error": "", "id": style_id, "time": int(time.time())}


def _work(kind, style_kind, style_id):
	if kind == "preview":
		_work_preview(style_id)
		return
	try:
		if kind == "list":
			result = run_list()
		elif kind == "install":
			result = run_install(style_kind, style_id)
		else:
			result = run_remove(style_kind, style_id)
	except Exception:
		log.exception("%s failed", kind)
		result = {"kind": kind, "ok": False, "error": "failed", "id": style_id, "time": int(time.time())}
	finally:
		shutil.rmtree(updates.PRIVATE, ignore_errors=True)
		with updates._lock:
			if updates._state["job"] == "store":
				updates._state.update(job="", storeJob="")
	_set(stage="", result=result, job="")


def _work_preview(style_id):
	try:
		with _lock:
			catalog = _state["catalog"]
		reason = store_catalog.get_preview(_feed_text(), updates.feed_ca(), catalog, style_id)
		result = {"kind": "preview", "ok": not reason, "error": reason, "id": style_id, "time": int(time.time())}
		if reason:
			log.warning("preview of %s not available: %s", style_id, reason)
		_set(catalog=(catalog, None, None))
	except Exception:
		log.exception("preview failed")
		result = {"kind": "preview", "ok": False, "error": "failed", "id": style_id, "time": int(time.time())}
	_set(stage="", result=result, job="")


def _load_saved():
	"""At start (worker thread): the saved catalog, so the store shows something before the first list."""
	try:
		catalog = store_catalog.load_saved()
		if catalog:
			with _lock:
				fresh = _state["catalog"] is not None
			if not fresh:
				_set(catalog=(catalog, "saved", ""))
				log.info("saved store catalog: %d items", len(catalog["items"]))
	except Exception:
		log.exception("saved store catalog not read")


# --- requests ---------------------------------------------------------------------------------------

def plugin_texts():
	"""The signed catalog's texts for our plugins ({package: {title, text, where}}), for plugins.search."""
	with _lock:
		catalog = _state["catalog"]
	return (catalog or {}).get("plugins", {})


def status(msg=None):
	with _lock:
		return {"job": _state["job"], "stage": _state["stage"], "result": _state["result"],
			"styles": list(_state["styles"]), "target": _state["target"],
			"catalog": list(_state["catalogItems"]), "catalogFrom": _state["catalogFrom"],
			"catalogError": _state["catalogError"], "catalogTime": _state["catalogTime"]}


def _start(kind, style_kind="", style_id=""):
	if kind != "list" and not package_name(style_kind, style_id):
		return {"error": "badId"}
	if kind != "remove":
		reason, _ = updates.readiness()
		if reason:
			return {"error": reason}
	# One opkg at a time: take the update job slot under its lock
	with updates._lock:
		if updates._state["blocked"]:
			return {"error": updates._state["blocked"]}
		if updates._state["job"]:
			return {"error": "busy"}
		updates._state.update(job="store", storeJob=kind)   # storeJob: no restart while it installs or removes
	with _lock:
		_state.update(job=kind, stage="start", result=None, target=style_id)
		_state["seq"] += 1
	log.info("%s started %s", kind, style_id)
	threading.Thread(target=_work, args=(kind, style_kind, style_id), name="nonameos-store-" + kind, daemon=True).start()
	_poll()
	return {"started": True}


def store_list(msg):
	return _start("list")


def store_install(msg):
	return _start("install", msg.get("kind", ""), msg.get("style", ""))


def store_remove(msg):
	return _start("remove", msg.get("kind", ""), msg.get("style", ""))


def store_preview(msg):
	"""One catalog item's preview, downloaded in a worker thread (no opkg: the update job slot stays free)."""
	style_id = msg.get("style", "")
	if not isinstance(style_id, str) or not store_catalog.ID_RE.match(style_id):
		return {"error": "badId"}
	with _lock:
		if _state["job"]:
			return {"error": "busy"}
		if not any(i["id"] == style_id for i in (_state["catalog"] or {}).get("items", [])):
			return {"error": "notInCatalog"}
		_state.update(job="preview", stage="download", result=None, target=style_id)
		_state["seq"] += 1
	threading.Thread(target=_work, args=("preview", "", style_id), name="nonameos-store-preview", daemon=True).start()
	_poll()
	return {"started": True}


def store_art(msg):
	"""A saved catalog picture as a data URL (the PC UI talking to this box), or {error}."""
	style_id, which = msg.get("style", ""), msg.get("which", "")
	if not isinstance(style_id, str) or not store_catalog.ID_RE.match(style_id) or which not in store_catalog.LIMITS:
		return {"error": "badId"}
	with _lock:
		catalog = _state["catalog"]
	url = store_catalog.data_url(catalog, style_id, which)
	return {"url": url} if url else {"error": "notSaved"}


# --- events -----------------------------------------------------------------------------------------

def _poll():
	"""While a job runs, send the status out whenever it changed (Enigma2's own timer, main loop)."""
	global _sent_seq
	with _lock:
		seq, busy = _state["seq"], bool(_state["job"])
	if seq != _sent_seq and _broadcast:
		_sent_seq = seq
		_broadcast({"type": "event", "event": "store", "store": status()})
		try:   # the list job may have read OpenPLi's plugins: the Store's Plugins tab hears it too
			from . import plugins
			plugins._poll()
		except Exception:
			log.exception("plugins status not sent")
	if _timer is not None and busy:
		_timer.start(POLL_MS, True)


def start(broadcast):
	global _broadcast, _timer
	from enigma import eTimer
	_broadcast = broadcast
	_timer = eTimer()
	_timer.callback.append(_poll)
	threading.Thread(target=_load_saved, name="nonameos-store-saved", daemon=True).start()


def register(handlers):
	handlers.update({"storeStatus": status, "storeList": store_list, "storeInstall": store_install,
		"storeRemove": store_remove, "storePreview": store_preview, "storeArt": store_art})
