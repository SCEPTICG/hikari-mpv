-- hikari-i18n: every text hikari shows, in the 13 languages of uosc 5.13, and
-- the language in use. Shared by all hikari scripts; not a script itself.
--
-- Languages: English (the base) and de es fr it pl pt ro ru tr uk zh-HK zh-hans,
-- the same as uosc 5.13 (src/uosc/intl/), so hikari and uosc can always speak
-- the same one. Palette names are proper names and are not translated.
--
-- Usage (see the loader at the top of each hikari script):
--   i18n.t('skip_opening')                      -> 'Saltar opening ›'
--   i18n.t('update_notice', {version = '0.5.0'}) -> 'hikari 0.5.0 disponible · Alt+u'
--   i18n.on_change(function(lang, variant) ... end) -> after a language switch
--
-- Decisions:
-- - Why ~~/script-modules and a loader in each script: single-file mpv scripts
--   do not get any mpv folder in Lua's package.path (mpv 0.32+, checked with
--   mpv 0.40), so a plain require('hikari-i18n') would fail. Each script puts
--   the expanded `~~/script-modules` in front of package.path for this one
--   require and restores it right after. `~~` is mpv's config folder, also
--   for mpv.net and AnimeJaNai (portable_config). The folder is not scripts/:
--   mpv would load every .lua there as a script of its own.
-- - The language is the `hikari-language` script option (`script-opts`), set by
--   ~~/hikari-language.conf (included from mpv.conf; written by the installer
--   and by hikari-language.lua). Every script sees it from its very first line,
--   so nothing starts in the wrong language. A switch at run time changes the
--   option (`change-list script-opts append`), every script observes
--   `options/script-opts` and on_change callbacks run when the entry it
--   resolves to changes.
-- - Entries and texts: the option holds one entry of the language menu
--   (VARIANTS): a language, or a regional variant of one (`es-ES`, `es-419`,
--   `pt-BR`, `pt-PT`). Both variants of a language read the same texts
--   (i18n.language() is `es` for either); they only differ in the tracks
--   hikari-media-language.lua prefers. i18n.variant() is the entry itself. A
--   value without a region (`es`, `pt`: what hikari 0.5 saved) is the
--   language's default variant (REGIONAL), so old choices keep working.
-- - No option, or `auto`: the system language from LC_ALL, LC_MESSAGES or LANG
--   (the first one set, as the C library does), with its region for the
--   variant (`es_MX.UTF-8` -> es-419). On Windows and for apps started from
--   the macOS Finder those are usually unset: English. The installers write
--   the real system language into hikari-language.conf, so this only matters
--   for copies made by hand.
-- - Fallbacks: a text missing in a language is the English one; an unknown
--   language is English; an unknown key is the key itself (and a warning).
-- - Placeholders are `{name}`, replaced from a table, never through
--   string.format: a translation can move them around, and a value with `%`
--   in it stays as it is.

local msg = require('mp.msg')

local M = {}

M.OPTION = 'hikari-language'
M.DEFAULT = 'en'

-- Menu order, with each name in its own language.
M.LANGUAGES = {
	{code = 'en', name = 'English'},
	{code = 'es', name = 'Español'},
	{code = 'de', name = 'Deutsch'},
	{code = 'fr', name = 'Français'},
	{code = 'it', name = 'Italiano'},
	{code = 'pl', name = 'Polski'},
	{code = 'pt', name = 'Português'},
	{code = 'ro', name = 'Română'},
	{code = 'ru', name = 'Русский'},
	{code = 'tr', name = 'Türkçe'},
	{code = 'uk', name = 'Українська'},
	{code = 'zh-HK', name = '中文（香港）'},
	{code = 'zh-hans', name = '简体中文'},
}
local BY_CODE = {}
for _, language in ipairs(M.LANGUAGES) do BY_CODE[language.code] = language end

-- The entries of the language menu, in its order, each with its name in its
-- own language and the language of its texts. Spanish and Portuguese come
-- twice, once per regional variant (see REGIONAL).
M.VARIANTS = {}
for _, language in ipairs(M.LANGUAGES) do
	if language.code == 'es' then
		M.VARIANTS[#M.VARIANTS + 1] = {code = 'es-ES', name = 'Español (España)', language = 'es'}
		M.VARIANTS[#M.VARIANTS + 1] = {code = 'es-419', name = 'Español (Latinoamérica)', language = 'es'}
	elseif language.code == 'pt' then
		M.VARIANTS[#M.VARIANTS + 1] = {code = 'pt-BR', name = 'Português (Brasil)', language = 'pt'}
		M.VARIANTS[#M.VARIANTS + 1] = {code = 'pt-PT', name = 'Português (Portugal)', language = 'pt'}
	else
		M.VARIANTS[#M.VARIANTS + 1] = {code = language.code, name = language.name, language = language.code}
	end
end
local VARIANT_BY_CODE = {}
for _, variant in ipairs(M.VARIANTS) do VARIANT_BY_CODE[variant.code] = variant end

-- Regional variants, per language of the texts:
-- - default: the variant of a locale or a saved choice without a region
--   (`es`, `pt.UTF-8`, hikari 0.5's `es`).
-- - rest: the variant of a region that no variant lists (`es_MX`, `es-AR`,
--   `pt_AO`).
-- - untagged: the variant of a track tagged with the bare language (`es`,
--   `spa`) whose title says nothing either; nil when such a track could be
--   either. Crunchyroll tags both Spanish tracks `es` and only titles the
--   Latin American one ("Spanish(Latin_America)" next to "Spanish"), so a
--   bare Spanish track counts as Spain's ("not the Latin American one").
--   Portuguese has no such habit.
-- - variants: per variant, its regions (ISO 3166 codes or UN M.49 numbers,
--   upper case) and the words that tell its tracks apart by their title
--   (found anywhere in the lower-cased title; `tokens` only as a whole word).
M.REGIONAL = {
	es = {
		default = 'es-ES', rest = 'es-419', untagged = 'es-ES',
		variants = {
			['es-ES'] = {regions = {ES = true},
				words = {'españa', 'espana', 'spain', 'castilian', 'castellano', '[esp]', 'europe'}},
			['es-419'] = {regions = {['419'] = true},
				words = {'latin', 'latam', 'américa', 'america', '419'}},
		},
	},
	pt = {
		default = 'pt-BR', rest = 'pt-PT',
		variants = {
			['pt-BR'] = {regions = {BR = true}, words = {'brazil', 'brasil'}, tokens = {'br'}},
			['pt-PT'] = {regions = {PT = true}, words = {'portugal', 'europe'}},
		},
	},
}

-- key -> {language code -> text}. `en` must be there for every key (the tests
-- check it). Keep tooltip_* free of `,` and `?`: uosc's `controls` option uses
-- them as separators.
local STRINGS = {
	-- Shared ---------------------------------------------------------------
	active = {
		en = 'active', es = 'activa', de = 'aktiv', fr = 'active', it = 'attiva', pl = 'aktywna',
		pt = 'ativa', ro = 'activă', ru = 'активна', tr = 'etkin', uk = 'активна',
		['zh-HK'] = '使用中', ['zh-hans'] = '使用中',
	},
	current = {
		en = 'current', es = 'actual', de = 'aktuell', fr = 'actuelle', it = 'attuale', pl = 'bieżąca',
		pt = 'atual', ro = 'curentă', ru = 'текущая', tr = 'geçerli', uk = 'поточна',
		['zh-HK'] = '目前', ['zh-hans'] = '当前',
	},
	-- Decimal separator for numbers shown in menus (speeds).
	decimal_separator = {
		en = '.', es = ',', de = ',', fr = ',', it = ',', pl = ',', pt = ',', ro = ',', ru = ',',
		tr = ',', uk = ',', ['zh-HK'] = '.', ['zh-hans'] = '.',
	},
	-- A menu without uosc on an mpv too old for its own selector
	-- (script-modules/hikari-menu.lua).
	menu_needs_uosc = {
		en = 'This menu needs uosc or mpv 0.39 or later', es = 'Este menú necesita uosc o mpv 0.39 o posterior',
		de = 'Dieses Menü braucht uosc oder mpv 0.39 oder neuer',
		fr = 'Ce menu nécessite uosc ou mpv 0.39 ou plus récent',
		it = 'Questo menu richiede uosc o mpv 0.39 o successivo', pl = 'To menu wymaga uosc albo mpv 0.39 lub nowszego',
		pt = 'Este menu precisa do uosc ou do mpv 0.39 ou posterior',
		ro = 'Acest meniu necesită uosc sau mpv 0.39 ori mai nou', ru = 'Для этого меню нужен uosc или mpv 0.39 и новее',
		tr = 'Bu menü için uosc ya da mpv 0.39 veya üstü gerekir', uk = 'Для цього меню потрібен uosc або mpv 0.39 чи новіший',
		['zh-HK'] = '此選單需要 uosc 或 mpv 0.39 或以上版本', ['zh-hans'] = '此菜单需要 uosc 或 mpv 0.39 及以上版本',
	},

	-- Tooltips of hikari's buttons in uosc's controls bar (hikari-language.lua)
	tooltip_subs = {
		en = 'Subtitle style', es = 'Subtítulos', de = 'Untertitelstil', fr = 'Style des sous-titres',
		it = 'Stile sottotitoli', pl = 'Styl napisów', pt = 'Estilo das legendas', ro = 'Stil subtitrări',
		ru = 'Стиль субтитров', tr = 'Altyazı stili', uk = 'Стиль субтитрів',
		['zh-HK'] = '字幕樣式', ['zh-hans'] = '字幕样式',
	},
	tooltip_upscale = {
		en = 'Upscaling', es = 'Escalado', de = 'Hochskalierung', fr = 'Mise à l’échelle', it = 'Upscaling',
		pl = 'Skalowanie', pt = 'Ampliação', ro = 'Scalare', ru = 'Масштабирование', tr = 'Ölçekleme',
		uk = 'Масштабування', ['zh-HK'] = '畫質增強', ['zh-hans'] = '画质增强',
	},
	tooltip_speed = {
		en = 'Speed', es = 'Velocidad', de = 'Geschwindigkeit', fr = 'Vitesse', it = 'Velocità', pl = 'Prędkość',
		pt = 'Velocidade', ro = 'Viteză', ru = 'Скорость', tr = 'Hız', uk = 'Швидкість',
		['zh-HK'] = '播放速度', ['zh-hans'] = '播放速度',
	},
	tooltip_resume = {
		en = 'Continue watching', es = 'Seguir viendo', de = 'Weiterschauen', fr = 'Reprendre la lecture',
		it = 'Continua a guardare', pl = 'Oglądaj dalej', pt = 'Continuar assistindo', ro = 'Continuă vizionarea',
		ru = 'Продолжить просмотр', tr = 'İzlemeye devam et', uk = 'Продовжити перегляд',
		['zh-HK'] = '繼續觀看', ['zh-hans'] = '继续观看',
	},
	tooltip_palettes = {
		en = 'Palettes', es = 'Paletas', de = 'Farbpaletten', fr = 'Palettes', it = 'Palette', pl = 'Palety',
		pt = 'Paletas', ro = 'Palete', ru = 'Палитры', tr = 'Paletler', uk = 'Палітри',
		['zh-HK'] = '配色方案', ['zh-hans'] = '配色方案',
	},
	tooltip_update = {
		en = 'Update hikari', es = 'Actualizar hikari', de = 'hikari aktualisieren', fr = 'Mettre à jour hikari',
		it = 'Aggiorna hikari', pl = 'Aktualizuj hikari', pt = 'Atualizar hikari', ro = 'Actualizează hikari',
		ru = 'Обновить hikari', tr = 'hikari’yi güncelle', uk = 'Оновити hikari',
		['zh-HK'] = '更新 hikari', ['zh-hans'] = '更新 hikari',
	},
	-- The automatic skip menu (hikari-skip.lua; also suji's set-button) and the
	-- language menu: the same words as their titles.
	tooltip_skip = {
		en = 'Automatic skip', es = 'Salto automático', de = 'Automatisch überspringen', fr = 'Saut automatique',
		it = 'Salto automatico', pl = 'Automatyczne pomijanie', pt = 'Pular automaticamente', ro = 'Sărire automată',
		ru = 'Автопропуск', tr = 'Otomatik atlama', uk = 'Автопропуск',
		['zh-HK'] = '自動跳過', ['zh-hans'] = '自动跳过',
	},
	tooltip_language = {
		en = 'Language', es = 'Idioma', de = 'Sprache', fr = 'Langue', it = 'Lingua', pl = 'Język',
		pt = 'Idioma', ro = 'Limbă', ru = 'Язык', tr = 'Dil', uk = 'Мова',
		['zh-HK'] = '語言', ['zh-hans'] = '语言',
	},

	-- Language menu (hikari-language.lua) ------------------------------------
	language_title = {
		en = 'Language', es = 'Idioma', de = 'Sprache', fr = 'Langue', it = 'Lingua', pl = 'Język',
		pt = 'Idioma', ro = 'Limbă', ru = 'Язык', tr = 'Dil', uk = 'Мова',
		['zh-HK'] = '語言', ['zh-hans'] = '语言',
	},
	language_restart = {
		en = 'Restart mpv to translate the uosc menus too',
		es = 'Reinicia mpv para traducir también los menús de uosc',
		de = 'mpv neu starten, um auch die uosc-Menüs zu übersetzen',
		fr = 'Redémarrez mpv pour traduire aussi les menus d’uosc',
		it = 'Riavvia mpv per tradurre anche i menu di uosc',
		pl = 'Uruchom ponownie mpv, aby przetłumaczyć też menu uosc',
		pt = 'Reinicie o mpv para traduzir também os menus do uosc',
		ro = 'Repornește mpv pentru a traduce și meniurile uosc',
		ru = 'Перезапустите mpv, чтобы перевести и меню uosc',
		tr = 'uosc menülerini de çevirmek için mpv’yi yeniden başlatın',
		uk = 'Перезапустіть mpv, щоб перекласти й меню uosc',
		['zh-HK'] = '重新啟動 mpv 後，uosc 的選單也會切換語言',
		['zh-hans'] = '重启 mpv 后，uosc 的菜单也会切换语言',
	},
	language_save_failed = {
		en = 'hikari: could not save the language', es = 'hikari: no se pudo guardar el idioma',
		de = 'hikari: Sprache konnte nicht gespeichert werden', fr = 'hikari : impossible d’enregistrer la langue',
		it = 'hikari: impossibile salvare la lingua', pl = 'hikari: nie udało się zapisać języka',
		pt = 'hikari: não foi possível salvar o idioma', ro = 'hikari: limba nu a putut fi salvată',
		ru = 'hikari: не удалось сохранить язык', tr = 'hikari: dil kaydedilemedi',
		uk = 'hikari: не вдалося зберегти мову', ['zh-HK'] = 'hikari：無法儲存語言',
		['zh-hans'] = 'hikari：无法保存语言',
	},

	-- Palettes (hikari-palettes.lua) -----------------------------------------
	palettes_title = {
		en = 'Palettes', es = 'Paletas', de = 'Farbpaletten', fr = 'Palettes', it = 'Palette', pl = 'Palety',
		pt = 'Paletas', ro = 'Palete', ru = 'Палитры', tr = 'Paletler', uk = 'Палітри',
		['zh-HK'] = '配色方案', ['zh-hans'] = '配色方案',
	},
	palettes_group_dark = {
		en = 'Dark', es = 'Oscuras', de = 'Dunkel', fr = 'Sombres', it = 'Scure', pl = 'Ciemne', pt = 'Escuras',
		ro = 'Întunecate', ru = 'Тёмные', tr = 'Koyu', uk = 'Темні', ['zh-HK'] = '深色', ['zh-hans'] = '深色',
	},
	palettes_group_light = {
		en = 'Light', es = 'Claras', de = 'Hell', fr = 'Claires', it = 'Chiare', pl = 'Jasne', pt = 'Claras',
		ro = 'Luminoase', ru = 'Светлые', tr = 'Açık', uk = 'Світлі', ['zh-HK'] = '淺色', ['zh-hans'] = '浅色',
	},
	palettes_group_custom = {
		en = 'Custom', es = 'Propia', de = 'Eigene', fr = 'Personnelle', it = 'Personale', pl = 'Własna',
		pt = 'Própria', ro = 'Proprie', ru = 'Своя', tr = 'Kişisel', uk = 'Власна',
		['zh-HK'] = '自訂', ['zh-hans'] = '自定义',
	},
	-- The light variants of two palettes: the name stays, "light" is translated.
	palette_gruvbox_light = {
		en = 'Gruvbox Light', es = 'Gruvbox claro', de = 'Gruvbox hell', fr = 'Gruvbox clair', it = 'Gruvbox chiaro',
		pl = 'Gruvbox jasny', pt = 'Gruvbox claro', ro = 'Gruvbox luminos', ru = 'Gruvbox светлая',
		tr = 'Gruvbox açık', uk = 'Gruvbox світла', ['zh-HK'] = 'Gruvbox 淺色', ['zh-hans'] = 'Gruvbox 浅色',
	},
	palette_solarized_light = {
		en = 'Solarized Light', es = 'Solarized claro', de = 'Solarized hell', fr = 'Solarized clair',
		it = 'Solarized chiaro', pl = 'Solarized jasny', pt = 'Solarized claro', ro = 'Solarized luminos',
		ru = 'Solarized светлая', tr = 'Solarized açık', uk = 'Solarized світла',
		['zh-HK'] = 'Solarized 淺色', ['zh-hans'] = 'Solarized 浅色',
	},
	-- hikari's own palettes after 80s and 90s anime.
	palettes_group_retro = {
		en = 'Retro', es = 'Retro', de = 'Retro', fr = 'Rétro', it = 'Retrò', pl = 'Retro', pt = 'Retrô',
		ro = 'Retro', ru = 'Ретро', tr = 'Retro', uk = 'Ретро', ['zh-HK'] = '復古', ['zh-hans'] = '复古',
	},
	palette_cel_light = {
		en = 'Cel Light', es = 'Cel claro', de = 'Cel hell', fr = 'Cel clair', it = 'Cel chiaro',
		pl = 'Cel jasny', pt = 'Cel claro', ro = 'Cel luminos', ru = 'Cel светлая',
		tr = 'Cel açık', uk = 'Cel світла', ['zh-HK'] = 'Cel 淺色', ['zh-hans'] = 'Cel 浅色',
	},
	-- The side bars of a 4:3 episode on a wider screen, at the end of the palette menu.
	palettes_group_bars = {
		en = 'Side bars (4:3)', es = 'Barras laterales (4:3)', de = 'Seitenbalken (4:3)',
		fr = 'Bandes latérales (4:3)', it = 'Bande laterali (4:3)', pl = 'Pasy boczne (4:3)',
		pt = 'Barras laterais (4:3)', ro = 'Benzi laterale (4:3)', ru = 'Боковые поля (4:3)',
		tr = 'Yan bantlar (4:3)', uk = 'Бічні поля (4:3)', ['zh-HK'] = '畫面兩側 (4:3)', ['zh-hans'] = '画面两侧 (4:3)',
	},
	bars_black = {
		en = 'Black', es = 'Negras', de = 'Schwarz', fr = 'Noires', it = 'Nere', pl = 'Czarne', pt = 'Pretas',
		ro = 'Negre', ru = 'Чёрные', tr = 'Siyah', uk = 'Чорні', ['zh-HK'] = '黑色', ['zh-hans'] = '黑色',
	},
	bars_palette = {
		en = 'Palette colour', es = 'Color de la paleta', de = 'Palettenfarbe', fr = 'Couleur de la palette',
		it = 'Colore della palette', pl = 'Kolor palety', pt = 'Cor da paleta', ro = 'Culoarea paletei',
		ru = 'Цвет палитры', tr = 'Palet rengi', uk = 'Колір палітри',
		['zh-HK'] = '配色方案顏色', ['zh-hans'] = '配色方案颜色',
	},
	bars_stripes = {
		en = 'Retro stripes', es = 'Franjas retro', de = 'Retro-Streifen', fr = 'Rayures rétro',
		it = 'Strisce retrò', pl = 'Paski retro', pt = 'Listras retrô', ro = 'Dungi retro',
		ru = 'Ретро-полосы', tr = 'Retro şeritler', uk = 'Ретро-смуги',
		['zh-HK'] = '復古條紋', ['zh-hans'] = '复古条纹',
	},
	-- First line of the palette menu in mpv's own selector, when uosc is not there.
	palettes_need_uosc = {
		en = 'Palettes change the colours of uosc', es = 'Las paletas cambian los colores de uosc',
		de = 'Farbpaletten ändern die Farben von uosc', fr = 'Les palettes changent les couleurs d’uosc',
		it = 'Le palette cambiano i colori di uosc', pl = 'Palety zmieniają kolory uosc',
		pt = 'As paletas mudam as cores do uosc', ro = 'Paletele schimbă culorile uosc',
		ru = 'Палитры меняют цвета uosc', tr = 'Paletler uosc’un renklerini değiştirir',
		uk = 'Палітри змінюють кольори uosc', ['zh-HK'] = '配色方案會改變 uosc 的顏色',
		['zh-hans'] = '配色方案会改变 uosc 的颜色',
	},
	-- First line of the palette menu in suji: there a palette only sets the accent.
	palettes_suji_accent = {
		en = 'With suji, the palette changes the accent colour', es = 'Con suji, la paleta cambia el color de acento',
		de = 'Mit suji ändert die Farbpalette die Akzentfarbe', fr = 'Avec suji, la palette change la couleur d’accent',
		it = 'Con suji, la palette cambia il colore di accento', pl = 'W suji paleta zmienia kolor akcentu',
		pt = 'Com o suji, a paleta muda a cor de destaque', ro = 'Cu suji, paleta schimbă culoarea de accent',
		ru = 'В suji палитра меняет цвет акцента', tr = 'suji ile palet vurgu rengini değiştirir',
		uk = 'У suji палітра змінює колір акценту', ['zh-HK'] = '在 suji 中，配色方案會改變強調色',
		['zh-hans'] = '在 suji 中，配色方案会改变强调色',
	},
	palettes_save_failed = {
		en = 'hikari: could not save the palette', es = 'hikari: no se pudo guardar la paleta',
		de = 'hikari: Palette konnte nicht gespeichert werden', fr = 'hikari : impossible d’enregistrer la palette',
		it = 'hikari: impossibile salvare la palette', pl = 'hikari: nie udało się zapisać palety',
		pt = 'hikari: não foi possível salvar a paleta', ro = 'hikari: paleta nu a putut fi salvată',
		ru = 'hikari: не удалось сохранить палитру', tr = 'hikari: palet kaydedilemedi',
		uk = 'hikari: не вдалося зберегти палітру', ['zh-HK'] = 'hikari：無法儲存配色方案',
		['zh-hans'] = 'hikari：无法保存配色方案',
	},

	-- Subtitles (hikari-subs.lua) --------------------------------------------
	subs_title = {
		en = 'Subtitle style', es = 'Subtítulos', de = 'Untertitelstil', fr = 'Style des sous-titres',
		it = 'Stile sottotitoli', pl = 'Styl napisów', pt = 'Estilo das legendas', ro = 'Stil subtitrări',
		ru = 'Стиль субтитров', tr = 'Altyazı stili', uk = 'Стиль субтитрів',
		['zh-HK'] = '字幕樣式', ['zh-hans'] = '字幕样式',
	},
	subs_group_style = {
		en = 'Style', es = 'Estilo', de = 'Stil', fr = 'Style', it = 'Stile', pl = 'Styl', pt = 'Estilo',
		ro = 'Stil', ru = 'Стиль', tr = 'Stil', uk = 'Стиль', ['zh-HK'] = '樣式', ['zh-hans'] = '样式',
	},
	subs_group_size = {
		en = 'Size', es = 'Tamaño', de = 'Größe', fr = 'Taille', it = 'Dimensione', pl = 'Rozmiar', pt = 'Tamanho',
		ro = 'Mărime', ru = 'Размер', tr = 'Boyut', uk = 'Розмір', ['zh-HK'] = '大小', ['zh-hans'] = '大小',
	},
	subs_group_height = {
		en = 'Height', es = 'Altura', de = 'Höhe', fr = 'Hauteur', it = 'Altezza', pl = 'Wysokość', pt = 'Altura',
		ro = 'Înălțime', ru = 'Высота', tr = 'Yükseklik', uk = 'Висота', ['zh-HK'] = '高度', ['zh-hans'] = '高度',
	},
	subs_style_original = {
		en = 'Original', es = 'Original', de = 'Original', fr = 'Original', it = 'Originale', pl = 'Oryginalny',
		pt = 'Original', ro = 'Original', ru = 'Оригинальный', tr = 'Orijinal', uk = 'Оригінальний',
		['zh-HK'] = '原始', ['zh-hans'] = '原始',
	},
	subs_style_dark_box = {
		en = 'Dark box', es = 'Caja oscura', de = 'Dunkle Box', fr = 'Boîte sombre', it = 'Riquadro scuro',
		pl = 'Ciemne tło', pt = 'Caixa escura', ro = 'Casetă întunecată', ru = 'Тёмная подложка',
		tr = 'Koyu kutu', uk = 'Темна підкладка', ['zh-HK'] = '深色底框', ['zh-hans'] = '深色底框',
	},
	subs_style_thick_outline = {
		en = 'Thick outline', es = 'Borde grueso', de = 'Dicker Rand', fr = 'Contour épais', it = 'Bordo spesso',
		pl = 'Gruby kontur', pt = 'Contorno grosso', ro = 'Contur gros', ru = 'Толстый контур',
		tr = 'Kalın kenar', uk = 'Товстий контур', ['zh-HK'] = '粗邊框', ['zh-hans'] = '粗描边',
	},
	subs_style_yellow = {
		en = 'Classic yellow', es = 'Amarillo clásico', de = 'Klassisches Gelb', fr = 'Jaune classique',
		it = 'Giallo classico', pl = 'Klasyczny żółty', pt = 'Amarelo clássico', ro = 'Galben clasic',
		ru = 'Классический жёлтый', tr = 'Klasik sarı', uk = 'Класичний жовтий',
		['zh-HK'] = '經典黃色', ['zh-hans'] = '经典黄色',
	},
	subs_size_small = {
		en = 'Small', es = 'Pequeño', de = 'Klein', fr = 'Petite', it = 'Piccola', pl = 'Mały', pt = 'Pequeno',
		ro = 'Mică', ru = 'Маленький', tr = 'Küçük', uk = 'Малий', ['zh-HK'] = '小', ['zh-hans'] = '小',
	},
	subs_size_normal = {
		en = 'Normal', es = 'Normal', de = 'Normal', fr = 'Normale', it = 'Normale', pl = 'Normalny',
		pt = 'Normal', ro = 'Normală', ru = 'Обычный', tr = 'Normal', uk = 'Звичайний',
		['zh-HK'] = '正常', ['zh-hans'] = '正常',
	},
	subs_size_large = {
		en = 'Large', es = 'Grande', de = 'Groß', fr = 'Grande', it = 'Grande', pl = 'Duży', pt = 'Grande',
		ro = 'Mare', ru = 'Большой', tr = 'Büyük', uk = 'Великий', ['zh-HK'] = '大', ['zh-hans'] = '大',
	},
	subs_size_xlarge = {
		en = 'Extra large', es = 'Muy grande', de = 'Sehr groß', fr = 'Très grande', it = 'Molto grande',
		pl = 'Bardzo duży', pt = 'Muito grande', ro = 'Foarte mare', ru = 'Очень большой', tr = 'Çok büyük',
		uk = 'Дуже великий', ['zh-HK'] = '特大', ['zh-hans'] = '特大',
	},
	subs_height_normal = {
		en = 'Normal', es = 'Normal', de = 'Normal', fr = 'Normale', it = 'Normale', pl = 'Normalna',
		pt = 'Normal', ro = 'Normală', ru = 'Обычная', tr = 'Normal', uk = 'Звичайна',
		['zh-HK'] = '正常', ['zh-hans'] = '正常',
	},
	subs_height_raised = {
		en = 'A little higher', es = 'Un poco más arriba', de = 'Etwas höher', fr = 'Un peu plus haut',
		it = 'Un po’ più in alto', pl = 'Trochę wyżej', pt = 'Um pouco mais acima', ro = 'Puțin mai sus',
		ru = 'Чуть выше', tr = 'Biraz daha yukarı', uk = 'Трохи вище',
		['zh-HK'] = '稍微靠上', ['zh-hans'] = '稍微靠上',
	},
	subs_height_high = {
		en = 'Higher', es = 'Más arriba', de = 'Höher', fr = 'Plus haut', it = 'Più in alto', pl = 'Wyżej',
		pt = 'Mais acima', ro = 'Mai sus', ru = 'Выше', tr = 'Daha yukarı', uk = 'Вище',
		['zh-HK'] = '更靠上', ['zh-hans'] = '更靠上',
	},
	subs_note = {
		en = 'Styles only change SRT; ASS keeps its own',
		es = 'Los estilos solo cambian SRT; los ASS conservan el suyo',
		de = 'Stile ändern nur SRT; ASS behält seinen eigenen',
		fr = 'Les styles ne changent que les SRT ; les ASS gardent le leur',
		it = 'Gli stili cambiano solo gli SRT; gli ASS mantengono il proprio',
		pl = 'Style zmieniają tylko SRT; ASS zachowują własny',
		pt = 'Os estilos só mudam SRT; ASS mantém o seu',
		ro = 'Stilurile schimbă doar SRT; ASS își păstrează stilul',
		ru = 'Стили меняют только SRT; ASS сохраняют свой',
		tr = 'Stiller yalnızca SRT’yi değiştirir; ASS kendi stilini korur',
		uk = 'Стилі змінюють лише SRT; ASS зберігають свій',
		['zh-HK'] = '樣式只會更改 SRT；ASS 保留自身樣式',
		['zh-hans'] = '样式仅更改 SRT；ASS 保留自身样式',
	},
	subs_save_failed = {
		en = 'hikari: could not save the subtitle style', es = 'hikari: no se pudo guardar el estilo de subtítulos',
		de = 'hikari: Untertitelstil konnte nicht gespeichert werden',
		fr = 'hikari : impossible d’enregistrer le style des sous-titres',
		it = 'hikari: impossibile salvare lo stile dei sottotitoli',
		pl = 'hikari: nie udało się zapisać stylu napisów',
		pt = 'hikari: não foi possível salvar o estilo das legendas',
		ro = 'hikari: stilul subtitrărilor nu a putut fi salvat',
		ru = 'hikari: не удалось сохранить стиль субтитров', tr = 'hikari: altyazı stili kaydedilemedi',
		uk = 'hikari: не вдалося зберегти стиль субтитрів', ['zh-HK'] = 'hikari：無法儲存字幕樣式',
		['zh-hans'] = 'hikari：无法保存字幕样式',
	},

	-- Speed (hikari-speed.lua) -----------------------------------------------
	speed_title = {
		en = 'Speed', es = 'Velocidad', de = 'Geschwindigkeit', fr = 'Vitesse', it = 'Velocità', pl = 'Prędkość',
		pt = 'Velocidade', ro = 'Viteză', ru = 'Скорость', tr = 'Hız', uk = 'Швидкість',
		['zh-HK'] = '播放速度', ['zh-hans'] = '播放速度',
	},
	speed_normal = {
		en = '{speed} (normal)', es = '{speed} (normal)', de = '{speed} (normal)', fr = '{speed} (normale)',
		it = '{speed} (normale)', pl = '{speed} (normalna)', pt = '{speed} (normal)', ro = '{speed} (normală)',
		ru = '{speed} (обычная)', tr = '{speed} (normal)', uk = '{speed} (звичайна)',
		['zh-HK'] = '{speed}（正常）', ['zh-hans'] = '{speed}（正常）',
	},

	-- mpv:// links (hikari-links.lua) ----------------------------------------
	link_rejected = {
		en = 'This mpv:// link has no web address (http or https): not opened',
		es = 'Este enlace mpv:// no lleva una dirección web (http o https): no se abre',
		de = 'Dieser mpv://-Link enthält keine Webadresse (http oder https): nicht geöffnet',
		fr = 'Ce lien mpv:// ne contient pas d’adresse web (http ou https) : non ouvert',
		it = 'Questo link mpv:// non contiene un indirizzo web (http o https): non aperto',
		pl = 'Ten link mpv:// nie zawiera adresu internetowego (http lub https): nie otwarto',
		pt = 'Este link mpv:// não tem um endereço web (http ou https): não foi aberto',
		ro = 'Acest link mpv:// nu conține o adresă web (http sau https): nu a fost deschis',
		ru = 'В этой ссылке mpv:// нет веб-адреса (http или https): не открыто',
		tr = 'Bu mpv:// bağlantısında web adresi yok (http veya https): açılmadı',
		uk = 'У цьому посиланні mpv:// немає вебадреси (http або https): не відкрито',
		['zh-HK'] = '此 mpv:// 連結沒有網址（http 或 https）：未開啟',
		['zh-hans'] = '此 mpv:// 链接没有网址（http 或 https）：未打开',
	},

	-- Subtitle lines (hikari-sublines.lua) -----------------------------------
	sublines_title = {
		en = 'Subtitle lines', es = 'Líneas de los subtítulos', de = 'Untertitelzeilen', fr = 'Répliques des sous-titres',
		it = 'Battute dei sottotitoli', pl = 'Kwestie z napisów', pt = 'Falas das legendas', ro = 'Replicile subtitrării',
		ru = 'Реплики субтитров', tr = 'Altyazı satırları', uk = 'Репліки субтитрів',
		['zh-HK'] = '字幕對白', ['zh-hans'] = '字幕台词',
	},
	-- The entry of the subtitle menu (hikari-subs.lua) that opens the list above.
	sublines_open = {
		en = 'Search subtitle lines', es = 'Buscar en los subtítulos', de = 'In den Untertiteln suchen',
		fr = 'Rechercher dans les sous-titres', it = 'Cerca nei sottotitoli', pl = 'Szukaj w napisach',
		pt = 'Pesquisar nas legendas', ro = 'Caută în subtitrare', ru = 'Поиск по субтитрам', tr = 'Altyazılarda ara',
		uk = 'Пошук у субтитрах', ['zh-HK'] = '搜尋字幕', ['zh-hans'] = '搜索字幕',
	},
	sublines_no_track = {
		en = 'No subtitles to search', es = 'No hay subtítulos en los que buscar', de = 'Keine Untertitel zum Durchsuchen',
		fr = 'Aucun sous-titre à parcourir', it = 'Nessun sottotitolo in cui cercare', pl = 'Brak napisów do przeszukania',
		pt = 'Não há legendas para pesquisar', ro = 'Nu există subtitrări în care să cauți',
		ru = 'Нет субтитров для поиска', tr = 'Aranacak altyazı yok', uk = 'Немає субтитрів для пошуку',
		['zh-HK'] = '沒有可搜尋的字幕', ['zh-hans'] = '没有可搜索的字幕',
	},
	-- PGS, VobSub, DVB: pictures, with no text mpv can read.
	sublines_image = {
		en = 'These subtitles are pictures (PGS, VobSub): there is no text to search',
		es = 'Estos subtítulos son imágenes (PGS, VobSub): no hay texto en el que buscar',
		de = 'Diese Untertitel sind Bilder (PGS, VobSub): kein Text zum Durchsuchen',
		fr = 'Ces sous-titres sont des images (PGS, VobSub) : aucun texte à rechercher',
		it = 'Questi sottotitoli sono immagini (PGS, VobSub): non c’è testo in cui cercare',
		pl = 'Te napisy są obrazami (PGS, VobSub): nie ma w nich tekstu do przeszukania',
		pt = 'Estas legendas são imagens (PGS, VobSub): não há texto para pesquisar',
		ro = 'Aceste subtitrări sunt imagini (PGS, VobSub): nu există text de căutat',
		ru = 'Эти субтитры — картинки (PGS, VobSub): в них нет текста для поиска',
		tr = 'Bu altyazılar görüntü (PGS, VobSub): aranacak metin yok',
		uk = 'Ці субтитри — зображення (PGS, VobSub): у них немає тексту для пошуку',
		['zh-HK'] = '這些字幕是圖像（PGS、VobSub），沒有可搜尋的文字',
		['zh-hans'] = '这些字幕是图像（PGS、VobSub），没有可搜索的文字',
	},
	-- While ffmpeg reads the subtitles inside the video.
	sublines_loading = {
		en = 'Loading…', es = 'Cargando…', de = 'Wird geladen…', fr = 'Chargement…', it = 'Caricamento…',
		pl = 'Wczytywanie…', pt = 'Carregando…', ro = 'Se încarcă…', ru = 'Загрузка…', tr = 'Yükleniyor…',
		uk = 'Завантаження…', ['zh-HK'] = '載入中…', ['zh-hans'] = '加载中…',
	},
	-- First row of the list when it only has the lines mpv has read so far
	-- (subtitles inside the video without ffmpeg, a stream).
	sublines_partial = {
		en = 'Only the lines read so far: some may be missing',
		es = 'Solo las líneas leídas hasta ahora: puede faltar alguna',
		de = 'Nur die bisher gelesenen Zeilen: einige können fehlen',
		fr = 'Seules les répliques lues jusqu’ici : il peut en manquer',
		it = 'Solo le battute lette finora: alcune potrebbero mancare',
		pl = 'Tylko kwestie wczytane do tej pory: części może brakować',
		pt = 'Só as falas lidas até agora: algumas podem faltar',
		ro = 'Doar replicile citite până acum: unele pot lipsi',
		ru = 'Только уже прочитанные реплики: некоторых может не быть',
		tr = 'Yalnızca şimdiye kadar okunan satırlar: bazıları eksik olabilir',
		uk = 'Лише вже прочитані репліки: деяких може бракувати',
		['zh-HK'] = '只有目前已讀取的對白，可能有遺漏', ['zh-hans'] = '只有目前已读取的台词，可能有遗漏',
	},
	-- A stream, or subtitles mpv has not read yet.
	sublines_empty = {
		en = 'No subtitle lines loaded yet', es = 'Todavía no hay líneas de subtítulos cargadas',
		de = 'Noch keine Untertitelzeilen geladen', fr = 'Aucune réplique de sous-titres chargée pour l’instant',
		it = 'Nessuna battuta dei sottotitoli ancora caricata', pl = 'Nie wczytano jeszcze żadnych kwestii z napisów',
		pt = 'Ainda não há falas das legendas carregadas', ro = 'Încă nu s-a încărcat nicio replică din subtitrare',
		ru = 'Реплики субтитров ещё не загружены', tr = 'Henüz altyazı satırı yüklenmedi',
		uk = 'Репліки субтитрів ще не завантажені', ['zh-HK'] = '尚未載入字幕對白', ['zh-hans'] = '尚未加载字幕台词',
	},

	-- Continue watching (hikari-resume.lua) ----------------------------------
	resume_title = {
		en = 'Continue watching', es = 'Seguir viendo', de = 'Weiterschauen', fr = 'Reprendre la lecture',
		it = 'Continua a guardare', pl = 'Oglądaj dalej', pt = 'Continuar assistindo', ro = 'Continuă vizionarea',
		ru = 'Продолжить просмотр', tr = 'İzlemeye devam et', uk = 'Продовжити перегляд',
		['zh-HK'] = '繼續觀看', ['zh-hans'] = '继续观看',
	},
	-- {time}: where it was left, `12:34` or `1:02:03`.
	resume_continue = {
		en = 'Continue from {time}', es = 'Continuar desde {time}', de = 'Fortsetzen ab {time}',
		fr = 'Reprendre à {time}', it = 'Riprendi da {time}', pl = 'Wznów od {time}', pt = 'Continuar de {time}',
		ro = 'Continuă de la {time}', ru = 'Продолжить с {time}', tr = '{time} noktasından devam et',
		uk = 'Продовжити з {time}', ['zh-HK'] = '從 {time} 繼續', ['zh-hans'] = '从 {time} 继续',
	},
	resume_start_over = {
		en = 'Start from the beginning', es = 'Empezar desde el principio', de = 'Von vorne beginnen',
		fr = 'Recommencer depuis le début', it = 'Ricomincia dall’inizio', pl = 'Zacznij od początku',
		pt = 'Começar do início', ro = 'Începe de la început', ru = 'Начать сначала', tr = 'Baştan başla',
		uk = 'Почати спочатку', ['zh-HK'] = '從頭開始', ['zh-hans'] = '从头开始',
	},
	-- A file of the list that cannot be found now (a NAS not mounted, deleted).
	resume_unavailable = {
		en = 'Not available', es = 'No disponible', de = 'Nicht verfügbar', fr = 'Indisponible',
		it = 'Non disponibile', pl = 'Niedostępny', pt = 'Indisponível', ro = 'Indisponibil', ru = 'Недоступен',
		tr = 'Erişilemiyor', uk = 'Недоступний', ['zh-HK'] = '無法存取', ['zh-hans'] = '无法访问',
	},
	-- A series watched to the end whose next episode is in its folder: the row
	-- opens that episode (`Next · today`).
	resume_next = {
		en = 'Next', es = 'Siguiente', de = 'Nächste Folge', fr = 'Suivant', it = 'Successivo', pl = 'Następny',
		pt = 'Próximo', ro = 'Următorul', ru = 'Следующая', tr = 'Sıradaki', uk = 'Наступна',
		['zh-HK'] = '下一集', ['zh-hans'] = '下一集',
	},
	-- A series watched to the end with no next episode yet (`Up to date · today`).
	resume_up_to_date = {
		en = 'Up to date', es = 'Al día', de = 'Alles gesehen', fr = 'À jour', it = 'In pari', pl = 'Na bieżąco',
		pt = 'Em dia', ro = 'La zi', ru = 'Всё просмотрено', tr = 'Güncel', uk = 'Усе переглянуто',
		['zh-HK'] = '已追上', ['zh-hans'] = '已追上',
	},
	resume_clear = {
		en = 'Clear history', es = 'Borrar historial', de = 'Verlauf löschen', fr = 'Effacer l’historique',
		it = 'Cancella cronologia', pl = 'Wyczyść historię', pt = 'Limpar histórico', ro = 'Șterge istoricul',
		ru = 'Очистить историю', tr = 'Geçmişi temizle', uk = 'Очистити історію',
		['zh-HK'] = '清除記錄', ['zh-hans'] = '清除记录',
	},
	-- The menu opened (Alt+r) with nothing in the list.
	resume_empty = {
		en = 'Nothing to continue', es = 'No hay nada a medias', de = 'Nichts zum Weiterschauen',
		fr = 'Rien à reprendre', it = 'Niente da riprendere', pl = 'Nie ma nic do dokończenia',
		pt = 'Nada para continuar', ro = 'Nimic de continuat', ru = 'Нечего продолжать',
		tr = 'Devam edilecek bir şey yok', uk = 'Немає чого продовжувати',
		['zh-HK'] = '沒有未看完的影片', ['zh-hans'] = '没有未看完的视频',
	},
	-- When a file of the list was last watched: today, yesterday, or a date
	-- (`12 oct`, with the year only when it is not this year's). No "N days
	-- ago": the plurals of Russian, Polish and Ukrainian would need rules.
	resume_today = {
		en = 'today', es = 'hoy', de = 'heute', fr = 'aujourd’hui', it = 'oggi', pl = 'dzisiaj', pt = 'hoje',
		ro = 'azi', ru = 'сегодня', tr = 'bugün', uk = 'сьогодні', ['zh-HK'] = '今日', ['zh-hans'] = '今天',
	},
	resume_yesterday = {
		en = 'yesterday', es = 'ayer', de = 'gestern', fr = 'hier', it = 'ieri', pl = 'wczoraj', pt = 'ontem',
		ro = 'ieri', ru = 'вчера', tr = 'dün', uk = 'учора', ['zh-HK'] = '昨日', ['zh-hans'] = '昨天',
	},
	resume_date = {
		en = '{month} {day}', es = '{day} {month}', de = '{day}. {month}', fr = '{day} {month}',
		it = '{day} {month}', pl = '{day} {month}', pt = '{day} {month}', ro = '{day} {month}',
		ru = '{day} {month}', tr = '{day} {month}', uk = '{day} {month}',
		['zh-HK'] = '{month}{day}日', ['zh-hans'] = '{month}{day}日',
	},
	resume_date_year = {
		en = '{month} {day}, {year}', es = '{day} {month} {year}', de = '{day}. {month} {year}',
		fr = '{day} {month} {year}', it = '{day} {month} {year}', pl = '{day} {month} {year}',
		pt = '{day} {month} {year}', ro = '{day} {month} {year}', ru = '{day} {month} {year}',
		tr = '{day} {month} {year}', uk = '{day} {month} {year}',
		['zh-HK'] = '{year}年{month}{day}日', ['zh-hans'] = '{year}年{month}{day}日',
	},
	-- Abbreviated months for resume_date, as each language writes them after a
	-- day number (genitive in Polish, Russian and Ukrainian).
	resume_month_1 = {
		en = 'Jan', es = 'ene', de = 'Jan.', fr = 'janv.', it = 'gen', pl = 'sty',
		pt = 'jan', ro = 'ian.', ru = 'янв.', tr = 'Oca', uk = 'січ.', ['zh-HK'] = '1月', ['zh-hans'] = '1月',
	},
	resume_month_2 = {
		en = 'Feb', es = 'feb', de = 'Feb.', fr = 'févr.', it = 'feb', pl = 'lut',
		pt = 'fev', ro = 'feb.', ru = 'февр.', tr = 'Şub', uk = 'лют.', ['zh-HK'] = '2月', ['zh-hans'] = '2月',
	},
	resume_month_3 = {
		en = 'Mar', es = 'mar', de = 'März', fr = 'mars', it = 'mar', pl = 'mar',
		pt = 'mar', ro = 'mar.', ru = 'мар.', tr = 'Mar', uk = 'бер.', ['zh-HK'] = '3月', ['zh-hans'] = '3月',
	},
	resume_month_4 = {
		en = 'Apr', es = 'abr', de = 'Apr.', fr = 'avr.', it = 'apr', pl = 'kwi',
		pt = 'abr', ro = 'apr.', ru = 'апр.', tr = 'Nis', uk = 'квіт.', ['zh-HK'] = '4月', ['zh-hans'] = '4月',
	},
	resume_month_5 = {
		en = 'May', es = 'may', de = 'Mai', fr = 'mai', it = 'mag', pl = 'maj',
		pt = 'mai', ro = 'mai', ru = 'мая', tr = 'May', uk = 'трав.', ['zh-HK'] = '5月', ['zh-hans'] = '5月',
	},
	resume_month_6 = {
		en = 'Jun', es = 'jun', de = 'Juni', fr = 'juin', it = 'giu', pl = 'cze',
		pt = 'jun', ro = 'iun.', ru = 'июн.', tr = 'Haz', uk = 'черв.', ['zh-HK'] = '6月', ['zh-hans'] = '6月',
	},
	resume_month_7 = {
		en = 'Jul', es = 'jul', de = 'Juli', fr = 'juil.', it = 'lug', pl = 'lip',
		pt = 'jul', ro = 'iul.', ru = 'июл.', tr = 'Tem', uk = 'лип.', ['zh-HK'] = '7月', ['zh-hans'] = '7月',
	},
	resume_month_8 = {
		en = 'Aug', es = 'ago', de = 'Aug.', fr = 'août', it = 'ago', pl = 'sie',
		pt = 'ago', ro = 'aug.', ru = 'авг.', tr = 'Ağu', uk = 'серп.', ['zh-HK'] = '8月', ['zh-hans'] = '8月',
	},
	resume_month_9 = {
		en = 'Sep', es = 'sept', de = 'Sept.', fr = 'sept.', it = 'set', pl = 'wrz',
		pt = 'set', ro = 'sept.', ru = 'сент.', tr = 'Eyl', uk = 'вер.', ['zh-HK'] = '9月', ['zh-hans'] = '9月',
	},
	resume_month_10 = {
		en = 'Oct', es = 'oct', de = 'Okt.', fr = 'oct.', it = 'ott', pl = 'paź',
		pt = 'out', ro = 'oct.', ru = 'окт.', tr = 'Eki', uk = 'жовт.', ['zh-HK'] = '10月', ['zh-hans'] = '10月',
	},
	resume_month_11 = {
		en = 'Nov', es = 'nov', de = 'Nov.', fr = 'nov.', it = 'nov', pl = 'lis',
		pt = 'nov', ro = 'nov.', ru = 'нояб.', tr = 'Kas', uk = 'лист.', ['zh-HK'] = '11月', ['zh-hans'] = '11月',
	},
	resume_month_12 = {
		en = 'Dec', es = 'dic', de = 'Dez.', fr = 'déc.', it = 'dic', pl = 'gru',
		pt = 'dez', ro = 'dec.', ru = 'дек.', tr = 'Ara', uk = 'груд.', ['zh-HK'] = '12月', ['zh-hans'] = '12月',
	},

	-- Upscaling (hikari-upscale.lua) -----------------------------------------
	upscale_title = {
		en = 'Upscaling (Anime4K)', es = 'Escalado (Anime4K)', de = 'Hochskalierung (Anime4K)',
		fr = 'Mise à l’échelle (Anime4K)', it = 'Upscaling (Anime4K)', pl = 'Skalowanie (Anime4K)',
		pt = 'Ampliação (Anime4K)', ro = 'Scalare (Anime4K)', ru = 'Масштабирование (Anime4K)',
		tr = 'Ölçekleme (Anime4K)', uk = 'Масштабування (Anime4K)',
		['zh-HK'] = '畫質增強 (Anime4K)', ['zh-hans'] = '画质增强 (Anime4K)',
	},
	upscale_group_mode = {
		en = 'Mode', es = 'Modo', de = 'Modus', fr = 'Mode', it = 'Modalità', pl = 'Tryb', pt = 'Modo',
		ro = 'Mod', ru = 'Режим', tr = 'Mod', uk = 'Режим', ['zh-HK'] = '模式', ['zh-hans'] = '模式',
	},
	upscale_group_quality = {
		en = 'Quality', es = 'Calidad', de = 'Qualität', fr = 'Qualité', it = 'Qualità', pl = 'Jakość',
		pt = 'Qualidade', ro = 'Calitate', ru = 'Качество', tr = 'Kalite', uk = 'Якість',
		['zh-HK'] = '質素', ['zh-hans'] = '质量',
	},
	upscale_mode_off = {
		en = 'Off', es = 'Apagado', de = 'Aus', fr = 'Désactivé', it = 'Spento', pl = 'Wyłączone',
		pt = 'Desligado', ro = 'Oprit', ru = 'Выключено', tr = 'Kapalı', uk = 'Вимкнено',
		['zh-HK'] = '關閉', ['zh-hans'] = '关闭',
	},
	upscale_mode_auto = {
		en = 'Automatic', es = 'Automático', de = 'Automatisch', fr = 'Automatique', it = 'Automatico',
		pl = 'Automatyczny', pt = 'Automático', ro = 'Automat', ru = 'Автоматически', tr = 'Otomatik',
		uk = 'Автоматично', ['zh-HK'] = '自動', ['zh-hans'] = '自动',
	},
	-- {name}: A, B, C, A+A, B+B or C+A.
	upscale_mode_named = {
		en = 'Mode {name}', es = 'Modo {name}', de = 'Modus {name}', fr = 'Mode {name}', it = 'Modalità {name}',
		pl = 'Tryb {name}', pt = 'Modo {name}', ro = 'Mod {name}', ru = 'Режим {name}', tr = 'Mod {name}',
		uk = 'Режим {name}', ['zh-HK'] = '模式 {name}', ['zh-hans'] = '模式 {name}',
	},
	upscale_hint_off = {
		en = 'no Anime4K', es = 'sin Anime4K', de = 'ohne Anime4K', fr = 'sans Anime4K', it = 'senza Anime4K',
		pl = 'bez Anime4K', pt = 'sem Anime4K', ro = 'fără Anime4K', ru = 'без Anime4K', tr = 'Anime4K yok',
		uk = 'без Anime4K', ['zh-HK'] = '不使用 Anime4K', ['zh-hans'] = '不使用 Anime4K',
	},
	upscale_hint_auto = {
		en = 'C, B or A+A by resolution', es = 'C, B o A+A según la resolución',
		de = 'C, B oder A+A je nach Auflösung', fr = 'C, B ou A+A selon la résolution',
		it = 'C, B o A+A in base alla risoluzione', pl = 'C, B lub A+A zależnie od rozdzielczości',
		pt = 'C, B ou A+A conforme a resolução', ro = 'C, B sau A+A după rezoluție',
		ru = 'C, B или A+A по разрешению', tr = 'çözünürlüğe göre C, B veya A+A',
		uk = 'C, B або A+A залежно від роздільності', ['zh-HK'] = '按解像度選擇 C、B 或 A+A',
		['zh-hans'] = '根据分辨率选择 C、B 或 A+A',
	},
	upscale_hint_a = {
		en = '1080p blurry or compressed', es = '1080p borroso o comprimido', de = '1080p unscharf oder komprimiert',
		fr = '1080p flou ou compressé', it = '1080p sfocato o compresso', pl = '1080p rozmyte lub skompresowane',
		pt = '1080p desfocado ou comprimido', ro = '1080p neclar sau comprimat', ru = '1080p размытое или сжатое',
		tr = '1080p bulanık veya sıkıştırılmış', uk = '1080p розмите або стиснене',
		['zh-HK'] = '模糊或壓縮的 1080p', ['zh-hans'] = '模糊或压缩的 1080p',
	},
	upscale_hint_b = {
		en = '720p, jagged edges', es = '720p, bordes dentados', de = '720p, gezackte Kanten',
		fr = '720p, bords crénelés', it = '720p, bordi seghettati', pl = '720p, poszarpane krawędzie',
		pt = '720p, bordas serrilhadas', ro = '720p, margini zimțate', ru = '720p, зубчатые края',
		tr = '720p, tırtıklı kenarlar', uk = '720p, зубчасті краї',
		['zh-HK'] = '720p，邊緣鋸齒', ['zh-hans'] = '720p，边缘锯齿',
	},
	upscale_hint_c = {
		en = 'clean SD (480p), images', es = 'SD (480p) limpio, imágenes', de = 'sauberes SD (480p), Bilder',
		fr = 'SD (480p) propre, images', it = 'SD (480p) pulito, immagini', pl = 'czyste SD (480p), obrazy',
		pt = 'SD (480p) limpo, imagens', ro = 'SD (480p) curat, imagini', ru = 'чистое SD (480p), изображения',
		tr = 'temiz SD (480p), görseller', uk = 'чисте SD (480p), зображення',
		['zh-HK'] = '乾淨的 SD (480p)，圖片', ['zh-hans'] = '干净的 SD (480p)，图片',
	},
	-- {mode}: A, B or C.
	upscale_hint_double = {
		en = 'like {mode}, sharper, slower', es = 'como {mode}, más nítido, más lento',
		de = 'wie {mode}, schärfer, langsamer', fr = 'comme {mode}, plus net, plus lent',
		it = 'come {mode}, più nitido, più lento', pl = 'jak {mode}, ostrzej, wolniej',
		pt = 'como {mode}, mais nítido, mais lento', ro = 'ca {mode}, mai clar, mai lent',
		ru = 'как {mode}, чётче, медленнее', tr = '{mode} gibi, daha keskin, daha yavaş',
		uk = 'як {mode}, чіткіше, повільніше', ['zh-HK'] = '同 {mode}，更銳利，更慢',
		['zh-hans'] = '同 {mode}，更锐利，更慢',
	},
	upscale_quality_hq = {
		en = 'High', es = 'Alta', de = 'Hoch', fr = 'Haute', it = 'Alta', pl = 'Wysoka', pt = 'Alta',
		ro = 'Înaltă', ru = 'Высокое', tr = 'Yüksek', uk = 'Висока', ['zh-HK'] = '高', ['zh-hans'] = '高',
	},
	upscale_quality_hq_hint = {
		en = 'powerful graphics cards', es = 'gráficas potentes', de = 'starke Grafikkarten',
		fr = 'cartes graphiques puissantes', it = 'schede video potenti', pl = 'mocne karty graficzne',
		pt = 'placas de vídeo potentes', ro = 'plăci video puternice', ru = 'мощные видеокарты',
		tr = 'güçlü ekran kartları', uk = 'потужні відеокарти',
		['zh-HK'] = '效能強的顯示卡', ['zh-hans'] = '性能强的显卡',
	},
	upscale_quality_hq_osd = {
		en = 'High quality', es = 'Alta calidad', de = 'Hohe Qualität', fr = 'Haute qualité', it = 'Alta qualità',
		pl = 'Wysoka jakość', pt = 'Alta qualidade', ro = 'Calitate înaltă', ru = 'Высокое качество',
		tr = 'Yüksek kalite', uk = 'Висока якість', ['zh-HK'] = '高質素', ['zh-hans'] = '高质量',
	},
	upscale_quality_fast = {
		en = 'Fast', es = 'Rápida', de = 'Schnell', fr = 'Rapide', it = 'Veloce', pl = 'Szybka', pt = 'Rápida',
		ro = 'Rapidă', ru = 'Быстрое', tr = 'Hızlı', uk = 'Швидка', ['zh-HK'] = '快速', ['zh-hans'] = '快速',
	},
	upscale_quality_fast_hint = {
		en = 'modest graphics cards', es = 'gráficas modestas', de = 'einfache Grafikkarten',
		fr = 'cartes graphiques modestes', it = 'schede video modeste', pl = 'słabsze karty graficzne',
		pt = 'placas de vídeo modestas', ro = 'plăci video modeste', ru = 'слабые видеокарты',
		tr = 'mütevazı ekran kartları', uk = 'слабші відеокарти',
		['zh-HK'] = '效能一般的顯示卡', ['zh-hans'] = '性能一般的显卡',
	},
	upscale_quality_fast_osd = {
		en = 'Fast', es = 'Rápido', de = 'Schnell', fr = 'Rapide', it = 'Veloce', pl = 'Szybka', pt = 'Rápido',
		ro = 'Rapid', ru = 'Быстро', tr = 'Hızlı', uk = 'Швидко', ['zh-HK'] = '快速', ['zh-hans'] = '快速',
	},
	upscale_no_video = {
		en = 'no video', es = 'sin vídeo', de = 'kein Video', fr = 'pas de vidéo', it = 'nessun video',
		pl = 'brak wideo', pt = 'sem vídeo', ro = 'fără video', ru = 'нет видео', tr = 'video yok',
		uk = 'немає відео', ['zh-HK'] = '沒有影片', ['zh-hans'] = '无视频',
	},
	upscale_no_shaders = {
		en = 'no shaders', es = 'sin shaders', de = 'keine Shader', fr = 'pas de shaders', it = 'nessuno shader',
		pl = 'bez shaderów', pt = 'sem shaders', ro = 'fără shadere', ru = 'без шейдеров', tr = 'shader yok',
		uk = 'без шейдерів', ['zh-HK'] = '不使用著色器', ['zh-hans'] = '不使用着色器',
	},
	-- {detail}: what "Automatic" picked, e.g. "B, 720p".
	upscale_auto_now = {
		en = 'now: {detail}', es = 'ahora: {detail}', de = 'jetzt: {detail}', fr = 'maintenant : {detail}',
		it = 'ora: {detail}', pl = 'teraz: {detail}', pt = 'agora: {detail}', ro = 'acum: {detail}',
		ru = 'сейчас: {detail}', tr = 'şimdi: {detail}', uk = 'зараз: {detail}',
		['zh-HK'] = '目前：{detail}', ['zh-hans'] = '当前：{detail}',
	},
	upscale_osd_off = {
		en = 'Anime4K: off', es = 'Anime4K: apagado', de = 'Anime4K: aus', fr = 'Anime4K : désactivé',
		it = 'Anime4K: spento', pl = 'Anime4K: wyłączone', pt = 'Anime4K: desligado', ro = 'Anime4K: oprit',
		ru = 'Anime4K: выключено', tr = 'Anime4K: kapalı', uk = 'Anime4K: вимкнено',
		['zh-HK'] = 'Anime4K：已關閉', ['zh-hans'] = 'Anime4K：已关闭',
	},
	upscale_not_installed_menu = {
		en = 'Anime4K is not installed: run the installer',
		es = 'Anime4K no está instalado: ejecuta el instalador',
		de = 'Anime4K ist nicht installiert: Installer ausführen',
		fr = 'Anime4K n’est pas installé : lancez l’installateur',
		it = 'Anime4K non è installato: esegui il programma di installazione',
		pl = 'Anime4K nie jest zainstalowany: uruchom instalator',
		pt = 'Anime4K não está instalado: execute o instalador',
		ro = 'Anime4K nu este instalat: rulează programul de instalare',
		ru = 'Anime4K не установлен: запустите установщик',
		tr = 'Anime4K kurulu değil: yükleyiciyi çalıştırın',
		uk = 'Anime4K не встановлено: запустіть інсталятор',
		['zh-HK'] = '未安裝 Anime4K：請執行安裝程式',
		['zh-hans'] = '未安装 Anime4K：请运行安装程序',
	},
	upscale_not_installed_osd = {
		en = 'Anime4K is not installed: run the hikari installer',
		es = 'Anime4K no está instalado: ejecuta el instalador de hikari',
		de = 'Anime4K ist nicht installiert: hikari-Installer ausführen',
		fr = 'Anime4K n’est pas installé : lancez l’installateur de hikari',
		it = 'Anime4K non è installato: esegui il programma di installazione di hikari',
		pl = 'Anime4K nie jest zainstalowany: uruchom instalator hikari',
		pt = 'Anime4K não está instalado: execute o instalador do hikari',
		ro = 'Anime4K nu este instalat: rulează programul de instalare hikari',
		ru = 'Anime4K не установлен: запустите установщик hikari',
		tr = 'Anime4K kurulu değil: hikari yükleyicisini çalıştırın',
		uk = 'Anime4K не встановлено: запустіть інсталятор hikari',
		['zh-HK'] = '未安裝 Anime4K：請執行 hikari 安裝程式',
		['zh-hans'] = '未安装 Anime4K：请运行 hikari 安装程序',
	},
	upscale_save_failed = {
		en = 'hikari: could not save the upscaling', es = 'hikari: no se pudo guardar el escalado',
		de = 'hikari: Hochskalierung konnte nicht gespeichert werden',
		fr = 'hikari : impossible d’enregistrer la mise à l’échelle',
		it = 'hikari: impossibile salvare l’upscaling', pl = 'hikari: nie udało się zapisać skalowania',
		pt = 'hikari: não foi possível salvar a ampliação', ro = 'hikari: scalarea nu a putut fi salvată',
		ru = 'hikari: не удалось сохранить масштабирование', tr = 'hikari: ölçekleme kaydedilemedi',
		uk = 'hikari: не вдалося зберегти масштабування', ['zh-HK'] = 'hikari：無法儲存畫質增強設定',
		['zh-hans'] = 'hikari：无法保存画质增强设置',
	},
	-- On battery. {detail}: what runs, e.g. "Mode A, Fast".
	upscale_battery_menu = {
		en = 'On battery: {detail}', es = 'En batería: {detail}', de = 'Im Akkubetrieb: {detail}',
		fr = 'Sur batterie : {detail}', it = 'A batteria: {detail}', pl = 'Na baterii: {detail}',
		pt = 'Na bateria: {detail}', ro = 'Pe baterie: {detail}', ru = 'От батареи: {detail}',
		tr = 'Pilde: {detail}', uk = 'Від батареї: {detail}', ['zh-HK'] = '使用電池：{detail}',
		['zh-hans'] = '使用电池：{detail}',
	},
	upscale_battery_on = {
		en = 'Anime4K: on battery, lighter ({detail})', es = 'Anime4K: en batería, más ligero ({detail})',
		de = 'Anime4K: Akkubetrieb, sparsamer ({detail})', fr = 'Anime4K : sur batterie, plus léger ({detail})',
		it = 'Anime4K: a batteria, più leggero ({detail})', pl = 'Anime4K: na baterii, lżejszy ({detail})',
		pt = 'Anime4K: na bateria, mais leve ({detail})', ro = 'Anime4K: pe baterie, mai ușor ({detail})',
		ru = 'Anime4K: от батареи, облегчённый ({detail})', tr = 'Anime4K: pilde, daha hafif ({detail})',
		uk = 'Anime4K: від батареї, полегшений ({detail})', ['zh-HK'] = 'Anime4K：使用電池，已減輕負載 ({detail})',
		['zh-hans'] = 'Anime4K：使用电池，已减轻负载 ({detail})',
	},
	upscale_battery_off = {
		en = 'Anime4K: plugged in ({detail})', es = 'Anime4K: conectado a la corriente ({detail})',
		de = 'Anime4K: am Netz ({detail})', fr = 'Anime4K : sur secteur ({detail})',
		it = 'Anime4K: collegato alla corrente ({detail})', pl = 'Anime4K: zasilanie sieciowe ({detail})',
		pt = 'Anime4K: ligado à tomada ({detail})', ro = 'Anime4K: conectat la priză ({detail})',
		ru = 'Anime4K: от сети ({detail})', tr = 'Anime4K: prize takılı ({detail})',
		uk = 'Anime4K: від мережі ({detail})', ['zh-HK'] = 'Anime4K：已接上電源 ({detail})',
		['zh-hans'] = 'Anime4K：已接通电源 ({detail})',
	},

	-- Update check (hikari-update.lua) ---------------------------------------
	update_notice = {
		en = 'hikari {version} is out · Alt+u', es = 'hikari {version} disponible · Alt+u',
		de = 'hikari {version} verfügbar · Alt+u', fr = 'hikari {version} disponible · Alt+u',
		it = 'hikari {version} disponibile · Alt+u', pl = 'hikari {version} dostępne · Alt+u',
		pt = 'hikari {version} disponível · Alt+u', ro = 'hikari {version} disponibil · Alt+u',
		ru = 'Доступна hikari {version} · Alt+u', tr = 'hikari {version} çıktı · Alt+u',
		uk = 'Доступна hikari {version} · Alt+u', ['zh-HK'] = 'hikari {version} 已推出 · Alt+u',
		['zh-hans'] = 'hikari {version} 已发布 · Alt+u',
	},
	update_title = {
		en = 'hikari {version} is out', es = 'hikari {version} disponible', de = 'hikari {version} verfügbar',
		fr = 'hikari {version} disponible', it = 'hikari {version} disponibile', pl = 'hikari {version} dostępne',
		pt = 'hikari {version} disponível', ro = 'hikari {version} disponibil', ru = 'Доступна hikari {version}',
		tr = 'hikari {version} çıktı', uk = 'Доступна hikari {version}', ['zh-HK'] = 'hikari {version} 已推出',
		['zh-hans'] = 'hikari {version} 已发布',
	},
	update_notes = {
		en = 'What’s new in {version}', es = 'Ver novedades de la {version}', de = 'Neuerungen in {version} ansehen',
		fr = 'Voir les nouveautés de la {version}', it = 'Novità della {version}', pl = 'Co nowego w {version}',
		pt = 'Ver novidades da {version}', ro = 'Noutățile versiunii {version}', ru = 'Что нового в {version}',
		tr = '{version} yeniliklerine bak', uk = 'Що нового в {version}',
		['zh-HK'] = '查看 {version} 的更新內容', ['zh-hans'] = '查看 {version} 的更新内容',
	},
	update_notes_hint = {
		en = 'browser', es = 'navegador', de = 'Browser', fr = 'navigateur', it = 'browser', pl = 'przeglądarka',
		pt = 'navegador', ro = 'browser', ru = 'браузер', tr = 'tarayıcı', uk = 'браузер',
		['zh-HK'] = '瀏覽器', ['zh-hans'] = '浏览器',
	},
	update_copy = {
		en = 'Copy the update command', es = 'Copiar comando de actualización', de = 'Update-Befehl kopieren',
		fr = 'Copier la commande de mise à jour', it = 'Copia il comando di aggiornamento',
		pl = 'Kopiuj polecenie aktualizacji', pt = 'Copiar comando de atualização',
		ro = 'Copiază comanda de actualizare', ru = 'Скопировать команду обновления',
		tr = 'Güncelleme komutunu kopyala', uk = 'Скопіювати команду оновлення',
		['zh-HK'] = '複製更新指令', ['zh-hans'] = '复制更新命令',
	},
	update_copy_hint_terminal = {
		en = 'terminal', es = 'terminal', de = 'Terminal', fr = 'terminal', it = 'terminale', pl = 'terminal',
		pt = 'terminal', ro = 'terminal', ru = 'терминал', tr = 'terminal', uk = 'термінал',
		['zh-HK'] = '終端機', ['zh-hans'] = '终端',
	},
	-- Installed by the AUR package: updated with yay or paru, then the hikari command.
	update_aur = {
		en = 'Update with the package manager', es = 'Actualizar con el gestor de paquetes',
		de = 'Mit dem Paketmanager aktualisieren', fr = 'Mettre à jour avec le gestionnaire de paquets',
		it = 'Aggiorna con il gestore di pacchetti', pl = 'Zaktualizuj menedżerem pakietów',
		pt = 'Atualizar com o gerenciador de pacotes', ro = 'Actualizează cu managerul de pachete',
		ru = 'Обновить через менеджер пакетов', tr = 'Paket yöneticisiyle güncelle',
		uk = 'Оновити через менеджер пакетів', ['zh-HK'] = '用套件管理員更新', ['zh-hans'] = '用包管理器更新',
	},
	update_aur_help = {
		en = 'Update the hikari-mpv package (yay -Syu or paru),\nthen run hikari in a terminal',
		es = 'Actualiza el paquete hikari-mpv (yay -Syu o paru)\ny luego ejecuta hikari en un terminal',
		de = 'Paket hikari-mpv aktualisieren (yay -Syu oder paru),\ndann hikari in einem Terminal ausführen',
		fr = 'Mettez à jour le paquet hikari-mpv (yay -Syu ou paru),\npuis lancez hikari dans un terminal',
		it = 'Aggiorna il pacchetto hikari-mpv (yay -Syu o paru),\npoi esegui hikari in un terminale',
		pl = 'Zaktualizuj pakiet hikari-mpv (yay -Syu lub paru),\na potem uruchom hikari w terminalu',
		pt = 'Atualize o pacote hikari-mpv (yay -Syu ou paru)\ne depois execute hikari em um terminal',
		ro = 'Actualizează pachetul hikari-mpv (yay -Syu sau paru),\napoi rulează hikari într-un terminal',
		ru = 'Обновите пакет hikari-mpv (yay -Syu или paru),\nзатем запустите hikari в терминале',
		tr = 'hikari-mpv paketini güncelleyin (yay -Syu veya paru),\nsonra bir terminalde hikari çalıştırın',
		uk = 'Оновіть пакет hikari-mpv (yay -Syu або paru),\nпотім запустіть hikari у терміналі',
		['zh-HK'] = '請更新 hikari-mpv 套件（yay -Syu 或 paru），\n然後在終端機中執行 hikari',
		['zh-hans'] = '请更新 hikari-mpv 软件包（yay -Syu 或 paru），\n然后在终端中运行 hikari',
	},
	-- Installed by the Debian package: no apt repository has it, so the new .deb
	-- comes from the release page, then the hikari command.
	update_deb = {
		en = 'Update with the new .deb package', es = 'Actualizar con el nuevo paquete .deb',
		de = 'Mit dem neuen .deb-Paket aktualisieren', fr = 'Mettre à jour avec le nouveau paquet .deb',
		it = 'Aggiorna con il nuovo pacchetto .deb', pl = 'Zaktualizuj nowym pakietem .deb',
		pt = 'Atualizar com o novo pacote .deb', ro = 'Actualizează cu noul pachet .deb',
		ru = 'Обновить новым пакетом .deb', tr = 'Yeni .deb paketiyle güncelle',
		uk = 'Оновити новим пакетом .deb', ['zh-HK'] = '用新的 .deb 套件更新', ['zh-hans'] = '用新的 .deb 软件包更新',
	},
	update_deb_help = {
		en = 'Download the new .deb from the release page and install it,\nthen run hikari in a terminal',
		es = 'Descarga el .deb nuevo de la página de versiones, instálalo\ny luego ejecuta hikari en un terminal',
		de = 'Neues .deb von der Release-Seite herunterladen und installieren,\ndann hikari in einem Terminal ausführen',
		fr = 'Téléchargez le nouveau .deb sur la page des versions, installez-le,\npuis lancez hikari dans un terminal',
		it = 'Scarica il nuovo .deb dalla pagina delle versioni e installalo,\npoi esegui hikari in un terminale',
		pl = 'Pobierz nowy .deb ze strony wydań i zainstaluj go,\na potem uruchom hikari w terminalu',
		pt = 'Baixe o novo .deb da página de versões, instale-o\ne depois execute hikari em um terminal',
		ro = 'Descarcă noul .deb de pe pagina versiunilor și instalează-l,\napoi rulează hikari într-un terminal',
		ru = 'Скачайте новый .deb со страницы релизов и установите его,\nзатем запустите hikari в терминале',
		tr = 'Yeni .deb dosyasını sürümler sayfasından indirip kurun,\nsonra bir terminalde hikari çalıştırın',
		uk = 'Завантажте новий .deb зі сторінки випусків і встановіть його,\nпотім запустіть hikari у терміналі',
		['zh-HK'] = '請從發佈頁面下載新的 .deb 並安裝，\n然後在終端機中執行 hikari',
		['zh-hans'] = '请从发布页面下载新的 .deb 并安装，\n然后在终端中运行 hikari',
	},
	update_dismiss = {
		en = 'Don’t remind me of this version', es = 'No avisar de esta versión',
		de = 'Für diese Version nicht mehr erinnern', fr = 'Ne plus signaler cette version',
		it = 'Non avvisare per questa versione', pl = 'Nie przypominaj o tej wersji',
		pt = 'Não avisar sobre esta versão', ro = 'Nu mai anunța această versiune',
		ru = 'Не напоминать об этой версии', tr = 'Bu sürüm için uyarma', uk = 'Не нагадувати про цю версію',
		['zh-HK'] = '不再提醒此版本', ['zh-hans'] = '不再提醒此版本',
	},
	update_dismissed_hint = {
		en = 'no more reminders', es = 'ya no se avisa', de = 'keine Erinnerung mehr', fr = 'n’est plus signalée',
		it = 'non più avvisato', pl = 'bez przypomnień', pt = 'não será avisado', ro = 'nu se mai anunță',
		ru = 'напоминания отключены', tr = 'artık uyarılmayacak', uk = 'нагадування вимкнено',
		['zh-HK'] = '已不再提醒', ['zh-hans'] = '已不再提醒',
	},
	update_unknown = {
		en = 'hikari: installed version unknown, versions are not checked',
		es = 'hikari: versión instalada desconocida, no se comprueban versiones',
		de = 'hikari: installierte Version unbekannt, Versionen werden nicht geprüft',
		fr = 'hikari : version installée inconnue, les versions ne sont pas vérifiées',
		it = 'hikari: versione installata sconosciuta, le versioni non vengono controllate',
		pl = 'hikari: nieznana zainstalowana wersja, wersje nie są sprawdzane',
		pt = 'hikari: versão instalada desconhecida, as versões não são verificadas',
		ro = 'hikari: versiune instalată necunoscută, versiunile nu sunt verificate',
		ru = 'hikari: установленная версия неизвестна, версии не проверяются',
		tr = 'hikari: kurulu sürüm bilinmiyor, sürümler denetlenmiyor',
		uk = 'hikari: встановлена версія невідома, версії не перевіряються',
		['zh-HK'] = 'hikari：已安裝版本不明，不會檢查版本',
		['zh-hans'] = 'hikari：已安装版本未知，不检查版本',
	},
	update_none = {
		en = 'hikari {version}: there is no new version', es = 'hikari {version}: no hay ninguna versión nueva',
		de = 'hikari {version}: keine neue Version', fr = 'hikari {version} : aucune nouvelle version',
		it = 'hikari {version}: nessuna nuova versione', pl = 'hikari {version}: brak nowej wersji',
		pt = 'hikari {version}: não há nenhuma versão nova', ro = 'hikari {version}: nu există nicio versiune nouă',
		ru = 'hikari {version}: новых версий нет', tr = 'hikari {version}: yeni sürüm yok',
		uk = 'hikari {version}: нових версій немає', ['zh-HK'] = 'hikari {version}：沒有新版本',
		['zh-hans'] = 'hikari {version}：没有新版本',
	},
	update_browser_failed = {
		en = 'Could not open the browser. The release notes are at:\n{url}',
		es = 'No se pudo abrir el navegador. Las novedades están en:\n{url}',
		de = 'Browser konnte nicht geöffnet werden. Die Neuerungen stehen unter:\n{url}',
		fr = 'Impossible d’ouvrir le navigateur. Les nouveautés sont ici :\n{url}',
		it = 'Impossibile aprire il browser. Le novità sono qui:\n{url}',
		pl = 'Nie udało się otworzyć przeglądarki. Nowości są tutaj:\n{url}',
		pt = 'Não foi possível abrir o navegador. As novidades estão em:\n{url}',
		ro = 'Browserul nu a putut fi deschis. Noutățile sunt la:\n{url}',
		ru = 'Не удалось открыть браузер. Новинки здесь:\n{url}',
		tr = 'Tarayıcı açılamadı. Yenilikler burada:\n{url}',
		uk = 'Не вдалося відкрити браузер. Новинки тут:\n{url}',
		['zh-HK'] = '無法開啟瀏覽器。更新內容見：\n{url}',
		['zh-hans'] = '无法打开浏览器。更新内容见：\n{url}',
	},
	update_opening = {
		en = 'Opening the {version} release notes in the browser',
		es = 'Abriendo las novedades de la {version} en el navegador',
		de = 'Neuerungen von {version} werden im Browser geöffnet',
		fr = 'Ouverture des nouveautés de la {version} dans le navigateur',
		it = 'Apertura delle novità della {version} nel browser',
		pl = 'Otwieranie nowości {version} w przeglądarce',
		pt = 'Abrindo as novidades da {version} no navegador',
		ro = 'Se deschid noutățile versiunii {version} în browser',
		ru = 'Открываю новинки {version} в браузере',
		tr = '{version} yenilikleri tarayıcıda açılıyor',
		uk = 'Відкриваю новинки {version} у браузері',
		['zh-HK'] = '正在瀏覽器中開啟 {version} 的更新內容',
		['zh-hans'] = '正在浏览器中打开 {version} 的更新内容',
	},
	update_copied_powershell = {
		en = 'Command copied: paste it in PowerShell', es = 'Comando copiado: pégalo en PowerShell',
		de = 'Befehl kopiert: in PowerShell einfügen', fr = 'Commande copiée : collez-la dans PowerShell',
		it = 'Comando copiato: incollalo in PowerShell', pl = 'Polecenie skopiowane: wklej je w PowerShell',
		pt = 'Comando copiado: cole-o no PowerShell', ro = 'Comandă copiată: lipește-o în PowerShell',
		ru = 'Команда скопирована: вставьте её в PowerShell', tr = 'Komut kopyalandı: PowerShell’e yapıştırın',
		uk = 'Команду скопійовано: вставте її в PowerShell', ['zh-HK'] = '指令已複製：請貼上到 PowerShell',
		['zh-hans'] = '命令已复制：请粘贴到 PowerShell',
	},
	update_copied_terminal = {
		en = 'Command copied: paste it in a terminal', es = 'Comando copiado: pégalo en un terminal',
		de = 'Befehl kopiert: in einem Terminal einfügen', fr = 'Commande copiée : collez-la dans un terminal',
		it = 'Comando copiato: incollalo in un terminale', pl = 'Polecenie skopiowane: wklej je w terminalu',
		pt = 'Comando copiado: cole-o em um terminal', ro = 'Comandă copiată: lipește-o într-un terminal',
		ru = 'Команда скопирована: вставьте её в терминал', tr = 'Komut kopyalandı: bir terminale yapıştırın',
		uk = 'Команду скопійовано: вставте її в термінал', ['zh-HK'] = '指令已複製：請貼上到終端機',
		['zh-hans'] = '命令已复制：请粘贴到终端',
	},
	update_copy_failed_powershell = {
		en = 'Could not copy. Type in PowerShell:\n{command}', es = 'No se pudo copiar. Escribe en PowerShell:\n{command}',
		de = 'Kopieren fehlgeschlagen. In PowerShell eingeben:\n{command}',
		fr = 'Copie impossible. Tapez dans PowerShell :\n{command}',
		it = 'Impossibile copiare. Scrivi in PowerShell:\n{command}',
		pl = 'Nie udało się skopiować. Wpisz w PowerShell:\n{command}',
		pt = 'Não foi possível copiar. Digite no PowerShell:\n{command}',
		ro = 'Copierea a eșuat. Scrie în PowerShell:\n{command}',
		ru = 'Не удалось скопировать. Введите в PowerShell:\n{command}',
		tr = 'Kopyalanamadı. PowerShell’e yazın:\n{command}',
		uk = 'Не вдалося скопіювати. Введіть у PowerShell:\n{command}',
		['zh-HK'] = '無法複製。請在 PowerShell 中輸入：\n{command}',
		['zh-hans'] = '无法复制。请在 PowerShell 中输入：\n{command}',
	},
	update_copy_failed_terminal = {
		en = 'Could not copy. Type in a terminal:\n{command}', es = 'No se pudo copiar. Escribe en un terminal:\n{command}',
		de = 'Kopieren fehlgeschlagen. In einem Terminal eingeben:\n{command}',
		fr = 'Copie impossible. Tapez dans un terminal :\n{command}',
		it = 'Impossibile copiare. Scrivi in un terminale:\n{command}',
		pl = 'Nie udało się skopiować. Wpisz w terminalu:\n{command}',
		pt = 'Não foi possível copiar. Digite em um terminal:\n{command}',
		ro = 'Copierea a eșuat. Scrie într-un terminal:\n{command}',
		ru = 'Не удалось скопировать. Введите в терминале:\n{command}',
		tr = 'Kopyalanamadı. Bir terminale yazın:\n{command}',
		uk = 'Не вдалося скопіювати. Введіть у терміналі:\n{command}',
		['zh-HK'] = '無法複製。請在終端機中輸入：\n{command}',
		['zh-hans'] = '无法复制。请在终端中输入：\n{command}',
	},
	update_dismissed = {
		en = 'hikari {version}: no more reminders', es = 'hikari {version}: no se volverá a avisar',
		de = 'hikari {version}: keine Erinnerung mehr', fr = 'hikari {version} : cette version ne sera plus signalée',
		it = 'hikari {version}: non verrà più segnalata', pl = 'hikari {version}: bez dalszych przypomnień',
		pt = 'hikari {version}: não será mais avisado', ro = 'hikari {version}: nu se va mai anunța',
		ru = 'hikari {version}: напоминаний больше не будет', tr = 'hikari {version}: artık uyarılmayacak',
		uk = 'hikari {version}: нагадувань більше не буде', ['zh-HK'] = 'hikari {version}：不再提醒',
		['zh-hans'] = 'hikari {version}：不再提醒',
	},
	-- "Update now": only in the Windows installer's hikari (mpv and hikari in
	-- one package), which can install a new version by itself.
	update_now = {
		en = 'Update now', es = 'Actualizar ahora', de = 'Jetzt aktualisieren', fr = 'Mettre à jour maintenant',
		it = 'Aggiorna ora', pl = 'Aktualizuj teraz', pt = 'Atualizar agora', ro = 'Actualizează acum',
		ru = 'Обновить сейчас', tr = 'Şimdi güncelle', uk = 'Оновити зараз',
		['zh-HK'] = '立即更新', ['zh-hans'] = '立即更新',
	},
	update_now_hint = {
		en = 'download and install', es = 'descargar e instalar', de = 'herunterladen und installieren',
		fr = 'télécharger et installer', it = 'scarica e installa', pl = 'pobierz i zainstaluj',
		pt = 'baixar e instalar', ro = 'descarcă și instalează', ru = 'скачать и установить',
		tr = 'indir ve kur', uk = 'завантажити й встановити', ['zh-HK'] = '下載並安裝', ['zh-hans'] = '下载并安装',
	},
	update_downloading = {
		en = 'Downloading hikari {version}…', es = 'Descargando hikari {version}…',
		de = 'hikari {version} wird heruntergeladen…', fr = 'Téléchargement de hikari {version}…',
		it = 'Download di hikari {version}…', pl = 'Pobieranie hikari {version}…',
		pt = 'Baixando o hikari {version}…', ro = 'Se descarcă hikari {version}…',
		ru = 'Загрузка hikari {version}…', tr = 'hikari {version} indiriliyor…', uk = 'Завантаження hikari {version}…',
		['zh-HK'] = '正在下載 hikari {version}…', ['zh-hans'] = '正在下载 hikari {version}…',
	},
	update_download_failed = {
		en = 'Could not download hikari {version}. Nothing was installed.',
		es = 'No se pudo descargar hikari {version}. No se ha instalado nada.',
		de = 'hikari {version} konnte nicht heruntergeladen werden. Es wurde nichts installiert.',
		fr = 'Impossible de télécharger hikari {version}. Rien n’a été installé.',
		it = 'Impossibile scaricare hikari {version}. Non è stato installato nulla.',
		pl = 'Nie udało się pobrać hikari {version}. Nic nie zostało zainstalowane.',
		pt = 'Não foi possível baixar o hikari {version}. Nada foi instalado.',
		ro = 'hikari {version} nu a putut fi descărcat. Nu s-a instalat nimic.',
		ru = 'Не удалось скачать hikari {version}. Ничего не установлено.',
		tr = 'hikari {version} indirilemedi. Hiçbir şey kurulmadı.',
		uk = 'Не вдалося завантажити hikari {version}. Нічого не встановлено.',
		['zh-HK'] = '無法下載 hikari {version}。沒有安裝任何內容。',
		['zh-hans'] = '无法下载 hikari {version}。没有安装任何内容。',
	},
	update_bad_signature = {
		en = 'hikari {version}: the signature of the download is not valid. Nothing was installed.',
		es = 'hikari {version}: la firma de la descarga no es válida. No se ha instalado nada.',
		de = 'hikari {version}: Die Signatur des Downloads ist ungültig. Es wurde nichts installiert.',
		fr = 'hikari {version} : la signature du téléchargement n’est pas valide. Rien n’a été installé.',
		it = 'hikari {version}: la firma del download non è valida. Non è stato installato nulla.',
		pl = 'hikari {version}: podpis pobranego pliku jest nieprawidłowy. Nic nie zostało zainstalowane.',
		pt = 'hikari {version}: a assinatura do download não é válida. Nada foi instalado.',
		ro = 'hikari {version}: semnătura descărcării nu este validă. Nu s-a instalat nimic.',
		ru = 'hikari {version}: подпись загруженного файла недействительна. Ничего не установлено.',
		tr = 'hikari {version}: indirilen dosyanın imzası geçerli değil. Hiçbir şey kurulmadı.',
		uk = 'hikari {version}: підпис завантаженого файлу недійсний. Нічого не встановлено.',
		['zh-HK'] = 'hikari {version}：下載檔案的簽章無效。沒有安裝任何內容。',
		['zh-hans'] = 'hikari {version}：下载文件的签名无效。没有安装任何内容。',
	},
	update_installing = {
		en = 'Installing hikari {version}: hikari closes now and opens again when it is done',
		es = 'Instalando hikari {version}: hikari se cierra ahora y se vuelve a abrir al terminar',
		de = 'hikari {version} wird installiert: hikari schließt sich jetzt und öffnet sich danach wieder',
		fr = 'Installation de hikari {version} : hikari se ferme et se rouvrira une fois terminé',
		it = 'Installazione di hikari {version}: hikari si chiude ora e si riapre al termine',
		pl = 'Instalowanie hikari {version}: hikari zamknie się teraz i otworzy ponownie po zakończeniu',
		pt = 'Instalando o hikari {version}: o hikari fecha agora e abre de novo ao terminar',
		ro = 'Se instalează hikari {version}: hikari se închide acum și se redeschide la final',
		ru = 'Установка hikari {version}: hikari сейчас закроется и откроется снова по завершении',
		tr = 'hikari {version} kuruluyor: hikari şimdi kapanacak ve bitince yeniden açılacak',
		uk = 'Встановлення hikari {version}: hikari зараз закриється і відкриється знову після завершення',
		['zh-HK'] = '正在安裝 hikari {version}：hikari 現在會關閉，完成後再次開啟',
		['zh-hans'] = '正在安装 hikari {version}：hikari 现在会关闭，完成后再次打开',
	},
	update_install_failed = {
		en = 'Could not start the installer of hikari {version}. Nothing was installed.',
		es = 'No se pudo abrir el instalador de hikari {version}. No se ha instalado nada.',
		de = 'Der Installer von hikari {version} konnte nicht gestartet werden. Es wurde nichts installiert.',
		fr = 'Impossible de lancer l’installateur de hikari {version}. Rien n’a été installé.',
		it = 'Impossibile avviare l’installer di hikari {version}. Non è stato installato nulla.',
		pl = 'Nie udało się uruchomić instalatora hikari {version}. Nic nie zostało zainstalowane.',
		pt = 'Não foi possível iniciar o instalador do hikari {version}. Nada foi instalado.',
		ro = 'Instalatorul hikari {version} nu a putut fi pornit. Nu s-a instalat nimic.',
		ru = 'Не удалось запустить установщик hikari {version}. Ничего не установлено.',
		tr = 'hikari {version} yükleyicisi başlatılamadı. Hiçbir şey kurulmadı.',
		uk = 'Не вдалося запустити інсталятор hikari {version}. Нічого не встановлено.',
		['zh-HK'] = '無法啟動 hikari {version} 的安裝程式。沒有安裝任何內容。',
		['zh-hans'] = '无法启动 hikari {version} 的安装程序。没有安装任何内容。',
	},

	-- Skip button (hikari-skip.lua). "Opening" and "ending" are what anime fans
	-- call them in most of these languages; Portuguese and Chinese use their own words.
	skip_opening = {
		en = 'Skip opening ›', es = 'Saltar opening ›', de = 'Opening überspringen ›', fr = 'Passer l’opening ›',
		it = 'Salta opening ›', pl = 'Pomiń opening ›', pt = 'Pular abertura ›', ro = 'Sari peste opening ›',
		ru = 'Пропустить опенинг ›', tr = 'Opening’i atla ›', uk = 'Пропустити опенінг ›',
		['zh-HK'] = '跳過片頭 ›', ['zh-hans'] = '跳过片头 ›',
	},
	skip_intro = {
		en = 'Skip intro ›', es = 'Saltar intro ›', de = 'Intro überspringen ›', fr = 'Passer l’intro ›',
		it = 'Salta intro ›', pl = 'Pomiń intro ›', pt = 'Pular introdução ›', ro = 'Sari peste intro ›',
		ru = 'Пропустить интро ›', tr = 'İntro’yu atla ›', uk = 'Пропустити інтро ›',
		['zh-HK'] = '跳過序幕 ›', ['zh-hans'] = '跳过序幕 ›',
	},
	-- The "previously on" at the start of an episode, with the word for a
	-- recap in each language (as streaming services say it); not yet checked
	-- by native speakers.
	skip_recap = {
		en = 'Skip recap ›', es = 'Saltar resumen ›', de = 'Rückblick überspringen ›', fr = 'Passer le récap ›',
		it = 'Salta riassunto ›', pl = 'Pomiń streszczenie ›', pt = 'Pular recapitulação ›', ro = 'Sari peste rezumat ›',
		ru = 'Пропустить пересказ ›', tr = 'Özeti atla ›', uk = 'Пропустити переказ ›',
		['zh-HK'] = '跳過前情提要 ›', ['zh-hans'] = '跳过前情提要 ›',
	},
	skip_ending = {
		en = 'Skip ending ›', es = 'Saltar ending ›', de = 'Ending überspringen ›', fr = 'Passer l’ending ›',
		it = 'Salta ending ›', pl = 'Pomiń ending ›', pt = 'Pular encerramento ›', ro = 'Sari peste ending ›',
		ru = 'Пропустить эндинг ›', tr = 'Ending’i atla ›', uk = 'Пропустити ендінг ›',
		['zh-HK'] = '跳過片尾 ›', ['zh-hans'] = '跳过片尾 ›',
	},
	skip_outro = {
		en = 'Skip preview ›', es = 'Saltar avance ›', de = 'Vorschau überspringen ›', fr = 'Passer l’aperçu ›',
		it = 'Salta anteprima ›', pl = 'Pomiń zapowiedź ›', pt = 'Pular prévia ›', ro = 'Sari peste previzualizare ›',
		ru = 'Пропустить превью ›', tr = 'Önizlemeyi atla ›', uk = 'Пропустити анонс ›',
		['zh-HK'] = '跳過預告 ›', ['zh-hans'] = '跳过预告 ›',
	},
	-- The button at the end of an episode when the next one is next in the playlist.
	skip_next_episode = {
		en = 'Next episode ›', es = 'Siguiente episodio ›', de = 'Nächste Folge ›', fr = 'Épisode suivant ›',
		it = 'Episodio successivo ›', pl = 'Następny odcinek ›', pt = 'Próximo episódio ›', ro = 'Episodul următor ›',
		ru = 'Следующая серия ›', tr = 'Sonraki bölüm ›', uk = 'Наступна серія ›',
		['zh-HK'] = '下一集 ›', ['zh-hans'] = '下一集 ›',
	},

	-- Automatic skip (hikari-skip.lua). The button for a few seconds after a
	-- range was skipped on its own, to go back to it: skip_undo_<kind>, the
	-- same words as skip_<kind>.
	skip_undo_opening = {
		en = '‹ Watch opening', es = '‹ Ver opening', de = '‹ Opening ansehen', fr = '‹ Voir l’opening',
		it = '‹ Guarda opening', pl = '‹ Obejrzyj opening', pt = '‹ Ver abertura', ro = '‹ Vezi opening',
		ru = '‹ Смотреть опенинг', tr = '‹ Opening’i izle', uk = '‹ Дивитися опенінг',
		['zh-HK'] = '‹ 觀看片頭', ['zh-hans'] = '‹ 观看片头',
	},
	skip_undo_intro = {
		en = '‹ Watch intro', es = '‹ Ver intro', de = '‹ Intro ansehen', fr = '‹ Voir l’intro',
		it = '‹ Guarda intro', pl = '‹ Obejrzyj intro', pt = '‹ Ver introdução', ro = '‹ Vezi intro',
		ru = '‹ Смотреть интро', tr = '‹ İntro’yu izle', uk = '‹ Дивитися інтро',
		['zh-HK'] = '‹ 觀看序幕', ['zh-hans'] = '‹ 观看序幕',
	},
	skip_undo_recap = {
		en = '‹ Watch recap', es = '‹ Ver resumen', de = '‹ Rückblick ansehen', fr = '‹ Voir le récap',
		it = '‹ Guarda riassunto', pl = '‹ Obejrzyj streszczenie', pt = '‹ Ver recapitulação', ro = '‹ Vezi rezumatul',
		ru = '‹ Смотреть пересказ', tr = '‹ Özeti izle', uk = '‹ Дивитися переказ',
		['zh-HK'] = '‹ 觀看前情提要', ['zh-hans'] = '‹ 观看前情提要',
	},
	skip_undo_ending = {
		en = '‹ Watch ending', es = '‹ Ver ending', de = '‹ Ending ansehen', fr = '‹ Voir l’ending',
		it = '‹ Guarda ending', pl = '‹ Obejrzyj ending', pt = '‹ Ver encerramento', ro = '‹ Vezi ending',
		ru = '‹ Смотреть эндинг', tr = '‹ Ending’i izle', uk = '‹ Дивитися ендінг',
		['zh-HK'] = '‹ 觀看片尾', ['zh-hans'] = '‹ 观看片尾',
	},
	skip_undo_outro = {
		en = '‹ Watch preview', es = '‹ Ver avance', de = '‹ Vorschau ansehen', fr = '‹ Voir l’aperçu',
		it = '‹ Guarda anteprima', pl = '‹ Obejrzyj zapowiedź', pt = '‹ Ver prévia', ro = '‹ Vezi previzualizarea',
		ru = '‹ Смотреть превью', tr = '‹ Önizlemeyi izle', uk = '‹ Дивитися анонс',
		['zh-HK'] = '‹ 觀看預告', ['zh-hans'] = '‹ 观看预告',
	},
	-- The short message on screen as it skips: skip_done_<kind>.
	skip_done_opening = {
		en = 'Opening skipped', es = 'Opening saltado', de = 'Opening übersprungen', fr = 'Opening passé',
		it = 'Opening saltato', pl = 'Pominięto opening', pt = 'Abertura pulada', ro = 'Opening sărit',
		ru = 'Опенинг пропущен', tr = 'Opening atlandı', uk = 'Опенінг пропущено',
		['zh-HK'] = '已跳過片頭', ['zh-hans'] = '已跳过片头',
	},
	skip_done_intro = {
		en = 'Intro skipped', es = 'Intro saltada', de = 'Intro übersprungen', fr = 'Intro passée',
		it = 'Intro saltata', pl = 'Pominięto intro', pt = 'Introdução pulada', ro = 'Intro sărit',
		ru = 'Интро пропущено', tr = 'İntro atlandı', uk = 'Інтро пропущено',
		['zh-HK'] = '已跳過序幕', ['zh-hans'] = '已跳过序幕',
	},
	skip_done_recap = {
		en = 'Recap skipped', es = 'Resumen saltado', de = 'Rückblick übersprungen', fr = 'Récap passé',
		it = 'Riassunto saltato', pl = 'Pominięto streszczenie', pt = 'Recapitulação pulada', ro = 'Rezumat sărit',
		ru = 'Пересказ пропущен', tr = 'Özet atlandı', uk = 'Переказ пропущено',
		['zh-HK'] = '已跳過前情提要', ['zh-hans'] = '已跳过前情提要',
	},
	skip_done_ending = {
		en = 'Ending skipped', es = 'Ending saltado', de = 'Ending übersprungen', fr = 'Ending passé',
		it = 'Ending saltato', pl = 'Pominięto ending', pt = 'Encerramento pulado', ro = 'Ending sărit',
		ru = 'Эндинг пропущен', tr = 'Ending atlandı', uk = 'Ендінг пропущено',
		['zh-HK'] = '已跳過片尾', ['zh-hans'] = '已跳过片尾',
	},
	skip_done_outro = {
		en = 'Preview skipped', es = 'Avance saltado', de = 'Vorschau übersprungen', fr = 'Aperçu passé',
		it = 'Anteprima saltata', pl = 'Pominięto zapowiedź', pt = 'Prévia pulada', ro = 'Previzualizare sărită',
		ru = 'Превью пропущено', tr = 'Önizleme atlandı', uk = 'Анонс пропущено',
		['zh-HK'] = '已跳過預告', ['zh-hans'] = '已跳过预告',
	},
	-- The menu (Alt+S): its title, the four modes, the message once one is
	-- picked ({mode}: one of the four) and the one when it cannot be saved.
	auto_skip_title = {
		en = 'Automatic skip', es = 'Salto automático', de = 'Automatisch überspringen', fr = 'Saut automatique',
		it = 'Salto automatico', pl = 'Automatyczne pomijanie', pt = 'Pular automaticamente', ro = 'Sărire automată',
		ru = 'Автопропуск', tr = 'Otomatik atlama', uk = 'Автопропуск',
		['zh-HK'] = '自動跳過', ['zh-hans'] = '自动跳过',
	},
	auto_skip_off = {
		en = 'Off', es = 'Desactivado', de = 'Aus', fr = 'Désactivé', it = 'Disattivato', pl = 'Wyłączone',
		pt = 'Desativado', ro = 'Dezactivat', ru = 'Выключен', tr = 'Kapalı', uk = 'Вимкнено',
		['zh-HK'] = '關閉', ['zh-hans'] = '关闭',
	},
	auto_skip_openings = {
		en = 'Openings', es = 'Openings', de = 'Openings', fr = 'Openings', it = 'Opening', pl = 'Openingi',
		pt = 'Aberturas', ro = 'Opening-uri', ru = 'Опенинги', tr = 'Opening’ler', uk = 'Опенінги',
		['zh-HK'] = '片頭', ['zh-hans'] = '片头',
	},
	auto_skip_endings = {
		en = 'Endings', es = 'Endings', de = 'Endings', fr = 'Endings', it = 'Ending', pl = 'Endingi',
		pt = 'Encerramentos', ro = 'Ending-uri', ru = 'Эндинги', tr = 'Ending’ler', uk = 'Ендінги',
		['zh-HK'] = '片尾', ['zh-hans'] = '片尾',
	},
	auto_skip_all = {
		en = 'Openings and endings', es = 'Openings y endings', de = 'Openings und Endings',
		fr = 'Openings et endings', it = 'Opening ed ending', pl = 'Openingi i endingi',
		pt = 'Aberturas e encerramentos', ro = 'Opening-uri și ending-uri', ru = 'Опенинги и эндинги',
		tr = 'Opening’ler ve ending’ler', uk = 'Опенінги та ендінги',
		['zh-HK'] = '片頭和片尾', ['zh-hans'] = '片头和片尾',
	},
	auto_skip_now = {
		en = 'Automatic skip: {mode}', es = 'Salto automático: {mode}', de = 'Automatisch überspringen: {mode}',
		fr = 'Saut automatique : {mode}', it = 'Salto automatico: {mode}', pl = 'Automatyczne pomijanie: {mode}',
		pt = 'Pular automaticamente: {mode}', ro = 'Sărire automată: {mode}', ru = 'Автопропуск: {mode}',
		tr = 'Otomatik atlama: {mode}', uk = 'Автопропуск: {mode}',
		['zh-HK'] = '自動跳過：{mode}', ['zh-hans'] = '自动跳过：{mode}',
	},
	auto_skip_save_failed = {
		en = 'hikari: could not save the automatic skip', es = 'hikari: no se pudo guardar el salto automático',
		de = 'hikari: automatisches Überspringen konnte nicht gespeichert werden',
		fr = 'hikari : impossible d’enregistrer le saut automatique',
		it = 'hikari: impossibile salvare il salto automatico',
		pl = 'hikari: nie udało się zapisać automatycznego pomijania',
		pt = 'hikari: não foi possível salvar o pulo automático',
		ro = 'hikari: sărirea automată nu a putut fi salvată',
		ru = 'hikari: не удалось сохранить автопропуск', tr = 'hikari: otomatik atlama kaydedilemedi',
		uk = 'hikari: не вдалося зберегти автопропуск', ['zh-HK'] = 'hikari：無法儲存自動跳過',
		['zh-hans'] = 'hikari：无法保存自动跳过',
	},

	-- Titles (hikari-title.lua). `Show · S1 E05`: season and episode labels.
	-- Spanish and Portuguese say temporada, Turkish bölüm; Chinese wraps the number.
	title_season = {
		en = 'S{season}', es = 'T{season}', pt = 'T{season}', ['zh-HK'] = '第{season}季', ['zh-hans'] = '第{season}季',
	},
	title_episode = {
		en = 'E{episode}', tr = 'B{episode}', ['zh-HK'] = '第{episode}集', ['zh-hans'] = '第{episode}集',
	},
	title_episodes = {
		en = 'E{first}-E{last}', tr = 'B{first}-B{last}',
		['zh-HK'] = '第{first}-{last}集', ['zh-hans'] = '第{first}-{last}集',
	},
	-- Season 0 and SP01 / Special 01: `Show · Special E03`.
	title_special = {
		en = 'Special', es = 'Especial', de = 'Special', fr = 'Spécial', it = 'Speciale', pl = 'Specjalny',
		pt = 'Especial', ro = 'Special', ru = 'Спецвыпуск', tr = 'Özel', uk = 'Спецвипуск',
		['zh-HK'] = '特別篇', ['zh-hans'] = '特别篇',
	},

	-- Screenshots (hikari-screenshots.lua). The name of the file follows the first.
	screenshot_saved = {
		en = 'Screenshot saved', es = 'Captura guardada', de = 'Bild gespeichert', fr = 'Capture enregistrée',
		it = 'Schermata salvata', pl = 'Zrzut zapisany', pt = 'Captura salva', ro = 'Captură salvată',
		ru = 'Скриншот сохранён', tr = 'Görüntü kaydedildi', uk = 'Знімок збережено',
		['zh-HK'] = '截圖已儲存', ['zh-hans'] = '截图已保存',
	},
	screenshot_failed = {
		en = 'Could not take the screenshot', es = 'No se pudo hacer la captura',
		de = 'Screenshot konnte nicht erstellt werden', fr = 'Impossible de faire la capture',
		it = 'Impossibile catturare la schermata', pl = 'Nie udało się zrobić zrzutu',
		pt = 'Não foi possível fazer a captura', ro = 'Captura nu a putut fi făcută',
		ru = 'Не удалось сделать скриншот', tr = 'Ekran görüntüsü alınamadı', uk = 'Не вдалося зробити знімок',
		['zh-HK'] = '無法截圖', ['zh-hans'] = '无法截图',
	},
}
M.STRINGS = STRINGS

-- Track languages: what hikari-media-language.lua puts in mpv's `alang` and
-- `slang` for each entry of the language menu (VARIANTS), in order of
-- preference, and the original audio of anime (Japanese) that follows in
-- `alang`.
--
-- How mpv compares them with the language of a track (misc/language.c,
-- mp_match_lang, mpv 0.40 and 0.41):
-- - The first subtag goes through a table of ISO 639 codes first, so `es`
--   already matches tracks tagged `es` and `spa`, `de` matches `ger` and
--   `deu`, `zh` matches `chi` and `zho`. The 3-letter codes are still listed
--   for mpv 0.35 and older (Debian 12, Ubuntu 22.04), which only compare the
--   strings as they are; they cost nothing in newer versions.
-- - A track whose subtags differ from an entry (or that has more subtags than
--   it) loses 1000 points per subtag, while each later entry only loses 1. So
--   with `alang=es,ja` a dub tagged `es-419` (as Crunchyroll releases tag
--   them) loses to a `jpn` track. The regional tags that real releases use
--   are therefore listed before Japanese. A region that is not listed (say
--   `es-AR`) still beats `ja-JP`, but not a bare `ja`/`jpn`.
-- - Extra subtags in an entry are ignored when the track has none: `zh-Hant`
--   matches a plain `zh`/`chi` track as well as `zh` itself would.
-- Regional variants list their own region first and the other variant last,
-- with the bare language in between: in mpv 0.36+ a track tagged `es` or
-- `spa` matches `es-ES` as well as `es` itself, so for Spain `es-ES`, `es`
-- and `spa` tie (mpv then goes by the default flag and the order of the
-- tracks) and `es-419` comes after them, and the other way round for Latin
-- America. Tracks that only the title tells apart (both `es`) are left to
-- hikari-media-language.lua. The other variant still beats Japanese: a dub
-- or subtitles with another accent rather than none. `es-MX` is the Latin
-- American tag some releases use instead of `es-419`.
-- Chinese: hikari's zh-HK is Traditional (Hong Kong, Taiwan), zh-hans
-- Simplified. Each one lists its own script and regions first, then plain
-- Chinese, then the other script last: a Chinese dub tagged with any code of
-- the list (or a shorter tag, such as `zh`) beats Japanese whatever its
-- script, and subtitles in the other script beat none. A longer tag loses to
-- `ja`/`jpn` like an unlisted region: `zh-Hans-CN` or `zh-Hant-TW` has a
-- subtag that no entry has, in both lists.
M.MEDIA_LANGUAGES = {
	en = {'en', 'eng', 'en-US', 'en-GB'},
	['es-ES'] = {'es-ES', 'es', 'spa', 'es-419', 'es-MX'},
	['es-419'] = {'es-419', 'es', 'spa', 'es-MX', 'es-ES'},
	de = {'de', 'ger', 'deu', 'de-DE'},
	fr = {'fr', 'fre', 'fra', 'fr-FR', 'fr-CA'},
	it = {'it', 'ita', 'it-IT'},
	pl = {'pl', 'pol', 'pl-PL'},
	['pt-BR'] = {'pt-BR', 'pt', 'por', 'pt-PT'},
	['pt-PT'] = {'pt-PT', 'pt', 'por', 'pt-BR'},
	ro = {'ro', 'rum', 'ron', 'ro-RO'},
	ru = {'ru', 'rus', 'ru-RU'},
	tr = {'tr', 'tur', 'tr-TR'},
	uk = {'uk', 'ukr', 'uk-UA'},
	['zh-HK'] = {'zh-Hant', 'zh-HK', 'zh-TW', 'zh', 'chi', 'zho', 'zh-Hans', 'zh-CN'},
	['zh-hans'] = {'zh-Hans', 'zh-CN', 'zh', 'chi', 'zho', 'zh-Hant', 'zh-TW'},
}
M.ORIGINAL_AUDIO = {'ja', 'jpn'}

-- The code of one of LANGUAGES for a language tag or locale name, nil when it
-- is none of them. Takes `es`, `es_ES.UTF-8`, `pt-BR`, `zh_CN`, `zh-Hant-TW`,
-- `de_DE@euro`... (case-insensitive, `_` or `-`). Chinese: Traditional (Hant,
-- Taiwan, Hong Kong, Macau) is zh-HK, anything else Simplified (zh-hans).
-- `C` and `POSIX` are no language.
function M.normalize(text)
	if type(text) ~= 'string' or #text > 64 then return nil end
	local tag = text:lower():gsub('_', '-'):match('^%s*([%w%-]*)')
	if not tag or tag == '' or tag == 'c' or tag == 'posix' then return nil end
	local lang = tag:match('^(%a+)')
	if lang == 'zh' then
		local subtags = '-' .. tag .. '-'
		if subtags:find('-hans-', 1, true) then return 'zh-hans' end
		if subtags:find('-hant-', 1, true) or subtags:find('-tw-', 1, true) or subtags:find('-hk-', 1, true)
			or subtags:find('-mo-', 1, true) then
			return 'zh-HK'
		end
		return 'zh-hans'
	end
	if lang and BY_CODE[lang] then return lang end
	return nil
end

-- The region subtag of a language tag or locale name, upper case: `MX` in
-- `es_MX.UTF-8`, `419` in `es-419`, `TW` in `zh-Hant-TW`. nil when it has
-- none. Script subtags (4 letters) come before the region and are skipped.
function M.region_of(text)
	if type(text) ~= 'string' or #text > 64 then return nil end
	local tag = text:gsub('_', '-'):match('^%s*([%w%-]*)')
	for subtag in tag:gmatch('%-([^%-]*)') do
		if subtag:match('^%a%a$') or subtag:match('^%d%d%d$') then return subtag:upper() end
		if not subtag:match('^%a%a%a%a$') then return nil end
	end
	return nil
end

-- The entry of VARIANTS for a language of the texts and a region (upper case,
-- or nil): the language itself when it has no variants, else the variant of
-- that region, the default one without a region, the `rest` one for any
-- other region (see REGIONAL).
function M.region_variant(language, region)
	local regional = M.REGIONAL[language]
	if not regional then return language end
	if not region then return regional.default end
	for code, variant in pairs(regional.variants) do
		if variant.regions[region] then return code end
	end
	return regional.rest
end

-- The entry of VARIANTS for a language tag or locale name, nil when its
-- language is none of LANGUAGES: `es_ES.UTF-8` -> es-ES, `es_MX` -> es-419,
-- `es` -> es-ES, `pt` -> pt-BR, `de_AT` -> de, `zh_TW` -> zh-HK.
function M.variant_of(text)
	local language = M.normalize(text)
	if not language then return nil end
	return M.region_variant(language, M.REGIONAL[language] and M.region_of(text) or nil)
end

-- Replaceable in tests.
M.getenv = os.getenv

-- The system language, as an entry of VARIANTS: LC_ALL, LC_MESSAGES or LANG,
-- the first one set (as the C library picks them); English when that one is
-- none of LANGUAGES.
function M.detect()
	for _, name in ipairs({'LC_ALL', 'LC_MESSAGES', 'LANG'}) do
		local value = M.getenv(name)
		if type(value) == 'string' and value ~= '' then return M.variant_of(value) or M.DEFAULT end
	end
	return M.DEFAULT
end

-- The entry of VARIANTS for a value of the `hikari-language` option: `auto`
-- (or nothing) is the system's, a known tag is its entry (`es` the default
-- variant), anything else English.
local warned_value = nil
function M.resolve(value)
	if value == nil or value == '' or value == 'auto' then return M.detect() end
	local code = M.variant_of(value)
	if not code then
		-- Once per value: this runs again on every change of any script option.
		if value ~= warned_value then
			warned_value = value
			msg.warn('Unknown hikari-language "' .. (tostring(value):sub(1, 64):gsub('%c', '?')) .. '", using ' .. M.DEFAULT)
		end
		return M.DEFAULT
	end
	return code
end

local function option_value(script_opts)
	if type(script_opts) ~= 'table' then return nil end
	return script_opts[M.OPTION]
end

local current = nil
local callbacks = {}
local observing = false

-- The entry of the language menu in use: one of the codes of VARIANTS.
function M.variant()
	if not current then current = M.resolve(option_value(mp.get_property_native('options/script-opts'))) end
	return current
end

-- The language of the texts of an entry of VARIANTS (`es` for es-419), nil
-- when it is none.
function M.language_of(code)
	local variant = VARIANT_BY_CODE[code]
	return variant and variant.language or nil
end

-- The language of the texts in use: one of the codes of LANGUAGES.
function M.language()
	return M.language_of(M.variant())
end

local warned = {}

-- The text for `key` in the current language (or `lang`, a language or an
-- entry of VARIANTS), with `{name}` replaced from `vars`. Placeholders without
-- a value stay as they are.
function M.t(key, vars, lang)
	if lang then lang = M.language_of(lang) or lang end
	local entry = STRINGS[key]
	if not entry then
		if not warned[key] then
			warned[key] = true
			msg.warn('Missing hikari text: ' .. tostring(key))
		end
		return tostring(key)
	end
	local text = entry[lang or M.language()] or entry[M.DEFAULT] or tostring(key)
	if vars then
		text = text:gsub('{(%w+)}', function(name)
			local value = vars[name]
			if value == nil then return nil end
			return tostring(value)
		end)
	end
	return text
end

-- A number written with a dot (`0.75`, how menus and commands carry it) with
-- the decimal separator of the current language.
function M.decimal(text)
	local separator = M.t('decimal_separator')
	if separator == '.' then return text end
	return (text:gsub('%.', separator, 1))
end

-- Calls fn(lang, variant) after every switch to another entry of the menu:
-- `lang` is the language of the texts, `variant` the entry. A switch between
-- the two variants of a language calls it too, with the same `lang`.
function M.on_change(fn)
	callbacks[#callbacks + 1] = fn
	if observing then return end
	observing = true
	M.variant()
	mp.observe_property('options/script-opts', 'native', function(_, script_opts)
		local variant = M.resolve(option_value(script_opts))
		if variant == current then return end
		current = variant
		local lang = M.language_of(variant)
		for _, callback in ipairs(callbacks) do callback(lang, variant) end
	end)
end

-- Native name of a language code, nil when unknown.
function M.name(code)
	local language = BY_CODE[code]
	return language and language.name or nil
end

function M.is_language(code) return BY_CODE[code] ~= nil end

function M.is_variant(code) return VARIANT_BY_CODE[code] ~= nil end

return M
