local ADDON, ns = ...

-- Apunta lo que vende cada mercader al abrir su ventana (precio, unidades por compra y existencias) para que Suaper
-- use precios de tienda vistos en el juego. Solo lee la ventana: nunca compra ni vende.

local M = {}
ns.Merchant = M

local MAX_MERCHANTS = 400

local current -- { npc, items, changed } mientras la ventana del mercader está abierta

-- name, price, quantity, numAvailable, extended: primero la API moderna (tabla) y si no, la clásica.
local function itemInfo(i)
  if type(C_MerchantFrame) == "table" and type(C_MerchantFrame.GetItemInfo) == "function" then
    local ok, info = pcall(C_MerchantFrame.GetItemInfo, i)
    if ok and type(info) == "table" then
      return info.name, ns.SafeNum(info.price), ns.SafeNum(info.stackCount), ns.SafeNum(info.numAvailable),
             info.hasExtendedCost == true
    end
  end
  if type(GetMerchantItemInfo) == "function" then
    local ok, name, _, price, quantity, numAvailable, _, _, extended = pcall(GetMerchantItemInfo, i)
    if ok then
      return name, ns.SafeNum(price), ns.SafeNum(quantity), ns.SafeNum(numAvailable), extended == true
    end
  end
  return nil
end

local function itemID(i)
  if type(GetMerchantItemID) == "function" then
    local ok, id = pcall(GetMerchantItemID, i)
    if ok and ns.SafeNum(id) and id > 0 then return id end
  end
  if type(GetMerchantItemLink) == "function" then
    local ok, link = pcall(GetMerchantItemLink, i)
    if ok then return ns.ItemIDFromLink(link) end
  end
  return nil
end

-- Mapa y posición (0-100, con un decimal) del jugador, que está junto al mercader.
local function position()
  if type(C_Map) ~= "table" or type(C_Map.GetBestMapForUnit) ~= "function" then return nil end
  local mapID = ns.SafeNum(C_Map.GetBestMapForUnit("player"))
  if not mapID then return nil end
  local x, y
  if type(C_Map.GetPlayerMapPosition) == "function" then
    local pos = C_Map.GetPlayerMapPosition(mapID, "player")
    if pos and pos.GetXY then
      local px, py = pos:GetXY()
      if ns.SafeNum(px) and ns.SafeNum(py) and (px > 0 or py > 0) then
        x, y = math.floor(px * 1000 + 0.5) / 10, math.floor(py * 1000 + 0.5) / 10
      end
    end
  end
  return mapID, x, y
end

local function prune(merchants)
  local list = {}
  for npc, rec in pairs(merchants) do list[#list + 1] = { npc = npc, t = type(rec) == "table" and rec.t or 0 } end
  if #list <= MAX_MERCHANTS then return end
  table.sort(list, function(a, b) return (a.t or 0) < (b.t or 0) end)
  for i = 1, #list - MAX_MERCHANTS do merchants[list[i].npc] = nil end
end

-- Lee la ventana entera; los objetos se suman a los de esta visita (MERCHANT_UPDATE puede llegar a medias).
local function read()
  local db = GreenderDB
  if type(db) ~= "table" or not current then return end
  local count = type(GetMerchantNumItems) == "function" and ns.SafeNum(GetMerchantNumItems()) or 0
  for i = 1, count do
    local _, price, quantity, available, extended = itemInfo(i)
    local id = itemID(i)
    -- Con coste extendido (fichas, honor, otro objeto) no hay precio en dinero que comparar.
    if id and price and price > 0 and not extended then
      local item = { p = price, q = (quantity and quantity > 0) and quantity or 1, n = available or -1 }
      local old = current.items[id]
      if not old or old.p ~= item.p or old.q ~= item.q or old.n ~= item.n then
        current.items[id] = item
        current.changed = true
      end
    end
  end
  if not current.changed then return end
  current.changed = false
  db.merchants = type(db.merchants) == "table" and db.merchants or {}
  local mapID, x, y = position()
  local faction = UnitFactionGroup and UnitFactionGroup("player")
  db.merchants[current.npc] = { name = ns.SafeStr(UnitName("npc")), mapID = mapID, x = x, y = y, t = time(),
                                faction = ns.SafeStr(faction), items = current.items }
  prune(db.merchants)
  ns.Log("mercader npc=%d objetos=%d", current.npc, count)
  ns.Notify("merchant", current.npc)
end

function M.Show()
  local _, npc = ns.NpcIDFromGUID(UnitGUID("npc"))
  if not npc then
    current = nil
    return
  end
  current = { npc = npc, items = {}, changed = false }
  read()
end

function M.Update()
  if current then read() end
end

function M.Close()
  current = nil
end

ns.On("MERCHANT_SHOW", "merchant", function() ns.Try("Merchant", M.Show) end)
ns.On("MERCHANT_UPDATE", "merchant", function() ns.Try("Merchant", M.Update) end)
ns.On("MERCHANT_CLOSED", "merchant", function() ns.Try("Merchant", M.Close) end)
