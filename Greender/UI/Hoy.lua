local ADDON, ns = ...
local UI = ns.UI
local T = UI.T

local RIGHT_W = 220 -- columna del oro por hora en el titular y en la ficha
local INSET = T.pad + 4
local state = { all = false, detail = nil }

local function whereText(z)
  local parts = {}
  if z.zone and z.zone ~= "" then parts[#parts + 1] = z.zone end
  if z.where and z.where ~= "" then parts[#parts + 1] = z.where end
  return table.concat(parts, " · ")
end

local function canWaypoint(z)
  return z and z.mapID and z.x and z.y and C_Map and C_Map.SetUserWaypoint and UiMapPoint
    and UiMapPoint.CreateFromCoordinates and true or false
end

local function coordsText(z)
  if not (z and z.x and z.y) then return nil end
  -- Con punto decimal: «51,9, 50,6» no se leía como dos números.
  return string.format("Coordenadas %.1f, %.1f", z.x, z.y)
end

function UI.MarkOnMap(z)
  if not canWaypoint(z) then return false end
  if C_Map.CanSetUserWaypointOnMap then
    local okCan, can = pcall(C_Map.CanSetUserWaypointOnMap, z.mapID)
    if not okCan or not can then return false end
  end
  local ok = pcall(function()
    C_Map.SetUserWaypoint(UiMapPoint.CreateFromCoordinates(z.mapID, z.x / 100, z.y / 100))
  end)
  if not ok then return false end
  if C_SuperTrack and C_SuperTrack.SetSuperTrackedUserWaypoint then pcall(C_SuperTrack.SetSuperTrackedUserWaypoint, true) end
  ns.Print("marcado en el mapa: %s (%s).", UI.SpotTitle(z), coordsText(z) or "")
  return true
end

local function playerLevel()
  local m = UI.Main()
  if m and m.level then return m.level, m end
  return UnitLevel and UnitLevel("player") or 1, m
end

-- «nivel 38–39 (tú 41, -2) · élites»
local function levelLine(z, level)
  local s = ""
  local lv = UI.LevelText(z)
  if lv ~= "—" then
    s = "nivel " .. lv
    local diff = UI.LevelDiffText(z, level)
    if diff ~= "" then s = s .. " " .. diff end
  end
  if z.elite then s = (s ~= "" and s .. " · " or "") .. "élites" end
  return s
end

-- «Tierras Altas de Arathi · noreste de la zona» y debajo «Nivel 38–39 (tú 41, -2)», como en la
-- tarjeta de Hoy: en una sola línea se partía dentro del paréntesis.
local function placeLine(z, level)
  local s, lv = whereText(z), levelLine(z, level)
  if lv == "" then return s end
  return s ~= "" and s .. "\n" .. UI.Capitalize(lv) or UI.Capitalize(lv)
end

local function outReason(z)
  if z.group == "evitada" or (z.elite and z.group and z.group ~= "puntuada") then return "élites" end
  if z.inRange == false then return "nivel " .. UI.LevelText(z) end
  return nil
end

-- «equipo verde al azar (nivel ~39)» -> «Equipo verde al azar · nivel ~39»
local function dropName(r)
  local name = UI.ItemName(r.id, r.name)
  if r.id then return name end
  return UI.Capitalize((name:gsub(" %((nivel [^)]*)%)$", " · %1")))
end

-- Título con la etiqueta JcJ detrás; el ancho del título se ajusta a su texto.
local function setTitle(fs, tag, z, maxW)
  fs:SetWidth(maxW)
  fs:SetText(UI.SpotTitle(z))
  if z.contested then
    local slack = UI.FitWidth(fs, maxW - tag:GetWidth() - 8)
    tag:ClearAllPoints()
    tag:SetPoint("LEFT", fs, "RIGHT", 10 - slack, -1)
    tag.tipLine = UI.ContestedLine(z)
    tag:Show()
  else
    tag:Hide()
  end
end

local function makeJcJ(parent, title)
  local tag = UI.Tag(parent, "JcJ", "JcJ", "")
  tag:SetScript("OnEnter", function(self) UI.TextTooltip(self, "JcJ", { self.tipLine }) end)
  tag:Hide()
  return tag
end

-- Columna derecha: el oro por hora es la cifra más grande de la ventana.
local function makeEarnings(parent, top)
  local e = {}
  e.gph = UI.Text(parent, { size = T.size.big + 2, font = "num", justify = "RIGHT" })
  e.gph:SetPoint("TOPRIGHT", -INSET, top)
  e.label = UI.Text(parent, { size = T.size.small, color = "muted", justify = "RIGHT", text = "por hora" })
  e.label:SetPoint("TOPRIGHT", e.gph, "BOTTOMRIGHT", 0, -2)
  e.perKill = UI.Text(parent, { size = T.size.small, color = "faint", justify = "RIGHT" })
  e.perKill:SetPoint("TOPRIGHT", e.label, "BOTTOMRIGHT", 0, -6)
  e.perKill:SetWidth(RIGHT_W)
  return e
end

local function setEarnings(e, z)
  e.gph:SetText(UI.Money(z.goldPerHour))
  e.perKill:SetText(string.format("%s por muerte · %s muertes/h", UI.Money(z.perKill), UI.Int(z.killsPerHour or 0)))
end

local function feeLine()
  local eco = ns.DATA and ns.DATA.economy
  if not eco or not eco.fee then return nil, true end
  return "Comisión de la subasta " .. UI.Pct(eco.fee), eco.feeVerified and true or false
end

-- Pie de la ficha: fuentes y lo que no está comprobado en Forever, dicho una sola vez.
local function sourcesLine(z)
  local parts, unverified = {}, {}
  if z.source then
    parts[#parts + 1] = "Fuente: " .. z.source
    if not z.verified then unverified[#unverified + 1] = "la fuente" end
  end
  local fee, feeOk = feeLine()
  if fee then
    parts[#parts + 1] = fee
    if not feeOk then unverified[#unverified + 1] = "la comisión" end
  end
  if z.kphSource then
    parts[#parts + 1] = "Muertes por hora " .. (z.kphSource == "tus sesiones" and "de tus sesiones" or "estimadas")
  end
  local text = table.concat(parts, ". ")
  if #unverified > 0 then
    text = text .. ". Sin verificar en Forever: " .. table.concat(unverified, " y ")
  end
  return text .. "."
end

-- Avisos del motor que cambian la decisión de ir (pocos bichos, inmunes a tu clase): van en ámbar, a la vista.
local function fewMobsWarning(z)
  if type(z.fewMobsWarning) == "string" then return z.fewMobsWarning end
  if z.kphCapped ~= true and z.fewMobs ~= true then return nil end
  for _, w in ipairs(z.warnings or {}) do
    if type(w) == "string" and w:lower():find("bicho", 1, true) then return w end
  end
end

local function immuneWarning(z)
  return type(z.immuneWarning) == "string" and z.immuneWarning or nil
end

local function alertText(z)
  local parts = {}
  if z.risk then parts[#parts + 1] = z.risk end
  local immune, few = immuneWarning(z), fewMobsWarning(z)
  if immune and immune ~= z.risk then parts[#parts + 1] = UI.Capitalize(immune) end
  if few and few ~= z.risk then parts[#parts + 1] = UI.Capitalize(few) end
  return #parts > 0 and table.concat(parts, "\n") or nil
end

-- Aviso de oferta del botín que más aporta y se vende en la subasta: con mucha oferta o mucho cerca del precio
-- más bajo, vender bastante hará bajar el precio. nil si no pasa.
local function supplyWarning(z)
  local top
  for _, r in ipairs(z.drops or {}) do
    if r.id and (tonumber(r.contribution) or 0) > 0
      and (not top or (tonumber(r.contribution) or 0) > (tonumber(top.contribution) or 0)) then
      top = r
    end
  end
  if not top or top.channel ~= "subasta" then return nil end
  local t = UI.RowTrend(top)
  if not t then return nil end
  local name = UI.ItemName(top.id, top.name)
  if t.supply == "high" and tonumber(t.units) and tonumber(t.unitsMedian) then
    return string.format("Hay %s %s a la venta, más de lo normal (%s): si vendes muchos, bajará el precio.",
      UI.Int(t.units), name, UI.Int(t.unitsMedian))
  end
  if t.wall and tonumber(t.depth) and tonumber(t.depthLow) then
    local range = (tonumber(t.depthHigh) and t.depthHigh > t.depthLow)
      and ("entre " .. UI.Money(t.depthLow) .. " y " .. UI.Money(t.depthHigh)) or ("a " .. UI.Money(t.depthLow))
    return string.format("Hay %s %s %s, cerca del más bajo: si vendes muchos, bajará el precio.",
      UI.Int(t.depth), name, range)
  end
  return nil
end

local function spawnText(z)
  if type(z.spawnPoints) ~= "number" or z.spawnPoints < 0 then return nil end
  return string.format("%s bichos en la zona (Questie)", UI.Int(z.spawnPoints))
end

local function withSpawns(text, z)
  local spawns = spawnText(z)
  if not spawns then return text end
  return text ~= "" and (text .. "  ·  " .. spawns) or spawns
end

local function notesLine(z)
  local notes = {}
  local few, immune = fewMobsWarning(z), immuneWarning(z)
  for _, w in ipairs(z.warnings or {}) do
    if w ~= z.risk and w ~= few and w ~= immune and not tostring(w):find("^zona disputada") then notes[#notes + 1] = UI.Capitalize(w) end
  end
  if #notes == 0 then return nil end
  return "Notas: " .. table.concat(notes, ". ") .. "."
end

local function zoneTooltip(row, z)
  local lines = {}
  if #UI.SpotNames(z) > 1 then lines[#lines + 1] = UI.Paint(table.concat(UI.SpotNames(z), ", "), "muted") end
  if z.reason then lines[#lines + 1] = z.reason end
  lines[#lines + 1] = UI.ZoneReliabilityText(z)
  if z.contested then lines[#lines + 1] = UI.ContestedLine(z) end
  if z.risk then lines[#lines + 1] = UI.Paint(z.risk, "amber") end
  lines[#lines + 1] = UI.Paint("Clic: ver el botín", "accent")
  UI.TextTooltip(row, UI.SpotTitle(z), lines)
end

-- Ficha de una zona -------------------------------------------------------------------------

local function buildDetail(p)
  local d = CreateFrame("Frame", nil, p)
  d:SetAllPoints(p)
  d:Hide()
  local leftW = UI.ContentWidth() - RIGHT_W - T.pad

  d.back = UI.Link(d, "‹ Volver", function()
    state.detail = nil
    UI.Refresh("hoy")
  end)
  d.back:SetPoint("TOPLEFT", 0, 0)

  d.name = UI.Text(d, { size = T.size.hero, font = "title" })
  d.name:SetPoint("TOPLEFT", 0, -28)
  d.tag = makeJcJ(d, d.name)
  d.mobs = UI.Text(d, { size = T.size.small, color = "muted", wrap = true, valign = "TOP" })
  d.mobs:SetWidth(leftW)
  d.nameEn = UI.Text(d, { size = T.size.small, color = "faint", wrap = true, valign = "TOP" })
  d.nameEn:SetWidth(leftW)
  d.sub = UI.Text(d, { size = T.size.body, color = "muted", wrap = true, valign = "TOP" })
  d.sub:SetWidth(leftW)
  d.reason = UI.Text(d, { wrap = true, valign = "TOP" })
  d.reason:SetWidth(leftW)

  d.earn = makeEarnings(d, -26)
  d.earn.gph:SetPoint("TOPRIGHT", 0, -26)

  d.map = UI.Button(d, "Marcar en el mapa", "primary", 168, 30)
  d.coords = UI.Text(d, { size = T.size.small, color = "muted" })
  d.risk = UI.Notice(d, UI.ContentWidth())
  d.supply = UI.Notice(d, UI.ContentWidth())

  d.list = UI.List(d, {
    rowH = T.row.h,
    columns = {
      { title = "Botín", width = 250, kind = "item", get = function(r) return r.id, dropName(r), r.quality end },
      { title = "Prob.", width = 48, align = "RIGHT", kind = "num", get = function(r) return UI.Pct(r.chance) end },
      { title = "Valor", width = 100, align = "RIGHT", kind = "money", get = function(r) return r.unit end },
      -- Solo la flecha si el precio sube o baja; el valor sigue siendo el del motor.
      { title = "", width = T.chart.mark, kind = "trend", get = function(r)
        if r.channel ~= "subasta" then return nil end
        local t = UI.RowTrend(r)
        local tr = t and (t.trend == "up" or t.trend == "down") and t.trend or nil
        return nil, nil, tr
      end },
      { title = "Aporta por muerte", width = 110, kind = "bar", get = function(r) return r.share, r.contribution end },
      { title = "Salida", width = 72, kind = "badge", get = function(r) return r.channel end },
    },
    itemOf = function(r) return r.id end,
    onEnter = function(row, r)
      if r.id then
        UI.ItemTooltip(row, r.id)
      else
        UI.TextTooltip(row, dropName(r), {})
      end
      if not GameTooltip then return end
      local t = r.id and r.channel == "subasta" and UI.RowTrend(r) or nil
      local hasSupply = t and (UI.SupplyLine(t) or UI.DepthLine(t))
      if not (hasSupply or r.provenance) then return end
      GameTooltip:AddLine(" ")
      if hasSupply then UI.AddSupplyLines(GameTooltip, t) end
      if r.provenance then GameTooltip:AddLine("De dónde sale: " .. r.provenance, 0.31, 0.765, 0.435, true) end
      GameTooltip:Show()
    end,
  })

  d.foot = UI.Text(d, { size = T.size.small, color = "faint", wrap = true, valign = "BOTTOM" })
  d.foot:SetPoint("BOTTOMLEFT", 0, 0)
  d.foot:SetPoint("BOTTOMRIGHT", 0, 0)
  d.notes = UI.Text(d, { size = T.size.small, color = "faint", wrap = true, valign = "BOTTOM" })
  d.notes:SetPoint("BOTTOMLEFT", d.foot, "TOPLEFT", 0, 6)
  d.notes:SetPoint("BOTTOMRIGHT", d.foot, "TOPRIGHT", 0, 6)
  return d
end

local function stack(fs, y, gap, text)
  fs:ClearAllPoints()
  if not text or text == "" then
    fs:SetText("")
    fs:Hide()
    return y
  end
  fs:SetText(text)
  fs:SetPoint("TOPLEFT", 0, y - gap)
  fs:Show()
  return y - gap - (fs:GetStringHeight() or 14)
end

local function showDetail(p, z)
  local d = p.detail
  local level = playerLevel()
  p.overview:Hide()
  p.empty:Hide()
  d:Show()
  local leftW = UI.ContentWidth() - RIGHT_W - T.pad
  setTitle(d.name, d.tag, z, leftW)
  local y = -28 - math.max(26, d.name:GetStringHeight() or 26)
  local names = UI.SpotNames(z)
  y = stack(d.mobs, y, 4, #names > 1 and table.concat(names, ", ") or nil)
  local en = z.nameEn and z.nameEn ~= z.name and z.nameEn or nil
  y = stack(d.nameEn, y, 2, en)
  y = stack(d.sub, y, 8, placeLine(z, level))
  d.reason:SetWidth(y - 10 <= -100 and UI.ContentWidth() or leftW)
  y = stack(d.reason, y, 10, z.reasonShort or z.reason)
  setEarnings(d.earn, z)
  y = math.min(y, -26 - 84)

  y = y - 14
  d.map:ClearAllPoints()
  d.coords:ClearAllPoints()
  if canWaypoint(z) then
    d.map:Show()
    d.map:SetActive(true)
    d.map:SetLabel("Marcar en el mapa")
    d.map.onClick = function(btn)
      btn:SetLabel(UI.MarkOnMap(z) and "Marcado en el mapa" or "No se puede marcar aquí")
    end
    d.map:SetPoint("TOPLEFT", 0, y)
    d.coords:SetPoint("LEFT", d.map, "RIGHT", 12, 0)
    d.coords:SetText(withSpawns(coordsText(z) or "", z))
    y = y - 30 - 12
  else
    d.map:Hide()
    d.coords:SetPoint("TOPLEFT", 0, y)
    d.coords:SetText(withSpawns(coordsText(z) or "Sin coordenadas en los datos.", z))
    y = y - 16 - 12
  end

  d.risk:ClearAllPoints()
  local alert = alertText(z)
  if alert then
    d.risk:SetPoint("TOPLEFT", 0, y)
    d.risk:SetPoint("TOPRIGHT", 0, y)
    y = y - d.risk:Set(alert, "amber") - 12
    d.risk:Show()
  else
    d.risk:Hide()
  end

  d.supply:ClearAllPoints()
  local supply = supplyWarning(z)
  if supply then
    d.supply:SetPoint("TOPLEFT", 0, y)
    d.supply:SetPoint("TOPRIGHT", 0, y)
    y = y - d.supply:Set(supply, "amber") - 12
    d.supply:Show()
  else
    d.supply:Hide()
  end

  d.foot:SetText(sourcesLine(z))
  local notes = notesLine(z)
  d.notes:SetText(notes or "")
  d.notes:SetShown(notes ~= nil)
  local bottom = (d.foot:GetStringHeight() or 14) + (notes and (d.notes:GetStringHeight() or 14) + 6 or 0) + 12

  d.list:ClearAllPoints()
  d.list:SetPoint("TOPLEFT", 0, y)
  d.list:SetPoint("BOTTOMRIGHT", 0, bottom)
  d.list:SetData(z.drops or {})
  UI.SetContext("")
end

-- Resumen ---------------------------------------------------------------------------------------

local function buildOverview(p)
  local o = CreateFrame("Frame", nil, p)
  o:SetAllPoints(p)
  local leftW = UI.ContentWidth() - INSET - RIGHT_W - 2 * T.pad

  local hero = CreateFrame("Button", nil, o)
  hero:SetPoint("TOPLEFT")
  hero:SetPoint("TOPRIGHT")
  hero:SetHeight(160)
  UI.Fill(hero, "panel")
  hero.border = UI.Border(hero, "border")
  UI.Fill(hero, "rowAlt", "HIGHLIGHT", 0)
  local accent = hero:CreateTexture(nil, "ARTWORK")
  accent:SetPoint("TOPLEFT"); accent:SetPoint("BOTTOMLEFT"); accent:SetWidth(3)
  accent:SetColorTexture(UI.Color("accent"))
  hero:SetScript("OnEnter", function(self)
    UI.SetBorderColor(self, "borderStrong")
    if self.zone then zoneTooltip(self, self.zone) end
  end)
  hero:SetScript("OnLeave", function(self)
    UI.SetBorderColor(self, "border")
    UI.HideTooltip()
  end)
  o.hero = hero

  hero.kicker = UI.Text(hero, { size = T.size.small, color = "muted", text = "Hoy toca" })
  hero.kicker:SetPoint("TOPLEFT", INSET, -T.pad)
  hero.title = UI.Text(hero, { size = T.size.hero, font = "title" })
  hero.title:SetPoint("TOPLEFT", hero.kicker, "BOTTOMLEFT", 0, -4)
  hero.tag = makeJcJ(hero, hero.title)
  hero.where = UI.Text(hero, { size = T.size.body, color = "muted", wrap = true, valign = "TOP" })
  hero.where:SetPoint("TOPLEFT", hero.title, "BOTTOMLEFT", 0, -6)
  hero.where:SetWidth(leftW)
  hero.levels = UI.Text(hero, { size = T.size.body, color = "muted" })
  hero.levels:SetPoint("TOPLEFT", hero.where, "BOTTOMLEFT", 0, -4)
  -- El motivo queda por debajo de la columna del oro: puede usar todo el ancho.
  hero.reason = UI.Text(hero, { size = T.size.body, wrap = true, valign = "TOP" })
  hero.reason:SetPoint("TOPLEFT", hero.levels, "BOTTOMLEFT", 0, -10)
  hero.reason:SetWidth(UI.ContentWidth() - 2 * INSET)

  hero.earn = makeEarnings(hero, -T.pad - 2)

  hero.risk = UI.Notice(hero, UI.ContentWidth() - 2 * INSET)
  hero.map = UI.Button(hero, "Marcar en el mapa", "primary", 168, 30)
  hero.map:SetPoint("BOTTOMLEFT", INSET, T.pad)
  hero.coords = UI.Text(hero, { size = T.size.small, color = "muted" })
  hero.coords:Hide()
  hero.more = UI.Button(hero, "Ver el botín", "secondary", 120, 30)
  hero.coords:SetPoint("LEFT", hero.more, "RIGHT", 12, 0)

  o.tableTitle = UI.Text(o, { size = T.size.h2, font = "title" })
  o.toggle = UI.Link(o, "Ver todas", function()
    state.all = not state.all
    UI.Refresh("hoy")
  end)

  o.list = UI.List(o, {
    rowH = T.row.tall,
    columns = {
      { title = "", width = 20, align = "RIGHT", kind = "text", get = function(z) return z._rank and tostring(z._rank) or "", "faint" end },
      { title = "Bicho y dónde", width = 208, kind = "two", get = function(z)
        local why = outReason(z)
        local sub = whereText(z)
        if why and state.all then sub = why .. (sub ~= "" and " · " .. sub or "") end
        local short = z.zone or sub
        if why and state.all then short = why .. (z.zone and " · " .. z.zone or "") end
        return UI.SpotTitle(z), sub, z.contested and "JcJ" or nil, short
      end },
      { title = "Niveles", width = 48, align = "RIGHT", kind = "text", get = function(z) return UI.LevelText(z), z.inRange == false and "muted" or "text" end },
      { title = "Por muerte", width = 96, align = "RIGHT", kind = "money", get = function(z) return z.perKill end },
      { title = "Muertes/h", width = 66, align = "RIGHT", kind = "num", get = function(z) return UI.Int(z.killsPerHour or 0) end },
      { title = "Oro por hora", width = 110, align = "RIGHT", kind = "money", get = function(z) return z.goldPerHour end },
      { title = "Fiable", width = 38, align = "RIGHT", kind = "dots", get = function(z) return z.reliability end },
    },
    isMarked = function(_, index) return index == 1 end,
    isDimmed = function(z) return state.all and outReason(z) ~= nil end,
    onClick = function(z)
      state.detail = z.id
      UI.Refresh("hoy")
    end,
    onEnter = zoneTooltip,
  })
  return o
end

local function heroHeight(hero)
  local h = T.pad + 12 + 4 + math.max(26, hero.title:GetStringHeight() or 26) + 6
    + (hero.where:GetStringHeight() or 14) + 4 + (hero.levels:GetStringHeight() or 14) + 10
    + (hero.reason:GetStringHeight() or 14) + T.pad
  return h
end

local function showOverview(p, zones, level)
  local o = p.overview
  p.detail:Hide()
  p.empty:Hide()
  o:Show()
  local top = zones[1]
  local hero = o.hero
  local leftW = UI.ContentWidth() - INSET - RIGHT_W - 2 * T.pad
  hero.zone = top
  setTitle(hero.title, hero.tag, top, leftW)
  hero.where:SetText(whereText(top))
  hero.levels:SetText(UI.Capitalize(levelLine(top, level)))
  hero.reason:SetText(top.reasonShort or top.reason or "")
  setEarnings(hero.earn, top)
  local open = function()
    state.detail = top.id
    UI.Refresh("hoy")
  end
  hero:SetScript("OnClick", open)
  hero.more.onClick = open

  local h = heroHeight(hero)
  h = math.max(h, T.pad + 96)
  hero.risk:ClearAllPoints()
  local alert = alertText(top)
  if alert then
    hero.risk:SetPoint("TOPLEFT", INSET, -h)
    hero.risk:SetPoint("TOPRIGHT", -INSET, -h)
    h = h + hero.risk:Set(alert, "amber") + 12
    hero.risk:Show()
  else
    hero.risk:Hide()
  end
  h = h + 30 + T.pad
  hero:SetHeight(h)

  hero.more:ClearAllPoints()
  if canWaypoint(top) then
    hero.map:Show()
    hero.map:SetLabel("Marcar en el mapa")
    hero.coords:Hide()
    hero.map.onClick = function(btn)
      if UI.MarkOnMap(top) then
        btn:SetLabel("Marcado en el mapa")
      else
        btn:SetLabel("No se puede marcar aquí")
        hero.coords:SetText(coordsText(top) or "")
        hero.coords:Show()
      end
    end
    hero.more:SetPoint("LEFT", hero.map, "RIGHT", T.gap, 0)
  else
    hero.map:Hide()
    hero.coords:Hide()
    hero.more:SetPoint("BOTTOMLEFT", INSET, T.pad)
  end

  for i, z in ipairs(zones) do z._rank = i end

  local y = -h - T.pad - 4
  o.tableTitle:ClearAllPoints()
  o.tableTitle:SetPoint("TOPLEFT", 0, y)
  o.tableTitle:SetText(state.all and "Todas las zonas" or string.format("Las mejores para nivel %d", math.floor(level)))
  o.toggle:ClearAllPoints()
  o.toggle:SetPoint("TOPRIGHT", 0, y + 2)
  o.toggle:SetLabel(state.all and "Solo mi nivel" or "Ver todas")
  o.list:ClearAllPoints()
  o.list:SetPoint("TOPLEFT", 0, y - 26)
  o.list:SetPoint("BOTTOMRIGHT", 0, 0)
  o.list:SetData(zones)
end

local function refresh(p, arg)
  if type(arg) == "table" and arg.zone then state.detail = arg.zone end
  local st = UI.Status()
  local level, main = playerLevel()
  UI.SetContext("")

  local function empty(opts)
    p.overview:Hide()
    p.detail:Hide()
    p.empty:Set(opts)
  end

  if not UI.HasEngine() then
    return empty({ icon = T.icon.ajustes, title = "Falta una parte de Greender",
      text = "El cálculo no se ha cargado. Comprueba el addon para ver qué pasa.",
      button = "Comprobar el addon", onClick = function() UI.Show("ajustes", { diag = true }) end })
  end
  if not st.hasScan then
    return empty({ icon = T.icon.subasta, title = "Primero, mira los precios",
      text = "Ve a la casa de subastas, habla con el subastador y pulsa Escanear. Después Greender te dirá aquí adónde ir.",
      button = "Ir a Subasta", onClick = function() UI.Show("subasta") end })
  end

  if state.detail then
    local z = UI.E("Zone", state.detail, level)
    if type(z) == "table" then
      UI.DB().guide.seen.hoy = true
      return showDetail(p, z)
    end
    state.detail = nil
  end

  local zones = UI.E("Zones", level, { all = state.all }) or {}
  if #zones == 0 then
    if not state.all then
      return empty({ icon = T.icon.hoy, title = "No hay zonas para tu nivel",
        text = string.format("Greender aún no tiene sitios de farmeo para nivel %d. Mira todas las zonas que conoce.", math.floor(level)),
        button = "Ver todas las zonas", onClick = function() state.all = true; UI.Refresh("hoy") end })
    end
    return empty({ icon = T.icon.hoy, title = "Sin zonas de farmeo",
      text = "Los datos del addon no traen zonas. Comprueba el addon.",
      button = "Comprobar el addon", onClick = function() UI.Show("ajustes", { diag = true }) end })
  end
  UI.DB().guide.seen.hoy = true
  showOverview(p, zones, level)
end

UI.Register("hoy", {
  title = "Farmear", icon = T.icon.hoy, order = 1,
  Build = function(p)
    p.overview = buildOverview(p)
    p.detail = buildDetail(p)
    p.empty = UI.Empty(p)
    p.empty:SetPoint("TOPLEFT", 0, -80)
    p.empty:SetPoint("BOTTOMRIGHT")
  end,
  Refresh = refresh,
})

function UI.ShowZone(id)
  state.detail = id
  UI.Show("hoy")
end
