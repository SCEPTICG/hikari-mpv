-- Run from the repository root: lua tests/test_notice.lua
-- The messages module (script-modules/hikari-notice.lua): suji's cards when
-- suji can show them, mpv's OSD otherwise.
package.path = './tests/?.lua;./portable_config/script-modules/?.lua;' .. package.path
local mock = require('mock_mp')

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

-- What was shown, in order: `card <text>|<kind>|<seconds>`, `osd <text>|<seconds>`
-- or `clear <id>`.
local shown

-- Too long for a card.
local LONG = ('x'):rep(301)

-- A fresh module, as each mpv script gets one. `version`: suji's, turned on, in
-- a window (nil: no suji).
local function fresh(version)
	mock.install('hikari_test')
	shown = {}
	if version then
		mock.suji = true
		mock.props['user-data/suji/version'] = version
		mock.props['user-data/suji/enabled'] = true
		mock.props['user-data/suji/pip'] = false
	end
	mock.props['osd-dimensions'] = {w = 1280, h = 720}
	local commandv = mp.commandv
	mp.commandv = function(...)
		local ok, err = commandv(...)
		local a = {...}
		if ok and a[1] == 'script-message-to' and a[2] == 'suji' and a[3] == 'suji-message' then
			eq(a[7], 'hikari_test', 'id')
			shown[#shown + 1] = 'card ' .. table.concat({a[4], a[5], a[6]}, '|')
		elseif ok and a[3] == 'suji-message-clear' then
			shown[#shown + 1] = 'clear ' .. tostring(a[4])
		end
		return ok, err
	end
	mp.osd_message = function(text, seconds) shown[#shown + 1] = 'osd ' .. text .. '|' .. tostring(seconds) end
	return require('hikari-notice')
end

local function all() return table.concat(shown, '; ') end

test('suji 0.10.0 or newer: a card, with its kind and seconds, and no OSD', function()
	for _, version in ipairs({'0.10.0', '0.11.2', '1.0.0'}) do
		local n = fresh(version)
		n.show('Copied', 4, 'success')
		n.show('No kind', 3)
		eq(all(), 'card Copied|success|4; card No kind|info|3', version)
	end
end)

test('an older suji, or one without a version: the OSD, nothing sent to suji', function()
	for _, version in ipairs({'0.9.0', '0.9.9', '0.3.0', 'dev', ''}) do
		local n = fresh(version)
		n.show('Copied', 4, 'success')
		eq(all(), 'osd Copied|4', version)
		eq(#mock.commands, 0, version .. ': commands')
	end
	local n = fresh('0.10.0')
	mock.props['user-data/suji/version'] = nil
	n.show('Copied', 4)
	eq(all(), 'osd Copied|4', 'no version')
end)

test('uosc, or no interface: the OSD, with the same text and seconds', function()
	local n = fresh()
	n.show('Copied', 4, 'success')
	n.show('Downloading', 600)
	n.show('Address:\nhttps://example.org', 10, 'error')
	eq(all(), 'osd Copied|4; osd Downloading|600; osd Address:\nhttps://example.org|10')
	eq(#mock.commands, 0, 'commands')
	eq(#mock.timers, 0, 'timers')
end)

test('suji turned off, in picture in picture or without a window: the OSD', function()
	for prop, value in pairs({['user-data/suji/enabled'] = false, ['user-data/suji/pip'] = true, ['osd-dimensions'] = {w = 0, h = 0}}) do
		local n = fresh('0.10.0')
		mock.props[prop] = value
		eq(n.cards(), false, prop)
		n.show('Copied', 4)
		eq(all(), 'osd Copied|4', prop)
	end
end)

test('suji is looked at each time: not there yet, then there, then off', function()
	local n = fresh('0.10.0')
	mock.props['user-data/suji/enabled'] = nil
	n.show('one', 1)
	mock.advance(2)
	mock.props['user-data/suji/enabled'] = true
	n.show('two', 1)
	mock.advance(2)
	mock.props['user-data/suji/enabled'] = false
	n.show('three', 1)
	eq(all(), 'osd one|1; card two|info|1; osd three|1')
end)

test('a suji that died with its properties left: the OSD', function()
	local n = fresh('0.10.0')
	mock.suji = false
	n.show('Copied', 4)
	n.show('Address:\nhttps://example.org', 10)
	eq(all(), 'osd Copied|4; osd |0; osd Address:\nhttps://example.org|10')
end)

test('what does not fit on a card goes whole to the OSD', function()
	local function sent(text)
		local n = fresh('0.10.0')
		n.show(text, 3)
		return all():match('^%a+')
	end
	eq(sent(('é'):rep(300)), 'card', '300 characters, 600 bytes')
	eq(sent(('é'):rep(301)), 'osd', '301 characters')
	eq(sent('a\nb\nc'), 'card', 'three lines')
	eq(sent('a\nb\nc\nd'), 'osd', 'four lines')
	eq(sent('a\n' .. ('é'):rep(80)), 'card', 'a line of 80 characters')
	eq(sent('a\n' .. ('é'):rep(81)), 'osd', 'a line of 81')
end)

test('a text with line breaks: a card only in a window with room for the widest one', function()
	for _, case in ipairs({
		{962, nil, nil, 'card'}, {961, nil, nil, 'osd'}, {1920, 2, nil, 'osd'}, {1924, 2, nil, 'card'},
		{1442, nil, '1.5', 'osd'}, {1443, nil, '1.5', 'card'},
	}) do
		local n = fresh('0.10.0')
		mock.props['osd-dimensions'] = {w = case[1], h = 720}
		mock.props['display-hidpi-scale'] = case[2]
		mock.props['options/script-opts'] = {['suji-scale'] = case[3]}
		n.show('a\nb', 3)
		eq(all():match('^%a+'), case[4], table.concat({case[1], tostring(case[2]), tostring(case[3])}, ' '))
		n = fresh('0.10.0')
		mock.props['osd-dimensions'] = {w = 300, h = 200}
		n.show('no line breaks', 3)
		eq(all():match('^%a+'), 'card', 'one line, any window')
	end
end)

test('the texts with something to read whole: on a card in the 13 languages, but for the install command', function()
	local i18n = require('hikari-i18n')
	local vars = {url = 'https://github.com/SCEPTICG/hikari-mpv/releases/tag/v10.10.10',
		command = 'curl -fsSL https://github.com/SCEPTICG/hikari-mpv/releases/latest/download/hikari.sh | bash'}
	for key, where in pairs({update_browser_failed = 'card', update_aur_help = 'card', update_deb_help = 'card',
		update_copy_failed_terminal = 'osd', update_copy_failed_powershell = 'osd'}) do
		for _, language in ipairs(i18n.LANGUAGES) do
			local n = fresh('0.10.0')
			n.show(i18n.t(key, vars, language.code), 10)
			eq(all():match('^%a+'), where, key .. ' ' .. language.code)
		end
	end
end)

test('a card after an OSD message clears it first, only while it is up', function()
	local n = fresh('0.10.0')
	n.show(LONG, 10)
	mock.advance(5)
	n.show('card', 3)
	eq(all(), 'osd ' .. LONG .. '|10; osd |0; card card|info|3')
	n = fresh('0.10.0')
	n.show(LONG, 10)
	mock.advance(11)
	n.show('card', 3)
	eq(all(), 'osd ' .. LONG .. '|10; card card|info|3', 'gone by itself')
end)

test('an OSD message after a card: the card goes first', function()
	local n = fresh('0.10.0')
	n.show('old', 8)
	n.show(LONG, 10, 'error')
	eq(all(), 'card old|info|8; clear hikari_test')
	mock.advance(0.31)
	eq(all(), 'card old|info|8; clear hikari_test; osd ' .. LONG .. '|10')
	-- Another notice before it comes takes its place.
	n = fresh('0.10.0')
	n.show('old', 8)
	n.show(LONG, 10)
	n.show('new', 3)
	mock.advance(20)
	eq(all(), 'card old|info|8; clear hikari_test; card new|info|3')
	-- A card that is gone needs nothing.
	n = fresh('0.10.0')
	n.show('old', 8)
	mock.advance(9)
	n.show(LONG, 10)
	eq(all(), 'card old|info|8; osd ' .. LONG .. '|10')
end)

test('a long notice is sent once, with all its seconds', function()
	local n = fresh('0.10.0')
	n.show('Downloading', 600)
	mock.advance(599)
	eq(all(), 'card Downloading|info|600')
	n.show('Installing', 5)
	eq(all(), 'card Downloading|info|600; card Installing|info|5')
end)

test('clear: only what is up, with the id of the script, and how long it takes', function()
	local n = fresh('0.10.0')
	eq(n.clear(), 0, 'nothing up')
	eq(all(), '')
	n.show('card', 2)
	eq(n.clear(), 0.3, 'the fade')
	eq(all(), 'card card|info|2; clear hikari_test')
	mock.advance(0.2)
	assert(math.abs(n.clear() - 0.1) < 1e-6, 'what is left of it')
	eq(#shown, 2, 'not sent again')
	mock.advance(0.2)
	eq(n.clear(), 0, 'gone')
	mock.props['user-data/suji/pip'] = true
	n.show('text', 2)
	eq(n.clear(), 0, 'the OSD, at once')
	eq(shown[4], 'osd |0')
	n.show('text', 2)
	mock.advance(3)
	n.clear()
	eq(#shown, 5, 'an OSD message that is gone: whatever is there now stays')
end)

-- The scripts with messages: all of them through the module, and none broken without it.
local SCRIPTS = {'language', 'links', 'palettes', 'skip', 'sublines', 'subs', 'update', 'upscale'}

test('the scripts send every message through the module', function()
	for _, name in ipairs(SCRIPTS) do
		local f = assert(io.open('portable_config/scripts/hikari-' .. name .. '.lua', 'rb'))
		local src = f:read('*a')
		f:close()
		assert(src:find("local notify = notice and notice.show or mp.osd_message\n", 1, true), name .. ': notify')
		assert(not src:find('mp.osd_message(', 1, true), name .. ': calls mp.osd_message itself')
	end
end)

test('without the module the scripts load all the same and use the OSD', function()
	local searched = package.path
	for _, name in ipairs(SCRIPTS) do
		mock.install('hikari_' .. name)
		package.loaded['hikari-notice'] = nil
		package.preload['hikari-notice'] = function() error('missing') end
		local ok, err = pcall(dofile, 'portable_config/scripts/hikari-' .. name .. '.lua')
		package.preload['hikari-notice'] = nil
		assert(ok, name .. ': ' .. tostring(err))
		eq(package.path, searched, name .. ': package.path')
		assert(table.concat(mock.logs.warn, ' '):find('cannot load script-modules/hikari-notice.lua', 1, true), name .. ': warning')
	end
	-- The last way in: a rejected link says so on the OSD.
	mock.install('hikari_links')
	package.preload['hikari-notice'] = function() error('missing') end
	dofile('portable_config/scripts/hikari-links.lua')
	package.preload['hikari-notice'] = nil
	mock.props['stream-open-filename'] = 'mpv://play?url=file:///etc/passwd'
	mock.hooks.on_load.fn()
	eq(#mock.osd, 1, 'message')
end)

print(string.format('\n%d passed, %d failed', passed, failed))
os.exit(failed == 0 and 0 or 1)
