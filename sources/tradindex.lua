-- Trad-index.com — source générée par Sefirah Source Hub (modèle sans IA). À relire et tester.
-- Contrat : voir extensions/mangapill.lua du plugin Sefirah.
local logger = require("logger")
local BASE   = "https://trad-index.com"
local SEARCH = "/catalogue?q={q}" -- l'ancienne page /recherche ne renvoie plus de résultats ; la recherche est dans /catalogue
local LISTP  = "/oeuvre/"
local CHAPP  = "/chapitre/"
local CONT   = "chapter-content"
local UA = "Mozilla/5.0 (Linux; Android 10; K) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Mobile Safari/537.36"

local function get(p)
    local url = p:match("^https?://") and p or (BASE .. p)
    local body, code = require("core.net").get(url, { headers = { ["User-Agent"] = UA, ["Referer"] = BASE .. "/" }, timeout = 15 })
    if body and #body > 2 then return body end
    logger.warn("Trad-index.com: échec", url, tostring(code))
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
            local lc = inner_html:match('class="line%-clamp%-%d[^"]*"[^>]*>(.-)</span>')
            if not title and lc and txt(lc) ~= "" then name = txt(lc)
            elseif name and name ~= "" then name = dec(name) else name = txt(inner_html) end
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
                local og = page:match('property="og:image"[^>]-content="([^"]*)"') or page:match('content="([^"]*)"[^>]-property="og:image"')
                if og and og ~= "" and not bad_cover(og) then it.cover = abs(dec(og)) end
            end
        end
    end
    return res
end

-- ===== filtres (type, avancement, genre, thématique, tri) =====
local function opts(list) local o = {} for _, p in ipairs(list) do o[#o + 1] = { id = p[1], label = p[2] } end return o end
local NB = "\194\160" -- espace insécable : certains genres du site en contiennent (« Tranche de vie », « Shoujo Ai »)
local ALL = { "all", "Tous" }

local TYPE_F  = { key = "type",  label = "Format",     default = "all", options = opts({ ALL,
    { "Web Novel", "Web Novel" }, { "Light Novel", "Light Novel" }, { "Manhwa", "Manhwa" } }) }
local ETAT_F  = { key = "etat",  label = "Avancement", default = "all", options = opts({ ALL,
    { "En cours", "En cours" }, { "Terminé", "Terminé" }, { "En pause", "En pause" } }) }
-- liste de secours ; elle est relue sur le site à la première ouverture du panneau (loadFilters)
local GENRE_F = { key = "genre", label = "Genres",     default = "all", options = opts({ ALL,
    { "Fantaisie", "Fantaisie" }, { "Romance", "Romance" }, { "Action", "Action" }, { "Aventure", "Aventure" },
    { "Drama", "Drama" }, { "Comédie", "Comédie" }, { "Xianxia", "Xianxia" }, { "School Life", "School Life" },
    { "Science-fiction", "Science-fiction" }, { "Harem", "Harem" }, { "Historique", "Historique" },
    { "Xuanhuan", "Xuanhuan" }, { "Horreur", "Horreur" }, { "Surnaturel", "Surnaturel" },
    { "arts martiaux", "Arts martiaux" }, { "Mystère", "Mystère" }, { "Wuxia", "Wuxia" },
    { "Tranche" .. NB .. "de" .. NB .. "vie", "Tranche de vie" }, { "Yaoi", "Yaoi" }, { "Mature", "Mature" },
    { "Psychologique", "Psychologique" }, { "Tragédie", "Tragédie" }, { "Mecha", "Mecha" }, { "Adulte", "Adulte" },
    { "armée", "Armée" }, { "culture", "Culture" }, { "Moderne", "Moderne" }, { "politique", "Politique" },
    { "Shoujo" .. NB .. "Ai", "Shoujo Ai" }, { "Shounen Ai", "Shounen Ai" }, { "Yuri", "Yuri" } }) }
local TAG_F   = { key = "tag",   label = "Thématiques", default = "all", options = opts({ ALL }) }
local TRI_F   = { key = "tri",   label = "Tri",        default = "recent", options = opts({
    { "recent", "Récentes" }, { "titre", "Titre A-Z" }, { "annee", "Année" } }) }
local FILTERS = { TYPE_F, ETAT_F, GENRE_F, TAG_F, TRI_F }

-- URL du catalogue avec recherche et filtres : /catalogue?type=…&genre=…&tag=…&etat=…&q=…&tri=…
local function catalogue_url(term, page, f)
    f = f or {}
    local q = {}
    local function add(k, v) if v and v ~= "" and v ~= "all" then q[#q + 1] = k .. "=" .. enc(v) end end
    add("type", f.type); add("genre", f.genre); add("tag", f.tag); add("etat", f.etat)
    if term and term ~= "" then q[#q + 1] = "q=" .. enc(term) end
    if f.tri and f.tri ~= "recent" then add("tri", f.tri) end
    local base = "/catalogue" .. (#q > 0 and ("?" .. table.concat(q, "&")) or "")
    if page > 1 then base = base .. (#q > 0 and "&" or "?") .. "page=" .. page end
    return base, (#q > 0 and table.concat(q, "&") or "")
end

local ext_state
local function list_catalogue(term, page, filters, errmsg)
    page = tonumber(page) or 1
    local url, key = catalogue_url(term, page, filters)
    local html, err = get(url)
    if not html then
        if page > 1 then return { novels = {} } end
        return { novels = {}, error = errmsg .. " (" .. tostring(err) .. ")" }
    end
    local novels = parse_list(html)
    -- si le site ignore « page », la page N renverrait les mêmes résultats que la page 1 : on s'arrête
    ext_state = ext_state or {}
    local first = novels[1] and novels[1].path or ""
    if page == 1 then
        ext_state[key] = first
    elseif first == "" or first == ext_state[key] then
        return { novels = {} }
    end
    return { novels = novels }
end

local ext = { id = "tradindex", name = "Trad-index.com", site = BASE, lang = "fr", version = "0.4.0",
    popularFilters = FILTERS, searchFilters = FILTERS, hasReviews = true, chapterCommentsPanel = false }

function ext:popularNovels(page, options)
    page = tonumber(page) or 1
    local res = list_catalogue("", page, options and options.filters, "Site injoignable")
    if page == 1 and #res.novels == 0 then -- repli : page d'accueil
        local html = get(BASE .. "/")
        if html then return { novels = parse_list(html) } end
    end
    return res
end

function ext:searchNovels(term, page, options)
    term = tostring(term or ""):match("^%s*(.-)%s*$")
    if term == "" then return ext:popularNovels(page, options) end
    return list_catalogue(term, page, options and options.filters, "Recherche impossible")
end

-- Les listes de formats, genres et thématiques sont relues sur le site (elles sont dans les données de /catalogue)
function ext:loadFilters()
    local html = get("/catalogue")
    if not html then return end
    local groups = {}
    for titre, vals in html:gmatch('\\"titre\\":\\"(.-)\\",\\"valeurs\\":%[(.-)%]') do
        local list = {}
        for nom, total in vals:gmatch('\\"nom\\":\\"(.-)\\",\\"total\\":(%d+)') do
            if nom ~= "" and not nom:find("\\", 1, true) then list[#list + 1] = { nom = nom, total = tonumber(total) } end
        end
        groups[titre] = list
    end
    local function fill(F, list, min)
        if not list or #list < min then return false end
        local o = { { id = "all", label = "Tous" } }
        local seen = {}
        for _, v in ipairs(list) do
            if not seen[v.nom] then
                seen[v.nom] = true
                o[#o + 1] = { id = v.nom, label = (v.nom:gsub(NB, " ")) .. " (" .. v.total .. ")" }
            end
        end
        F.options = o
        return true
    end
    fill(TYPE_F, groups["Format"], 1)
    local g = fill(GENRE_F, groups["Genres"], 5)
    local t = fill(TAG_F, groups["Thématiques"], 5)
    if g or t then self.filters_ready = true end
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
    local function jstr(x)
        if not x then return nil end
        x = x:gsub("\\u(%x%x%x%x)", function(h) return cp2utf8(tonumber(h, 16)) end)
        x = x:gsub('\\"', '"'):gsub("\\n", NL):gsub("\\/", "/"):gsub("\\\\", "\\")
        return dec(x)
    end
    local ld
    for blk in html:gmatch('<script type="application/ld%+json">(.-)</script>') do
        if blk:find('"@type":"Book"', 1, true) then ld = blk break end
    end
    local cv, au
    if ld then
        local d = jstr(ld:match('"description":"(.-)","image"'))
        if d and d ~= "" then summary = d end
        cv = ld:match('"image":"([^"]*)"')
        au = jstr(ld:match('"author":{"@type":"Person","name":"([^"]*)"'))
    end
    if cv and bad_cover(cv) then cv = nil end
    -- « Web Novel · Fantasy · En cours »
    local hdr = html:match('uppercase tracking%-%[0%.16em%] text%-gold%-600">(.-)</div>')
    local parts = {}
    if hdr then for p in txt(hdr):gmatch("[^·]+") do parts[#parts + 1] = p:match("^%s*(.-)%s*$") end end
    return { name = name, path = path, cover = cv, summary = summary, author = au or "",
        status = (#parts >= 2) and parts[#parts] or "", genres = (#parts >= 3) and { parts[2] } or {} }
end

function ext:parseNovelMeta(path)
    local html = get(path); if not html then return nil end
    local m = meta(html, path); m.total_chapters = 0; return m
end

function ext:parseNovel(path)
    local html = get(path); if not html then return nil end
    local m, ch, seen = meta(html, path), {}, {}
    for tag, inner_html in html:gmatch("(<a%s[^>]->)(.-)</a>") do
        local href = attr(tag, "href")
        local labelled = not inner_html:find('<span class="truncate">', 1, true)
            and (txt(inner_html) == "Commencer la lecture" or txt(inner_html) == "Dernier chapitre")
        if href and is_chap(href) and not labelled then
            local k = norm(href)
            local tt = inner_html:match('<span class="truncate">(.-)</span>')
            local name = tt and txt(tt) or txt(inner_html)
            if name == "" then name = dec(attr(tag, "title") or "") end
            if seen[k] then -- même chapitre vu plusieurs fois (derniers chapitres + sommaire, bouton « Lire ») : on garde le titre le plus long
                if #name > #seen[k].name then seen[k].name = name end
            else
                if name == "" then name = "Chapitre " .. (#ch + 1) end
                seen[k] = { name = name, path = rel(href) }
                ch[#ch+1] = seen[k]
            end
        end
    end
    local want = tonumber(html:match('<b class="text%-warm%-white">(%d+)</b> chapitres?'))
    local lastp = html:match('href="([^"]*/chapitre/[^"]*)"[^>]*>Dernier chapitre')
    local lastn = lastp and tonumber(lastp:match("(%d+)$"))
    if want and lastn and #ch < want and lastn <= 20000 then
        local base = path:gsub("[?#].*$", ""):gsub("/+$", "")
        local have = {}
        for _, c in ipairs(ch) do local n = tonumber(norm(c.path):match("(%d+)[^%d]*$")); if n then have[n] = true end end
        for n = 1, lastn do
            if not have[n] then ch[#ch + 1] = { name = "Chapitre " .. n, path = base .. "/chapitre/" .. n } end
        end
    end
    -- si chaque adresse finit par un numéro unique (p12.html, chapter-12), on trie dessus : plus de liste mélangée
    local sorted = #ch > 1
    local nums = {}
    for _, c in ipairs(ch) do
        local n = tonumber(norm(c.path):match("(%d+)[^%d]*$"))
        if not n or nums[n] then sorted = false break end
        nums[n] = true; c.n = n
    end
    if sorted then table.sort(ch, function(a, b) return a.n < b.n end) end
    for i, c in ipairs(ch) do c.chapter_number = i end
    m.chapters, m.totalPages = ch, 1
    return m
end

-- ===== avis (commentaires de l'œuvre) =====
-- L'API /api/commentaires veut l'identifiant interne de l'œuvre, qu'on lit une fois sur sa fiche.
local function json_lib() local okj, j = pcall(require, "rapidjson"); if okj then return j end return require("json") end
local oeuvre_ids = {}
local function oeuvre_id(path)
    path = tostring(path or ""):gsub("%?.*$", ""):gsub("^https?://[^/]+", "")
    if oeuvre_ids[path] then return oeuvre_ids[path] end
    local html = get(path .. "?onglet=commentaires")
    if not html then return nil end
    local id = html:match('oeuvreId\\":\\"(%w+)\\"') or html:match('"oeuvreId":"(%w+)"')
        or html:match('cibleId\\":\\"(%w+)\\"') or html:match('"cibleId":"(%w+)"')
    if id then oeuvre_ids[path] = id end
    return id
end
local function str(v) if type(v) == "string" and v ~= "" then return v end end

function ext:parseReviews(path, page, sort)
    page = tonumber(page) or 1
    local id = oeuvre_id(path)
    if not id then return { reviews = {}, has_more = false, error = "Identifiant de l'œuvre introuvable" } end
    local body, err = get("/api/commentaires?cible=oeuvre&id=" .. enc(id) .. "&page=" .. page)
    if not body then return { reviews = {}, has_more = false, error = "Avis indisponibles (" .. tostring(err) .. ")" } end
    local ok, data = pcall(function() return json_lib().decode(body) end)
    if not ok or type(data) ~= "table" then return { reviews = {}, has_more = false, error = "Réponse illisible" } end
    local reviews = {}
    if type(data.data) == "table" then
        for _, c in ipairs(data.data) do
            local texte = str(c.texte)
            if texte then
                reviews[#reviews + 1] = {
                    id = str(c.documentId),
                    author = str(c.pseudo) or (type(c.auteur) == "table" and str(c.auteur.username)) or "Anonyme",
                    content = texte,
                    date = str(c.createdAt),
                }
            end
        end
    end
    return { reviews = reviews, has_more = page < (tonumber(data.pages) or 1) }
end

function ext:parseChapter(path)
    local html = get(path); if not html then return "<p>Chapitre injoignable.</p>" end
    html = html:gsub("<script.-</script>", ""):gsub("<style.-</style>", "")
    -- 1) le conteneur de classe CONT (balise quelconque, <div> imbriquées gérées)
    local body = CONT ~= "" and grab(html, CONT) or nil
    -- 2) repli : tous les paragraphes <p> de la page
    if not body then
        local ps, n = {}, 0
        for p in html:gmatch("<p%f[%s>][^>]*>(.-)</p>") do
            local t = txt(p)
            if #t > 1 then ps[#ps+1] = "<p>" .. p .. "</p>"; n = n + #t end
        end
        if #ps >= 3 and n > 300 then body = table.concat(ps) end
    end
    if body then -- titre doublé en tête (Chapter 5: Chapter 5 Titre) : on retire le premier, sur les 700 premiers caractères seulement
        local head, tail = body:sub(1, 700), body:sub(701)
        head = head:gsub("[Cc]hapter%s+(%d+[%.%-]?%d*)%s*:%s*(<?[^<]-[Cc]hapter%s+%1)", "%2", 1)
        body = head .. tail
    end
    if not body or #body < 50 then return "<p>Texte du chapitre introuvable (classe « " .. CONT .. " »).</p>" end
    return body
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
