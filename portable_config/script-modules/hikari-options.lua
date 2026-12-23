-- hikari-options: mpv's read_options, which also takes spaces around the `=`.
-- A module, not a script: every hikari script with a file in script-opts loads
-- it instead of mp.options.
--
-- Usage, as mpv's:
--   options.read_options(opts, 'hikari-skip', on_update)
--
-- Decisions:
-- - mpv takes `intros = no` for an option called "intros ", warns in the log
--   and leaves the default. Many people write their options that way (GitHub
--   issue #5), and few look at the log.
-- - mpv's reader still does the work. This one only looks for the lines mpv
--   cannot use and puts their values in `opts` before calling it, as if they
--   were the defaults: so script-opts (mpv.conf, the command line, a change at
--   run time) wins over the file, as always.
-- - An option twice in the file: the last line wins, with spaces or without, as
--   mpv does with its own. The files come with `enabled=yes`, and an
--   `enabled = no` added below it has to turn the script off. mpv's reader has
--   taken the line without spaces by then, so the value is set again after it,
--   unless script-opts has the option.
-- - Changes at run time: mpv's observer starts from the lines mpv could read, so
--   with a line it could not, ours takes its place, with the same rules: an
--   option is only touched when what the file and script-opts say of it changes,
--   never for a change the script made itself (a choice in a menu).
-- - mpv's own warning for the line ("unknown key ..., ignoring") cannot be
--   avoided; a line of ours after it says that it was read, only when its value
--   is the one that counts.
-- - Text right after the `=` is left to mpv, spaces included: in
--   `extra_openings= theme$` the space is part of the pattern, and it worked
--   that way before. With a space before the `=` too, the ones after it are
--   layout. Spaces at the end of a text are kept, as mpv does.

local M = {}

local function trim(text)
	return (text:gsub('^[ \t]+', ''):gsub('[ \t]+$', ''))
end

-- `text` as the type of `default`, or nil when it is not one.
local function convert(default, text)
	if type(default) == 'boolean' then
		text = trim(text)
		if text == 'yes' then return true end
		if text == 'no' then return false end
		return nil
	end
	if type(default) == 'number' then return tonumber(trim(text)) end
	return (text:gsub('^[ \t]+', ''))
end

-- One line of the file: the option, its value and whether mpv cannot use the
-- line for its spaces; nil for a line that sets nothing.
local function parse(opts, line)
	line = line:gsub('\r$', '')
	local left, right = line:match('^([^=]*)=(.*)$')
	if not left then return nil end
	local key = trim(left)
	local default = opts[key]
	if default == nil then return nil end -- comments too: no option starts with #
	local value = convert(default, right)
	if value == nil then return nil end
	local spaces = left ~= key or (type(default) == 'boolean' and right ~= 'yes' and right ~= 'no')
	if not spaces and type(default) == 'string' then value = right end
	return key, value, spaces
end

-- The value script-opts gives to an option, with mpv's own rules (to the
-- letter), or nil when it gives none that mpv takes.
local function given(default, text)
	if type(text) ~= 'string' then return nil end
	if type(default) == 'boolean' then
		if text == 'yes' then return true end
		if text == 'no' then return false end
		return nil
	end
	if type(default) == 'number' then return tonumber(text) end
	return text
end

function M.read_options(opts, id, on_update)
	local name = 'script-opts/' .. id .. '.conf'
	local path = mp.find_config_file(name)
	local file = path and io.open(path, 'r')
	-- What the file says of each option, or else its default.
	local base = {}
	for key, value in pairs(opts) do base[key] = value end
	-- The options whose last line has spaces: name -> line number.
	local spaced = {}
	if file then
		local number = 0
		for line in file:lines() do
			number = number + 1
			local key, value, spaces = parse(opts, line)
			if key then
				base[key] = value
				spaced[key] = spaces and number or nil
			end
		end
		file:close()
	end
	if next(spaced) == nil then return require('mp.options').read_options(opts, id, on_update) end

	for key in pairs(spaced) do opts[key] = base[key] end
	require('mp.options').read_options(opts, id)
	local function from_script_opts(script_opts, key)
		if type(script_opts) ~= 'table' then return nil end
		return given(base[key], script_opts[id .. '-' .. key])
	end
	local script_opts = mp.get_property_native('options/script-opts')
	local used = {}
	for key, number in pairs(spaced) do
		if from_script_opts(script_opts, key) == nil then
			opts[key] = base[key]
			used[#used + 1] = {key = key, number = number}
		end
	end
	if on_update then
		local known = {}
		for key in pairs(base) do known[key] = opts[key] end
		mp.observe_property('options/script-opts', 'native', function(_, now)
			local changed = {}
			for key in pairs(base) do
				local value = from_script_opts(now, key)
				if value == nil then value = base[key] end
				if known[key] ~= value then
					known[key], opts[key], changed[key] = value, value, true
				end
			end
			if next(changed) ~= nil then on_update(changed) end
		end)
	end
	table.sort(used, function(a, b) return a.number < b.number end)
	for _, line in ipairs(used) do
		require('mp.msg').info(name .. ':' .. line.number .. ': "' .. line.key .. '" read, without the spaces')
	end
end

return M
