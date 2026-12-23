-- Run from the repository root: lua tests/test_skip.lua
package.path = './tests/?.lua;' .. package.path
local mock = require('mock_mp')

local SCRIPT = 'portable_config/scripts/hikari-skip.lua'
local SCRIPT_NAME = 'hikari_skip'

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

-- Loads the script with fresh mocks; `opts` are the script-opts mpv would pass.
local function load(opts)
	mock.install(SCRIPT_NAME)
	mock.script_opts = opts or {}
	-- The assertions below are in Spanish: unless a test says otherwise, hikari speaks Spanish.
	if mock.script_opts['hikari-language'] == nil then mock.script_opts['hikari-language'] = 'es' end
	HIKARI_SKIP_TEST = true
	local chunk = assert(loadfile(SCRIPT))
	return chunk()
end

local function chapters(list)
	local out = {}
	for i, c in ipairs(list) do out[i] = {time = c[1], title = c[2]} end
	return out
end

-- A typical episode: cold open, OP, part A, ED, preview.
local EPISODE = chapters({
	{0, 'Cold open'}, {90, 'Opening'}, {180, 'Part A'}, {1300, 'Ending'}, {1390, 'Preview'},
})

-- Loads the script with a 1280x720 OSD and an episode loaded at `time`.
local function play(time, list, opts)
	local s = load(opts)
	mock.set('osd-dimensions', {w = 1280, h = 720})
	mock.set('duration', 1420)
	mock.set('chapter-list', list or EPISODE)
	mock.set('time-pos', time)
	return s
end

local function overlay(s) return s.overlay end
local function section(s) return mock.sections[s.MOUSE_SECTION] end
local function center(rect) return {x = (rect.x0 + rect.x1) / 2, y = (rect.y0 + rect.y1) / 2, hover = true} end
-- The commands sent, less uosc's set-min-visibility (the pointer on the button).
local function skips()
	local list = {}
	for _, c in ipairs(mock.commands) do
		if c[3] ~= 'set-min-visibility' then list[#list + 1] = c end
	end
	return list
end

-- Classification ----------------------------------------------------------------

test('openings and endings are recognised like uosc (plus Japanese)', function()
	local s = load()
	for _, title in ipairs({'OP', 'op', 'Opening', '  OPENING  ', 'OP Theme', 'Episode 1 OP',
		'Main Opening', 'オープニング', 'オープニングテーマ',
		'Opening - “Gurenge” by LiSA', 'Opening – Gurenge', 'Opening — Gurenge', 'Opening: Gurenge',
		'Opening:', 'Opening (Creditless)', 'Opening [NCOP]', 'Opening Theme', 'OPENING SONG'}) do
		local kind = s.classify(title)
		eq(kind and kind.name, 'openings', title)
	end
	for _, title in ipairs({'ED', 'ed', 'Ending', 'ENDING', 'Ending Theme', 'ED 1', 'Episode 1 ED',
		'Main Ending', 'エンディング', 'Credits', 'CREDITS', 'End Credits', 'Credits Roll'}) do
		local kind = s.classify(title)
		eq(kind and kind.name, 'endings', title)
	end
end)

test('lookalike titles are not openings or endings', function()
	local s = load()
	for _, title in ipairs({'Operation', 'Opening Night Part', 'Opening Night - Part 1', 'Opening Ceremony',
		'Opening-Night', 'Openings', 'Openings - Part 1', 'OP1', 'Top', 'Edward',
		'Edge', 'Bed', 'Endings', 'Pending', 'The End', 'Part A', '', 'Chapter 1',
		'Credit', 'Discredits', 'Creditscene'}) do
		eq(s.classify(title), nil, title)
	end
	eq(s.classify(nil), nil, 'nil title')
	eq(s.classify(42), nil, 'number title')
end)

test('intros are on and outros off by default', function()
	local s = load()
	for _, title in ipairs({'Intro', 'Avant', 'Prologue'}) do
		eq(s.classify(title).name, 'intros', title)
	end
	for _, title in ipairs({'Outro', 'Closing', 'Preview', 'PV'}) do
		eq(s.classify(title), nil, title)
	end
	s = load({['hikari-skip-intros'] = 'no'})
	eq(s.classify('Intro'), nil, 'intros=no')
end)

test('intros and outros can be enabled, openings and endings disabled', function()
	local s = load({['hikari-skip-intros'] = 'yes', ['hikari-skip-outros'] = 'yes',
		['hikari-skip-openings'] = 'no', ['hikari-skip-endings'] = 'no'})
	for _, title in ipairs({'Intro', 'Cold intro', 'Avant', 'Prologue'}) do
		eq(s.classify(title).name, 'intros', title)
	end
	for _, title in ipairs({'Outro', 'Closing', 'Closing Credits', 'Preview', 'PV'}) do
		eq(s.classify(title).name, 'outros', title)
	end
	eq(s.classify('OP'), nil, 'openings disabled')
	eq(s.classify('Ending'), nil, 'endings disabled')
	local i18n = dofile('portable_config/script-modules/hikari-i18n.lua')
	eq(i18n.t(s.classify('Intro').label), 'Saltar intro ›')
	eq(i18n.t(s.classify('Preview').label), 'Saltar avance ›')
end)

test('Japanese avant, preview and theme song titles', function()
	local s = load({['hikari-skip-outros'] = 'yes'})
	for _, title in ipairs({'アバン', 'アバンタイトル', '  アバン  '}) do
		local kind = s.classify(title)
		eq(kind and kind.name, 'intros', title)
	end
	for _, title in ipairs({'予告', '次回予告', '次回予告 第2話', '次回予告　第2話', '次回予告「旅立ち」'}) do
		local kind = s.classify(title)
		eq(kind and kind.name, 'outros', title)
	end
	-- 主題歌 depends on where it is: nothing while that is not known.
	eq(s.classify('主題歌'), nil, '主題歌 without its place')
	eq(s.classify('主題歌', false, 0.1).name, 'openings', '主題歌 early')
	eq(s.classify('主題歌', false, 0.9).name, 'endings', '主題歌 late')
	-- Only as the whole title: inside one they are content, trailers or names.
	for _, title in ipairs({'予告状', '怪盗キッドの予告状', '予告編', '劇場版予告', '次回予告編',
		'アバン先生', 'アバンの使徒', '主題歌のテーマ', 'ncop', 'NCED', 'NCOP1'}) do
		eq(s.classify(title), nil, title)
	end
	eq(s.classify('エンディング主題歌', false, 0.1).name, 'endings', 'エンディング主題歌 early')
	eq(s.classify('オープニング主題歌', false, 0.9).name, 'openings', 'オープニング主題歌 late')
	-- Previews are outros: off by default, like Preview.
	s = load()
	eq(s.classify('次回予告'), nil, 'outros off')
end)

test('a theme song chapter: opening at the start of the file, ending at its end', function()
	local s = load()
	local late = s.build_ranges(chapters({{0, '本編'}, {1300, '主題歌'}, {1390, 'Cパート'}}), 1420)
	eq(#late, 1, 'one range'); eq(late[1].kind.name, 'endings'); eq(late[1].start, 1300); eq(late[1].finish, 1390)
	local early = s.build_ranges(chapters({{0, 'アバン'}, {90, '主題歌'}, {180, '本編'}}), 1420)
	eq(#early, 2, 'avant and opening'); eq(early[2].kind.name, 'openings'); eq(early[2].start, 90)
	-- The duration not known yet: nothing, until the ranges are built again.
	eq(#s.build_ranges(chapters({{0, '本編'}, {1300, '主題歌'}, {1390, 'Cパート'}}), nil), 0, 'unknown duration')
	-- Ending chapters of a film: a last 主題歌 is an ending, with nothing after it.
	local film = s.build_ranges(chapters({{0, '本編'}, {6800, '主題歌'}}), 7000)
	eq(#film, 1); eq(film[1].kind.name, 'endings')
	s = load({['hikari-skip-endings'] = 'no'})
	eq(#s.build_ranges(chapters({{0, '本編'}, {1300, '主題歌'}, {1390, 'Cパート'}}), 1420), 0, 'endings off')
end)

-- An episode that starts with the recap: recap, opening, part A, ending.
local RECAP_EPISODE = chapters({
	{0, 'Recap'}, {60, 'Opening'}, {150, 'Part A'}, {1300, 'Ending'},
})

test('recaps are recognised, on by default, and can be turned off', function()
	local s = load()
	for _, title in ipairs({'Recap', 'RECAP', '  recap  ', 'Recap of episode 3', 'Episode Recap',
		'Previously', 'Previously...', 'Previously…', 'Previously on', 'Previously on...', 'Previously on…',
		'Previously on Frieren', 'あらすじ', '前回のあらすじ'}) do
		local kind = s.classify(title)
		eq(kind and kind.name, 'recaps', title)
	end
	eq(s.classify('Recap').label, 'skip_recap')
	-- Content, not a recap: a wrong match would skip it.
	for _, title in ipairs({'Recapture', 'Recaps', 'Recap1', 'Summary', 'Résumé', 'Previously unseen',
		'Previous episode', 'Previouslyon', 'The previously lost tape'}) do
		eq(s.classify(title), nil, title)
	end
	s = load({['hikari-skip-recaps'] = 'no'})
	eq(s.classify('Recap'), nil, 'recaps=no')
	eq(#s.build_ranges(RECAP_EPISODE, 1420), 2, 'only the opening and the ending')
	s = load({['hikari-skip-extra_recaps'] = '^rückblick$'})
	eq(s.classify('Rückblick').name, 'recaps', 'extra_recaps')
end)

test('ranges: a recap to the next chapter; never as the last chapter', function()
	local s = load()
	local ranges = s.build_ranges(RECAP_EPISODE, 1420)
	eq(#ranges, 3)
	eq(ranges[1].kind.name, 'recaps'); eq(ranges[1].start, 0); eq(ranges[1].finish, 60)
	eq(ranges[1].next_time, 60)
	eq(ranges[2].kind.name, 'openings')
	-- A recap episode with one chapter called Recap is not skipped whole.
	eq(#s.build_ranges(chapters({{0, 'Recap'}}), 1420), 0, 'a single chapter')
	eq(#s.build_ranges(chapters({{0, 'Part A'}, {1300, 'Recap'}}), 1420), 0, 'the last chapter')
	local i18n = dofile('portable_config/script-modules/hikari-i18n.lua')
	eq(i18n.t(ranges[1].kind.label), 'Saltar resumen ›')
end)

test('ranges: a recap only at the start of the file (RECAP_SHARE), and not without a duration', function()
	local s = load()
	eq(s.RECAP_SHARE, 0.3)
	-- A lesson: its Recap near the end is content.
	local lesson = chapters({{0, 'Intro'}, {60, 'Part 1'}, {900, 'Recap'}, {1200, 'Outro'}})
	local ranges = s.build_ranges(lesson, 1420)
	eq(#ranges, 1, 'only the intro'); eq(ranges[1].kind.name, 'intros')
	-- Just before and just at 30 %.
	local before = chapters({{0, 'Part A'}, {425, 'Recap'}, {500, 'Part B'}})
	eq(#s.build_ranges(before, 1420), 1, 'starts before 30 %')
	local at = chapters({{0, 'Part A'}, {426, 'Recap'}, {500, 'Part B'}})
	eq(#s.build_ranges(at, 1420), 0, 'starts at 30 %')
	-- No duration yet (a stream): not counted until it is known.
	local unknown = s.build_ranges(RECAP_EPISODE, nil)
	eq(#unknown, 2, 'the opening and the ending, no recap, without a duration')
	eq(unknown[1].kind.name, 'openings'); eq(unknown[2].kind.name, 'endings')
	local p = play(5, RECAP_EPISODE)
	eq(p.layout().label, 'Saltar resumen ›', 'with the duration')
end)

test('a recap together with an ending in a title is an ending', function()
	local s = load()
	for _, title in ipairs({'Recap ED', 'Credits Recap', 'Recap Ending'}) do
		eq(s.classify(title).name, 'endings', title)
	end
end)

test('extra patterns are added; malformed ones are ignored safely', function()
	local s = load({['hikari-skip-extra_openings'] = '^op%d+$|^opening %d+$|[',
		['hikari-skip-extra_endings'] = '^credits$'})
	eq(s.classify('OP1').name, 'openings')
	eq(s.classify('Opening 2').name, 'openings')
	eq(s.classify('Credits').name, 'endings')
	eq(s.classify('Part A'), nil, 'malformed pattern does not match or crash')
end)

test('very long titles are cut before matching', function()
	local s = load()
	eq(s.classify(string.rep('a', 500) .. ' op'), nil, 'match past the cut')
	eq(s.classify('OP ' .. string.rep('x', 500)).name, 'openings')
end)

-- Ranges ------------------------------------------------------------------------

test('ranges: opening to next chapter, ending to next chapter', function()
	local s = load()
	local ranges = s.build_ranges(EPISODE, 1420)
	eq(#ranges, 2)
	eq(ranges[1].kind.name, 'openings'); eq(ranges[1].start, 90); eq(ranges[1].finish, 180)
	eq(ranges[1].next_time, 180)
	eq(ranges[2].kind.name, 'endings'); eq(ranges[2].start, 1300); eq(ranges[2].finish, 1390)
end)

test('an opening as last chapter does not count; an ending does', function()
	local s = load()
	eq(#s.build_ranges(chapters({{0, 'Part A'}, {500, 'OP'}}), 600), 0, 'last opening')
	local ranges = s.build_ranges(chapters({{0, 'Part A'}, {500, 'ED'}}), 600)
	eq(#ranges, 1)
	eq(ranges[1].finish, 600, 'ends at duration'); eq(ranges[1].next_time, nil)
	eq(s.build_ranges(chapters({{0, 'Part A'}, {500, 'ED'}}), nil)[1].finish, math.huge, 'unknown duration')
end)

test('chapters out of order are sorted; junk entries are skipped', function()
	local s = load()
	local list = {{time = 180, title = 'Part A'}, {time = 90, title = 'OP'}, {title = 'no time'},
		'junk', {time = 0 / 0, title = 'NaN'}, {time = 0, title = 'Cold open'}}
	local ranges = s.build_ranges(list, 1000)
	eq(#ranges, 1); eq(ranges[1].start, 90); eq(ranges[1].finish, 180)
	eq(#s.build_ranges(nil, 100), 0); eq(#s.build_ranges('x', 100), 0)
end)

test('current range by time, with its edges', function()
	local s = load()
	local ranges = s.build_ranges(EPISODE, 1420)
	eq(s.range_at(ranges, 89.9), nil, 'before')
	eq(s.range_at(ranges, 90), 1, 'start edge')
	eq(s.range_at(ranges, 150), 1, 'inside')
	eq(s.range_at(ranges, 180 - s.END_MARGIN - 0.01), 1, 'just before the end margin')
	eq(s.range_at(ranges, 180 - s.END_MARGIN), nil, 'end margin')
	eq(s.range_at(ranges, 180), nil, 'next chapter')
	eq(s.range_at(ranges, 1350), 2, 'ending')
	eq(s.range_at(ranges, nil), nil, 'no time')
end)

-- Visibility and drawing --------------------------------------------------------

test('without chapters nothing is drawn and time-pos is not observed', function()
	local s = load()
	mock.set('osd-dimensions', {w = 1280, h = 720})
	mock.set('chapter-list', {})
	eq(mock.observers['time-pos'] == nil or #mock.observers['time-pos'] == 0, true, 'no time-pos observer')
	mock.set('chapter-list', chapters({{0, 'A'}, {100, 'B'}}))
	eq(mock.observers['time-pos'] == nil or #mock.observers['time-pos'] == 0, true, 'none either')
	eq(overlay(s).updates, 0)
end)

test('the button is visible only inside the range', function()
	local s = play(10)
	eq(s.is_visible(), false, 'before'); eq(overlay(s).updates, 0)
	mock.set('time-pos', 95)
	eq(s.is_visible(), true, 'inside'); eq(overlay(s).visible, true)
	assert(overlay(s).data:find('Saltar opening ›', 1, true), 'opening label')
	eq(overlay(s).res_x, 1280); eq(overlay(s).res_y, 720)
	mock.set('time-pos', 200)
	eq(s.is_visible(), false, 'after'); eq(overlay(s).visible, false)
	mock.set('time-pos', 1310)
	assert(overlay(s).data:find('Saltar ending ›', 1, true), 'ending label')
end)

test('no redraw on every time-pos inside the range', function()
	local s = play(95)
	local updates = overlay(s).updates
	for t = 96, 170 do mock.set('time-pos', t) end
	eq(overlay(s).updates, updates, 'same range, no redraw')
	mock.set('time-pos', 300)
	mock.set('time-pos', 301)
	eq(overlay(s).removes, 1, 'removed once')
end)

test('stays visible when paused, hides when idle or a menu is open', function()
	local s = play(95)
	mock.set('pause', true)
	eq(s.is_visible(), true, 'paused')
	mock.set('user-data/uosc/menu/type', 'hikari-speed')
	eq(s.is_visible(), false, 'uosc menu'); eq(overlay(s).visible, false)
	mock.set('user-data/uosc/menu/type', nil)
	eq(s.is_visible(), true, 'menu closed'); eq(overlay(s).visible, true)
	mock.set('user-data/mpv/console/open', true)
	eq(s.is_visible(), false, 'console')
	mock.set('user-data/mpv/console/open', false)
	mock.set('idle-active', true)
	eq(s.is_visible(), false, 'idle')
end)

test('layout sits above uosc bar at the bottom right and scales', function()
	local s = play(95)
	local r = s.layout()
	eq(r.x1, 1280 - 16); eq(r.y1, 720 - 96)
	assert(r.x0 < r.x1 and r.y0 < r.y1, 'non-empty')
	assert(720 - r.y1 > 81, 'clears uosc default timeline + controls (81 px)')
	mock.set('fullscreen', true)
	local f = s.layout()
	eq(f.x1, 1280 - math.floor(16 * 1.3 + 0.5)); eq(f.y1, 720 - math.floor(96 * 1.3 + 0.5))
	assert(f.font_size > r.font_size, 'bigger in fullscreen')
	mock.set('fullscreen', false)
	mock.set('display-hidpi-scale', 2)
	eq(s.layout().y1, 720 - 192, 'hidpi')
	mock.set('osd-dimensions', {w = 1920, h = 1080})
	eq(overlay(s).res_x, 1920, 'redrawn for new size')
end)

test('margins are configurable', function()
	local s = play(95, nil, {['hikari-skip-margin_bottom'] = '150', ['hikari-skip-margin_right'] = '40'})
	local r = s.layout()
	eq(r.x1, 1280 - 40); eq(r.y1, 720 - 150)
end)

-- suji ----------------------------------------------------------------------------

test('hides while a menu of suji is open, as with uosc', function()
	local s = play(95)
	mock.set('user-data/suji/menu/type', 'hikari-speed')
	eq(s.is_visible(), false, 'suji menu'); eq(overlay(s).visible, false)
	mock.set('user-data/suji/menu/type', nil)
	eq(s.is_visible(), true, 'menu closed'); eq(overlay(s).visible, true)
	-- One of each: hidden until both close.
	mock.set('user-data/suji/menu/type', 'suji-more')
	mock.set('user-data/uosc/menu/type', 'hikari-speed')
	mock.set('user-data/uosc/menu/type', nil)
	eq(s.is_visible(), false, 'suji still has one')
	mock.set('user-data/suji/menu/type', nil)
	eq(s.is_visible(), true)
end)

test('with suji: above the height it publishes plus a 15 px gap times the scale; margin_bottom does not count', function()
	local s = play(95, nil, {['hikari-skip-margin_bottom'] = '150'})
	mock.set('user-data/suji/margins', {bottom = 62})
	local r = s.layout()
	eq(r.y1, 720 - 62 - 15)
	eq(r.x1, 1280 - 16, 'margin_right as before')
	eq(overlay(s).visible, true)
	-- suji's height already has its scale; the gap takes this script's.
	mock.set('fullscreen', true)
	eq(s.layout().y1, 720 - 62 - math.floor(15 * 1.3 + 0.5))
	mock.set('fullscreen', false)
	mock.set('display-hidpi-scale', 2)
	mock.set('user-data/suji/margins', {bottom = 124})
	eq(s.layout().y1, 720 - 124 - 30, 'hidpi')
	mock.set('user-data/suji/margins', {bottom = 62.4})
	eq(s.layout().y1, 720 - 62 - 30, 'rounded')
end)

test('with suji: no height, 0 or junk: margin_bottom, as before', function()
	local s = play(95)
	mock.set('user-data/suji/margins', {bottom = 62})
	eq(s.layout().y1, 720 - 77)
	for _, margins in ipairs({false, {bottom = 0}, {bottom = -5}, {bottom = 'abc'}, {}, 'x', {bottom = 0 / 0}}) do
		mock.set('user-data/suji/margins', margins or nil)
		eq(s.layout().y1, 720 - 96, 'margins ' .. tostring(margins))
	end
	mock.set('user-data/suji/margins', {bottom = 1e999})
	eq(s.layout().y1, 720 - 10000 - 15, 'bounded')
end)

-- suji's action button (suji 0.3.0 or newer) --------------------------------------

-- The show-action and hide-action messages sent to suji, in order.
local function actions()
	local out = {}
	for _, c in ipairs(mock.commands) do
		if c[1] == 'script-message-to' and c[2] == 'suji' and (c[3] == 'show-action' or c[3] == 'hide-action') then
			out[#out + 1] = c
		end
	end
	return out
end

-- suji as it starts: on, and its version sent to the scripts already running.
local function suji(version)
	mock.suji = true
	mock.set('user-data/suji/enabled', true)
	mock.messages['suji-version'](version)
end

-- A show-action, checked: id, label and a command back to this script.
local function shown(c, label)
	eq(c[3], 'show-action'); eq(c[4], 'hikari-skip', 'id')
	local data = mock.parse_json(c[5])
	eq(data.text, label, 'text')
	eq(#data.command, 3, 'command length')
	eq(data.command[1], 'script-message-to'); eq(data.command[2], SCRIPT_NAME); eq(data.command[3], 'skip-action')
	return data
end

test('suji 0.3.0: show-action with the label and a command back, nothing drawn here', function()
	local s = play(95)
	eq(overlay(s).visible, true, 'ours before suji')
	suji('0.3.0')
	local list = actions()
	eq(#list, 1)
	shown(list[1], 'Saltar opening ›')
	eq(overlay(s).visible, false, 'our overlay is gone')
	eq(s.layout(), nil)
	mock.set('mouse-pos', {x = 1200, y = 610, hover = true})
	eq(section(s).enabled, false, 'no click section')
	-- Nothing new while nothing changes.
	mock.set('time-pos', 100)
	mock.set('osd-dimensions', {w = 1920, h = 1080})
	eq(#actions(), 1, 'no resend')
	eq(overlay(s).updates, 1, 'drawn once, before suji')
end)

test('suji 0.3.0: a recap goes through show-action like the other kinds', function()
	local s = play(5, RECAP_EPISODE)
	suji('0.3.0')
	shown(actions()[1], 'Saltar resumen ›')
	eq(overlay(s).visible, false, 'drawn by suji')
	mock.messages['skip-action']()
	local seek
	for _, c in ipairs(mock.commands) do if c[1] == 'seek' then seek = c end end
	eq(seek and seek[2], '60.000', 'the command skips the recap')
	eq(actions()[#actions()][3], 'hide-action', 'and the button goes')
end)

test('suji 0.3.0: in a range from the start, no overlay at all', function()
	local s = load()
	suji('0.3.0')
	mock.set('osd-dimensions', {w = 1280, h = 720})
	mock.set('duration', 1420)
	mock.set('chapter-list', EPISODE)
	mock.set('time-pos', 95)
	eq(overlay(s).updates, 0, 'never drawn')
	eq(#actions(), 1); shown(actions()[1], 'Saltar opening ›')
end)

test('suji 0.3.0: hide-action when the range ends, and after the skip', function()
	local s = play(95)
	suji('0.3.0')
	mock.set('time-pos', 179.9)
	local list = actions()
	eq(#list, 2, 'range over')
	eq(list[2][3], 'hide-action'); eq(list[2][4], 'hikari-skip'); eq(list[2][5], nil)
	-- Into the ending: a new show-action with its label.
	mock.set('time-pos', 1310)
	shown(actions()[3], 'Saltar ending ›')
	mock.bindings.skip()
	list = actions()
	eq(#list, 4); eq(list[4][3], 'hide-action', 'after the skip')
	eq(overlay(s).updates, 1, 'never drawn here since suji')
end)

test('suji 0.3.0: the command skips like a click; nothing when no button of ours is up', function()
	local s = play(95)
	suji('0.3.0')
	mock.commands = {}
	mock.messages['skip-action']()
	eq(mock.commands[1][1], 'seek'); eq(mock.commands[1][2], '180.000'); eq(mock.commands[1][3], 'absolute+exact')
	eq(mock.commands[2][3], 'hide-action', 'then hidden')
	eq(s.guard_active(), false, 'no guard of ours: suji has its own')
	eq(section(s).enabled, false)
	-- A second, late message (or one by hand): no button, nothing.
	mock.commands = {}
	mock.messages['skip-action']()
	eq(#mock.commands, 0)
	mock.set('time-pos', 500)
	mock.messages['skip-action']()
	eq(#mock.commands, 0, 'outside a range')
end)

test('suji 0.3.0: hidden while a menu of uosc, the console or the context menu is open, back when it closes', function()
	local s = play(95)
	suji('0.3.0')
	for _, prop in ipairs({'user-data/uosc/menu/type', 'user-data/mpv/console/open', 'user-data/mpv/context-menu/open'}) do
		local n = #actions()
		mock.set(prop, prop == 'user-data/uosc/menu/type' and 'hikari-speed' or true)
		eq(#actions(), n + 1, prop)
		eq(actions()[n + 1][3], 'hide-action', prop)
		eq(overlay(s).visible, false, 'not ours either')
		-- The command does nothing meanwhile, and neither does the key.
		mock.commands = {}
		mock.messages['skip-action']()
		mock.bindings.skip()
		eq(#mock.commands, 0, prop .. ': no skip')
		if prop == 'user-data/uosc/menu/type' then mock.set(prop, nil) else mock.set(prop, false) end
		eq(#actions(), 1, prop .. ': show-action again')
		shown(actions()[1], 'Saltar opening ›')
	end
	-- suji's own menu: suji hides the button itself, nothing is sent.
	mock.commands = {}
	mock.set('user-data/suji/menu/type', 'suji-more')
	eq(#actions(), 0, 'suji menu: left to suji')
end)

test('suji 0.3.0: a new label is a new show-action (language, next episode)', function()
	play(95)
	suji('0.3.0')
	mock.set_script_opt('hikari-language', 'en')
	eq(#actions(), 2); shown(actions()[2], 'Skip opening ›')
	mock.set_script_opt('hikari-language', 'en')
	eq(#actions(), 2, 'same label: nothing')
	-- A last-chapter ending, then the next episode queued.
	local s = play(1350, chapters({{0, 'Part A'}, {1300, 'ED'}}))
	suji('0.3.0')
	shown(actions()[1], 'Saltar ending ›')
	mock.props['path'] = '/anime/ep01.mkv'
	mock.props['playlist-pos'] = 0
	mock.props['playlist-count'] = 2
	mock.props['playlist/1/filename'] = '/anime/ep02.mkv'
	mock.set(s.NEXT_PROP, {path = '/anime/ep01.mkv', next = '/anime/ep02.mkv'})
	eq(#actions(), 2); shown(actions()[2], 'Siguiente episodio ›')
end)

test('suji 0.3.0: turned off, ours again; turned on, show-action again', function()
	local s = play(95)
	suji('0.3.0')
	mock.set('user-data/suji/enabled', false)
	eq(overlay(s).visible, true, 'ours while suji is off')
	local n = #actions()
	mock.set('user-data/suji/enabled', true)
	eq(overlay(s).visible, false, 'suji again')
	eq(#actions(), n + 1); shown(actions()[n + 1], 'Saltar opening ›')
	-- suji gone (the property is deleted when mpv quits).
	mock.set('user-data/suji/enabled', nil)
	eq(overlay(s).visible, true, 'ours when suji is gone')
	-- Turned on outside a range: nothing to show.
	mock.set('time-pos', 500)
	n = #actions()
	mock.set('user-data/suji/enabled', true)
	eq(#actions(), n, 'no button wanted')
end)

test('suji 0.3.0: suji loaded again while playing (a new suji-version): show-action again', function()
	local s = play(95)
	suji('0.3.0')
	eq(#actions(), 1)
	mock.messages['suji-version']('0.3.0')
	eq(#actions(), 2, 'sent again')
	shown(actions()[2], 'Saltar opening ›')
	-- Outside a range there is nothing to send.
	mock.set('time-pos', 500)
	local n = #actions()
	mock.messages['suji-version']('0.3.0')
	eq(#actions(), n)
	eq(overlay(s).visible, false)
end)

test('suji 0.3.0: a new file drops the button; the next one in a range gets it again', function()
	local s = play(95)
	suji('0.3.0')
	mock.events['end-file']()
	eq(actions()[2][3], 'hide-action')
	mock.set('duration', 1420)
	mock.set('chapter-list', EPISODE)
	mock.set('time-pos', 95)
	eq(#actions(), 3); shown(actions()[3], 'Saltar opening ›')
	eq(overlay(s).updates, 1)
end)

test('suji 0.2.x or an unknown version: our own button, as before', function()
	for _, version in ipairs({'0.2.1', '0.2.9', '0.1.0', 'abc', ''}) do
		local s = play(95)
		mock.set('user-data/suji/margins', {bottom = 62})
		suji(version)
		eq(#actions(), 0, version)
		eq(overlay(s).visible, true, version)
		eq(s.layout().y1, 720 - 62 - 15, 'above suji, as before')
	end
	-- suji loaded before this script: no suji-version arrives.
	local s = play(95)
	mock.suji = true
	mock.set('user-data/suji/enabled', true)
	eq(#actions(), 0, 'no version known')
	eq(overlay(s).visible, true)
	-- Newer versions count.
	for _, version in ipairs({'0.3.0', '0.3.1-dev', '0.10.0', '1.0.0'}) do
		play(95)
		suji(version)
		eq(#actions(), 1, version)
	end
end)

-- suji 0.3.1 or newer: user-data/suji/version, set before user-data/suji/enabled.
local function suji_published(version)
	mock.suji = true
	mock.set('user-data/suji/version', version)
	mock.set('user-data/suji/enabled', true)
end

test('suji 0.3.1: the version it publishes is enough, with no suji-version (this script loaded later)', function()
	local s = play(95)
	suji_published('0.3.1')
	eq(#actions(), 1); shown(actions()[1], 'Saltar opening ›')
	eq(overlay(s).visible, false, 'drawn by suji')
	-- Set the other way round: the same.
	play(95)
	mock.suji = true
	mock.set('user-data/suji/enabled', true)
	eq(#actions(), 0, 'no version yet')
	mock.set('user-data/suji/version', '0.3.1')
	eq(#actions(), 1); shown(actions()[1], 'Saltar opening ›')
	-- Outside a range at first, then into one.
	s = play(500)
	suji_published('0.3.1')
	eq(#actions(), 0, 'no range')
	mock.set('time-pos', 1310)
	eq(#actions(), 1); shown(actions()[1], 'Saltar ending ›')
	eq(overlay(s).updates, 0, 'never drawn here')
end)

-- The property going away and coming back (mpv tells observers only of a
-- change, so a suji loaded again with the same version is the message's case).
test('suji 0.3.1: the property goes away and comes back: ours meanwhile, then show-action again', function()
	local s = play(95)
	suji_published('0.3.1')
	mock.set('user-data/suji/version', nil)
	mock.set('user-data/suji/enabled', nil)
	eq(overlay(s).visible, true, 'ours while suji is gone')
	suji_published('0.3.1')
	local list = actions()
	eq(list[#list][3], 'show-action', 'back to suji')
	eq(overlay(s).visible, false)
end)

test('suji 0.3.1: the version stops counting with our button up there: hide-action first, then ours', function()
	local s = play(95)
	suji_published('0.3.1')
	eq(#actions(), 1)
	mock.set('user-data/suji/version', '0.2.9')
	eq(#actions(), 2, 'hide-action sent')
	eq(actions()[2][3], 'hide-action'); eq(actions()[2][4], 'hikari-skip')
	eq(overlay(s).visible, true, 'ours now')
	-- With no button of ours up there, nothing is sent.
	play(500)
	suji_published('0.3.1')
	mock.set('user-data/suji/version', 'abc')
	eq(#actions(), 0, 'nothing to hide')
end)

test('suji: a published version below 0.3 or not valid: our own button, no error', function()
	for _, version in ipairs({'0.2.9', '0.1.0', 'abc', '', 'v0.3.1', ' 0.3.1', 0.3, 1, {'0.3.1'}, {major = 0, minor = 3}, true}) do
		local s = play(95)
		suji_published(version)
		eq(#actions(), 0, tostring(version))
		eq(overlay(s).visible, true, tostring(version))
	end
	-- Neither the property nor the message: ours.
	local s = play(95)
	mock.suji = true
	mock.set('user-data/suji/enabled', true)
	mock.set('user-data/suji/version', nil)
	eq(#actions(), 0, 'nothing known')
	eq(overlay(s).visible, true)
	-- Published, but suji turned off: ours.
	s = play(95)
	mock.suji = true
	mock.set('user-data/suji/version', '0.3.1')
	mock.set('user-data/suji/enabled', false)
	eq(#actions(), 0, 'suji off')
	eq(overlay(s).visible, true)
end)

test('without suji: nothing is sent to it, our own button as before', function()
	local s = play(95)
	eq(#actions(), 0)
	eq(overlay(s).visible, true)
	mock.set('time-pos', 500)
	eq(#actions(), 0)
	eq(overlay(s).visible, false)
end)

-- Colours -----------------------------------------------------------------------

test('colours come from uosc-color in BGR, with defaults', function()
	local s = load()
	local c = s.parse_colors({['uosc-color'] = 'foreground=5ad4e6,foreground_text=0b0d12,background=112233,background_text=e6edf3'})
	eq(c.foreground, '5ad4e6'); eq(c.background, '112233')
	eq(s.to_bgr('112233'), '332211'); eq(s.to_bgr('5ad4e6'), 'E6D45A')
	local d = s.parse_colors({})
	eq(d.foreground, 'ffffff'); eq(d.background, '000000')
	local bad = s.parse_colors({['uosc-color'] = 'foreground=zzzzzz,background=#ABCDEF,evil=000000'})
	eq(bad.foreground, 'ffffff', 'malformed ignored'); eq(bad.background, 'abcdef'); eq(bad.evil, nil)
	eq(s.parse_colors(nil).foreground, 'ffffff')
	eq(s.to_alpha(1), '00'); eq(s.to_alpha(0), 'FF'); eq(s.to_alpha(0.85), '26')
end)

test('drawing uses the active palette and changes it on the fly', function()
	local s = play(95)
	mock.set('script-opts', {['uosc-color'] = 'foreground=5ad4e6,foreground_text=0b0d12,background=112233,background_text=e6edf3'})
	local data = overlay(s).data
	assert(data:find('\\1c&H332211&', 1, true), 'background fill in BGR')
	assert(data:find('\\3c&HE6D45A&', 1, true), 'foreground border in BGR')
	assert(data:find('\\1c&HF3EDE6&', 1, true), 'background_text label')
	assert(data:find('\\1a&H26&', 1, true), 'background opacity 0.85')
	mock.set('script-opts', {['uosc-color'] = 'background=000000'})
	assert(overlay(s).data:find('\\1c&H000000&', 1, true), 'repainted')
end)

test('without uosc (no uosc-color, no menu type): the button is drawn in the default colours', function()
	local s = play(95)
	mock.uosc = false
	mock.set('script-opts', {})
	local o = overlay(s)
	assert(o.visible, 'shown')
	assert(o.data:find('\\1c&H000000&', 1, true), 'default background')
	assert(o.data:find('\\3c&HFFFFFF&', 1, true), 'default foreground border')
	eq(#mock.logs.error, 0)
end)

test('hover fills with foreground and uses foreground_text', function()
	local s = play(95)
	mock.set('script-opts', {['uosc-color'] = 'foreground=5ad4e6,foreground_text=0b0d12'})
	mock.set('mouse-pos', center(s.layout()))
	local data = overlay(s).data
	assert(data:find('\\1c&HE6D45A&\\1a&H00&', 1, true), 'foreground fill, opaque')
	assert(data:find('\\1c&H120D0B&', 1, true), 'foreground_text label')
end)

test('ASS text is escaped', function()
	local s = load()
	eq(s.ass_escape('a{\\b1}b'), 'a\\{\\\239\187\191b1\\}b')
	eq(s.ass_escape('x\ny'), 'x y')
end)

-- Mouse and keyboard ------------------------------------------------------------

test('the click section is enabled only over the visible button', function()
	local s = play(95)
	local sec = section(s)
	eq(sec.flags, 'force')
	eq(sec.enabled, false, 'not hovering')
	local r = s.layout()
	mock.set('mouse-pos', {x = 10, y = 10, hover = true})
	eq(sec.enabled, false, 'elsewhere')
	mock.set('mouse-pos', center(r))
	eq(sec.enabled, true, 'over the button')
	eq(sec.enable_flags, '', 'no window dragging')
	mock.set('mouse-pos', {x = r.x0 - 1, y = r.y0, hover = true})
	eq(sec.enabled, false, 'left the button')
	mock.set('mouse-pos', center(r))
	mock.set('mouse-pos', {x = center(r).x, y = center(r).y, hover = false})
	eq(sec.enabled, false, 'pointer left the window')
end)

test('the section is released when the button hides or the file ends', function()
	local s = play(95)
	mock.set('mouse-pos', center(s.layout()))
	eq(section(s).enabled, true)
	mock.set('time-pos', 200)
	eq(section(s).enabled, false, 'hidden')
	eq(#mock.observers['mouse-pos'], 0, 'mouse-pos no longer observed')
	mock.set('time-pos', 95)
	mock.set('mouse-pos', center(s.layout()))
	eq(section(s).enabled, true)
	mock.events['end-file']()
	eq(section(s).enabled, false, 'end of file')
	eq(overlay(s).visible, false, 'overlay removed')
	mock.set('time-pos', 95)
	eq(s.is_visible(), false, 'no chapters after end-file')
end)

test('mouse bindings: release on the button skips, double click is swallowed', function()
	local s = play(95)
	local sec = section(s)
	eq(sec.bindings[1][1], 'mbtn_left')
	eq(sec.bindings[2][1], 'mbtn_left_dbl'); eq(sec.bindings[2][2], 'ignore')
	local on_up, on_down = sec.bindings[1][2], sec.bindings[1][3]
	mock.set('mouse-pos', center(s.layout()))
	on_down()
	eq(#skips(), 0, 'nothing on press')
	on_up()
	eq(#skips(), 1)
	local c = skips()[1]
	eq(c[1], 'seek'); eq(c[2], '180.000'); eq(c[3], 'absolute+exact')
	eq(s.is_visible(), false, 'hidden right after skipping')
	-- Second click of a double click, inside input-doubleclick-time (300 ms).
	mock.advance(0.15)
	mock.set('time-pos', 180.05)
	eq(sec.enabled, true, 'guard keeps the section')
	on_down()
	on_up()
	eq(#skips(), 1, 'second click swallowed, one skip only')
	eq(sec.enabled, true, 'still guarded: MBTN_LEFT_DBL lands in our section (ignore)')
	mock.advance(0.2)
	eq(s.guard_active(), false)
	eq(sec.enabled, false, 'section released when the guard runs out')
end)

test('the guard follows input-doubleclick-time and is not used by the key', function()
	local s = play(95)
	mock.props['input-doubleclick-time'] = 500
	local sec = section(s)
	mock.set('mouse-pos', center(s.layout()))
	sec.bindings[1][3](); sec.bindings[1][2]()
	mock.advance(0.4)
	eq(sec.enabled, true, 'still within 500 ms')
	mock.advance(0.2)
	eq(sec.enabled, false, 'after 500 ms')
	mock.set('time-pos', 1310)
	mock.set('mouse-pos', {x = 1, y = 1, hover = true})
	mock.bindings.skip()
	eq(sec.enabled, false, 'keyboard skip: no guard')
	eq(s.guard_active(), false)
end)

test('the guard outlives end-file after a playlist-next skip', function()
	local list = chapters({{0, 'Part A'}, {1300, 'ED'}})
	local s = play(1350, list)
	mock.props['playlist-pos'] = 0
	mock.props['playlist-count'] = 2
	local sec = section(s)
	local on_up, on_down = sec.bindings[1][2], sec.bindings[1][3]
	mock.set('mouse-pos', center(s.layout()))
	on_down(); on_up()
	eq(skips()[1][1], 'playlist-next')
	mock.advance(0.03)
	mock.events['end-file']()
	eq(s.guard_active(), true, 'guard survives the end of the file')
	eq(sec.enabled, true, 'second click still ours')
	-- The file's own state is gone.
	eq(#s.state.ranges, 0, 'no ranges'); eq(s.state.dismissed, nil, 'no dismissal')
	eq(s.state.chapters, nil); eq(s.is_visible(), false)
	eq(#mock.observers['time-pos'], 0, 'time-pos not observed')
	eq(#mock.observers['mouse-pos'], 0, 'mouse-pos not observed')
	on_down(); on_up()
	eq(#skips(), 1, 'second click swallowed')
	mock.advance(0.3)
	eq(s.guard_active(), false); eq(sec.enabled, false, 'released by the timer, no file loaded')
end)

test('a click started in the guard never skips a range that appears under it', function()
	local list = chapters({{0, 'Part A'}, {90, 'OP'}, {180, 'Preview'}, {200, 'Part B'}})
	local s = play(95, list, {['hikari-skip-outros'] = 'yes'})
	local sec = section(s)
	local on_up, on_down = sec.bindings[1][2], sec.bindings[1][3]
	local rect = s.layout()
	mock.set('mouse-pos', center(rect))
	on_down(); on_up()
	eq(#skips(), 1)
	mock.advance(0.1)
	mock.set('time-pos', 180.02) -- the preview button shows up under the pointer
	eq(s.is_visible(), true)
	mock.set('mouse-pos', center(s.layout()))
	on_down(); on_up()
	eq(#skips(), 1, 'second click of the double click does not skip the preview')
	mock.advance(0.5)
	on_down(); on_up()
	eq(#skips(), 2, 'a later, separate click does')
end)

test('last ending with a non-finite duration: no skip', function()
	for _, d in ipairs({math.huge, 0 / 0}) do
		local list = chapters({{0, 'Part A'}, {1300, 'ED'}})
		local s = play(1350, list)
		mock.props['playlist-pos'] = 0
		mock.props['playlist-count'] = 1
		mock.props.duration = d
		eq(s.skip(), false, tostring(d))
		eq(#skips(), 0); eq(s.is_visible(), true)
	end
end)

test('uosc shows its interface whole while the pointer is on the button', function()
	local s = play(95)
	local function visibility()
		local list = {}
		for _, c in ipairs(mock.commands) do
			if c[3] == 'set-min-visibility' then list[#list + 1] = c[2] .. ' ' .. c[4] end
		end
		return table.concat(list, ', ')
	end
	mock.commands = {}
	mock.set('mouse-pos', center(s.layout()))
	eq(visibility(), 'uosc 1', 'on the button')
	mock.set('mouse-pos', {x = 1, y = 1, hover = true})
	eq(visibility(), 'uosc 1, uosc 0', 'off it')
	mock.set('mouse-pos', center(s.layout()))
	mock.set('time-pos', 180)
	eq(visibility(), 'uosc 1, uosc 0, uosc 1, uosc 0', 'the button goes from under the pointer')
	mock.set('mouse-pos', {x = 2, y = 2, hover = true})
	eq(visibility(), 'uosc 1, uosc 0, uosc 1, uosc 0', 'nothing more off the button')
end)

test('uosc is let go when a uosc menu opens over the button', function()
	local s = play(95)
	mock.set('mouse-pos', center(s.layout()))
	mock.set('user-data/uosc/menu/type', 'hikari-speed')
	local last
	for _, c in ipairs(mock.commands) do
		if c[3] == 'set-min-visibility' then last = c[4] end
	end
	eq(last, '0')
end)

test('uosc lets its interface hide when the pointer rests on the button (cursor-autohide)', function()
	local s = play(95)
	mock.props['cursor-autohide'] = 1000
	local function last()
		local value
		for _, c in ipairs(mock.commands) do
			if c[3] == 'set-min-visibility' then value = c[4] end
		end
		return value
	end
	mock.set('mouse-pos', center(s.layout()))
	eq(last(), '1', 'on the button')
	mock.advance(0.9)
	eq(last(), '1', 'not yet')
	mock.advance(0.2)
	eq(last(), '0', 'rested: let go')
	local moved = center(s.layout()); moved.x = moved.x + 1
	mock.set('mouse-pos', moved)
	eq(last(), '1', 'a move shows it again')
end)

test('press on the button and release outside does not skip', function()
	local s = play(95)
	local sec = section(s)
	local on_up, on_down = sec.bindings[1][2], sec.bindings[1][3]
	local r = s.layout()
	mock.set('mouse-pos', center(r))
	on_down()
	mock.set('mouse-pos', {x = 5, y = 5, hover = true})
	eq(sec.enabled, true, 'kept until release')
	on_up()
	eq(#skips(), 0, 'no skip')
	eq(sec.enabled, false, 'released')
end)

test('section held while pressed even if the button hides, then released', function()
	local s = play(95)
	local sec = section(s)
	local on_up, on_down = sec.bindings[1][2], sec.bindings[1][3]
	mock.set('mouse-pos', center(s.layout()))
	on_down()
	mock.set('time-pos', 200)
	eq(sec.enabled, true, 'up event still ours')
	on_up()
	eq(#skips(), 0, 'no skip once hidden')
	eq(sec.enabled, false)
end)

test('keyboard binding skips only while visible', function()
	play(10)
	assert(mock.bindings.skip, 'skip binding')
	mock.bindings.skip()
	eq(#skips(), 0, 'outside the range')
	mock.set('time-pos', 1300.5)
	mock.bindings.skip()
	eq(#skips(), 1)
	eq(skips()[1][2], '1390.000')
	mock.bindings.skip()
	eq(#skips(), 1, 'dismissed: second press ignored')
end)

test('dismissed range comes back after leaving and re-entering it', function()
	local s = play(95)
	mock.bindings.skip()
	mock.set('time-pos', 170) -- seek landed short of the next chapter
	eq(s.is_visible(), false, 'still dismissed')
	mock.set('time-pos', 181)
	mock.set('time-pos', 100) -- user seeks back into the opening
	eq(s.is_visible(), true, 'shown again')
end)

test('ending as last chapter: next playlist entry if there is one', function()
	local list = chapters({{0, 'Part A'}, {1300, 'ED'}})
	local s = play(1350, list)
	mock.props['playlist-pos'] = 0
	mock.props['playlist-count'] = 3
	mock.bindings.skip()
	eq(#skips(), 1); eq(skips()[1][1], 'playlist-next')
	eq(s.is_visible(), false)
end)

test('ending as last chapter with nothing next: seek near the end', function()
	local list = chapters({{0, 'Part A'}, {1300, 'ED'}})
	local s = play(1350, list)
	mock.props['playlist-pos'] = 0
	mock.props['playlist-count'] = 1
	mock.bindings.skip()
	eq(#skips(), 1)
	local c = skips()[1]
	eq(c[1], 'seek'); eq(c[2], '1419.000'); eq(c[3], 'absolute+exact')
	eq(s.is_visible(), false, 'button gone while the last second plays')
end)

test('a skipped last ending shows again after seeking back into it (keep-open)', function()
	local list = chapters({{0, 'Part A'}, {1300, 'ED'}})
	local s = play(1350, list)
	mock.props['playlist-pos'] = 0
	mock.props['playlist-count'] = 1
	mock.bindings.skip()
	mock.props['time-pos'] = 1419.02
	mock.events['playback-restart']()
	eq(s.is_visible(), false, 'landed where the skip went')
	mock.set('time-pos', 1419.5)
	eq(s.is_visible(), false, 'still dismissed while the end plays')
	mock.props['time-pos'] = 1320
	mock.events['playback-restart']()
	eq(s.is_visible(), true, 'user went back into the ending')
end)

test('a dismissed range shows again when time goes before its start', function()
	local s = play(95)
	mock.bindings.skip()
	mock.set('time-pos', 170)
	eq(s.is_visible(), false)
	mock.set('time-pos', 89)
	mock.set('time-pos', 92)
	eq(s.is_visible(), true)
end)

test('a duration change keeps the dismissal of a range that still exists', function()
	local list = chapters({{0, 'Part A'}, {1300, 'ED'}})
	local s = play(1350, list)
	mock.props['playlist-pos'] = 0
	mock.props['playlist-count'] = 1
	mock.bindings.skip()
	mock.set('duration', 1500) -- a stream growing
	mock.set('time-pos', 1419.5)
	eq(s.is_visible(), false, 'still dismissed')
	mock.set('chapter-list', chapters({{0, 'Part A'}, {1200, 'ED'}}))
	mock.set('time-pos', 1250)
	eq(s.is_visible(), true, 'different range: shown')
end)

test('last ending with no next entry and unknown duration: no skip', function()
	local list = chapters({{0, 'Part A'}, {1300, 'ED'}})
	local s = load()
	mock.set('osd-dimensions', {w = 1280, h = 720})
	mock.set('chapter-list', list)
	mock.set('time-pos', 1350)
	mock.props['playlist-pos'] = 0
	mock.props['playlist-count'] = 1
	eq(s.is_visible(), true)
	eq(s.skip(), false, 'nothing to do')
	eq(#mock.commands, 0)
	eq(s.is_visible(), true, 'button stays')
end)

-- Next episode ------------------------------------------------------------------

local NEXT_PROP = 'user-data/hikari_resume/next'
local FILE = '/anime/Show - 05.mkv'
local NEXT = '/anime/Show - 06.mkv'

-- The file playing is FILE, first of a playlist whose second entry is
-- `entry`, and hikari-resume published `published` (default: NEXT for FILE).
local function queue(entry, published)
	mock.props.path = FILE
	mock.props['playlist/1/filename'] = entry or NEXT
	mock.set('playlist-pos', 0)
	mock.set('playlist-count', 2)
	mock.set(NEXT_PROP, published or {path = FILE, next = NEXT})
end

local function label(s) return s.layout() and s.layout().label end

test('next episode: a last-chapter ending with the next episode next reads Next episode', function()
	local s = play(1350, chapters({{0, 'Part A'}, {1300, 'ED'}}))
	eq(label(s), 'Saltar ending ›')
	queue()
	eq(label(s), 'Siguiente episodio ›')
	mock.bindings.skip()
	eq(mock.commands[#mock.commands][1], 'playlist-next')
	eq(s.is_visible(), false)
end)

test('next episode: another entry next, another path or nothing published: Skip ending', function()
	local s = play(1350, chapters({{0, 'Part A'}, {1300, 'ED'}}))
	queue('/anime/Other.mkv')
	eq(label(s), 'Saltar ending ›', 'another file next')
	s = play(1350, chapters({{0, 'Part A'}, {1300, 'ED'}}))
	queue(nil, {path = '/anime/Show - 04.mkv', next = NEXT})
	eq(label(s), 'Saltar ending ›', 'published for another file')
	s = play(1350, chapters({{0, 'Part A'}, {1300, 'ED'}}))
	queue(nil, {})
	eq(label(s), 'Saltar ending ›', 'nothing published')
	-- An ending followed by a preview chapter skips to the preview, as before.
	s = play(1320, EPISODE)
	queue()
	eq(label(s), 'Saltar ending ›')
end)

test('next episode: without an ending, a button for the last 5 %', function()
	local list = chapters({{0, 'Part A'}, {700, 'Part B'}})
	local s = play(1340, list)
	queue()
	eq(s.is_visible(), false, 'before 95 %')
	mock.set('time-pos', 1349)
	eq(label(s), 'Siguiente episodio ›')
	assert(s.overlay.visible, 'drawn')
	mock.set('time-pos', 1419.9)
	eq(s.is_visible(), false, 'gone at the very end')
	mock.set('time-pos', 1400)
	assert(s.skip(), 'skipped')
	eq(mock.commands[#mock.commands][1], 'playlist-next')
	-- Without the next episode next (the playlist changed), it goes.
	s = play(1400, list)
	queue()
	eq(label(s), 'Siguiente episodio ›')
	mock.set('playlist-count', 1)
	eq(s.is_visible(), false, 'the next entry is gone')
	-- A file with no chapters at all gets it too.
	s = play(1400, {})
	queue()
	eq(label(s), 'Siguiente episodio ›')
end)

test('next episode: compared with one kind of separator, without case on Windows', function()
	local s = load()
	mock.props.platform = 'linux'
	eq(s.same_path('/a//b/c.mkv', '/a/b/c.mkv'), true)
	eq(s.same_path('/a/B.mkv', '/a/b.mkv'), false, 'case counts outside Windows')
	mock.props.platform = 'windows'
	eq(s.same_path('\\\\NAS\\anime\\Show - 06.mkv', '//nas/Anime/show - 06.mkv'), true)
	eq(s.same_path('C:\\a\\b.mkv', 'C:\\a\\c.mkv'), false)
	eq(s.same_path(nil, 'x'), false)
end)

test('next episode: next_episode=no leaves the button as before', function()
	local s = play(1350, chapters({{0, 'Part A'}, {1300, 'ED'}}), {['hikari-skip-next_episode'] = 'no'})
	queue()
	eq(label(s), 'Saltar ending ›')
	s = play(1400, chapters({{0, 'Part A'}, {700, 'Part B'}}), {['hikari-skip-next_episode'] = 'no'})
	queue()
	eq(s.is_visible(), false, 'no button without an ending')
	eq(mock.observers[NEXT_PROP], nil, 'not even watched')
end)

test('next episode: streams are left as they were (hikari-resume publishes nothing for them)', function()
	local s = play(1400, chapters({{0, 'Part A'}, {700, 'Part B'}}))
	mock.props.path = 'https://host/stream?token=x&filename=Show%20-%2005.mkv'
	mock.props['playlist/1/filename'] = 'https://host/stream?token=x&filename=Show%20-%2006.mkv'
	mock.set('playlist-pos', 0)
	mock.set('playlist-count', 2)
	mock.set(NEXT_PROP, {})
	eq(s.is_visible(), false)
	s = play(1350, chapters({{0, 'Part A'}, {1300, 'ED'}}))
	mock.props.path = 'https://host/stream?token=x'
	mock.set('playlist-pos', 0)
	mock.set('playlist-count', 2)
	eq(label(s), 'Saltar ending ›')
end)

test('size options are clamped to finite ranges', function()
	local s = load({['hikari-skip-margin_bottom'] = '1e999', ['hikari-skip-margin_right'] = '-5',
		['hikari-skip-scale'] = '1e999', ['hikari-skip-scale_fullscreen'] = '0', ['hikari-skip-font_size'] = 'nan',
		['hikari-skip-opacity'] = '7'})
	eq(s.opts.margin_bottom, 10000); eq(s.opts.margin_right, 0)
	eq(s.opts.scale, 10); eq(s.opts.scale_fullscreen, 0.1)
	eq(s.opts.font_size, 18); eq(s.opts.opacity, 1)
	s = load({['hikari-skip-margin_bottom'] = 'abc', ['hikari-skip-scale'] = '0/0'})
	eq(s.opts.margin_bottom, 96); eq(s.opts.scale, 1)
end)

test('chapters with infinite times are ignored', function()
	local s = load()
	local list = {{time = 0, title = 'A'}, {time = 90, title = 'OP'}, {time = math.huge, title = 'B'},
		{time = -math.huge, title = 'OP'}}
	eq(#s.build_ranges(list, 1000), 0, 'OP followed only by an infinite chapter: dropped')
	list[#list + 1] = {time = 180, title = 'Part A'}
	local ranges = s.build_ranges(list, 1000)
	eq(#ranges, 1); eq(ranges[1].start, 90); eq(ranges[1].finish, 180)
end)

test('times are formatted with a dot whatever the locale', function()
	local s = load()
	eq(s.format_time(90), '90.000'); eq(s.format_time(1.2345), '1.235'); eq(s.format_time(-3), '0.000')
end)

test('a language switch redraws the button with the new label, wider in Chinese', function()
	local s = play(100)
	local o = overlay(s)
	assert(o.data:find('Saltar opening ›', 1, true), 'Spanish first')
	local width = s.layout().x1 - s.layout().x0
	local updates = o.updates
	mock.set_script_opt('hikari-language', 'en')
	assert(o.data:find('Skip opening ›', 1, true), 'English now')
	eq(o.updates, updates + 1, 'drawn again')
	mock.set_script_opt('hikari-language', 'zh-hans')
	assert(o.data:find('跳过片头 ›', 1, true), 'Chinese')
	assert(s.layout().x1 - s.layout().x0 >= width * 0.6, 'wide characters count double')
	eq(s.text_width('跳过片头 ›'), 10)
	eq(s.text_width('Skip opening ›'), 14)
end)

test('a language switch with no button on screen draws nothing', function()
	local s = play(500)
	local o = overlay(s)
	mock.set_script_opt('hikari-language', 'en')
	eq(o.updates, 0)
	eq(o.visible, false)
end)

-- Automatic skip ----------------------------------------------------------------

local AUTO = 'hikari-skip-auto_skip'

-- play(), then the LOAD_GRACE after a file loads, before which no range is
-- looked at.
local function aplay(...)
	local s = play(...)
	mock.advance(s.LOAD_GRACE)
	return s
end

-- Plays on from where time-pos is to `to`, in steps of 0.5 s as mpv moves it.
local function play_to(to)
	local t = mock.props['time-pos']
	while t < to do
		t = math.min(to, t + 0.5)
		mock.set('time-pos', t)
	end
end

-- A seek: mpv's seek event, then time-pos where it lands.
local function seek_to(t)
	mock.events.seek()
	mock.set('time-pos', t)
end

-- The seeks and playlist-next the script sent, in order.
local function jumps()
	local out = {}
	for _, c in ipairs(mock.commands) do
		if c[1] == 'seek' or c[1] == 'playlist-next' then out[#out + 1] = c end
	end
	return out
end

local function read_file(path)
	local f = io.open(path, 'rb')
	if not f then return nil end
	local content = f:read('*a')
	f:close()
	return content
end

local function write_file(path, content)
	local f = assert(io.open(path, 'wb'))
	f:write(content)
	f:close()
end

test('automatic skip: off by default, everything as before', function()
	local s = aplay(80)
	eq(s.opts.auto_skip, 'no'); eq(s.auto_mode(), 'no')
	play_to(95)
	eq(#jumps(), 0, 'no skip')
	eq(label(s), 'Saltar opening ›')
	play_to(1310)
	eq(#jumps(), 0, 'no skip of the ending either')
	eq(label(s), 'Saltar ending ›')
	eq(#mock.osd, 0, 'no message')
	eq(s.state.undo, nil)
	aplay(100)
	eq(#jumps(), 0, 'nor when the file starts in a range')
end)

test('automatic skip: openings skips the opening as playback enters it, not the ending', function()
	local s = aplay(80, nil, {[AUTO] = 'openings'})
	play_to(89.5)
	eq(#jumps(), 0, 'not yet')
	play_to(90)
	local j = jumps()
	eq(#j, 1, 'skipped')
	eq(j[1][1], 'seek'); eq(j[1][2], '180.000'); eq(j[1][3], 'absolute+exact')
	eq(mock.osd[#mock.osd], 'Opening saltado', 'the message')
	eq(label(s), '‹ Ver opening', 'the button to go back')
	seek_to(180)
	mock.advance(s.UNDO_TIME)
	play_to(1310)
	eq(#jumps(), 1, 'the ending is not skipped')
	eq(label(s), 'Saltar ending ›', 'its button, as always')
end)

test('automatic skip: endings skips the ending, not the opening; only the range when content follows', function()
	local s = aplay(80, nil, {[AUTO] = 'endings'})
	play_to(95)
	eq(#jumps(), 0, 'the opening is not skipped')
	eq(label(s), 'Saltar opening ›')
	seek_to(1290)
	play_to(1300)
	local j = jumps()
	eq(#j, 1, 'skipped')
	eq(j[1][2], '1390.000', 'to the preview after it, not to the end')
	eq(mock.osd[#mock.osd], 'Ending saltado')
	eq(label(s), '‹ Ver ending')
end)

test('automatic skip: all skips both; intros count as openings, outros as endings', function()
	local s = aplay(80, nil, {[AUTO] = 'all'})
	play_to(90)
	seek_to(180)
	mock.advance(s.UNDO_TIME)
	seek_to(1290)
	play_to(1300)
	local j = jumps()
	eq(#j, 2, 'both')
	eq(j[1][2], '180.000'); eq(j[2][2], '1390.000')
	local list = chapters({{0, 'Part A'}, {60, 'Intro'}, {150, 'Part B'}, {1300, 'Ending'}, {1390, 'Preview'}})
	s = aplay(50, list, {[AUTO] = 'openings'})
	play_to(60)
	eq(jumps()[1][2], '150.000', 'an intro is an opening')
	eq(label(s), '‹ Ver intro')
	aplay(1380, chapters({{0, 'Part A'}, {1300, 'Part B'}, {1390, 'Preview'}}), {[AUTO] = 'endings', ['hikari-skip-outros'] = 'yes'})
	play_to(1390)
	eq(jumps()[1][1], 'seek', 'an outro is an ending')
	eq(jumps()[1][2], '1419.000', 'a last range: to the end, as the button')
	eq(mock.osd[#mock.osd], 'Avance saltado')
	-- A kind turned off has no button and no automatic skip.
	aplay(80, nil, {[AUTO] = 'all', ['hikari-skip-openings'] = 'no'})
	play_to(95)
	eq(#jumps(), 0, 'openings=no')
end)

test('automatic skip: a recap goes with the openings (openings and all), not with the endings', function()
	local s = aplay(0, RECAP_EPISODE, {[AUTO] = 'openings'})
	play_to(1)
	local j = jumps()
	eq(#j, 1, 'the recap the file starts in')
	eq(j[1][2], '60.000', 'to the next chapter')
	eq(mock.osd[#mock.osd], 'Resumen saltado')
	eq(label(s), '‹ Ver resumen', 'the button to go back')
	-- Going back: to the recap's start, and not skipped on its own again.
	mock.bindings.skip()
	eq(mock.commands[#mock.commands][2], '0.000', 'back to the recap')
	seek_to(0)
	play_to(5)
	eq(#jumps(), 2, 'only the seek back')
	eq(label(s), 'Saltar resumen ›', 'its own button, as usual')
	aplay(0, RECAP_EPISODE, {[AUTO] = 'all'})
	play_to(1)
	eq(jumps()[1][2], '60.000', 'all')
	s = aplay(0, RECAP_EPISODE, {[AUTO] = 'endings'})
	play_to(5)
	eq(#jumps(), 0, 'endings: not the recap')
	eq(label(s), 'Saltar resumen ›')
	aplay(0, RECAP_EPISODE, {[AUTO] = 'openings', ['hikari-skip-recaps'] = 'no'})
	play_to(5)
	eq(#jumps(), 0, 'recaps=no: no button, no automatic skip')
end)

test('automatic skip: a seek by hand into a range does not skip it; a file that starts or resumes in one does', function()
	local s = aplay(10, nil, {[AUTO] = 'all'})
	play_to(10 + s.SETTLE + 1)
	seek_to(100)
	eq(#jumps(), 0, 'a seek into the opening')
	eq(label(s), 'Saltar opening ›', 'its button, as always')
	seek_to(30)
	seek_to(90)
	eq(#jumps(), 0, 'a seek to its very start (a chapter key) neither')
	mock.set('time-pos', 1350)
	eq(#jumps(), 0, 'a jump with no seek event counts as a seek')
	-- Starts in a range: mpv's own resume, or a file opened there.
	aplay(100, nil, {[AUTO] = 'all'})
	eq(#jumps(), 1, 'starts in the opening')
	eq(jumps()[1][2], '180.000')
	-- Continue watching: its question pauses at 0, then it seeks.
	aplay(0, nil, {[AUTO] = 'all'})
	seek_to(1350)
	eq(#jumps(), 1, 'resumed in the ending')
	eq(jumps()[1][2], '1390.000')
	-- After SETTLE seconds of playback a seek is a seek.
	s = aplay(0, nil, {[AUTO] = 'all'})
	play_to(s.SETTLE + 0.5)
	seek_to(1350)
	eq(#jumps(), 0, 'settled')
end)

test('automatic skip: once per range and file; a new file skips again', function()
	local s = aplay(80, nil, {[AUTO] = 'openings'})
	play_to(90)
	eq(#jumps(), 1)
	seek_to(180)
	mock.advance(s.UNDO_TIME)
	seek_to(85)
	play_to(95)
	eq(#jumps(), 1, 'not twice')
	eq(label(s), 'Saltar opening ›', 'the button instead')
	mock.set('duration', 1421)
	eq(#jumps(), 1, 'a rebuild (a stream growing) does not look again')
	mock.events['end-file']()
	mock.set('duration', 1420)
	mock.set('chapter-list', EPISODE)
	mock.set('time-pos', 80)
	mock.advance(s.LOAD_GRACE)
	play_to(90)
	eq(#jumps(), 2, 'the next file')
end)

test('automatic skip: Watch opening goes back, and that range is not skipped again in this file', function()
	local s = aplay(80, nil, {[AUTO] = 'openings'})
	play_to(90)
	seek_to(180)
	eq(label(s), '‹ Ver opening')
	eq(s.is_visible(), true)
	assert(overlay(s).data:find('‹ Ver opening', 1, true), 'drawn')
	mock.bindings.skip()
	local j = jumps()
	eq(#j, 2); eq(j[2][2], '90.000', 'back to its start'); eq(j[2][3], 'absolute+exact')
	eq(s.state.undo, nil)
	seek_to(90)
	eq(label(s), 'Saltar opening ›', 'its own button there')
	play_to(100)
	eq(#jumps(), 2, 'not skipped again')
	seek_to(85)
	play_to(95)
	eq(#jumps(), 2, 'nor when entered again by playing')
	-- A click on the button works the same.
	s = aplay(80, nil, {[AUTO] = 'openings'})
	play_to(90)
	seek_to(180)
	local rect = assert(s.layout())
	mock.props['mouse-pos'] = center(rect)
	s.on_down()
	s.on_up()
	eq(jumps()[2][2], '90.000', 'click')
	assert(s.guard_active(), 'double-click guard as after a skip')
end)

test('automatic skip: Watch opening goes after 5 s', function()
	local s = aplay(80, nil, {[AUTO] = 'openings'})
	play_to(90)
	seek_to(180)
	eq(s.UNDO_TIME, 5)
	mock.advance(s.UNDO_TIME - 0.1)
	eq(label(s), '‹ Ver opening', 'still there')
	mock.advance(0.2)
	eq(label(s), nil, 'gone')
	eq(overlay(s).visible, false)
	eq(mock.bindings.skip(), false, 'the key does nothing then')
	-- A new file takes it away at once.
	s = aplay(80, nil, {[AUTO] = 'openings'})
	play_to(90)
	assert(s.state.undo, 'up')
	mock.events['end-file']()
	eq(s.state.undo, nil, 'gone with the file')
end)

test('automatic skip: with suji 0.10.0 the message is a card, once the seek is done', function()
	local function cards()
		local out = {}
		for _, c in ipairs(mock.commands) do
			if c[3] == 'suji-message' then out[#out + 1] = table.concat({c[4], c[5], c[6]}, '|') end
		end
		return table.concat(out, ';')
	end
	-- The suji() above starts another way; not used in this test.
	-- selene: allow(shadowing)
	local function suji()
		mock.suji = true
		mock.props['user-data/suji/version'] = '0.10.0'
		mock.props['osd-dimensions'] = {w = 1280, h = 720}
		mock.set('user-data/suji/enabled', true)
	end
	aplay(80, nil, {[AUTO] = 'openings'})
	suji()
	play_to(90)
	eq(#jumps(), 1, 'skipped')
	eq(cards(), '', 'not before the seek ends')
	mock.events['playback-restart']()
	mock.advance(0.2)
	eq(cards(), 'Opening saltado|success|2')
	mock.events['playback-restart']()
	mock.advance(0.2)
	eq(cards(), 'Opening saltado|success|2', 'once')
	eq(#mock.osd, 0, 'no OSD')
	-- The file ends before its time: the message comes then, once.
	for _, restarted in ipairs({false, true}) do
		aplay(80, nil, {[AUTO] = 'openings'})
		suji()
		play_to(90)
		if restarted then mock.events['playback-restart']() end
		mock.events['end-file']({reason = 'eof'})
		eq(cards(), 'Opening saltado|success|2', 'with the end of the file')
		mock.events['playback-restart']()
		mock.advance(0.2)
		eq(cards(), 'Opening saltado|success|2', 'not again in the next file')
	end
	-- mpv closes, or the user goes back to the opening first: no message.
	aplay(80, nil, {[AUTO] = 'openings'})
	suji()
	play_to(90)
	mock.events['end-file']({reason = 'quit'})
	mock.advance(0.2)
	eq(cards(), '', 'mpv closes')
	aplay(80, nil, {[AUTO] = 'openings'})
	suji()
	play_to(90)
	mock.events['playback-restart']()
	mock.bindings.skip()
	mock.advance(0.2)
	eq(#jumps(), 2, 'back to the opening')
	eq(cards(), '', 'back before the message')
end)

test('automatic skip: an ending that ends the file goes to the next episode, or to the end', function()
	local list = chapters({{0, 'Part A'}, {1300, 'ED'}})
	local s = aplay(1290, list, {[AUTO] = 'endings'})
	queue()
	play_to(1300)
	local j = jumps()
	eq(#j, 1); eq(j[1][1], 'playlist-next', 'next episode')
	eq(s.state.undo, nil, 'nothing to go back to in this file')
	eq(label(s), nil)
	s = aplay(1290, list, {[AUTO] = 'endings'})
	play_to(1300)
	j = jumps()
	eq(#j, 1); eq(j[1][2], '1419.000', 'nothing next: to the end, as the button')
	eq(label(s), '‹ Ver ending', 'with keep-open, a while to go back')
	-- The "Next episode ›" of a file without an ending is never skipped on its own.
	s = aplay(1300, chapters({{0, 'Part A'}, {700, 'Part B'}}), {[AUTO] = 'all'})
	queue()
	play_to(1360)
	eq(label(s), 'Siguiente episodio ›')
	eq(#jumps(), 0)
end)

test('automatic skip with suji 0.3: show-action of Watch opening, hide-action after 5 s', function()
	local s = aplay(80, nil, {[AUTO] = 'openings'})
	suji('0.3.0')
	play_to(90)
	local list = actions()
	eq(#list, 1, 'only the button to go back, never the skip one')
	shown(list[1], '‹ Ver opening')
	eq(overlay(s).visible, false, 'nothing drawn here')
	mock.advance(s.UNDO_TIME)
	list = actions()
	eq(#list, 2)
	eq(list[2][3], 'hide-action'); eq(list[2][4], 'hikari-skip')
	-- Its command goes back, like our own button, and the opening's own button shows there.
	aplay(80, nil, {[AUTO] = 'openings'})
	suji('0.3.0')
	play_to(90)
	mock.messages['skip-action']()
	eq(jumps()[2][2], '90.000', 'back')
	shown(actions()[#actions()], 'Saltar opening ›')
end)

test('automatic skip: the menu, the pick applied and saved, and read back at start over the options', function()
	local path = os.tmpname()
	os.remove(path)
	mock.expand['~~/hikari-skip.txt'] = path
	local s = aplay(80)
	mock.commands = {}
	mock.bindings['open-menu']()
	local c = mock.commands[1]
	eq(c[1] .. ' ' .. c[2] .. ' ' .. c[3], 'script-message-to uosc open-menu')
	local data = mock.parse_json(c[4])
	eq(data.type, 'hikari-skip'); eq(data.title, 'Salto automático'); eq(#data.items, 4)
	local titles = {}
	for i, item in ipairs(data.items) do titles[i] = item.title end
	eq(table.concat(titles, '|'), 'Desactivado|Openings|Endings|Openings y endings')
	eq(data.items[1].active, true); eq(data.items[1].hint, 'actual'); eq(data.items[2].active, false)
	eq(table.concat(data.items[2].value, ' '), 'script-message-to hikari_skip set-auto-skip openings')
	mock.messages['set-auto-skip']('openings')
	eq(s.auto_mode(), 'openings', 'applied at once')
	eq(mock.osd[#mock.osd], 'Salto automático: Openings')
	eq(read_file(path):match('\nauto_skip=(%w+)\n$'), 'openings', 'saved')
	play_to(90)
	eq(#jumps(), 1, 'and used')
	-- Read at start, and it wins over the options while the file is there.
	s = aplay(80, nil, {[AUTO] = 'endings'})
	eq(s.auto_mode(), 'openings')
	eq(s.menu_data().items[2].active, true, 'marked in the menu')
	os.remove(path)
	s = load({[AUTO] = 'endings'})
	eq(s.auto_mode(), 'endings', 'without the file, the options again')
	mock.expand['~~/hikari-skip.txt'] = nil
end)

test('automatic skip: a broken or hand-edited state file is ignored without an error', function()
	local path = os.tmpname()
	mock.expand['~~/hikari-skip.txt'] = path
	for _, content in ipairs({'', 'garbage\0\255\n', 'auto_skip=sometimes\n', 'auto_skip=all; rm -rf /\n',
		'# auto_skip=all\n', 'auto_skip=\n', string.rep('x', 5000) .. '\nauto_skip=all\n'}) do
		write_file(path, content)
		eq(load().auto_mode(), 'no', ('%q'):format(content:sub(1, 40)))
		eq(#mock.logs.error, 0)
	end
	write_file(path, 'auto_skip=sometimes\n')
	load()
	assert(mock.logs.warn[1] and mock.logs.warn[1]:find('unknown automatic skip', 1, true), 'warned')
	write_file(path, '# comment\r\n  auto_skip = endings  \r\n')
	eq(load().auto_mode(), 'endings', 'spaces and CRLF')
	os.remove(path)
	-- A folder where the file should be.
	assert(os.execute('mkdir -p "' .. path .. '"'))
	eq(load().auto_mode(), 'no', 'a folder')
	os.execute('rm -rf "' .. path .. '"')
	eq(load({[AUTO] = ' all '}).opts.auto_skip, 'all', 'spaces around the word')
	-- Unknown values from the options or a message: ignored.
	local s = load({[AUTO] = 'yes'})
	eq(s.opts.auto_skip, 'no', 'invalid option')
	assert(mock.logs.warn[1]:find('auto_skip', 1, true), 'warned')
	mock.messages['set-auto-skip']('sometimes')
	eq(s.auto_mode(), 'no', 'invalid message')
	eq(read_file(path), nil, 'nothing saved')
	mock.messages['set-auto-skip'](nil)
	eq(s.auto_mode(), 'no')
	mock.expand['~~/hikari-skip.txt'] = nil
end)

test('automatic skip: a pick that cannot be saved still applies, with a message', function()
	mock.expand['~~/hikari-skip.txt'] = '/nonexistent/hikari/hikari-skip.txt'
	local s = aplay(80)
	mock.messages['set-auto-skip']('openings')
	eq(s.auto_mode(), 'openings')
	eq(mock.osd[#mock.osd], 'hikari: no se pudo guardar el salto automático')
	mock.expand['~~/hikari-skip.txt'] = nil
end)

test('automatic skip: turned on inside a range, that one is left alone; on with no chapters, time-pos is watched', function()
	local path = os.tmpname()
	mock.expand['~~/hikari-skip.txt'] = path
	aplay(80)
	play_to(95)
	mock.messages['set-auto-skip']('openings')
	play_to(100)
	mock.set('duration', 1421)
	eq(#jumps(), 0, 'the range playing')
	seek_to(85)
	play_to(90)
	eq(#jumps(), 1, 'entered again by playing: skipped')
	os.remove(path)
	-- Without chapters the mode keeps time-pos watched, so each file is seen from its start.
	load({[AUTO] = 'openings'})
	mock.set('osd-dimensions', {w = 1280, h = 720})
	mock.set('chapter-list', {})
	eq(#mock.observers['time-pos'], 1)
	mock.expand['~~/hikari-skip.txt'] = nil
end)

test('automatic skip: the menu follows a language switch', function()
	local s = load()
	mock.props['user-data/uosc/menu/type'] = 'hikari-skip'
	mock.commands = {}
	mock.set_script_opt('hikari-language', 'en')
	local c = mock.commands[#mock.commands]
	eq(c[3], 'update-menu')
	eq(mock.parse_json(c[4]).title, 'Automatic skip')
	eq(s.menu_data().items[4].title, 'Openings and endings')
end)

test('automatic skip: our own skip landing at the start of the next range skips that one too, mid-file', function()
	local list = chapters({{0, 'Part A'}, {600, 'Ending'}, {690, 'Preview'}, {720, 'Part B'}})
	local s = aplay(10, list, {[AUTO] = 'all', ['hikari-skip-outros'] = 'yes'})
	play_to(10 + s.SETTLE + 1)
	seek_to(590)
	play_to(600)
	eq(#jumps(), 1, 'the ending')
	eq(jumps()[1][2], '690.000')
	seek_to(690)
	eq(#jumps(), 2, 'and the preview right after it')
	eq(jumps()[2][2], '720.000')
	eq(label(s), '‹ Ver avance')
	-- Landing a frame short and playing in counts the same.
	s = aplay(10, list, {[AUTO] = 'all', ['hikari-skip-outros'] = 'yes'})
	play_to(10 + s.SETTLE + 1)
	seek_to(590)
	play_to(600)
	seek_to(689.96)
	play_to(690)
	eq(#jumps(), 2, 'a frame short')
	-- Only our own seek: one by hand to the preview's start is a seek.
	s = aplay(10, list, {[AUTO] = 'all', ['hikari-skip-outros'] = 'yes'})
	play_to(10 + s.SETTLE + 1)
	seek_to(690)
	eq(#jumps(), 0, 'by hand')
end)

test('automatic skip: a seek that lands just before a range (a keyframe short) is a seek into it', function()
	local s = aplay(10, nil, {[AUTO] = 'openings'})
	play_to(10 + s.SETTLE + 1)
	seek_to(89)
	play_to(95)
	eq(#jumps(), 0, '1 s before: a seek into it')
	eq(label(s), 'Saltar opening ›')
	s = aplay(10, nil, {[AUTO] = 'openings'})
	play_to(10 + s.SETTLE + 1)
	seek_to(88)
	play_to(90)
	eq(#jumps(), 1, '2 s before: played into it')
	-- Played from the start of the file, as always.
	aplay(80, nil, {[AUTO] = 'openings'})
	play_to(90)
	eq(#jumps(), 1, 'normal playback')
end)

test('automatic skip: nothing while continue watching\'s question is open; decided where it leaves playback', function()
	local PROMPT = 'hikari-resume-prompt'
	-- Intro at 0: the file opens in it. As in mpv, time-pos 0 comes first, the
	-- question opens a little later, from another script.
	local list = chapters({{0, 'Prologue'}, {10, 'Opening'}, {25, 'Part A'}, {1300, 'Ending'}, {1390, 'Preview'}})
	local function open_file(prop)
		mock.set('osd-dimensions', {w = 1280, h = 720})
		mock.set('duration', 1420)
		mock.set('chapter-list', list)
		mock.set('time-pos', 0)
		mock.events['file-loaded']()
		mock.advance(0.15)
		if prop == 'console' then mock.set('user-data/mpv/console/open', true) else mock.set(prop, PROMPT) end
		mock.advance(5)
		eq(#jumps(), 0, 'nothing under the question (' .. prop .. ')')
	end
	local function close(prop)
		if prop == 'console' then mock.set('user-data/mpv/console/open', false) else mock.set(prop, nil) end
	end
	-- "Continue": the menu closes and hikari-resume seeks into the ending.
	local s = load({[AUTO] = 'all'})
	open_file('user-data/uosc/menu/type')
	close('user-data/uosc/menu/type')
	mock.advance(0.1)
	seek_to(1350)
	eq(#jumps(), 0, 'not yet')
	mock.advance(0.5)
	eq(#jumps(), 1, 'the ending, where it resumed')
	eq(jumps()[1][2], '1390.000')
	eq(label(s), '‹ Ver ending', 'its 5 s start now')
	-- "From the beginning": nothing seeks, the intro goes once it closes.
	load({[AUTO] = 'all'})
	open_file('user-data/suji/menu/type')
	close('user-data/suji/menu/type')
	eq(#jumps(), 0)
	mock.advance(1)
	eq(#jumps(), 1, 'in suji too')
	eq(jumps()[1][2], '10.000')
	-- The selector: mpv's console.
	load({[AUTO] = 'all'})
	open_file('console')
	close('console')
	mock.advance(1)
	eq(#jumps(), 1, 'with the selector')
	-- No question at all: the file starts in the intro, skipped once LOAD_GRACE is over.
	s = load({[AUTO] = 'all'})
	mock.set('osd-dimensions', {w = 1280, h = 720})
	mock.set('duration', 1420)
	mock.set('chapter-list', list)
	mock.set('time-pos', 0)
	mock.events['file-loaded']()
	mock.advance(s.LOAD_GRACE - 0.1)
	eq(#jumps(), 0, 'not before LOAD_GRACE')
	mock.advance(0.2)
	eq(#jumps(), 1, 'then skipped')
end)

test('automatic skip: a range that covers nearly the whole file is never skipped on its own', function()
	local list = chapters({{0, 'Opening'}, {1400, 'Part A'}})
	local s = aplay(0, list, {[AUTO] = 'all'})
	eq(#jumps(), 0, 'more than 90 % of the file')
	eq(label(s), 'Saltar opening ›', 'the button stays')
	eq(s.skip(), true, 'and works')
end)

test('Crunchyroll chapters (Intro, Episode, Credits): Credits is the ending, with or without a Preview after it', function()
	local list = chapters({{0, 'Episode'}, {46, 'Intro'}, {136, 'Episode'}, {1337, 'Credits'}})
	local s = play(50, list)
	eq(label(s), 'Saltar intro ›', 'the intro, as before')
	s = play(1340, list)
	eq(label(s), 'Saltar ending ›', 'the last chapter')
	mock.props['playlist-pos'] = 0
	mock.props['playlist-count'] = 1
	eq(s.skip(), true)
	eq(jumps()[1][2], '1419.000', 'nothing next: near the end')
	s = aplay(1330, list, {[AUTO] = 'endings'})
	play_to(1337)
	local j = jumps()
	eq(#j, 1, 'skipped on its own')
	eq(j[1][2], '1419.000')
	eq(mock.osd[#mock.osd], 'Ending saltado')
	local preview = chapters({{0, 'Episode'}, {46, 'Intro'}, {136, 'Episode'}, {1337, 'Credits'}, {1400, 'Preview'}})
	s = play(1340, preview)
	eq(label(s), 'Saltar ending ›', 'with a Preview after it')
	s = aplay(1330, preview, {[AUTO] = 'endings'})
	play_to(1337)
	j = jumps()
	eq(#j, 1, 'skipped on its own')
	eq(j[1][2], '1400.000', 'to the preview, not to the end')
end)

-- suji's row button (set-button) ---------------------------------------------------

local ENABLED = 'user-data/suji/enabled'

-- The set-button messages sent to suji, decoded, in order.
local function row_buttons()
	local out = {}
	for _, c in ipairs(mock.commands) do
		if c[1] == 'script-message-to' and c[2] == 'suji' and c[3] == 'set-button' then
			eq(c[4], 'hikari-skip', 'name')
			out[#out + 1] = mock.parse_json(c[5])
		end
	end
	return out
end

test('suji row button: set as suji turns on, with every field; marked while the automatic skip is on', function()
	local s = load()
	eq(#row_buttons(), 0, 'nothing before suji')
	mock.suji = true
	mock.set(ENABLED, true)
	local list = row_buttons()
	eq(#list, 1, 'set once')
	local b = list[1]
	eq(b.icon, s.ROW_ICON); eq(b.icon, 'fast_forward')
	eq(b.active, false, 'off: there, not marked')
	eq(b.tooltip, 'Salto automático')
	eq(b.hide, nil); eq(b.badge, nil)
	eq(#b.command, 2); eq(b.command[1], 'script-binding'); eq(b.command[2], 'hikari_skip/open-menu')
	for _, mode in ipairs({'openings', 'endings', 'all'}) do
		load({[AUTO] = mode})
		mock.suji = true
		mock.set(ENABLED, true)
		eq(row_buttons()[1].active, true, mode .. ': marked')
	end
end)

test('suji row button: a new mode sets it again, marked or not', function()
	local path = os.tmpname()
	os.remove(path)
	mock.expand['~~/hikari-skip.txt'] = path
	load()
	mock.suji = true
	mock.set(ENABLED, true)
	mock.commands = {}
	mock.messages['set-auto-skip']('all')
	local list = row_buttons()
	eq(#list, 1); eq(list[1].active, true, 'all')
	mock.messages['set-auto-skip']('no')
	list = row_buttons()
	eq(#list, 2); eq(list[2].active, false, 'no')
	eq(list[2].icon, 'fast_forward', 'every field again'); eq(list[2].command[2], 'hikari_skip/open-menu')
	mock.messages['set-auto-skip']('sometimes')
	eq(#row_buttons(), 2, 'an unknown mode changes nothing')
	os.remove(path)
	mock.expand['~~/hikari-skip.txt'] = nil
end)

test('suji row button: nothing while suji is off or gone; set again when it comes back or starts again', function()
	local path = os.tmpname()
	os.remove(path)
	mock.expand['~~/hikari-skip.txt'] = path
	load()
	mock.suji = true
	mock.set(ENABLED, false)
	eq(#row_buttons(), 0, 'suji off')
	mock.messages['set-auto-skip']('endings')
	mock.set_script_opt('hikari-language', 'en')
	eq(#row_buttons(), 0, 'nor on a new mode or language while off')
	mock.set(ENABLED, true)
	local list = row_buttons()
	eq(#list, 1, 'on again'); eq(list[1].active, true, 'with the mode picked meanwhile')
	eq(list[1].tooltip, 'Automatic skip', 'and the language')
	mock.set(ENABLED, nil)
	mock.messages['suji-version']('0.7.1')
	eq(#row_buttons(), 1, 'gone: nothing, not even on a stray suji-version')
	mock.set(ENABLED, true)
	eq(#row_buttons(), 2, 'back')
	mock.messages['suji-version']('0.7.1')
	eq(#row_buttons(), 3, 'suji loaded again while playing')
	os.remove(path)
	mock.expand['~~/hikari-skip.txt'] = nil
	-- Without suji at all, nothing is ever sent.
	load()
	mock.messages['set-auto-skip']('all')
	eq(#row_buttons(), 0, 'no suji')
end)

test('suji row button: the tooltip follows a language switch', function()
	load()
	mock.suji = true
	mock.set(ENABLED, true)
	mock.set_script_opt('hikari-language', 'fr')
	local list = row_buttons()
	eq(#list, 2)
	eq(list[2].tooltip, 'Saut automatique')
	eq(list[2].active, false)
end)

test('the rows: uosc.conf and suji.conf have the automatic skip button after speed', function()
	local function controls(path)
		local value
		for line in read_file(path):gmatch('[^\n]+') do
			if line:match('^controls=') then value = line:sub(10) end
		end
		return value
	end
	local speed = '<video+!user-data/hikari_speed/disabled,audio+!user-data/hikari_speed/disabled>'
		.. 'command:speed:script-binding hikari_speed/open-menu?Speed,'
	local uosc = controls('portable_config/script-opts/uosc.conf')
	assert(uosc:find(speed .. '<video+!user-data/hikari_skip/disabled,audio+!user-data/hikari_skip/disabled>'
		.. 'command:fast_forward:script-binding hikari_skip/open-menu?Automatic skip,', 1, true),
		'uosc: a command: after speed, hidden while hikari-skip is off')
	-- selene: allow(shadowing) -- the text of suji.conf; the function suji() is not used here
	local suji = controls('portable_config/script-opts/suji.conf')
	assert(suji:find(speed .. '<video,audio>button:hikari-skip,', 1, true), 'suji: button:hikari-skip after speed')
end)

print(string.format('\n%d passed, %d failed', passed, failed))
os.exit(failed == 0 and 0 or 1)
