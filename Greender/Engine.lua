local ADDON, ns = ...

-- Motor de cálculo dentro del juego: el mismo modelo que el analizador de Python (greender/pricing.py,
-- valuation.py, spots.py, transforms.py) sobre GreenderDB y ns.DATA. El valor de un objeto no usa el histórico
-- (lo mismo que el analizador sin tendencias); el histórico de varios días (History.lua) solo da E.History y E.Trend.
local E = {}
ns.Engine = E

local floor, abs, log, max = math.floor, math.abs, math.log, math.max
local sort, concat = table.sort, table.concat
local unpack = unpack or table.unpack
local format = string.format

local SHELF_BAND = 0.10
local KEY_SHARE = 0.15
local GEAR_BAND = 3
local GEAR_MIN_SAMPLE = 10
local PRIOR_STRENGTH = 10
local NEAR_ILVL = 3
local CLASS_WEAPON, CLASS_ARMOR, CLASS_QUEST = 2, 4, 12
-- pricing.CLASS_RECIPE: una receta de una tienda sin ver cuenta 1 unidad (puede ser limitada o pedir reputación).
local CLASS_RECIPE = 9
local FRAGILE_SHARE = 0.6
local FRAGILE_AUCTIONS = 5
local FRAGILE_JUMP = 2
local SEARCH_LIMIT = 20
-- Iguales que en greender/spots.py.
local DEFAULT_MIN_SAMPLE = 30
local MIN_ACTIVE_KILLS = 5
local FEW_SPAWNS = 20
local LOOT_TRUSTED = 0.8
-- greender.spots.RARE_*: lo que la tabla externa no da y has visto pocas veces es suerte, no ritmo.
local RARE_MIN_SEEN, RARE_CAP, RARE_NAMES_SHOWN = 3, 0.02, 3
local MIN_SESSION_SECONDS = 60

local GAME_VENDOR = "precio de mercader del juego"
local SEED_VENDOR = "precio de mercader según Wowhead (sin comprobar en tu juego)"
local HIGH, MEDIUM, LOW, NONE = "alta", "media", "baja", "sin datos"
local CH_AUCTION, CH_VENDOR, CH_DE = "subasta", "mercader", "desencantar"
local CH_NONE, CH_QUEST = "sin salida", "objeto de misión"
local RANK = { alta = 3, media = 2, baja = 1 }

local GROUP_SCORED = "puntuada"
local GROUP_OUT = "fuera de tu rango de nivel"
local GROUP_AVOIDED = "evitada"
local GROUP_NODATA = "sin datos de botín"
local GROUP_ORDER = { [GROUP_SCORED] = 0, [GROUP_OUT] = 1, [GROUP_AVOIDED] = 2, [GROUP_NODATA] = 3 }

local cache = {}

-- Invalidate("sessions") solo rehace la lista de sesiones e Invalidate("resale") o ("craft") solo las reventas y las
-- fabricaciones (tras apuntar una tienda o leer recetas): las cotizaciones del escaneo (lo caro) se conservan.
function E.Invalidate(what)
  cache.own = nil
  if what == "sessions" then
    cache.sessions = nil
    return
  end
  -- "craft" (profesión leída) lo rehace todo: con ella puede cambiar también si desencantas.
  if what == "resale" then
    cache.resale, cache.craft, cache.learn = nil, nil, nil
    return
  end
  cache = {}
end

-- Utilidades ------------------------------------------------------------------------------------

local function num(v)
  if type(v) == "number" and v == v then return v end
  return nil
end

local function toint(v)
  if type(v) == "number" and v == v then return v >= 0 and floor(v) or -floor(-v) end
  if type(v) == "string" and v:match("^%d+$") then return tonumber(v) end
  return nil
end

-- round() de Python: los empates van al par.
local function roundEven(x)
  local f = floor(x)
  local d = x - f
  if d > 0.5 then return f + 1 end
  if d < 0.5 then return f end
  return f % 2 == 0 and f or f + 1
end

local function text(v)
  if type(v) == "string" and v ~= "" then return v end
  return nil
end

local function tbl(v)
  return type(v) == "table" and v or nil
end

local function weakest(...)
  local best, rank
  for i = 1, select("#", ...) do
    local level = select(i, ...)
    local r = RANK[level] or 0
    if rank == nil or r < rank then best, rank = level, r end
  end
  return best or NONE
end

-- Como "{:.0%}" de Python: los empates (62,5 %) van al par; %.0f no redondea igual en todos los Lua.
local function pct(x)
  return format("%d%%", roundEven(x * 100))
end

-- Igual que greender.fmt.format_money, para que los textos coincidan con el informe.
local function money(copper)
  local v = roundEven(copper)
  local sign = v < 0 and "-" or ""
  v = abs(v)
  local g, rest = floor(v / 10000), v % 10000
  local s, c = floor(rest / 100), rest % 100
  if g > 0 then
    local gold = (format("%d", g):reverse():gsub("(%d%d%d)", "%1."):reverse():gsub("^%.", ""))
    return format("%s%s o %d p %d c", sign, gold, s, c)
  end
  if s > 0 then return format("%s%d p %d c", sign, s, c) end
  return format("%s%d c", sign, c)
end
E.FormatMoney = money

local FOLD = {
  ["á"] = "a", ["à"] = "a", ["â"] = "a", ["ä"] = "a", ["Á"] = "a", ["À"] = "a", ["Â"] = "a", ["Ä"] = "a",
  ["é"] = "e", ["è"] = "e", ["ê"] = "e", ["ë"] = "e", ["É"] = "e", ["È"] = "e", ["Ê"] = "e", ["Ë"] = "e",
  ["í"] = "i", ["ì"] = "i", ["î"] = "i", ["ï"] = "i", ["Í"] = "i", ["Ì"] = "i", ["Î"] = "i", ["Ï"] = "i",
  ["ó"] = "o", ["ò"] = "o", ["ô"] = "o", ["ö"] = "o", ["Ó"] = "o", ["Ò"] = "o", ["Ô"] = "o", ["Ö"] = "o",
  ["ú"] = "u", ["ù"] = "u", ["û"] = "u", ["ü"] = "u", ["Ú"] = "u", ["Ù"] = "u", ["Û"] = "u", ["Ü"] = "u",
  ["ñ"] = "n", ["Ñ"] = "n", ["ç"] = "c", ["Ç"] = "c",
}

local function fold(s)
  s = (s:gsub("\195[\128-\191]", FOLD)):lower()
  return (s:gsub("%s+", " "):gsub("^ ", ""):gsub(" $", ""))
end
E.Fold = fold

local function sortedBy(list, less)
  for i, v in ipairs(list) do v.__i = i end
  sort(list, function(a, b)
    local r = less(a, b)
    if r ~= nil then return r end
    return a.__i < b.__i
  end)
  for _, v in ipairs(list) do v.__i = nil end
  return list
end

local function now()
  return type(time) == "function" and time() or 0
end

local function db()
  return type(GreenderDB) == "table" and GreenderDB or nil
end

local function data()
  return type(ns.DATA) == "table" and ns.DATA or {}
end

local function economy()
  if cache.eco then return cache.eco end
  local e = tbl(data().economy) or {}
  cache.eco = {
    fee = num(e.fee) or 0.05, lot = toint(e.lot) or 20,
    baitFactor = num(e.baitFactor) or 0.6, baitUnitsMax = num(e.baitUnitsMax) or 3,
    trend = num(e.trendThreshold) or 0.10,
    -- Reglas propias de pricing.py (SUPPLY_*, DEPTH_*): llegan en Data.lua; estos son sus mismos valores.
    supplyBand = num(e.supplyBand) or 0.30, supplyTrend = num(e.supplyTrendThreshold) or 0.20,
    depthBand = num(e.depthBand) or SHELF_BAND, wallLots = num(e.depthWallLots) or 10,
    -- Reventa (pricing.py, VENDOR_BUY_FACTOR y RESALE_*/FLIP_*).
    vendorBuyFactor = num(e.vendorBuyFactor) or 4, resaleMinMargin = num(e.resaleMinMargin) or 0.10,
    resaleMinProfit = num(e.resaleMinProfit) or 1000, flipMinProfit = num(e.flipMinProfit) or 1000,
    resaleMinVendors = num(e.resaleMinVendors) or 2, resaleWindowDays = num(e.resaleWindowDays) or 14,
    resaleMinDays = num(e.resaleMinDays) or 3,
  }
  return cache.eco
end

local function prefs()
  if cache.prefs then return cache.prefs end
  local p = tbl(data().prefs) or {}
  local kph, keys = {}, {}
  for k, v in pairs(tbl(p.kph) or {}) do
    local key, value = tonumber(k), num(v)
    if key and value then kph[key] = value; keys[#keys + 1] = key end
  end
  if #keys == 0 then kph[0] = 70; keys[1] = 0 end
  sort(keys)
  local range = tbl(p.levelRange) or {}
  cache.prefs = {
    kph = kph, keys = keys, minSample = toint(p.minSample) or DEFAULT_MIN_SAMPLE,
    respawn = num(p.respawnSeconds) or 300, minHours = num(p.minHours) or 0.5,
    immunityPenalty = num(p.immunityPenalty) or 0.10, fewMobsPenalty = num(p.fewMobsPenalty) or 0.15,
    low = num(range[1]) or -4, high = num(range[#range]) or 3,
    penalty = num(p.contestedPenalty) or 0, pvpRealm = p.pvpRealm ~= false,
    avoidElites = p.avoidElites ~= false, water = num(p.waterPerHour),
  }
  return cache.prefs
end

local function defaultKph(pf, diff)
  local keys = pf.keys
  local clamped = math.min(math.max(diff, keys[1]), keys[#keys])
  if pf.kph[clamped] then return pf.kph[clamped] end
  local lower = keys[1]
  for _, k in ipairs(keys) do if k <= clamped then lower = k end end
  return pf.kph[lower]
end

-- Precio fiable (pricing.py) -----------------------------------------------------------------------

local function cleanLadder(ladder)
  local tiers = {}
  for _, t in ipairs(tbl(ladder) or {}) do
    if type(t) == "table" then
      local p, u = num(t[1]), num(t[2])
      if p and u and p > 0 and u > 0 then tiers[#tiers + 1] = { p, toint(u) } end
    end
  end
  sort(tiers, function(a, b) return a[1] < b[1] end)
  return tiers
end

local function weightedMedian(tiers)
  local total = 0
  for _, t in ipairs(tiers) do total = total + t[2] end
  local half, cumulative = total / 2, 0
  for _, t in ipairs(tiers) do
    cumulative = cumulative + t[2]
    if cumulative >= half then return t[1] end
  end
  return tiers[#tiers][1]
end

local function splitBaits(tiers, eco)
  local threshold = eco.baitFactor * weightedMedian(tiers)
  local kept, baits = {}, {}
  for _, t in ipairs(tiers) do
    if t[1] < threshold and t[2] <= eco.baitUnitsMax then baits[#baits + 1] = t else kept[#kept + 1] = t end
  end
  return kept, baits
end

local function marketMin(ladder, minPrice, eco)
  local tiers = cleanLadder(ladder)
  if #tiers > 0 then
    local kept = splitBaits(tiers, eco)
    return kept[1][1]
  end
  minPrice = num(minPrice)
  if minPrice and minPrice > 0 then return minPrice end
  return nil
end

-- pricing.ladder_depth: unidades no cebo a menos de depthBand del mínimo, con el precio más bajo y el más alto.
local function ladderDepth(ladder, eco)
  local tiers = cleanLadder(ladder)
  if #tiers == 0 then return nil end
  local kept = splitBaits(tiers, eco)
  local first = kept[1][1]
  local units, high = 0, first
  for _, t in ipairs(kept) do
    if t[1] <= first * (1 + eco.depthBand) then
      units = units + t[2]
      if t[1] > high then high = t[1] end
    end
  end
  return units, first, high
end

local function expectedAverage(entry, shelf, units)
  if units <= shelf or shelf <= 0 then return entry end
  return entry * shelf * (1 + log((units + 0.5) / (shelf + 0.5))) / units
end

local function finish(units, entry, gross, eco, vendor, reliability, shelf, notes)
  local net = gross and gross * (1 - eco.fee) or nil
  local channel, value
  if net and net >= vendor and net > 0 then
    channel, value = CH_AUCTION, net
  else
    channel, value = CH_VENDOR, vendor
    if net and net < vendor then notes[#notes + 1] = "la subasta, descontada la comisión, paga menos que el mercader" end
  end
  return { units = units, entry = entry, gross = gross, net = net, vendor = vendor, value = value,
           channel = channel, reliability = reliability, shelf = shelf, notes = notes }
end

local function reliableSale(ladder, units, eco, vendor, minPrice, listed)
  units = max(1, toint(units) or 1)
  vendor = num(vendor) or 0
  local notes = {}
  local tiers = cleanLadder(ladder)
  if #tiers > 0 then
    local kept, baits = splitBaits(tiers, eco)
    if #baits == 1 then
      notes[#notes + 1] = "descartada 1 franja cebo"
    elseif #baits > 1 then
      notes[#notes + 1] = format("descartadas %d franjas cebo", #baits)
    end
    local first = kept[1][1]
    local entry = max(1, first - 1)
    local shelf = 0
    for _, t in ipairs(kept) do if t[1] <= first * (1 + SHELF_BAND) then shelf = shelf + t[2] end end
    local gross = expectedAverage(entry, shelf, units)
    local reliability = units <= shelf and HIGH or MEDIUM
    if units > shelf then
      notes[#notes + 1] = format("vendes %d y en el escalón barato hay %d: habrá que bajar o esperar", units, shelf)
    end
    return finish(units, entry, gross, eco, vendor, reliability, shelf, notes)
  end
  minPrice = num(minPrice)
  if minPrice and minPrice > 0 then
    local entry = max(1, minPrice - 1)
    local shelf = (num(listed) and listed > 0) and toint(listed) or 0
    local gross = shelf > 0 and expectedAverage(entry, shelf, units) or entry
    notes[#notes + 1] = "solo mínimo (sin escalera): puede ser un cebo"
    return finish(units, entry, gross, eco, vendor, LOW, shelf, notes)
  end
  return finish(units, nil, nil, eco, vendor, NONE, 0, notes)
end

-- Personajes --------------------------------------------------------------------------------------

function E.Chars()
  if cache.chars then return cache.chars end
  local out = {}
  local d = db()
  for key, c in pairs(d and tbl(d.chars) or {}) do
    if type(c) == "table" then
      out[#out + 1] = { key = tostring(key), name = text(c.name) or tostring(key):match("^([^-]*)"),
                        level = num(c.level), classFile = c.classFile, faction = c.faction, time = num(c.time) }
    end
  end
  sort(out, function(a, b)
    if (a.level or 0) ~= (b.level or 0) then return (a.level or 0) > (b.level or 0) end
    if (a.time or 0) ~= (b.time or 0) then return (a.time or 0) > (b.time or 0) end
    return a.key < b.key
  end)
  cache.chars = out
  return out
end

function E.Main()
  local chars = E.Chars()
  local d = db()
  local wanted = d and tbl(d.ui) and d.ui.main
  for _, c in ipairs(chars) do
    if c.key == wanted then return c end
  end
  return chars[1]
end

function E.SetMain(key)
  local d = db()
  if not d then return end
  d.ui = tbl(d.ui) or {}
  d.ui.main = key
  E.Invalidate()
end

local function charRecord(key)
  local d = db()
  local chars = d and tbl(d.chars) or {}
  if key then return tbl(chars[key]), key end
  local main = E.Main()
  return main and tbl(chars[main.key]) or nil, main and main.key
end

-- Token inglés de la clase (PRIEST…), como el nivel: el del personaje principal o el que juega.
local function mainClass()
  local main = E.Main()
  if main and text(main.classFile) then return main.classFile end
  if type(UnitClass) == "function" then
    local ok, _, token = pcall(UnitClass, "player")
    if ok and text(token) then return token end
  end
  return nil
end

local function mainLevel()
  local main = E.Main()
  if main and main.level then return main.level end
  if type(UnitLevel) == "function" then
    local ok, level = pcall(UnitLevel, "player")
    if ok and num(level) then return level end
  end
  return 1
end

-- Escaneos ----------------------------------------------------------------------------------------

local function playerRealm()
  if type(GetRealmName) ~= "function" then return nil end
  local ok, realm = pcall(GetRealmName)
  if ok and type(realm) == "string" then return realm end
  return nil
end

local function usable(scan)
  return type(scan) == "table" and type(scan.items) == "table" and next(scan.items) ~= nil
end

local function scans()
  local d = db()
  local out = {}
  for _, s in ipairs(d and tbl(d.scans) or {}) do
    if usable(s) then out[#out + 1] = s end
  end
  sort(out, function(a, b) return (num(a.time) or 0) > (num(b.time) or 0) end)
  return out
end

function E.Scan()
  if cache.scan ~= nil then return cache.scan or nil end
  local realm = playerRealm()
  local best, bestScore
  for _, s in ipairs(scans()) do
    local score = (s.partial and 0 or 1) + ((realm == nil or s.realm == realm) and 2 or 0)
    if not best or score > bestScore then best, bestScore = s, score end
  end
  cache.scan = best or false
  return best
end

local function previousScan(scan)
  if not scan then return nil end
  for _, s in ipairs(scans()) do
    if s ~= scan and (num(s.time) or 0) < (num(scan.time) or 0) and s.realm == scan.realm
        and s.faction == scan.faction then
      return s
    end
  end
  return nil
end

local function itemID(key, entry)
  return toint(entry.id) or tonumber(tostring(key):match("^(%d+)"))
end

-- Una entrada por objeto: la clave sin sufijo si existe, si no la menor (determinista).
local function quotesOf(scan)
  local out = {}
  for key, entry in pairs(scan and scan.items or {}) do
    if type(entry) == "table" then
      local id = itemID(key, entry)
      if id then
        local k = tostring(key)
        local base = k == tostring(id)
        local cur = out[id]
        if not cur or (base and not cur.base) or (not base and not cur.base and k < cur.key) then
          out[id] = { key = k, base = base, entry = entry }
        end
      end
    end
  end
  return out
end

-- Estado de cálculo (se rehace tras E.Invalidate) --------------------------------------------------

local INFO_TEXT = { "name", "equipLoc" }
local INFO_NUM = { "quality", "classID", "subclassID", "ilvl", "maxStack" }

local function fillInfo(info, src, vendorSource)
  for _, f in ipairs(INFO_TEXT) do
    if info[f] == nil then info[f] = text(src[f]) end
  end
  for _, f in ipairs(INFO_NUM) do
    if info[f] == nil then info[f] = toint(src[f]) end
  end
  if info.vendor == nil then
    local vendor = toint(src.vendor)
    if vendor then info.vendor, info.vendorSource = vendor, vendorSource end
  end
  if src.quest == true then info.quest = true end
end

local function infoFor(infos, id)
  local info = infos[id]
  if not info then
    info = { id = id }
    infos[id] = info
  end
  return info
end

local function canDisenchant(char)
  for _, p in ipairs(char and tbl(char.professions) or {}) do
    local name = type(p) == "table" and text(p.name)
    if name then
      local folded = fold(name)
      if folded:find("encant", 1, true) or folded:find("enchant", 1, true) then return true end
    end
  end
  return false
end

local function state()
  if cache.state then return cache.state end
  local st = { scan = E.Scan(), infos = {}, auction = {}, values = {}, gear = {}, mins = {} }
  st.quotes = quotesOf(st.scan)
  st.prev = previousScan(st.scan)
  for _, s in ipairs(scans()) do
    for id, q in pairs(s == st.scan and st.quotes or quotesOf(s)) do
      fillInfo(infoFor(st.infos, id), q.entry, GAME_VENDOR)
    end
  end
  local char = charRecord(nil)
  for _, field in ipairs({ "bagDetail", "bankDetail" }) do
    for _, detail in ipairs(char and tbl(char[field]) or {}) do
      local id = type(detail) == "table" and toint(detail.id)
      if id then fillInfo(infoFor(st.infos, id), detail, GAME_VENDOR) end
    end
  end
  for id, item in pairs(tbl(data().items) or {}) do
    local key = toint(id)
    if key and type(item) == "table" then
      fillInfo(infoFor(st.infos, key), { name = text(item.es) or text(item.name), quality = item.quality,
                                         vendor = item.vendor, quest = item.quest }, SEED_VENDOR)
    end
  end
  st.canDE = canDisenchant(char)
  cache.state = st
  return st
end

local function quoteMin(st, id)
  local cached = st.mins[id]
  if cached ~= nil then return cached or nil end
  local q = st.quotes[id]
  local value = q and marketMin(q.entry.ladder, q.entry.min, economy()) or nil
  st.mins[id] = value or false
  return value
end

local function auction(st, id, vendor, units)
  local eco = economy()
  units = units or eco.lot
  if vendor == nil then
    local info = st.infos[id]
    vendor = info and info.vendor
  end
  local key = id .. ":" .. tostring(vendor) .. ":" .. units
  local result = st.auction[key]
  if not result then
    local e = st.quotes[id] and st.quotes[id].entry
    result = reliableSale(e and e.ladder, units, eco, vendor, e and e.min, e and e.units)
    st.auction[key] = result
  end
  return result
end

local function materialValue(st, id)
  local r = auction(st, id)
  if r.value > 0 then return r.value, r.channel == CH_AUCTION and r.reliability or HIGH end
  return nil, NONE
end

-- Desencantar (transforms.DisenchantModel) ---------------------------------------------------------

local function deKind(classID)
  if classID == CLASS_ARMOR then return "armor" end
  if classID == CLASS_WEAPON then return "weapon" end
  return nil
end

local function deRule(table_, quality, kind, ilvl)
  for _, rule in ipairs(tbl(table_.rules) or {}) do
    local range = tbl(rule.ilvl) or {}
    if rule.quality == quality and rule.kind == kind and (range[1] or 0) <= ilvl and ilvl <= (range[2] or -1) then
      return rule
    end
  end
  return nil
end

local function deYield(quality, kind, ilvl)
  local table_ = tbl(data().disenchant)
  local rule = table_ and deRule(table_, quality, kind, ilvl)
  local lo, hi = ilvl - NEAR_ILVL, ilvl + NEAR_ILVL
  if rule then lo, hi = rule.ilvl[1], rule.ilvl[2] end
  local observed, n = {}, 0
  local d = db()
  for _, o in ipairs(d and tbl(d.disenchants) or {}) do
    local il = type(o) == "table" and toint(o.ilvl) or -1
    if type(o) == "table" and toint(o.quality) == quality and deKind(toint(o.classID)) == kind and il >= lo and il <= hi then
      n = n + 1
      for mat, count in pairs(tbl(o.results) or {}) do
        local id = toint(mat)
        if id then observed[id] = (observed[id] or 0) + (num(count) or 0) end
      end
    end
  end
  local prior = {}
  local hasPrior = false
  for _, o in ipairs(rule and tbl(rule.outcomes) or {}) do
    local item, chance, qmin, qmax = toint(o[1]), num(o[2]), num(o[3]), num(o[4])
    if item and chance and qmin and qmax then
      prior[item] = chance * (qmin + qmax) / 2
      hasPrior = true
    end
  end
  if not hasPrior and n == 0 then return nil end
  if not hasPrior then
    local q = {}
    for id, v in pairs(observed) do q[id] = v / n end
    return { q = q, sample = n, label = "solo tus desencantamientos", verified = true }
  end
  local w = n / (n + PRIOR_STRENGTH)
  local q = {}
  for id in pairs(prior) do q[id] = true end
  for id in pairs(observed) do q[id] = true end
  for id in pairs(q) do q[id] = w * (observed[id] or 0) / max(n, 1) + (1 - w) * (prior[id] or 0) end
  local verified = table_.verified == true
  local label = format("tabla %s (%s, %s)", tostring(table_.basis or "desconocida"), tostring(table_.source or "sin verificar"),
    verified and "verificada" or "sin verificar")
  return { q = q, sample = n, label = label, verified = verified }
end

local function disenchant(st, info)
  local kind = deKind(info.classID)
  if not st.canDE or not kind or (info.quality ~= 2 and info.quality ~= 3) or not info.ilvl then return nil end
  -- En Forever no se pueden desencantar varitas (subclase 19), herramientas (14), arrojadizas (16), cañas (20),
  -- camisas, tabardos, reliquias ni juguetes.
  local sub, loc = info.subclassID, info.equipLoc
  if (sub == nil or loc == nil) and info.id and C_Item and C_Item.GetItemInfoInstant then
    local _, _, _, iLoc, _, iCls, iSub = C_Item.GetItemInfoInstant(info.id)
    if iCls == info.classID then
      if sub == nil then sub = toint(iSub) end
      if loc == nil and iLoc ~= "" then loc = iLoc end
    end
  end
  if info.classID == CLASS_WEAPON and (sub == 14 or sub == 16 or sub == 19 or sub == 20) then return nil end
  if loc == "" or loc == "INVTYPE_NON_EQUIP" or loc == "INVTYPE_NON_EQUIP_IGNORE" or loc == "INVTYPE_BODY"
      or loc == "INVTYPE_TABARD" or loc == "INVTYPE_THROWN" or loc == "INVTYPE_RELIC" or loc == "INVTYPE_BAG"
      or loc == "INVTYPE_AMMO" or loc == "INVTYPE_QUIVER" then return nil end
  local y = deYield(info.quality, kind, info.ilvl)
  if not y then return nil end
  local mats = {}
  for id in pairs(y.q) do mats[#mats + 1] = id end
  if #mats == 0 then return nil end
  sort(mats)
  local total, levels, missing = 0, {}, 0
  for _, id in ipairs(mats) do
    local value, reliability = materialValue(st, id)
    if value then
      total = total + y.q[id] * value
      levels[#levels + 1] = reliability
    else
      missing = missing + 1
    end
  end
  if #levels == 0 then return nil end
  local base = (not y.verified and y.sample < 30) and LOW or MEDIUM
  local reliability = weakest(base, unpack(levels))
  if missing > 0 then reliability = weakest(reliability, LOW) end
  local provenance = y.sample > 0 and format("%s; %d desencantamientos tuyos", y.label, y.sample) or y.label
  return { value = total, reliability = reliability, provenance = provenance, missing = missing }
end

-- Mejor salida de un objeto (valuation.Valuer) -----------------------------------------------------

local function candidate(best, value, channel, reliability, provenance)
  if not best or value > best.value then
    return { value = value, channel = channel, reliability = reliability, provenance = provenance }
  end
  return best
end

local function merged(info, base)
  if not info then return base or {} end
  local out = {}
  for k, v in pairs(base or {}) do out[k] = v end
  for k, v in pairs(info) do
    if v ~= nil and k ~= "vendorSource" and k ~= "quest" then out[k] = v end
  end
  if info.vendor ~= nil then out.vendorSource = info.vendorSource end
  out.quest = (info.quest or (base and base.quest)) and true or false
  return out
end

local function seedLabel(id)
  local item = tbl(tbl(data().items) and data().items[id])
  return item and (text(item.es) or text(item.name)) or nil
end

local function value(st, id, bound, info, units)
  local cacheKey = not bound and not info and not units and id or nil
  if cacheKey and st.values[cacheKey] then return st.values[cacheKey] end
  local base = st.infos[id]
  local full = merged(info, base)
  local name = (info and info.name) or seedLabel(id) or (base and base.name) or format("objeto %d", id)
  local notes = {}
  local result
  -- Muchos «de misión» se comercian (Molleja de buitre, E'ko…): si la subasta los tiene, valen.
  local questItem = full.quest or full.classID == CLASS_QUEST
  if questItem and not st.quotes[id] then
    result = { value = 0, channel = CH_QUEST, reliability = HIGH, provenance = "objeto de misión: no se vende",
               notes = { "no se vende ni se subasta" } }
  else
    if questItem then notes[#notes + 1] = "objeto de misión, pero se vende en la subasta" end
    local best
    local vendor = full.vendor or 0
    if vendor > 0 then best = candidate(best, vendor, CH_VENDOR, HIGH, full.vendorSource or GAME_VENDOR) end
    local auctionResult
    if not bound and full.quality ~= 0 then
      auctionResult = auction(st, id, full.vendor, units)
      if auctionResult.net then
        local prov = st.scan and E.ScanProvenance(st.scan) or "sin datos de subasta"
        best = candidate(best, auctionResult.net, CH_AUCTION, auctionResult.reliability, prov)
        for _, n in ipairs(auctionResult.notes) do
          if not n:find("comisión", 1, true) then notes[#notes + 1] = n end
        end
      end
    elseif bound then
      notes[#notes + 1] = "ligado: no se puede subastar"
    end
    local de = disenchant(st, full)
    if de then
      best = candidate(best, de.value, CH_DE, de.reliability, de.provenance)
      if de.missing > 0 then
        notes[#notes + 1] = "algún material del desencantamiento no tiene precio: el valor se queda corto"
      end
    end
    if not best and questItem then
      result = { value = 0, channel = CH_QUEST, reliability = HIGH, provenance = "objeto de misión: no se vende",
                 notes = { "no se vende ni se subasta" } }
    else
      result = best or { value = 0, channel = CH_NONE, reliability = NONE,
                         provenance = "sin precio de subasta ni de mercader" }
      result.notes = notes
    end
    result.auction = auctionResult
  end
  result.id, result.name, result.quality = id, name, full.quality
  if cacheKey then st.values[cacheKey] = result end
  return result
end

function E.ScanProvenance(scan)
  local stamp = num(scan.time) and type(date) == "function" and date("%d-%m-%Y %H:%M", scan.time) or "?"
  return "escaneo de Greender del " .. stamp
end

local function median(list)
  sort(list)
  local n = #list
  if n % 2 == 1 then return list[(n + 1) / 2] end
  return (list[n / 2] + list[n / 2 + 1]) / 2
end

-- statistics.quantiles(n=4, method="inclusive")[0], con la misma aritmética.
local function firstQuartile(list)
  sort(list)
  local n = #list
  local m = n - 1
  local j, delta = floor(m / 4), m % 4
  return (list[j + 1] * (4 - delta) + (list[j + 2] or 0) * delta) / 4
end

local function gearBuckets(st)
  if st.buckets then return st.buckets end
  local buckets = {}
  for id, info in pairs(st.infos) do
    local q, c, il = info.quality, info.classID, info.ilvl
    if q and il and (c == CLASS_WEAPON or c == CLASS_ARMOR) and not info.quest then
      buckets[q] = buckets[q] or {}
      buckets[q][il] = buckets[q][il] or {}
      local b = buckets[q][il]
      b[#b + 1] = id
    end
  end
  st.buckets = buckets
  return buckets
end

local function randomGear(st, quality, avg)
  local key = quality .. ":" .. avg
  if st.gear[key] ~= nil then return st.gear[key] or nil end
  local center = roundEven(avg)
  local best
  local de = disenchant(st, { quality = quality, classID = CLASS_ARMOR, ilvl = center })
  if de then best = candidate(best, de.value, CH_DE, de.reliability, de.provenance) end
  if st.scan then
    local low, high = center - GEAR_BAND, center + GEAR_BAND
    local plural = quality == 2 and "verdes" or "azules"
    local vendors, mins = {}, {}
    local byLevel = gearBuckets(st)[quality] or {}
    for il = low, high do
      for _, id in ipairs(byLevel[il] or {}) do
        local vendor = st.infos[id].vendor
        if vendor and vendor ~= 0 then vendors[#vendors + 1] = vendor end
        local price = quoteMin(st, id)
        if price then mins[#mins + 1] = price end
      end
    end
    if #vendors > 0 then
      best = candidate(best, median(vendors), CH_VENDOR, HIGH,
        format("%s, mediana de %d %s de nivel %d–%d", GAME_VENDOR, #vendors, plural, low, high))
    end
    if #mins >= GEAR_MIN_SAMPLE then
      best = candidate(best, firstQuartile(mins) * (1 - economy().fee), CH_AUCTION, LOW,
        format("p25 de %d %s de nivel %d–%d en %s", #mins, plural, low, high, E.ScanProvenance(st.scan)))
    end
  end
  if best then
    best.name = format("equipo %s al azar (nivel %.0f)", quality == 2 and "verde" or "azul", avg)
    best.quality = quality
  end
  st.gear[key] = best or false
  return best
end

-- Cambio contra el escaneo anterior ----------------------------------------------------------------

local function change(st, id)
  if not st.prev then return nil end
  st.prevQuotes = st.prevQuotes or quotesOf(st.prev)
  local q = st.prevQuotes[id]
  local before = q and marketMin(q.entry.ladder, q.entry.min, economy())
  local current = quoteMin(st, id)
  if not before or not current or before <= 0 then return nil end
  local days = ((num(st.scan.time) or 0) - (num(st.prev.time) or 0)) / 86400
  return { factor = floor(current / before * 100 + 0.5) / 100, days = floor(days * 10 + 0.5) / 10 }
end

-- Mínimo de mercado de una entrada de escaneo (sin cebos si hay escalera): lo que guarda el histórico.
function E.MarketMin(entry)
  if type(entry) ~= "table" then return nil end
  return marketMin(entry.ladder, entry.min, economy())
end

-- Clave que cotiza cada objeto en un escaneo (la misma que usa el motor): el histórico guarda un punto por id.
function E.QuoteKeys(scan)
  local out = {}
  for id, q in pairs(quotesOf(scan)) do out[id] = q.key end
  return out
end

-- Histórico de precios ------------------------------------------------------------------------------------

-- Misma ventana que el analizador para la tendencia (valuation.HISTORY_DAYS).
local TREND_DAYS = 14
-- Regla de presentación propia, no dato del juego (pricing.LEVEL_*): barato o caro si el precio de hoy se aparta
-- más de un 15 % de la mediana de los 14 días anteriores, con al menos 3 días en esa ventana.
local LEVEL_BAND = 0.15
local LEVEL_DAYS = 14
local MIN_DAYS = 3
local MAX_POINTS = 60

-- pricing.relative_change: pendiente por mínimos cuadrados × duración / media. `points` ascendentes; `field` es
-- "min" (precio) o "units" (oferta).
local function relativeChange(points, field)
  local n = #points
  if n < 3 then return nil end
  local sx, sy = 0, 0
  for _, p in ipairs(points) do sx, sy = sx + p.day, sy + p[field] end
  local mx, my = sx / n, sy / n
  local span = points[n].day - points[1].day
  if my <= 0 or span <= 0 then return nil end
  local sxx, sxy = 0, 0
  for _, p in ipairs(points) do
    sxx = sxx + (p.day - mx) ^ 2
    sxy = sxy + (p.day - mx) * (p[field] - my)
  end
  local slope = sxx == 0 and 0 or sxy / sxx
  return slope * span / my
end

local function playerFaction()
  if type(UnitFactionGroup) ~= "function" then return nil end
  local ok, faction = pcall(UnitFactionGroup, "player")
  if ok and type(faction) == "string" then return faction end
  return nil
end

-- Reino-facción del escaneo que se enseña; sin escaneo, el del personaje. Auctionator solo guarda el del personaje.
local function historyScope()
  local H = ns.History
  local realm, faction = playerRealm(), playerFaction()
  local scan = E.Scan()
  if scan then
    local mine = (realm == nil or scan.realm == realm) and (faction == nil or scan.faction == faction)
    return H.SetKey(scan.realm, scan.faction), mine
  end
  return H.SetKey(realm, faction), true
end

local function walled(units)
  local eco = economy()
  return units ~= nil and eco.lot > 0 and units >= eco.wallLots * eco.lot
end

-- pricing.market_advice: consejo que junta precio y oferta. nil o sin datos cuentan como lo normal.
function E.Advice(level, trend, supply)
  if level == "expensive" then
    if supply == "low" then return "sell_now" end
    return supply == "high" and "sell_soon" or "sell"
  end
  if level == "cheap" then
    if supply == "high" then return "wait_full" end
    if trend ~= "down" then return "wait" end
    return nil
  end
  if supply == "low" then return "sell_quiet" end
  if supply == "high" then return "sell_few" end
  return nil
end

-- { units, low, high, wall } de una escalera de precios, o nil sin escalera (escaneo rápido).
function E.LadderDepth(ladder)
  local units, low, high = ladderDepth(ladder, economy())
  if not units then return nil end
  return { units = units, low = low, high = high, wall = walled(units) }
end

-- Todo lo del histórico a partir de puntos { day, min, units, own } ascendentes y ya recortados.
local function summarize(id, points, today)
  local H = ns.History
  local n = #points
  if n == 0 then return nil end
  local own, aux = 0, 0
  local low, high = points[1].min, points[1].min
  for _, p in ipairs(points) do
    if p.time == nil and H and H.Noon then p.time = H.Noon(p.day) end
    if p.own == false then aux = aux + 1 else own = own + 1 end
    if p.min < low then low = p.min end
    if p.min > high then high = p.min end
  end
  local last = points[n]
  local r = { id = id, points = points, days = n, spanDays = last.day - points[1].day, current = last.min,
              currentDay = last.day, low = low, high = high, enough = n >= MIN_DAYS, units = last.units,
              source = aux == 0 and "greender" or (own == 0 and "auctionator" or "mixed") }
  local q = state().quotes[id]
  local depth = q and q.entry and E.LadderDepth(q.entry.ladder)
  if depth then r.depth, r.depthLow, r.depthHigh, r.wall = depth.units, depth.low, depth.high, depth.wall end
  if not r.enough then return r end
  local eco = economy()
  local window, before, unitWindow, unitsBefore = {}, {}, {}, {}
  for _, p in ipairs(points) do
    local inWindow = p.day >= today - TREND_DAYS + 1
    local inLevel = p.day >= last.day - LEVEL_DAYS and p.day < last.day
    if inWindow then window[#window + 1] = p end
    if inLevel then before[#before + 1] = p.min end
    if p.units then
      if inWindow then unitWindow[#unitWindow + 1] = p end
      if inLevel and p.units > 0 then unitsBefore[#unitsBefore + 1] = p.units end
    end
  end
  r.change = relativeChange(window, "min")
  if r.change then
    local t = eco.trend
    r.trend = r.change > t and "up" or (r.change < -t and "down" or "flat")
  end
  if #before >= MIN_DAYS then
    r.median = median(before)
    r.levelPct = last.min / r.median - 1
    r.level = r.levelPct > LEVEL_BAND and "expensive" or (r.levelPct < -LEVEL_BAND and "cheap" or "normal")
  end
  -- Regla propia (pricing.supply_level): mucha o poca oferta si las unidades de hoy se apartan más de supplyBand de
  -- la mediana de los 14 días anteriores con unidades, con al menos 3 de esos días.
  if last.units and #unitsBefore >= MIN_DAYS then
    r.unitsMedian = median(unitsBefore)
    r.supplyPct = last.units / r.unitsMedian - 1
    local band = eco.supplyBand
    r.supply = r.supplyPct > band and "high" or (r.supplyPct < -band and "low" or "normal")
  end
  r.supplyChange = relativeChange(unitWindow, "units")
  if r.supplyChange then
    local t = eco.supplyTrend
    r.supplyTrend = r.supplyChange > t and "up" or (r.supplyChange < -t and "down" or "flat")
  end
  r.advice = E.Advice(r.level, r.trend, r.supply)
  return r
end

-- Lo mismo que E.History con puntos dados, sin caché (el visor lo usa con series de prueba).
function E.Summarize(itemID, points)
  local id = toint(itemID)
  local H = ns.History
  if not id or type(points) ~= "table" then return nil end
  return summarize(id, points, (H and H.Today and H.Today()) or 0)
end

local function buildHistory(id)
  local H = ns.History
  if not H or not H.Points then return nil end
  local key, mine = historyScope()
  local byDay, list = {}, {}
  for _, p in ipairs(H.Points(key, id) or {}) do
    local point = { day = p.day, time = H.Noon(p.day), min = p.min, units = p.units, own = true }
    byDay[p.day] = point
    list[#list + 1] = point
  end
  if mine then
    for _, p in ipairs(H.AuctionatorPoints(id) or {}) do
      if not byDay[p.day] then
        local point = { day = p.day, time = H.Noon(p.day), min = p.min, units = p.units, own = false }
        byDay[p.day] = point
        list[#list + 1] = point
      end
    end
  end
  local today = H.Today() or 0
  local from = today - H.RETENTION_DAYS + 1
  sort(list, function(a, b) return a.day < b.day end)
  local points = {}
  for i = max(1, #list - MAX_POINTS + 1), #list do
    if list[i].day >= from then points[#points + 1] = list[i] end
  end
  return summarize(id, points, today)
end

-- nil si el objeto no tiene ningún punto. Puntos ascendentes, como mucho 60.
function E.History(itemID)
  local id = toint(itemID)
  if not id then return nil end
  cache.history = cache.history or {}
  local hit = cache.history[id]
  if hit == nil then
    hit = buildHistory(id) or false
    cache.history[id] = hit
  end
  return hit or nil
end

-- Lo justo para una fila de lista (los mismos campos que E.History, sin los puntos) o nil.
function E.Trend(itemID)
  local id = toint(itemID)
  if not id then return nil end
  cache.trend = cache.trend or {}
  local hit = cache.trend[id]
  if hit == nil then
    local h = (cache.history and cache.history[id]) or buildHistory(id)
    hit = h and { trend = h.trend, level = h.level, levelPct = h.levelPct, days = h.days, units = h.units,
                  unitsMedian = h.unitsMedian, supply = h.supply, supplyPct = h.supplyPct,
                  supplyTrend = h.supplyTrend, depth = h.depth, depthLow = h.depthLow, depthHigh = h.depthHigh,
                  wall = h.wall, advice = h.advice } or false
    cache.trend[id] = hit
  end
  return hit or nil
end

-- Precio de un objeto --------------------------------------------------------------------------------

function E.Price(itemID, units)
  local id = toint(itemID)
  if not id then return nil end
  local st = state()
  local info, q = st.infos[id], st.quotes[id]
  if not info and not q then return nil end
  local lot = economy().lot
  units = max(1, toint(units) or lot)
  local v = value(st, id, false, nil, units ~= lot and units or nil)
  local r = v.auction or auction(st, id, info and info.vendor, units)
  local e = q and q.entry
  local vendor = info and info.vendor
  return {
    id = id, name = v.name, quality = v.quality, icon = nil,
    net = v.value, channel = v.channel, auction = r.net, gross = r.gross,
    vendor = (vendor and vendor > 0) and vendor or nil,
    min = quoteMin(st, id), listed = e and num(e.units) or 0, auctions = e and num(e.n) or nil,
    reliability = RANK[v.reliability] and v.reliability or LOW,
    note = #v.notes > 0 and concat(v.notes, "; ") or nil,
    change = change(st, id),
    provenance = v.provenance, units = units,
  }
end

-- Reventa (Suaper) -------------------------------------------------------------------------------------------
-- Reglas de pricing.py (resale_staple, resale_history, resale_units, resale_quote, flip_quote); npm run engine
-- comprueba la paridad.

-- nil si es género de siempre; si no, por qué no (los textos de pricing.STAPLE_*). Recetas, armas (también las cañas
-- de pescar) y armaduras nunca, aunque la tienda se haya visto (pricing.CLASS_RECIPE y CLASS_GEAR).
local function resaleStaple(vendors, unlimited, classID, limited, quality, eco)
  classID = toint(classID)
  if classID == CLASS_RECIPE then return "receta" end
  if classID == 2 or classID == 4 then return "arma o armadura" end
  if limited then return "cantidad limitada" end
  if unlimited then return nil end
  quality = toint(quality)
  if quality and quality >= 2 then return "calidad poco común o mejor" end
  if (toint(vendors) or 0) < eco.resaleMinVendors then return "solo lo vende una tienda" end
  return nil
end

-- Días a la venta en la ventana que acaba hoy, precio normal (mediana del mínimo) y unidades normales (mediana de
-- las unidades > 0). `points` = { { day, min, units }, ... }.
local function resaleHistory(points, today, eco)
  local prices, units = {}, {}
  local window = eco.resaleWindowDays
  for _, p in ipairs(points or {}) do
    local day, low, n = num(p.day), num(p.min), num(p.units)
    if day and today - window < day and day <= today and low and low > 0 then
      prices[#prices + 1] = low
      if n and n > 0 then units[#units + 1] = n end
    end
  end
  return { days = #prices, normalPrice = #prices > 0 and median(prices) or nil,
           normalUnits = #units > 0 and median(units) or nil, enough = #prices >= eco.resaleMinDays }
end

-- Unidades razonables para comprar en la tienda: profundidad (o lo que hay a la venta), nunca más de lo normal a la
-- venta, como mucho un lote y la mitad por cada aviso (mucha oferta, muro, precio bajando). Unidades y motivos.
local function resaleUnits(depth, listed, lot, supply, normal, wall, falling)
  depth, listed, normal = toint(depth), toint(listed), num(normal)
  local reasons, base = {}, 1
  if depth and depth > 0 then
    base = depth
    reasons[1] = format("%d a la venta cerca del mínimo", base)
  elseif listed and listed > 0 then
    base = listed
    reasons[1] = format("%d a la venta en total", base)
  else
    reasons[1] = "sin unidades a la venta: se cuenta 1"
  end
  local units = max(1, base)
  if normal and normal > 0 and units > normal then
    units = max(1, floor(normal))
    reasons[#reasons + 1] = format("lo normal a la venta es %d", units)
  end
  if lot > 0 and units > lot then
    units = lot
    reasons[#reasons + 1] = format("como mucho un lote de %d", lot)
  end
  for _, h in ipairs({ { supply == "high", "hay mucha oferta" }, { wall, "hay un muro de oferta" },
                       { falling, "el precio está bajando" } }) do
    if h[1] and units > 1 then
      units = max(1, floor(units / 2))
      reasons[#reasons + 1] = "la mitad: " .. h[2]
    end
  end
  return units, reasons
end

-- Comprar `units` a `buy` y venderlas en la subasta: la venta fiable de hoy sin suelo de mercader o lo normal
-- (`normal`, del histórico) si es menos; los dos sin la comisión.
local function resaleQuote(buy, ladder, units, eco, minPrice, listed, normal)
  units = max(1, toint(units) or 1)
  buy = num(buy)
  normal = num(normal)
  local sale = reliableSale(ladder, units, eco, 0, minPrice, listed)
  local q = { buy = buy, units = units, reliability = sale.reliability, notes = sale.notes, shelf = sale.shelf,
              ok = false, normalCapped = false }
  if not sale.net or not buy or buy <= 0 then return q end
  local gross = sale.gross
  if normal and normal > 0 and normal < gross then
    gross = normal
    q.normalCapped = true
  end
  q.gross, q.net = gross, gross * (1 - eco.fee)
  q.fee = q.gross - q.net
  q.profitUnit = q.net - buy
  q.margin = q.profitUnit / buy
  q.profit = q.profitUnit * units
  q.ok = q.margin >= eco.resaleMinMargin and q.profit >= eco.resaleMinProfit
  return q
end

-- Franjas no cebo de la subasta más baratas que lo que paga el mercader; nil sin escalera o sin ese precio.
local function flipQuote(ladder, vendor, eco)
  local tiers = cleanLadder(ladder)
  vendor = num(vendor)
  if #tiers == 0 or not vendor or vendor <= 0 then return nil end
  local kept = splitBaits(tiers, eco)
  local under, units, cost = {}, 0, 0
  for _, t in ipairs(kept) do
    if t[1] < vendor then
      under[#under + 1] = { t[1], t[2] }
      units = units + t[2]
      cost = cost + t[1] * t[2]
    end
  end
  local gain = vendor * units
  return { units = units, cost = cost, gain = gain, profit = gain - cost, tiers = under,
           ok = units > 0 and gain - cost >= eco.flipMinProfit }
end

-- supply con los nombres del motor ("high", "low", "normal").
function E.ResaleUnits(depth, listed, supply, normal, wall, falling)
  local units, reasons = resaleUnits(depth, listed, economy().lot, supply, normal, wall, falling)
  return { units = units, reasons = reasons }
end

function E.ResaleQuote(buy, ladder, units, minPrice, listed, normal)
  return resaleQuote(buy, ladder, units, economy(), minPrice, listed, normal)
end

function E.ResaleStaple(vendors, unlimited, classID, limited, quality)
  return resaleStaple(vendors, unlimited, classID, limited, quality, economy())
end

function E.ResaleHistory(points, today)
  return resaleHistory(points, num(today) or 0, economy())
end

function E.FlipQuote(ladder, vendor)
  return flipQuote(ladder, vendor, economy())
end

-- Fabricar: reglas de pricing.py (auction_available, auction_buy, craft_plan, craft_crafts, craft_quote).

-- Unidades que se pueden comprar en la subasta: franjas no cebo; sin escalera, lo que hay a la venta.
local function auctionAvailable(ladder, eco, listed)
  local tiers = cleanLadder(ladder)
  if #tiers > 0 then
    local n = 0
    for _, t in ipairs((splitBaits(tiers, eco))) do n = n + t[2] end
    return n
  end
  listed = toint(listed)
  return (listed and listed > 0) and listed or 0
end

-- Comprar `units` en la subasta de la franja no cebo más barata hacia arriba; sin escalera, al mínimo (fiabilidad
-- baja). nil si no hay bastantes.
local function auctionBuy(ladder, units, eco, minPrice, listed)
  units = max(1, toint(units) or 1)
  local available = auctionAvailable(ladder, eco, listed)
  if available < units then return nil end
  local tiers = cleanLadder(ladder)
  if #tiers > 0 then
    local left, cost = units, 0
    for _, t in ipairs((splitBaits(tiers, eco))) do
      local take = math.min(left, t[2])
      cost = cost + t[1] * take
      left = left - take
      if left <= 0 then break end
    end
    return { units = units, cost = cost, available = available, reliability = HIGH }
  end
  minPrice = num(minPrice)
  if not minPrice or minPrice <= 0 then return nil end
  return { units = units, cost = minPrice * units, available = available, reliability = LOW }
end

-- `materials` = { { item, count, shop, ladder, min, listed }, ... }. Cada material de la fuente más barata para el
-- total; uno que solo da la subasta limita las fabricaciones; uno sin precio deja el plan vacío (missing).
local function craftPlan(materials, wanted, eco)
  local crafts = max(1, toint(wanted) or 1)
  local missing, limitedBy = {}, nil
  for _, m in ipairs(materials) do
    local count = max(1, toint(m.count) or 1)
    local shop = num(m.shop)
    if not (shop and shop > 0) then
      local available = auctionAvailable(m.ladder, eco, m.listed)
      local minPrice = num(m.min)
      local hasPrice = #cleanLadder(m.ladder) > 0 or (minPrice ~= nil and minPrice > 0)
      if available < count or not hasPrice then
        missing[#missing + 1] = m.item
      elseif floor(available / count) < crafts then
        crafts = floor(available / count)
        limitedBy = m.item
      end
    end
  end
  if #missing > 0 then return { crafts = 0, lines = {}, cost = 0, missing = missing } end
  local lines, total = {}, 0
  for _, m in ipairs(materials) do
    local count = max(1, toint(m.count) or 1)
    local units = count * crafts
    local shop = num(m.shop)
    local cost, source, reliability
    if shop and shop > 0 then cost, source, reliability = shop * units, "tienda", HIGH end
    local bought = auctionBuy(m.ladder, units, eco, m.min, m.listed)
    if bought and (not cost or bought.cost < cost) then cost, source, reliability = bought.cost, "subasta", bought.reliability end
    lines[#lines + 1] = { item = m.item, count = count, units = units, unit = cost / units, cost = cost, source = source,
                          reliability = reliability }
    total = total + cost
  end
  return { crafts = crafts, lines = lines, cost = total, missing = missing, limitedBy = limitedBy }
end

-- Fabricaciones para sacar `saleUnits` del producto (al menos una).
local function craftCrafts(saleUnits, outQty)
  local per = (num(outQty) and outQty > 0) and outQty or 1
  return max(1, floor(saleUnits / per + 1e-9))
end

-- Hacer `crafts` fabricaciones que cuestan `cost` y venderlo todo: subasta como en la reventa (lo de hoy o lo normal
-- si es menos, sin la comisión) o mercader si paga más. auction == false (armas y armaduras): solo el mercader.
local function craftQuote(cost, crafts, outQty, ladder, eco, vendor, minPrice, listed, normal, auction)
  crafts = max(1, toint(crafts) or 1)
  local produced = crafts * ((num(outQty) and outQty > 0) and outQty or 1)
  local units = max(1, floor(produced + 1e-9))
  normal = num(normal)
  local q = { crafts = crafts, produced = produced, cost = cost, reliability = NONE, ok = false, normalCapped = false }
  if auction ~= false then
    local sale = reliableSale(ladder, units, eco, 0, minPrice, listed)
    if sale.gross then
      local gross = sale.gross
      if normal and normal > 0 and normal < gross then
        gross = normal
        q.normalCapped = true
      end
      q.gross, q.net = gross, gross * (1 - eco.fee)
      q.fee = q.gross - q.net
      q.reliability = sale.reliability
      q.notes = sale.notes
    end
  end
  vendor = num(vendor) or 0
  local unit
  if vendor > 0 and (not q.net or vendor > q.net) then
    q.channel, unit, q.reliability = CH_VENDOR, vendor, HIGH
  elseif q.net then
    q.channel, unit = CH_AUCTION, q.net
  else
    return q
  end
  q.revenue = unit * produced
  q.profit = q.revenue - cost
  q.margin = cost > 0 and q.profit / cost or nil
  q.ok = cost > 0 and q.margin ~= nil and q.margin >= eco.resaleMinMargin and q.profit >= eco.resaleMinProfit
  return q
end

function E.AuctionBuy(ladder, units, minPrice, listed)
  return auctionBuy(ladder, units, economy(), minPrice, listed)
end

function E.CraftPlan(materials, wanted)
  return craftPlan(materials, wanted, economy())
end

function E.CraftCrafts(saleUnits, outQty)
  return craftCrafts(saleUnits, outQty)
end

function E.CraftQuote(cost, crafts, outQty, ladder, vendor, minPrice, listed, normal, auction)
  return craftQuote(cost, crafts, outQty, ladder, economy(), vendor, minPrice, listed, normal, auction)
end

local FACTION_CODE = { Alliance = "A", Horde = "H" }

local function dayText(t)
  local f = type(date) == "function" and date or nil
  if not f or not num(t) then return nil end
  local ok, s = pcall(f, "%d-%m-%Y", t)
  return ok and type(s) == "string" and s or nil
end

local function mapName(mapID)
  if not mapID then return nil end
  cache.mapNames = cache.mapNames or {}
  local hit = cache.mapNames[mapID]
  if hit == nil then
    hit = false
    if type(C_Map) == "table" and type(C_Map.GetMapInfo) == "function" then
      local ok, info = pcall(C_Map.GetMapInfo, mapID)
      if ok and type(info) == "table" and type(info.name) == "string" and info.name ~= "" then hit = info.name end
    end
    cache.mapNames[mapID] = hit
  end
  return hit or nil
end

-- Mapa y posición (0-100) del jugador, o nil fuera del juego.
local function playerSpot()
  if type(C_Map) ~= "table" or type(C_Map.GetBestMapForUnit) ~= "function" then return nil end
  local ok, mapID = pcall(C_Map.GetBestMapForUnit, "player")
  if not ok or not num(mapID) then return nil end
  local spot = { mapID = mapID }
  if type(C_Map.GetPlayerMapPosition) == "function" then
    local okp, pos = pcall(C_Map.GetPlayerMapPosition, mapID, "player")
    if okp and type(pos) == "table" and type(pos.GetXY) == "function" then
      local okx, x, y = pcall(pos.GetXY, pos)
      if okx and num(x) and num(y) then spot.x, spot.y = x * 100, y * 100 end
    end
  end
  return spot
end

-- Tiendas apuntadas (GreenderDB.merchants) por objeto: { [itemID] = { { npc, unit, seen, stock, rec }, ... } }.
local function visitedByItem(faction)
  local out = {}
  local d = db()
  for npcKey, rec in pairs(d and tbl(d.merchants) or {}) do
    local npc = toint(npcKey)
    if npc and type(rec) == "table" and (not faction or not rec.faction or rec.faction == faction) then
      for itemKey, it in pairs(tbl(rec.items) or {}) do
        local id, p, q = toint(itemKey), type(it) == "table" and num(it.p), type(it) == "table" and num(it.q)
        if id and p and p > 0 then
          q = (q and q > 0) and q or 1
          local list = out[id] or {}
          out[id] = list
          list[#list + 1] = { npc = npc, unit = p / q, seen = num(rec.t), stock = toint(it.n), rec = rec }
        end
      end
    end
  end
  return out
end

local function vendorView(npc, fromData, rec, visited)
  local v = fromData or {}
  local mapID = toint(v.mapID) or (rec and toint(rec.mapID))
  local x, y = num(v.x), num(v.y)
  if rec and num(rec.x) and num(rec.y) then x, y, mapID = rec.x, rec.y, toint(rec.mapID) or mapID end
  return { npc = npc, name = text(v.es) or text(v.name) or (rec and text(rec.name)) or ("PNJ " .. npc),
           sub = text(v.sub), mapID = mapID, zone = mapName(mapID), x = x, y = y, visited = visited }
end

-- Mejor tienda para comprar `id`: la apuntada más barata; si no, la de QuestieDB de tu facción más cercana (en tu
-- mapa) o la primera.
local function bestVendor(id, code, visited, spot)
  local npcs = tbl(data().vendorNpcs) or {}
  if visited and #visited > 0 then
    local best = visited[1]
    for _, v in ipairs(visited) do
      if v.unit < best.unit or (v.unit == best.unit and v.npc < best.npc) then best = v end
    end
    return vendorView(best.npc, tbl(npcs[best.npc]), best.rec, true), best
  end
  local pick, pickDist
  for _, npcKey in ipairs(tbl(tbl(data().vendorItems) and data().vendorItems[id]) or {}) do
    local npc = toint(npcKey)
    local v = npc and tbl(npcs[npc])
    if v and (not code or v.faction == "AH" or v.faction == code) then
      local dist = math.huge
      if spot and toint(v.mapID) == spot.mapID then
        dist = (spot.x and num(v.x)) and ((v.x - spot.x) ^ 2 + (v.y - spot.y) ^ 2) or 0
      end
      if not pick or dist < pickDist then pick, pickDist = npc, dist end
    end
  end
  if not pick then return nil end
  return vendorView(pick, tbl(npcs[pick]), nil, false), nil
end

-- Tiendas distintas de tu facción (o de las dos) que lo venden según QuestieDB.
local function questieShops(id, code)
  local npcs, n = tbl(data().vendorNpcs) or {}, 0
  for _, npcKey in ipairs(tbl(tbl(data().vendorItems) and data().vendorItems[id]) or {}) do
    local v = tbl(npcs[toint(npcKey)])
    if v and (not code or v.faction == "AH" or v.faction == code) then n = n + 1 end
  end
  return n
end

-- Precio de `id` en una tienda de tu facción si es género de siempre: { buy, estimated, provenance, seen, vendor,
-- shops }; nil y "staple" si no lo es, nil a secas si no hay tienda o precio.
local function shopOffer(st, eco, id, code, visited, spot)
  local info = st.infos[id] or {}
  local unlimited, limited = false, false
  for _, v in ipairs(visited or {}) do
    if v.stock == -1 then unlimited = true elseif v.stock and v.stock > 0 then limited = true end
  end
  local shops = questieShops(id, code)
  if resaleStaple(shops, unlimited, info.classID, limited and not unlimited, info.quality, eco) then
    return nil, "staple"
  end
  local vendor, seen = bestVendor(id, code, visited, spot)
  if not vendor then return nil end
  local buy, provenance, estimated
  if seen then
    buy, estimated = seen.unit, false
    local day = dayText(seen.seen)
    provenance = day and ("precio de la tienda, visto el " .. day) or "precio de la tienda"
  else
    local sell = num(info.vendor)
    if not sell or sell <= 0 then return nil end
    buy, estimated = sell * eco.vendorBuyFactor, true
    provenance = format("estimado: %s veces lo que paga el mercader, sin comprobar", tostring(eco.vendorBuyFactor))
  end
  return { buy = buy, estimated = estimated, provenance = provenance, seen = seen and seen.seen, vendor = vendor,
           shops = shops }
end

-- Fila de «Comprar en tienda», o nil y por qué no: "staple" (no es género de siempre) o "history" (dejaría algo,
-- pero no lleva bastantes días a la venta).
local function shopRow(st, eco, id, q, code, visited, spot)
  local info = st.infos[id] or {}
  local offer, why = shopOffer(st, eco, id, code, visited, spot)
  if not offer then return nil, why end
  local buy, estimated, provenance, vendor, shops = offer.buy, offer.estimated, offer.provenance, offer.vendor, offer.shops
  local e = q.entry
  local listed = num(e.units)
  -- Antes de mirar el histórico (caro), un lote cualquiera tiene que dejar algo.
  local probe = resaleQuote(buy, e.ladder, 1, eco, e.min, listed)
  if not probe.net or probe.net <= buy then return nil end
  local H = ns.History
  local h = E.History(id)
  local market = resaleHistory(h and h.points, (H and H.Today and H.Today()) or 0, eco)
  if not market.enough then return nil, "history" end
  local depth = ladderDepth(e.ladder, eco)
  local wall, falling = h.wall == true or walled(depth), h.trend == "down"
  local units, reasons = resaleUnits(depth, listed, eco.lot, h.supply, market.normalUnits, wall, falling)
  local r = resaleQuote(buy, e.ladder, units, eco, e.min, listed, market.normalPrice)
  if not r.ok then return nil end
  r.id, r.name, r.quality = id, info.name or ("Objeto " .. id), info.quality
  r.estimated, r.provenance, r.seen, r.unitReasons = estimated, provenance, offer.seen, reasons
  r.vendor = vendor
  r.market = { days = market.days, window = eco.resaleWindowDays, normalUnits = market.normalUnits,
               normalPrice = market.normalPrice, today = num(e.min), trend = h.trend, shops = shops,
               wall = wall, falling = falling }
  r.saleProvenance = E.ScanProvenance(st.scan)
  return r
end

-- { hasScan, hasVendors, source, shop = { ... }, flip = { ... } }: comprar en la tienda y vender en la subasta
-- (shop) y comprar en la subasta y vender al mercader (flip), ordenadas por la ganancia del lote.
function E.Resale()
  if cache.resale then return cache.resale end
  local st, eco = state(), economy()
  local vendorItems = tbl(data().vendorItems) or {}
  local faction = playerFaction() or (st.scan and text(st.scan.faction))
  local code = faction and FACTION_CODE[faction]
  local visited = visitedByItem(faction)
  local out = { hasScan = st.scan ~= nil, hasVendors = next(vendorItems) ~= nil or next(visited) ~= nil,
                source = text(data().vendorSource), shop = {}, flip = {}, visited = 0, noHistory = 0 }
  for _ in pairs(visited) do out.visited = out.visited + 1 end
  if not st.scan then
    cache.resale = out
    return out
  end
  local spot = playerSpot()
  for id, q in pairs(st.quotes) do
    if vendorItems[id] or visited[id] then
      local row, why = shopRow(st, eco, id, q, code, visited[id], spot)
      if row then out.shop[#out.shop + 1] = row elseif why == "history" then out.noHistory = out.noHistory + 1 end
    end
    local info = st.infos[id]
    local sell = info and num(info.vendor)
    if sell and sell > 0 then
      local f = flipQuote(q.entry.ladder, sell, eco)
      if f and f.ok then
        f.id, f.name, f.quality = id, info.name or ("Objeto " .. id), info.quality
        f.vendorPrice, f.vendorProvenance = sell, info.vendorSource
        f.avg = f.cost / f.units
        out.flip[#out.flip + 1] = f
      end
    end
  end
  local function byProfit(a, b)
    if a.profit ~= b.profit then return a.profit > b.profit end
    return a.id < b.id
  end
  sort(out.shop, byProfit)
  sort(out.flip, byProfit)
  cache.resale = out
  return out
end

-- Con `pending`, las que el juego lista y ninguno sabe todavía (E.Learn). Recetas aprendidas de todos los personajes con la profesión leída, sin repetir (mismo producto y materiales):
-- { key, out, name, outQty, reagents = { { id, count } }, who = { { key, name, profession } } }, y cuántos
-- personajes tienen alguna profesión leída.
local function knownRecipes(pending)
  local d = db()
  local main = E.Main()
  local byKey, list, readers = {}, {}, 0
  local known = {}
  local keys = {}
  for key in pairs(d and tbl(d.chars) or {}) do keys[#keys + 1] = tostring(key) end
  sort(keys, function(a, b)
    if main and (a == main.key) ~= (b == main.key) then return a == main.key end
    return a < b
  end)
  for _, charKey in ipairs(keys) do
    local c = tbl(d.chars[charKey])
    local any = false
    for prof, block in pairs(c and tbl(c.recipes) or {}) do
      for _, r in ipairs(type(block) == "table" and tbl(block.list) or {}) do
        any = true
        local out = type(r) == "table" and toint(r.out)
        if out and r.learned ~= false then known[out] = true end
        if out and (r.learned == false) ~= (pending == true) then out = nil end
        local reagents, sig = {}, {}
        for _, g in ipairs(out and tbl(r.reagents) or {}) do
          local id = type(g) == "table" and toint(g.id)
          if id then
            local count = max(1, toint(g.count) or 1)
            reagents[#reagents + 1] = { id = id, count = count, name = text(g.name) }
            sig[#sig + 1] = id .. "x" .. count
          end
        end
        if out and #reagents > 0 then
          sort(sig)
          local key = out .. ":" .. concat(sig, ",")
          local rec = byKey[key]
          if not rec then
            local lo = num(r.outMin) or 1
            local hi = num(r.outMax) or lo
            rec = { key = key, out = out, name = text(r.name), outQty = (lo + hi) / 2, reagents = reagents, who = {} }
            byKey[key] = rec
            list[#list + 1] = rec
          end
          local seen = false
          for _, w in ipairs(rec.who) do if w.key == charKey then seen = true end end
          if not seen then
            rec.who[#rec.who + 1] = { key = charKey, name = text(c.name) or charKey:match("^([^-]*)"),
                                      profession = tostring(prof) }
          end
        end
      end
    end
    if any then readers = readers + 1 end
  end
  if pending then
    local fresh = {}
    for _, rec in ipairs(list) do
      if not known[rec.out] then fresh[#fresh + 1] = rec end
    end
    list = fresh
  end
  return list, readers
end

-- { hasScan, hasRecipes, readers, rows, noPrice, noHistory }: lo que deja fabricar cada receta aprendida comprando
-- los materiales donde salgan más baratos y vendiendo el producto, ordenado por la ganancia total.
local function craftRows(slot, pending)
  if cache[slot] then return cache[slot] end
  local st, eco = state(), economy()
  local recipes, readers = knownRecipes(pending)
  local out = { hasScan = st.scan ~= nil, hasRecipes = readers > 0, readers = readers, recipes = #recipes,
                rows = {}, noPrice = 0, noHistory = 0 }
  if not st.scan or #recipes == 0 then
    cache[slot] = out
    return out
  end
  local faction = playerFaction() or text(st.scan.faction)
  local code = faction and FACTION_CODE[faction]
  local visited = visitedByItem(faction)
  local spot = playerSpot()
  local H = ns.History
  local today = (H and H.Today and H.Today()) or 0
  local scanProv = E.ScanProvenance(st.scan)
  local shops, markets = {}, {}
  local function shopFor(id)
    local hit = shops[id]
    if hit == nil then
      hit = shopOffer(st, eco, id, code, visited[id], spot) or false
      shops[id] = hit
    end
    return hit or nil
  end
  local function marketFor(id)
    local hit = markets[id]
    if hit == nil then
      local h = E.History(id)
      hit = { h = h or {}, market = resaleHistory(h and h.points, today, eco) }
      markets[id] = hit
    end
    return hit
  end
  for _, rec in ipairs(recipes) do
    local mats = {}
    for _, g in ipairs(rec.reagents) do
      local q = st.quotes[g.id]
      local e = q and q.entry or {}
      local shop = shopFor(g.id)
      mats[#mats + 1] = { item = g.id, count = g.count, shop = shop and shop.buy, ladder = e.ladder, min = e.min,
                          listed = e.units }
    end
    local probe = craftPlan(mats, 1, eco)
    if #probe.missing > 0 then
      out.noPrice = out.noPrice + 1
    else
      local info = st.infos[rec.out] or {}
      local sell = num(info.vendor)
      local gear = toint(info.classID) == CLASS_WEAPON or toint(info.classID) == CLASS_ARMOR
      local pq = st.quotes[rec.out]
      local pe = pq and pq.entry or {}
      local m = marketFor(rec.out)
      local auctionOK = not gear and m.market.enough
      local units, reasons
      if auctionOK then
        local depth = ladderDepth(pe.ladder, eco)
        local wall, falling = m.h.wall == true or walled(depth), m.h.trend == "down"
        units, reasons = resaleUnits(depth, num(pe.units), eco.lot, m.h.supply, m.market.normalUnits, wall, falling)
      elseif sell and sell > 0 then
        units, reasons = eco.lot, { format("al mercader: un lote de %d", eco.lot) }
      end
      if not units then
        out.noHistory = out.noHistory + 1
      else
        local plan = craftPlan(mats, craftCrafts(units, rec.outQty), eco)
        local quote = craftQuote(plan.cost, plan.crafts, rec.outQty, pe.ladder, eco, sell, pe.min, num(pe.units),
                                 m.market.normalPrice, auctionOK)
        if quote.ok then
          local row = quote
          row.id, row.name, row.quality = rec.out, info.name or rec.name or ("Objeto " .. rec.out), info.quality
          row.recipe, row.outQty, row.who, row.key = rec.name, rec.outQty, rec.who, rec.key
          row.costCraft = plan.cost / plan.crafts
          row.profitUnit = quote.profit / quote.produced
          row.limitedBy, row.unitReasons, row.gear = plan.limitedBy, reasons, gear
          row.lines = {}
          for i, l in ipairs(plan.lines) do
            local mi = st.infos[l.item] or {}
            local line = { id = l.item, name = mi.name or rec.reagents[i].name, quality = mi.quality, count = l.count,
                           units = l.units, unit = l.unit, cost = l.cost, source = l.source,
                           reliability = l.reliability }
            if l.source == "tienda" then
              local shop = shopFor(l.item)
              line.provenance, line.estimated, line.vendor = shop.provenance, shop.estimated, shop.vendor
            else
              line.provenance = scanProv
            end
            row.lines[#row.lines + 1] = line
          end
          row.market = { days = m.market.days, window = eco.resaleWindowDays, normalUnits = m.market.normalUnits,
                         normalPrice = m.market.normalPrice, today = num(pe.min), trend = m.h.trend }
          row.saleProvenance = quote.channel == CH_VENDOR and (info.vendorSource or GAME_VENDOR) or scanProv
          out.rows[#out.rows + 1] = row
        end
      end
    end
  end
  sort(out.rows, function(a, b)
    if a.profit ~= b.profit then return a.profit > b.profit end
    return a.key < b.key
  end)
  cache[slot] = out
  return out
end

function E.Craft() return craftRows("craft", false) end

-- Lo mismo con las recetas que tu profesión lista y no sabes: qué dejaría dinero si la aprendes. El juego no dice
-- aquí cuánto cuesta aprenderla ni si te llega la habilidad.
function E.Learn() return craftRows("learn", true) end

-- Búsqueda ---------------------------------------------------------------------------------------------

local function searchIndex(st)
  if st.index then return st.index end
  local index = {}
  for key, entry in pairs(st.scan and st.scan.items or {}) do
    if type(entry) == "table" and text(entry.name) then
      index[#index + 1] = { id = itemID(key, entry), key = tostring(key), name = entry.name, norm = fold(entry.name),
                            quality = toint(entry.quality), min = num(entry.min), units = num(entry.units),
                            n = num(entry.n) }
    end
  end
  sort(index, function(a, b)
    if a.norm ~= b.norm then return a.norm < b.norm end
    return a.key < b.key
  end)
  st.index = index
  return index
end

function E.Search(query, limit)
  if type(query) ~= "string" and type(query) ~= "number" then return {} end
  local q = fold(tostring(query))
  if q == "" then return {} end
  limit = toint(limit) or SEARCH_LIMIT
  local qid = tonumber(q)
  local hits = {}
  for _, row in ipairs(searchIndex(state())) do
    local at = row.norm:find(q, 1, true)
    if at or (qid and row.id == qid) then
      local rank = 3
      if row.norm == q or row.id == qid then rank = 0
      elseif at == 1 then rank = 1
      elseif at and row.norm:sub(at - 1, at - 1) == " " then rank = 2 end
      hits[#hits + 1] = { rank = rank, row = row }
    end
  end
  sort(hits, function(a, b)
    if a.rank ~= b.rank then return a.rank < b.rank end
    if (a.row.units or 0) ~= (b.row.units or 0) then return (a.row.units or 0) > (b.row.units or 0) end
    if a.row.norm ~= b.row.norm then return a.row.norm < b.row.norm end
    return a.row.key < b.row.key
  end)
  local out = {}
  for i = 1, math.min(limit, #hits) do
    local r = hits[i].row
    out[i] = { id = r.id, key = r.key, name = r.name, quality = r.quality, min = r.min, units = r.units, n = r.n }
  end
  return out
end

-- Zonas (spots.evaluate_spot) --------------------------------------------------------------------------

local function sessionHours(s, active)
  local start = num(s.start) or 0
  local stop = num(s.stop) or num(s.lastActivity) or (active and now()) or 0
  if start == 0 then return 0 end
  return max(0, stop - start) / 3600
end

local function sessionKills(s)
  local best = 0
  for _, v in pairs(tbl(s.killCounts) or {}) do
    if num(v) and v > best then best = v end
  end
  return best
end

local function closedSessions()
  local d = db()
  local out = {}
  for _, s in ipairs(d and tbl(d.sessions) or {}) do
    if type(s) == "table" then out[#out + 1] = s end
  end
  return out
end

local function learn(spot, sessions)
  local npcs = {}
  local hasNpcs = false
  for _, n in ipairs(tbl(spot.npcs) or {}) do npcs[tostring(n)] = true; hasNpcs = true end
  local out = { sessions = 0, corpses = 0, lootKills = 0, money = 0, items = {}, kills = 0, hours = 0 }
  for _, s in ipairs(sessions) do
    if s.stop ~= nil or sessionKills(s) >= MIN_ACTIVE_KILLS then
      local hours, total = sessionHours(s), sessionKills(s)
      local corpses, killed = 0, 0
      for npc, entry in pairs(tbl(s.looted) or {}) do
        if npcs[tostring(npc)] and type(entry) == "table" then
          corpses = corpses + (num(entry.corpses) or 0)
          out.money = out.money + (num(entry.money) or 0)
          for item, count in pairs(tbl(entry.items) or {}) do
            local id = toint(item)
            if id and tostring(item):match("^%d+$") then out.items[id] = (out.items[id] or 0) + (num(count) or 0) end
          end
        end
      end
      for npc, k in pairs(tbl(s.kills) or {}) do
        if npcs[tostring(npc)] and type(k) == "table" then killed = killed + (num(k.n) or 0) end
      end
      local npcKills = max(killed, corpses)
      local spotKills = npcKills
      local perNpc = next(tbl(s.kills) or {}) ~= nil or next(tbl(s.looted) or {}) ~= nil
      if spotKills <= 0 and not hasNpcs and not perNpc and s.zone ~= nil and (s.zone == spot.zoneEs or s.zone == spot.zone) then
        spotKills = total
      end
      if spotKills > 0 then
        out.sessions = out.sessions + 1
        out.corpses = out.corpses + toint(corpses)
        out.lootKills = out.lootKills + npcKills
        if hours > 0 and total > 0 then
          local share = math.min(1, spotKills / total)
          out.kills = out.kills + total * share
          out.hours = out.hours + hours * share
        end
      end
    end
  end
  return out
end

-- Lo que saques en una hora por encima de lo que absorbe la subasta, a precio de mercader (spots.absorbed).
local MARKET_SHARE_PER_HOUR = 0.25

local function absorb(st, d, kph)
  local q = d.id and d.channel == CH_AUCTION and st.quotes[d.id]
  local listed = q and num(q.entry.units)
  local made = d.chance * kph
  if not listed or listed <= 0 or made <= 0 then return false end
  local limit = max(1, listed * MARKET_SHARE_PER_HOUR)
  if made <= limit then return false end
  local info = st.infos[d.id]
  local vendor = math.min(info and num(info.vendor) or 0, d.unit)
  d.unit = (limit * d.unit + (made - limit) * vendor) / made
  d.contribution = d.chance * d.unit
  return true
end

local function lootReliability(spot, weight, share)
  if weight >= LOOT_TRUSTED then return HIGH end
  if share < 1 then return LOW end
  if spot.verified == true and spot.basis == "forever" then return MEDIUM end
  return LOW
end

local function fragileWarning(st, d, valuePerKill)
  if not d.id or d.channel ~= CH_AUCTION or valuePerKill <= 0 or d.contribution / valuePerKill <= FRAGILE_SHARE then
    return nil
  end
  local q = st.quotes[d.id]
  local auctions = q and num(q.entry.n)
  local listed = q and num(q.entry.units)
  local share = pct(d.contribution / valuePerKill)
  if auctions and auctions < FRAGILE_AUCTIONS then
    return format("Precio frágil: %s es el %s del valor y solo hay %d subastas", d.name, share, auctions)
  end
  if listed and listed < economy().lot then
    return format("Precio frágil: %s es el %s del valor y solo hay %d unidades en venta", d.name, share, listed)
  end
  local ch = change(st, d.id)
  if ch and (ch.factor >= FRAGILE_JUMP or ch.factor <= 1 / FRAGILE_JUMP) then
    return format("Precio frágil: %s es el %s del valor y su precio ha cambiado ×%.1f desde el escaneo anterior",
      d.name, share, ch.factor)
  end
  return nil
end

local SERIOUS = { "^mercado saturado", "^bichos sin monedas", "^pocos bichos", "^zona disputada", "^élites" }

local function serious(w, immune)
  if immune[w] then return true end
  for _, pattern in ipairs(SERIOUS) do
    if w:find(pattern) then return true end
  end
  return false
end

local function reason(vpk, kph, drops, coin, learning, lootW, killW, warnings, cappedBy, immune, pace)
  local first = money(vpk) .. " por muerte"
  local top
  for _, d in ipairs(drops) do
    if not top or d.contribution > top.contribution then top = d end
  end
  if top and vpk > 0 and top.contribution > coin then
    first = first .. format(", sobre todo por %s (%s)", top.name, pct(top.contribution / vpk))
  elseif coin > 0 and vpk > 0 then
    first = first .. format(", sobre todo por las monedas (%s)", pct(coin / vpk))
  end
  local origin
  if killW >= 1 then
    origin = "tus sesiones"
  elseif cappedBy then
    local bichos = format("los %d bichos que hay", cappedBy)
    origin = killW > 0 and ("tus sesiones mezcladas con el límite de " .. bichos) or ("limitado por " .. bichos)
  else
    origin = killW > 0 and "tus sesiones mezcladas con la tabla"
      or (math.abs(pace - 1) >= 0.05 and "tu ritmo en otras zonas" or "la tabla por nivel")
  end
  local parts = { first, format("a unas %d muertes por hora (%s)", roundEven(kph), origin) }
  if learning.lootKills > 0 then
    parts[#parts + 1] = format("botín aprendido de %d muertes tuyas (%s del peso)", roundEven(learning.lootKills),
      pct(lootW))
  end
  -- La interfaz pinta los avisos aparte (en ámbar): le basta la frase sin ellos.
  local short = concat(parts, "; ") .. "."
  for _, w in ipairs(warnings) do
    if serious(w, immune) then parts[#parts + 1] = w end
  end
  return concat(parts, "; ") .. ".", short
end

-- Avisos de inmunidad (greender.spots.immunity_warnings): graves si tu clase usa algo que no les hace nada.
local function immunityWarnings(spot)
  local imm = tbl(data().immunities) or {}
  local immune = tbl((tbl(imm.types) or {})[spot.type or ""]) or {}
  local plural = tbl(imm.plural) or {}
  local bad, info = {}, {}
  local token = mainClass()
  for _, m in ipairs(token and tbl((tbl(imm.classes) or {})[token]) or {}) do
    if type(m) == "table" and m[1] and immune[m[1]] then
      bad[#bad + 1] = format("inmunes a %s: %s", tostring(plural[m[1]] or m[1]), tostring(m[2]))
    end
  end
  for _, school in ipairs(tbl(spot.immuneSchools) or {}) do
    local name = tostring(school)
    info[#info + 1] = "inmunes a " .. name:sub(1, 1):upper() .. name:sub(2)
  end
  return bad, info
end

local function rareWarning(names)
  local shown = {}
  for i = 1, math.min(#names, RARE_NAMES_SHOWN) do shown[i] = names[i] end
  local out = table.concat(shown, ", ")
  if #names > RARE_NAMES_SHOWN then out = out .. format(" y %d más", #names - RARE_NAMES_SHOWN) end
  return format("no cuenta lo que Wowhead no da y te ha caído menos de %d unidades (suerte, no ritmo): %s", RARE_MIN_SEEN, out)
end

-- Muertes por hora de la tabla con las rebajas por inmunidad y pocos bichos (spots.table_kph) y el tope por reaparición.
local function tableKills(pf, diff, immune, points)
  local kph = defaultKph(pf, diff)
  if immune then kph = kph * (1 - pf.immunityPenalty) end
  if points and points < FEW_SPAWNS then kph = kph * (1 - pf.fewMobsPenalty) end
  return kph, (points and pf.respawn > 0) and points * 3600 / pf.respawn or nil
end

local function spawnPointsOf(spot)
  local points = toint(spot.spawnPoints)
  return points and points > 0 and points or nil
end

-- Cuánto más rápido o lento matas que la tabla (spots.own_pace), con tus sesiones a tu nivel o hasta 2 menos. Cada
-- sesión se compara con la tabla del nivel que tenías entonces. 1 sin datos.
local PACE_FULL_HOURS, PACE_MIN, PACE_MAX, PACE_LEVELS = 2, 0.6, 1.5, 2

local function ownPace(spots, level, sessions)
  local pf, byLevel = prefs(), {}
  for _, s in ipairs(sessions) do
    local at = num(s.level) or 0
    if at >= level - PACE_LEVELS then
      byLevel[at] = byLevel[at] or {}
      table.insert(byLevel[at], s)
    end
  end
  if next(byLevel) == nil then return 1 end
  local kills, expected, hours = 0, 0, 0
  for _, spot in ipairs(spots) do
    local levels = type(spot) == "table" and tbl(spot.levels) or {}
    local low = num(levels[1])
    if low and spot.elite ~= true then
      local mid = (low + (num(levels[2]) or low)) / 2
      for at, list in pairs(byLevel) do
        local learning = learn(spot, list)
        if learning.hours > 0 then
          local kph, cap = tableKills(pf, roundEven(mid - at), #immunityWarnings(spot) > 0, spawnPointsOf(spot))
          kills = kills + learning.kills
          hours = hours + learning.hours
          expected = expected + learning.hours * (cap and math.min(kph, cap) or kph)
        end
      end
    end
  end
  if expected <= 0 then return 1 end
  local ratio = 1 + math.min(1, hours / PACE_FULL_HOURS) * (kills / expected - 1)
  return math.min(PACE_MAX, max(PACE_MIN, ratio))
end

local function evaluate(st, spot, level, sessions, pace)
  local pf = prefs()
  local learning = learn(spot, sessions)
  local warnings = {}
  local levels = tbl(spot.levels) or {}
  local mid
  if num(levels[1]) and num(levels[2]) then mid = (levels[1] + levels[2]) / 2
  elseif num(levels[1]) then mid = levels[1] end
  local diff = mid and roundEven(mid - level) or nil
  if not diff then warnings[#warnings + 1] = "sin niveles en los datos: se supone tu nivel" end
  -- lootShare lo calcula el analizador (greender.spots.loot_share); aquí solo se multiplica.
  local share = num(spot.lootShare) or 1
  if share < 1 then
    local cents = roundEven(share * 100)
    warnings[#warnings + 1] = format("bichos sin monedas: probabilidades de Wowhead × %d,%02d (%s)",
      floor(cents / 100), cents % 100, tostring(spot.lootShareLabel or "sin verificar"))
  end
  local immune, immuneInfo = immunityWarnings(spot)
  local immuneSet = {}
  for _, w in ipairs(immune) do warnings[#warnings + 1] = w; immuneSet[w] = true end
  for _, w in ipairs(immuneInfo) do warnings[#warnings + 1] = w end

  local n = learning.lootKills
  local lootW = n > 0 and n / (n + pf.minSample) or 0
  local killW = (learning.kills > 0 and learning.hours > 0) and math.min(1, learning.hours / pf.minHours) or 0
  local spawnPoints = spawnPointsOf(spot)

  local prior, ids, seen = {}, {}, {}
  for _, drop in ipairs(tbl(spot.drops) or {}) do
    local id, chance = toint(drop[1]), num(drop[2])
    if id and chance then
      prior[id] = (prior[id] or 0) + chance * share
      if not seen[id] then seen[id] = true; ids[#ids + 1] = id end
    end
  end
  local observed = {}
  if n > 0 then
    local learned, rareNames = {}, {}
    for id in pairs(learning.items) do learned[#learned + 1] = id end
    sort(learned)
    for _, id in ipairs(learned) do
      local count = learning.items[id]
      local keep, chance = true, count / n
      local info = st.infos[id]
      local cls = info and toint(info.classID)
      local gear = info and (((cls == CLASS_WEAPON or cls == CLASS_ARMOR) and (num(info.quality) or 0) <= 2)
        or info.quality == 0)
      if not prior[id] and not gear then
        if count < RARE_MIN_SEEN then
          keep = false
          rareNames[#rareNames + 1] = value(st, id).name
        elseif next(prior) ~= nil then
          chance = math.min(chance, RARE_CAP * share)
        end
      end
      if keep then
        observed[id] = chance
        if not seen[id] then seen[id] = true; ids[#ids + 1] = id end
      end
    end
    if #rareNames > 0 then warnings[#warnings + 1] = rareWarning(rareNames) end
  end

  local zone = {
    id = spot.id, name = text(spot.es) or spot.name, nameEn = spot.name,
    zone = text(spot.zoneEs) or spot.zone, zoneEn = spot.zone, where = spot.where,
    levels = { min = levels[1], max = levels[2] or levels[1] }, levelDiff = diff,
    elite = spot.elite == true, contested = spot.contested == true,
    x = spot.x, y = spot.y, mapID = spot.mapID, source = spot.source, verified = spot.verified == true,
    posSource = spot.posSource, warnings = warnings, drops = {},
    spawnPoints = spawnPoints, spawnSource = spot.spawnSource, kphCapped = false, fewMobs = false,
    lootShare = share, lootKills = n,
  }
  -- Por abajo no hay tope (spots.evaluate_spot): los bichos más bajos se matan antes.
  zone.inRange = diff == nil or diff <= pf.high

  if next(prior) == nil and lootW < LOOT_TRUSTED then
    zone.group, zone.reliability = GROUP_NODATA, NONE
    zone.reason = "sin datos de botín: no se puede puntuar"
    zone.kphSource, zone.coinPerKill, zone.coinKnown, zone.contestedFactor = "tabla", 0, false, 1
    return zone
  end

  sort(ids)
  local drops = {}
  for _, id in ipairs(ids) do
    local chance = lootW * (observed[id] or 0) + (1 - lootW) * (prior[id] or 0)
    if chance > 0 then
      local v = value(st, id)
      drops[#drops + 1] = { id = id, name = v.name, quality = v.quality, chance = chance, prior = prior[id] or 0,
                            unit = v.value, contribution = chance * v.value, channel = v.channel,
                            reliability = v.reliability, provenance = v.provenance, trend = E.Trend(id) }
    end
  end
  for _, gear in ipairs({ { 2, spot.greens }, { 3, spot.blues } }) do
    local g = tbl(gear[2])
    local gchance, avg = g and num(g[1]), g and num(g[2])
    if gchance and gchance > 0 and avg then
      local gv = randomGear(st, gear[1], avg)
      local gearPrior = gchance * share
      local chance = (1 - lootW) * gearPrior
      if gv and chance > 0 then
        drops[#drops + 1] = { id = nil, gear = true, name = gv.name, quality = gear[1], chance = chance, prior = gearPrior,
                              unit = gv.value, contribution = chance * gv.value, channel = gv.channel,
                              reliability = weakest(gv.reliability, LOW),
                              provenance = format("probabilidad de %s; %s", tostring(spot.dropsSource or "sin verificar"),
                                gv.provenance) }
      end
    end
  end
  for _, label in ipairs(tbl(spot.unnamed) or {}) do
    warnings[#warnings + 1] = format("«%s» no tiene id de objeto: no suma valor", tostring(label))
  end

  local priorCoin = num(spot.coin)
  if not priorCoin and lootW < LOOT_TRUSTED and learning.money <= 0 then
    warnings[#warnings + 1] = "sin dato de monedas por muerte: no se suman"
  end
  local observedCoin = n > 0 and learning.money / n or 0
  local coin = lootW * observedCoin + (1 - lootW) * (priorCoin or 0)

  local tableKph, cap = tableKills(pf, diff or 0, #immune > 0, spawnPoints)
  tableKph = tableKph * pace
  local fewMobs = spawnPoints ~= nil and spawnPoints < FEW_SPAWNS
  local capped = cap ~= nil and cap < tableKph and killW < 1
  local realKph = learning.hours > 0 and learning.kills / learning.hours or 0
  local kph = killW * realKph + (1 - killW) * (cap and math.min(tableKph, cap) or tableKph)
  local limited, sum = {}, 0
  for _, d in ipairs(drops) do
    if absorb(st, d, kph) then limited[d.id] = true end
    sum = sum + d.contribution
  end
  local vpk = sum + coin
  if fewMobs then
    zone.fewMobs = true
    local tail = pf.fewMobsPenalty > 0
      and format("cuento un %d %% menos de muertes por si toca esperar", roundEven(pf.fewMobsPenalty * 100))
      or "si hay otro jugador farmeando te tocará esperar"
    zone.fewMobsWarning = format("pocos bichos: %d puntos de aparición según Questie; %s", spawnPoints, tail)
    warnings[#warnings + 1] = zone.fewMobsWarning
  end
  if #immune > 0 then zone.immuneWarning = concat(immune, "; ") end

  local factor = 1
  if spot.contested == true and pf.pvpRealm and pf.penalty ~= 0 then
    factor = factor - pf.penalty
    warnings[#warnings + 1] = format("zona disputada en reino JcJ: -%s", pct(pf.penalty))
  end
  if not pf.water then warnings[#warnings + 1] = "coste de agua sin configurar: se cuenta como 0" end
  local gph = vpk * kph * factor - (pf.water or 0)

  local keyLevels, scarce = {}, {}
  for _, d in ipairs(drops) do
    d.share = vpk > 0 and d.contribution / vpk or 0
    if vpk ~= 0 and d.contribution / vpk >= KEY_SHARE then
      keyLevels[#keyLevels + 1] = d.reliability
      if d.id and limited[d.id] then scarce[#scarce + 1] = d.name end
    end
  end
  if #scarce > 0 then
    warnings[#warnings + 1] = "se vende poco a la vez: " .. concat(scarce, ", ") .. "; cuento el resto a precio de mercader"
  end
  for _, d in ipairs(drops) do
    local w = fragileWarning(st, d, vpk)
    if w then
      warnings[#warnings + 1] = w
      zone.risk = w
    elseif not zone.risk and d.id and d.channel == CH_AUCTION and d.share > FRAGILE_SHARE then
      -- Sin histórico no se puede decir que el precio sea frágil, pero sí que todo cuelga de un objeto.
      zone.risk = format("Casi todo depende de %s (%s del valor). Vende unos pocos antes de farmear horas.", d.name, pct(d.share))
    end
  end

  local group = GROUP_SCORED
  if spot.elite == true and pf.avoidElites then
    group = GROUP_AVOIDED
    warnings[#warnings + 1] = "élites: los evitas según tu configuración"
  elseif not zone.inRange then
    group = GROUP_OUT
  end
  if #keyLevels == 0 then keyLevels[1] = LOW end
  keyLevels[#keyLevels + 1] = killW >= 1 and HIGH or LOW

  zone.group = group
  zone.reliability = weakest(lootReliability(spot, lootW, share), unpack(keyLevels))
  zone.reason, zone.reasonShort = reason(vpk, kph, drops, coin, learning, lootW, killW, warnings, capped and spawnPoints or nil,
    immuneSet, pace)
  zone.kphCapped = capped
  zone.goldPerHour, zone.perKill, zone.killsPerHour = gph, vpk, kph
  zone.kphSource = killW >= 1 and "tus sesiones" or (killW > 0 and "tus sesiones y la tabla" or "tabla")
  zone.coinPerKill, zone.coinKnown, zone.contestedFactor = coin, priorCoin ~= nil or n > 0, factor
  zone.lootWeight, zone.killWeight, zone.corpses = lootW, killW, learning.corpses
  zone.drops = sortedBy(drops, function(a, b)
    if a.contribution ~= b.contribution then return a.contribution > b.contribution end
    return nil
  end)
  return zone
end

local function allZones(level)
  local key = "zones:" .. level
  if cache[key] then return cache[key] end
  local st = state()
  local sessions = closedSessions()
  local d = db()
  -- Como el analizador: la sesión en curso también enseña botín y ritmo.
  if d and tbl(d.activeSession) then sessions[#sessions + 1] = d.activeSession end
  local out = {}
  local pace = ownPace(tbl(data().spots) or {}, level, sessions)
  for _, spot in ipairs(tbl(data().spots) or {}) do
    if type(spot) == "table" and spot.id then out[#out + 1] = evaluate(st, spot, level, sessions, pace) end
  end
  sortedBy(out, function(a, b)
    local ga, gb = GROUP_ORDER[a.group], GROUP_ORDER[b.group]
    if ga ~= gb then return ga < gb end
    local pa, pb = a.goldPerHour or 0, b.goldPerHour or 0
    if pa ~= pb then return pa > pb end
    if a.nameEn ~= b.nameEn then return tostring(a.nameEn) < tostring(b.nameEn) end
    return nil
  end)
  cache[key] = out
  return out
end

function E.Zones(level, opts)
  level = num(level) or mainLevel()
  local zones = allZones(level)
  if opts and opts.all then return zones end
  local key = "scored:" .. level
  if cache[key] then return cache[key] end
  local out = {}
  for _, z in ipairs(zones) do
    if z.group == GROUP_SCORED then out[#out + 1] = z end
  end
  cache[key] = out
  return out
end

function E.Zone(id, level)
  for _, z in ipairs(allZones(num(level) or mainLevel())) do
    if z.id == id then return z end
  end
  return nil
end

-- Bolsas y banco (transforms.bag_advice) ----------------------------------------------------------------

local function detailInfo(detail)
  local info = {}
  fillInfo(info, detail, GAME_VENDOR)
  return info
end

function E.Bags(charKey)
  local char, key = charRecord(charKey)
  local cacheKey = "bags:" .. tostring(key)
  if cache[cacheKey] then return cache[cacheKey] end
  local result = { total = 0, count = 0, time = char and num(char.time), rows = {} }
  if not char then return result end
  local st = state()
  local groups, order = {}, {}
  local function add(id, bound, place, count, info)
    local gk = id .. ":" .. tostring(bound) .. ":" .. place
    local g = groups[gk]
    if not g then
      g = { id = id, bound = bound, place = place, count = 0, info = info }
      groups[gk] = g
      order[#order + 1] = g
    end
    g.count = g.count + count
  end
  for _, pair in ipairs({ { "bolsas", "bagDetail" }, { "banco", "bankDetail" } }) do
    for _, detail in ipairs(tbl(char[pair[2]]) or {}) do
      local id = type(detail) == "table" and toint(detail.id)
      if id then
        local count = toint(detail.count)
        add(id, detail.bound == true, pair[1], (count and count ~= 0) and count or 1, detailInfo(detail))
      end
    end
  end
  if #order == 0 then
    for _, pair in ipairs({ { "bolsas", "bags" }, { "banco", "bank" } }) do
      local ids = {}
      for raw in pairs(tbl(char[pair[2]]) or {}) do
        if toint(raw) then ids[#ids + 1] = raw end
      end
      sort(ids, function(a, b) return toint(a) < toint(b) end)
      for _, raw in ipairs(ids) do
        add(toint(raw), false, pair[1], toint(char[pair[2]][raw]) or 0, nil)
      end
    end
  end
  for _, g in ipairs(order) do
    local v = value(st, g.id, g.bound, g.info)
    local row = { id = g.id, name = v.name, quality = v.quality, count = g.count, channel = v.channel, unit = v.value,
                  total = v.value * g.count, where = g.place, bound = g.bound, reliability = v.reliability,
                  provenance = v.provenance, note = #(v.notes or {}) > 0 and concat(v.notes, "; ") or nil,
                  trend = E.Trend(g.id) }
    result.rows[#result.rows + 1] = row
    result.total = result.total + row.total
  end
  sortedBy(result.rows, function(a, b)
    if a.total ~= b.total then return a.total > b.total end
    return nil
  end)
  result.count = #result.rows
  cache[cacheKey] = result
  return result
end

-- Sesiones ------------------------------------------------------------------------------------------------

local function sessionSpot(s)
  local best, bestN
  local kills, looted = tbl(s.kills) or {}, tbl(s.looted) or {}
  for _, spot in ipairs(tbl(data().spots) or {}) do
    local n = 0
    for _, npc in ipairs(tbl(spot.npcs) or {}) do
      local k, l = tbl(kills[tostring(npc)]), tbl(looted[tostring(npc)])
      n = n + max(k and num(k.n) or 0, l and num(l.corpses) or 0)
    end
    if n > 0 and (not bestN or n > bestN) then best, bestN = spot, n end
  end
  return best
end

local function activeSeconds(s)
  local start = num(s.start)
  if not start or start <= 0 then return 0 end
  return max(0, now() - start)
end

local function sessionRow(st, s, active)
  local hours = sessionHours(s, active)
  if active and s.stop == nil then hours = activeSeconds(s) / 3600 end
  local kills = sessionKills(s)
  local items, byId = {}, {}
  local coin, lootValue, anyLoot = 0, 0, false
  for _, entry in pairs(tbl(s.looted) or {}) do
    if type(entry) == "table" then
      anyLoot = true
      coin = coin + (num(entry.money) or 0)
      for item, count in pairs(tbl(entry.items) or {}) do
        local id, amount = toint(item), num(count)
        if id and amount and amount ~= 0 and tostring(item):match("^%d+$") then
          local row = byId[id]
          if not row then
            row = { id = id, count = 0 }
            byId[id] = row
            items[#items + 1] = row
          end
          row.count = row.count + amount
        end
      end
    end
  end
  lootValue = coin
  for _, row in ipairs(items) do
    local v = value(st, row.id)
    row.name, row.quality, row.unit = v.name, v.quality, v.value
    row.total = v.value * row.count
    lootValue = lootValue + row.total
  end
  sortedBy(items, function(a, b)
    if a.total ~= b.total then return a.total > b.total end
    if a.id ~= b.id then return a.id < b.id end
    return nil
  end)
  local spot = sessionSpot(s)
  local value_ = anyLoot and lootValue or nil
  return {
    active = active, start = num(s.start), minutes = hours > 0 and roundEven(hours * 60) or nil,
    kills = kills > 0 and roundEven(kills) or nil, money = num(s.lootMoney) or coin,
    lootValue = value_, perHour = (value_ and hours > 0) and value_ / hours or nil,
    zone = s.zone, spotName = spot and (text(spot.es) or spot.name) or nil, spotId = spot and spot.id or nil,
    items = items,
  }
end

function E.Sessions()
  if cache.sessions then return cache.sessions end
  local st = state()
  local out = {}
  local closed = closedSessions()
  for _, s in ipairs(closed) do out[#out + 1] = sessionRow(st, s, false) end
  sortedBy(out, function(a, b)
    if (a.start or 0) ~= (b.start or 0) then return (a.start or 0) > (b.start or 0) end
    return nil
  end)
  local d = db()
  local active = d and tbl(d.activeSession)
  if active then table.insert(out, 1, sessionRow(st, active, true)) end
  cache.sessions = out
  return out
end

-- La sesión en curso para la ventana: muertes, segundos desde que empezó, valor (botín con su mejor salida más
-- monedas, lo mismo que E.Sessions) y cobre por hora (nil con menos de un minuto).
function E.ActiveSession()
  local d = db()
  local raw = d and tbl(d.activeSession)
  if not raw then return nil end
  local row = E.Sessions()[1]
  if not row or not row.active then return nil end
  local seconds = activeSeconds(raw)
  local value_ = row.lootValue or row.money or 0
  return {
    kills = sessionKills(raw), seconds = seconds, value = value_,
    perHour = seconds >= MIN_SESSION_SECONDS and value_ * 3600 / seconds or nil,
  }
end

-- Estado ----------------------------------------------------------------------------------------------------

local function scanItemCount(scan)
  if num(scan.itemCount) then return scan.itemCount end
  local n = 0
  for _ in pairs(scan.items) do n = n + 1 end
  return n
end

function E.Status()
  local scan = E.Scan()
  local d = db()
  local main = E.Main()
  local wait = 0
  if ns.ReplicateWait and d and tbl(d.meta) then
    local ok, w = pcall(ns.ReplicateWait)
    if ok and num(w) then wait = w end
  end
  local busy = false
  if ns.IsBusy then
    local ok, b = pcall(ns.IsBusy)
    busy = ok and b and true or false
  end
  local api = type(C_AuctionHouse) == "table" and type(C_AuctionHouse.ReplicateItems) == "function"
  local stamp = scan and (num(scan.finished) or num(scan.time))
  local active = d and tbl(d.activeSession)
  return {
    hasScan = scan ~= nil, scanTime = scan and num(scan.time) or nil,
    scanAge = stamp and max(0, now() - stamp) or nil, scanMode = scan and scan.mode or nil,
    scanItems = scan and scanItemCount(scan) or 0, scanBy = scan and text(scan.char) or nil,
    scanPartial = scan and scan.partial == true or false,
    ahOpen = ns.ahOpen == true, canFullScan = ns.ahOpen == true and api and wait == 0 and not busy, fullScanWait = wait,
    main = main and { key = main.key, name = main.name, level = main.level, classFile = main.classFile } or nil,
    sessionActive = active ~= nil, sessionsCount = #closedSessions(),
    dataGenerated = data().generated,
  }
end

-- Piezas del cálculo que usa Plan.lua. `keep(slot, own)`: caja del caché; con `own` se vacía también al cambiar las
-- sesiones (barato de rehacer) y sin él solo con un escaneo nuevo.
E.Core = {
  state = state, economy = economy, value = value, disenchant = disenchant, cleanLadder = cleanLadder,
  materialValue = materialValue, marketMin = marketMin, data = data,
  median = median, firstQuartile = firstQuartile, closedSessions = closedSessions, sessionHours = sessionHours,
  ownPace = ownPace, absorb = absorb, mainLevel = mainLevel, charRecord = charRecord, db = db, now = now,
  keep = function(own)
    local slot = own and "own" or "market"
    cache[slot] = cache[slot] or {}
    return cache[slot]
  end,
}
