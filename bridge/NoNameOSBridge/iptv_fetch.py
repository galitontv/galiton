# SECURITY-CRITICAL (human review): the box connects to addresses a user typed.
# NoNameOS bridge, IPTV app: downloads the user's own M3U link or Xtream answers, or reads an M3U
# file from USB/HDD. http/https only, timeout, overall time limit, size cap (whole list and each line,
# checked while reading). Addresses that point at
# the box itself (localhost, 127.x, ::1, 0.0.0.0) are refused, also after a redirect, so a typed link
# can never reach the bridge or OpenWebif. Error messages never contain the address (it often holds
# the login). Blocking: call it from a worker thread, never Enigma2's main loop.
import io
import ipaddress
import json
import os
import socket
import ssl
import time
from http.client import IncompleteRead
from urllib.error import HTTPError, URLError
from urllib.parse import urlsplit
from urllib.request import HTTPRedirectHandler, HTTPSHandler, Request, build_opener

MAX_BYTES = 50 * 1024 * 1024  # a 100,000-channel M3U is about 25 MB
MAX_LINE = 256 * 1024  # one playlist line; real ones are far shorter, even with a picture inside
CHUNK = 64 * 1024
TIMEOUT = 20
FILE_ROOTS = ("/media/",)  # M3U files only from USB/HDD mounts
USER_AGENT = "NoNameOS-IPTV"
TEST_ALLOW = set()  # (host, port) pairs the unit tests may reach on 127.0.0.1; always empty on the box
TEST_OFFLINE = False  # unit tests: refuse every host not in TEST_ALLOW (never reach the internet)


class FetchError(Exception):
	pass


def blocked_host(host):
	"""True for a host name or address that means the box itself."""
	host = (host or "").strip("[]").lower().rstrip(".")
	if host == "localhost" or host.endswith(".localhost"):
		return True
	try:
		ip = ipaddress.ip_address(host)
	except ValueError:
		return False
	if ip.version == 6 and ip.ipv4_mapped:
		ip = ip.ipv4_mapped
	return ip.is_loopback or ip.is_unspecified


def check_url(url, resolve=True):
	"""Raises FetchError unless url is http(s) to a host other than the box. resolve=True also checks
	every address the name resolves to (done right before connecting)."""
	if not isinstance(url, str) or not url.lower().startswith(("http://", "https://")):
		raise FetchError("only http or https links")
	try:
		parts = urlsplit(url)
		host, port = parts.hostname, parts.port or (443 if parts.scheme.lower() == "https" else 80)
	except ValueError:
		raise FetchError("bad link")
	if not host:
		raise FetchError("bad link")
	if (host, port) in TEST_ALLOW:
		return
	if blocked_host(host):
		raise FetchError("links to the box itself are not allowed")
	if TEST_OFFLINE and resolve:
		raise FetchError("offline (tests)")
	if resolve:
		try:
			infos = socket.getaddrinfo(host, port, 0, socket.SOCK_STREAM)
		except (OSError, UnicodeError):
			raise FetchError("server name not found")
		if any(blocked_host(info[4][0]) for info in infos):
			raise FetchError("links to the box itself are not allowed")


class _SafeRedirect(HTTPRedirectHandler):
	max_redirections = 5

	def redirect_request(self, req, fp, code, msg, headers, newurl):
		check_url(newurl)
		return HTTPRedirectHandler.redirect_request(self, req, fp, code, msg, headers, newurl)


_opener = build_opener(_SafeRedirect)


def _no_check_context():
	ctx = ssl.create_default_context()
	ctx.check_hostname = False
	ctx.verify_mode = ssl.CERT_NONE
	return ctx


# Accounts with "Accept the provider's certificate as it is" on (owner 7 Dec, DECISIONS "IPTV: provider
# certificates"): the same rules (box addresses refused, redirects checked, limits), only the
# certificate is not checked.
_opener_no_check = build_opener(_SafeRedirect, HTTPSHandler(context=_no_check_context()))


def _cert_refused(err):
	return isinstance(err, ssl.SSLCertVerificationError) or isinstance(getattr(err, "reason", None), ssl.SSLCertVerificationError)


def _left(deadline):
	if deadline is None:
		return None
	left = deadline - time.time()
	if left <= 0:
		raise FetchError("took too long")
	return left


def _open(url, timeout, deadline=None, insecure=False):
	check_url(url)
	left = _left(deadline)
	if left is not None:
		timeout = max(1, min(timeout, left))
	try:
		return (_opener_no_check if insecure else _opener).open(Request(url, headers={"User-Agent": USER_AGENT}), timeout=timeout)
	except HTTPError as err:
		raise FetchError("server answered %d" % err.code)
	except (URLError, OSError, ValueError) as err:
		if _cert_refused(err):
			raise FetchError("certificate refused")
		reason = getattr(err, "reason", None) or err.__class__.__name__
		raise FetchError("connection failed (%s)" % (reason if isinstance(reason, str) else reason.__class__.__name__))


def _lines(read, max_bytes, deadline):
	"""Yields lines (bytes) from read(size). Never holds more than MAX_LINE plus one piece: FetchError as
	soon as a line passes MAX_LINE, the whole passes max_bytes, or the deadline is over, also when the
	line never ends."""
	total, rest = 0, bytearray()  # rest: the line still arriving
	while True:
		chunk = read(CHUNK)
		_left(deadline)
		if not chunk:
			break
		total += len(chunk)
		if total > max_bytes:
			raise FetchError("list too large")
		start = 0
		while True:
			end = chunk.find(b"\n", start) + 1
			piece = chunk[start:end] if end else chunk[start:]
			if len(rest) + len(piece) > MAX_LINE:
				raise FetchError("line too long")
			rest += piece
			if not end:
				break
			yield bytes(rest)
			rest.clear()
			start = end
	if rest:
		yield bytes(rest)


def url_lines(url, timeout=TIMEOUT, max_bytes=MAX_BYTES, deadline=None, insecure=False):
	"""Yields the lines (bytes) of a download while it arrives; stops with FetchError past max_bytes,
	MAX_LINE or the deadline (time.time() value)."""
	resp = _open(url, timeout, deadline, insecure)

	def read(size):
		try:
			return resp.read1(size)  # what has arrived, so a slow server cannot outlast the deadline
		except IncompleteRead:
			return b""  # some servers never send the closing chunk: the list ends here
	try:
		for line in _lines(read, max_bytes, deadline):
			yield line
	except (OSError, ValueError) as err:
		raise FetchError("download broke off (%s)" % err.__class__.__name__)
	finally:
		resp.close()


def get_json(url, timeout=TIMEOUT, max_bytes=MAX_BYTES, deadline=None, insecure=False):
	resp = _open(url, timeout, deadline, insecure)
	chunks, total = [], 0
	try:
		while True:
			chunk = resp.read(64 * 1024)
			if not chunk:
				break
			total += len(chunk)
			if total > max_bytes:
				raise FetchError("answer too large")
			_left(deadline)
			chunks.append(chunk)
	except (OSError, ValueError) as err:
		raise FetchError("download broke off (%s)" % err.__class__.__name__)
	finally:
		resp.close()
	try:
		return json.loads(b"".join(chunks).decode("utf-8", "replace"))
	except ValueError:
		raise FetchError("server answer is not JSON")


def media_file(path, roots=FILE_ROOTS, max_bytes=MAX_BYTES):
	"""The real path of a file on USB/HDD. Links and odd paths outside the roots are refused."""
	real = os.path.realpath(path)
	if not any(real.startswith(os.path.realpath(r).rstrip(os.sep) + os.sep) for r in roots):
		raise FetchError("file must be on USB or HDD")
	if not os.path.isfile(real):
		raise FetchError("file not found")
	if os.path.getsize(real) > max_bytes:
		raise FetchError("file too large")
	return real


def file_lines(path, roots=FILE_ROOTS, max_bytes=MAX_BYTES, deadline=None):
	"""Yields the lines of an M3U file on USB/HDD, with the same limits as a download."""
	with open(media_file(path, roots, max_bytes), "rb") as handle:
		for line in _lines(handle.read, max_bytes, deadline):
			yield line


class _Capped(io.RawIOBase):
	"""Raw bytes from a download or file, stopped past max_bytes or the deadline."""

	def __init__(self, raw, max_bytes, deadline):
		io.RawIOBase.__init__(self)
		self.raw, self.max_bytes, self.deadline, self.total = raw, max_bytes, deadline, 0

	def readable(self):
		return True

	def readinto(self, buf):
		_left(self.deadline)
		try:
			data = self.raw.read(len(buf))
		except (OSError, ValueError) as err:
			raise FetchError("download broke off (%s)" % err.__class__.__name__)
		self.total += len(data)
		if self.total > self.max_bytes:
			raise FetchError("file too large")
		buf[:len(data)] = data
		return len(data)

	def close(self):
		try:
			self.raw.close()
		finally:
			io.RawIOBase.close(self)


def open_stream(source, deadline=None, max_bytes=MAX_BYTES, timeout=TIMEOUT, roots=FILE_ROOTS, insecure=False):
	"""A buffered binary stream (with peek) for an http(s) link or a file on USB/HDD. Close it after use."""
	if isinstance(source, str) and source.lower().startswith(("http://", "https://")):
		raw = _open(source, timeout, deadline, insecure)
	else:
		raw = open(media_file(source, roots, max_bytes), "rb")
	return io.BufferedReader(_Capped(raw, max_bytes, deadline), 64 * 1024)
