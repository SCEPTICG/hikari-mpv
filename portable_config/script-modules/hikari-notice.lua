-- hikari-notice: hikari's short messages, on suji's cards when suji can show
-- them and on mpv's OSD (mp.osd_message) otherwise. A module, not a script:
-- every script with messages loads it.
--
-- Usage:
--   notice.show(text, seconds)         -- as mp.osd_message
--   notice.show(text, seconds, kind)   -- 'info' (the default), 'success',
--                                      -- 'warn' or 'error': the colour of the card
--   notice.cards()                     -- suji can show a card, now
--
-- The first two arguments are those of mp.osd_message, which ignores a third:
-- the scripts load this module as optional and use mp.osd_message without it.
--
-- Decisions:
-- - A card needs suji 0.9.0 or newer, loaded and turned on (suji sets
--   user-data/suji/version and enabled as it starts, after hikari's scripts,
--   so they are read each time), a window (mpv without one prints its OSD
--   messages in the terminal, suji shows nothing) and no picture in picture
--   (suji shows no cards there). With messages=no suji hands the text to
--   mp.osd_message itself.
-- - A card has one line of at most 120 characters. A text with line breaks (an
--   address or a command to type, on a line of its own) or a longer one goes
--   to the OSD, which shows it whole.
-- - A card stays 60 seconds at most. A longer notice ("Downloading") is sent
--   again just before that, until its time is up or another notice of the same
--   script takes its place.
-- - Only the last notice of a script is on screen. A card replaces a card, and
--   an OSD message another one; a card after an OSD message clears it first.
--   suji has no message to take a card away, so an OSD message after a card
--   replaces the card with one that goes at once, and comes when it has gone.
-- - Known limits: in a narrow window suji cuts a text that does not fit with
--   "…"; and when picture in picture starts or suji is turned off during a long
--   notice, its card goes and the notice only comes back, on the OSD, when it
--   is next sent again (up to 59 seconds later).

local M = {}

local SUJI = 'suji'
local MIN_MAJOR, MIN_MINOR = 0, 9
-- suji's limits (docs/api.md in its repository).
local MAX_CHARS = 120
local MIN_SECONDS, MAX_SECONDS = 0.1, 60
-- Seconds a card of MIN_SECONDS takes to go, fade included.
local CARD_GONE = 0.3

-- When the last notice of this script goes, by where it was sent.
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

local function fits(text)
	local _, chars = text:gsub('[^\128-\191]', '')
	return chars <= MAX_CHARS and not text:find('[\r\n]')
end

-- False when no script is called suji.
local function send_card(text, seconds, kind)
	return mp.commandv('script-message-to', SUJI, 'suji-message', text, kind or 'info', tostring(seconds))
end

local function show_osd(text, seconds)
	osd_until, card_until = mp.get_time() + seconds, 0
	mp.osd_message(text, seconds)
end

function M.show(text, seconds, kind)
	if pending then pending:kill() end
	pending = nil
	local now, ready = mp.get_time(), M.cards()
	if ready and fits(text) then
		-- Before the card: with messages=no suji puts it on the OSD.
		if osd_until > now then mp.osd_message('', 0) end
		osd_until = 0
		if send_card(text, math.min(seconds, MAX_SECONDS), kind) then
			card_until = now + math.min(seconds, MAX_SECONDS)
			if seconds > MAX_SECONDS then
				pending = mp.add_timeout(MAX_SECONDS - 1, function()
					M.show(text, seconds - (MAX_SECONDS - 1), kind)
				end)
			end
			return
		end
	elseif ready and card_until > now and send_card(text, MIN_SECONDS, kind) then
		pending = mp.add_timeout(CARD_GONE, function() show_osd(text, seconds) end)
		return
	end
	show_osd(text, seconds)
end

return M
