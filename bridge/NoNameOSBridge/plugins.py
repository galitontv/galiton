# NoNameOS bridge: plugins in the Store and the user's own feeds (docs/DECISIONS.md "User feeds in the
# Store"). SECURITY-CRITICAL (human review): installs and removes software as root through opkg, and
# adds feeds we do not control.
#   pluginsStatus     read-only: supported, the feeds, the job running, its result, the index's time
#   pluginsList       read-only: one page (50) of plugins, our feed first, then the user's feeds;
#                     {query, section, page}; searched on the box, from the saved index; an installed
#                     plugin's item has "title": the name Enigma2 gives it (apps.folder_names)
#   pluginsFeedAdd    UI owner only: {url} http(s) only, at most MAX_FEEDS -> {feed}
#   pluginsFeedSet    UI owner only: {feed, on?, ask?} (ask: the install dialog's "Don't ask again")
#   pluginsFeedRemove UI owner only: {feed}
# The feed number travels as "feed", never "id": every message's "id" is its request number (server.py).
#   pluginsCheck      UI owner only: fetch every feed that is on now ("Check feeds now")
#   pluginsInstall    UI owner only: {feed, name, confirm, extras}. confirm false: trial run only, the
#                     result lists the extra packages; confirm true: trial again, install only when the
#                     extra packages are still exactly the ones shown
#   pluginsRemove     UI owner only: {name}
# Rules (DECISIONS): only on images with our feed out of /etc/opkg (updates.user_feeds_possible), where
# every image package is held, so a user feed can add plugins but never replace system parts. Every
# install has a trial run first: anything that would upgrade, downgrade or remove an installed package
# (other than the plugin itself) is refused and nothing changes. Our feed's plugins install through the
# signed path (updates.py private settings) and are held. Fetching and indexing run in plugin_index.py as
# a separate low-priority process; nothing runs while watching except a request the user made. The
# nightly check runs once at NIGHTLY, never during a recording. One opkg job at a time: the update job slot.
import json
import os
import re
import shutil
import subprocess
import threading
import time
from urllib.parse import urlsplit

from . import iptv_daily, plugin_index, updates
from .log import get_logger

log = get_logger("plugins")

DATA = "/etc/enigma2/nonameos/plugins"
FEEDS_FILE = os.path.join(DATA, "feeds.json")
INDEX_FILE = os.path.join(DATA, "index.json")
GALITON_FILE = os.path.join(DATA, "galiton.json")   # our feed's plugins, saved by store.py's list job
# OpenPLi's plugins built by us (DECISIONS "OpenPLi's plugin feed, built by us"): the Store's source
# OPENPLI (-1), read from <our feed>/plugins/ (shared by all models) with our signing rules after store.py's list job.
# Translation packages (<plugin>-po) are not listed: they install with their plugin.
OPENPLI_FILE = os.path.join(DATA, "openpli.json")
OPENPLI = -1
# The extra packages the Store installed with each plugin ({plugin: [names]}), so removing the plugin
# takes them away too when nothing else needs them (opkg's --autoremove leaves recommended ones, such as
# a USB tuner driver's kernel modules: found on the Trio, 12 Dec).
EXTRAS_FILE = os.path.join(DATA, "extras.json")
# Plugins the Store itself installed from our feed (held like the image's). Every other held package is
# part of the system: our feed also carries image plugins (the bridge, OpenWebif), never removed here
# (security review, 8 Dec, finding A).
STORE_OURS_FILE = os.path.join(DATA, "store-ours.json")
JOB_FILE = "/tmp/nonameos-plugins-job.json"
RESULT_FILE = "/tmp/nonameos-plugins-result.json"
USER_CONF = "nonameos-user-feeds.conf"            # in /etc/opkg: the user's feeds, written from FEEDS_FILE
LISTS = "/var/lib/opkg/lists"
WORK = "/tmp/nonameos-plugins-opkg"                 # a job's opkg settings and downloads, deleted after
PUBLIC_CA = "/etc/ssl/certs/ca-certificates.crt"
PYTHON = "/usr/bin/python3"
MAX_FEEDS = 10
MAX_URL = 300
PAGE = 50
NIGHTLY = "05:10"
FETCH_LIMIT_S = MAX_FEEDS * plugin_index.FEED_TIMEOUT + 120
TIMEOUTS = {"trial": 180, "install": 600, "remove": 180}
POLL_MS = 300
CHECK_EVERY_MS = 10 * 60 * 1000

_lock = threading.Lock()
_state = {"job": "", "stage": "", "result": None, "seq": 0, "target": ""}
_index = {"key": None, "galiton": [], "openpli": [], "po": set(), "user": {}, "time": 0}
_status_cache = {"key": None, "installed": {}}
_broadcast = None
_timer = None
_night_timer = None
_sent_seq = 0


# --- pure parts (tested on the PC) --------------------------------------------------------------------

def check_url(url):
	"""The feed address cleaned, or None. http or https, a host, no login in it, no spaces or quotes."""
	if not isinstance(url, str):
		return None
	url = url.strip().rstrip("/")
	if not url or len(url) > MAX_URL or any(c.isspace() or c in "\"'\\<>`;|$" for c in url) or not url.isprintable():
		return None
	try:
		u = urlsplit(url)
		u.port
	except ValueError:
		return None
	if u.scheme not in ("http", "https") or not u.hostname or u.username or u.password or u.query or u.fragment:
		return None
	return url


def user_conf_text(feeds, cafile):
	"""/etc/opkg/nonameos-user-feeds.conf: one source per feed that is on (plain lists, never our feed)."""
	lines = ["# Galiton: feeds the user added (Settings > Apps & modules > Your feeds). Written by the bridge."]
	on = [f for f in feeds if f.get("on")]
	for f in on:
		lines.append("src/gz %s%d %s" % (plugin_index.LIST_PREFIX, f["id"], f["url"]))
	if cafile and any(f["url"].startswith("https://") for f in on):
		lines.append("option ssl_ca_file " + cafile)
	return "\n".join(lines) + "\n"


def trial_plan(text, name, also=()):
	"""What opkg's trial install of name would do: (extras, error). extras: the other new packages it
	installs. error: "" or why it is refused (something installed would change, or nothing would).
	also: packages asked for together with name (its translations), never counted as extras."""
	mine = set((name,) + tuple(also))
	installing = re.findall(r"^Installing (\S+)", text, re.M)
	changing = re.findall(r"^(?:Upgrading|Downgrading|Removing) (\S+)", text, re.M)
	if any(n not in mine for n in changing):
		return [], "otherPackages"
	if name not in installing and name not in changing:
		return [], "failed"
	extras = sorted(set(n for n in installing if n not in mine))
	if any(plugin_index.shared(n) for n in extras):
		return [], "notAllowed"
	return extras, ""


def refusal(output, installed=None):
	"""Why opkg's trial refused: a held package would have to change ("needsSystem"), a part no feed has
	("missingPart"), or another reason. installed: {name: (version, held)} of the box."""
	o = output.lower()
	if "lock" in o and "do not ask to lock" in o:
		return "needsSystem"
	if "conflicts with" in o or "check_data_file_clashes" in o:
		return "needsSystem"
	# No feed has the part (found on the Trio, 8 Dec: a plugin needing libc6 >= 2.99 when no feed offers
	# a newer libc6). Installed already = a system part too old for it; else simply missing.
	m = re.search(r"nothing provides (\S+)", output)
	if m:
		return "needsSystem" if m.group(1) in (installed or {}) else "missingPart"
	reason = updates.classify(output)
	return "notFound" if reason == "failed" and "unknown package" in o else reason


def _dep_ok(dep, installed):
	"""One alternative of a Depends field ("libc6 (>= 2.39)"): False only when it names a held package
	whose installed version is too old (a user feed can never change it)."""
	m = re.match(r"^\s*([a-z0-9][a-z0-9.+-]*)\s*(?:\(\s*(>=|>>|=|<=|<<)\s*([^)\s]+)\s*\))?\s*$", dep)
	if not m:
		return True
	name, op, version = m.groups()
	have = installed.get(name)
	if not op or not have or not have[1]:
		return True
	c = updates.compare_versions(have[0], version)
	return {">=": c >= 0, ">>": c > 0, "=": c == 0, "<=": c <= 0, "<<": c < 0}[op]


def possible(depends, installed):
	"""False when a dependency needs a newer (or other) version of a held system package."""
	for group in depends.split(","):
		if group.strip() and not any(_dep_ok(alt, installed) for alt in group.split("|")):
			return False
	return True


def state_of(entry, feed, installed, store_ours=()):
	"""install, installed, update, system (part of the image), notPossible. store_ours: the plugins the
	Store installed from our feed; any other held package is part of the system, whatever feed lists it."""
	have = installed.get(entry[0])
	if have:
		if have[1] and (feed > 0 or entry[0] not in store_ours):
			return "system"
		if feed != 0 and updates.compare_versions(entry[1], have[0]) > 0:
			return "update"
		return "installed"
	return "install" if possible(entry[5], installed) else "notPossible"


def _plugin_key(text):
	"""enigma2-plugin-extensions-open-webif and Extensions/OpenWebif both give "extensions/openwebif"."""
	text = text.replace("\\", "/").lower()
	if text.startswith("enigma2-plugin-"):
		kind, _, plugin = text[len("enigma2-plugin-"):].partition("-")
	else:
		kind, _, plugin = text.partition("/")
	plugin = re.sub(r"[^a-z0-9]", "", plugin)
	return kind + "/" + plugin if kind and plugin else ""


def titles(folders):
	"""{key: name} from apps.folder_names(): the real names of the installed plugins (owner's Store idea 1,
	8 Dec). A package whose plugin is not installed keeps the name the UI makes from the package name."""
	out = {}
	for folder, name in folders.items():
		key = _plugin_key(folder)
		if key and name:
			out.setdefault(key, name)
	return out


def _installed_titles():
	try:
		from . import apps
		return titles(apps.folder_names())
	except Exception:   # no Enigma2 (PC tests) or its registry not ready: package names then
		return {}


# Store > Plugins groups (owner, 8 Dec), from the package name as Enigma2's own Download plugins does
# (enigma2-plugin-<kind>-<name>; the Section field only says "base" or "extra"). "image": part of the system.
GROUPS = ("extensions", "system", "softcams", "skins", "drivers", "other", "image")
_KINDS = {"extensions": "extensions", "systemplugins": "system", "softcams": "softcams", "skins": "skins",
	"drivers": "drivers"}


def group_of(name, state=""):
	if state == "system":
		return "image"
	return _KINDS.get(name[len(plugin_index.PLUGIN_PREFIX):].split("-", 1)[0] if name.startswith(plugin_index.PLUGIN_PREFIX) else "", "other")


def _our_text(name, fid, texts):
	"""Our Store text for a plugin of our own sources (the signed catalog's "plugins"), never a user feed's."""
	return (texts or {}).get(name) if fid <= 0 else None


def _matches(q, e, title, ours):
	return (not q or q in e[0].lower() or q in e[3].lower() or q in title.lower()
		or bool(ours and (q in ours["title"].lower() or any(q in t.lower() for t in ours["text"].values()))))


def _with_text(item, ours):
	if ours:
		item.update(label=ours["title"], about=ours["text"], where=ours["where"])
	return item


def search_source(galiton, user, feeds, installed, query, source, group, page, store_ours=(), names=None, openpli=(),
		texts=None):
	"""One source (0: our feed, else a feed that is on), its groups with their counts, and one page of the
	plugins in group (all of the source's when group is "") that match query."""
	q = (query or "").lower()[:40].strip()
	names = names or {}
	on = {f["id"]: f for f in feeds if f.get("on")}
	rows = (galiton if source == 0 else openpli if source == OPENPLI
		else user.get(str(source), []) if source in on else [])
	counts, found = {}, []
	for e in rows:
		state = state_of(e, source, installed, store_ours)
		g = group_of(e[0], state)
		counts[g] = counts.get(g, 0) + 1
		title = names.get(_plugin_key(e[0]), "")
		if (group and g != group) or not _matches(q, e, title, _our_text(e[0], source, texts)):
			continue
		found.append((e, state, title))
	page = max(0, int(page or 0))
	host = urlsplit(on[source]["url"]).hostname if source in on else ""
	items = []
	for e, state, title in found[page * PAGE:(page + 1) * PAGE]:
		item = {"feed": source, "host": host, "name": e[0], "version": e[1], "size": e[2], "description": e[3],
			"section": e[4], "state": state}
		if title and state not in ("install", "notPossible"):
			item["title"] = title
		items.append(_with_text(item, _our_text(e[0], source, texts)))
	every = len(galiton) + len(openpli) + sum(len(user.get(str(fid), [])) for fid in on)
	return {"total": len(found), "page": page, "pageSize": PAGE, "items": items, "all": every,
		"counts": {"galiton": len(found) if source <= 0 else 0, "user": 0 if source <= 0 else len(found)},
		"groups": [{"key": g, "count": counts[g]} for g in GROUPS if counts.get(g)], "sections": []}


def search(galiton, user, feeds, installed, query="", section="", page=0, store_ours=(), names=None, openpli=(), texts=None):
	"""One page of results: our feed's plugins first, then OpenPLi's built by us, then the user's feeds
	(feed order). names: titles(). section "<source>/<group>" (the Store's source pills and groups, owner
	8 Dec; source -1: OpenPLi's plugins): search_source."""
	if isinstance(section, str) and "/" in section:
		source, _, group = section.partition("/")
		source = int(source) if re.fullmatch(r"-?[0-9]{1,6}", source) else 0
		return search_source(galiton, user, feeds, installed, query, source,
			group if group in GROUPS else "", page, store_ours, names, openpli, texts)
	q = (query or "").lower()[:40].strip()
	hosts = {f["id"]: urlsplit(f["url"]).hostname for f in feeds}
	rows = ([(0, e) for e in galiton] + [(OPENPLI, e) for e in openpli]
		+ [(f["id"], e) for f in feeds if f.get("on") for e in user.get(str(f["id"]), [])])
	found, sections, counts = [], {}, {"galiton": 0, "user": 0}
	names = names or {}
	for fid, e in rows:
		title = names.get(_plugin_key(e[0]), "")
		if not _matches(q, e, title, _our_text(e[0], fid, texts)):
			continue
		if e[4]:
			sections[e[4]] = sections.get(e[4], 0) + 1
		if section and e[4] != section:
			continue
		counts["galiton" if fid <= 0 else "user"] += 1
		found.append((fid, e))
	page = max(0, int(page or 0))
	items = []
	for fid, e in found[page * PAGE:(page + 1) * PAGE]:
		item = {"feed": fid, "host": "" if fid <= 0 else hosts.get(fid, ""), "name": e[0], "version": e[1], "size": e[2],
			"description": e[3], "section": e[4], "state": state_of(e, fid, installed, store_ours)}
		title = names.get(_plugin_key(e[0]))
		if title and item["state"] != "install" and item["state"] != "notPossible":
			item["title"] = title   # installed: the name Enigma2 shows (else the UI's name from the package)
		items.append(_with_text(item, _our_text(e[0], fid, texts)))
	return {"total": len(found), "page": page, "pageSize": PAGE, "counts": counts, "items": items,
		"sections": sorted(sections, key=lambda s: (-sections[s], s))[:20]}


# --- files --------------------------------------------------------------------------------------------

def _read_json(path, default):
	try:
		with open(path, encoding="utf-8") as f:
			return json.load(f)
	except (OSError, ValueError):
		return default


def _write_json(path, data):
	os.makedirs(os.path.dirname(path), exist_ok=True)
	with open(path + ".new", "w", encoding="utf-8") as f:
		json.dump(data, f, separators=(",", ":"))
	os.replace(path + ".new", path)


def load_feeds():
	feeds = []
	saved = _read_json(FEEDS_FILE, {})
	for f in saved.get("feeds", []) if isinstance(saved, dict) and isinstance(saved.get("feeds"), list) else []:
		if isinstance(f, dict) and isinstance(f.get("id"), int) and check_url(f.get("url")):
			feeds.append({"id": f["id"], "url": check_url(f["url"]), "on": f.get("on") is True, "ask": f.get("ask") is not False,
				"checked": int(f.get("checked") or 0), "error": str(f.get("error") or "")[:20], "count": int(f.get("count") or 0)})
	return feeds[:MAX_FEEDS]


def save_feeds(feeds):
	"""The feeds file and opkg's settings for them, written together."""
	_write_json(FEEDS_FILE, {"feeds": feeds})
	cafile = PUBLIC_CA if os.path.exists(PUBLIC_CA) else ""
	path = os.path.join(updates.OPKG_DIR, USER_CONF)
	with open(path + ".new", "w") as f:
		f.write(user_conf_text(feeds, cafile))
	os.replace(path + ".new", path)
	# Lists of removed feeds go. A feed switched off keeps its list (opkg reads only the lists of the feeds
	# in its settings), so switching it on again shows its plugins at once (found on the Trio, 8 Dec).
	for name in os.listdir(LISTS) if os.path.isdir(LISTS) else []:
		fid = name[len(plugin_index.LIST_PREFIX):]
		if name.startswith(plugin_index.LIST_PREFIX) and fid.isdigit() and not any(f["id"] == int(fid) for f in feeds):
			os.remove(os.path.join(LISTS, name))


def store_ours():
	"""The plugins the Store installed from our feed (a set of names)."""
	names = _read_json(STORE_OURS_FILE, [])
	return set(n for n in names if isinstance(n, str)) if isinstance(names, list) else set()


def _note_store_ours(name, installed):
	names = store_ours()
	names.add(name) if installed else names.discard(name)
	_write_json(STORE_OURS_FILE, sorted(names))


def save_galiton(texts):
	"""From store.py's list job: our feed's plugins, kept for the Plugins tab."""
	found = {}
	for text in texts:
		for e in plugin_index.entries(text):
			found[e[0]] = e
	_write_json(GALITON_FILE, {"time": int(time.time()), "items": list(found.values())})


def split_po(texts):
	"""OpenPLi's lists -> (plugins, translation package names): the listed plugins without their -po
	packages, and the -po names (installed together with their plugin)."""
	found = {}
	for text in texts:
		for e in plugin_index.entries(text):
			if e[0] not in found or plugin_index._newer(e[1], found[e[0]][1]):
				found[e[0]] = e
	po = sorted(n for n in found if n.endswith("-po"))
	return [e for n, e in found.items() if not n.endswith("-po")], po


def save_openpli(texts):
	items, po = split_po(texts)
	_write_json(OPENPLI_FILE, {"time": int(time.time()), "items": items, "po": po})


def refresh_openpli():
	"""From store.py's list job, right after our feed answered: OpenPLi's plugins built by us, from
	<our feed>/plugins/ in their own private folder with our signing rules (opkg refuses an unsigned
	or changed list). A box whose feed has no plugin folder, or a failed download, keeps what it had."""
	conf = updates.PLUGINS_PRIVATE
	try:
		updates.make_private_conf(conf, plugins=True)
		code, out = updates._opkg(["update"], updates.TIMEOUTS["update"], conf)
		if code != 0:
			log.info("OpenPLi plugins not read: %s", updates.classify(out))
			return
		save_openpli(updates._feed_lists(os.path.join(conf, "lists")))
		_set()   # a new status (the OpenPLi count): sent with store.py's next status (main loop)
		log.info("OpenPLi plugins: %d", len(_read_json(OPENPLI_FILE, {}).get("items", [])))
	except OSError as e:
		log.info("OpenPLi plugins not read: %s", e)
	finally:
		shutil.rmtree(conf, ignore_errors=True)


def extras_of(name):
	saved = _read_json(EXTRAS_FILE, {})
	names = saved.get(name, []) if isinstance(saved, dict) else []
	return [n for n in names if isinstance(n, str) and plugin_index.NAME_OK.match(n)]


def _note_extras(name, extras):
	saved = _read_json(EXTRAS_FILE, {})
	saved = saved if isinstance(saved, dict) else {}
	if extras:
		saved[name] = sorted(set(extras))
	else:
		saved.pop(name, None)
	_write_json(EXTRAS_FILE, saved)


def _installed():
	"""{name: (version, held)}, read again only when opkg's status file changed."""
	try:
		st = os.stat(updates.STATUS_FILE)
		key = (st.st_mtime, st.st_size)
	except OSError:
		key = None
	if key != _status_cache["key"]:
		_status_cache.update(key=key, installed=updates.installed_all(updates._status_text()))
	return _status_cache["installed"]


def _load_index():
	"""The saved index and our feed's plugins, read again only when one of the files changed."""
	key = []
	for path in (INDEX_FILE, GALITON_FILE, OPENPLI_FILE):
		try:
			st = os.stat(path)
			key.append((st.st_mtime, st.st_size))
		except OSError:
			key.append(None)
	if key != _index["key"]:
		index = _read_json(INDEX_FILE, {})
		galiton = _read_json(GALITON_FILE, {})
		pli = _read_json(OPENPLI_FILE, {})
		pli = pli if isinstance(pli, dict) else {}
		_index.update(key=key, user=index.get("user", {}) if isinstance(index, dict) else {},
			time=index.get("time", 0) if isinstance(index, dict) else 0,
			galiton=galiton.get("items", []) if isinstance(galiton, dict) else [],
			openpli=pli.get("items", []) if isinstance(pli.get("items"), list) else [],
			po=set(n for n in pli.get("po", []) if isinstance(n, str)) if isinstance(pli.get("po"), list) else set())
	return _index


def _index_stale(feeds):
	"""True when a list opkg reads changed since the index was built (an "opkg update" by hand)."""
	saved = _read_json(INDEX_FILE, {}).get("sources") or {}   # no index and no lists yet: nothing to build
	ids = [f["id"] for f in feeds if f["on"]]
	return saved != plugin_index.sources(LISTS, ids)


# --- the worker ---------------------------------------------------------------------------------------

def _set(stage=None, result=None, job=None):
	with _lock:
		if job is not None:
			_state["job"] = job
		if stage is not None:
			_state["stage"] = stage
		if result is not None:
			_state["result"] = result
		_state["seq"] += 1


def _fail(kind, reason, detail="", **extra):
	log.warning("%s stopped: %s%s", kind, reason, (" (" + detail + ")") if detail else "")
	result = {"kind": kind, "ok": False, "error": reason, "time": int(time.time())}
	result.update(extra)
	return result


def run_fetch(mode="fetch"):
	"""plugin_index.py in its own process at the lowest priority, with a time limit."""
	feeds = load_feeds()
	cafile = PUBLIC_CA if os.path.exists(PUBLIC_CA) else ""
	_write_json(JOB_FILE, {"feeds": feeds, "lists": LISTS, "index": INDEX_FILE, "result": RESULT_FILE, "cafile": cafile})
	try:
		os.remove(RESULT_FILE)
	except OSError:
		pass
	_set(stage="fetch" if mode == "fetch" else "index")
	script = os.path.join(os.path.dirname(os.path.abspath(__file__)), "plugin_index.py")
	env = {"PATH": "/usr/sbin:/usr/bin:/sbin:/bin", "LANG": "C.UTF-8"}
	try:
		proc = subprocess.Popen(["nice", "-n", "19", PYTHON, script, mode, JOB_FILE], stdout=subprocess.PIPE,
			stderr=subprocess.STDOUT, env=env, start_new_session=True)
	except OSError as e:
		return _fail(mode, "failed", str(e))
	try:
		out, _ = proc.communicate(timeout=FETCH_LIMIT_S)
	except subprocess.TimeoutExpired:
		updates._stop_group(proc)
		return _fail(mode, "timeout")
	finally:
		try:
			os.remove(JOB_FILE)
		except OSError:
			pass
	if proc.returncode != 0:
		return _fail(mode, "failed", out.decode("utf-8", "replace").strip().splitlines()[-1:][0][:160] if out.strip() else "")
	results = _read_json(RESULT_FILE, {})
	with _lock:   # the feeds file may have changed meanwhile (a feed turned off): only the checked ones
		feeds = load_feeds()
		for f in feeds:
			r = results.get(str(f["id"])) if isinstance(results, dict) else None
			if isinstance(r, dict):
				f.update(checked=int(r.get("time") or 0), error=str(r.get("error") or "")[:20], count=int(r.get("count") or 0))
		save_feeds(feeds)
	log.info("%s: %s", mode, ", ".join("%d %s" % (f["id"], f["error"] or "ok %d" % f["count"]) for f in feeds) or "no feeds")
	return {"kind": mode, "ok": True, "error": "", "time": int(time.time())}


def only_feed(text, feed):
	"""The user-feeds file with only one feed's source line (Codex review 11 Dec, G01)."""
	name = "%s%d" % (plugin_index.LIST_PREFIX, feed)
	keep = []
	for line in text.splitlines(True):
		words = line.split()
		if words and words[0] in ("src", "src/gz", "dist") and (len(words) < 2 or words[1] != name):
			continue
		keep.append(line)
	return "".join(keep)


def make_user_conf(dest=WORK, only=None):
	"""This job's opkg settings for the user's feeds: the box's base settings without sources, our
	user-feeds file, the shared lists (where plugin_index wrote them) and private downloads.
	only: a feed id; an install sees that feed alone, so the plugin and the parts it needs come from
	the feed the user chose and never from another feed with the same name (Codex review 11 Dec, G01).
	Removing sees every feed (opkg only reads what is installed)."""
	shutil.rmtree(dest, ignore_errors=True)
	os.makedirs(os.path.join(dest, "cache"), mode=0o700)
	for name in updates.BASE_CONFS + (USER_CONF,):
		text = updates._read(os.path.join(updates.OPKG_DIR, name))
		if text is None:
			continue
		if name in updates.BASE_CONFS:
			text = "".join(l for l in text.splitlines(True) if updates._keep_base_line(l))
		elif only is not None:
			text = only_feed(text, only)
		with open(os.path.join(dest, name), "w") as f:
			f.write(text)
	with open(os.path.join(dest, updates.PRIVATE_CONF), "w") as f:
		f.write("option lists_dir %s\noption cache_dir %s\n" % (LISTS, os.path.join(dest, "cache")))
	return dest


def _find(feed, name):
	index = _load_index()
	rows = (index["galiton"] if feed == 0 else index["openpli"] if feed == OPENPLI
		else index["user"].get(str(feed), []))
	return next((e for e in rows if e[0] == name), None)


def _listed(name):
	index = _load_index()
	return any(e[0] == name for rows in [index["galiton"], index["openpli"]] + list(index["user"].values()) for e in rows)


def run_install(feed, name, confirm, shown):
	if feed <= 0:
		return _install_ours(name, confirm, shown, openpli=feed == OPENPLI)
	_set(stage="trial")
	conf = make_user_conf(only=feed)   # trial and install: the chosen feed alone (G01)
	code, out = updates._opkg(["install", "--noaction", name], TIMEOUTS["trial"], conf)
	if code != 0:
		return _fail("install", refusal(out, _installed()), updates._first_error(out), name=name)
	extras, error = trial_plan(out, name)
	if error:
		return _fail("install", error, updates._first_error(out), name=name)
	if not confirm:
		return {"kind": "plan", "ok": True, "error": "", "name": name, "feed": feed, "extras": extras, "time": int(time.time())}
	if extras != sorted(shown):
		return _fail("install", "changed", name=name, extras=extras)
	_set(stage="install")
	log.info("installing %s from user feed %d%s", name, feed, (" with " + ", ".join(extras)) if extras else "")
	code, out = updates._opkg(["install", name], TIMEOUTS["install"], conf)
	have = _installed().get(name)
	if code != 0 or not have:
		log.warning("install of %s failed (exit %s): %s", name, code, " | ".join(out.strip().splitlines()[-12:])[:1200])
		return _fail("install", refusal(out, _installed()) if code != 0 else "failed", updates._first_error(out), name=name)
	return {"kind": "install", "ok": True, "error": "", "name": name, "version": have[0], "extras": extras, "time": int(time.time())}


def _install_ours(name, confirm, shown, openpli=False):
	"""A plugin from our signed feed: the updater's private settings (our feed only, signatures checked),
	new packages only, and everything it installs is held afterwards. openpli: from OpenPLi's plugins
	built by us (our feed's plugin folders, same signing rules), with its translations when there are."""
	conf = updates.PLUGINS_PRIVATE if openpli else updates.PRIVATE
	po = name + "-po"
	also = [po] if openpli and po in _load_index()["po"] else []
	reason, end = updates.readiness()
	if reason:
		return _fail("install", reason, name=name)
	_set(stage="connect")
	cafile = updates.feed_ca()
	reason = updates.probe(end[0], end[1], cafile) if cafile else "unsigned"
	if reason:
		return _fail("install", reason, name=name)
	try:
		updates.make_private_conf(conf, plugins=openpli)
	except OSError:
		return _fail("install", "failed", name=name)
	_set(stage="list")
	code, out = updates._opkg(["update"], updates.TIMEOUTS["update"], conf)
	if code != 0:
		return _fail("install", updates.classify(out), updates._first_error(out), name=name)
	_set(stage="trial")
	code, out = updates._opkg(["install", "--noaction", name] + also, TIMEOUTS["trial"], conf)
	if code != 0:
		return _fail("install", refusal(out, _installed()), updates._first_error(out), name=name)
	extras, error = trial_plan(out, name, also)
	if error:
		return _fail("install", error, updates._first_error(out), name=name)
	feed = OPENPLI if openpli else 0
	if not confirm:
		return {"kind": "plan", "ok": True, "error": "", "name": name, "feed": feed, "extras": extras, "time": int(time.time())}
	if extras != sorted(shown):
		return _fail("install", "changed", name=name, extras=extras)
	_set(stage="install")
	log.info("installing %s from our %s%s", name, "plugin feed" if openpli else "feed",
		(" with " + ", ".join(extras)) if extras else "")
	code, out = updates._opkg(["install", name] + also, TIMEOUTS["install"], conf)
	updates.rehold([name] + also + extras, conf)   # installed ones only: a user feed may never replace them
	have = _installed().get(name)
	if code != 0 or not have:
		return _fail("install", updates.classify(out) if code != 0 else "failed", updates._first_error(out), name=name)
	_note_store_ours(name, True)
	_note_extras(name, also + extras)
	return {"kind": "install", "ok": True, "error": "", "name": name, "version": have[0], "extras": extras, "time": int(time.time())}


PLUGINS_ROOT = "/usr/lib/enigma2/python/Plugins/"


def compiled_leftovers(listing, root=PLUGINS_ROOT):
	"""From "opkg files" of a removed plugin: (files, folders). files: the compiled copies Enigma2 made of
	its Python files (x.pyc beside x.py, __pycache__/x.*.pyc), which opkg does not remove, so the plugin
	would still load after a restart (found on the Trio, 8 Dec). folders: its folders, deepest first, to
	remove when empty (also the folders of its other files, such as an empty locale folder after its
	translations went: Trio, 12 Dec). Only below Enigma2's Plugins folder; compiled copies only for .py
	files the package listed."""
	files, folders = [], set()
	for line in listing.splitlines():
		path = line.strip()
		if not path.startswith(root) or "/../" in path or "/./" in path:
			continue
		if not path.endswith(".py"):
			folder = os.path.dirname(path)
			while folder.startswith(root) and len(folder) > len(root.rstrip("/")):
				folders.add(folder)
				folder = os.path.dirname(folder)
			continue
		folder, base = os.path.split(path)
		stem = base[:-3]
		files.append(path + "c")
		files.append("%s/__pycache__/%s.*.pyc" % (folder, stem))
		while folder.startswith(root) and len(folder) > len(root.rstrip("/")):
			folders.add(folder + "/__pycache__")
			folders.add(folder)
			folder = os.path.dirname(folder)
	return files, sorted(folders, key=lambda f: (-f.count("/"), f))


def remove_compiled(listing):
	import glob
	files, folders = compiled_leftovers(listing)
	for pattern in files:
		for path in glob.glob(pattern) if "*" in pattern else [pattern]:
			try:
				os.remove(path)
			except OSError:
				pass
	for folder in folders:
		try:
			os.rmdir(folder)   # only when empty
		except OSError:
			pass


def run_remove(name):
	have = _installed().get(name)
	if not have:
		return _fail("remove", "notInstalled", name, name=name)
	conf = make_user_conf()
	_set(stage="remove")
	log.info("removing %s", name)
	# its translations (installed with it from OpenPLi's plugins, held) need it: removed in the same
	# command, or opkg refuses (found on the Trio, 12 Dec)
	together = [n for n in extras_of(name) if n == name + "-po" and n in _installed()]
	listed = ""
	for n in [name] + together:
		listed += updates._opkg(["files", n], TIMEOUTS["remove"], conf)[1] + "\n"
	# a plugin from our feed is held; opkg refuses to remove a held one (this job's settings: the updater's
	# private folder does not exist here)
	lifted = updates.unhold([name] + together, conf)
	# --autoremove: the extra packages it brought go too, unless something else needs them (held system
	# packages are locked, never removed; dry run on the Trio, 8 Dec, removed only the plugin and its helper)
	code, out = updates._opkg(["remove", "--autoremove", name] + together, TIMEOUTS["remove"], conf)
	updates.rehold(lifted, conf)
	if code != 0 or _installed().get(name):
		return _fail("remove", updates.classify(out) if code != 0 else "failed", updates._first_error(out), name=name)
	remove_compiled(listed)
	if name in store_ours():
		_note_store_ours(name, False)
	_remove_extras(name, conf)
	return {"kind": "remove", "ok": True, "error": "", "name": name, "time": int(time.time())}


def _remove_extras(name, conf):
	"""The packages the Store installed with name (EXTRAS_FILE), one by one, after name is gone: opkg
	refuses one that something else still needs, and that one stays (no error shown). The image's own
	packages are never in the list (the trial installs new packages only)."""
	recorded = extras_of(name)
	if not recorded:
		return
	_note_extras(name, [])
	extras = [n for n in recorded if n in _installed()]
	if not extras:
		return
	others = set(n for k, v in _read_json(EXTRAS_FILE, {}).items() if isinstance(v, list) for n in v)
	lifted = updates.unhold([n for n in extras if n not in others], conf)
	for n in extras:
		if n in others:
			continue   # another plugin from the Store brought it too
		code, out = updates._opkg(["remove", n], TIMEOUTS["remove"], conf)
		log.info("extra %s %s", n, "removed" if code == 0 and n not in _installed() else "kept")
	updates.rehold(lifted, conf)


def _work(kind, args):
	try:
		if kind in ("fetch", "index"):
			result = run_fetch(kind)
		elif kind == "install":
			result = run_install(*args)
		else:
			result = run_remove(*args)
	except Exception:
		log.exception("%s failed", kind)
		result = {"kind": kind, "ok": False, "error": "failed", "time": int(time.time())}
	finally:
		shutil.rmtree(WORK, ignore_errors=True)
		shutil.rmtree(updates.PRIVATE, ignore_errors=True)
		shutil.rmtree(updates.PLUGINS_PRIVATE, ignore_errors=True)
		with updates._lock:
			if updates._state["job"] == "store":
				updates._state.update(job="", storeJob="")
	_set(stage="", result=result, job="")


# --- requests -----------------------------------------------------------------------------------------

def supported():
	return updates.user_feeds_possible()


def status(msg=None):
	with _lock:
		job, stage, result, target = _state["job"], _state["stage"], _state["result"], _state["target"]
	return {"supported": supported(), "feeds": [dict(f, http=f["url"].startswith("http://")) for f in load_feeds()],
		"max": MAX_FEEDS, "job": job, "stage": stage, "result": result, "target": target, "indexTime": _load_index()["time"],
		"openpli": len(_load_index()["openpli"])}


def _start(kind, args=(), target=""):
	if not supported():
		return {"error": "notSupported"}
	with updates._lock:   # one opkg job at a time, shared with Software update and the store
		if updates._state["blocked"]:
			return {"error": updates._state["blocked"]}
		if updates._state["job"]:
			return {"error": "busy"}
		updates._state.update(job="store", storeJob="plugin" + kind.capitalize())
	with _lock:
		_state.update(job=kind, stage="start", result=None, target=target)
		_state["seq"] += 1
	log.info("%s started %s", kind, target)
	threading.Thread(target=_work, args=(kind, args), name="nonameos-plugins-" + kind, daemon=True).start()
	_poll()
	return {"started": True}


def plugins_list(msg):
	if not supported():
		return {"error": "notSupported"}
	feeds = load_feeds()
	index = _load_index()
	if _index_stale(feeds) and not _state["job"]:
		_start("index")   # someone ran "opkg update": rebuilt in the background, the old index shown meanwhile
	section = msg.get("section", "")
	return search(index["galiton"], index["user"], feeds, _installed(), msg.get("query", ""),
		section if isinstance(section, str) else "", msg.get("page", 0) if isinstance(msg.get("page", 0), int) else 0,
		store_ours(), _installed_titles(), index["openpli"], _catalog_texts())


def _catalog_texts():
	try:
		from . import store
		return store.plugin_texts()
	except Exception:
		log.exception("Store texts not read")
		return {}


def feed_add(msg):
	if not supported():
		return {"error": "notSupported"}
	url = check_url(msg.get("url"))
	if not url:
		return {"error": "badUrl"}
	with _lock:
		feeds = load_feeds()
		if any(f["url"] == url for f in feeds):
			return {"error": "exists"}
		if len(feeds) >= MAX_FEEDS:
			return {"error": "tooMany"}
		fid = max([f["id"] for f in feeds] + [0]) + 1
		feeds.append({"id": fid, "url": url, "on": True, "ask": True, "checked": 0, "error": "", "count": 0})
		save_feeds(feeds)
		_state["seq"] += 1
	log.info("feed %d added: %s", fid, url)
	_poll()
	return {"feed": fid}


def feed_set(msg):
	if not supported():
		return {"error": "notSupported"}
	with _lock:
		feeds = load_feeds()
		f = next((f for f in feeds if f["id"] == msg.get("feed")), None)
		if not f:
			return {"error": "notFound"}
		for key in ("on", "ask"):
			if isinstance(msg.get(key), bool):
				f[key] = msg[key]
		save_feeds(feeds)
		_state["seq"] += 1
	_poll()
	return {"ok": True}


def feed_remove(msg):
	if not supported():
		return {"error": "notSupported"}
	with _lock:
		feeds = load_feeds()
		left = [f for f in feeds if f["id"] != msg.get("feed")]
		if len(left) == len(feeds):
			return {"error": "notFound"}
		save_feeds(left)
		_state["seq"] += 1
	log.info("feed %s removed", msg.get("feed"))
	_poll()
	return {"ok": True}


def check(msg):
	return _start("fetch")


def install(msg):
	feed, name = msg.get("feed"), msg.get("name")
	shown = msg.get("extras", [])
	if not isinstance(feed, int) or not isinstance(name, str) or not plugin_index.NAME_OK.match(name):
		return {"error": "badName"}
	if not isinstance(shown, list) or not all(isinstance(n, str) for n in shown):
		return {"error": "badName"}
	if not _find(feed, name):   # only a package the index lists for that feed (never keys or lines)
		return {"error": "notListed"}
	if feed > 0 and not any(f["id"] == feed and f["on"] for f in load_feeds()):
		return {"error": "feedOff"}
	return _start("install", (feed, name, msg.get("confirm") is True, shown), name)


def remove(msg):
	name = msg.get("name")
	if not isinstance(name, str) or not plugin_index.NAME_OK.match(name):
		return {"error": "badName"}
	if updates.held([name]) and name not in store_ours():
		return {"error": "system"}   # part of the image (also when our feed lists it): never removed here
	if not _listed(name):   # only what the Store shows (any package of the user's feeds now, owner 12 Dec)
		return {"error": "notListed"}
	return _start("remove", (name,), name)


# --- nightly check and events ------------------------------------------------------------------------

def _nightly():
	"""Once a night after NIGHTLY: every feed that is on, unless a recording runs or a job is busy
	(then the next night). A failed feed is not tried again before then."""
	try:
		if not supported() or not any(f["on"] for f in load_feeds()):
			return
		now = time.time()
		slot = iptv_daily.last_slot(now, NIGHTLY)
		data = _read_json(os.path.join(DATA, "nightly.json"), {})
		if now < iptv_daily.SANE_CLOCK or (isinstance(data, dict) and data.get("slot", 0) >= slot):
			return
		if updates._recording() or updates._state["job"]:
			return
		_write_json(os.path.join(DATA, "nightly.json"), {"slot": slot})
		_start("fetch")
	except Exception:
		log.exception("nightly check")
	finally:
		if _night_timer is not None:
			_night_timer.start(CHECK_EVERY_MS, True)


def _poll():
	global _sent_seq
	with _lock:
		seq, busy = _state["seq"], bool(_state["job"])
	if seq != _sent_seq and _broadcast:
		_sent_seq = seq
		_broadcast({"type": "event", "event": "plugins", "plugins": status()})
	if _timer is not None and busy:
		_timer.start(POLL_MS, True)


def start(broadcast):
	global _broadcast, _timer, _night_timer
	from enigma import eTimer
	_broadcast = broadcast
	_timer = eTimer()
	_timer.callback.append(_poll)
	_night_timer = eTimer()
	_night_timer.callback.append(_nightly)
	_night_timer.start(CHECK_EVERY_MS, True)


def register(handlers):
	handlers.update({"pluginsStatus": status, "pluginsList": plugins_list, "pluginsFeedAdd": feed_add,
		"pluginsFeedSet": feed_set, "pluginsFeedRemove": feed_remove, "pluginsCheck": check,
		"pluginsInstall": install, "pluginsRemove": remove})
