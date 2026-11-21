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
