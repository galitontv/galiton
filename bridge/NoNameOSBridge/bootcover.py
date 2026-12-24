# NoNameOS bridge: start-up cover (docs/DECISIONS.md "Start-up cover screen").
# When Enigma2 starts or restarts, its own screen shows for a few seconds before our UI takes the
# remote. This draws our boot screen (logo + progress bar + one status line) on top from the moment
# the bridge starts, catches every remote key, and closes when the UI has the remote, so the viewer
# never sees Enigma2's screen or acts on it by mistake.
#
# The bar follows REAL steps, never a timer, so it cannot lie:
#   software    the bridge started, Enigma2 is coming up          (cover appears)
#   connecting  the bridge is listening for the UI
#   tuning      the last channel is being played again (resume.py)
#   loading     the UI connected and is taking the remote (ownership uiAcquire)
#   done        the UI confirmed it holds the remote (uiReady)    -> cover closes
# Between steps the bar creeps slowly toward the next step's cap and stops, so it keeps moving without
# ever reaching 100 % early. If a step lasts a long time the line changes to "Still starting…".
#
# Safety: the cover never traps the viewer. It closes itself after WATCHDOG_S even if the UI never
# arrives (crash, autostart gave up, this box cannot draw the UI), leaving plain Enigma2 usable; it is
# not shown when autostart is off, when the start-up script no longer runs (startfail.ui_coming) or the
# first-start wizard has not run; it closes if the box goes to
# standby. It holds the remote only until the UI acquires it (before_acquire releases it in time).
#
# The Progress class below has no enigma import, so the ordering and the text are unit-tested on the PC.

from .branding import product_name
from .log import get_logger

log = get_logger("bootcover")

NAME = product_name()   # from the branding file, so a rename needs no change here

# key, percent on entering the step, cap the bar creeps toward before the next step, status line.
# gettext _() is applied when the line is shown (English until the bridge ships a translation).
STAGES = [
	("software", 15, 34, "Starting the TV software…"),
	("connecting", 38, 56, "Connecting " + NAME + "…"),
	("tuning", 60, 74, "Tuning your last channel…"),
	("loading", 80, 96, "Loading " + NAME + "…"),
	("done", 100, 100, ""),
]
_ORDER = {key: i for i, (key, _p, _c, _t) in enumerate(STAGES)}

SLOW_AFTER_S = 20          # a step this long: the line changes so the screen never looks frozen
SLOW_LINE = "Still starting… this can take up to a minute."
CREEP_STEP = 1             # percent added on each creep tick
CREEP_MS = 180             # creep tick
REPAINT_TICKS = 2          # every 2nd tick (360 ms) the whole cover is drawn again, see _tick
WATCHDOG_S = 90            # close the cover even if the UI never arrives


class Progress(object):
	"""Pure model: the current percent and status line from the step reached and how long it has run.
	A clock (seconds) is injected so the tests do not wait."""

	def __init__(self, now=0.0):
		self.index = 0
		self.percent = STAGES[0][1]
		self.entered = now

	def enter(self, stage, now):
		"""Move to a step. Never goes backwards (a later event cannot undo an earlier one) and never
		lowers the bar. Returns True when the step actually changed."""
		i = _ORDER.get(stage)
		if i is None or i <= self.index:
			return False
		self.index = i
		self.percent = max(self.percent, STAGES[i][1])
		self.entered = now
		return True

	def creep(self, now):
		"""Edge the bar toward the current step's cap without reaching the next step. Returns the percent."""
		cap = STAGES[self.index][2]
		if self.percent < cap:
			self.percent = min(cap, self.percent + CREEP_STEP)
		return self.percent

	@property
	def done(self):
		return self.index >= _ORDER["done"]

	def line(self, now):
		"""The status line; after a long wait on one step it becomes the reassuring line."""
		if self.done:
			return ""
		text = STAGES[self.index][3]
		if now - self.entered >= SLOW_AFTER_S:
			return SLOW_LINE
		return text


# --- what the cover draws ----------------------------------------------------------------------------
# Pictures from the branding package. The background is the boot picture (map, logo, island light), so the
# cover and the boot logo before it look the same; it already holds the logo, so no logo is drawn on top.
# Older branding packages have only the logo picture; without any picture the name is drawn as text.
BACKGROUND_FILE = "/usr/share/nonameos/galiton-bootpicture-map.png"
LOGO_FILE = "/usr/share/nonameos/galiton-logo-cover.png"
BG_COLOR = "#050d13"     # the picture's sea colour, also the plain cover's colour

_SKIN = """
<screen name="NoNameOSBootCover" position="0,0" size="1920,1080" flags="wfNoBorder" backgroundColor="%(bg)s" zPosition="20">
	%(back)s
	%(brand)s
	<widget name="bar" position="640,600" size="640,10" borderWidth="0" backgroundColor="#1f2a33"
		foregroundColor="#2f7fd6" zPosition="2" />
	<widget name="line" position="560,636" size="800,60" font="Regular;30" halign="center" valign="center"
		transparent="1" foregroundColor="#c9d6df" backgroundColor="%(bg)s" zPosition="2" />
</screen>"""
_BACK_PICTURE = """<ePixmap position="0,0" size="1920,1080" pixmap="%s" zPosition="0" />"""
_BACK_PLAIN = """<eLabel position="0,0" size="1920,1080" backgroundColor="%s" zPosition="0" />"""
_BRAND_TEXT = """<widget name="brand" position="560,430" size="800,150" font="Regular;110" halign="center" valign="center"
	transparent="1" foregroundColor="#f3f6f8" backgroundColor="%s" zPosition="1" />"""
_BRAND_LOGO = """<widget name="brand" position="603,405" size="714,160" pixmap="%s" alphatest="blend" zPosition="1" />"""


def cover_skin(has_background, has_logo):
	"""The cover's skin and what the "brand" widget is: None (the background holds the logo), "logo" or
	"text". Pure, so the PC tests check that the logo is never drawn twice."""
	if has_background:
		return _SKIN % {"bg": BG_COLOR, "back": _BACK_PICTURE % BACKGROUND_FILE, "brand": ""}, None
	back = _BACK_PLAIN % BG_COLOR
	if has_logo:
		return _SKIN % {"bg": BG_COLOR, "back": back, "brand": _BRAND_LOGO % LOGO_FILE}, "logo"
	return _SKIN % {"bg": BG_COLOR, "back": back, "brand": _BRAND_TEXT % BG_COLOR}, "text"


# --- on the box ------------------------------------------------------------------------------------
# Everything below needs Enigma2 and is loaded only there (like resume.py and handover.py).

_cover = None     # the controller instance while the cover is up, else None


def should_show():
	"""Not when the viewer switched our UI off, and not before Enigma2's first-start wizard has run
	(the box must show the wizard, not our cover)."""
	import os
	from Components.config import config
	if os.path.exists("/etc/enigma2/nonameos/no-autostart"):
		return False
	firstrun = getattr(getattr(config.misc, "firstrun", None), "value", 0)
	return not firstrun


def start(broadcast=None):
	"""Called from sessionstart. Opens the cover unless it should not be shown."""
	global _cover
	if _cover is not None:
		return
	try:
		if not should_show():
			log.info("start-up cover not shown (autostart off or first-start wizard)")
			return
		_cover = _Controller()
		_cover.open()
	except Exception:
		log.exception("start-up cover could not open; Enigma2 stays visible")
		_cover = None


def showing():
	return _cover is not None


def note(stage):
	"""A real step was reached (called from server, resume, ownership)."""
	if _cover is not None:
		_cover.note(stage)


def before_acquire():
	"""Called from ownership just before it locks the remote for the UI: let go of the remote so the
	UI can take it, but keep the picture until the UI has drawn (uiReady closes it)."""
	if _cover is not None:
		_cover.release_remote()


def close(reason="done"):
	global _cover
	if _cover is not None:
		_cover.close(reason)
		_cover = None


class _Controller(object):
	def __init__(self):
		from enigma import eTimer
		from . import api
		self.session = api.session
		self.dialog = None
		self.locked = False
		self.progress = Progress(self._now())
		self._creep = eTimer()
		self._creep.callback.append(self._tick)
		self._watchdog = eTimer()
		self._watchdog.callback.append(lambda: close("timeout"))
		self._ticks = 0

	def _now(self):
		import time
		return time.monotonic()

	def open(self):
		from enigma import eRCInput
		self.dialog = self.session.instantiateDialog(BootCover)
		self.dialog.show()
		# Hold the remote so no key reaches Enigma2 while the cover is up. Released in before_acquire().
		try:
			rc = eRCInput.getInstance()
			if not rc.islocked():
				rc.lock()
				self.locked = True
		except Exception:
			log.exception("could not hold the remote for the cover")
		self._refresh()
		self._creep.start(CREEP_MS, False)
		self._watchdog.start(WATCHDOG_S * 1000, True)
		log.info("start-up cover shown")

	def note(self, stage):
		if self.progress.enter(stage, self._now()):
			self._refresh()
			if self.progress.done:
				close("ui ready")

	def release_remote(self):
		from enigma import eRCInput
		if self.locked:
			try:
				eRCInput.getInstance().unlock()
			except Exception:
				log.exception("could not release the remote from the cover")
			self.locked = False
			log.info("cover released the remote for the UI")

	def _tick(self):
		# Close if the box went to standby (it is not starting the UI then).
		try:
			import Screens.Standby
			if Screens.Standby.inStandby is not None:
				close("standby")
				return
		except Exception:
			pass
		self.progress.creep(self._now())
		self._refresh()
		# Boxes where our UI and Enigma2's menus share one screen layer (Trio 4K: /dev/fb0): when the UI's
		# graphics start, they wipe that layer, cover included, about 2 s before the UI's first picture
		# (bare video, seen on the Trio after a reboot). Enigma2 only redraws what changed (the bar), so
		# the whole cover is drawn again now and then, which repairs a wipe within 360 ms.
		self._ticks += 1
		if self._ticks % REPAINT_TICKS == 0 and self.dialog is not None:
			try:
				self.dialog.instance.invalidate()
			except Exception:
				pass

	def _refresh(self):
		if self.dialog is None:
			return
		try:
			self.dialog.set(int(self.progress.percent), _text(self.progress.line(self._now())))
		except Exception:
			log.exception("could not update the cover")

	def close(self, reason):
		self._creep.stop()
		self._watchdog.stop()
		self.release_remote()
		if self.dialog is not None:
			try:
				self.dialog.hide()
				self.session.deleteDialog(self.dialog)
			except Exception:
				log.exception("could not remove the cover")
			self.dialog = None
		log.info("start-up cover closed (%s)", reason)


def _text(line):
	"""Translate the line through Enigma2's gettext if a translation is installed, else English."""
	if not line:
		return ""
	try:
		return _(line)
	except Exception:
		return line


try:
	from Screens.Screen import Screen
	from Components.Label import Label
	from Components.ProgressBar import ProgressBar

	class BootCover(Screen):
		# Full screen, drawn on top of Enigma2: the boot picture (see cover_skin), one status line and the bar.
		# No action map: the remote is held by the controller, so no key reaches here or Enigma2.
		# Pictures come from the branding package (no fonts or colours to match on Enigma2's side); a missing
		# file falls back to the logo alone, then to the plain name, so the cover never breaks.

		def __init__(self, session):
			import os
			self.skin, brand = cover_skin(os.path.isfile(BACKGROUND_FILE), os.path.isfile(LOGO_FILE))
			Screen.__init__(self, session)
			if brand == "logo":
				from Components.Pixmap import Pixmap
				self["brand"] = Pixmap()
			elif brand == "text":
				self["brand"] = Label(NAME)
			self["line"] = Label("")
			self["bar"] = ProgressBar()
			self["bar"].setRange((0, 100))

		def set(self, percent, line):
			self["bar"].setValue(percent)
			self["line"].setText(line)
except ImportError:
	# On the PC (no Enigma2) only the Progress model and its tests are used.
	BootCover = None
