# NoNameOS bridge: live numbers for the Box health app. Read-only.
# No timer here: each answer is worked out when the UI asks (once a second while the app is on screen,
# never when it is closed). Percentages and speeds are the difference from the previous request.
# Process names come from /proc/<pid>/stat only, NEVER from cmdline: a command line can carry an IPTV
# address with the user's login. Logs hold counts and timings only (no names, no addresses).
# Runs in Enigma2's main loop: every read is one small file (about 4 ms per answer on the Zero 4K).
# The process scan (about 140 files, 30 ms on the Zero 4K) runs in a short worker thread instead; the
# answer carries the last finished scan. The worker only reads /proc files, never Enigma2 objects.
import glob
import os
import threading
import time

from . import api, boxinfo
from .log import get_logger

log = get_logger("health")

PROC = "/proc"
SYS = "/sys"
MAX_PROCS = 512        # processes looked at per scan (a box has about 140)
MAX_ZONES = 8          # temperature sensors
TOP = 5                # busiest processes returned
NAME_LEN = 15          # the kernel's own limit for a process name
STORAGE_EVERY = 10.0   # seconds between disk size checks

_prev = {"cpu": None, "net": None, "procs": None, "storage": None}


def _read(path):
	with open(path) as f:
		return f.read()


def _cpu(root=PROC):
	"""{"cpu": (total, idle), "cpu0": ..., ...} in clock ticks from /proc/stat, or None."""
	ticks = {}
	try:
		for line in _read(root + "/stat").splitlines():
			if not line.startswith("cpu"):
				continue
			parts = line.split()
			nums = [int(x) for x in parts[1:9]]
			if len(nums) < 4:
				continue
			idle = nums[3] + (nums[4] if len(nums) > 4 else 0)
			ticks[parts[0]] = (sum(nums), idle)
	except (OSError, ValueError):
		return None
	return ticks or None


def _cores_percent(now, prev):
	"""Busy % per core since the previous reading; None on the first call or when the core count changed."""
	if not now or not prev:
		return None
	names = sorted((k for k in now if k != "cpu"), key=lambda k: int(k[3:]) if k[3:].isdigit() else 0)
	if not names or any(k not in prev for k in names):
		return None
	out = []
	for k in names:
		total = now[k][0] - prev[k][0]
		idle = now[k][1] - prev[k][1]
		out.append(0.0 if total <= 0 else round(max(0.0, min(100.0, 100.0 * (total - idle) / total)), 1))
	return out


def _temps(root=SYS):
	"""[{name, c}] from the kernel's thermal zones (the Zero 4K has one: cpu-thermal)."""
	items = []
	for zone in sorted(glob.glob(root + "/class/thermal/thermal_zone*"))[:MAX_ZONES]:
		try:
			c = int(_read(zone + "/temp").strip()) / 1000.0
		except (OSError, ValueError):
			continue
		try:
			name = _read(zone + "/type").strip()[:32]
		except OSError:
			name = ""
		if -40 < c < 150:
			items.append({"name": name, "c": round(c, 1)})
	return items


def _fan(root=PROC):
	"""Fan speed in turns per minute, or None when the box has no fan file."""
	try:
		return int(_read(root + "/stb/fp/fan_speed").split()[0])
	except (OSError, ValueError, IndexError):
		return None


def _memory(root=PROC):
	values = {}
	try:
		for line in _read(root + "/meminfo").splitlines():
			k, _, v = line.partition(":")
			if k in ("MemTotal", "MemAvailable", "Cached", "Buffers"):
				values[k] = int(v.split()[0]) * 1024
	except (OSError, ValueError, IndexError):
		return None
	if "MemTotal" not in values:
		return None
	return {"total": values["MemTotal"], "available": values.get("MemAvailable"),
	        "cached": values.get("Cached", 0) + values.get("Buffers", 0)}


def _net_bytes(root=PROC):
	"""{name: (received, sent)} byte counters from /proc/net/dev, without lo."""
	out = {}
	try:
		lines = _read(root + "/net/dev").splitlines()[2:]
	except OSError:
		return out
	for line in lines:
		name, _, rest = line.partition(":")
		name = name.strip()
		parts = rest.split()
		if not name or name == "lo" or len(parts) < 9:
			continue
		try:
			out[name] = (int(parts[0]), int(parts[8]))
		except ValueError:
			continue
	return out


def _link(name, root=SYS):
	"""Wired or Wi-Fi, link up, speed in Mbit/s (None when the driver does not say). No address."""
	base = root + "/class/net/" + name
	try:
		speed = int(_read(base + "/speed").strip())
	except (OSError, ValueError):
		speed = None
	return {"wifi": os.path.isdir(base + "/wireless"), "cable": boxinfo._carrier(base),
	        "speed": speed if speed and speed > 0 else None}


def _network(now_bytes, prev, seconds, root=SYS):
	"""[{name, wifi, cable, speed, rx, tx}]; rx/tx in bit/s since the previous request (None the first time).
	Ports that are down and never carried anything are left out."""
	items = []
	for name in sorted(now_bytes):
		rx_b, tx_b = now_bytes[name]
		link = _link(name, root)
		if not link["cable"] and not rx_b and not tx_b:
			continue
		rx = tx = None
		if prev and name in prev and seconds > 0:
			rx = max(0, rx_b - prev[name][0]) * 8 / seconds   # a counter reset counts as nothing
			tx = max(0, tx_b - prev[name][1]) * 8 / seconds
			rx, tx = int(rx), int(tx)
		link.update({"name": name, "rx": rx, "tx": tx})
		items.append(link)
	return items


def _clean_name(raw):
	return "".join(ch if ch.isprintable() else "?" for ch in raw)[:NAME_LEN]


def _procs(root=PROC):
	"""{pid: (name, cpu ticks, memory bytes)} from /proc/<pid>/stat only (never cmdline)."""
	try:
		page = os.sysconf("SC_PAGE_SIZE")
	except (ValueError, OSError, AttributeError):
		page = 4096
	out = {}
	try:
		entries = os.listdir(root)
	except OSError:
		return out
	pids = [e for e in entries if e.isdigit()][:MAX_PROCS]
	for pid in pids:
		try:
			raw = _read(root + "/" + pid + "/stat")
		except OSError:
			continue                                  # ended while we looked
		start, end = raw.find("("), raw.rfind(")")    # the name may itself hold spaces or brackets
		if start < 0 or end < start:
			continue
		rest = raw[end + 2:].split()
		try:
			ticks = int(rest[11]) + int(rest[12])     # utime + stime (fields 14 and 15)
			rss = int(rest[21]) * page                # field 24, in pages
		except (IndexError, ValueError):
			continue
		out[pid] = (_clean_name(raw[start + 1:end]), ticks, max(0, rss))
	return out


def _top(now, prev, total_ticks):
	"""Busiest processes since the previous scan: [{name, cpu, memMB}], cpu in % of the whole box."""
	if not prev or total_ticks <= 0:
		return None
	rows = []
	for pid, (name, ticks, rss) in now.items():
		old = prev.get(pid)
		used = ticks - old[1] if old and old[0] == name else 0   # a reused pid starts again
		rows.append((max(0, used), rss, name))
	rows.sort(key=lambda r: (r[0], r[1]), reverse=True)
	return [{"name": name, "cpu": round(min(100.0, 100.0 * used / total_ticks), 1), "memMB": int(round(rss / 1048576.0))}
	        for used, rss, name in rows[:TOP]]


def box_health(msg):
	started = time.monotonic()
	now = started
	reply = {}

	cpu = _cpu(PROC)
	prev_cpu = _prev["cpu"]
	cores = _cores_percent(cpu, prev_cpu[1] if prev_cpu else None)
	_prev["cpu"] = (now, cpu)
	reply["cores"] = cores
	reply["cpu"] = round(sum(cores) / len(cores), 1) if cores else None

	reply["temps"] = _temps(SYS)
	fan = _fan(PROC)
	if fan is not None:
		reply["fan"] = fan
	reply["memory"] = _memory(PROC)

	stored = _prev["storage"]
	if not stored or now - stored[0] >= STORAGE_EVERY:
		stored = (now, boxinfo._storage())
		_prev["storage"] = stored
	reply["storage"] = stored[1]

	net = _net_bytes(PROC)
	prev_net = _prev["net"]
	reply["network"] = _network(net, prev_net[1] if prev_net else None, now - prev_net[0] if prev_net else 0, SYS)
	_prev["net"] = (now, net)

	reply["uptime"] = boxinfo._uptime()

	if msg.get("processes") is True:
		with _scan["lock"]:
			start = not _scan["busy"]
			_scan["busy"] = True
		if start:
			_start(_scan_once)
		with _scan["lock"]:
			reply["processes"] = _scan["top"]

	_timing(time.monotonic() - started, _scan["count"])
	return reply


_scan = {"lock": threading.Lock(), "busy": False, "top": None, "count": 0}


def _scan_once():
	"""Worker: one process scan, then the busiest list for the next answers. Never raises."""
	try:
		cpu = _cpu(PROC)
		total = cpu.get("cpu", (0, 0))[0] if cpu else 0
		procs = _procs(PROC)
		prev = _prev["procs"]
		top = _top(procs, prev[1], total - prev[0]) if prev else None
		_prev["procs"] = (total, procs)
		with _scan["lock"]:
			_scan["top"] = top
			_scan["count"] = len(procs)
	except Exception:
		log.exception("process scan failed")
	finally:
		with _scan["lock"]:
			_scan["busy"] = False


def _start(work):
	threading.Thread(target=work, name="nonameos-health", daemon=True).start()


_stats = {"n": 0, "total": 0.0, "max": 0.0, "procs": 0}
SUMMARY_EVERY = 60


def _timing(seconds, procs):
	"""One log line per 60 answers (about a minute while the app is open): how long the answers took."""
	ms = seconds * 1000.0
	_stats["n"] += 1
	_stats["total"] += ms
	_stats["max"] = max(_stats["max"], ms)
	_stats["procs"] = max(_stats["procs"], procs)
	if _stats["n"] >= SUMMARY_EVERY:
		log.info("box health: %d answers, average %.1f ms, slowest %.1f ms, up to %d processes",
		         _stats["n"], _stats["total"] / _stats["n"], _stats["max"], _stats["procs"])
		_stats.update({"n": 0, "total": 0.0, "max": 0.0, "procs": 0})


api.HANDLERS.update({"boxHealth": box_health})
