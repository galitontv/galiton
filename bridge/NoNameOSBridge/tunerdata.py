# NoNameOS bridge: tuner details for the infobar, from Enigma2's frontend data (read-only, no enigma import so it can be tested).
import re


def freq_mhz(value):
	"""Frequency in MHz from what Enigma2 gives: kHz for satellite (11778000), Hz for terrestrial/cable (474000000)."""
	try:
		v = float(value)
	except (TypeError, ValueError):
		return None
	if v <= 0:
		return None
	if v >= 100000000:  # Hz
		v /= 1000000.0
	elif v >= 1000000:  # kHz
		v /= 1000.0
	return int(round(v))


POLARITY = {0: "H", 1: "V", 2: "L", 3: "R"}


def polarity(value):
	"""H, V, L or R for a satellite transponder; "" when unknown."""
	if isinstance(value, bool):
		return ""
	if isinstance(value, int):
		return POLARITY.get(value, "")
	if isinstance(value, str) and value:
		first = value.strip()[:1].upper()
		return first if first in ("H", "V", "L", "R") else ""
	return ""


def symbol_rate(value):
	"""Symbol rate in kS/s (29700) from Enigma2's symbols per second (29700000); None when unknown."""
	try:
		v = int(value)
	except (TypeError, ValueError):
		return None
	if v <= 0:
		return None
	return int(round(v / 1000.0)) if v >= 100000 else v


def pid(value):
	"""A PID or service id (0-65535) from iServiceInformation; None for -1 or anything odd."""
	if isinstance(value, bool) or not isinstance(value, int):
		return None
	return value if 0 <= value <= 0xFFFF else None


def frame_rate(value):
	"""Frames per second (25, 29.97) from iServiceInformation.sFrameRate, which is in thousandths (25000)."""
	if isinstance(value, bool) or not isinstance(value, int) or value <= 0:
		return None
	fps = value / 1000.0 if value >= 1000 else float(value)
	if fps > 300:
		return None
	return int(fps) if fps == int(fps) else round(fps, 2)


SAT_POSITION = re.compile(r"\s*\(\s*\d+(?:\.\d+)?\s*[EW]\s*\)\s*$", re.I)


def sat_name(value):
	"""The satellite's name from the box's list without the position at the end
	("Astra 1KR/1L/1M/1N (19.2E)" -> "Astra 1KR/1L/1M/1N"); "" when unknown."""
	if not isinstance(value, str):
		return ""
	name = SAT_POSITION.sub("", value).strip()
	return "" if name.upper() in ("", "N/A") else name[:60]


def tuner_kind(value):
	"""DVB-S, DVB-T or DVB-C from the frontend data's type text; "" when unknown."""
	text = str(value or "").upper().replace("_", "-")
	for kind in ("DVB-S", "DVB-T", "DVB-C", "ATSC"):
		if text.startswith(kind):
			return kind
	return ""
