local ADDON, ns = ...

-- Histórico de precios por objeto y día en GreenderDB.history. Formato y regla del día: docs/FORMATO.md, «history».
local H = {}
ns.History = H

local floor = math.floor
local concat, sort = table.concat, table.sort
local format = string.format

H.VERSION = 1
-- Regla de presentación propia, no dato del juego: se guardan 60 días; pasados 30 queda un punto por semana
-- (el más nuevo de cada semana) para que el archivo guardado no crezca de más.
H.RETENTION_DAYS = 60
H.DAILY_DAYS = 30
H.WEEK_DAYS = 7
-- Auctionator.Constants.SCAN_DAY_0 es el 1-1-2020 a las 0 h: en días desde el 1-1-1970.
H.AUCTIONATOR_DAY0 = 18262

local DIGITS = "0123456789abcdefghijklmnopqrstuvwxyz"
local POINT = "^([0-9a-z]+),([0-9a-z]*),?([0-9a-z]*)$"
-- Tope del formato: 2^31 - 1 («zik0zj», 6 cifras). Más allá, cada Lua lee la cadena distinto (el juego guardó
-- 99 999 999 999 c, el precio máximo de la subasta, como 4 294 967 295; fengari, con enteros de 32 bits, lo lee
-- como -1). Un mínimo así no es un precio de mercado: no se guarda, y una cadena que lo traiga está dañada.
H.MAX_VALUE = 2147483647

-- Fechas ------------------------------------------------------------------------------------------

-- Días desde el 1-1-1970 de una fecha civil (algoritmo de Howard Hinnant).
local function civil(y, m, d)
  if m <= 2 then y = y - 1 end
  local era = floor(y / 400)
  local yoe = y - era * 400
  local mp = (m + 9) % 12
  local doy = floor((153 * mp + 2) / 5) + d - 1
  local doe = yoe * 365 + floor(yoe / 4) - floor(yoe / 100) + doy
  return era * 146097 + doe - 719468
end

local function dateTable(fmt, t)
  if type(date) ~= "function" then return nil end
  local ok, tt = pcall(date, fmt, t)
  if ok and type(tt) == "table" and tt.year then return tt end
  return nil
end

-- Día local, como datetime.fromtimestamp(t).date() del analizador.
function H.Day(t)
  t = tonumber(t)
  if not t then return nil end
  local tt = dateTable("*t", t)
  if not tt then return floor(t / 86400) end
  return civil(tt.year, tt.month, tt.day)
end

local function now()
  return type(time) == "function" and time() or 0
end

function H.Today()
  return H.Day(now())
end

local utcOffset
-- Mediodía local del día: el momento que se da como `time` de un punto (solo se guarda el día).
function H.Noon(day)
  if not utcOffset then
    local t = now()
    local l, u = dateTable("*t", t), dateTable("!*t", t)
    utcOffset = 0
    if l and u then
      utcOffset = (civil(l.year, l.month, l.day) - civil(u.year, u.month, u.day)) * 86400
        + (l.hour - u.hour) * 3600 + (l.min - u.min) * 60
    end
  end
  return day * 86400 + 12 * 3600 - utcOffset
end

-- Codificación ------------------------------------------------------------------------------------

local function b36(n)
  n = floor(n)
  if n <= 0 then return "0" end
  local out = ""
  while n > 0 do
    local r = n % 36
    out = DIGITS:sub(r + 1, r + 1) .. out
    n = floor(n / 36)
  end
  return out
end

local function point(min, units, gap)
  local s = b36(min) .. "," .. (units and b36(units) or "")
  if gap and gap ~= 1 then s = s .. "," .. b36(gap) end
  return s
end

-- Número en base 36 dentro del tope del formato, o nil.
local function num(str)
  if #str > 6 then return nil end
  local n = tonumber(str, 36)
  if not n or n < 0 or n > H.MAX_VALUE then return nil end
  return n
end

-- Regla del día: el mínimo más bajo y las unidades más altas (igual que pricing.combine_daily).
local function mergeDay(oldMin, oldUnits, min, units)
  local m = (oldMin and oldMin < min) and oldMin or min
  local u = oldUnits
  if units and (not u or units > u) then u = units end
  return m, u
end

-- Puntos en orden ascendente { day, min, units } o nil si la cadena no es válida.
function H.Decode(str)
  if type(str) ~= "string" then return nil end
  local head, body = str:match("^([0-9a-z]+)|(.+)$")
  local day = head and tonumber(head, 36)
  if not day then return nil end
  local newest = {}
  for p in body:gmatch("[^;]+") do
    local m, u, g = p:match(POINT)
    local min = m and num(m)
    if not min or min <= 0 then return nil end
    local un = u ~= "" and num(u) or nil
    if u ~= "" and not un then return nil end
    newest[#newest + 1] = { day = day, min = min, units = un }
    local gap = g == "" and 1 or num(g)
    if not gap or gap < 1 then return nil end
    day = day - gap
  end
  local n = #newest
  if n == 0 then return nil end
  local out = {}
  for i = n, 1, -1 do out[#out + 1] = newest[i] end
  return out
end

-- Puntos en orden ascendente y sin días repetidos.
function H.Encode(points)
  local n = #points
  if n == 0 then return nil end
  local parts = {}
  for i = n, 1, -1 do
    local p, older = points[i], points[i - 1]
    parts[#parts + 1] = point(p.min, p.units, older and p.day - older.day or nil)
  end
  return b36(points[n].day) .. "|" .. concat(parts, ";")
end

-- Añade un punto. Lo normal es que sea del día más nuevo o del mismo día: entonces solo se toca la cabeza de la
-- cadena, sin decodificarla entera (se valida solo el primer punto; el resto lo revisa H.Compact al cargar).
-- Segundo resultado: true si la cadena anterior no era válida y se ha descartado.
function H.Put(str, day, min, units)
  if not min or min < 1 or min > H.MAX_VALUE then return str, false end
  if units and units > H.MAX_VALUE then units = nil end
  if type(str) == "string" then
    local head, first, rest = str:match("^([0-9a-z]+)|([^;]+)(.*)$")
    local last = head and tonumber(head, 36)
    local m, u, g
    if first then m, u, g = first:match(POINT) end
    local oldMin = m and num(m)
    local oldUnits = u and u ~= "" and num(u) or nil
    local gap = g and (g == "" and 1 or num(g))
    if last and oldMin and oldMin > 0 and gap and gap >= 1 and (u == "" or oldUnits) then
      if day > last then
        return b36(day) .. "|" .. point(min, units, day - last) .. ";" .. first .. rest, false
      end
      if day == last then
        local mm, uu = mergeDay(oldMin, oldUnits, min, units)
        return head .. "|" .. point(mm, uu, gap) .. rest, false
      end
    end
    local points = H.Decode(str)
    if points then
      local at
      for i, p in ipairs(points) do
        if p.day == day then
          p.min, p.units = mergeDay(p.min, p.units, min, units)
          return H.Encode(points), false
        end
        if p.day > day and not at then at = i end
      end
      table.insert(points, at or (#points + 1), { day = day, min = min, units = units })
      return H.Encode(points), false
    end
  end
  return b36(day) .. "|" .. point(min, units), str ~= nil
end

-- Base guardada ------------------------------------------------------------------------------------

local reported = {}

local function report(where, msg)
  if reported[msg] then return end
  reported[msg] = true
  if ns.RecordError then ns.RecordError(where, msg) end
end

local function db()
  return type(GreenderDB) == "table" and GreenderDB or nil
end

local function root(create)
  local d = db()
  if not d then return nil end
  local h = d.history
  if type(h) ~= "table" or h.v ~= H.VERSION then
    if h ~= nil then
      report("History", format("histórico guardado con formato desconocido (%s): se empieza de cero",
        type(h) == "table" and ("v=" .. tostring(h.v)) or type(h)))
    end
    if not create then return nil end
    h = { v = H.VERSION, sets = {}, seen = {} }
    d.history = h
  end
  if type(h.sets) ~= "table" then h.sets = {} end
  if type(h.seen) ~= "table" then h.seen = {} end
  return h
end

-- Misma separación que los escaneos: reino y facción.
function H.SetKey(realm, faction)
  return tostring(realm or "?") .. "-" .. tostring(faction or "?")
end

local function getSet(h, key, create)
  local set = h.sets[key]
  if type(set) ~= "table" or type(set.items) ~= "table" then
    if not create then return nil end
    set = { items = {}, days = {} }
    h.sets[key] = set
  end
  if type(set.days) ~= "table" then set.days = {} end
  return set
end

local function changed()
  -- Un fallo del motor ya se apunta donde se usa; aquí no debe cortar el guardado del histórico.
  if ns.Engine and ns.Engine.Invalidate then pcall(ns.Engine.Invalidate) end
end

local function units(v)
  v = tonumber(v)
  if not v or v ~= v or v < 0 then return nil end
  return floor(v)
end

local function idOf(key, entry)
  return tonumber(type(entry) == "table" and entry.id) or tonumber(tostring(key):match("^(%d+)"))
end

-- Guarda un punto por objeto (por id): el mínimo de mercado de la clave que cotiza ese objeto en el motor, para que
-- el histórico pese lo que hay objetos y no lo que hay sufijos. Con `keys`, solo esas (escaneo dirigido, que puede
-- ser de un día posterior al escaneo: por eso `t`). Devuelve cuántos objetos.
function H.Record(scan, keys, t)
  if type(scan) ~= "table" or type(scan.items) ~= "table" then return 0 end
  local E = ns.Engine
  local day = H.Day(t or scan.time)
  if not E or not E.MarketMin or not E.QuoteKeys or not day then return 0 end
  local h = root(true)
  if not h then return 0 end
  local okQ, quotes = pcall(E.QuoteKeys, scan)
  if not okQ then
    report("Engine.QuoteKeys", tostring(quotes))
    return 0
  end
  local set = getSet(h, H.SetKey(scan.realm, scan.faction), true)
  local items = set.items
  local n, bad, broken = 0, 0, nil
  local function one(id, entry)
    if broken or type(entry) ~= "table" then return end
    local ok, min = pcall(E.MarketMin, entry)
    if not ok then
      broken = min
      return
    end
    -- Por encima del tope es el precio máximo de la subasta (un «no se vende»), no un mínimo de mercado.
    if not min or min < 1 or min > H.MAX_VALUE then return end
    local k = tostring(id)
    local s, corrupt = H.Put(items[k], day, floor(min), units(entry.units))
    items[k] = s
    n = n + 1
    if corrupt then bad = bad + 1 end
  end
  if keys then
    local deep = type(scan.deep) == "table" and scan.deep or {}
    for _, key in ipairs(keys) do
      -- Lo del escaneo dirigido es más nuevo que la entrada del escaneo de base.
      local entry = deep[key] or scan.items[key]
      local id = idOf(key, entry)
      local quoted = id and quotes[id]
      -- Otra clave del mismo objeto (otro sufijo) no es la que cotiza: no se mezcla en su punto.
      if id and (quoted == nil or quoted == tostring(key)) then one(id, entry) end
    end
  else
    for id, key in pairs(quotes) do one(id, scan.items[key]) end
    if scan.id ~= nil and not broken then h.seen[tostring(scan.id)] = true end
  end
  -- Con el motor roto no se marca el escaneo como visto: el relleno lo repite en la próxima carga.
  if broken then report("Engine.MarketMin", tostring(broken)) end
  if n > 0 then set.days[day] = true end
  if bad > 0 then report("History.Record", format("%d objetos tenían el histórico dañado: se empieza de nuevo", bad)) end
  changed()
  return n
end

-- Rellena con los escaneos guardados que aún no estén en el histórico. Idempotente: repetir un escaneo no cambia
-- nada por la regla del día.
function H.Backfill()
  local d = db()
  local h = root(true)
  if not d or not h or type(d.scans) ~= "table" then return 0 end
  local list, present = {}, {}
  for _, s in ipairs(d.scans) do
    if type(s) == "table" and s.id ~= nil then
      present[tostring(s.id)] = true
      if not h.seen[tostring(s.id)] and tonumber(s.time) then list[#list + 1] = s end
    end
  end
  sort(list, function(a, b) return tonumber(a.time) < tonumber(b.time) end)
  local n = 0
  for _, s in ipairs(list) do
    if H.Record(s) > 0 then n = n + 1 end
  end
  for id in pairs(h.seen) do
    if not present[id] then h.seen[id] = nil end
  end
  return n
end

-- Quita lo de más de 60 días y deja un punto por semana en lo de más de 30. Las cadenas dañadas se borran.
function H.Compact(today)
  local h = root(false)
  if not h then return 0 end
  today = today or H.Today()
  local from = today - H.RETENTION_DAYS + 1
  local daily = today - H.DAILY_DAYS + 1
  local bad = 0
  for key, set in pairs(h.sets) do
    if type(set) ~= "table" or type(set.items) ~= "table" then
      h.sets[key] = nil
    else
      for k, str in pairs(set.items) do
        local points = H.Decode(str)
        if not points then
          bad = bad + 1
          set.items[k] = nil
        else
          local kept = {}
          for i, p in ipairs(points) do
            local nextP = points[i + 1]
            local weekly = p.day < daily
            if p.day >= from and (not weekly or not nextP
                or floor(nextP.day / H.WEEK_DAYS) ~= floor(p.day / H.WEEK_DAYS)) then
              kept[#kept + 1] = p
            end
          end
          set.items[k] = H.Encode(kept)
        end
      end
      for day in pairs(type(set.days) == "table" and set.days or {}) do
        if type(day) ~= "number" or day < from then set.days[day] = nil end
      end
    end
  end
  h.compacted = today
  if bad > 0 then report("History.Compact", format("%d objetos tenían el histórico dañado y se han quitado", bad)) end
  changed()
  return bad
end

function H.Startup()
  local filled = H.Backfill()
  local h = root(false)
  local today = H.Today()
  if h and h.compacted ~= today then H.Compact(today) end
  return filled
end

-- Puntos propios de un objeto en un reino-facción. nil si no hay o si la cadena está dañada.
function H.Points(setKey, itemID)
  local h = root(false)
  local set = h and getSet(h, setKey, false)
  if not set then return nil end
  local str = set.items[tostring(itemID)]
  if str == nil then return nil end
  local points = H.Decode(str)
  if not points then report("History.Points", "hay objetos con el histórico dañado: no se enseñan") end
  return points
end

-- Auctionator (opcional) --------------------------------------------------------------------------------

-- API interna de otro addon: se comprueba cada paso y todo va con pcall.
-- Auctionator crea Auctionator.Database en Source/Variables/Main.lua (CreateAndInitFromMixin) con la base del
-- reino-facción del personaje; la clave de un objeto normal es tostring(itemID) (Source/API/v1/GetAuctionPrice.lua).
local function auctionatorDB()
  local A = type(Auctionator) == "table" and Auctionator or nil
  local base = A and type(A.Database) == "table" and A.Database or nil
  if base and type(base.GetPriceHistory) == "function" then return base end
  return nil
end

function H.HasAuctionator()
  return auctionatorDB() ~= nil
end

-- Días de Auctionator como { day, min, units } ascendentes, o nil.
function H.AuctionatorPoints(itemID)
  local base = auctionatorDB()
  if not base then return nil end
  local ok, list = pcall(base.GetPriceHistory, base, tostring(itemID))
  if not ok or type(list) ~= "table" then return nil end
  local out = {}
  for _, e in ipairs(list) do
    local raw = type(e) == "table" and tonumber(e.rawDay)
    local min = type(e) == "table" and tonumber(e.minSeen)
    if raw and min and min >= 1 then
      out[#out + 1] = { day = H.AUCTIONATOR_DAY0 + floor(raw), min = floor(min), units = units(e.available) }
    end
  end
  sort(out, function(a, b) return a.day < b.day end)
  return #out > 0 and out or nil
end

-- Diagnóstico ------------------------------------------------------------------------------------------

function H.Stats()
  local h = root(false)
  local out = { sets = 0, items = 0, days = 0, auctionator = H.HasAuctionator() }
  if h then
    local days = {}
    for _, set in pairs(h.sets) do
      if type(set) == "table" and type(set.items) == "table" then
        out.sets = out.sets + 1
        for _ in pairs(set.items) do out.items = out.items + 1 end
        for day in pairs(type(set.days) == "table" and set.days or {}) do
          if type(day) == "number" then days[day] = true end
        end
      end
    end
    for day in pairs(days) do
      out.days = out.days + 1
      if not out.first or day < out.first then out.first = day end
      if not out.last or day > out.last then out.last = day end
    end
  end
  local span = ""
  if out.first and type(date) == "function" then
    span = format(" (del %s al %s)", date("%d/%m", H.Noon(out.first)), date("%d/%m", H.Noon(out.last)))
  end
  out.text = format("Histórico de precios: %d objetos, %d %s%s · Auctionator: %s", out.items, out.days,
    out.days == 1 and "día" or "días", span,
    out.auctionator and "aporta su histórico" or "no está cargado")
  return out
end

if ns.Listen then
  ns.Listen("db-ready", "history", H.Startup)
end
