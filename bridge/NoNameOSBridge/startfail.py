# Galiton bridge: "could not start" message (docs/DECISIONS.md "Start-up failure message", owner 14 Dec).
# When the start-up script gives up on our UI (nonameos-boot: the box cannot draw it, or it stopped three
# times), it leaves a note in RAM (/tmp/nonameos-start-failed: "nogpu" or "crashed"). Enigma2 still works,
# so the bridge tells the viewer in Enigma2's own message box, once per power on:
#   why the UI is not there, that the receiver still works, and how to send the log for the forum
#   (the debug page on a phone when OpenWebif's login is on, or a USB stick).
# Choices: Save the log to a USB stick, Try again, Close, Don't show this again.
#
# Enigma2 starts again after that (a plugin's installer restarts it; found 23 Dec: the start-up cover then held
# the remote for 90 s with no UI coming): ui_coming() says whether the start-up script still runs, so the cover
# is only shown when our UI really comes; after "crashed" the script is started again, once per power on.
#
# Light: one file check every CHECK_S seconds while Enigma2 runs (the start-up script can give up at any
# time, also hours later); it stops once the message was shown. The check only looks for the note. The log zip is the debug page's (every file masked);
# it is built in a worker thread and written only to a drive of the box (never a network share).
# Texts in English, French and Arabic, by Enigma2's menu language (the wizard has not run on such a box).
#
# Everything above the "on the box" line has no Enigma2 import and is tested on the PC.

import os
import time

from .branding import product_name, tested_boxes
from .log import get_logger

log = get_logger("startfail")

NAME = product_name()
NOTE_FILE = "/tmp/nonameos-start-failed"          # written by nonameos-boot when it gives up
SHOWN_FILE = "/tmp/nonameos-start-failed.shown"   # shown once per power on (an Enigma2 restart keeps it)
NEVER_FILE = "/etc/enigma2/nonameos/no-start-failed-message"   # "Don't show this again"
INFO_FILE = "/usr/lib/enigma.info"
UI_INIT = "/etc/init.d/nonameos-ui"
HELPER_PID = "/var/run/nonameos-boot.pid"         # written by nonameos-boot while it runs
RETRIED_FILE = "/tmp/nonameos-start-retried"      # started again by itself once per power on, never in a loop
REASONS = ("nogpu", "crashed")
CHECK_S = 5
TITLE_SIZE = {"fr": 64}   # French is longer: 72 px does not fit the 940 px title space

TEXTS = {
	"en": {
		"reason_nogpu": "It cannot draw its screens on this receiver: this model is not supported yet.",
		"reason_crashed": "It stopped three times while starting, so your receiver went back to Enigma2.",
		"chip": "This receiver model has never been tested",
		"panel": "Help us: send the log",
		"panel_desc": "Post it in the forum thread. Passwords and links are hidden in it.",
		"open_on": "On a phone or computer, open",
		"hints": "OK  Choose        Exit  Close",
		"saved_title": "Log saved",
		"saved_note": "Passwords and web links are hidden. It still holds channel names and network details: look inside before you post it.",
		"nodrive_title": "No USB stick found",
		"back": "Back",
		"hints_back": "OK  Back",
		"title": "%(name)s could not start",
		"nogpu": "%(name)s cannot draw its screens on this receiver: this model is not supported yet.",
		"crashed": "%(name)s stopped three times while starting, so the receiver went back to Enigma2.",
		"untested": "This receiver model has never been tested with %(name)s.",
		"works": "Your receiver still works with Enigma2's own screens.",
		"help": "To help us, please send the log on the forum:",
		"web": "- on a phone or computer, open http://%(ip)s/tools (the box's password) and download the logs,",
		"usb": "- or choose \"Save the log to a USB stick\" below.",
		"save": "Save the log to a USB stick",
		"retry": "Try again",
		"close": "Close",
		"never": "Don't show this again",
		"saving": "Saving the log…",
		"saved": "The log was saved to %(path)s.\nIt hides passwords and web links, but holds channel names and network details: look inside before posting it.",
		"nodrive": "No USB stick or hard disk found. Plug one in and choose Save again.",
		"busy": "The log is already being saved: wait a moment.",
		"savefail": "The log could not be saved.",
	},
	"fr": {
		"reason_nogpu": "Il ne peut pas afficher ses écrans sur ce récepteur : ce modèle n'est pas encore pris en charge.",
		"reason_crashed": "Il s'est arrêté trois fois au démarrage, votre récepteur est donc revenu à Enigma2.",
		"chip": "Ce modèle de récepteur n'a jamais été testé",
		"panel": "Aidez-nous : envoyez le journal",
		"panel_desc": "Publiez-le dans le sujet du forum. Les mots de passe et les liens y sont masqués.",
		"open_on": "Sur un téléphone ou un ordinateur, ouvrez",
		"hints": "OK  Choisir        Exit  Fermer",
		"saved_title": "Journal enregistré",
		"saved_note": "Les mots de passe et les liens web sont masqués. Il contient encore les noms des chaînes et des informations réseau : regardez-le avant de le publier.",
		"nodrive_title": "Aucune clé USB trouvée",
		"back": "Retour",
		"hints_back": "OK  Retour",
		"title": "%(name)s n'a pas pu démarrer",
		"nogpu": "%(name)s ne peut pas afficher ses écrans sur ce récepteur : ce modèle n'est pas encore pris en charge.",
		"crashed": "%(name)s s'est arrêté trois fois au démarrage, le récepteur est donc revenu à Enigma2.",
		"untested": "Ce modèle de récepteur n'a jamais été testé avec %(name)s.",
		"works": "Votre récepteur fonctionne toujours avec les écrans d'Enigma2.",
		"help": "Pour nous aider, envoyez le journal sur le forum :",
		"web": "- sur un téléphone ou un ordinateur, ouvrez http://%(ip)s/tools (mot de passe du récepteur) et téléchargez les journaux,",
		"usb": "- ou choisissez « Enregistrer le journal sur une clé USB » ci-dessous.",
		"save": "Enregistrer le journal sur une clé USB",
		"retry": "Réessayer",
		"close": "Fermer",
		"never": "Ne plus afficher",
		"saving": "Enregistrement du journal…",
		"saved": "Le journal a été enregistré dans %(path)s.\nLes mots de passe et les liens web sont masqués, mais il contient les noms des chaînes et des informations réseau : regardez-le avant de le publier.",
		"nodrive": "Aucune clé USB ni disque dur trouvé. Branchez-en un et choisissez à nouveau Enregistrer.",
		"busy": "Le journal est déjà en cours d'enregistrement : patientez un instant.",
		"savefail": "Le journal n'a pas pu être enregistré.",
	},
	"ar": {
		"reason_nogpu": "لا يستطيع عرض شاشاته على هذا الجهاز: هذا الطراز غير مدعوم بعد.",
		"reason_crashed": "توقف ثلاث مرات أثناء التشغيل، فرجع جهازك إلى Enigma2.",
		"chip": "لم تتم تجربة هذا الطراز من قبل",
		"panel": "ساعدنا: أرسل السجل",
		"panel_desc": "انشره في موضوع المنتدى. كلمات السر والروابط مخفية فيه.",
		"open_on": "من هاتف أو حاسوب، افتح",
		"hints": "OK  اختيار        Exit  إغلاق",
		"saved_title": "تم حفظ السجل",
		"saved_note": "كلمات السر وروابط الويب مخفية، لكنه يحتوي على أسماء القنوات ومعلومات الشبكة: راجعه قبل نشره.",
		"nodrive_title": "لم يتم العثور على فلاشة USB",
		"back": "رجوع",
		"hints_back": "OK  رجوع",
		"title": "تعذّر تشغيل %(name)s",
		"nogpu": "لا يستطيع %(name)s عرض شاشاته على هذا الجهاز: هذا الطراز غير مدعوم بعد.",
		"crashed": "توقف %(name)s ثلاث مرات أثناء التشغيل، فرجع الجهاز إلى Enigma2.",
		"untested": "لم تتم تجربة هذا الطراز مع %(name)s من قبل.",
		"works": "جهازك ما زال يعمل بشاشات Enigma2 الأصلية.",
		"help": "لمساعدتنا، أرسل السجل في المنتدى:",
		"web": "- من هاتف أو حاسوب، افتح http://%(ip)s/tools (كلمة سر الجهاز) وحمّل السجلات،",
		"usb": "- أو اختر «حفظ السجل على فلاشة USB» في الأسفل.",
		"save": "حفظ السجل على فلاشة USB",
		"retry": "إعادة المحاولة",
		"close": "إغلاق",
		"never": "عدم الإظهار مجددًا",
		"saving": "جارٍ حفظ السجل…",
		"saved": "تم حفظ السجل في %(path)s.\nكلمات السر وروابط الويب مخفية فيه، لكنه يحتوي على أسماء القنوات ومعلومات الشبكة: راجعه قبل نشره.",
		"nodrive": "لم يتم العثور على فلاشة USB أو قرص صلب. أدخل واحدًا واختر الحفظ مرة أخرى.",
		"busy": "السجل قيد الحفظ: انتظر قليلًا.",
		"savefail": "تعذّر حفظ السجل.",
	},
}


def lang_of(osd_language):
	"""Enigma2's menu language ("fr_FR", "ar_AE", ...) to one of our three; English otherwise."""
	code = (osd_language or "")[:2].lower()
	return code if code in TEXTS else "en"


def text(lang, key, **values):
	values.setdefault("name", NAME)
	return TEXTS.get(lang, TEXTS["en"])[key] % values


def read_note(path=NOTE_FILE):
	"""The reason the start-up script left ("nogpu" or "crashed"), or None."""
	try:
		with open(path) as f:
			reason = f.read().strip()
	except OSError:
		return None
	return reason if reason in REASONS else None


def helper_running(pidfile=HELPER_PID, proc="/proc"):
	"""Whether the start-up script (nonameos-boot) runs: only then does our UI come."""
	try:
		with open(pidfile) as f:
			pid = int(f.read())
		with open("%s/%d/cmdline" % (proc, pid), "rb") as f:   # a stale number may belong to another program
			return b"nonameos-boot" in f.read()
	except (OSError, ValueError):
		return False


def machine(path=INFO_FILE):
	"""The box's OpenPLi machine name ("vuzero4k"), from Enigma2's own info file; "" if unknown."""
	try:
		with open(path) as f:
			for line in f:
				key, _sep, value = line.strip().partition("=")
				if key == "machinebuild":
					return value.strip().strip("'\"")
	except OSError:
		pass
	return ""


def message(lang, reason, tested, ip, web_login):
	"""The whole message. The phone link only when OpenWebif's login is on (the debug page refuses
	otherwise) and the box has an address."""
	lines = [text(lang, reason)]
	if not tested:
		lines.append(text(lang, "untested"))
	lines += ["", text(lang, "works"), "", text(lang, "help")]
	if web_login and ip:
		lines.append(text(lang, "web", ip=ip))
	lines.append(text(lang, "usb"))
	return "\n".join(lines)


def choices(lang):
	return [(text(lang, k), k) for k in ("save", "retry", "close", "never")]


def pick_drive(points):
	"""Where to save: the USB stick first, then the hard disk, then any other drive of the box."""
	if not points:
		return None
	order = {"/media/usb": 0, "/media/hdd": 1}
	return sorted(points, key=lambda p: (order.get(p, 2), p))[0]


def zip_name(now=None):
	return "%s-logs-%s.zip" % (NAME.lower().replace(" ", "-"), time.strftime("%Y%m%d-%H%M%S", time.localtime(now)))


def save_zip(data, folder, name):
	"""Writes the zip to the drive (worker thread). Returns the full path."""
	path = os.path.join(folder, name)
	tmp = path + ".part"
	with open(tmp, "wb") as f:
		f.write(data)
		f.flush()
		os.fsync(f.fileno())
	os.rename(tmp, path)
	return path


# --- the full-screen Galiton look (owner 14 Dec: mockup B) -------------------------------------------
# Drawn by Enigma2 (our UI is not there), 1920x1080 like the start-up cover. The fonts and pictures come
# from the branding package (branding/startfail/, build/tools/make_startfail_art.py); without them the
# plain Enigma2 message box above is shown instead.
ART = "/usr/share/nonameos/startfail"
FONT_FILES = {"GalitonRegular": "ReadexPro-Regular.ttf", "GalitonSemiBold": "ReadexPro-SemiBold.ttf"}
COLOR = {"bg": "#07121a", "panel": "#0f1f2b", "raised": "#16293a", "text": "#f3f6f8", "dim": "#a3b3bf",
         "accent": "#7db8f3", "amber": "#f2b13d", "chip": "#28281f", "line": "#1f2a32", "border": "#273541"}
BUTTONS = ("save", "retry", "close", "never")
BTN_Y0, BTN_H, BTN_GAP = 530, 70, 14


def _box(x, y, w, h, rtl):
	"""A box given left-to-right, mirrored for Arabic (x from the right edge)."""
	return ((1920 - x - w) if rtl else x, y, w, h)


def layout(rtl, web, chip):
	"""{name: (x, y, w, h)} of every widget. web: the phone address box is shown; chip: the "never
	been tested" tag is shown (else the "still works" line moves up into its place)."""
	works_y = 730 if chip else 652
	btn_y0 = BTN_Y0 if web else 378
	boxes = {
		"logo": (96, 48, 243, 76), "box": (1024, 64, 800, 44),
		"warn": (96, 292, 96, 96), "title": (96, 408, 940, 96), "reason": (96, 520, 920, 112),
		"chipbg": (96, 650, 900, 58), "chipicon": (118, 665, 28, 28), "chip": (158, 650, 840, 58),
		"worksicon": (96, works_y + 8, 36, 36), "works": (146, works_y, 900, 52),
		"panel": (1064, 174, 760, 720), "ptitle": (1108, 212, 672, 54), "pdesc": (1108, 276, 672, 84),
		"addrbg": (1108, 378, 672, 124), "addrlabel": (1136, 394, 620, 36), "addr": (1136, 436, 620, 50),
		"sicon": (1108, 214, 84, 84), "stitle": (1108, 318, 672, 56), "sfilebg": (1108, 394, 672, 74),
		"sfile": (1136, 404, 620, 54), "snote": (1108, 488, 672, 140),
		"backbg": (1108, 650, 672, BTN_H), "back": (1140, 658, 610, 54),
		"line": (96, 952, 1728, 1), "hints": (96, 978, 900, 46), "version": (1024, 978, 800, 46),
	}
	for i, key in enumerate(BUTTONS):
		y = btn_y0 + i * (BTN_H + BTN_GAP)
		boxes["b%dbg" % i] = (1108, y, 672, BTN_H)
		boxes["b%d" % i] = (1140, y + 8, 610, 54)
	return {k: _box(x, y, w, h, rtl) for k, (x, y, w, h) in boxes.items()}


def _e2color(hex6):
	return "#00" + hex6.lstrip("#")   # Enigma2 colours: alpha first, 00 = solid


def skin_xml(rtl, web, chip, regular="GalitonRegular", semibold="GalitonSemiBold", title_size=72):
	"""The screen's skin. Text widgets are solid on their own background (smooth letters on every box)."""
	L = layout(rtl, web, chip)
	start, end = ("right", "left") if rtl else ("left", "right")

	def pos(n):
		x, y, w, h = L[n]
		return 'position="%d,%d" size="%d,%d"' % (x, y, w, h)

	def label(n, font, size, fg, bg, halign=None, valign="center", extra=""):
		return ('<widget name="%s" %s font="%s;%d" foregroundColor="%s" backgroundColor="%s" halign="%s" '
			'valign="%s" zPosition="2" %s/>' % (n, pos(n), font, size, _e2color(COLOR[fg]), _e2color(COLOR[bg]), halign or start, valign, extra))

	def plate(n, bg, radius, extra=""):
		# Plates sit behind the text and pictures on them (Enigma2 otherwise draws in the order the widgets were made)
		return '<widget name="%s" %s backgroundColor="%s" cornerRadius="%d" zPosition="1" %s/>' % (n, pos(n), _e2color(COLOR[bg]), radius, extra)

	def pic(n, f):
		return '<widget name="%s" %s pixmap="%s/%s" alphatest="blend" zPosition="2" />' % (n, pos(n), ART, f)

	parts = [
		'<screen name="GalitonStartFail" position="0,0" size="1920,1080" flags="wfNoBorder" backgroundColor="%s">' % _e2color(COLOR["bg"]),
		pic("logo", "logo.png"),
		label("box", regular, 26, "dim", "bg", halign=end),
		pic("warn", "warning.png"),
		label("title", semibold, title_size, "text", "bg"),
		label("reason", regular, 34, "dim", "bg", valign="top"),
		plate("chipbg", "chip", 29), pic("chipicon", "info.png"), label("chip", semibold, 28, "amber", "chip", extra='noWrap="1" '),
		pic("worksicon", "check.png"), label("works", regular, 32, "text", "bg"),
		plate("panel", "panel", 28, 'borderWidth="1" borderColor="%s" ' % _e2color(COLOR["border"])),
		label("ptitle", semibold, 38, "text", "panel"), label("pdesc", regular, 26, "dim", "panel", valign="top"),
		plate("addrbg", "raised", 18), label("addrlabel", regular, 24, "dim", "raised"),
		label("addr", semibold, 34, "accent", "raised"),
	]
	for i in range(len(BUTTONS)):
		parts += [plate("b%dbg" % i, "raised", BTN_H // 2), label("b%d" % i, regular, 30, "text", "raised")]
	parts += [
		pic("sicon", "saved.png"), label("stitle", semibold, 40, "text", "panel"),
		plate("sfilebg", "raised", 18), label("sfile", regular, 26, "accent", "raised", extra='noWrap="1" '),
		label("snote", regular, 27, "dim", "panel", valign="top"),
		plate("backbg", "text", BTN_H // 2), label("back", semibold, 30, "bg", "text"),
		plate("line", "line", 0), label("hints", regular, 26, "dim", "bg"), label("version", regular, 26, "dim", "bg", halign=end),
		"</screen>",
	]
	return "\n".join(parts)


# --- on the box ------------------------------------------------------------------------------------

_watch = {"timer": None, "open": False}


def ui_coming():
	"""Called from sessionstart, before the start-up cover: whether our UI will come. When the start-up script
	had given up after quick restarts, it is started again here, once per power on."""
	try:
		if helper_running():
			return True
		if read_note(NOTE_FILE) == "crashed" and not os.path.exists(RETRIED_FILE):
			open(RETRIED_FILE, "w").close()   # first: without it no try, so never a loop
			log.info("the start-up script had given up; Enigma2 started again: trying the UI once more")
			_start_ui()
			return True
		log.info("the start-up script does not run: no UI will come, Enigma2 stays")
		return False
	except Exception:
		log.exception("could not tell whether the UI will come")
		return False


def start():
	"""Called from sessionstart (and after Try again): watch for the note until the message is shown."""
	try:
		from enigma import eTimer
		timer = eTimer()
		timer.callback.append(_check)
		_watch["timer"] = timer
		timer.start(CHECK_S * 1000, False)
	except Exception:
		log.exception("start failure watch could not start")


def _stop():
	timer = _watch.get("timer")
	if timer is not None:
		timer.stop()
	_watch["timer"] = None


def _in_standby():
	try:
		import Screens.Standby
		return Screens.Standby.inStandby is not None
	except Exception:
		return False


def _check():
	"""Timer step. Never lets an error out: an error in an Enigma2 timer stops the whole TV software."""
	try:
		_check_once()
	except Exception:
		_watch["open"] = False
		_stop()
		log.exception("start failure message failed; nothing more is shown until Enigma2 restarts")


def _check_once():
	if _watch["open"] or _in_standby():
		return
	reason = read_note(NOTE_FILE)
	if reason is None:
		# Our UI runs, or is still starting: look again in CHECK_S seconds. Only while the start-up cover holds
		# the remote: is the start-up script still there? It can end without a note, or a new try can fail.
		from . import bootcover
		if bootcover.showing() and not helper_running():
			log.warning("the start-up script ended without a note: the start-up cover is closed, Enigma2 stays")
			bootcover.close("start-up script gone")
		return
	if os.path.exists(SHOWN_FILE) or os.path.exists(NEVER_FILE):
		_stop()
		from . import bootcover
		bootcover.close("start failed")   # no message this time, but no UI will come either
		return
	_stop()
	_show(reason)


def _settings():
	from Components.config import config
	lang = lang_of(getattr(getattr(config.osd, "language", None), "value", ""))
	web_login = False
	try:
		web_login = bool(config.OpenWebif.auth.value)
	except Exception:
		pass
	return lang, web_login


def _ip():
	from . import boxinfo
	for item in boxinfo._network():
		if item.get("ip"):
			return item["ip"]
	return ""


def _art_ready():
	return all(os.path.isfile(os.path.join(ART, f)) for f in list(FONT_FILES.values()) + ["logo.png", "warning.png"])


def _fonts():
	"""Registers the two fonts with Enigma2 once. Returns the names to use (Enigma2's own when they fail)."""
	if _watch.get("fonts"):
		return _watch["fonts"]
	names = ("GalitonRegular", "GalitonSemiBold")
	try:
		from enigma import addFont
		for name in names:
			addFont(os.path.join(ART, FONT_FILES[name]), name, 100, False)
	except Exception:
		log.exception("start failure screen: fonts not loaded, Enigma2's font used")
		names = ("Regular", "Regular")
	_watch["fonts"] = names
	return names


def _box_name():
	from . import boxinfo
	e2 = boxinfo._enigma_info()
	return " ".join(x for x in (e2.get("displaybrand"), e2.get("displaymodel")) if x)


def _versions():
	from . import debugpage
	from .server import VERSION
	ui = debugpage.package_version("nonameos-ui")
	return ("Interface %s · " % ui if ui else "") + "bridge " + VERSION


def _guard(what, step, *args):
	"""Runs a step Enigma2 calls later (a screen's close, a save result): an error is logged, never let out
	(Enigma2 runs these from its own timers, where an error restarts the TV software)."""
	try:
		return step(*args)
	except Exception:
		_watch["open"] = False
		log.exception("start failure message: %s failed", what)


def _open(session, callback, screen, *args, **kwargs):
	"""Opens a screen; True when it opened. Enigma2 hides the screen behind before it builds the new one,
	and does not bring it back when building fails: we do, so the box never looks frozen."""
	try:
		session.openWithCallback(lambda *r: _guard("closing", callback, *r), screen, *args, **kwargs)
		return True
	except Exception:
		log.exception("start failure message: %s did not open", getattr(screen, "__name__", "screen"))
		try:
			if not session.in_exec and session.dialog_stack:
				session.popCurrent()   # the screen that was there before comes back
		except Exception:
			log.exception("start failure message: the previous screen could not be put back")
		return False


def _show(reason):
	from . import api, bootcover
	bootcover.close("start failed")   # no UI will come: the message must be seen
	lang, web_login = _settings()
	mach = machine()
	tested = not mach or mach in tested_boxes()
	ip = _ip()
	log.info("start failure message shown (%s, %s model)", reason, "tested" if tested else "untested")
	_watch["open"] = True

	def answered(choice):
		_watch["open"] = False
		if choice == "save":
			_save(lang, reason)   # message box only: the full screen saves by itself
		elif choice == "retry":
			_retry()
		elif choice == "never":
			try:
				os.makedirs(os.path.dirname(NEVER_FILE), exist_ok=True)
				open(NEVER_FILE, "w").close()
			except OSError:
				log.exception("could not switch the message off")
			log.info("start failure message: never again")
		else:
			log.info("start failure message closed")

	session = api.session
	opened = False
	if _art_ready() and StartFailScreen is not None:
		opened = _open(session, answered, StartFailScreen, lang, reason, tested, ip if web_login else "")
	if not opened and session.in_exec:   # the plain message box (no pictures, or the full screen failed)
		from Screens.MessageBox import MessageBox
		opened = _open(session, answered, MessageBox,
			message(lang, reason, tested, ip, web_login), type=MessageBox.TYPE_YESNO,
			list=choices(lang), title=text(lang, "title"), picon=MessageBox.TYPE_WARNING)
	if not opened:
		_watch["open"] = False
		return
	try:
		open(SHOWN_FILE, "w").close()   # only once it is really on screen
	except OSError:
		pass


def _again(lang, reason, note=None):
	"""Message box only: back to the message after a save (the viewer may also want Try again)."""
	from . import api
	from Screens.MessageBox import MessageBox
	if note:
		_open(api.session, lambda _x: _show_again(reason), MessageBox, note, type=MessageBox.TYPE_INFO,
			title=text(lang, "title"))
	else:
		_show_again(reason)


def _show_again(reason):
	try:
		os.remove(SHOWN_FILE)
	except OSError:
		pass
	_show(reason)


def save_log(finished):
	"""Saves the masked log zip on a drive of the box. finished(kind, path) with kind "saved",
	"nodrive", "busy" or "savefail"; called in Enigma2's main loop."""
	from . import boxinfo, debugpage
	deliver = lambda kind, path: _guard("save result", finished, kind, path)
	drive = pick_drive(boxinfo._local_media("/proc/mounts"))
	if drive is None:
		log.info("start failure message: no drive for the log")
		deliver("nodrive", "")
		return
	if not debugpage.claim_logs():
		deliver("busy", "")
		return
	try:
		info = debugpage._info()["text"]
		name = zip_name()
	except Exception:
		debugpage._logs_busy["yes"] = False   # the worker never started: free the slot (phone downloads too)
		log.exception("start failure log not saved")
		deliver("savefail", "")
		return

	def work():
		data = debugpage.build_zip(NAME + " start failure logs\n" + info, debugpage.log_sources())
		return save_zip(data, drive, name)

	def done(path):
		log.info("start failure log saved to %s", drive)
		deliver("saved", path)

	def failed(err):
		log.error("start failure log not saved: %s", err.getErrorMessage())
		deliver("savefail", "")

	try:
		debugpage._in_thread(lambda: debugpage.run_exclusive(work)).addCallbacks(done, failed)
	except Exception:
		debugpage._logs_busy["yes"] = False   # the worker never started
		log.exception("start failure log not saved")
		deliver("savefail", "")


def _save(lang, reason):
	def finished(kind, path):
		_again(lang, reason, text(lang, kind, path=path))
	save_log(finished)


def _start_ui():
	"""Our UI's normal start-up script once more, without the old note; if it gives up again, the
	message comes back."""
	from . import debugpage
	for path in (NOTE_FILE, SHOWN_FILE):
		try:
			os.remove(path)
		except OSError:
			pass
	debugpage._run("%s start" % UI_INIT, 10)


def _retry():
	log.info("start failure message: trying the UI again")
	_start_ui()
	start()


try:
	from Screens.Screen import Screen
	from Components.ActionMap import ActionMap
	from Components.Label import Label
	from Components.Pixmap import Pixmap

	class StartFailScreen(Screen):
		"""Mockup B: full screen in Galiton's look. Up/Down move between the four choices, OK picks one,
		Exit closes. Save shows the result in the panel; OK there goes back to the choices."""

		def __init__(self, session, lang, reason, tested, address):
			regular, semibold = _fonts()
			self.lang, self.rtl = lang, lang == "ar"
			self.web, self.chip = bool(address), not tested
			self.skin = skin_xml(self.rtl, self.web, self.chip, regular, semibold, TITLE_SIZE.get(lang, 72))
			Screen.__init__(self, session)
			self.semibold, self.regular = semibold, regular
			t = lambda k, **v: text(lang, k, **v)
			for name, value in (("box", _box_name()), ("title", t("title")), ("reason", t("reason_" + reason)),
					("chip", t("chip")), ("works", t("works")), ("ptitle", t("panel")), ("pdesc", t("panel_desc")),
					("addrlabel", t("open_on")), ("addr", "%s/tools" % address), ("hints", t("hints")),
					("version", _versions()), ("stitle", ""), ("sfile", ""), ("snote", ""), ("back", t("back"))):
				self[name] = Label(value)
			for name in ("chipbg", "panel", "addrbg", "sfilebg", "backbg", "line"):
				self[name] = Label("")
			for name in ("logo", "warn", "chipicon", "worksicon", "sicon"):
				self[name] = Pixmap()
			for i, key in enumerate(BUTTONS):
				self["b%dbg" % i] = Label("")
				self["b%d" % i] = Label(t(key))
			self.focus = 0
			self.state = "choices"
			self.busy = False
			self["actions"] = ActionMap(["OkCancelActions", "DirectionActions"], {
				"ok": lambda: self.safe(self.ok), "cancel": lambda: self.safe(self.cancel),
				"up": lambda: self.safe(self.up), "down": lambda: self.safe(self.down)}, -1)
			self.onLayoutFinish.append(self.ready)

		def ready(self):
			try:
				self.arrange()
			except Exception:
				log.exception("start failure screen: layout step failed (the screen stays, keys still work)")

		def arrange(self):
			for name in ("chipbg", "chipicon", "chip") if not self.chip else ():
				self[name].hide()
			if not self.web:
				for name in ("addrbg", "addrlabel", "addr"):
					self[name].hide()
			if self.chip:
				self.fit_chip()
			self.choices()

		def fit_chip(self):
			from enigma import eSize, ePoint
			try:
				# The label paints its own background too, so both shrink to the text (no square end)
				boxes = layout(self.rtl, self.web, self.chip)
				x, y, w, h = boxes["chip"]
				text_w = min(self["chip"].instance.calculateSize().width() + 4, w)
				self["chip"].instance.resize(eSize(text_w, h))
				x, y, w, h = boxes["chipbg"]
				width = min(text_w + 62 + 22, w)
				self["chipbg"].instance.resize(eSize(width, h))
				if self.rtl:
					self["chip"].instance.move(ePoint(1920 - 158 - text_w, y))
					self["chipbg"].instance.move(ePoint(1920 - 96 - width, y))
			except Exception:
				log.exception("start failure screen: tag width not fitted")

		def safe(self, step):
			"""A key's step; an error is logged and the screen closes, never reaching Enigma2."""
			try:
				step()
			except Exception:
				log.exception("start failure screen: key step failed, screen closed")
				try:
					self.close("close")
				except Exception:
					pass

		def toggle(self, names, on):
			for name in names:
				(self[name].show if on else self[name].hide)()

		def choices(self):
			self.state = "choices"
			self.toggle(("sicon", "stitle", "sfilebg", "sfile", "snote", "backbg", "back"), False)
			self.toggle(["ptitle", "pdesc"] + ["b%d%s" % (i, s) for i in range(len(BUTTONS)) for s in ("", "bg")], True)
			if self.web:
				self.toggle(("addrbg", "addrlabel", "addr"), True)
			self["hints"].setText(text(self.lang, "hints"))
			self.paint()

		def result(self, kind, path):
			self.busy = kind == "saving"
			self.state = "result"
			self.toggle(["ptitle", "pdesc", "addrbg", "addrlabel", "addr"] + ["b%d%s" % (i, s) for i in range(len(BUTTONS)) for s in ("", "bg")], False)
			ok = kind == "saved"
			try:
				self["sicon"].instance.setPixmapFromFile("%s/%s" % (ART, "saved.png" if ok else "warning.png"))
			except Exception:
				pass
			title = {"saved": "saved_title", "nodrive": "nodrive_title", "saving": "saving", "busy": "saving", "savefail": "savefail"}[kind]
			note = {"saved": "saved_note", "nodrive": "nodrive", "saving": "", "busy": "busy", "savefail": ""}[kind]
			self["stitle"].setText(text(self.lang, title))
			self["sfile"].setText(path if ok else "")   # the whole place: a USB stick or a hard disk
			self["snote"].setText(text(self.lang, note) if note else "")
			self.toggle(("sicon", "stitle", "snote"), True)
			self.toggle(("backbg", "back"), not self.busy)
			self.toggle(("sfilebg", "sfile"), ok)
			self["hints"].setText(text(self.lang, "hints_back"))

		def paint(self):
			from enigma import gFont, gRGB
			for i, key in enumerate(BUTTONS):
				on = i == self.focus
				if on:
					bg, fg = COLOR["text"], COLOR["bg"]
				elif key == "never":
					bg, fg = COLOR["panel"], COLOR["dim"]
				else:
					bg, fg = COLOR["raised"], COLOR["text"]
				back = gRGB(int(bg.lstrip("#"), 16))
				for name in ("b%dbg" % i, "b%d" % i):
					inst = self[name].instance
					inst.setBackgroundColor(back)
					if name == "b%d" % i:
						inst.setForegroundColor(gRGB(int(fg.lstrip("#"), 16)))
						inst.setFont(gFont(self.semibold if on else self.regular, 30))
					inst.invalidate()

		def up(self):
			if self.state == "choices":
				self.focus = (self.focus - 1) % len(BUTTONS)
				self.paint()

		def down(self):
			if self.state == "choices":
				self.focus = (self.focus + 1) % len(BUTTONS)
				self.paint()

		def ok(self):
			if self.state == "result":
				if not self.busy:
					self.choices()
				return
			key = BUTTONS[self.focus]
			if key != "save":
				self.close(key)
				return
			self.result("saving", "")
			save_log(self.result)

		def cancel(self):
			if self.state == "result":
				if not self.busy:
					self.choices()
			else:
				self.close("close")
except ImportError:
	# On the PC (no Enigma2) only the pure parts above are used.
	StartFailScreen = None
