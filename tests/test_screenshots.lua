-- Run from the repository root: lua tests/test_screenshots.lua
package.path = './tests/?.lua;' .. package.path
local mock = require('mock_mp')

local SCRIPT = 'portable_config/scripts/hikari-screenshots.lua'
local SCRIPT_NAME = 'hikari_screenshots'
local OPT = 'hikari-screenshots-'

local passed, failed = 0, 0
local function test(name, fn)
	local ok, err = pcall(fn)
	if ok then
		passed = passed + 1
		print('ok   ' .. name)
	else
		failed = failed + 1
		print('FAIL ' .. name .. '\n     ' .. tostring(err))
	end
end

local function eq(actual, expected, what)
	if actual ~= expected then
		error((what or 'value') .. ': expected ' .. tostring(expected) .. ', got ' .. tostring(actual), 2)
	end
end

-- An empty folder of its own for XDG_CONFIG_HOME (no user-dirs.dirs unless a
-- test writes one).
local CONFIG = os.tmpname()
os.remove(CONFIG)
assert(os.execute('mkdir -p "' .. CONFIG .. '"'))

local function write(path, content)
	local file = assert(io.open(path, 'wb'))
	file:write(content)
	file:close()
end

-- The environment the script sees: os.getenv answers from this table.
local real_getenv = os.getenv
local environment = {}
os.getenv = function(name) return environment[name] end

-- Loads the script with fresh mocks: Linux, HOME=/home/u, no XDG pictures
-- folder, mpv's own screenshot options unless `props` says otherwise.
local function load(opts, props, env)
	mock.install(SCRIPT_NAME)
	mock.script_opts = opts or {}
	os.remove(CONFIG .. '/user-dirs.dirs')
	environment = env or {HOME = '/home/u', XDG_CONFIG_HOME = CONFIG}
	mock.props.platform = 'linux'
	mock.props['screenshot-dir'] = ''
	mock.props['screenshot-template'] = 'mpv-shot%n'
	for k, v in pairs(props or {}) do mock.props[k] = v end
	HIKARI_SCREENSHOTS_TEST = true
	local chunk = assert(loadfile(SCRIPT))
	return chunk()
end

-- Starts `path` as mpv would (path first, then start-file); returns the two options.
local function start(path)
	mock.props.path = path
	mock.events['start-file']()
	return mock.props['screenshot-dir'], mock.props['screenshot-template']
end

local FRIEREN = '/anime/Frieren/[SubsPlease] Sousou no Frieren - 05 (1080p) [ABCD1234].mkv'
local SHOW_S2 = '/tv/Show/Show.Name.S02E05.1080p.WEB-DL.x264-GRP.mkv'
local FILM = '/films/Kimi no Na wa (2016) (1080p).mkv'
local SEANIME = 'http://127.0.0.1:43211/api/v1/mediastream/file?token=secret&filename='
	.. '%5BSubsPlease%5D%20One%20Piece%20-%201100%20(1080p).mkv'
local PICS = '/home/u/Pictures/mpv'

local function stream(name) return 'http://127.0.0.1:43211/stream?filename=' .. name end

-- A folder that stays inside `base`: one name after it, with no separator,
-- not `.` or `..`, no control characters.
local function inside(dir, base)
	eq(dir:sub(1, #base + 1), base .. '/', 'under the base: ' .. dir)
	local name = dir:sub(#base + 2)
	assert(name ~= '' and not name:find('[/\\]'), 'one folder name: ' .. name)
	assert(name ~= '.' and name ~= '..', 'not . or ..: ' .. name)
	assert(not name:find('%c'), 'no control characters: ' .. name)
	assert(not name:find('[<>:"|?*]'), 'no characters Windows refuses: ' .. name)
	assert(not name:find('[ %.]$') and not name:find('^[ %.]'), 'no dot or space at either end: ' .. name)
	return name
end

-- Every UTF-8 sequence of `text` is whole.
local function valid_utf8(text)
	local i = 1
	while i <= #text do
		local c = text:byte(i)
		local size = c < 0x80 and 1 or c >= 0xF0 and 4 or c >= 0xE0 and 3 or c >= 0xC0 and 2 or 0
		if size == 0 then return false end
		for j = i + 1, i + size - 1 do
			local b = text:byte(j)
			if not b or b < 0x80 or b >= 0xC0 then return false end
		end
		i = i + size
	end
	return true
end

test('episode without a season: <base>/<Series>, `<Series> E05 %n`', function()
	load()
	local dir, template = start(FRIEREN)
	eq(dir, PICS .. '/Sousou no Frieren', 'folder')
	eq(template, 'Sousou no Frieren E05 %n', 'template')
	eq(#mock.logs.warn, 0, 'no warning')
end)

test('episode with a season: the season in the file name, not in a folder', function()
	load()
	local dir, template = start(SHOW_S2)
	eq(dir, PICS .. '/Show Name', 'folder')
	eq(template, 'Show Name S02E05 %n', 'template')
end)

test('a film: the base folder and the user\'s own template', function()
	load()
	local dir, template = start(FILM)
	eq(dir, PICS, 'folder')
	eq(template, 'mpv-shot%n', 'template')
end)

test('Seanime stream: the series from `filename`, episode with more digits when needed', function()
	load()
	local dir, template = start(SEANIME)
	eq(dir, PICS .. '/One Piece', 'folder')
	eq(template, 'One Piece E1100 %n', 'template')
end)

test('mpv:// link (as mpv.app leaves it, and as sent): the series of the address, no token', function()
	for _, link in ipairs({'/play?url=https:/cdn.example.org/dld/1234?token=SECRET123&filename=[Erai-raws] Sousou no Frieren - 12 [1080p CR WEB-DL AVC AAC][MultiSub][3BD63159].mkv', 'mpv://play?url=https://cdn.example.org/dld/1234?token=SECRET123&filename=%5BErai-raws%5D%20Sousou%20no%20Frieren%20-%2012%20%5B1080p%5D.mkv'}) do
		load()
		local dir, template = start(link)
		eq(dir, PICS .. '/Sousou no Frieren', 'folder of ' .. link)
		eq(template, 'Sousou no Frieren E12 %n', 'template of ' .. link)
	end
	load()
	local dir = start('mpv://play?url=file:///x/[Group] Show - 05.mkv')
	eq(dir, PICS, 'a rejected link: no series')
end)

test('a URL without a useful name, an OVA without a number, no path: not an episode', function()
	load()
	local dir, template = start('https://example.com/watch?v=abc')
	eq(dir, PICS, 'URL folder')
	eq(template, 'mpv-shot%n', 'URL template')
	dir, template = start('/anime/[Group] Show OVA (1080p).mkv')
	eq(dir, PICS, 'OVA folder')
	eq(template, 'mpv-shot%n', 'OVA template')
	mock.props.path = nil
	mock.events['start-file']()
	eq(mock.props['screenshot-dir'], PICS, 'no path')
end)

test('after an episode, the next film gets the user\'s template back', function()
	load()
	start(FRIEREN)
	local dir, template = start(FILM)
	eq(dir, PICS, 'folder')
	eq(template, 'mpv-shot%n', 'template')
	eq(#mock.logs.warn, 0, 'no warning')
end)

test('hostile names never leave the base folder', function()
	load()
	local cases = {
		{stream('%2E%2E%2F%2E%2E%2FEvil%20-%2005.mkv'), 'Evil'},
		{stream('..%5C..%5CEvil%20-%2005.mkv'), 'Evil'},
		{stream('%2Fetc%2Fpasswd%20-%2005.mkv'), 'etc passwd'},
		{stream('C%3A%5CWindows%5CEvil%20-%2005.mkv'), 'C Windows Evil'},
		{stream('C%3A%20-%2005.mkv'), 'C'},
		{stream('CON%20-%2005.mkv'), '_CON'},
		{stream('nul.txt%20-%2005.mkv'), nil},
		{stream('a%01b%7Fc%7Cd%3Fe%2Af%22g%3Ch%3E%20-%2005.mkv'), nil},
		{'/anime/[G] ..\\..\\Evil - 05 (1080p).mkv', 'Evil'},
	}
	for _, case in ipairs(cases) do
		local dir = start(case[1])
		local name = inside(dir, PICS)
		if case[2] then eq(name, case[2], case[1]) end
	end
	-- Only dots and slashes: nothing left, so not an episode.
	local dir, template = start(stream('..%2F..%2F...%20-%2005.mkv'))
	eq(dir, PICS, 'nothing left: the base')
	eq(template, 'mpv-shot%n', 'nothing left: the user\'s template')
end)

test('`%` in a series name is written `%%` in the template', function()
	load()
	local dir, template = start('/anime/[G] 100% Pascal-sensei - 03 (1080p).mkv')
	eq(dir, PICS .. '/100% Pascal-sensei', 'folder keeps the %')
	eq(template, '100%% Pascal-sensei E03 %n', 'template')
end)

test('folder_name: separators, reserved names, control characters, ends', function()
	local s = load()
	eq(s.folder_name('../..'), nil, '../..')
	eq(s.folder_name('..'), nil, '..')
	eq(s.folder_name(' . '), nil, 'dot and spaces')
	eq(s.folder_name(''), nil, 'empty')
	eq(s.folder_name('\1\2\127'), nil, 'only control characters')
	eq(s.folder_name('Show\9Name\10'), 'Show Name', 'tab and newline as spaces')
	eq(s.folder_name('a\1b'), 'ab', 'control characters out')
	eq(s.folder_name('Re:Zero'), 'Re Zero', 'colon')
	eq(s.folder_name('What?! <Really> "yes" | no*'), 'What ! Really yes no', 'Windows characters')
	eq(s.folder_name('Show...'), 'Show', 'trailing dots')
	eq(s.folder_name('.hack//Sign'), 'hack Sign', 'leading dot and slashes')
	eq(s.folder_name('C:\\Windows'), 'C Windows', 'drive letter')
	eq(s.folder_name('/etc'), 'etc', 'absolute path')
	for _, reserved in ipairs({'CON', 'con', 'Prn', 'AUX', 'NUL', 'COM1', 'com9', 'LPT1', 'LPT9', 'CON.txt', 'NUL .x', 'COM\194\185', 'COM0', 'lpt0', 'CONIN$', 'conout$.log'}) do
		eq(s.folder_name(reserved), '_' .. reserved, reserved)
	end
	for _, fine in ipairs({'CONSOLE', 'COM10', 'CONIN', 'Aux Show', 'Connect'}) do
		eq(s.folder_name(fine), fine, fine)
	end
end)

test('folder_name: long UTF-8 names are cut on a character boundary', function()
	local s = load()
	local name = s.folder_name(string.rep('\195\169', 100))
	eq(#name, s.MAX_NAME, 'two-byte characters fill it')
	assert(valid_utf8(name), 'valid UTF-8')
	name = s.folder_name('a' .. string.rep('\195\169', 100))
	eq(#name, s.MAX_NAME - 1, 'one byte short rather than half a character')
	assert(valid_utf8(name), 'valid UTF-8 after an odd cut')
	name = s.folder_name(string.rep('\240\159\152\128', 30))
	eq(#name, 80, 'four-byte characters')
	assert(valid_utf8(name), 'valid UTF-8 with emoji')
	name = s.folder_name(string.rep('a', 79) .. '. b')
	eq(name, string.rep('a', 79), 'no dot left at the end after the cut')
	-- Through a stream, the series folder too.
	load()
	local dir = start(stream(string.rep('%C3%A9', 100) .. '%20-%2005.mkv'))
	name = inside(dir, PICS)
	assert(#name <= s.MAX_NAME and valid_utf8(name), 'cut stream name')
end)

test('the `folder` option wins, with ~/ expanded for the series folder', function()
	load({[OPT .. 'folder'] = '~/Capturas'}, {['screenshot-dir'] = '/data/shots'})
	mock.expand['~/Capturas'] = '/home/u/Capturas'
	local dir, template = start(FRIEREN)
	eq(dir, '/home/u/Capturas/Sousou no Frieren', 'episode')
	eq(template, 'Sousou no Frieren E05 %n', 'template')
	dir = start(FILM)
	eq(dir, '~/Capturas', 'a film: the option as written (mpv expands it)')
end)

test('the user\'s screenshot-dir is the base when there is no `folder`', function()
	load(nil, {['screenshot-dir'] = '/data/shots/'})
	local dir = start(FRIEREN)
	eq(dir, '/data/shots/Sousou no Frieren', 'episode')
	dir = start(FILM)
	eq(dir, '/data/shots/', 'film: the user\'s value as it was')
end)

test('enabled=no: nothing registered, nothing set', function()
	load({[OPT .. 'enabled'] = 'no'})
	eq(mock.events['start-file'], nil, 'no start-file handler')
	eq(#mock.sets, 0, 'nothing set')
end)

test('a change by the user while mpv runs becomes their own value', function()
	load()
	start(FRIEREN)
	-- The user sets both by hand (console, another script).
	mock.props['screenshot-dir'] = '/mine'
	mock.props['screenshot-template'] = 'shot-%n'
	local dir, template = start(FILM)
	eq(dir, '/mine', 'their folder kept for a film')
	eq(template, 'shot-%n', 'their template kept for a film')
	dir, template = start(FRIEREN)
	eq(dir, '/mine/Sousou no Frieren', 'their folder is the base now')
	eq(template, 'Sousou no Frieren E05 %n', 'episode template')
	dir, template = start(FILM)
	eq(template, 'shot-%n', 'their template back after the episode')
end)

test('nothing set when the values are already right', function()
	load()
	start(FILM)
	eq(#mock.sets, 1, 'only the folder changed (template already the user\'s)')
	start(FILM)
	eq(#mock.sets, 1, 'second film: nothing to set')
end)

test('Linux: XDG_PICTURES_DIR from the environment, $HOME replaced', function()
	load(nil, nil, {HOME = '/home/u', XDG_CONFIG_HOME = CONFIG, XDG_PICTURES_DIR = '$HOME/Im\195\161genes'})
	eq(start(FILM), '/home/u/Im\195\161genes/mpv', 'from the environment')
end)

-- Loads the script with `content` as user-dirs.dirs (nil: no file) and starts a film.
local function film_with_user_dirs(content)
	load()
	if content then write(CONFIG .. '/user-dirs.dirs', content) end
	return (start(FILM))
end

test('Linux: XDG_PICTURES_DIR from user-dirs.dirs', function()
	eq(film_with_user_dirs('# This file is written by xdg-user-dirs-update\n'
		.. 'XDG_DESKTOP_DIR="$HOME/Schreibtisch"\nXDG_PICTURES_DIR="$HOME/Bilder"\n'), '/home/u/Bilder/mpv', '$HOME form')
	eq(film_with_user_dirs('XDG_PICTURES_DIR="${HOME}/Fotos/"\r\n'), '/home/u/Fotos/mpv', '${HOME} form, CRLF and trailing slash')
	eq(film_with_user_dirs('XDG_PICTURES_DIR="/srv/pics"\n'), '/srv/pics/mpv', 'absolute path')
	eq(film_with_user_dirs('XDG_PICTURES_DIR="pics"\n'), PICS, 'relative: ignored')
	eq(film_with_user_dirs(nil), PICS, 'no file: ~/Pictures/mpv')
end)

test('the pictures folder is worked out once, not for every file', function()
	load()
	write(CONFIG .. '/user-dirs.dirs', 'XDG_PICTURES_DIR="$HOME/Bilder"\n')
	eq(start(FILM), '/home/u/Bilder/mpv', 'first file')
	write(CONFIG .. '/user-dirs.dirs', 'XDG_PICTURES_DIR="$HOME/Other"\n')
	eq(start(FILM), '/home/u/Bilder/mpv', 'second file: the same, the file is not read again')
end)

test('xdg_path: long runs of spaces or slashes cost linear time', function()
	local s = load()
	local value = '"/srv/pics' .. string.rep(' ', 20000) .. 'x' .. string.rep(' ', 20000) .. '"'
	local t = os.clock()
	s.xdg_path(value, '/home/u')
	s.xdg_path('/srv' .. string.rep('/', 20000) .. 'x' .. string.rep(' ', 20000), '/home/u')
	s.xdg_path(string.rep(' ', 20000) .. 'x' .. string.rep(' ', 20000) .. 'y', '/home/u')
	assert(os.clock() - t < 0.1, 'took ' .. (os.clock() - t) .. ' s')
	eq(s.xdg_path('  "$HOME/Fotos//"  ', '/home/u'), '/home/u/Fotos', 'trimmed')
	eq(s.xdg_path('/', '/home/u'), nil, 'root alone')
	-- Through user-dirs.dirs too.
	t = os.clock()
	eq(film_with_user_dirs('XDG_PICTURES_DIR=/srv/pics' .. string.rep(' ', 20000) .. 'x\n'), '/srv/pics/mpv', 'value cut to 4096 bytes, then trimmed')
	assert(os.clock() - t < 0.1, 'through the file took ' .. (os.clock() - t) .. ' s')
end)

test('screenshot-dir=~~desktop/ (mpv\'s pseudo-gui profile) counts as not set', function()
	load(nil, {['screenshot-dir'] = '~~desktop/'})
	local dir, template = start(FILM)
	eq(dir, PICS, 'film: Pictures')
	eq(template, 'mpv-shot%n', 'film: the user\'s template')
	dir = start(FRIEREN)
	eq(dir, PICS .. '/Sousou no Frieren', 'episode: Pictures')
	dir = start(FILM)
	eq(dir, PICS, 'film again: still Pictures')
	-- folder=~~desktop/ is the way to the desktop.
	load({[OPT .. 'folder'] = '~~desktop/'}, {['screenshot-dir'] = '~~desktop/'})
	mock.expand['~~desktop/'] = '/home/u/Desktop'
	eq(start(FRIEREN), '/home/u/Desktop/Sousou no Frieren', 'folder option: the desktop')
end)

test('macOS and Windows: Pictures in the home folder', function()
	load(nil, {platform = 'darwin'}, {HOME = '/Users/u', XDG_PICTURES_DIR = '/elsewhere'})
	eq(start(FRIEREN), '/Users/u/Pictures/mpv/Sousou no Frieren', 'macOS ignores XDG')
	load(nil, {platform = 'windows'}, {USERPROFILE = 'C:\\Users\\u'})
	eq(start(FRIEREN), 'C:\\Users\\u\\Pictures\\mpv\\Sousou no Frieren', 'Windows')
	eq(start(FILM), 'C:\\Users\\u\\Pictures\\mpv', 'Windows, film')
end)

test('no folder at all: a warning and nothing touched', function()
	load(nil, nil, {})
	start(FRIEREN)
	eq(#mock.sets, 0, 'nothing set')
	eq(#mock.logs.warn, 1, 'one warning')
end)

test('mpv refuses the template: a warning and the folder put back', function()
	load()
	mock.set_fails['screenshot-template'] = true
	local dir, template = start(FRIEREN)
	eq(dir, '', 'folder as it was')
	eq(template, 'mpv-shot%n', 'template as it was')
	eq(#mock.logs.warn, 1, 'one warning')
	-- Once mpv takes it again, all goes as usual: the folder put back is not taken for the user's.
	mock.set_fails['screenshot-template'] = nil
	dir = start(FRIEREN)
	eq(dir, PICS .. '/Sousou no Frieren', 'works again')
end)

test('mpv refuses the folder: a warning and nothing changed', function()
	load()
	mock.set_fails['screenshot-dir'] = true
	local dir, template = start(FRIEREN)
	eq(dir, '', 'folder as it was')
	eq(template, 'mpv-shot%n', 'template untouched')
	eq(#mock.logs.warn, 1, 'one warning')
end)

-- Cards -----------------------------------------------------------------------

-- load() with suji 0.10.0 showing its cards (osd-level=0).
local function load_suji(opts, props)
	local all = {['user-data/suji/enabled'] = true, ['user-data/suji/version'] = '0.10.0', ['user-data/suji/pip'] = false,
		['osd-dimensions'] = {w = 1280, h = 720}, ['osd-level'] = 0}
	for k, v in pairs(props or {}) do all[k] = v end
	local script = load(opts, all)
	mock.suji = true
	return script
end

-- The cards sent to suji, as `kind seconds text`.
local function cards()
	local list = {}
	for _, c in ipairs(mock.commands) do
		if c[3] == 'suji-message' then list[#list + 1] = c[5] .. ' ' .. c[6] .. ' ' .. c[4] end
	end
	return list
end

-- How many times hikari took its card away.
local function clears()
	local n = 0
	for _, c in ipairs(mock.commands) do
		if c[3] == 'suji-message-clear' and c[4] == 'hikari_screenshots' then n = n + 1 end
	end
	return n
end

-- The pending screenshot: its flag, and whether mpv shows its own message.
local function pending()
	eq(#mock.async, 1, 'one screenshot')
	local cmd = mock.async[1].cmd
	eq(cmd.name, 'screenshot', 'command')
	return cmd.flags, cmd._flags ~= nil and cmd._flags[1] == 'osd-auto'
end

-- Takes a screenshot that mpv saves as `file`, and returns its card.
local function card_of(file)
	mock.bindings.screenshot()
	mock.finish_async(true, {filename = file})
	return cards()[#cards()]
end

test('keys: mpv\'s three, each with its flag, and a card with the name once saved', function()
	for name, want in pairs({screenshot = {'s', 'subtitles'}, ['screenshot-video'] = {'S', 'video'},
		['screenshot-window'] = {'Ctrl+s', 'window'}}) do
		load_suji()
		start(FRIEREN)
		eq(mock.keys[name], want[1], name)
		mock.bindings[name]()
		local mode, osd = pending()
		eq(mode, want[2], name .. ' flag')
		eq(osd, false, name .. ': no message of mpv\'s')
		eq(#cards(), 0, 'no card before it is saved')
		mock.finish_async(true, {filename = PICS .. '/Sousou no Frieren/Sousou no Frieren E05 0001.png'})
		eq(table.concat(cards(), '|'), 'success 2 Screenshot saved · Sousou no Frieren E05 0001.png', name)
		eq(#mock.osd, 0, 'nothing on the OSD')
	end
end)

test('a screenshot that fails: an error card; saved without a name: no name', function()
	load_suji({['hikari-language'] = 'es'})
	start(FRIEREN)
	mock.bindings.screenshot()
	mock.finish_async(false, nil, 'error running command')
	eq(cards()[1], 'error 2 No se pudo hacer la captura')
	mock.bindings.screenshot()
	mock.finish_async(true, nil)
	eq(cards()[2], 'success 2 Captura guardada')
end)

test('no suji, or its messages off: as mpv\'s key, with its message', function()
	local cases = {
		{'user-data/suji/enabled', false}, {'osd-level', 1}, {'osd-level', 3},
	}
	for i = 0, #cases do
		if i == 0 then load() else load_suji(nil, {[cases[i][1]] = cases[i][2]}) end
		start(FRIEREN)
		mock.bindings['screenshot-window']()
		local mode, osd = pending()
		eq(mode, 'window', 'flag, case ' .. i)
		eq(osd, true, 'mpv\'s message, case ' .. i)
		mock.finish_async(false, nil, 'error')
		eq(#cards() + #mock.osd, 0, 'nothing of hikari\'s, case ' .. i)
	end
end)

test('mpv silent but no cards (PiP, suji 0.9.0): the message on the OSD, out of a window screenshot', function()
	for prop, value in pairs({['user-data/suji/pip'] = true, ['user-data/suji/version'] = '0.9.0'}) do
		load_suji(nil, {[prop] = value})
		start(FRIEREN)
		mock.bindings['screenshot-window']()
		eq(select(2, pending()), false, prop)
		mock.finish_async(false, nil, 'error')
		eq(#cards(), 0, prop .. ': no card')
		eq(table.concat(mock.osd, '|'), 'Could not take the screenshot', prop)
		mock.bindings['screenshot-window']()
		eq(pending(), 'window', prop .. ': at once')
		eq(mock.osd[2], '', prop .. ': cleared first')
	end
end)

test('enabled=no or no hikari-notice: no keys; input-builtin-bindings=no: only the commands', function()
	load_suji({[OPT .. 'enabled'] = 'no'})
	eq(next(mock.bindings), nil, 'enabled=no')
	load_suji(nil, {['input-builtin-bindings'] = false})
	eq(next(mock.keys), nil, 'input-builtin-bindings=no: no keys')
	for _, name in ipairs({'screenshot', 'screenshot-video', 'screenshot-window'}) do
		start(FRIEREN)
		mock.bindings[name]()
		mock.finish_async(true, {filename = '/a/1.png'})
		mock.advance(3)
	end
	eq(#cards(), 3, 'the three commands')
	package.preload['hikari-notice'] = function() error('missing') end
	load_suji()
	package.preload['hikari-notice'] = nil
	eq(next(mock.bindings), nil, 'no module')
	eq(start(FRIEREN), PICS .. '/Sousou no Frieren', 'the folders still work')
end)

test('osd-level=0 of the user with suji-messages=no: silent, as mpv', function()
	load_suji({['suji-messages'] = 'no'})
	start(FRIEREN)
	mock.bindings.screenshot()
	eq(select(2, pending()), true, 'left to mpv')
	mock.finish_async(true, {filename = '/a/1.png'})
	eq(#cards() + #mock.osd, 0, 'nothing of hikari\'s')
end)

test('several at once: the error of one is not lost, nor kept for the next', function()
	load_suji()
	start(FRIEREN)
	mock.bindings.screenshot()
	mock.bindings.screenshot()
	mock.finish_async(false, nil, 'error')
	eq(#cards(), 0, 'waits for the other one')
	mock.finish_async(true, {filename = '/a/2.png'})
	eq(table.concat(cards(), '|'), 'error 2 Could not take the screenshot')
	eq(card_of('/a/3.png'), 'success 2 Screenshot saved · 3.png', 'the next one')
end)

test('window: waits for the last card to go; the others do not', function()
	load_suji()
	start(FRIEREN)
	card_of('/a/1.png')
	mock.bindings.screenshot()
	eq(pending(), 'subtitles', 'at once')
	mock.finish_async(true, {filename = '/a/2.png'})
	mock.advance(1)
	mock.bindings['screenshot-window']()
	eq(#mock.async, 0, 'waits')
	eq(#cards(), 2, 'no other card')
	eq(clears(), 1, 'the card taken away')
	mock.advance(0.2)
	mock.bindings['screenshot-window']()
	eq(clears(), 1, 'not again while it goes')
	mock.advance(0.11)
	eq(#mock.async, 2, 'both taken')
	mock.finish_async(true, {filename = '/a/3.png'})
	eq(#cards(), 2, 'no card with another one on its way')
	mock.finish_async(true, {filename = '/a/4.png'})
	eq(cards()[3], 'success 2 Screenshot saved · 4.png')
	mock.advance(2.4)
	mock.bindings['screenshot-window']()
	eq(pending(), 'window', 'no card on screen: at once')
end)

test('card: hostile names on one line, whole UTF-8', function()
	local script = load_suji()
	start(FILM)
	local card = card_of('/a/b\n{\\an5}\27[31m\226\128\174x\253\254.png')
	eq(card, 'success 2 Screenshot saved · an5}[31mx.png')
	assert(not card:find('%c') and not card:find('[/\\]') and valid_utf8(card), card)
	eq(script.card_name('C:\\Users\\u\\x.png'), 'x.png', 'Windows')
	eq(script.card_name('/a/'), nil); eq(script.card_name(nil), nil)
end)

test('card on a stream: no name made from its address by the user\'s template', function()
	local STREAM = 'https://cdn.example.org/get?token=SECRET123'
	local file = '/a/get?token=SECRET123 0001.png'
	for _, path in ipairs({STREAM, 'mpv://play?url=' .. STREAM, '/play?url=https:/cdn.example.org/get?token=SECRET123'}) do
		for _, template in ipairs({'%F %n', '%{path}%n', '%f%#04n'}) do
			load_suji(nil, {['screenshot-template'] = template})
			start(path)
			eq(card_of(file), 'success 2 Screenshot saved', template .. ' on ' .. path)
		end
		load_suji(nil, {['screenshot-template'] = 'shot%#04n'})
		start(path)
		eq(card_of('/a/shot0001.png'), 'success 2 Screenshot saved · shot0001.png', 'only a number')
	end
	load_suji(nil, {['screenshot-template'] = '%F %n'})
	start(SEANIME)
	eq(card_of('/a/One Piece E1100 0001.png'), 'success 2 Screenshot saved · One Piece E1100 0001.png', 'an episode')
	-- Changed since the file started: the user's from that moment.
	mock.props['screenshot-template'] = '%f'
	eq(card_of(file), 'success 2 Screenshot saved', 'template changed while it plays')
	start(FILM)
	mock.props['screenshot-template'] = '%{path} %n'
	eq(card_of('/a/Film 0001.png'), 'success 2 Screenshot saved', 'a local file, with a property')
	mock.props['screenshot-template'] = '%F %n'
	eq(card_of('/a/Film 0001.png'), 'success 2 Screenshot saved · Film 0001.png', 'a local file')
end)

os.getenv = real_getenv
os.execute('rm -rf "' .. CONFIG .. '"')
print(string.format('\n%d passed, %d failed', passed, failed))
os.exit(failed == 0 and 0 or 1)
