# SECURITY-CRITICAL (human review): every profile id the bridge stores or looks up passes here.
# NoNameOS bridge: profile ids (docs/DECISIONS.md "Profiles: first profile now, multi-profiles later").
# Only "default" exists for now; the UI's settings store uses the same rule. A profile id is used as
# an SQL parameter and as a key in last-channel.json, and never in a file path; this strict check
# keeps it that way when profiles arrive (no "/", "..", spaces, capitals, other scripts, line breaks).
# Later (design only): the UI sends "profileSet" after taking the remote (STRICT_OWNER) and
# "profileDelete" removes a profile's per-profile data.
import re

DEFAULT = "default"
# \Z is the very end (Python's $ would also accept a line break at the end)
_PATTERN = re.compile(r"\A[a-z0-9][a-z0-9-]{0,31}\Z")


class BadProfile(ValueError):
	pass


def valid(pid):
	"""Small Latin letters, digits and dashes, starting with a letter or digit, at most 32."""
	return isinstance(pid, str) and _PATTERN.match(pid) is not None


def check(pid):
	"""The id itself if it is well formed, else BadProfile."""
	if not valid(pid):
		raise BadProfile("bad profile")
	return pid
