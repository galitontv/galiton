# NoNameOS bridge: two small OpenPLi packages that outside plugin installers expect (owner, 22 Dec, after
# a user's report; docs/DECISIONS.md "Basics for outside installers"):
#   python3-compat2  the command "python" (the image has only python3)
#   wget             the full wget (the image has BusyBox's small one)
# SECURITY-CRITICAL (human review): installs software as root without a question. Limits: only these fixed
# names, only from our own signed plugin feed (the Store's private settings, signatures checked), a trial
# run first, and nothing when anything else on the box would change. Once per flash: DONE_FILE lies
# outside /etc/enigma2, so a restored settings backup does not bring it to a new image, and a package the
# user removes later stays removed. Not held, unlike the Store's: opkg refuses "--force-reinstall wget",
# which installers use, on a held package (Trio, 22 Dec).
# Never during a recording or another opkg job; no internet or no right time: tried again later.
import os
import re
import shutil
import threading

from . import updates
from .log import get_logger

log = get_logger("basics")

NAMES = ("python3-compat2", "wget")
PARTS = ("libpcre1",)   # what they may bring along
DONE_FILE = "/etc/nonameos/basics-done"
FIRST_MS = 90 * 1000
AGAIN_MS = 10 * 60 * 1000

_timer = None


def missing():
	have = updates.installed_all(updates._status_text())
	return [n for n in NAMES if n not in have]


def plan_ok(text, names):
	"""True when opkg's trial run installs names, at most with PARTS, and changes nothing else."""
	new = re.findall(r"^Installing (\S+)", text, re.M)
	other = re.findall(r"^(?:Upgrading|Downgrading|Removing) (\S+)", text, re.M)
	return not other and set(names) <= set(new) <= set(names) | set(PARTS)


def install(names):
	"""Installs names; "" when done, else why not (nothing was changed then)."""
	conf = updates.PLUGINS_PRIVATE
	reason, end = updates.readiness()
	cafile = "" if reason else updates.feed_ca()
	reason = reason or (updates.probe(end[0], end[1], cafile) if cafile else "unsigned")
	if reason:
		return reason
	updates.make_private_conf(conf, plugins=True)
	code, out = updates._opkg(["update"], updates.TIMEOUTS["update"], conf)
	if code != 0:
		return updates.classify(out)
	code, out = updates._opkg(["install", "--noaction"] + names, updates.TIMEOUTS["trial"], conf)
	if code != 0 or not plan_ok(out, names):
		return "trial refused: " + updates._first_error(out)
	code, out = updates._opkg(["install"] + names, updates.TIMEOUTS["upgrade"], conf)
	return "" if code == 0 and not missing() else "failed: " + updates._first_error(out)


def _done():
	os.makedirs(os.path.dirname(DONE_FILE), exist_ok=True)
	with open(DONE_FILE, "w") as f:
		f.write("python3-compat2 and wget were offered once (NoNameOS bridge, basics.py)\n")


def _work(names):
	try:
		reason = install(names)
		if reason:
			log.info("not installed now (%s), tried again later: %s", reason, ", ".join(names))
		else:
			_done()
			log.info("installed for outside plugin installers: %s", ", ".join(names))
	except Exception:
		log.exception("basics")
	finally:
		shutil.rmtree(updates.PLUGINS_PRIVATE, ignore_errors=True)
		with updates._lock:
			if updates._state["job"] == "store":
				updates._state.update(job="", storeJob="")


def tick():
	"""True when there is nothing left to do on this box."""
	if os.path.exists(DONE_FILE) or not updates.user_feeds_possible():
		return True
	names = missing()
	if not names:
		_done()
		return True
	if updates.readiness()[0] or updates._recording() or os.path.exists(updates.TEST_FLAG):
		return False
	with updates._lock:   # one opkg job at a time, shared with Software update and the Store
		if updates._state["job"] or updates._state["blocked"] or updates.waits_for_restart(updates._state["result"]):
			return False
		updates._state.update(job="store", storeJob="pluginInstall")   # no restart while it installs
	threading.Thread(target=_work, args=(names,), name="nonameos-basics", daemon=True).start()
	return False


def _tick():
	try:
		if tick():
			return
	except Exception:
		log.exception("basics")
	_timer.start(AGAIN_MS, True)


def start():
	global _timer
	from enigma import eTimer
	_timer = eTimer()
	_timer.callback.append(_tick)
	_timer.start(FIRST_MS, True)
