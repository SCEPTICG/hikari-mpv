-- Run from the repository root: lua tests/test_sublines.lua
package.path = './tests/?.lua;' .. package.path
local mock = require('mock_mp')

local SCRIPT = 'portable_config/scripts/hikari-sublines.lua'
local SCRIPT_NAME = 'hikari_sublines'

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

local function load()
	mock.install(SCRIPT_NAME)
	-- The assertions below are in Spanish.
	mock.script_opts = {['hikari-language'] = 'es'}
	HIKARI_SUBLINES_TEST = true
	local chunk = assert(loadfile(SCRIPT))
	return chunk()
end

-- A text track on, playback at `pos`, the subtitles with `delay`.
local function playing(pos, delay)
	mock.props['current-tracks/sub'] = {id = 1, codec = 'subrip', image = false}
	mock.props['time-pos'] = pos
	mock.props['sub-delay'] = delay or 0
	mock.props['sub-visibility'] = true
end

-- mpv before 0.42: no sub-lines, so the script steps through `events`
-- ({start, end, text}, in the subtitle's own time) with sub-step. This stands
-- in for mpv's: `sub-step 1` sets sub-delay so that the next line to start
-- shows 0.01 s after its start, and sub-start / sub-text describe every line
-- on screen then (the earliest start; the texts joined with line breaks). No
-- later line: nothing changes. `fail_at`: the step that raises an error.
local function stepper(events, fail_at)
	local steps = 0
	mp.command = function(text)
		table.insert(mock.commands, {text})
		if text ~= 'no-osd sub-step 1' then return true end
		steps = steps + 1
		if fail_at and steps == fail_at then error('boom') end
		local pos, delay = mock.props['time-pos'], mock.props['sub-delay']
		local now = pos - delay
		local next_start
		for _, e in ipairs(events) do
			if e[1] > now + 1e-9 and (not next_start or e[1] < next_start) then next_start = e[1] end
		end
		if not next_start then return true end
		mock.props['sub-delay'] = pos - next_start - 0.01
		local t = next_start + 0.01
		local start, texts = nil, {}
		for _, e in ipairs(events) do
			if e[1] <= t and t < e[2] then
				start = start and math.min(start, e[1]) or e[1]
				texts[#texts + 1] = e[3]
			end
		end
		mock.props['sub-start'] = start
		mock.props['sub-text'] = table.concat(texts, '\n')
		return true
	end
	return function() return steps end
end

-- Pure parts ---------------------------------------------------------------------

test('a line as one row: line breaks (also ASS \\N and \\h), control characters and spaces tidied', function()
	local s = load()
	eq(s.clean('Hola\nqué tal'), 'Hola qué tal')
	eq(s.clean('  Uno\\Ndos\\nTres\\hcuatro  '), 'Uno dos Tres cuatro')
	eq(s.clean('a\tb\r\n\nc'), 'a b c')
	eq(s.clean(''), ''); eq(s.clean(nil), ''); eq(s.clean('\n \n'), '')
end)

test('a very long line is cut, never inside a UTF-8 character', function()
	local s = load()
	local long = string.rep('a', s.MAX_TEXT - 1) .. 'ñññ'
	local cut = s.clean(long)
	eq(cut, string.rep('a', s.MAX_TEXT - 1) .. '…', 'ñ is two bytes: left out whole')
	eq(#s.clean(string.rep('x', 1000)), s.MAX_TEXT + #'…')
	eq(s.clean(string.rep('x', s.MAX_TEXT)), string.rep('x', s.MAX_TEXT), 'exactly the limit: whole')
end)

test('new rows: what was already on screen in the step before is left out, unless that is all there is', function()
	local s = load()
	local text, rows = s.new_rows('Cartel\nHola', nil)
	eq(text, 'Cartel Hola')
	assert(rows.Cartel and rows.Hola, 'rows of the step')
	text, rows = s.new_rows('Cartel\nAdiós', rows)
	eq(text, 'Adiós', 'the sign still up is left out')
	text = s.new_rows('Adiós', rows)
	eq(text, 'Adiós', 'said again: kept')
end)

test('tidy: sorted by start, empty lines and a text repeating the one before left out', function()
	local s = load()
	local lines = s.tidy({
		{start = 5, text = 'B'}, {start = 1, text = 'A'}, {start = 5, text = 'B'}, {start = 6, text = ''},
		{start = 7, text = 'C'}, {start = 8, text = 'B'}, {start = 3, text = 'A'},
	})
	local got = {}
	for _, line in ipairs(lines) do got[#got + 1] = line.start .. ':' .. line.text end
	eq(table.concat(got, ' '), '1:A 5:B 7:C 8:B')
end)

test('tidy: at most MAX_LINES, saying some were left out', function()
	local s = load()
	local many = {}
	for i = 1, s.MAX_LINES + 10 do many[i] = {start = i, text = 'L' .. i} end
	local lines, truncated = s.tidy(many)
	eq(#lines, s.MAX_LINES); eq(truncated, true); eq(lines[1].text, 'L1')
	local _, not_truncated = s.tidy({{start = 1, text = 'x'}})
	eq(not_truncated, false)
end)

test('the current line: the one on screen or the last before; none before the first', function()
	local s = load()
	local lines = {{start = 2, text = 'a'}, {start = 5, text = 'b'}, {start = 9, text = 'c'}}
	eq(s.current_index(lines, 1), nil)
	eq(s.current_index(lines, 2), 1); eq(s.current_index(lines, 4.9), 1)
	eq(s.current_index(lines, 5), 2); eq(s.current_index(lines, 100), 3)
	eq(s.current_index(lines, nil), nil); eq(s.current_index({}, 3), nil)
end)

test('times as 4:05 or 1:02:03, never negative', function()
	local s = load()
	eq(s.format_time(0), '0:00'); eq(s.format_time(65.9), '1:05'); eq(s.format_time(600), '10:00')
	eq(s.format_time(3723), '1:02:03'); eq(s.format_time(-3), '0:00'); eq(s.format_time(nil), '0:00')
end)

-- Where the lines come from -----------------------------------------------------

test('mpv 0.42+: the lines of sub-lines, sorted, with the subtitle delay added', function()
	local s = load()
	playing(10, 1.5)
	mock.props['sub-lines'] = {
		{start = 8, ['end'] = 9, text = 'Tercera'},
		{start = 2, ['end'] = 3, text = 'Primera\\Nde dos filas'},
		{start = 4, text = 'Segunda'},
		{start = 6, ['end'] = 7, text = ''},
	}
	local lines = assert(s.collect())
	eq(#lines, 3)
	eq(lines[1].start, 3.5); eq(lines[1].text, 'Primera de dos filas')
	eq(lines[2].start, 5.5); eq(lines[3].text, 'Tercera')
	for _, c in ipairs(mock.commands) do assert(c[1] ~= 'no-osd sub-step 1', 'no stepping') end
	eq(#mock.native_sets, 0, 'nothing changed')
end)

test('before 0.42: every line by stepping; delay and visibility put back', function()
	local s = load()
	playing(30, 0.25)
	local steps = stepper({
		{2, 3.5, 'Uno'}, {5, 6.5, 'Dos\nsegunda fila'}, {8, 9.5, 'Dos\nsegunda fila'}, {11, 12, 'Tres'},
		{11, 20, 'CARTEL'}, {13, 14, 'Cuatro'},
	})
	local lines = assert(s.collect())
	local got = {}
	for _, line in ipairs(lines) do got[#got + 1] = string.format('%.2f', line.start) .. ' ' .. line.text end
	eq(table.concat(got, ' | '), '2.25 Uno | 5.25 Dos segunda fila | 11.25 Tres CARTEL | 13.26 Cuatro',
		'repeated line dropped; the sign starting with Tres is in its row, not in the next one')
	eq(steps(), 6, 'five lines stepped to (the repeated one too), and one more to see the end')
	eq(mock.props['sub-delay'], 0.25, 'delay back')
	eq(mock.props['sub-visibility'], true, 'visibility back')
	local first = mock.native_sets[1]
	eq(first[1], 'sub-visibility'); eq(first[2], false, 'hidden while stepping')
end)

test('stepping: a line starting while another is on screen gets its own start and only its own text', function()
	local s = load()
	playing(3, -0.5)
	mock.props['sub-visibility'] = false
	stepper({{6, 7, 'Antes'}, {6.5, 8, 'Encima'}})
	local lines = assert(s.collect())
	eq(#lines, 2)
	eq(lines[1].start, 5.5); eq(lines[1].text, 'Antes')
	eq(string.format('%.2f', lines[2].start), '6.01', 'from the position, as sub-start gives the earlier line')
	eq(lines[2].text, 'Encima')
	eq(mock.props['sub-visibility'], false, 'hidden subtitles stay hidden')
end)

test('stepping that fails half way: delay and visibility put back, a message, no error', function()
	local s = load()
	playing(30, 1)
	stepper({{2, 3, 'Uno'}, {5, 6, 'Dos'}, {8, 9, 'Tres'}}, 2)
	s.open_menu()
	eq(mock.props['sub-delay'], 1); eq(mock.props['sub-visibility'], true)
	eq(mock.osd[1], 'Todavía no hay líneas de subtítulos cargadas')
	eq(#mock.logs.warn, 1); eq(#mock.logs.error, 0)
end)

test('no line loaded, no track, a picture track: a message on screen, no menu', function()
	local s = load()
	playing(0, 0)
	stepper({})
	s.open_menu()
	eq(mock.osd[1], 'Todavía no hay líneas de subtítulos cargadas')
	mock.props['current-tracks/sub'] = nil
	s.open_menu()
	eq(mock.osd[2], 'No hay subtítulos en los que buscar')
	mock.props['current-tracks/sub'] = {id = 2, codec = 'hdmv_pgs_subtitle', image = true}
	s.open_menu()
	eq(mock.osd[3], 'Estos subtítulos son imágenes (PGS, VobSub): no hay texto en el que buscar')
	for _, c in ipairs(mock.commands) do assert(c[3] ~= 'open-menu', 'no menu') end
	eq(#mock.logs.error, 0)
end)

-- The menu ----------------------------------------------------------------------

test('binding and script message are registered', function()
	load()
	assert(mock.bindings['open-menu'], 'open-menu binding')
	assert(mock.messages['seek-line'], 'seek-line message')
end)

test('open-menu: uosc gets the lines with their times, searchable, the current one marked and selected', function()
	load()
	playing(6, 0)
	mock.props['sub-lines'] = {
		{start = 2, ['end'] = 3, text = 'Uno'}, {start = 5.25, ['end'] = 6, text = 'Dos'}, {start = 65, text = 'Tres'},
	}
	mock.bindings['open-menu']()
	local c = mock.commands[1]
	eq(c[1], 'script-message-to'); eq(c[2], 'uosc'); eq(c[3], 'open-menu')
	local data = mock.parse_json(c[4])
	eq(data.type, 'hikari-sublines'); eq(data.title, 'Líneas de los subtítulos')
	eq(data.search_style, 'palette'); eq(data.selected_index, 2); eq(data.keep_open, nil)
	eq(#data.items, 3)
	eq(data.items[1].title, 'Uno'); eq(data.items[1].hint, '0:02'); eq(data.items[1].active, nil)
	eq(data.items[2].active, true); eq(data.items[3].hint, '1:05')
	eq(table.concat(data.items[2].value, ' '), 'script-message-to hikari_sublines seek-line 5250')
end)

test('picking a line seeks half a second before it, exactly; never before 0', function()
	local s = load()
	s.seek_line('5250')
	eq(table.concat(mock.commands[1], ' '), 'seek 4.750 absolute+exact')
	s.seek_line('200')
	eq(table.concat(mock.commands[2], ' '), 'seek 0.000 absolute+exact')
	s.seek_line('3723001')
	eq(table.concat(mock.commands[3], ' '), 'seek 3722.501 absolute+exact')
end)

test('seek-line: anything but whole milliseconds is ignored', function()
	load()
	for _, bad in ipairs({'', '1.5', '-3', '1e9', 'abc', '5;quit', '9999999999999'}) do
		mock.messages['seek-line'](bad)
	end
	mock.messages['seek-line'](nil)
	eq(#mock.commands, 0, 'no command sent')
	eq(#mock.logs.warn, 8, 'one warning each')
end)

test('another language: an open menu is redrawn with the same lines', function()
	load()
	playing(1, 0)
	mock.props['sub-lines'] = {{start = 2, text = 'Uno'}}
	mock.bindings['open-menu']()
	mock.props['sub-lines'] = nil
	mock.props['user-data/uosc/menu/type'] = 'hikari-sublines'
	mock.set_script_opt('hikari-language', 'en')
	local last = mock.commands[#mock.commands]
	eq(last[3], 'update-menu', 'redrawn')
	local data = mock.parse_json(last[4])
	eq(data.title, 'Subtitle lines'); eq(data.items[1].title, 'Uno'); eq(data.selected_index, nil)
end)

-- Without uosc -------------------------------------------------------------------

test('without uosc: the lines in mpv\'s selector, the current one chosen; picking one seeks and closes', function()
	load()
	mock.uosc = false
	mock.enable_input()
	playing(5.5, 0)
	mock.props['sub-lines'] = {{start = 2, text = 'Uno'}, {start = 5, text = 'Dos'}, {start = 9, text = 'Tres'}}
	mock.bindings['open-menu']()
	local t = assert(mock.selects[1], 'selector')
	eq(t.prompt, 'Líneas de los subtítulos:')
	eq(t.items[1], 'Uno  ·  0:02'); eq(t.items[2], '• Dos  ·  0:05'); eq(#t.items, 3)
	eq(t.default_item, 2)
	mock.console()
	mock.choose(3)
	eq(table.concat(mock.commands[#mock.commands], ' '), 'script-message-to hikari_sublines seek-line 9000')
	mock.messages['seek-line']('9000')
	eq(table.concat(mock.commands[#mock.commands], ' '), 'seek 8.500 absolute+exact')
	mock.advance(1)
	mock.console()
	eq(#mock.selects, 1, 'closed after picking')
end)

print(string.format('\n%d passed, %d failed', passed, failed))
os.exit(failed == 0 and 0 or 1)
