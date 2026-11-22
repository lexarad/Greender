local ADDON, ns = ...
local UI = ns.UI
local T = UI.T

-- Panel junto a la subasta: un botón verde, el progreso y, al acabar, el paso siguiente.
-- No toca la ventana de la subasta ni los botones de Blizzard ni de otros addons.

local PANEL_W, PANEL_H, PANEL_DONE_H = 232, 150, 44

local panel

local function buildPanel()
  panel = UI.Frame(UIParent, "bg", "borderStrong", "GreenderAuctionPanel")
  panel:SetSize(PANEL_W, PANEL_H)
  -- Por encima de la ventana principal (HIGH) cuando ambas se cruzan.
  panel:SetFrameStrata("DIALOG")
  panel:SetToplevel(true)
  panel:EnableMouse(true)

  panel.logo = panel:CreateTexture(nil, "ARTWORK")
  panel.logo:SetSize(20, 20)
  panel.logo:SetTexture(T.tex.logo)
  panel.logo:SetPoint("TOPLEFT", 12, -10)
  panel.title = UI.Text(panel, { size = T.size.h2, font = "title", text = "Greender" })
  panel.title:SetPoint("LEFT", panel.logo, "RIGHT", 8, 0)
  panel.open = UI.Link(panel, "Abrir", function() UI.Show("subasta") end)
  panel.open:SetPoint("TOPRIGHT", -10, -11)

  panel.scan = UI.Button(panel, "Escanear", "primary", PANEL_W - 24, 40, function() ns.StartBest() end)
  panel.scan:SetPoint("TOPLEFT", 12, -40)

  panel.bar = UI.Bar(panel, 6)
  panel.bar:SetPoint("TOPLEFT", panel.scan, "BOTTOMLEFT", 0, -12)
  panel.bar:SetPoint("TOPRIGHT", panel.scan, "BOTTOMRIGHT", 0, -12)
  panel.text = UI.Text(panel, { size = T.size.small, color = "muted", wrap = true, valign = "TOP" })
  panel.text:SetPoint("TOPLEFT", panel.bar, "BOTTOMLEFT", 0, -8)
  panel.text:SetWidth(PANEL_W - 24)

  panel.done = UI.Button(panel, "Listo. Ver qué farmear", "primary", PANEL_W - 24, 32, function()
    UI.Show("hoy")
  end)
  panel.done:SetPoint("BOTTOMLEFT", 12, 12)
  panel.done:Hide()
  -- Nace oculto: SyncPanel lo enseña y lo ancla a la vez.
  panel:Hide()
end

local function paintPanel()
  if not panel or not panel:IsShown() then return end
  local sc = UI.ScanState()
  panel.scan:SetActive(sc.active)
  panel.scan:SetLabel(sc.label)
  local prog = UI.progress
  local failure = not sc.busy and UI.failure
  panel.failure = failure and true or false
  UI.SetTextColor(panel.text, failure and "amber" or "muted")
  if failure then
    panel.bar:SetValue(0)
    panel.text:SetText(failure.text)
    panel.done:Hide()
  elseif sc.busy then
    panel.done:Hide()
    if prog then
      panel.text:SetText(prog.text or "")
      panel.bar:SetValue(prog.fraction or 0)
    end
  elseif sc.fresh then
    panel.bar:SetValue(1)
    panel.text:SetText(sc.caption)
    panel.done:Show()
  elseif panel.finished then
    panel.bar:SetValue(1)
    local wait = sc.quick and sc.caption and ("\n" .. sc.caption) or ""
    panel.text:SetText((prog and prog.text or "") .. wait)
    panel.done:Show()
  else
    panel.bar:SetValue(0)
    panel.text:SetText(sc.caption)
    panel.done:Hide()
  end
  -- El texto empieza a 106 px del borde de arriba y tiene sitio para dos líneas; el panel crece si hace falta.
  local h = math.max(PANEL_H, 106 + math.ceil(panel.text:GetStringHeight() or 14) + 14)
  if panel.done:IsShown() then h = h + PANEL_DONE_H end
  panel:SetHeight(h)
end

local ANCHOR_TRIES = 5

-- La ventana de la subasta de Blizzard se carga a demanda: puede no existir aún cuando llega
-- AUCTION_HOUSE_SHOW. Se reintenta en los fotogramas siguientes antes de dejar el panel suelto.
local function anchorPanel(tries)
  if not panel or not panel:IsShown() then return end
  panel:ClearAllPoints()
  if AuctionHouseFrame then
    panel:SetPoint("TOPLEFT", AuctionHouseFrame, "TOPRIGHT", 6, -24)
    return
  end
  panel:SetPoint("CENTER", UIParent, "CENTER", 300, 100)
  if tries < ANCHOR_TRIES and C_Timer and C_Timer.After then
    C_Timer.After(0, function() ns.Try("ui-panel-anchor", anchorPanel, tries + 1) end)
  end
end

local startIdleTick

-- El panel se ve con la subasta abierta y la ventana de Greender cerrada: si no, la tapaba.
function UI.SyncPanel()
  local window = UI.IsOpen()
  if ns.ahOpen and not window then
    if not panel then buildPanel() end
    if not panel:IsShown() then
      panel:Show()
      anchorPanel(0)
    end
    paintPanel()
    startIdleTick()
  elseif panel then
    panel:Hide()
  end
end

ns.Listen("ah", "ui-panel", function(open)
  if open and panel then panel.finished = false end
  UI.SyncPanel()
end)
ns.Listen("scan-start", "ui-panel", function()
  UI.failure = nil
  if panel then panel.finished = false end
  paintPanel()
end)
ns.Listen("scan-progress", "ui-panel", paintPanel)
ns.Listen("scan-failed", "ui-panel", function(reason)
  UI.NoteFailure(reason)
  if panel then panel.finished = false end
  paintPanel()
end)
ns.Listen("scan-finished", "ui-panel", function()
  if panel then panel.finished = true end
  paintPanel()
end)

-- La espera del escaneo completo cambia sola con el tiempo: el panel la cuenta en vivo.
local IDLE_TICK = 5
local idleTicking = false
local function tickIdle()
  if not panel or not panel:IsShown() then idleTicking = false return end
  paintPanel()
  ns.After(IDLE_TICK, "ui-idle", tickIdle)
end
startIdleTick = function()
  if idleTicking then return end
  idleTicking = true
  ns.After(IDLE_TICK, "ui-idle", tickIdle)
end

-- Indicador de sesión de farmeo -------------------------------------------------------------

local tracker
local TRACK_W, TRACK_H = 260, 26

local function buildTracker()
  tracker = UI.Frame(UIParent, "bg", "border")
  tracker:SetSize(TRACK_W, TRACK_H)
  tracker:SetMovable(true)
  tracker:EnableMouse(true)
  tracker:RegisterForDrag("LeftButton")
  tracker:SetClampedToScreen(true)
  tracker:SetScript("OnDragStart", function(self)
    self.dragged = true
    self:StartMoving()
  end)
  tracker:SetScript("OnDragStop", function(self)
    self:StopMovingOrSizing()
    local point, _, _, x, y = self:GetPoint()
    if point then UI.DB().trackerPos = { point, math.floor((x or 0) + 0.5), math.floor((y or 0) + 0.5) } end
  end)
  -- Soltar tras arrastrar también dispara OnMouseUp: ese no abre nada.
  tracker:SetScript("OnMouseDown", function(self) self.dragged = false end)
  tracker:SetScript("OnMouseUp", function(self, mouse)
    if self.dragged then
      self.dragged = false
      return
    end
    if mouse == "LeftButton" then ns.Show("sesion") end
  end)
  tracker:SetScript("OnEnter", function(self)
    UI.TextTooltip(self, "Sesión de farmeo", { "Clic: ver la sesión.", "Arrastrar: mover." })
  end)
  tracker:SetScript("OnLeave", UI.HideTooltip)
  local pos = UI.DB().trackerPos
  if type(pos) == "table" and pos[1] then
    tracker:SetPoint(pos[1], UIParent, pos[1], tonumber(pos[2]) or 0, tonumber(pos[3]) or 0)
  else
    tracker:SetPoint("TOP", UIParent, "TOP", 0, -120)
  end
  tracker.dot = tracker:CreateTexture(nil, "ARTWORK")
  tracker.dot:SetSize(8, 8)
  tracker.dot:SetPoint("LEFT", 10, 0)
  tracker.dot:SetColorTexture(UI.Color("accent"))
  tracker.text = UI.Text(tracker, { size = T.size.small, font = "num" })
  tracker.text:SetPoint("LEFT", tracker.dot, "RIGHT", 8, 0)
  tracker.text:SetPoint("RIGHT", -10, 0)
end

local ticking = false

-- Sesión en curso valorada por el motor: { kills, seconds, value, perHour } en cobre, o nil.
-- Sin motor o con datos raros se usa lo que cuenta el addon (solo monedas).
function UI.ActiveSession()
  local a = UI.E("ActiveSession")
  if type(a) ~= "table" or type(a.kills) ~= "number" or type(a.seconds) ~= "number" or type(a.value) ~= "number" then
    return nil
  end
  return { kills = a.kills, seconds = a.seconds, value = a.value, perHour = type(a.perHour) == "number" and a.perHour or nil }
end

local function trackerText(s)
  local a = UI.ActiveSession()
  if a then
    local text = string.format("%s  ·  %s muertes  ·  %s", UI.Minutes(a.seconds / 60), UI.Int(a.kills),
      UI.Money(a.value, T.size.small))
    if a.perHour and a.value > 0 then text = text .. "  ·  " .. UI.Money(a.perHour, T.size.small) .. "/h" end
    return text
  end
  local k = s.killCounts or {}
  local kills = math.max(k.died or 0, k.xp or 0, k.loot or 0)
  return string.format("%s  ·  %s muertes  ·  %s", UI.Minutes((time() - (s.start or time())) / 60),
    UI.Int(kills), UI.Money(s.lootMoney or 0, T.size.small))
end

local function updateTracker()
  local s = GreenderDB and GreenderDB.activeSession
  if not s then
    if tracker then tracker:Hide() end
    return
  end
  if not tracker then buildTracker() end
  tracker.text:SetText(trackerText(s))
  -- Con el valor por hora el texto es más largo: el contador crece en vez de cortarlo.
  tracker:SetWidth(math.max(TRACK_W, math.ceil(tracker.text:GetStringWidth() or 0) + 40))
  tracker:Show()
  if not ticking then
    ticking = true
    ns.After(5, "ui-tracker", function()
      ticking = false
      updateTracker()
    end)
  end
end

ns.Listen("session", "ui-tracker", updateTracker)
ns.On("PLAYER_ENTERING_WORLD", "ui", function()
  ns.After(1, "ui-tracker", updateTracker)
end)
