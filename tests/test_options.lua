-- Run from the repository root: lua tests/test_options.lua
-- The options module (script-modules/hikari-options.lua): what mpv's reader
-- cannot use for the spaces around the `=`, and mpv's own order of things.
package.path = './tests/?.lua;./portable_config/script-modules/?.lua;' .. package.path
local mock = require('mock_mp')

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

-- mpv's reader (player/lua/options.lua, 0.40) without its messages: the file
-- to the letter, then script-opts.
local function mpv_reader(opts, id)
	local types = {}
	for k, v in pairs(opts) do types[k] = v end
	local function set(key, val)
		if types[key] == nil then return end
		if type(types[key]) == 'boolean' then
			if val == 'yes' then opts[key] = true elseif val == 'no' then opts[key] = false end
		elseif type(types[key]) == 'number' then
			if tonumber(val) then opts[key] = tonumber(val) end
		else
			opts[key] = val
		end
	end
	local path = mock.config_files['script-opts/' .. id .. '.conf']
	local f = path and io.open(path, 'r')
	if f then
		for line in f:lines() do
			line = line:gsub('\r$', '')
			local eqpos = line:find('=')
			if line:find('#') ~= 1 and eqpos then set(line:sub(1, eqpos - 1), line:sub(eqpos + 1)) end
		end
		f:close()
	end
	for key, val in pairs(mock.script_opts) do
		if key:sub(1, #id + 1) == id .. '-' then set(key:sub(#id + 2), val) end
	end
end

-- Reads `text` as script-opts/hikari-x.conf; returns the options, the info
-- lines and what mpv's reader was given.
local function read(text, script_opts, on_update)
	mock.install('hikari_x')
	mock.config_files = {}
	mock.script_opts = script_opts or {}
	package.loaded['hikari-options'] = nil
	local infos, given = {}, nil
	package.loaded['mp.msg'].info = function(line) infos[#infos + 1] = line end
	package.loaded['mp.options'].read_options = function(opts, id, fn)
		given = {id = id, on_update = fn}
		mpv_reader(opts, id)
	end
	local path
	if text then
		path = os.tmpname()
		local f = assert(io.open(path, 'wb'))
		f:write(text)
		f:close()
		mock.config_files['script-opts/hikari-x.conf'] = path
	end
	local opts = {on = true, off = false, number = 5, text = 'default'}
	local ok, err = pcall(require('hikari-options').read_options, opts, 'hikari-x', on_update)
	if path then os.remove(path) end
	if not ok then error(err, 0) end
	return opts, infos, given
end

test('no file, or one without spaces: as mpv reads it, nothing said', function()
	local opts, infos = read(nil)
	eq(opts.on, true)
	eq(#infos, 0)
	opts, infos = read('on=no\noff=yes\nnumber=7\ntext=a b \n')
	eq(opts.on, false)
	eq(opts.off, true)
	eq(opts.number, 7)
	eq(opts.text, 'a b ', 'spaces at the end of a text stay')
	eq(#infos, 0, 'infos')
end)

test('spaces around the =: every type, tabs, before the name and CRLF too', function()
	local opts, infos = read('on = no\r\n\toff\t=\tyes\r\n  number =  7 \r\ntext = ^intro%s|^abertura$\r\n')
	eq(opts.on, false)
	eq(opts.off, true)
	eq(opts.number, 7)
	eq(opts.text, '^intro%s|^abertura$')
	eq(#infos, 4)
	eq(infos[1], 'script-opts/hikari-x.conf:1: "on" read, without the spaces')
	eq(infos[4], 'script-opts/hikari-x.conf:4: "text" read, without the spaces')
end)

test('a space on one side only of a yes or no', function()
	eq(read('on= no\n').on, false)
	eq(read('on =no\n').on, false)
	eq(read('on=no \n').on, false)
end)

test('text right after the = keeps its spaces: they may be part of a pattern', function()
	local opts, infos = read('text= op$\n')
	eq(opts.text, ' op$')
	eq(#infos, 0)
	eq(read('text = ^a = b \n').text, '^a = b ', 'only the first =, and the end as it is')
	eq(read('text =\n').text, '', 'emptied')
end)

test('comments, unknown names and values of another type change nothing', function()
	local opts, infos = read('#on = no\n  # on = no\n# number = 9\nother = yes\non = maybe\nnumber = many\nno equals\n=\n = x\n')
	eq(opts.on, true)
	eq(opts.number, 5)
	eq(opts.text, 'default')
	eq(opts.other, nil)
	eq(#infos, 0)
end)

test('script-opts win over the file, and then nothing says the line was read', function()
	local opts, infos = read('on = no\n', {['hikari-x-on'] = 'yes'})
	eq(opts.on, true)
	eq(#infos, 0)
	eq(read('text = a\n', {['hikari-x-text'] = 'b'}).text, 'b')
	eq(read('on=yes\non = no\n', {['hikari-x-on'] = 'yes'}).on, true)
end)

test('an option twice: the last line wins, with spaces or without', function()
	local opts, infos = read('on=yes\non = no\n')
	eq(opts.on, false, 'enabled=yes as shipped, and enabled = no below')
	eq(#infos, 1)
	eq(infos[1], 'script-opts/hikari-x.conf:2: "on" read, without the spaces')
	opts, infos = read('on = no\non=yes\n')
	eq(opts.on, true)
	eq(#infos, 0, 'nothing said of a line that does not count')
	eq(read('text=a\ntext = b\n').text, 'b')
	eq(read('text = a\ntext = b\n').text, 'b')
	eq(read('on = no\non=maybe\n').on, false, 'a line with no value does not count')
end)

test("mpv's reader gets the same table, name and function, so changes at run time work", function()
	local fn = function() end
	local _, _, given = read('on=no\n', nil, fn)
	eq(given.id, 'hikari-x')
	eq(given.on_update, fn)
	_, _, given = read('on = no\n', nil, fn)
	eq(given.on_update, nil, 'with a line mpv cannot use, the module watches the changes')
end)

test('a change at run time wins over the last line, and taken back that line counts again', function()
	local calls = {}
	local opts = read('on=yes\non = no\ntext=a\ntext = b\n', nil, function(list) calls[#calls + 1] = list end)
	eq(opts.on, false)
	local observers = mock.observers['options/script-opts']
	eq(#observers, 1, 'one observer, ours')
	local function change(script_opts) observers[1]('options/script-opts', script_opts) end
	change({})
	eq(#calls, 0, 'the first call changes nothing')
	change({['hikari-x-on'] = 'yes'})
	eq(opts.on, true)
	eq(#calls, 1)
	eq(calls[1].on, true)
	eq(calls[1].text, nil, 'only what changed')
	change({['hikari-x-on'] = 'maybe'})
	eq(opts.on, false, 'a value mpv does not take is none')
	change({['hikari-x-text'] = ' c '})
	eq(opts.text, ' c ', 'to the letter, as mpv')
	change({})
	eq(opts.text, 'b')
	change({['hikari-x-number'] = '7'})
	eq(opts.number, 7, 'an option with no line in the file too')
	-- The script's own change (a choice in its menu) stays after one of another script.
	local count = #calls
	opts.text = 'chosen'
	change({['hikari-x-number'] = '7', ['other-thing'] = '1'})
	eq(opts.text, 'chosen')
	eq(#calls, count, 'and nothing is called')
	read('on=no\n', nil, function() end)
	eq(mock.observers['options/script-opts'], nil, 'nothing to watch without lines with spaces')
end)

test('every script with options reads them through the module', function()
	for _, name in ipairs({'media-language', 'palettes', 'resume', 'screenshots', 'skip', 'speed', 'sublines',
		'subs', 'title', 'update', 'upscale'}) do
		local f = assert(io.open('portable_config/scripts/hikari-' .. name .. '.lua'))
		local text = f:read('*a')
		f:close()
		eq(text:find("load_module('hikari-options', true)", 1, true) ~= nil, true, name)
	end
end)

print(('\n%d passed, %d failed'):format(passed, failed))
os.exit(failed == 0 and 0 or 1)
