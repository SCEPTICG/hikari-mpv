-- hikari-upscale: Anime4K mode and quality picker.
--
-- Opens a menu with two groups (mode, quality): uosc's, or mpv's own selector
-- without uosc (script-modules/hikari-menu.lua). Picking an option applies it
-- on the fly, keeps the menu open and refreshes it, and saves the choice to
-- `~~/hikari-upscale.conf`, which mpv.conf includes on the next start.
--
-- Anime4K (https://github.com/bloc97/Anime4K, MIT) is not bundled: the hikari
-- installer downloads release v4.0.1 and puts its Anime4K_*.glsl files in
-- `~~/shaders/`. Without them the menu says so and no mode can be picked.
--
-- mpv turns this file name into the script name `hikari_upscale`, so:
--   input.conf:  Ctrl+1 script-message-to hikari_upscale set-mode a
--                Ctrl+7 script-message-to hikari_upscale set-mode auto
--                Ctrl+0 script-message-to hikari_upscale set-mode off
--                (script-binding hikari_upscale/open-menu opens the menu)
--   options:     script-opts=hikari_upscale-mode=<id>,hikari_upscale-quality=<id>
--
-- On or off: script-opts/hikari-upscale.conf (enabled=yes|no; another file
-- than the ~~/hikari-upscale.conf above, which holds the choice). With no, the
-- script registers nothing and sets no shaders (the Ctrl+0..7 keys do
-- nothing), and user-data/hikari_upscale/available stays unset, so its
-- button never shows (see uosc.conf). A fixed mode saved in
-- ~~/hikari-upscale.conf still applies, since mpv.conf includes it: pick Off
-- (Ctrl+0) before turning it off.
--
-- How shaders are set. `glsl-shaders` is a path list, whose separator is `;` on
-- Windows and `:` elsewhere, so a joined string (`change-list glsl-shaders set
-- "a;b"`, as Anime4K's own input.conf templates do) would only work on one
-- platform. Instead:
--   - at run time the whole list is set at once with set_property_native and a
--     Lua array: no separator at all, and a single change for the renderer;
--   - the .conf uses `glsl-shaders-clr` followed by one `glsl-shaders-append`
--     per file (`-append` takes a single item and never splits it), so the
--     shaders are there from the first frame on any platform.
-- "Apagado" writes no glsl-shaders line at all: whatever mpv.conf says applies.
--
-- "Automático" (mode `auto`) picks a mode from the height of the video:
--   0 < h <= 576 -> C,  576 < h <= 810 -> B,  810 < h <= 1100 -> A+A,
--   h > 1100, no video, a still image or cover art, or a height not known
--   yet -> no Anime4K shaders,
-- at the saved quality. The height is only known once a file is open, so the
-- .conf cannot hold the shaders: for `auto` it writes no glsl-shaders line at
-- all (like "Apagado") and only saves `mode=auto`, never the mode it picked.
-- The script sets the list at run time instead: on every file-loaded and
-- whenever `height` or `video-params/h` changes, it works out the mode again
-- and sets that list with set_property_native (nothing is set when the list is
-- already the right one). "No shaders" puts back mpv.conf's own list, as
-- "Apagado" does. This is the robust way round: a stale or hand-edited
-- hikari-upscale.conf can never leave the wrong chain on for a file, and an
-- unknown height (audio, images still loading) simply waits for the next change.
--
-- The shader lists are the ones of Anime4K's official mpv templates
-- (md/Template/GLSL_*_High-end and _Low-end, input.conf, Ctrl+1..6), in the
-- same order: Alta = High-end (HQ), Rápida = Low-end (Fast).
--
-- On battery (battery=yes|no in script-opts/hikari-upscale.conf, yes by
-- default): while a laptop runs on battery and Anime4K shaders are on, the
-- lighter version of the same mode runs instead, to use less power: quality
-- Fast instead of High, and the single mode instead of a doubled one (A+A ->
-- A, B+B -> B, C+A -> C; for "Automático", the mode it picked). Plugged in
-- again, the chosen one comes back. It is only what runs: the menu still marks
-- the choice, a pick made on battery is saved as picked, and
-- ~~/hikari-upscale.conf never holds the lighter one. The menu shows a line
-- while it is lighter, and a short OSD message says when it changes (only when
-- the shaders really change: Mode A Fast has nothing lighter).
--   - Linux: /sys/class/power_supply, read directly (no subprocess). A
--     battery of the system (not `scope=Device`, a mouse or a gamepad):
--     a `Mains` or `USB` supply online (a USB-C charger) means plugged in;
--     otherwise `Discharging` means on battery and Charging, Full or Not
--     charging plugged in.
--   - macOS: `/usr/bin/pmset -g batt` ('Battery Power' or 'AC Power'; no
--     InternalBattery line: no battery).
--   - Windows: Win32_Battery's BatteryStatus through Windows PowerShell, by
--     absolute path under %SystemRoot%\System32 (as hikari-update.lua), with
--     -NoProfile -NonInteractive, and a 10 s limit on the WMI query. Starting
--     it takes about a second, so it is always an asynchronous subprocess:
--     playback never waits for it.
--   - When: soon after a mode with shaders comes on (and on each file-loaded),
--     then every 60 s on battery and every 180 s plugged in, while shaders are
--     on and a file is open; not at all while there are none (Off, or
--     "Automático" on a tall video) or mpv is idle. A reading older than 120 s
--     counts as "not known", so shaders that come on after a pause in the
--     checks start with the chosen quality, not with an old "on battery"; on
--     Linux the battery is read again right then (it is cheap). A computer
--     without a battery, another system, a check that cannot run, or 3
--     readings in a row that say nothing stop the checks for the session (and
--     put the chosen quality back); nothing is shown, only a verbose or debug
--     log line.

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

-- Off (enabled=no in script-opts/hikari-upscale.conf): nothing loaded, nothing
-- registered (see the header). battery: lighter shaders on battery.
local switch = {enabled = true, battery = true}
options.read_options(switch, 'hikari-upscale')
if not switch.enabled then
	if HIKARI_UPSCALE_TEST then return {disabled = true} end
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

local script_name = mp.get_script_name()

local PERSIST_PATH = '~~/hikari-upscale.conf'
local SHADER_DIR = '~~/shaders'
local MENU_TYPE = 'hikari-upscale'
-- uosc shows the controls-bar button only while this is true (see uosc.conf).
local AVAILABLE_PROP = 'user-data/hikari_upscale/available'

-- `short` is how Anime4K names the mode (and how "Automático" names the mode
-- it picked); `like`, for the doubled modes, the mode they sharpen. Names and
-- hints come from hikari-i18n (upscale_mode_*, upscale_hint_*), short
-- descriptions after Anime4K's GLSL_Instructions_Advanced.md ("Modes").
local MODES = {
	{id = 'off'},
	{id = 'auto'},
	{id = 'a', short = 'A'},
	{id = 'b', short = 'B'},
	{id = 'c', short = 'C'},
	{id = 'aa', short = 'A+A', like = 'A'},
	{id = 'bb', short = 'B+B', like = 'B'},
	{id = 'ca', short = 'C+A', like = 'C'},
}

-- What "Automático" picks: the first rule whose `max` the height does not
-- exceed. Taller videos get no shaders.
local AUTO_RULES = {
	{max = 576, mode = 'c'},
	{max = 810, mode = 'b'},
	{max = 1100, mode = 'aa'},
}

-- Texts: upscale_quality_<id>, its _hint and its _osd in hikari-i18n.
local QUALITIES = {
	{id = 'hq'},
	{id = 'fast'},
}

local DEFAULTS = {mode = 'off', quality = 'fast'}

-- On battery: the mode that runs instead of a doubled one (any quality runs
-- as Fast). The others have nothing lighter.
local LIGHTER = {aa = 'a', bb = 'b', ca = 'c'}
local LIGHT_QUALITY = 'fast'

-- Shader file names (in ~~/shaders/) per quality and mode, in the order mpv runs them.
local CHAINS = {
	hq = {
		a = {'Anime4K_Clamp_Highlights.glsl', 'Anime4K_Restore_CNN_VL.glsl', 'Anime4K_Upscale_CNN_x2_VL.glsl',
			'Anime4K_AutoDownscalePre_x2.glsl', 'Anime4K_AutoDownscalePre_x4.glsl', 'Anime4K_Upscale_CNN_x2_M.glsl'},
		b = {'Anime4K_Clamp_Highlights.glsl', 'Anime4K_Restore_CNN_Soft_VL.glsl', 'Anime4K_Upscale_CNN_x2_VL.glsl',
			'Anime4K_AutoDownscalePre_x2.glsl', 'Anime4K_AutoDownscalePre_x4.glsl', 'Anime4K_Upscale_CNN_x2_M.glsl'},
		c = {'Anime4K_Clamp_Highlights.glsl', 'Anime4K_Upscale_Denoise_CNN_x2_VL.glsl',
			'Anime4K_AutoDownscalePre_x2.glsl', 'Anime4K_AutoDownscalePre_x4.glsl', 'Anime4K_Upscale_CNN_x2_M.glsl'},
		aa = {'Anime4K_Clamp_Highlights.glsl', 'Anime4K_Restore_CNN_VL.glsl', 'Anime4K_Upscale_CNN_x2_VL.glsl',
			'Anime4K_Restore_CNN_M.glsl', 'Anime4K_AutoDownscalePre_x2.glsl', 'Anime4K_AutoDownscalePre_x4.glsl',
			'Anime4K_Upscale_CNN_x2_M.glsl'},
		bb = {'Anime4K_Clamp_Highlights.glsl', 'Anime4K_Restore_CNN_Soft_VL.glsl', 'Anime4K_Upscale_CNN_x2_VL.glsl',
			'Anime4K_AutoDownscalePre_x2.glsl', 'Anime4K_AutoDownscalePre_x4.glsl', 'Anime4K_Restore_CNN_Soft_M.glsl',
			'Anime4K_Upscale_CNN_x2_M.glsl'},
		ca = {'Anime4K_Clamp_Highlights.glsl', 'Anime4K_Upscale_Denoise_CNN_x2_VL.glsl',
			'Anime4K_AutoDownscalePre_x2.glsl', 'Anime4K_AutoDownscalePre_x4.glsl', 'Anime4K_Restore_CNN_M.glsl',
			'Anime4K_Upscale_CNN_x2_M.glsl'},
	},
	fast = {
		a = {'Anime4K_Clamp_Highlights.glsl', 'Anime4K_Restore_CNN_M.glsl', 'Anime4K_Upscale_CNN_x2_M.glsl',
			'Anime4K_AutoDownscalePre_x2.glsl', 'Anime4K_AutoDownscalePre_x4.glsl', 'Anime4K_Upscale_CNN_x2_S.glsl'},
		b = {'Anime4K_Clamp_Highlights.glsl', 'Anime4K_Restore_CNN_Soft_M.glsl', 'Anime4K_Upscale_CNN_x2_M.glsl',
			'Anime4K_AutoDownscalePre_x2.glsl', 'Anime4K_AutoDownscalePre_x4.glsl', 'Anime4K_Upscale_CNN_x2_S.glsl'},
		c = {'Anime4K_Clamp_Highlights.glsl', 'Anime4K_Upscale_Denoise_CNN_x2_M.glsl',
			'Anime4K_AutoDownscalePre_x2.glsl', 'Anime4K_AutoDownscalePre_x4.glsl', 'Anime4K_Upscale_CNN_x2_S.glsl'},
		aa = {'Anime4K_Clamp_Highlights.glsl', 'Anime4K_Restore_CNN_M.glsl', 'Anime4K_Upscale_CNN_x2_M.glsl',
			'Anime4K_Restore_CNN_S.glsl', 'Anime4K_AutoDownscalePre_x2.glsl', 'Anime4K_AutoDownscalePre_x4.glsl',
			'Anime4K_Upscale_CNN_x2_S.glsl'},
		bb = {'Anime4K_Clamp_Highlights.glsl', 'Anime4K_Restore_CNN_Soft_M.glsl', 'Anime4K_Upscale_CNN_x2_M.glsl',
			'Anime4K_AutoDownscalePre_x2.glsl', 'Anime4K_AutoDownscalePre_x4.glsl', 'Anime4K_Restore_CNN_Soft_S.glsl',
			'Anime4K_Upscale_CNN_x2_S.glsl'},
		ca = {'Anime4K_Clamp_Highlights.glsl', 'Anime4K_Upscale_Denoise_CNN_x2_M.glsl',
			'Anime4K_AutoDownscalePre_x2.glsl', 'Anime4K_AutoDownscalePre_x4.glsl', 'Anime4K_Restore_CNN_S.glsl',
			'Anime4K_Upscale_CNN_x2_S.glsl'},
	},
}

-- Menu and OSD texts of a mode or a quality, in the current language.
local function mode_name(mode)
	if mode.short then return i18n.t('upscale_mode_named', {name = mode.short}) end
	return i18n.t('upscale_mode_' .. mode.id)
end
local function mode_hint(mode)
	if mode.like then return i18n.t('upscale_hint_double', {mode = mode.like}) end
	return i18n.t('upscale_hint_' .. mode.id)
end
local function quality_name(quality) return i18n.t('upscale_quality_' .. quality.id) end
local function quality_hint(quality) return i18n.t('upscale_quality_' .. quality.id .. '_hint') end
local function quality_osd(quality) return i18n.t('upscale_quality_' .. quality.id .. '_osd') end

local function index_by_id(list)
	local t = {}
	for _, item in ipairs(list) do t[item.id] = item end
	return t
end
local mode_by_id, quality_by_id = index_by_id(MODES), index_by_id(QUALITIES)

local function is_valid_id(id) return type(id) == 'string' and id:match('^[a-z0-9_-]+$') ~= nil end
local function is_shader_name(name) return type(name) == 'string' and name:match('^Anime4K_[%w_]+%.glsl$') ~= nil end

-- Every file any mode uses, once each, sorted: what "installed" means.
local function required_shaders()
	local seen, list = {}, {}
	for _, quality in ipairs(QUALITIES) do
		for _, mode in ipairs(MODES) do
			for _, name in ipairs(CHAINS[quality.id][mode.id] or {}) do
				if not seen[name] then seen[name] = true; list[#list + 1] = name end
			end
		end
	end
	table.sort(list)
	return list
end

-- The mode "Automático" picks for a video of that height, nil for none.
local function auto_mode_for(height)
	if type(height) ~= 'number' or height <= 0 then return nil end
	for _, rule in ipairs(AUTO_RULES) do
		if height <= rule.max then return mode_by_id[rule.mode] end
	end
	return nil
end

-- Height of the current video, nil when there is none or it is not known yet.
-- A still image or cover art (an audio file's album art) is not a video:
-- "Automático" leaves it without shaders.
local function video_height()
	if mp.get_property_native('current-tracks/video/image') == true
		or mp.get_property_native('current-tracks/video/albumart') == true then
		return nil
	end
	for _, prop in ipairs({'height', 'video-params/h'}) do
		local h = mp.get_property_native(prop)
		if type(h) == 'number' and h > 0 then return h end
	end
	return nil
end

-- The `~~/shaders/...` paths of a mode at a quality: an empty list for "Apagado"
-- and "Automático" (neither has a fixed list), nil when the table is broken
-- (unknown ids or a bad file name).
local function chain_paths(mode, quality)
	if not mode or not quality then return nil end
	if mode.id == 'off' or mode.id == 'auto' then return {} end
	local names = CHAINS[quality.id] and CHAINS[quality.id][mode.id]
	if not names or #names == 0 then return nil end
	local paths = {}
	for _, name in ipairs(names) do
		if not is_shader_name(name) then
			msg.error('Bad shader name in mode ' .. tostring(mode.id) .. ': ' .. tostring(name))
			return nil
		end
		paths[#paths + 1] = SHADER_DIR .. '/' .. name
	end
	return paths
end

-- True when every shader the modes use is in ~~/shaders/.
local function shaders_installed()
	local dir = mp.command_native({'expand-path', SHADER_DIR})
	if type(dir) ~= 'string' or dir == '' then return false end
	for _, name in ipairs(required_shaders()) do
		local file = io.open(dir .. '/' .. name, 'rb')
		if not file then return false end
		file:close()
	end
	return true
end

local function persist_content(mode, quality)
	if not mode or not quality or not is_valid_id(script_name) or not is_valid_id(mode.id)
		or not is_valid_id(quality.id) then
		return nil
	end
	local paths = chain_paths(mode, quality)
	if not paths then return nil end
	local lines = {'# Generated by hikari-upscale.lua. Mode: ' .. mode.id .. ', quality: ' .. quality.id}
	if #paths > 0 then
		lines[#lines + 1] = 'glsl-shaders-clr'
		for _, path in ipairs(paths) do lines[#lines + 1] = 'glsl-shaders-append="' .. path .. '"' end
	end
	lines[#lines + 1] = 'script-opts-append=' .. script_name .. '-mode=' .. mode.id
	lines[#lines + 1] = 'script-opts-append=' .. script_name .. '-quality=' .. quality.id
	return table.concat(lines, '\n') .. '\n'
end

-- Writes a whole file or none (script-modules/hikari-files.lua).
local write_file_atomic = load_module('hikari-files').write_file_atomic

local function pick(by_id, id, what)
	if by_id[id] then return by_id[id] end
	msg.warn('Unknown upscale ' .. what .. ' "' .. tostring(id) .. '", using ' .. DEFAULTS[what])
	return by_id[DEFAULTS[what]]
end

local opts = {mode = DEFAULTS.mode, quality = DEFAULTS.quality}
options.read_options(opts, script_name)
-- `target`: the mode whose shaders are on (the one "Automático" picked, or the
-- fixed mode), nil when none are. `run_mode` and `run_quality`: what really
-- runs (the lighter one on battery); `lightened`: they differ from the choice.
local active = {mode = pick(mode_by_id, opts.mode, 'mode'), quality = pick(quality_by_id, opts.quality, 'quality')}
local installed = false
-- "Automático" already said it leaves a tall video without shaders.
local told_tall = false
-- Already said that it runs lighter on battery (since it last went back to
-- the chosen one): "Automático" does not say it again for every episode.
local told_battery = false

-- What "Apagado" (and "Automático" without a mode) puts back: the list mpv
-- had at start-up when the saved mode was "Apagado" or "Automático" (so the
-- .conf set nothing and this is mpv.conf's list), an empty list otherwise
-- (mpv.conf's list was cleared by the .conf).
local baseline = {}
local function capture_baseline()
	baseline = {}
	local current = mp.get_property_native('glsl-shaders')
	if type(current) ~= 'table' then return end
	for _, path in ipairs(current) do
		if type(path) ~= 'string' then baseline = {}; return end
		baseline[#baseline + 1] = path
	end
end

local function same_list(a, b)
	if type(a) ~= 'table' or type(b) ~= 'table' or #a ~= #b then return false end
	for i = 1, #a do if a[i] ~= b[i] then return false end end
	return true
end

-- Sets glsl-shaders to the list, unless it already is exactly that list (a
-- change makes mpv rebuild its shaders).
local function set_shaders(list)
	if same_list(mp.get_property_native('glsl-shaders'), list) then return end
	mp.set_property_native('glsl-shaders', list)
end

-- The mode whose shaders a choice turns on now: itself for a fixed mode, the
-- one picked from the height for "Automático", nil for none.
local function target_of(mode)
	if mode.id == 'off' then return nil end
	if mode.id == 'auto' then return auto_mode_for(video_height()) end
	return mode
end

-- On battery: what the last reading said (true: on battery) and when it was
-- taken (mp.get_time(), nil before the first one). A reading older than
-- POWER_STALE is not trusted: while nothing is checked (Off, a tall video
-- with "Automático", mpv idle) the laptop may have been plugged in.
local POWER_STALE = 120
local on_battery, power_read_at = false, nil

local function battery_now()
	return on_battery and power_read_at ~= nil and mp.get_time() - power_read_at <= POWER_STALE
end

-- What runs for a target at a quality: the lighter one on battery.
local function lightened(target, quality)
	if not target or not battery_now() then return target, quality end
	return mode_by_id[LIGHTER[target.id]] or target, quality_by_id[LIGHT_QUALITY]
end

-- Start or stop the battery checks, and read the battery at once where that
-- is cheap (defined with them, below).
local update_watch, read_power_now

local function apply(mode, quality)
	local paths = chain_paths(mode, quality)
	if not paths then return false end
	local target = target_of(mode)
	if target then read_power_now() end
	local run_mode, run_quality = lightened(target, quality)
	if target then
		local target_paths = chain_paths(run_mode, run_quality)
		if not target_paths then return false end
		set_shaders(target_paths)
	else
		set_shaders(baseline)
	end
	active.mode, active.quality, active.target = mode, quality, target
	active.run_mode, active.run_quality = run_mode, run_quality
	active.lightened = target ~= nil and (run_mode ~= target or run_quality ~= quality)
	update_watch()
	return true
end

local function save()
	local content = persist_content(active.mode, active.quality)
	local path = mp.command_native({'expand-path', PERSIST_PATH})
	local ok, err = false, 'invalid upscale settings'
	if content and path then ok, err = write_file_atomic(path, content) end
	if not ok then
		msg.warn('Could not save upscale settings to ' .. tostring(path) .. ': ' .. tostring(err))
		notify(i18n.t('upscale_save_failed'), 3, 'error')
	end
	return ok
end

-- "Automático" says what it picked and for which height: "Anime4K:
-- Automático (B, 720p)".
local function auto_detail()
	local height = video_height()
	if not height then return i18n.t('upscale_no_video') end
	local target = auto_mode_for(height)
	return (target and target.short or i18n.t('upscale_no_shaders')) .. ', ' .. math.floor(height) .. 'p'
end

local function osd_text(mode, quality)
	if mode.id == 'off' then return i18n.t('upscale_osd_off') end
	if mode.id == 'auto' then return 'Anime4K: ' .. mode_name(mode) .. ' (' .. auto_detail() .. ')' end
	return 'Anime4K: ' .. mode_name(mode) .. ' (' .. quality_osd(quality) .. ')'
end

-- What runs on battery: "Modo A, Rápido".
local function run_detail()
	return mode_name(active.run_mode) .. ', ' .. quality_osd(active.run_quality)
end

-- An OSD text with what runs on battery after it, when that is lighter.
local function with_battery(text)
	if not active.lightened then return text end
	told_battery = true
	return text .. ' · ' .. i18n.t('upscale_battery_menu', {detail = run_detail()})
end

-- Says once that it runs lighter on battery, when that came from a reading
-- taken as the shaders came on (start-up, a new video) rather than from a
-- change of power.
local function tell_battery_once()
	if not active.lightened or told_battery then return end
	told_battery = true
	notify(i18n.t('upscale_battery_on', {detail = run_detail()}), 3)
end

local function refresh_installed()
	installed = shaders_installed()
	mp.set_property_native(AVAILABLE_PROP, installed)
	return installed
end

local function menu_data()
	local items = {}
	if not installed then
		items[#items + 1] = {
			title = i18n.t('upscale_not_installed_menu'),
			selectable = false, muted = true, italic = true, align = 'center', separator = true,
		}
	end
	if installed and active.lightened then
		items[#items + 1] = {
			title = i18n.t('upscale_battery_menu', {detail = run_detail()}),
			selectable = false, muted = true, italic = true, align = 'center', separator = true,
		}
	end
	local function group(title, list, current, message, name_of, hint_of)
		if #items > 0 then items[#items].separator = true end
		items[#items + 1] = {title = title, selectable = false, muted = true, italic = true}
		for _, entry in ipairs(list) do
			local usable = installed or (message == 'set-mode' and entry.id == 'off')
			local hint = hint_of(entry)
			if entry.id == 'auto' and entry == current and installed then
				hint = i18n.t('upscale_auto_now', {detail = auto_detail()})
			end
			items[#items + 1] = {
				title = name_of(entry),
				hint = hint,
				active = entry == current,
				selectable = usable,
				muted = not usable or nil,
				value = {'script-message-to', script_name, message, entry.id},
			}
		end
	end
	group(i18n.t('upscale_group_mode'), MODES, active.mode, 'set-mode', mode_name, mode_hint)
	group(i18n.t('upscale_group_quality'), QUALITIES, active.quality, 'set-quality', quality_name, quality_hint)
	-- keep_open: picking an item doesn't close the menu; each pick sends
	-- update-menu to move the marks.
	return {type = MENU_TYPE, title = i18n.t('upscale_title'), keep_open = true, items = items}
end

local function open_menu()
	refresh_installed()
	menu.open(menu_data())
end

-- Ids come from outside (menu, input.conf), so they must match a table.
local function set_mode(id)
	local mode = mode_by_id[id]
	if not mode then
		msg.warn('Ignoring unknown upscale mode: ' .. (tostring(id):sub(1, 64):gsub('%c', '?')))
		return
	end
	if mode.id ~= 'off' and not refresh_installed() then
		notify(i18n.t('upscale_not_installed_osd'), 3, 'warn')
		return
	end
	if apply(mode, active.quality) then
		save()
		notify(with_battery(osd_text(mode, active.quality)), 2)
		if mode.id == 'auto' and not active.target and video_height() then told_tall = true end
		-- uosc only updates a menu of this type if it is still open.
		menu.update(menu_data())
	end
end

local function set_quality(id)
	local quality = quality_by_id[id]
	if not quality then
		msg.warn('Ignoring unknown upscale quality: ' .. (tostring(id):sub(1, 64):gsub('%c', '?')))
		return
	end
	if not refresh_installed() then
		notify(i18n.t('upscale_not_installed_osd'), 3, 'warn')
		return
	end
	if apply(active.mode, quality) then
		save()
		if active.mode.id == 'auto' then
			notify(with_battery('Anime4K: ' .. mode_name(active.mode) .. ' (' .. quality_osd(quality) .. ')'), 2)
		elseif active.mode.id ~= 'off' then
			notify(with_battery(osd_text(active.mode, quality)), 2)
		end
		menu.update(menu_data())
	end
end

-- "Automático": a new file, or a new height, may need another mode. Nothing
-- is saved: the .conf keeps `mode=auto`. The first video it leaves without
-- shaders (1440p, 4K) says so once per session, so Anime4K staying off on a
-- tall video does not look broken.
local function on_video_change()
	if active.mode.id ~= 'auto' or not installed then return end
	local was = active.lightened
	if not apply(active.mode, active.quality) then return end
	if not active.target and not told_tall and video_height() then
		told_tall = true
		notify(osd_text(active.mode, active.quality), 3)
	end
	tell_battery_once()
	-- The battery line of an open menu comes and goes with the mode picked.
	if active.lightened ~= was and menu.is_open(MENU_TYPE) then menu.update(menu_data()) end
end

-- ---------------------------------------------------------------------------
-- On battery (see the header)
-- ---------------------------------------------------------------------------

-- Seconds between checks, on battery and plugged in.
local POWER_INTERVAL = 60
local POWER_INTERVAL_PLUGGED = 180
-- Readings in a row that say nothing before the checks stop.
local POWER_UNKNOWN_MAX = 3
local POWER_SUPPLY_DIR = '/sys/class/power_supply'
local PMSET = '/usr/bin/pmset'
-- Prints `hikari-battery:<count>:<BatteryStatus,...>`. Exits with 1 when
-- Win32_Battery cannot be read: without the try, -Command would go on after
-- the error and print a count of 0, as if there were no battery. A WMI that
-- does not answer gives up after 10 s.
local WINDOWS_POWER_COMMAND = "try { $b = @(Get-CimInstance -ClassName Win32_Battery -OperationTimeoutSec 10 "
	.. "-ErrorAction Stop); 'hikari-battery:' + $b.Count + ':' + "
	.. "(($b | ForEach-Object { $_.BatteryStatus }) -join ',') } catch { exit 1 }"
-- Win32_Battery BatteryStatus: 1 discharging, 4 low, 5 critical (on battery);
-- 2 on AC, 3 fully charged, 6 to 9 charging (plugged in). Others say nothing.
local WINDOWS_ON_BATTERY = {[1] = true, [4] = true, [5] = true}
local WINDOWS_PLUGGED = {[2] = true, [3] = true, [6] = true, [7] = true, [8] = true, [9] = true}

local power_dir = POWER_SUPPLY_DIR
-- No battery, another system or a check that failed: no more checks.
local power_gone = not switch.battery
-- power_timer: the next check; power_checking: a check is running.
local power_timer, power_watching, power_checking, power_unknown = nil, false, false, 0

-- 'windows', 'darwin' or another name, from mpv when it says (as hikari-update.lua).
local function platform()
	local p = mp.get_property('platform')
	if type(p) == 'string' and p ~= '' then return p end
	if package.config:sub(1, 1) == '\\' then return 'windows' end
	local f = io.open('/System/Library/CoreServices/SystemVersion.plist', 'rb')
	if f then f:close(); return 'darwin' end
	return 'linux'
end

-- Windows: System32\WindowsPowerShell\v1.0\powershell.exe from a SystemRoot
-- that is a plain drive path (C:\Windows), nil otherwise or when it is not
-- there (as hikari-update.lua and hikari-aniskip.lua).
local function windows_powershell()
	local root = os.getenv('SystemRoot')
	if type(root) ~= 'string' then return nil end
	root = root:gsub('\\$', '')
	if not root:match('^%a:\\[^%c"/:*?<>|%%]+$') or root:match('\\\\') or root:match('\\$') then return nil end
	local powershell = root .. '\\System32\\WindowsPowerShell\\v1.0\\powershell.exe'
	local info = utils.file_info(powershell)
	if not info or not info.is_file then return nil end
	return powershell
end

-- The first line of a small sysfs file, trimmed; nil when it cannot be read.
local function read_value(path)
	local file = io.open(path, 'rb')
	if not file then return nil end
	local text = file:read(64)
	file:close()
	if type(text) ~= 'string' then return nil end
	return (text:match('^[^\r\n]*'):match('^%s*(.-)%s*$'))
end

-- Linux: 'battery', 'ac', 'none' (no battery of the system) or nil (cannot
-- tell) from a power_supply folder (see the header).
local function linux_power(root)
	local entries = utils.readdir(root)
	if type(entries) ~= 'table' then return 'none' end
	local batteries, discharging, charging, mains, plugged = 0, false, false, false, false
	for _, name in ipairs(entries) do
		if type(name) == 'string' and name:match('^[%w][%w._:-]*$') then
			local dir = root .. '/' .. name
			local kind = read_value(dir .. '/type')
			if kind == 'Battery' and read_value(dir .. '/scope') ~= 'Device' then
				batteries = batteries + 1
				local status = read_value(dir .. '/status')
				if status == 'Discharging' then
					discharging = true
				elseif status == 'Charging' or status == 'Full' or status == 'Not charging' then
					charging = true
				end
			elseif kind == 'Mains' or (kind and kind:match('^USB')) then
				if kind == 'Mains' then mains = true end
				if read_value(dir .. '/online') == '1' then plugged = true end
			end
		end
	end
	if batteries == 0 then return 'none' end
	if plugged then return 'ac' end
	if discharging then return 'battery' end
	if charging then return 'ac' end
	if mains then return 'battery' end
	return nil
end

-- macOS: the same from the output of `pmset -g batt`.
local function pmset_power(text)
	if type(text) ~= 'string' then return nil end
	if not text:find('InternalBattery', 1, true) then return 'none' end
	if text:find("'Battery Power'", 1, true) then return 'battery' end
	if text:find("'AC Power'", 1, true) then return 'ac' end
	return nil
end

-- Windows: the same from the output of WINDOWS_POWER_COMMAND.
local function windows_power(text)
	if type(text) ~= 'string' then return nil end
	local count, codes = text:match('hikari%-battery:(%d+):([%d,]*)')
	if not count then return nil end
	if tonumber(count) == 0 then return 'none' end
	local plugged, discharging = false, false
	for code in codes:gmatch('%d+') do
		code = tonumber(code)
		if WINDOWS_PLUGGED[code] then plugged = true elseif WINDOWS_ON_BATTERY[code] then discharging = true end
	end
	if plugged then return 'ac' end
	if discharging then return 'battery' end
	return nil
end

-- The subprocess that tells, and the function that reads its output; nil
-- when this system is not checked.
local function power_command(p)
	if p == 'windows' then
		local powershell = windows_powershell()
		if not powershell then return nil end
		return {powershell, '-NoProfile', '-NonInteractive', '-Command', WINDOWS_POWER_COMMAND}, windows_power
	end
	if p == 'darwin' then return {PMSET, '-g', 'batt'}, pmset_power end
	return nil
end

local function reads_sysfs()
	local p = platform()
	return p ~= 'windows' and p ~= 'darwin'
end

-- Shaders on and a file open: the battery matters.
local function watching()
	return not power_gone and installed and active.target ~= nil and mp.get_property_native('idle-active') ~= true
end

-- Keeps a reading: 'battery' or 'ac'.
local function record_power(state)
	power_unknown = 0
	on_battery, power_read_at = state == 'battery', mp.get_time()
end

-- Plugged in or not: runs the lighter or the chosen shaders and says so when
-- that changes them.
local function set_power(state)
	record_power(state)
	if not installed or active.mode.id == 'off' then return end
	local was = active.lightened
	if not apply(active.mode, active.quality) or active.lightened == was then return end
	told_battery = active.lightened
	if active.lightened then
		notify(i18n.t('upscale_battery_on', {detail = run_detail()}), 3)
	else
		notify(i18n.t('upscale_battery_off', {detail = run_detail()}), 3)
	end
	if menu.is_open(MENU_TYPE) then menu.update(menu_data()) end
end

local function kill_power_timer()
	if power_timer then power_timer:kill() end
	power_timer = nil
end

-- No battery, or no way to tell: stop checking, with the chosen shaders.
local function stop_power(why)
	msg.verbose('Battery: ' .. why .. ', not checking any more')
	power_gone = true
	kill_power_timer()
	power_watching = false
	set_power('ac')
end

local check_power

-- The next check in `delay` seconds (by default the interval for the last
-- reading), unless nothing is watched.
local function schedule_power(delay)
	kill_power_timer()
	if not watching() then return end
	power_timer = mp.add_timeout(delay or (battery_now() and POWER_INTERVAL or POWER_INTERVAL_PLUGGED), check_power)
end

local function on_power(state)
	power_checking = false
	if state == 'none' then return stop_power('no battery') end
	if state == 'battery' or state == 'ac' then
		msg.debug('Battery: ' .. state)
		set_power(state)
	else
		power_unknown = power_unknown + 1
		if power_unknown >= POWER_UNKNOWN_MAX then
			return stop_power('cannot tell ' .. power_unknown .. ' times in a row')
		end
		msg.debug('Battery: cannot tell')
	end
	schedule_power()
end

check_power = function()
	power_timer = nil
	if power_checking or not watching() then return end
	if reads_sysfs() then
		power_checking = true
		return on_power(linux_power(power_dir))
	end
	local p = platform()
	local args, parse = power_command(p)
	if not args then return stop_power('no command for ' .. tostring(p)) end
	power_checking = true
	mp.command_native_async({
		name = 'subprocess',
		args = args,
		playback_only = false,
		capture_stdout = true,
		capture_stderr = true,
		capture_size = 65536,
	}, function(success, result, err)
		if not success or type(result) ~= 'table' or result.status ~= 0 then
			power_checking = false
			local why = type(result) == 'table' and ('exit ' .. tostring(result.status)) or tostring(err)
			return stop_power(args[1] .. ' failed (' .. why .. ')')
		end
		on_power(parse(result.stdout))
	end)
end

-- Linux, when shaders come on while nothing was checked: the battery as it is
-- now, before they are set (a few small files). Only keeps the reading; the
-- caller applies it.
read_power_now = function()
	if power_gone or power_watching or power_checking or not reads_sysfs() then return end
	local state = linux_power(power_dir)
	if state == 'battery' or state == 'ac' then record_power(state) end
end

-- A check as soon as the script is idle (unless one is running: it plans the
-- next one when it ends).
local function check_soon()
	if power_checking or not watching() then return end
	schedule_power(0)
end

update_watch = function()
	if watching() then
		if power_watching then return end
		power_watching = true
		-- Just read (Linux, read_power_now): the next one after the interval.
		if power_read_at == mp.get_time() then schedule_power() else check_soon() end
	elseif power_watching then
		power_watching = false
		kill_power_timer()
	end
end

-- A new file: "Automático" may pick again, and the battery is checked.
local function on_file_loaded()
	on_video_change()
	check_soon()
end

mp.register_script_message('set-mode', set_mode)
mp.register_script_message('set-quality', set_quality)
mp.add_key_binding(nil, 'open-menu', open_menu)
-- Another language: an open upscale menu is redrawn in it.
i18n.on_change(function()
	if menu.is_open(MENU_TYPE) then menu.update(menu_data()) end
end)
mp.register_event('file-loaded', on_file_loaded)
mp.observe_property('height', 'native', on_video_change)
mp.observe_property('video-params/h', 'native', on_video_change)
mp.observe_property('current-tracks/video/image', 'native', on_video_change)
-- mpv idle (no file, uosc's start screen): no checks until a file opens.
mp.observe_property('idle-active', 'native', function() update_watch() end)

-- Start-up: the included .conf already set the shaders for the first frame.
-- Setting them again from the table only happens when they differ (the table
-- was edited), and never for "Apagado", so mpv.conf's own list stays untouched.
-- "Automático" starts like "Apagado" and picks a mode once a video is open.
-- Without the shader files, a saved mode is dropped for this session (mpv would
-- fail to load every shader) but stays saved for when they are back.
if active.mode.id == 'off' or active.mode.id == 'auto' then capture_baseline() end
refresh_installed()
if active.mode.id == 'auto' then
	if installed then
		apply(active.mode, active.quality)
	else
		msg.warn('Anime4K shaders not found in ' .. SHADER_DIR .. ': upscaling is off')
	end
elseif active.mode.id ~= 'off' then
	if installed then
		apply(active.mode, active.quality)
	else
		msg.warn('Anime4K shaders not found in ' .. SHADER_DIR .. ': upscaling is off')
		set_shaders({})
	end
end
-- Linux reads the battery as the shaders are set: say so if they are lighter.
tell_battery_once()

if HIKARI_UPSCALE_TEST then
	return {
		MODES = MODES, QUALITIES = QUALITIES, CHAINS = CHAINS, DEFAULTS = DEFAULTS, AUTO_RULES = AUTO_RULES,
		auto_mode_for = auto_mode_for, mode_name = mode_name, mode_hint = mode_hint, video_height = video_height, on_video_change = on_video_change,
		mode_by_id = mode_by_id, quality_by_id = quality_by_id,
		required_shaders = required_shaders, chain_paths = chain_paths,
		shaders_installed = shaders_installed, persist_content = persist_content,
		write_file_atomic = write_file_atomic, apply = apply, osd_text = osd_text,
		set_mode = set_mode, set_quality = set_quality, menu_data = menu_data, open_menu = open_menu,
		is_valid_id = is_valid_id, is_shader_name = is_shader_name,
		get_active = function() return active end,
		get_baseline = function() return baseline end,
		is_installed = function() return installed end,
		LIGHTER = LIGHTER, lightened = lightened, linux_power = linux_power, pmset_power = pmset_power,
		windows_power = windows_power, power_command = power_command, set_power = set_power,
		check_power = check_power, platform = platform, WINDOWS_POWER_COMMAND = WINDOWS_POWER_COMMAND,
		set_power_dir = function(dir) power_dir = dir end,
		get_power = function()
			return {on_battery = on_battery, battery_now = battery_now(), read_at = power_read_at, gone = power_gone,
				watching = power_watching, checking = power_checking}
		end,
	}
end
