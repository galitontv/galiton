# NoNameOS bridge: sound volume and mute while our UI holds the remote.
# Uses Enigma2's own volume control (eDVBVolumecontrol), so the level is the one Enigma2 uses and
# keeps; config.audio.volume is updated so Enigma2 saves it as usual when it shuts down.
from enigma import eDVBVolumecontrol

from . import api
from .log import get_logger

log = get_logger("volume")


def _state(ctl):
	return {"level": ctl.getVolume(), "muted": bool(ctl.isMuted())}


def _remember(ctl):
	try:
		from Components.config import config
		config.audio.volume.value = ctl.getVolume()
	except Exception:
		pass


def volume(msg):
	return _state(eDVBVolumecontrol.getInstance())


def volume_step(msg):
	step = msg.get("step")
	if step not in (1, -1):
		return {"error": "step must be 1 or -1"}
	ctl = eDVBVolumecontrol.getInstance()
	try:
		from Components.config import config
		size = int(config.audio.volume_stepsize.value)
	except Exception:
		size = 5
	if ctl.isMuted():
		ctl.volumeToggleMute()   # changing the volume ends mute, as on any TV
	if step > 0:
		ctl.volumeUp(size, size)
	else:
		ctl.volumeDown(size, size)
	_remember(ctl)
	return _state(ctl)


def volume_mute(msg):
	ctl = eDVBVolumecontrol.getInstance()
	ctl.volumeToggleMute()
	log.info("mute %s", "on" if ctl.isMuted() else "off")
	return _state(ctl)


api.HANDLERS.update({"volume": volume, "volumeStep": volume_step, "volumeMute": volume_mute})
