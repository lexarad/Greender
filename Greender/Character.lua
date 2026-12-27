local ADDON, ns = ...

local function charRecord()
  local key, name, realm = ns.CharKey()
  local c = GreenderDB.chars[key]
  if not c then
    c = { name = name, realm = realm, recipes = {} }
    GreenderDB.chars[key] = c
  end
  c.recipes = c.recipes or {}
  return c
end
ns.CharRecord = charRecord

local function itemStatic(link, itemID)
  local name, _, quality, ilvl, reqLevel, _, _, maxStack, equipLoc, _, vendor, classID, subclassID =
    (C_Item and C_Item.GetItemInfo or GetItemInfo)(link or itemID)
  return {
    name = name, quality = quality, ilvl = ilvl, reqLevel = reqLevel, maxStack = maxStack,
    equipLoc = equipLoc, vendor = vendor, classID = classID, subclassID = subclassID,
  }
end
ns.ItemStatic = itemStatic

local function readProfessions()
  local list = {}
  if GetProfessions and GetProfessionInfo then
    local indices = { GetProfessions() }
    for i = 1, 6 do
      local index = indices[i]
      if index then
        local name, _, rank, maxRank, _, _, skillLine = GetProfessionInfo(index)
        if name then
          list[#list + 1] = { name = name, rank = rank, max = maxRank, skillLine = skillLine, source = "GetProfessionInfo" }
        end
      end
    end
  end
  if #list == 0 and GetNumSkillLines and GetSkillLineInfo then
    local header
    for i = 1, GetNumSkillLines() do
      local name, isHeader, _, rank, _, _, maxRank = GetSkillLineInfo(i)
      if isHeader then
        header = name
      elseif name then
        list[#list + 1] = { name = name, rank = rank, max = maxRank, group = header, source = "GetSkillLineInfo" }
      end
    end
  end
  return list
end

-- Recorre bolsas y devuelve id -> unidades y el detalle de cada objeto distinto.
function ns.ReadContainers(bagIDs)
  local counts, detail = {}, {}
  local seen = {}
  for _, bag in ipairs(bagIDs) do
    local ok, slots = pcall(C_Container.GetContainerNumSlots, bag)
    if ok and slots and slots > 0 then
      for slot = 1, slots do
        local info = C_Container.GetContainerItemInfo(bag, slot)
        if info and info.itemID then
          local key = tostring(info.itemID)
          counts[key] = (counts[key] or 0) + (info.stackCount or 1)
          local link = info.hyperlink
          local dkey = link or key
          if not seen[dkey] then
            seen[dkey] = #detail + 1
            local s = itemStatic(link, info.itemID)
            detail[#detail + 1] = {
              id = info.itemID, link = link, count = info.stackCount or 1, bound = info.isBound and true or false,
              quality = info.quality or s.quality, ilvl = s.ilvl, reqLevel = s.reqLevel, classID = s.classID,
              subclassID = s.subclassID, equipLoc = s.equipLoc, vendor = s.vendor, name = s.name,
            }
          else
            local d = detail[seen[dkey]]
            d.count = d.count + (info.stackCount or 1)
          end
        end
      end
    end
  end
  return counts, detail
end

local function bagIDs()
  local ids = {}
  local last = NUM_TOTAL_EQUIPPED_BAG_SLOTS or (Enum and Enum.BagIndex and Enum.BagIndex.ReagentBag) or NUM_BAG_SLOTS or 4
  for bag = 0, last do ids[#ids + 1] = bag end
  return ids
end
ns.BagIDs = bagIDs

local function bankIDs()
  local ids = { BANK_CONTAINER or -1 }
  local first = (NUM_TOTAL_EQUIPPED_BAG_SLOTS or NUM_BAG_SLOTS or 4) + 1
  local count = NUM_BANKBAGSLOTS or 7
  for bag = first, first + count - 1 do ids[#ids + 1] = bag end
  if Enum and Enum.BagIndex then
    for name, value in pairs(Enum.BagIndex) do
      if type(name) == "string" and name:find("^CharacterBankTab") then ids[#ids + 1] = value end
    end
  end
  return ids
end

function ns.SnapshotCharacter(reason)
  local c = charRecord()
  c.time = time()
  c.level = UnitLevel("player")
  local className, classFile = UnitClass("player")
  c.class, c.classFile = className, classFile
  c.race = UnitRace("player")
  c.faction = UnitFactionGroup("player")
  c.zone = GetRealZoneText and GetRealZoneText() or GetZoneText()
  c.subzone = GetSubZoneText()
  c.mapID = C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player") or nil
  c.money = GetMoney()
  c.xp, c.xpMax = UnitXP("player"), UnitXPMax("player")
  c.professions = readProfessions()
  c.bags, c.bagDetail = ns.ReadContainers(bagIDs())
  c.equipped = {}
  for slot = 1, 19 do
    local link = GetInventoryItemLink("player", slot)
    if link then c.equipped[tostring(slot)] = link end
  end
  ns.Log("char snapshot (%s) nivel=%s", reason or "?", tostring(c.level))
  return c
end

ns.Command("yo", "guarda nivel, profesiones, oro y bolsas", function()
  local c = ns.SnapshotCharacter("comando")
  local profs = {}
  for _, p in ipairs(c.professions) do profs[#profs + 1] = string.format("%s %s/%s", p.name, tostring(p.rank), tostring(p.max)) end
  local tail = #profs > 0 and (" · " .. table.concat(profs, ", ")) or ""
  ns.Print("nivel %d · %s%s", c.level or 0, ns.Money(c.money), tail)
  if ns.Show then ns.Show("bolsas") end
end)

ns.On("BANKFRAME_OPENED", "char", function()
  ns.After(0.5, "bank", function()
    local c = charRecord()
    c.bank, c.bankDetail = ns.ReadContainers(bankIDs())
    c.bankTime = time()
    ns.Log("bank snapshot")
  end)
end)

ns.On("PLAYER_LEVEL_UP", "char", function(level)
  charRecord().level = level
end)

-- Recetas. Forever usa la ventana clásica de profesiones (GetNumTradeSkills…);
-- encantamiento puede ir por la API de "Craft". Se prueban las tres vías.
local function linkID(link, kind)
  if type(link) ~= "string" then return nil end
  return tonumber(link:match(kind .. ":(%d+)"))
end

local function readTradeSkillClassic()
  if not (GetNumTradeSkills and GetTradeSkillInfo) then return nil end
  local profName, rank, maxRank
  if GetTradeSkillLine then profName, rank, maxRank = GetTradeSkillLine() end
  if not profName or profName == "UNKNOWN" then return nil end
  if ExpandTradeSkillSubClass then pcall(ExpandTradeSkillSubClass, 0) end
  local list = {}
  for i = 1, (GetNumTradeSkills() or 0) do
    local name, skillType = GetTradeSkillInfo(i)
    if name and skillType ~= "header" and skillType ~= "subheader" then
      local r = { name = name, difficulty = skillType, learned = true }
      if GetTradeSkillItemLink then r.out = linkID(GetTradeSkillItemLink(i), "item") end
      if GetTradeSkillRecipeLink then
        local rl = GetTradeSkillRecipeLink(i)
        r.spell = linkID(rl, "enchant") or linkID(rl, "spell")
      end
      if GetTradeSkillNumMade then r.outMin, r.outMax = GetTradeSkillNumMade(i) end
      r.reagents = {}
      for j = 1, (GetTradeSkillNumReagents and GetTradeSkillNumReagents(i) or 0) do
        local rname, _, count = GetTradeSkillReagentInfo(i, j)
        local rid = GetTradeSkillReagentItemLink and linkID(GetTradeSkillReagentItemLink(i, j), "item")
        r.reagents[#r.reagents + 1] = { id = rid, name = rname, count = count }
      end
      list[#list + 1] = r
    end
  end
  return profName, rank, maxRank, list, "tradeskill"
end

local function readCraftClassic()
  if not (GetNumCrafts and GetCraftInfo) then return nil end
  local profName, rank, maxRank
  if GetCraftDisplaySkillLine then profName, rank, maxRank = GetCraftDisplaySkillLine() end
  if not profName then return nil end
  local list = {}
  for i = 1, (GetNumCrafts() or 0) do
    local name, _, craftType = GetCraftInfo(i)
    if name and craftType ~= "header" then
      local r = { name = name, difficulty = craftType, learned = true, reagents = {} }
      if GetCraftItemLink then
        local l = GetCraftItemLink(i)
        r.out = linkID(l, "item")
        r.spell = linkID(l, "enchant") or linkID(l, "spell")
      end
      for j = 1, (GetCraftNumReagents and GetCraftNumReagents(i) or 0) do
        local rname, _, count = GetCraftReagentInfo(i, j)
        local rid = GetCraftReagentItemLink and linkID(GetCraftReagentItemLink(i, j), "item")
        r.reagents[#r.reagents + 1] = { id = rid, name = rname, count = count }
      end
      list[#list + 1] = r
    end
  end
  return profName, rank, maxRank, list, "craft"
end

local function readTradeSkillModern()
  if not (C_TradeSkillUI and C_TradeSkillUI.GetAllRecipeIDs and C_TradeSkillUI.GetRecipeSchematic) then return nil end
  local base = C_TradeSkillUI.GetBaseProfessionInfo and C_TradeSkillUI.GetBaseProfessionInfo()
  local profName = base and base.professionName
  if not profName or profName == "" then return nil end
  local list = {}
  for _, recipeID in ipairs(C_TradeSkillUI.GetAllRecipeIDs() or {}) do
    local info = C_TradeSkillUI.GetRecipeInfo and C_TradeSkillUI.GetRecipeInfo(recipeID)
    local s = C_TradeSkillUI.GetRecipeSchematic(recipeID, false)
    if s then
      local r = { id = recipeID, name = s.name, out = s.outputItemID, outMin = s.quantityMin, outMax = s.quantityMax,
        learned = info and info.learned or false, reagents = {} }
      for _, slot in ipairs(s.reagentSlotSchematics or {}) do
        local first = slot.reagents and slot.reagents[1]
        if first and first.itemID then
          r.reagents[#r.reagents + 1] = { id = first.itemID, count = slot.quantityRequired }
        end
      end
      list[#list + 1] = r
    end
  end
  return profName, base.skillLevel, base.maxSkillLevel, list, "modern"
end

local pendingRead = false

local function storeRecipes(reader, eventName)
  local profName, rank, maxRank, list, api = reader()
  if not profName or not list or #list == 0 then return false end
  local c = charRecord()
  c.recipes[profName] = { time = time(), rank = rank, max = maxRank, api = api, list = list }
  GreenderDB.diag.recipes = GreenderDB.diag.recipes or {}
  GreenderDB.diag.recipes[profName] = { api = api, count = #list, event = eventName, time = time() }
  ns.Log("recipes %s api=%s n=%d", profName, api, #list)
  ns.Print("recetas de %s guardadas (%d).", profName, #list)
  if ns.Engine and ns.Engine.Invalidate then ns.Try("Engine.Invalidate", ns.Engine.Invalidate, "craft") end
  ns.Notify("recipes")
  return true
end

local function scheduleRecipeRead(eventName, craft)
  if pendingRead then return end
  pendingRead = true
  ns.After(0.6, "recipes", function()
    pendingRead = false
    if craft then
      storeRecipes(readCraftClassic, eventName)
    elseif not storeRecipes(readTradeSkillClassic, eventName) then
      storeRecipes(readTradeSkillModern, eventName)
    end
  end)
end

ns.On("TRADE_SKILL_SHOW", "recipes", function() scheduleRecipeRead("TRADE_SKILL_SHOW", false) end)
ns.On("CRAFT_SHOW", "recipes", function() scheduleRecipeRead("CRAFT_SHOW", true) end)

ns.On("PLAYER_LOGIN", "char", function()
  ns.After(4, "login-snapshot", function()
    ns.RunDiag(true)
    ns.SnapshotCharacter("login")
  end)
end)
