# SECURITY-CRITICAL: bridge token. Needs human review.
import hmac
import os
import secrets

from .log import get_logger

TOKEN_DIR = "/etc/enigma2/nonameos"
TOKEN_FILE = TOKEN_DIR + "/token"

log = get_logger("auth")


def load_or_create_token():
	try:
		with open(TOKEN_FILE) as f:
			token = f.read().strip()
		if len(token) >= 32:
			return token
		log.warning("token file too short, making a new one")
	except FileNotFoundError:
		log.info("no token yet, making one")
	os.makedirs(TOKEN_DIR, mode=0o700, exist_ok=True)
	token = secrets.token_urlsafe(32)
	fd = os.open(TOKEN_FILE, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
	with os.fdopen(fd, "w") as f:
		f.write(token + "\n")
	os.chmod(TOKEN_FILE, 0o600)
	log.info("token created")
	return token


def token_ok(expected, given):
	if not isinstance(given, str):
		return False
	return hmac.compare_digest(expected.encode(), given.encode())
