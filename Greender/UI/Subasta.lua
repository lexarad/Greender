local ADDON, ns = ...
local UI = ns.UI
local T = UI.T

local STATUS_H = 76
local ACTION_H = 116
local LIST_W = 330

local state = { query = "", selected = nil, results = {}, searchToken = 0, tickToken = 0, detail = nil }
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

local priceNotes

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

  c.note:SetText(table.concat(priceNotes(price), "\n"))
end

priceNotes = function(price)
  local notes = {}
  if not price then return notes end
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
  return notes
end

-- Ficha completa con la gráfica -------------------------------------------------------------------

-- Las fichas tienen sitio para tres líneas: la letra del juego es más ancha que la del visor.
local DETAIL = { headY = -28, tilesY = -84, tileH = 90, chartY = -182, chartH = 180, infoY = -370 }

local function buildTile(parent, w)
  local t = UI.Card(parent)
  t:SetSize(w, DETAIL.tileH)
  t.icon = UI.TrendIcon(t, 16)
  t.icon:SetPoint("TOPLEFT", T.pad, -14)
  t.word = UI.Text(t, { size = T.size.h1, font = "title" })
  t.word:SetPoint("TOPLEFT", T.pad, -12)
  t.word:SetWidth(w - 2 * T.pad - 24)
  t.sub = UI.Text(t, { size = T.size.body, color = "muted", wrap = true, valign = "TOP" })
  t.sub:SetPoint("TOPLEFT", T.pad, -36)
  t.sub:SetWidth(w - 2 * T.pad)
  function t:Set(word, color, sub, trend)
    self.icon:SetTrend(trend, color)
    self.word:ClearAllPoints()
    self.word:SetPoint("TOPLEFT", T.pad + ((trend and self.icon:IsShown()) and 24 or 0), -12)
    self.word:SetText(word)
    UI.SetTextColor(self.word, color)
    self.sub:SetText(sub or "")
  end
  t:EnableMouse(true)
  t:SetScript("OnEnter", function(self) if self.tip then UI.TextTooltip(self, self.tip[1], self.tip[2]) end end)
  t:SetScript("OnLeave", UI.HideTooltip)
  return t
end

local function infoRow(parent, x, y, w)
  local k = UI.Text(parent, { size = T.size.body, color = "muted" })
  k:SetPoint("TOPLEFT", x, y)
  local v = UI.Text(parent, { size = T.size.num, font = "num", justify = "RIGHT" })
  v:SetPoint("TOPRIGHT", parent, "TOPLEFT", x + w, y)
  v:SetWidth(120)
  return { k = k, v = v }
end

local function buildDetail(p)
  local cw = UI.ContentWidth()
  local d = CreateFrame("Frame", nil, p)
  d:SetAllPoints(p)
  d:Hide()

  d.back = UI.Link(d, "‹ Volver al buscador", function()
    state.detail = nil
    UI.Refresh("subasta")
  end)
  d.back:SetPoint("TOPLEFT", 0, 0)

  d.icon = d:CreateTexture(nil, "ARTWORK")
  d.icon:SetSize(40, 40)
  d.icon:SetPoint("TOPLEFT", 0, DETAIL.headY)
  d.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
  d.name = UI.Text(d, { size = T.size.h1, font = "title" })
  d.name:SetPoint("TOPLEFT", 52, DETAIL.headY - 2)
  d.name:SetWidth(cw - 52 - 230)
  -- Icono y nombre: descripción del objeto y los clics de objeto (buscar, enlazar, probador).
  d.head = CreateFrame("Button", nil, d)
  d.head:SetPoint("TOPLEFT", 0, DETAIL.headY)
  d.head:SetSize(cw - 230, 40)
  d.head:SetScript("OnEnter", function(self) if self.itemID then UI.ItemTooltip(self, self.itemID) end end)
  d.head:SetScript("OnLeave", UI.HideTooltip)
  if UI.EnableItemClicks then UI.EnableItemClicks(d.head, function(c) return c.itemID end) end
  d.sub = UI.Text(d, { size = T.size.small, color = "muted" })
  d.sub:SetPoint("TOPLEFT", 52, DETAIL.headY - 26)
  d.sub:SetWidth(cw - 52 - 230)
  d.nowLabel = UI.Text(d, { size = T.size.small, color = "muted", justify = "RIGHT", text = "Precio más bajo ahora" })
  d.nowLabel:SetPoint("TOPRIGHT", 0, DETAIL.headY)
  d.now = UI.Text(d, { size = T.size.h1 + 4, font = "num", justify = "RIGHT" })
  d.now:SetPoint("TOPRIGHT", 0, DETAIL.headY - 16)
  d.now:SetWidth(220)

  local tileW = math.floor((cw - 2 * T.gap) / 3)
  d.trendTile = buildTile(d, tileW)
  d.trendTile:SetPoint("TOPLEFT", 0, DETAIL.tilesY)
  d.levelTile = buildTile(d, tileW)
  d.levelTile:SetPoint("TOPLEFT", tileW + T.gap, DETAIL.tilesY)
  d.supplyTile = buildTile(d, cw - 2 * (tileW + T.gap))
  d.supplyTile:SetPoint("TOPRIGHT", 0, DETAIL.tilesY)

  local c = UI.Card(d)
  c:SetPoint("TOPLEFT", 0, DETAIL.chartY)
  c:SetPoint("TOPRIGHT", 0, DETAIL.chartY)
  c:SetHeight(DETAIL.chartH)
  c.title = UI.Text(c, { size = T.size.body, font = "title", text = "Precio más bajo de cada día" })
  c.title:SetPoint("TOPLEFT", T.pad, -12)
  c.source = UI.Text(c, { size = T.size.small, color = "faint", justify = "RIGHT", text = "Incluye precios de Auctionator" })
  c.source:SetPoint("TOPRIGHT", -T.pad, -13)
  c.chart = UI.Chart(c, cw - 2 * T.pad + 4, DETAIL.chartH - 40)
  c.chart:SetPoint("TOPLEFT", T.pad - 4, -32)
  d.chartCard = c

  local info = UI.Card(d)
  info:SetPoint("TOPLEFT", 0, DETAIL.infoY)
  info:SetPoint("BOTTOMRIGHT")
  local colW = math.floor((cw - 3 * T.pad) / 2)
  info.rows = {}
  for i = 1, 3 do
    info.rows[i] = infoRow(info, T.pad, -12 - (i - 1) * 22, colW)
    info.rows[i + 3] = infoRow(info, 2 * T.pad + colW, -12 - (i - 1) * 22, colW)
  end
  info.dots = UI.Dots(info)
  info.dots:SetPoint("RIGHT", info.rows[5].v, "RIGHT", 0, 0)
  info.note = UI.Text(info, { size = T.size.small, color = "muted", wrap = true, valign = "BOTTOM" })
  info.note:SetPoint("BOTTOMLEFT", T.pad, 10)
  info.note:SetPoint("BOTTOMRIGHT", -T.pad, 10)
  d.info = info
  return d
end

local function setInfo(info, i, key, value)
  local r = info.rows[i]
  r.k:SetText(key or "")
  r.v:SetText(value or "")
end

local function missingDays(h)
  local left = 3 - (h and tonumber(h.days) or 0)
  return string.format("Faltan %d %s de precios para saberlo.", left, left == 1 and "día" or "días")
end

local function trendTile(tile, h)
  tile.tip = nil
  if not h or not h.enough then return tile:Set("¿Sube o baja?", "muted", missingDays(h)) end
  local tr = h.trend and T.trend[h.trend]
  if not tr then return tile:Set("¿Sube o baja?", "muted", "No hay precios de las dos últimas semanas.") end
  local change = tonumber(h.change)
  local today = UI.Today(h.currentDay) or h.currentDay or 0
  local span = 0
  for _, pt in ipairs(h.points or {}) do
    if pt.day >= today - 13 then span = today - pt.day break end
  end
  local when = span >= 2 and string.format(" en %d días", span) or ""
  local sub
  if change and h.trend ~= "flat" then
    sub = string.format("Ha %s un %s%s.", change > 0 and "subido" or "bajado", UI.Pct(math.abs(change)), when)
  else
    sub = "Apenas cambia" .. when .. "."
  end
  tile:Set(tr.label, tr.color, sub, h.trend)
  tile.tip = { "¿Sube o baja?", { "Cómo se mueve el precio más bajo en las dos últimas semanas." } }
end

local function levelTile(tile, h, price)
  tile.tip = nil
  if not h or not h.enough then return tile:Set("¿Barato o caro?", "muted", missingDays(h)) end
  local lv = h.level and T.level[h.level]
  if not lv then return tile:Set("¿Barato o caro?", "muted", "Faltan precios de los últimos 14 días.") end
  tile:Set(lv.label, lv.color, UI.Capitalize(UI.LevelPhrase(h.level, h.levelPct) or "") .. ".")
  local lines = { "«Lo normal» es el precio del medio de los 14 días anteriores: " .. UI.Money(h.median) .. "." }
  local _, _, advice = UI.SellAdvice(h, price and price.channel)
  if advice then lines[#lines + 1] = advice end
  tile.tip = { "¿Barato o caro?", lines }
end

local function economyValue(key, default)
  local eco = ns.DATA and ns.DATA.economy
  return eco and tonumber(eco[key]) or default
end

local function supplyTile(tile, h, price)
  tile.tip = nil
  local depth = UI.DepthLine(h)
  local su = h and UI.SUPPLY[h.supply]
  -- Una idea por línea: la ficha es estrecha y la letra del juego, más ancha.
  local lines = {}
  if h and tonumber(h.units) then lines[#lines + 1] = UI.Int(h.units) .. " a la venta." end
  if h and tonumber(h.unitsMedian) then lines[#lines + 1] = "Lo normal: " .. UI.Int(h.unitsMedian) .. "." end
  if depth then lines[#lines + 1] = UI.Capitalize(depth) .. "." end
  local tip = {}
  if h and h.unitsMedian then
    tip[#tip + 1] = "«Lo normal» es la cantidad del medio de los 14 días anteriores: " .. UI.Int(h.unitsMedian) .. "."
  end
  if depth then
    tip[#tip + 1] = string.format("%s: lo que hay a menos de un %s del precio más bajo. Es tu competencia directa.",
      UI.Capitalize(depth), UI.Pct(economyValue("depthBand", 0.10)))
  end
  local _, _, advice = UI.SellAdvice(h, price and price.channel)
  if advice then tip[#tip + 1] = advice end
  tip[#tip + 1] = UI.Paint(string.format("Mucha o poca: regla de Greender, un %s más o menos que lo normal.",
    UI.Pct(economyValue("supplyBand", 0.30))), "faint")
  tile.tip = { "¿Hay mucha oferta?", tip }
  if su then return tile:Set(su.label, su.color, table.concat(lines, "\n")) end
  if not h or not h.enough then
    lines[#lines + 1] = missingDays(h)
  elseif not h.units then
    lines[#lines + 1] = "Hoy no hay cantidades guardadas."
  else
    lines[#lines + 1] = "Faltan cantidades de los últimos 14 días."
  end
  tile:Set("¿Cuánta oferta?", "muted", table.concat(lines, "\n"))
end

local function showDetail(p, id, fallback)
  local d = p.detail
  local price = UI.E("Price", id)
  local h = UI.E("History", id)
  if type(price) ~= "table" then price = nil end
  if type(h) ~= "table" then h = nil end
  d:Show()
  d.head.itemID = id
  d.icon:SetTexture(UI.ItemIcon(id))
  d.name:SetText(UI.ItemName(id, (price and price.name) or (fallback and fallback.name)))
  d.name:SetTextColor(UI.QualityColor((price and price.quality) or (fallback and fallback.quality)))
  local days = h and tonumber(h.days) or 0
  if days > 0 then
    local first = h.points and h.points[1]
    local today = UI.Today(h.currentDay) or h.currentDay
    local since = (first and today) and (today - first.day) or 0
    d.sub:SetText(string.format("%d %s con precio%s", days, days == 1 and "día" or "días",
      since >= 1 and (", desde " .. UI.DaysAgo(since)) or ""))
  else
    d.sub:SetText("Sin precios de otros días")
  end
  UI.SetMoney(d.now, (price and price.min) or (h and h.current), 0)

  trendTile(d.trendTile, h)
  levelTile(d.levelTile, h, price)
  supplyTile(d.supplyTile, h, price)
  d.chartCard.chart:SetHistory(h)
  d.chartCard.source:SetShown((h and h.enough and (h.source == "auctionator" or h.source == "mixed")) and true or false)

  local info = d.info
  local dash = UI.Paint("—", "faint")
  if price then
    local ch = T.channel[price.channel] or T.channel["sin salida"]
    setInfo(info, 1, "Precio fiable sin comisión", price.auction and UI.Money(price.auction) or dash)
    setInfo(info, 2, "A la venta", UI.Int(price.listed or 0) .. (price.auctions and (" en " .. UI.Int(price.auctions)) or ""))
    setInfo(info, 3, "Al mercader", price.vendor and UI.Money(price.vendor) or UI.Paint("no lo compra", "faint"))
    setInfo(info, 4, "Mejor salida", UI.Paint(ch.label, ch.color) .. "  " .. (price.net and UI.Money(price.net) or ""))
    setInfo(info, 5, "Fiabilidad", "")
    info.dots:SetLevel(price.reliability)
    info.dots:SetTip("Fiabilidad", PRICE_RELIABILITY[price.reliability] or "Sin precio en la subasta.")
    info.dots:Show()
  else
    setInfo(info, 1, "Precio de hoy", UI.Paint("no está en el último escaneo", "faint"))
    for i = 2, 5 do setInfo(info, i) end
    info.dots:Hide()
  end
  setInfo(info, 6, "Lo normal", (h and h.median) and UI.Money(h.median) or dash)
  info.note:SetText(table.concat(priceNotes(price), "\n"))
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

-- Resumen junto al título del buscador: «barato (-22 %) · bajando» y el enlace a la gráfica.
local function paintSummary(p, id)
  local price = id and UI.E("Price", id)
  if type(price) ~= "table" then
    p.summary:Hide(); p.open:Hide()
    return
  end
  p.summary:SetText(UI.TrendSummary(UI.E("Trend", id)) or "")
  p.summary:Show(); p.open:Show()
end

local function select(p, r)
  state.selected = r and r.id or nil
  state.selectedRow = r
  p.results:Render()
  showPrice(p.price, state.selected, r)
  paintSummary(p, state.selected)
end

local function openDetail(p, r)
  if not r or not r.id then return end
  state.selected = r.id
  state.selectedRow = r
  state.detail = r.id
  UI.Refresh("subasta")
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
  s.resale = UI.Link(s, "", function() UI.Show("suaper") end)
  s.resale:SetPoint("LEFT", s.detail, "RIGHT", 12, 0)
  s.resale:Hide()
  s.craft = UI.Link(s, "", function() UI.Show("suaper", { view = "craft" }) end)
  s.craft:Hide()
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
  a.done = UI.Link(a, "Ver cómo ganar ›", function() UI.Show("ganar") end)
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
    local chosen
    for _, r in ipairs(state.results) do if r.id == state.selected then chosen = r end end
    openDetail(p, chosen or state.results[1])
  end)
  p.edit:SetPoint("TOPLEFT", 0, y - 26)

  p.results = UI.List(p, {
    rowH = T.row.h,
    noHeader = true,
    columns = {
      { title = "Objeto", width = 196, kind = "item", get = function(r) return r.id, r.name, r.quality end },
      { title = "Mínimo", width = 80, align = "RIGHT", kind = "money", get = function(r) return r.min end },
      { title = "", width = T.chart.mark, kind = "trend", get = function(r)
        local t = UI.RowTrend(r)
        local tr = t and t.trend ~= "flat" and t.trend or nil
        return nil, tr and T.trend[tr].color, tr
      end },
    },
    isSelected = function(r) return r.id == state.selected end,
    itemOf = function(r) return r.id end,
    onClick = function(r) openDetail(p, r) end,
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
  p.price:SetScript("OnMouseUp", function()
    if state.selected then openDetail(p, state.selectedRow or { id = state.selected }) end
  end)

  p.open = UI.Link(p, "Ver gráfica ›", function()
    if state.selected then openDetail(p, state.selectedRow or { id = state.selected }) end
  end)
  p.open:SetPoint("BOTTOMRIGHT", p.price, "TOPRIGHT", 0, 4)
  p.summary = UI.Text(p, { size = T.size.small, justify = "RIGHT" })
  p.summary:SetPoint("RIGHT", p.open, "LEFT", -10, 0)
  p.summary:SetWidth(UI.ContentWidth() - LIST_W - T.pad - 110)
  p.summary:Hide(); p.open:Hide()

  p.detail = buildDetail(p)

  p.empty = UI.Empty(p)
  p.empty:SetPoint("TOPLEFT", 0, y - 20)
  p.empty:SetPoint("BOTTOMRIGHT")
end

local function setSearchVisible(p, on)
  p.searchTitle:SetShown(on); p.edit:SetShown(on); p.results:SetShown(on); p.price:SetShown(on)
  if not on then p.noResults:Hide(); p.summary:Hide(); p.open:Hide() end
end

local function setMainVisible(p, on)
  p.status:SetShown(on); p.action:SetShown(on)
  if not on then setSearchVisible(p, false); p.empty:Hide() end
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
    local resale = UI.Suaper and UI.Suaper.Resale() or nil
    local n = resale and (#(resale.shop or {}) + #(resale.flip or {})) or 0
    s.resale:SetLabel(n == 1 and "1 reventa en Suaper ›" or (n .. " reventas en Suaper ›"))
    s.resale:SetShown(n > 0)
    local craft = UI.Suaper and UI.Suaper.Craft and UI.Suaper.Craft() or nil
    local c = craft and #(craft.rows or {}) or 0
    s.craft:SetLabel(c == 1 and "1 fabricación rentable ›" or (c .. " fabricaciones rentables ›"))
    s.craft:ClearAllPoints()
    s.craft:SetPoint("LEFT", n > 0 and s.resale or s.detail, "RIGHT", 12, 0)
    s.craft:SetShown(c > 0)
  else
    s.resale:Hide()
    s.craft:Hide()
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
  if type(arg) == "table" and arg.search then
    state.selected = nil
    state.searchToken = state.searchToken + 1
    p.edit:SetText(arg.search)
    runSearch(p, arg.search)
    state.detail = state.results[1] and state.results[1].id or nil
    state.selectedRow = state.results[1]
    state.selected = state.detail
  elseif type(arg) == "table" and arg.item then
    state.detail = tonumber(arg.item)
  end
  if state.detail then
    setMainVisible(p, false)
    showDetail(p, state.detail, state.selectedRow)
    return
  end
  p.detail:Hide()
  setMainVisible(p, true)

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
    -- Sin resultados: se queda en el buscador con el aviso «No está en el último escaneo».
    select(p, state.results[1])
  else
    runSearch(p, p.edit:GetText() or state.query)
    local found
    for _, r in ipairs(state.results) do if r.id == state.selected then found = r end end
    showPrice(p.price, state.selected, found)
    paintSummary(p, state.selected)
  end
end

UI.Register("subasta", {
  title = "Subasta", icon = T.icon.subasta, order = 3,
  Build = build,
  Refresh = refresh,
  -- Entrar en Subasta abre el buscador; solo un objeto pedido (bolsas, /gr precio) abre su ficha.
  OnShow = function(p, arg)
    if not (type(arg) == "table" and (arg.item or arg.search)) then state.detail = nil end
  end,
  OnProgress = function(p, text, fraction)
    if p.action.closed:IsShown() or fraction == 1 or not (ns.IsBusy and ns.IsBusy()) then
      return UI.Refresh("subasta")
    end
    paintProgress(p, text, fraction)
  end,
})
