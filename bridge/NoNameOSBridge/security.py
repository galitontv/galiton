# NoNameOS bridge: setup wizard step 2, the box's password and remote access.
# SECURITY-CRITICAL (human review): sets the root password, OpenWebif's login, SSH (Dropbear) and
# telnet/FTP (inetd).
#   securityStatus  read-only, any signed-in client: { testMode, passwordSet, webLogin, ssh, telnetFtp }
#   securitySet     UI owner only (server.py): { password (optional), webLogin, ssh, telnetFtp (optional) }
#                   or { telnetFtp } alone (Settings -> Network): nothing else is touched
# A switch counts as done only when the box's open ports show it (audit F06): the init scripts answer 0
# even when they did nothing. Otherwise securitySet answers { error: "not switched: ssh telnetFtp" } with
# the switches that failed; the password and the other switches are saved all the same.
# The password is never logged, not even masked or its length, and never put on a command line.
# Test mode: while TEST_FLAG exists, everything is checked and logged but nothing is changed, so
# the developer tools keep their SSH login (docs/DECISIONS.md "Setup wizard").
import os
import re
import subprocess
import time

from .log import get_logger

log = get_logger("security")

TEST_FLAG = "/etc/enigma2/nonameos/security-test-mode"
SHADOW = "/etc/shadow"
DROPBEAR_DEFAULTS = "/etc/default/dropbear"
DROPBEAR_INIT = "/etc/init.d/dropbear"
DROPBEAR_PID = "/var/run/dropbear.pid"
DROPBEAR = "/usr/sbin/dropbear"
STOP_DAEMON = "/sbin/start-stop-daemon"
INETD_CONF = "/etc/inetd.conf"
INETD_INIT = "/etc/init.d/inetd.busybox"
CHPASSWD = "/usr/sbin/chpasswd"
PROC_TCP, PROC_TCP6 = "/proc/net/tcp", "/proc/net/tcp6"
COMMAND_LIMIT_S = 15
PORT_WAIT_S = 2   # the longest wait for a server to open or close its port (Enigma2 waits with us)
MIN_LEN = 8
MAX_LEN = 64


def check_password(password):
	"""None when acceptable, else a short reason (also shown to the UI, never holds the password)."""
	if not isinstance(password, str):
		return "password must be text"
	if len(password) < MIN_LEN:
		return "too short"
	if len(password) > MAX_LEN:
		return "too long"
	# Printable ASCII without space: what our keyboard offers, and safe for every login tool
	if any(not ("!" <= ch <= "~") for ch in password):
		return "unsupported character"
	return None


def dropbear_defaults(text, enabled):
	"""The Dropbear defaults file with NO_START set for enabled (other lines kept as they are)."""
	lines = [l for l in text.splitlines() if not l.strip().startswith("NO_START=")]
	if not enabled:
		lines.append("NO_START=1")
	return "\n".join(lines) + "\n" if lines else ""


# Telnet and FTP (owner 2026-11-24: a switch in the Password step, off by default; the image ships with
# both off). inetd starts them from these lines; a single "#" in front switches a line off, as the
# file's own header says. Switching on only uncomments the servers the image installs, never the
# other commented examples.
INETD_SERVERS = {"telnet": "/usr/sbin/telnetd", "ftp": "/usr/sbin/vsftpd"}
INETD_PORTS = {"telnet": 23, "ftp": 21}


def _inetd_line(line):
	"""(service, server, commented) for a telnet/ftp service line, else None."""
	text = line.strip()
	commented = text.startswith("#")
	fields = (text[1:] if commented else text).split()
	if len(fields) < 6 or fields[0] not in INETD_SERVERS:
		return None
	return fields[0], fields[5], commented


def inetd_conf(text, enabled):
	"""inetd.conf with telnet and FTP on or off; every other line kept exactly."""
	out = []
	for line in text.splitlines(True):
		info = _inetd_line(line)
		if info is not None:
			service, server, commented = info
			if not enabled and not commented:
				line = "#" + line
			elif enabled and commented and line.startswith("#" + service) and server == INETD_SERVERS[service]:
				line = line[1:]   # only lines this switch commented out (no space after the "#")
		out.append(line)
	return "".join(out)


def inetd_enabled(text):
	"""True when inetd would start telnet or FTP."""
	return any(info is not None and not info[2] for info in map(_inetd_line, text.splitlines()))


def listening_ports(text):
	"""Ports open to the network in a /proc/net/tcp or tcp6 text (listening, not only on the box itself)."""
	ports = set()
	for line in text.splitlines()[1:]:
		fields = line.split()
		if len(fields) < 4 or fields[3] != "0A":
			continue
		address, _, port = fields[1].rpartition(":")
		if (len(address) == 8 and address.endswith("7F")) or address == "0" * 24 + "01000000":
			continue   # 127.x.x.x and ::1 (the bytes are written backwards)
		ports.add(int(port, 16))
	return ports


def _open_ports():
	"""The box's open ports, or None when they cannot be read."""
	try:
		with open(PROC_TCP) as f:
			ports = listening_ports(f.read())
	except (OSError, ValueError):
		log.warning("cannot read the open ports")
		return None
	try:
		with open(PROC_TCP6) as f:
			ports |= listening_ports(f.read())
	except FileNotFoundError:
		pass   # no IPv6 on this box
	except (OSError, ValueError):
		log.warning("cannot read the open IPv6 ports")
		return None
	return ports


def _ports_became(ports, on):
	"""True once all these ports are open (on) or all closed (off); False when not within PORT_WAIT_S, or
	when the open ports cannot be read (never guess "closed")."""
	end = time.monotonic() + PORT_WAIT_S
	while True:
		now = _open_ports()
		if now is None:
			return False
		if ports <= now if on else not ports & now:
			return True
		if time.monotonic() >= end:
			return False
		time.sleep(0.1)


def _run(command):
	"""Runs a service command. Its exit code is only logged: the open ports say what really happened."""
	try:
		code = subprocess.run(command, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=COMMAND_LIMIT_S).returncode
	except (OSError, subprocess.SubprocessError) as err:
		log.warning("%s failed: %s", os.path.basename(command[0]), err.__class__.__name__)
		return
	if code != 0:
		log.warning("%s answered %d", os.path.basename(command[0]), code)


def _test_mode():
	return os.path.exists(TEST_FLAG)


def _password_set():
	# A usable root password has a hash; "", "*" and "!" mean none or locked
	try:
		with open(SHADOW) as f:
			for line in f:
				parts = line.split(":")
				if parts[0] == "root" and len(parts) > 1:
					return len(parts[1]) > 1 and not parts[1].startswith(("!", "*"))
	except OSError:
		log.warning("cannot read the password file")
	return False


def _read_dropbear():
	try:
		with open(DROPBEAR_DEFAULTS) as f:
			return f.read()
	except FileNotFoundError:
		return ""


def ssh_port(text):
	"""Dropbear's port from its defaults file ("2222" or "address:2222"), 22 when not set."""
	found = re.findall(r"""^\s*DROPBEAR_PORT=["']?(?:\S*:)?(\d+)["']?\s*$""", text, re.M)
	return int(found[-1]) if found else 22


def _ssh_enabled(text):
	return not any(l.strip() in ("NO_START=1", 'NO_START="1"') for l in text.splitlines())


def _openwebif():
	from Components.config import config
	return getattr(config, "OpenWebif", None)


def _web_login():
	owif = _openwebif()
	return bool(owif and owif.auth.value)


def _read_inetd():
	try:
		with open(INETD_CONF) as f:
			return f.read()
	except OSError:
		return ""


def status(msg):
	# On when the files say so or the port is open: a server still running is never shown as off
	dropbear, ports = _read_dropbear(), _open_ports() or set()
	return {"testMode": _test_mode(), "passwordSet": _password_set(), "webLogin": _web_login(),
		"ssh": _ssh_enabled(dropbear) or ssh_port(dropbear) in ports,
		"telnetFtp": inetd_enabled(_read_inetd()) or bool(ports & set(INETD_PORTS.values())), "minLength": MIN_LEN, "maxLength": MAX_LEN}


def _set_password(password):
	# chpasswd reads "user:password" on stdin; SHA-512 like the box's existing hash
	try:
		result = subprocess.run([CHPASSWD, "-c", "SHA512"], input=("root:%s\n" % password).encode(),
			stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=COMMAND_LIMIT_S)
	except (OSError, subprocess.SubprocessError) as err:
		log.error("password change failed (%s)", err.__class__.__name__)
		return False
	if result.returncode != 0:
		log.error("password change failed (chpasswd exit %d)", result.returncode)
		return False
	return True


def _set_web_login(on):
	owif = _openwebif()
	if owif is None:
		log.warning("web interface not installed, login switch skipped")
		return True
	if not on and not owif.auth.value:
		return True   # already off: a login the user keeps for HTTPS only stays
	from Components.config import configfile
	owif.auth.value = on
	if hasattr(owif, "https_auth"):
		owif.https_auth.value = on
	owif.save()
	configfile.save()
	return True


def _set_ssh(on):
	"""True when SSH is really on or off now (and at the next start)."""
	text = _read_dropbear()
	port = {ssh_port(text)}
	new = dropbear_defaults(text, on)
	tmp = DROPBEAR_DEFAULTS + ".new"
	with open(tmp, "w") as f:
		f.write(new)
	os.chmod(tmp, 0o644)
	os.replace(tmp, DROPBEAR_DEFAULTS)
	# Now as well as at boot. Stopping ends only the listening server: open sessions stay.
	now = _open_ports()
	if on and (now is None or not port <= now):
		_run([DROPBEAR_INIT, "start"])
	elif not on and (now is None or port & now):
		# Not the init script's "stop": with NO_START=1 in the file it leaves at once and stops nothing
		_run([STOP_DAEMON, "-K", "-x", DROPBEAR, "-p", DROPBEAR_PID])
	return _ports_became(port, on)


def _set_telnet_ftp(on):
	"""True when telnet and FTP are really on or off now (and at the next start)."""
	text = _read_inetd()
	new = inetd_conf(text, on)
	if new != text:
		tmp = INETD_CONF + ".new"
		with open(tmp, "w") as f:
			f.write(new)
		os.chmod(tmp, 0o644)
		os.replace(tmp, INETD_CONF)
	if text:
		# inetd reads its file again (the init script's restart sends it HUP). Open sessions stay.
		_run([INETD_INIT, "restart"])
	else:
		log.warning("no inetd.conf on this box")
	if not on:
		return _ports_became(set(INETD_PORTS.values()), False)
	wanted = set(INETD_PORTS[info[0]] for info in map(_inetd_line, new.splitlines()) if info is not None and not info[2])
	return bool(wanted) and _ports_became(wanted, True)


def set_security(msg):
	password = msg.get("password")
	web, ssh = msg.get("webLogin"), msg.get("ssh")
	telnet_ftp = msg.get("telnetFtp")   # None: an older UI without the switch, left as it is
	telnet_only = set(msg) & {"password", "webLogin", "ssh", "telnetFtp"} == {"telnetFtp"} and telnet_ftp is not None
	if not telnet_only and (web not in (True, False) or ssh not in (True, False)):
		return {"error": "webLogin and ssh must be true or false"}
	if telnet_ftp not in (None, True, False):
		return {"error": "telnetFtp must be true or false"}
	if password in (None, ""):
		password = None
		if not _password_set():
			return {"error": "password needed"}
	else:
		reason = check_password(password)
		if reason:
			log.info("password refused: %s", reason)
			return {"error": reason}
	test = _test_mode()
	log.info("%s: password %s, web login %s, SSH %s, telnet/FTP %s", "TEST MODE, nothing changed" if test else "applying",
		"new" if password else "kept", *("unchanged" if on is None else "on" if on else "off" for on in (web, ssh, telnet_ftp)))
	if test:
		return {"applied": False, "testMode": True}
	# Password first: the switches only matter once the box has one
	if password and not _set_password(password):
		return {"error": "password not saved"}
	failed = []
	for name, switch, on in (("webLogin", _set_web_login, web), ("ssh", _set_ssh, ssh), ("telnetFtp", _set_telnet_ftp, telnet_ftp)):
		if on is None:
			continue
		try:   # each on its own: one that fails never keeps the next from being switched off
			done = switch(on)
		except Exception:
			log.exception("switch %s failed", name)
			done = False
		if not done:
			log.error("%s could not be switched %s", name, "on" if on else "off")
			failed.append(name)
	if failed:
		return {"error": "not switched: " + " ".join(failed)}
	log.info("security settings saved")
	return {"applied": True, "testMode": False}


def register(handlers):
	handlers.update({"securityStatus": status, "securitySet": set_security})
