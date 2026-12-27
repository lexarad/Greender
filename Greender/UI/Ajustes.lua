local ADDON, ns = ...
local UI = ns.UI
local T = UI.T

local COL_GAP = T.pad
local ROW_H = 48
local DETAIL_LINES = 18
local KEY_W = 92
local SHORTCUTS = {
  { "Clic derecho", "buscar el objeto en la subasta" },
  { "Mayús+clic", "enlazar el objeto en el chat" },
  -- El menú de teclas se nombra con la cadena del propio cliente para que coincida con lo que ve el jugador.
  { "Tecla propia", function() return (ns.SafeStr(KEY_BINDINGS) or "Atajos de teclado") .. " > Greender" end },
}

local state = { details = false, report = nil }

-- Comprobación del addon -------------------------------------------------------------------

local function hasAll(api, paths)
  for _, p in ipairs(paths) do
    if not api[p] then return false end
  end
  return true
end

-- Cada comprobación: ok, frase llana si falla. Lo que el cliente no tiene y Greender no usa no cuenta.
local function runChecks()
  local d = ns.RunDiag and ns.RunDiag(true) or {}
  local api = d.api or {}
  local events = d.events or {}
  local checks = {}
  local function add(ok, good, bad) checks[#checks + 1] = { ok = ok and true or false, text = ok and good or bad } end

  add(UI.HasEngine() and type(UI.E("Status")) == "table",
    "El cálculo de qué farmear funciona.",
    "Falta una parte de Greender: vuelve a instalar el addon y reinicia el juego.")
  add(type(ns.DATA) == "table" and next(ns.DATA) ~= nil,
    "Los datos de zonas y botín están cargados.",
    "Faltan los datos de zonas: vuelve a instalar el addon y reinicia el juego.")
  add(hasAll(api, { "C_AuctionHouse.SendBrowseQuery", "C_AuctionHouse.GetBrowseResults" }),
    "Greender puede leer los precios de la subasta.",
    "Este cliente no deja leer la subasta: Greender no podrá saber precios.")
  add(events.LOOT_OPENED and hasAll(api, { "GetNumLootItems", "GetLootSlotLink" }),
    "Greender puede contar el botín que recoges.",
    "Este cliente no deja ver el botín: las sesiones no sabrán qué recogiste.")
  add(events.UNIT_DIED or events.CHAT_MSG_COMBAT_XP_GAIN,
    "Greender puede contar los bichos que matas.",
    "Este cliente no avisa de las muertes: se contarán solo los cadáveres que saquees.")
  local hist = d.history or (GreenderDB and GreenderDB.diag and GreenderDB.diag.history)
  if type(hist) == "table" and type(hist.text) == "string" and hist.text ~= "" then
    add(true, hist.text)
  end
  local errors = GreenderDB and #GreenderDB.errors or 0
  add(errors == 0, "No ha habido errores.",
    errors == 1 and "Greender ha tenido 1 error. Los detalles están abajo." or
    string.format("Greender ha tenido %d errores. Los detalles están abajo.", errors))

  local missing, blocked = {}, {}
  for path, present in pairs(api) do if not present then missing[#missing + 1] = path end end
  for ev, ok in pairs(events) do if not ok then blocked[#blocked + 1] = ev end end
  table.sort(missing); table.sort(blocked)
  state.report = { time = time(), checks = checks, diag = d, missing = missing, blocked = blocked }
  return state.report
end

local function detailText(r)
  local d = r.diag or {}
  local lines = {}
  local b = d.build or {}
  lines[#lines + 1] = string.format("Greender %s · cliente %s (%s) · interfaz %s · proyecto %s · %s",
    ns.VERSION or "?", tostring(b.version or "?"), tostring(b.build or "?"), tostring(b.toc or "?"),
    tostring(d.projectId or "?"), tostring(d.locale or "?"))
  local meta = GreenderDB and GreenderDB.meta or {}
  lines[#lines + 1] = string.format("Inicios: %d · último guardado al salir: %s",
    math.floor(meta.loginCount or 0), meta.lastLogout and date("%d/%m %H:%M", meta.lastLogout) or "aún ninguno")
  if #r.missing > 0 then
    lines[#lines + 1] = string.format("Funciones que no existen en este cliente (%d): %s", #r.missing, table.concat(r.missing, ", "))
  end
  if #r.blocked > 0 then
    lines[#lines + 1] = "Eventos que el cliente no deja usar: " .. table.concat(r.blocked, ", ")
  end
  local errors = GreenderDB and GreenderDB.errors or {}
  for i = #errors, math.max(1, #errors - 4), -1 do
    local e = errors[i]
    if type(e) == "table" then
      lines[#lines + 1] = string.format("Error en %s: %s", tostring(e.where or "?"), tostring(e.msg or e.message or "?"))
    end
  end
  return table.concat(lines, "\n")
end

-- Ajustes ----------------------------------------------------------------------------------

local function settingRow(parent, y, w, title, hint)
  local r = CreateFrame("Frame", nil, parent)
  r:SetSize(w - 2 * T.pad, ROW_H)
  r:SetPoint("TOPLEFT", T.pad, y)
  r.title = UI.Text(r, { text = title })
  r.title:SetPoint("TOPLEFT", 0, -8)
  r.hint = UI.Text(r, { size = T.size.small, color = "muted", text = hint or "" })
  r.hint:SetPoint("TOPLEFT", r.title, "BOTTOMLEFT", 0, -4)
  return r
end

local function charOptions()
  local opts = {}
  for _, c in ipairs(UI.E("Chars") or {}) do
    local label = UI.ClassColorName(c.name or c.key or "?", c.classFile)
    if c.level then label = label .. UI.Paint("  " .. math.floor(c.level), "muted") end
    opts[#opts + 1] = { value = c.key, label = label }
  end
  return opts
end

local function setScale(delta)
  local db = UI.DB()
  local s = (tonumber(db.scale) or 1) + delta
  s = math.max(T.scale.min, math.min(T.scale.max, math.floor(s * 10 + 0.5) / 10))
  db.scale = s ~= 1 and s or nil
  UI.ApplyScale()
  UI.Refresh("ajustes")
end

local function build(p)
  local w = math.floor((UI.ContentWidth() - COL_GAP) / 2)

  local left = UI.Card(p)
  left:SetPoint("TOPLEFT")
  left:SetPoint("BOTTOMLEFT")
  left:SetWidth(w)
  p.left = left

  local y = -T.gap
  local r = settingRow(left, y, w, "Personaje principal", "Greender calcula para su nivel.")
  r.drop = UI.Dropdown(r, 140, function(key)
    UI.E("SetMain", key)
    UI.Invalidate()
  end)
  r.drop:SetPoint("RIGHT", 0, 0)
  p.main = r
  y = y - ROW_H

  r = settingRow(left, y, w, "Sesión automática", "Empieza al saquear el primer bicho.")
  r.switch = UI.Switch(r, function(on)
    if ns.SetAutoSession then ns.SetAutoSession(on) end
  end)
  r.switch:SetPoint("RIGHT", 0, 0)
  p.auto = r
  y = y - ROW_H

  r = settingRow(left, y, w, "Botón del minimapa", "También está en el menú de addons.")
  r.switch = UI.Switch(r, function(on)
    UI.DB().minimap.hide = (not on) or nil
    if UI.UpdateMinimap then UI.UpdateMinimap() end
  end)
  r.switch:SetPoint("RIGHT", 0, 0)
  p.minimap = r
  y = y - ROW_H

  r = settingRow(left, y, w, "Precio de Greender en los tooltips", "Al pasar el ratón por cualquier objeto.")
  r.switch = UI.Switch(r, function(on)
    if UI.SetTooltipEnabled then UI.SetTooltipEnabled(on) else UI.DB().tooltipOff = (not on) or nil end
  end)
  r.switch:SetPoint("RIGHT", 0, 0)
  p.tooltip = r
  y = y - ROW_H

  r = settingRow(left, y, w, "Tamaño de la ventana", "")
  r.plus = UI.Button(r, "+", "secondary", 28, 26, function() setScale(T.scale.step) end)
  r.plus:SetPoint("RIGHT", 0, 0)
  r.value = UI.Text(r, { font = "num", size = T.size.num, justify = "CENTER" })
  r.value:SetPoint("RIGHT", r.plus, "LEFT", -4, 0)
  r.value:SetWidth(48)
  r.minus = UI.Button(r, "-", "secondary", 28, 26, function() setScale(-T.scale.step) end)
  r.minus:SetPoint("RIGHT", r.value, "LEFT", -4, 0)
  p.scale = r
  y = y - ROW_H

  local save = UI.Card(left)
  save:SetPoint("TOPLEFT", T.pad, y - T.gap)
  save:SetPoint("TOPRIGHT", -T.pad, y - T.gap)
  save:SetHeight(108)
  save._bg:SetColorTexture(UI.Color("panel2"))
  save.text = UI.Text(save, { size = T.size.small, color = "muted", wrap = true, valign = "TOP",
    text = "El juego guarda los datos de Greender solo al salir. Solo hace falta guardar ahora si vas a usar el analizador del PC sin salir del juego. La pantalla se recarga un momento." })
  save.text:SetPoint("TOPLEFT", 12, -10)
  save.text:SetPoint("RIGHT", -12, 0)
  save.button = UI.Button(save, "Guardar ahora", "secondary", 130, 28, function()
    if ReloadUI then ReloadUI() end
  end)
  save.button:SetPoint("BOTTOMLEFT", 12, 10)
  p.save = save

  local keys = UI.Card(left)
  keys:SetPoint("TOPLEFT", save, "BOTTOMLEFT", 0, -T.gap)
  keys:SetPoint("TOPRIGHT", save, "BOTTOMRIGHT", 0, -T.gap)
  keys:SetHeight(76)
  keys._bg:SetColorTexture(UI.Color("panel2"))
  local ky = -10
  for _, k in ipairs(SHORTCUTS) do
    local key = UI.Text(keys, { size = T.size.small, text = k[1] })
    key:SetPoint("TOPLEFT", 12, ky)
    local what = UI.Text(keys, { size = T.size.small, color = "muted", text = type(k[2]) == "function" and k[2]() or k[2] })
    what:SetPoint("TOPLEFT", 12 + KEY_W, ky)
    ky = ky - 19
  end
  p.keys = keys

  p.guide = UI.Link(left, "Mostrar la guía otra vez", function()
    local g = UI.DB().guide
    g.dismissed, g.done = nil, nil
    UI.Show("guia")
  end)
  p.guide:SetPoint("BOTTOMLEFT", T.pad, T.pad)

  -- Comprobación
  local right = UI.Card(p)
  right:SetPoint("TOPRIGHT")
  right:SetPoint("BOTTOMRIGHT")
  right:SetWidth(w)
  p.right = right
  right.title = UI.Text(right, { size = T.size.h2, font = "title", text = "Comprobar el addon" })
  right.title:SetPoint("TOPLEFT", T.pad, -T.pad)
  right.run = UI.Button(right, "Comprobar", "primary", 110, 28, function()
    runChecks()
    UI.Refresh("ajustes")
  end)
  right.run:SetPoint("TOPRIGHT", -T.pad, -T.pad + 4)
  right.result = UI.Text(right, { size = T.size.h1, font = "title" })
  right.result:SetPoint("TOPLEFT", right.title, "BOTTOMLEFT", 0, -T.pad)
  right.when = UI.Text(right, { size = T.size.small, color = "muted" })
  right.when:SetPoint("TOPLEFT", right.result, "BOTTOMLEFT", 0, -4)

  right.lines = {}
  for i = 1, 7 do
    local mark = right:CreateTexture(nil, "ARTWORK")
    mark:SetSize(8, 8)
    local text = UI.Text(right, { size = T.size.body, wrap = true, valign = "TOP" })
    text:SetPoint("TOPLEFT", mark, "TOPLEFT", 16, 3)
    text:SetWidth(w - 2 * T.pad - 16)
    right.lines[i] = { mark = mark, text = text }
  end

  right.toggle = UI.Link(right, "Ver detalles técnicos", function()
    state.details = not state.details
    UI.Refresh("ajustes")
  end)
  right.toggle:SetPoint("BOTTOMLEFT", T.pad, T.pad)
  right.clear = UI.Link(right, "Borrar errores", function()
    if GreenderDB then wipe(GreenderDB.errors) end
    runChecks()
    UI.Refresh("ajustes")
  end)
  right.clear:SetPoint("BOTTOMRIGHT", -T.pad, T.pad)

  right.details = UI.Frame(right, "panel2")
  right.details:SetPoint("TOPLEFT", T.pad, -110)
  right.details:SetPoint("BOTTOMRIGHT", -T.pad, T.pad + 26)
  right.details.text = UI.Text(right.details, { size = T.size.tiny, color = "muted", wrap = true, valign = "TOP" })
  right.details.text:SetPoint("TOPLEFT", 8, -8)
  right.details.text:SetPoint("BOTTOMRIGHT", -8, 8)
  if right.details.text.SetMaxLines then right.details.text:SetMaxLines(DETAIL_LINES) end
end

local function refresh(p, arg)
  UI.SetContext("")
  local main = UI.Main()
  p.main.drop:SetOptions(charOptions())
  p.main.drop:SetValue(main and main.key)
  p.auto.switch:SetOn(ns.AutoSessionEnabled and ns.AutoSessionEnabled() or false)
  p.minimap.switch:SetOn(not UI.DB().minimap.hide)
  p.tooltip.switch:SetOn(not UI.DB().tooltipOff)
  local scale = tonumber(UI.DB().scale) or 1
  p.scale.value:SetText(math.floor(scale * 100 + 0.5) .. " %")
  p.scale.minus:SetActive(scale > T.scale.min + 0.001)
  p.scale.plus:SetActive(scale < T.scale.max - 0.001)

  if type(arg) == "table" and arg.diag then
    state.details = false
    runChecks()
  end
  local right = p.right
  local r = state.report
  if not r then
    right.result:SetText("Sin comprobar")
    UI.SetTextColor(right.result, "muted")
    right.when:SetText("Mira si todo funciona en este cliente. No cambia nada.")
    for _, l in ipairs(right.lines) do l.mark:Hide(); l.text:Hide() end
    right.toggle:Hide(); right.clear:Hide(); right.details:Hide()
    return
  end

  local fails = 0
  for _, c in ipairs(r.checks) do if not c.ok then fails = fails + 1 end end
  if fails == 0 then
    right.result:SetText("Todo correcto")
    UI.SetTextColor(right.result, "accent")
  else
    right.result:SetText(fails == 1 and "Hay 1 cosa que mirar" or string.format("Hay %d cosas que mirar", fails))
    UI.SetTextColor(right.result, "amber")
  end
  right.when:SetText("Comprobado " .. UI.Ago(time() - r.time))
  right.toggle:Show()
  right.toggle:SetLabel(state.details and "Ocultar detalles técnicos" or "Ver detalles técnicos")
  right.clear:SetShown(GreenderDB and #GreenderDB.errors > 0 or false)

  -- Primero lo que falla: es lo único que hay que leer.
  local ordered = {}
  for _, c in ipairs(r.checks) do if not c.ok then ordered[#ordered + 1] = c end end
  for _, c in ipairs(r.checks) do if c.ok then ordered[#ordered + 1] = c end end
  -- Cada fila mide lo que su texto; se apilan con un hueco fijo.
  local y = -110
  for i, l in ipairs(right.lines) do
    local c = ordered[i]
    local show = c ~= nil and not state.details
    l.mark:SetShown(show); l.text:SetShown(show)
    if c then
      l.mark:SetColorTexture(UI.Color(c.ok and "accent" or "red"))
      l.text:SetText(c.text)
      UI.SetTextColor(l.text, c.ok and "muted" or "text")
      l.mark:ClearAllPoints()
      l.mark:SetPoint("TOPLEFT", T.pad, y)
      y = y - math.max(16, math.ceil(l.text:GetStringHeight() or 16)) - 18
    end
  end
  right.details:SetShown(state.details)
  if state.details then right.details.text:SetText(detailText(r)) end
end

UI.Register("ajustes", {
  title = "Ajustes", icon = T.icon.ajustes, order = 11, bottom = true,
  Build = build,
  Refresh = refresh,
})
