# NoNameOS bridge: box information for Settings -> About -> Receiver. Read-only.
# Model and image come from Enigma2's own /usr/lib/enigma.info (read once); memory, storage,
# network, tuners and uptime are read on each request (the UI asks once when Settings opens).
# Addresses are returned to the signed-in UI only and never logged.
import os
import socket
import struct

from . import api
from .log import get_logger

log = get_logger("boxinfo")

INFO_FILE = "/usr/lib/enigma.info"
INFO_KEYS = ("displaybrand", "displaymodel", "displaydistro", "imgversion", "compiledate", "imagebuild",
             "imgrevision", "kernel", "socfamily", "python", "oe")
_static = None


def _enigma_info():
	global _static
	if _static is None:
		_static = {}
		try:
			with open(INFO_FILE) as f:
				for line in f:
					k, _, v = line.strip().partition("=")
					if k in INFO_KEYS:
						_static[k] = v.strip().strip("'\"")
		except OSError:
			pass
		try:
			with open("/proc/cpuinfo") as f:
				_static["cores"] = sum(1 for l in f if l.startswith("processor"))
		except OSError:
			pass
	return dict(_static)


def _memory():
	values = {}
	try:
		with open("/proc/meminfo") as f:
			for line in f:
				k, _, v = line.partition(":")
				if k in ("MemTotal", "MemAvailable"):
					values[k] = int(v.split()[0]) * 1024
	except (OSError, ValueError):
		return None
	return {"total": values.get("MemTotal"), "available": values.get("MemAvailable")}


def _devices(partitions_file):
	"""Names of the drives and partitions the box has now ("sda1"), or None when they cannot be read."""
	try:
		with open(partitions_file) as f:
			rows = [line.split() for line in f]
	except OSError:
		return None
	return set(row[3] for row in rows if len(row) == 4 and row[0].isdigit())


def _local_media(mounts_file, partitions_file="/proc/partitions"):
	"""Mount points under /media that sit on a drive of the box (their source is a /dev/ device: USB
	stick, hard disk, card). Network shares (//server/share, host:/path, autofs maps, sshfs) are left
	out: asking a share that stopped answering for its size can wait very long, and this runs in
	Enigma2's main loop (owner, Box health review 26 Nov). The last mount on a point is the one seen.
	A pulled drive whose mount stayed (a file was open on it) is left out too: its device is gone."""
	sources = {}
	try:
		with open(mounts_file) as f:
			for line in f:
				fields = line.split()
				if len(fields) > 1 and fields[1].startswith("/media/"):
					sources[fields[1]] = fields[0]
	except OSError:
		return []
	present = _devices(partitions_file)
	return sorted(point for point, source in sources.items() if source.startswith("/dev/")
		and (present is None or os.path.basename(os.path.realpath(source)) in present))


def _storage(mounts_file="/proc/mounts", statvfs=None, partitions_file="/proc/partitions"):
	statvfs = statvfs or os.statvfs   # looked up here: Windows (tests) has none
	items = []
	for m in ["/"] + _local_media(mounts_file, partitions_file):
		try:
			st = statvfs(m)
		except OSError:
			continue
		if st.f_blocks:
			items.append({"mount": m, "total": st.f_blocks * st.f_frsize, "free": st.f_bavail * st.f_frsize})
	return items


def _ipv4(name):
	try:
		import fcntl
		s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
		try:
			packed = fcntl.ioctl(s.fileno(), 0x8915, struct.pack("256s", name[:15].encode()))  # SIOCGIFADDR
		finally:
			s.close()
		return socket.inet_ntoa(packed[20:24])
	except Exception:
		return ""


def _carrier(base):
	"""True when a cable is plugged in and the link is up (reading fails while the port is down)."""
	try:
		with open(base + "/carrier") as f:
			return f.read().strip() == "1"
	except (OSError, ValueError):
		return False


def _network(root="/sys/class/net", ipv4=None):
	"""[{ name, wifi, ip, mac, cable }]; cable: the link is up (setup wizard's Network step)."""
	ipv4 = ipv4 or _ipv4
	items = []
	try:
		names = sorted(os.listdir(root))
	except OSError:
		return items
	for name in names:
		if name == "lo":
			continue
		base = root + "/" + name
		try:
			with open(base + "/address") as f:
				mac = f.read().strip()
		except OSError:
			mac = ""
		ip = ipv4(name)
		if not ip and not mac:
			continue
		items.append({"name": name, "wifi": os.path.isdir(base + "/wireless"), "ip": ip, "mac": mac,
			"cable": _carrier(base)})
	return items


def _tuners():
	try:
		from Components.NimManager import nimmanager
		return [{"slot": chr(ord("A") + n.slot), "name": n.friendly_full_description} for n in nimmanager.nim_slots]
	except Exception:
		return []


def _uptime():
	try:
		with open("/proc/uptime") as f:
			return int(float(f.read().split()[0]))
	except (OSError, ValueError):
		return None


def _multiboot():
	"""True when Enigma2 found image slots on this box (its own "Multiboot image selector" works then)."""
	try:
		from Components.SystemInfo import BoxInfo
		return bool(BoxInfo.getItem("canMultiBoot"))
	except Exception:
		return False


def box_info(msg):
	reply = _enigma_info()
	reply.update({"memory": _memory(), "storage": _storage(), "network": _network(),
	              "tuners": _tuners(), "uptime": _uptime(), "multiboot": _multiboot()})
	log.info("box info: %d disks, %d network, %d tuners", len(reply["storage"]), len(reply["network"]), len(reply["tuners"]))
	return reply


# Setup wizard step 3 (Dish), read-only: what each tuner is set up for. Changing it happens in
# Enigma2's own tuner screen (handover "tuners").
# { tuners: [{ slot, name, kind ("satellite"/"cable"/"terrestrial"/"other"), mode, sats: [{ pos, name }], satCount, follows }] }
# mode: Enigma2's config mode ("simple", "advanced", "nothing"...; "" when unknown).
# No satellites: not set up. Enigma2's own entries "automatic" and "nothing connected" (3600, 3601) are no satellite:
# it sets up nothing for them. follows: it hangs on another tuner's motor, for which Enigma2 lists no satellites.
MAX_SATS = 12


def _kind(nim):
	for kind, name in (("satellite", "DVB-S"), ("cable", "DVB-C"), ("terrestrial", "DVB-T")):
		try:
			if nim.isCompatible(name):
				return kind
		except Exception:
			pass
	return "other"


def _sat_setup(nimmanager, nim):
	cfg = nimmanager.getNimConfig(nim.slot)
	cfg = getattr(cfg, "dvbs", cfg)   # newer images keep satellite settings one level down
	mode = str(cfg.configMode.value) if hasattr(cfg, "configMode") else ""
	sats, follows = [], mode == "satposdepends"
	if mode == "advanced":
		try:
			follows = int(cfg.advanced.sat[3607].lnb.value) != 0
		except (AttributeError, KeyError, ValueError):
			pass
	if mode not in ("nothing", ""):
		from .control import orbital
		sats = [{"pos": orbital(s[0]), "name": s[1]} for s in nimmanager.getSatListForNim(nim.slot)]
	return mode, sats, follows


def tuner_setup(msg):
	from Components.NimManager import nimmanager
	items = []
	for nim in nimmanager.nim_slots:
		if getattr(nim, "empty", False):
			continue
		kind = _kind(nim)
		mode, sats, follows = "", [], False
		try:
			if kind == "satellite":
				mode, sats, follows = _sat_setup(nimmanager, nim)
		except Exception:
			log.exception("tuner %d: setup not readable", nim.slot)
		items.append({"slot": chr(ord("A") + nim.slot), "name": nim.friendly_full_description, "kind": kind,
			"mode": mode, "sats": sats[:MAX_SATS], "satCount": len(sats), "follows": follows})
	log.info("tuner setup: %d tuners, %d with satellites", len(items), sum(1 for t in items if t["satCount"]))
	return {"tuners": items}


api.HANDLERS.update({"boxInfo": box_info, "tunerSetup": tuner_setup})
