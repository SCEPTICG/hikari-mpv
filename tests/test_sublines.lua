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

-- An external text track on (its lines in mpv are complete), playback at
-- `pos`, the subtitles with `delay`.
local function playing(pos, delay)
	mock.props['current-tracks/sub'] = {id = 1, codec = 'subrip', image = false, external = true}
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
-- `tick`: seconds of playback that go by before each step (the video plays).
local function stepper(events, fail_at, tick)
	local steps = 0
	mp.command = function(text)
		table.insert(mock.commands, {text})
		if text ~= 'no-osd sub-step 1' then return true end
		steps = steps + 1
		if fail_at and steps == fail_at then error('boom') end
		if tick then mock.props['time-pos'] = mock.props['time-pos'] + tick end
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
	eq(s.clean('m 0 0 l 10 0 10 10 b 1.5 -2 3 4 5 6'), '', 'an ASS drawing')
	eq(s.clean('m 0 0 l 10 0\nTexto'), 'Texto')
	eq(s.clean('m 2 lo siento'), 'm 2 lo siento', 'words: not a drawing')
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

test('mpv 0.42+: the lines of sub-lines, sorted, in their own time', function()
	local s = load()
	playing(10, 1.5)
	mock.props['sub-lines'] = {
		{start = 8, ['end'] = 9, text = 'Tercera'},
		{start = 2, ['end'] = 3, text = 'Primera\\Nde dos filas'},
		{start = 4, text = 'Segunda'},
		{start = 6, ['end'] = 7, text = ''},
	}
	local lines = assert(s.lines_in_memory())
	eq(#lines, 3)
	eq(lines[1].start, 2); eq(lines[1].text, 'Primera de dos filas')
	eq(lines[2].start, 4); eq(lines[3].text, 'Tercera')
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
	local lines = assert(s.lines_in_memory())
	local got = {}
	for _, line in ipairs(lines) do got[#got + 1] = string.format('%.2f', line.start) .. ' ' .. line.text end
	eq(table.concat(got, ' | '), '2.00 Uno | 5.00 Dos segunda fila | 11.00 Tres CARTEL | 13.01 Cuatro',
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
	local lines = assert(s.lines_in_memory())
	eq(#lines, 2)
	eq(lines[1].start, 6); eq(lines[1].text, 'Antes')
	eq(string.format('%.2f', lines[2].start), '6.51', 'from the position, as sub-start gives the earlier line')
	eq(lines[2].text, 'Encima')
	eq(mock.props['sub-visibility'], false, 'hidden subtitles stay hidden')
end)

test('stepping while the video plays: starts stay exact, also for a line over another', function()
	local s = load()
	playing(30, 0.25)
	stepper({{2, 3, 'Uno'}, {5, 9, 'Cartel'}, {6, 7, 'Encima'}, {8.5, 9, 'Tres'}}, nil, 0.05)
	local lines = assert(s.lines_in_memory())
	local got = {}
	for _, line in ipairs(lines) do got[#got + 1] = string.format('%.3f', line.start) .. ' ' .. line.text end
	eq(table.concat(got, ' | '), '2.000 Uno | 5.000 Cartel | 6.010 Encima | 8.510 Tres',
		'0.2 s went by: no start moved with it (over the sign: 0.01 s, from the position)')
	eq(mock.props['sub-delay'], 0.25, 'delay back')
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

test('stepping with suji: no cards of it meanwhile, asked again while the walk goes on', function()
	local function quiets()
		local list = {}
		for i, c in ipairs(mock.commands) do
			if c[3] == 'suji-quiet' then list[#list + 1] = i end
			eq(c[3] == 'suji-quiet' and c[4] or nil, nil, 'the default seconds, never 0')
		end
		return list
	end
	local s = load()
	playing(30)
	stepper({{2, 3, 'Uno'}, {5, 6, 'Dos'}, {8, 9, 'Tres'}, {11, 12, 'Cuatro'}})
	s.lines_in_memory()
	eq(#quiets(), 0, 'no suji')
	s = load()
	mock.suji = true
	mock.props['user-data/suji/enabled'] = true
	playing(30)
	stepper({{2, 3, 'Uno'}, {5, 6, 'Dos'}, {8, 9, 'Tres'}, {11, 12, 'Cuatro'}})
	local step = mp.command
	mp.command = function(text)
		mock.clock = mock.clock + 0.3
		return step(text)
	end
	s.lines_in_memory()
	local list = quiets()
	eq(list[1], 1, 'before anything changes')
	eq(#list, 3, 'again after 0.6 and 1.2 s')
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

-- Subtitles inside the video: ffmpeg ------------------------------------------------

local FFMPEG = '/opt/ff/ffmpeg'
local VIDEO = '/home/ana/Anime/Frieren - 05.mkv'
local SRT = '1\n00:00:02,000 --> 00:00:03,500\nUno\n\n2\n00:00:05,000 --> 00:00:06,000\n<i>Dos</i>\n\n'

-- A track inside a local video (`ff` its ff-index), the ffmpeg of ffmpeg_path
-- when `with_ffmpeg`.
local function inside(with_ffmpeg, ff, path)
	local s
	mock.install(SCRIPT_NAME)
	mock.script_opts = {['hikari-language'] = 'es'}
	if with_ffmpeg then
		mock.script_opts['hikari-sublines-ffmpeg_path'] = FFMPEG
		mock.files[FFMPEG] = {is_file = true, mode = 493}
	end
	HIKARI_SUBLINES_TEST = true
	s = assert(loadfile(SCRIPT))()
	mock.props.platform = 'linux'
	mock.props.path = path or VIDEO
	mock.props['working-directory'] = '/home/ana'
	mock.props['current-tracks/sub'] = {id = 1, codec = 'ass', image = false, external = false, ['ff-index'] = ff or 2}
	mock.props['time-pos'] = 5.5
	mock.props['sub-delay'] = 0
	mock.props['sub-visibility'] = true
	return s
end

local function last_menu()
	for i = #mock.commands, 1, -1 do
		local c = mock.commands[i]
		if c[1] == 'script-message-to' and c[2] == 'uosc' and (c[3] == 'open-menu' or c[3] == 'update-menu') then
			return mock.parse_json(c[4]), c[3]
		end
	end
end

test('SRT: CRLF, BOM, numbers out of order or missing, --> inside a line, tags, hours over 99', function()
	local s = load()
	local text = '\239\187\191' .. table.concat({
		'7', '00:00:10,000 --> 00:00:11,000', 'Diez', '',
		'3', '00:00:01,250 --> 00:00:02,000', '<i>Uno</i> {\\an8}arriba', 'segunda fila', '',
		'00:00:03.5 --> 00:00:04,000', 'Sin número --> con flecha', '',
		'', '', 'basura suelta', '',
		'9', '123:00:00,000 --> 123:00:01,000', 'Muy tarde',
		'10', '123:00:02,000 --> 123:00:03,000', 'Sin línea vacía antes del número',
		'11', '00:00:20,000 --> 00:00:21,000', 'a < b > c', '',
		'12', '00:00:30,000 --> roto', 'No es un tiempo', '',
	}, '\r\n')
	local lines = s.parse_srt(text)
	local got = {}
	for _, line in ipairs(lines) do got[#got + 1] = line.start .. '=' .. line.text end
	eq(table.concat(got, ' | '), '10=Diez | 1.25=Uno arriba segunda fila | 3.5=Sin número --> con flecha'
		.. ' | 442800=Muy tarde | 442802=Sin línea vacía antes del número | 20=a < b > c')
	eq(#s.parse_srt(''), 0); eq(#s.parse_srt(nil), 0)
	eq(s.strip_tags('<font color="#fff">Hola</font>{\\i1}{\\pos(1,2)} tú'), 'Hola tú')
end)

test('SRT made to be huge: bounded, and read quickly', function()
	local s = load()
	local parts = {}
	parts[1] = '1\n00:00:01,000 --> 00:00:02,000\n' .. string.rep('fila\n', 100000) .. string.rep('x', 100000) .. '\n\n'
	for i = 1, 30000 do parts[#parts + 1] = '00:00:03,000 --> 00:00:04,000\nL' .. i .. '\n\n' end
	local text = table.concat(parts)
	local t0 = os.clock()
	local lines = s.parse_srt(text)
	assert(os.clock() - t0 < 5, 'took ' .. (os.clock() - t0) .. ' s')
	eq(#lines, 4 * s.MAX_LINES, 'at most four times the rows of the menu')
	eq(lines[1].text, string.rep('fila ', 19) .. 'fila', 'twenty rows of a cue at most')
	eq(lines[2].text, 'L1')
	local wide = s.parse_srt('00:00:01,000 --> 00:00:02,000\n' .. string.rep('ñ', 5000) .. '\n')
	eq(wide[1].text, string.rep('ñ', s.MAX_TEXT / 2) .. '…', 'cut on a character')
end)

test('ffmpeg: in ffmpeg_path, absolute and there, or not at all', function()
	local s = load()
	local files = {['/opt/ff/ffmpeg'] = {is_file = true, mode = 493}, ['/opt/ff'] = {is_dir = true}}
	local info = function(path) return files[path] end
	eq(s.find_ffmpeg('/opt/ff/ffmpeg', '/usr/bin', 'linux', info), '/opt/ff/ffmpeg')
	eq(s.find_ffmpeg('ffmpeg', '/opt/ff', 'linux', info), nil, 'relative: not used, PATH not tried')
	eq(s.find_ffmpeg('/opt/ff', '/opt/ff', 'linux', info), nil, 'a folder')
	eq(s.find_ffmpeg('/nope/ffmpeg', '/opt/ff', 'linux', info), nil, 'missing')
	eq(#mock.logs.warn, 3, 'each said in the log')
end)

test('ffmpeg: PATH, absolute entries only, then the usual folders of the system', function()
	local s = load()
	local files = {}
	local info = function(path) return files[path] end
	files['ffmpeg'] = {is_file = true, mode = 493}
	files['./ffmpeg'] = {is_file = true, mode = 493}
	files['bin/ffmpeg'] = {is_file = true, mode = 493}
	eq(s.find_ffmpeg('', ':.:bin::', 'linux', info), nil, 'relative and empty entries never tried')
	files['/usr/local/bin/ffmpeg'] = {is_file = true, mode = 420}
	files['/home/ana/bin/ffmpeg'] = {is_file = true, mode = 493}
	eq(s.find_ffmpeg('', '.:/usr/local/bin:/home/ana/bin/', 'linux', info), '/home/ana/bin/ffmpeg',
		'not executable skipped; trailing slash')
	files['/usr/bin/ffmpeg'] = {is_file = true, mode = 493}
	eq(s.find_ffmpeg('', '/nowhere', 'linux', info), '/usr/bin/ffmpeg', 'Linux: /usr/bin as a last resort')
	files['/opt/homebrew/bin/ffmpeg'] = {is_file = true, mode = 493}
	eq(s.find_ffmpeg('', '/usr/bin:/bin', 'darwin', info), '/usr/bin/ffmpeg', 'PATH first')
	eq(s.find_ffmpeg('', '/bin', 'darwin', info), '/opt/homebrew/bin/ffmpeg', 'macOS: Homebrew without PATH')
	eq(s.find_ffmpeg('', nil, 'darwin', function(p) return p == '/usr/local/bin/ffmpeg' and files['/home/ana/bin/ffmpeg'] or nil end),
		'/usr/local/bin/ffmpeg', 'macOS: Intel Homebrew')
	local win = {['C:\\Tools\\ffmpeg.exe'] = {is_file = true}, ['ffmpeg.exe'] = {is_file = true},
		['\\\\nas\\bin\\ffmpeg.exe'] = {is_file = true}}
	local winfo = function(path) return win[path] end
	eq(s.find_ffmpeg('', '.;;"C:\\Tools";D:\\x', 'windows', winfo), 'C:\\Tools\\ffmpeg.exe', 'quotes, ffmpeg.exe')
	eq(s.find_ffmpeg('', 'bin;\\\\nas\\bin', 'windows', winfo), '\\\\nas\\bin\\ffmpeg.exe', 'UNC folder')
	eq(s.find_ffmpeg('', 'C:x;.', 'windows', winfo), nil, 'nothing relative, nothing else on Windows')
	win['C:\\Tools\\ffmpeg.cmd'] = {is_file = true}
	win['C:\\Tools\\FFMPEG.EXE'] = {is_file = true}
	eq(s.find_ffmpeg('C:\\Tools\\ffmpeg.cmd', '', 'windows', winfo), nil, 'ffmpeg_path: not an .exe')
	eq(s.find_ffmpeg('C:\\Tools\\FFMPEG.EXE', '', 'windows', winfo), 'C:\\Tools\\FFMPEG.EXE', '.EXE counts')
end)

test('local files: absolute, or relative to the working directory; anything with a protocol is not one', function()
	local s = load()
	-- mpv:// links (hikari-links): what mpv.app leaves looks like a local path.
	for _, link in ipairs({'/play?url=https:/h.example/a.mkv?token=x', 'mpv://play?url=https://h.example/a.mkv',
		'/https:/h.example/a.mkv'}) do
		eq(s.local_file(link, '/w', false), nil, link)
	end
	eq(s.local_file('/v/a.mkv', '/w', false), '/v/a.mkv')
	eq(s.local_file('a.mkv', '/w', false), '/w/a.mkv')
	eq(s.local_file('-rf.mkv', '/w/', false), '/w/-rf.mkv')
	eq(s.local_file('a.mkv', 'w', false), nil); eq(s.local_file('a.mkv', nil, false), nil)
	for _, url in ipairs({'https://x/a.mkv', 'file:///v/a.mkv', 'edl://a', 'ytdl://x', 'dvd://', '-', '', 'a\0b'}) do
		eq(s.local_file(url, '/w', false), nil, url)
	end
	eq(s.local_file('\\\\nas\\anime\\a.mkv', 'C:\\w', true), '\\\\nas\\anime\\a.mkv', 'UNC')
	eq(s.local_file('D:/anime/a.mkv', 'C:\\w', true), 'D:/anime/a.mkv')
	eq(s.local_file('a.mkv', 'C:\\w', true), 'C:\\w\\a.mkv')
	eq(s.local_file('C:a.mkv', 'C:\\w', true), nil); eq(s.local_file('\\a.mkv', 'C:\\w', true), nil)
end)

test('the ffmpeg command: absolute ffmpeg, file: before the video, the track by its index', function()
	local s = load()
	eq(table.concat(s.ffmpeg_args('/usr/bin/ffmpeg', '/w/-i.mkv', 3), ' '),
		'/usr/bin/ffmpeg -nostdin -hide_banner -loglevel error -i file:/w/-i.mkv -map 0:3 -f srt -')
end)

test('inside the video with ffmpeg: Loading…, ffmpeg in the background, then every line', function()
	local s = inside(true, 3)
	mock.bindings['open-menu']()
	local data = last_menu()
	eq(data.items[1].title, 'Cargando…'); eq(data.items[1].icon, 'spinner'); eq(data.items[1].selectable, false)
	eq(#mock.async, 1)
	local cmd = mock.async[1].cmd
	eq(cmd.name, 'subprocess'); eq(cmd.playback_only, false); eq(cmd.capture_stdout, true)
	assert(cmd.capture_size >= 1024 * 1024, 'capture size')
	eq(table.concat(cmd.args, ' '), FFMPEG .. ' -nostdin -hide_banner -loglevel error -i file:' .. VIDEO
		.. ' -map 0:3 -f srt -')
	assert(s.is_loading())
	mock.props['sub-delay'] = 1
	mock.finish_async(true, {status = 0, stdout = SRT, stderr = ''})
	data = last_menu()
	eq(#data.items, 2, 'no note: complete')
	eq(data.items[1].title, 'Uno'); eq(data.items[1].hint, '0:03', 'the delay added')
	eq(data.items[2].title, 'Dos'); eq(table.concat(data.items[2].value, ' '), 'script-message-to hikari_sublines seek-line 6000')
	eq(data.selected_index, 1, '5.5 s with 1 s of delay: still the first line')
	eq(s.is_loading(), false)
	for _, c in ipairs(mock.commands) do assert(c[1] ~= 'no-osd sub-step 1', 'no stepping') end
end)

test('the second Alt+f on that file and track opens at once; another file starts again', function()
	local s = inside(true)
	mock.bindings['open-menu']()
	mock.finish_async(true, {status = 0, stdout = SRT})
	mock.bindings['open-menu']()
	eq(#mock.async, 0, 'no new ffmpeg')
	eq(last_menu().items[1].title, 'Uno')
	mock.props['current-tracks/sub']['ff-index'] = 4
	mock.bindings['open-menu']()
	eq(#mock.async, 1, 'another track: read again')
	mock.finish_async(true, {status = 0, stdout = SRT})
	assert(next(s.get_cache()), 'cached')
	mock.events['end-file']()
	eq(next(s.get_cache()), nil, 'emptied with the file')
end)

test('without ffmpeg, or for a stream: the lines mpv has, with the note first', function()
	inside(false)
	mock.props['sub-lines'] = {{start = 2, text = 'Uno'}, {start = 5, text = 'Dos'}}
	mock.bindings['open-menu']()
	eq(#mock.async, 0)
	local data = last_menu()
	eq(data.items[1].title, 'Solo las líneas leídas hasta ahora: puede faltar alguna')
	eq(data.items[1].selectable, false); eq(data.items[1].value, nil)
	eq(data.items[2].title, 'Uno'); eq(data.items[3].active, true); eq(data.selected_index, 3)
	inside(true, 2, 'https://example.org/e05.mkv?token=x')
	mock.props['sub-lines'] = {{start = 2, text = 'Uno'}}
	mock.bindings['open-menu']()
	eq(#mock.async, 0, 'a stream: no ffmpeg')
	eq(last_menu().items[1].title, 'Solo las líneas leídas hasta ahora: puede faltar alguna')
	inside(true, 2, '/play?url=https:/example.org/e05.mkv?token=x')
	mock.props['sub-lines'] = {{start = 2, text = 'Uno'}}
	mock.bindings['open-menu']()
	eq(#mock.async, 0, 'an mpv:// link as mpv.app leaves it: no ffmpeg')
	eq(#mock.logs.warn + #mock.logs.error, 0)
end)

test('ffmpeg fails: the lines mpv has, with the note; the log has the exit status, not the video path', function()
	local s = inside(true)
	mock.props['sub-lines'] = {{start = 2, text = 'Uno'}}
	mock.bindings['open-menu']()
	mock.finish_async(true, {status = 1, stdout = '', stderr = 'file:' .. VIDEO .. ': Stream map matches no streams.'})
	local data = last_menu()
	eq(data.items[1].title, 'Solo las líneas leídas hasta ahora: puede faltar alguna')
	eq(data.items[2].title, 'Uno')
	eq(#mock.logs.warn, 1); assert(mock.logs.warn[1]:find('exit status 1', 1, true), mock.logs.warn[1])
	assert(not mock.logs.warn[1]:find('Frieren', 1, true), 'no path in the warning')
	local said = table.concat(mock.logs.info, '\n')
	assert(said:find('matches no streams', 1, true), 'what ffmpeg said, in verbose')
	eq(next(s.get_cache()), nil, 'nothing cached')
	mock.bindings['open-menu']()
	eq(#mock.async, 1, 'tried again next time')
end)

test('the file ends while ffmpeg reads, or with the list open: the menu closes', function()
	inside(true)
	mock.bindings['open-menu']()
	mock.set('user-data/uosc/menu/type', 'hikari-sublines')
	mock.events['end-file']()
	eq(#mock.aborted, 1)
	eq(table.concat(mock.commands[#mock.commands], ' '), 'script-message-to uosc close-menu hikari-sublines')
	inside(false)
	mock.props['current-tracks/sub'].external = true
	mock.props['sub-lines'] = {{start = 2, text = 'Uno'}}
	mock.bindings['open-menu']()
	mock.set('user-data/uosc/menu/type', 'hikari-sublines')
	mock.events['end-file']()
	eq(table.concat(mock.commands[#mock.commands], ' '), 'script-message-to uosc close-menu hikari-sublines')
	mock.set('user-data/uosc/menu/type', nil)
	local count = #mock.commands
	mock.events['end-file']()
	eq(#mock.commands, count, 'no menu open: nothing sent')
end)

test('closing the menu while ffmpeg reads stops it; its result is dropped', function()
	local s = inside(true)
	mock.bindings['open-menu']()
	local id = mock.async[1].id
	mock.set('user-data/uosc/menu/type', 'hikari-sublines')
	eq(#mock.aborted, 0, 'open: goes on')
	mock.set('user-data/uosc/menu/type', nil)
	eq(mock.aborted[1], id, 'closed: stopped')
	local count = #mock.commands
	mock.finish_async(false, nil, 'aborted')
	eq(#mock.commands, count, 'nothing shown')
	eq(next(s.get_cache()), nil, 'nothing cached')
	eq(#mock.logs.warn, 0)
end)

test('Alt+f again while ffmpeg reads: the same run, the open menu left alone', function()
	inside(true)
	mock.bindings['open-menu']()
	mock.set('user-data/uosc/menu/type', 'hikari-sublines')
	local count = #mock.commands
	mock.bindings['open-menu']()
	eq(#mock.commands, count, 'nothing sent'); eq(#mock.async, 1, 'one ffmpeg')
	mock.set('user-data/uosc/menu/type', 'hikari-palettes')
	eq(#mock.aborted, 1, 'another menu in its place: stopped')
end)

test('ffmpeg taking too long is stopped: the lines mpv has, with the note', function()
	inside(true)
	mock.props['sub-lines'] = {{start = 2, text = 'Uno'}}
	mock.bindings['open-menu']()
	mock.set('user-data/uosc/menu/type', 'hikari-sublines')
	mock.advance(119)
	eq(#mock.aborted, 0)
	mock.advance(2)
	eq(#mock.aborted, 1)
	eq(last_menu().items[2].title, 'Uno')
	eq(#mock.logs.warn, 1)
	local count = #mock.commands
	mock.finish_async(true, {status = 0, stdout = SRT})
	eq(#mock.commands, count, 'a result after that is dropped')
end)

test('a result for another file or track: kept for that one, nothing shown for this one', function()
	local s = inside(true)
	mock.bindings['open-menu']()
	mock.events['end-file']()
	eq(#mock.aborted, 1, 'another file: stopped')
	mock.finish_async(true, {status = 0, stdout = SRT})
	eq(next(s.get_cache()), nil)
	mock.bindings['open-menu']()
	mock.set('user-data/uosc/menu/type', 'hikari-sublines')
	mock.props['current-tracks/sub'] = {id = 2, codec = 'ass', image = false, external = false, ['ff-index'] = 5}
	mock.finish_async(true, {status = 0, stdout = SRT})
	assert(s.get_cache()[VIDEO .. '\n2'], 'kept for its track')
	local c = mock.commands[#mock.commands]
	eq(table.concat(c, ' '), 'script-message-to uosc close-menu hikari-sublines', 'the Loading… menu closed')
end)

test('without uosc: Loading… in mpv\'s selector, then the lines in its place', function()
	inside(true)
	mock.uosc = false
	mock.enable_input()
	mock.bindings['open-menu']()
	mock.console()
	eq(mock.on_screen.items[1], '— Cargando… —')
	mock.finish_async(true, {status = 0, stdout = SRT})
	mock.console()
	mock.advance(1)
	mock.console()
	eq(mock.on_screen.items[1], 'Uno  ·  0:02')
	eq(mock.on_screen.items[2], '• Dos  ·  0:05', 'time-pos 5.5: Dos is marked')
	eq(mock.on_screen.default_item, 2)
end)

print(string.format('\n%d passed, %d failed', passed, failed))
os.exit(failed == 0 and 0 or 1)
