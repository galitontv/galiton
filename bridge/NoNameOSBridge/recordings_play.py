# NoNameOS bridge: plays one recording from our Recordings screen in Enigma2's own player, and comes straight back
# (DECISIONS "Our own Recordings screen", step 2).
#   recordingPlay  {recording: id, fromStart: bool}  -> {ok} | {error}; the actual UI owner only (server.py STRICT_OWNER)
# ("recording", not "id": every message's "id" is its request number, server.py)
# Enigma2 plays and seeks. Our player is its MoviePlayer with four differences: leaving it or the end of the
# recording always goes back to our list (Enigma2 would open its own list), Exit leaves without a question (the
# place is kept), Up and Down show the bar, and it starts where the button in our list said.
# SECURITY-CRITICAL (human review):
#  - Only a number the list gave out (recordings._known) is played, never a path from a client.
#  - Enigma2's parental PIN is asked as for its own list. A handover like every other: one at a time, hold-Exit rescue.
#  - An IPTV channel of ours is closed before the recording starts and opened again after it through the normal
#    checks (iptv_api.play_last): never two connections. Not opened again in standby.
#  - Nothing is written here; Enigma2 keeps the place itself. Titles and paths are never logged.
import os

from enigma import eTimer

from . import api, handover, iptv_api, recordings
from .log import get_logger

log = get_logger("recordings")

SEEK_MS = 200            # Enigma2 can only jump once its decoder runs: try again until it takes it
SEEK_TRIES = 50
END_MS = 3000            # an IPTV recording: is it at its end? (Enigma2 is not told on every box, seen on the Trio)
END_NEAR = 5 * 90000

_class = None


def _player():
	"""Our small change to Enigma2's MoviePlayer, made at the first use (Enigma2 is up then)."""
	global _class
	if _class is not None:
		return _class
	from Screens.InfoBar import MoviePlayer

	class RecordingPlayer(MoviePlayer):
		ENABLE_RESUME_SUPPORT = False   # Enigma2's own question or notice: the viewer has chosen already

		def __init__(self, session, service, start_at=0, **more):
			MoviePlayer.__init__(self, session, service, **more)
			self.skinName = "MoviePlayer"
			self._start_at, self._tries = start_at, SEEK_TRIES
			self._seek = eTimer()
			self._seek.callback.append(self._go)
			self.onClose.append(self._seek.stop)
			if start_at > 0:
				self._seek.start(SEEK_MS, False)
			self._at, self._end = -1, eTimer()
			self._end.callback.append(self._at_end)
			self.onClose.append(self._end.stop)
			if service.getPath().endswith(".stream"):
				self._end.start(END_MS, False)

		def _go(self):
			self._tries -= 1
			seek = self.getSeek()
			if (seek is not None and seek.seekTo(self._start_at) == 0) or self._tries <= 0:
				self._seek.stop()

		def _at_end(self):
			"""The picture stands still in the last seconds: the end."""
			seek = self.getSeek() if self.seekstate == self.SEEK_STATE_PLAY else None
			length, at = (seek.getLength(), seek.getPlayPosition()) if seek is not None else ((1, 0), (1, 0))
			now = at[1] if not at[0] and not length[0] and length[1] - at[1] < END_NEAR else -1
			if now >= 0 and now == self._at:
				self._end.stop()
				self.doEofInternal(True)
			self._at = now

		def handleLeave(self, how):
			MoviePlayer.handleLeave(self, "quit")

		def leavePlayerOnExit(self):
			if self.shown or self.session.pipshown:
				MoviePlayer.leavePlayerOnExit(self)
			else:
				self.leavePlayer()

		def showMovies(self):
			self.leavePlayer()   # the recordings button: our list

		def up(self):
			if self.servicelist and self.servicelist.dopipzap:
				MoviePlayer.up(self)
			else:
				self.doShow()

		def down(self):
			if self.servicelist and self.servicelist.dopipzap:
				MoviePlayer.down(self)
			else:
				self.doShow()

	_class = RecordingPlayer
	return _class


def play(msg):
	number = msg.get("recording")
	path, local, position = recordings.known(number)
	if path is None or local and not os.path.isfile(path):
		return {"error": "recording not found"}
	start_at = 0 if msg.get("fromStart") is True else position
	from Components.ParentalControl import parentalControl
	from Screens.InfoBar import InfoBar
	session, bar = api.session, InfoBar.instance
	if bar is None:
		return {"error": "could not open"}
	wanted = recordings.service(path)

	def open_player(ref=wanted):   # "ref": Enigma2 calls it with that name after the right PIN
		iptv = iptv_api.set_aside()

		def iptv_again():
			if iptv is not None and not handover.in_standby():
				why = iptv_api.play_last(*iptv)
				if why:
					log.warning("the internet channel from before did not come back: %s", why)

		def closed(*args):
			iptv_again()
			handover.check()   # our list at once, not at the next look

		log.info("playing a recording from %s", "its start" if not start_at else "where it was left")
		try:
			session.openWithCallback(closed, _player(), ref, start_at=start_at, slist=bar.servicelist,
				lastservice=session.nav.getCurrentlyPlayingServiceOrGroup(), infobar=bar)
		except Exception:
			iptv_again()
			raise

	def opener():
		if parentalControl.isServicePlayable(wanted, open_player, session=session):
			open_player()
		return None

	return handover.open_watched("player", opener, replay=False)


api.HANDLERS["recordingPlay"] = play
