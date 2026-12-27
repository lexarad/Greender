local ADDON, ns = ...

-- Más vías para ganar oro, además de farmear, reventar (Suaper) y fabricar: comprar barato y revender en la subasta,
-- comprar equipo para desencantar, lo que has sacado de verdad en cada sitio y el libro de oro. Solo cuentas sobre lo
-- guardado: nunca compra. Las reglas de aquí son del addon (el analizador no las repite); las prueba npm run engine.

ns.Plan = true
local E = ns.Engine
if not (E and E.Core) then return end
local C = E.Core
local floor, max, min, sort = math.floor, math.max, math.min, table.sort

local CLASS_WEAPON, CLASS_ARMOR, CLASS_RECIPE, CLASS_QUEST = 2, 4, 9, 12

-- Reglas prudentes, elegidas aquí (no son datos del juego).
local DEAL_WINDOW = 30       -- días que se miran para saber el precio normal
local DEAL_DAYS = 4          -- días anteriores con precio, como mínimo, en esa ventana
local DEAL_MARGIN = 0.25     -- lo que tiene que quedar sobre lo pagado, tras la comisión
local DEAL_PROFIT = 5000     -- 50 p por objeto
local DEAL_SHARE = 0.25      -- parte de lo que suele haber a la venta que se puede acaparar
local DEAL_FLOOR = 100       -- por debajo de 1 p no compensa ni mirarlo
local DE_MARGIN = 0.30       -- margen mínimo sobre el coste valorado al suelo histórico (primer cuartil)
local DE_PROFIT = 1500       -- 15 p de ganancia mínima por fila
local DE_UNIT_PROFIT = 1500  -- 15 p de ganancia mínima por pieza comprada
local DE_UNITS = 5
local DE_HISTORY_DAYS = 3    -- días con precio en 30 necesarios para cada material antes de gastar oro
local DE_SHARD_HAIRCUT = 0.5 -- un fragmento al <=5 % no puede sostener el precio de compra

-- Equipo que el juego no deja desencantar: ninguna varita (subclase 19, comprobado en Forever el 27-12-2026),
-- herramientas (14), arrojadizas (16), cañas de pescar (20), camisas, tabardos, juguetes, reliquias ni productos de Encantamiento.
local BAD_EQUIP = {
  [""] = true, INVTYPE_NON_EQUIP = true, INVTYPE_NON_EQUIP_IGNORE = true, INVTYPE_BODY = true,
  INVTYPE_TABARD = true, INVTYPE_THROWN = true, INVTYPE_RELIC = true, INVTYPE_BAG = true,
  INVTYPE_AMMO = true, INVTYPE_QUIVER = true,
}
local BAD_WEAPON_SUB = { [14] = true, [16] = true, [19] = true, [20] = true }
local NO_DE_IDS = {
  [11287] = true, [11288] = true, [11289] = true, [11290] = true, [217287] = true,
  [249144] = true, [249232] = true, [249234] = true, [249237] = true, [249385] = true,
}
local PLACE_HOURS = 0.5
local PLACE_LEVELS = 2
local PLACE_DAYS = 45
local LUCK_UNITS = 3         -- lo raro visto menos veces es suerte: cuenta a precio de mercader

local function byProfit(a, b)
  if a.profit ~= b.profit then return a.profit > b.profit end
  return a.id < b.id
end

-- Franjas hasta `limit`: unidades, coste, el precio más alto pagado y la siguiente franja que queda.
local function buyUnder(tiers, limit, cap)
  local units, cost, top, nextPrice = 0, 0, nil, nil
  for _, t in ipairs(tiers) do
    if t[1] > limit or (cap and units >= cap) then
      nextPrice = t[1]
      break
    end
    local take = cap and min(t[2], cap - units) or t[2]
    units, cost, top = units + take, cost + t[1] * take, t[1]
  end
  return units, cost, top, nextPrice
end

-- A cuánto se puede vender sin contar hoy: el precio de un día flojo (primer cuartil del mínimo diario) o el del último
-- día si ya había bajado. Y las unidades normales.
local function usual(points, today, window)
  local prices, units, last = {}, {}, nil
  for _, p in ipairs(points or {}) do
    if p.day and p.day < today and p.day > today - window and p.min and p.min > 0 then
      prices[#prices + 1], last = p.min, p.min
      if p.units and p.units > 0 then units[#units + 1] = p.units end
    end
  end
  if #prices < DEAL_DAYS then return nil end
  return min(C.firstQuartile(prices), last), #units > 0 and C.median(units) or nil, #prices
end

-- Comprar todo lo que está muy por debajo de lo normal y volver a venderlo. Si hay demasiado barato no es una ganga:
-- es que el precio ha bajado. points = { { day, min, units } }.
function E.DealQuote(ladder, points, today)
  local eco = C.economy()
  local tiers = C.cleanLadder(ladder)
  if #tiers == 0 then return nil end
  local price, normalUnits, days = usual(points, today, DEAL_WINDOW)
  if not price then return nil end
  local units, cost, top, nextPrice = buyUnder(tiers, price * (1 - eco.fee) / (1 + DEAL_MARGIN))
  if units == 0 then return nil end
  local cap = normalUnits and max(1, floor(normalUnits * DEAL_SHARE)) or 1
  if units > cap then return nil end
  local sale = nextPrice and min(price, nextPrice - 1) or price
  local profit = units * sale * (1 - eco.fee) - cost
  if profit < DEAL_PROFIT or profit < cost * DEAL_MARGIN then return nil end
  return { units = units, cost = cost, buyTo = top, sale = sale, profit = profit, days = days,
           normalUnits = normalUnits }
end

function E.Deals()
  local box = C.keep()
  if box.deals then return box.deals end
  local st = C.state()
  local out = { hasScan = st.scan ~= nil, rows = {} }
  local H = ns.History
  -- El día del escaneo, no el de hoy: pasada la medianoche, ese escaneo no puede ser su propio precio de antes.
  local today = st.scan and H and H.Day and H.Day(tonumber(st.scan.time))
  if not today then return out end
  for id, q in pairs(st.quotes) do
    local info, e = st.infos[id] or {}, q.entry
    local class = info.classID
    -- Sin equipo (tarda en venderse), recetas ni objetos de misión, y nunca lo que has puesto tú.
    if e.min and e.min >= DEAL_FLOOR and info.quality and info.quality >= 1 and class ~= CLASS_WEAPON
        and class ~= CLASS_ARMOR and class ~= CLASS_RECIPE and class ~= CLASS_QUEST and (tonumber(e.mine) or 0) == 0 then
      local h = E.History(id)
      if h and h.points then
        local d = E.DealQuote(e.ladder, h.points, today)
        if d then
          d.id, d.name, d.quality = id, info.name or ("Objeto " .. id), info.quality
          out.rows[#out.rows + 1] = d
        end
      end
    end
  end
  sort(out.rows, byProfit)
  box.deals = out
  return out
end

local function enchantingOutputs(d)
  local out = {}
  local fold = E.Fold
  for _, c in pairs(type(d) == "table" and type(d.chars) == "table" and d.chars or {}) do
    for prof, rec in pairs(type(c) == "table" and type(c.recipes) == "table" and c.recipes or {}) do
      local p = type(prof) == "string" and (fold and fold(prof) or prof:lower()) or ""
      if p:find("encant", 1, true) or p:find("enchant", 1, true) then
        for _, r in ipairs(type(rec) == "table" and type(rec.list) == "table" and rec.list or {}) do
          local id = type(r) == "table" and tonumber(r.out)
          if id then out[id] = true end
        end
      end
    end
  end
  return out
end

local function unlimitedVendorItems(d)
  local out = {}
  for _, m in pairs(type(d) == "table" and type(d.merchants) == "table" and d.merchants or {}) do
    for id, row in pairs(type(m) == "table" and type(m.items) == "table" and m.items or {}) do
      local numId = tonumber(id)
      if numId and type(row) == "table" and tonumber(row.n) == -1 then out[numId] = true end
    end
  end
  return out
end

function E.IsDisenchantableGear(id, info, crafted, unlimited)
  id = tonumber(id)
  if not id or type(info) ~= "table" or NO_DE_IDS[id] then return false end
  if crafted and crafted[id] or unlimited and unlimited[id] then return false end
  local cls = info.classID
  if cls ~= CLASS_WEAPON and cls ~= CLASS_ARMOR then return false end
  if (tonumber(info.maxStack) or 1) > 1 then return false end
  local loc, sub = info.equipLoc, tonumber(info.subclassID)
  if (loc == nil or sub == nil) and C_Item and C_Item.GetItemInfoInstant then
    local _, _, _, iLoc, _, iCls, iSub = C_Item.GetItemInfoInstant(id)
    if iCls == cls then
      if loc == nil and iLoc ~= "" then loc = iLoc end
      if sub == nil then sub = tonumber(iSub) end
    end
  end
  if loc ~= nil and BAD_EQUIP[loc] then return false end
  if cls == CLASS_WEAPON and BAD_WEAPON_SUB[sub or -1] then return false end
  return true
end

-- Suelo prudente de un material de desencantamiento para decidir compras: nunca por encima del primer cuartil
-- de 30 días, ni del último día, ni del mínimo visto en otros escaneos guardados, ni del precio fiable de hoy.
-- Sin al menos DE_HISTORY_DAYS días de histórico devuelve 0 (no se compra a ciegas ante un pico de un solo escaneo).
local function prudentMatNet(st, d, matID, today, eco, cacheMat)
  local cached = cacheMat[matID]
  if cached ~= nil then return cached end
  local todayNet = C.materialValue and C.materialValue(st, matID) or nil
  if not todayNet or todayNet <= 0 then
    cacheMat[matID] = 0
    return 0
  end
  local h = E.History and E.History(matID) or nil
  local priorPrices, allPrices, lastPrior, lastAll = {}, {}, nil, nil
  for _, p in ipairs(h and h.points or {}) do
    if p.day and p.min and p.min > 0 and (not today or p.day > today - DEAL_WINDOW) then
      if not today or p.day <= today then
        allPrices[#allPrices + 1], lastAll = p.min, p.min
      end
      if today and p.day < today then
        priorPrices[#priorPrices + 1], lastPrior = p.min, p.min
      end
    end
  end
  local usePrior = #priorPrices >= DE_HISTORY_DAYS
  local prices = usePrior and priorPrices or allPrices
  local lastDay = usePrior and lastPrior or lastAll
  if #prices < DE_HISTORY_DAYS then
    cacheMat[matID] = 0
    return 0
  end
  local capGross = C.firstQuartile(prices)
  if lastDay and lastDay < capGross then capGross = lastDay end
  local nowTs = C.now and C.now() or time()
  for _, s in ipairs(type(d) == "table" and type(d.scans) == "table" and d.scans or {}) do
    local stime = type(s) == "table" and (tonumber(s.finished) or tonumber(s.time)) or 0
    if stime > 0 and nowTs - stime <= DEAL_WINDOW * 86400 then
      local entry = type(s.items) == "table" and (s.items[tostring(matID)] or s.items[matID])
      local m = type(entry) == "table" and tonumber(entry.min)
      if m and m > 0 then
        local mm = C.marketMin and C.marketMin(entry.ladder, m, eco) or m
        if mm and mm > 0 and mm < capGross then capGross = mm end
      end
    end
  end
  local capNet = floor(capGross * (1 - (eco.fee or 0.05)))
  local res = max(0, min(floor(todayNet), capNet))
  cacheMat[matID] = res
  return res
end

local function deKindOf(classID)
  if classID == CLASS_ARMOR then return "armor" end
  if classID == CLASS_WEAPON then return "weapon" end
  return nil
end

local function findDeRule(rules, quality, kind, ilvl)
  for _, rule in ipairs(type(rules) == "table" and rules or {}) do
    local range = type(rule.ilvl) == "table" and rule.ilvl or {}
    if rule.quality == quality and rule.kind == kind and (range[1] or 0) <= ilvl and ilvl <= (range[2] or -1) then
      return rule
    end
  end
  return nil
end

local function indexObservedDisenchants(d, rules)
  local byBand, byItem = {}, {}
  for _, o in ipairs(type(d) == "table" and type(d.disenchants) == "table" and d.disenchants or {}) do
    if type(o) == "table" and type(o.results) == "table" then
      local q, kind, il = tonumber(o.quality), deKindOf(tonumber(o.classID)), tonumber(o.ilvl)
      local iid = tonumber(o.item)
      if iid then
        local b = byItem[iid]
        if not b then b = { n = 0, sums = {} }; byItem[iid] = b end
        b.n = b.n + 1
        for mat, cnt in pairs(o.results) do
          local mid = tonumber(mat)
          if mid then b.sums[mid] = (b.sums[mid] or 0) + (tonumber(cnt) or 0) end
        end
      end
      local rule = q and kind and il and findDeRule(rules, q, kind, il)
      if rule then
        local key = q .. ":" .. kind .. ":" .. tostring(rule.ilvl[1]) .. ":" .. tostring(rule.ilvl[2])
        local b = byBand[key]
        if not b then b = { n = 0, sums = {} }; byBand[key] = b end
        b.n = b.n + 1
        for mat, cnt in pairs(o.results) do
          local mid = tonumber(mat)
          if mid then b.sums[mid] = (b.sums[mid] or 0) + (tonumber(cnt) or 0) end
        end
      end
    end
  end
  return byBand, byItem
end

local function scoreObserved(obs, matPrice)
  if not obs or obs.n <= 0 then return nil, nil end
  local total, map = 0, {}
  for mid, sum in pairs(obs.sums) do
    local qty = sum / obs.n
    map[mid] = qty
    total = total + qty * matPrice(mid)
  end
  return total, map
end

local function prudentDisenchant(id, info, rules, byBand, byItem, matPrice)
  local kind = deKindOf(info.classID)
  if not kind or not info.ilvl then return nil end
  local rule = findDeRule(rules, info.quality, kind, info.ilvl)
  if not rule then return nil end
  local priorVal, priorMap = 0, {}
  for _, o in ipairs(type(rule.outcomes) == "table" and rule.outcomes or {}) do
    local mid, chance, qmin, qmax = tonumber(o[1]), tonumber(o[2]), tonumber(o[3]), tonumber(o[4])
    if mid and chance and qmin and qmax then
      local mp = matPrice(mid)
      if mp <= 0 then
        if chance > 0.01 then return nil end
      else
        local weight = (info.quality == 2 and chance <= 0.05) and DE_SHARD_HAIRCUT or 1.0
        local qty = chance * (qmin + qmax) / 2 * weight
        priorMap[mid] = (priorMap[mid] or 0) + qty
        priorVal = priorVal + qty * mp
      end
    end
  end
  if priorVal <= 0 then return nil end

  local chosenVal, chosenMap = priorVal, priorMap
  local prov = "suelo histórico 30 d (primer cuartil)"
  local bandKey = info.quality .. ":" .. kind .. ":" .. tostring(rule.ilvl[1]) .. ":" .. tostring(rule.ilvl[2])
  local bObs = byBand[bandKey]
  if bObs and bObs.n >= 3 then
    local bVal, bMap = scoreObserved(bObs, matPrice)
    -- Para comprar nunca se sube por encima de la tabla prudente con recorte de fragmentos; si el servidor da menos, baja al momento.
    if bVal and bVal < chosenVal then
      chosenVal, chosenMap = bVal, bMap
      prov = prov .. string.format("; rebajado por %d desencantamientos tuyos", bObs.n)
    end
  end
  local iObs = byItem[id]
  if iObs and iObs.n >= 2 then
    local iVal, iMap = scoreObserved(iObs, matPrice)
    if iVal and iVal < chosenVal then
      chosenVal, chosenMap = iVal, iMap
      prov = prov .. string.format("; rebajado por %d de este objeto", iObs.n)
    end
  end
  if chosenVal <= 0 then return nil end

  local mids, outcomes = {}, {}
  for mid in pairs(chosenMap) do mids[#mids + 1] = mid end
  sort(mids)
  for _, mid in ipairs(mids) do
    local mp = matPrice(mid)
    if mp > 0 and chosenMap[mid] > 0 then
      outcomes[#outcomes + 1] = { id = mid, qty = chosenMap[mid], net = mp }
    end
  end
  if #outcomes == 0 then return nil end
  return { value = floor(chosenVal), outcomes = outcomes, provenance = prov, reliability = "media" }
end

-- Equipo verde y azul que cuesta menos que el suelo histórico de los materiales que da al desencantarlo.
function E.DisenchantDeals()
  local box = C.keep()
  if box.disenchant then return box.disenchant end
  local st, d = C.state(), C.db()
  local out = { hasScan = st.scan ~= nil, canDE = st.canDE == true, rows = {} }
  if not st.scan or not st.canDE then return out end
  local H = ns.History
  local today = st.scan and H and H.Day and H.Day(tonumber(st.scan.time)) or nil
  local eco = C.economy()
  local rules = C.data and type(C.data()) == "table" and type(C.data().disenchant) == "table"
    and C.data().disenchant.rules or (ns.DATA and ns.DATA.disenchant and ns.DATA.disenchant.rules) or {}
  local byBand, byItem = indexObservedDisenchants(d, rules)
  local cacheMat = {}
  local function matPrice(mid) return prudentMatNet(st, d, mid, today, eco, cacheMat) end
  local crafted, unlimited = enchantingOutputs(d), unlimitedVendorItems(d)
  for id, q in pairs(st.quotes) do
    local info = st.infos[id] or {}
    if (info.quality == 2 or info.quality == 3) and info.ilvl and (tonumber(q.entry.mine) or 0) == 0
        and E.IsDisenchantableGear(id, info, crafted, unlimited) then
      local de = prudentDisenchant(id, info, rules, byBand, byItem, matPrice)
      if de and de.value > 0 then
        local sale = de.value
        local limit = min(floor(sale / (1 + DE_MARGIN)), floor(sale - DE_UNIT_PROFIT))
        if limit > 0 then
          local tiers = C.cleanLadder(q.entry.ladder)
          local units, cost, top = buyUnder(tiers, limit, DE_UNITS)
          local profit = units * sale - cost
          if units > 0 and profit >= DE_PROFIT then
            local minPrice = tiers[1] and tiers[1][1] or top
            out.rows[#out.rows + 1] = { id = id, name = info.name or ("Objeto " .. id), quality = info.quality,
              units = units, cost = cost, buyTo = top, maxBuy = limit, minPrice = minPrice,
              sale = sale, profit = profit, ilvl = info.ilvl, classID = info.classID,
              outcomes = de.outcomes, provenance = de.provenance, reliability = de.reliability }
          end
        end
      end
    end
  end
  sort(out.rows, byProfit)
  box.disenchant = out
  return out
end

function E.CanDisenchant() return C.state().canDE == true end

-- Lo que has sacado por hora en cada sitio a tu nivel. El equipo cuenta a precio de mercader y lo raro visto menos de
-- LUCK_UNITS veces también: una receta de suerte no dice lo que da un sitio.
function E.Places()
  local box = C.keep(true)
  if box.places then return box.places end
  local st, level, now = C.state(), C.mainLevel(), C.now()
  local by, out = {}, {}
  for _, s in ipairs(C.closedSessions()) do
    local hours = C.sessionHours(s)
    if s.zone and hours > 0 and (tonumber(s.level) or 0) >= level - PLACE_LEVELS
        and now - (tonumber(s.start) or 0) <= PLACE_DAYS * 86400 and type(s.looted) == "table" and next(s.looted) then
      local p = by[s.zone]
      if not p then
        p = { zone = s.zone, hours = 0, sessions = 0, coin = 0, items = {} }
        by[s.zone] = p
        out[#out + 1] = p
      end
      p.hours, p.sessions = p.hours + hours, p.sessions + 1
      for _, entry in pairs(s.looted) do
        if type(entry) == "table" then
          p.coin = p.coin + (tonumber(entry.money) or 0)
          for item, count in pairs(type(entry.items) == "table" and entry.items or {}) do
            local id = tonumber(item)
            if id then p.items[id] = (p.items[id] or 0) + (tonumber(count) or 0) end
          end
        end
      end
    end
  end
  local rows = {}
  for _, p in ipairs(out) do
    if p.hours >= PLACE_HOURS then
      local total = p.coin
      for id, count in pairs(p.items) do
        local info = st.infos[id] or {}
        local class = info.classID
        local safe = class == CLASS_WEAPON or class == CLASS_ARMOR or class == CLASS_RECIPE
          or ((info.quality or 0) >= 2 and count < LUCK_UNITS)
        total = total + count * (safe and (info.vendor or 0) or C.value(st, id).value)
      end
      rows[#rows + 1] = { zone = p.zone, hours = p.hours, sessions = p.sessions, coinPerHour = p.coin / p.hours,
                          perHour = total / p.hours }
    end
  end
  sort(rows, function(a, b)
    if a.perHour ~= b.perHour then return a.perHour > b.perHour end
    return a.zone < b.zone
  end)
  box.places = rows
  return rows
end

-- Libro de oro de los últimos `days` días: { days = con datos, net, by = { ventas, botin, … } }, o nil sin datos.
-- El correo y los tratos no son ganancia: suelen ser oro que ya era tuyo.
local NOT_EARNED = { correo = true, tratos = true }

function E.Ledger(days)
  local d = C.db()
  local key = ns.CharKey and ns.CharKey() or select(2, C.charRecord(nil)) -- el que juega, que es a quien se le apunta
  local book = d and type(d.ledger) == "table" and key and d.ledger[key]
  local today = ns.History and ns.History.Today()
  if type(book) ~= "table" or type(book.days) ~= "table" or not today then return nil end
  local out = { days = 0, net = 0, by = {} }
  for day, row in pairs(book.days) do
    local n = tonumber(day)
    if n and n > today - (days or 7) and n <= today and type(row) == "table" then
      out.days = out.days + 1
      for kind, amount in pairs(row) do
        amount = tonumber(amount) or 0
        out.by[kind] = (out.by[kind] or 0) + amount
        if not NOT_EARNED[kind] then out.net = out.net + amount end
      end
    end
  end
  return out.days > 0 and out or nil
end
