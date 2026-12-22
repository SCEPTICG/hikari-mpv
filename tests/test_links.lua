-- Run from the repository root: lua tests/test_links.lua
package.path = './tests/?.lua;./portable_config/script-modules/?.lua;' .. package.path
local mock = require('mock_mp')

local SCRIPT = 'portable_config/scripts/hikari-links.lua'
local SCRIPT_NAME = 'hikari_links'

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

local links = require('hikari-links')

local function url(path)
	local kind, value = links.unwrap(path)
	eq(kind, 'url', 'kind of ' .. path)
	return value
end

local function rejected(path)
	local kind = links.unwrap(path)
	eq(kind, 'rejected', 'kind of ' .. path)
end

-- What an app writes, and what mpv.app (0.42) leaves of it: mpv:// off, %XX
-- decoded, the // after the scheme squeezed.
local SENT = 'mpv://play?url=https://cdn.example.org/dld/1234-abcd?token=secret-1&filename=%5BGroup%5D%20Show%20-%2012%20%5B1080p%5D.mkv'
local LEFT = '/play?url=https:/cdn.example.org/dld/1234-abcd?token=secret-1&filename=[Group] Show - 12 [1080p].mkv'
local WANTED = 'https://cdn.example.org/dld/1234-abcd?token=secret-1&filename=%5BGroup%5D%20Show%20-%2012%20%5B1080p%5D.mkv'

test('mpv://play?url=: the address, its own & parameters kept', function()
	eq(url(SENT), WANTED)
end)

test('what mpv.app leaves (/play?url=, https:/): the same address', function()
	eq(url(LEFT), WANTED)
end)

test('mpv://play/?url= and MPV:// in capitals', function()
	eq(url('mpv://play/?url=https://h.example/a.mkv'), 'https://h.example/a.mkv')
	eq(url('MPV://play?url=https://h.example/a.mkv'), 'https://h.example/a.mkv')
end)

test('http too, with a port (a server on this computer)', function()
	eq(url('mpv://play?url=http://127.0.0.1:43211/stream?id=5&x=1'), 'http://127.0.0.1:43211/stream?id=5&x=1')
	eq(url('/play?url=http:/127.0.0.1:43211/stream?id=5'), 'http://127.0.0.1:43211/stream?id=5')
end)

test('an address encoded as a whole is decoded once', function()
	eq(url('mpv://play?url=https%3A%2F%2Fh.example%2Fa%20b.mkv%3Fx%3D1%26y%3D2'), 'https://h.example/a%20b.mkv?x=1&y=2')
	eq(url('mpv://play?url=HTTPS%3a%2f%2fh.example%2Fa.mkv'), 'https://h.example/a.mkv')
end)

test('an address not encoded as a whole is not decoded (%25 stays)', function()
	eq(url('mpv://play?url=https://h.example/a%2520b.mkv'), 'https://h.example/a%2520b.mkv')
end)

test('a lone % and non-ASCII are encoded', function()
	eq(url('/play?url=https:/h.example/100% Ñ.mkv'), 'https://h.example/100%25%20%C3%91.mkv')
end)

test('mpv://<address> and what mpv.app leaves of it', function()
	eq(url('mpv://https://h.example/a.mkv?t=1&f=2'), 'https://h.example/a.mkv?t=1&f=2')
	eq(url('mpv:///https:/h.example/a.mkv'), 'https://h.example/a.mkv')
	eq(url('/https:/h.example/a.mkv'), 'https://h.example/a.mkv')
	eq(url('/http:/h.example/a.mkv'), 'http://h.example/a.mkv')
end)

test('an IPv6 host keeps its brackets', function()
	eq(url('mpv://play?url=http://[::1]:8080/a b.mkv'), 'http://[::1]:8080/a%20b.mkv')
end)

test('rejected: other schemes, local paths, options, nothing', function()
	for _, path in ipairs({
		'mpv://play?url=file:///etc/passwd',
		'mpv://play?url=ytdl://somevideo',
		'mpv://play?url=lavfi://sine',
		'mpv://play?url=memory://hello',
		'mpv://play?url=/Users/x/a.mkv',
		'mpv://play?url=--script=/tmp/x.lua',
		'mpv://play?url=',
		'mpv://play?url=https%3A%2F%2Fh.example%0A--x',
		'mpv://play?url=javascript:alert(1)',
		'/play?url=file:/etc/passwd',
		'/play?url=smb://server/share/a.mkv',
		'mpv://file:///etc/passwd',
		'mpv://--fs',
		'mpv://rtsp://camera.local/stream',
		'mpv://smb://nas/share/a.mkv',
		'mpv:///Users/x/a.mkv',
		'mpv://play?url=https:///a.mkv',
		'mpv://play?url=https://h.example/a\nb',
	}) do rejected(path) end
end)

test('not links: left alone', function()
	for _, path in ipairs({
		'/Users/x/Movies/[Group] Show - 05.mkv',
		'C:\\Videos\\a.mkv',
		'https://h.example/a.mkv',
		'/play/a.mkv',
		'/home/x/play?url=https:/h.example/a.mkv',
		'ytdl://abc',
	}) do eq(links.unwrap(path), nil, path) end
	eq(links.unwrap(nil), nil, 'nil')
	eq(links.unwrap('/home/x/' .. string.rep('a', links.MAX * 2) .. '.mkv'), nil, 'a long local path')
end)

-- mpv's own mpv:// protocol opens what is left after mpv://: a link too long
-- to read must not go through as it is (mpv://file:///etc/ + ./ x 8300 +
-- hostname played /etc/hostname).
test('too long: rejected, not left alone', function()
	local padding = string.rep('./', 8300)
	for _, path in ipairs({
		'mpv://file:///etc/' .. padding .. 'hostname',
		'mpv://play?url=https://h.example/' .. string.rep('a', links.MAX),
		'/play?url=https:/h.example/' .. string.rep('a', links.MAX),
		'/https:/h.example/' .. string.rep('a', links.MAX),
	}) do
		local kind, reason = links.unwrap(path)
		eq(kind, 'rejected', path:sub(1, 30))
		eq(reason, 'too long', path:sub(1, 30))
	end
end)

-- mpv.app decodes %XX before hikari sees the link: %23, %26 and %2B of a
-- file name come back as #, & and +, and cannot be told apart from the URL's
-- own. Pinned here as it is.
test('what mpv.app decoding loses: %23, %26 and %2B come back as # & +', function()
	eq(url('/play?url=https:/h.example/a?token=t&filename=A#B & C+D.mkv'),
		'https://h.example/a?token=t&filename=A#B%20&%20C+D.mkv')
	eq(url('mpv://play?url=https://h.example/a?token=t&filename=A%23B%20%26%20C%2BD.mkv'),
		'https://h.example/a?token=t&filename=A%23B%20%26%20C%2BD.mkv', 'sent as it was: kept')
end)

test('host: only the host, never the token', function()
	eq(links.host(WANTED), 'cdn.example.org')
	eq(links.host(nil), '?')
end)

-- The script: the on_load hook.
local function load()
	mock.install(SCRIPT_NAME)
	mock.script_opts = {['hikari-language'] = 'es'}
	HIKARI_LINKS_TEST = true
	return assert(loadfile(SCRIPT))()
end

local function last_set(name)
	local value
	for _, s in ipairs(mock.sets) do if s[1] == name then value = s[2] end end
	return value
end

test('the hook: on_load, before ytdl_hook (10)', function()
	load()
	assert(mock.hooks.on_load, 'on_load hook')
	assert(mock.hooks.on_load.priority < 10, 'priority below 10')
end)

test('the hook: a link opens its address, the log shows only the host', function()
	load()
	mock.props['stream-open-filename'] = LEFT
	mock.hooks.on_load.fn()
	eq(last_set('stream-open-filename'), WANTED)
	eq(#mock.commands, 0, 'no command')
	local log = table.concat(mock.logs.info, '\n')
	assert(log:find('cdn.example.org', 1, true), 'host in the log')
	assert(not log:find('secret', 1, true), 'no token in the log')
end)

test('the hook: a rejected link is taken off, with a message', function()
	load()
	mock.props['stream-open-filename'] = 'mpv://play?url=file:///etc/passwd'
	mock.hooks.on_load.fn()
	eq(last_set('stream-open-filename'), nil, 'nothing opened')
	eq(mock.commands[1] and table.concat(mock.commands[1], ' '), 'playlist-remove current')
	eq(mock.osd[1], 'Este enlace mpv:// no lleva una dirección web (http o https): no se abre')
	eq(#mock.logs.warn, 1, 'a warning')
end)

test('the hook: anything else is left alone', function()
	load()
	mock.props['stream-open-filename'] = '/Users/x/a.mkv'
	mock.hooks.on_load.fn()
	eq(#mock.sets, 0, 'nothing set')
	eq(#mock.commands, 0, 'no command')
end)

print(string.format('\n%d passed, %d failed', passed, failed))
if failed > 0 then os.exit(1) end
