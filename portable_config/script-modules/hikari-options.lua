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
--   unless script-opts has the option; and the same at each change at run time,
--   as mpv compares those with the value of its own line.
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
	-- The options whose last line has spaces: name -> {value, line number}.
	local last = {}
	if file then
		local number = 0
		for line in file:lines() do
			number = number + 1
			local key, value, spaces = parse(opts, line)
			if key then last[key] = spaces and {value = value, number = number} or nil end
		end
		file:close()
	end
	for key, found in pairs(last) do opts[key] = found.value end
	require('mp.options').read_options(opts, id, on_update)
	if next(last) == nil then return end

	-- Sets what each of those options has to be: script-opts, or else its last
	-- line. Returns the ones that changed and the ones that come from the file.
	local function settle(script_opts)
		local changed, used = {}, {}
		for key, found in pairs(last) do
			local value
			if type(script_opts) == 'table' then value = given(found.value, script_opts[id .. '-' .. key]) end
			if value == nil then
				value = found.value
				used[#used + 1] = {key = key, number = found.number}
			end
			if opts[key] ~= value then
				opts[key] = value
				changed[key] = true
			end
		end
		return changed, used
	end

	local _, used = settle(mp.get_property_native('options/script-opts'))
	-- After mpv's own observer, which was added first.
	if on_update then
		mp.observe_property('options/script-opts', 'native', function(_, script_opts)
			local changed = settle(script_opts)
			if next(changed) ~= nil then on_update(changed) end
		end)
	end
	table.sort(used, function(a, b) return a.number < b.number end)
	for _, line in ipairs(used) do
		require('mp.msg').info(name .. ':' .. line.number .. ': "' .. line.key .. '" read, without the spaces')
	end
end

return M
