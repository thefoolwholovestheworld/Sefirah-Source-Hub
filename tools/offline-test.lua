-- Banc de test hors ligne pour les sources Sefirah.
-- Usage : lua5.4 tools/offline-test.lua sources/noveli.lua fixtures/noveli [-v]
-- Le dossier de fixtures contient map.json : { "routes":[{"match":"/api/novels?page=1","file":"popular.json"}], "scenario":{...} }
-- Aucune requête réseau : core.net.get répond avec les fichiers enregistrés. Une URL non enregistrée est signalée (« À capturer »).
local src, dir, verbose = arg[1], arg[2], arg[3] == "-v"
if not src or not dir then io.stderr:write("usage: lua5.4 tools/offline-test.lua <source.lua> <dossier_fixtures> [-v]\n") os.exit(2) end
local cjson = require("cjson")

local function readf(p) local f = io.open(p, "rb"); if not f then return nil end local s = f:read("a"); f:close(); return s end
local map = cjson.decode((assert(readf(dir .. "/map.json"), "map.json introuvable dans " .. dir)))
local missing, hits, netcalls = {}, 0, 0

local function lookup(url)
  local best, blen
  for _, r in ipairs(map.routes or {}) do
    if url:find(r.match, 1, true) and (not blen or #r.match > blen) then best, blen = r, #r.match end
  end
  return best
end

-- modules simulés
local function stub() return setmetatable({}, { __index = function(t) return function() return t end end, __call = function(t) return t end }) end
package.preload["logger"] = function() local l = {} for _, k in ipairs{"dbg","info","warn","err"} do l[k] = function(...) if verbose then io.stderr:write("[" .. k .. "] " .. table.concat((function(...) local t = {} for i = 1, select("#", ...) do t[i] = tostring((select(i, ...))) end return t end)(...), " ") .. "\n") end end end return l end
package.preload["core.net"] = function()
  return { get = function(url, opts)
    local r = lookup(url)
    if not r then missing[url] = true; return nil, "404 (non fixturée)" end
    hits = hits + 1; if verbose then io.stderr:write("[GET] " .. url .. " -> " .. r.file .. "\n") end
    local body = readf(dir .. "/" .. r.file)
    if not body then return nil, "fichier manquant : " .. r.file end
    return body, 200
  end }
end
package.preload["rapidjson"] = function() return { decode = cjson.decode, encode = cjson.encode } end
package.preload["json"] = package.preload["rapidjson"]
package.preload["datastorage"] = function() return { getSettingsDir = function() return "/tmp" end, getDataDir = function() return "/tmp" end, getFullDataDir = function() return "/tmp" end } end
for _, m in ipairs{"core.db","sefirah_settings","ui.panel","core.extmgr","core.epub","socket.url"} do package.preload[m] = stub end
for _, m in ipairs{"socket","socket.http","ssl.https"} do package.preload[m] = function() netcalls = netcalls + 1; return stub() end end

local chunk, err = loadfile(src)
if not chunk then print("✘ Le fichier ne se charge pas : " .. tostring(err)) os.exit(1) end
local ok, ext = pcall(chunk)
if not ok or type(ext) ~= "table" then print("✘ Le fichier ne renvoie pas de table ext : " .. tostring(ext)) os.exit(1) end

local fails, lines = 0, {}
local function rep(good, msg) lines[#lines + 1] = (good and "✔ " or "✘ ") .. msg; if not good then fails = fails + 1 end end
local function call(name, ...) if type(ext[name]) ~= "function" then return nil, "fonction absente" end local o, r = pcall(ext[name], ext, ...) if not o then return nil, tostring(r) end return r end

rep(type(ext.id) == "string" and ext.id:match("^[%w_%-]+$") ~= nil, "id valide (" .. tostring(ext.id) .. ")")
local sc = map.scenario or {}
local manga = ext.type == "manga" or sc.manga

if sc.popular then
  local r, e = call("popularNovels", math.tointeger(sc.popular.page or 1), {})
  local n = r and r.novels and #r.novels or 0
  local first = n > 0 and r.novels[1] or {}
  rep(n > 0 and (first.name or "") ~= "" and (first.path or "") ~= "", "Parcourir : " .. n .. " œuvre(s)" .. (e and (" — " .. e) or "") .. (r and r.error and (" — " .. r.error) or ""))
end
if sc.search then
  local r, e = call("searchNovels", sc.search.term or "love", 1, {})
  local n = r and r.novels and #r.novels or 0
  rep(n > 0, "Recherche « " .. (sc.search.term or "love") .. " » : " .. n .. " résultat(s)" .. (e and (" — " .. e) or ""))
end
local chapter_path
if sc.novel then
  local r, e = call("parseNovel", sc.novel.path)
  local n = r and r.chapters and #r.chapters or 0
  rep(r and (r.name or "") ~= "" and n > 0, "Fiche : « " .. tostring(r and r.name) .. " », " .. n .. " chapitre(s)" .. (e and (" — " .. e) or ""))
  if n > 0 then
    local bad = 0 for _, c in ipairs(r.chapters) do if (c.path or "") == "" or (c.name or "") == "" then bad = bad + 1 end end
    rep(bad == 0, "Chapitres : tous ont un nom et une adresse" .. (bad > 0 and (" (" .. bad .. " incomplets)") or ""))
    chapter_path = r.chapters[1].path
  end
end
local cp = (sc.chapter and sc.chapter.path) or chapter_path
if cp then
  if manga then
    local r, e = call("parseChapterImages", cp)
    local n = type(r) == "table" and #r or 0
    rep(n > 0, "Lecture : " .. n .. " image(s)" .. (e and (" — " .. e) or ""))
  else
    local r, e = call("parseChapter", cp)
    local txt = type(r) == "string" and r:gsub("<[^>]+>", "") or ""
    local len = #txt
    local errlike = txt:lower():find("introuvable", 1, true) or txt:lower():find("not found", 1, true) or txt:find("Adresses essayées", 1, true)
    local want = sc.chapter and sc.chapter.expect
    rep(len > 200 and not errlike and (not want or txt:find(want, 1, true) ~= nil),
      "Lecture : " .. len .. " caractères" .. (errlike and " — c'est un message d'erreur, pas le chapitre" or "") .. (want and txt:find(want, 1, true) == nil and (" — extrait attendu absent : « " .. want .. " »") or "") .. (e and (" — " .. e) or ""))
  end
end
rep(netcalls == 0, "Aucun accès réseau direct (socket/https) — tout passe par core.net")

for _, l in ipairs(lines) do print(l) end
local ml = {} for u in pairs(missing) do ml[#ml + 1] = u end table.sort(ml)
if #ml > 0 then print("\nÀ capturer (URL demandées mais absentes des fixtures) :") for _, u in ipairs(ml) do print("  - " .. u) end end
print(string.format("\n%d réponse(s) fixturée(s) servie(s), %d échec(s).", hits, fails))
os.exit(fails == 0 and 0 or 1)
