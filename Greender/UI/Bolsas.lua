local ADDON, ns = ...
local UI = ns.UI
local T = UI.T

local state = { char = nil }

local CHANNELS = { "subasta", "mercader", "desencantar" }

local function charOptions()
  local opts = {}
  for _, c in ipairs(UI.E("Chars") or {}) do
    local label = UI.ClassColorName(c.name or c.key or "?", c.classFile)
    if c.level then label = label .. UI.Paint("  " .. math.floor(c.level), "muted") end
    opts[#opts + 1] = { value = c.key, label = label }
  end
  return opts
end

-- Marca tras «Subasta»: el consejo si lo hay; si no, la flecha cuando sube o baja. Nada en las demás salidas.
local function rowMark(r)
  if r.channel ~= "subasta" then return r.channel end
  local t = UI.RowTrend(r)
  if not t then return r.channel end
  local word, color = UI.SellAdvice(t, r.channel)
  local arrow = (t.trend == "up" or t.trend == "down") and t.trend or nil
  return r.channel, word, color, arrow
end

local function build(p)
  local top = UI.Card(p)
  top:SetPoint("TOPLEFT")
  top:SetPoint("TOPRIGHT")
  top:SetHeight(96)
  p.top = top

  top.label = UI.Text(top, { size = T.size.small, color = "muted", text = "Si lo vendes todo como dice Greender" })
  top.label:SetPoint("TOPLEFT", T.pad, -T.pad)
  top.total = UI.Text(top, { size = T.size.big, font = "num" })
  top.total:SetPoint("TOPLEFT", top.label, "BOTTOMLEFT", 0, -6)
  top.when = UI.Text(top, { size = T.size.small, color = "muted" })
  top.when:SetPoint("BOTTOMLEFT", T.pad, T.pad - 2)

  top.sell = UI.Link(top, "Poner a la venta ›", function() UI.Show("vender") end)
  top.sell:SetPoint("BOTTOMRIGHT", -T.pad, T.pad - 6)

  top.charLabel = UI.Text(top, { size = T.size.small, color = "muted", text = "Personaje", justify = "RIGHT" })
  top.char = UI.Dropdown(top, 190, function(key)
    state.char = key
    UI.Refresh("bolsas")
  end)
  top.char:SetPoint("TOPRIGHT", -T.pad, -T.pad - 14)
  top.charLabel:SetPoint("BOTTOMLEFT", top.char, "TOPLEFT", 0, 4)

  -- Totales por salida, en tres columnas fijas
  p.split = {}
  local w = math.floor((UI.ContentWidth() - 2 * T.gap) / 3)
  for i, ch in ipairs(CHANNELS) do
    local f = UI.Card(p)
    f:SetSize(w, 52)
    f:SetPoint("TOPLEFT", (i - 1) * (w + T.gap), -96 - T.gap)
    local def = T.channel[ch]
    f.name = UI.Text(f, { size = T.size.small, font = "title", color = def.color, text = def.label })
    f.name:SetPoint("TOPLEFT", 12, -9)
    f.value = UI.Text(f, { size = T.size.num + 2, font = "num" })
    f.value:SetPoint("BOTTOMLEFT", 12, 8)
    f.count = UI.Text(f, { size = T.size.small, color = "muted", justify = "RIGHT" })
    f.count:SetPoint("BOTTOMRIGHT", -12, 9)
    p.split[ch] = f
  end

  p.list = UI.List(p, {
    rowH = T.row.h,
    columns = {
      { title = "Objeto", width = 232, kind = "item", get = function(r) return r.id, r.name, r.quality, r.count end },
      { title = "Dónde", width = 44, kind = "text", get = function(r) return r.where == "banco" and "Banco" or "Bolsas", "muted" end },
      -- Ancho para «Subasta  Vende pocos» con la letra del juego, más ancha que la del visor.
      { title = "Qué hacer", width = 124, kind = "badge", get = rowMark },
      { title = "Cada uno", width = 96, align = "RIGHT", kind = "money", get = function(r) return r.unit end },
      { title = "Total", width = 100, align = "RIGHT", kind = "money", get = function(r) return r.total end },
    },
    itemOf = function(r) return r.id end,
    onEnter = function(row, r)
      UI.ItemTooltip(row, r.id)
      if not GameTooltip then return end
      local t = r.channel == "subasta" and UI.RowTrend(r) or nil
      local _, _, advice = UI.SellAdvice(t, r.channel)
      local hasSupply = t and (UI.SupplyLine(t) or UI.DepthLine(t))
      local quest = r.channel == "subasta" and r.note and r.note:find("objeto de misión", 1, true)
      if not (advice or hasSupply or quest) then return end
      GameTooltip:AddLine(" ")
      if quest then GameTooltip:AddLine("Es de misión: guárdalo si lo necesitas.", 1, 0.82, 0, true) end
      if advice then GameTooltip:AddLine(advice, 1, 1, 1, true) end
      if hasSupply then UI.AddSupplyLines(GameTooltip, t) end
      GameTooltip:Show()
    end,
    onClick = function(r) if r.id and r.channel == "subasta" then UI.Show("subasta", { item = r.id }) end end,
  })
  p.list:SetPoint("TOPLEFT", 0, -96 - T.gap - 52 - T.pad)
  p.list:SetPoint("BOTTOMRIGHT")

  p.empty = UI.Empty(p)
  p.empty:SetPoint("TOPLEFT", 0, -150)
  p.empty:SetPoint("BOTTOMRIGHT")
end

local function setVisible(p, on)
  p.list:SetShown(on)
  for _, f in pairs(p.split) do f:SetShown(on) end
end

local function refresh(p)
  local st = UI.Status()
  local opts = charOptions()
  local main = UI.Main()
  if not state.char then state.char = main and main.key end
  p.top.char:SetOptions(opts)
  p.top.char:SetValue(state.char)
  UI.SetContext("")

  local function empty(opts2)
    setVisible(p, false)
    p.top.total:SetText(UI.Paint("—", "faint"))
    p.top.when:SetText("")
    p.empty:Set(opts2)
  end

  if not st.hasScan then
    return empty({ icon = T.icon.subasta, title = "Primero, mira los precios",
      text = "Para saber qué vale lo que llevas, Greender necesita un escaneo de la subasta.",
      button = "Ir a Subasta", onClick = function() UI.Show("subasta") end })
  end

  local bags = UI.E("Bags", state.char)
  if type(bags) ~= "table" or not bags.rows then
    return empty({ icon = T.icon.bolsas, title = "Aún no he visto estas bolsas",
      text = "Entra con ese personaje un momento. Para el banco, abre el banco una vez.",
      button = "Ver Farmear", onClick = function() UI.Show("hoy") end })
  end

  p.empty:Hide()
  if main and state.char == main.key and (#GreenderDB.sessions > 0 or st.sessionsCount and st.sessionsCount > 0) then
    UI.DB().guide.seen.bolsas = true
  end
  p.top.total:SetText(UI.Money(bags.total or 0))
  local when = bags.time and UI.Ago(time() - bags.time) or nil
  p.top.when:SetText(string.format("%d objetos%s", math.floor(bags.count or #bags.rows), when and (" · vistos " .. when) or ""))

  local sums = {}
  for _, ch in ipairs(CHANNELS) do sums[ch] = { total = 0, n = 0 } end
  for _, r in ipairs(bags.rows) do
    local s = sums[r.channel]
    if s then
      s.total = s.total + (r.total or 0)
      s.n = s.n + 1
    end
  end
  setVisible(p, true)
  for _, ch in ipairs(CHANNELS) do
    local f = p.split[ch]
    f.value:SetText(UI.Money(sums[ch].total))
    f.count:SetText(sums[ch].n == 1 and "1 objeto" or (sums[ch].n .. " objetos"))
  end
  if #bags.rows == 0 then
    p.list:SetData({})
    p.empty:ClearAllPoints()
    p.empty:SetPoint("TOPLEFT", 0, -230)
    p.empty:SetPoint("BOTTOMRIGHT")
    p.empty:Set({ icon = T.icon.bolsas, title = "Nada que vender", text = "Tus bolsas no llevan nada con valor. ¡A farmear!",
      button = "Ver adónde ir", onClick = function() UI.Show("hoy") end })
    return
  end
  p.empty:ClearAllPoints()
  p.empty:SetPoint("TOPLEFT", 0, -150)
  p.empty:SetPoint("BOTTOMRIGHT")
  p.list:SetData(bags.rows)
end

UI.Register("bolsas", {
  title = "Bolsas", icon = T.icon.bolsas, order = 2,
  Build = build,
  Refresh = refresh,
})
