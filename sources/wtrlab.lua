-- WTR-LAB (wtr-lab.com) — romans traduits (EN).
-- Sources de données (toutes sans chiffrement) :
--   catalogue / fiche : JSON « __NEXT_DATA__ » incrusté dans la page (GET)
--   chapitres         : GET  /api/chapters/{raw_id}?start=..&end=..
--   texte             : POST /api/reader/get  -> content_url -> GET (JSON, paragraphes dans data.data.body)
-- Seuls les chapitres déverrouillés (50 premiers en général) sont lisibles sans compte.
local logger = require("logger")
local ltn12  = require("ltn12")
local ok_json, JSON = pcall(require, "rapidjson")
if not ok_json then JSON = require("json") end

local BASE = "https://wtr-lab.com"
local UA = "Mozilla/5.0 (Linux; Android 10; K) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Mobile Safari/537.36"
local HEAD = { ["User-Agent"] = UA, ["Referer"] = BASE .. "/", ["Accept"] = "application/json, text/html" }

local function get(p)
    local url = p:match("^https?://") and p or (BASE .. p)
    local body, code = require("core.net").get(url, { headers = HEAD, timeout = 20 })
    if body and #body > 2 then return body end
    logger.warn("WTR-LAB: échec GET", url, tostring(code))
    return nil, tostring(code)
end

-- POST JSON (le core/net.lua du plugin ne fait que du GET)
local function post_json(p, tbl)
    local url = p:match("^https?://") and p or (BASE .. p)
    local payload = JSON.encode(tbl)
    local chunks = {}
    local req = url:match("^https") and require("ssl.https") or require("socket.http")
    local ok, code = req.request {
        url = url, method = "POST",
        headers = {
            ["User-Agent"] = UA, ["Referer"] = BASE .. "/", ["Origin"] = BASE,
            ["Accept"] = "application/json", ["Content-Type"] = "application/json",
            ["Content-Length"] = tostring(#payload),
        },
        source = ltn12.source.string(payload),
        sink = ltn12.sink.table(chunks),
        timeout = 20,
    }
    local body = table.concat(chunks)
    if ok and code == 200 and #body > 2 then return body end
    logger.warn("WTR-LAB: échec POST", url, tostring(code))
    return nil, tostring(code)
end

local function jdecode(s)
    if not s then return nil end
    local ok, r = pcall(JSON.decode, s)
    if ok and type(r) == "table" then return r end
    return nil
end

-- JSON de la page Next.js
local function next_data(html)
    local s = html:find('<script id="__NEXT_DATA__"', 1, true)
    if not s then return nil end
    local a = html:find(">", s, true)
    local b = html:find("</script>", a, true)
    if not a or not b then return nil end
    return jdecode(html:sub(a + 1, b - 1))
end

-- « %{Element World|R2Vuc2hpbiBJbXBhY3Q}: titre » -> « Element World: titre »
local function clean_title(t)
    t = tostring(t or "")
    t = t:gsub("%%{([^|}]*)|[^}]*}", "%1")
    return t
end

local function novel_path(raw_id, slug)
    return "/en/novel/" .. tostring(raw_id) .. "/" .. tostring(slug)
end

local function item_of(s)
    if type(s) ~= "table" then return nil end
    local d = s.data or {}
    local raw = s.raw_id or d.raw_id
    local slug = s.slug
    local title = clean_title(d.title or s.title)
    if not raw or not slug or title == "" then return nil end
    local raw_n = math.floor(tonumber(raw) or 0)
    if raw_n <= 0 then return nil end
    return { name = title, path = novel_path(raw_n, slug), cover = d.image or s.image }
end

-- ── Filtres de /en/novel-list ──
-- Paramètres d'adresse : orderBy, order, status, genre (numéro), page.
-- Les numéros de genre suivent l'ordre alphabétique de la liste du site
-- (action = 1 … horror = 14 … yuri = 40).
local GENRES = { "action", "adult", "adventure", "comedy", "drama", "ecchi", "erciyuan",
    "fan-fiction", "fantasy", "game", "gender-bender", "harem", "historical", "horror",
    "josei", "martial-arts", "mature", "mecha", "military", "mystery", "psychological",
    "romance", "school-life", "sci-fi", "seinen", "shoujo", "shoujo-ai", "shounen",
    "shounen-ai", "slice-of-life", "smut", "sports", "supernatural", "tragedy",
    "urban-life", "wuxia", "xianxia", "xuanhuan", "yaoi", "yuri" }
-- Numéros fixés explicitement (recoupés avec les genres des fiches du site).
local GENRE_IDS = {}
do
    local fixed = { action = 1, adult = 2, adventure = 3, comedy = 4, drama = 5, ecchi = 6,
        erciyuan = 7, ["fan-fiction"] = 8, fantasy = 9, game = 10, ["gender-bender"] = 11,
        harem = 12, historical = 13, horror = 14, josei = 15, ["martial-arts"] = 16,
        mature = 17, mecha = 18, military = 19, mystery = 20, psychological = 21,
        romance = 22, ["school-life"] = 23, ["sci-fi"] = 24, seinen = 25, shoujo = 26,
        ["shoujo-ai"] = 27, shounen = 28, ["shounen-ai"] = 29, ["slice-of-life"] = 30,
        smut = 31, sports = 32, supernatural = 33, tragedy = 34, ["urban-life"] = 35,
        wuxia = 36, xianxia = 37, xuanhuan = 38, yaoi = 39, yuri = 40 }
    for k, v in pairs(fixed) do GENRE_IDS[k] = v end
end

local function genre_options()
    local o = { { id = "all", label = "Tous" } }
    for _, name in ipairs(GENRES) do
        local n = GENRE_IDS[name]
        if n then o[#o + 1] = { id = tostring(n), label = (name:gsub("^%l", string.upper)) } end
    end
    return o
end

local FILTERS = {
    { key = "orderBy", label = "Tri", default = "date", options = {
        { id = "date", label = "Date d'ajout" }, { id = "name", label = "Nom" },
        { id = "view", label = "Vues" }, { id = "reader", label = "Lecteurs" },
        { id = "chapter", label = "Chapitres" } } },
    { key = "order", label = "Ordre", default = "desc", options = {
        { id = "desc", label = "Décroissant" }, { id = "asc", label = "Croissant" } } },
    { key = "status", label = "Statut", default = "all", options = {
        { id = "all", label = "Tous" }, { id = "ongoing", label = "En cours" },
        { id = "completed", label = "Terminé" } } },
    { key = "genre", label = "Genres", default = "all", options = genre_options() },
}

-- Construit l'adresse de liste ; les valeurs par défaut ne sont pas envoyées
-- (la page par défaut reste identique à l'ancien comportement).
local function list_url(page, filters)
    local q = { "page=" .. tostring(page) }
    local f = filters or {}
    for _, d in ipairs(FILTERS) do
        local v = f[d.key]
        if v ~= nil and v ~= "" and v ~= d.default then
            q[#q + 1] = d.key .. "=" .. tostring(v):gsub("[^%w%-%._~]", "")
        end
    end
    return BASE .. "/en/novel-list?" .. table.concat(q, "&")
end

local ext = { id = "wtrlab", name = "WTR-LAB", site = BASE, lang = "en", version = "1.1.0",
    popularFilters = FILTERS, searchFilters = {}, hasReviews = true, chapterCommentsPanel = false }

function ext:popularNovels(page, options)
    page = tonumber(page) or 1
    local html, err = get(list_url(page, options and options.filters))
    if not html then return { novels = {}, error = "Site injoignable (" .. tostring(err) .. ")" } end
    local nd = next_data(html)
    local list = nd and nd.props and nd.props.pageProps and nd.props.pageProps.series
    local out = {}
    for _, s in ipairs(list or {}) do
        local it = item_of(s)
        if it then out[#out + 1] = it end
    end
    return { novels = out }
end

-- Recherche : POST /api/search (corps supposé {text, page}) — à valider sur le terrain.
function ext:searchNovels(term, page)
    term = tostring(term or ""):match("^%s*(.-)%s*$")
    if term == "" then return ext:popularNovels(page) end
    local body, err = post_json("/api/search", { text = term, page = tonumber(page) or 1 })
    if not body then return { novels = {}, error = "Recherche impossible (" .. tostring(err) .. ")" } end
    local r = jdecode(body) or {}
    local list = r.data or r.series or r.result or r.results or r
    if type(list) == "table" and list.data and not list[1] then list = list.data end
    local out = {}
    for _, s in ipairs(type(list) == "table" and list or {}) do
        local it = item_of(s)
        if it then out[#out + 1] = it end
    end
    return { novels = out }
end

local function fiche(path)
    local html, err = get(path)
    if not html then return nil, err end
    local nd = next_data(html)
    local pp = nd and nd.props and nd.props.pageProps
    local sd = pp and pp.serie and pp.serie.serie_data
    if not sd then return nil, "no_data" end
    local d = sd.data or {}
    local genres = {}
    for i, t in ipairs(pp.tags or {}) do
        if i > 8 then break end
        if t.title then genres[#genres + 1] = t.title end
    end
    return {
        name = clean_title(d.title), path = path, cover = d.image,
        summary = (tostring(d.description or ""):gsub("%%{([^|}]*)|[^}]*}", "%1")),
        author = d.author or sd.author or "",
        status = (sd.status == 1) and "Completed" or "Ongoing",
        genres = genres,
        total_chapters = tonumber(sd.chapter_count) or 0,
    }, sd
end

function ext:parseNovelMeta(path)
    local m = fiche(path)
    return m
end

function ext:parseNovel(path)
    local m, sd = fiche(path)
    if not m then return nil end
    local raw = tostring(path):match("/novel/(%d+)")
    local slug = tostring(path):match("/novel/%d+/([^/?#]+)") or (sd and sd.slug) or ""
    local total = m.total_chapters
    local ch, incomplete = {}, false
    local step = 100
    local from = 1
    while from <= total do
        local to = math.min(from + step - 1, total)
        local body = get(string.format("/api/chapters/%s?start=%d&end=%d", raw, from, to))
        local r = jdecode(body)
        if not r or type(r.chapters) ~= "table" then incomplete = true; break end
        for _, c in ipairs(r.chapters) do
            local n = tonumber(c.order)
            if n then
                ch[#ch + 1] = {
                    name = tostring(c.title or ("Chapter " .. n)),
                    path = string.format("/en/novel/%s/%s/chapter-%d?cid=%s", raw, slug, n, tostring(math.floor(tonumber(c.id) or 0))),
                    chapter_number = n,
                    locked = c.locked == true or nil,
                }
            end
        end
        from = to + 1
    end
    table.sort(ch, function(a, b) return a.chapter_number < b.chapter_number end)
    m.chapters, m.totalPages, m.incomplete = ch, 1, incomplete or nil
    return m
end

-- Avis : GET /api/review/get?serie_id=..&page=..&sort=.. (page API à partir de 0, 20 avis par page).
-- Le serie_id (≠ raw_id de l'adresse) vient du JSON de la fiche ; gardé en mémoire par roman.
local _sid = {}
function ext:parseReviews(path, page, sort)
    page = tonumber(page) or 1
    local sid = _sid[path]
    if not sid then
        local _, sd = fiche(path)
        sid = sd and sd.id
        if sid then _sid[path] = sid end
    end
    if not sid then return { reviews = {}, has_more = false, error = "serie_id introuvable" } end
    local body, err = get(string.format("/api/review/get?serie_id=%d&page=%d&sort=newest", math.floor(tonumber(sid)), page - 1))
    local r = jdecode(body)
    if not r or type(r.data) ~= "table" then
        return { reviews = {}, has_more = false, error = "Avis indisponibles (" .. tostring(err) .. ")" }
    end
    local out = {}
    for _, v in ipairs(r.data) do
        local txt = type(v.comment) == "string" and v.comment:match("^%s*(.-)%s*$") or ""
        if txt ~= "" and v.is_deleted ~= true then
            local u = type(v.user) == "table" and v.user or {}
            out[#out + 1] = {
                author = type(u.username) == "string" and u.username or "Anonymous",
                rating = tonumber(v.rate),
                content = txt,
                likes = tonumber(v.like_count) or 0,
                date = type(v.created_at) == "string" and v.created_at or nil,
            }
        end
    end
    -- Tri (le paramètre de tri du site n'est pas connu : on trie la page reçue).
    if sort == "mostliked" then
        table.sort(out, function(a, b) return a.likes > b.likes end)
    elseif sort == "oldest" then
        local n = #out
        for i = 1, math.floor(n / 2) do out[i], out[n - i + 1] = out[n - i + 1], out[i] end
    end
    return { reviews = out, has_more = #r.data >= 20 }
end

local function esc(s)
    return (tostring(s):gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;"))
end

local function note(msg) return "<p>" .. esc(msg) .. "</p>" end

function ext:parseChapter(path)
    local raw = tostring(path):match("/novel/(%d+)/")
    local no = tonumber(tostring(path):match("/chapter%-(%d+)"))
    local cid = tonumber(tostring(path):match("[?&]cid=(%d+)"))
    if not raw or not no then return note("Adresse de chapitre invalide.") end
    local req = { translate = "ai", language = "en", raw_id = tonumber(raw), chapter_no = no,
                  retry = false, force_retry = false }
    if cid then req.chapter_id = cid end
    local body, err = post_json("/api/reader/get", req)
    if not body then return nil, "chapter_unreachable" end
    local r = jdecode(body)
    if not r then return nil, "bad_response" end
    local locked = (r.chapter and r.chapter.locked) or r.locked
    if not r.content_url or r.content_url == "" then
        if locked then return note("Ce chapitre est verrouillé sur WTR-LAB (déblocage par compte requis).") end
        return note("Ce chapitre n'est pas encore traduit ou disponible.")
    end
    local cbody = get(r.content_url)
    local c = jdecode(cbody)
    local dd = c and c.data and c.data.data
    if not dd or type(dd.body) ~= "table" then return nil, "no_content" end
    local terms = (dd.glossary_data and dd.glossary_data.terms) or {}
    local function unmark(s)
        -- ※23⛬ : balise de glossaire (index à partir de 0) -> terme anglais
        return (s:gsub("※(%d+)[\226-\244][\128-\191]+", function(n)
            local t = terms[tonumber(n) + 1]
            return t and t[1] or ""
        end))
    end
    local out = {}
    for _, p in ipairs(dd.body) do
        if type(p) == "string" and p ~= "" then out[#out + 1] = "<p>" .. esc(unmark(p)) .. "</p>" end
    end
    if #out == 0 then return nil, "no_content" end
    return table.concat(out, "\n")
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
