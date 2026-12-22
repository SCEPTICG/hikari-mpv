-- hikari-screenshots: screenshots sorted by series.
--
-- mpv's screenshots (the `s` key, the one in uosc's menu) go where
-- `screenshot-dir` says, named after `screenshot-template`. This script sets
-- both for each file, before it opens:
--   an episode of a series -> <base>/<Series>/<Series> S02E05 0001.png
--                             (<Series> E05 0001.png when the name has no season)
--   anything else          -> <base>/<the user's own template>
-- An episode is what hikari-release's release_for gives with a series and an
-- episode: a local file name or a stream's `filename` parameter (Seanime).
-- Films, single videos, specials, OVAs, half episodes, batches (01-12) and
-- URLs without a useful name are not.
--
-- The base folder, in this order:
-- - the `folder` option, when not empty (`~/` and `~~/` work: expand-path);
-- - the user's own `screenshot-dir` (mpv.conf, the command line), unless it
--   is `~~desktop/` (see Decisions);
-- - the system's pictures folder + `/mpv`: `~/Pictures/mpv` on Windows
--   (USERPROFILE) and macOS; on Linux and the BSDs XDG_PICTURES_DIR (the
--   environment, or else ~/.config/user-dirs.dirs, `$HOME` replaced), or
--   `~/Pictures/mpv` when there is none.
--
-- mpv creates `screenshot-dir` (with its parents) on the first screenshot when
-- it does not exist (mp_mkdirp in player/screenshot.c; the manual says so
-- under --screenshot-dir, checked on mpv 0.40): nothing to create here.
--
-- mpv's screenshot keys (s, S and Ctrl+s) also go through here, only to say on
-- a card of suji's that the screenshot was saved: suji 0.9.0 sets osd-level=0,
-- which silences mpv's own "Screenshot: ...", and mpv tells no script that it
-- took one. Without suji's cards they do what they do in mpv, message included.
-- As commands, for other keys or a button:
--   script-binding hikari_screenshots/screenshot         (or
--   screenshot-video, screenshot-window)
--
-- `enabled=no` (script-opts/hikari-screenshots.conf) leaves both options and
-- the keys to mpv and the user.
--
-- Decisions:
-- - Runs on `start-file`: mpv assigns `path` before that event, and a
--   screenshot needs a frame, which comes after it. A screenshot taken right
--   as the file opens already goes to the series folder. file-loaded would
--   come after the network open of a stream.
-- - The series name comes from file names and URLs, which are not to be
--   trusted: it becomes one folder name inside the base and nothing else
--   (folder_name). Separators, `..`, drive letters (`C:`) and absolute paths
--   cannot survive it: `<>:"/\|?*` and control characters become spaces,
--   dots and spaces at either end go (a leading dot would hide the folder on
--   Linux and macOS; a trailing one is not allowed on Windows), Windows'
--   reserved names (CON, PRN, AUX, NUL, CONIN$, CONOUT$, COM0-9, LPT0-9,
--   with or without an extension) get a `_` in front, and it is cut to
--   MAX_NAME bytes on a UTF-8 character boundary (before the `_`). Empty
--   after that: not an episode. In the template its `%` are written `%%`, as
--   mpv expands `%` there.
-- - One folder per series, no season sub-folder: the season goes in the file
--   name (S02), so nothing depends on the language of a word like "Season".
--   The series name is the readable one release_for gives, not its key.
-- - The user's values: what `screenshot-dir` and `screenshot-template` hold
--   at the first start-file (in practice, what mpv.conf and the command line
--   set). Before each change both are read again: one that is not what this
--   script set last was changed by the user (console, another script) and
--   becomes their own value from then on. What this script set is only
--   remembered when mpv took it (as in hikari-palettes). A rare case it gets
--   wrong: an auto profile (`profile-cond`) that puts `screenshot-dir` back
--   when it stops applying, at the end of a file, makes the series folder of
--   that file look like the user's value; the next files then go inside it.
-- - A `screenshot-dir` of exactly `~~desktop/` counts as not set: it is what
--   mpv's `builtin-pseudo-gui` profile puts there when mpv is opened from
--   Explorer, the Finder or mpv.desktop (on Linux `~~desktop/` does not even
--   exist, and screenshots would end up in the working folder), and
--   option-info and player-operation-mode cannot tell it from the user's own
--   (checked on mpv 0.40). Someone who wrote `screenshot-dir=~~desktop/` by
--   hand gets Pictures too; `folder=~~desktop/` is the way to the desktop.
-- - The pictures folder is worked out once (the first file that needs it):
--   the environment and user-dirs.dirs are not read again for every file.
-- - Something goes wrong (mpv refuses a value): a warning, and both options
--   stay as they were before the file (the folder is put back when only the
--   template was refused).
-- - The keys are mp.add_key_binding's, not forced: a key in the user's
--   input.conf wins, and only mpv's own defaults give way. With
--   input-builtin-bindings=no those are off, and so are these; the commands
--   stay. mpv's screenshot of every frame (each-frame) is left alone.
-- - A card only when suji can show one and osd-level is 0. At any other level
--   (messages=no, or the O key) mpv's own message is on screen. In picture in
--   picture there is neither: suji shows no cards there and mpv is silent.
--   With an osd-level=0 of the user's the card still shows, as hikari's other
--   messages do, unless script-opts has suji-messages=no. A messages=no in
--   suji.conf is not seen then, and the text goes to the OSD: read_options
--   would warn about every other option of suji.
-- - The command is asynchronous (writing a large PNG takes a while), and the
--   card comes once no screenshot is on its way, so that it is in none. Only
--   `window` takes what is drawn over the video: with the last card still on
--   screen, that one waits CARD_GONE seconds for it to go. Of several at
--   once, one card: the last one's, or the error when any of them failed.
-- - The card names the file, never its folder. A template of the user's can put
--   the address of a stream in the name (%f, %{path}...), token included, or
--   the whole path of a file (%{path}): a name made with a property (%{...}),
--   or on a stream with anything but %n, is left out.

local msg = require('mp.msg')
local options = require('mp.options')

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

-- The release names, which need the texts first.
local i18n = load_module('hikari-i18n')
local release = load_module('hikari-release')
-- mpv:// links, to tell a stream from a file.
local links = load_module('hikari-links', true)

-- Messages: ~~/script-modules/hikari-notice.lua (only suji's cards here).
-- Without it, the screenshot keys are left to mpv.
local notice = load_module('hikari-notice', true)

local OPTIONS_ID = 'hikari-screenshots'
local DIR_PROP = 'screenshot-dir'
local TEMPLATE_PROP = 'screenshot-template'
-- Longest series folder name, in bytes (UTF-8 characters are kept whole).
local MAX_NAME = 80
-- Largest user-dirs.dirs read; the real one is a few hundred bytes.
local MAX_USER_DIRS = 64 * 1024
-- Episode numbers beyond this are not taken for one.
local MAX_EPISODE = 999999
-- Longest XDG_PICTURES_DIR value looked at (PATH_MAX on Linux).
local MAX_XDG_VALUE = 4096
-- What mpv's builtin-pseudo-gui profile sets screenshot-dir to (see Decisions).
local PSEUDO_GUI_DIR = '~~desktop/'
-- mpv's keys for one screenshot, with the flag of each (mpv 0.37 to 0.40).
local KEYS = {
	{key = 's', name = 'screenshot', mode = 'subtitles'},
	{key = 'S', name = 'screenshot-video', mode = 'video'},
	{key = 'Ctrl+s', name = 'screenshot-window', mode = 'window'},
}
local CARD_SECONDS = 2
-- Seconds a card cut short takes to go, fade included.
local CARD_GONE = 0.3
-- Longest file name on a card, in bytes: with the text before it, within the
-- 120 characters of a card in every language.
local MAX_CARD_NAME = 97

local opts = {
	enabled = true,
	folder = '',
}
options.read_options(opts, OPTIONS_ID)

-- Folder names ----------------------------------------------------------------

-- Windows' reserved device names (the part before the first dot, trailing
-- spaces ignored, any case), the superscript forms included.
local RESERVED = {CON = true, PRN = true, AUX = true, NUL = true, ['CONIN$'] = true, ['CONOUT$'] = true}
for i = 0, 9 do
	RESERVED['COM' .. i], RESERVED['LPT' .. i] = true, true
end
for _, digit in ipairs({'\194\185', '\194\178', '\194\179'}) do
	RESERVED['COM' .. digit], RESERVED['LPT' .. digit] = true, true
end

-- `text` cut to at most `max` bytes without splitting a UTF-8 character.
local function cut_utf8(text, max)
	if #text <= max then return text end
	local stop = max
	while stop > 0 do
		local next_byte = text:byte(stop + 1)
		if next_byte < 0x80 or next_byte >= 0xC0 then break end
		stop = stop - 1
	end
	return text:sub(1, stop)
end

-- Spaces squeezed, and no dots or spaces at either end.
local function trim(text)
	text = text:gsub('%s+', ' ')
	return (text:gsub('^[%s%.]+', ''):gsub('[%s%.]+$', ''))
end

-- A series name made safe as one folder name on Windows, macOS and Linux, or
-- nil when nothing is left (see Decisions).
local function folder_name(series)
	if type(series) ~= 'string' then return nil end
	local name = release.sanitize(series:sub(1, release.MAX_RAW))
	name = name:gsub('[%c<>:"/\\|?*]', ' ')
	name = trim(cut_utf8(trim(name), MAX_NAME))
	if name == '' then return nil end
	local stem = name:match('^[^%.]*'):gsub(' +$', ''):upper()
	if RESERVED[stem] then name = '_' .. name end
	return name
end

-- The screenshot-template of an episode: `<Series> S02E05 %n`, or
-- `<Series> E05 %n` without a season; nil for a number that is not one.
local function episode_template(name, season, episode)
	if type(episode) ~= 'number' or episode ~= math.floor(episode) or episode < 0 or episode > MAX_EPISODE then
		return nil
	end
	local label = string.format('E%02d', episode)
	if type(season) == 'number' and season == math.floor(season) and season >= 0 and season <= MAX_EPISODE then
		label = string.format('S%02d', season) .. label
	end
	return name:gsub('%%', '%%%%') .. ' ' .. label .. ' %n'
end

-- Folders ---------------------------------------------------------------------

-- 'windows', 'darwin' or another name (Linux, BSD...), from mpv when it says
-- (as hikari-update.lua).
local function platform()
	local p = mp.get_property('platform')
	if type(p) == 'string' and p ~= '' then return p end
	if package.config:sub(1, 1) == '\\' then return 'windows' end
	local f = io.open('/System/Library/CoreServices/SystemVersion.plist', 'rb')
	if f then f:close(); return 'darwin' end
	return 'linux'
end

local function env(name)
	local value = os.getenv(name)
	if type(value) ~= 'string' or value == '' then return nil end
	return value
end

-- `dir` and `name` with one separator between them: `\` when `dir` only has
-- those (a Windows path), `/` otherwise.
local function join(dir, name)
	if dir:match('[/\\]$') then return dir .. name end
	local sep = (dir:find('\\', 1, true) and not dir:find('/', 1, true)) and '\\' or '/'
	return dir .. sep .. name
end

-- An XDG_PICTURES_DIR value (quoted or not, `$HOME` or `${HOME}` in front) as
-- an absolute path, or nil. Cut to MAX_XDG_VALUE first, and trimmed at the end
-- with one greedy match, so long runs of spaces or slashes cost linear time.
local function xdg_path(value, home)
	value = value:sub(1, MAX_XDG_VALUE):gsub('^%s+', '')
	value = value:match('^(.*%S)') or ''
	value = value:match('^"(.*)"$') or value
	local rest = value:match('^%$HOME(.*)$') or value:match('^%${HOME}(.*)$')
	if rest then
		if rest ~= '' and rest:sub(1, 1) ~= '/' then return nil end
		value = home .. rest
	end
	if value:sub(1, 1) ~= '/' then return nil end
	value = value:match('^(.*[^/])')
	return value
end

-- Linux and the BSDs: the pictures folder of the XDG user dirs, or nil.
local function xdg_pictures(home)
	local from_env = env('XDG_PICTURES_DIR')
	if from_env then
		local path = xdg_path(from_env, home)
		if path then return path end
	end
	local config = env('XDG_CONFIG_HOME')
	if not config or config:sub(1, 1) ~= '/' then config = home .. '/.config' end
	local file = io.open(config .. '/user-dirs.dirs', 'rb')
	if not file then return nil end
	local content = file:read(MAX_USER_DIRS) or ''
	file:close()
	local found
	for line in content:gmatch('[^\n]+') do
		local value = line:match('^%s*XDG_PICTURES_DIR%s*=(.*)$')
		if value then found = xdg_path(value, home) or found end
	end
	return found
end

-- The system's pictures folder + /mpv, or nil when there is no home folder.
local function find_pictures()
	local p = platform()
	if p == 'windows' then
		local home = env('USERPROFILE')
		return home and join(join(home, 'Pictures'), 'mpv') or nil
	end
	local home = env('HOME')
	if not home then return nil end
	home = home:gsub('/+$', '')
	if home == '' then home = '/' end
	if p ~= 'darwin' then
		local xdg = xdg_pictures(home)
		if xdg then return join(xdg, 'mpv') end
	end
	return join(join(home, 'Pictures'), 'mpv')
end

-- find_pictures, worked out once (false: there is none).
local pictures_found
local function pictures()
	if pictures_found == nil then pictures_found = find_pictures() or false end
	return pictures_found or nil
end

local function expand(path)
	local full = mp.command_native({'expand-path', path})
	if type(full) ~= 'string' or full == '' then return path end
	return full
end

-- The user's values (see Decisions) and the last ones this script set.
local own = {}
local ours = {}

-- The current value of `name`; one that is not ours is the user's from now on.
local function current(name)
	local now = mp.get_property(name)
	if now == nil then return nil end
	if now ~= ours[name] then
		own[name] = now
		ours[name] = nil
	end
	return now
end

-- The base folder: as written (for screenshot-dir as it is) and expanded (to
-- put a series folder in), or nil.
local function base_folder()
	if not opts.folder:match('^%s*$') then return opts.folder, expand(opts.folder) end
	local dir = own[DIR_PROP]
	if dir and dir ~= '' and dir ~= PSEUDO_GUI_DIR then return dir, expand(dir) end
	local default = pictures()
	if default then return default, default end
	return nil
end

-- What screenshot-dir and screenshot-template should be for `path`.
local function targets(path)
	local written, base = base_folder()
	if not written then return nil end
	local info = type(path) == 'string' and release.release_for(path) or nil
	local name = info and folder_name(info.series)
	local template = name and episode_template(name, info.season, info.episode)
	if template then return join(base, name), template end
	return written, own[TEMPLATE_PROP]
end

-- Sets `name` to `value` unless it already is; remembered only when mpv took it.
local function put(name, value, now)
	if value == now then
		ours[name] = value
		return true
	end
	if mp.set_property(name, value) then
		ours[name] = value
		return true
	end
	return false
end

local function on_start_file()
	local dir_now, template_now = current(DIR_PROP), current(TEMPLATE_PROP)
	if dir_now == nil or template_now == nil then return end
	local dir, template = targets(mp.get_property('path'))
	if not dir then
		msg.warn('No folder for screenshots (no `folder` option, screenshot-dir or home folder): left to mpv')
		return
	end
	if not put(DIR_PROP, dir, dir_now) then
		msg.warn('Could not set screenshot-dir to ' .. dir .. ': screenshots go where they went')
		return
	end
	if not put(TEMPLATE_PROP, template, template_now) then
		msg.warn('Could not set screenshot-template to ' .. template .. ': screenshots go where they went')
		if dir ~= dir_now and mp.set_property(DIR_PROP, dir_now) then ours[DIR_PROP] = dir_now end
		return
	end
	msg.verbose('Screenshots: ' .. dir .. ' (' .. template .. ')')
end

-- Cards -----------------------------------------------------------------------

-- Screenshots on their way, whether one of them failed, the last card and when
-- it goes.
local running, failed = 0, false
local card
local card_until = 0

local function show_card(text, kind, seconds)
	card = {text = text, kind = kind}
	card_until = mp.get_time() + seconds
	notice.show(text, seconds, kind)
end

-- Whether the name of a screenshot taken now can be shown (see Decisions).
local function name_is_safe()
	local template = mp.get_property(TEMPLATE_PROP) or ''
	-- hikari's own, made from the release name.
	if template == ours[TEMPLATE_PROP] and template ~= own[TEMPLATE_PROP] then return true end
	if not template:gsub('%%#?%d*n', ''):find('%', 1, true) then return true end
	if template:find('%{', 1, true) then return false end
	local path = mp.get_property('path') or ''
	if links and links.unwrap(path) then return false end
	local scheme = path:match('^(%a[%w+.-]*)://')
	return not scheme or scheme:lower() == 'file'
end

-- The name of `file` for a card, or nil.
local function card_name(file)
	if type(file) ~= 'string' then return nil end
	local name = release.sanitize(file:match('[^/\\]*$'))
	if name == '' then return nil end
	local cut = cut_utf8(name, MAX_CARD_NAME)
	return cut == name and name or cut .. '…'
end

local function capture(mode)
	local safe = name_is_safe()
	mp.command_native_async({name = 'screenshot', flags = mode}, function(success, result)
		running = running - 1
		failed = failed or not success
		-- With another one on its way, the card is that one's.
		if running > 0 then return end
		local text, kind = i18n.t('screenshot_failed'), 'error'
		if not failed then
			local name = safe and type(result) == 'table' and card_name(result.filename)
			text, kind = i18n.t('screenshot_saved') .. (name and ' · ' .. name or ''), 'success'
		end
		failed = false
		show_card(text, kind, CARD_SECONDS)
	end)
end

-- Whether the card is hikari's to show (see Decisions).
local function use_card()
	local script_opts = mp.get_property_native('options/script-opts') or {}
	return notice.cards() and mp.get_property_number('osd-level') == 0 and script_opts['suji-messages'] ~= 'no'
end

local function take(mode)
	if not use_card() then
		-- As from mpv's own key, with its message.
		mp.command_native_async({name = 'screenshot', flags = mode, _flags = {'osd-auto'}}, function() end)
		return
	end
	running = running + 1
	local now = mp.get_time()
	if mode == 'window' and card_until > now then
		-- suji has no message to take a card away: the same one, ending at once.
		-- If another card has replaced it since, this one shows again for a moment.
		if card then
			notice.show(card.text, 0.1, card.kind)
			card, card_until = nil, now + CARD_GONE
		end
		mp.add_timeout(card_until - now, function() capture(mode) end)
		return
	end
	capture(mode)
end

if opts.enabled then
	if notice then
		local builtin = mp.get_property_native('input-builtin-bindings') ~= false
		for _, binding in ipairs(KEYS) do
			mp.add_key_binding(builtin and binding.key or nil, binding.name, function() take(binding.mode) end)
		end
	end
	own[DIR_PROP], own[TEMPLATE_PROP] = mp.get_property(DIR_PROP), mp.get_property(TEMPLATE_PROP)
	if own[DIR_PROP] == nil or own[TEMPLATE_PROP] == nil then
		msg.warn('This mpv has no screenshot-dir or screenshot-template property: screenshots left to mpv')
	else
		mp.register_event('start-file', on_start_file)
	end
end

if HIKARI_SCREENSHOTS_TEST then
	return {
		opts = opts, own = own, ours = ours,
		folder_name = folder_name, episode_template = episode_template, cut_utf8 = cut_utf8,
		pictures = pictures, xdg_path = xdg_path, base_folder = base_folder, targets = targets,
		on_start_file = on_start_file, MAX_NAME = MAX_NAME, card_name = card_name,
	}
end
