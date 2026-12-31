# NoNameOS bridge: our own Network page (Settings -> Network; docs/DECISIONS.md "Network page").
# SECURITY-CRITICAL (human review): changes the box's network. Rules:
#  - Enigma2 does the work (Components.Network iNetwork, its Wi-Fi plugin writes the Wi-Fi file); we check
#    the values first. No text from the viewer ever goes through a shell.
#  - A change is a TRIAL: the files from before are kept in BEFORE_DIR, and unless the UI sends networkKeep
#    within KEEP_SECONDS they come back by themselves. The same when the box finds no address, when Enigma2 or
#    the interface stops, or after a power cut (start() finds BEFORE_DIR). So a wrong address cannot lock
#    anyone out.
#  - Enigma2 answers "done" also when a step failed: only the address the box really has counts.
#  - The files from before are deleted only by Keep or once they are back in place. If they could not be put
#    back, no new change starts; networkRestart (and every start) tries again.
#  - Refused while something records or is about to (a network drive or an internet channel would break) and on
#    a box that runs from the network. Going back is never refused.
#  - The Wi-Fi password is never logged (nor printed by Enigma2's plugin while we use it) and never sent back;
#    the Wi-Fi file is readable by root only.
#   networkInfo      any signed-in client, read-only (see network_info)
#   networkSet       { name, dhcp } or { name, dhcp: false, ip, netmask, gateway, dns: [1 or 2] }
#   networkJoin      { name, ssid, password ("" = open network), hidden }
#   networkKeep, networkUndo, networkRestart, networkCheck, networkScan { name }: UI owner only (server.py)
# Every step sends the event "networkChanged"; the UI then asks networkInfo again.
import contextlib
import copy
import io
import ipaddress
import os
import re
import shutil
import socket
import struct
from time import monotonic

from enigma import eTimer

from . import api, boxinfo
from .log import get_logger

log = get_logger("network")

INTERFACES = "/etc/network/interfaces"
RESOLV = "/etc/resolv.conf"
ROUTES = "/proc/net/route"
SIGNAL = "/proc/net/wireless"
NEIGHBOURS = "/proc/net/arp"
SYS_NET = "/sys/class/net"
WIFI_FILE = "/etc/wpa_supplicant.%s.conf"   # Wlan.py getWlanConfigName
BCM_FILE = "/etc/wl.conf.%s"                # Wlan.py getWlConfName (Broadcom Wi-Fi inside some boxes)
BEFORE_DIR = "/etc/enigma2/nonameos/network-before"
KEEP_SECONDS = 30
STEP_LIMIT_S = 100   # the box asks the router for an address for a minute at most
PROBE_LIMIT_S = 10   # asking whether somebody has an address
SCAN_LIMIT_S = 25
ROUTER_TRIES = 4
ONLINE_TRIES = 5     # after a restart the address may come a little later: looked at every 2 s
CHECK_HOST = "feed.galiton.tv"   # the update server, asked by the box anyway
MAX_NETWORKS = 40

_state = {"phase": "idle", "until": 0, "name": "", "router": None, "last": None}
_check = {"running": False, "steps": None}
_scan = {"running": False, "networks": None, "failed": False}
_old = {"ifaces": None}
_turn = [0]   # goes up with every new step: an answer from an earlier one is ignored
_timer = None
_scan_timer = None
_consoles = []
_broadcast = None


def _net():
	from Components.Network import iNetwork
	return iNetwork


def _console():
	from Components.Console import Console
	console = Console()
	_consoles[:] = [c for c in _consoles if c.appContainers][-8:] + [console]
	return console


def _changed():
	if _broadcast:
		_broadcast({"type": "event", "event": "networkChanged"})


def _read(path):
	try:
		with open(path, errors="replace") as f:
			return f.read()
	except OSError:
		return ""


# ---- What the box has now ----

def parse_interfaces(text):
	"""{ name: { auto, dhcp, dns: [..] } } from /etc/network/interfaces."""
	found, auto, current = {}, set(), None
	for line in text.splitlines():
		words = line.split()
		if not words or words[0].startswith("#"):
			continue
		if words[0] == "auto":
			auto.update(words[1:])
		elif words[0] == "iface" and len(words) >= 4:
			current = found.setdefault(words[1], {"dhcp": words[3] == "dhcp", "dns": []})
		elif current is not None and words[0] == "dns-nameservers":
			current["dns"] = words[1:]
	for name, entry in found.items():
		entry["auto"] = name in auto
	return found


def parse_routes(text):
	"""{ name: router } of the default routes in /proc/net/route."""
	routers = {}
	for line in text.splitlines()[1:]:
		words = line.split()
		if len(words) > 3 and words[1] == "00000000" and words[2] != "00000000":
			routers.setdefault(words[0], socket.inet_ntoa(struct.pack("<L", int(words[2], 16))))
	return routers


def parse_nameservers(text):
	return re.findall(r"(?m)^\s*nameserver\s+(\d+\.\d+\.\d+\.\d+)\s*$", text)


def answered_here(text, address):
	"""True when a device in the house has this address (/proc/net/arp after a ping): many PCs ignore a ping,
	but every device must answer the question who has an address."""
	for line in text.splitlines()[1:]:
		words = line.split()
		if len(words) > 3 and words[0] == address:
			return int(words[2], 16) & 2 != 0 and words[3] != "00:00:00:00:00:00"
	return False


def parse_signal(text):
	"""{ name: bars 0 to 4 } from /proc/net/wireless."""
	bars = {}
	for line in text.splitlines():
		m = re.match(r"\s*([\w.-]+):\s+\S+\s+([\d.]+)\s+(-?[\d.]+)", line)
		if m:
			bars[m.group(1)] = _bars(float(m.group(3)))
	return bars


def _bars(dbm):
	if dbm >= 0:   # some drivers write 0 to 100 instead of dBm
		dbm = dbm / 2 - 100
	return 4 if dbm >= -55 else 3 if dbm >= -65 else 2 if dbm >= -75 else 1 if dbm >= -85 else 0


def _netmask(name):
	try:
		import fcntl
		s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
		try:
			packed = fcntl.ioctl(s.fileno(), 0x891b, struct.pack("256s", name[:15].encode()))  # SIOCGIFNETMASK
		finally:
			s.close()
		return socket.inet_ntoa(packed[20:24])
	except Exception:
		return ""


def _real(name):
	"""A socket or a Wi-Fi adapter, not a VPN or another adapter that is only software."""
	base = "%s/%s" % (SYS_NET, name)
	return os.path.isdir(base + "/wireless") or os.path.isdir(base + "/phy80211") \
		or os.path.exists(base + "/device") or re.match(r"eth\d$", name) is not None


def _wifi_name(name):
	"""The Wi-Fi network this adapter is set up for."""
	m = re.search(r'(?m)^\s*ssid="(.*)"\s*$', _read(WIFI_FILE % name)) or re.search(r"(?m)^ssid=(.*)$", _read(BCM_FILE % name))
	return m.group(1) if m and m.group(1) != "any" else ""


def _adapters():
	config, routers = parse_interfaces(_read(INTERFACES)), parse_routes(_read(ROUTES))
	signal, servers = parse_signal(_read(SIGNAL)), parse_nameservers(_read(RESOLV))
	items = []
	for port in boxinfo._network():
		name = port["name"]
		if not _real(name):
			continue
		entry = config.get(name, {"dhcp": True, "auto": False, "dns": []})
		item = dict(port, on=entry["auto"], dhcp=entry["dhcp"], netmask=_netmask(name) if port["ip"] else "",
			gateway=routers.get(name, ""), dns=entry["dns"] or (servers if port["ip"] else []))
		if port["wifi"]:
			item.update(ssid=_wifi_name(name), bars=signal.get(name, 0))
		items.append(item)
	return items


def network_info(msg):
	"""{ adapters: [{ name, wifi, ip, mac, cable, on, dhcp, netmask, gateway, dns, ssid, bars }], phase ("idle",
	"changing", "trial", "back", "restarting"), left (seconds), name, router (true/false/null: it answered
	during the trial; the seconds and Keep start after that), last: { result ("kept", "back", "refused",
	"restarted", "stuck": the old files could not be put back), why, online }, check, wifi }"""
	return {"adapters": _adapters(), "phase": _state["phase"], "name": _state["name"], "router": _state["router"],
		"left": max(0, int(round(_state["until"] - monotonic()))) if _state["phase"] == "trial" else 0,
		"last": _state["last"], "check": dict(_check), "wifi": dict(_scan)}


# ---- Checking what the viewer typed ----

def _address(text):
	try:
		return ipaddress.IPv4Address(text) if isinstance(text, str) else None
	except ValueError:
		return None


def check_fixed(msg):
	"""(values, None) or (None, which field is wrong): "ip", "netmask", "gateway", "dns"."""
	ip, mask, gateway = (_address(msg.get(k)) for k in ("ip", "netmask", "gateway"))
	if ip is None or ip.is_loopback or ip.is_multicast or ip.is_reserved or ip.is_unspecified:
		return None, "ip"
	bits = bin(int(mask))[2:].zfill(32) if mask is not None else ""
	if not bits or "01" in bits or not 8 <= bits.count("1") <= 30:
		return None, "netmask"
	home = ipaddress.IPv4Network((int(ip), bits.count("1")), strict=False)
	if ip in (home.network_address, home.broadcast_address):
		return None, "ip"
	if gateway is None or gateway not in home or gateway in (ip, home.network_address, home.broadcast_address):
		return None, "gateway"
	servers = msg.get("dns")
	servers = [_address(s) for s in servers if s] if isinstance(servers, list) else []
	if not 1 <= len(servers) <= 2 or any(s is None or s.is_unspecified or s.is_multicast for s in servers):
		return None, "dns"
	return {"ip": ip, "netmask": mask, "gateway": gateway, "dns": servers}, None


def check_wifi(msg, inside=False):
	"""None, or which field is wrong: "ssid", "password". inside: the box's own Broadcom Wi-Fi, whose start
	line goes through a shell in Enigma2: characters with a meaning there are refused."""
	ssid, password = msg.get("ssid"), msg.get("password")
	if not isinstance(ssid, str) or not 1 <= len(ssid.encode("utf-8", "replace")) <= 32 or not ssid.isprintable():
		return "ssid"
	if not isinstance(password, str) or (password and not (8 <= len(password) <= 63 and re.fullmatch(r"[ -~]+", password))):
		return "password"
	if inside and re.search(r'["$`\\]', ssid):
		return "ssid"
	if inside and re.search(r'["$`\\]', password):
		return "password"
	return None


def _numbers(address):
	return list(address.packed)


# ---- The trial ----

def _wait(seconds, then):
	global _timer
	if _timer is not None:
		_timer.stop()
	_timer = eTimer()
	_timer.callback.append(then)
	_timer.start(int(seconds * 1000), True)


def _step(phase):
	_turn[0] += 1
	_state["phase"] = phase
	return _turn[0]


def _finish(result, why="", **more):
	_step("idle")
	if _timer is not None:
		_timer.stop()
	_old["ifaces"] = None
	_state.update(until=0, router=None, last=dict({"result": result, "why": why}, **more))
	log.info("network: %s %s %s", result, why, more or "")
	_changed()


def _save_before(name):
	"""The files as they are now; the folder gets its name last, so a half-written one never counts."""
	part = BEFORE_DIR + ".part"
	shutil.rmtree(part, ignore_errors=True)
	os.makedirs(part, 0o700)
	os.chmod(part, 0o700)
	for path in [INTERFACES] + [p % name for p in (WIFI_FILE, BCM_FILE)]:
		if os.path.exists(path):
			shutil.copy2(path, os.path.join(part, os.path.basename(path)))
	with open(os.path.join(part, "adapter"), "w") as f:
		f.write(name)
	shutil.rmtree(BEFORE_DIR, ignore_errors=True)
	os.rename(part, BEFORE_DIR)
	os.sync()


def _put_back():
	"""The files from before; a Wi-Fi file that did not exist then goes away."""
	name = _read(os.path.join(BEFORE_DIR, "adapter")).strip()
	for path in [INTERFACES] + ([p % name for p in (WIFI_FILE, BCM_FILE)] if name else []):
		kept = os.path.join(BEFORE_DIR, os.path.basename(path))
		if os.path.exists(kept):
			shutil.copy2(kept, path + ".new")
			os.replace(path + ".new", path)
		elif path != INTERFACES and os.path.exists(path):
			os.remove(path)
	os.sync()


def _forget_before():
	"""The change stays. Renamed first (start() deletes a .part): half a deletion must never undo it later.
	Raises OSError when the disk refuses."""
	part = BEFORE_DIR + ".part"
	shutil.rmtree(part, ignore_errors=True)
	if os.path.isdir(BEFORE_DIR):
		os.rename(BEFORE_DIR, part)
		os.sync()
		shutil.rmtree(part, ignore_errors=True)


def _recording():
	""" "recording", "recording soon" (within 6 minutes, longer than any trial) or None."""
	from .power import _recording_reason
	return _recording_reason() or None


def _refused():
	"""Why the network cannot be changed now, or None."""
	if _state["phase"] != "idle":
		return "busy"
	if _net().onRemoteRootFS():
		return "network box"
	if os.path.isdir(BEFORE_DIR):
		return "unfinished"
	return _recording()


def _online():
	return any(a["ip"] for a in _adapters())


def _when_online(turn, then, tries=ONLINE_TRIES):
	"""then(True) once the box has an address, then(False) when it still has none after some seconds."""
	if _turn[0] != turn:
		return
	online = _online()
	if online or tries <= 0:
		then(online)
	else:
		_wait(2, lambda: _when_online(turn, then, tries - 1))


def _forget_check():
	"""The last check says nothing about a changed network; a running one is ignored when it answers."""
	_check.update(running=False, steps=None)


def _begin(name, values, wifi=None):
	net = _net()
	net.getInterfaces()
	if name not in net.ifaces:
		return {"error": "adapter"}
	try:
		_save_before(name)
	except OSError:
		log.exception("could not keep the network files from before, nothing changed")
		return {"error": "not saved"}
	_old["ifaces"] = copy.deepcopy(net.ifaces)
	turn = _step("changing")
	_state.update(name=name, router=None, last=None)
	_forget_check()
	_wait(STEP_LIMIT_S, lambda: _undo("no answer from the box"))
	# One way to the network at a time, as Enigma2's own screen offers: a second one without a cable would
	# also hold up every start of the box for a minute
	others = [n for n in net.ifaces if n != name and _real(n) and net.ifaces[n].get("up")]
	if net.ifaces[name].get("up"):
		others = []
	log.info("network: trying %s on %s%s%s", "a fixed address" if values else "an automatic address", name,
		", Wi-Fi" if wifi else "", ", off: " + " ".join(others) if others else "")

	def write(ok):
		if _turn[0] != turn:
			return
		try:
			_write(name, values, wifi, others)
		except Exception:
			log.exception("could not write the network settings")
			_undo("not saved")
			return
		net.activateInterface(name, tried)

	def tried(ok):
		if _turn[0] == turn:
			_on_trial(values)

	net.deactivateInterface(others + [name], write)
	_changed()
	return {"ok": True}


def _write(name, values, wifi, others):
	net = _net()
	for other in others:
		net.setAdapterAttribute(other, "up", False)
	iface = net.ifaces[name]
	iface.update(up=True, dhcp=values is None)
	iface.pop("dns-nameservers", None)
	if values:
		iface.update({"ip": _numbers(values["ip"]), "netmask": _numbers(values["netmask"]),
			"gateway": _numbers(values["gateway"]), "dns-nameservers": [_numbers(s) for s in values["dns"]]})
	if wifi:
		_write_wifi(name, wifi)
	# A VPN adapter in the list would be written as if it were a socket of the box
	everything = net.ifaces
	net.ifaces = {n: i for n, i in everything.items() if _real(n)}
	try:
		net.writeNetworkConfig()
	finally:
		net.ifaces = everything
	os.sync()


def _write_wifi(name, wifi):
	"""Enigma2's own Wi-Fi plugin writes its file and the start lines. Its fields are not saved (NoSave) and
	the password leaves them at once. What it prints is dropped (for the Wi-Fi inside some boxes it prints the
	password), and of an error only the kind is told: its text could hold the password."""
	from Components.config import config
	from Plugins.SystemPlugins.WirelessLan.Wlan import wpaSupplicant
	from Plugins.SystemPlugins.WirelessLan.plugin import configStrings
	fields = config.plugins.wlan
	paths = (WIFI_FILE % name, BCM_FILE % name)
	mask, failed = os.umask(0o077), ""
	try:
		for path in paths:   # the umask only protects new files
			if os.path.exists(path):
				os.chmod(path, 0o600)
		with contextlib.redirect_stdout(io.StringIO()):
			try:
				fields.essid.value = wifi["ssid"]
				fields.hiddenessid.value = wifi.get("hidden") is True
				fields.encryption.value = "WPA/WPA2" if wifi["password"] else "Unencrypted"
				fields.psk.value = wifi["password"]
				wpaSupplicant().writeConfig(name)
				_net().ifaces[name]["configStrings"] = configStrings(name)   # its setter would write it to Enigma2's log
			finally:
				fields.psk.value = ""
	except Exception as err:
		failed = type(err).__name__
	finally:
		os.umask(mask)
	if failed:   # raised here, outside "except": the first error does not travel along
		raise RuntimeError("the Wi-Fi plugin failed: " + failed)


def _on_trial(values):
	"""The box says it is done. Does it really have the address, and does the router answer? Only then the
	viewer is asked, with KEEP_SECONDS to answer."""
	net = _net()
	net.getInterfaces()
	name = _state["name"]
	ip = boxinfo._ipv4(name)
	if not ip:
		_undo("no address")
		return
	if values and (ip != str(values["ip"]) or _netmask(name) != str(values["netmask"])):
		_undo("not used")
		return
	turn = _step("trial")
	_wait(KEEP_SECONDS, lambda: _undo("not used"))   # the router's answer hangs
	log.info("network: %s has an address, asking the router", name)
	router = parse_routes(_read(ROUTES)).get(name)
	tries = []

	def ask(ok):
		_state.update(router=ok, until=monotonic() + KEEP_SECONDS)
		_wait(KEEP_SECONDS, lambda: _undo("no answer"))
		log.info("network: the router %s, waiting %d s for Keep", "answers" if ok else "does not answer", KEEP_SECONDS)
		_changed()

	def answered(ok):
		if _turn[0] != turn:
			return
		tries.append(ok)
		if not ok and len(tries) < ROUTER_TRIES:
			_ping(router, answered)   # the cable's link needs a few seconds after the change
			return
		ask(ok)
	if router:
		_ping(router, answered)
		_changed()
	else:
		ask(False)


def _undo(why):
	"""The network from before; also without an answer, so it never needs the UI."""
	net = _net()
	turn = _step("back")
	_state["until"] = 0
	log.info("network: going back (%s)", why)
	net.stopActivateInterfaceConsole()
	net.stopDeactivateInterfaceConsole()
	saved = _old["ifaces"]
	started, failed = [], []

	def restored(ok):
		if _turn[0] != turn:
			return
		net.getInterfaces()
		_when_online(turn, done)

	def done(online):
		if not failed:
			try:
				_forget_before()   # they are in place again: the same files
			except OSError:
				log.exception("could not remove the copy of the network files, trying again at the next start")
		_finish("stuck" if failed else "back", why, online=online)

	def files(ok):
		if _turn[0] != turn or started:
			return
		started.append(True)
		_wait(STEP_LIMIT_S, lambda: restored(False))
		try:
			_put_back()
			if saved is not None:
				net.ifaces = saved
		except OSError:
			# The copy stays. The network starts again with what is there: better than none at all
			failed.append(True)
			log.exception("could not put the network files back; Restart or the next start tries again")
		net.restartNetwork(restored)

	_wait(STEP_LIMIT_S / 4, lambda: files(False))   # switching the adapter off hangs: go on without
	net.deactivateInterface([_state["name"]] if _state["name"] in net.ifaces else [], files)
	_changed()


def _recover(why):
	"""A change that was neither kept nor undone completely: its copy of the files is still there."""
	_state["name"] = _read(os.path.join(BEFORE_DIR, "adapter")).strip()
	_forget_check()
	_undo(why)


def network_set(msg):
	name = msg.get("name")
	if not isinstance(name, str) or not any(a["name"] == name for a in _adapters()):
		return {"error": "adapter"}
	why = _refused()
	if why:
		return {"error": why}
	if msg.get("dhcp") is not False:
		return _begin(name, None)
	values, wrong = check_fixed(msg)
	if wrong:
		return {"error": "value", "field": wrong}
	wanted = str(values["ip"])
	if wanted == boxinfo._ipv4(name):
		return _begin(name, values)
	# Two devices with one address disturb each other: ask first whether somebody has it
	turn = _step("changing")
	_state.update(name=name, last=None)
	_forget_check()

	def asked(used):
		if _turn[0] != turn:
			return
		why = "in use" if used or answered_here(_read(NEIGHBOURS), wanted) else _recording()   # it may have begun meanwhile
		reply = {"error": why} if why else _begin(name, values)
		if "error" in reply:
			_finish("refused", reply["error"])
	_wait(PROBE_LIMIT_S, lambda: _finish("refused", "no answer"))   # nothing has been touched yet
	_ping(wanted, asked)
	_changed()
	return {"ok": True}


def network_join(msg):
	name = msg.get("name")
	if not isinstance(name, str) or not any(a["name"] == name and a["wifi"] for a in _adapters()):
		return {"error": "adapter"}
	why = _refused()
	if why:
		return {"error": why}
	from Plugins.SystemPlugins.WirelessLan.Wlan import existBcmWifi
	wrong = check_wifi(msg, existBcmWifi(name))
	if wrong:
		return {"error": "value", "field": wrong}
	return _begin(name, None, {"ssid": msg["ssid"], "password": msg["password"], "hidden": msg.get("hidden")})


def network_keep(msg):
	if _state["phase"] != "trial":
		return {"error": "nothing to keep"}
	if _state["router"] is None:
		return {"error": "asking"}
	if monotonic() >= _state["until"]:
		_undo("no answer")
		return {"error": "too late"}
	try:
		_forget_before()
	except OSError:
		log.exception("could not keep the change")
		_undo("not saved")
		return {"error": "not saved"}
	_finish("kept")
	return {"ok": True}


def network_undo(msg):
	if _state["phase"] == "trial":
		_undo("undo")
	return {"ok": True}


def network_restart(msg):
	why = _refused()
	if why == "unfinished":
		_recover("again")
		return {"ok": True}
	if why:
		return {"error": why}
	turn = _step("restarting")
	_state["last"] = None
	_forget_check()

	def done(ok=True):
		if _turn[0] == turn:
			_net().getInterfaces()
			_when_online(turn, lambda online: _finish("restarted", online=online))
	_wait(STEP_LIMIT_S, done)
	_net().restartNetwork(done)
	_changed()
	return {"ok": True}


# ---- Check the connection: address, router, names, internet ----

def _ping(address, answer):
	_console().ePopen(("/bin/ping", "/bin/ping", "-c", "2", "-W", "2", address), lambda result, code, extra: answer(code == 0))


def wget_result(text, code):
	"""(names, internet) from "wget --spider": any answer from the server, also "not found", means it is there."""
	if "unable to resolve" in text:
		return False, False
	return True, code in (0, 8)   # 8: the server answered with an error; a request that was only sent is no answer


def network_check(msg):
	if _state["phase"] != "idle" or _check["running"]:
		return {"error": "busy"}
	ready = [a for a in _adapters() if a["ip"]]
	port = next((a for a in ready if a["gateway"]), ready[0] if ready else None)
	steps = {"address": port is not None, "router": None, "names": None, "internet": None}
	_check.update(running=port is not None, steps=steps)
	if port is None:
		return {"ok": True}

	def finished(names, internet):
		if _check["steps"] is not steps:
			return   # the network was changed meanwhile
		steps.update(names=names, internet=internet)
		if internet:
			steps["router"] = True   # a router may refuse to answer a ping and work all the same
		_check["running"] = False
		log.info("connection check: %s", steps)
		_changed()

	def router(ok):
		if _check["steps"] is not steps:
			return
		steps["router"] = ok
		_changed()
		_console().ePopen(("/usr/bin/env", "/usr/bin/env", "LC_ALL=C", "wget", "--spider", "-T", "6", "-t", "1",
			"https://%s/" % CHECK_HOST), lambda result, code, extra: finished(*wget_result(_text(result), code)))

	if port["gateway"]:
		_ping(port["gateway"], router)
	else:
		router(False)
	return {"ok": True}


def _text(result):
	return result.decode("utf-8", "replace") if isinstance(result, bytes) else str(result or "")


# ---- Wi-Fi networks around the box ----

def _essid(text):
	"""iwlist writes bytes outside ASCII as \\xC3\\xA9."""
	try:
		return re.sub(rb"\\x([0-9A-Fa-f]{2})", lambda m: bytes([int(m.group(1), 16)]), text.encode("utf-8")).decode("utf-8")
	except UnicodeDecodeError:
		return ""


def parse_scan(text):
	"""[{ ssid, bars, open, old }], the strongest first, every name once. old: WEP, not offered here."""
	best = {}
	for cell in re.split(r"(?m)^\s*Cell \d+ - ", text)[1:]:
		m = re.search(r'ESSID:"(.*)"', cell)
		ssid = _essid(m.group(1)) if m else ""
		if not ssid or "\0" in ssid or not ssid.isprintable():
			continue   # a hidden network, typed by hand
		level = re.search(r"Signal level[=:]\s*(-?\d+)", cell)
		locked = re.search(r"Encryption key:on", cell) is not None
		bars = _bars(float(level.group(1))) if level else 0
		if ssid not in best or best[ssid]["bars"] < bars:
			best[ssid] = {"ssid": ssid, "bars": bars, "open": not locked, "old": locked and "WPA" not in cell}
	return sorted(best.values(), key=lambda n: (-n["bars"], n["ssid"].lower()))[:MAX_NETWORKS]


def network_scan(msg):
	global _scan_timer
	name = msg.get("name")
	port = next((a for a in _adapters() if a["name"] == name and a["wifi"]), None)
	if port is None:
		return {"error": "adapter"}
	if _state["phase"] != "idle" or _scan["running"]:
		return {"error": "busy"}
	_scan.update(running=True, failed=False)
	down, turn, over = not _is_up(name), _turn[0], []

	def found(result, code, extra):
		if over:
			return   # after SCAN_LIMIT_S
		over.append(True)
		_scan_timer.stop()
		text = _text(result)
		_scan.update(running=False, failed=code != 0 and "Cell " not in text, networks=parse_scan(text))
		log.info("Wi-Fi search on %s: %d networks", name, len(_scan["networks"]))
		if down and _turn[0] == turn:   # no change since: nobody else uses it
			_console().ePopen(("/sbin/ip", "/sbin/ip", "link", "set", name, "down"), lambda *args: None)
		_changed()

	def look(result, code, extra):
		_console().ePopen(("/sbin/iwlist", "/sbin/iwlist", name, "scan"), found)

	_scan_timer = eTimer()
	_scan_timer.callback.append(lambda: found("", 1, None))
	_scan_timer.start(SCAN_LIMIT_S * 1000, True)
	_console().ePopen(("/sbin/ip", "/sbin/ip", "link", "set", name, "up"), look)
	_changed()
	return {"ok": True}


def _is_up(name):
	try:
		return int(_read("%s/%s/flags" % (SYS_NET, name)).strip(), 16) & 1 == 1
	except ValueError:
		return False


def start(broadcast):
	"""A trial that nobody could answer (Enigma2 restarted, power cut): the network from before comes back."""
	global _broadcast
	_broadcast = broadcast
	shutil.rmtree(BEFORE_DIR + ".part", ignore_errors=True)
	if not os.path.isdir(BEFORE_DIR):
		return
	log.info("a network change was never kept: going back to the one from before")
	try:
		_recover("restart")
	except Exception:
		log.exception("could not go back to the network from before")


api.HANDLERS.update({"networkInfo": network_info, "networkSet": network_set, "networkJoin": network_join,
	"networkKeep": network_keep, "networkUndo": network_undo, "networkRestart": network_restart,
	"networkCheck": network_check, "networkScan": network_scan})
