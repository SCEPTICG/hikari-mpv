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
--   with "…": how much fits depends on the window, the font and suji's size,
--   which a script cannot know. So a text with line breaks (an address, a
--   command or steps to read whole) goes to the OSD, which never cuts it.
-- - suji's own cards (the volume, a track...) take the place of a notice, which
--   does not come back by itself: a long one ("Downloading") is sent again
--   every RESEND seconds, until its time is up or another notice of the same
--   script comes.
-- - Only the last notice of a script is on screen. Each card carries the name
--   of the script as its id, so a script only ever takes its own away. A card
--   replaces a card, and an OSD message another one; a card after an OSD
--   message clears it first, and an OSD message after a card waits for it to
--   go: with messages=no suji would clear the new text with the old one.
-- - Known limits: in a narrow window suji cuts a text that does not fit; and a
--   long notice whose card goes (another card, picture in picture, suji turned
--   off) only comes back, on a card or on the OSD, when it is next sent again.

local M = {}

local SUJI = 'suji'
local MIN_MAJOR, MIN_MINOR = 0, 10
-- suji's limit (docs/api.md in its repository).
local MAX_CHARS = 300
-- Seconds until a longer notice is sent again.
local RESEND = 30
-- Seconds a card takes to go: suji's fade (0.15), and some room to draw it.
local CARD_GONE = 0.3

local script_name = mp.get_script_name()

-- When the last notice of this script is off the screen, by where it was sent.
local osd_until, card_until = 0, 0
-- The timer of a card to send again or an OSD message to come.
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

-- Whether `text` can go on a card (see the header).
local function fits(text)
	local _, chars = text:gsub('[^\128-\191]', '')
	return chars <= MAX_CHARS and not text:find('\n', 1, true)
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
			if seconds > RESEND then
				pending = mp.add_timeout(RESEND, function() M.show(text, seconds - RESEND, kind) end)
			end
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
