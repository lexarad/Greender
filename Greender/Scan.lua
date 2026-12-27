local ADDON, ns = ...

local REPLICATE_COOLDOWN = 15 * 60
local REPLICATE_TIMEOUT = 90
local BATCH = 300
local LADDER_STEPS = 10
local RETRY_ROUNDS = 3
local BROWSE_STALL = 12
local DEEP_TIMEOUT = 6

ns.ahOpen = false
local current -- operación en curso: { kind = "replicate" | "browse" | "deep", scan = ... }

local function status(text, fraction)
  ns.Notify("scan-progress", text, fraction)
end

local function int(n)
  if ns.UI and ns.UI.Int then return ns.UI.Int(n) end
  return tostring(math.floor(tonumber(n) or 0))
end

function ns.ReplicateWait()
  local last = GreenderDB.meta.lastReplicate or 0
  return math.max(0, REPLICATE_COOLDOWN - (time() - last))
end

-- Último escaneo completo propio si aún corre la espera del servidor: repetir ahora solo podría
-- hacer el rápido, que es peor. Devuelve el escaneo y los segundos que faltan.
function ns.FreshFullScan()
  local wait = ns.ReplicateWait()
  if wait <= 0 then return nil end
  local last = GreenderDB.meta.lastReplicate or 0
  local scans = GreenderDB.scans or {}
  for i = #scans, 1, -1 do
    local s = scans[i]
    if s.mode == "replicate" then
      if (s.time or 0) >= last and s.finished and not s.partial then return s, wait end
      return nil
    end
  end
  return nil
end

-- Tope de lo que tarda la búsqueda de precios exactos de n objetos (cada uno espera como mucho DEEP_TIMEOUT).
function ns.DeepMaxMinutes(n)
  return math.max(1, math.ceil((n or 0) * DEEP_TIMEOUT / 60))
end

function ns.IsBusy()
  return current ~= nil
end

function ns.BusyKind()
  return current and current.kind or nil
end

local function newScan(mode)
  local _, name, realm = ns.CharKey()
  local faction = UnitFactionGroup("player") or "?"
  return {
    id = time() .. "-" .. faction, time = time(), mode = mode, realm = realm, faction = faction, char = name,
    total = 0, incomplete = 0, items = {}, _agg = {}, _links = {},
  }
end

local function addAuction(s, itemID, link, count, buyout, isMine, name, quality)
  local suffix = ns.SuffixFromLink(link)
  local key = ns.ItemKey(itemID, suffix)
  local a = s._agg[key]
  if not a then
    a = { id = itemID, suffix = suffix, n = 0, units = 0, mine = 0, bidOnly = 0, prices = {}, name = name, quality = quality }
    s._agg[key] = a
    if link then s._links[key] = link end
  end
  count = math.max(1, count or 1)
  a.n = a.n + 1
  a.units = a.units + count
  if isMine then a.mine = a.mine + 1 end
  if not buyout or buyout <= 0 then
    a.bidOnly = a.bidOnly + 1
    return
  end
  local unit = math.floor(buyout / count)
  a.prices[unit] = (a.prices[unit] or 0) + count
  if not a.min or unit < a.min then a.min = unit end
end

local function ladderFrom(prices)
  local keys = {}
  for price in pairs(prices) do keys[#keys + 1] = price end
  table.sort(keys)
  local ladder = {}
  for i = 1, math.min(LADDER_STEPS, #keys) do
    ladder[i] = { keys[i], prices[keys[i]] }
  end
  return ladder
end

local function fillStatic(item, link)
  local s = ns.ItemStatic(link, item.id)
  if s.name then
    item.name = s.name
    item.quality = s.quality or item.quality
    item.ilvl, item.reqLevel, item.maxStack = s.ilvl, s.reqLevel, s.maxStack
    item.equipLoc, item.vendor = s.equipLoc, s.vendor
    item.classID, item.subclassID = s.classID, s.subclassID
    return true
  end
  if C_Item.GetItemInfoInstant then
    local _, _, _, equipLoc, _, classID, subclassID = C_Item.GetItemInfoInstant(item.id)
    item.equipLoc, item.classID, item.subclassID = equipLoc, classID, subclassID
  end
  return false
end

local function trimOldScans()
  local scans = GreenderDB.scans
  while #scans > ns.MAX_SCANS do table.remove(scans, 1) end
  -- Solo el más nuevo conserva la escalera: los viejos ya están en el histórico del analizador.
  for i = 1, #scans - 1 do
    for _, item in pairs(scans[i].items or {}) do item.ladder = nil end
  end
end

local function finishScan(s, extra)
  local pending = {}
  local count = 0
  local ids = {}
  for key, a in pairs(s._agg) do
    local item = {
      id = a.id, suffix = a.suffix, name = a.name, quality = a.quality, n = a.n, units = a.units,
      min = a.min, mine = a.mine, bidOnly = a.bidOnly,
    }
    if a.prices then item.ladder = ladderFrom(a.prices) end
    s.items[key] = item
    if not ids[a.id] then
      ids[a.id] = true
      count = count + 1
    end
    if not fillStatic(item, s._links[key]) then
      pending[#pending + 1] = key
      if C_Item.RequestLoadItemDataByID then C_Item.RequestLoadItemDataByID(a.id) end
    end
  end
  s.itemCount = count

  local tries = 0
  local function done()
    s.missingStatic = #pending
    s._agg, s._links = nil, nil
    s.finished = time()
    s.duration = s.finished - s.time
    GreenderDB.scans[#GreenderDB.scans + 1] = s
    trimOldScans()
    current = nil
    ns.Log("scan done mode=%s total=%d items=%d incomplete=%d", s.mode, s.total, s.itemCount, s.incomplete)
    ns.SnapshotCharacter("scan")
    status(string.format("Hecho: %s objetos.", int(s.itemCount)), 1)
    if ns.History then ns.Try("History.Record", ns.History.Record, s) end
    ns.Notify("scan-done", s)
    if extra then
      extra(s)
    else
      ns.Print("escaneo terminado: %d objetos. Abre Greender para ver cómo ganar.", s.itemCount)
      ns.Notify("scan-finished", s)
    end
  end

  local function retry()
    tries = tries + 1
    local still = {}
    for _, key in ipairs(pending) do
      if not fillStatic(s.items[key], s._links[key]) then still[#still + 1] = key end
    end
    pending = still
    if #pending > 0 and tries < 4 then
      ns.After(1.5, "scan-static", retry)
    else
      done()
    end
  end

  if #pending > 0 then
    status("Cargando datos de objetos…", 0.97)
    ns.After(1.5, "scan-static", retry)
  else
    done()
  end
end

-- Escaneo completo ------------------------------------------------------------

local function readReplicate(s, idx, playerName, force)
  local info = { C_AuctionHouse.GetReplicateItemInfo(idx) }
  local itemID = info[17]
  if not itemID then
    s.incomplete = s.incomplete + 1
    return true
  end
  if C_Item.DoesItemExistByID and not C_Item.DoesItemExistByID(itemID) then
    s.incomplete = s.incomplete + 1
    return true
  end
  local hasAll = info[18]
  if not hasAll and not force then return false end
  local link = C_AuctionHouse.GetReplicateItemLink(idx)
  if not hasAll then s.incomplete = s.incomplete + 1 end
  local owner = ns.SafeStr(info[14])
  addAuction(s, itemID, link, info[3], info[10], owner ~= nil and owner == playerName, info[1], info[4])
  return true
end

local function replicateRetry(s, indices, round)
  local itemIDs = {}
  for _, idx in ipairs(indices) do
    local itemID = select(17, C_AuctionHouse.GetReplicateItemInfo(idx))
    if itemID then itemIDs[itemID] = true end
  end
  for itemID in pairs(itemIDs) do
    if C_Item.RequestLoadItemDataByID then C_Item.RequestLoadItemDataByID(itemID) end
  end
  ns.After(1.5, "scan-retry", function()
    local playerName = UnitName("player")
    local still = {}
    local last = round >= RETRY_ROUNDS
    for _, idx in ipairs(indices) do
      if not readReplicate(s, idx, playerName, last) then still[#still + 1] = idx end
    end
    if #still > 0 and not last then
      status(string.format("Reintentando %s subastas sin datos…", int(#still)), 0.95)
      replicateRetry(s, still, round + 1)
    else
      finishScan(s)
    end
  end)
end

local function processReplicate(s)
  local total = C_AuctionHouse.GetNumReplicateItems() or 0
  s.total = total
  ns.Log("replicate list n=%d", total)
  if total == 0 then
    finishScan(s)
    return
  end
  local playerName = UnitName("player")
  local retry = {}
  local i = 0
  local function step()
    local stop = math.min(i + BATCH, total)
    for idx = i, stop - 1 do
      if not readReplicate(s, idx, playerName, false) then retry[#retry + 1] = idx end
    end
    i = stop
    status(string.format("%s de %s subastas", int(i), int(total)), 0.1 + 0.85 * i / total)
    if i < total then
      ns.After(0, "scan-replicate", step)
    elseif #retry > 0 then
      replicateRetry(s, retry, 1)
    else
      finishScan(s)
    end
  end
  step()
end

function ns.StartReplicate()
  if not ns.ahOpen then return ns.Print("abre primero la casa de subastas.") end
  if current then return ns.Print("ya hay un escaneo en marcha.") end
  if not ns.HasAPI("C_AuctionHouse.ReplicateItems") then
    return ns.StartBrowse(true)
  end
  local wait = ns.ReplicateWait()
  if wait > 0 then
    return ns.StartBrowse(true)
  end
  local s = newScan("replicate")
  current = { kind = "replicate", scan = s, waiting = true }
  local ok = ns.On("REPLICATE_ITEM_LIST_UPDATE", "scan", function()
    ns.Off("REPLICATE_ITEM_LIST_UPDATE", "scan")
    if not current or current.scan ~= s then return end
    current.waiting = false
    processReplicate(s)
  end)
  if not ok then
    current = nil
    ns.RecordError("StartReplicate", "no se pudo registrar REPLICATE_ITEM_LIST_UPDATE")
    return ns.StartBrowse(true)
  end
  GreenderDB.meta.lastReplicate = time()
  ns.Log("replicate start")
  ns.Notify("scan-start", "replicate")
  -- El servidor tarda en contestar y no da avance: sin los segundos corriendo parece colgado.
  local started = time()
  local function waitingTick()
    if not (current and current.scan == s and current.waiting) then return end
    local sec = time() - started
    status(string.format("Tarda cerca de un minuto. Van %d s.", sec), 0.02 + 0.08 * math.min(1, sec / 60))
    ns.After(1, "replicate-wait", waitingTick)
  end
  waitingTick()
  C_AuctionHouse.ReplicateItems()
  ns.After(REPLICATE_TIMEOUT, "replicate-timeout", function()
    if current and current.scan == s and current.waiting then
      ns.Off("REPLICATE_ITEM_LIST_UPDATE", "scan")
      current = nil
      ns.RecordError("StartReplicate", "el servidor no devolvió la lista completa en " .. REPLICATE_TIMEOUT .. " s")
      GreenderDB.diag.replicateTimeout = time()
      status("El servidor no respondió a tiempo.", 0)
      ns.Notify("scan-failed", "timeout")
    end
  end)
end

-- Escaneo rápido (navegación) -----------------------------------------------

local throttleWaiters = {}

local function whenThrottleReady(where, fn)
  if not C_AuctionHouse.IsThrottledMessageSystemReady or C_AuctionHouse.IsThrottledMessageSystemReady() then
    return ns.Try(where, fn)
  end
  throttleWaiters[#throttleWaiters + 1] = { where = where, fn = fn }
  ns.On("AUCTION_HOUSE_THROTTLED_SYSTEM_READY", "scan", function()
    local list = throttleWaiters
    throttleWaiters = {}
    ns.Off("AUCTION_HOUSE_THROTTLED_SYSTEM_READY", "scan")
    for _, w in ipairs(list) do ns.Try(w.where, w.fn) end
  end)
end

ns.WhenThrottleReady = whenThrottleReady

local function addBrowseResults(s, results)
  for _, r in ipairs(results or {}) do
    local key = r.itemKey
    local qty = ns.SafeNum(r.totalQuantity) or 0
    if key and key.itemID and qty > 0 then
      local suffix = key.itemSuffix or 0
      local k = ns.ItemKey(key.itemID, suffix)
      if not s._agg[k] then s.total = s.total + 1 end
      s._agg[k] = {
        id = key.itemID, suffix = suffix, units = qty, min = ns.SafeNum(r.minPrice),
        mine = r.containsOwnerItem and 1 or 0, bidOnly = 0, ilvlKey = key.itemLevel,
      }
    end
  end
end

local function stopBrowseEvents()
  ns.Off("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED", "scan")
  ns.Off("AUCTION_HOUSE_BROWSE_RESULTS_ADDED", "scan")
end

function ns.StartBrowse(thenDeep)
  if not ns.ahOpen then return ns.Print("abre primero la casa de subastas.") end
  if current then return ns.Print("ya hay un escaneo en marcha.") end
  local s = newScan("browse")
  current = { kind = "browse", scan = s, lastEvent = GetTime() }
  local op = current

  local function complete()
    if current ~= op then return end
    stopBrowseEvents()
    finishScan(s, thenDeep and #(ns.WATCHLIST or {}) > 0 and function(scan)
      ns.StartDeep(scan)
    end or nil)
  end

  local function nextStep()
    op.lastEvent = GetTime()
    status(string.format("Escaneo rápido: %s objetos leídos", int(s.total)), math.min(0.9, 0.1 + s.total / 8000))
    if C_AuctionHouse.HasFullBrowseResults() then
      complete()
    else
      whenThrottleReady("browse-more", function()
        if current == op then C_AuctionHouse.RequestMoreBrowseResults() end
      end)
    end
  end

  ns.On("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED", "scan", function()
    if current ~= op then return end
    s._agg, s.total = {}, 0
    addBrowseResults(s, C_AuctionHouse.GetBrowseResults())
    nextStep()
  end)
  ns.On("AUCTION_HOUSE_BROWSE_RESULTS_ADDED", "scan", function(added)
    if current ~= op then return end
    addBrowseResults(s, added)
    nextStep()
  end)

  local function watchdog()
    if current ~= op then return end
    if GetTime() - op.lastEvent > BROWSE_STALL then
      op.stalls = (op.stalls or 0) + 1
      if op.stalls > 3 then
        s.partial = true
        ns.RecordError("StartBrowse", "la navegación se detuvo con " .. s.total .. " objetos")
        complete()
        return
      end
      op.lastEvent = GetTime()
      whenThrottleReady("browse-stall", function()
        if current == op then C_AuctionHouse.RequestMoreBrowseResults() end
      end)
    end
    ns.After(2, "browse-watchdog", watchdog)
  end

  ns.Log("browse start")
  status("Mirando la subasta…", 0.05)
  ns.Notify("scan-start", "browse")
  whenThrottleReady("browse-start", function()
    C_AuctionHouse.SendBrowseQuery({ searchString = "", sorts = {}, filters = {}, itemClassFilters = {} })
  end)
  ns.After(2, "browse-watchdog", watchdog)
end

-- Escalera exacta de los objetos vigilados -----------------------------------

local function priceSorts()
  if Enum and Enum.AuctionHouseSortOrder then
    return { { sortOrder = Enum.AuctionHouseSortOrder.Price, reverseSort = false } }
  end
  return {}
end

local function readCommodityLadder(itemID)
  local prices = {}
  local n = C_AuctionHouse.GetNumCommoditySearchResults(itemID) or 0
  local units = 0
  for i = 1, n do
    local r = C_AuctionHouse.GetCommoditySearchResultInfo(itemID, i)
    if r and r.unitPrice and r.quantity then
      prices[r.unitPrice] = (prices[r.unitPrice] or 0) + r.quantity
      units = units + r.quantity
    end
  end
  local full = C_AuctionHouse.HasFullCommoditySearchResults and C_AuctionHouse.HasFullCommoditySearchResults(itemID)
  return prices, units, n, full
end

local function readItemLadder(itemKey)
  local prices = {}
  local n = C_AuctionHouse.GetNumItemSearchResults(itemKey) or 0
  local units = 0
  for i = 1, n do
    local r = C_AuctionHouse.GetItemSearchResultInfo(itemKey, i)
    if r and r.buyoutAmount and r.buyoutAmount > 0 then
      local q = math.max(1, r.quantity or 1)
      local unit = math.floor(r.buyoutAmount / q)
      prices[unit] = (prices[unit] or 0) + q
      units = units + q
    end
  end
  local full = C_AuctionHouse.HasFullItemSearchResults and C_AuctionHouse.HasFullItemSearchResults(itemKey)
  return prices, units, n, full
end

function ns.StartDeep(scan)
  if not ns.ahOpen then return ns.Print("abre primero la casa de subastas.") end
  if current then return ns.Print("ya hay un escaneo en marcha.") end
  scan = scan or GreenderDB.scans[#GreenderDB.scans]
  if not scan then return ns.Print("primero haz un escaneo.") end
  local list = ns.WATCHLIST or {}
  if #list == 0 then return ns.Print("la lista de vigilados está vacía.") end
  ns.Notify("scan-start", "deep")
  scan.deep = scan.deep or {}
  current = { kind = "deep" }
  local op = current
  local index, got = 0, 0
  local priced = {}

  local function finish()
    ns.Off("COMMODITY_SEARCH_RESULTS_UPDATED", "deep")
    ns.Off("ITEM_SEARCH_RESULTS_UPDATED", "deep")
    if current == op then current = nil end
    ns.Log("deep done %d/%d", got, #list)
    status(string.format("Hecho: precios exactos de %s de %s objetos.", int(got), int(#list)), 1)
    ns.Print("escaneo terminado. Abre Greender para ver cómo ganar.")
    if ns.History then ns.Try("History.Record", ns.History.Record, scan, priced, time()) end
    if ns.Engine and ns.Engine.Invalidate then ns.Try("Engine.Invalidate", ns.Engine.Invalidate) end
    ns.Notify("scan-finished", scan)
  end

  local nextItem

  local function store(itemID, prices, units, n, full)
    local key = tostring(itemID)
    local ladder = ladderFrom(prices)
    scan.deep[key] = { time = time(), ladder = ladder, units = units, rows = n, full = full and true or false }
    local item = scan.items[key]
    if item and (scan.mode == "browse" or not item.ladder) then item.ladder = ladder end
    if #ladder > 0 then
      got = got + 1
      priced[#priced + 1] = key
    end
  end

  local waitingFor
  ns.On("COMMODITY_SEARCH_RESULTS_UPDATED", "deep", function(itemID)
    if current ~= op or itemID ~= waitingFor then return end
    waitingFor = nil
    store(itemID, readCommodityLadder(itemID))
    nextItem()
  end)
  ns.On("ITEM_SEARCH_RESULTS_UPDATED", "deep", function(itemKey)
    if current ~= op or not itemKey or itemKey.itemID ~= waitingFor then return end
    waitingFor = nil
    store(itemKey.itemID, readItemLadder(itemKey))
    nextItem()
  end)

  nextItem = function()
    if current ~= op then return end
    index = index + 1
    if index > #list or not ns.ahOpen then return finish() end
    local itemID = list[index]
    status(string.format("Precios exactos de tus objetos: %s de %s", int(index), int(#list)), index / #list)
    whenThrottleReady("deep-query", function()
      if current ~= op then return end
      waitingFor = itemID
      C_AuctionHouse.SendSearchQuery(C_AuctionHouse.MakeItemKey(itemID), priceSorts(), false)
      local asked = index
      ns.After(DEEP_TIMEOUT, "deep-timeout", function()
        if current == op and index == asked and waitingFor == itemID then
          waitingFor = nil
          scan.deep[tostring(itemID)] = { time = time(), ladder = {}, units = 0, rows = 0, empty = true }
          nextItem()
        end
      end)
    end)
  end

  ns.Log("deep start n=%d", #list)
  nextItem()
end

-- Eventos de la subasta ------------------------------------------------------

ns.On("AUCTION_HOUSE_SHOW", "scan", function()
  ns.ahOpen = true
  if GreenderDB.diag then GreenderDB.diag.ahOpen = ns.DiagAuctionHouse() end
  ns.Notify("ah", true)
end)

ns.On("AUCTION_HOUSE_CLOSED", "scan", function()
  ns.ahOpen = false
  if current and current.kind ~= "replicate" then
    local op = current
    current = nil
    stopBrowseEvents()
    ns.Off("COMMODITY_SEARCH_RESULTS_UPDATED", "deep")
    ns.Off("ITEM_SEARCH_RESULTS_UPDATED", "deep")
    if op.kind == "browse" and op.scan then
      op.scan.partial = true
      ns.Print("cerraste la subasta: guardo lo que llevaba del escaneo.")
      finishScan(op.scan)
    else
      ns.Notify("scan-failed", "closed")
    end
  end
  ns.Notify("ah", false)
end)

function ns.StartBest()
  if ns.FreshFullScan() then return false end
  if ns.HasAPI("C_AuctionHouse.ReplicateItems") and ns.ReplicateWait() == 0 then
    ns.StartReplicate()
  else
    ns.StartBrowse(true)
  end
end

-- Los comandos /gr escanear, rapido y vigilados se registran en UI\Commands.lua.
