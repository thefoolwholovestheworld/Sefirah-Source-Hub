-- Sefirah est un FORK de Mythos (https://github.com/unitreign/Mythos)
-- par unitreign, sous licence GPL-3.0. Modifié par thefoolwholovestheworld.
-- Sefirah is a FORK of Mythos by unitreign (GPL-3.0), modified by thefoolwholovestheworld.

-- LotusScribe (https://lotusscribe.com) — extension Sefirah, webnovels BL/danmei traduits en anglais.
-- Base : fichier généré par Sefirah Source Hub, corrigé à la main d'après les vraies pages du site :
--   œuvre   : /novel/<slug>/
--   chapitre: /novel/<slug>/<n>-<titre>/        (la liste complète est dans le HTML de la fiche)
--   genre   : /genre/<genre>/                   (l'accueil liste toutes les œuvres)
-- Pas de page de recherche sur le site : la recherche filtre la liste du genre (titre / auteur / titre original).
-- v0.4.0 : filtres (statut, tri ; un seul genre) via le JSON __NEXT_DATA__ des pages /genre/.
-- Les chapitres « Free in … Unlock with Petals » sont marqués locked = true (non lisibles gratuitement).
local logger = require("logger")
local BASE = "https://lotusscribe.com"
local UA = "Mozilla/5.0 (Linux; Android 10; K) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Mobile Safari/537.36"

local function get(p)
    local url = p:match("^https?://") and p or (BASE .. p)
    local body, code = require("core.net").get(url, { headers = { ["User-Agent"] = UA, ["Referer"] = BASE .. "/" }, timeout = 20 })
    if body and #body > 2 then return body end
    logger.warn("LotusScribe: échec", url, tostring(code))
    return nil, tostring(code)
end

-- ===== entités HTML =====
local function cp2utf8(c)
    if not c or c <= 0 or c > 0x10FFFF then return nil end
    if c < 0x80 then return string.char(c) end
    if c < 0x800 then return string.char(0xC0 + math.floor(c / 64), 0x80 + c % 64) end
    if c < 0x10000 then return string.char(0xE0 + math.floor(c / 4096), 0x80 + math.floor(c / 64) % 64, 0x80 + c % 64) end
    return string.char(0xF0 + math.floor(c / 262144), 0x80 + math.floor(c / 4096) % 64, 0x80 + math.floor(c / 64) % 64, 0x80 + c % 64)
end
local ENT = { amp = "&", lt = "<", gt = ">", quot = '"', apos = "'", nbsp = " ", rsquo = "’", lsquo = "‘",
    ldquo = "“", rdquo = "”", hellip = "…", ndash = "–", mdash = "—" }
local function dec(s)
    if not s then return s end
    return (s:gsub("&(#?%w+);", function(e)
        local n = e:match("^#[xX](%x+)$")
        if n then return cp2utf8(tonumber(n, 16)) end
        n = e:match("^#(%d+)$")
        if n then return cp2utf8(tonumber(n)) end
        return ENT[e]
    end))
end
local function txt(h)
    h = (h or ""):gsub("<[^>]+>", " ")
    h = dec(h):gsub("%s+", " ")
    return (h:match("^%s*(.-)%s*$"))
end
local NL = string.char(10)
local function para(h)
    h = (h or ""):gsub("<script.-</script>", ""):gsub("<style.-</style>", "")
    h = h:gsub("</p>", NL .. NL):gsub("<br%s*/?>", NL):gsub("<[^>]+>", "")
    h = dec(h):gsub(string.char(13), ""):gsub(" +", " ")
    h = h:gsub(" *" .. NL .. " *", NL):gsub(NL .. NL .. "+", NL .. NL)
    return (h:match("^%s*(.-)%s*$"))
end
local function attr(tag, n)
    local k = "%f[%w_%-]" .. n:gsub("%-", "%%-") .. "%s*=%s*"
    return tag:match(k .. '"([^"]*)"') or tag:match(k .. "'([^']*)'")
end
local function abs(u) if not u or u == "" then return nil end if u:sub(1,2)=="//" then return "https:"..u end if u:sub(1,1)=="/" then return BASE..u end return u end
local function rel(h) return (h:gsub("^" .. BASE:gsub("%p", "%%%0"), "")) end
local function norm(h) -- clé de comparaison : sans domaine, ?query, # ni « / » final
    h = h:gsub("^https?://[^/]+", ""):gsub("[?#].*$", ""):gsub("/+$", "")
    return h:lower()
end
local function trim(s) return (s:match("^%s*(.-)%s*$")) end

-- /images/cf-resize?...&image=XXX  ->  XXX (image d'origine)
local function uncf(u)
    local q = u:match("[?&]image=([^&]+)")
    return q or u
end
local function bad_cover(u)
    local last = (u:gsub("[?#].*$", ""):match("([^/]*)$") or ""):lower()
    return last == "" or last == "none" or last == "null" or last == "undefined"
end
local function cover_of(img)
    if not img then return nil end
    for _, k in ipairs({ "data-src", "src", "srcSet", "srcset" }) do
        local u = attr(img, k)
        if u and u ~= "" and k:lower() == "srcset" then u = u:match("^%s*(%S+)") end
        if u and u ~= "" and not u:match("^data:") and not bad_cover(u) then
            return abs(uncf(dec(u)))
        end
    end
    return nil
end

-- ===== LISTES =====
local function is_work(h)
    local p = norm(h)
    return p:match("^/novel/[^/]+$") ~= nil
end

local function parse_list(html)
    local out, idx, any_card = {}, {}, false
    for tag, inner in html:gmatch("(<a%s[^>]->)(.-)</a>") do
        local href = attr(tag, "href")
        if href and is_work(href) then
            local k = norm(href)
            local name, cover
            for img in inner:gmatch("<img[^>]->") do
                if not cover then cover = cover_of(img) end
                local alt = attr(img, "alt")
                if not name and alt and alt ~= "" then name = trim(dec(alt):gsub("^LotusScribe%s+", "")) end
            end
            local h3 = inner:match("<h3[^>]*>(.-)</h3>")
            if h3 and txt(h3) ~= "" then name = txt(h3) end
            if not name or name == "" then name = txt(inner) end
            local card = (inner:find("<img", 1, true) or h3) and true or false
            if card then any_card = true end
            local it = idx[k]
            if it then
                if card then it.card = true end
                if name ~= "" and (it.name == "" or h3) then it.name = name end
                if not it.cover and cover then it.cover = cover end
            else
                it = { name = name, path = rel(href):gsub("/*$", "/"), cover = cover, card = card }
                idx[k] = it; out[#out + 1] = it
            end
        end
    end
    local res = {}
    for _, it in ipairs(out) do
        if it.name ~= "" and (it.card or not any_card) then res[#res + 1] = { name = it.name, path = it.path, cover = it.cover } end
    end
    -- couvertures manquantes : og:image de la fiche (8 max, pour rester rapide)
    local budget = 8
    for _, it in ipairs(res) do
        if not it.cover and budget > 0 then
            budget = budget - 1
            local ok, page = pcall(get, it.path)
            if ok and page then
                local og = page:match('property="og:image"[^>]-content="([^"]*)"') or page:match('content="([^"]*)"[^>]-property="og:image"')
                if og and og ~= "" and not bad_cover(og) then it.cover = abs(dec(og)) end
            end
        end
    end
    return res
end

-- ===== JSON embarqué (__NEXT_DATA__) =====
-- Les pages /genre/<x>/ contiennent TOUTES les œuvres du genre dans le JSON Next.js
-- (le HTML n'en affiche que 20 par page) : on filtre/trie donc côté extension.
local okj, JSON = pcall(require, "rapidjson")
if not okj then okj, JSON = pcall(require, "json") end

local GENRES = { "Action", "Adventure", "Apocalypse", "Celebrities", "Comedy", "Cultivation", "Drama", "Fantasy",
    "Historical", "Horror", "Infinite Flow", "Josei", "Modern Day", "Mature", "Mecha", "Military", "Mystery",
    "Omegaverse", "Politics", "Psychological", "Quick Transmigration", "Reincarnation", "Romance", "Royalty",
    "School Life", "Sci-fi", "Second Chance", "Shoujo", "Shounen Ai", "Short", "Slice of Life", "Sports",
    "Supernatural", "Time Travel", "Tragedy", "Transmigration", "Wuxia", "Xianxia", "Xuanhuan", "Yaoi" }

local function slugify(g) return (g:lower():gsub("[^%w]+", "-")) end

local function opts(list, all_label)
    local o = { { id = "all", label = all_label or "Tous" } }
    for _, g in ipairs(list) do o[#o + 1] = { id = slugify(g), label = g } end
    return o
end

local FILTERS = {
    { key = "genre",  label = "Genre",                 default = "all",    multi = false, options = opts(GENRES) },
    { key = "status", label = "Statut",                default = "all",    multi = false, options = {
        { id = "all", label = "Tous" }, { id = "ongoing", label = "En cours" }, { id = "completed", label = "Terminés" } } },
    { key = "sort",   label = "Trier par",             default = "newest", multi = false, options = {
        { id = "newest", label = "Plus récents" }, { id = "updated", label = "Dernière mise à jour" },
        { id = "az", label = "A → Z" }, { id = "za", label = "Z → A" },
        { id = "chapters", label = "Nombre de chapitres" } } },
}

-- extrait la liste d'œuvres du JSON __NEXT_DATA__ (nil si absent)
local function next_novels(html)
    if not okj then return nil end
    local raw = html:match('<script id="__NEXT_DATA__"[^>]*>(.-)</script>')
    if not raw then return nil end
    local ok, data = pcall(JSON.decode, raw)
    if not ok or type(data) ~= "table" then return nil end
    local pp = data.props and data.props.pageProps
    local list = pp and pp.novels
    if type(list) ~= "table" or #list == 0 then return nil end
    return list
end

local function csv_has(csv, slug)
    if type(csv) ~= "string" or csv == "" then return false end
    for item in (csv .. ","):gmatch("%s*(.-)%s*,") do
        if item ~= "" and slugify(item) == slug then return true end
    end
    return false
end

local function fval(f, k, d)
    local v = f and f[k]
    if v == nil or v == "" then return d end
    return tostring(v)
end

-- applique les filtres + le tri sur les œuvres brutes du JSON
local function filter_novels(raw, f, term)
    local status = fval(f, "status", "all")
    local sort   = fval(f, "sort", "newest")
    local q = term and term:lower() or nil
    local qs = term and slugify(term) or nil
    local res = {}
    for i, n in ipairs(raw) do
        local genres = type(n.genre) == "string" and n.genre or ""
        local tags = type(n.tags) == "string" and n.tags or ""
        local done = n.release_date == "Completed"
        local nch = tonumber(n.chapter_count_translated) or 0
        local ok = true
        if status == "completed" and not done then ok = false end
        if status == "ongoing" and done then ok = false end
        if ok and q then
            local hay = ((n.novel_title or "") .. " " .. (n.author or "") .. " " .. (n.novel_title_original or "")):lower()
            if not (hay:find(q, 1, true) or (n.novel_title_slug or ""):find(qs, 1, true)) then ok = false end
        end
        if ok and n.novel_title and n.novel_title_slug then
            local cover = type(n.image_path) == "string" and n.image_path or nil
            if cover and bad_cover(cover) then cover = nil end
            res[#res + 1] = { name = n.novel_title, path = "/novel/" .. n.novel_title_slug .. "/", cover = cover,
                _i = i, _upd = tonumber(n.lastUpdatedDate) or 0, _nch = nch, _key = n.novel_title:lower() }
        end
    end
    local cmp
    if sort == "updated" then cmp = function(a, b) if a._upd ~= b._upd then return a._upd > b._upd end return a._i < b._i end
    elseif sort == "az" then cmp = function(a, b) if a._key ~= b._key then return a._key < b._key end return a._i < b._i end
    elseif sort == "za" then cmp = function(a, b) if a._key ~= b._key then return a._key > b._key end return a._i < b._i end
    elseif sort == "chapters" then cmp = function(a, b) if a._nch ~= b._nch then return a._nch > b._nch end return a._i < b._i end
    else cmp = function(a, b) return a._i < b._i end end -- « newest » = ordre du site
    table.sort(res, cmp)
    local out = {}
    for _, it in ipairs(res) do out[#out + 1] = { name = it.name, path = it.path, cover = it.cover } end
    return out
end

-- charge /genre/<g>/ (JSON complet) ; repli HTML si le JSON est introuvable
local function load_novels(g)
    g = (g and g ~= "") and g or "all"
    local html, err = get("/genre/" .. g .. "/")
    if html then
        local raw = next_novels(html)
        if raw then return raw, "json" end
        local items = parse_list(html)
        if #items > 0 then return items, "html" end
    end
    if g == "all" then
        local h2, e2 = get("/")
        if h2 then
            local raw = next_novels(h2)
            if raw then return raw, "json" end
            return parse_list(h2), "html"
        end
        err = e2 or err
    end
    return nil, err
end

local ext = { id = "lotusscribe", name = "LotusScribe", site = BASE, lang = "en", version = "0.4.0",
    popularFilters = FILTERS, searchFilters = FILTERS, hasReviews = false, chapterCommentsPanel = false }

function ext:popularNovels(page, options)
    if (page or 1) > 1 then return { novels = {} } end -- une seule page : tout est dans le JSON de la page genre
    local f = options and options.filters or {}
    local raw, mode = load_novels(fval(f, "genre", "all"))
    if not raw then return { novels = {}, error = "Site injoignable (" .. tostring(mode) .. ")" } end
    if mode == "html" then return { novels = raw } end -- repli : filtres avancés indisponibles
    return { novels = filter_novels(raw, f) }
end

function ext:searchNovels(term, page, options)
    term = trim(tostring(term or ""))
    if term == "" then return ext:popularNovels(page, options) end
    if (page or 1) > 1 then return { novels = {} } end
    local f = options and options.filters or {}
    local raw, mode = load_novels(fval(f, "genre", "all"))
    if not raw then return { novels = {}, error = "Recherche impossible (" .. tostring(mode) .. ")" } end
    if mode == "html" then
        local q, res = term:lower(), {}
        for _, it in ipairs(raw) do
            if it.name:lower():find(q, 1, true) or it.path:lower():find(slugify(term), 1, true) then res[#res + 1] = it end
        end
        return { novels = res }
    end
    return { novels = filter_novels(raw, f, term) }
end

-- ===== FICHE =====
local function meta(html, path)
    local t = html:match("<h1[^>]*>(.-)</h1>")
    local name = t and txt(t) or ""
    if name == "" then name = trim((dec(html:match('property="og:title"[^>]-content="([^"]*)"') or "")):gsub("%s*|.*$", "")) end
    if name == "" then name = path end
    local cv = html:match('property="og:image"[^>]-content="([^"]*)"') or html:match('content="([^"]*)"[^>]-property="og:image"')
    cv = cv and abs(dec(cv)) or nil
    if cv and bad_cover(cv) then cv = nil end
    -- synopsis complet : section « Synopsis » (og:description est tronquée)
    local summary
    local s, e = html:find("<h2[^>]*>%s*Synopsis%s*</h2>")
    if s then
        local rest = html:sub(e + 1)
        local stop = rest:find("<h2", 1, true)
        summary = para(stop and rest:sub(1, stop - 1) or rest)
    end
    if not summary or #summary < 20 then
        summary = dec(html:match('property="og:description"[^>]-content="([^"]*)"') or html:match('name="description"[^>]-content="([^"]*)"') or "")
    end
    local author = html:match('<a[^>]-href="[^"]*/author/[^"]*"[^>]*>(.-)</a>')
    local genres, seen = {}, {}
    for graw in html:gmatch('<a[^>]-href="[^"]*/genre/[^"/]*/?"[^>]*>(.-)</a>') do
        local gname = txt(graw)
        if gname ~= "" and not seen[gname] then seen[gname] = true; genres[#genres + 1] = gname end
    end
    local status = html:find("/tag/completed/", 1, true) and "Completed" or "Ongoing"
    return { name = name, path = path, cover = cv, summary = summary, author = author and txt(author) or "",
        status = status, genres = genres }
end

function ext:parseNovelMeta(path)
    local html = get(path); if not html then return nil end
    local m = meta(html, path); m.total_chapters = 0; return m
end

function ext:parseNovel(path)
    local html = get(path); if not html then return nil end
    local m = meta(html, path)
    local base = norm(path) .. "/"
    local ch, seen = {}, {}
    -- chapitres payants d'après le JSON de la page (novel_content = tableau avec « paid »)
    local paid = {}
    if okj then
        local raw = html:match('<script id="__NEXT_DATA__"[^>]*>(.-)</script>')
        local okd, data = pcall(JSON.decode, raw or "")
        local nc = okd and type(data) == "table" and data.props and data.props.pageProps and data.props.pageProps.novel_content
        if type(nc) == "string" then
            local ok2, arr = pcall(JSON.decode, nc)
            if ok2 and type(arr) == "table" then
                for _, c in ipairs(arr) do
                    if type(c) == "table" and c.paid == true and tonumber(c.chapter_no) then paid[tonumber(c.chapter_no)] = true end
                end
            end
        end
    end
    for tag, inner, after in html:gmatch("(<a%s[^>]->)(.-)</a>()") do
        local href = attr(tag, "href")
        if href then
            local k = norm(href)
            if k:sub(1, #base) == base and #k > #base and not k:sub(#base + 1):find("/", 1, true) and k:sub(#base + 1):match("^%d+%-") then
                local t = txt(inner)
                -- le « Free in … Unlock now with Petals » est HORS du <a> : on lit ce qui suit le lien dans la même ligne
                local tail = html:sub(after, after + 700)
                local cut = math.min(tail:find("<a%s") or #tail, tail:find("</tr>", 1, true) or #tail)
                tail = tail:sub(1, cut)
                local nn = tonumber(k:sub(#base + 1):match("^(%d+)"))
                local locked = (t:find("Petals", 1, true) or t:find("Free in ", 1, true)
                    or tail:find("Petals", 1, true) or tail:find("Free in ", 1, true)
                    or (nn and paid[nn])) and true or nil
                t = trim((t:gsub("%s*Free in .*$", ""):gsub("%s*Unlock now.*$", "")))
                local num = tonumber(k:sub(#base + 1):match("^(%d+)"))
                local auto = false
                -- « Start Reading » / « Continue » : bouton, pas un vrai titre
                if t == "" or t:lower():match("^start reading") or t:lower():match("^continue") or t:lower():match("^read ") then
                    t = "Chapter " .. tostring(num or (#ch + 1)); auto = true
                end
                -- « Chapter 2 - Chapter 2 » -> « Chapter 2 »
                local a, b = t:match("^Chapter%s+(%d+)%s*[-–—]%s*(.-)$")
                if a and b then
                    local b2 = b:match("^[Cc]hapter%s+(%d+)$")
                    if b == "" or b2 == a then t = "Chapter " .. a end
                end
                local date = inner:match("(%d%d %a%a%a %d%d%d%d)")
                local cur = seen[k]
                if not cur then
                    seen[k] = { name = t, path = rel(href), n = num, locked = locked, date = date, auto = auto }
                    ch[#ch + 1] = seen[k]
                elseif cur.auto and not auto then
                    cur.name, cur.auto = t, false
                    if locked then cur.locked = true end
                end
            end
        end
    end
    -- chapitres payants (Petals) : masqués
    do
        local free = {}
        for _, c in ipairs(ch) do if not c.locked then free[#free + 1] = c end end
        ch = free
    end
    table.sort(ch, function(a, b) return a.n < b.n end)
    for i, c in ipairs(ch) do c.chapter_number = c.n or i end
    m.chapters, m.totalPages = ch, 1
    return m
end

-- ===== CHAPITRE =====

-- repli : le plus long texte du JSON __NEXT_DATA__ (Next.js)
local function from_next_data(html)
    if not okj then return nil end
    local raw = html:match('<script id="__NEXT_DATA__"[^>]*>(.-)</script>')
    if not raw then return nil end
    local ok, data = pcall(JSON.decode, raw)
    if not ok or type(data) ~= "table" then return nil end
    local best = ""
    local function walk(v, depth)
        if depth > 8 then return end
        if type(v) == "string" then
            if #v > #best and (v:find("<p", 1, true) or v:find("\n", 1, true)) then best = v end
        elseif type(v) == "table" then
            for _, x in pairs(v) do walk(x, depth + 1) end
        end
    end
    walk(data.props and data.props.pageProps or data, 0)
    if #best < 300 then return nil end
    if not best:find("<p", 1, true) then
        local ps = {}
        for line in (best .. "\n"):gmatch("(.-)\n") do
            if trim(line) ~= "" then ps[#ps + 1] = "<p>" .. trim(line) .. "</p>" end
        end
        best = table.concat(ps)
    end
    return best
end

function ext:parseChapter(path)
    local orig = get(path); if not orig then return "<p>Chapitre injoignable.</p>" end
    local html = orig:gsub("<script.-</script>", ""):gsub("<style.-</style>", ""):gsub("<noscript.-</noscript>", "")
    -- texte = les <p> situés après le titre <h1> du chapitre et avant le bloc du traducteur
    local _, h1e = html:find("</h1>", 1, true)
    local seg = h1e and html:sub(h1e + 1) or html
    local cut = seg:find("translator%-img")
    if cut then seg = seg:sub(1, (select(1, seg:sub(1, cut):find("<[^<]*$")) or cut) - 1) end
    local ps, n = {}, 0
    for p in seg:gmatch("<p%f[%s>][^>]*>(.-)</p>") do
        local t = txt(p)
        if #t > 0 then ps[#ps + 1] = "<p>" .. p .. "</p>"; n = n + #t end
    end
    -- retire les notes du traducteur en fin de chapitre
    local JUNK = { "whispers secrets", "coffee", "feedback", "embark on another", "powered by everyone", "enjoying",
        "ko%-fi", "patreon", "support", "petals", "novelupdates", "rate this", "moc%.", "@", "translator", "buy me" }
    local function is_junk(p)
        local t = txt(p):lower()
        if #t > 300 then return false end
        for _, j in ipairs(JUNK) do if t:find(j) then return true end end
        return false
    end
    while #ps > 2 and is_junk(ps[#ps]) do ps[#ps] = nil end
    if #ps >= 2 and n > 200 then return table.concat(ps) end
    -- repli 1 : JSON embarqué
    local nd = from_next_data(orig)
    if nd then return nd end
    -- chapitre verrouillé (Petals) ou page différente
    if html:find("Petals", 1, true) then return "<p>Chapitre verrouillé (déblocage par Petals ou gratuit plus tard).</p>" end
    return "<p>Texte du chapitre introuvable.</p>"
end


-- ===== Filtre « contenu adulte » (Sefirah Source Hub) =====
-- Masque des listes et des résultats de recherche les œuvres dont le titre ou les genres contiennent un de ces mots.
-- Pour le désactiver : mettre ADULT_FILTER à false. Pour ajouter un mot : l'ajouter à ADULT_WORDS.
do
    local ADULT_FILTER = true
    local ADULT_WORDS = { "hentai", "ecchi", "smut", "erotic", "erotica", "erotico", "erotique", "érotique", "erótico", "porn", "porno",
        "nsfw", "18+", "r18", "r-18", "adult", "adulto", "adulte", "mature", "maduro", "harem", "sex", "sexy", "sexual", "nude", "milf", "uncensored" }
    local function hit(s)
        if type(s) ~= "string" or s == "" then return false end
        s = " " .. s:lower() .. " "
        for _, w in ipairs(ADULT_WORDS) do
            if w:match("^%a+$") then
                if s:find("%f[%a]" .. w .. "%f[%A]") then return true end
            elseif s:find(w, 1, true) then return true end
        end
        return false
    end
    local function hidden(n)
        if type(n) ~= "table" then return false end
        if hit(n.name) or hit(n.title) then return true end
        for _, k in ipairs({ "genres", "genre", "tags", "tag" }) do
            local v = n[k]
            if type(v) == "string" then if hit(v) then return true end
            elseif type(v) == "table" then
                for _, g in ipairs(v) do
                    if type(g) == "string" then if hit(g) then return true end
                    elseif type(g) == "table" and (hit(g.name) or hit(g.label) or hit(g.title)) then return true end
                end
            end
        end
        return false
    end
    if ADULT_FILTER then
        for _, fn in ipairs({ "popularNovels", "searchNovels" }) do
            local orig = ext[fn]
            if type(orig) == "function" then
                ext[fn] = function(self, ...)
                    local r = orig(self, ...)
                    if type(r) == "table" and type(r.novels) == "table" then
                        local keep = {}
                        for _, n in ipairs(r.novels) do if not hidden(n) then keep[#keep + 1] = n end end
                        r.novels = keep
                    end
                    return r
                end
            end
        end
    end
end

return ext
