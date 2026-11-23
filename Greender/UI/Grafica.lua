local ADDON, ns = ...
local UI = ns.UI
local T = UI.T
local C = T.chart

local floor, max, min = math.floor, math.max, math.min

-- Textos del histórico ----------------------------------------------------------------------------

local WEEKDAYS = { "domingo", "lunes", "martes", "miércoles", "jueves", "viernes", "sábado" }
local MONTHS = { "enero", "febrero", "marzo", "abril", "mayo", "junio", "julio", "agosto", "septiembre",
  "octubre", "noviembre", "diciembre" }

-- Día de hoy con la misma regla que el histórico (día local); sin ella, el último día con precio.
function UI.Today(fallback)
  local H = ns.History
  local ok, day = false, nil
  if H and H.Today then ok, day = pcall(H.Today) end
  day = ok and tonumber(day) or nil
  if fallback then return max(day or fallback, fallback) end
  return day
end

function UI.DaysAgo(n)
  n = floor(tonumber(n) or 0)
  if n <= 0 then return "hoy" end
  if n == 1 then return "ayer" end
  return string.format("hace %d días", n)
end

local function dateText(t)
  if type(date) ~= "function" or not tonumber(t) then return nil end
  local ok, d = pcall(date, "*t", t)
  if not ok or type(d) ~= "table" or not d.day then return nil end
  return UI.Capitalize(string.format("%s %d de %s", WEEKDAYS[d.wday] or "", d.day, MONTHS[d.month] or ""))
end

-- «un 22 % más barato de lo normal»; nil sin nivel.
function UI.LevelPhrase(level, pct)
  pct = tonumber(pct)
  if not level or not pct then return nil end
  if level == "normal" then return "cerca de lo normal" end
  local word = pct < 0 and "barato" or "caro"
  return string.format("un %s más %s de lo normal", UI.Pct(math.abs(pct)), word)
end

-- Oferta (unidades a la venta frente a lo normal). Se lee como vendedor: mucha oferta es competencia.
UI.SUPPLY = {
  high = { label = "Mucha oferta", short = "mucha oferta", color = "amber" },
  normal = { label = "Oferta normal", short = "oferta normal", color = "muted" },
  low = { label = "Poca oferta", short = "poca oferta", color = "accent" },
}

-- «barato (−22 %) · bajando · mucha oferta»: lo que aporta algo; nil si todo es normal o no hay datos.
function UI.TrendSummary(t)
  if type(t) ~= "table" then return nil end
  local parts = {}
  local lv = t.level and T.level[t.level]
  if lv and t.level ~= "normal" then
    local pct = tonumber(t.levelPct)
    local sign = pct and (pct < 0 and "-" or "+") or ""
    parts[#parts + 1] = UI.Paint(lv.short .. (pct and (" (" .. sign .. UI.Pct(math.abs(pct)) .. ")") or ""), lv.color)
  end
  local tr = t.trend and T.trend[t.trend]
  if tr and t.trend ~= "flat" then
    parts[#parts + 1] = UI.Paint(t.trend == "up" and "subiendo" or "bajando", tr.color)
  end
  local su = t.supply ~= "normal" and UI.SUPPLY[t.supply]
  if su then parts[#parts + 1] = UI.Paint(su.short, su.color) end
  if #parts == 0 then return nil end
  return table.concat(parts, UI.Paint(" · ", "faint"))
end

-- «606 a la venta · lo normal 410»; nil sin unidades.
function UI.SupplyLine(t)
  local units = type(t) == "table" and tonumber(t.units)
  if not units then return nil end
  local s = UI.Int(units) .. " a la venta"
  if tonumber(t.unitsMedian) then s = s .. " · lo normal " .. UI.Int(t.unitsMedian) end
  return s
end

-- «480 entre 32 p y 35 p»: lo que hay a menos de un 10 % del precio más bajo; nil sin escalera de precios.
function UI.DepthLine(t)
  local depth = type(t) == "table" and tonumber(t.depth)
  if not depth or not tonumber(t.depthLow) then return nil end
  if not tonumber(t.depthHigh) or t.depthHigh <= t.depthLow then
    return string.format("%s a %s", UI.Int(depth), UI.Money(t.depthLow))
  end
  return string.format("%s entre %s y %s", UI.Int(depth), UI.Money(t.depthLow), UI.Money(t.depthHigh))
end

-- Oferta y profundidad en la descripción de una fila.
function UI.AddSupplyLines(tooltip, t)
  if not tooltip or type(t) ~= "table" then return false end
  local line, depth = UI.SupplyLine(t), UI.DepthLine(t)
  if not line and not depth then return false end
  local su = UI.SUPPLY[t.supply]
  if su and line then
    local r, g, b = UI.Color(su.color)
    tooltip:AddDoubleLine(su.label, line, r, g, b, 1, 1, 1)
  elseif line then
    tooltip:AddDoubleLine("A la venta", UI.Int(t.units), 0.8, 0.8, 0.8, 1, 1, 1)
  end
  if depth then tooltip:AddDoubleLine("Cerca del más bajo", depth, 0.8, 0.8, 0.8, 1, 1, 1) end
  return true
end

-- Tendencia de una fila de lista: la que trae el motor o, si no, la de E.Trend.
function UI.RowTrend(row)
  if type(row) ~= "table" then return nil end
  if type(row.trend) == "table" then return row.trend end
  local id = tonumber(row.id)
  if not id or id <= 0 then return nil end
  local t = UI.E("Trend", id)
  return type(t) == "table" and t or nil
end

-- Textos del consejo que junta precio y oferta (la regla está en pricing.market_advice y E.Advice).
local ADVICE = {
  sell_now = { "Vende ya", "accent", "Está caro y hay poca competencia: vende ya." },
  sell = { "Vende", "accent", "Está caro: buen momento para vender." },
  sell_soon = { "Vende", "accent", "Está caro, pero hay mucha oferta: vende pronto, antes de que baje." },
  sell_quiet = { "Vende", "accent", "Hay poca competencia: buen momento para vender." },
  sell_few = { "Vende pocos", "amber", "Hay mucha oferta: vende pocos cada vez o bajará el precio." },
  wait_full = { "Espera", "amber", "Está barato y el mercado está lleno: espera a que se vacíe." },
  wait = { "Espera", "amber", "Está barato: si no tienes prisa, espera a que vuelva a lo normal." },
}

-- Consejo de venta solo si la subasta es la mejor salida: palabra, color y frase; nil cuando no aporta nada.
function UI.SellAdvice(t, channel)
  if channel ~= "subasta" or type(t) ~= "table" then return nil end
  local code = t.advice
  if code == nil then code = UI.E("Advice", t.level, t.trend, t.supply) end
  -- Motor sin E.Advice (cargado a medias tras un /reload): solo el precio, como antes de la oferta.
  if code == nil and not (ns.Engine and ns.Engine.Advice) then
    if t.level == "expensive" then
      code = "sell"
    elseif t.level == "cheap" and t.trend ~= "down" then
      code = "wait"
    end
  end
  local a = ADVICE[code]
  if not a then return nil end
  return a[1], a[2], a[3]
end

-- Flecha de tendencia ------------------------------------------------------------------------------

-- Dibujada con líneas: ni el juego ni el visor tienen una flecha hacia arriba en texturas fiables.
function UI.TrendIcon(parent, size)
  size = size or C.mark
  local f = CreateFrame("Frame", nil, parent)
  f:SetSize(size, size)
  f.lines = {}
  local canLine = f.CreateLine ~= nil
  for i = 1, 2 do
    if canLine then
      local l = f:CreateLine(nil, "OVERLAY")
      l:SetThickness(2)
      f.lines[i] = l
    end
  end
  function f:SetTrend(trend, color)
    if not canLine or not trend then return self:Hide() end
    local r, g, b, a = UI.Color(color or (T.trend[trend] and T.trend[trend].color) or "muted")
    local s = size
    local l1, l2 = self.lines[1], self.lines[2]
    if trend == "up" then
      l1:SetStartPoint("BOTTOMLEFT", self, 0, s * 0.3); l1:SetEndPoint("BOTTOMLEFT", self, s * 0.5, s * 0.75)
      l2:SetStartPoint("BOTTOMLEFT", self, s * 0.5, s * 0.75); l2:SetEndPoint("BOTTOMLEFT", self, s, s * 0.3)
    elseif trend == "down" then
      l1:SetStartPoint("BOTTOMLEFT", self, 0, s * 0.7); l1:SetEndPoint("BOTTOMLEFT", self, s * 0.5, s * 0.25)
      l2:SetStartPoint("BOTTOMLEFT", self, s * 0.5, s * 0.25); l2:SetEndPoint("BOTTOMLEFT", self, s, s * 0.7)
    else
      l1:SetStartPoint("BOTTOMLEFT", self, 0, s * 0.5); l1:SetEndPoint("BOTTOMLEFT", self, s, s * 0.5)
      l2:SetStartPoint("BOTTOMLEFT", self, 0, s * 0.5); l2:SetEndPoint("BOTTOMLEFT", self, s, s * 0.5)
    end
    l1:SetColorTexture(r, g, b, a); l2:SetColorTexture(r, g, b, a)
    self:Show()
  end
  return f
end

-- Gráfica ------------------------------------------------------------------------------------------

local function emptyText(h)
  local days = type(h) == "table" and tonumber(h.days) or 0
  if days <= 0 then
    return "Aún no hay precios guardados de este objeto.", "Escanea la subasta y empezará la gráfica."
  end
  local first = days == 1 and "Llevas 1 día de precios." or string.format("Llevas %d días de precios.", days)
  local second = days == 1 and "Escanea otro día y aquí verás si sube o baja."
    or "Escanea un día más y aquí verás si sube o baja."
  return first, second
end

local function pool(list, i, make)
  local o = list[i]
  if not o then o = make() list[i] = o end
  return o
end

local function hideFrom(list, n)
  for i = n, #list do list[i]:Hide() end
end

local function color(tex, c) tex:SetColorTexture(c[1], c[2], c[3], c[4] or 1) end

function UI.Chart(parent, w, h)
  local f = CreateFrame("Frame", nil, parent)
  f:SetSize(w, h)
  local plotW, plotH = w - C.axisW - C.right, h - C.top - C.bottom
  f.plotW, f.plotH = plotW, plotH

  local plot = CreateFrame("Frame", nil, f)
  plot:SetPoint("TOPLEFT", C.axisW, -C.top)
  plot:SetSize(plotW, plotH)
  f.plot = plot
  f.canLine = plot.CreateLine ~= nil

  local base = plot:CreateTexture(nil, "BACKGROUND")
  base:SetPoint("BOTTOMLEFT"); base:SetPoint("BOTTOMRIGHT"); base:SetHeight(1)
  base:SetColorTexture(UI.Color("border"))
  f.base = base

  f.today = plot:CreateTexture(nil, "BACKGROUND", nil, 1)
  color(f.today, C.today)
  f.hover = plot:CreateTexture(nil, "ARTWORK", nil, -1)
  f.hover:SetWidth(1)
  color(f.hover, C.hover)
  f.hover:Hide()

  f.grid, f.yLabels = {}, {}
  for i = 1, 2 do
    local g = plot:CreateTexture(nil, "BACKGROUND", nil, 2)
    g:SetHeight(1)
    color(g, C.grid)
    f.grid[i] = g
    local l = UI.Text(f, { font = "num", size = T.size.small, color = "muted", justify = "RIGHT" })
    l:SetWidth(C.axisW - 10)
    f.yLabels[i] = l
  end

  -- La mediana va a trazos para no confundirla con la rejilla.
  f.dashes = {}
  local DASH, STEP = 6, 10
  for i = 1, floor(plotW / STEP) do
    local d = plot:CreateTexture(nil, "ARTWORK", nil, -2)
    d:SetSize(DASH, C.median)
    color(d, C.medianC)
    d.x = (i - 1) * STEP
    f.dashes[i] = d
  end
  f.medianLabel = UI.Text(plot, { size = T.size.tiny, color = "amber", justify = "RIGHT", text = "lo normal" })

  f.xLeft = UI.Text(f, { size = T.size.tiny, color = "muted" })
  f.xLeft:SetPoint("TOPLEFT", plot, "BOTTOMLEFT", 0, -4)
  f.xRight = UI.Text(f, { size = T.size.tiny, color = "muted", justify = "RIGHT", text = "hoy" })
  f.xRight:SetPoint("TOPRIGHT", plot, "BOTTOMRIGHT", 0, -4)

  f.segs, f.dots, f.hits, f.bars = {}, {}, {}, {}
  f.barsLabel = UI.Text(f, { size = T.size.tiny, color = "faint", justify = "CENTER" })
  f.barsLabel:SetPoint("TOP", plot, "BOTTOM", 0, -4)

  f.empty = CreateFrame("Frame", nil, f)
  f.empty:SetAllPoints()
  f.empty.title = UI.Text(f.empty, { size = T.size.h2, font = "title", justify = "CENTER", wrap = true })
  f.empty.title:SetPoint("BOTTOM", f.empty, "CENTER", 0, 2)
  f.empty.title:SetWidth(w - 2 * T.pad)
  f.empty.text = UI.Text(f.empty, { size = T.size.body, color = "muted", justify = "CENTER", wrap = true })
  f.empty.text:SetPoint("TOP", f.empty, "CENTER", 0, -6)
  f.empty.text:SetWidth(w - 2 * T.pad)

  local function showPlot(on)
    plot:SetShown(on)
    for i = 1, 2 do f.yLabels[i]:SetShown(on) end
    f.xLeft:SetShown(on); f.xRight:SetShown(on)
    if not on then f.barsLabel:Hide() end
    f.empty:SetShown(not on)
  end

  local function onEnter(hit)
    local p = hit.point
    if not p then return end
    f.hover:ClearAllPoints()
    f.hover:SetPoint("TOPLEFT", plot, "TOPLEFT", hit.px, 0)
    f.hover:SetPoint("BOTTOMLEFT", plot, "BOTTOMLEFT", hit.px, 0)
    f.hover:Show()
    if not GameTooltip then return end
    GameTooltip:SetOwner(hit, "ANCHOR_RIGHT")
    GameTooltip:SetText(dateText(p.time) or UI.DaysAgo(f.todayDay - p.day), 1, 1, 1)
    GameTooltip:AddLine(UI.DaysAgo(f.todayDay - p.day), 0.6, 0.6, 0.6)
    GameTooltip:AddDoubleLine("Precio más bajo", UI.Money(p.min), 0.8, 0.8, 0.8, 1, 1, 1)
    if tonumber(p.units) then
      GameTooltip:AddDoubleLine("A la venta", UI.Int(p.units), 0.8, 0.8, 0.8, 1, 1, 1)
    end
    if p.own == false then GameTooltip:AddLine("Precio guardado por Auctionator", 0.6, 0.6, 0.6) end
    GameTooltip:Show()
  end
  local function onLeave()
    f.hover:Hide()
    UI.HideTooltip()
  end

  function f:SetHistory(hist)
    self.history = hist
    local points = type(hist) == "table" and type(hist.points) == "table" and hist.points or {}
    local n = #points
    if type(hist) ~= "table" or not hist.enough or n < 3 then
      local a, b = emptyText(hist)
      self.empty.title:SetText(a)
      self.empty.text:SetText(b)
      showPlot(false)
      return
    end
    showPlot(true)

    local first = points[1].day
    local today = UI.Today(points[n].day)
    self.todayDay = today
    local range = max(1, today - first)
    local lo, hi = points[1].min, points[1].min
    for _, p in ipairs(points) do
      lo = min(lo, p.min)
      hi = max(hi, p.min)
    end
    local median = tonumber(hist.median)
    local top, bottom = max(hi, median or hi), min(lo, median or lo)
    local pad = (top - bottom) * 0.12
    if pad <= 0 then pad = max(1, top * 0.1) end
    top, bottom = top + pad, max(0, bottom - pad)
    local span = max(1, top - bottom)
    local maxUnits = 0
    for _, p in ipairs(points) do maxUnits = max(maxUnits, tonumber(p.units) or 0) end
    -- Las unidades van en barras al pie, con su propia escala; el precio se dibuja por encima de ellas.
    local barH = maxUnits > 0 and floor(plotH * 0.24) or 0
    local base = floor(barH * 0.7)
    local function X(day) return (day - first) / range * plotW end
    local function Y(v) return base + (v - bottom) / span * (plotH - base) end

    -- Precio más alto y más bajo de la gráfica, con su raya.
    local marks = { hi, lo }
    if Y(hi) - Y(lo) < 16 then marks = { hi } end
    for i = 1, 2 do
      local v = marks[i]
      local g, l = self.grid[i], self.yLabels[i]
      if v then
        g:ClearAllPoints()
        g:SetPoint("BOTTOMLEFT", plot, "BOTTOMLEFT", 0, Y(v))
        g:SetPoint("BOTTOMRIGHT", plot, "BOTTOMRIGHT", 0, Y(v))
        g:Show()
        l:ClearAllPoints()
        l:SetPoint("RIGHT", plot, "BOTTOMLEFT", -8, Y(v))
        UI.SetMoney(l, v)
        l:Show()
      else
        g:Hide(); l:Hide()
      end
    end

    if median then
      local y = Y(median)
      for _, d in ipairs(self.dashes) do
        d:ClearAllPoints()
        d:SetPoint("BOTTOMLEFT", plot, "BOTTOMLEFT", d.x, y)
        d:Show()
      end
      self.medianLabel:ClearAllPoints()
      -- En la columna del eje, a su altura, donde no tapa los últimos días; si choca con un importe del eje,
      -- dentro de la gráfica al principio de la raya.
      local clash = false
      for _, v in ipairs(marks) do if math.abs(Y(v) - y) < 14 then clash = true end end
      if not clash then
        self.medianLabel:SetJustifyH("RIGHT")
        self.medianLabel:SetPoint("RIGHT", plot, "BOTTOMLEFT", -8, y)
      elseif y + 14 < plotH then
        self.medianLabel:SetJustifyH("LEFT")
        self.medianLabel:SetPoint("BOTTOMLEFT", plot, "BOTTOMLEFT", 2, y + 3)
      else
        self.medianLabel:SetJustifyH("LEFT")
        self.medianLabel:SetPoint("TOPLEFT", plot, "BOTTOMLEFT", 2, y - 3)
      end
      self.medianLabel:Show()
    else
      for _, d in ipairs(self.dashes) do d:Hide() end
      self.medianLabel:Hide()
    end

    local slot = max(6, plotW / range)
    self.today:ClearAllPoints()
    self.today:SetPoint("TOPRIGHT", plot, "TOPRIGHT", 0, 0)
    self.today:SetPoint("BOTTOMRIGHT", plot, "BOTTOMRIGHT", 0, 0)
    self.today:SetWidth(min(slot, 18))
    self.xLeft:SetText(UI.DaysAgo(today - first))

    local slotW = max(2, min(10, floor(slot * 0.55)))
    local barN = 0
    for i, p in ipairs(points) do
      local u = tonumber(p.units)
      if u and u > 0 and barH > 0 then
        barN = barN + 1
        local b = pool(self.bars, barN, function() return plot:CreateTexture(nil, "BACKGROUND", nil, 3) end)
        b:ClearAllPoints()
        b:SetPoint("BOTTOM", plot, "BOTTOMLEFT", X(p.day), 0)
        b:SetSize(slotW, max(1, u / maxUnits * barH))
        local r, g, bl = UI.Color("muted")
        b:SetColorTexture(r, g, bl, i == n and 0.45 or 0.22)
        b:Show()
      end
    end
    hideFrom(self.bars, barN + 1)
    if barN > 0 then
      self.barsLabel:SetText("barras: a la venta, hasta " .. UI.Int(maxUnits))
      self.barsLabel:Show()
    else
      self.barsLabel:Hide()
    end

    -- Solo se unen días seguidos: un día sin escaneo queda como hueco, sin inventar el precio.
    local segN = 0
    if self.canLine then
      for i = 2, n do
        local a, b = points[i - 1], points[i]
        if b.day - a.day == 1 then
          segN = segN + 1
          local l = pool(self.segs, segN, function()
            local line = plot:CreateLine(nil, "ARTWORK")
            line:SetThickness(C.line)
            return line
          end)
          l:SetStartPoint("BOTTOMLEFT", plot, X(a.day), Y(a.min))
          l:SetEndPoint("BOTTOMLEFT", plot, X(b.day), Y(b.min))
          color(l, (a.own == false or b.own == false) and C.aux or C.line_c)
          l:Show()
        end
      end
    end
    hideFrom(self.segs, segN + 1)

    for i, p in ipairs(points) do
      local d = pool(self.dots, i, function()
        local t = plot:CreateTexture(nil, "OVERLAY")
        t:SetTexture(T.tex.dot)
        return t
      end)
      local s = (i == n) and C.dotNow or C.dot
      d:SetSize(s, s)
      d:ClearAllPoints()
      d:SetPoint("CENTER", plot, "BOTTOMLEFT", X(p.day), Y(p.min))
      local c = p.own == false and C.aux or C.line_c
      d:SetVertexColor(c[1], c[2], c[3], 1)
      d:Show()

      local hit = pool(self.hits, i, function()
        local b = CreateFrame("Button", nil, plot)
        b:SetScript("OnEnter", function(self2) ns.Try("ui-chart-enter", onEnter, self2) end)
        b:SetScript("OnLeave", onLeave)
        return b
      end)
      hit.point = p
      hit.px = X(p.day)
      local hw = min(slot, 24)
      hit:ClearAllPoints()
      hit:SetPoint("TOPLEFT", plot, "TOPLEFT", max(0, hit.px - hw / 2), 0)
      hit:SetSize(hw, plotH)
      hit:Show()
    end
    hideFrom(self.dots, n + 1)
    hideFrom(self.hits, n + 1)
  end

  f:SetHistory(nil)
  return f
end
