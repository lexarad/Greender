local ADDON, ns = ...
local UI = ns.UI
local T = UI.T
local S = ns.Sell

-- «Vender»: se marca lo que se quiere poner en la subasta y se pulsa «Publicar» una vez por objeto, sin mover el ratón.
-- El cálculo y la venta están en Sell.lua.

UI.Vender = true

local TOP_H, BAR_H, TOOLS_H = 96, 96, 38
local DUR_W, BUTTON_W = 52, 220
local CHECK_W = 32 -- la zona de la casilla en cada fila
local noMaterials = false

local HOLD = {
  vendor = { "Mejor al mercader", "A ese precio, tras la comisión, cobras menos que vendiéndolo a un mercader." },
  bait = { "Precio raro", "Alguien lo vende muy por debajo de lo normal. Puede ser un cebo: compra ese o espera." },
  alone = { "Revisa el precio", "Nadie vende uno igual ahora. El precio es orientativo: cámbialo si vale más." },
  low = { "Precio muy bajo", "Has puesto mucho menos de lo que vale. Si es lo que quieres, publícalo igualmente." },
  silent = { "Sin respuesta", "La subasta no ha dicho a cuánto está. El precio sale de tu histórico." },
}
local BLOCKED = {
  closed = "Ve a la casa de subastas y habla con el subastador.",
  scan = "Espera a que termine el escaneo.",
  posting = "Publicando…",
  asking = "Mirando el precio de los demás…",
  money = "Te falta oro para el depósito.",
}

local function count(n, one, many) return n == 1 and ("1 " .. one) or (UI.Int(n) .. " " .. many) end

local function stateText(e)
  if not e.selected then return "" end
  local st = S.State(e)
  if st == "posting" then return "Publicando…", "accent" end
  if st == "error" then return "No ha salido", "red" end
  if st == "wait" then return ns.ahOpen and "Mirando…" or "Al abrir la subasta", "muted" end
  if st == "noprice" then return "Ponle precio", "amber" end
  if st == "hold" then return HOLD[e.hold][1], "amber" end
  if e.manual then return "Precio tuyo", "accent" end
  return e.rival and "El más barato" or "Nadie más lo vende", "accent"
end

local function detailText(e)
  local st = S.State(e)
  if st == "error" then return e.error, "red" end
  if st == "hold" then return HOLD[e.hold][2], "amber" end
  if st == "noprice" then return "Nadie lo vende y no hay precios guardados: escribe tú el precio.", "amber" end
  if st == "wait" then return ns.ahOpen and BLOCKED.asking or BLOCKED.closed, "muted" end
  if e.manual then return "Precio puesto por ti, por unidad.", "muted" end
  if not e.rival then return "Nadie más lo vende: va a su precio normal.", "muted" end
  if e.price >= e.rival then return "Ya está al precio más bajo posible.", "muted" end
  return "Justo por debajo del más barato de los demás.", "muted"
end

local function repaint() UI.Refresh("vender") end

-- Lo que hoy sale mejor por la subasta que por el mercader o desencantado, sin lo que conviene guardar.
local function recommended()
  local want = {}
  local bags = UI.E("Bags", (ns.CharKey()))
  for _, r in ipairs(type(bags) == "table" and bags.rows or {}) do
    local word = UI.SellAdvice(UI.RowTrend(r), r.channel)
    local quest = r.note and r.note:find("objeto de misión", 1, true)
    if r.channel == "subasta" and r.where ~= "banco" and not r.bound and not quest and word ~= "Espera" then want[r.id] = true end
  end
  return want
end

local function markRecommended()
  noMaterials = false
  local want = recommended()
  for _, e in ipairs(S.Entries()) do if want[e.id] and not e.selected then S.Select(e, true) end end
  repaint()
end

local function markDisenchantMaterials()
  local n = S.SelectDisenchantMaterials()
  noMaterials = n == 0
  repaint()
end

local function clearMarks()
  noMaterials = false
  for _, e in ipairs(S.Entries()) do if e.selected then S.Select(e, false) end end
  repaint()
end

-- Lo escrito en la barra vale al pulsar Intro, al salir de la casilla o al pulsar cualquier botón; no en cada tecla,
-- que dejaría lista una venta a medio escribir. Es del objeto que enseña la barra.
local function commit()
  local bar = UI.sections.vender.page and UI.sections.vender.page.bar
  local edit = bar and bar.edit
  if not edit then return end
  local e = bar.shown and S.Get(bar.shown)
  local qty, price = edit.qty.dirty, edit.gold.dirty or edit.silver.dirty or edit.copper.dirty
  for _, id in ipairs(edit.order) do edit[id].dirty = nil end
  if not e or not e.selected then return end
  if qty then S.SetQty(e, edit.qty:GetText()) end
  if price then
    local function n(id) return tonumber(edit[id]:GetText()) or 0 end
    S.SetPrice(e, n("gold") * 10000 + n("silver") * 100 + n("copper"))
  end
end

-- La casilla marca y desmarca; el resto de la fila marca o, si ya lo está, lo lleva a la barra.
local function rowClick(e, row)
  noMaterials = false
  commit()
  local left = row and row.GetLeft and row:GetLeft()
  local x = left and GetCursorPosition() / row:GetEffectiveScale() - left
  if not e.selected or (x and x >= 0 and x < CHECK_W) then S.Select(e, not e.selected) end
  S.Focus(e.selected and e or nil)
  repaint()
end

local function press()
  commit()
  if S.Blocked() == "next" then S.Focus(S.Head()) else S.Post() end
  repaint()
end

-- Barra de abajo ----------------------------------------------------------------------------------------------

local function numberBox(parent, width)
  local box
  box = UI.EditBox(parent, width, "", function(_, user) if user then box.dirty = true end end)
  -- Escape deja lo que había.
  box:SetScript("OnEscapePressed", function(self)
    self.dirty = nil
    self:ClearFocus()
    repaint()
  end)
  box:SetScript("OnEditFocusLost", function(self)
    UI.SetBorderColor(self, "borderStrong")
    if self.dirty then
      ns.Try("ui-vender-edit", commit)
      repaint()
    end
  end)
  box:SetHeight(26)
  box:SetTextInsets(6, 4, 0, 0)
  box:SetMaxLetters(6)
  if box.SetNumeric then box:SetNumeric(true) end
  return box
end

local function buildBar(p)
  local bar = UI.Card(p)
  bar:SetPoint("BOTTOMLEFT")
  bar:SetPoint("BOTTOMRIGHT")
  bar:SetHeight(BAR_H)
  local left = UI.ContentWidth() - BUTTON_W - 3 * T.pad

  bar.name = UI.Text(bar, { font = "title" })
  bar.name:SetPoint("TOPLEFT", T.pad, -10)
  bar.name:SetWidth(left)

  local edit = CreateFrame("Frame", nil, bar)
  edit:SetPoint("TOPLEFT", T.pad, -32)
  edit:SetSize(left, 26)
  bar.edit = edit
  edit.qty = numberBox(edit, 46)
  edit.qty:SetPoint("LEFT", 0, 0)
  edit.of = UI.Text(edit, { size = T.size.small, color = "muted" })
  edit.of:SetPoint("LEFT", edit.qty, "RIGHT", 6, 0)
  edit.of:SetWidth(84)
  local prev, gap = edit.of, 4
  for _, c in ipairs({ { "gold", 50 }, { "silver", 34 }, { "copper", 34 } }) do
    local box = numberBox(edit, c[2])
    if c[1] ~= "gold" then box:SetMaxLetters(2) end
    box:SetPoint("LEFT", prev, "RIGHT", gap, 0)
    local icon = edit:CreateTexture(nil, "ARTWORK")
    icon:SetSize(13, 13)
    icon:SetTexture(T.tex[c[1]])
    icon:SetPoint("LEFT", box, "RIGHT", 3, 0)
    edit[c[1]] = box
    prev, gap = icon, 6
  end
  edit.each = UI.Text(edit, { size = T.size.small, color = "muted", text = "cada uno" })
  edit.each:SetPoint("LEFT", prev, "RIGHT", 8, 0)
  edit.order = { "qty", "gold", "silver", "copper" }
  for i, id in ipairs(edit.order) do
    edit[id]:SetScript("OnTabPressed", function() edit[edit.order[i % #edit.order + 1]]:SetFocus() end)
  end

  bar.detail = UI.Text(bar, { size = T.size.small, wrap = true, valign = "TOP" })
  bar.detail:SetPoint("TOPLEFT", T.pad, -64)
  bar.detail:SetWidth(left)
  bar.action = UI.Link(bar, "Publicar igualmente", function()
    local e, was = S.Shown(), bar.action.what
    commit()
    -- Si lo escrito ha cambiado las cosas, lo que decía el enlace ya no vale: se repinta y se vuelve a pulsar.
    if e and S.State(e) == was then
      if was == "error" then S.Recheck(e)
      elseif was == "hold" then S.Accept(e)
      elseif e.manual then S.SetPrice(e, nil) end
    end
    repaint()
  end)
  bar.action:SetPoint("TOPRIGHT", bar, "TOPLEFT", T.pad + left, -9)

  bar.next = UI.Text(bar, { size = T.size.small, color = "muted", justify = "RIGHT" })
  bar.next:SetPoint("TOPRIGHT", -T.pad, -11)
  bar.next:SetWidth(BUTTON_W)
  bar.post = UI.Button(bar, "Publicar", "primary", BUTTON_W, 44, press)
  bar.post:SetPoint("TOPRIGHT", -T.pad, -32)
  return bar
end

local function setBox(box, text)
  if not box.dirty and box:GetText() ~= text then box:SetText(text) end
end

local function paintBar(bar)
  local e = S.Shown()
  -- Cambiar de objeto suelta la casilla: lo que se estaba escribiendo era para el anterior.
  local key = e and e.key
  if bar.shown ~= key then
    bar.shown = key
    for _, id in ipairs(bar.edit.order) do
      bar.edit[id].dirty = nil
      bar.edit[id]:ClearFocus()
    end
  end
  bar.edit:SetShown(e ~= nil)
  bar.action:Hide()
  if e then
    bar.name:SetText(UI.ItemName(e.id, e.name))
    bar.name:SetTextColor(UI.QualityColor(e.quality))
    local text, color = detailText(e)
    bar.detail:SetText(text)
    UI.SetTextColor(bar.detail, color)
    local st = S.State(e)
    setBox(bar.edit.qty, tostring(S.Qty(e)))
    bar.edit.of:SetText("de " .. UI.Int(e.count) .. ", a")
    local price = e.price
    setBox(bar.edit.gold, price and tostring(math.floor(price / 10000)) or "")
    setBox(bar.edit.silver, price and tostring(math.floor(price % 10000 / 100)) or "")
    setBox(bar.edit.copper, price and tostring(price % 100) or "")
    local action = st == "hold" and "Publicar igualmente" or st == "error" and "Reintentar"
      or e.manual and st == "ready" and "Precio automático" or nil
    bar.action.what = st
    if action then
      bar.action:SetLabel(action)
      bar.action:Show()
    end
    bar.name:SetWidth(UI.ContentWidth() - BUTTON_W - 3 * T.pad - (action and bar.action:GetWidth() + 8 or 0))
  elseif noMaterials then
    bar.name:SetText("No llevas materiales de desencantamiento")
    UI.SetTextColor(bar.name, "amber")
    bar.detail:SetText("Recoge el equipo del buzón, desencántalo y vuelve a pulsar «Vender materiales desencantamiento».")
    UI.SetTextColor(bar.detail, "muted")
  else
    bar.name:SetText("Marca arriba lo que quieras vender")
    UI.SetTextColor(bar.name, "text")
    bar.detail:SetText("Greender mira a cuánto lo venden los demás y lo pone 1 de cobre más barato.")
    UI.SetTextColor(bar.detail, "muted")
  end

  local _, n = S.Head()
  local why = S.Blocked()
  bar.post:SetActive(why == nil or why == "next")
  bar.next:SetText(why == "closed" and "Con la subasta abierta" or (why == "money" or why == "scan") and BLOCKED[why]
    or e and e.price and "En total " .. UI.Money(e.price * S.Qty(e), T.size.small) or S.posted > 0 and not e and "Hecho" or "")
  bar.post:SetLabel(why == "posting" and "Publicando…" or why == "asking" and "Mirando precios…"
    or why == "next" and "Pasar al siguiente" or not why and S.Stale(e) and "Actualizar el precio"
    or n > 1 and ("Publicar (quedan " .. n .. ")") or "Publicar")
end

-- Página ------------------------------------------------------------------------------------------------------

local function build(p)
  local top = UI.Card(p)
  top:SetPoint("TOPLEFT")
  top:SetPoint("TOPRIGHT")
  top:SetHeight(TOP_H)
  p.top = top
  local textW = UI.ContentWidth() - 3 * T.pad - 3 * DUR_W - 2 * 4
  top.label = UI.Text(top, { size = T.size.small, color = "muted", text = "Cobrarás si se vende lo marcado" })
  top.label:SetPoint("TOPLEFT", T.pad, -T.pad + 2)
  top.total = UI.Text(top, { size = T.size.big, font = "num" })
  top.total:SetPoint("TOPLEFT", top.label, "BOTTOMLEFT", 0, -5)
  top.total:SetWidth(textW)
  top.caption = UI.Text(top, { size = T.size.small, color = "muted" })
  top.caption:SetPoint("BOTTOMLEFT", T.pad, T.pad - 4)
  top.caption:SetWidth(textW)

  p.durations = {}
  for i, d in ipairs(S.DURATIONS) do
    local b = UI.Button(top, d.hours .. " h", "secondary", DUR_W, 30, function()
      commit()
      S.SetDuration(d.value)
      repaint()
    end)
    b:SetPoint("TOPRIGHT", -T.pad - (#S.DURATIONS - i) * (DUR_W + 4), -T.pad - 14)
    b.tip = { d.hours .. " horas a la venta", { i == 1 and "La más corta: el depósito más barato."
      or "Más tiempo a la venta, pero el depósito es más caro.", "El depósito se devuelve si se vende; si no, se pierde." } }
    p.durations[i] = b
  end
  top.durLabel = UI.Text(top, { size = T.size.small, color = "muted", text = "Tiempo a la venta" })
  top.durLabel:SetPoint("BOTTOMLEFT", p.durations[1], "TOPLEFT", 0, 4)

  p.markDE = UI.Button(p, "Vender materiales desencantamiento", "secondary", 268, 26, function()
    commit()
    markDisenchantMaterials()
  end)
  p.markDE:SetWidth(math.max(268, math.ceil(UI.TextWidth(p.markDE.label)) + 20))
  p.markDE:SetPoint("TOPLEFT", 0, -TOP_H - 6)
  p.markDE.tip = { "Vender materiales desencantamiento", {
    "Marca todos los polvos, esencias, fragmentos y cristales de desencantamiento que llevas en las bolsas.",
    "Luego pulsa «Publicar» una vez por montón sin mover el ratón.",
  } }
  p.mark = UI.Link(p, "Marcar lo recomendado", markRecommended)
  p.mark:SetPoint("LEFT", p.markDE, "RIGHT", 12, 0)
  p.clear = UI.Link(p, "Quitar marcas", clearMarks)
  p.clear:SetPoint("TOPRIGHT", 0, -TOP_H - 9)

  p.list = UI.List(p, {
    rowH = T.row.h,
    columns = {
      { title = "", width = 16, kind = "check", get = function(e) return e.selected end },
      { title = "Objeto", width = 226, kind = "item", get = function(e)
        return e.id, e.name, e.quality, e.selected and S.Qty(e) or e.count
      end },
      { title = "Los demás", width = 100, align = "RIGHT", kind = "money", get = function(e)
        if e.rival and e.priced then return e.rival end
        if e.selected and e.priced then return nil end
        return e.scanned, "muted", e.scanned and "≈ " or nil
      end },
      { title = "Tu precio", width = 100, align = "RIGHT", kind = "money", get = function(e)
        return e.selected and e.price or nil, S.State(e) == "hold" and "amber" or "accent"
      end },
      { title = "", width = 142, kind = "text", get = stateText },
    },
    itemOf = function(e) return e.id end,
    isMarked = function(e) return e == S.Shown() end,
    onEnter = function(row, e) UI.ItemTooltip(row, e.id) end,
    onClick = rowClick,
  })
  p.list:SetPoint("TOPLEFT", 0, -TOP_H - TOOLS_H)
  p.list:SetPoint("BOTTOMRIGHT", 0, BAR_H + T.gap)

  p.bar = buildBar(p)
  p.empty = UI.Empty(p)
  p.empty:SetPoint("TOPLEFT", 0, -TOP_H - 48)
  p.empty:SetPoint("BOTTOMRIGHT")
end

local function paintTop(p)
  local top = p.top
  local n, total, cost, known = 0, 0, 0, true
  local matTotal, matSelected = 0, 0
  for _, e in ipairs(S.Entries()) do
    local isMat = S.IsDisenchantMaterial(e.id)
    if isMat then matTotal = matTotal + 1 end
    if e.selected then
      n = n + 1
      if isMat then matSelected = matSelected + 1 end
      if e.price then total = total + e.price * S.Qty(e) else known = false end
      cost = cost + (S.Deposit(e) or 0)
    end
  end
  p.markDE:SetKind(matTotal > 0 and matSelected < matTotal and "primary" or "secondary")
  local cut = S.Fee()
  top.total:SetText(n > 0 and total > 0 and UI.Money(math.floor(total * (1 - cut))) or UI.Paint("—", "faint"))
  local parts = {}
  if S.posted > 0 then parts[#parts + 1] = count(S.posted, "venta puesta", "ventas puestas") end
  if n > 0 then parts[#parts + 1] = count(n, "objeto marcado", "objetos marcados") end
  if n > 0 and not known then parts[#parts + 1] = "faltan precios" end
  if cost > 0 then parts[#parts + 1] = "depósito " .. UI.Money(cost, T.size.small) end
  top.caption:SetText(#parts > 0 and table.concat(parts, " · ") or "Ya descontada la comisión de la subasta")
  local current = S.Duration()
  for i, b in ipairs(p.durations) do b:SetKind(S.DURATIONS[i].value == current and "primary" or "secondary") end
  p.clear:SetShown(n > 0)
end

-- Con la página abierta, el botón tiene que enterarse de que el precio ha caducado. No consulta nada.
local ticking = false
local function tick()
  if not UI.IsOpen("vender") then
    ticking = false
    return
  end
  local page = UI.sections.vender.page
  if #S.Entries() > 0 then paintBar(page.bar) end
  ns.After(1, "sell-tick", tick)
end

local function refresh(p)
  UI.SetContext(ns.ahOpen and UI.Paint("Subasta abierta", "accent") or "")
  local rows = S.Entries()
  local any = #rows > 0
  paintTop(p)
  for _, f in ipairs({ p.list, p.bar, p.markDE, p.mark }) do f:SetShown(any) end
  if not any then
    p.clear:Hide()
    if noMaterials then
      p.empty:Set({ icon = T.icon.vender, title = "No llevas materiales de desencantamiento",
        text = "Recoge el equipo del buzón, desencántalo y vuelve aquí para poner los materiales a la venta." })
    else
      p.empty:Set({ icon = T.icon.vender, title = "No llevas nada que subastar",
        text = "Aquí sale lo que llevas en las bolsas y se puede vender en la subasta. Lo ligado a ti no sale." })
    end
  else
    p.empty:Hide()
    -- Sin SetData: volvería al principio de la lista cada vez que llega un precio.
    p.list.data = rows
    p.list:Render()
    paintBar(p.bar)
  end
  if not ticking then
    ticking = true
    ns.After(1, "sell-tick", tick)
  end
end

UI.Register("vender", {
  title = "Vender", icon = T.icon.vender, order = 2.5,
  Build = build,
  Refresh = refresh,
  OnShow = function(_, arg)
    if type(arg) == "table" and arg.materials then
      local n = S.SelectDisenchantMaterials()
      noMaterials = n == 0
    else
      noMaterials = false
      S.Refresh()
      S.Pump()
    end
  end,
})

ns.Listen("sell", "ui-vender", repaint)
ns.Listen("ah", "ui-vender", function(open)
  if open and UI.IsOpen("vender") then
    S.Refresh()
    S.Pump()
    repaint()
  end
end)
