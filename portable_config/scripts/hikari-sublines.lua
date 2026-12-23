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
-- Options (script-opts/hikari-sublines.conf):
--   enabled=yes|no  With no, the script registers nothing (a key bound to it
--                   does nothing) and sets user-data/hikari_sublines/disabled,
--                   which hides its entry in hikari-subs' menu.
--   ffmpeg_path=    The ffmpeg to read subtitles inside the video with (see
--                   below). Empty: looked for in PATH. When set, it must be an
--                   absolute path to an existing file, or ffmpeg is not used.
--
-- Decisions:
-- - mpv only has the lines it has read: all of them for an external file
--   (.srt, .ass); for a track inside the video (Matroska) or a stream, only
--   those up to the part played or buffered so far (checked with mpv 0.40 and
--   an mkv; loading the video again with sub-add does not help, its copy is
--   read as lazily). So:
--   - An external track: its lines in mpv, complete.
--   - A track inside a local file (a mounted NAS or a UNC path counts) when
--     ffmpeg is found: ffmpeg reads that track of the whole file as SRT, in
--     the background (subprocess, async). The menu says "Loading…" meanwhile;
--     closing it stops ffmpeg, and so does FFMPEG_TIMEOUT (then: as below).
--     The result is kept per file and track (`cache`) until the file changes,
--     so the next Alt+f opens at once.
--   - Anything else (a stream, no ffmpeg, ffmpeg failed): the lines mpv has,
--     with a first row saying some may be missing.
-- - ffmpeg is never looked for in the working directory or the video's folder
--   (Windows' CreateProcess would try those first): only ffmpeg_path, the
--   absolute entries of PATH and, as people start mpv from the Finder or the
--   desktop without the PATH of their shell, /opt/homebrew/bin and
--   /usr/local/bin on macOS and /usr/bin elsewhere. It is always started by
--   its absolute path, without a shell, and the video is given as
--   `file:<absolute path>`, so ffmpeg never reads it as a protocol, a URL or
--   an option. The search runs once per mpv session.
-- - mpv's -map number for the track is its ff-index (the stream index of
--   FFmpeg, which mpv's own Matroska demuxer numbers the same way).
-- - ffmpeg's times start at the file's start_time, mpv's at its own idea of
--   the start: a file that does not start at 0 may put the ffmpeg times off
--   by that much (milliseconds in practice). Ordered chapters and linked
--   segments (a Matroska file that plays parts of others) are not supported:
--   ffmpeg reads the one file as it is, so the times do not match.
-- - The lines mpv has, only through its documented interface:
--   - mpv 0.42 and later: the `sub-lines` property.
--   - Before (0.40, 0.41-dev of mpv.net and AnimeJaNai): a walk with
--     `sub-step`. sub-step changes sub-delay so that the next line is the one
--     on screen; sub-start and sub-text then give that line. The walk saves
--     sub-delay and sub-visibility, hides the subtitles, sets a delay so large
--     that playback sits before every line, steps forward one line at a time
--     until the delay stops moving, and always puts both back (pcall).
--     sub-text joins every line on screen: a sign still up while the next
--     line starts would be repeated in it, so rows already in the step before
--     are left out (see new_rows). suji would show a card for each of those
--     changes: it is asked for none meanwhile (hush).
-- - Times: every source gives the line's own time, without the subtitle delay
--   (sub-start does, checked; sub-lines is taken the same way, unverified on
--   0.42; ffmpeg reads the file). The current sub-delay is added when the
--   menu is built, so a row seeks to where that line shows now. sub-speed and
--   sub-fps are not taken into account.
-- - At most MAX_LINES rows (a whole season of karaoke effects would make a
--   menu nobody can use): the first ones, with a warning in the log.
-- - Picking a row seeks SEEK_MARGIN seconds before the line, exactly
--   (absolute+exact): the sentence is heard whole, voices often start a little
--   before their subtitle, and the end of the line before is no harm.
-- - Image subtitles (PGS, VobSub) and no subtitle track: a message on screen.

local msg = require('mp.msg')
local utils = require('mp.utils')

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

-- Options: ~~/script-modules/hikari-options.lua (mpv's reader, which also takes
-- spaces around the `=`). Without it, mpv's own.
local options = load_module('hikari-options', true) or require('mp.options')

-- Off (enabled=no in script-opts/hikari-sublines.conf): nothing loaded,
-- nothing registered (see the header).
local opts = {enabled = true, ffmpeg_path = ''}
options.read_options(opts, 'hikari-sublines')
if not opts.enabled then
	mp.set_property_native('user-data/hikari_sublines/disabled', true)
	if HIKARI_SUBLINES_TEST then return {opts = opts} end
	return
end

-- Texts in the chosen language: ~~/script-modules/hikari-i18n.lua.
local i18n = load_module('hikari-i18n')

-- Messages: ~~/script-modules/hikari-notice.lua (suji's cards, or mpv's OSD).
-- Optional: without it, mpv's OSD.
local notice = load_module('hikari-notice', true)
local notify = notice and notice.show or mp.osd_message

-- Menus: ~~/script-modules/hikari-menu.lua (uosc's, or mpv's own selector
-- without uosc), loaded like the texts above.
local menu = load_module('hikari-menu')

-- mpv:// links (~~/script-modules/hikari-links.lua): what mpv.app leaves of
-- one looks like a local path, and it is a stream. Optional, as in
-- hikari-title.lua.
local links = load_module('hikari-links', true)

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
-- Seconds between two suji-quiet (see hush).
local HUSH_EVERY = 0.5
-- Seconds ffmpeg gets to read a file (a big one on a slow NAS).
local FFMPEG_TIMEOUT = 120
-- Bytes of ffmpeg's output kept: far more than the SRT of any episode (a
-- full one is some 100 KiB), and a bound for a file made to be huge.
local FFMPEG_CAPTURE = 8 * 1024 * 1024
-- What parse_srt reads at most: cues, and rows and bytes of one cue (before
-- the tidying of tidy and clean, which keep less).
local MAX_ENTRIES = 4 * MAX_LINES
local MAX_ENTRY_ROWS = 20
local MAX_ENTRY_BYTES = 4 * MAX_TEXT
local MAX_PATH = 4096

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

-- Text ----------------------------------------------------------------------------

-- An ASS vector drawing ({\p1}m 0 0 l 10 0...) left as text once its tags
-- are gone (ffmpeg's SRT keeps it): only drawing commands and numbers.
local function is_drawing(row)
	return row:match('^m%s+%-?%d') ~= nil and row:match('^[mnlbspc%d%s%.%-]+$') ~= nil
end

-- The rows of a subtitle text, one per line of it, without drawings.
-- sub-lines strips ASS tags but may leave ASS's own line breaks (\N, \n)
-- and hard spaces (\h).
local function rows_of(text)
	local rows = {}
	if type(text) ~= 'string' then return rows end
	text = text:gsub('\\[Nn]', '\n'):gsub('\\h', ' ')
	for row in (text .. '\n'):gmatch('([^\n]*)\n') do
		row = row:gsub('%c', ' '):gsub('%s+', ' '):gsub('^ ', ''):gsub(' $', '')
		if row ~= '' and not is_drawing(row) then rows[#rows + 1] = row end
	end
	return rows
end

-- The first `size` bytes of `text` at most, without splitting a UTF-8
-- character.
local function prefix(text, size)
	if #text <= size then return text end
	local stop = size
	while stop > 0 and text:byte(stop + 1) >= 0x80 and text:byte(stop + 1) < 0xC0 do stop = stop - 1 end
	return text:sub(1, stop)
end

-- Cuts `text` to MAX_TEXT bytes without splitting a UTF-8 character.
local function cut(text)
	if #text <= MAX_TEXT then return text end
	return prefix(text, MAX_TEXT):gsub(' $', '') .. '…'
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

-- `00:01:02,500` (any number of hours, any number of digits after the
-- separator) as seconds; nil when it is not a time.
local function srt_time(text)
	local h, m, s, frac = text:match('^(%d+):(%d%d):(%d%d)[,.](%d+)$')
	if not h then return nil end
	return tonumber(h) * 3600 + tonumber(m) * 60 + tonumber(s) + tonumber(frac) / 10 ^ #frac
end

-- The timing line of an SRT cue: its start, or nil for any other line (a text
-- line that merely holds `-->` among other words included).
local function srt_start(line)
	local a, b = line:match('^%s*([%d:,.]+)%s*%-%->%s*([%d:,.]+)')
	if not a then return nil end
	local start = srt_time(a)
	if not start or not srt_time(b) then return nil end
	return start
end

-- Formatting that ffmpeg's SRT keeps: HTML-like tags (<i>, </font>) and ASS
-- override blocks ({\an8}).
local function strip_tags(text)
	return (text:gsub('</?%a[^<>]*>', ''):gsub('{\\[^{}]*}', ''))
end

-- ffmpeg's SRT as lines {start, text}, in the subtitle's own time. A cue's
-- text runs to the first empty line, or to the number of the next cue when
-- no empty line comes before it. Cue numbers are not read (nor trusted). At
-- most MAX_ENTRIES cues, MAX_ENTRY_ROWS rows and MAX_ENTRY_BYTES bytes of
-- each: a file made to give a huge output costs little more than reading it.
local function parse_srt(text)
	local lines = {}
	if type(text) ~= 'string' then return lines end
	text = text:gsub('^\239\187\191', ''):gsub('\r\n?', '\n')
	local pos, size = 1, #text
	local function read()
		if pos > size then return nil end
		local stop = text:find('\n', pos, true) or size + 1
		local row = text:sub(pos, stop - 1)
		pos = stop + 1
		return row
	end
	local row, ahead = read(), read()
	local function advance() row, ahead = ahead, read() end
	while row and #lines < MAX_ENTRIES do
		local start = srt_start(row)
		advance()
		if start then
			local body, bytes = {}, 0
			while row and row:match('%S') and not srt_start(row)
				and not (row:match('^%s*%d+%s*$') and ahead and srt_start(ahead)) do
				local room = MAX_ENTRY_BYTES - bytes
				if #body < MAX_ENTRY_ROWS and room > 0 then
					body[#body + 1] = prefix(row, room)
					bytes = bytes + #body[#body] + 1
				end
				advance()
			end
			lines[#lines + 1] = {start = start, text = clean(strip_tags(table.concat(body, '\n')))}
		end
	end
	return lines
end

-- ffmpeg -------------------------------------------------------------------------

local function is_absolute(path, windows)
	if windows then return path:match('^%a:[\\/]') ~= nil or path:match('^[\\/][\\/]') ~= nil end
	return path:sub(1, 1) == '/'
end

local function join(dir, name, windows)
	if dir:match(windows and '[\\/]$' or '/$') then return dir .. name end
	return dir .. (windows and '\\' or '/') .. name
end

-- An existing file (and, outside Windows, one somebody may run) for `info`,
-- what utils.file_info gives.
local function runnable(info, windows)
	if type(info) ~= 'table' or not info.is_file then return false end
	if windows or type(info.mode) ~= 'number' then return true end
	local mode = info.mode
	return mode % 2 == 1 or math.floor(mode / 8) % 2 == 1 or math.floor(mode / 64) % 2 == 1
end

-- The ffmpeg to use, by absolute path, or nil. `configured` is ffmpeg_path,
-- `path_env` the PATH variable, `system` platform() and `info` a function
-- like utils.file_info. Relative PATH entries (`.`, an empty one, `bin`) are
-- never tried: they would find an ffmpeg next to the video.
local function find_ffmpeg(configured, path_env, system, info)
	local windows = system == 'windows'
	if type(configured) == 'string' and configured ~= '' then
		-- On Windows only an .exe: CreateProcess would run a .bat or .cmd too.
		if is_absolute(configured, windows) and runnable(info(configured), windows)
			and (not windows or configured:lower():match('%.exe$')) then
			return configured
		end
		msg.warn('ffmpeg_path is not an absolute path to ffmpeg' .. (windows and ' (.exe)' or '')
			.. ', so ffmpeg is not used: '
			.. (configured:sub(1, 200):gsub('%c', '?')))
		return nil
	end
	local name = windows and 'ffmpeg.exe' or 'ffmpeg'
	local dirs = {}
	for entry in ((path_env or '') .. (windows and ';' or ':')):gmatch(windows and '([^;]*);' or '([^:]*):') do
		if windows then entry = entry:gsub('^"(.*)"$', '%1') end
		if entry ~= '' and #entry < MAX_PATH and is_absolute(entry, windows) then dirs[#dirs + 1] = entry end
	end
	if system == 'darwin' then
		dirs[#dirs + 1] = '/opt/homebrew/bin'
		dirs[#dirs + 1] = '/usr/local/bin'
	elseif not windows then
		dirs[#dirs + 1] = '/usr/bin'
	end
	for _, dir in ipairs(dirs) do
		local candidate = join(dir, name, windows)
		if runnable(info(candidate), windows) then return candidate end
	end
	return nil
end

-- Looked for once per session (false: none).
local ffmpeg_found
local function ffmpeg()
	if ffmpeg_found == nil then
		ffmpeg_found = find_ffmpeg(opts.ffmpeg_path, os.getenv('PATH'), platform(), utils.file_info) or false
		msg.verbose('ffmpeg for subtitles inside the video: ' .. tostring(ffmpeg_found))
	end
	return ffmpeg_found or nil
end

-- The absolute path of what mpv plays when it is a file (a mounted NAS or a
-- UNC path included), nil for anything else: a URL or any other protocol
-- (file:// too), stdin, an empty path.
local function local_file(path, wd, windows)
	if type(path) ~= 'string' or path == '' or path == '-' or #path > MAX_PATH or path:find('%z') then return nil end
	if path:match('^%a[%w+.%-]*://') then return nil end
	-- An mpv:// link is a stream (or not played), never a file.
	if links and links.unwrap(path) then return nil end
	if is_absolute(path, windows) then return path end
	-- Windows: \file and C:file depend on a drive's own working directory.
	if windows and (path:match('^[\\/]') or path:match('^%a:')) then return nil end
	if type(wd) ~= 'string' or wd == '' or not is_absolute(wd, windows) then return nil end
	return join(wd, path, windows)
end

-- The ffmpeg command that writes track `ff_index` of `file` (absolute) as SRT.
local function ffmpeg_args(exe, file, ff_index)
	return {
		exe, '-nostdin', '-hide_banner', '-loglevel', 'error',
		'-i', 'file:' .. file, '-map', '0:' .. string.format('%d', ff_index), '-f', 'srt', '-',
	}
end

-- Where the lines come from --------------------------------------------------------

-- mpv 0.42+: the lines of `sub-lines`. nil when this mpv has no such property.
local function lines_from_property()
	local list = mp.get_property_native('sub-lines')
	if type(list) ~= 'table' then return nil end
	local lines = {}
	for _, entry in ipairs(list) do
		if type(entry) == 'table' and type(entry.start) == 'number' then
			lines[#lines + 1] = {start = entry.start, text = clean(entry.text)}
		end
	end
	return lines
end

-- No cards of suji's (0.10.0 or newer; an older one ignores it) about the
-- changes of the walk. suji-quiet lasts 1 s, so it is sent again while a long
-- walk goes on, and it ends by itself: mpv tells suji of the last change a
-- moment after the walk.
local hushed
local function hush()
	local now = mp.get_time()
	if hushed and now - hushed < HUSH_EVERY then return end
	hushed = now
	if menu.suji() then mp.commandv('script-message-to', 'suji', 'suji-quiet') end
end

-- The walk with sub-step (see the header). Leaves sub-delay and
-- sub-visibility changed: lines_by_stepping puts them back.
local function walk()
	local pos = mp.get_property_number('time-pos')
	if not pos then error('no playback position') end
	local lines = {}
	mp.set_property_native('sub-visibility', false)
	mp.set_property_native('sub-delay', pos + FAR_AWAY)
	local last_delay, last_start, previous = pos + FAR_AWAY, -math.huge, nil
	-- One more step than rows, to see the walk end on its own.
	for _ = 1, MAX_LINES + 1 do
		hush()
		if not mp.command('no-osd sub-step 1') then break end
		local now = mp.get_property_number('sub-delay')
		-- No later line: sub-step left the delay where it was (or, while the
		-- video plays, moved it up with the time that went by).
		if type(now) ~= 'number' or now > last_delay - EPSILON then break end
		last_delay = now
		-- sub-start is the start of the line stepped to, unless an earlier line
		-- is still on screen: then it gives the earlier one's, and the start is
		-- where playback sits in the subtitle's own time (just after the start
		-- of the line). The video may be playing: time-pos is read again at
		-- each step, so the time that went by during the walk does not count.
		local start = mp.get_property_number('sub-start')
		if not start or start <= last_start + EPSILON then
			start = (mp.get_property_number('time-pos') or pos) - now
		end
		last_start = start
		local text, rows = new_rows(mp.get_property('sub-text'), previous)
		previous = rows
		lines[#lines + 1] = {start = start, text = text}
	end
	return lines
end

local function lines_by_stepping()
	local delay = mp.get_property_native('sub-delay')
	local visibility = mp.get_property_native('sub-visibility')
	hush()
	local ok, result = pcall(walk)
	mp.set_property_native('sub-delay', type(delay) == 'number' and delay or 0)
	if visibility ~= nil then mp.set_property_native('sub-visibility', visibility) end
	if not ok then
		msg.warn('Could not read the subtitle lines: ' .. tostring(result))
		return nil
	end
	return result
end

-- The lines mpv has, tidied (nil: none).
local function lines_in_memory()
	-- An empty sub-lines (0.42+, no line read yet) is taken as it is, on
	-- purpose: the walk would only find what mpv has, which is nothing.
	local lines = lines_from_property() or lines_by_stepping()
	if not lines then return nil end
	local list, truncated = tidy(lines)
	if truncated then msg.warn('More than ' .. MAX_LINES .. ' subtitle lines: only the first ones are listed') end
	if #list == 0 then return nil end
	return list
end

-- The menu ---------------------------------------------------------------------------

-- Per file and track (key_of), the lines ffmpeg read, tidied. Emptied when
-- another file starts.
local cache = {}
-- The ffmpeg run going on: {key, id (of the async command), timer, seen_open}.
local loading
-- What the menu shows, to redraw it in another language: a function giving
-- its data.
local shown

local function key_of(track)
	local path = mp.get_property('path')
	if type(path) ~= 'string' or type(track['ff-index']) ~= 'number' then return nil end
	return path .. '\n' .. string.format('%d', track['ff-index'])
end

-- The menu with `lines` (in the subtitle's own time; the current sub-delay
-- is added here). `partial`: a first row says some lines may be missing.
local function menu_data(lines, partial)
	local delay = mp.get_property_number('sub-delay') or 0
	local current = current_index(lines, (mp.get_property_number('time-pos') or -math.huge) - delay)
	local items = {}
	if partial then
		items[1] = {title = i18n.t('sublines_partial'), selectable = false, muted = true, italic = true,
			separator = true}
	end
	local first = #items
	for i, line in ipairs(lines) do
		local start = line.start + delay
		items[first + i] = {
			title = line.text,
			hint = format_time(start),
			active = i == current or nil,
			-- Whole milliseconds: the argument never depends on the C locale.
			value = {'script-message-to', script_name, 'seek-line',
				tostring(math.max(0, math.floor(start * 1000 + 0.5)))},
		}
	end
	return {
		type = MENU_TYPE, title = i18n.t('sublines_title'), items = items,
		selected_index = current and first + current, search_style = 'palette',
	}
end

local function loading_data()
	return {
		type = MENU_TYPE, title = i18n.t('sublines_title'), search_style = 'disabled',
		items = {{title = i18n.t('sublines_loading'), icon = 'spinner', selectable = false, muted = true}},
	}
end

local function show(lines, partial)
	shown = function() return menu_data(lines, partial) end
	menu.open(shown())
end

-- The lines mpv has, with the note when `partial`; a message when it has none.
local function show_in_memory(partial)
	local lines = lines_in_memory()
	if not lines then
		notify(i18n.t('sublines_empty'), 3, 'warn')
		if menu.is_open(MENU_TYPE) then menu.close(MENU_TYPE) end
		return
	end
	show(lines, partial)
end

-- Stops the ffmpeg run, if any. Its result, if it still comes, is dropped.
local function cancel_loading()
	if not loading then return end
	local run = loading
	loading = nil
	if run.timer then run.timer:kill() end
	if run.id then mp.abort_async_command(run.id) end
end

-- The current text track inside a local file, and its key, when ffmpeg can
-- read it: the ffmpeg command for it. nil otherwise.
local function ffmpeg_job(track)
	if type(track['ff-index']) ~= 'number' or track['ff-index'] < 0 then return nil end
	local file = local_file(mp.get_property('path'), mp.get_property('working-directory'), platform() == 'windows')
	if not file then return nil end
	local exe = ffmpeg()
	if not exe then return nil end
	return ffmpeg_args(exe, file, track['ff-index'])
end

local function on_ffmpeg(run, success, result, err)
	if loading ~= run then return end
	loading = nil
	if run.timer then run.timer:kill() end
	local track = mp.get_property_native('current-tracks/sub')
	local key = type(track) == 'table' and key_of(track) or nil
	local lines
	if success and type(result) == 'table' and result.status == 0 then
		lines = tidy(parse_srt(result.stdout))
		if #lines == 0 then lines = nil end
	end
	if not lines then
		-- Only the exit status: ffmpeg's messages name the video's path, which
		-- a log shared to ask for help should not carry. Those go to verbose.
		local status = type(result) == 'table' and result.status or nil
		msg.warn('ffmpeg could not read the subtitles (exit status ' .. tostring(status)
			.. (type(result) == 'table' and result.killed_by_us and ', stopped' or '') .. ')')
		local why = type(result) == 'table' and (result.stderr or result.error_string) or err
		msg.verbose('ffmpeg said: ' .. (tostring(why):sub(1, 300):gsub('%c', ' ')))
	else
		cache[run.key] = lines
	end
	-- Another track or file by now: this menu has nothing to show.
	if key ~= run.key then
		if menu.is_open(MENU_TYPE) then menu.close(MENU_TYPE) end
		return
	end
	if lines then show(lines, false) else show_in_memory(true) end
end

local function start_loading(key, args)
	-- Alt+f again while it loads: the menu as it is (opening it again could
	-- make the interface report it closed for a moment, which stops ffmpeg).
	if loading and loading.key == key then
		if not menu.is_open(MENU_TYPE) then
			loading.seen_open = false
			menu.open(loading_data())
		end
		return
	end
	cancel_loading()
	local run = {key = key, seen_open = false}
	loading = run
	shown = loading_data
	menu.open(loading_data())
	run.id = mp.command_native_async({
		name = 'subprocess', args = args, playback_only = false,
		capture_stdout = true, capture_stderr = true, capture_size = FFMPEG_CAPTURE,
	}, function(success, result, err) on_ffmpeg(run, success, result, err) end)
	run.timer = mp.add_timeout(FFMPEG_TIMEOUT, function()
		if loading ~= run then return end
		msg.warn('ffmpeg took more than ' .. FFMPEG_TIMEOUT .. ' s to read the subtitles: stopped')
		cancel_loading()
		show_in_memory(true)
	end)
end

local function open_menu()
	local track = mp.get_property_native('current-tracks/sub')
	if type(track) ~= 'table' then
		notify(i18n.t('sublines_no_track'), 3, 'warn')
		return
	end
	if track.image then
		notify(i18n.t('sublines_image'), 3, 'warn')
		return
	end
	if track.external then return show_in_memory(false) end
	local key = key_of(track)
	if key and cache[key] then return show(cache[key], false) end
	local args = key and ffmpeg_job(track)
	if args then return start_loading(key, args) end
	show_in_memory(true)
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
-- Closing the menu while ffmpeg reads stops it. The menu counts as open once
-- the interface says so (uosc and suji say it a moment after open-menu).
menu.observe(function(menu_type)
	if not loading then return end
	if menu_type == MENU_TYPE then
		loading.seen_open = true
	elseif loading.seen_open then
		cancel_loading()
	end
end)
-- Another file: what ffmpeg read belongs to the one before.
-- Its menu, loading or with the list, is closed: its rows point to times of
-- that file.
mp.register_event('end-file', function()
	cancel_loading()
	cache = {}
	if menu.is_open(MENU_TYPE) then menu.close(MENU_TYPE) end
	shown = nil
end)
-- Another language: an open menu is redrawn in it, with the same lines.
i18n.on_change(function()
	if shown and menu.is_open(MENU_TYPE) then menu.update(shown()) end
end)

if HIKARI_SUBLINES_TEST then
	return {
		rows_of = rows_of, clean = clean, new_rows = new_rows, tidy = tidy, current_index = current_index,
		format_time = format_time, parse_srt = parse_srt, strip_tags = strip_tags, find_ffmpeg = find_ffmpeg,
		local_file = local_file, ffmpeg_args = ffmpeg_args, menu_data = menu_data, open_menu = open_menu,
		seek_line = seek_line, lines_in_memory = lines_in_memory,
		MAX_LINES = MAX_LINES, MAX_TEXT = MAX_TEXT, SEEK_MARGIN = SEEK_MARGIN, FFMPEG_TIMEOUT = FFMPEG_TIMEOUT,
		get_cache = function() return cache end,
		is_loading = function() return loading ~= nil end,
	}
end
