-- hikari-links: opens the web address of an mpv:// link (Seanime's "external
-- player link" and similar ones).
--
-- Such a link reaches mpv as `mpv://play?url=<address>` or, through mpv.app
-- on macOS, already cut down to `/play?url=<address>`. mpv's own mpv://
-- protocol only takes `mpv://` off and opens what is left, which plays
-- nothing here (see script-modules/hikari-links.lua for the forms). An
-- on_load hook puts the address inside in `stream-open-filename`, so mpv
-- opens that instead; `path` (and the playlist) keep the link.
--
-- Security: any web page can open an mpv:// link, and mpv's own protocol
-- would open what it holds, so only an http or https address is opened. A
-- link with anything else in it (file:, ytdl://, rtsp://, lavfi, memory://, a
-- local path, options), or too long to read, is not played: it is taken off
-- the playlist, with a message on screen and in the log. Paths that are not
-- such links are left alone.
--
-- Decisions:
-- - A script of its own, not part of hikari-title.lua or another one: it
--   changes what mpv opens, which no other hikari script does, and it is
--   small enough to read as a whole. The rules live in a module, because
--   other scripts need them too: hikari-release.lua (and so the title,
--   screenshots and tracks per series) reads the address, and hikari-resume
--   and hikari-sublines never take such a link for a local file.
-- - thumbfast reads `stream-open-filename` when it differs from `path` on a
--   network stream, so its thumbnails come from the address too.
-- - No options: there is nothing to choose. Without it these links do not
--   play at all.
-- - Priority 9: hooks with a lower priority run first, so this runs before
--   ytdl_hook's on_load (10), which then sees the real address.
-- - The log shows only the host of the address: the rest may hold a token.

local msg = require('mp.msg')

-- hikari's modules in ~~/script-modules. Single-file scripts get no mpv folder
-- in package.path, so the folder is added for each require and taken out again
-- (see the header of hikari-i18n.lua). An optional one that cannot be loaded
-- is a warning and nil, not an error.
local function load_module(name, optional)
	local dir = mp.command_native({'expand-path', '~~/script-modules'})
	if type(dir) ~= 'string' or dir == '' or dir:find('[;?]') then
		if optional then return nil end
		error('hikari: unusable script-modules folder: ' .. tostring(dir))
	end
	local saved = package.path
	package.path = dir .. '/?.lua;' .. saved
	local ok, module = pcall(require, name)
	package.path = saved
	if not ok then
		local text = 'hikari: cannot load script-modules/' .. name .. '.lua (reinstall hikari): ' .. tostring(module)
		if optional then
			msg.warn(text)
			return nil
		end
		error(text)
	end
	return module
end

-- Texts in the chosen language: ~~/script-modules/hikari-i18n.lua.
local i18n = load_module('hikari-i18n')

-- Messages: ~~/script-modules/hikari-notice.lua (suji's cards, or mpv's OSD).
-- Optional: without it, mpv's OSD.
local notice = load_module('hikari-notice', true)
local notify = notice and notice.show or mp.osd_message

-- The forms of the links: ~~/script-modules/hikari-links.lua.
local links = load_module('hikari-links')

local function on_load()
	local kind, value = links.unwrap(mp.get_property('stream-open-filename'))
	if kind == 'url' then
		msg.info('mpv:// link: opening its address on ' .. links.host(value))
		mp.set_property('stream-open-filename', value)
	elseif kind == 'rejected' then
		msg.warn('mpv:// link without an http or https address (' .. value .. '): not opened')
		notify(i18n.t('link_rejected'), 5, 'error')
		mp.commandv('playlist-remove', 'current')
	end
end

mp.add_hook('on_load', 9, on_load)

if HIKARI_LINKS_TEST then
	return {on_load = on_load}
end
