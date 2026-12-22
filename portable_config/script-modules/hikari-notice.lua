-- hikari-notice: hikari's short messages, on suji's cards when suji can show
-- them and on mpv's OSD (mp.osd_message) otherwise. A module, not a script:
-- every script with messages loads it.
--
-- Usage:
--   notice.show(text, seconds)         -- as mp.osd_message
--   notice.show(text, seconds, kind)   -- 'info' (the default), 'success',
--                                      -- 'warn' or 'error': the colour of the card
--   notice.cards()                     -- suji can show a card, now
--   notice.clear()                     -- takes the last notice of this script
--                                      -- away; returns the seconds that takes
--
-- The first two arguments of show are those of mp.osd_message, which ignores a
-- third: the scripts load this module as optional and use mp.osd_message
-- without it.
--
-- Decisions:
-- - A card needs suji 0.10.0 or newer, loaded and turned on (suji sets
--   user-data/suji/version and enabled as it starts, after hikari's scripts,
--   so they are read each time), a window (mpv without one prints its OSD
--   messages in the terminal, suji shows nothing) and no picture in picture
--   (suji shows no cards there, and hands only errors to the OSD). With
--   messages=no suji hands the text to mp.osd_message itself.
-- - A card has at most 300 characters in three lines, and suji cuts the rest
--   with "…". The texts with line breaks have something to read whole (an
--   address, what to run): they go on a card only when they are sure to fit
--   (see fits), and to the OSD, which shows them whole, otherwise.
-- - Only the last notice of a script is on screen. Each card carries the name
--   of the script as its id, so a script only ever takes its own away. A card
--   replaces a card, and an OSD message another one; a card after an OSD
--   message clears it first, and an OSD message after a card waits for it to
--   go: with messages=no suji would clear the new text with the old one.
-- - Known limits: in a narrow window suji cuts a text without line breaks that
--   does not fit; and when picture in picture starts or suji is turned off
--   during a long notice, its card goes and does not come back.

local M = {}

local SUJI = 'suji'
local MIN_MAJOR, MIN_MINOR = 0, 10
-- suji's limits (docs/api.md in its repository).
local MAX_CHARS, MAX_LINES = 300, 3
-- For a text with line breaks: the longest line, in characters (hikari's
-- install command is longer, and would be split where it cannot be typed), and
-- the narrowest window, in px at scale 1. That is the 641 px of suji's widest
-- card and its margins, at 150 %, the largest size in suji's More menu.
local MAX_LINE, MIN_WIDTH = 80, 962
-- Seconds a card takes to go: suji's fade (0.15), and some room to draw it.
local CARD_GONE = 0.3

local script_name = mp.get_script_name()

-- When the last notice of this script is off the screen, by where it was sent.
local osd_until, card_until = 0, 0
-- The timer of an OSD message that waits for a card to go.
local pending

function M.cards()
	if mp.get_property_native('user-data/suji/enabled') ~= true then return false end
	local version = mp.get_property_native('user-data/suji/version')
	local major, minor = tostring(version):match('^(%d+)%.(%d+)')
	major, minor = tonumber(major), tonumber(minor)
	if not major or major < MIN_MAJOR or (major == MIN_MAJOR and minor < MIN_MINOR) then return false end
	if mp.get_property_native('user-data/suji/pip') == true then return false end
	local window = mp.get_property_native('osd-dimensions')
	return type(window) == 'table' and (tonumber(window.w) or 0) > 0
end

local function length(text)
	return select(2, text:gsub('[^\128-\191]', ''))
end

-- Whether a card shows `text` whole (see the header).
local function fits(text)
	if length(text) > MAX_CHARS then return false end
	if not text:find('\n', 1, true) then return true end
	local lines = 0
	for line in text:gmatch('[^\n]+') do
		lines = lines + 1
		if lines > MAX_LINES or length(line) > MAX_LINE then return false end
	end
	local script_opts = mp.get_property_native('options/script-opts') or {}
	local scale = (mp.get_property_number('display-hidpi-scale') or 1) * (tonumber(script_opts['suji-scale']) or 1)
	return mp.get_property_native('osd-dimensions').w >= MIN_WIDTH * scale
end

local function cancel_pending()
	if pending then pending:kill() end
	pending = nil
end

local function clear_osd()
	if osd_until > mp.get_time() then mp.osd_message('', 0) end
	osd_until = 0
end

-- Returns the seconds until the card is off the screen, 0 when there is none.
local function clear_card()
	local now = mp.get_time()
	if card_until > now + CARD_GONE then
		mp.commandv('script-message-to', SUJI, 'suji-message-clear', script_name)
		card_until = now + CARD_GONE
	end
	return math.max(0, card_until - now)
end

function M.clear()
	cancel_pending()
	clear_osd()
	return clear_card()
end

function M.show(text, seconds, kind)
	cancel_pending()
	if M.cards() and fits(text) then
		-- Before the card: with messages=no suji puts it on the OSD.
		clear_osd()
		-- False when no script is called suji.
		if mp.commandv('script-message-to', SUJI, 'suji-message', text, kind or 'info', tostring(seconds), script_name) then
			card_until = mp.get_time() + seconds + CARD_GONE
			return
		end
	end
	local function show_osd()
		pending, osd_until = nil, mp.get_time() + seconds
		mp.osd_message(text, seconds)
	end
	local wait = clear_card()
	if wait > 0 then
		pending = mp.add_timeout(wait, show_osd)
	else
		show_osd()
	end
end

return M
