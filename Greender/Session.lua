local ADDON, ns = ...

-- Sesión de farmeo: arranca sola al saquear el primer cadáver de criatura (o con
-- /gr sesion) y se cierra sola tras IDLE_CLOSE sin actividad; /gr sesion la para ya.
-- Las automáticas con menos de MIN_AUTO_CORPSES cadáveres se descartan: un bicho
-- suelto de camino no es farmeo. /gr sesion auto apaga o enciende el arranque solo.
-- Cuenta muertes por tres vías independientes; el analizador se queda con la que
-- tenga más datos. Forever prohíbe a los addons escuchar el registro de combate
-- (ADDON_ACTION_FORBIDDEN): las muertes salen de UNIT_DIED, de la experiencia y de
-- los cadáveres saqueados.

local IDLE_CLOSE = 10 * 60
local IDLE_CHECK_EVERY = 60
local MIN_AUTO_CORPSES = 5
local transient = { kills = {}, corpses = {}, targets = {}, lootOpen = false, lootDone = false }

local function S() return GreenderDB and GreenderDB.activeSession end

-- nil cuenta como activado: así viene por defecto sin migrar la base de datos.
local function autoEnabled() return GreenderDB and GreenderDB.autoSession ~= false end

local function touch(s) s.lastActivity = time() end

local function bump(tbl, key, n)
  tbl[key] = (tbl[key] or 0) + (n or 1)
end

local function zoneName()
  return GetRealZoneText and GetRealZoneText() or GetZoneText()
end

local idleCheck

local function startSession(auto)
  if S() then return ns.Print("ya hay una sesión en marcha. Párala con /gr sesion.") end
  local _, name = ns.CharKey()
  local mapID = C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player") or nil
  local bags = ns.ReadContainers(ns.BagIDs())
  GreenderDB.activeSession = {
    id = time() .. "-" .. (name or "?"), start = time(), char = name, level = UnitLevel("player"),
    zone = zoneName(), subzone = GetSubZoneText(), mapID = mapID, zones = { [zoneName() or "?"] = 0 },
    kills = {}, xpKills = {}, looted = {}, gathered = {}, fished = {}, killCounts = { died = 0, xp = 0, loot = 0 },
    money = 0, lootMoney = 0, moneyStart = GetMoney(), deaths = 0, xpGained = 0, fishingCasts = 0,
    xpLast = UnitXP("player"), xpMaxLast = UnitXPMax("player"), bagsStart = bags, lastActivity = time(),
    zoneSince = time(), auto = auto or nil,
  }
  transient.kills, transient.corpses, transient.targets = {}, {}, {}
  ns.Log("session start %s auto=%s", tostring(zoneName()), tostring(auto and true or false))
  if auto then
    ns.Print("sesión de farmeo automática iniciada en %s. Se cierra sola tras %d min sin saquear; /gr sesion la para ya.",
      zoneName() or "?", IDLE_CLOSE / 60)
  else
    ns.Print("sesión de farmeo iniciada en %s. Farmea con normalidad; al acabar, /gr sesion otra vez.", zoneName() or "?")
  end
  idleCheck()
  if ns.UISession then ns.UISession() end
end

local function closeZoneTime(s, now)
  local z = s.currentZone or s.zone or "?"
  s.zones[z] = (s.zones[z] or 0) + math.max(0, now - (s.zoneSince or now))
  s.zoneSince = now
end

local function stopSession(reason, at)
  local s = S()
  if not s then return end
  local now = at or time()
  closeZoneTime(s, now)
  s.stop = now
  s.stopReason = reason
  s.moneyEnd = GetMoney()
  s.levelEnd = UnitLevel("player")
  if not at then s.bagsEnd = ns.ReadContainers(ns.BagIDs()) end
  s.zoneSince, s.xpLast, s.xpMaxLast, s.currentZone = nil, nil, nil, nil
  GreenderDB.activeSession = nil
  local minutes = math.max(1, math.floor((s.stop - s.start) / 60 + 0.5))
  if s.auto and s.killCounts.loot < MIN_AUTO_CORPSES then
    ns.Log("session discard %s min=%d loot=%d", reason, minutes, s.killCounts.loot)
    ns.Print("sesión automática descartada: %d cadáveres saqueados (hacen falta %d para guardarla).",
      s.killCounts.loot, MIN_AUTO_CORPSES)
    if ns.UISession then ns.UISession() end
    return
  end
  GreenderDB.sessions[#GreenderDB.sessions + 1] = s
  ns.Log("session stop %s min=%d", reason, minutes)
  local best = math.max(s.killCounts.died or 0, s.killCounts.xp, s.killCounts.loot)
  ns.Print("sesión guardada: %d min, %d muertes, %s recogido del suelo, %d muertes tuyas.",
    minutes, best, ns.Money(s.lootMoney), s.deaths)
  ns.Print("escribe /reload para guardarla en disco; después la lee el analizador.")
  if ns.UISession then ns.UISession() end
end
ns.StopSession = stopSession

-- Una sola cadena de C_Timer viva mientras haya sesión; tras /reload el estado
-- de Lua se reinicia y PLAYER_ENTERING_WORLD la vuelve a lanzar.
local idleTicking = false
idleCheck = function()
  if idleTicking then return end
  idleTicking = true
  ns.After(IDLE_CHECK_EVERY, "session-idle", function()
    idleTicking = false
    local s = S()
    if not s then return end
    local last = s.lastActivity or s.start
    if time() - last >= IDLE_CLOSE then return stopSession("inactividad", last) end
    idleCheck()
  end)
end

ns.Command("sesion", "empieza o termina una sesión de farmeo (también: inicio, fin; auto: arranque automático sí/no)", function(arg)
  if arg == "auto" then
    GreenderDB.autoSession = not autoEnabled()
    return ns.Print("arranque automático de sesión %s.", autoEnabled() and "activado" or "desactivado")
  end
  if arg == "inicio" or arg == "empezar" then return startSession() end
  if arg == "fin" or arg == "parar" then
    if not S() then return ns.Print("no hay ninguna sesión en marcha.") end
    return stopSession("comando")
  end
  if S() then stopSession("comando") else startSession() end
end)

-- Muertes: UNIT_DIED de bichos que has tenido de objetivo ----------------------

ns.On("PLAYER_TARGET_CHANGED", "session", function()
  if not S() then return end
  local guid = ns.SafeStr(UnitGUID("target"))
  if guid then transient.targets[guid] = ns.SafeStr(UnitName("target")) or "?" end
end)

local diedOK = ns.On("UNIT_DIED", "session", function(guid)
  local s = S()
  if not s then return end
  local dst = ns.SafeStr(guid)
  if not dst or transient.kills[dst] or not transient.targets[dst] then return end
  local _, npcID = ns.NpcIDFromGUID(dst)
  if not npcID then return end
  transient.kills[dst] = true
  local k = s.kills[tostring(npcID)] or { name = transient.targets[dst], n = 0 }
  k.n = k.n + 1
  s.kills[tostring(npcID)] = k
  s.killCounts.died = (s.killCounts.died or 0) + 1
  touch(s)
end)

-- Muertes: mensaje de experiencia ("X muere, ganas N p. de experiencia") -------

local xpPattern
local function buildXPPattern()
  local fmt = COMBATLOG_XPGAIN_FIRSTPERSON
  if type(fmt) ~= "string" then return nil end
  local p = fmt:gsub("([%(%)%.%%%+%-%*%?%[%]%^%$])", "%%%1")
  p = p:gsub("%%%%%d?%$?s", "(.+)"):gsub("%%%%%d?%$?d", "(%%d+)")
  return "^" .. p
end

ns.On("CHAT_MSG_COMBAT_XP_GAIN", "session", function(msg)
  local s = S()
  if not s then return end
  msg = ns.SafeStr(msg)
  if not msg then return end
  xpPattern = xpPattern or buildXPPattern()
  local name = xpPattern and msg:match(xpPattern)
  if not name then return end
  bump(s.xpKills, name)
  s.killCounts.xp = s.killCounts.xp + 1
  touch(s)
end)

ns.On("PLAYER_XP_UPDATE", "session", function()
  local s = S()
  if not s or not s.xpLast then return end
  local xp, xpMax = UnitXP("player"), UnitXPMax("player")
  local gained = xp - s.xpLast
  if gained < 0 then gained = (s.xpMaxLast - s.xpLast) + xp end
  s.xpGained = s.xpGained + math.max(0, gained)
  s.xpLast, s.xpMaxLast = xp, xpMax
end)

-- Botín --------------------------------------------------------------------------

local function lootRecord(s, npcID, name)
  local key = tostring(npcID)
  local r = s.looted[key]
  if not r then
    r = { corpses = 0, money = 0, items = {}, name = name }
    s.looted[key] = r
  end
  return r
end

local MONEY_SLOT = Enum and Enum.LootSlotType and Enum.LootSlotType.Money or 2

-- Dónde saqueas cada cadáver: el informe pinta tus propios sitios sobre el mapa.
local MAX_POSITIONS = 1000
local function recordPosition(s, npcID)
  if not (C_Map and C_Map.GetBestMapForUnit and C_Map.GetPlayerMapPosition) then return end
  local mapID = C_Map.GetBestMapForUnit("player")
  local pos = mapID and C_Map.GetPlayerMapPosition(mapID, "player")
  if not pos then return end
  local x, y = ns.SafeNum(pos.x), ns.SafeNum(pos.y)
  if not x or not y then return end
  s.positions = s.positions or {}
  if #s.positions >= MAX_POSITIONS then return end
  s.positions[#s.positions + 1] = { m = mapID, x = math.floor(x * 1000 + 0.5) / 10,
    y = math.floor(y * 1000 + 0.5) / 10, npc = npcID }
end

local function lootHasCorpse()
  if IsFishingLoot and IsFishingLoot() then return false end
  for slot = 1, GetNumLootItems() do
    local sources = { GetLootSourceInfo(slot) }
    for i = 1, #sources, 2 do
      local kind = ns.NpcIDFromGUID(sources[i])
      if kind == "Creature" or kind == "Vehicle" then return true end
    end
  end
  return false
end

ns.On("LOOT_READY", "session", function()
  if transient.lootDone then return end
  if not S() and autoEnabled() and lootHasCorpse() then startSession(true) end
  local s = S()
  if not s then return end
  transient.lootDone = true
  transient.lootOpen = true
  local fishing = IsFishingLoot and IsFishingLoot()
  local lootedCorpse = false
  for slot = 1, GetNumLootItems() do
    local _, itemName, qty = GetLootSlotInfo(slot)
    local isMoney = GetLootSlotType(slot) == MONEY_SLOT
    local itemID = not isMoney and ns.ItemIDFromLink(GetLootSlotLink(slot)) or nil
    local sources = { GetLootSourceInfo(slot) }
    if #sources == 0 then sources = { "?", qty or 1 } end
    for i = 1, #sources, 2 do
      local guid, n = ns.SafeStr(sources[i]), ns.SafeNum(sources[i + 1]) or qty or 1
      local kind, npcID = ns.NpcIDFromGUID(guid)
      if fishing then
        if itemID then bump(s.fished, tostring(itemID), n) end
      elseif kind == "Creature" or kind == "Vehicle" then
        local r = lootRecord(s, npcID)
        if guid and not transient.corpses[guid] then
          transient.corpses[guid] = true
          r.corpses = r.corpses + 1
          s.killCounts.loot = s.killCounts.loot + 1
          lootedCorpse = true
          recordPosition(s, npcID)
        end
        if isMoney then
          r.money = r.money + n
          s.lootMoney = s.lootMoney + n
        elseif itemID then
          bump(r.items, tostring(itemID), n)
        end
      elseif kind == "GameObject" then
        if itemID then bump(s.gathered, tostring(itemID), n) end
      end
    end
  end
  if fishing or lootedCorpse then touch(s) end
end)

ns.On("LOOT_CLOSED", "session", function()
  transient.lootOpen = false
  transient.lootDone = false
end)

-- Pesca, muertes propias, oro y zonas ----------------------------------------

local fishingName
ns.On("UNIT_SPELLCAST_SUCCEEDED", "session", function(unit, _, spellID)
  local s = S()
  if not s or ns.SafeStr(unit) ~= "player" then return end
  spellID = ns.SafeNum(spellID)
  if not spellID then return end
  if not fishingName and C_Spell and C_Spell.GetSpellInfo then
    local info = C_Spell.GetSpellInfo(7620)
    fishingName = info and info.name
  end
  local info = C_Spell and C_Spell.GetSpellInfo and C_Spell.GetSpellInfo(spellID)
  if spellID == 7620 or spellID == 131474 or (info and fishingName and info.name == fishingName) then
    s.fishingCasts = s.fishingCasts + 1
    touch(s)
  end
end)

ns.On("PLAYER_DEAD", "session", function()
  local s = S()
  if s then s.deaths = s.deaths + 1 end
end)

local lastMoney
ns.On("PLAYER_MONEY", "session", function()
  local now = GetMoney()
  local s = S()
  if s and lastMoney then s.money = s.money + (now - lastMoney) end
  lastMoney = now
end)

ns.On("ZONE_CHANGED_NEW_AREA", "session", function()
  local s = S()
  if not s then return end
  local now = time()
  closeZoneTime(s, now)
  s.currentZone = zoneName()
  s.zones[s.currentZone or "?"] = s.zones[s.currentZone or "?"] or 0
end)

-- Continuidad tras /reload o cierre -----------------------------------------------

ns.On("PLAYER_ENTERING_WORLD", "session", function(isInitialLogin)
  lastMoney = GetMoney()
  local s = S()
  if not s then return end
  if isInitialLogin and time() - (s.lastActivity or s.start) > IDLE_CLOSE then
    stopSession("cierre del juego", s.lastActivity or s.start)
    return
  end
  s.xpLast, s.xpMaxLast = UnitXP("player"), UnitXPMax("player")
  s.zoneSince = s.zoneSince or time()
  idleCheck()
  ns.Print("sigue en marcha la sesión de farmeo empezada a las %s.", date("%H:%M", s.start))
end)

ns.On("PLAYER_LOGOUT", "session", function()
  local s = S()
  if s then
    closeZoneTime(s, time())
    s.lastActivity = math.max(s.lastActivity or 0, time())
  end
end)

ns.On("PLAYER_LOGIN", "session-diag", function()
  ns.After(5, "session-diag", function()
    GreenderDB.diag.cleu = nil
    GreenderDB.diag.unitDied = { registered = diedOK and true or false, time = time() }
  end)
end)
