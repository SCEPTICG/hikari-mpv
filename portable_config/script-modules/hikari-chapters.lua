-- hikari-chapters: which chapters are an opening, intro, recap, ending or
-- outro, by their title. A module, not a script: hikari-skip.lua (the skip button) and
-- hikari-resume.lua (an episode counts as watched once its ending starts)
-- load it, so both read chapter titles the same way.
--
-- Usage:
--   local kinds = chapters.kinds()            -- a fresh copy, free to extend
--   chapters.classify(kinds, 'Ending')        -> the `endings` kind
--   chapters.classify(kinds, 'Intro', true)   -> `intros`, even if turned off
--   chapters.classify(kinds, '主題歌', false, 0.9) -> `endings` (late in the file)
--
-- Decisions:
-- - The patterns are the ones uosc uses for its chapter ranges (lib/utils.lua,
--   serialize_chapter_ranges), plus the Japanese words. An opening or intro
--   only counts when another chapter follows it (`requires_next`); that is up
--   to the caller, which knows the chapter list.
-- - Endings also take `Credits`, `Credits ...` and `... Credits`, which uosc
--   does not: Crunchyroll's releases name their chapters Intro, Episode,
--   Credits (and Preview). Like ED and Ending, with or without a chapter
--   after it. `End Credits` is one of them; `Credit` alone is not (no release
--   we know of uses it), nor are `Discredits` or `Creditscene`.
-- - Openings also take `Opening` followed by a separator (` - `, ` – `,
--   ` — `, `:`, ` (`, ` [`) or by `Theme` or `Song`, which uosc does not:
--   `Opening - "Song" by Artist` is a common way to name the chapter (GitHub
--   issue #3). Not `Opening ...` in general, as `Ending ...` is: `Opening
--   Night` or `Opening Ceremony` name a part of the content.
-- - Recaps (the "previously on" at the start of an episode): `Recap`,
--   `Recap ...` and `... Recap` (Crunchyroll calls the segment Recap, as its
--   other skip segments Intro, Credits and Preview); `Previously`,
--   `Previously on`, each alone or followed by `...` or `…`, and `Previously
--   on ...` (not `Previously unseen` and the like: content); the Japanese
--   あらすじ (前回のあらすじ). Like an opening, only with another chapter
--   after it: a recap episode with a single chapter called Recap is not
--   skipped whole. `Summary` and `Résumé` are left out on purpose: they also
--   name a part of the content (the summary of a lecture, a review), and a
--   wrong match skips what the user wants to see. `Recapture` and `Recaps`
--   are no recap. Recaps come after endings in KINDS, so `Recap ED` or
--   `Credits Recap` stay endings (hikari-resume counts an episode as watched
--   once its ending starts). Where in the file a recap counts (at its start)
--   is up to the caller, as `requires_next`: hikari-skip knows the duration.
-- - More Japanese titles, only as the whole title (not as a word inside it,
--   like オープニング): アバン and アバンタイトル (the avant, the scene before
--   the opening) are intros; 予告 and 次回予告 (the preview of the next
--   episode; 次回予告 also followed by a space, a full-width space or 「 and
--   the episode title) are outros. Never inside a title: 予告状 (a notice, as
--   a phantom thief's) and 予告編 (a trailer) are content, アバン is also a
--   name (Dragon Quest's teacher). NCOP and NCED are left out on purpose: in
--   a creditless file that is the whole video.
-- - 主題歌 (theme song, as the whole title) depends on where the chapter is:
--   an opening when it starts in the first EARLY_SHARE (30 %) of the file, as
--   hikari-skip counts recaps, an ending after that (a film's theme song
--   plays over its credits). Only when the caller passes `share`, the
--   chapter's start as a share of the file: with the duration unknown it is
--   nothing yet. A title with another word wins first (エンディング主題歌 is
--   an ending, オープニング主題歌 an opening, wherever they are).
-- - kinds() hands out a new table each time: hikari-skip adds the user's
--   extra patterns and its on/off options to its copy, and nobody else sees
--   them.
-- - Titles come from the file: only cut to MAX_TITLE bytes and compared with
--   patterns, never shown.

local M = {}

M.MAX_TITLE = 200

-- Order matters: the first kind whose patterns match wins. `label` is the key
-- of the skip button text in hikari-i18n.
local KINDS = {
	{
		name = 'openings', label = 'skip_opening', requires_next = true,
		patterns = {'^op ', '^op$', ' op$', '^opening$', ' opening$',
			'^opening %- ', '^opening – ', '^opening — ', '^opening:', '^opening %(', '^opening %[',
			'^opening theme', '^opening song'},
		words = {'オープニング'},
	},
	{
		name = 'intros', label = 'skip_intro', requires_next = true,
		patterns = {'^intro$', ' intro$', '^avant$', '^prologue$', '^アバン$', '^アバンタイトル$'},
		words = {},
	},
	{
		name = 'endings', label = 'skip_ending',
		patterns = {'^ed ', '^ed$', ' ed$', '^ending ', '^ending$', ' ending$',
			'^credits$', '^credits ', ' credits$'},
		words = {'エンディング'},
	},
	{
		name = 'recaps', label = 'skip_recap', requires_next = true,
		patterns = {'^recap$', '^recap ', ' recap$', '^previously$', '^previously%.', '^previously…',
			'^previously on$', '^previously on ', '^previously on%.', '^previously on…'},
		words = {'あらすじ'},
	},
	{
		name = 'outros', label = 'skip_outro',
		patterns = {'^outro$', ' outro$', '^closing$', '^closing ', '^preview$', '^pv$',
			'^予告$', '^次回予告$', '^次回予告 ', '^次回予告　', '^次回予告「'},
		words = {},
	},
}

-- Opening early in the file, ending later (see the header).
M.EARLY_SHARE = 0.3
local THEME_SONGS = {'^主題歌$'}

local function copy(list)
	local out = {}
	for i, value in ipairs(list) do out[i] = value end
	return out
end

-- A fresh copy of the kinds, every one enabled.
function M.kinds()
	local out = {}
	for i, kind in ipairs(KINDS) do
		out[i] = {
			name = kind.name, label = kind.label, requires_next = kind.requires_next, enabled = true,
			patterns = copy(kind.patterns), words = copy(kind.words),
		}
	end
	return out
end

-- Kind for a chapter title, or nil. Lower-case, trimmed, cut to MAX_TITLE.
-- With `all`, kinds turned off (enabled = false) count too. `share`: where
-- the chapter starts, as a share of the file (0 to 1), or nil when not known;
-- only a theme song needs it.
function M.classify(kinds, title, all, share)
	if type(title) ~= 'string' then return nil end
	local text = title:sub(1, M.MAX_TITLE):lower():gsub('^%s+', ''):gsub('%s+$', '')
	for _, kind in ipairs(kinds) do
		if kind.enabled or all then
			for _, pattern in ipairs(kind.patterns) do
				local ok, found = pcall(string.find, text, pattern)
				if ok and found then return kind end
			end
			for _, word in ipairs(kind.words) do
				if text:find(word, 1, true) then return kind end
			end
		end
	end
	if type(share) ~= 'number' or share ~= share then return nil end
	for _, pattern in ipairs(THEME_SONGS) do
		if text:find(pattern) then
			local name = share < M.EARLY_SHARE and 'openings' or 'endings'
			for _, kind in ipairs(kinds) do
				if kind.name == name and (kind.enabled or all) then return kind end
			end
			return nil
		end
	end
	return nil
end

return M
