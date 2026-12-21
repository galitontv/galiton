# NoNameOS bridge: daily IPTV refresh (DECISIONS "Automatic guide updates", step 2).
# Every account's channel list and guide once a day at a time the user can change; when the box was
# off then, a few minutes after the next start; never while an IPTV channel plays. Only decides WHEN:
# the refresh itself is iptv_api's normal one (same limits, one job at a time, nothing new downloaded).
# The setting lives in daily.json next to the accounts file: {"on": true, "time": "05:00"}.
# Step 3 (Settings > Channels & tuner > Programme guide, guide_settings.py) writes it.
# "Update now" there (asked): every account refreshed before that moment is due at once, even with
# the daily refresh off and in the first minutes after a start.
import json
import os
import time

SETTINGS_FILE = "daily.json"
DEFAULT = {"on": True, "time": "05:00"}
START_DELAY_S = 5 * 60  # "a few minutes after the next start"
RETRY_S = 60 * 60  # a refresh that failed is tried again an hour later
TRIES = 3  # at most this many tries for one daily slot
SANE_CLOCK = 1735689600  # 1 Jan 2025: before the box has the time from the network, do nothing


def parse_time(text):
	"""(hour, minute) from "HH:MM", or None."""
	if not isinstance(text, str) or len(text) != 5 or text[2] != ":":
		return None
	hh, mm = text[:2], text[3:]
	if not (hh.isdigit() and mm.isdigit()):
		return None
	h, m = int(hh), int(mm)
	if h > 23 or m > 59:
		return None
	return h, m


def read_settings(folder):
	"""The daily setting, defaults for anything missing or wrong."""
	out = dict(DEFAULT)
	try:
		with open(os.path.join(folder, SETTINGS_FILE), encoding="utf-8") as handle:
			saved = json.load(handle)
	except (OSError, ValueError):
		return out
	if isinstance(saved, dict):
		if isinstance(saved.get("on"), bool):
			out["on"] = saved["on"]
		if parse_time(saved.get("time")):
			out["time"] = saved["time"]
	return out


def write_settings(folder, on, hhmm):
	"""Saves the daily setting (only the owner's UI asks, guide_settings.py). -> the saved setting."""
	if not isinstance(on, bool) or not parse_time(hhmm):
		raise ValueError("bad daily setting")
	path = os.path.join(folder, SETTINGS_FILE)
	fd = os.open(path + ".new", os.O_CREAT | os.O_WRONLY | os.O_TRUNC, 0o600)
	with os.fdopen(fd, "w") as handle:
		json.dump({"on": on, "time": hhmm}, handle)
	os.replace(path + ".new", path)
	return {"on": on, "time": hhmm}


def last_slot(now, hhmm, localtime=time.localtime, mktime=time.mktime):
	"""The most recent moment at hhmm (local time) not after now, as a timestamp."""
	h, m = parse_time(hhmm) or parse_time(DEFAULT["time"])
	t = localtime(now)
	slot = mktime((t.tm_year, t.tm_mon, t.tm_mday, h, m, 0, 0, 0, -1))
	if slot > now:
		t = localtime(now - 86400)
		slot = mktime((t.tm_year, t.tm_mon, t.tm_mday, h, m, 0, 0, 0, -1))
	return slot


def current_slot(now, settings, uptime_s, asked=0, **clock):
	"""The moment every account must have been refreshed after, or 0 (nothing due).
	asked: when "Update now" was pressed (0: never since the start)."""
	if now < SANE_CLOCK:
		return 0
	slot = 0
	if settings["on"] and uptime_s >= START_DELAY_S:
		slot = last_slot(now, settings["time"], **clock)
	return asked if asked > slot else slot


def due(accounts, now, settings, uptime_s, tries, asked=0, **clock):
	"""The id of the next account to refresh now, or None.
	accounts: [{id, created, refreshed}] (refreshed: last good refresh, None if never).
	tries: {id: (slot, count, last_try)}, kept by the caller between calls."""
	slot = current_slot(now, settings, uptime_s, asked, **clock)
	if not slot:
		return None
	for a in sorted(accounts, key=lambda a: a["id"]):
		last = a.get("refreshed") or a.get("created") or 0
		if last >= slot:
			continue  # refreshed (by hand or by us) or added since the last slot
		got = tries.get(a["id"])
		if got and got[0] == slot and (got[1] >= TRIES or now - got[2] < RETRY_S):
			continue
		return a["id"]
	return None


def note_try(tries, account, now, settings, uptime_s=START_DELAY_S, asked=0, **clock):
	slot = current_slot(now, settings, uptime_s, asked, **clock) or last_slot(now, settings["time"], **clock)
	got = tries.get(account)
	count = got[1] + 1 if got and got[0] == slot else 1
	tries[account] = (slot, count, now)
