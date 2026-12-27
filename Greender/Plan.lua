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
local DE_MARGIN = 0.15
local DE_PROFIT = 1000
local DE_UNIT_PROFIT = 500
local DE_UNITS = 5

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

-- Equipo verde y azul que cuesta menos que los materiales que da al desencantarlo. canDE: tu personaje encanta.
function E.DisenchantDeals()
  local box = C.keep()
  if box.disenchant then return box.disenchant end
  local st, d = C.state(), C.db()
  local out = { hasScan = st.scan ~= nil, canDE = st.canDE == true, rows = {} }
  if not st.scan or not st.canDE then return out end
  local crafted, unlimited = enchantingOutputs(d), unlimitedVendorItems(d)
  for id, q in pairs(st.quotes) do
    local info = st.infos[id] or {}
    if (info.quality == 2 or info.quality == 3) and info.ilvl and (tonumber(q.entry.mine) or 0) == 0
        and E.IsDisenchantableGear(id, info, crafted, unlimited) then
      local de = C.disenchant(st, info)
      if de and de.value > 0 then
        local tiers = C.cleanLadder(q.entry.ladder)
        local limit = de.value / (1 + DE_MARGIN)
        local units, cost, top = buyUnder(tiers, limit, DE_UNITS)
        local profit = units * de.value - cost
        if units > 0 and profit >= DE_PROFIT then
          local maxBuy = min(floor(limit), floor(de.value - DE_UNIT_PROFIT))
          local minPrice = tiers[1] and tiers[1][1] or top
          out.rows[#out.rows + 1] = { id = id, name = info.name or ("Objeto " .. id), quality = info.quality,
            units = units, cost = cost, buyTo = top, maxBuy = max(top, maxBuy), minPrice = minPrice,
            sale = de.value, profit = profit, ilvl = info.ilvl, classID = info.classID,
            provenance = de.provenance, reliability = de.reliability }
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
