-- ZonaTMO (ex-Tumanga.org) — source Sefirah, v0.5.0
-- Le site a été refait : œuvres /library/<type>/<id>/<slug>, catalogue ET recherche /biblioteca?title=<q>&page=<n> (page 1 = première).
-- VÉRIFIÉ sur le HTML : catalogue, recherche, filtres, couvertures, pagination, FICHE ŒUVRE (synopsis, auteurs, genres, statut, chapitres).
-- NON VÉRIFIÉ (pas de HTML de chapitre disponible) : images d'un chapitre -> heuristiques.
local logger = require("logger")
local BASE   = "https://zonatmo.org"
local UA = "Mozilla/5.0 (Linux; Android 10; K) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Mobile Safari/537.36"
local DEBUG = false -- true : écrit dans le log ce que le parseur a trouvé

local function get(p)
    local url = p:match("^https?://") and p or (BASE .. p)
    local body, code = require("core.net").get(url, { headers = { ["User-Agent"] = UA, ["Referer"] = BASE .. "/", ["Accept-Language"] = "es-ES,es;q=0.9" }, timeout = 20 })
    if body and #body > 2 then
        if body:find("Just a moment", 1, true) and body:find("cloudflare", 1, true) then
            logger.warn("ZonaTMO: page de protection Cloudflare", url)
            return nil, "cloudflare"
        end
        return body
    end
    logger.warn("ZonaTMO: échec", url, tostring(code))
    return nil, tostring(code)
end

-- ===== décodage des entités HTML =====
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
    ocirc = "ô", ugrave = "ù", ucirc = "û", uuml = "ü", oelig = "œ", Eacute = "É", Egrave = "È", Agrave = "À", Ccedil = "Ç",
    aacute = "á", iacute = "í", oacute = "ó", uacute = "ú", ntilde = "ñ", Ntilde = "Ñ", iexcl = "¡", iquest = "¿" }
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
    h = (h or ""):gsub("<script.-</script>", " "):gsub("<style.-</style>", " "):gsub("<[^>]+>", " ")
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
local function abs(u) if not u then return nil end if u:sub(1,2)=="//" then return "https:"..u end if u:sub(1,1)=="/" then return BASE..u end return u end
local function enc(s) return (tostring(s):gsub("([^%w%-%._~])", function(c) return string.format("%%%02X", c:byte()) end)) end
local function rel(h) return (h:gsub("^"..BASE:gsub("%p","%%%0"), "")) end
local function norm(h)
    h = h:gsub("^https?://[^/]+", ""):gsub("[?#].*$", ""):gsub("/+$", "")
    return h:lower()
end
local function bad_cover(u)
    local last = (u:gsub("[?#].*$", ""):match("([^/]*)$") or ""):lower()
    return last == "" or last == "nobanner.jpg" or last == "noheader.jpg" or last == "none" or last == "null" or last == "undefined"
end
local function cover_of(img)
    if not img then return nil end
    for _, k in ipairs({ "data-src", "data-lazy-src", "data-original", "src", "srcset" }) do
        local u = attr(img, k)
        if k == "srcset" and u then u = u:match("^%s*(%S+)") end
        if u and u ~= "" and not u:match("^data:") and not u:lower():find("placeholder", 1, true) and not bad_cover(u) then
            return abs(dec(u))
        end
    end
    return nil
end

-- Certaines requêtes AJAX du site renvoient {"html":"..."} : on sait aussi lire ce format.
local function json_html(body)
    local _, e = body:find('"html"%s*:%s*"')
    if not e then return nil end
    local out, p = {}, e + 1
    while true do
        local q = body:find('[\\"]', p)
        if not q then return nil end
        out[#out + 1] = body:sub(p, q - 1)
        if body:sub(q, q) == '"' then break end
        local c = body:sub(q + 1, q + 1)
        if c == "u" then
            local hex = body:sub(q + 2, q + 5)
            local cp = tonumber(hex, 16)
            local used = 6
            if cp and cp >= 0xD800 and cp <= 0xDBFF and body:sub(q + 6, q + 7) == "\\u" then
                local lo = tonumber(body:sub(q + 8, q + 11), 16)
                if lo and lo >= 0xDC00 and lo <= 0xDFFF then
                    cp = 0x10000 + (cp - 0xD800) * 1024 + (lo - 0xDC00)
                    used = 12
                end
            end
            out[#out + 1] = cp2utf8(cp) or "?"
            p = q + used
        else
            local map = { n = NL, r = "", t = " ", ["/"] = "/", ['"'] = '"', ["\\"] = "\\", b = "", f = "" }
            out[#out + 1] = map[c] or c
            p = q + 2
        end
    end
    return table.concat(out)
end
local function page_html(body)
    if body:sub(1, 1) == "{" then return json_html(body) or body end
    return body
end

-- ===== CATALOGUE / RECHERCHE (vérifié) =====
-- carte : <a href=".../library/<type>/<id>/<slug>"> … <img class="cover-bg-img" src=…> … <h4 title="Titre"> … </a>
local function is_work(h)
    return h:match("/library/[%w_%-]+/%d+/[^/?#]+") ~= nil
end

local function parse_list(html)
    html = page_html(html)
    local out, idx = {}, {}
    for tag, inner_html in html:gmatch("(<a%s[^>]->)(.-)</a>") do
        local href = attr(tag, "href")
        if href and is_work(href) then
            local k = norm(href)
            local h4 = inner_html:match("<h4[^>]->")
            local name = h4 and attr(h4, "title")
            if not name or name == "" then name = txt(inner_html:match("<h4[^>]*>(.-)</h4>") or "") end
            name = dec(name or "")
            local cover = cover_of(inner_html:match("<img[^>]->"))
            if not idx[k] and name ~= "" then
                local it = { name = name, path = rel(href), cover = cover }
                idx[k] = it
                out[#out + 1] = it
            end
        end
    end
    if DEBUG then logger.info("ZonaTMO liste:", #out, "œuvres") end
    return out
end

-- ===== FILTRES (relevés sur /biblioteca) =====
local TYPE_OPTIONS = {
    { id = "", label = "Tous" }, { id = "manga", label = "Manga" }, { id = "manhua", label = "Manhua" },
    { id = "manhwa", label = "Manhwa" }, { id = "webtoon", label = "Webtoon" }, { id = "novel", label = "Novela" },
    { id = "comic", label = "Comic" }, { id = "one_shot", label = "One shot" }, { id = "doujinshi", label = "Doujinshi" },
    { id = "oel", label = "OEL" },
}
local DEMO_OPTIONS = {
    { id = "", label = "Tous" }, { id = "seinen", label = "Seinen" }, { id = "shoujo", label = "Shoujo" },
    { id = "shounen", label = "Shounen" }, { id = "josei", label = "Josei" }, { id = "kodomo", label = "Kodomo" },
}
local STATUS_OPTIONS = {
    { id = "", label = "Tous" }, { id = "ongoing", label = "En emisión" }, { id = "completed", label = "Completado" },
    { id = "ended", label = "Finalizado" }, { id = "hiatus", label = "En pausa" }, { id = "cancelled", label = "Cancelado" },
}
local ORDER_BY_OPTIONS = {
    { id = "likes_count", label = "Me gusta" }, { id = "alphabetically", label = "Alfabético" }, { id = "score", label = "Puntuación" },
    { id = "creation", label = "Création" }, { id = "release_date", label = "Fecha estreno" }, { id = "num_chapters", label = "Núm. capítulos" },
}
local ORDER_DIR_OPTIONS = { { id = "desc", label = "Décroissant" }, { id = "asc", label = "Croissant" } }

local GENRES_RAW = "133:+15;27:+18;144:+19;111:Academia;1:Acción;76:Action;81:Adult Cast;32:Adulto;77:Adventure;113:Aliens;71:Animación;134:Anti-Heroe;47:Apocalíptico;41:Artes Marciales;2:Aventura;89:Award Winning;45:Bender;136:Bestias;30:Boys Love;154:Celestialmoon Scan;62:Ciberpunk;9:Ciencia Ficción;3:Comedia;83:Comedy;66:Crimen;112:Cultivo;50:Demonios;46:Deporte;11:Deportes;147:Detective;92:Doujinshi;4:Drama;19:Ecchi;117:Ejercito;157:Epoca;123:Erotica;18:Escolar;93:Español;151:Evolución;70:Extranjero;161:Extraterrestre;25:Familia;5:Fantasía;121:Fantasía oscura;98:Fantasía urbana;78:Fantasy;115:Ficción;109:Gag Humor;79:Gender Bender;54:Género Bender;35:Girls Love;44:Gore;91:Gourmet;64:Guerra;20:Harem;40:Harem Inverso;145:Hetero;55:Historia;87:Historical;14:Histórico;6:Horror;16:Isekai;51:Josei;126:Love Polygon;162:Lunariascan;33:Maduro;26:Magia;107:Manga;21:MangoScan;106:Manhwa;142:Manhwa +19;17:Mecha;43:Militar;90:Military;7:Misterio;159:Moderno;141:Mucho Gogogo;138:Murim;85:Music;63:Música;102:Mystery;88:Mythology;60:Niños;155:Nobles;86:Novela;139:Odio-Amor;69:Oeste;158:Oficina;132:Omegaverse;104:Oneshot;56:Parodia;65:Policiaco;110:Premiados;120:Primer amor;148:Problemas Familiares;15:Psicológico;101:Psychological;61:Realidad;49:Realidad Virtual;22:Recuentos de la vida;36:Reencarnación;74:Reencuentro de la vida;24:Regresión;119:Reincarnation;137:Retornado;8:Romance;59:Samurái;84:School;108:School Life;131:Sci-Fi;53:Seinen;125:Self-Published;42:Shonen;94:Shonen-ai;95:Shonen-ai (Yaoi Soft);23:Shoujo;73:Shounen;129:Shounen Ai;39:Sistema;118:Sistema de Niveles;10:Slice of Life;29:Smut;75:Sobre natural;12:Sobrenatural;99:Sports;135:Stream;97:Super Natural;34:Supernatural;58:Superpoderes;48:Supervivencia;122:Suspense;100:Team Sports;67:Telenovela;13:Thriller;127:Time Travel;140:Toxicidad;156:Toxicidad Nivel Chernóbil;130:Trabajo;37:Tragedia;38:Transmigración;68:Traps;160:Universitario;152:Universitarios;82:Urban Fantasy;103:Vampire;57:Vampiros;128:Venganza;124:Viaje en el tiempo;105:Vida Cotidiana;28:Vida Escolar;116:Video Game;72:Webcomic;114:Webtoon;146:Workplace;31:Yaoi;96:Yaoi (Soft);52:Yuri"
local GENRE_OPTIONS = { { id = "", label = "Tous" } }
for id, label in GENRES_RAW:gmatch("(%d+):([^;]+)") do GENRE_OPTIONS[#GENRE_OPTIONS + 1] = { id = id, label = label } end

local FILTERS = {
    { key = "type",       label = "Type",         default = "",            options = TYPE_OPTIONS },
    { key = "demography", label = "Démographie",  default = "",            options = DEMO_OPTIONS },
    { key = "status",     label = "Statut",       default = "",            options = STATUS_OPTIONS },
    { key = "order_item", label = "Trier par",    default = "likes_count", options = ORDER_BY_OPTIONS },
    { key = "order_dir",  label = "Ordre",        default = "desc",        options = ORDER_DIR_OPTIONS },
    -- le site limite à 5 genres ; sélection multiple -> genders[]=id répété
    { key = "genre",      label = "Genres (5 max)", default = "",          multi = true, options = GENRE_OPTIONS },
}

local function build_url(term, page, filters, by)
    local f = filters or {}
    local ps = {
        "title=" .. enc(term or ""),
        "filter_by=" .. (by or "title"),
        "order_item=" .. enc((f.order_item and f.order_item ~= "") and f.order_item or "likes_count"),
        "order_dir=" .. enc((f.order_dir and f.order_dir ~= "") and f.order_dir or "desc"),
    }
    if f.type and f.type ~= "" and f.type ~= "all" then ps[#ps + 1] = "type=" .. enc(f.type) end
    if f.demography and f.demography ~= "" then ps[#ps + 1] = "demography=" .. enc(f.demography) end
    if f.status and f.status ~= "" then ps[#ps + 1] = "status=" .. enc(f.status) end
    local n, seen = 0, {}
    for id in tostring(f.genre or ""):gmatch("[^,]+") do
        if id ~= "" and id ~= "all" and not seen[id] and n < 5 then
            seen[id] = true; n = n + 1
            ps[#ps + 1] = "genders%5B%5D=" .. enc(id)
        end
    end
    ps[#ps + 1] = "_pg=1"
    ps[#ps + 1] = "page=" .. math.max(1, tonumber(page) or 1)
    return BASE .. "/biblioteca?" .. table.concat(ps, "&")
end

local ext = { id = "zonatmo", name = "ZonaTMO", site = BASE, lang = "es", version = "0.6.0",
    type = "manga",
    popularFilters = FILTERS, searchFilters = FILTERS, hasReviews = true, chapterCommentsPanel = false }

function ext:popularNovels(page, options)
    local html, err = get(build_url("", page, options and options.filters))
    if not html then return { novels = {}, error = "Site injoignable (" .. tostring(err) .. ")" } end
    return { novels = parse_list(html) }
end

function ext:searchNovels(term, page, options)
    term = tostring(term or ""):match("^%s*(.-)%s*$")
    local html, err = get(build_url(term, page, options and options.filters))
    if not html then return { novels = {}, error = "Recherche impossible (" .. tostring(err) .. ")" } end
    return { novels = parse_list(html) }
end

-- ===== FICHE ŒUVRE (vérifiée sur le HTML de One Piece) =====
local STATUS_WORDS = { "Publicándose", "En emisión", "En emision", "Finalizado", "Completado", "En pausa", "Cancelado" }

local function meta(html, path)
    local t = html:match("<h1[^>]*>(.-)</h1>")
    local name = t and txt(t) or ""
    if name == "" then name = dec(html:match('property="og:title"[^>]-content="([^"]*)"') or "") end
    if name == "" then name = path end

    local function ogp(p)
        return dec(html:match('property="' .. p .. '"[^>]-content="([^"]*)"') or html:match('content="([^"]*)"[^>]-property="' .. p .. '"') or "")
    end
    local cv = ogp("og:image")
    cv = (cv ~= "" and not bad_cover(cv)) and abs(cv) or nil

    -- synopsis complète : <p id="manga-synopsis">, sinon (tronquée) og:description
    local summary = ""
    local syn = html:match('id="manga%-synopsis"[^>]*>(.-)</p>')
    if syn then summary = para(syn) end
    if summary == "" then
        summary = ogp("og:description")
        if summary == "" then summary = dec(html:match('name="description"[^>]-content="([^"]*)"') or "") end
    end

    -- auteurs / artistes : liens /biblioteca?filter_by=author|artist&title=...
    local authors, aseen = {}, {}
    for tag, inner_html in html:gmatch("(<a%s[^>]->)(.-)</a>") do
        local href = attr(tag, "href") or ""
        if href:find("filter_by=author", 1, true) or href:find("filter_by=artist", 1, true) or href:find("/autor/", 1, true) then
            local a = txt(inner_html)
            -- "Eiichiro Oda" et "ODA Eiichiro" = même personne : clé = mots triés en minuscules
            local words = {}
            for w in a:lower():gmatch("%S+") do words[#words + 1] = w end
            table.sort(words)
            local k = table.concat(words, " ")
            if a ~= "" and not aseen[k] then aseen[k] = true; authors[#authors + 1] = a end
        end
    end

    -- genres : liens /tag/<slug> (après le <h1>)
    local genres, gseen = {}, {}
    local from = html:find("<h1", 1, true) or 1
    for tag, inner_html in html:sub(from, from + 20000):gmatch("(<a%s[^>]->)(.-)</a>") do
        local href = attr(tag, "href") or ""
        if href:find("/tag/", 1, true) or href:find("genders", 1, true) or href:find("/genero", 1, true) then
            local g = txt(inner_html)
            if g ~= "" and #g < 40 and not gseen[g] then gseen[g] = true; genres[#genres + 1] = g end
        end
    end

    -- statut : <span class="zt-hd__state zt-hd__state--publishing">Publicándose</span>
    local status = txt(html:match('class="zt%-hd__state[^"]*"[^>]*>(.-)</span>') or "")
    if status == "" then
        local zone = html:sub(from, from + 8000)
        for _, w in ipairs(STATUS_WORDS) do
            if zone:find(w, 1, true) then status = w; break end
        end
    end

    if DEBUG then logger.info("ZonaTMO fiche:", name, "genres=" .. #genres, "auteurs=" .. #authors, "statut=" .. status) end
    return { name = name, path = path, cover = cv, summary = summary,
        author = table.concat(authors, ", "), status = status, genres = genres }
end

function ext:parseNovelMeta(path)
    local html = get(path); if not html then return nil end
    local m = meta(html, path); m.total_chapters = 0; return m
end

-- ===== CHAPITRES (vérifié) =====
-- Chaque chapitre : <li class="... upload-link" data-chapter-number="1200"> avec
--   <a class="... chapter-link"> <span class="chapter-number">Capítulo 1200</span> </a>
--   et, dans .chapter-detail, <a href=".../view_uploads/<id>">Leer online</a>
function ext:parseNovel(path)
    local html = get(path); if not html then return nil end
    local m, ch, seen = meta(html, path), {}, {}
    for tag, inner in html:gmatch("(<li%s[^>]->)(.-)</li>") do
        if (attr(tag, "class") or ""):find("upload-link", 1, true) then
            -- lien de lecture (premier /view_uploads/ du bloc)
            local href
            for a in inner:gmatch("<a%s[^>]->") do
                local h = attr(a, "href")
                if h and h:find("/view_uploads/", 1, true) then href = h; break end
            end
            if href then
                local numstr = attr(tag, "data-chapter-number")
                local n = tonumber(numstr)
                -- libellé : texte du lien .chapter-link ("Capítulo 1200" + éventuel titre)
                local label = txt(inner:match("<a[^>]-chapter%-link[^>]*>(.-)</a>") or "")
                if label == "" then label = numstr and ("Capítulo " .. numstr) or "Capítulo" end
                local key = n or label
                if not seen[key] then
                    seen[key] = true
                    ch[#ch + 1] = { name = label, path = rel(abs(dec(href))), n = n }
                end
            end
        end
    end
    -- tri croissant par numéro (les chapitres sans numéro restent à la fin)
    table.sort(ch, function(a, b)
        if a.n and b.n then return a.n < b.n end
        return a.n ~= nil and b.n == nil
    end)
    for i, c in ipairs(ch) do c.chapter_number = c.n or i end
    if DEBUG then logger.info("ZonaTMO chapitres:", #ch) end
    m.chapters, m.totalPages = ch, 1
    return m
end

-- ===== AVIS / COMMENTAIRES (heuristique, NON vérifiée) =====
-- Basé sur les classes CSS de la fiche : .c-item (+ .c-item-reply pour les réponses), .c-name, .c-time, .c-text, .c-avatar-wrap img.
-- Le HTML des commentaires n'était pas dans le fichier fourni : si la liste reste vide, mets DEBUG = true et envoie-moi le log.
local function has_class(cl, name)
    if not cl then return false end
    for c in cl:gmatch("%S+") do if c == name then return true end end
    return false
end

-- premier élément du bloc portant la classe cname : renvoie son contenu et ses attributs
local function by_class(blk, cname)
    local pos = 1
    while true do
        local s, e, tn, attrs = blk:find("<(%a%w*)(%s[^>]*)>", pos)
        if not s then return nil end
        if has_class(attr(attrs, "class"), cname) then
            return blk:match("^(.-)</" .. tn .. ">", e + 1), attrs
        end
        pos = e + 1
    end
end

-- premier morceau de texte non vide d'un fragment HTML (ignore les badges de niveau placés après le pseudo)
local function first_text(h)
    h = (h or ""):gsub("<script.-</script>", ""):gsub("<style.-</style>", "")
    h = h:gsub("<[^>]*>", "\1")
    for chunk in h:gmatch("[^\1]+") do
        local t = dec(chunk):gsub("%s+", " "):match("^%s*(.-)%s*$")
        if t and t ~= "" then return t end
    end
    return nil
end

local NAME_CLASSES = { "c-name", "c-author", "c-user", "c-username", "c-user-name", "c-nick" }
local function find_name(head)
    for _, cn in ipairs(NAME_CLASSES) do
        local c = by_class(head, cn)
        local t = c and first_text(c)
        if t and not t:match("^%d+$") then return t end
    end
    -- lien vers un profil utilisateur
    for tag, inner in head:gmatch("(<a%s[^>]->)(.-)</a>") do
        local h = (attr(tag, "href") or ""):lower()
        if h:find("/user", 1, true) or h:find("/profile", 1, true) or h:find("/perfil", 1, true) or h:find("/u/", 1, true) then
            local t = first_text(inner)
            if t and not t:match("^%d+$") then return t end
        end
    end
    -- premier élément en gras / titre
    for _, tn in ipairs({ "strong", "b", "h4", "h5", "h6" }) do
        local c = head:match("<" .. tn .. "[^>]*>(.-)</" .. tn .. ">")
        local t = c and first_text(c)
        if t and not t:match("^%d+$") then return t end
    end
    return nil
end

local function find_avatar(head)
    for tag in head:gmatch("<img[^>]->") do
        local u = cover_of(tag)
        if u then return u end
    end
    -- avatar en image de fond (style="background-image:url(...)")
    local bg = head:match("background%-image%s*:%s*url%(%s*['\"]?([^'\")]+)")
    if bg and bg ~= "" and not bg:match("^data:") then return abs(dec(bg)) end
    return nil
end

function ext:parseReviews(path, page, sort)
    page = tonumber(page) or 1
    if page > 1 then return { reviews = {}, has_more = false } end
    local html, err = get(path)
    if not html then return { reviews = {}, has_more = false, error = "Avis indisponibles (" .. tostring(err) .. ")" } end
    -- on ignore les gabarits JS (ils contiennent du faux HTML de commentaire)
    html = html:gsub("<script.-</script>", ""):gsub("<template.-</template>", "")

    local starts, pos = {}, 1
    while true do
        local s, e, _, attrs = html:find("<(%a%w*)(%s[^>]*)>", pos)
        if not s then break end
        local cl = attr(attrs, "class")
        if has_class(cl, "c-item") then
            starts[#starts + 1] = { pos = s, attrs = attrs, reply = has_class(cl, "c-item-reply") }
        end
        pos = e + 1
    end

    local out, parent = {}, nil
    for i, st in ipairs(starts) do
        local stop = starts[i + 1] and (starts[i + 1].pos - 1) or (st.pos + 20000)
        local blk = html:sub(st.pos, stop)
        local body = by_class(blk, "c-text")
        local text = body and para(body) or ""
        if text ~= "" then
            local tp = blk:find("c%-text")
            local head = tp and blk:sub(1, tp) or blk:sub(1, 3000)
            local nm = find_name(head)
            local tc, ta = by_class(blk, "c-time")
            local date = ta and (attr(ta, "datetime") or attr(ta, "title")) or nil
            if not date or date == "" then date = tc and txt(tc) or nil end
            local av = find_avatar(head)
            if DEBUG and i <= 2 then logger.info("ZonaTMO avis bloc " .. i .. ":", blk:sub(1, 900)) end
            local id = attr(st.attrs, "data-id") or attr(st.attrs, "data-comment-id") or attr(st.attrs, "id") or ("c" .. i)
            local r = { id = id, author = nm or "Anonyme", content = text,
                date = date, avatar = av, likes = 0, dislikes = 0 }
            if st.reply and parent then r.parent_id = parent; r.depth = 1 else parent = id; r.depth = 0 end
            out[#out + 1] = r
        end
    end
    if DEBUG then logger.info("ZonaTMO avis:", #out, "(blocs c-item:", #starts .. ")") end
    if #starts == 0 and not html:find("c-empty", 1, true) then
        logger.warn("ZonaTMO: aucun bloc de commentaire dans la fiche (chargés en AJAX ?)")
    end
    return { reviews = out, has_more = false }
end

-- ===== IMAGES D'UN CHAPITRE (heuristique, non vérifiée) =====
local function bad_page(u)
    local l = u:lower()
    return u:match("^data:") or l:find("/tc/", 1, true) or l:find("logo", 1, true) or l:find("favicon", 1, true)
        or l:find("/images/", 1, true) or l:find("avatar", 1, true) or l:find("sticker", 1, true)
        or l:find("/covers/", 1, true) or l:find("loader", 1, true) or l:find("noheader", 1, true)
end

local bxor
do
    local ok, bit = pcall(require, "bit")
    if ok and bit and bit.bxor then bxor = bit.bxor
    else bxor = load("return function(a, b) return a ~ b end")() end
end
-- ancien format de tumanga.org (au cas où le nouveau site garde le même lecteur)
local READER_KEY = "m4ng4_r34d3r_1mg_x0r_k3y_2026"
local function reader_decrypt(hex)
    hex = (hex or ""):gsub("%s+", "")
    local out, klen = {}, #READER_KEY
    for i = 1, #hex - 1, 2 do
        local n = tonumber(hex:sub(i, i + 1), 16)
        if not n then return nil end
        out[#out + 1] = string.char(bxor(n, READER_KEY:byte(((i - 1) / 2) % klen + 1)))
    end
    return table.concat(out)
end

local function collect_images(html)
    local images, seen = {}, {}
    local function push(u)
        if not u then return end
        u = abs(dec(u:match("^%s*(.-)%s*$")):gsub("\\/", "/"))
        if u and u:match("^https?://") and not seen[u] and not bad_page(u) then seen[u] = true; images[#images + 1] = u end
    end
    -- 1) ancien blob chiffré
    local blob = html:match('<script[^>]-id="readerImagesData"[^>]*>(.-)</script>')
    if blob then
        local plain = reader_decrypt(blob)
        if plain then for line in plain:gmatch("[^\r\n]+") do push(line) end end
    end
    -- 2) balises <img> du lecteur
    if #images == 0 then
        for tag in html:gmatch("<img[^>]->") do
            local cls = (attr(tag, "class") or ""):lower()
            if cls:find("viewer", 1, true) or cls:find("reader", 1, true) or cls:find("page", 1, true) or cls:find("lozad", 1, true) or cls:find("chapter", 1, true) then
                push(attr(tag, "data-src") or attr(tag, "data-lazy-src") or attr(tag, "data-original") or attr(tag, "src"))
            end
        end
    end
    -- 3) URLs d'images dans les scripts (tableau JSON de pages)
    if #images == 0 then
        for sc in html:gmatch("<script[^>]*>(.-)</script>") do
            for u in sc:gmatch('https?:\\?/\\?/[^"\'%s<>\\]*[^"\'%s<>]-%.[Ww][Ee][Bb][Pp]') do push(u) end
            for u in sc:gmatch('https?:\\?/\\?/[^"\'%s<>]-%.[JjPp][PpNn][Gg]') do push(u) end
            for u in sc:gmatch('https?:\\?/\\?/[^"\'%s<>]-%.[Jj][Pp][Ee][Gg]') do push(u) end
        end
    end
    -- 4) toute <img> hors couvertures/logos
    if #images == 0 then
        for tag in html:gmatch("<img[^>]->") do
            push(attr(tag, "data-src") or attr(tag, "src"))
        end
    end
    return images
end

function ext:parseChapterImages(path)
    local html = get(path); if not html then return nil, "chapter_unreachable" end
    local images = collect_images(html)
    if #images < 2 then
        -- le site propose deux modes (paginé / cascade) : si la page n'a pas les images, on tente la version « cascade »
        local alt = html:match('href="([^"]*/cascade[^"]*)"')
        if not alt and path:find("/paginated", 1, true) then alt = (path:gsub("/paginated", "/cascade")) end
        if alt then
            local h2 = get(abs(dec(alt)))
            if h2 then
                local more = collect_images(h2)
                if #more > #images then images = more end
            end
        end
    end
    if DEBUG then logger.info("ZonaTMO images:", #images) end
    if #images == 0 then return nil, "no_pages" end
    return { images = images, headers = { ["User-Agent"] = UA, ["Referer"] = BASE .. "/" } }
end

function ext:parseChapter(path) return "<p>Ce chapitre est un manga : il s'ouvre dans le lecteur d'images.</p>" end

function ext:searchByAuthor(term, page, options)
    term = tostring(term or ""):match("^%s*(.-)%s*$")
    local html, err = get(build_url(term, page, options and options.filters, "author"))
    if not html then return { novels = {}, error = "Recherche impossible (" .. tostring(err) .. ")" } end
    return { novels = parse_list(html) }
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
