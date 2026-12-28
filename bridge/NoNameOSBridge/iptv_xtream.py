# NoNameOS bridge, IPTV app: Xtream accounts the user brings (server, user, password).
# Builds player_api addresses and turns the answers into the same channel shape as iptv_m3u.
# Stream links contain the password, so they are built only at play time and never stored or logged.
from urllib.parse import quote, urlencode, urlsplit

from .iptv_m3u import MAX_ATTR, MAX_CHANNELS, MAX_NAME, LOGO_SCHEMES, _clean


def normalize_server(text):
	"""'host:8080', 'http://host:8080/', 'http://host/player_api.php' -> 'http://host:8080'.
	Raises ValueError for anything that is not a plain http(s) server address."""
	text = (text or "").strip()
	if not text:
		raise ValueError("server missing")
	if "://" not in text:
		text = "http://" + text
	parts = urlsplit(text)
	if parts.scheme not in ("http", "https") or not parts.hostname:
		raise ValueError("server must be http or https")
	if parts.username or parts.password or "@" in parts.netloc:
		raise ValueError("login goes in the user and password fields, not the server")
	try:
		port = parts.port
	except ValueError:
		raise ValueError("bad port")
	path = parts.path.rstrip("/")
	if path.endswith("/player_api.php") or path.endswith("/get.php"):
		path = path.rsplit("/", 1)[0]
	host = parts.hostname
	if ":" in host:
		host = "[%s]" % host  # IPv6
	return "%s://%s%s%s" % (parts.scheme, host, ":%d" % port if port else "", path)


def api_url(server, user, password, action=None):
	query = [("username", user), ("password", password)]
	if action:
		query.append(("action", action))
	return "%s/player_api.php?%s" % (server, urlencode(query))


def xmltv_url(server, user, password):
	"""The provider's full guide (XMLTV). Holds the login: never store or log it."""
	return "%s/xmltv.php?%s" % (server, urlencode([("username", user), ("password", password)]))


def parse_short_epg(data):
	"""get_short_epg answer -> [{start, stop, title, desc}] (titles come base64-encoded). For later
	on-demand use (current channel); the full guide comes from xmltv_url."""
	import base64
	listings = data.get("epg_listings") if isinstance(data, dict) else None
	result = []
	for item in listings if isinstance(listings, list) else []:
		if not isinstance(item, dict):
			continue
		start, stop = _int(item.get("start_timestamp")), _int(item.get("stop_timestamp"))
		if start is None or stop is None or stop <= start:
			continue
		texts = []
		for key in ("title", "description"):
			try:
				texts.append(base64.b64decode(str(item.get(key) or ""), validate=True).decode("utf-8", "replace"))
			except ValueError:
				texts.append("")
		title = _clean(texts[0], MAX_NAME)
		if title:
			result.append({"start": start, "stop": stop, "title": title, "desc": _clean(texts[1], 1000)})
	return result


def stream_url(server, user, password, stream_id, ext="ts"):
	"""Play time only (step 2+): never store or log the result."""
	return "%s/live/%s/%s/%d.%s" % (server, quote(user, safe=""), quote(password, safe=""), int(stream_id), ext)


def _int(value, default=None):
	try:
		return int(str(value).strip())
	except (TypeError, ValueError):
		return default


def parse_account(data):
	"""player_api answer without action -> {ok, status, maxConnections, expires, active}. active: connections in use
	now, None when the provider does not say. Never returns the login."""
	info = data.get("user_info") if isinstance(data, dict) else None
	if not isinstance(info, dict):
		return {"ok": False, "status": "bad answer", "maxConnections": 1, "expires": None, "active": None}
	status = _clean(str(info.get("status") or ""), 40)
	auth = _int(info.get("auth"), 0) == 1
	max_cons = _int(info.get("max_connections"), 1)
	return {
		"ok": auth and status.lower() in ("active", ""),
		"status": status or ("Active" if auth else "Not signed in"),
		"maxConnections": max_cons if max_cons and max_cons > 0 else 1,
		"expires": _int(info.get("exp_date")),
		"active": _int(info.get("active_cons")),
	}


def parse_live(categories, streams, max_channels=MAX_CHANNELS):
	"""get_live_categories + get_live_streams -> (groups, channels, broken, truncated).
	groups keep the provider's order, including empty ones; channels look like iptv_m3u channels
	with streamId instead of url."""
	groups, names = [], {}
	for cat in categories if isinstance(categories, list) else []:
		if not isinstance(cat, dict):
			continue
		name = _clean(str(cat.get("category_name") or ""), MAX_NAME)
		cid = str(cat.get("category_id") or "").strip()
		if cid and cid not in names:
			names[cid] = name
			if name not in groups:
				groups.append(name)
	channels, broken, truncated = [], 0, False
	for item in streams if isinstance(streams, list) else []:
		sid = _int(item.get("stream_id")) if isinstance(item, dict) else None
		if sid is None or sid < 0:
			broken += 1
			continue
		if len(channels) >= max_channels:
			truncated = True
			break
		logo = _clean(str(item.get("stream_icon") or ""), MAX_ATTR)
		if logo and not logo.lower().startswith(LOGO_SCHEMES):
			logo = ""
		channels.append({
			"name": _clean(str(item.get("name") or ""), MAX_NAME),
			"tvgId": _clean(str(item.get("epg_channel_id") or ""), MAX_ATTR),
			"tvgName": "",
			"logo": logo,
			"group": names.get(str(item.get("category_id") or "").strip(), ""),
			"streamId": sid,
		})
	return groups, channels, broken, truncated
