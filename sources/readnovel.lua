-- readnovel.eu — source générée par Sefirah Source Hub (modèle sans IA). À relire et tester.
-- Contrat : voir extensions/mangapill.lua du plugin Sefirah.
local logger = require("logger")
local T = require("core.i18n").T
local BASE   = "https://readnovel.eu"
local SEARCH = "https://readnovel.eu/search?q={q}"
local LISTP  = "/novel/"
local CHAPP  = ""
local CONT   = "reader-surface"
local UA = "Mozilla/5.0 (Linux; Android 10; K) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Mobile Safari/537.36"

local function get(p)
    local url = p:match("^https?://") and p or (BASE .. p)
    local body, code = require("core.net").get(url, { headers = { ["User-Agent"] = UA, ["Referer"] = BASE .. "/" }, timeout = 15 })
    if body and #body > 2 then return body end
    logger.warn("readnovel.eu: échec", url, tostring(code))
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

-- œuvre = /novel/<slug> (un seul segment après /novel/). Les chapitres sont sous /chapter/<slug>-<n>.
local function is_work(h)
    local n = norm(h)
    local s, e = n:find(LISTP:lower(), 1, true)
    if not s then return false end
    local a = n:sub(e + 1)
    return a ~= "" and not a:find("/", 1, true)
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
            local h3 = inner_html:match("<h3[^>]*>(.-)</h3>")
            local name = title or (h3 and txt(h3)) or (img and attr(img, "alt"))
            if name and name ~= "" then name = dec(name) else name = txt(inner_html) end
            -- un alt d'image se termine souvent par « 封面 » (couverture) : on l'enlève
            if not title then name = name:gsub("封面$", ""):gsub(" [Cc]over$", ""):gsub("%s+$", "") end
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

-- ===== FILTRES : l'adresse de la liste est construite à partir des choix de l'utilisateur =====
-- Une valeur vide ou « all » = pas de filtre : le paramètre est retiré de l'adresse.
local BROWSE = "https://readnovel.eu/category/{category}?status={status}&sort={sort}&page={page}"
local FJOIN  = {  }

local POPULAR_FILTERS = {
    { key = "category", label = "Category", default = "all", multi = false,
      options = {
        { id = "all", label = "Tous" },
        { id = "fantasy", label = "Fantasy" },
        { id = "romance", label = "Romance" },
        { id = "action", label = "Action" },
        { id = "adventure", label = "Adventure" },
        { id = "comedy", label = "Comedy" },
        { id = "drama", label = "Drama" },
        { id = "mtl", label = "MTL" },
        { id = "supernatural", label = "Supernatural" },
        { id = "slice-of-life", label = "Slice of Life" },
        { id = "harem", label = "Harem" },
        { id = "martial-arts", label = "Martial Arts" },
        { id = "xuanhuan", label = "Xuanhuan" },
        { id = "school-life", label = "School Life" },
        { id = "yaoi", label = "Yaoi" },
        { id = "mature", label = "Mature" },
        { id = "sci-fi", label = "Sci-fi" },
        { id = "mystery", label = "Mystery" },
        { id = "adult", label = "Adult" },
        { id = "historical", label = "Historical" },
        { id = "josei", label = "Josei" },
        { id = "shounen", label = "Shounen" },
        { id = "tragedy", label = "Tragedy" },
        { id = "psychological", label = "Psychological" },
        { id = "shoujo", label = "Shoujo" },
      } },
    { key = "status", label = "Status", default = "all", multi = false,
      options = {
        { id = "all", label = "Tous" },
        { id = "ONGOING", label = "Ongoing" },
        { id = "COMPLETED", label = "Completed" },
        { id = "HIATUS", label = "Hiatus" },
        { id = "DROPPED", label = "Dropped" },
      } },
    { key = "sort", label = "Sort", default = "all", multi = false,
      options = {
        { id = "all", label = "Par défaut" },
        { id = "popular", label = "Weekly" },
        { id = "monthly", label = "Monthly" },
        { id = "views", label = "All-time" },
        { id = "trending", label = "Trending" },
        { id = "rating", label = "Rating" },
        { id = "latest", label = "Updated" },
        { id = "new", label = "New" },
        { id = "chapters", label = "Chapters" },
        { id = "name", label = "A–Z" },
      } },
}

local function split(s, sep)
    local t, i = {}, 1
    while true do
        local a = s:find(sep, i, true)
        if not a then t[#t + 1] = s:sub(i); break end
        t[#t + 1] = s:sub(i, a - 1)
        i = a + 1
    end
    return t
end
-- valeur choisie pour un filtre (nil si vide ou « all »)
local function fval(sel, key)
    local v = sel and sel[key]
    if v == nil or v == "" or v == "all" then return nil end
    return tostring(v)
end
-- remplace {genre}, {page}, {q}… dans une adresse ; retire ce qui dépend d'un filtre vide
local function expand(tpl, sel, term, page)
    tpl = tpl:gsub("#.*$", "")
    local origin, rest = tpl:match("^(https?://[^/?]+)(.*)$")
    if not origin then origin, rest = "", tpl end
    local path, query = rest:match("^([^?]*)%??(.*)$")
    local function sub(s)
        local ok = true
        local r = s:gsub("{([%w_%-]+)}", function(k)
            if k == "page" then return tostring(page or 1) end
            if k == "q" then return enc(term or "") end
            local v = fval(sel, k)
            if not v then ok = false; return "" end
            local t = {}
            for x in v:gmatch("[^,]+") do t[#t + 1] = enc(x) end
            return table.concat(t, ",")
        end)
        return r, ok
    end
    local segs = {}
    for _, seg in ipairs(split(path, "/")) do
        local r, ok = sub(seg)
        if ok then segs[#segs + 1] = r end
    end
    local out = origin .. table.concat(segs, "/")
    local ps = {}
    if query ~= "" then
        for _, p in ipairs(split(query, "&")) do
            local name, key = p:match("^([^=]*)={([%w_%-]+)}$")
            local v = (key and key ~= "page" and key ~= "q") and fval(sel, key) or nil
            if v and FJOIN[key] == "rep" and v:find(",", 1, true) then
                for x in v:gmatch("[^,]+") do ps[#ps + 1] = name .. "=" .. enc(x) end
            else
                local r, ok = sub(p)
                if ok then ps[#ps + 1] = r end
            end
        end
    end
    if #ps > 0 then out = out .. "?" .. table.concat(ps, "&") end
    return out
end
local function browse_url(page, options)
    if BROWSE == "" then return BASE .. "/" end
    local sel = {}
    for k, v in pairs((options and options.filters) or {}) do sel[k] = v end
    -- aucun choix de l'utilisateur : valeurs par défaut des filtres (sinon /sort/{genre}/ perdrait son genre)
    for _, f in ipairs(POPULAR_FILTERS) do
        if sel[f.key] == nil or sel[f.key] == "" then sel[f.key] = f.default end
    end
    if not fval(sel, "category") then
        return expand(BASE .. "/browse?status={status}&sort={sort}&page={page}", sel, "", page)
    end
    return expand(BROWSE, sel, "", page)
end

local ext = { id = "readnovel", name = "ReadNovel", site = BASE, lang = "en", version = "0.3.0",
    popularFilters = POPULAR_FILTERS, searchFilters = {}, hasReviews = true, maxReviews = 100, chapterCommentsPanel = false }

function ext:popularNovels(page, options)
    local html, err = get(browse_url(page, options))
    if not html then return { novels = {}, error = T("Site injoignable (") .. tostring(err) .. ")" } end
    return { novels = parse_list(html) }
end

function ext:searchNovels(term, page, options)
    term = tostring(term or ""):match("^%s*(.-)%s*$")
    if term == "" then return ext:popularNovels(page, options) end
    local url = expand(SEARCH, options and options.filters, term, page)
    local html, err = get(url)
    if not html then return { novels = {}, error = T("Recherche impossible (") .. tostring(err) .. ")" } end
    return { novels = parse_list(html) }
end

local function meta_html(html, path)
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
    if #summary < 200 or summary:sub(-3) == "..." or summary:sub(-3) == "…" then
        local head = (og:gsub("%s+", " ")):sub(1, 25)
        for d in html:gmatch('"description"%s*:%s*"(.-[^\\])"') do
            d = d:gsub("\\u(%x%x%x%x)", function(h) return cp2utf8(tonumber(h, 16)) end):gsub("\\n", NL):gsub('\\"', '"'):gsub("\\/", "/")
            d = para(d)
            if #d > #summary and #d < 4000 and (head == "" or (d:gsub("%s+", " ")):find(head, 1, true)) then summary = d break end
        end
    end
    local function ogp(p) return dec(html:match('property="' .. p .. '"[^>]-content="([^"]*)"') or html:match('content="([^"]*)"[^>]-property="' .. p .. '"') or "") end
    local cv = abs(dec(html:match('property="og:image"[^>]-content="([^"]*)"')))
    if cv and bad_cover(cv) then cv = nil end
    local cat = ogp("og:novel:category")
    return { name = name, path = path, cover = cv,
        summary = summary, author = ogp("og:novel:author"), status = ogp("og:novel:status"), genres = cat ~= "" and { cat } or {} }
end

-- ===== JSON (Next.js : __NEXT_DATA__) =====
local ok_json, JSON = pcall(require, "rapidjson")
if not ok_json then ok_json, JSON = pcall(require, "json") end
local function jdecode(str)
    if not (ok_json and JSON and JSON.decode and str) then return nil end
    local ok, d = pcall(JSON.decode, str)
    if ok and type(d) == "table" then return d end
    return nil
end
local function as_str(v) if type(v) == "string" then return v end return nil end
local function as_num(v) if type(v) == "number" then return v end return tonumber(as_str(v) or "") end
local function esc(t) return (t:gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;")) end
local function clean_path(p) return (p:gsub("^https?://[^/]+", ""):gsub("[?#].*$", ""):gsub("/+$", "")) end

local function next_data(html)
    local s = html:find('id="__NEXT_DATA__"', 1, true)
    if not s then return nil end
    local a = html:find(">", s, true)
    local b = a and html:find("</script>", a, true)
    if not a or not b then return nil end
    local nd = jdecode(html:sub(a + 1, b - 1))
    return nd and nd.props and nd.props.pageProps or nil
end

-- page de fiche (page = tranche de 100 chapitres : ?page=N)
local function novel_page(path, pg)
    local u = path
    if pg and pg > 1 then u = path .. "?page=" .. pg end
    local html = get(u)
    if not html then return nil end
    return html, next_data(html)
end

local function meta(html, path, pp)
    local m = meta_html(html, path)
    local n = pp and pp.novel
    if type(n) ~= "table" then return m end
    local t = as_str(n.title)
    if t and t ~= "" then m.name = t end
    local d = as_str(n.description)
    if d and #d > 20 then m.summary = (d:gsub("\r", "")) end
    local a = type(n.author) == "table" and as_str(n.author.name) or nil
    if a and a ~= "" then m.author = a end
    local st = as_str(n.status)
    if st and st ~= "" then m.status = st:sub(1, 1):upper() .. st:sub(2):lower() end
    local g = {}
    for _, x in ipairs(type(n.genres) == "table" and n.genres or {}) do
        local nm = type(x) == "table" and as_str(x.name) or nil
        if nm then g[#g + 1] = nm end
    end
    if #g > 0 then m.genres = g end
    if not m.cover then
        local ck = as_str(n.coverKey)
        if ck then m.cover = "https://cdn.wuxiaworld.eu/" .. ck .. "-480.webp" end
    end
    m.total_chapters = as_num(n.chapterCount) or 0
    return m
end

function ext:parseNovelMeta(path)
    path = clean_path(path)
    local html, pp = novel_page(path, 1); if not html then return nil end
    return meta(html, path, pp)
end

-- chapitres d'une page de fiche : JSON si possible, sinon liens HTML
local function chapters_of(html, pp, slug)
    local out = {}
    local items = pp and pp.toc and pp.toc.items
    if type(items) == "table" and #items > 0 then
        for _, it in ipairs(items) do
            local n = as_num(it.number)
            if n then out[#out + 1] = { n = math.floor(n), name = as_str(it.title) or ("Chapter " .. math.floor(n)) } end
        end
        return out
    end
    local pat = "<a%s[^>]-href=\"/chapter/" .. slug:gsub("%p", "%%%0") .. "%-(%d+)\"[^>]*>(.-)</a>"
    for num, inner_html in html:gmatch(pat) do
        local t = txt(inner_html)
        out[#out + 1] = { n = tonumber(num), name = t:match(",%s*(.+)$") or ("Chapter " .. num) }
    end
    return out
end

local CH_CACHE = {}
function ext:parseNovel(path)
    path = clean_path(path)
    local c = CH_CACHE[path]
    if c and os.time() - c.t < 300 then return c.m end
    local html, pp = novel_page(path, 1)
    if not html then return nil end
    local m = meta(html, path, pp)
    local slug = path:match("([^/]+)$") or ""
    local pages = 1
    local ranges = pp and pp.toc and pp.toc.ranges
    if type(ranges) == "table" and #ranges > 0 then pages = #ranges
    else for p in html:gmatch("%?page=(%d+)#chapters") do pages = math.max(pages, tonumber(p) or 1) end end
    pages = math.min(pages, 80)
    local all = chapters_of(html, pp, slug)
    for pg = 2, pages do
        local h2, p2 = novel_page(path, pg)
        if not h2 then
            h2, p2 = novel_page(path, pg) -- un seul réessai
        end
        if not h2 then logger.warn("readnovel.eu: tranche de chapitres manquante", path, pg); break end
        for _, x in ipairs(chapters_of(h2, p2, slug)) do all[#all + 1] = x end
    end
    table.sort(all, function(a, b) return a.n < b.n end)
    local ch, seen = {}, {}
    for _, x in ipairs(all) do
        if not seen[x.n] then
            seen[x.n] = true
            ch[#ch + 1] = { name = x.name, path = "/chapter/" .. slug .. "-" .. x.n, chapter_number = #ch + 1 }
        end
    end
    m.chapters, m.totalPages, m.total_chapters = ch, 1, #ch
    CH_CACHE[path] = { t = os.time(), m = m }
    return m
end

function ext:parseChapter(path)
    path = clean_path(path)
    local html = get(path); if not html then return "<p>" .. T("Chapitre injoignable.") .. "</p>" end
    local pp = next_data(html)
    local paras = pp and pp.data and pp.data.chapter and pp.data.chapter.paragraphs
    local out = {}
    if type(paras) == "table" then
        for _, p in ipairs(paras) do
            if type(p) == "string" and p:match("%S") then out[#out + 1] = "<p>" .. esc(p) .. "</p>" end
        end
    end
    if #out == 0 then -- repli : paragraphes du HTML (publicités exclues)
        for p in html:gmatch('<p data%-tts%-paragraph="%d+">(.-)</p>') do out[#out + 1] = "<p>" .. p .. "</p>" end
    end
    if #out == 0 then return "<p>Texte du chapitre introuvable.</p>" end
    return table.concat(out)
end

-- ===== AVIS : API tRPC /api/trpc/review.list =====
local NOVEL_ID, REV_CUR = {}, {}
local SORTS = { newest = "newest", oldest = "oldest", mostliked = "helpful" }

local function novel_id(path)
    if NOVEL_ID[path] then return NOVEL_ID[path] end
    local html, pp = novel_page(path, 1)
    local id = pp and pp.novel and as_num(pp.novel.id)
    if not id and html then id = tonumber(html:match('"novel":{"id":(%d+)')) end
    if id then NOVEL_ID[path] = math.floor(id) end
    return NOVEL_ID[path]
end

local function review_fetch(id, sort, cursor)
    local input = '{"0":{"json":{"novelId":' .. id .. ',"sort":"' .. sort .. '","rating":null,"limit":10'
        .. (cursor and (',"cursor":"' .. cursor .. '"') or "") .. ',"direction":"forward"}}}'
    local body = get("/api/trpc/review.list?batch=1&input=" .. enc(input))
    local d = body and jdecode(body)
    local r = d and d[1] and d[1].result and d[1].result.data and d[1].result.data.json
    if type(r) ~= "table" or type(r.items) ~= "table" then return nil end
    return r.items, as_str(r.nextCursor)
end

local function to_review(r)
    local a = type(r.author) == "table" and r.author or {}
    return {
        id = tostring(as_num(r.id) or as_str(r.id) or ""),
        author = as_str(a.name) or "Anonyme",
        rating = as_num(r.rating),
        content = para(as_str(r.bodyHtml) or ""),
        likes = as_num(r.helpfulCount),
        avatar = as_str(a.avatar),
        date = as_str(r.createdAt),
    }
end

function ext:parseReviews(path, page, sort)
    local pg = tonumber(page) or 1
    path = clean_path(path)
    local id = novel_id(path)
    if not id then return { reviews = {}, has_more = false, error = true } end
    local sk = SORTS[sort] or "helpful"
    local cursor
    if pg > 1 then
        cursor = REV_CUR[id .. "|" .. sk .. "|" .. pg]
        if not cursor then return { reviews = {}, has_more = false } end
    end
    local items, nxt = review_fetch(id, sk, cursor)
    if pg == 1 and sk ~= "helpful" and (items == nil or #items == 0) then
        -- valeur de tri devinée refusée : repli sur « helpful » (confirmée)
        sk = "helpful"
        items, nxt = review_fetch(id, sk, nil)
    end
    if items == nil then return { reviews = {}, has_more = false, error = true } end
    local res = {}
    for _, r in ipairs(items) do
        local ok, rv = pcall(to_review, r)
        if ok and rv then res[#res + 1] = rv end
    end
    local more = nxt ~= nil and #res > 0
    if more then REV_CUR[id .. "|" .. sk .. "|" .. (pg + 1)] = nxt end
    return { reviews = res, has_more = more }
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
