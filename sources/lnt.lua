-- Light Novels Translations — source écrite à la main pour Sefirah Source Hub (v0.2.0).
-- Site WordPress/WooCommerce en anglais : https://lightnovelstranslations.com (attention : « novelS » avec un S).
-- Liste = /browse/?paged=N ; fiche = /novel/<slug>/ ; sommaire = fiche?tab=table_contents ; chapitre = /novel/<slug>/<chapitre>/
-- Contrat : voir extensions/mangapill.lua du plugin Sefirah.
local logger = require("logger")
local BASE   = "https://lightnovelstranslations.com"
local LISTP  = "/novel/"
local UA = "Mozilla/5.0 (Linux; Android 10; K) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Mobile Safari/537.36"

local function get(p)
    local url = p:match("^https?://") and p or (BASE .. p)
    local body, code = require("core.net").get(url, { headers = { ["User-Agent"] = UA, ["Referer"] = BASE .. "/" }, timeout = 20 })
    if body and #body > 2 then return body end
    logger.warn("LNT: échec", url, tostring(code))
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
-- Couverture : Sefirah accepte plusieurs adresses séparées par une tabulation et essaie la suivante si la précédente échoue.
-- 1) l'optimiseur d'images du site lui-même (même domaine que le Referer, ~384 px donc léger ; sans « Accept: image/webp »
--    Next.js renvoie du JPEG, lisible partout) ; 2) l'image d'origine (WebP) sur le CDN.
local function cover_set(u)
    if not u or u == "" then return nil end
    if u:find("/_next/image", 1, true) then return u end
    return BASE .. "/_next/image?url=" .. enc(u) .. "&w=384&q=75" .. "\t" .. u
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

-- conteneur du texte : parmi les éléments dont la classe contient cls, le plus interne qui garde presque tous les <p>
-- (une classe utilitaire comme « space-y-4 » sert aussi à la navigation et à la mise en page)
local function count_p(h) return select(2, h:gsub("<p[%s>]", "")) end
local function grab_text(html, cls)
    local cands, pos, best = {}, 1, 0
    while true do
        local s, e, tn, attrs = html:find("<(%a%w*)(%s[^>]*)>", pos)
        if not s then break end
        local c = attr(attrs, "class")
        if c and c:find(cls, 1, true) then
            local out = inner(html, e + 1, tn)
            if out and #out > 50 then
                local n = count_p(out)
                cands[#cands + 1] = { out = out, n = n }
                if n > best then best = n end
            end
        end
        pos = e + 1
    end
    if #cands == 0 then return nil end
    if best < 3 then return cands[1].out end
    local chosen
    for _, c in ipairs(cands) do
        if c.n >= best * 0.8 and (not chosen or #c.out < #chosen.out) then chosen = c end
    end
    return chosen.out
end

-- ===================== Spécifique au site =====================
local function is_placeholder(u) return u and u:find("lnt%-banner%-wordmark") ~= nil end
-- pas de couverture : logo du site. Le PNG est transparent (il devient noir dans l'appli) :
-- on le passe par wsrv.nl pour l'aplatir sur un fond clair 2:3 (JPEG) ; repli sur le logo brut.
local LOGO = BASE .. "/wp-content/uploads/2026/10/lnt-banner-wordmark.png"
local PLACEHOLDER = "https://wsrv.nl/?url=" .. enc(LOGO) .. "&w=300&h=450&fit=contain&cbg=f3f7fa&bg=f3f7fa&output=jpg" .. "\t" .. LOGO
local function cover_clean(img)
    local u = cover_of(img)
    if not u or is_placeholder(u) then return PLACEHOLDER end
    return u
end

-- ===== Filtres de /browse/ : status, type, sortby, tag_name[] (identifiants de genre du site) =====
local function opts(list)
    local o = {}
    for _, p in ipairs(list) do o[#o + 1] = { id = p[1], label = p[2] } end
    return o
end
local GENRES = { { "121", "Action" }, { "122", "Adventure" }, { "220", "Ancient Times" }, { "145", "Anti-Hero Lead" },
    { "249", "Beautiful Female Lead" }, { "224", "Calm Protagonist" }, { "248", "Cohabitation" }, { "123", "Comedy" },
    { "241", "Dark Fantasy" }, { "146", "Isekai" }, { "148", "Drama" }, { "147", "Dungeon" }, { "177", "Ecchi" },
    { "251", "Fairies" }, { "153", "Fantasy" }, { "150", "Female Lead" }, { "151", "Gender Bender" },
    { "250", "Handsome Male Lead" }, { "125", "Harem" }, { "154", "Historical" }, { "156", "Horror" },
    { "255", "Japanese Light Novel" }, { "222", "Kingdom Building" }, { "157", "LitRPG" }, { "159", "Magic" },
    { "214", "Martial Arts" }, { "160", "Mecha" }, { "252", "Misunderstandings" }, { "254", "Modern Day" },
    { "161", "Mystery" }, { "162", "Non-Human Lead" }, { "163", "OP Main Lead" }, { "226", "Politics" },
    { "223", "Polygamy" }, { "164", "Post-Apocalyptic" }, { "225", "Pragmatic Protagonist" }, { "165", "Psychological" },
    { "166", "Reincarnation" }, { "167", "Revenge" }, { "126", "Romance" }, { "247", "Romantic Comedy" },
    { "169", "Ruling Class" }, { "127", "School Life" }, { "170", "Science Fiction" }, { "215", "Shounen" },
    { "172", "Slice of Life" }, { "253", "Slow Burn" }, { "171", "Sports" }, { "221", "Strategic Battles" },
    { "168", "Strategy" }, { "128", "Supernatural" }, { "158", "Tragedy" }, { "155", "Virtual Reality" },
    { "152", "War and Military" } }
local GENRE_OPTS = { { "all", "Tous" } }
for _, g in ipairs(GENRES) do GENRE_OPTS[#GENRE_OPTS + 1] = g end

local FILTERS = {
    { key = "status", label = "Statut", default = "all",
      options = opts({ { "all", "Tous" }, { "ongoing", "En cours" }, { "hiatus", "En pause" }, { "completed", "Terminé" } }) },
    { key = "type", label = "Type", default = "all",
      options = opts({ { "all", "Tous" }, { "translated", "Traduit" }, { "original", "Original" } }) },
    { key = "genre", label = "Genre", default = "all", options = opts(GENRE_OPTS) },
    { key = "sortby", label = "Tri", default = "most-recent",
      options = opts({ { "most-recent", "Nouveautés" }, { "asc", "Titre A–Z" }, { "desc", "Titre Z–A" }, { "chapters", "Plus de chapitres" },
          { "highest-rated", "Mieux notés" }, { "most-liked", "Plus aimés" } }) },
}

local function build_query(filters, page, term)
    local q = {}
    filters = filters or {}
    if term and term ~= "" then q[#q + 1] = "field-search=" .. enc(term) end
    for _, k in ipairs({ "status", "type" }) do
        local v = tostring(filters[k] or "")
        if v ~= "" and v ~= "all" then q[#q + 1] = k .. "=" .. enc(v) end
    end
    local g = tostring(filters.genre or "")
    if g ~= "" and g ~= "all" then q[#q + 1] = "tag_name%5B0%5D=" .. enc(g) end
    local s = tostring(filters.sortby or "")
    if s ~= "" and s ~= "most-recent" then q[#q + 1] = "sortby=" .. enc(s) end
    if page > 1 then q[#q + 1] = "paged=" .. page end
    return #q > 0 and ("?" .. table.concat(q, "&")) or ""
end

-- une carte = <article class="read_list-story-item"> … <h3><a href="…">Titre</a></h3>
local function parse_list(html)
    local out, seen = {}, {}
    for card in html:gmatch('<article class="read_list%-story%-item">(.-)</article>') do
        local tag, title_html = card:match('<h3>%s*(<a%s[^>]->)(.-)</a>')
        local href = tag and attr(tag, "href")
        if href and norm(href):find(LISTP, 1, true) and not seen[norm(href)] then
            seen[norm(href)] = true
            local name = txt(title_html)
            local cover = cover_clean(card:match("<img[^>]->"))
            if name ~= "" then out[#out + 1] = { name = name, path = rel(href), cover = cover } end
        end
    end
    return out
end

local ext = { id = "lnt", name = "Light Novels Translations", site = BASE, lang = "en", version = "0.2.0",
    popularFilters = FILTERS, searchFilters = FILTERS, hasReviews = true, chapterCommentsPanel = false }

local function list_page(page, options, term)
    local pg = math.max(tonumber(page) or 1, 1)
    local html, err = get(BASE .. "/browse/" .. build_query(options and options.filters, pg, term))
    if not html then
        if pg > 1 then return { novels = {} } end
        return { novels = {}, error = "Site injoignable (" .. tostring(err) .. ")" }
    end
    -- au-delà de la dernière page, WordPress renvoie une erreur ou la dernière page : on s'arrête
    local last = 1
    for n in html:gmatch("paged=(%d+)") do if tonumber(n) > last then last = tonumber(n) end end
    if pg > last then return { novels = {} } end
    return { novels = parse_list(html) }
end

function ext:popularNovels(page, options) return list_page(page, options, nil) end

function ext:searchNovels(term, page, options)
    term = tostring(term or ""):match("^%s*(.-)%s*$")
    return list_page(page, options, term)
end

-- ===== Fiche =====
local function fiche_url(path) return (path:gsub("/+$", "")) .. "/" end

local function meta(html, path)
    local t = html:match('<div class="novel_title">%s*<h3[^>]*>(.-)</h3>')
    local name = t and txt(t) or ""
    if name == "" then name = dec(html:match('property="og:title"[^>]-content="([^"]*)"') or "") end
    if name == "" then name = path end
    local img = html:match('<div class="col%-2 novel%-image">%s*(<img[^>]->)')
    local cv = img and cover_of(img)
    if cv and is_placeholder(cv) then cv = nil end
    if not cv then
        local og = html:match('property="og:image"[^>]-content="([^"]*)"')
        if og and not bad_cover(og) and not og:find("favicon", 1, true) and not is_placeholder(og) then cv = abs(dec(og)) end
    end
    cv = cv or PLACEHOLDER
    local blk = html:match('<div class="novel_text">(.-)</div>%s*<div class="row">') or grab(html, "novel_text") or ""
    local summary = para(blk)
    if summary == "" then summary = dec(html:match('name="description"[^>]-content="([^"]*)"') or "") end
    local author = html:match("<li><span>Author:</span>%s*(.-)</li>")
    local status = html:match('<div class="novel_status">(.-)</div>')
    local genres = {}
    local tags = html:match('<div class="novel_tags_item">(.-)</div>')
    if tags then for raw in tags:gmatch("<span>(.-)</span>") do local g = txt(raw); if g ~= "" then genres[#genres + 1] = g end end end
    return { name = name, path = path, cover = cv, summary = summary, author = txt(author or ""),
        status = txt(status or ""), genres = genres }
end

function ext:parseNovelMeta(path)
    local html = get(fiche_url(path)); if not html then return nil end
    local m = meta(html, path)
    m.total_chapters = tonumber(html:match('<div class="novel_chapters">%s*(%d+)')) or 0
    return m
end

-- ===== Sommaire : /novel/<slug>/?tab=table_contents (liste progressive par volume, JSON pour les pages suivantes) =====
local function jdecode(str)
    local ok_j, J = pcall(require, "rapidjson")
    if not ok_j then J = require("json") end
    local ok, d = pcall(J.decode, str)
    if ok and type(d) == "table" then return d end
    return nil
end

-- lignes de chapitres d'un fragment HTML ; les chapitres « lock » (accès anticipé VIP) sont illisibles sans compte : ignorés
local function rows_of(chunk, volume, out, seen)
    for row_tag, row in chunk:gmatch('(<li%s[^>]-class="[^"]*chapter%-item[^"]*"[^>]*>)(.-)</li>') do
        local cls = attr(row_tag, "class") or ""
        local atag, ahtml = row:match("(<a%s[^>]->)(.-)</a>")
        local href = atag and attr(atag, "href")
        if href and not (" " .. cls .. " "):find(" lock ", 1, true) and not seen[norm(href)] then
            seen[norm(href)] = true
            local name = dec(attr(atag, "title") or "")
            if name == "" then name = txt(ahtml) end
            out[#out + 1] = { name = name, path = rel(href), vol = volume,
                id = tonumber(attr(row_tag, "data-chapter-id") or cls:match("chapter%-(%d+)")) or 0 }
        end
    end
end

local NAVPAT = '<(%a+)[^>]-class="[^"]*lnt%-page%-nav[^"]*"[^>]*>(.-)</%1>'

-- ajoute les chapitres d'un fragment, puis suit les liens « Next » (réponse JSON {data:{html}}) ; renvoie rien
local function follow_pages(frag, vol, bucket, seen)
    local guard = 0
    while guard < 80 do
        guard = guard + 1
        local _, nav = frag:match(NAVPAT)
        local nxt
        for t, inner_html in (nav or ""):gmatch("(<a%s[^>]->)(.-)</a>") do
            if inner_html:lower():find("next", 1, true) then nxt = attr(t, "href") end
        end
        if not nxt then break end
        local body = get(dec(nxt) .. (nxt:find("?", 1, true) and "&" or "?") .. "lnt_fragment=toc")
        local data = body and jdecode(body)
        local f2 = data and type(data.data) == "table" and data.data.html
        if type(f2) ~= "string" then break end
        local before = #bucket
        rows_of(f2, vol, bucket, seen)
        if #bucket == before then break end
        frag = f2
    end
end

function ext:parseNovel(path)
    local base = fiche_url(path)
    local html = get(base); if not html then return nil end
    local m = meta(html, path)
    local toc = get(base .. "?tab=table_contents") or html
    local main, other, seen = {}, {}, {}
    for vol, section in toc:gmatch('<section class="lnt%-volume" data%-volume="(%d+)">(.-)</section>') do
        local bucket = (vol == "0") and other or main
        local frag = section
        -- seul le premier volume est déjà dans la page : les autres (data-loaded="0") se chargent un par un
        if not section:find('data%-loaded="1"') then
            local href = section:match('<a%s[^>]-class="lnt%-volume%-link"[^>]-href="([^"]*)"')
                or section:match('<a%s[^>]-href="([^"]*)"[^>]-class="lnt%-volume%-link"')
            if href then
                local body = get(dec(href) .. "&lnt_fragment=toc")
                local data = body and jdecode(body)
                frag = (data and type(data.data) == "table" and type(data.data.html) == "string" and data.data.html)
                    or (body and body:sub(1, 1) == "<" and body) or ""
            end
        end
        rows_of(frag, vol, bucket, seen)
        follow_pages(frag, vol, bucket, seen)
    end
    -- « Other chapters » (hors volume) : insérés selon leur identifiant WordPress, au bon endroit dans l'histoire
    for _, o in ipairs(other) do
        local at = #main + 1
        for i, c in ipairs(main) do if c.id > o.id then at = i break end end
        table.insert(main, at, o)
    end
    for i, c in ipairs(main) do c.chapter_number = i; c.vol = nil; c.id = nil end
    m.chapters, m.totalPages = main, 1
    return m
end

-- ===== Chapitre : <div class="text_story"> (titre en <h2>, texte en <p>) =====
function ext:parseChapter(path)
    local html = get(path); if not html then return "<p>Chapitre injoignable.</p>" end
    html = html:gsub("<script.-</script>", ""):gsub("<style.-</style>", ""):gsub("<ins.-</ins>", ""):gsub("<iframe.-</iframe>", "")
    local s, e = html:find('<div class="text_story">', 1, true)
    local body = s and inner(html, e + 1, "div")
    if not body then body = grab(html, "text_story") end
    if not body then return "<p>Texte du chapitre introuvable (classe « text_story »).</p>" end
    body = body:gsub("<h2[^>]*>.-</h2>", "", 1) -- le titre est déjà affiché par l'application
    local ps = {}
    for tag, p in body:gmatch("(<p%f[%s>][^>]*>)(.-)</p>") do
        if p:find("%S") and not (attr(tag, "class") or ""):find("lnt%-ad") then
            local align = (attr(tag, "style") or ""):find("center", 1, true) and ' style="text-align:center"' or ""
            ps[#ps + 1] = "<p" .. align .. ">" .. p .. "</p>"
        end
    end
    if #ps == 0 then return "<p>Texte du chapitre introuvable (aucun paragraphe).</p>" end
    return table.concat(ps)
end

-- ===== Avis : sur l'onglet « About » de la fiche (<li class="comment …"><article id="comment-N">) =====
-- Attention : le site écrit « <liclass= » (sans espace) ; on le tolère. Pas de pagination connue : une seule page.
function ext:parseReviews(path, page, sort)
    if (tonumber(page) or 1) > 1 then return { reviews = {}, has_more = false } end
    local html, err = get(fiche_url(path))
    if not html then return { reviews = {}, has_more = false, error = "Avis indisponibles (" .. tostring(err) .. ")" } end
    html = html:gsub("<script.-</script>", ""):gsub("<style.-</style>", "")
    local out, parent = {}, nil
    for li_cls, id, block in html:gmatch('<li%s*class="([^"]*)"[^>]*>%s*<article id="comment%-(%d+)"[^>]*>(.-)</article>') do
        local depth = (tonumber(li_cls:match("depth%-(%d+)")) or 1) - 1
        local body = block:match('<div class="comment%-content">(.-)<div class="like_comment_section">')
            or block:match('<div class="comment%-content">(.*)') or ""
        local text = para(body)
        if text ~= "" then
            local author = txt(block:match('<cite class="fn">(.-)</cite>') or "")
            local rating = tonumber(block:match('class="my%-rating"[^>]-data%-rating="([%d%.]+)"'))
            local likes = tonumber(block:match('class="count_like[^"]*">%s*(%-?%d+)')) or 0
            local date = block:match("<time[^>]-datetime=\"([^\"]*)\"")
            local av = block:match('<div class="avatar"><img[^>]-src=[\'"]([^\'"]+)[\'"]')
            local r = { id = id, author = author ~= "" and author or "Anonymous", rating = rating, content = text,
                likes = likes, dislikes = 0, date = date, avatar = av and dec(av) or nil, depth = depth }
            if depth > 0 and parent then r.parent_id = parent else parent = id; r.depth = 0 end
            out[#out + 1] = r
        end
    end
    if sort == "mostliked" then
        table.sort(out, function(a, b) return a.likes > b.likes end)
    elseif sort == "oldest" then
        local n = #out
        for i = 1, math.floor(n / 2) do out[i], out[n - i + 1] = out[n - i + 1], out[i] end
    end
    return { reviews = out, has_more = false }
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
