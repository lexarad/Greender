local ADDON, ns = ...

-- Vender: pone en la subasta lo que el jugador marca en las bolsas, 1 de cobre por debajo del más barato de los demás.
-- S.Post solo se llama desde el clic del botón «Publicar»: el cliente exige un clic por venta y Greender no publica nada
-- por su cuenta. Los precios se miran al marcar un objeto o al pulsar, nunca en bucle. No compra, puja ni cancela.

local S = {}
ns.Sell = S

-- Duraciones de Forever: el cliente recibe 1, 2 o 3 (horas según Auctionator, Source_Forever/Constants.lua).
S.DURATIONS = { { value = 1, hours = 2 }, { value = 2, hours = 8 }, { value = 3, hours = 24 } }
S.FRESH = 90             -- segundos que vale un precio mirado; después hay que volver a mirarlo para publicar

local RECHECK = 20       -- al publicar uno, el siguiente se vuelve a mirar si su precio tiene más de esto
local ASK_TIMEOUT = 6
local ASK_TRIES = 3
local ERROR_WAIT = 1.5
local MAX_PAGES = 8
local POST_TIMEOUT = 12
local DEPOSIT_WAIT = 15
local CLASS_WEAPON, CLASS_ARMOR = 2, 4
local COMMODITY, SINGLE = 2, 1 -- Enum.ItemCommodityStatus

-- Materiales que salen al desencantar (polvos, esencias, fragmentos, cristales y motas/residuos de Forever).
-- No incluye varas de herrero ni aceites fabricados, para no vender herramientas ni consumibles por error.
local DE_MAT_SEED = {
  [10940] = true, [11083] = true, [11137] = true, [11176] = true, [16204] = true,
  [10938] = true, [10939] = true, [10998] = true, [11082] = true, [11134] = true,
  [11135] = true, [11174] = true, [11175] = true, [16202] = true, [16203] = true,
  [10978] = true, [11084] = true, [11138] = true, [11139] = true, [11177] = true,
  [11178] = true, [14343] = true, [14344] = true, [20725] = true,
  [247786] = true, [247884] = true,
}

local entries, byKey = {}, {}
local asking, posting, deposit
local focus -- clave del objeto que enseña la barra: es el único que puede salir al pulsar
S.posted = 0

function S.IsBusy() return asking ~= nil or posting ~= nil end

local function changed() ns.Notify("sell") end

local function clock() return GetTime() end

-- Comisión de la subasta y factor por debajo del cual un anuncio parece un señuelo.
local function fee()
  local core = ns.Engine and ns.Engine.Core
  local eco = type(core) == "table" and core.economy() or {}
  return eco.fee or 0.05, eco.baitFactor or 0.6
end
S.Fee = fee

local function engine(name, ...)
  local E = ns.Engine
  if type(E) ~= "table" or type(E[name]) ~= "function" then return nil end
  return ns.Try("Engine." .. name, E[name], ...)
end

-- Bolsas ------------------------------------------------------------------------------------------------------

local function locationOf(bag, slot)
  return ItemLocation and ItemLocation:CreateFromBagAndSlot(bag, slot) or nil
end

local function canSell(info, loc)
  if info.isBound then return false end
  -- Con la subasta cerrada no se sabe si el cliente contesta de verdad: se enseña todo lo que no está ligado ni es gris.
  if ns.ahOpen then
    local ok, valid = pcall(C_AuctionHouse.IsSellItemValid, loc, false)
    if ok then return valid and true or false end
  end
  return (info.quality or 1) > 0
end

local function commodityOf(id, loc)
  local ok, status = pcall(C_AuctionHouse.GetItemCommodityStatus, loc)
  if ok and status == COMMODITY then return true end
  if ok and status == SINGLE then return false end
  local info = C_AuctionHouse.GetItemKeyInfo(C_AuctionHouse.MakeItemKey(id))
  if info then return info.isCommodity and true or false end
  return nil
end

-- Lo que distingue dos piezas con el mismo id («del mono», «del halcón»). En Forever es un bonusID (campo 14 en
-- adelante, tras su número en el 13); el sufijo clásico (campo 7) llega vacío, pero se mira por si acaso.
local function variantOf(link)
  local fields = type(link) == "string" and link:match("item:([%-%d:]+)")
  if not fields then return "" end
  local f, ids = {}, {}
  for part in (fields .. ":"):gmatch("([^:]*):") do f[#f + 1] = tonumber(part) or 0 end
  if (f[7] or 0) ~= 0 then ids[1] = f[7] end
  for i = 14, 13 + (f[13] or 0) do if f[i] then ids[#ids + 1] = f[i] end end
  table.sort(ids)
  return table.concat(ids, ",")
end

local function keyOf(info)
  local variant = variantOf(info.hyperlink)
  return variant == "" and tostring(info.itemID) or info.itemID .. ":" .. variant, variant
end

-- fn(clave, info, bolsa, hueco, variante) por cada hueco con algo que se pueda vender; con all, también lo demás.
local function eachSlot(fn, all)
  for _, bag in ipairs(ns.BagIDs()) do
    for slot = 1, C_Container.GetContainerNumSlots(bag) or 0 do
      local info = C_Container.GetContainerItemInfo(bag, slot)
      if info and info.itemID and (all or canSell(info, locationOf(bag, slot))) then
        local key, variant = keyOf(info)
        fn(key, info, bag, slot, variant)
      end
    end
  end
end

-- Vuelve a leer las bolsas y conserva lo marcado, la cantidad y el precio de lo que sigue ahí.
function S.Refresh()
  local old = byKey
  entries, byKey = {}, {}
  eachSlot(function(key, info, bag, slot, variant)
    local e = byKey[key]
    if e then
      e.count = e.count + (info.stackCount or 1)
      return
    end
    e = old[key]
    if not e or not e.name then
      local s = ns.ItemStatic(info.hyperlink, info.itemID)
      e = e or { key = key, id = info.itemID, variant = variant }
      -- El nombre del enlace trae el apellido de la pieza.
      local full = type(info.hyperlink) == "string" and info.hyperlink:match("|h%[(.-)%]|h")
      e.name, e.vendor, e.classID = full ~= "" and full or s.name, s.vendor, s.classID
      local p = engine("Price", info.itemID)
      e.scanned = p and p.min or nil
    end
    e.quality, e.count = info.quality, info.stackCount or 1
    e.bag, e.slot = bag, slot
    byKey[key] = e
    entries[#entries + 1] = e
  end)
  for _, e in ipairs(entries) do
    if e.qty and e.qty >= e.count then e.qty = nil end
    e.worth = (e.scanned or e.vendor or 0) * e.count
  end
  -- El orden no cambia al llegar los precios: las filas no se mueven bajo el ratón.
  table.sort(entries, function(a, b)
    if a.worth ~= b.worth then return a.worth > b.worth end
    return a.key < b.key
  end)
  if asking and not byKey[asking.key] then asking = nil end
  return entries
end

function S.Entries() return entries end
function S.Get(key) return byKey[key] end
function S.Qty(e) return math.max(1, math.min(e.qty or e.count, e.count)) end

local function extraDisenchantMats()
  local out = {}
  local rules = ns.DATA and ns.DATA.disenchant and ns.DATA.disenchant.rules
  for _, r in ipairs(type(rules) == "table" and rules or {}) do
    for _, o in ipairs(type(r.outcomes) == "table" and r.outcomes or {}) do
      local id = type(o) == "table" and tonumber(o[1])
      if id then out[id] = true end
    end
  end
  local seen = GreenderDB and GreenderDB.disenchants
  for _, d in ipairs(type(seen) == "table" and seen or {}) do
    for k in pairs(type(d) == "table" and type(d.results) == "table" and d.results or {}) do
      local id = tonumber(k)
      if id then out[id] = true end
    end
  end
  return out
end

function S.IsDisenchantMaterial(id)
  id = tonumber(id)
  if not id then return false end
  if DE_MAT_SEED[id] then return true end
  return extraDisenchantMats()[id] == true
end

-- Resumen en vivo de los materiales de desencantamiento que llevas en las bolsas (incluida la de componentes).
function S.DisenchantMaterials()
  local extra = extraDisenchantMats()
  local byId, order = {}, {}
  eachSlot(function(_, info)
    local id = info.itemID
    if id and (DE_MAT_SEED[id] or extra[id]) then
      local row = byId[id]
      if not row then
        local s = ns.ItemStatic(info.hyperlink, id)
        row = { id = id, name = s.name, count = 0 }
        byId[id] = row
        order[#order + 1] = row
      end
      row.count = row.count + (info.stackCount or 1)
    end
  end)
  local cut = fee()
  local units, worth, names = 0, 0, {}
  for _, r in ipairs(order) do
    units = units + r.count
    local p = engine("Price", r.id)
    local unit = p and (p.auction or (p.min and math.floor(p.min * (1 - cut)))) or 0
    r.worth = unit * r.count
    worth = worth + r.worth
  end
  table.sort(order, function(a, b)
    if a.worth ~= b.worth then return a.worth > b.worth end
    return a.id < b.id
  end)
  for i = 1, math.min(2, #order) do
    names[i] = order[i].name or ("#" .. order[i].id)
  end
  return { types = #order, units = units, worth = worth, names = names }
end

-- Unidades en las bolsas, se puedan vender ahora o no: una venta en curso puede dejar el hueco bloqueado un momento.
local function units(key)
  local n = 0
  eachSlot(function(k, info) if k == key then n = n + (info.stackCount or 1) end end, true)
  return n
end

-- Primer hueco que hoy tiene el objeto: las bolsas pueden haberse movido desde que se marcó.
local function findSlot(key)
  local loc
  eachSlot(function(k, info, bag, slot)
    if not loc and k == key and not info.isLocked then loc = locationOf(bag, slot) end
  end)
  return loc
end

-- Precio ------------------------------------------------------------------------------------------------------

-- El cliente falla sin avisar si no admite cobre y se le manda.
local function underneath(price)
  local step = C_AuctionHouse.SupportsCopperValues and not C_AuctionHouse.SupportsCopperValues() and 100 or 1
  return math.max(step, math.floor((price - 1) / step) * step)
end
S.Underneath = underneath

-- Lo que el mercader paga siempre: por debajo de esto, la subasta pierde dinero tras la comisión.
local function vendorFloor(e)
  local cut = fee()
  local v = tonumber(e.vendor) or 0
  return v > 0 and math.ceil(v / (1 - cut)) or 0
end

local function normalPrice(id)
  local h = engine("History", id)
  return h and h.median or nil, h and h.current or nil
end

-- Decide el precio y si hace falta que el jugador lo confirme (e.hold): nunca vende por debajo del mercader ni sigue
-- a un anuncio señuelo sin decirlo. rival = precio más bajo de los demás, o nil si nadie más lo vende.
local function decide(e, rival, answered)
  e.rival, e.priced, e.error = rival, clock(), nil
  if e.manual then return S.CheckManual(e) end
  e.hold, e.price = nil, nil
  local normal, current = normalPrice(e.id)
  if rival then
    e.price = underneath(rival)
    local _, bait = fee()
    if normal and rival < normal * bait then e.hold = "bait" end
  else
    local guess = normal or current or e.scanned
    if guess then e.price = math.max(math.floor(guess), vendorFloor(e), 1) end
    -- El histórico junta todas las variantes de una pieza: para equipo no dice lo que vale la tuya.
    if not answered then e.hold = "silent"
    elseif e.classID == CLASS_WEAPON or e.classID == CLASS_ARMOR then e.hold = "alone" end
  end
  if e.price and e.price < vendorFloor(e) then e.hold = "vendor" end
  S.Forgive(e)
end

-- Lo ya aceptado con «Publicar igualmente» vale para ese motivo y mientras el precio no baje más.
function S.Forgive(e)
  local a = e.accepted
  if a and e.hold == a.why and (e.price or 0) >= a.price then e.hold = nil end
end

-- Un precio a mano también se frena si parece un error: menos que el mercader o muy por debajo de lo que vale.
function S.CheckManual(e)
  local _, bait = fee()
  local ref = e.rival or normalPrice(e.id) or e.scanned
  e.hold = nil
  if ref and e.price < ref * bait then e.hold = "low" end
  if e.price < vendorFloor(e) then e.hold = "vendor" end
  S.Forgive(e)
end

-- Un anuncio es competencia si hay unidades de otro jugador a ese precio.
local function foreign(r)
  local own = ns.SafeNum(r.numOwnerItems)
  if own and own > 0 then return (r.quantity or 0) > own end
  if r.containsOwnerItem or r.containsAccountItem then return (ns.SafeNum(r.totalNumberOfOwners) or 1) > 1 end
  return true
end

local function commodityRival(id)
  local best
  for i = 1, C_AuctionHouse.GetNumCommoditySearchResults(id) or 0 do
    local r = C_AuctionHouse.GetCommoditySearchResultInfo(id, i)
    local price = r and ns.SafeNum(r.unitPrice)
    if price and price > 0 and foreign(r) and (not best or price < best) then best = price end
  end
  return best
end

-- Misma pieza: misma variante y mismo nivel de objeto. Si el cliente no deja saberlo, no lo es.
local function samePiece(r, e)
  local key = type(r.itemKey) == "table" and r.itemKey or {}
  local theirs, mine = ns.SafeNum(key.itemLevel) or 0, e.level or 0
  if theirs ~= 0 and mine ~= 0 and theirs ~= mine then return false end
  if r.itemLink then return variantOf(r.itemLink) == e.variant end
  local suffix = ns.SafeNum(key.itemSuffix) or 0
  return suffix == (e.keySuffix or 0) and (suffix ~= 0 or e.variant == "")
end

local function itemRival(itemKey, e)
  local best
  for i = 1, C_AuctionHouse.GetNumItemSearchResults(itemKey) or 0 do
    local r = C_AuctionHouse.GetItemSearchResultInfo(itemKey, i)
    local price = r and ns.SafeNum(r.buyoutAmount)
    if price and price > 0 and foreign(r) and (not best or price < best) then
      if samePiece(r, e) then best = price end
    end
  end
  return best
end

local pump

local function answer(rival, answered)
  local a = asking
  asking = nil
  local e = a and byKey[a.key]
  if e then
    e.wanted = nil
    decide(e, rival, answered)
  end
  pump()
  if not asking and not posting and ns.Buy and ns.Buy.Pump then ns.Buy.Pump() end
  changed()
end

local function sortBy(name, value)
  local order = Enum and Enum.AuctionHouseSortOrder and Enum.AuctionHouseSortOrder[name] or value
  return { { sortOrder = order, reverseSort = false } }
end

local send

-- Consulta en cuanto el servidor da turno; si no lo da, no se queda esperando para siempre.
local function queue(a, e)
  a.turn = (a.turn or 0) + 1
  local turn = a.turn
  ns.After(ASK_TIMEOUT * 3, "sell-stuck", function()
    if asking == a and a.turn == turn and a.done ~= turn then answer(nil, false) end
  end)
  ns.WhenThrottleReady("sell-ask", function()
    if asking ~= a or a.turn ~= turn then return end
    a.done = turn
    send(a, e)
  end)
end

-- Sin respuesta válida: otra vez, hasta ASK_TRIES.
local function retry(a)
  a.tries = a.tries + 1
  local e = byKey[a.key]
  if not e or a.tries >= ASK_TRIES then return answer(nil, false) end
  queue(a, e)
end

send = function(a, e)
  a.sent = clock()
  ns.After(ASK_TIMEOUT, "sell-timeout", function()
    if asking == a and clock() - a.sent >= ASK_TIMEOUT - 0.1 then retry(a) end
  end)
  local key = C_AuctionHouse.MakeItemKey(e.id)
  if e.commodity then
    C_AuctionHouse.SendSearchQuery(key, sortBy("Price", 0), true)
  elseif (e.classID == CLASS_WEAPON or e.classID == CLASS_ARMOR) and C_AuctionHouse.SendSellSearchQuery then
    -- Todas las variantes de la pieza; las de otro sufijo se descartan al leer.
    C_AuctionHouse.SendSellSearchQuery({ itemID = e.id, itemLevel = 0, itemSuffix = 0, battlePetSpeciesID = 0 },
      sortBy("Buyout", 4), true)
  else
    C_AuctionHouse.SendSearchQuery(key, sortBy("Buyout", 4), true)
  end
end

-- El cliente avisa a veces antes de tener los resultados (Auctionator, SearchScan.lua): eso no es «nadie lo vende».
local function loaded(itemKey, count, full)
  if C_AuctionHouse.HasSearchResults and not C_AuctionHouse.HasSearchResults(itemKey) then return false end
  return full or count > 0
end

-- Mira de uno en uno los precios pendientes de lo marcado.
pump = function()
  if asking or posting or not ns.ahOpen or ns.IsBusy() then return end
  if ns.Buy and ((ns.Buy.IsActive and ns.Buy.IsActive()) or (ns.Buy.IsBusy and ns.Buy.IsBusy())) then return end
  for _, e in ipairs(entries) do
    if e.selected and e.wanted then
      local a = { key = e.key, id = e.id, tries = 0, pages = 0 }
      asking = a
      local loc = locationOf(e.bag, e.slot)
      if e.commodity == nil then e.commodity = commodityOf(e.id, loc) end
      if not e.level and C_AuctionHouse.GetItemKeyFromItem then
        local ok, key = pcall(C_AuctionHouse.GetItemKeyFromItem, loc)
        if ok and type(key) == "table" then
          e.level, e.keySuffix = ns.SafeNum(key.itemLevel), ns.SafeNum(key.itemSuffix)
        end
      end
      queue(a, e)
      return
    end
  end
end
S.Pump = function() pump() end

local function onCommodity(id)
  if not asking or not asking.sent or id ~= asking.id then return end
  local e = byKey[asking.key]
  if e and e.commodity == nil then e.commodity = true end
  local full = not C_AuctionHouse.HasFullCommoditySearchResults or C_AuctionHouse.HasFullCommoditySearchResults(id)
  if not loaded(C_AuctionHouse.MakeItemKey(id), C_AuctionHouse.GetNumCommoditySearchResults(id) or 0, full) then
    return retry(asking)
  end
  local rival = commodityRival(id)
  answer(rival, rival ~= nil or full)
end

local function onItem(itemKey)
  if not asking or not asking.sent or type(itemKey) ~= "table" or itemKey.itemID ~= asking.id then return end
  local e = byKey[asking.key]
  if e and e.commodity == nil then e.commodity = false end
  local full = not C_AuctionHouse.HasFullItemSearchResults or C_AuctionHouse.HasFullItemSearchResults(itemKey)
  if not loaded(itemKey, C_AuctionHouse.GetNumItemSearchResults(itemKey) or 0, full) then return retry(asking) end
  local rival = e and itemRival(itemKey, e)
  if not rival and not full and asking.pages < MAX_PAGES and C_AuctionHouse.RequestMoreItemSearchResults then
    asking.pages = asking.pages + 1
    asking.sent = clock()
    local a, page = asking, asking.pages
    ns.WhenThrottleReady("sell-more", function()
      if asking == a then C_AuctionHouse.RequestMoreItemSearchResults(itemKey) end
    end)
    ns.After(ASK_TIMEOUT, "sell-more-timeout", function()
      if asking == a and a.pages == page then answer(nil, false) end
    end)
    return
  end
  answer(rival, rival ~= nil or full)
end

ns.On("COMMODITY_SEARCH_RESULTS_UPDATED", "sell", onCommodity)
ns.On("ITEM_SEARCH_RESULTS_UPDATED", "sell", onItem)
ns.On("ITEM_SEARCH_RESULTS_ADDED", "sell", onItem)

-- Lo que hace el jugador --------------------------------------------------------------------------------------

function S.Select(e, on)
  e.selected = on and true or nil
  e.error = nil
  if e.selected then
    e.wanted = true
    e.accepted = nil
  else
    e.wanted, e.manual, e.price, e.hold, e.qty, e.priced = nil, nil, nil, nil, nil, nil
    if asking and asking.key == e.key then asking = nil end
  end
  pump()
end

function S.SetQty(e, n)
  n = math.floor(tonumber(n) or 0)
  e.qty = n >= 1 and n < e.count and n or nil
end

-- Precio puesto a mano, por unidad; nil o 0 vuelve al automático.
function S.SetPrice(e, copper)
  copper = math.floor(tonumber(copper) or 0)
  if copper > 0 then
    e.manual, e.price, e.error = true, copper, nil
    S.CheckManual(e)
  else
    e.manual, e.price, e.hold, e.error, e.wanted = nil, nil, nil, nil, true
    pump()
  end
end

-- «Publicar igualmente».
function S.Accept(e)
  if e.hold then e.accepted, e.hold = { why = e.hold, price = e.price or 0 }, nil end
end

function S.Recheck(e)
  e.error, e.wanted = nil, true
  pump()
end

-- Marca solo los materiales de desencantamiento de tus bolsas (cantidad completa y precio automático 1 c más barato).
function S.SelectDisenchantMaterials()
  S.Refresh()
  local extra = extraDisenchantMats()
  local first, n = nil, 0
  for _, e in ipairs(entries) do
    if DE_MAT_SEED[e.id] or extra[e.id] then
      n = n + 1
      first = first or e
      local wasManual = e.manual and true or false
      e.qty = nil
      if wasManual then
        e.manual, e.price, e.hold = nil, nil, nil
      end
      if not e.selected then
        e.selected, e.error, e.wanted, e.accepted = true, nil, true, nil
      elseif wasManual or e.error or not e.price or not e.priced or S.Stale(e) then
        e.error, e.wanted = nil, true
      end
    elseif e.selected then
      e.selected, e.error, e.wanted, e.manual, e.price, e.hold, e.qty, e.priced = nil, nil, nil, nil, nil, nil, nil, nil
      if asking and asking.key == e.key then asking = nil end
    end
  end
  S.Focus(first)
  pump()
  changed()
  return n
end

function S.Duration()
  local v = ns.UI and ns.UI.DB().sellDuration
  for _, d in ipairs(S.DURATIONS) do if d.value == v then return v end end
  return S.DURATIONS[1].value
end

function S.SetDuration(v)
  ns.UI.DB().sellDuration = v
end

function S.Deposit(e, qty)
  if not ns.ahOpen then return nil end
  qty = qty or S.Qty(e)
  local ok, v
  if e.commodity then
    ok, v = pcall(C_AuctionHouse.CalculateCommodityDeposit, e.id, S.Duration(), qty)
  else
    ok, v = pcall(C_AuctionHouse.CalculateItemDeposit, locationOf(e.bag, e.slot), S.Duration(), qty)
  end
  return ok and ns.SafeNum(v) or nil
end

-- wait | hold | noprice | error | posting | ready
function S.State(e)
  if posting and posting.key == e.key then return "posting" end
  if e.error then return "error" end
  if not e.manual then
    if e.wanted or not e.priced then return "wait" end
    if not e.price then return "noprice" end
  end
  return e.hold and "hold" or "ready"
end

-- El primero listo y cuántos hay.
function S.Head()
  local head, n = nil, 0
  for _, e in ipairs(entries) do
    if e.selected and S.State(e) == "ready" then
      head = head or e
      n = n + 1
    end
  end
  return head, n
end

function S.Focus(e) focus = e and e.key or nil end

-- El objeto de la barra. No cambia solo mientras siga marcado: lo que se ve es lo que sale al pulsar.
function S.Shown()
  local e = focus and byKey[focus]
  if e and e.selected then return e end
  e = S.Head()
  if not e then
    for _, x in ipairs(entries) do
      if x.selected then
        e = x
        break
      end
    end
  end
  S.Focus(e)
  return e
end

function S.Stale(e)
  return not e.manual and clock() - (e.priced or 0) > S.FRESH
end

-- Por qué no se puede publicar ahora el de la barra, o nil si se puede:
-- closed | scan | posting | asking | next (ese no está listo, pero hay otro que sí) | none | money
function S.Blocked()
  if not ns.ahOpen then return "closed" end
  if ns.IsBusy() then return "scan" end
  if posting then return "posting" end
  local e = S.Shown()
  if not e then return "none" end
  local st = S.State(e)
  if st ~= "ready" and st ~= "wait" then return S.Head() and "next" or "none" end
  if st == "wait" or asking or (C_AuctionHouse.IsThrottledMessageSystemReady and not C_AuctionHouse.IsThrottledMessageSystemReady()) then
    return "asking"
  end
  if (GetMoney() or 0) < (S.Deposit(e) or 0) then return "money" end
  return nil
end

-- Publicar ----------------------------------------------------------------------------------------------------

local ERRORS = {
  [0] = "Te falta oro para el depósito.", [4] = "Ese objeto ya no está en las bolsas.",
  [7] = "La subasta está ocupada. Prueba otra vez.", [8] = "La subasta no está disponible ahora.",
  [12] = "Ya no llevas tantas unidades.", [13] = "Está dañado: repáralo antes de venderlo.",
  [14] = "Está a medio usar y así no se puede subastar.", [16] = "Está ligado y no se puede subastar.",
}

local function finish(err)
  local p = posting
  if not p then return end
  posting = nil
  local e = byKey[p.key]
  if err then
    if e then e.error = err end
    ns.Log("sell error id=%d: %s", p.id, err)
  else
    S.posted = S.posted + 1
    ns.Log("sell id=%d n=%d price=%d", p.id, p.qty, p.price)
    if e then
      local left = p.want - p.qty
      if left > 0 then e.qty, e.wanted = left, true
      else S.Select(e, false) end
    end
  end
  S.Refresh()
  local head = S.Shown()
  if head and S.State(head) == "ready" and not head.manual and clock() - (head.priced or 0) > RECHECK then head.wanted = true end
  pump()
  if not asking and not posting and ns.Buy and ns.Buy.Pump then ns.Buy.Pump() end
  changed()
end

-- Lo que manda es que las unidades hayan salido de las bolsas.
local function check()
  local p = posting
  if p and units(p.key) <= p.before - p.qty then finish() end
end

-- Solo desde el clic del jugador. Devuelve true si se ha mandado una venta.
function S.Post()
  if S.Blocked() then return false end
  local e = S.Shown()
  if S.Stale(e) then
    S.Recheck(e)
    return false
  end
  local loc = findSlot(e.key)
  if not loc then
    S.Refresh()
    return false
  end
  local commodity = commodityOf(e.id, loc)
  if commodity == nil then commodity = e.commodity end
  if commodity == nil then
    e.error = "El juego aún no ha cargado este objeto. Prueba otra vez."
    return false
  end
  e.commodity = commodity
  local want = S.Qty(e)
  local qty = math.min(want, ns.SafeNum(C_AuctionHouse.GetAvailablePostCount(loc)) or want)
  if qty < 1 then
    e.error = ERRORS[12]
    return false
  end
  local p = { key = e.key, id = e.id, want = want, qty = qty, price = e.price, before = units(e.key), created = 0 }
  local cost = S.Deposit(e, qty)
  if cost and cost > 0 then deposit = { amount = cost, time = time() } end
  posting = p
  local ok, confirm, frame
  if commodity then
    ok, confirm = pcall(C_AuctionHouse.PostCommodity, loc, S.Duration(), qty, e.price)
    frame = AuctionHouseFrame and AuctionHouseFrame.CommoditiesSellFrame
  else
    ok, confirm = pcall(C_AuctionHouse.PostItem, loc, S.Duration(), qty, nil, e.price)
    frame = AuctionHouseFrame and AuctionHouseFrame.ItemSellFrame
  end
  if not ok then
    ns.RecordError("Sell.Post", confirm)
    finish("El juego no ha dejado ponerlo a la venta.")
    return false
  end
  -- El cliente pide a veces una confirmación propia: su ventana necesita saber qué se estaba publicando.
  if confirm and frame and frame.CachePendingPost then
    if commodity then ns.Try("Sell.Confirm", frame.CachePendingPost, frame, loc, S.Duration(), qty, e.price)
    else ns.Try("Sell.Confirm", frame.CachePendingPost, frame, loc, S.Duration(), qty, nil, e.price) end
  end
  ns.After(POST_TIMEOUT + (commodity and 0 or 2 * qty) + (confirm and 30 or 0), "sell-post-timeout", function()
    if posting ~= p then return end
    check()
    if posting == p then finish("La subasta no ha contestado. Mira en «Subastas» si ha salido antes de repetir.") end
  end)
  return true
end

-- ¿Es `amount` el depósito de una venta recién puesta? Lo usa el libro de oro.
function S.TakeDeposit(amount)
  local d = deposit
  if not d or time() - d.time > DEPOSIT_WAIT or d.amount ~= amount then return false end
  deposit = nil
  return true
end

ns.On("AUCTION_HOUSE_AUCTION_CREATED", "sell", function()
  local p = posting
  if not p then return end
  p.created = p.created + 1
  local e = byKey[p.key]
  if e and e.commodity or p.created >= p.qty then finish() else check() end
end)
ns.On("AUCTION_MULTISELL_FAILURE", "sell", function()
  if posting then finish("La venta se cortó a medias. Mira cuántos quedan y repite.") end
end)
ns.On("AUCTION_HOUSE_SHOW_ERROR", "sell", function(code)
  if not posting then return end
  code = ns.SafeNum(code)
  local p, text = posting, ERRORS[code] or string.format("La subasta no lo ha aceptado (error %s).", tostring(code or "?"))
  -- El aviso puede ser de otro addon: antes de darla por fallida se mira si ha salido de las bolsas.
  ns.After(ERROR_WAIT, "sell-error", function()
    if posting == p then check() end
    if posting == p then finish(text) end
  end)
end)
ns.On("AUCTION_HOUSE_THROTTLED_SYSTEM_READY", "sell", changed)
ns.On("BAG_UPDATE_DELAYED", "sell", function()
  if posting then check() end
  if not posting and ns.UI and ns.UI.IsOpen and ns.UI.IsOpen("vender") then
    S.Refresh()
    pump() -- si el objeto que se estaba mirando ya no está, sigue con el siguiente
    changed()
  end
end)

ns.Listen("ah", "sell", function(open)
  asking = nil
  if open then
    S.posted = 0
    S.Refresh()
    for _, e in ipairs(entries) do if e.selected and not e.manual then e.wanted = true end end
    pump()
    return
  end
  if posting then
    check()
    if posting then finish("Se cerró la subasta antes de saber si salió. Míralo en «Subastas».") end
  end
  if S.posted > 0 then
    -- Bolsas y Ganar cuentan lo que llevas: se rehacen con lo que queda.
    ns.SnapshotCharacter("venta")
    engine("Invalidate")
  end
end)
ns.Listen("scan-start", "sell", function() asking = nil end)
ns.Listen("scan-finished", "sell", function() pump() end)
ns.Listen("scan-failed", "sell", function() pump() end)
S.Pump = function() pump() end
