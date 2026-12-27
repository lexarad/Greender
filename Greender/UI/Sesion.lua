local ADDON, ns = ...
local UI = ns.UI
local T = UI.T

local LIVE_H = 148
local IDLE_H = 92
local AUTO_H = 52
local TICK = 1
local ENGINE_EVERY = 30

-- Las celdas de dinero caben con tres monedas: las de texto ceden el ancho.
local TILES = {
  { key = "minutes", label = "Tiempo", weight = 0.8 },
  { key = "kills", label = "Muertes", weight = 0.7 },
  { key = "money", label = "Dinero", weight = 1.15 },
  { key = "loot", label = "Valor del botín", weight = 1.15 },
  { key = "perHour", label = "Oro por hora", weight = 1.2 },
}

local function spotTitle(name)
  return name and UI.SpotTitle({ name = name }) or nil
end

local function rawKills(s)
  local k = s.killCounts or {}
  return math.max(k.died or 0, k.xp or 0, k.loot or 0)
end

local function liveValues()
  local raw = GreenderDB and GreenderDB.activeSession
  if not raw then return nil end
  local list = UI.E("Sessions") or {}
  local eng = list[1] and list[1].active and list[1] or {}
  local minutes = (time() - (raw.start or time())) / 60
  local money = eng.money or raw.lootMoney or 0
  -- lootValue del motor ya incluye las monedas, y su perHour divide por el tiempo hasta el último
  -- saqueo, no hasta ahora (22-11: 13 p en 8 min salían a 2 o 31 p/h). Aquí todo sale del mismo reloj.
  local total = eng.lootValue
  local loot = total and math.max(0, total - money) or nil
  local perHour = total and minutes >= 1 and total * 60 / minutes or nil
  local kills = math.max(eng.kills or 0, rawKills(raw))
  -- Las mismas cifras que el contador flotante: el motor valora el botín y suma las monedas.
  local act = UI.ActiveSession()
  if act then
    minutes, kills, perHour = act.seconds / 60, act.kills, act.perHour
    loot = math.max(0, act.value - money)
  end
  return {
    start = raw.start, zone = raw.currentZone or raw.zone, spot = spotTitle(eng.spotName),
    minutes = minutes, kills = kills, money = money, loot = loot, perHour = perHour,
  }
end

local function build(p)
  local live = UI.Card(p)
  live:SetPoint("TOPLEFT")
  live:SetPoint("TOPRIGHT")
  live:SetHeight(LIVE_H)
  live.dot = live:CreateTexture(nil, "ARTWORK")
  live.dot:SetSize(10, 10)
  live.dot:SetPoint("TOPLEFT", T.pad, -T.pad - 5)
  live.title = UI.Text(live, { size = T.size.h1, font = "title" })
  live.title:SetPoint("TOPLEFT", T.pad + 18, -T.pad)
  live.sub = UI.Text(live, { size = T.size.small, color = "muted" })
  live.sub:SetPoint("TOPLEFT", live.title, "BOTTOMLEFT", 0, -5)
  live.button = UI.Button(live, "", "primary", 150, 32)
  live.button:SetPoint("TOPRIGHT", -T.pad, -T.pad)

  local avail = UI.ContentWidth() - 2 * T.pad - (#TILES - 1) * T.gap
  local total = 0
  for _, def in ipairs(TILES) do total = total + def.weight end
  live.tiles = {}
  local x = T.pad
  for i, def in ipairs(TILES) do
    local w = i == #TILES and (UI.ContentWidth() - T.pad - x) or math.floor(avail * def.weight / total)
    local t = UI.Frame(live, "panel2")
    t:SetSize(w, 60)
    t:SetPoint("BOTTOMLEFT", x, T.pad)
    x = x + w + T.gap
    t.label = UI.Text(t, { size = T.size.small, color = "muted", text = def.label })
    t.label:SetPoint("TOPLEFT", 10, -9)
    t.value = UI.Text(t, { size = T.size.h1, font = "num" })
    t.value:SetPoint("BOTTOMLEFT", 10, 9)
    t.value:SetPoint("RIGHT", -6, 0)
    live.tiles[def.key] = t
  end
  live.idle = UI.Text(live, { size = T.size.body, color = "muted", wrap = true })
  live.idle:SetPoint("BOTTOMLEFT", T.pad, T.pad + 2)
  live.idle:SetPoint("RIGHT", -T.pad, 0)
  p.live = live

  local auto = UI.Card(p)
  auto:SetPoint("TOPLEFT", live, "BOTTOMLEFT", 0, -T.gap)
  auto:SetPoint("TOPRIGHT", live, "BOTTOMRIGHT", 0, -T.gap)
  auto:SetHeight(AUTO_H)
  auto.switch = UI.Switch(auto, function(on)
    if ns.SetAutoSession then ns.SetAutoSession(on) end
  end)
  auto.switch:SetPoint("LEFT", T.pad, 0)
  auto.label = UI.Text(auto, { text = "Empezar sola al saquear el primer bicho" })
  auto.label:SetPoint("TOPLEFT", auto.switch, "TOPRIGHT", 12, 2)
  auto.hint = UI.Text(auto, { size = T.size.small, color = "muted" })
  auto.hint:SetPoint("TOPLEFT", auto.label, "BOTTOMLEFT", 0, -3)
  auto.hint:SetText(string.format("Se cierra sola tras %d min sin saquear. Si saqueas menos de %d bichos, no se guarda.",
    math.floor((ns.IDLE_CLOSE or 600) / 60), ns.MIN_AUTO_CORPSES or 5))
  p.auto = auto

  p.histTitle = UI.Text(p, { size = T.size.h2, font = "title", text = "Tus sesiones" })
  p.histTitle:SetPoint("TOPLEFT", auto, "BOTTOMLEFT", 0, -T.pad - 4)
  p.list = UI.List(p, {
    rowH = T.row.h,
    columns = {
      { title = "Cuándo", width = 92, kind = "text", get = function(s) return s.start and date("%d/%m %H:%M", s.start) or "", "muted" end },
      { title = "Dónde", width = 158, kind = "text", get = function(s) return spotTitle(s.spotName) or s.zone or "?" end },
      { title = "Duración", width = 70, align = "RIGHT", kind = "num", get = function(s) return UI.Minutes(s.minutes) end },
      { title = "Muertes", width = 56, align = "RIGHT", kind = "num", get = function(s) return UI.Int(s.kills or 0) end },
      { title = "Ganado", width = 108, align = "RIGHT", kind = "money", get = function(s) return (s.money or 0) + (s.lootValue or 0) end },
      { title = "Oro por hora", width = 108, align = "RIGHT", kind = "money", get = function(s) return s.perHour end },
    },
    onEnter = function(row, s)
      local lines = {}
      lines[#lines + 1] = { "Dinero recogido", UI.Money(s.money or 0) }
      lines[#lines + 1] = { "Valor del botín", UI.Money(s.lootValue or 0) }
      for i, it in ipairs(s.items or {}) do
        if i > 8 then break end
        lines[#lines + 1] = { (it.name or "?") .. " ×" .. math.floor(it.count or 1), UI.Money(it.total or 0) }
      end
      UI.TextTooltip(row, spotTitle(s.spotName) or s.zone or "Sesión", lines)
    end,
  })
  p.list:SetPoint("TOPLEFT", p.histTitle, "BOTTOMLEFT", 0, -10)
  p.list:SetPoint("BOTTOMRIGHT")
  p.empty = UI.Empty(p)
  p.empty:SetPoint("TOPLEFT", auto, "BOTTOMLEFT", 0, -T.pad)
  p.empty:SetPoint("BOTTOMRIGHT")

  p.elapsed, p.sinceEngine = 0, 0
  p:SetScript("OnUpdate", function(self, dt)
    self.elapsed = self.elapsed + (dt or 0)
    if self.elapsed < TICK then return end
    self.sinceEngine = self.sinceEngine + self.elapsed
    self.elapsed = 0
    if not (GreenderDB and GreenderDB.activeSession) then return end
    -- El motor guarda en caché: durante una sesión se le pide recalcular cada medio minuto.
    if self.sinceEngine >= ENGINE_EVERY then
      self.sinceEngine = 0
      UI.E("Invalidate", "sessions")
    end
    ns.Try("ui-session-tick", UI.SessionTick, self)
  end)
end

function UI.SessionTick(p)
  local v = liveValues()
  if not v then return end
  local tiles = p.live.tiles
  tiles.minutes.value:SetText(UI.Minutes(v.minutes))
  tiles.kills.value:SetText(UI.Int(v.kills))
  UI.SetMoney(tiles.money.value, v.money)
  UI.SetMoney(tiles.loot.value, v.loot)
  UI.SetMoney(tiles.perHour.value, v.perHour)
end

local function refresh(p)
  local live = p.live
  local active = GreenderDB and GreenderDB.activeSession
  local autoOn = ns.AutoSessionEnabled and ns.AutoSessionEnabled() or false
  p.auto.switch:SetOn(autoOn)

  if active then
    local v = liveValues()
    live:SetHeight(LIVE_H)
    live.dot:SetColorTexture(UI.Color("accent"))
    live.title:SetText("Sesión en marcha")
    live.sub:SetText(string.format("%s · desde las %s", v.spot or v.zone or "?", date("%H:%M", v.start)))
    live.button:SetKind("danger")
    live.button:SetLabel("Terminar sesión")
    live.button.onClick = function()
      if ns.StopSession then ns.StopSession("botón") end
    end
    for _, t in pairs(live.tiles) do t:Show() end
    live.idle:Hide()
    UI.SessionTick(p)
    UI.SetContext(UI.Paint("Contando", "accent"))
  else
    live:SetHeight(IDLE_H)
    live.dot:SetColorTexture(UI.Color("faint"))
    live.title:SetText("No hay ninguna sesión en marcha")
    live.sub:SetText("")
    live.button:SetKind("primary")
    live.button:SetLabel("Empezar ahora")
    live.button.onClick = function()
      if ns.StartSession then ns.StartSession() end
    end
    for _, t in pairs(live.tiles) do t:Hide() end
    live.idle:SetText(autoOn and "Ve a farmear: Greender empieza a contar solo cuando saquees el primer bicho."
      or "Pulsa «Empezar ahora» antes de ponerte a farmear, o enciende el arranque automático.")
    live.idle:Show()
    UI.SetContext("")
  end

  local past = {}
  for _, s in ipairs(UI.E("Sessions") or {}) do
    if not s.active then past[#past + 1] = s end
  end
  if #past == 0 then
    p.list:Hide()
    p.histTitle:Hide()
    p.empty:Set({ icon = T.icon.sesion, title = "Aún no hay sesiones guardadas",
      text = "Ve a la zona que te dice Farmear y mata bichos. Greender cuenta solo lo que ganas.",
      button = "Ver adónde ir", onClick = function() UI.Show("hoy") end })
  else
    p.empty:Hide()
    p.histTitle:Show()
    p.list:Show()
    p.list:SetData(past)
  end
end

UI.Register("sesion", {
  title = "Sesión", icon = T.icon.sesion, order = 4,
  Build = build,
  Refresh = refresh,
})
