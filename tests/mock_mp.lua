-- Minimal stand-in for mpv's Lua API, enough to load the hikari scripts outside mpv.
local M = {}

M.commands = {}      -- every mp.commandv call, as an array of arguments
M.osd = {}           -- mp.osd_message texts
M.logs = {warn = {}, error = {}, info = {}}
M.bindings = {}      -- name -> function
M.keys = {}          -- name -> key
M.messages = {}      -- script-message name -> function
M.script_opts = {}   -- what mp.options.read_options will see
M.expand = {}        -- path -> expanded path
M.props = {}         -- property name -> value
M.events = {}        -- event name -> function
M.backups = {}       -- option name -> value saved by file-local-options/<name>
M.observers = {}     -- property name -> array of callbacks (mp.observe_property)
M.overlays = {}      -- every mp.create_osd_overlay object, in creation order
M.sections = {}      -- input section name -> {bindings, flags, enabled, enable_flags}
M.clock = 0          -- what mp.get_time returns; move it with M.advance
M.timers = {}        -- pending mp.add_timeout timers
M.periodic = {}      -- every mp.add_periodic_timer timer (fired by M.advance)
M.native_sets = {}   -- every mp.set_property_native call, as {name, value}
M.async = {}         -- pending mp.command_native_async calls, as {cmd, cb, id}; see M.finish_async
M.aborted = {}       -- ids given to mp.abort_async_command, in order
M.set_fails = {}     -- property name -> true: mp.set_property fails for it
M.files = {}        -- path -> mp.utils.file_info answer (nil: the file does not exist)
M.dirs = {}         -- dir -> mp.utils.readdir answer (nil: cannot be read)
M.config_files = {} -- name -> path that mp.find_config_file returns (nil: not found)
M.sets = {}         -- every mp.set_property call, as {name, value}
M.hooks = {}        -- hook name -> {priority = n, fn = function} (mp.add_hook)
-- Tracks, for the tests that need mpv's track selection: when M.tracks is a
-- list (the track-list entries, as get_property_native gives them), the
-- `aid`/`sid` properties and options behave as in mpv: setting `aid` (or
-- `file-local-options/aid`) to a track id sets the option `options/aid` to
-- it and plays that track, `no` plays none, and `auto` lets M.pick(property)
-- choose (mpv's own choice; false for none). The file-local form is put back
-- by M.end_file().
M.tracks = nil
M.pick = nil
-- Choice options whose choices include yes and no: like mpv, set_property
-- stores those two as flags, so get_property_native gives true/false.
M.flag_choices = {['subs-with-matching-audio'] = true}
-- Whether uosc is loaded: when false, `script-message-to uosc ...` fails as in
-- mpv (mp.commandv returns nil) and hikari-menu falls back to mp.input.
M.uosc = true
-- Whether a script called suji is loaded: when false (the default), `script-message-to
-- suji ...` fails as for uosc. suji's own user-data/suji/enabled is a property the
-- tests set (M.props or M.set), as suji would: true while it is turned on.
M.suji = false
-- mp.input (mpv 0.39+): missing unless a test calls M.enable_input(). Then a
-- small console stands in for console.lua: select() and terminate() only queue
-- what the console would do, M.console() does it, and M.choose(i) and
-- M.escape() act as the user on the menu on screen. As in mpv 0.39, a select
-- while the console is open is ignored, events go to the handler registered
-- last, and `closed` unregisters it.
M.selects = {}       -- every mp.input.select table, in order
M.on_screen = nil    -- the select table the console shows
M.terminates = 0     -- input.terminate calls
local console_queue, input_handler = {}, nil

local function json_string(s)
	return '"' .. s:gsub('[%c"\\]', function(c)
		local map = {['"'] = '\\"', ['\\'] = '\\\\', ['\n'] = '\\n', ['\t'] = '\\t', ['\r'] = '\\r'}
		return map[c] or string.format('\\u%04x', c:byte())
	end) .. '"'
end

-- Tiny JSON encoder: sequential tables become arrays, others objects with sorted keys.
local function format_json(value)
	local t = type(value)
	if t == 'string' then return json_string(value)
	elseif t == 'number' or t == 'boolean' then return tostring(value)
	elseif t == 'nil' then return 'null'
	elseif t == 'table' then
		local out = {}
		if #value > 0 then
			for _, v in ipairs(value) do out[#out + 1] = format_json(v) end
			return '[' .. table.concat(out, ',') .. ']'
		end
		local keys = {}
		for k in pairs(value) do keys[#keys + 1] = k end
		table.sort(keys)
		for _, k in ipairs(keys) do out[#out + 1] = json_string(k) .. ':' .. format_json(value[k]) end
		return '{' .. table.concat(out, ',') .. '}'
	end
	error('cannot encode ' .. t)
end

-- JSON decoder with mpv's utils.parse_json contract: the value, or nil and an
-- error. Strict like mpv's: no trailing garbage, no comments, no single
-- quotes. null inside arrays and objects leaves a hole (nil), as in mpv.
local function parse_json(text)
	if type(text) ~= 'string' then return nil, 'not a string' end
	local pos = 1
	local function fail(what) error({json = what .. ' at ' .. pos}, 0) end
	local function skip() pos = text:find('[^ \t\r\n]', pos) or #text + 1 end
	local value
	local function str()
		pos = pos + 1
		local out = {}
		while true do
			local c = text:sub(pos, pos)
			if c == '' then fail('unterminated string') end
			if c == '"' then pos = pos + 1 break end
			if c:byte() < 32 then fail('control character in string') end
			if c == '\\' then
				local e = text:sub(pos + 1, pos + 1)
				local map = {['"'] = '"', ['\\'] = '\\', ['/'] = '/', b = '\b', f = '\f', n = '\n', r = '\r', t = '\t'}
				if map[e] then
					out[#out + 1] = map[e]
					pos = pos + 2
				elseif e == 'u' then
					local hex = text:sub(pos + 2, pos + 5)
					if not hex:match('^%x%x%x%x$') then fail('bad \\u escape') end
					local code = tonumber(hex, 16)
					pos = pos + 6
					if code >= 0xD800 and code <= 0xDBFF and text:sub(pos, pos + 1) == '\\u' then
						local low = tonumber(text:sub(pos + 2, pos + 5), 16)
						if low and low >= 0xDC00 and low <= 0xDFFF then
							code = 0x10000 + (code - 0xD800) * 0x400 + (low - 0xDC00)
							pos = pos + 6
						end
					end
					if code < 0x80 then out[#out + 1] = string.char(code)
					elseif code < 0x800 then out[#out + 1] = string.char(0xC0 + math.floor(code / 64), 0x80 + code % 64)
					elseif code < 0x10000 then
						out[#out + 1] = string.char(0xE0 + math.floor(code / 4096), 0x80 + math.floor(code / 64) % 64, 0x80 + code % 64)
					else
						out[#out + 1] = string.char(0xF0 + math.floor(code / 262144), 0x80 + math.floor(code / 4096) % 64,
							0x80 + math.floor(code / 64) % 64, 0x80 + code % 64)
					end
				else
					fail('bad escape')
				end
			else
				out[#out + 1] = c
				pos = pos + 1
			end
		end
		return table.concat(out)
	end
	value = function()
		skip()
		local c = text:sub(pos, pos)
		if c == '{' then
			pos = pos + 1
			local obj = {}
			skip()
			if text:sub(pos, pos) == '}' then pos = pos + 1 return obj end
			while true do
				skip()
				if text:sub(pos, pos) ~= '"' then fail('expected key') end
				local key = str()
				skip()
				if text:sub(pos, pos) ~= ':' then fail('expected :') end
				pos = pos + 1
				obj[key] = value()
				skip()
				local d = text:sub(pos, pos)
				pos = pos + 1
				if d == '}' then return obj end
				if d ~= ',' then fail('expected , or }') end
			end
		elseif c == '[' then
			pos = pos + 1
			local arr, n = {}, 0
			skip()
			if text:sub(pos, pos) == ']' then pos = pos + 1 return arr end
			while true do
				n = n + 1
				arr[n] = value()
				skip()
				local d = text:sub(pos, pos)
				pos = pos + 1
				if d == ']' then return arr end
				if d ~= ',' then fail('expected , or ]') end
			end
		elseif c == '"' then
			return str()
		elseif text:sub(pos, pos + 3) == 'true' then pos = pos + 4 return true
		elseif text:sub(pos, pos + 4) == 'false' then pos = pos + 5 return false
		elseif text:sub(pos, pos + 3) == 'null' then pos = pos + 4 return nil
		end
		local num = text:match('^-?%d+%.?%d*[eE]?[-+]?%d*', pos)
		if not num or num == '' or not tonumber(num) then fail('unexpected character') end
		pos = pos + #num
		return tonumber(num)
	end
	local ok, result = pcall(function()
		local v = value()
		skip()
		if pos <= #text then fail('trailing characters') end
		return v
	end)
	if not ok then
		if type(result) == 'table' then return nil, result.json end
		error(result, 0)
	end
	return result
end

local function console_event(kind, ...)
	local t = input_handler
	if t and t[kind] then t[kind](...) end
	if kind == 'closed' then input_handler = nil end
end

local input_mock = {
	select = function(t)
		table.insert(M.selects, t)
		input_handler = t
		table.insert(console_queue, function()
			if M.on_screen then return end
			M.on_screen = t
			console_event('opened')
		end)
	end,
	terminate = function()
		M.terminates = M.terminates + 1
		table.insert(console_queue, function()
			if not M.on_screen then return end
			M.on_screen = nil
			console_event('closed')
		end)
	end,
}

function M.enable_input() package.loaded['mp.input'] = input_mock end

-- Lets the console answer what the script asked for (open, close), in order.
function M.console()
	while #console_queue > 0 do table.remove(console_queue, 1)() end
end

-- The user picks line `index` of the menu on screen: submit, then the console closes.
function M.choose(index)
	assert(M.on_screen, 'no menu on screen')
	M.on_screen = nil
	console_event('submit', index)
	console_event('closed')
end

-- The user presses Esc on the menu on screen.
function M.escape()
	assert(M.on_screen, 'no menu on screen')
	M.on_screen = nil
	console_event('closed')
end

function M.install(script_name)
	M.commands, M.osd = {}, {}
	M.logs = {warn = {}, error = {}, info = {}}
	M.bindings, M.messages, M.keys = {}, {}, {}
	M.props, M.events, M.backups = {}, {}, {}
	M.observers, M.overlays, M.sections = {}, {}, {}
	M.clock, M.timers, M.periodic = 0, {}, {}
	M.native_sets = {}
	M.async, M.set_fails, M.files, M.dirs = {}, {}, {}, {}
	M.aborted, M.async_ids = {}, 0
	M.config_files = {}
	M.sets = {}
	M.hooks = {}
	M.tracks, M.pick = nil, nil
	M.uosc = true
	M.suji = false
	M.selects, M.on_screen, M.terminates = {}, nil, 0
	console_queue, input_handler = {}, nil
	package.loaded['mp.input'] = nil
	-- The shared texts module is per script in mpv (one Lua state each): load it
	-- again for every script the tests load, from the repository.
	package.loaded['hikari-i18n'] = nil
	package.loaded['hikari-aniskip'] = nil
	package.loaded['hikari-chapters'] = nil
	package.loaded['hikari-release'] = nil
	package.loaded['hikari-menu'] = nil
	package.loaded['hikari-links'] = nil
	package.loaded['hikari-notice'] = nil
	M.expand['~~/script-modules'] = M.expand['~~/script-modules'] or 'portable_config/script-modules'

	local function logger(level) return function(...) table.insert(M.logs[level], table.concat({...}, ' ')) end end

	local api = {
		get_script_name = function() return script_name end,
		-- True, as mpv on success; a script-message-to uosc without uosc fails,
		-- and so does one to suji without suji.
		commandv = function(...)
			-- As mpv: a nil among the arguments is an error too.
			for i = 1, select('#', ...) do
				if select(i, ...) == nil then error('argument ' .. i .. ' is not a string', 2) end
			end
			local args = {...}
			table.insert(M.commands, args)
			if args[1] == 'script-message-to' and ((args[2] == 'uosc' and not M.uosc)
				or (args[2] == 'suji' and not M.suji)) then
				return nil, 'error running command'
			end
			return true
		end,
		command = function(text) table.insert(M.commands, {text}) return true end,
		command_native = function(cmd)
			if cmd[1] == 'expand-path' then return M.expand[cmd[2]] or cmd[2] end
		end,
		-- Kept until the test answers it with M.finish_async.
		command_native_async = function(cmd, cb)
			table.insert(M.async, {cmd = cmd, cb = cb or function() end})
			M.async_ids = (M.async_ids or 0) + 1
			M.async[#M.async].id = M.async_ids
			return M.async_ids
		end,
		-- Recorded only: the test answers the command (or not) as it likes.
		abort_async_command = function(id) table.insert(M.aborted, id) end,
		osd_message = function(text) table.insert(M.osd, text) end,
		add_key_binding = function(key, name, fn) M.bindings[name], M.keys[name] = fn, key end,
		register_script_message = function(name, fn) M.messages[name] = fn end,
		register_event = function(name, fn) M.events[name] = fn end,
		add_hook = function(name, priority, fn) M.hooks[name] = {priority = priority, fn = fn} end,
		-- Like mpv: user-data/ holds nodes, and get_property formats a string node
		-- as JSON, quotes included ("hikari-language"). Only get_property_native
		-- gives the bare string back. Flags read as yes/no, string lists as the
		-- items joined with commas.
		get_property = function(name, def)
			local v = M.props[name]
			if v == nil then return def end
			if type(v) == 'string' and name:sub(1, 10) == 'user-data/' then return '"' .. v .. '"' end
			if type(v) == 'boolean' then return v and 'yes' or 'no' end
			if type(v) == 'table' then return table.concat(v, ',') end
			return tostring(v)
		end,
		get_time = function() return M.clock end,
		find_config_file = function(name) return M.config_files[name] end,
		add_timeout = function(seconds, fn)
			local timer = {due = M.clock + seconds, fn = fn, active = true}
			function timer:kill() self.active = false end
			table.insert(M.timers, timer)
			return timer
		end,
		-- Fires every `seconds` of M.clock while not killed (see M.advance).
		add_periodic_timer = function(seconds, fn)
			local timer = {interval = seconds, due = M.clock + seconds, fn = fn, active = true}
			function timer:kill() self.active = false end
			function timer:resume() if not self.active then self.active = true; self.due = M.clock + self.interval end end
			table.insert(M.periodic, timer)
			return timer
		end,
		set_property_native = function(name, value)
			table.insert(M.native_sets, {name, value})
			M.props[name] = value
			return true
		end,
		get_property_native = function(name, def)
			if name == 'track-list' and M.tracks then return M.tracks end
			local v = M.props[name]
			-- What the scripts' options come from: M.script_opts unless a test set it.
			if v == nil and name == 'options/script-opts' then v = M.script_opts end
			if v == nil then return def end
			return v
		end,
		observe_property = function(name, _, fn)
			M.observers[name] = M.observers[name] or {}
			table.insert(M.observers[name], fn)
		end,
		unobserve_property = function(fn)
			for _, list in pairs(M.observers) do
				for i = #list, 1, -1 do
					if list[i] == fn then table.remove(list, i) end
				end
			end
		end,
		-- Overlays keep what the script sent: `updates` counts update() calls,
		-- `visible` is false after remove().
		create_osd_overlay = function(format)
			local overlay = {format = format, data = '', res_x = 0, res_y = 0, updates = 0, removes = 0, visible = false}
			function overlay:update() self.updates = self.updates + 1; self.visible = true end
			function overlay:remove() self.removes = self.removes + 1; self.visible = false end
			table.insert(M.overlays, overlay)
			return overlay
		end,
		-- Input sections as in mpv's defaults.lua: entries are {key, cb_up, cb_down}
		-- or {key, 'command'}.
		set_key_bindings = function(list, section, flags)
			M.sections[section] = {bindings = list, flags = flags, enabled = false}
		end,
		enable_key_bindings = function(section, flags)
			local s = M.sections[section]
			s.enabled, s.enable_flags = true, flags
			s.enables = (s.enables or 0) + 1
		end,
		disable_key_bindings = function(section)
			M.sections[section].enabled = false
		end,
		get_property_number = function(name, def)
			local v = tonumber(M.props[name])
			if v == nil then return def end
			return v
		end,
		-- Like mpv: file-local-options/<name> sets <name> and remembers the old
		-- value, which end_file() puts back.
		set_property = function(name, value)
			table.insert(M.sets, {name, value})
			if M.set_fails[name] then return nil, 'property unavailable' end
			if M.flag_choices[name] and (value == 'yes' or value == 'no') then value = value == 'yes' end
			local option = name:match('^file%-local%-options/(.+)$')
			local track_property = option or name
			if M.tracks and (track_property == 'aid' or track_property == 'sid') then
				local key = 'options/' .. track_property
				if option and M.backups[key] == nil then M.backups[key] = M.props[key] end
				if value == 'auto' then
					M.props[key] = 'auto'
					M.props[track_property] = M.pick and M.pick(track_property) or false
				elseif value == 'no' then
					M.props[key], M.props[track_property] = false, false
				else
					M.props[key] = tonumber(value)
					M.props[track_property] = tonumber(value)
				end
				return true
			end
			if option then
				if M.backups[option] == nil then M.backups[option] = M.props[option] or '' end
				name = option
			end
			M.props[name] = value
			return true
		end,
	}
	-- mpv makes this global; here the mock does.
	-- selene: allow(incorrect_standard_library_use)
	mp = api
	package.loaded['mp'] = mp
	package.loaded['mp.msg'] = {warn = logger('warn'), error = logger('error'), info = logger('info'),
		verbose = logger('info'), debug = logger('info')}
	package.loaded['mp.utils'] = {
		-- Two values, as mpv before 0.40 (json, nil): passed on as they are,
		-- the nil would be one more argument.
		format_json = function(v) return format_json(v), nil end,
		parse_json = function(text) return parse_json(text) end,
		file_info = function(path) return M.files[path] end,
		readdir = function(dir) return M.dirs[dir] end,
		split_path = function(path)
			local dir, base = path:match('^(.*[/\\])(.*)$')
			if not dir then return '.', path end
			return dir, base
		end,
		join_path = function(a, b)
			if b:match('^/') then return b end
			return a:match('[/\\]$') and a .. b or a .. '/' .. b
		end,
	}
	package.loaded['mp.options'] = {
		read_options = function(tbl, identifier)
			for k, default in pairs(tbl) do
				local v = M.script_opts[identifier .. '-' .. k]
				if v ~= nil and type(default) == 'boolean' then v = v == 'yes' end
				if v ~= nil then tbl[k] = v end
			end
		end,
	}
end

-- Sets a property and notifies its observers, like mpv does on a change.
function M.set(name, value)
	M.props[name] = value
	local list = M.observers[name]
	if not list then return end
	local copy = {}
	for i, fn in ipairs(list) do copy[i] = fn end
	for _, fn in ipairs(copy) do fn(name, value) end
end

-- Changes one script option at run time (as `change-list script-opts append`
-- does) and notifies the observers of options/script-opts.
function M.set_script_opt(key, value)
	local copy = {}
	for k, v in pairs(M.script_opts) do copy[k] = v end
	copy[key] = value
	M.script_opts = copy
	M.props['options/script-opts'] = nil
	local list = M.observers['options/script-opts']
	if not list then return end
	local fns = {}
	for i, fn in ipairs(list) do fns[i] = fn end
	for _, fn in ipairs(fns) do fn('options/script-opts', copy) end
end

-- Moves the clock forward and fires the timers that fall due, in order, then
-- the periodic ones (each as many times as its interval fits).
function M.advance(seconds)
	M.clock = M.clock + seconds
	table.sort(M.timers, function(a, b) return a.due < b.due end)
	local pending = {}
	for _, timer in ipairs(M.timers) do
		if timer.active and timer.due <= M.clock then
			timer.active = false
			timer.fn()
		elseif timer.active then
			pending[#pending + 1] = timer
		end
	end
	M.timers = pending
	for _, timer in ipairs(M.periodic) do
		while timer.active and timer.due <= M.clock do
			timer.due = timer.due + timer.interval
			timer.fn()
		end
	end
end

-- Answers the oldest pending mp.command_native_async call as mpv would:
-- finish_async(true, {status = 0, stdout = '...'}) or finish_async(false, nil, 'error').
-- Returns the command it answered.
function M.finish_async(success, result, err)
	local call = table.remove(M.async, 1)
	assert(call, 'no pending async command')
	call.cb(success, result, err)
	return call.cmd
end

-- Simulates the end of the current file: file-local options go back.
function M.end_file()
	for option, value in pairs(M.backups) do M.props[option] = value end
	M.backups = {}
end

M.format_json = format_json
M.parse_json = parse_json
return M
