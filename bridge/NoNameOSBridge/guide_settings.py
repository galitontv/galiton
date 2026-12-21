# NoNameOS bridge: Settings -> Channels & tuner -> Programme guide (DECISIONS "Automatic guide updates",
# step 3; bridge 0.43.0). One switch and one time for both daily guide updates: EPG Import's own
# import (satellite/terrestrial guide from the sources the user chose) and our daily IPTV refresh.
# SECURITY-CRITICAL (human review): writes Enigma2 settings. Rules:
#  - Only two of EPG Import's settings are ever written: on/off (config.plugins.epgimport.enabled) and
#    the time (config.plugins.epgimport.wakeup). Its sources stay the user's choice (its own screen,
#    handover "epgsources"); nothing else of EPG Import is read or written here.
#  - The time must be "HH:MM" and the switch a real true/false; anything else is refused.
#  - Enigma2's own config objects are used (value, save, configfile.save), then EPG Import's own timer
#    is moved the way its settings screen does it (autoStartTimer.update(clock=True)).
#  - "Update now" starts EPG Import's import the way its own "EPG import now" does (only with sources
#    chosen and none running) and queues every IPTV account (iptv_api.update_all: one after another,
#    not while an IPTV channel plays; only the providers the user added are contacted).
#  - Changing anything needs the actual remote owner (server.py STRICT_OWNER); reading is open to
#    signed-in clients and holds no login, link or source address.
from . import api, iptv_api, iptv_daily, iptv_e2guide
from .log import get_logger

log = get_logger("guide")


def _epgimport_config():
	"""EPG Import's settings section, or None when the plugin is not installed or not loaded yet."""
	try:
		from Components.config import config
		section = config.plugins.epgimport
		section.enabled, section.wakeup  # both must exist
		return section
	except Exception:
		return None


def _epgimport_plugin():
	try:
		from Plugins.Extensions.EPGImport import plugin
		return plugin
	except Exception:
		return None


def _clock(value):
	"""EPG Import's clock value ([hour, minute]) -> "HH:MM", or "" when it is not one."""
	try:
		h, m = int(value[0]), int(value[1])
	except (TypeError, ValueError, IndexError):
		return ""
	return "%02d:%02d" % (h, m) if 0 <= h <= 23 and 0 <= m <= 59 else ""


def _sources():
	"""How many guide sources the user chose in EPG Import (names only, counted), or 0."""
	try:
		from Plugins.Extensions.EPGImport import EPGConfig
		chosen = EPGConfig.loadUserSettings().get("sources") or []
		return len(chosen)
	except Exception:
		return 0


def _running(plugin):
	try:
		return bool(plugin.epgimport.isImportRunning())
	except Exception:
		return False


def guide_settings(msg=None):
	daily = iptv_api.daily_settings()
	reply = {"on": daily["on"], "time": daily["time"], "iptv": iptv_api.guide_status()}
	section = _epgimport_config()
	if section is not None:
		plugin = _epgimport_plugin()
		reply["epgimport"] = {
			"on": bool(section.enabled.value), "time": _clock(section.wakeup.value),
			"sources": _sources(), "running": _running(plugin) if plugin else False,
			"last": iptv_e2guide.last_import(),
		}
	return {"guide": reply}


def guide_setting_set(msg):
	on, hhmm = msg.get("on"), msg.get("time")
	if not isinstance(on, bool):
		return {"error": "on must be true or false"}
	parsed = iptv_daily.parse_time(hhmm)
	if not parsed:
		return {"error": "time must be HH:MM"}
	iptv_api.set_daily(on, hhmm)
	section = _epgimport_config()
	if section is not None:
		changed = False
		if bool(section.enabled.value) != on:
			section.enabled.value = on
			section.enabled.save()
			changed = True
		if _clock(section.wakeup.value) != hhmm:
			section.wakeup.value = [parsed[0], parsed[1]]
			section.wakeup.save()
			changed = True
		if changed:
			from Components.config import configfile
			configfile.save()
			plugin = _epgimport_plugin()
			timer = getattr(plugin, "autoStartTimer", None) if plugin else None
			if timer is not None:
				try:
					timer.update(clock=True)   # as EPG Import's own settings screen does after a save
				except Exception:
					log.exception("EPG Import's timer could not be moved (it moves at the next start)")
			log.info("EPG Import's daily import set %s at %s", "on" if on else "off", hhmm)
	return guide_settings()


def guide_update_now(msg=None):
	started = {"epgimport": False, "iptv": False}
	plugin = _epgimport_plugin()
	timer = getattr(plugin, "autoStartTimer", None) if plugin else None
	if timer is not None and _sources() and not _running(plugin):
		try:
			timer.runImport()   # EPG Import's own "EPG import now": its chosen sources only
			started["epgimport"] = True
			log.info("Update now: EPG Import started")
		except Exception:
			log.exception("Update now: EPG Import did not start")
	if iptv_api.guide_status()["accounts"]:
		iptv_api.update_all()
		started["iptv"] = True
	reply = guide_settings()
	reply["started"] = started
	return reply


api.HANDLERS.update({"guideSettings": guide_settings, "guideSettingSet": guide_setting_set,
	"guideUpdateNow": guide_update_now})
