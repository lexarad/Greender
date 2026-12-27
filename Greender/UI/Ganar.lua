local ADDON, ns = ...
local UI = ns.UI
local T = UI.T

-- «Ganar»: todas las formas de sacar oro juntas y ordenadas por lo que dejan. Cada fila lleva a su sección o, las que
-- no tienen una, a su lista aquí mismo.

local TOP_H = 96
local ROW_H = 40
local BUY_BAR_H, BUY_BTN_W = 92, 224
local FRESH = 12 * 3600 -- lo barato de la subasta vuela: con precios más viejos no se dice qué comprar
local WORTH = 5000 -- aprender una receta cuesta: por menos de 50 p no se propone
local state = { view = nil }
local buyTicking = false

local function count(n, one, many) return n == 1 and ("1 " .. one) or (UI.Int(n) .. " " .. many) end

local function sum(rows)
  local total = 0
  for _, r in ipairs(rows or {}) do total = total + (r.profit or 0) end
  return total
end

local function names(rows)
  local out = {}
  for i = 1, math.min(2, #rows) do out[i] = UI.ItemName(rows[i].id, rows[i].name) end
  return table.concat(out, ", ")
end

local function suaper(view) return function() UI.Show("suaper", { view = view }) end end
local function open(view)
  return function()
    state.view = view
    UI.Refresh("ganar")
  end
end

local function places() return UI.E("Places") or {} end

-- Lo que alcanza con el oro que llevas, empezando por lo que más deja.
local function affordable(rows)
  local gold, out = GetMoney() or 0, {}
  for _, r in ipairs(rows or {}) do
    if (r.cost or 0) <= gold then
      gold = gold - (r.cost or 0)
      out[#out + 1] = r
    end
  end
  return out
end

local function deals() return { rows = affordable((UI.E("Deals") or {}).rows) } end
local function disenchants() return { rows = affordable((UI.E("DisenchantDeals") or {}).rows) } end
local function learnable() return UI.E("Learn") or { rows = {} } end

-- { title, sub, money, go, stale }: solo lo que hoy deja algo; lo que necesita precios frescos, al final y sin cifra.
local function ways(st)
  local list = {}
  local fresh = st.hasScan and (tonumber(st.scanAge) or 0) <= FRESH
  local function way(title, sub, money, go)
    if money and money > 0 then list[#list + 1] = { title = title, sub = sub, money = money, go = go } end
  end
  local function buying(title, rows, one, many, go)
    if not fresh then
      list[#list + 1] = { title = title, sub = "Escanea la subasta para ver lo que hay ahora", stale = true,
                          go = function() UI.Show("subasta") end }
    elseif #rows > 0 then
      way(title, count(#rows, one, many) .. ": " .. names(rows), sum(rows), go)
    end
  end

  local bags = UI.E("Bags")
  if type(bags) == "table" and bags.rows then
    way("Vender lo que llevas", count(#bags.rows, "objeto", "objetos") .. " en bolsas y banco", bags.total,
      function() UI.Show("bolsas") end)
  end
  local mats = ns.Sell and ns.Sell.DisenchantMaterials and ns.Sell.DisenchantMaterials() or nil
  if mats and mats.types > 0 and mats.worth > 0 then
    local tail = #mats.names > 0 and (": " .. table.concat(mats.names, ", ")) or ""
    way("Vender materiales desencantamiento",
      count(mats.types, "material", "materiales") .. " (" .. UI.Int(mats.units) .. ")" .. tail,
      mats.worth, function() if UI.OpenSellMaterials then UI.OpenSellMaterials() else UI.Show("vender", { materials = true }) end end)
  end
  local r = UI.E("Resale") or {}
  if #(r.shop or {}) > 0 then
    way("Comprar en tiendas y vender en la subasta", count(#r.shop, "objeto", "objetos") .. ": " .. names(r.shop),
      sum(r.shop), suaper("shop"))
  end
  local c = UI.E("Craft") or {}
  local best = c.rows and c.rows[1]
  if best then
    way("Fabricar con tus recetas", "La mejor: " .. UI.ItemName(best.id, best.name), best.profit, suaper("craft"))
  end
  local l = learnable().rows
  if l[1] and l[1].profit >= WORTH then
    way("Aprender una receta que da oro", UI.ItemName(l[1].id, l[1].name) .. " · sin contar lo que cuesta aprenderla", l[1].profit, open("learn"))
  end
  buying("Comprar barato y revender en la subasta", fresh and deals().rows or {}, "ganga", "gangas", open("deals"))
  buying("Comprar en la subasta y vender al mercader", fresh and r.flip or {}, "objeto", "objetos", suaper("flip"))
  if UI.E("CanDisenchant") then
    buying("Comprar equipo y desencantarlo", fresh and disenchants().rows or {}, "pieza", "piezas", open("disenchant"))
  end

  table.sort(list, function(a, b)
    if (a.stale or false) ~= (b.stale or false) then return not a.stale end
    if (a.money or 0) ~= (b.money or 0) then return (a.money or 0) > (b.money or 0) end
    return a.title < b.title
  end)
  return list
end
UI.Ways = ways

-- Listas propias -----------------------------------------------------------------------------------------------

local function toAuction(r) if r.id then UI.Show("subasta", { item = r.id }) end end
local function money(field, color) return function(r) return r[field], color end end

local VIEWS = {
  deals = { title = "Comprar barato y revender en la subasta",
    caption = "Muy por debajo de su precio del último mes. Compra hasta «Paga hasta» y ponlo a la venta a «Vende a».",
    rows = function() return deals().rows end, none = "Con el oro que llevas no hay gangas. Vuelve tras otro escaneo.",
    columns = {
      { title = "Objeto", width = 268, kind = "item", get = function(r) return r.id, r.name, r.quality, r.units end },
      { title = "Paga hasta", width = 96, align = "RIGHT", kind = "money", get = money("buyTo") },
      { title = "Vende a", width = 96, align = "RIGHT", kind = "money", get = money("sale") },
      { title = "Ganas", width = 110, align = "RIGHT", kind = "money", get = money("profit", "accent") },
    } },
  disenchant = { title = "Comprar equipo y desencantarlo",
    caption = "Cuesta menos que los materiales que suele dar. Es una media: una pieza suelta puede dar menos.",
    rows = function() return disenchants().rows end, none = "Con el oro que llevas no hay equipo que compense. Vuelve tras otro escaneo.",
    columns = {
      { title = "Objeto", width = 268, kind = "item", get = function(r) return r.id, r.name, r.quality, r.units end },
      { title = "Paga hasta", width = 96, align = "RIGHT", kind = "money", get = money("buyTo") },
      { title = "Da de media", width = 96, align = "RIGHT", kind = "money", get = money("sale") },
      { title = "Ganas", width = 110, align = "RIGHT", kind = "money", get = money("profit", "accent") },
    } },
  learn = { title = "Aprender una receta que da oro",
    caption = "Recetas que aún no sabes. Mira en tu profesión si puedes aprenderla y cuánto cuesta: Greender no lo sabe.",
    rows = function() return learnable().rows end, none = "Ninguna de las que te faltan deja dinero ahora.",
    columns = {
      { title = "Producto", width = 268, kind = "item", sub = true, get = function(r)
        local who = r.who and r.who[1]
        return r.id, r.name, r.quality, r.produced, who and (who.name .. ", " .. who.profession) or ""
      end },
      { title = "Materiales", width = 96, align = "RIGHT", kind = "money", get = money("cost") },
      { title = "Venta", width = 96, align = "RIGHT", kind = "money", get = money("revenue") },
      { title = "Ganas", width = 110, align = "RIGHT", kind = "money", get = money("profit", "accent") },
    }, rowH = T.row.tall },
  places = { title = "Lo que has sacado en cada sitio",
    caption = "Tus sesiones de 45 días a tu nivel, con los precios de ahora. El equipo, a precio de mercader; la suerte no suma.",
    rows = places, none = "Aún no hay media hora de sesiones a tu nivel en ningún sitio.",
    columns = {
      { title = "Sitio", width = 268, kind = "two", get = function(r)
        return r.zone, count(r.sessions, "sesión", "sesiones") .. " · " .. UI.Minutes(r.hours * 60)
      end },
      { title = "Solo monedas", width = 96, align = "RIGHT", kind = "money", get = money("coinPerHour") },
      { title = "", width = 96, kind = "text", get = function() return "" end },
      { title = "Por hora", width = 110, align = "RIGHT", kind = "money", get = money("perHour", "accent") },
    }, rowH = T.row.tall },
}

local function buildBuyBar(d)
  local B = ns.Buy
  local bar = UI.Card(d)
  bar:SetPoint("BOTTOMLEFT")
  bar:SetPoint("BOTTOMRIGHT")
  bar:SetHeight(BUY_BAR_H)
  local left = UI.ContentWidth() - BUY_BTN_W - 3 * T.pad

  bar.name = UI.Text(bar, { font = "title" })
  bar.name:SetPoint("TOPLEFT", T.pad, -10)
  bar.name:SetWidth(left)

  bar.detail = UI.Text(bar, { size = T.size.small })
  bar.detail:SetPoint("TOPLEFT", T.pad, -35)
  bar.detail:SetWidth(left)

  bar.slots = UI.Text(bar, { size = T.size.small, color = "muted" })
  bar.slots:SetPoint("TOPLEFT", T.pad, -62)
  bar.slots:SetWidth(left)

  bar.reset = UI.Link(bar, "Otro lote", function()
    if B and B.ResetBatch then B.ResetBatch() end
    UI.Refresh("ganar")
  end)
  bar.reset:SetPoint("TOPRIGHT", bar, "TOPLEFT", T.pad + left, -9)
  bar.reset:Hide()

  bar.next = UI.Text(bar, { size = T.size.small, color = "muted", justify = "RIGHT" })
  bar.next:SetPoint("TOPRIGHT", -T.pad, -11)
  bar.next:SetWidth(BUY_BTN_W)
  bar.buy = UI.Button(bar, "Comprar verde", "primary", BUY_BTN_W, 44, function()
    if B and B.Buy then B.Buy() end
    UI.Refresh("ganar")
  end)
  bar.buy:SetPoint("TOPRIGHT", -T.pad, -32)
  return bar
end

local function paintBuyBar(bar)
  local B = ns.Buy
  if not (bar and B) then return end
  local st = B.Stats()
  local why = B.Blocked()
  local head = B.Head()
  local notice = B.Notice()

  bar.reset:SetShown(st.pending > 0)
  local nameW = UI.ContentWidth() - BUY_BTN_W - 3 * T.pad - (st.pending > 0 and (bar.reset:GetWidth() + 8) or 0)
  bar.name:SetWidth(nameW)

  if not why and head then
    bar.name:SetText(UI.ItemName(head.id, head.name))
    bar.name:SetTextColor(UI.QualityColor(head.quality or 2))
    bar.detail:SetText("Compra por " .. UI.Money(head.price, T.size.small)
      .. "  ·  da de media " .. UI.Money(head.expected, T.size.small))
    UI.SetTextColor(bar.detail, "text")
  elseif why == "buying" then
    bar.name:SetText("Comprando en la subasta…")
    UI.SetTextColor(bar.name, "accent")
    bar.detail:SetText("Un momento: el objeto llegará directamente a tu buzón.")
    UI.SetTextColor(bar.detail, "muted")
  elseif why == "asking" then
    bar.name:SetText("Buscando el mejor verde en vivo…")
    UI.SetTextColor(bar.name, "text")
    bar.detail:SetText("Comprobando precios actuales para no pagar más de la cuenta.")
    UI.SetTextColor(bar.detail, "muted")
  elseif why == "full" then
    bar.name:SetText("Mochila cubierta (" .. count(st.pending, "pieza", "piezas") .. ")")
    UI.SetTextColor(bar.name, "accent")
    bar.detail:SetText("Recoge el correo, desencanta y vende los materiales.")
    UI.SetTextColor(bar.detail, "muted")
  elseif why == "nobags" then
    bar.name:SetText("No tienes huecos libres para equipo")
    UI.SetTextColor(bar.name, "amber")
    bar.detail:SetText("Libera espacio en tus bolsas normales.")
    UI.SetTextColor(bar.detail, "muted")
  elseif why == "closed" then
    bar.name:SetText("Habla con el subastador para comprar")
    UI.SetTextColor(bar.name, "text")
    bar.detail:SetText("Llena tus " .. count(st.remaining, "hueco libre", "huecos libres") .. " (1 clic por pieza).")
    UI.SetTextColor(bar.detail, "muted")
  elseif why == "scan" then
    bar.name:SetText("Espera a que termine el escaneo")
    UI.SetTextColor(bar.name, "muted")
    bar.detail:SetText("En cuanto acabe podrás comprar los verdes.")
    UI.SetTextColor(bar.detail, "muted")
  elseif why == "money" then
    bar.name:SetText("No te alcanza el oro para más piezas")
    UI.SetTextColor(bar.name, "amber")
    bar.detail:SetText("Recoge el correo o vende materiales primero.")
    UI.SetTextColor(bar.detail, "muted")
  elseif why == "stale" then
    bar.name:SetText("Primero escanea la subasta")
    UI.SetTextColor(bar.name, "amber")
    bar.detail:SetText("Hace falta un escaneo reciente de precios.")
    UI.SetTextColor(bar.detail, "muted")
  else
    bar.name:SetText("No quedan más verdes rentables ahora")
    UI.SetTextColor(bar.name, "muted")
    bar.detail:SetText(st.bought > 0 and "Ve al buzón a recoger las piezas compradas."
      or "Vuelve a mirar tras otro escaneo.")
    UI.SetTextColor(bar.detail, "muted")
  end

  local parts = { "Huecos: " .. UI.Int(st.remaining) .. "/" .. UI.Int(st.free) }
  if notice then
    parts[#parts + 1] = UI.Paint(notice, "amber")
  elseif st.bought > 0 then
    parts[#parts + 1] = count(st.bought, "comprada", "compradas") .. " (" .. UI.Money(st.spent, T.size.small) .. ")"
  elseif st.pending > 0 then
    parts[#parts + 1] = "en buzón: " .. UI.Int(st.pending)
  end
  bar.slots:SetText(table.concat(parts, "  ·  "))

  bar.buy:SetActive(why == nil)
  if not why and head then
    UI.SetTextColor(bar.next, "accent")
    bar.next:SetText("Ganas ~" .. UI.Money(head.profit, T.size.small))
  elseif (why == "full" or why == "empty") and st.profit > 0 then
    UI.SetTextColor(bar.next, "accent")
    bar.next:SetText("Ganas ~" .. UI.Money(st.profit, T.size.small))
  else
    UI.SetTextColor(bar.next, "muted")
    bar.next:SetText(why == "closed" and "Con la subasta abierta" or "")
  end
  bar.buy:SetLabel(why == "buying" and "Comprando…"
    or why == "asking" and "Buscando precios…"
    or why == "full" and ("Buzón listo (" .. UI.Int(st.pending) .. ")")
    or why == "nobags" and "Mochila llena"
    or why == "closed" and "Abre la subasta"
    or why == "scan" and "Escaneando…"
    or why == "money" and "Falta oro"
    or why == "stale" and "Sin escaneo"
    or why ~= nil and "Sin más verdes"
    or B.Stale() and "Actualizar precio"
    or st.remaining == 1 and "Comprar (último hueco)"
    or ("Comprar (faltan " .. UI.Int(st.remaining) .. ")"))
end

local function buildView(p, id)
  local def = VIEWS[id]
  local d = CreateFrame("Frame", nil, p)
  d:SetAllPoints(p)
  d.back = UI.Link(d, "‹ Volver", open(nil))
  d.back:SetPoint("TOPLEFT", 0, 0)
  if id == "disenchant" then
    d.sellMats = UI.Link(d, "Vender materiales desencantamiento ›", function()
      if UI.OpenSellMaterials then UI.OpenSellMaterials() else UI.Show("vender", { materials = true }) end
    end)
    d.sellMats:SetPoint("TOPRIGHT", 0, 0)
  end
  d.title = UI.Text(d, { size = T.size.h1, font = "title", text = def.title })
  d.title:SetPoint("TOPLEFT", 0, -28)
  d.caption = UI.Text(d, { size = T.size.small, color = "muted", wrap = true, valign = "TOP", text = def.caption })
  d.caption:SetPoint("TOPLEFT", 0, -54)
  d.caption:SetWidth(UI.ContentWidth())
  local items = id ~= "places"
  local isDE = id == "disenchant"
  d.list = UI.List(d, { rowH = def.rowH or T.row.h, columns = def.columns,
    itemOf = items and function(r) return r.id end or nil,
    isMarked = isDE and function(r)
      local h = ns.Buy and ns.Buy.Head and ns.Buy.Head()
      return h ~= nil and h.id == r.id
    end or nil,
    onClick = items and toAuction or nil,
    onEnter = items and function(row, r)
      UI.ItemTooltip(row, r.id)
      if not GameTooltip or not r.provenance then return end
      GameTooltip:AddLine(" ")
      GameTooltip:AddLine("De dónde sale: " .. r.provenance, 0.31, 0.765, 0.435, true)
      GameTooltip:Show()
    end or nil })
  d.list:SetPoint("TOPLEFT", 0, -96)
  if isDE and ns.Buy then
    d.bar = buildBuyBar(d)
    d.list:SetPoint("BOTTOMRIGHT", 0, BUY_BAR_H + T.gap)
  else
    d.list:SetPoint("BOTTOMRIGHT")
  end
  d.none = UI.Text(d, { color = "muted", text = def.none })
  d.none:SetPoint("TOPLEFT", 0, -110)
  return d
end

-- Resumen ------------------------------------------------------------------------------------------------------

local KINDS = { { "ventas", "ventas" }, { "botin", "botín" }, { "mercader", "mercader" }, { "misiones", "misiones" },
  { "tienda", "tiendas y reparar" }, { "subasta", "compras en la subasta" }, { "deposito", "depósitos de la subasta" }, { "otros", "otros gastos" } }

local function gold(copper)
  -- Sin plata ni cobre: es un resumen.
  if math.abs(copper) < 10000 then return UI.Money(copper) end
  return UI.Money((copper < 0 and -1 or 1) * math.floor(math.abs(copper) / 10000) * 10000)
end

local function card(parent, x, w, label, onClick)
  local c = CreateFrame("Button", nil, parent)
  UI.Fill(c, "panel")
  UI.Border(c, "border")
  c:SetSize(w, TOP_H)
  c:SetPoint("TOPLEFT", x, 0)
  if onClick then
    UI.Fill(c, "rowAlt", "HIGHLIGHT", 0)
    c:SetScript("OnClick", function() ns.Try("ui-ganar", onClick, c) end)
  end
  c.label = UI.Text(c, { size = T.size.small, color = "muted", text = label })
  c.label:SetPoint("TOPLEFT", T.pad, -T.pad + 2)
  c.label:SetWidth(w - 2 * T.pad)
  c.value = UI.Text(c, { size = T.size.big - 4, font = "num" })
  c.value:SetPoint("TOPLEFT", c.label, "BOTTOMLEFT", 0, -5)
  c.value:SetWidth(w - 2 * T.pad)
  c.sub = UI.Text(c, { size = T.size.small, color = "muted" })
  c.sub:SetPoint("BOTTOMLEFT", T.pad, T.pad - 4)
  c.sub:SetWidth(w - 2 * T.pad)
  return c
end

local function build(p)
  local o = CreateFrame("Frame", nil, p)
  o:SetAllPoints(p)
  p.overview, p.views = o, {}
  local w = math.floor((UI.ContentWidth() - 2 * T.gap) / 3)
  o.farm = card(o, 0, w, "Para farmear, por hora", function(c)
    if c.zone then UI.ShowZone(c.zone) else UI.Show("hoy") end
  end)
  o.place = card(o, w + T.gap, w, "Donde más sacaste, por hora", open("places"))
  o.ledger = card(o, 2 * (w + T.gap), w, "Tu oro, últimos 7 días")
  o.ledger:SetScript("OnEnter", function(self)
    if self.lines then UI.TextTooltip(self, "Tu oro, últimos 7 días", self.lines) end
  end)
  o.ledger:SetScript("OnLeave", UI.HideTooltip)

  o.list = UI.List(o, { rowH = ROW_H,
    columns = {
      { title = "Sin farmear", width = 480, kind = "two", get = function(r) return r.title, r.sub end },
      { title = "Ganas", width = 130, align = "RIGHT", kind = "money",
        get = function(r) return r.money, "accent" end },
      { title = "", width = 12, kind = "text", get = function() return "›", "muted" end },
    },
    isDimmed = function(r) return r.stale end,
    onClick = function(r) r.go() end,
  })
  o.list:SetPoint("TOPLEFT", 0, -TOP_H - T.pad)
  o.list:SetPoint("BOTTOMRIGHT")
  o.empty = UI.Empty(o)
  o.empty:SetPoint("TOPLEFT", 0, -TOP_H - 48)
  o.empty:SetPoint("BOTTOMRIGHT")
end

local function setCard(c, value, sub)
  c.value:SetText(value and gold(value) or UI.Paint("—", "faint"))
  c.sub:SetText(sub or "")
end

local function buyTick()
  if not (UI.IsOpen("ganar") and state.view == "disenchant") then
    buyTicking = false
    return
  end
  local page = UI.sections.ganar.page
  local v = page and page.views and page.views.disenchant
  if v and v.bar then paintBuyBar(v.bar) end
  ns.After(1, "buy-tick", buyTick)
end

local function refresh(p)
  UI.SetContext(state.view == "disenchant" and ns.ahOpen and UI.Paint("Subasta abierta", "accent") or "")
  if ns.Buy and ns.Buy.SetActive then ns.Buy.SetActive(UI.IsOpen("ganar") and state.view == "disenchant") end
  for id, v in pairs(p.views) do if id ~= state.view then v:Hide() end end
  local def = state.view and VIEWS[state.view]
  p.overview:SetShown(not def)
  if def then
    local v = p.views[state.view] or buildView(p, state.view)
    p.views[state.view] = v
    local rows = def.rows() or {}
    v.none:SetShown(#rows == 0)
    v.list:SetShown(#rows > 0)
    v.list:SetData(rows)
    if v.bar then
      paintBuyBar(v.bar)
      if not buyTicking then
        buyTicking = true
        ns.After(1, "buy-tick", buyTick)
      end
    end
    v:Show()
    return
  end

  local o, st = p.overview, UI.Status()
  local m = UI.Main()
  local zones = st.hasScan and UI.E("Zones", m and m.level or UnitLevel("player")) or {}
  local z = zones[1]
  o.farm.zone = z and z.id
  setCard(o.farm, z and z.goldPerHour, z and (z.zone or UI.SpotTitle(z)) or (st.hasScan and "Sin zonas para tu nivel" or "Falta un escaneo de la subasta"))
  local best = st.hasScan and places()[1]
  setCard(o.place, best and best.perHour, best and best.zone or (st.hasScan and "Aún sin media hora de sesiones" or "Falta un escaneo de la subasta"))
  local book = UI.E("Ledger", 7)
  o.ledger.lines = nil
  if book then
    local lines, top = {}, nil
    for _, k in ipairs(KINDS) do
      local amount = book.by[k[1]]
      if amount and amount ~= 0 then
        lines[#lines + 1] = UI.Capitalize(k[2]) .. ": " .. gold(amount)
        if amount > 0 and (not top or amount > top[2]) then top = { k[2], amount } end
      end
    end
    o.ledger.lines = lines
    setCard(o.ledger, book.net, top and ("Lo que más: " .. top[1]) or count(book.days, "día contado", "días contados"))
  else
    setCard(o.ledger, nil, "Empieza a contar hoy")
  end

  if not st.hasScan then
    o.list:Hide()
    return o.empty:Set({ icon = T.icon.ganar, title = "Primero, mira los precios",
      text = "Con un escaneo de la subasta, Greender ordena todo lo que puedes hacer para ganar oro.",
      button = "Ir a Subasta", onClick = function() UI.Show("subasta") end })
  end
  o.empty:Hide()
  o.list:Show()
  o.list:SetData(ways(st))
end

UI.Register("ganar", {
  title = "Ganar", icon = T.icon.ganar, order = 0.5,
  Build = build, Refresh = refresh,
  OnShow = function(_, arg) state.view = type(arg) == "table" and VIEWS[arg.view] and arg.view or nil end,
})

ns.Listen("buy", "ui-ganar", function()
  if UI.IsOpen("ganar") then UI.Refresh("ganar") end
end)
