local ADDON, ns = ...

-- Registra cada desencantamiento: qué objeto (nivel, calidad, tipo) y qué salió.
-- Con eso el analizador aprende las probabilidades reales de este servidor.

local DISENCHANT = 13262
local WINDOW = 12
local MAX_DE = 2000

local pending -- { time, link } desde el lanzamiento hasta el botín
local lastLocked -- último objeto bloqueado en bolsas (el que se está desencantando)

ns.On("ITEM_LOCK_CHANGED", "de", function(bag, slot)
  if not bag or not slot then return end
  local ok, locked = pcall(C_Container.GetContainerItemInfo, bag, slot)
  if ok and locked and locked.isLocked and locked.hyperlink then
    lastLocked = { link = locked.hyperlink, time = GetTime() }
  end
end)

ns.On("UNIT_SPELLCAST_SUCCEEDED", "de", function(unit, _, spellID)
  if ns.SafeStr(unit) ~= "player" or ns.SafeNum(spellID) ~= DISENCHANT then return end
  local link = lastLocked and GetTime() - lastLocked.time < 15 and lastLocked.link or nil
  pending = { time = GetTime(), link = link }
end)

local handled = false

ns.On("LOOT_READY", "de", function()
  if handled then return end
  local p = pending
  if not p or GetTime() - p.time > WINDOW then return end
  handled = true
  pending = nil
  local results, sourceID = {}, nil
  for slot = 1, GetNumLootItems() do
    local _, _, qty = GetLootSlotInfo(slot)
    local itemID = ns.ItemIDFromLink(GetLootSlotLink(slot))
    if itemID then results[tostring(itemID)] = (results[tostring(itemID)] or 0) + (qty or 1) end
    local guid = ns.SafeStr((GetLootSourceInfo(slot)))
    if guid and not sourceID and guid:match("^Item%-") and C_Item.GetItemIDByGUID then
      sourceID = C_Item.GetItemIDByGUID(guid)
    end
  end
  local link = p.link
  local itemID = ns.ItemIDFromLink(link) or sourceID
  if not itemID then
    ns.RecordError("Disenchant", "desencantamiento sin objeto identificado")
    return
  end
  local s = ns.ItemStatic(link, itemID)
  local list = GreenderDB.disenchants
  list[#list + 1] = {
    time = time(), item = itemID, link = link, quality = s.quality, ilvl = s.ilvl, reqLevel = s.reqLevel,
    classID = s.classID, subclassID = s.subclassID, equipLoc = s.equipLoc, results = results,
  }
  while #list > MAX_DE do table.remove(list, 1) end
  ns.Log("de item=%d", itemID)
end)

ns.On("LOOT_CLOSED", "de", function() handled = false end)

-- Compra de equipo verde para desencantar ---------------------------------------------------------------------
-- Busca en vivo las piezas verdes más rentables del escaneo y deja la mejor lista en un botón fijo.
-- B.Buy solo se llama desde el clic del jugador (1 clic = 1 compra con precio de compra inmediata, nunca puja),
-- y se detiene sola al cubrir los huecos libres de las bolsas normales (la bolsa de componentes no admite equipo).

local B = {}
ns.Buy = B

B.FRESH = 90              -- segundos que vale la búsqueda en vivo antes de volver a comprobar el precio
local SCAN_FRESH = 12 * 3600
local ASK_TIMEOUT = 6
local ASK_TRIES = 3
local MAX_PAGES = 2
local BUY_TIMEOUT = 8
local ERROR_WAIT = 0.4
local MIN_UNIT_PROFIT = 500
local SWITCH_SLACK = 500  -- no salta a otra búsqueda por menos de 5 p de diferencia
local MAX_VISITS = 2
local BATCH_TTL = 6 * 3600

local active = false
local candidates, candScan = {}, nil
local activeCand          -- { cand, id, auctions = { ... }, priced }
local asking, buying
local boughtIDs, deadIDs = {}, {}
local pendingMail = 0     -- piezas compradas que esperan en el buzón (ocuparán un hueco al recogerlas)
local bought, spent, expectedGain = 0, 0, 0
local lastNotice
local mailOpen, mailOpenedAt, mailLoaded, lastFree = false, 0, false, nil

local function clock() return GetTime() end
local function changed() ns.Notify("buy") end

local function wakeSell()
  if not active and not asking and not buying and ns.Sell and ns.Sell.Pump then
    ns.Sell.Pump()
  end
end

local function charBatchTable()
  local db = GreenderDB
  if type(db) ~= "table" then return nil end
  db.chars = type(db.chars) == "table" and db.chars or {}
  local key = ns.CharKey and ns.CharKey()
  if not key then return nil end
  local c = type(db.chars[key]) == "table" and db.chars[key] or {}
  db.chars[key] = c
  return c
end

local function saveBatch()
  local c = charBatchTable()
  if not c then return end
  if pendingMail > 0 or bought > 0 then
    c.deBuy = { pending = pendingMail, bought = bought, spent = spent, profit = expectedGain, time = time() }
  else
    c.deBuy = nil
  end
end

local function loadBatch()
  local c = charBatchTable()
  local s = c and type(c.deBuy) == "table" and c.deBuy or nil
  if s and (tonumber(s.pending) or 0) > 0 and time() - (tonumber(s.time) or 0) <= BATCH_TTL then
    pendingMail = math.max(0, math.floor(tonumber(s.pending) or 0))
    bought = math.max(0, math.floor(tonumber(s.bought) or 0))
    spent = math.max(0, math.floor(tonumber(s.spent) or 0))
    expectedGain = math.floor(tonumber(s.profit) or 0)
  else
    pendingMail, bought, spent, expectedGain = 0, 0, 0, 0
    if c then c.deBuy = nil end
  end
end

local function engine(name, ...)
  local E = ns.Engine
  if type(E) ~= "table" or type(E[name]) ~= "function" then return nil end
  return ns.Try("Engine." .. name, E[name], ...)
end

-- Huecos libres donde sí entra equipo: bolsas 0..NUM_BAG_SLOTS (sin bolsa de componentes 5 ni bolsas de profesión/almas).
function B.FreeSlots()
  local free = 0
  local last = NUM_BAG_SLOTS or 4
  local getFree = C_Container and C_Container.GetContainerNumFreeSlots
  for bag = 0, last do
    local used = false
    if type(getFree) == "function" then
      local ok, n, family = pcall(getFree, bag)
      if ok and type(n) == "number" then
        used = true
        if (ns.SafeNum(family) or 0) == 0 then free = free + math.max(0, math.floor(n)) end
      end
    end
    if not used and C_Container and C_Container.GetContainerNumSlots then
      local ok, slots = pcall(C_Container.GetContainerNumSlots, bag)
      if ok and type(slots) == "number" and slots > 0 then
        local special = false
        if bag > 0 and GetInventoryItemLink and C_Item and C_Item.GetItemInfoInstant then
          local okLink, link = pcall(GetInventoryItemLink, "player", 19 + bag)
          if okLink and type(link) == "string" then
            local _, _, _, _, _, cls, sub = C_Item.GetItemInfoInstant(link)
            special = cls == 11 or (cls == 1 and (tonumber(sub) or 0) ~= 0)
          end
        end
        if not special then
          for slot = 1, slots do
            if not C_Container.GetContainerItemInfo(bag, slot) then free = free + 1 end
          end
        end
      end
    end
  end
  return free
end

function B.PendingMail() return pendingMail end
function B.RemainingSlots() return math.max(0, B.FreeSlots() - pendingMail) end
function B.Notice() return lastNotice end
function B.IsBusy() return asking ~= nil or buying ~= nil end
function B.IsActive() return active end

function B.Stats()
  local free = B.FreeSlots()
  return {
    free = free, pending = pendingMail, remaining = math.max(0, free - pendingMail),
    bought = bought, spent = spent, profit = expectedGain,
  }
end

local function freshScan()
  local st = engine("Status")
  if type(st) == "table" then return st.hasScan and (tonumber(st.scanAge) or (SCAN_FRESH + 1)) <= SCAN_FRESH end
  local scans = GreenderDB and GreenderDB.scans or {}
  local s = scans[#scans]
  return s ~= nil and (time() - (tonumber(s.finished) or tonumber(s.time) or 0)) <= SCAN_FRESH
end

local function currentScanTag()
  local s = engine("Scan")
  if type(s) == "table" and (s.id or s.time) then return tostring(s.id or s.time) end
  local st = engine("Status")
  if type(st) == "table" and st.hasScan then return tostring(st.scanTime or "scan") end
  local scans = GreenderDB and GreenderDB.scans or {}
  local last = scans[#scans]
  return last and tostring(last.id or last.time or "scan") or nil
end

local function buildCandidates(force)
  local tag = currentScanTag()
  if not force and ((tag and candScan == tag) or activeCand ~= nil) and #candidates > 0 then return candidates end
  candScan = tag
  candidates, activeCand = {}, nil
  local de = engine("DisenchantDeals")
  local hasCheck = type(ns.Engine) == "table" and type(ns.Engine.IsDisenchantableGear) == "function"
  for _, r in ipairs(type(de) == "table" and de.rows or {}) do
    local rid = tonumber(r.id)
    local okGear = true
    if rid and hasCheck and C_Item and C_Item.GetItemInfoInstant then
      local _, _, _, iLoc, _, iCls, iSub = C_Item.GetItemInfoInstant(rid)
      if iCls == 2 or iCls == 4 then
        local res = engine("IsDisenchantableGear", rid, {
          classID = iCls, subclassID = iSub, equipLoc = iLoc ~= "" and iLoc or nil,
        })
        okGear = res ~= false
      end
    end
    if okGear and tonumber(r.quality) == 2 and rid and (tonumber(r.sale) or 0) > 0 then
      local sale = tonumber(r.sale)
      local maxBuy = tonumber(r.maxBuy) or tonumber(r.buyTo) or math.floor(sale / 1.15)
      local minPrice = tonumber(r.minPrice) or tonumber(r.buyTo) or maxBuy
      if maxBuy > 0 and sale - minPrice >= MIN_UNIT_PROFIT then
        candidates[#candidates + 1] = {
          id = tonumber(r.id), name = r.name or ("Objeto " .. r.id), quality = 2,
          sale = sale, maxBuy = maxBuy, minPrice = minPrice,
          bestProfit = sale - minPrice, visits = 0, exhausted = false,
        }
      end
    end
  end
  table.sort(candidates, function(a, b)
    if a.bestProfit ~= b.bestProfit then return a.bestProfit > b.bestProfit end
    return a.id < b.id
  end)
  return candidates
end

function B.Candidates()
  if not freshScan() then return {} end
  return buildCandidates(false)
end

-- Siguiente subasta verificada lista para comprar del candidato activo.
function B.Head()
  if not activeCand then return nil end
  local gold = ns.SafeNum(GetMoney()) or 0
  for _, a in ipairs(activeCand.auctions) do
    if not boughtIDs[a.auctionID] and not deadIDs[a.auctionID] and a.price <= gold then
      return a
    end
  end
  return nil
end

function B.Stale()
  return activeCand ~= nil and clock() - (activeCand.priced or 0) > B.FRESH
end

local function bestWaitingCandidate(exclude)
  local gold = ns.SafeNum(GetMoney()) or 0
  local best
  for _, c in ipairs(candidates) do
    if c ~= exclude and not c.exhausted and (c.visits or 0) < MAX_VISITS and c.minPrice <= gold then
      if not best or c.bestProfit > best.bestProfit then best = c end
    end
  end
  return best
end

local function cheapestCandidatePrice()
  local low
  if activeCand then
    for _, a in ipairs(activeCand.auctions) do
      if not boughtIDs[a.auctionID] and not deadIDs[a.auctionID] and (not low or a.price < low) then low = a.price end
    end
  end
  for _, c in ipairs(candidates) do
    if not c.exhausted and (c.visits or 0) < MAX_VISITS and (not low or c.minPrice < low) then low = c.minPrice end
  end
  return low
end

local function cheapestOpenInActive()
  if not activeCand then return nil end
  for _, a in ipairs(activeCand.auctions) do
    if not boughtIDs[a.auctionID] and not deadIDs[a.auctionID] then return a end
  end
  return nil
end

local function shouldSwitch()
  if not activeCand then return true end
  local head = B.Head()
  if not head then
    local open = cheapestOpenInActive()
    if open then
      activeCand.cand.minPrice = open.price
      activeCand.cand.bestProfit = open.profit
    else
      activeCand.cand.exhausted = true
    end
    activeCand = nil
    return true
  end
  local other = bestWaitingCandidate(activeCand.cand)
  if other and head.profit + SWITCH_SLACK < other.bestProfit then
    activeCand.cand.bestProfit = head.profit
    activeCand.cand.minPrice = head.price
    activeCand = nil
    return true
  end
  return false
end

local function sortByBuyout()
  local order = Enum and Enum.AuctionHouseSortOrder and Enum.AuctionHouseSortOrder.Buyout or 4
  return { { sortOrder = order, reverseSort = false } }
end

local pump, send

local function answer(cand, list, overLimit)
  asking = nil
  if cand then
    if list and #list > 0 then
      cand.bestProfit = list[1].profit
      cand.minPrice = list[1].price
      activeCand = { cand = cand, id = cand.id, auctions = list, priced = clock() }
    else
      if list ~= nil then cand.exhausted = true end
      if activeCand and activeCand.id == cand.id then activeCand = nil end
    end
  end
  pump()
  wakeSell()
  changed()
end

local function queueSearch(a)
  a.turn = (a.turn or 0) + 1
  local turn = a.turn
  ns.After(ASK_TIMEOUT * 3, "buy-stuck", function()
    if asking == a and a.turn == turn and a.done ~= turn then answer(a.cand, nil) end
  end)
  ns.WhenThrottleReady("buy-ask", function()
    if asking ~= a or a.turn ~= turn then return end
    a.done = turn
    send(a)
  end)
end

local function retrySearch(a)
  a.tries = a.tries + 1
  if not active or not ns.ahOpen or a.tries >= ASK_TRIES then return answer(a.cand, nil) end
  queueSearch(a)
end

send = function(a)
  a.sent = clock()
  local id = a.id
  if C_Item and C_Item.RequestLoadItemDataByID then C_Item.RequestLoadItemDataByID(id) end
  local key = { itemID = id, itemLevel = 0, itemSuffix = 0, battlePetSpeciesID = 0 }
  if C_AuctionHouse.GetItemKeyInfo then C_AuctionHouse.GetItemKeyInfo(key) end
  ns.After(ASK_TIMEOUT, "buy-timeout-ask", function()
    if asking == a and clock() - a.sent >= ASK_TIMEOUT - 0.1 then retrySearch(a) end
  end)
  if C_AuctionHouse.SendSellSearchQuery then
    C_AuctionHouse.SendSellSearchQuery(key, sortByBuyout(), true)
  else
    C_AuctionHouse.SendSearchQuery(C_AuctionHouse.MakeItemKey(id), sortByBuyout(), true)
  end
end

pump = function()
  if not active or asking or buying or not ns.ahOpen or (ns.IsBusy and ns.IsBusy()) then return end
  if ns.Sell and ns.Sell.IsBusy and ns.Sell.IsBusy() then return end
  if not engine("CanDisenchant") or not freshScan() then return end
  if B.RemainingSlots() <= 0 then return end
  buildCandidates(false)
  if not shouldSwitch() then return end
  local nextCand = bestWaitingCandidate(nil)
  if not nextCand then return end
  nextCand.visits = (nextCand.visits or 0) + 1
  asking = { cand = nextCand, id = nextCand.id, tries = 0, pages = 0 }
  queueSearch(asking)
end
B.Pump = function() pump() end

local function loaded(itemKey, count, full)
  if C_AuctionHouse.HasSearchResults and not C_AuctionHouse.HasSearchResults(itemKey) then return false end
  return full or count > 0
end

local function readMatchingAuctions(itemKey, cand)
  local list, sawOver = {}, false
  for i = 1, C_AuctionHouse.GetNumItemSearchResults(itemKey) or 0 do
    local r = C_AuctionHouse.GetItemSearchResultInfo(itemKey, i)
    if r then
      local price = ns.SafeNum(r.buyoutAmount)
      local id = r.auctionID
      if price and price > 0 then
        if price > cand.maxBuy or cand.sale - price < MIN_UNIT_PROFIT then
          sawOver = true
        elseif id and not boughtIDs[id] and not deadIDs[id] and not r.containsOwnerItem and not r.containsAccountItem then
          local full = type(r.itemLink) == "string" and r.itemLink:match("|h%[(.-)%]|h")
          list[#list + 1] = {
            auctionID = id, id = cand.id, name = (full and full ~= "") and full or cand.name,
            quality = 2, price = price, expected = cand.sale, profit = cand.sale - price,
          }
        end
      end
    end
  end
  table.sort(list, function(a, b)
    if a.price ~= b.price then return a.price < b.price end
    return (tonumber(a.auctionID) or 0) < (tonumber(b.auctionID) or 0)
  end)
  return list, sawOver
end

local function onItem(itemKey)
  if type(itemKey) ~= "table" or not itemKey.itemID then return end
  if asking and asking.sent and itemKey.itemID == asking.id then
    local full = not C_AuctionHouse.HasFullItemSearchResults or C_AuctionHouse.HasFullItemSearchResults(itemKey)
    local count = C_AuctionHouse.GetNumItemSearchResults(itemKey) or 0
    if not loaded(itemKey, count, full) then return retrySearch(asking) end
    local list, sawOver = readMatchingAuctions(itemKey, asking.cand)
    if #list == 0 and not sawOver and not full and asking.pages < MAX_PAGES and C_AuctionHouse.RequestMoreItemSearchResults then
      asking.pages = asking.pages + 1
      asking.sent = clock()
      local a, page = asking, asking.pages
      ns.WhenThrottleReady("buy-more", function()
        if asking == a then C_AuctionHouse.RequestMoreItemSearchResults(itemKey) end
      end)
      ns.After(ASK_TIMEOUT, "buy-more-timeout", function()
        if asking == a and a.pages == page then answer(a.cand, {}) end
      end)
      return
    end
    return answer(asking.cand, list, sawOver)
  end
  -- Si el servidor refresca la lista tras una compra del mismo objeto, actualiza las subastas que quedan;
  -- si otra búsqueda pisó la única caché activa de ItemSearchResults en C++, invalidamos activeCand para releerlo.
  if not asking and activeCand then
    if itemKey.itemID == activeCand.id then
      local list = readMatchingAuctions(itemKey, activeCand.cand)
      activeCand.auctions = list
      activeCand.priced = clock()
      if not buying then
        pump()
        changed()
      end
    else
      activeCand.cand.visits = math.max(0, (activeCand.cand.visits or 1) - 1)
      activeCand = nil
      if active and not buying then pump() end
      changed()
    end
  end
end

ns.On("ITEM_SEARCH_RESULTS_UPDATED", "buy", onItem)
ns.On("ITEM_SEARCH_RESULTS_ADDED", "buy", onItem)

function B.RefreshLive()
  if activeCand then
    activeCand.cand.visits = math.max(0, (activeCand.cand.visits or 1) - 1)
    activeCand = nil
  end
  pump()
  changed()
end

function B.ResetBatch()
  pendingMail, bought, spent, expectedGain = 0, 0, 0, 0
  lastNotice = nil
  saveBatch()
  buildCandidates(true)
  pump()
  changed()
end

function B.SetActive(on)
  local was = active
  active = on and true or false
  if active then
    if not was then lastNotice = nil end
    buildCandidates(false)
    pump()
  else
    if asking and asking.cand then
      asking.cand.visits = math.max(0, (asking.cand.visits or 1) - 1)
    end
    asking = nil
    if activeCand and activeCand.cand then
      activeCand.cand.visits = math.max(0, (activeCand.cand.visits or 1) - 1)
    end
    activeCand = nil
    wakeSell()
  end
end

-- Motivo por el que no se puede pulsar Comprar ahora, o nil si está listo:
-- noenchant | stale | nobags | full | closed | scan | buying | asking | money | empty
function B.Blocked()
  if not engine("CanDisenchant") then return "noenchant" end
  if not freshScan() then return "stale" end
  if B.RemainingSlots() <= 0 then
    return (B.FreeSlots() == 0 and pendingMail == 0) and "nobags" or "full"
  end
  if not ns.ahOpen then return "closed" end
  if ns.IsBusy and ns.IsBusy() then return "scan" end
  if buying then return "buying" end
  buildCandidates(false)
  if #candidates == 0 then return "empty" end
  local head = B.Head()
  if asking or (not head and bestWaitingCandidate(nil) ~= nil) then return "asking" end
  if not head then
    local low = cheapestCandidatePrice()
    if low and (ns.SafeNum(GetMoney()) or 0) < low then return "money" end
    return "empty"
  end
  return nil
end

local function finishBuy(ok, notice)
  local b = buying
  if not b then return end
  buying = nil
  if ok then
    boughtIDs[b.auctionID] = true
    pendingMail = pendingMail + 1
    bought = bought + 1
    spent = spent + b.price
    expectedGain = expectedGain + b.profit
    lastNotice = nil
    if activeCand and activeCand.cand and activeCand.id == b.id then
      activeCand.cand.visits = 0
    end
    saveBatch()
    ns.Log("buy id=%d auction=%s price=%d", b.id, tostring(b.auctionID), b.price)
  else
    deadIDs[b.auctionID] = true
    lastNotice = notice
  end
  if activeCand and activeCand.id == b.id then
    local keep = {}
    for _, a in ipairs(activeCand.auctions) do
      if not boughtIDs[a.auctionID] and not deadIDs[a.auctionID] then keep[#keep + 1] = a end
    end
    activeCand.auctions = keep
  end
  pump()
  wakeSell()
  changed()
end

-- Solo desde el clic del botón «Comprar»: el cliente exige un evento de hardware por cada compra.
function B.Buy()
  if B.Blocked() then return false end
  if B.Stale() then
    B.RefreshLive()
    return false
  end
  local head = B.Head()
  if not head then return false end
  local moneyBefore = ns.SafeNum(GetMoney()) or 0
  if moneyBefore < head.price then return false end
  local b = {
    auctionID = head.auctionID, id = head.id, name = head.name,
    price = head.price, expected = head.expected, profit = head.profit,
    moneyBefore = moneyBefore, sent = clock(),
  }
  buying = b
  lastNotice = nil
  local ok, err = pcall(C_AuctionHouse.PlaceBid, head.auctionID, head.price)
  if not ok then
    ns.RecordError("Buy.PlaceBid", err)
    finishBuy(false, "El juego no ha dejado comprar esa pieza.")
    return false
  end
  ns.After(BUY_TIMEOUT, "buy-bid-timeout", function()
    if buying ~= b then return end
    local nowMoney = ns.SafeNum(GetMoney()) or b.moneyBefore
    if nowMoney <= b.moneyBefore - b.price then
      finishBuy(true)
    else
      finishBuy(false, "Sin confirmar; paso a la siguiente.")
    end
  end)
  changed()
  return true
end

ns.On("PLAYER_MONEY", "buy", function()
  local b = buying
  if not b then return end
  local nowMoney = ns.SafeNum(GetMoney())
  if nowMoney and nowMoney <= b.moneyBefore - b.price then finishBuy(true) end
end)

ns.On("AUCTION_HOUSE_SHOW_ERROR", "buy", function(code)
  local b = buying
  if not b then return end
  code = ns.SafeNum(code)
  local msg = code == 0 and "Te falta oro para esa pieza."
    or "Ya la compraron; lista la siguiente."
  ns.After(ERROR_WAIT, "buy-error", function()
    if buying ~= b then return end
    local nowMoney = ns.SafeNum(GetMoney()) or b.moneyBefore
    if nowMoney <= b.moneyBefore - b.price then finishBuy(true) else finishBuy(false, msg) end
  end)
end)

ns.On("AUCTION_HOUSE_THROTTLED_SYSTEM_READY", "buy", function()
  if active and not asking and not buying then pump() end
  if active then changed() end
end)

local function hasInboxAPI()
  return type(GetInboxNumItems) == "function" and type(GetInboxInvoiceInfo) == "function"
      and type(GetInboxHeaderInfo) == "function"
end

-- Al recoger las compras en el buzón van ocupando los huecos libres: descontamos con una sola fuente de verdad.
local function syncInboxBuyerItems()
  if not hasInboxAPI() then return end
  local rawN, rawTotal = GetInboxNumItems()
  local n = ns.SafeNum(rawN) or 0
  local total = math.max(n, ns.SafeNum(rawTotal) or n)
  -- Ignora el primer evento con la caché del buzón aún vacía justo al abrirlo.
  if not mailLoaded and total == 0 and pendingMail > 0 and clock() - (mailOpenedAt or 0) < 1.5 then
    return
  end
  mailLoaded = true
  local buyerItems = 0
  for i = 1, n do
    local okHead, _, _, _, _, _, _, _, hasItem = pcall(GetInboxHeaderInfo, i)
    local okInv, kind = pcall(GetInboxInvoiceInfo, i)
    local count = okHead and ns.SafeNum(hasItem) or (okHead and hasItem and 1 or 0)
    if count > 0 and (not okInv or kind == nil or ns.SafeStr(kind) == "buyer") then
      buyerItems = buyerItems + count
    end
  end
  local upperBuyer = buyerItems + math.max(0, total - n)
  if upperBuyer < pendingMail then
    pendingMail = upperBuyer
    if pendingMail == 0 and not ns.ahOpen then bought, spent, expectedGain = 0, 0, 0 end
    saveBatch()
    changed()
  end
end

ns.On("MAIL_SHOW", "buy", function()
  mailOpen = true
  mailOpenedAt = clock()
  mailLoaded = false
  lastFree = B.FreeSlots()
end)

ns.On("MAIL_INBOX_UPDATE", "buy", function()
  if mailOpen then syncInboxBuyerItems() end
end)

ns.On("MAIL_CLOSED", "buy", function()
  mailOpen = false
  mailLoaded = false
  lastFree = nil
  if pendingMail == 0 then
    bought, spent, expectedGain = 0, 0, 0
    saveBatch()
  end
  changed()
end)

ns.On("BAG_UPDATE_DELAYED", "buy", function()
  local nowFree = B.FreeSlots()
  if mailOpen and lastFree and not hasInboxAPI() then
    if nowFree < lastFree then
      pendingMail = math.max(0, pendingMail - (lastFree - nowFree))
      saveBatch()
    end
    lastFree = nowFree
  end
  if pendingMail == 0 and nowFree > 0 and bought > 0 and not ns.ahOpen then
    -- Ya recogió y desencantó: lote limpio para la siguiente tanda.
    bought, spent, expectedGain = 0, 0, 0
    saveBatch()
  end
  if active then
    pump()
    changed()
  end
end)

ns.Listen("db-ready", "buy", loadBatch)
ns.On("PLAYER_ENTERING_WORLD", "buy", loadBatch)

ns.Listen("ah", "buy", function(open)
  asking = nil
  if open then
    wipe(deadIDs)
    if active then
      buildCandidates(true)
      pump()
      changed()
    end
    return
  end
  if buying then
    local nowMoney = ns.SafeNum(GetMoney()) or buying.moneyBefore
    if nowMoney <= buying.moneyBefore - buying.price then finishBuy(true) else buying = nil end
  end
  activeCand = nil
  changed()
end)

ns.Listen("scan-start", "buy", function()
  asking, activeCand = nil, nil
  changed()
end)
ns.Listen("scan-finished", "buy", function()
  candScan = nil
  wipe(boughtIDs)
  wipe(deadIDs)
  if active then
    buildCandidates(true)
    pump()
    changed()
  end
end)
ns.Listen("scan-failed", "buy", function()
  if active then
    pump()
    changed()
  end
end)
