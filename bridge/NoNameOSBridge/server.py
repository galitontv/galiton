# SECURITY-CRITICAL: WebSocket server (RFC 6455, text frames only) on Twisted. Needs human review.
# The box has no WebSocket library, so this is a small one of our own.
import base64
import hashlib
import json
import struct

from enigma import eTimer
from twisted.internet import protocol, reactor

from . import api, ownership
from .auth import token_ok
from .log import get_logger

PORT = 8765
VERSION = "0.77.0"
AUTH_TIMEOUT = 5
MAX_HEADER = 8 * 1024
MAX_FRAME = 512 * 1024  # 200 internet-stream references can pass 64 KB
MAX_FRAME_BEFORE_AUTH = 4 * 1024  # the sign-in message is tiny; nothing bigger before it
MAX_CLIENTS = 4
RETRY_S = 5
CRLF = bytes([13, 10])
# SECURITY-CRITICAL: requests for the UI holding the remote. OWNER_ONLY: the owner, or anyone while
# nobody owns the remote (keys and PC handover, ownership.allowed). STRICT_OWNER: only an actual
# owner (ownership.owns): the box's password and software updates never go to another client.
# IPTV (iptv_api.py): adding/removing accounts, refreshing and an account's own guide link store logins
# or make the box connect to a typed address, so only the actual owner; playing and stopping a stream
# uses the account's connection, so only the actual owner too (owner's choice, step 4); personal choices (favorites,
# hidden channels, visible groups) and guide matches like keys; reads (accounts, groups, channels,
# guide, search, favourites, picons, guide channels, what plays, the player settings) are open to any signed-in
# client; changing the player settings (iptvPlayerSet, iptvChannelPlayer, iptvPlayerReset) only the actual owner,
# since a change for the channel playing opens it again.
# Power (power.py, bridge 0.31.0): the sleep timer like keys; restarting Enigma2 or the box only the owner.
# Programme guide (guide_settings.py, bridge 0.43.0): changing the daily update or "Update now" only the owner.
# My apps (apps.py, bridge 0.33.0): opening a plugin like handover; the plugin list and icons are reads.
# Timers (timers.py): adding, changing, deleting only the owner; the list is a read (no links in it). Leaving out one
# recording (takeover.py, timerSkip) too.
# Recordings (recordings.py): the list and the guide text of one are reads (no paths, no links in them); playing one
# (recordings_play.py), deleting, restoring, erasing and stopping one (recordings_delete.py) only the owner.
# Store (store.py, bridge 0.39.1): listing, installing and removing style packages only the owner.
# Plugins and user feeds (plugins.py): adding, changing, removing and checking feeds, installing and
# removing plugins only the owner; the plugin list and status are reads.
# handoverRedraw (bridge 0.38.0): only the actual owner, only during the "outside" handover (handover.redraw).
OWNER_ONLY = ("key", "handover", "handoverEnd", "pluginOpen", "iptvSetFavorite", "iptvSetHidden", "iptvSetGroupVisible",
	"iptvSetGuideMatch", "sleepTimer", "boxSettingSet")
STRICT_OWNER = ("handoverRedraw", "securitySet", "updateCheck", "updateInstall", "updateRestart", "updateEarly", "powerRestart",
	"storeList", "storeInstall", "storeRemove", "storePreview",
	"iptvAccountAdd", "iptvAccountRemove", "iptvRefresh", "iptvAccountSet", "iptvPlay", "iptvStop",
	"iptvPlayerSet", "iptvChannelPlayer", "iptvPlayerReset",
	"guideSettingSet", "guideUpdateNow", "recordingPlay", "recordingDelete", "recordingRestore", "recordingErase", "recordingStop",
	"timerAdd", "timerChange", "timerDelete", "timerStop", "timerTurn", "timerSkip",
	"dishTest", "dishFinder", "dishScan", "dishStop", "dishSave", "dishPutBack",
	"networkSet", "networkJoin", "networkKeep", "networkUndo", "networkRestart", "networkCheck", "networkScan",
	"pluginsFeedAdd", "pluginsFeedSet", "pluginsFeedRemove", "pluginsCheck", "pluginsInstall", "pluginsRemove")
_GUID = b"258EAFA5-E914-47DA-95CA-C5AB0DC85B11"

log = get_logger("server")


class BridgeProtocol(protocol.Protocol):
	def connectionMade(self):
		self.buf = b""
		self.handshaken = False
		self.authed = False
		self.peer = self.transport.getPeer().host
		if len(self.factory.clients) >= MAX_CLIENTS:
			log.warning("too many clients, refusing %s", self.peer)
			self.transport.loseConnection()
			return
		self.factory.clients.add(self)
		# Enigma2's own timer: Twisted's callLater does not fire reliably inside Enigma2's main loop
		self.timer = eTimer()
		self.timer.callback.append(self._auth_timeout)
		self.timer.start(AUTH_TIMEOUT * 1000, True)
		log.info("connection from %s", self.peer)

	def connectionLost(self, reason=None):
		if ownership.active():
			ownership.release(self)
		self.factory.clients.discard(self)
		if getattr(self, "timer", None):
			self.timer.stop()
		log.info("closed %s", self.peer)

	def _auth_timeout(self):
		if not self.authed:
			log.warning("no token in time from %s", self.peer)
			self.close(1008, "auth timeout")

	def dataReceived(self, data):
		self.buf += data
		if not self.handshaken:
			if b"\r\n\r\n" not in self.buf:
				if len(self.buf) > MAX_HEADER:
					self.transport.loseConnection()
				return
			head, self.buf = self.buf.split(b"\r\n\r\n", 1)
			if not self._handshake(head):
				return
		while self.buf:
			frame = self._read_frame()
			if frame is None:
				return
			opcode, payload = frame
			if opcode == 0x1:
				self._on_text(payload)
			elif opcode == 0x8:
				self.close(1000)
			elif opcode == 0x9:
				self._send(0xA, payload)
			elif opcode == 0xA:
				pass
			else:
				self.close(1003, "text only")

	def _handshake(self, head):
		lines = head.decode("latin-1").split("\r\n")
		headers = {}
		for line in lines[1:]:
			if ":" in line:
				k, v = line.split(":", 1)
				headers[k.strip().lower()] = v.strip()
		key = headers.get("sec-websocket-key")
		# Our clients (the UI, check.py) never send Origin; a browser always does. Refusing it keeps web pages
		# on the network (or tricks like DNS rebinding) from even trying tokens.
		if "origin" in headers:
			log.warning("browser connection refused from %s", self.peer)
			self.transport.write(b"HTTP/1.1 403 Forbidden" + CRLF + b"Connection: close" + CRLF + CRLF)
			self.transport.loseConnection()
			return False
		if not lines[0].startswith("GET ") or headers.get("upgrade", "").lower() != "websocket" or not key:
			self.transport.write(b"HTTP/1.1 400 Bad Request\r\nConnection: close\r\n\r\n")
			self.transport.loseConnection()
			return False
		accept = base64.b64encode(hashlib.sha1(key.encode() + _GUID).digest()).decode()
		self.transport.write((
			"HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n"
			"Sec-WebSocket-Accept: %s\r\n\r\n" % accept).encode())
		self.handshaken = True
		return True

	def _read_frame(self):
		b = self.buf
		if len(b) < 2:
			return None
		fin, opcode = b[0] & 0x80, b[0] & 0x0F
		masked, length = b[1] & 0x80, b[1] & 0x7F
		pos = 2
		if length == 126:
			if len(b) < 4:
				return None
			length = struct.unpack(">H", b[2:4])[0]
			pos = 4
		elif length == 127:
			if len(b) < 10:
				return None
			length = struct.unpack(">Q", b[2:10])[0]
			pos = 10
		limit = MAX_FRAME if self.authed else MAX_FRAME_BEFORE_AUTH
		if not masked or not fin or length > limit:
			# clients must mask; we do not accept fragments or big frames
			self.close(1009 if length > limit else 1002)
			self.buf = b""
			return None
		if len(b) < pos + 4 + length:
			return None
		mask = b[pos:pos + 4]
		payload = b[pos + 4:pos + 4 + length]
		# XOR as one big number: a byte-by-byte loop held Enigma2's main loop up on big requests
		keys = (mask * (length // 4 + 1))[:length]
		data = (int.from_bytes(payload, "big") ^ int.from_bytes(keys, "big")).to_bytes(length, "big")
		self.buf = b[pos + 4 + length:]
		return opcode, data

	def _send(self, opcode, payload):
		n = len(payload)
		if n < 126:
			head = struct.pack(">BB", 0x80 | opcode, n)
		elif n < 65536:
			head = struct.pack(">BBH", 0x80 | opcode, 126, n)
		else:
			head = struct.pack(">BBQ", 0x80 | opcode, 127, n)
		self.transport.write(head + payload)

	def send_json(self, obj):
		self._send(0x1, json.dumps(obj).encode())

	def close(self, code=1000, reason=""):
		if self.handshaken:
			self._send(0x8, struct.pack(">H", code) + reason.encode()[:100])
		self.transport.loseConnection()

	def _on_text(self, payload):
		try:
			msg = json.loads(payload.decode("utf-8"))
			kind = msg.get("type")
		except (ValueError, AttributeError):
			self.send_json({"type": "error", "error": "bad json"})
			if not self.authed:
				self.close(1008, "auth")
			return
		if not self.authed:
			if kind == "auth" and token_ok(self.factory.token, msg.get("token")):
				self.authed = True
				self.timer.stop()
				log.info("client %s signed in", self.peer)
				self.send_json({"type": "hello", "version": VERSION, "devMode": self.factory.dev_mode})
			else:
				log.warning("wrong or missing token from %s", self.peer)
				self.send_json({"type": "error", "error": "auth"})
				self.close(1008, "auth")
			return
		if kind == "ping":
			self.send_json({"type": "pong", "id": msg.get("id")})
		else:
			if kind in ("uiAcquire", "uiReady", "uiRelease", "uiStatus"):
				reply = ownership.handle(self, msg)
				reply["type"] = "error" if "error" in reply else kind
			# SECURITY-CRITICAL: only the UI holding the remote may change the password and access,
			# and check, install or restart for software updates (updates.py)
			elif (kind in OWNER_ONLY and not ownership.allowed(self)) or (kind in STRICT_OWNER and not ownership.owns(self)):
				reply = {"type": "error", "error": "not UI owner"}
			else:
				reply = api.handle(msg)
			reply["id"] = msg.get("id")
			self.send_json(reply)


class BridgeFactory(protocol.Factory):
	protocol = BridgeProtocol

	def __init__(self, token, dev_mode):
		self.token = token
		self.dev_mode = dev_mode
		self.clients = set()


class BridgeServer:
	def __init__(self, token):
		self.token = token
		self.port = None
		self.retry = None
		self.factory = None

	def start(self, dev_mode):
		d = self.stop()
		if d is not None:
			d.addCallback(lambda _: self._listen(dev_mode))
		else:
			self._listen(dev_mode)

	def _listen(self, dev_mode):
		interface = "0.0.0.0" if dev_mode else "127.0.0.1"
		self.factory = BridgeFactory(self.token, dev_mode)
		try:
			self.port = reactor.listenTCP(PORT, self.factory, interface=interface)
			log.info("listening on %s:%d (developer mode %s)", interface, PORT, "on" if dev_mode else "off")
		except Exception as e:
			# Early in the box's start the network (even 127.0.0.1) may not be up yet: try again
			log.warning("could not listen on %s:%d yet (%s), trying again in %d s", interface, PORT, e, RETRY_S)
			self.factory = None
			self.retry = reactor.callLater(RETRY_S, self._listen, dev_mode)

	def broadcast(self, obj):
		if self.factory:
			for c in list(self.factory.clients):
				if c.authed:
					c.send_json(obj)

	def stop(self):
		ownership.release()
		if self.retry and self.retry.active():
			self.retry.cancel()
		if self.factory:
			for c in list(self.factory.clients):
				c.close(1001, "restart")
		if self.port:
			d = self.port.stopListening()
			self.port = None
			return d
		return None
