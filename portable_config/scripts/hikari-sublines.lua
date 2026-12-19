-- hikari-sublines: a searchable menu with the lines of the subtitle track.
--
-- Opens a menu (uosc's, or mpv's own selector without uosc:
-- script-modules/hikari-menu.lua) with one row per line of the current
-- subtitle track: its text on one row and its start time as the hint. Typing
-- filters the rows; picking one seeks there and the menu closes. The line on
-- screen (or the last one before it) is marked when the menu opens.
--
-- mpv turns this file name into the script name `hikari_sublines`, so:
--   input.conf:  Alt+f script-binding hikari_sublines/open-menu
-- hikari-subs.lua's menu (Alt+t) has an entry for it too, while a text
-- subtitle track is on.
--
-- Options (script-opts/hikari-sublines.conf): enabled=yes|no. With no, the
-- script registers nothing (a key bound to it does nothing) and sets
-- user-data/hikari_sublines/disabled, which hides its entry in hikari-subs'
-- menu.
--
-- Decisions:
-- - Where the lines come from, only through mpv's documented interface:
--   - mpv 0.42 and later: the `sub-lines` property, every line in memory.
--   - Before (0.40, 0.41-dev of mpv.net and AnimeJaNai): a walk with
--     `sub-step`. sub-step changes sub-delay so that the next line is the one
--     on screen; sub-start and sub-text then give that line. The walk saves
--     sub-delay and sub-visibility, hides the subtitles, sets a delay so large
--     that playback sits before every line, steps forward one line at a time
--     until the delay stops moving, and always puts both back (pcall).
--     sub-start is the line's own time, without the delay, as is the time of
--     sub-lines (taken the same way, unverified on 0.42): the original delay
--     is added to both, so a row seeks to where that line shows now.
--     sub-text joins every line on screen: a sign still up while the next
--     line starts would be repeated in it, so rows already in the step before
--     are left out (see new_rows).
-- - mpv only has the lines it has read: all of them for an external file; for
--   a track inside the video (Matroska) or a stream, only those up to the
--   part played or buffered so far (checked with mpv 0.40 and an mkv). No
--   line at all is a message, not an error.
-- - At most MAX_LINES rows (a whole season of karaoke effects would make a
--   menu nobody can use): the first ones, with a warning in the log.
-- - Picking a row seeks SEEK_MARGIN seconds before the line, exactly
--   (absolute+exact): the sentence is heard whole, voices often start a little
--   before their subtitle, and the end of the line before is no harm.
-- - Image subtitles (PGS, VobSub) and no subtitle track: a message on screen.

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

-- Off (enabled=no in script-opts/hikari-sublines.conf): nothing loaded,
-- nothing registered (see the header).
local opts = {enabled = true}
options.read_options(opts, 'hikari-sublines')
if not opts.enabled then
	mp.set_property_native('user-data/hikari_sublines/disabled', true)
	if HIKARI_SUBLINES_TEST then return {opts = opts} end
	return
end

-- Texts in the chosen language: ~~/script-modules/hikari-i18n.lua.
local i18n = load_module('hikari-i18n')

-- Menus: ~~/script-modules/hikari-menu.lua (uosc's, or mpv's own selector
-- without uosc), loaded like the texts above.
local menu = load_module('hikari-menu')

local script_name = mp.get_script_name()

local MENU_TYPE = 'hikari-sublines'
local MAX_LINES = 5000
-- Bytes of a row's text; longer ones are cut (on a UTF-8 boundary) with `…`.
local MAX_TEXT = 300
local SEEK_MARGIN = 0.5
-- A sub-delay that puts playback before any line (seconds).
local FAR_AWAY = 1e7
-- Below this, two delays or times are the same.
local EPSILON = 1e-4

-- The rows of a subtitle text, one per line of it. sub-lines strips ASS tags
-- but may leave ASS's own line breaks (\N, \n) and hard spaces (\h).
local function rows_of(text)
	local rows = {}
	if type(text) ~= 'string' then return rows end
	text = text:gsub('\\[Nn]', '\n'):gsub('\\h', ' ')
	for row in (text .. '\n'):gmatch('([^\n]*)\n') do
		row = row:gsub('%c', ' '):gsub('%s+', ' '):gsub('^ ', ''):gsub(' $', '')
		if row ~= '' then rows[#rows + 1] = row end
	end
	return rows
end

-- Cuts `text` to MAX_TEXT bytes without splitting a UTF-8 character.
local function cut(text)
	if #text <= MAX_TEXT then return text end
	local stop = MAX_TEXT
	while stop > 0 and text:byte(stop + 1) and text:byte(stop + 1) >= 0x80 and text:byte(stop + 1) < 0xC0 do
		stop = stop - 1
	end
	return text:sub(1, stop):gsub(' $', '') .. '…'
end

-- A subtitle text as one row of the menu: its lines joined with spaces.
local function clean(text)
	return cut(table.concat(rows_of(text), ' '))
end

-- The rows of `text` that were not on screen in the step before (`previous`,
-- a set of rows), and the set of all its rows for the next step. When every
-- row was there already, all of them count: it is a line said again.
local function new_rows(text, previous)
	local rows, seen, fresh = rows_of(text), {}, {}
	for _, row in ipairs(rows) do
		seen[row] = true
		if not (previous and previous[row]) then fresh[#fresh + 1] = row end
	end
	if #fresh == 0 then fresh = rows end
	return cut(table.concat(fresh, ' ')), seen
end

-- Sorted by start (stable), without empty texts and without a text that
-- repeats the one right before it (karaoke effects, layered signs). At most
-- MAX_LINES; the second result says whether some were left out.
local function tidy(lines)
	for i, line in ipairs(lines) do line.order = i end
	table.sort(lines, function(a, b)
		if a.start ~= b.start then return a.start < b.start end
		return a.order < b.order
	end)
	local out, truncated = {}, false
	for _, line in ipairs(lines) do
		if line.text ~= '' and not (out[#out] and out[#out].text == line.text) then
			if #out >= MAX_LINES then
				truncated = true
				break
			end
			out[#out + 1] = {start = line.start, text = line.text}
		end
	end
	return out, truncated
end

-- The row of the line at `time`, or of the last one before it; nil before
-- the first line.
local function current_index(lines, time)
	if type(time) ~= 'number' then return nil end
	local found
	for i, line in ipairs(lines) do
		if line.start <= time + EPSILON then found = i else break end
	end
	return found
end

-- `4:05` or `1:02:03` (never negative).
local function format_time(seconds)
	local s = math.max(0, math.floor((tonumber(seconds) or 0) + EPSILON))
	local h, m = math.floor(s / 3600), math.floor(s / 60) % 60
	if h > 0 then return string.format('%d:%02d:%02d', h, m, s % 60) end
	return string.format('%d:%02d', m, s % 60)
end

-- mpv 0.42+: the lines of `sub-lines`, at the time they show now. nil when
-- this mpv has no such property.
local function lines_from_property(delay)
	local list = mp.get_property_native('sub-lines')
	if type(list) ~= 'table' then return nil end
	local lines = {}
	for _, entry in ipairs(list) do
		if type(entry) == 'table' and type(entry.start) == 'number' then
			lines[#lines + 1] = {start = entry.start + delay, text = clean(entry.text)}
		end
	end
	return lines
end

-- The walk with sub-step (see the header). Leaves sub-delay and
-- sub-visibility changed: lines_by_stepping puts them back.
local function walk(delay)
	local pos = mp.get_property_number('time-pos')
	if not pos then error('no playback position') end
	local lines = {}
	mp.set_property_native('sub-visibility', false)
	mp.set_property_native('sub-delay', pos + FAR_AWAY)
	local last_delay, last_start, previous = pos + FAR_AWAY, -math.huge, nil
	-- One more step than rows, to see the walk end on its own.
	for _ = 1, MAX_LINES + 1 do
		if not mp.command('no-osd sub-step 1') then break end
		local now = mp.get_property_number('sub-delay')
		-- No later line: sub-step left the delay where it was.
		if type(now) ~= 'number' or now > last_delay - EPSILON then break end
		last_delay = now
		-- Where playback sits in the subtitle's own time: just after the start
		-- of the line stepped to. sub-start is that start, unless an earlier
		-- line is still on screen (then it gives the earlier one's).
		local cursor = pos - now
		local start = mp.get_property_number('sub-start')
		if not start or start <= last_start + EPSILON or start > cursor + EPSILON then start = cursor end
		last_start = start
		local text, rows = new_rows(mp.get_property('sub-text'), previous)
		previous = rows
		lines[#lines + 1] = {start = start + delay, text = text}
	end
	return lines
end

local function lines_by_stepping(delay)
	local visibility = mp.get_property_native('sub-visibility')
	local ok, result = pcall(walk, delay)
	mp.set_property_native('sub-delay', delay)
	if visibility ~= nil then mp.set_property_native('sub-visibility', visibility) end
	if not ok then
		msg.warn('Could not read the subtitle lines: ' .. tostring(result))
		return nil
	end
	return result
end

-- The lines of the current track, tidied; or nil and the key of the message
-- that says why there are none.
local function collect()
	local track = mp.get_property_native('current-tracks/sub')
	if type(track) ~= 'table' then return nil, 'sublines_no_track' end
	if track.image then return nil, 'sublines_image' end
	local delay = mp.get_property_number('sub-delay') or 0
	local lines = lines_from_property(delay) or lines_by_stepping(delay)
	if not lines then return nil, 'sublines_empty' end
	local list, truncated = tidy(lines)
	if truncated then msg.warn('More than ' .. MAX_LINES .. ' subtitle lines: only the first ones are listed') end
	if #list == 0 then return nil, 'sublines_empty' end
	return list
end

-- What the menu shows; kept to redraw it in another language.
local shown

local function menu_data(lines, current)
	local items = {}
	for i, line in ipairs(lines) do
		items[i] = {
			title = line.text,
			hint = format_time(line.start),
			active = i == current or nil,
			-- Whole milliseconds: the argument never depends on the C locale.
			value = {'script-message-to', script_name, 'seek-line',
				tostring(math.max(0, math.floor(line.start * 1000 + 0.5)))},
		}
	end
	return {
		type = MENU_TYPE, title = i18n.t('sublines_title'), items = items,
		selected_index = current, search_style = 'palette',
	}
end

local function open_menu()
	local lines, why = collect()
	if not lines then
		mp.osd_message(i18n.t(why), 3)
		return
	end
	local current = current_index(lines, mp.get_property_number('time-pos'))
	shown = {lines = lines, current = current}
	menu.open(menu_data(lines, current))
end

-- Handler for menu selections: the start of a line in whole milliseconds. The
-- argument comes from outside, so only digits are accepted.
local function seek_line(arg)
	if type(arg) ~= 'string' or not arg:match('^%d+$') or #arg > 12 then
		msg.warn('Ignoring a bad subtitle line time: ' .. (tostring(arg):sub(1, 64):gsub('%c', '?')))
		return
	end
	local ms = math.max(0, tonumber(arg) - SEEK_MARGIN * 1000)
	mp.commandv('seek', string.format('%d.%03d', math.floor(ms / 1000), ms % 1000), 'absolute+exact')
end

mp.register_script_message('seek-line', seek_line)
mp.add_key_binding(nil, 'open-menu', open_menu)
-- Another language: an open menu is redrawn in it, with the same lines.
i18n.on_change(function()
	if shown and menu.is_open(MENU_TYPE) then menu.update(menu_data(shown.lines, shown.current)) end
end)

if HIKARI_SUBLINES_TEST then
	return {
		rows_of = rows_of, clean = clean, new_rows = new_rows, tidy = tidy, current_index = current_index,
		format_time = format_time, collect = collect, menu_data = menu_data, open_menu = open_menu,
		seek_line = seek_line, MAX_LINES = MAX_LINES, MAX_TEXT = MAX_TEXT, SEEK_MARGIN = SEEK_MARGIN,
	}
end
