local ADDON, ns = ...
local UI = ns.UI
local T = UI.T

-- Suaper: reventa entre la tienda y la subasta, y qué compensa fabricar. Solo enseña la cuenta: comprar, fabricar y
-- vender lo hace el jugador a mano.

local TOP_H = 100
local SWITCH_W = 166
local SWITCH_H = 24
local state = { view = "shop", detail = nil }

local VIEWS = {
  shop = { label = "Comprar en tienda", title = "Comprar en la tienda y vender en la subasta" },
  flip = { label = "Comprar en subasta", title = "Comprar en la subasta y vender al mercader" },
  craft = { label = "Fabricar", title = "Fabricar con tus recetas y vender" },
}
local VIEW_ORDER = { "shop", "flip", "craft" }

local function resale()
  local r = UI.E("Resale")
  return type(r) == "table" and r or nil
end

local function craft()
  local r = UI.E("Craft")
  return type(r) == "table" and r or nil
end

local function rowsOf(r, view)
  if view == "craft" then return r and type(r.rows) == "table" and r.rows or {} end
  return r and type(r[view]) == "table" and r[view] or {}
end

local function coordsText(v)
  if not (v and v.x and v.y) then return nil end
  return string.format("%.1f, %.1f", v.x, v.y)
end

-- «Mercader · Elwynn» o el nombre solo; la zona sale del mapa del juego.
local function vendorLine(v)
  if not v then return "" end
  return v.zone and (v.name .. " · " .. v.zone) or v.name
end

local function canMark(v)
  return v and v.mapID and v.x and v.y and UI.MarkOnMap and true or false
end

local TREND_TEXT = { up = "subiendo", down = "bajando", flat = "estable" }

local function unitsText(n)
  n = math.floor(tonumber(n) or 0)
  return n == 1 and "1 unidad" or (UI.Int(n) .. " unidades")
end

local function timesText(n)
  n = math.floor(tonumber(n) or 0)
  return n == 1 and "1 vez" or (UI.Int(n) .. " veces")
end

-- «Prueba» o «Prueba y Banco»: quién sabe la receta, el personaje con el que juegas primero.
local function whoNames(r)
  local names = {}
  for _, w in ipairs(r.who or {}) do names[#names + 1] = w.name or "?" end
  if #names <= 1 then return names[1] or "?" end
  return table.concat(names, ", ", 1, #names - 1) .. " y " .. names[#names]
end

local function whoProfession(r)
  local w = r.who and r.who[1]
  return w and w.profession or ""
end

-- «Sastrería · Personaje1 y Personaje2», bajo el nombre del producto.
local function whoLine(r)
  local prof = whoProfession(r)
  return prof ~= "" and prof .. " · " .. whoNames(r) or whoNames(r)
end

-- Lista ----------------------------------------------------------------------------------------------

-- Columnas iguales en las dos vistas de reventa; cambia lo que significa cada una. Anchos con holgura para la letra
-- del juego. En la lista, desde 1 oro se quita el cobre y desde 100 oros la plata: con ocho columnas no cabe y la
-- cuenta exacta está en la ficha.
local function short(copper)
  if type(copper) ~= "number" then return nil end
  local unit = math.abs(copper) >= 1000000 and 10000 or math.abs(copper) >= 10000 and 100 or 1
  return math.floor(copper / unit + 0.5) * unit
end

local function buyOf(r)
  if state.view == "flip" then return short(r.avg) end
  return short(r.buy), r.estimated and "muted" or nil, r.estimated and "≈" or nil
end

local function unitProfit(r)
  if state.view == "flip" then return r.units and r.units > 0 and short(r.profit / r.units) or nil, "accent" end
  return short(r.profitUnit), "accent"
end

local function marginOf(r)
  local m = r.margin
  if state.view == "flip" then m = (r.cost and r.cost > 0) and r.profit / r.cost or nil end
  if m and m >= 10 then return ">999 %", "accent" end
  return m and UI.Pct(m) or "—", "accent"
end

local function whereOf(r)
  if state.view == "flip" then return "Cualquier mercader", "muted" end
  return r.vendor and r.vendor.name or "—", r.vendor and r.vendor.visited and "text" or "muted"
end

local function rowTooltip(row, r)
  local lines = {}
  if state.view == "flip" then
    lines[1] = string.format("Compra %s en la subasta a %s de media.", unitsText(r.units), UI.Money(r.avg or 0))
    lines[2] = string.format("El mercader paga %s cada una.", UI.Money(r.vendorPrice or 0))
  else
    lines[1] = string.format("Compra %s a %s%s.", unitsText(r.units), r.estimated and "≈ " or "", UI.Money(r.buy or 0))
    lines[2] = "Compra: " .. (r.provenance or "?")
    if r.vendor then lines[3] = "Tienda: " .. vendorLine(r.vendor) end
  end
  lines[#lines + 1] = "Pulsa para ver la cuenta entera."
  UI.TextTooltip(row, UI.ItemName(r.id, r.name), lines)
end

local function sellWhere(r)
  return r.channel == "mercader" and "al mercader" or "en la subasta"
end

local function craftTooltip(row, r)
  UI.TextTooltip(row, UI.ItemName(r.id, r.name), {
    string.format("Fabrica %s con %s (%s).", timesText(r.crafts), whoProfession(r), whoNames(r)),
    string.format("Materiales: %s. Vende %s %s.", UI.Money(r.cost or 0), UI.Int(r.produced or 0), sellWhere(r)),
    "Pulsa para ver qué comprar y la cuenta entera.",
  })
end

-- Ficha con la cuenta ---------------------------------------------------------------------------------

local ROWS = 8
local CRAFT_ROWS = 9
local MAT_ROWS = 5
local MAT_H = 34

local function mathRow(parent, i, w)
  local y = -40 - (i - 1) * 22
  local k = UI.Text(parent, { size = T.size.body, color = "muted" })
  k:SetPoint("TOPLEFT", T.pad, y)
  k:SetWidth(w - 130)
  local v = UI.Text(parent, { size = T.size.num, font = "num", justify = "RIGHT" })
  v:SetPoint("TOPRIGHT", parent, "TOPLEFT", T.pad + w, y)
  v:SetWidth(126)
  return { k = k, v = v }
end

-- Cabecera común de las fichas: volver, icono y nombre del objeto, y la ganancia a la derecha.
local function buildHead(d, cw, totalLabel)
  d.back = UI.Link(d, "‹ Volver a Suaper", function()
    state.detail = nil
    UI.Refresh("suaper")
  end)
  d.back:SetPoint("TOPLEFT", 0, 0)

  d.icon = d:CreateTexture(nil, "ARTWORK")
  d.icon:SetSize(40, 40)
  d.icon:SetPoint("TOPLEFT", 0, -30)
  d.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
  d.name = UI.Text(d, { size = T.size.h1, font = "title" })
  d.name:SetPoint("TOPLEFT", 52, -32)
  d.name:SetWidth(cw - 52 - 200)
  d.head = CreateFrame("Button", nil, d)
  d.head:SetPoint("TOPLEFT", 0, -30)
  d.head:SetSize(cw - 200, 40)
  d.head:SetScript("OnEnter", function(self) if self.itemID then UI.ItemTooltip(self, self.itemID) end end)
  d.head:SetScript("OnLeave", UI.HideTooltip)
  if UI.EnableItemClicks then UI.EnableItemClicks(d.head, function(c) return c.itemID end) end
  d.sub = UI.Text(d, { size = T.size.small, color = "muted" })
  d.sub:SetPoint("TOPLEFT", 52, -56)
  d.sub:SetWidth(cw - 52 - 200)
  d.totalLabel = UI.Text(d, { size = T.size.small, color = "muted", justify = "RIGHT", text = totalLabel })
  d.totalLabel:SetPoint("TOPRIGHT", 0, -30)
  d.total = UI.Text(d, { size = T.size.h1 + 4, font = "num", justify = "RIGHT", color = "accent" })
  d.total:SetPoint("TOPRIGHT", 0, -46)
  d.total:SetWidth(190)
end

local function buildMath(d, width, top, rows)
  local m = UI.Card(d)
  m:SetPoint("TOPLEFT", 0, top)
  m:SetPoint("BOTTOMLEFT")
  m:SetWidth(width)
  m.title = UI.Text(m, { size = T.size.body, font = "title", text = "La cuenta" })
  m.title:SetPoint("TOPLEFT", T.pad, -12)
  m.rows = {}
  local inner = width - 2 * T.pad
  for i = 1, rows do m.rows[i] = mathRow(m, i, inner) end
  m.line = m:CreateTexture(nil, "ARTWORK")
  m.line:SetHeight(1)
  m.line:SetColorTexture(UI.Color("border"))
  m.notes = UI.Text(m, { size = T.size.small, color = "muted", wrap = true, valign = "TOP" })
  m.notes:SetWidth(inner)
  return m
end

local function buildDetail(p)
  local cw = UI.ContentWidth()
  local d = CreateFrame("Frame", nil, p)
  d:SetAllPoints(p)
  d:Hide()
  buildHead(d, cw, "Ganancia del lote")

  local leftW = math.floor((cw - T.gap) * 0.56)
  local rightW = cw - T.gap - leftW
  local top = -84
  d.math = buildMath(d, leftW, top, ROWS)

  local v = UI.Card(d)
  v:SetPoint("TOPRIGHT", 0, top)
  v:SetPoint("BOTTOMRIGHT")
  v:SetWidth(rightW)
  local vin = rightW - 2 * T.pad
  v.title = UI.Text(v, { size = T.size.body, font = "title" })
  v.title:SetPoint("TOPLEFT", T.pad, -12)
  v.name = UI.Text(v, { size = T.size.h2, font = "title", wrap = true })
  v.name:SetPoint("TOPLEFT", T.pad, -40)
  v.name:SetWidth(vin)
  v.sub = UI.Text(v, { size = T.size.small, color = "muted", wrap = true })
  v.sub:SetPoint("TOPLEFT", v.name, "BOTTOMLEFT", 0, -4)
  v.sub:SetWidth(vin)
  v.where = UI.Text(v, { size = T.size.body, wrap = true })
  v.where:SetPoint("TOPLEFT", v.sub, "BOTTOMLEFT", 0, -10)
  v.where:SetWidth(vin)
  v.seen = UI.Text(v, { size = T.size.small, color = "muted", wrap = true })
  v.seen:SetPoint("TOPLEFT", v.where, "BOTTOMLEFT", 0, -6)
  v.seen:SetWidth(vin)
  v.mark = UI.Button(v, "Marcar en el mapa", "secondary", vin, 30, function(self)
    if self.vendor then UI.MarkOnMap(self.vendor) end
  end)
  v.mark:SetPoint("TOPLEFT", v.seen, "BOTTOMLEFT", 0, -T.pad)
  v.notice = UI.Notice(v, vin)
  v.notice:SetPoint("BOTTOMLEFT", T.pad, T.pad)
  d.vendor = v
  return d
end

-- Un material de la receta: icono, nombre y cantidad, y de dónde sale su precio. Clic derecho y Mayús+clic como en
-- las listas.
local function matRow(parent, w)
  local b = CreateFrame("Button", nil, parent)
  b:SetSize(w, MAT_H)
  b.icon = b:CreateTexture(nil, "ARTWORK")
  b.icon:SetSize(26, 26)
  b.icon:SetPoint("LEFT", 0, 0)
  b.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
  b.name = UI.Text(b, { size = T.size.body })
  b.name:SetPoint("TOPLEFT", 34, -2)
  b.name:SetWidth(w - 34)
  b.sub = UI.Text(b, { size = T.size.small, color = "muted" })
  b.sub:SetPoint("BOTTOMLEFT", 34, 3)
  b.sub:SetWidth(w - 34)
  b:SetScript("OnEnter", function(self) if self.itemID then UI.ItemTooltip(self, self.itemID) end end)
  b:SetScript("OnLeave", UI.HideTooltip)
  if UI.EnableItemClicks then UI.EnableItemClicks(b, function(c) return c.itemID end) end
  return b
end

-- El número va aparte para que la segunda línea del paso no se meta debajo de él.
local STEP_INDENT = 16
local function stepText(parent, w)
  local s = UI.Text(parent, { size = T.size.body, wrap = true })
  s:SetWidth(w - STEP_INDENT)
  s.num = UI.Text(parent, { size = T.size.body, color = "accent" })
  s.num:SetPoint("TOPLEFT", s, "TOPLEFT", -STEP_INDENT, 0)
  return s
end

local function buildCraftDetail(p)
  local cw = UI.ContentWidth()
  local d = CreateFrame("Frame", nil, p)
  d:SetAllPoints(p)
  d:Hide()
  buildHead(d, cw, "Ganancia de todo")

  local leftW = math.floor((cw - T.gap) * 0.54)
  local rightW = cw - T.gap - leftW
  local top = -84
  d.math = buildMath(d, leftW, top, CRAFT_ROWS)

  local v = UI.Card(d)
  v:SetPoint("TOPRIGHT", 0, top)
  v:SetPoint("BOTTOMRIGHT")
  v:SetWidth(rightW)
  local vin = rightW - 2 * T.pad
  v.title = UI.Text(v, { size = T.size.body, font = "title", text = "Qué hacer" })
  v.title:SetPoint("TOPLEFT", T.pad, -12)
  v.step1 = stepText(v, vin)
  v.step1:SetPoint("TOPLEFT", T.pad + STEP_INDENT, -40)
  v.mats = {}
  for i = 1, MAT_ROWS do
    v.mats[i] = matRow(v, vin - 14)
    v.mats[i]:SetPoint("TOPLEFT", v.step1, "BOTTOMLEFT", 14 - STEP_INDENT, -6 - (i - 1) * MAT_H)
  end
  v.more = UI.Text(v, { size = T.size.small, color = "muted" })
  v.more:SetWidth(vin - 48)
  v.step2 = stepText(v, vin)
  v.step3 = stepText(v, vin)
  v.notice = UI.Notice(v, vin)
  v.notice:SetPoint("BOTTOMLEFT", T.pad, T.pad)
  d.todo = v
  return d
end

local function setMath(m, i, key, value, color)
  local row = m.rows[i]
  row.k:SetText(key or "")
  row.v:SetText(value or "")
  UI.SetTextColor(row.v, color or "text")
  row.k:SetShown(key ~= nil)
  row.v:SetShown(key ~= nil)
end

local function placeNotes(m, used, text)
  local y = -40 - used * 22 - 4
  m.line:ClearAllPoints()
  m.line:SetPoint("TOPLEFT", T.pad, y)
  m.line:SetPoint("TOPRIGHT", -T.pad, y)
  m.notes:ClearAllPoints()
  m.notes:SetPoint("TOPLEFT", T.pad, y - 10)
  m.notes:SetText(text or "")
end

local function each(c, prefix)
  return (prefix or "") .. UI.Money(c or 0) .. UI.Paint(" c/u", "muted")
end

local function marketLine(mk, withShops)
  local text = string.format("A la venta %d de los últimos %d días; lo normal: %s a %s, hoy %s; precio %s",
    mk.days or 0, mk.window or 14, mk.normalUnits and unitsText(mk.normalUnits) or "? unidades",
    UI.Money(math.floor((mk.normalPrice or 0) + 0.5)), UI.Money(mk.today or 0), TREND_TEXT[mk.trend] or "sin tendencia")
  if withShops then
    text = text .. "; " .. (mk.shops == 1 and "1 tienda de tu facción" or ((mk.shops or 0) .. " tiendas de tu facción"))
  end
  return text .. "."
end

local function showShop(d, r)
  local m, v = d.math, d.vendor
  setMath(m, 1, "Precio en la tienda", each(r.buy, r.estimated and "≈" or nil), r.estimated and "muted" or nil)
  setMath(m, 2, "Unidades", UI.Int(r.units or 0))
  setMath(m, 3, r.normalCapped and "Venta (lo normal)" or "Venta en la subasta", each(r.gross))
  setMath(m, 4, "Comisión de la subasta", "- " .. each(r.fee))
  setMath(m, 5, "Te queda", each(r.net))
  setMath(m, 6, "Ganas por unidad", each(r.profitUnit), "accent")
  setMath(m, 7, "Margen", r.margin and UI.Pct(r.margin) or "—", "accent")
  setMath(m, 8, "Ganancia del lote", UI.Money(r.profit or 0), "accent")
  local mk = r.market or {}
  local notes = {
    marketLine(mk, true),
    "Compra: " .. (r.provenance or "?") .. ".",
    "Venta: " .. (r.saleProvenance or "escaneo de la subasta") .. ".",
    "Unidades: " .. table.concat(r.unitReasons or {}, "; ") .. ".",
  }
  for _, n in ipairs(r.notes or {}) do notes[#notes + 1] = UI.Capitalize(n) .. "." end
  placeNotes(m, ROWS, table.concat(notes, "\n"))

  local vendor = r.vendor or {}
  v.title:SetText("Dónde comprarlo")
  v.name:SetText(vendor.name or "?")
  v.sub:SetText(vendor.sub and ("<" .. vendor.sub .. ">") or "")
  local where = {}
  if vendor.zone then where[#where + 1] = vendor.zone end
  if coordsText(vendor) then where[#where + 1] = coordsText(vendor) end
  v.where:SetText(#where > 0 and table.concat(where, " · ") or "Sin posición conocida")
  v.seen:SetText(vendor.visited and "Tienda que ya abriste; el precio es el que viste."
    or "Tienda de QuestieDB. Su precio aún no lo has visto.")
  v.mark.vendor = vendor
  v.mark:SetShown(canMark(vendor))
  if mk.wall or mk.falling then
    v.notice:Set(mk.falling and "El precio está bajando: compra la mitad y vende pronto."
      or "Hay un muro de oferta: compra la mitad.", "amber")
  else
    v.notice:Set("Ve al mercader: Greender apunta el precio solo al abrirlo.", r.estimated and "amber" or "muted")
  end
end

local function showFlip(d, r)
  local m, v = d.math, d.vendor
  local tiers = {}
  for i, t in ipairs(r.tiers or {}) do
    if i > 3 then
      tiers[#tiers + 1] = string.format("y %d franjas más", #r.tiers - 3)
      break
    end
    tiers[#tiers + 1] = string.format("%s a %s", UI.Int(t[2]), UI.Money(t[1]))
  end
  setMath(m, 1, "Unidades en la subasta", UI.Int(r.units or 0))
  setMath(m, 2, "Precio medio", each(r.avg))
  setMath(m, 3, "Te cuesta todo", UI.Money(r.cost or 0))
  setMath(m, 4, "El mercader paga", each(r.vendorPrice))
  setMath(m, 5, "Cobras del mercader", UI.Money(r.gain or 0))
  setMath(m, 6, "Ganas por unidad", each(r.units and r.units > 0 and r.profit / r.units or 0), "accent")
  setMath(m, 7, "Margen", (r.cost and r.cost > 0) and UI.Pct(r.profit / r.cost) or "—", "accent")
  setMath(m, 8, "Ganancia del lote", UI.Money(r.profit or 0), "accent")
  placeNotes(m, ROWS, table.concat({
    "Franjas más baratas que el mercader: " .. (#tiers > 0 and table.concat(tiers, ", ") or "—") .. ".",
    "Precio del mercader: " .. (r.vendorProvenance or "?") .. ".",
    "Las franjas cebo no se cuentan. Al mercader no se le paga comisión.",
  }, "\n"))

  v.title:SetText("Dónde venderlo")
  v.name:SetText("Cualquier mercader")
  v.sub:SetText("")
  v.where:SetText("Todos pagan lo mismo.")
  v.seen:SetText("Cómpralo en la subasta y véndelo en la tienda más cercana.")
  v.mark.vendor = nil
  v.mark:Hide()
  v.notice:Set("Compra solo las franjas de la cuenta: más caras ya no dejan nada.", "muted")
end

local function step(s, n, text)
  s.num:SetText(tostring(n))
  s:SetText(text)
end

local function round(c)
  return math.floor((c or 0) + 0.5)
end

-- «Subasta · 3 p 7 c c/u de media» o «Tienda · Alexandra Bolero · 25 c c/u».
local function matSource(l)
  local price = (l.estimated and "≈" or "") .. UI.Money(round(l.unit)) .. " c/u"
  if l.source == "tienda" then
    local who = l.vendor and l.vendor.name
    return "Tienda" .. (who and (" · " .. who) or "") .. " · " .. price
  end
  return "Subasta · " .. price .. ((l.units or 0) > 1 and " de media" or "")
end

local function showCraft(d, r)
  local m, v = d.math, d.todo
  local vendorSale = r.channel == "mercader"
  local unit = (r.produced and r.produced > 0) and (r.revenue or 0) / r.produced or 0
  setMath(m, 1, "Fabricaciones", UI.Int(r.crafts or 0)
    .. ((r.outQty or 1) ~= 1 and UI.Paint("  (salen " .. UI.Int(r.produced or 0) .. ")", "muted") or ""))
  setMath(m, 2, "Materiales por fabricación", UI.Money(round(r.costCraft)))
  if vendorSale then
    setMath(m, 3, "El mercader paga", each(round(unit)))
    setMath(m, 4, "Comisión", UI.Paint("no hay", "muted"))
    setMath(m, 5, "Te queda", each(round(unit)))
  else
    setMath(m, 3, r.normalCapped and "Venta (lo normal)" or "Venta en la subasta", each(r.gross))
    setMath(m, 4, "Comisión de la subasta", "- " .. each(round(r.fee)))
    setMath(m, 5, "Te queda", each(round(r.net)))
  end
  setMath(m, 6, "Cobras por " .. unitsText(r.produced), UI.Money(round(r.revenue)))
  setMath(m, 7, "Materiales de todo", "- " .. UI.Money(round(r.cost)))
  setMath(m, 8, "Margen", r.margin and UI.Pct(r.margin) or "—", "accent")
  setMath(m, 9, "Ganancia de todo", UI.Money(round(r.profit)), "accent")

  local notes = {}
  if not vendorSale then notes[#notes + 1] = marketLine(r.market or {}, false) end
  local mats = {}
  for _, l in ipairs(r.lines or {}) do mats[#mats + 1] = (l.name or ("Objeto " .. l.id)) .. ", " .. (l.provenance or "?") end
  notes[#notes + 1] = "Materiales: " .. table.concat(mats, "; ") .. "."
  notes[#notes + 1] = "Venta: " .. (r.saleProvenance or "escaneo de la subasta") .. "."
  if r.unitReasons and #r.unitReasons > 0 then
    notes[#notes + 1] = "Unidades: " .. table.concat(r.unitReasons, "; ") .. "."
  end
  if r.gear then notes[#notes + 1] = "Arma o armadura: Greender solo cuenta lo que paga el mercader." end
  for _, n in ipairs(r.notes or {}) do notes[#notes + 1] = UI.Capitalize(n) .. "." end
  placeNotes(m, CRAFT_ROWS, table.concat(notes, "\n"))

  step(v.step1, 1, "Compra los materiales")
  local lines = r.lines or {}
  local shown = #lines > MAT_ROWS and MAT_ROWS - 1 or #lines
  local last
  for i, b in ipairs(v.mats) do
    local l = i <= shown and lines[i] or nil
    if l then
      b.itemID = l.id
      b.icon:SetTexture(UI.ItemIcon(l.id))
      b.name:SetText(UI.ItemName(l.id, l.name) .. UI.Paint(" ×" .. UI.Int(l.units or 0), "muted"))
      b.name:SetTextColor(UI.QualityColor(l.quality))
      b.sub:SetText(matSource(l))
      b:Show()
      last = b
    else
      b.itemID = nil
      b:Hide()
    end
  end
  -- Desplazamientos respecto al texto de los pasos: las filas de material van 2 px a su
  -- izquierda y «y N más» alineado con el nombre del material (icono de 34 px).
  local anchor, xoff = v.step1, 0
  if last then anchor, xoff = last, STEP_INDENT - 14 end
  if #lines > shown then
    v.more:ClearAllPoints()
    v.more:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", last and 34 or (48 - STEP_INDENT), -2)
    v.more:SetText(string.format("y %d más en «La cuenta»", #lines - shown))
    v.more:Show()
    anchor, xoff = v.more, STEP_INDENT - 48
  else
    v.more:Hide()
  end
  v.step2:ClearAllPoints()
  v.step2:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", xoff, -12)
  step(v.step2, 2, string.format("Fabrica %s %s", UI.ItemName(r.id, r.name), timesText(r.crafts))
    .. UI.Paint("  " .. whoProfession(r) .. " · " .. whoNames(r), "muted"))
  v.step3:ClearAllPoints()
  v.step3:SetPoint("TOPLEFT", v.step2, "BOTTOMLEFT", 0, -10)
  step(v.step3, 3, string.format("Vende %s %s a %s c/u", UI.Int(r.produced or 0), sellWhere(r),
    UI.Money(round(vendorSale and unit or r.gross))))

  if r.limitedBy then
    local lim
    for _, l in ipairs(lines) do if l.id == r.limitedBy then lim = l end end
    v.notice:Set(string.format("En la subasta solo hay %s para %s.",
      lim and lim.name or "material", timesText(r.crafts)), "amber")
  elseif (r.market or {}).trend == "down" and not vendorSale then
    v.notice:Set("El precio está bajando: fabrica y vende pronto.", "amber")
  else
    v.notice:Set("Compra solo lo de la cuenta: si suben los materiales, ya no compensa.", "muted")
  end
end

local function findRow(r, view, id)
  for _, row in ipairs(rowsOf(r, view)) do if row.id == id then return row end end
end

local function fillHead(d, row, sub)
  d.icon:SetTexture(UI.ItemIcon(row.id))
  d.name:SetText(UI.ItemName(row.id, row.name))
  d.name:SetTextColor(UI.QualityColor(row.quality))
  d.head.itemID = row.id
  d.sub:SetText(sub)
  UI.SetMoney(d.total, row.profit and round(row.profit))
end

local function showDetail(p, r)
  local row = findRow(r, state.view, state.detail)
  if not row then
    state.detail = nil
    return false
  end
  if state.view == "craft" then
    fillHead(p.craftDetail, row, string.format("Fabricar con %s y vender %s", whoProfession(row), sellWhere(row)))
    showCraft(p.craftDetail, row)
    p.detail:Hide()
    p.craftDetail:Show()
    return true
  end
  fillHead(p.detail, row, VIEWS[state.view].title)
  if state.view == "flip" then showFlip(p.detail, row) else showShop(p.detail, row) end
  p.craftDetail:Hide()
  p.detail:Show()
  return true
end

-- Página -----------------------------------------------------------------------------------------------

local function paintSwitch(p)
  for view, b in pairs(p.switch) do b:SetKind(view == state.view and "primary" or "secondary") end
end

local function switchTo(view)
  return function()
    state.view, state.detail = view, nil
    UI.Refresh("suaper")
  end
end

local function openRow(r)
  state.detail = r.id
  UI.Refresh("suaper")
end

local function build(p)
  local cw = UI.ContentWidth()
  local textW = cw - 2 * T.pad - SWITCH_W - T.gap
  local top = UI.Card(p)
  top:SetPoint("TOPLEFT")
  top:SetPoint("TOPRIGHT")
  top:SetHeight(TOP_H)
  top.label = UI.Text(top, { size = T.size.small, color = "muted" })
  top.label:SetPoint("TOPLEFT", T.pad, -T.pad + 2)
  top.label:SetWidth(textW)
  top.total = UI.Text(top, { size = T.size.big, font = "num" })
  top.total:SetPoint("TOPLEFT", top.label, "BOTTOMLEFT", 0, -4)
  top.total:SetWidth(textW)
  -- Hasta dos líneas: a la derecha van los tres botones de vista.
  top.caption = UI.Text(top, { size = T.size.small, color = "muted", wrap = true, valign = "TOP" })
  top.caption:SetPoint("TOPLEFT", top.total, "BOTTOMLEFT", 0, -4)
  top.caption:SetWidth(textW)
  p.top = top

  p.switch = {}
  local prev
  for _, view in ipairs(VIEW_ORDER) do
    local b = UI.Button(top, VIEWS[view].label, "secondary", SWITCH_W, SWITCH_H, switchTo(view))
    if prev then b:SetPoint("TOPRIGHT", prev, "BOTTOMRIGHT", 0, -4) else b:SetPoint("TOPRIGHT", -T.pad, -T.pad + 4) end
    p.switch[view] = b
    prev = b
  end

  p.list = UI.List(p, {
    rowH = T.row.tall,
    columns = {
      { title = "Objeto", width = 210, kind = "item",
        get = function(r) return r.id, r.name, r.quality, r.units end },
      { title = "Compra", width = 68, align = "RIGHT", kind = "money", get = buyOf },
      { title = "Ganas c/u", width = 64, align = "RIGHT", kind = "money", get = unitProfit },
      { title = "Margen", width = 56, align = "RIGHT", kind = "text", get = marginOf },
      { title = "Lote", width = 66, align = "RIGHT", kind = "money", get = function(r) return short(r.profit), "accent" end },
      { title = "Tienda", width = 130, kind = "two",
        get = function(r)
          if state.view == "flip" then return UI.Paint("Cualquier tienda", "muted"), "precio fijo del juego" end
          local v = r.vendor or {}
          local name = whereOf(r)
          return v.visited and name or UI.Paint(name, "muted"), v.zone or "", nil, v.zone or ""
        end },
    },
    itemOf = function(r) return r.id end,
    onEnter = rowTooltip,
    onClick = openRow,
  })
  p.list:SetPoint("TOPLEFT", 0, -TOP_H - T.gap)
  p.list:SetPoint("BOTTOMRIGHT")

  -- Fabricar: todo en totales (lo que pagas, lo que cobras, lo que ganas); lo de una fabricación está en la ficha.
  p.craftList = UI.List(p, {
    rowH = T.row.tall,
    columns = {
      { title = "Producto", width = 318, kind = "item", sub = true,
        get = function(r) return r.id, r.name, r.quality, r.produced, whoLine(r) end },
      { title = "Materiales", width = 78, align = "RIGHT", kind = "money", get = function(r) return short(r.cost) end },
      { title = "Venta", width = 72, align = "RIGHT", kind = "money", get = function(r) return short(r.revenue) end },
      { title = "Margen", width = 56, align = "RIGHT", kind = "text", get = marginOf },
      { title = "Ganas", width = 72, align = "RIGHT", kind = "money",
        get = function(r) return short(r.profit), "accent" end },
    },
    itemOf = function(r) return r.id end,
    onEnter = craftTooltip,
    onClick = openRow,
  })
  p.craftList:SetPoint("TOPLEFT", 0, -TOP_H - T.gap)
  p.craftList:SetPoint("BOTTOMRIGHT")
  p.craftList:Hide()

  p.empty = UI.Empty(p)
  p.empty:SetPoint("TOPLEFT", 0, -TOP_H - 40)
  p.empty:SetPoint("BOTTOMRIGHT")

  p.detail = buildDetail(p)
  p.craftDetail = buildCraftDetail(p)
end

local function setMainVisible(p, on)
  p.top:SetShown(on)
  p.list:SetShown(on and state.view ~= "craft")
  p.craftList:SetShown(on and state.view == "craft")
  if not on then p.empty:Hide() end
end

local function scanAgo(st)
  return st.scanAge and UI.Ago(st.scanAge) or nil
end

local function countText(n, one, many)
  return n == 1 and ("1 " .. one) or (UI.Int(n) .. " " .. many)
end

local function scanEmpty(st, title)
  return { icon = T.icon.suaper, title = title,
    text = st.ahOpen and "Pulsa Escanear: tarda un minuto y solo lee precios."
      or "Ve a la casa de subastas y pulsa Escanear. El escaneo solo lee precios.",
    button = st.ahOpen and "Escanear ahora" or "Ir a Subasta",
    onClick = function()
      if UI.Status().ahOpen then ns.StartBest() else UI.Show("subasta") end
    end }
end

local function refreshCraft(p, st, empty)
  local c = craft()
  local list = p.craftList
  if c and not c.hasRecipes then
    p.top.caption:SetText("Greender lee las recetas que sabes al abrir la ventana de tu profesión.")
    return empty(list, { icon = T.icon.fabricar, title = "Abre tu profesión una vez",
      text = "Para que Greender lea tus recetas: abre la ventana de Sastrería, Herrería o la que tengas, "
        .. "con cada personaje que fabrique. Después vuelve aquí y verás qué recetas dejan dinero.",
      button = "Ver las reventas de tienda", onClick = switchTo("shop") })
  end
  if not (c and c.hasScan) then
    p.top.caption:SetText("Greender cruza tus recetas con los precios del último escaneo.")
    return empty(list, scanEmpty(st, "Escanea en la subasta para ver qué fabricar"))
  end

  local parts = {}
  local ago = scanAgo(st)
  parts[#parts + 1] = ago and ("subasta escaneada " .. ago) or "subasta escaneada"
  parts[#parts + 1] = countText(c.recipes or 0, "receta", "recetas") .. " de "
    .. countText(c.readers or 0, "personaje", "personajes")
  if (c.noPrice or 0) > 0 then
    parts[#parts + 1] = countText(c.noPrice, "receta sin precio de algún material", "recetas sin precio de algún material")
  end
  if (c.noHistory or 0) > 0 then
    parts[#parts + 1] = countText(c.noHistory, "producto sin historia suficiente", "productos sin historia suficiente")
  end
  p.top.caption:SetText(UI.Capitalize(table.concat(parts, " · ")))

  local rows = rowsOf(c, "craft")
  if #rows == 0 then
    return empty(list, { icon = T.icon.fabricar, title = "Hoy no compensa fabricar nada",
      text = "Ninguna de tus recetas deja al menos un 10 % y 10 p comprando los materiales. Vuelve tras otro escaneo.",
      button = "Ver las reventas de tienda", onClick = switchTo("shop") })
  end
  local total = 0
  for _, row in ipairs(rows) do total = total + (row.profit or 0) end
  p.empty:Hide()
  list:Show()
  p.top.total:SetText(UI.Money(round(total))
    .. UI.Paint(#rows == 1 and "  en 1 fabricación" or ("  en " .. #rows .. " fabricaciones"), "muted"))
  list:SetData(rows)
end

local function refresh(p, arg)
  local st = UI.Status()
  UI.SetContext(st.ahOpen and UI.Paint("Subasta abierta", "accent") or "")
  if type(arg) == "table" and arg.view and VIEWS[arg.view] then state.view = arg.view end
  local r = state.view == "craft" and craft() or resale()

  if state.detail and r and showDetail(p, r) then
    setMainVisible(p, false)
    return
  end
  p.detail:Hide()
  p.craftDetail:Hide()
  setMainVisible(p, true)
  paintSwitch(p)
  p.top.label:SetText(VIEWS[state.view].title)

  local function empty(list, opts)
    list:SetData({})
    list:Hide()
    p.top.total:SetText(UI.Paint("—", "faint"))
    p.empty:Set(opts)
  end

  if state.view == "craft" then return refreshCraft(p, st, empty) end
  local list = p.list

  if not (r and r.hasScan) then
    p.top.caption:SetText("Greender compara los precios de las tiendas con los del último escaneo.")
    return empty(list, scanEmpty(st, "Escanea en la subasta para buscar reventas"))
  end

  local parts = {}
  local ago = scanAgo(st)
  parts[#parts + 1] = ago and ("subasta escaneada " .. ago) or "subasta escaneada"
  if r.source then parts[#parts + 1] = "tiendas de " .. r.source end
  if (r.visited or 0) > 0 then
    parts[#parts + 1] = r.visited == 1 and "1 precio de tienda visto" or (UI.Int(r.visited) .. " precios de tienda vistos")
  end
  if state.view == "shop" and (r.noHistory or 0) > 0 then
    parts[#parts + 1] = r.noHistory == 1 and "1 objeto sin historia suficiente"
      or (UI.Int(r.noHistory) .. " objetos sin historia suficiente")
  end
  p.top.caption:SetText(UI.Capitalize(table.concat(parts, " · ")))

  if state.view == "shop" and not r.hasVendors then
    return empty(list, { icon = T.icon.suaper, title = "Faltan los datos de las tiendas",
      text = "Greender saca qué vende cada mercader de QuestieDB. Instala Questie y vuelve a generar los datos; "
        .. "mientras, abre un mercader y Greender apuntará lo que vende.",
      button = "Ver las de la subasta", onClick = switchTo("flip") })
  end

  local rows = rowsOf(r, state.view)
  local total = 0
  for _, row in ipairs(rows) do total = total + (row.profit or 0) end
  if #rows == 0 then
    local other = state.view == "shop" and "flip" or "shop"
    return empty(list, { icon = T.icon.suaper, title = "Hoy no hay reventas que merezcan la pena",
      text = state.view == "shop"
        and "Nada de las tiendas deja al menos un 10 % y 10 p por lote en la subasta. Vuelve tras otro escaneo."
        or "Nada de la subasta está por debajo de lo que paga el mercader. Vuelve tras otro escaneo.",
      button = other == "flip" and "Ver las de la subasta" or "Ver las de las tiendas", onClick = switchTo(other) })
  end
  p.empty:Hide()
  list:Show()
  p.top.total:SetText(UI.Money(total) .. UI.Paint(#rows == 1 and "  en 1 reventa" or ("  en " .. #rows .. " reventas"), "muted"))
  list:SetData(rows)
end

UI.Register("suaper", {
  title = "Suaper", icon = T.icon.suaper, order = 3.5,
  Build = build,
  Refresh = refresh,
  OnShow = function(p, arg)
    if not (type(arg) == "table" and arg.item) then state.detail = nil end
    if type(arg) == "table" and arg.item then state.detail = tonumber(arg.item) end
  end,
})

-- Al abrir un mercader cambian los precios de tienda: se rehacen las reventas y lo que cuesta fabricar.
ns.Listen("merchant", "suaper", function()
  UI.E("Invalidate", "resale")
  UI.Refresh("suaper")
end)

-- Al leer las recetas de una profesión: Character.lua ya rehízo la cuenta.
ns.Listen("recipes", "suaper", function()
  UI.Refresh("suaper")
end)

UI.Suaper = { Resale = resale, Craft = craft }
