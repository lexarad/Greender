local ADDON, ns = ...
local UI = ns.UI
local T = UI.T

-- Panel junto a la subasta: un botón verde, el progreso y, al acabar, el paso siguiente.
-- No toca la ventana de la subasta ni los botones de Blizzard ni de otros addons.

local PANEL_W, PANEL_H, PANEL_DONE_H = 232, 150, 44
local ROW_H = 42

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

  -- Vender y Suaper, siempre a la vista junto a la subasta para acceder en un clic.
  local function row(title, above, open)
    local b = CreateFrame("Button", nil, panel)
    b:SetSize(PANEL_W - 24, ROW_H)
    b._bg = UI.Fill(b, "panel")
    UI.Border(b, "border")
    b:SetPoint("TOPLEFT", above, "BOTTOMLEFT", 0, -10)
    b.title = UI.Text(b, { size = T.size.body, font = "title", text = title })
    b.title:SetPoint("TOPLEFT", 10, -6)
    b.detail = UI.Text(b, { size = T.size.small, color = "muted" })
    b.detail:SetPoint("BOTTOMLEFT", 10, 6)
    b.detail:SetPoint("RIGHT", -10, 0)
    b:SetScript("OnEnter", function(self) UI.SetBorderColor(self, "borderStrong") end)
    b:SetScript("OnLeave", function(self) UI.SetBorderColor(self, "border") end)
    b:SetScript("OnClick", function() ns.Try("ui-panel-row", open) end)
    return b
  end
  panel.sell = row("Vender", panel.text, function() UI.OpenSellFromAH() end)
  panel.sell.detail:SetText("Elige qué poner a la venta  ›")
  UI.SetTextColor(panel.sell.detail, "accent")
  panel.deMats = row("Vender desencantado", panel.sell, function() UI.OpenSellMaterials() end)
  panel.deBuy = row("Comprar verdes", panel.deMats, function() UI.OpenDisenchantBuyFromAH() end)
  panel.suaper = row("Suaper", panel.deBuy, function() UI.OpenSuaperFromAH() end)

  panel.done = UI.Button(panel, "Listo. Ver cómo ganar", "primary", PANEL_W - 24, 32, function()
    UI.Show("ganar")
  end)
  panel.done:SetPoint("BOTTOMLEFT", 12, 12)
  panel.done:Hide()
  -- Nace oculto: SyncPanel lo enseña y lo ancla a la vez.
  panel:Hide()
end

-- Reventas del último escaneo para la fila de Suaper: «N reventas · X», o nil sin escaneo.
local function suaperSummary()
  local r = UI.Suaper and UI.Suaper.Resale() or nil
  if not (r and r.hasScan) then return nil end
  local n, total = 0, 0
  for _, list in ipairs({ r.shop or {}, r.flip or {} }) do
    for _, row in ipairs(list) do
      n = n + 1
      total = total + (tonumber(row.profit) or 0)
    end
  end
  if n == 0 then return UI.Paint("Hoy no hay reventas", "muted") end
  -- En oro redondo: es un resumen, la cuenta exacta está en Suaper.
  if total >= 10000 then total = math.floor(total / 10000) * 10000 end
  return (n == 1 and "1 reventa" or (UI.Int(n) .. " reventas")) .. " · " .. UI.Money(total, T.size.small)
end

local function paintSuaper(busy)
  local row = panel.suaper
  if busy then
    row.detail:SetText("Suaper se llenará al terminar")
    UI.SetTextColor(row.detail, "muted")
    return
  end
  local text = suaperSummary()
  row.detail:SetText(text and (text .. "  ›") or "Escanea para buscar reventas")
  UI.SetTextColor(row.detail, text and "accent" or "muted")
end

local function paintDisenchantRows()
  if panel.deMats then
    local mats = ns.Sell and ns.Sell.DisenchantMaterials and ns.Sell.DisenchantMaterials() or nil
    if mats and mats.types > 0 then
      local label = mats.types == 1 and "1 material" or (UI.Int(mats.types) .. " materiales")
      panel.deMats.detail:SetText(label .. " (" .. UI.Int(mats.units) .. ")  ›")
      UI.SetTextColor(panel.deMats.detail, "accent")
    else
      panel.deMats.detail:SetText("Materiales en bolsas  ›")
      UI.SetTextColor(panel.deMats.detail, "muted")
    end
  end
  if panel.deBuy then
    local canDE = UI.E("CanDisenchant")
    local st = ns.Buy and ns.Buy.Stats and ns.Buy.Stats() or nil
    if not canDE then
      panel.deBuy.detail:SetText("Requiere Encantamiento")
      UI.SetTextColor(panel.deBuy.detail, "muted")
    elseif st and st.remaining > 0 then
      local word = st.remaining == 1 and " hueco libre  ›" or " huecos libres  ›"
      panel.deBuy.detail:SetText("Llenar " .. UI.Int(st.remaining) .. word)
      UI.SetTextColor(panel.deBuy.detail, "accent")
    elseif st and st.pending > 0 then
      panel.deBuy.detail:SetText(UI.Int(st.pending) .. " en el buzón  ›")
      UI.SetTextColor(panel.deBuy.detail, "amber")
    else
      panel.deBuy.detail:SetText("Sin huecos libres ahora")
      UI.SetTextColor(panel.deBuy.detail, "muted")
    end
  end
end

local function paintPanel()
  if not panel or not panel:IsShown() then return end
  local sc = UI.ScanState()
  paintSuaper(sc.busy)
  paintDisenchantRows()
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
  local h = math.max(PANEL_H, 106 + math.ceil(panel.text:GetStringHeight() or 14) + 14) + 4 * (ROW_H + 10)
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

-- Pestaña «Suaper» bajo la subasta ------------------------------------------------------------
-- Botón propio dentro de un marco propio hijo de AuctionHouseFrame (como LibAHTab de Auctionator), anclado a la
-- última pestaña visible, de Blizzard o de Auctionator. No entra en AuctionHouseFrame.Tabs y las PanelTemplates_*
-- solo tocan este botón: el marco de Blizzard no queda contaminado. Su OnClick sustituye al de la plantilla,
-- que cambiaría el modo de la subasta.
local TAB_TEMPLATE = "AuctionHouseFrameDisplayModeTabTemplate"
local ahTab

-- Abre una sección al lado de la subasta, sin taparla si cabe.
local function openBeside(id)
  UI.Show(id)
  if AuctionHouseFrame and UI.PlaceBeside then UI.PlaceBeside(AuctionHouseFrame) end
end
function UI.OpenSuaperFromAH() openBeside("suaper") end
function UI.OpenSellFromAH() openBeside("vender") end
function UI.OpenSellMaterials()
  UI.Show("vender", { materials = true })
  if AuctionHouseFrame and UI.PlaceBeside then UI.PlaceBeside(AuctionHouseFrame) end
end
function UI.OpenDisenchantBuyFromAH()
  UI.Show("ganar", { view = "disenchant" })
  if AuctionHouseFrame and UI.PlaceBeside then UI.PlaceBeside(AuctionHouseFrame) end
end

local function shownLast(list)
  local last
  for _, t in ipairs(type(list) == "table" and list or {}) do
    if type(t) == "table" and t.IsShown and t:IsShown() then last = t end
  end
  return last
end

-- Las de Auctionator van detrás de las de Blizzard: si hay alguna visible, la nuestra va detrás de esa.
local function lastTab()
  local lib = type(LibStub) == "table" and type(LibStub.GetLibrary) == "function"
    and LibStub:GetLibrary("LibAHTab-1-0", true) or nil
  local state = type(lib) == "table" and lib.internalState or nil
  return shownLast(state and state.Tabs) or shownLast(AuctionHouseFrame.Tabs)
end

local function tabOffset()
  -- Lo mismo que LibAHTab: 3 px en el cliente moderno (Forever es CAMELOT), -14 en los clásicos.
  local id = WOW_PROJECT_ID
  if id ~= nil and (id == WOW_PROJECT_MAINLINE or id == WOW_PROJECT_CAMELOT) then return 3 end
  return -14
end

local function buildTab()
  local holder = CreateFrame("Frame", nil, AuctionHouseFrame)
  holder:SetSize(10, 10)
  local ok, b = pcall(CreateFrame, "Button", "GreenderAuctionTab", holder, TAB_TEMPLATE)
  if ok and b then
    b:SetText("Suaper")
    if type(PanelTemplates_TabResize) == "function" then pcall(PanelTemplates_TabResize, b, 20, nil, 70) end
    if type(PanelTemplates_DeselectTab) == "function" then pcall(PanelTemplates_DeselectTab, b) end
    b:SetScript("OnClick", function() ns.Try("ui-ah-tab", UI.OpenSuaperFromAH) end)
  else
    -- Sin la plantilla de Blizzard: un botón de Greender en el mismo sitio.
    b = UI.Button(holder, "Suaper", "secondary", 90, 30, UI.OpenSuaperFromAH)
  end
  b.holder = holder
  return b
end

local function anchorTab()
  if not (AuctionHouseFrame and AuctionHouseFrame:IsShown()) then return end
  if not ahTab then
    ahTab = buildTab()
    UI.AuctionTab = ahTab
  end
  local last = lastTab()
  ahTab:ClearAllPoints()
  if last then
    ahTab:SetPoint("TOPLEFT", last, "TOPRIGHT", tabOffset(), 0)
  else
    ahTab:SetPoint("TOPLEFT", AuctionHouseFrame, "BOTTOMLEFT", 20, 2)
  end
  ahTab:Show()
end

-- Auctionator crea sus pestañas al abrir la subasta, a veces después que nosotros: se vuelve a anclar luego.
ns.Listen("ah", "ui-ah-tab", function(open)
  if not open then return end
  ns.Try("ui-ah-tab", anchorTab)
  for _, delay in ipairs({ 0, 0.5, 2 }) do
    ns.After(delay, "ui-ah-tab-" .. delay, function() ns.Try("ui-ah-tab", anchorTab) end)
  end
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
