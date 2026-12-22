-- hikari-links: the web address inside an mpv:// link. Shared by
-- scripts/hikari-links.lua (which opens it) and hikari-title.lua (which names
-- the file from it); not a script itself.
--
-- Some apps open a video in an external player with a link of their own
-- scheme, `mpv://play?url=<address>` (Seanime's "external player link", the
-- format of mpv-handler and similar helpers), or `mpv://<address>`. The
-- system hands that link to mpv, which cannot open it as it is:
-- - mpv on Linux or Windows gets `mpv://play?url=https://host/a?token=x&b=y`
--   as it was written, and has no protocol called mpv.
-- - mpv.app on macOS (0.42) already takes `mpv://` off, decodes the %XX and
--   squeezes the `//` after the scheme, so what reaches the player is
--   `/play?url=https:/host/a?token=x&filename=[Group] Show - 05.mkv`.
--
-- unwrap(path) recognises those forms and gives back the address inside:
--   mpv://play?url=<address>, mpv://play/?url=<address>  (any case of mpv)
--   /play?url=<address>                                  (what mpv.app leaves)
--   mpv://<address>, mpv:///<address>, and /<address> when it starts with
--   http: or https: (what mpv.app leaves of mpv://<address>)
-- Everything after `url=` is the address: it is not cut at `&`, because the
-- address carries its own query unencoded (`?token=x&filename=y`). It is
-- decoded only when it comes encoded as a whole (`https%3A%2F%2F...`); a
-- scheme with one slash (`https:/host`) gets its two back; and what a URL
-- cannot hold as it is (spaces, brackets after the host, non-ASCII, a lone
-- %) is percent-encoded again, as the app had it.
--
-- Security: any web page can make the browser open an mpv:// link, so the
-- address must be an http or https URL with a host, and nothing else: no
-- file:, ytdl://, lavfi, memory://, local paths, options or control
-- characters. Nothing else in the link is used (no mpv options travel in it).
-- Anything else that looks like such a link is rejected.

local M = {}

-- Longer paths are not links of these apps (and cost no work).
M.MAX = 16384

-- Characters a URL holds as they are (RFC 3986 unreserved and reserved, and
-- the % of an escape); anything else is percent-encoded.
local KEEP = "[%w%-%._~:/%?#@!%$&'%(%)%*%+,;=]"

local function decode(text)
	return (text:gsub('%%(%x%x)', function(hex) return string.char(tonumber(hex, 16)) end))
end

local function encode(text)
	local out = text:gsub('()(.)', function(at, c)
		if c:find(KEEP) then return c end
		if c == '%' and text:find('^%x%x', at + 1) then return c end
		return string.format('%%%02X', c:byte())
	end)
	return out
end

-- The address of a link, or nil and the reason it is not a web address.
local function web_address(inner)
	if inner:lower():find('^https?%%3a') then inner = decode(inner) end
	if inner:find('%c') then return nil, 'control characters' end
	-- One slash (what mpv.app leaves) or two; three is no host.
	local scheme, slashes, rest = inner:match('^(%a[%w+.-]*):(/+)(.*)$')
	if not scheme or #slashes > 2 then return nil, 'not a URL' end
	scheme = scheme:lower()
	if scheme ~= 'http' and scheme ~= 'https' then return nil, 'scheme ' .. scheme end
	local host, tail = rest:match('^([^/%?#]+)(.*)$')
	if not host or host:find('[%s\\]') then return nil, 'no host' end
	-- Brackets belong in the host (IPv6), not after it.
	return scheme .. '://' .. encode(host):gsub('%%5B', '['):gsub('%%5D', ']') .. encode(tail)
end

-- unwrap(path):
--   nil                     not one of these links: open it as it is
--   'url', <address>        the http(s) address to open instead
--   'rejected', <reason>    one of these links, without a web address in it
function M.unwrap(path)
	if type(path) ~= 'string' or #path > M.MAX then return nil end
	local inner
	local rest = path:match('^[Mm][Pp][Vv]://(.*)$')
	if rest then
		inner = rest:match('^/*[Pp][Ll][Aa][Yy]/?%?[Uu][Rr][Ll]=(.*)$') or rest:gsub('^/+', '')
	else
		inner = path:match('^/+[Pp][Ll][Aa][Yy]/?%?[Uu][Rr][Ll]=(.*)$')
		if not inner then
			-- What mpv.app leaves of mpv://<address>.
			inner = path:match('^/+([Hh][Tt][Tt][Pp][Ss]?:/.*)$')
			if not inner then return nil end
		end
	end
	local address, reason = web_address(inner)
	if not address then return 'rejected', reason end
	return 'url', address
end

-- The host of an address, for the log (the rest may hold a token).
function M.host(address)
	return type(address) == 'string' and address:match('^%a+://([^/%?#]+)') or '?'
end

return M
