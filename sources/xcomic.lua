-- Xcomic.me — source générée par Sefirah Source Hub (modèle sans IA). À relire et tester.
-- Contrat : voir extensions/mangapill.lua du plugin Sefirah.
local logger = require("logger")
local BASE   = "https://xcomic.me"
local SEARCH = "https://xcomic.me/search?word={q}&page={page}"
local BROWSE = "https://xcomic.me/search?page={page}&sortby=score"
local LISTP  = "/title/"
local CHAPP  = "/chapter/"
local UA = "Mozilla/5.0 (Linux; Android 10; K) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Mobile Safari/537.36"

local function get(p)
    local url = p:match("^https?://") and p or (BASE .. p)
    local body, code = require("core.net").get(url, { headers = { ["User-Agent"] = UA, ["Referer"] = BASE .. "/" }, timeout = 15 })
    if body and #body > 2 then return body end
    logger.warn("Xcomic.me: échec", url, tostring(code))
    return nil, tostring(code)
end

-- ===== décodage des entités HTML (&#x27; &#39; &amp; &eacute; …) en une seule passe =====
local function cp2utf8(c)
    if not c or c <= 0 or c > 0x10FFFF then return nil end
    if c < 0x80 then return string.char(c) end
    if c < 0x800 then return string.char(0xC0 + math.floor(c / 64), 0x80 + c % 64) end
    if c < 0x10000 then return string.char(0xE0 + math.floor(c / 4096), 0x80 + math.floor(c / 64) % 64, 0x80 + c % 64) end
    return string.char(0xF0 + math.floor(c / 262144), 0x80 + math.floor(c / 4096) % 64, 0x80 + math.floor(c / 64) % 64, 0x80 + c % 64)
end
local ENT = { amp = "&", lt = "<", gt = ">", quot = '"', apos = "'", nbsp = " ",
    rsquo = "’", lsquo = "‘", ldquo = "“", rdquo = "”", hellip = "…", ndash = "–", mdash = "—", laquo = "«", raquo = "»",
    eacute = "é", egrave = "è", ecirc = "ê", euml = "ë", agrave = "à", acirc = "â", ccedil = "ç", icirc = "î", iuml = "ï",
    ocirc = "ô", ugrave = "ù", ucirc = "û", uuml = "ü", oelig = "œ", Eacute = "É", Egrave = "È", Agrave = "À", Ccedil = "Ç" }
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
local function para(h) -- texte avec paragraphes (descriptions)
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
local function abs(u) if not u then return nil end if u:sub(1,2)=="//" then return "https:"..u end if u:sub(1,1)=="/" then return BASE..u end return u end
local function enc(s) return (tostring(s):gsub("([^%w%-%._~])", function(c) return string.format("%%%02X", c:byte()) end)) end
local function rel(h) return (h:gsub("^"..BASE:gsub("%p","%%%0"), "")) end
-- clé de comparaison d'un lien : sans domaine, sans ?query, sans # ni / final, en minuscules
local function norm(h)
    h = h:gsub("^https?://[^/]+", ""):gsub("[?#].*$", ""):gsub("/+$", "")
    return h:lower()
end
-- /_next/image?url=XXX&w=… (Next.js) -> l'image d'origine XXX
local function unnext(u)
    local q = u:match("/_next/image%?url=([^&]+)")
    if not q then return u end
    return (q:gsub("%%(%x%x)", function(h) return string.char(tonumber(h, 16)) end))
end
-- adresse d'image inutilisable (img/None, null, undefined…)
local function bad_cover(u)
    local last = (u:gsub("[?#].*$", ""):match("([^/]*)$") or ""):lower()
    return last == "" or last == "none" or last == "null" or last == "undefined" or last == "nan" or last == "false"
end
local function cover_of(img)
    if not img then return nil end
    for _, k in ipairs({ "data-src", "data-lazy-src", "data-original", "src", "srcset" }) do
        local u = attr(img, k)
        if k == "srcset" and u then u = u:match("^%s*(%S+)") end
        if u and u ~= "" and not u:match("^data:") and not u:lower():find("placeholder", 1, true) and not u:lower():find("blank", 1, true) and not bad_cover(u) then
            return abs(unnext(dec(u)))
        end
    end
    return nil
end

-- contenu (équilibré) de la balise ouverte en position "from" : gère les <div> imbriquées
local function inner(html, from, tn)
    local open, close = "<" .. tn, "</" .. tn
    local depth, p = 1, from
    while true do
        local a = html:find(open, p, true)
        local b = html:find(close, p, true)
        if not b then return nil end
        if a and a < b then
            if not html:sub(a + #open, a + #open):match("%w") then depth = depth + 1 end
            p = a + #open
        else
            if not html:sub(b + #close, b + #close):match("%w") then
                depth = depth - 1
                if depth == 0 then return html:sub(from, b - 1) end
            end
            p = b + #close
        end
    end
end
-- premier élément (div, article, section…) dont la classe contient cls ; renvoie son contenu complet
local function grab(html, cls)
    local pos = 1
    while true do
        local s, e, tn, attrs = html:find("<(%a%w*)(%s[^>]*)>", pos)
        if not s then return nil end
        local c = attr(attrs, "class")
        if c and c:find(cls, 1, true) then
            local out = inner(html, e + 1, tn)
            if out and #out > 50 then return out end
        end
        pos = e + 1
    end
end

-- liste et chapitres sous le même préfixe (ex. /read/123/ et /read/123/p4.html) : l'œuvre est le lien court, le chapitre le lien long
local function after_list(h)
    local s, e = norm(h):find(LISTP:lower(), 1, true)
    if not s then return nil end
    return norm(h):sub(e + 1)
end
local function is_work(h)
    if LISTP == "" or not h:find(LISTP, 1, true) then return false end
    if CHAPP ~= "" and h:find(CHAPP, 1, true) then
        if CHAPP ~= LISTP then return false end
        local a = after_list(h)
        return a ~= nil and a ~= "" and not a:find("/", 1, true)
    end
    return true
end
local function is_chap(h)
    if CHAPP == "" or not h:find(CHAPP, 1, true) then return false end
    if CHAPP == LISTP then
        local a = after_list(h)
        return a ~= nil and a:find("/", 1, true) ~= nil
    end
    return true
end

-- couverture d'une fiche : og:image, sinon la première <img> dont l'alt est le titre (pas d'og:image utile sur /title/)
local function fiche_cover(page)
    local og = page:match('property="og:image"[^>]-content="([^"]*)"') or page:match('content="([^"]*)"[^>]-property="og:image"')
    if og and og ~= "" and not bad_cover(og) and not og:find("/_f/31/", 1, true) then return abs(dec(og)) end
    local h1 = page:match("<h1[^>]*>(.-)</h1>")
    local name = h1 and txt(h1) or ""
    for tag in page:gmatch("<img[^>]->") do
        if name ~= "" and dec(attr(tag, "alt") or "") == name then
            local c = cover_of(tag)
            if c then return c end
        end
    end
    return nil
end

local function parse_list(html)
    local out, idx = {}, {}
    for tag, inner_html in html:gmatch("(<a%s[^>]->)(.-)</a>") do
        local href = attr(tag, "href")
        if href and is_work(href) then
            local k = norm(href)
            local img = inner_html:match("<img[^>]->")
            local title = attr(tag, "title")
            if title == "" then title = nil end
            local name = title or (img and attr(img, "alt"))
            if name and name ~= "" then name = dec(name) else name = txt(inner_html) end
            -- un alt d'image se termine souvent par « 封面 » (couverture) : on l'enlève
            if not title then name = name:gsub("封面$", ""):gsub("%s+$", "") end
            local cover = cover_of(img)
            local it = idx[k]
            if it then -- même œuvre déjà vue (autre lien, autre forme d'URL) : on complète seulement
                if title and not it.titled then it.name = dec(title); it.titled = true end
                if it.name == "" and name ~= "" then it.name = name end
                if not it.cover and cover then it.cover = cover end
            else
                it = { name = name, path = rel(href), cover = cover, titled = title ~= nil }
                idx[k] = it
                out[#out+1] = it
            end
        end
    end
    local res = {}
    for _, it in ipairs(out) do if it.name ~= "" then res[#res+1] = it end end
    -- couvertures manquantes (liste sans image, image invalide) : og:image de la fiche, 8 au maximum pour rester rapide
    local budget = 8
    for _, it in ipairs(res) do
        if not it.cover and budget > 0 then
            budget = budget - 1
            local ok, page = pcall(get, it.path)
            if ok and page then
                it.cover = fiche_cover(page)
            end
        end
    end
    return res
end

local ext = { id = "xcomic", name = "Xcomic.me", site = BASE, lang = "en", version = "0.5.0",
    type = "manga", hasReviews = false, chapterCommentsPanel = false }

function ext:popularNovels(page)
    local url = BROWSE:gsub("{page}", tostring(page or 1))
    local html, err = get(url)
    if not html then return { novels = {}, error = "Site injoignable (" .. tostring(err) .. ")" } end
    return { novels = parse_list(html) }
end

function ext:searchNovels(term, page)
    term = tostring(term or ""):match("^%s*(.-)%s*$")
    if term == "" then return ext:popularNovels(page) end
    local values = { q = enc(term), page = tostring(page or 1) }
    local url = SEARCH:gsub("{(%a+)}", values)
    local html, err = get(url)
    if not html then return { novels = {}, error = "Recherche impossible (" .. tostring(err) .. ")" } end
    return { novels = parse_list(html) }
end

local function meta(html, path)
    local t = html:match("<h1[^>]*>(.-)</h1>")
    local name = t and txt(t) or ""
    if name == "" then name = dec(html:match('property="og:title"[^>]-content="([^"]*)"') or "") end
    if name == "" then name = path end
    local og = html:match('property="og:description"[^>]-content="([^"]*)"')
        or html:match('content="([^"]*)"[^>]-property="og:description"')
        or html:match('name="description"[^>]-content="([^"]*)"') or ""
    og = dec(og)
    local summary = og
    -- description souvent tronquée (« … ») dans og:description : on cherche la version complète dans la page
    if og == "" or og:sub(-3) == "..." or og:sub(-3) == "…" or #og < 200 then
        local head = (og:gsub("%s+", " ")):sub(1, 25)
        for _, k in ipairs({ "synopsis", "summary", "description", "resume", "intro", "story", "desc" }) do
            local b = grab(html, k)
            if b and select(2, b:gsub("<a%s", "")) <= 3 then
                local d = para(b)
                if #d > #og and #d > 60 and #d < 4000 and (head == "" or (d:gsub("%s+", " ")):find(head, 1, true)) then
                    summary = d
                    break
                end
            end
        end
    end
    local function ogp(p) return dec(html:match('property="' .. p .. '"[^>]-content="([^"]*)"') or html:match('content="([^"]*)"[^>]-property="' .. p .. '"') or "") end
    local cv = fiche_cover(html)
    local cat = ogp("og:novel:category")
    return { name = name, path = path, cover = cv,
        summary = summary, author = ogp("og:novel:author"), status = ogp("og:novel:status"), genres = cat ~= "" and { cat } or {} }
end

-- xcomic : la fiche (/title/…) ne liste que les « sources » (groupes de scan) ; les chapitres sont sur /source/xxx, paginés (?page=N).
-- Un même numéro peut apparaître deux fois (anciens doublons) : on garde la première occurrence (la plus récente).
local function chap_list(sp)
    local out, seen_k, seen_n = {}, {}, {}
    local last, p = 1, 1
    while p <= last and p <= 15 do
        local html = get(p == 1 and sp or (sp .. "?page=" .. p))
        if not html then break end
        if p == 1 then
            for pn in html:gmatch("[?&]page=(%d+)") do local v = tonumber(pn); if v > last then last = v end end
        end
        for tag, inner_html in html:gmatch("(<a%s[^>]->)(.-)</a>") do
            local href = attr(tag, "href")
            if href and is_chap(href) then
                local k = norm(href)
                if not seen_k[k] then
                    seen_k[k] = true
                    local name = (txt(inner_html):gsub("%s+%d+%s*%a+%s+ago$", ""))
                    if name == "" then name = dec(attr(tag, "title") or "") end
                    local n = tonumber(name:match("[Cc]hapter%s*(%d+%.?%d*)") or name:match("[Cc]h%.?%s*(%d+%.?%d*)"))
                    if not (n and seen_n[n]) then
                        if n then seen_n[n] = true end
                        out[#out+1] = { name = name ~= "" and name or ("Chapitre " .. (#out + 1)), path = rel(href), n = n }
                    end
                end
            end
        end
        p = p + 1
    end
    local all = #out > 1
    for _, c in ipairs(out) do if not c.n then all = false break end end
    if all then
        table.sort(out, function(a, b) return a.n < b.n end)
    else -- le site liste du plus récent au plus ancien
        local r = {}
        for i = #out, 1, -1 do r[#r+1] = out[i] end
        out = r
    end
    return out
end

-- ===== SOURCES (groupes de scan) : même principe que LNCrawler =====
-- Chemin d'une fiche : « /title/ID » (source par défaut) ou « /title/ID?source=SID » (source choisie).
-- Chaque source a donc son propre chemin : bibliothèque, progression et chapitres téléchargés restent séparés.
local function split_path(path)
    local base, sid = tostring(path):match("^([^?]+)%?source=(%w+)$")
    if base then return base, sid end
    return (tostring(path):gsub("%?.*$", "")), nil
end

-- code pays d'un drapeau emoji (🇬🇧 = deux « regional indicators ») -> langue
local FLAG_LANG = { gb = "en", us = "en", ca = "en", au = "en", mx = "es", es = "es", ar = "es", co = "es", cl = "es",
    br = "pt", pt = "pt", jp = "ja", kr = "ko", cn = "zh", tw = "zh", ua = "uk", ru = "ru" }
local function flag_lang(before)
    local cc
    for a, b in before:gmatch("\240\159\135([\166-\191])\240\159\135([\166-\191])") do
        cc = string.char(a:byte() - 166 + 97, b:byte() - 166 + 97)
    end
    if not cc then return "" end
    return FLAG_LANG[cc] or cc
end

-- sources listées sur la fiche : { { id, name, lang, chapters } }
local function parse_sources(html)
    local anchors, firstpos = {}, {}
    local pos = 1
    while true do
        local s, e, tag = html:find("(<a%s[^>]->)", pos)
        if not s then break end
        local href = attr(tag, "href")
        local sid = href and norm(href):match("^/source/(%w+)$")
        if sid and not firstpos[sid] then
            firstpos[sid] = true
            anchors[#anchors + 1] = { id = sid, s = s, e = e }
        end
        pos = e + 1
    end
    local out = {}
    for n, a in ipairs(anchors) do
        local stop = anchors[n + 1] and anchors[n + 1].s - 1 or math.min(#html, a.e + 3000)
        local t = txt(html:sub(a.e + 1, stop))
        local chapters = tonumber((((t:match("(%d[%d,]*)%s+chapters") or "0"):gsub(",", "")))) or 0
        local name = ""
        local k = t:lower():find("#" .. a.id, 1, true)
        if k then name = t:sub(k + 1 + #a.id) end
        name = name:gsub("\240\159\135[\166-\191]", ""):gsub("Contact.*$", ""):gsub("©.*$", ""):match("^%s*(.-)%s*$")
        if name == "" then name = "source " .. a.id end
        if #name > 40 then name = name:sub(1, 40) end
        out[#out + 1] = { id = a.id, name = name, chapters = chapters,
            lang = flag_lang(html:sub(math.max(1, a.s - 60), a.s - 1)) }
    end
    -- langue de l'utilisateur d'abord (réglage KOReader / Sefirah), à défaut l'anglais ; puis la source la plus fournie
    local opts, seen = {}, {}
    for _, x in ipairs(out) do
        if x.lang ~= "" and not seen[x.lang] then seen[x.lang] = true; opts[#opts + 1] = { id = x.lang } end
    end
    local ok, mine = pcall(function() return require("core.i18n").matchLanguage(opts) end)
    mine = (ok and mine) or "en"
    table.sort(out, function(x, y)
        local xm, ym = x.lang == mine, y.lang == mine
        if xm ~= ym then return xm end
        if x.lang ~= y.lang then
            if (x.lang == "") ~= (y.lang == "") then return y.lang == "" end
            if x.lang == "en" ~= (y.lang == "en") then return x.lang == "en" end
        end
        if x.chapters ~= y.chapters then return x.chapters > y.chapters end
        return x.id < y.id
    end)
    return out
end

-- Sources disponibles pour la fiche de `path` : { { path, label, lang, chapters, current } }
function ext:listSources(path)
    local base, cur = split_path(path)
    local html = get(base); if not html then return {} end
    local list = parse_sources(html)
    if not cur and list[1] then cur = list[1].id end
    local out = {}
    for _, s in ipairs(list) do
        out[#out + 1] = {
            path = base .. "?source=" .. s.id,
            label = string.format("%s · %s · %d ch", s.lang ~= "" and s.lang:upper() or "?", s.name, s.chapters),
            lang = s.lang, chapters = s.chapters, current = (s.id == cur),
        }
    end
    return out
end

function ext:parseNovelMeta(path)
    local base = split_path(path)
    local html = get(base); if not html then return nil end
    local m = meta(html, path); m.total_chapters = 0; return m
end

function ext:parseNovel(path)
    local base, cur = split_path(path)
    local html = get(base); if not html then return nil end
    local m = meta(html, path)
    if not cur then
        local list = parse_sources(html)
        cur = list[1] and list[1].id or nil
    end
    local ch = chap_list(cur and ("/source/" .. cur) or base)
    for i, c in ipairs(ch) do c.n = nil; c.chapter_number = i end
    m.chapters, m.totalPages = ch, 1
    return m
end

function ext:parseChapterImages(path)
    local html, err = get(path); if not html then return nil, "chapter_unreachable" end
    local images, seen = {}, {}
    local function add(u)
        if u and not seen[u] and not u:match("^data:") and not u:find("logo", 1, true) and not u:find("favicon", 1, true) then
            seen[u] = true; images[#images+1] = u
        end
    end
    for tag in html:gmatch("<img[^>]->") do
        local raw = attr(tag, "data-src") or attr(tag, "data-lazy-src") or attr(tag, "data-original") or attr(tag, "src")
        local u = raw and abs(dec(raw:match("^%s*(.-)%s*$")))
        if u and not u:find("/_f/31/", 1, true) then add(u) end
    end
    -- xcomic charge les pages en JavaScript : sans <img> dans le HTML, on lit les adresses d'images dans les scripts
    if #images == 0 then
        for sc in html:gmatch("<script[^>]*>(.-)</script>") do
            local body = sc:gsub("\\/", "/"):gsub("\\u0026", "&")
            for u in body:gmatch("https?://[^%s\"'\\<>]+") do
                local e = u:gsub("[?#].*$", ""):match("%.(%w+)$")
                if e and ({ webp = 1, jpg = 1, jpeg = 1, png = 1, avif = 1 })[e:lower()] and not u:find("/_f/31/", 1, true) then add(u) end
            end
        end
    end
    if #images == 0 then return nil, "no_pages" end
    return { images = images, headers = { ["User-Agent"] = UA, ["Referer"] = BASE .. "/" } }
end

function ext:parseChapter(path) return "<p>Ce chapitre est un manga : il s'ouvre dans le lecteur d'images.</p>" end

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
