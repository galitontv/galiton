# NoNameOS bridge: own log file, with passwords and tokens masked.
import logging
import logging.handlers
import re

LOG_FILE = "/tmp/nonameos-bridge.log"

# --- mask rules: the same lines in bridge log.py and nonameos-startlog, the same patterns in the UI's Log.cpp ---
# SECURITY-CRITICAL (human review). All three are tested with bridge/tests/mask_cases.json.
_PASS = r"password|passwd|passphrase|pass|pwd"
# after the name: password= password: 'password': \"password\": and pairs ('password', 'x')
_SEP = r"(?:\\*[\"']\s*(?:[:=]+>?|,)|\s*[:=]+>?)\s*"
# one character of a value without quotes; , ; & } and quotes belong to it unless they end it or "name=" follows
_CHAR = r"(?:[^\s\"',;&}]|[\"',;&}](?=[^\s\"',;&}])(?!(?:amp;)?[\w.-]+[\"']?\s*[:=]))"
_BARE = r"(?![bu]?\\*[\"'])" + _CHAR + "+"


def _secret_rules(keys):
	name = "(?im)((?:" + keys + ")" + _SEP
	return [(re.compile(pattern), repl) for pattern, repl in (
		# login inside addresses, the user name too: scheme://user:pass@host, scheme://user@host
		(r"(?i)(://)[^/\s]+@", r"\1***@"),
		# Authorization: Basic/Bearer/Digest ... without quotes: the rest of the line
		(r"(?i)(authorization" + _SEP + r")(?![bu]?\\*[\"'])[^\s][^\n]*", r"\1***"),
		# quotes written as \" (JSON inside a text)
		(name + r"[bu]?)(\\+[\"'])(?!\2)[^\n]*?((?<!\\)\2|$)", r"\1\2***\3"),
		# "value" or 'value', spaces and escaped quotes inside
		(name + r"[bu]?)([\"'])(?:\\.|(?!\2)[^\\\n]|\2(?=\w))+\2", r"\1\2***\2"),
		# a quote that never closes (a cut line): the rest of the line
		(name + r"[bu]?)([\"'])(?!\2|\*\*\*\2)[^\n]+", r"\1\2***"),
		# password=several words: up to the next "name=" or the end of the value
		("(?i)((?:" + _PASS + ")" + _SEP + ")" + _BARE + r"(?:[ \t]+(?![\"']?[\w.-]+[\"']?\s*[:=])" + _CHAR + "+)*", r"\1***"),
		(name + ")" + _BARE, r"\1***"),
	)]


# Every name in the rules holds one of these: only such lines get the slower rules (a 1 MB log on the box).
_HINTS = ("pass", "pwd", "psk", "token", "secret", "key", "auth", "user", "login", "mail")


def _apply_secret_rules(rules, text):
	out, lines, i = [], text.split("\n"), 0
	while i < len(lines):
		part = [lines[i]]
		i += 1
		low = part[0].lower()
		if any(hint in low for hint in _HINTS):
			# "password:" at the end of a line: the value may be on the next one
			last = part[0]
			while i < len(lines) and last.rstrip()[-1:] in (":", "=", ">", ","):
				part.append(lines[i])
				last = lines[i] if lines[i].strip() else last
				i += 1
			chunk = "\n".join(part)
			for pattern, repl in rules:
				chunk = pattern.sub(repl, chunk)
			part = [chunk]
		out.extend(part)
	return "\n".join(out)
# --- end of the shared mask rules ---


_KEYS = _PASS + r"|psk|token|secret|key|auth|authorization|username|user"
_LOGIN, *_SECRETS = _secret_rules(_KEYS)
_MASKS = [
	# IPTV (Xtream) stream links carry the login in the path: /live/<user>/<password>/<id>.ts
	(re.compile(r"(?i)(/(?:live|movie|series|timeshift)/)[^/\s]+/[^/\s]+/"), r"\1***/***/"),
	# an IPTV stream link inside an Enigma2 reference ('5002:0:1:0:0:0:0:0:0:0:http%3a//...:Name')
	(re.compile(r"(?i)(%3a//)[^:\s\"]+"), r"\1***"),
	# the start line of the Wi-Fi inside some Vu+ boxes; Enigma2 hides it itself only without a space in it
	(re.compile(r'(wl-config\.sh .*? -k ").*'), r"\1***"),
]


def mask(text):
	pattern, repl = _LOGIN
	text = _apply_secret_rules(_SECRETS, pattern.sub(repl, text))
	for pattern, repl in _MASKS:
		text = pattern.sub(repl, text)
	return text


# Every web link, whole: short Xtream links (host:port/<user>/<password>/<id>) and tokens in paths
# have no fixed shape, and the server name tells which provider is used (owner's security review,
# 6 Dec). Only for logs that leave the box (debug page zip); the bridge's own log keeps mask().
_LINK = re.compile(r"(?i)\b(https?)://[^\s\"'<>`]+")


def mask_export(text):
	# logins in links first: a quote inside a password would end the link too early
	pattern, repl = _LOGIN
	return mask(_LINK.sub(r"\1://***", pattern.sub(repl, text)))


class _MaskingFormatter(logging.Formatter):
	def format(self, record):
		return mask(super().format(record))


def get_logger(component):
	root = logging.getLogger("nonameos")
	if not root.handlers:
		try:
			handler = logging.handlers.RotatingFileHandler(LOG_FILE, maxBytes=256 * 1024, backupCount=2)
		except OSError:
			handler = logging.StreamHandler()
		handler.setFormatter(_MaskingFormatter("%(asctime)s %(levelname)s [%(name)s] %(message)s"))
		root.addHandler(handler)
		root.setLevel(logging.INFO)
		root.propagate = False
	return root.getChild(component)
