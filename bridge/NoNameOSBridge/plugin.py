# NoNameOS bridge: Enigma2 plugin entry. Starts the WebSocket server at boot.
from Components.ActionMap import ActionMap
from Components.config import config, ConfigSubsection, ConfigYesNo, getConfigListEntry
from Components.ConfigList import ConfigListScreen
from Plugins.Plugin import PluginDescriptor
from Screens.Screen import Screen

from . import api, apps, av, basics, boxinfo, boxsettings, bootcover, control, debugpage, dish, dishscan, guide_settings, handover, health, iptv_api, iptv_record, network, owif, picons, plugins, power, recordings, recordings_delete, recordings_play, resume, security, startfail, store, takeover, timers, tracks, tuners, updates, volume  # noqa: F401 (apps, av, boxinfo, boxsettings, dishscan, guide_settings, health, recordings, recordings_play, tracks, volume add commands)
from .auth import load_or_create_token
from .branding import product_name
from .log import get_logger
from .server import BridgeServer, VERSION

log = get_logger("plugin")

security.register(api.HANDLERS)
updates.register(api.HANDLERS)
store.register(api.HANDLERS)
plugins.register(api.HANDLERS)
iptv_api.register(api.HANDLERS)
api.iptv_now = iptv_api.now_playing  # what plays, for api.current

config.plugins.nonameos = ConfigSubsection()
config.plugins.nonameos.devmode = ConfigYesNo(default=False)

server = None


def _devmode_changed(cfg):
	if server:
		log.info("developer mode switched %s", "on" if cfg.value else "off")
		server.start(cfg.value)


def sessionstart(reason, **kwargs):
	global server
	if reason != 0 or server:
		return
	api.session = kwargs.get("session")
	updates.session = api.session
	log.info("bridge %s starting", VERSION)
	# Cover Enigma2's own screen from the first moment, before anything slow (it closes when the UI
	# takes the remote, or by itself if the UI never arrives). Not when the start-up script no longer runs:
	# the cover would hold the remote with no UI coming.
	if startfail.ui_coming():
		bootcover.start()
	startfail.start()   # tells the viewer if the start-up script gives up on our UI (never raises)
	owif.install()   # OpenWebif's screenshot and web remote work with our UI (never raises)
	try:
		server = BridgeServer(load_or_create_token())
		server.start(config.plugins.nonameos.devmode.value)
		bootcover.note("connecting")
		control.watch_service_changes(server.broadcast)
		handover.start(server.broadcast)
		power.start(server.broadcast)
		dish.start(server.broadcast)
		network.start(server.broadcast)   # a network change nobody kept goes back
		timers.start(server.broadcast)
		tuners.start(server.broadcast)
		recordings_delete.start(server.broadcast)
		updates.start(server.broadcast)
		store.start(server.broadcast)
		plugins.start(server.broadcast)
		basics.start()   # python and wget for outside installers, once
		iptv_api.start(server.broadcast)
		iptv_record.start(server.broadcast)
		takeover.start(server.broadcast)
		resume.start()  # plays the last channel again once Enigma2 is up (bug 7)
		av.sync_output_at_start(broadcast=server.broadcast)
		config.plugins.nonameos.devmode.addNotifier(_devmode_changed, initial_call=False)
	except Exception:
		log.exception("bridge failed to start")
		bootcover.close("bridge failed")   # no UI will come: show Enigma2 at once


class BridgeSetup(ConfigListScreen, Screen):
	skin = """
	<screen position="center,center" size="900,200" title="%s Bridge">
		<widget name="config" position="10,10" size="880,180" scrollbarMode="showOnDemand" />
	</screen>""" % product_name().replace("&", "&amp;").replace("<", "&lt;").replace('"', "&quot;")

	def __init__(self, session):
		Screen.__init__(self, session)
		ConfigListScreen.__init__(self, [
			getConfigListEntry(_("Developer mode (listen on the local network)"), config.plugins.nonameos.devmode),
		])
		self["actions"] = ActionMap(["SetupActions"], {"save": self.save, "ok": self.save, "cancel": self.cancel}, -2)

	def save(self):
		config.plugins.nonameos.devmode.save()
		self.close()

	def cancel(self):
		config.plugins.nonameos.devmode.cancel()
		self.close()


def main(session, **kwargs):
	session.open(BridgeSetup)


def Plugins(**kwargs):
	# Beta debug page inside OpenWebif: must be added before OpenWebif starts its web server.
	debugpage.register()
	# Recording IPTV channels: must be there before Enigma2 reads its timers.
	iptv_record.install()
	takeover.install()
	return [
		PluginDescriptor(where=PluginDescriptor.WHERE_SESSIONSTART, fnc=sessionstart),
		PluginDescriptor(name=product_name() + " Bridge", description="Bridge for the %s interface" % product_name(),
			where=PluginDescriptor.WHERE_PLUGINMENU, fnc=main),
	]
