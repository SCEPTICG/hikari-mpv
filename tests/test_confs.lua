-- Run from the repository root: lua tests/test_confs.lua
-- The shipped script-opts/hikari-*.conf against the scripts that read them. An
-- update keeps these files as the user left them, so every option but
-- enabled=yes ships commented out at its default (#key=value): a later change
-- of a default reaches updated installs too. Checks that each such line names
-- an option of the script's opts table with the script's own default, that
-- every option of the table is in the file, and that nothing else is active.
package.path = './tests/?.lua;' .. package.path
local mock = require('mock_mp')

local CONFS = {'media-language', 'palettes', 'resume', 'screenshots', 'skip', 'speed', 'sublines', 'subs', 'title', 'update', 'upscale'}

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

-- The defaults script `name` passes to mp.options.read_options for its conf
-- (identifier hikari-<name>), as a copy taken before anything is read. The
-- script runs with nothing set; what it does after reading its options does
-- not matter here.
local function defaults_of(name)
	mock.install('hikari_' .. name:gsub('-', '_'))
	mock.script_opts = {}
	local seen = {}
	local read = package.loaded['mp.options'].read_options
	package.loaded['mp.options'].read_options = function(tbl, identifier, ...)
		if identifier == 'hikari-' .. name then
			for k, v in pairs(tbl) do seen[k] = v end
		end
		return read(tbl, identifier, ...)
	end
	local chunk = assert(loadfile('portable_config/scripts/hikari-' .. name .. '.lua'))
	pcall(chunk)
	return seen
end

-- A conf value as mp.options turns it into the type of the default.
local function as_type(text, default)
	local kind = type(default)
	if kind == 'boolean' then
		if text == 'yes' then return true end
		if text == 'no' then return false end
		return nil
	end
	if kind == 'number' then return tonumber(text) end
	return text
end

local function lines_of(path)
	local f = assert(io.open(path, 'rb'))
	local text = f:read('*a')
	f:close()
	local lines = {}
	for line in (text .. '\n'):gmatch('([^\n]*)\n') do lines[#lines + 1] = line end
	if lines[#lines] == '' then lines[#lines] = nil end
	return lines
end

for _, name in ipairs(CONFS) do
	local path = 'portable_config/script-opts/hikari-' .. name .. '.conf'
	test(path .. ': commented defaults match the script', function()
		local defaults = defaults_of(name)
		assert(defaults.enabled ~= nil, 'the script reads no options from hikari-' .. name)
		local in_file = {}
		for n, line in ipairs(lines_of(path)) do
			local where = path .. ':' .. n .. ': '
			assert(not line:find('\r', 1, true), where .. 'CR in the line')
			local key, value = line:match('^#([%w_]+)=(.*)$')
			if key then
				assert(defaults[key] ~= nil, where .. 'unknown option ' .. key)
				assert(key ~= 'enabled', where .. 'enabled is the one active line')
				local parsed = as_type(value, defaults[key])
				assert(parsed == defaults[key], where .. key .. '=' .. value .. ' but the script default is '
					.. tostring(defaults[key]))
				assert(not in_file[key], where .. key .. ' twice')
				in_file[key] = true
			elseif line:match('^[%w_]+=') then
				assert(line == 'enabled=yes', where .. 'the only active line is enabled=yes, not ' .. line)
				assert(not in_file.enabled, where .. 'enabled twice')
				in_file.enabled = true
			else
				-- Prose: "# text" or a lone "#", never "#word" that could be taken for an option.
				assert(line == '' or line == '#' or line:match('^# '), where .. 'not a comment, option or blank: ' .. line)
			end
		end
		for key in pairs(defaults) do
			assert(in_file[key], path .. ': option ' .. key .. ' of the script is not in the file')
		end
	end)
end

test('every shipped hikari-*.conf is checked above', function()
	local listing = assert(io.popen('ls portable_config/script-opts'))
	local wanted = {}
	for _, name in ipairs(CONFS) do wanted['hikari-' .. name .. '.conf'] = true end
	for file in listing:lines() do
		if file:match('^hikari%-.*%.conf$') then assert(wanted[file], file .. ' is missing from CONFS') end
	end
	listing:close()
end)

print(string.format('\n%d passed, %d failed', passed, failed))
os.exit(failed == 0 and 0 or 1)
