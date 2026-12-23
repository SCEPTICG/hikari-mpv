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
--   run time) wins over the file, as always. If an option is in the file twice,
--   the line without spaces wins.
-- - mpv's own warning for the line ("unknown key ..., ignoring") cannot be
--   avoided; a line of ours after it says that it was read.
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

-- One line of the file: the option and its value when mpv cannot use the line
-- for its spaces, or nil.
local function spaced(opts, line)
	line = line:gsub('\r$', '')
	local left, right = line:match('^([^=]*)=(.*)$')
	if not left then return nil end
	local key = trim(left)
	local default = opts[key]
	if default == nil then return nil end -- comments too: no option starts with #
	local spaces = left ~= key
	if not spaces and type(default) ~= 'boolean' then return nil end
	if not spaces and (right == 'yes' or right == 'no') then return nil end
	return key, convert(default, right)
end

function M.read_options(opts, id, on_update)
	local name = 'script-opts/' .. id .. '.conf'
	local path = mp.find_config_file(name)
	local file = path and io.open(path, 'r')
	local notes = {}
	if file then
		local number = 0
		for line in file:lines() do
			number = number + 1
			local key, value = spaced(opts, line)
			if key and value ~= nil then
				opts[key] = value
				notes[#notes + 1] = name .. ':' .. number .. ': "' .. key .. '" read, without the spaces'
			end
		end
		file:close()
	end
	require('mp.options').read_options(opts, id, on_update)
	for _, note in ipairs(notes) do require('mp.msg').info(note) end
end

return M
