local ADDON, ns = ...
local UI = ns.UI
local T = UI.T

UI.sections = {}
UI.order = {}

-- Estado propio en GreenderDB.ui ----------------------------------------------------------

function UI.DB()
  if not GreenderDB then return {} end
  local db = GreenderDB.ui
  if type(db) ~= "table" then
    db = {}
    GreenderDB.ui = db
  end
  db.minimap = db.minimap or {}
  db.guide = db.guide or {}
  db.guide.seen = db.guide.seen or {}
  return db
end

ns.Listen("db-ready", "ui", function() UI.DB() end)

-- Acceso protegido al motor: si falta o falla, la pantalla enseña su estado vacío.
local failed = {}

function UI.E(name, ...)
  local E = ns.Engine
  local fn = type(E) == "table" and E[name]
  if type(fn) ~= "function" then return nil end
  local args = { n = select("#", ...), ... }
  local stack
  local ok, a, b = xpcall(function() return fn(unpack(args, 1, args.n)) end, function(err)
    stack = debugstack and debugstack(2) or ""
    return err
  end)
  if not ok then
    if not failed[name] then
      failed[name] = true
      ns.RecordError("Engine." .. name, a, stack)
    end
    return nil
  end
  return a, b
end

function UI.HasEngine()
  return type(ns.Engine) == "table"
end

-- Lo que cambia sin que el motor lo sepa (subasta abierta, sesión, escaneo) se lee en vivo.
function UI.Status()
  local src = UI.E("Status")
  local st = {}
  if type(src) == "table" then
    for k, v in pairs(src) do st[k] = v end
  else
    local scans = GreenderDB and GreenderDB.scans or {}
    local last = scans[#scans]
    st.hasScan = last ~= nil
    st.scanTime = last and last.time
    st.scanAge = last and (time() - last.time)
    st.scanItems = last and last.itemCount or 0
    st.scanBy = last and last.char
    st.scanMode = last and last.mode
    st.scanPartial = last and last.partial or false
    st.sessionsCount = GreenderDB and #GreenderDB.sessions or 0
  end
  st.ahOpen = ns.ahOpen and true or false
  st.sessionActive = GreenderDB and GreenderDB.activeSession ~= nil or false
  st.busy = ns.IsBusy and ns.IsBusy() or false
  st.busyKind = ns.BusyKind and ns.BusyKind() or nil
  if ns.ReplicateWait then st.fullScanWait = ns.ReplicateWait() end
  if ns.HasAPI then st.canFullScan = ns.HasAPI("C_AuctionHouse.ReplicateItems") end
  return st
end

-- Lo que dice y hace el botón principal de escanear (panel y sección Subasta).
-- Con un completo propio reciente no escanea: el servidor solo dejaría hacer el rápido, que es peor.
function UI.ScanState()
  local busy = ns.IsBusy and ns.IsBusy() or false
  if busy then return { label = "Escaneando…", active = false, busy = true } end
  local fresh, wait = nil, 0
  if ns.FreshFullScan then fresh, wait = ns.FreshFullScan() end
  if fresh then
    local age = time() - (fresh.finished or fresh.time or time())
    local ago = age < 90 and "hace un momento" or string.format("hace %d min", math.floor(age / 60))
    return { label = "Precios al día", active = false, fresh = true,
      caption = string.format("Escaneado %s. Podrás repetirlo en %d min.", ago, math.ceil(wait / 60)) }
  end
  local api = not ns.HasAPI or ns.HasAPI("C_AuctionHouse.ReplicateItems")
  wait = ns.ReplicateWait and ns.ReplicateWait() or 0
  if not api then
    return { label = "Escaneo rápido", active = true, quick = true,
      caption = "Este cliente solo permite el escaneo rápido. Tarda un minuto y solo lee." }
  end
  if wait > 0 then
    return { label = "Escaneo rápido", active = true, quick = true,
      caption = string.format("El completo estará en %d min. Solo lee precios.", math.ceil(wait / 60)) }
  end
  return { label = "Escanear", active = true, caption = "Mira todos los precios. Tarda un minuto. Solo lee." }
end

function UI.Main()
  local main = UI.E("Main")
  if type(main) == "table" then return main end
  local st = UI.Status()
  if type(st.main) == "table" then return st.main end
  return nil
end

-- Secciones ---------------------------------------------------------------------------------

-- def = { title, icon, order, bottom = bool, Build(page), Refresh(page, arg) }
function UI.Register(id, def)
  def.id = id
  UI.sections[id] = def
  UI.order[#UI.order + 1] = def
  table.sort(UI.order, function(a, b) return (a.order or 99) < (b.order or 99) end)
end

local main, current
local nav = {}

local function sound(kit)
  if PlaySound and SOUNDKIT and SOUNDKIT[kit] then pcall(PlaySound, SOUNDKIT[kit]) end
end

local function savePosition()
  local point, _, _, x, y = main:GetPoint()
  if point then UI.DB().pos = { point, math.floor((x or 0) + 0.5), math.floor((y or 0) + 0.5) } end
end

local function restorePosition()
  main:ClearAllPoints()
  local pos = UI.DB().pos
  if type(pos) == "table" and pos[1] then
    main:SetPoint(pos[1], UIParent, pos[1], tonumber(pos[2]) or 0, tonumber(pos[3]) or 0)
  else
    main:SetPoint("CENTER", UIParent, "CENTER", 0, 40)
  end
end

-- Abierta desde la subasta: si la ventana la tapa y a su derecha cabe entera, se pone ahí. No se guarda:
-- la posición guardada sigue siendo la que el jugador eligió arrastrando.
function UI.PlaceBeside(target)
  if not (main and main:IsShown() and target and target.IsShown and target:IsShown()) then return false end
  local ms, ts, us = main:GetEffectiveScale(), target:GetEffectiveScale(), UIParent:GetEffectiveScale()
  local tl, tr, tt, tb = target:GetLeft(), target:GetRight(), target:GetTop(), target:GetBottom()
  local ml, mr, mt, mb = main:GetLeft(), main:GetRight(), main:GetTop(), main:GetBottom()
  local sw, sh = UIParent:GetWidth(), UIParent:GetHeight()
  if not (tl and tr and tt and tb and ml and mr and mt and mb and sw and sh) then return false end
  -- Todo a píxeles de pantalla
  tl, tr, tt, tb = tl * ts, tr * ts, tt * ts, tb * ts
  ml, mr, mt, mb = ml * ms, mr * ms, mt * ms, mb * ms
  sw, sh = sw * us, sh * us
  local covers = ml < tr and mr > tl and mb < tt and mt > tb
  if not covers then return false end
  local w, h = mr - ml, mt - mb
  local x = tr + 8
  if x + w > sw then return false end
  local y = math.max(h, math.min(tt, sh))
  main:ClearAllPoints()
  main:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", x / ms, y / ms)
  return true
end

function UI.ApplyScale()
  if not main then return end
  local scale = tonumber(UI.DB().scale) or 1
  scale = math.max(T.scale.min, math.min(T.scale.max, scale))
  main:SetScale(scale)
end

local function paintNav()
  for id, item in pairs(nav) do
    local active = current == id
    item.bg:SetShown(active)
    item.bar:SetShown(active)
    UI.SetTextColor(item.label, active and "text" or "muted")
    -- En color siempre: en gris parecían manchas (visto en el juego el 22-11-2026).
    item.icon:SetDesaturated(false)
    item.icon:SetAlpha(active and 1 or 0.7)
  end
end

local function makeNavItem(parent, def, y, anchor)
  local b = CreateFrame("Button", nil, parent)
  b:SetHeight(T.nav.itemH)
  b:SetPoint(anchor, parent, anchor, 0, y)
  b:SetPoint(anchor == "TOPLEFT" and "TOPRIGHT" or "BOTTOMRIGHT", parent, anchor == "TOPLEFT" and "TOPRIGHT" or "BOTTOMRIGHT", -1, y)
  b.bg = UI.Fill(b, "panel2", "BACKGROUND", 1)
  b.hl = UI.Fill(b, "rowAlt", "HIGHLIGHT", 0)
  b.bar = b:CreateTexture(nil, "ARTWORK")
  b.bar:SetPoint("TOPLEFT"); b.bar:SetPoint("BOTTOMLEFT"); b.bar:SetWidth(3)
  b.bar:SetColorTexture(UI.Color("accent"))
  -- Fondo neutro bajo el icono: si el cliente no tiene el archivo, queda un cuadro gris, no uno verde.
  b.iconBg = b:CreateTexture(nil, "BORDER")
  b.iconBg:SetSize(T.nav.icon, T.nav.icon)
  b.iconBg:SetPoint("LEFT", T.pad, 0)
  b.iconBg:SetColorTexture(UI.Color("panel"))
  b.icon = b:CreateTexture(nil, "ARTWORK")
  b.icon:SetAllPoints(b.iconBg)
  UI.SetIcon(b.icon, def.icon)
  b.label = UI.Text(b, { size = T.size.body, font = "title", text = def.title })
  b.label:SetPoint("LEFT", b.icon, "RIGHT", 10, 0)
  b.dot = b:CreateTexture(nil, "OVERLAY")
  b.dot:SetSize(6, 6)
  b.dot:SetPoint("RIGHT", -T.pad, 0)
  b.dot:SetColorTexture(UI.Color("accent"))
  b.dot:Hide()
  b:SetScript("OnClick", function() ns.Try("ui-nav", UI.Show, def.id) end)
  nav[def.id] = b
  return b
end

function UI.SetNavDot(id, on)
  if nav[id] then nav[id].dot:SetShown(on and true or false) end
end

local function refreshFooter()
  if not main then return end
  local m = UI.Main()
  if m then
    main.footName:SetText(UI.ClassColorName(m.name or "?", m.classFile))
    main.footLevel:SetText(m.level and ("Nivel " .. math.floor(m.level)) or "")
  else
    -- Antes del primer cálculo del motor, el personaje con el que se ha entrado.
    local name = UnitName and UnitName("player")
    local level = UnitLevel and UnitLevel("player")
    local classFile = UnitClass and select(2, UnitClass("player"))
    if name then
      main.footName:SetText(UI.ClassColorName(name, classFile))
      main.footLevel:SetText(level and level > 0 and ("Nivel " .. math.floor(level)) or "")
    else
      main.footName:SetText(UI.Paint("Sin personaje", "muted"))
      main.footLevel:SetText("")
    end
  end
end

local STALE_PRICES = 12 * 3600

local function refreshPrices()
  if not main then return end
  local pill = main.prices
  local st = UI.Status()
  local age = tonumber(st.scanAge)
  local stale = false
  if st.hasScan and age then
    stale = age > STALE_PRICES
    local text = "Precios de " .. UI.Ago(age)
    if stale then text = text .. " · vuelve a escanear" end
    pill.text:SetText(text)
  else
    stale = true
    pill.text:SetText("Sin precios todavía")
  end
  pill.stale = stale
  UI.SetTextColor(pill.text, stale and "amber" or "muted")
  local r, g, b, al = UI.Color(stale and "amber" or "border")
  for _, edge in ipairs(pill.edge) do edge:SetColorTexture(r, g, b, al) end
  pill:SetWidth(math.floor(UI.TextWidth(pill.text) + 0.5) + 2 * 10)
end

local function build()
  main = CreateFrame("Frame", "GreenderMainFrame", UIParent)
  main:SetSize(T.window.w, T.window.h)
  main:SetFrameStrata("HIGH")
  main:SetToplevel(true)
  main:SetMovable(true)
  main:SetClampedToScreen(true)
  main:EnableMouse(true)
  main:RegisterForDrag("LeftButton")
  main:SetScript("OnDragStart", function(self) self:StartMoving() end)
  main:SetScript("OnDragStop", function(self)
    self:StopMovingOrSizing()
    ns.Try("ui-pos", savePosition)
  end)
  main:SetScript("OnHide", function()
    UI.ClosePopup()
    if ns.Buy and ns.Buy.SetActive then ns.Buy.SetActive(false) end
    sound("IG_MAINMENU_CLOSE")
    if UI.SyncPanel then ns.Try("ui-panel-sync", UI.SyncPanel) end
  end)
  -- El panel de la subasta se esconde mientras la ventana está abierta: la tapaba.
  main:SetScript("OnShow", function()
    if UI.SyncPanel then ns.Try("ui-panel-sync", UI.SyncPanel) end
  end)
  UI.Fill(main, "bg")
  UI.Border(main, "borderStrong")
  main:Hide()
  if UISpecialFrames then table.insert(UISpecialFrames, "GreenderMainFrame") end

  -- Navegación
  local side = UI.Frame(main, "nav")
  side:SetPoint("TOPLEFT", 1, -1)
  side:SetPoint("BOTTOMLEFT", 1, 1)
  side:SetWidth(T.nav.w)
  local sep = side:CreateTexture(nil, "BORDER")
  sep:SetPoint("TOPRIGHT"); sep:SetPoint("BOTTOMRIGHT"); sep:SetWidth(1)
  sep:SetColorTexture(UI.Color("border"))

  local logo = side:CreateTexture(nil, "ARTWORK")
  logo:SetSize(T.header.logo, T.header.logo)
  logo:SetPoint("TOPLEFT", T.pad, -(T.header.h - T.header.logo) / 2)
  logo:SetTexture(T.tex.logo)
  local name = UI.Text(side, { size = T.size.h1, font = "title", text = "Greender" })
  name:SetPoint("TOPLEFT", logo, "TOPRIGHT", 10, -1)
  local ver = UI.Text(side, { size = T.size.tiny, color = "faint", text = "versión " .. ns.VERSION })
  ver:SetPoint("BOTTOMLEFT", logo, "BOTTOMRIGHT", 10, 1)

  local top, bottom = 0, 0
  for _, def in ipairs(UI.order) do
    if def.bottom then
      makeNavItem(side, def, 56 + bottom * T.nav.itemH, "BOTTOMLEFT")
      bottom = bottom + 1
    else
      makeNavItem(side, def, -(T.header.h + T.gap) - top * T.nav.itemH, "TOPLEFT")
      top = top + 1
    end
  end

  local foot = CreateFrame("Button", nil, side)
  foot:SetPoint("BOTTOMLEFT", 0, 0)
  foot:SetPoint("BOTTOMRIGHT", -1, 0)
  foot:SetHeight(52)
  UI.Fill(foot, "rowAlt", "HIGHLIGHT", 0)
  local footLine = foot:CreateTexture(nil, "BORDER")
  footLine:SetPoint("TOPLEFT"); footLine:SetPoint("TOPRIGHT"); footLine:SetHeight(1)
  footLine:SetColorTexture(UI.Color("border"))
  main.footName = UI.Text(foot, { size = T.size.body, font = "title" })
  main.footName:SetPoint("TOPLEFT", T.pad, -10)
  main.footLevel = UI.Text(foot, { size = T.size.small, color = "muted" })
  main.footLevel:SetPoint("TOPLEFT", main.footName, "BOTTOMLEFT", 0, -3)
  foot:SetScript("OnClick", function() ns.Try("ui-nav", UI.Show, "ajustes") end)
  foot:SetScript("OnEnter", function(self) UI.TextTooltip(self, "Personaje principal", { "Greender calcula para este personaje. Cámbialo en Ajustes." }) end)
  foot:SetScript("OnLeave", UI.HideTooltip)

  -- Cabecera del contenido
  local head = CreateFrame("Frame", nil, main)
  head:SetPoint("TOPLEFT", side, "TOPRIGHT", 0, 0)
  head:SetPoint("TOPRIGHT", -1, -1)
  head:SetHeight(T.header.h)
  main.title = UI.Text(head, { size = T.size.h1, font = "title" })
  main.title:SetPoint("LEFT", T.pad + 4, 0)
  main.context = UI.Text(head, { size = T.size.small, color = "muted", justify = "RIGHT" })

  local close = CreateFrame("Button", nil, head)
  close:SetSize(32, 32)
  close:SetPoint("RIGHT", -T.gap - 4, 0)
  close.hl = UI.Fill(close, "panel2", "HIGHLIGHT", 0)
  close.text = UI.Text(close, { size = 20, justify = "CENTER", color = "muted", text = "×" })
  close.text:SetPoint("CENTER", 0, 1)
  close:SetScript("OnEnter", function(self) UI.SetTextColor(self.text, "text") end)
  close:SetScript("OnLeave", function(self) UI.SetTextColor(self.text, "muted") end)
  close:SetScript("OnClick", function() main:Hide() end)
  local pill = CreateFrame("Button", nil, head)
  pill:SetHeight(24)
  pill:SetPoint("RIGHT", close, "LEFT", -T.gap, 0)
  pill.hl = UI.Fill(pill, "panel2", "HIGHLIGHT", 0)
  pill.edge = UI.Border(pill, "border")
  pill.text = UI.Text(pill, { size = T.size.small, color = "muted" })
  pill.text:SetPoint("CENTER", 0, 0)
  pill:SetScript("OnClick", function() ns.Try("ui-nav", UI.Show, "subasta") end)
  pill:SetScript("OnEnter", function(self)
    UI.TextTooltip(self, "Precios de la subasta", { self.stale and "Escanea en la subasta para que los cálculos usen precios de hoy." or "Las cuentas usan el último escaneo. Clic: ir a Subasta." })
  end)
  pill:SetScript("OnLeave", UI.HideTooltip)
  pill.elapsed = 0
  pill:SetScript("OnUpdate", function(self, dt)
    self.elapsed = self.elapsed + (dt or 0)
    if self.elapsed < 30 then return end
    self.elapsed = 0
    ns.Try("ui-prices", refreshPrices)
  end)
  main.prices = pill
  -- Entre el final del título y la píldora: si no cabe, se corta en vez de pisar el título.
  main.context:SetPoint("LEFT", main.title, "RIGHT", T.pad, 0)
  main.context:SetPoint("RIGHT", pill, "LEFT", -T.pad, 0)

  local line = head:CreateTexture(nil, "BORDER")
  line:SetPoint("BOTTOMLEFT"); line:SetPoint("BOTTOMRIGHT"); line:SetHeight(1)
  line:SetColorTexture(UI.Color("border"))

  local body = CreateFrame("Frame", nil, main)
  body:SetPoint("TOPLEFT", head, "BOTTOMLEFT", T.pad + 4, -T.pad)
  body:SetPoint("BOTTOMRIGHT", -T.pad - 4, T.pad)
  main.body = body

  restorePosition()
  UI.ApplyScale()
  UI.main = main
end

function UI.ContentWidth()
  return T.window.w - T.nav.w - 2 * (T.pad + 4) - 2
end

function UI.ContentHeight()
  return T.window.h - T.header.h - 2 * T.pad - 2
end

function UI.SetContext(text)
  if main then main.context:SetText(text or "") end
end

local function page(def)
  if def.page then return def.page end
  local p = CreateFrame("Frame", nil, main.body)
  p:SetAllPoints(main.body)
  p:Hide()
  def.page = p
  def.Build(p)
  return p
end

function UI.IsOpen(id)
  return main ~= nil and main:IsShown() and (id == nil or current == id)
end

function UI.Refresh(id)
  if not UI.IsOpen() then return end
  if id and id ~= current then return end
  local def = UI.sections[current]
  if def and def.Refresh then def.Refresh(def.page) end
  refreshFooter()
  refreshPrices()
end

-- Tras actualizar con el juego abierto faltan archivos nuevos: las secciones podrían fallar,
-- así que la ventana solo enseña cómo terminar. Escaneo y sesiones siguen por su cuenta.
local RESTART = "reinicia"
local restartPage

local function buildRestart()
  local p = CreateFrame("Frame", nil, main.body)
  p:SetAllPoints(main.body)
  local box = UI.Frame(p, "panel", "border")
  box:SetPoint("TOPLEFT", 0, -40)
  box:SetPoint("TOPRIGHT", 0, -40)
  box:SetHeight(196)
  local bar = box:CreateTexture(nil, "ARTWORK")
  bar:SetPoint("TOPLEFT", 1, -1); bar:SetPoint("BOTTOMLEFT", 1, 1); bar:SetWidth(3)
  bar:SetColorTexture(UI.Color("amber"))
  local inner = UI.ContentWidth() - 2 * 32
  p.title = UI.Text(box, { size = T.size.hero, font = "title", wrap = true })
  p.title:SetPoint("TOPLEFT", 32, -32)
  p.title:SetWidth(inner)
  p.text = UI.Text(box, { size = T.size.h2, wrap = true, valign = "TOP",
    text = "Cierra el juego del todo y vuelve a abrirlo para terminar.\nCon /reload no basta." })
  p.text:SetPoint("TOPLEFT", p.title, "BOTTOMLEFT", 0, -16)
  p.text:SetWidth(inner)
  p.note = UI.Text(box, { size = T.size.small, color = "muted", wrap = true, valign = "TOP",
    text = "Mientras tanto, el escaneo de la subasta y las sesiones de farmeo siguen funcionando y se guardan." })
  p.note:SetPoint("TOPLEFT", p.text, "BOTTOMLEFT", 0, -20)
  p.note:SetWidth(inner)
  p:Hide()
  return p
end

local function showRestart()
  for _, other in pairs(UI.sections) do
    if other.page then other.page:Hide() end
  end
  for _, item in pairs(nav) do item:Hide() end
  main.prices:Hide()
  if not main:IsShown() then
    main:Show()
    sound("IG_MAINMENU_OPEN")
  end
  current = RESTART
  UI.ClosePopup()
  main.title:SetText("Hay que reiniciar el juego")
  UI.SetContext("")
  restartPage = restartPage or buildRestart()
  restartPage.title:SetText("Greender se ha actualizado a la " .. ns.VERSION .. ".")
  restartPage:Show()
  refreshFooter()
end

function UI.Show(id, arg)
  if not main then build() end
  UI.DB()
  if ns.NeedsRestart and ns.NeedsRestart() then return showRestart() end
  id = id or UI.DB().tab or "ganar"
  local def = UI.sections[id] or UI.sections.ganar
  id = def.id
  if not main:IsShown() then
    main:Show()
    sound("IG_MAINMENU_OPEN")
  end
  for otherId, other in pairs(UI.sections) do
    if otherId ~= id and other.page then other.page:Hide() end
  end
  current = id
  if id ~= "ganar" and ns.Buy and ns.Buy.SetActive then ns.Buy.SetActive(false) end
  UI.DB().tab = id
  UI.ClosePopup()
  main.title:SetText(def.title)
  UI.SetContext("")
  local p = page(def)
  p:Show()
  paintNav()
  refreshFooter()
  refreshPrices()
  if def.OnShow then ns.Try("ui-show-" .. id, def.OnShow, p, arg) end
  if def.Refresh then def.Refresh(p, arg) end
  if UI.OnShown then UI.OnShown(id) end
end
ns.Show = function(id, arg) ns.Try("ui-show", UI.Show, id, arg) end

function UI.Hide()
  if main then main:Hide() end
end

function UI.Toggle(id)
  if main and main:IsShown() and (id == nil or id == current) then
    main:Hide()
  else
    UI.Show(id)
  end
end

-- Bindings.xml llama a esta global; los nombres salen en Opciones > Atajos > AddOns.
BINDING_HEADER_GREENDER = "Greender"
BINDING_NAME_GREENDER_TOGGLE = "Abrir o cerrar Greender"
function Greender_ToggleWindow()
  ns.Try("ui-binding", UI.Toggle)
end

function UI.Current()
  return current
end

-- Cuando el motor recalcula, se repinta lo que esté a la vista.
local function invalidate()
  UI.E("Invalidate")
  UI.Refresh()
end
UI.Invalidate = invalidate

ns.Listen("scan-done", "ui", invalidate)
ns.Listen("scan-finished", "ui", function() UI.Refresh() end)
-- El último fallo de escaneo se queda a la vista hasta que empiece otro.
local FAILURES = {
  timeout = "El servidor no respondió a tiempo. Vuelve a pulsar Escanear: esta vez hará el rápido.",
  closed = "Se cerró la subasta antes de acabar. Ábrela otra vez y pulsa Escanear.",
}

function UI.NoteFailure(reason)
  UI.failure = { reason = reason, time = time(),
    text = FAILURES[reason] or "El escaneo no terminó. Vuelve a pulsar Escanear." }
end

ns.Listen("scan-start", "ui", function()
  UI.failure = nil
  UI.Refresh()
end)
ns.Listen("scan-failed", "ui", function(reason)
  UI.NoteFailure(reason)
  UI.Refresh()
end)
ns.Listen("ah", "ui", function() UI.Refresh() end)
ns.Listen("session", "ui", function(saved)
  if saved then UI.E("Invalidate") end
  UI.Refresh()
end)
ns.Listen("scan-progress", "ui", function(text, fraction)
  UI.progress = { text = text, fraction = fraction }
  local def = current and UI.sections[current]
  if UI.IsOpen() and def and def.OnProgress then def.OnProgress(def.page, text, fraction) end
end)
