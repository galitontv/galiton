# NoNameOS bridge: a few of Enigma2's own settings, for our Settings screens (bridge 0.32.0;
# DECISIONS "Our own screens for five simple settings before beta", owner 25 Nov): the preferred audio
# and subtitle language (first choice of Enigma2's automatic language selection) and the time zone.
# SECURITY-CRITICAL (human review): writes Enigma2 settings. Rules:
#  - Only the four entries in ENTRIES; nothing else can be read or written here.
#  - Only values from Enigma2's own list for that entry are accepted.
#  - Enigma2's own config objects are used (value, save, configfile.save); their notifiers apply the
#    change (the time zone is activated when it is saved).
#  - Writing needs the remote's owner (server.py OWNER_ONLY); reading is open to signed-in clients.
from . import api
from .log import get_logger

log = get_logger("boxsettings")

# Our key -> where it lives in Enigma2's config
ENTRIES = {
	"audioLanguage": ("autolanguage", "audio_autoselect1"),
	"subtitleLanguage": ("autolanguage", "subtitle_autoselect1"),
	"timezoneArea": ("timezone", "area"),
	"timezone": ("timezone", "val"),
}


def _config():
	from Components.config import config
	return config


def _element(key):
	group, name = ENTRIES[key]
	return getattr(getattr(_config(), group, None), name, None)


def _choices(element):
	# [[value, Enigma2's label], ...]; labels are Enigma2's (English) and only shown when ours has none
	out = []
	try:
		for c in element.choices.choices:
			if isinstance(c, (tuple, list)):
				out.append([str(c[0]), str(c[1])])
			else:
				out.append([str(c), str(c)])
	except Exception:
		out.append([str(element.value), str(element.value)])
	return out


def box_settings(msg=None):
	reply = {}
	for key in ENTRIES:
		element = _element(key)
		if element is not None:
			reply[key] = {"value": str(element.value), "choices": _choices(element)}
	return {"settings": reply}


def box_setting_set(msg):
	key, value = msg.get("key"), msg.get("value")
	if key not in ENTRIES:
		return {"error": "unknown setting"}
	element = _element(key)
	if element is None:
		return {"error": "not on this box"}
	if not isinstance(value, str) or value not in [c[0] for c in _choices(element)]:
		return {"error": "value not offered by this box"}
	if str(element.value) != value:
		element.value = value
		element.save()   # Enigma2's notifier applies it (a new area also changes the time zone list)
		if key == "timezoneArea":
			zone = _element("timezone")
			if zone is not None:
				zone.save()   # the area's first or default zone becomes active too
		from Components.config import configfile
		configfile.save()
		log.info("%s set to %s", key, value)
	return box_settings()


api.HANDLERS.update({"boxSettings": box_settings, "boxSettingSet": box_setting_set})
