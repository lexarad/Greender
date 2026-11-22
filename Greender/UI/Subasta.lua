local ADDON, ns = ...
local UI = ns.UI
local T = UI.T

local STATUS_H = 76
local ACTION_H = 116
local LIST_W = 330

local state = { query = "", selected = nil, results = {}, searchToken = 0, tickToken = 0 }
local SEARCH_DELAY = 0.25

local function modeText(mode)
  if mode == "replicate" then return "completo" end
  if mode == "browse" then return "rápido" end
  return nil
end

local TICK = 5

-- Ficha de precio --------------------------------------------------------------------------

local PRICE_RELIABILITY = {
  alta = "Fiabilidad alta: en el escalón más barato hay de sobra para lo que sueles vender.",
  media = "Fiabilidad media: en el escalón barato hay menos de lo que sueles vender; habrá que bajar el precio o esperar.",
  baja = "Fiabilidad baja: solo se conoce el precio más bajo, y puede ser un cebo.",
}

local function buildPriceCard(parent)
  local c = UI.Card(parent)
  c.icon = c:CreateTexture(nil, "ARTWORK")
  c.icon:SetSize(32, 32)
  c.icon:SetPoint("TOPLEFT", T.pad, -T.pad)
  c.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
  c.name = UI.Text(c, { size = T.size.h2, font = "title", wrap = true })
  c.name:SetPoint("LEFT", c.icon, "RIGHT", 10, 0)
  c.name:SetWidth(UI.ContentWidth() - LIST_W - T.pad - 2 * T.pad - 32 - 10)
  c.rows = {}
  for i = 1, 6 do
    local k = UI.Text(c, { size = T.size.body, color = "muted" })
    k:SetPoint("TOPLEFT", T.pad, -T.pad - 32 - 12 - (i - 1) * 24)
    local v = UI.Text(c, { size = T.size.num, font = "num", justify = "RIGHT" })
    v:SetPoint("TOPRIGHT", -T.pad, -T.pad - 32 - 12 - (i - 1) * 24)
    v:SetWidth(170)
    c.rows[i] = { k = k, v = v }
  end
  c.dots = UI.Dots(c)
  c.note = UI.Text(c, { size = T.size.small, color = "muted", wrap = true, valign = "BOTTOM" })
  c.note:SetPoint("BOTTOMLEFT", T.pad, T.pad)
  c.note:SetPoint("BOTTOMRIGHT", -T.pad, T.pad)
  c.hint = UI.Text(c, { size = T.size.body, color = "muted", wrap = true, justify = "CENTER" })
  c.hint:SetPoint("LEFT", T.pad, 0)
  c.hint:SetPoint("RIGHT", -T.pad, 0)
  c:SetScript("OnEnter", function(self) if self.itemID then UI.ItemTooltip(self, self.itemID) end end)
  c:SetScript("OnLeave", UI.HideTooltip)
  c:EnableMouse(true)
  return c
end

local function setRow(c, i, key, value)
  local r = c.rows[i]
  if key then
    r.k:SetText(key); r.v:SetText(value or "")
    r.k:Show(); r.v:Show()
  else
    r.k:Hide(); r.v:Hide()
  end
end

local function showPrice(c, id, fallback)
  local price = id and UI.E("Price", id)
  c.itemID = id
  local showAll = function(on)
    c.icon:SetShown(on); c.name:SetShown(on); c.note:SetShown(on)
    c.hint:SetShown(not on)
    if not on then c.dots:Hide() for i = 1, #c.rows do setRow(c, i) end end
  end
  if type(price) ~= "table" then
    showAll(false)
    c.hint:SetText(id and "Este objeto no tiene precio en el último escaneo."
      or "Escribe el nombre de un objeto y elige uno de la lista.")
    return
  end
  showAll(true)
  c.icon:SetTexture(UI.ItemIcon(price.id or id))
  c.name:SetText(UI.ItemName(price.id or id, price.name or (fallback and fallback.name)))
  c.name:SetTextColor(UI.QualityColor(price.quality or (fallback and fallback.quality)))

  local ch = T.channel[price.channel] or T.channel["sin salida"]
  setRow(c, 1, "Precio más bajo", price.min and UI.Money(price.min) or UI.Paint("—", "faint"))
  setRow(c, 2, "Precio fiable, ya sin comisión", price.auction and UI.Money(price.auction) or UI.Paint("—", "faint"))
  local units = UI.Int(price.listed or 0) .. (price.auctions and (" en " .. UI.Int(price.auctions) .. " subastas") or "")
  setRow(c, 3, "A la venta", units)
  setRow(c, 4, "Al mercader", price.vendor and UI.Money(price.vendor) or UI.Paint("no lo compra", "faint"))
  setRow(c, 5, "Mejor salida", UI.Paint(ch.label, ch.color) .. "  " .. (price.net and UI.Money(price.net) or ""))
  setRow(c, 6, "Fiabilidad", "")
  c.dots:ClearAllPoints()
  c.dots:SetPoint("RIGHT", c.rows[6].v, "RIGHT", 0, 0)
  c.dots:SetLevel(price.reliability)
  c.dots:SetTip("Fiabilidad", PRICE_RELIABILITY[price.reliability] or "Sin precio en la subasta.")
  c.dots:Show()

  local notes = {}
  if price.change and price.change.factor and price.change.factor ~= 1 then
    local f = price.change.factor
    local word = f >= 1 and "subido" or "bajado"
    local factor = f >= 1 and f or (1 / math.max(f, 0.0001))
    local days = math.floor((tonumber(price.change.days) or 0) + 0.5)
    local when = days < 1 and "desde el escaneo anterior" or days == 1 and "en 1 día" or string.format("en %d días", days)
    notes[#notes + 1] = (string.format("Ha %s ×%.1f %s.", word, factor, when):gsub("(%d)%.(%d)", "%1,%2"))
  end
  if price.note then notes[#notes + 1] = price.note end
  local eco = ns.DATA and ns.DATA.economy
  if eco and eco.fee and not eco.feeVerified then
    notes[#notes + 1] = UI.Paint("Comisión de la subasta " .. UI.Pct(eco.fee) .. " (sin verificar).", "faint")
  end
  c.note:SetText(table.concat(notes, "\n"))
end

-- Sección -----------------------------------------------------------------------------------

local function runSearch(p, text)
  state.query = text or ""
  local q = state.query:gsub("^%s+", ""):gsub("%s+$", "")
  if #q < 2 then
    state.results = {}
  else
    state.results = UI.E("Search", q, 60) or {}
  end
  p.results:SetData(state.results)
  if #q >= 2 and #state.results == 0 then
    p.noResults:SetText("No está en el último escaneo.")
    p.noResults:Show()
  else
    p.noResults:Hide()
  end
end

local function select(p, r)
  state.selected = r and r.id or nil
  p.results:Render()
  showPrice(p.price, state.selected, r)
end

local function build(p)
  -- Estado del último escaneo
  local s = UI.Card(p)
  s:SetPoint("TOPLEFT")
  s:SetPoint("TOPRIGHT")
  s:SetHeight(STATUS_H)
  s.label = UI.Text(s, { size = T.size.small, color = "muted", text = "Último escaneo" })
  s.label:SetPoint("TOPLEFT", T.pad, -T.pad + 2)
  s.when = UI.Text(s, { size = T.size.h1, font = "title" })
  s.when:SetPoint("TOPLEFT", s.label, "BOTTOMLEFT", 0, -6)
  s.detail = UI.Text(s, { size = T.size.small, color = "muted" })
  s.detail:SetPoint("TOPLEFT", s.when, "BOTTOMLEFT", 0, -6)
  s.shared = UI.Text(s, { size = T.size.small, color = "accent", justify = "RIGHT", text = "Vale para todos tus personajes" })
  s.shared:SetPoint("TOPRIGHT", -T.pad, -T.pad + 2)
  s.count = UI.Text(s, { size = T.size.big, font = "num", justify = "RIGHT" })
  s.count:SetPoint("BOTTOMRIGHT", -T.pad, T.pad - 4)
  s.countLabel = UI.Text(s, { size = T.size.small, color = "muted", justify = "RIGHT", text = "objetos" })
  s.countLabel:SetPoint("BOTTOMRIGHT", s.count, "BOTTOMLEFT", -6, 4)
  p.status = s

  -- Escaneo
  local a = UI.Card(p)
  a:SetPoint("TOPLEFT", 0, -STATUS_H - T.gap)
  a:SetPoint("TOPRIGHT", 0, -STATUS_H - T.gap)
  a:SetHeight(ACTION_H)
  a.scan = UI.Button(a, "Escanear", "primary", 160, 40, function() ns.StartBest() end)
  a.scan:SetPoint("TOPLEFT", T.pad, -T.pad)
  a.quick = UI.Button(a, "Solo rápido", "secondary", 112, 30, function() ns.StartBrowse(true) end)
  a.quick:SetPoint("LEFT", a.scan, "RIGHT", T.gap + 4, 0)
  a.deep = UI.Button(a, "Solo vigilados", "secondary", 120, 30, function() ns.StartDeep() end)
  a.deep:SetPoint("LEFT", a.quick, "RIGHT", T.gap, 0)
  a.caption = UI.Text(a, { size = T.size.small, color = "muted", wrap = true })
  a.caption:SetPoint("TOPLEFT", a.scan, "BOTTOMLEFT", 0, -10)
  a.caption:SetPoint("RIGHT", -T.pad, 0)
  a.bar = UI.Bar(a, 6)
  a.bar:SetPoint("BOTTOMLEFT", T.pad, T.pad)
  a.bar:SetPoint("BOTTOMRIGHT", -T.pad, T.pad)
  a.done = UI.Link(a, "Ver qué farmear ›", function() UI.Show("hoy") end)
  a.done:SetPoint("RIGHT", a, "TOPRIGHT", -T.pad, -T.pad - 20)
  a.closed = UI.Notice(a, UI.ContentWidth() - 2 * T.pad)
  a.closed:SetPoint("BOTTOMLEFT", T.pad, T.pad - 4)
  a.closed:SetPoint("BOTTOMRIGHT", -T.pad, T.pad - 4)
  p.action = a

  -- Buscador de precios
  local y = -STATUS_H - T.gap - ACTION_H - T.pad
  p.searchTitle = UI.Text(p, { size = T.size.h2, font = "title", text = "Buscar un precio" })
  p.searchTitle:SetPoint("TOPLEFT", 0, y)
  -- Al escribir, busca 0,25 s después de la última tecla; cada tecla nueva anula la búsqueda pendiente.
  local function searchNow(text)
    state.searchToken = state.searchToken + 1
    runSearch(p, text)
    if state.results[1] and not state.selected then select(p, state.results[1]) end
  end
  p.edit = UI.EditBox(p, LIST_W, "Escribe un objeto, por ejemplo «paño»", function(text, user)
    if not user then return end
    state.searchToken = state.searchToken + 1
    local token = state.searchToken
    ns.After(SEARCH_DELAY, "ui-search", function()
      if token == state.searchToken and p:IsVisible() then searchNow(text) end
    end)
  end, function(text)
    if text ~= state.query then searchNow(text) end
    if state.results[1] then select(p, state.results[1]) end
  end)
  p.edit:SetPoint("TOPLEFT", 0, y - 26)

  p.results = UI.List(p, {
    rowH = T.row.h,
    noHeader = true,
    columns = {
      { title = "Objeto", width = 218, kind = "item", get = function(r) return r.id, r.name, r.quality end },
      { title = "Mínimo", width = 80, align = "RIGHT", kind = "money", get = function(r) return r.min end },
    },
    isSelected = function(r) return r.id == state.selected end,
    onClick = function(r) select(p, r) end,
    onEnter = function(row, r) UI.ItemTooltip(row, r.id) end,
  })
  p.results:SetPoint("TOPLEFT", 0, y - 26 - 32 - T.gap)
  p.results:SetPoint("BOTTOMLEFT", 0, 0)
  p.results:SetWidth(LIST_W)
  p.noResults = UI.Text(p, { color = "muted" })
  p.noResults:SetPoint("TOPLEFT", p.results, "TOPLEFT", T.gap, -T.gap)
  p.noResults:Hide()

  p.price = buildPriceCard(p)
  p.price:SetPoint("TOPLEFT", LIST_W + T.pad, y - 26)
  p.price:SetPoint("BOTTOMRIGHT")

  p.empty = UI.Empty(p)
  p.empty:SetPoint("TOPLEFT", 0, y - 20)
  p.empty:SetPoint("BOTTOMRIGHT")
end

local function setSearchVisible(p, on)
  p.searchTitle:SetShown(on); p.edit:SetShown(on); p.results:SetShown(on); p.price:SetShown(on)
  if not on then p.noResults:Hide() end
end

-- El progreso va en la línea de debajo de los botones, a todo el ancho de la tarjeta.
local function paintProgress(p, text, fraction)
  local a = p.action
  if text then
    a.caption:SetText(text .. UI.Paint("  ·  No cierres la subasta hasta que acabe.", "muted"))
    UI.SetTextColor(a.caption, "text")
  end
  if fraction then a.bar:SetValue(fraction) end
end

-- Tarjeta del último escaneo y botones; se repinta sola mientras corre la espera del completo.
local paintScan
paintScan = function(p, st)
  local s, a = p.status, p.action
  UI.SetContext(st.ahOpen and UI.Paint("Subasta abierta", "accent") or "")

  -- Último escaneo
  if st.hasScan then
    local by = st.scanBy and (" · por " .. st.scanBy) or ""
    s.when:SetText(UI.Ago(st.scanAge) .. by)
    local mode = modeText(st.scanMode)
    local detail = mode and ("Escaneo " .. mode) or ""
    if st.scanPartial then detail = detail .. UI.Paint("  ·  se cerró la subasta antes de acabar", "amber") end
    s.detail:SetText(detail)
    s.count:SetText(UI.Int(st.scanItems or 0))
    s.count:Show(); s.countLabel:Show(); s.shared:Show()
  else
    s.when:SetText("Aún no has mirado la subasta")
    s.detail:SetText("Hazlo una vez y Greender sabrá qué vale cada cosa.")
    s.count:Hide(); s.countLabel:Hide(); s.shared:Hide()
  end

  -- Botones de escaneo
  local sc = UI.ScanState()
  local busy = sc.busy
  local open = st.ahOpen
  local watched = #(ns.WATCHLIST or {})
  a.scan:SetActive(open and sc.active)
  a.quick:SetActive(open and not busy)
  a.deep:SetShown(watched > 0)
  a.deep:SetActive(open and not busy and st.hasScan)
  a.scan:SetLabel(sc.label)
  local deepMin = ns.DeepMaxMinutes and ns.DeepMaxMinutes(watched) or 1
  local quickTip = { "Mira el precio más bajo de cada objeto. Tarda un minuto." }
  if watched > 0 then
    quickTip[2] = string.format("Después busca uno a uno los precios exactos de tus %d objetos: hasta %d min más.", watched, deepMin)
  end
  a.quick.tip = { "Solo rápido", quickTip }
  a.deep.tip = { "Solo vigilados", { string.format("Busca uno a uno los precios exactos de tus %d objetos, sin el escaneo rápido. Tarda hasta %d min.", watched, deepMin) } }
  -- La espera del completo se cuenta en vivo mientras se ve la sección.
  state.tickToken = state.tickToken + 1
  if open and not busy and (sc.fresh or sc.quick) then
    local token = state.tickToken
    ns.After(TICK, "ui-subasta-tick", function()
      if token == state.tickToken and p:IsVisible() and not (ns.IsBusy and ns.IsBusy()) then paintScan(p, UI.Status()) end
    end)
  end
  local prog = UI.progress
  local failure = not busy and UI.failure
  if not open and not busy then
    a.caption:SetText("")
    if failure then
      a.closed:Set(failure.text, "amber")
    else
      a.closed:Set("Ve a la casa de subastas y habla con el subastador; están en las capitales. Los botones se encienden solos.", "muted")
    end
    a.closed:Show()
    a.bar:Hide(); a.done:Hide()
  else
    a.closed:Hide()
    a.bar:Show()
    if failure then
      a.caption:SetText(failure.text)
      UI.SetTextColor(a.caption, "amber")
      a.bar:SetValue(0)
      a.done:Hide()
    elseif busy then
      paintProgress(p, prog and prog.text or "Escaneando…", prog and prog.fraction or 0)
      a.done:Hide()
    elseif sc.fresh then
      a.caption:SetText(sc.caption)
      UI.SetTextColor(a.caption, "muted")
      a.bar:SetValue(1)
      a.done:Show()
    elseif prog and prog.fraction == 1 then
      -- Tras un rápido sigue a la vista cuándo estará el completo.
      local wait = sc.quick and sc.caption and ("  ·  " .. UI.Paint(sc.caption, "muted")) or ""
      a.caption:SetText((prog.text or "") .. wait)
      UI.SetTextColor(a.caption, "text")
      a.bar:SetValue(1)
      a.done:Show()
    else
      a.caption:SetText(sc.caption)
      UI.SetTextColor(a.caption, "muted")
      a.bar:SetValue(0)
      a.done:Hide()
    end
  end

end

local function refresh(p, arg)
  local st = UI.Status()
  paintScan(p, st)
  local open = st.ahOpen

  -- Buscador
  if not st.hasScan then
    setSearchVisible(p, false)
    p.empty:Set({ icon = T.icon.subasta, title = "El buscador se enciende tras el primer escaneo",
      text = "Pulsa Escanear con la subasta abierta.", button = open and "Escanear ahora" or nil,
      onClick = function() ns.StartBest() end })
    return
  end
  p.empty:Hide()
  setSearchVisible(p, true)
  if type(arg) == "table" and arg.search then
    state.selected = nil
    state.searchToken = state.searchToken + 1
    p.edit:SetText(arg.search)
    runSearch(p, arg.search)
    select(p, state.results[1])
  else
    runSearch(p, p.edit:GetText() or state.query)
    local found
    for _, r in ipairs(state.results) do if r.id == state.selected then found = r end end
    showPrice(p.price, state.selected, found)
  end
end

UI.Register("subasta", {
  title = "Subasta", icon = T.icon.subasta, order = 3,
  Build = build,
  Refresh = refresh,
  OnProgress = function(p, text, fraction)
    if p.action.closed:IsShown() or fraction == 1 or not (ns.IsBusy and ns.IsBusy()) then
      return UI.Refresh("subasta")
    end
    paintProgress(p, text, fraction)
  end,
})
