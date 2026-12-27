local ADDON, ns = ...

local FUNCTIONS = {
  "GetBuildInfo", "GetLocale", "GetRealmName", "GetNormalizedRealmName", "UnitFactionGroup", "GetCurrentRegion",
  "C_AuctionHouse.ReplicateItems", "C_AuctionHouse.GetNumReplicateItems", "C_AuctionHouse.GetReplicateItemInfo",
  "C_AuctionHouse.GetReplicateItemLink", "C_AuctionHouse.GetReplicateItemTimeLeft",
  "C_AuctionHouse.SendBrowseQuery", "C_AuctionHouse.GetBrowseResults", "C_AuctionHouse.HasFullBrowseResults",
  "C_AuctionHouse.RequestMoreBrowseResults", "C_AuctionHouse.SendSearchQuery", "C_AuctionHouse.MakeItemKey",
  "C_AuctionHouse.GetItemKeyInfo", "C_AuctionHouse.GetItemCommodityStatus",
  "C_AuctionHouse.GetNumCommoditySearchResults", "C_AuctionHouse.GetCommoditySearchResultInfo",
  "C_AuctionHouse.HasFullCommoditySearchResults", "C_AuctionHouse.RequestMoreCommoditySearchResults",
  "C_AuctionHouse.GetNumItemSearchResults", "C_AuctionHouse.GetItemSearchResultInfo",
  "C_AuctionHouse.HasFullItemSearchResults", "C_AuctionHouse.IsThrottledMessageSystemReady",
  "C_AuctionHouse.GetNumOwnedAuctions",
  "C_AuctionHouse.PostItem", "C_AuctionHouse.PostCommodity", "C_AuctionHouse.IsSellItemValid",
  "C_AuctionHouse.GetAvailablePostCount", "C_AuctionHouse.CalculateItemDeposit",
  "C_AuctionHouse.CalculateCommodityDeposit", "C_AuctionHouse.SendSellSearchQuery",
  "C_AuctionHouse.RequestMoreItemSearchResults", "C_AuctionHouse.SupportsCopperValues",
  "C_AuctionHouse.GetItemKeyFromItem", "C_AuctionHouse.PlaceBid",
  "C_Item.GetItemInfo", "C_Item.GetItemInfoInstant", "C_Item.RequestLoadItemDataByID", "C_Item.DoesItemExistByID",
  "C_Item.GetItemIDByGUID", "C_Item.GetItemLinkByGUID", "C_Item.IsBound",
  "C_Container.GetContainerNumSlots", "C_Container.GetContainerNumFreeSlots", "C_Container.GetContainerItemInfo", "C_Container.GetContainerItemLink",
  "GetNumLootItems", "GetLootSlotInfo", "GetLootSlotLink", "GetLootSlotType", "GetLootSourceInfo",
  "UnitGUID", "UnitXP", "UnitXPMax", "GetMoney",
  "GetProfessions", "GetProfessionInfo", "GetNumSkillLines", "GetSkillLineInfo",
  "GetNumTradeSkills", "GetTradeSkillInfo", "GetTradeSkillLine", "GetTradeSkillItemLink", "GetTradeSkillRecipeLink",
  "GetTradeSkillNumMade", "GetTradeSkillNumReagents", "GetTradeSkillReagentInfo", "GetTradeSkillReagentItemLink",
  "ExpandTradeSkillSubClass",
  "GetNumCrafts", "GetCraftInfo", "GetCraftDisplaySkillLine", "GetCraftNumReagents", "GetCraftReagentInfo",
  "GetCraftReagentItemLink", "GetCraftItemLink",
  "C_TradeSkillUI.GetAllRecipeIDs", "C_TradeSkillUI.GetRecipeSchematic", "C_TradeSkillUI.GetRecipeInfo",
  "C_TradeSkillUI.GetBaseProfessionInfo", "C_TradeSkillUI.IsTradeSkillReady",
  "C_Map.GetBestMapForUnit", "C_Map.GetMapInfo", "C_Spell.GetSpellInfo", "GetSpellInfo",
  "issecretvalue", "canaccessvalue", "C_EncodingUtil.SerializeCBOR",
}

local EVENTS = {
  "AUCTION_HOUSE_SHOW", "AUCTION_HOUSE_CLOSED", "REPLICATE_ITEM_LIST_UPDATE",
  "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED", "AUCTION_HOUSE_BROWSE_RESULTS_ADDED",
  "COMMODITY_SEARCH_RESULTS_UPDATED", "COMMODITY_SEARCH_RESULTS_ADDED",
  "ITEM_SEARCH_RESULTS_UPDATED", "ITEM_SEARCH_RESULTS_ADDED", "AUCTION_HOUSE_THROTTLED_SYSTEM_READY",
  "AUCTION_HOUSE_AUCTION_CREATED", "AUCTION_HOUSE_SHOW_ERROR", "AUCTION_MULTISELL_FAILURE", "BAG_UPDATE_DELAYED",
  "ITEM_DATA_LOAD_RESULT", "GET_ITEM_INFO_RECEIVED",
  "LOOT_READY", "LOOT_OPENED", "LOOT_CLOSED", "UNIT_DIED", "CHAT_MSG_COMBAT_XP_GAIN",
  "TRADE_SKILL_SHOW", "TRADE_SKILL_UPDATE", "TRADE_SKILL_LIST_UPDATE", "CRAFT_SHOW", "CRAFT_UPDATE",
  "BANKFRAME_OPENED", "UNIT_SPELLCAST_SUCCEEDED", "ITEM_LOCK_CHANGED", "PLAYER_DEAD", "ZONE_CHANGED_NEW_AREA",
  "PLAYER_MONEY", "NAME_PLATE_UNIT_ADDED",
}

local function resolve(path)
  local node = _G
  for part in path:gmatch("[^%.]+") do
    if type(node) ~= "table" then return nil end
    node = node[part]
  end
  return node
end

function ns.HasAPI(path)
  return type(resolve(path)) == "function"
end

-- Un solo marco de sonda para todas las comprobaciones: los marcos no se liberan nunca.
local probe

local function checkEvents()
  probe = probe or CreateFrame("Frame")
  local valid = C_EventUtils and C_EventUtils.IsEventValid
  local result = {}
  for _, event in ipairs(EVENTS) do
    local ok
    if valid then
      local okValid, isValid = pcall(valid, event)
      ok = okValid and isValid and true or false
    end
    if ok ~= false then
      ok = pcall(probe.RegisterEvent, probe, event)
      if ok then probe:UnregisterEvent(event) end
    end
    result[event] = ok and true or false
  end
  return result
end

local function spellName(id)
  if C_Spell and C_Spell.GetSpellInfo then
    local info = C_Spell.GetSpellInfo(id)
    return info and info.name
  end
  if GetSpellInfo then return (GetSpellInfo(id)) end
end

function ns.RunDiag(silent)
  local d = {}
  d.time = time()
  local version, build, bdate, toc = GetBuildInfo()
  d.build = { version = version, build = build, date = bdate, toc = toc }
  d.projectId = WOW_PROJECT_ID
  d.isCamelot = WOW_PROJECT_CAMELOT ~= nil and WOW_PROJECT_ID == WOW_PROJECT_CAMELOT
  d.locale = GetLocale()
  d.realm = GetRealmName()
  d.realmNormalized = GetNormalizedRealmName and GetNormalizedRealmName() or nil
  d.faction = UnitFactionGroup("player")
  d.region = GetCurrentRegion and GetCurrentRegion() or nil
  d.api = {}
  local missing = 0
  for _, path in ipairs(FUNCTIONS) do
    local present = ns.HasAPI(path)
    d.api[path] = present
    if not present then missing = missing + 1 end
  end
  d.events = checkEvents()
  d.spells = { disenchant = spellName(13262), fishing = spellName(7620) }
  d.globals = {
    xpGain = COMBATLOG_XPGAIN_FIRSTPERSON,
    xpGainUnnamed = COMBATLOG_XPGAIN_FIRSTPERSON_UNNAMED,
    lootSelf = LOOT_ITEM_SELF,
  }
  local prev = GreenderDB.diag or {}
  d.ahOpen = prev.ahOpen
  d.unitDied = prev.unitDied
  d.lootSource = prev.lootSource
  d.recipes = prev.recipes
  if ns.ahOpen then d.ahOpen = ns.DiagAuctionHouse() end
  if ns.History then d.history = ns.Try("History.Stats", ns.History.Stats) end
  GreenderDB.diag = d
  ns.Log("diag missing=%d", missing)
  if not silent then
    ns.Print("diagnóstico guardado: %d funciones comprobadas, %d no existen en este cliente.", #FUNCTIONS, missing)
    if d.history then ns.Print("%s", d.history.text) end
    if not ns.ahOpen then
      ns.Print("repite /gr diag con la subasta abierta para completar la parte de subasta.")
    end
  end
  d.missing = missing
  d.checked = #FUNCTIONS
  return d
end

function ns.DiagAuctionHouse()
  local a = { time = time() }
  a.frame = AuctionHouseFrame ~= nil
  a.replicateAPI = ns.HasAPI("C_AuctionHouse.ReplicateItems")
  a.browseAPI = ns.HasAPI("C_AuctionHouse.SendBrowseQuery")
  if C_AuctionHouse and C_AuctionHouse.IsThrottledMessageSystemReady then
    a.throttleReady = C_AuctionHouse.IsThrottledMessageSystemReady()
  end
  local last = GreenderDB.meta.lastReplicate
  a.secondsSinceReplicate = last and (time() - last) or nil
  return a
end

ns.Command("diag", "comprobación del addon", function()
  if ns.Show then
    ns.Show("ajustes", { diag = true })
  else
    ns.RunDiag(false)
  end
end)
