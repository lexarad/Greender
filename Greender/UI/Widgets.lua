local ADDON, ns = ...
local UI = ns.UI
local T = UI.T

-- Piezas comunes, dibujadas con texturas planas: no dependen de BackdropTemplate
-- ni de plantillas de Blizzard que pueden no existir o cambiar en Forever.

local function unpackColor(color)
  if type(color) == "string" then return UI.Color(color) end
  return color[1], color[2], color[3], color[4] or 1
end

function UI.Fill(frame, color, layer, sub)
  local tex = frame:CreateTexture(nil, layer or "BACKGROUND", nil, sub or -8)
  tex:SetAllPoints(frame)
  tex:SetColorTexture(unpackColor(color))
  return tex
end

function UI.Border(frame, color)
  local r, g, b, a = unpackColor(color)
  local edges = {}
  for i = 1, 4 do
    local t = frame:CreateTexture(nil, "BORDER", nil, 7)
    t:SetColorTexture(r, g, b, a)
    edges[i] = t
  end
  edges[1]:SetPoint("TOPLEFT"); edges[1]:SetPoint("TOPRIGHT"); edges[1]:SetHeight(1)
  edges[2]:SetPoint("BOTTOMLEFT"); edges[2]:SetPoint("BOTTOMRIGHT"); edges[2]:SetHeight(1)
  edges[3]:SetPoint("TOPLEFT"); edges[3]:SetPoint("BOTTOMLEFT"); edges[3]:SetWidth(1)
  edges[4]:SetPoint("TOPRIGHT"); edges[4]:SetPoint("BOTTOMRIGHT"); edges[4]:SetWidth(1)
  frame._edges = edges
  return edges
end

function UI.SetBorderColor(frame, color)
  if not frame._edges then return end
  local r, g, b, a = unpackColor(color)
  for _, t in ipairs(frame._edges) do t:SetColorTexture(r, g, b, a) end
end

function UI.Frame(parent, bg, border, name)
  local f = CreateFrame("Frame", name, parent)
  if bg then f._bg = UI.Fill(f, bg) end
  if border then UI.Border(f, border) end
  return f
end

function UI.Card(parent)
  return UI.Frame(parent, "panel", "border")
end

function UI.Text(parent, opts)
  opts = opts or {}
  local fs = parent:CreateFontString(nil, opts.layer or "OVERLAY")
  -- Fuente de respaldo: si el cliente no carga la propia, SetFont devuelve false y queda esta.
  if GameFontHighlight then fs:SetFontObject(GameFontHighlight) end
  fs:SetFont(T.font[opts.font or "body"] or T.font.body, opts.size or T.size.body, opts.outline or "")
  fs:SetTextColor(unpackColor(opts.color or "text"))
  fs:SetJustifyH(opts.justify or "LEFT")
  fs:SetJustifyV(opts.valign or "MIDDLE")
  fs:SetWordWrap(opts.wrap and true or false)
  if opts.shadow ~= false then
    fs:SetShadowColor(0, 0, 0, 0.6)
    fs:SetShadowOffset(1, -1)
  end
  if opts.text then fs:SetText(opts.text) end
  return fs
end

-- Ancho del texto sin el límite del marco (GetStringWidth se corta al ancho fijado).
function UI.TextWidth(fs)
  if fs.GetUnboundedStringWidth then return fs:GetUnboundedStringWidth() or 0 end
  return fs:GetStringWidth() or 0
end

-- Ajusta el ancho de una cadena a su texto (sin pasar de maxW) con holgura, para que lo que va
-- detrás (la etiqueta JcJ) quede pegado sin que la letra se corte. Devuelve el hueco tras el texto.
function UI.FitWidth(fs, maxW)
  local tw = UI.TextWidth(fs)
  local w = math.min(tw + math.ceil(tw * 0.05) + 2, maxW)
  fs:SetWidth(w)
  return math.max(0, w - tw)
end

function UI.SetTextColor(fs, color)
  fs:SetTextColor(unpackColor(color))
end

-- Formatos -------------------------------------------------------------------

function UI.Int(n)
  n = math.floor((tonumber(n) or 0) + 0.5)
  local s = tostring(math.abs(n))
  local out = s:reverse():gsub("(%d%d%d)", "%1."):reverse()
  if out:sub(1, 1) == "." then out = out:sub(2) end
  return (n < 0 and "-" or "") .. out
end

function UI.Pct(x, decimals)
  x = tonumber(x)
  if not x then return "—" end
  local v = x * 100
  if decimals or v < 1 then return (string.format("%.1f %%", v):gsub("%.", ",", 1)) end
  return string.format("%d %%", math.floor(v + 0.5))
end

function UI.Ago(seconds)
  seconds = tonumber(seconds)
  if not seconds then return "nunca" end
  if seconds < 90 then return "hace un momento" end
  local m = math.floor(seconds / 60 + 0.5)
  if m < 60 then return string.format("hace %d min", m) end
  local h = math.floor(seconds / 3600 + 0.5)
  if h < 36 then return h == 1 and "hace 1 hora" or string.format("hace %d horas", h) end
  local d = math.floor(seconds / 86400 + 0.5)
  return d == 1 and "hace 1 día" or string.format("hace %d días", d)
end

function UI.Minutes(m)
  m = math.floor((tonumber(m) or 0) + 0.5)
  if m < 60 then return string.format("%d min", m) end
  return string.format("%d h %02d min", math.floor(m / 60), m % 60)
end

local function coin(tex, size)
  return string.format("|T%s:%d:%d:2:0|t", tex, size, size)
end

-- Dinero con los iconos del juego; size = alto del icono (0 = el de la letra).
function UI.Money(copper, size)
  copper = tonumber(copper)
  if not copper then return "—" end
  size = size or 0
  local sign = copper < 0 and "-" or ""
  copper = math.abs(math.floor(copper + 0.5))
  local g = math.floor(copper / 10000)
  local s = math.floor((copper % 10000) / 100)
  local c = copper % 100
  local parts = {}
  if g > 0 then parts[#parts + 1] = UI.Int(g) .. coin(T.tex.gold, size) end
  if s > 0 or (g > 0 and c > 0) then parts[#parts + 1] = s .. coin(T.tex.silver, size) end
  if (c > 0 and g < 100) or #parts == 0 then parts[#parts + 1] = c .. coin(T.tex.copper, size) end
  return sign .. table.concat(parts, " ")
end

-- Dinero en un texto de ancho fijo: si no cabe se redondea a plata y luego a oro, nunca se corta. `prefix` va
-- delante («≈ » en un precio estimado).
function UI.SetMoney(fs, copper, size, prefix)
  copper = tonumber(copper)
  if not copper then return fs:SetText(UI.Paint("—", "faint")) end
  local maxW = fs:GetWidth() or 0
  for _, unit in ipairs({ 1, 100, 10000 }) do
    fs:SetText((prefix or "") .. UI.Money(math.floor(copper / unit + 0.5) * unit, size))
    if maxW <= 0 or (fs:GetStringWidth() or 0) <= maxW then return end
  end
end

-- Objetos ---------------------------------------------------------------------

function UI.QualityColor(q)
  q = tonumber(q) or 1
  local c = ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[q]
  if c and c.r then return c.r, c.g, c.b end
  c = T.quality[q] or T.quality[1]
  return c[1], c[2], c[3]
end

function UI.ItemIcon(id)
  id = tonumber(id)
  local icon
  if id then
    if C_Item and C_Item.GetItemIconByID then icon = C_Item.GetItemIconByID(id) end
    if not icon and GetItemIcon then icon = GetItemIcon(id) end
  end
  return icon or T.tex.question
end

function UI.ItemName(id, fallback)
  local name = fallback
  if not name and id and C_Item and C_Item.GetItemNameByID then name = C_Item.GetItemNameByID(id) end
  return ns.SafeStr(name) or (id and ("#" .. id)) or "?"
end

function UI.ItemTooltip(owner, id)
  id = tonumber(id)
  if not id or not GameTooltip then return end
  GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
  if GameTooltip.SetItemByID then
    GameTooltip:SetItemByID(id)
  else
    GameTooltip:SetHyperlink("item:" .. id)
  end
  -- Solo anuncia atajos donde el clic los atiende (filas con itemOf o marcos marcados con itemClicks).
  if owner and owner.itemClicks then UI.AddItemClickHints(GameTooltip, id) end
  GameTooltip:Show()
end

-- Clics sobre objetos ---------------------------------------------------------
-- Todo nace de un clic del jugador: rellena el buscador y lo lanza; no compra, puja ni publica.

local function modified(action, key)
  if IsModifiedClick then
    local ok, v = pcall(IsModifiedClick, action)
    if ok and v ~= nil then return v and true or false end
  end
  return key and key() and true or false
end

local function shiftDown() return modified("CHATLINK", IsShiftKeyDown) end
local function ctrlDown() return modified("DRESSUP", IsControlKeyDown) end

local function itemNameLink(id)
  local name, link
  if C_Item and C_Item.GetItemInfo then name, link = C_Item.GetItemInfo(id) end
  if not name and GetItemInfo then name, link = GetItemInfo(id) end
  if not name and C_Item and C_Item.GetItemNameByID then name = C_Item.GetItemNameByID(id) end
  return ns.SafeStr(name), ns.SafeStr(link)
end

-- Una sola acción pendiente: si el jugador pulsa otro objeto antes de que llegue el nombre, gana el último.
local pending
local function withItem(id, fn)
  local name, link = itemNameLink(id)
  if name and link then return fn(name, link) end
  pending = { id = id, fn = fn }
  ns.On("ITEM_DATA_LOAD_RESULT", "ui-item-click", function(loaded, success)
    if not pending or tonumber(loaded) ~= pending.id then return end
    local p = pending
    pending = nil
    ns.Off("ITEM_DATA_LOAD_RESULT", "ui-item-click")
    if success == false then return ns.Print("no se ha podido cargar el objeto %d.", p.id) end
    local n, l = itemNameLink(p.id)
    if n then ns.Try("ui-item-click", p.fn, n, l or ("item:" .. p.id)) end
  end)
  if C_Item and C_Item.RequestLoadItemDataByID then C_Item.RequestLoadItemDataByID(id) end
  return true
end

local function activeChatBox()
  local get = (ChatFrameUtil and ChatFrameUtil.GetActiveWindow) or ChatEdit_GetActiveWindow
  if not get then return nil end
  local ok, box = pcall(get)
  return ok and box or nil
end

local function chatLocked()
  return C_ChatInfo and C_ChatInfo.InChatMessagingLockdown and C_ChatInfo.InChatMessagingLockdown() or false
end

local function linkInChat(link)
  if chatLocked() then return false end
  local insert = (ChatFrameUtil and ChatFrameUtil.InsertLink) or ChatEdit_InsertLink
  -- Con una caja abierta solo se inserta: abrir el chat otra vez borraría lo que el jugador está escribiendo.
  if activeChatBox() then return insert and insert(link) and true or false end
  local open = (ChatFrameUtil and ChatFrameUtil.OpenChat) or ChatFrame_OpenChat
  if open then open(link) return true end
  return false
end

local function canDressUp(id)
  local check = (C_Item and C_Item.IsDressableItemByID) or IsDressableItem
    or (C_Item and C_Item.IsEquippableItem) or IsEquippableItem
  if not check then return false end
  local ok, v = pcall(check, id)
  return ok and v and true or false
end

local function visible(f)
  return type(f) == "table" and type(f.IsVisible) == "function" and f:IsVisible() and true or false
end

local function searchAuctionator(name)
  local api = type(Auctionator) == "table" and type(Auctionator.API) == "table" and Auctionator.API.v1
  if type(api) ~= "table" or type(api.MultiSearchExact) ~= "function" then return false end
  return pcall(api.MultiSearchExact, ADDON, { name })
end

-- Pestaña Comprar de Blizzard. La API de AuctionHouseFrame no está en disco: cada paso se comprueba.
local function searchBlizzard(name)
  local f = AuctionHouseFrame
  if not visible(f) then return false end
  local bar = f.SearchBar
  if type(bar) ~= "table" or type(bar.StartSearch) ~= "function" then return false end
  if not visible(bar) then
    local mode = AuctionHouseFrameDisplayMode and AuctionHouseFrameDisplayMode.Buy
    if mode and type(f.SetDisplayMode) == "function" then
      pcall(f.SetDisplayMode, f, mode)
    else
      local tab = AuctionHouseFrameBuyTab or f.BuyTab
      if type(tab) == "table" and type(tab.Click) == "function" then pcall(tab.Click, tab) end
    end
    if not visible(bar) then return false end
  end
  if type(bar.SetSearchText) == "function" then
    if not pcall(bar.SetSearchText, bar, name) then return false end
  elseif type(bar.SearchBox) == "table" and type(bar.SearchBox.SetText) == "function" then
    bar.SearchBox:SetText(name)
  else
    return false
  end
  return pcall(bar.StartSearch, bar)
end

local function searchAuctionHouse(name)
  -- Una búsqueda a mano a mitad de un escaneo por navegación mezclaría resultados.
  if ns.IsBusy and ns.IsBusy() then
    return ns.Print("Greender está escaneando; busca «%s» cuando termine.", name)
  end
  local done
  if visible(AuctionatorShoppingFrame) then
    done = searchAuctionator(name) or searchBlizzard(name)
  else
    done = searchBlizzard(name) or searchAuctionator(name)
  end
  if not done then ns.Print("no he podido buscar «%s»; escríbelo en el buscador de la subasta.", name) end
end

-- Devuelve true si el clic queda atendido; false para que siga el clic normal de la fila.
function UI.HandleItemClick(itemID, mouseButton)
  local id = tonumber(itemID)
  if not id then return false end
  local right = mouseButton == "RightButton"
  if shiftDown() then
    if activeChatBox() or not ns.ahOpen then
      withItem(id, function(_, link) linkInChat(link) end)
    else
      withItem(id, function(name) searchAuctionHouse(name) end)
    end
    return true
  end
  if ctrlDown() and not right then
    local dress = DressUpLink or DressUpItemLink
    if not dress or not canDressUp(id) then return false end
    withItem(id, function(_, link) dress(link) end)
    return true
  end
  if right then
    if ns.ahOpen then
      withItem(id, function(name) searchAuctionHouse(name) end)
    else
      ns.Show("subasta", { item = id })
    end
    return true
  end
  return false
end

function UI.ItemClickHints(id)
  local lines = {}
  if ns.ahOpen then
    lines[#lines + 1] = "Clic derecho: buscar en la subasta"
  else
    lines[#lines + 1] = "Clic derecho: ver la gráfica"
  end
  if activeChatBox() or not ns.ahOpen then lines[#lines + 1] = "Mayús+clic: enlazar en el chat" end
  if id and (DressUpLink or DressUpItemLink) and canDressUp(tonumber(id)) then
    lines[#lines + 1] = "Ctrl+clic: probártelo"
  end
  return lines
end

function UI.AddItemClickHints(tooltip, id)
  tooltip = tooltip or GameTooltip
  if not tooltip then return end
  local r, g, b = UI.Color("faint")
  for _, line in ipairs(UI.ItemClickHints(id)) do tooltip:AddLine(line, r, g, b) end
  tooltip:Show()
end

-- Para marcos sueltos (un icono, una celda) que enseñan un objeto fuera de UI.List.
-- Con el atajo atendido no se ejecuta el OnClick que ya tuviera el marco.
function UI.EnableItemClicks(frame, getItemID)
  frame.itemClicks = true
  if frame.RegisterForClicks then frame:RegisterForClicks("LeftButtonUp", "RightButtonUp") end
  local old = frame:GetScript("OnClick")
  frame:SetScript("OnClick", function(self, mouse, down)
    if ns.Try("ui-item-click", UI.HandleItemClick, getItemID(self), mouse) then return end
    if old and mouse ~= "RightButton" then old(self, mouse, down) end
  end)
end

function UI.TextTooltip(owner, title, lines)
  if not GameTooltip then return end
  GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
  GameTooltip:SetText(title, 1, 1, 1)
  for _, line in ipairs(lines or {}) do
    if type(line) == "table" then
      GameTooltip:AddDoubleLine(line[1], line[2], 0.8, 0.8, 0.8, 1, 1, 1)
    else
      GameTooltip:AddLine(line, 0.8, 0.8, 0.8, true)
    end
  end
  GameTooltip:Show()
end

function UI.HideTooltip()
  if GameTooltip then GameTooltip:Hide() end
end

function UI.ClassColorName(name, classFile)
  local c = classFile and RAID_CLASS_COLORS and RAID_CLASS_COLORS[classFile]
  if c and c.colorStr then return "|c" .. c.colorStr .. tostring(name) .. "|r" end
  if c and c.r then
    return string.format("|cff%02x%02x%02x%s|r", math.floor(c.r * 255), math.floor(c.g * 255), math.floor(c.b * 255), tostring(name))
  end
  return tostring(name)
end

-- Botones ---------------------------------------------------------------------

local BUTTON_STYLE = {
  primary = { bg = "accent", hover = "accentHover", border = "accent", text = "onAccent" },
  secondary = { bg = "panel2", hover = "borderStrong", border = "borderStrong", text = "text" },
  ghost = { bg = { 0, 0, 0, 0 }, hover = "panel2", border = nil, text = "muted" },
  danger = { bg = "panel2", hover = "redBg", border = "red", text = "red" },
}

local function paintButton(b)
  local style = BUTTON_STYLE[b.kind] or BUTTON_STYLE.secondary
  if not b.enabled then
    b._bg:SetColorTexture(unpackColor(b.kind == "primary" and "panel2" or style.bg))
    UI.SetBorderColor(b, "border")
    UI.SetTextColor(b.label, "disabled")
    return
  end
  b._bg:SetColorTexture(unpackColor(b.hover and style.hover or style.bg))
  if style.border then UI.SetBorderColor(b, style.border) else UI.SetBorderColor(b, { 0, 0, 0, 0 }) end
  UI.SetTextColor(b.label, b.hover and b.kind == "ghost" and "text" or style.text)
end

function UI.Button(parent, label, kind, width, height, onClick)
  local b = CreateFrame("Button", nil, parent)
  b.kind = kind or "secondary"
  b.enabled = true
  b:SetSize(width or 120, height or 28)
  b._bg = UI.Fill(b, "panel2")
  UI.Border(b, "border")
  local size = (height or 28) >= 40 and T.size.h2 or T.size.body
  b.label = UI.Text(b, { size = size, justify = "CENTER", font = "title", shadow = b.kind ~= "primary" })
  b.label:SetPoint("LEFT", 8, 0)
  b.label:SetPoint("RIGHT", -8, 0)
  b.label:SetText(label or "")
  b.onClick = onClick
  b:SetScript("OnEnter", function(self)
    self.hover = true
    paintButton(self)
    if self.tip then UI.TextTooltip(self, self.tip[1], self.tip[2]) end
  end)
  b:SetScript("OnLeave", function(self)
    self.hover = false
    paintButton(self)
    UI.HideTooltip()
  end)
  b:SetScript("OnClick", function(self)
    if not self.enabled or not self.onClick then return end
    ns.Try("ui-button", self.onClick, self)
  end)
  function b:SetLabel(text) self.label:SetText(text or "") end
  function b:SetKind(k) self.kind = k; paintButton(self) end
  function b:SetActive(on)
    self.enabled = on and true or false
    if self.enabled then self:Enable() else self:Disable() end
    paintButton(self)
  end
  paintButton(b)
  return b
end

-- Enlace de texto (para «Volver», «Ver todas»…)
function UI.Link(parent, label, onClick)
  local b = CreateFrame("Button", nil, parent)
  b.label = UI.Text(b, { size = T.size.body, color = "accent", font = "title" })
  b.label:SetPoint("LEFT")
  b.label:SetText(label)
  b:SetSize(math.max(40, (b.label:GetStringWidth() or 60) + 4), 20)
  b:SetScript("OnEnter", function(self) UI.SetTextColor(self.label, "accentHover") end)
  b:SetScript("OnLeave", function(self) UI.SetTextColor(self.label, "accent") end)
  b:SetScript("OnClick", function(self) ns.Try("ui-link", onClick, self) end)
  function b:SetLabel(text)
    self.label:SetText(text)
    self:SetWidth(math.max(40, (self.label:GetStringWidth() or 60) + 4))
  end
  return b
end

-- Fiabilidad: 1 a 3 puntos redondos; los que tocan en verde y el resto en el color del borde -----

function UI.Dots(parent)
  local f = CreateFrame("Frame", nil, parent)
  f:SetSize(3 * 7 + 2 * 4, 8)
  f.dots = {}
  for i = 1, 3 do
    local d = f:CreateTexture(nil, "ARTWORK")
    d:SetSize(7, 7)
    d:SetPoint("LEFT", (i - 1) * 11, 0)
    d:SetTexture(T.tex.dot)
    f.dots[i] = d
  end
  function f:SetLevel(level)
    local n = type(level) == "number" and level or T.reliability[level] or 0
    for i = 1, 3 do self.dots[i]:SetVertexColor(UI.Color(i <= n and "accent" or "borderStrong")) end
  end
  -- Solo cuando los puntos van sueltos: dentro de una fila, el aviso lo da la fila.
  function f:SetTip(title, line)
    self:EnableMouse(true)
    self:SetScript("OnEnter", function(own) UI.TextTooltip(own, title, { line }) end)
    self:SetScript("OnLeave", UI.HideTooltip)
  end
  f:SetLevel(0)
  return f
end

local ZONE_RELIABILITY = {
  alta = "Fiabilidad alta: ya has farmeado aquí lo bastante y los precios clave son firmes.",
  media = "Fiabilidad media: ya has farmeado aquí, pero algún precio clave tiene pocos datos en la subasta.",
}

function UI.ZoneReliabilityText(z)
  local r = z and z.reliability
  if ZONE_RELIABILITY[r] then return ZONE_RELIABILITY[r] end
  if r == "baja" then
    local corpses = tonumber(z.corpses) or 0
    if corpses > 0 then
      return string.format("Fiabilidad baja: aún llevas pocos bichos saqueados aquí (%s); se mezclan con los datos publicados.", UI.Int(corpses))
    end
    return "Fiabilidad baja: aún no has farmeado aquí; se usan los datos publicados."
  end
  return "Sin datos de botín: no se puede saber cuánto da."
end

-- Nombres de zona y niveles --------------------------------------------------------------

local STOPWORDS = { de = true, del = true, la = true, los = true, las = true }

local function fold(s)
  if ns.Engine and ns.Engine.Fold then
    local ok, out = pcall(ns.Engine.Fold, s)
    if ok and type(out) == "string" then return out end
  end
  return s:lower()
end

local function charCount(s)
  return #(s:gsub("[\128-\191]", ""))
end

function UI.SpotNames(z)
  local name = tostring((type(z) == "table" and z.name) or z or "?")
  local parts = {}
  for p in (name .. " / "):gmatch("(.-) / ") do
    p = p:gsub("^%s+", ""):gsub("%s+$", "")
    if p ~= "" then parts[#parts + 1] = p end
  end
  if #parts == 0 then parts[1] = name end
  return parts
end

-- Título corto de una zona con varios bichos: «Crestafuria · 7 tipos», «Roc / Roc de fuego»,
-- «Lobo gris y 2 más». Un solo bicho sale tal cual.
function UI.SpotTitle(z)
  local parts = UI.SpotNames(z)
  if #parts == 1 then return parts[1] end
  local common
  for word in parts[1]:gmatch("%S+") do
    local key = fold(word)
    if #key >= 4 and not STOPWORDS[key] then
      local inAll = true
      for i = 2, #parts do
        local found = false
        for other in parts[i]:gmatch("%S+") do
          if fold(other) == key then found = true break end
        end
        if not found then inAll = false break end
      end
      if inAll then common = word break end
    end
  end
  if common then
    common = UI.Capitalize(common)
    return string.format("%s · %d tipos", common, #parts)
  end
  if #parts == 2 then
    local both = parts[1] .. " / " .. parts[2]
    if charCount(both) <= 32 then return both end
  end
  return string.format("%s y %d más", parts[1], #parts - 1)
end

function UI.LevelText(z)
  local l = z and z.levels or {}
  local lo, hi = tonumber(l.min or l[1]), tonumber(l.max or l[2])
  if lo and hi and lo ~= hi then return string.format("%d–%d", lo, hi) end
  if lo or hi then return tostring(lo or hi) end
  return "—"
end

-- «(tú 41, -2)»: la diferencia que usa el motor (media de la zona menos tu nivel).
function UI.LevelDiffText(z, level)
  local diff = z and tonumber(z.levelDiff)
  if not diff or not level then return "" end
  if diff == 0 then return string.format("(tú %d)", math.floor(level)) end
  return string.format("(tú %d, %s%d)", math.floor(level), diff > 0 and "+" or "-", math.abs(diff))
end

-- string.upper no conoce las letras de dos bytes del UTF-8.
local UPPER_ACCENTED = { ["á"] = "Á", ["é"] = "É", ["í"] = "Í", ["ó"] = "Ó", ["ú"] = "Ú", ["ñ"] = "Ñ" }

function UI.Capitalize(s)
  s = tostring(s or "")
  local first = s:sub(1, 1)
  if first:match("%l") then return first:upper() .. s:sub(2) end
  local two = UPPER_ACCENTED[s:sub(1, 2)]
  if two then return two .. s:sub(3) end
  return s
end

-- Etiqueta pequeña con borde («JcJ»), con su aviso al pasar el ratón.
function UI.Tag(parent, text, tipTitle, tipLine)
  local f = CreateFrame("Frame", nil, parent)
  f:SetHeight(14)
  UI.Border(f, "borderStrong")
  f.text = UI.Text(f, { size = T.size.tiny, color = "muted", font = "title", justify = "CENTER", text = text })
  f.text:SetPoint("CENTER", 0, 0)
  f:SetWidth(math.max(24, (f.text:GetStringWidth() or 18) + 10))
  if tipTitle then
    f:EnableMouse(true)
    f:SetScript("OnEnter", function(own) UI.TextTooltip(own, tipTitle, { tipLine }) end)
    f:SetScript("OnLeave", UI.HideTooltip)
  end
  return f
end

function UI.ContestedLine(z)
  local factor = tonumber(z and z.contestedFactor) or 1
  if factor < 1 then
    return string.format("Zona disputada en reino JcJ: se descuenta un %s", UI.Pct(1 - factor))
  end
  return "Zona disputada: puede haber jugadores del otro bando."
end

-- Barra plana -------------------------------------------------------------------

function UI.Bar(parent, height)
  local f = CreateFrame("Frame", nil, parent)
  f:SetHeight(height or 6)
  f.bg = UI.Fill(f, "panel2", "BACKGROUND", 0)
  f.fill = f:CreateTexture(nil, "ARTWORK")
  f.fill:SetPoint("TOPLEFT")
  f.fill:SetPoint("BOTTOMLEFT")
  f.fill:SetColorTexture(UI.Color("accent"))
  f.value = 0
  function f:SetValue(v)
    v = math.max(0, math.min(1, tonumber(v) or 0))
    self.value = v
    local w = (self:GetWidth() or 0) * v
    if w < 1 then self.fill:Hide() else self.fill:Show(); self.fill:SetWidth(w) end
  end
  function f:SetColor(color) self.fill:SetColorTexture(unpackColor(color)) end
  f:SetScript("OnSizeChanged", function(self) self:SetValue(self.value) end)
  return f
end

-- Interruptor ---------------------------------------------------------------------

function UI.Switch(parent, onToggle)
  local b = CreateFrame("Button", nil, parent)
  b:SetSize(40, 22)
  b.track = UI.Fill(b, "panel2", "BACKGROUND", 0)
  UI.Border(b, "borderStrong")
  b.knob = b:CreateTexture(nil, "ARTWORK")
  b.knob:SetSize(16, 16)
  b.on = false
  function b:SetOn(on)
    self.on = on and true or false
    self.knob:ClearAllPoints()
    if self.on then
      self.track:SetColorTexture(UI.Color("accent"))
      self.knob:SetColorTexture(UI.Color("onAccent"))
      self.knob:SetPoint("RIGHT", -3, 0)
      UI.SetBorderColor(self, "accent")
    else
      self.track:SetColorTexture(UI.Color("panel2"))
      self.knob:SetColorTexture(UI.Color("muted"))
      self.knob:SetPoint("LEFT", 3, 0)
      UI.SetBorderColor(self, "borderStrong")
    end
  end
  b:SetScript("OnClick", function(self)
    self:SetOn(not self.on)
    if onToggle then ns.Try("ui-switch", onToggle, self.on) end
  end)
  b:SetOn(false)
  return b
end

-- Casilla redonda numerada de la guía ------------------------------------------------

function UI.StepBadge(parent, size)
  local f = CreateFrame("Frame", nil, parent)
  f:SetSize(size, size)
  f.bg = UI.Fill(f, "panel2", "BACKGROUND", 0)
  UI.Border(f, "borderStrong")
  f.num = UI.Text(f, { size = T.size.h1, font = "num", justify = "CENTER" })
  f.num:SetPoint("CENTER", 0, 0)
  f.check = f:CreateTexture(nil, "OVERLAY")
  f.check:SetTexture(T.tex.check)
  f.check:SetSize(size, size)
  f.check:SetPoint("CENTER", 1, 0)
  function f:SetState(n, state)
    self.num:SetText(n)
    if state == "done" then
      self.bg:SetColorTexture(UI.Color("accent"))
      UI.SetBorderColor(self, "accent")
      self.check:Show(); self.num:Hide()
      self.check:SetVertexColor(UI.Color("onAccent"))
    elseif state == "current" then
      self.bg:SetColorTexture(UI.Color("greenBg"))
      UI.SetBorderColor(self, "accent")
      self.check:Hide(); self.num:Show()
      UI.SetTextColor(self.num, "accent")
    else
      self.bg:SetColorTexture(UI.Color("panel2"))
      UI.SetBorderColor(self, "borderStrong")
      self.check:Hide(); self.num:Show()
      UI.SetTextColor(self.num, "muted")
    end
  end
  return f
end

-- Campo de texto ------------------------------------------------------------------------

function UI.EditBox(parent, width, placeholder, onChange, onEnter)
  local e = CreateFrame("EditBox", nil, parent)
  e:SetSize(width, 32)
  e:SetAutoFocus(false)
  if ChatFontNormal then e:SetFontObject(ChatFontNormal) end
  e:SetFont(T.font.body, T.size.body, "")
  e:SetTextColor(UI.Color("text"))
  e:SetTextInsets(10, 10, 0, 0)
  e:SetMaxLetters(60)
  UI.Fill(e, "panel2")
  UI.Border(e, "borderStrong")
  e.placeholder = UI.Text(e, { color = "faint", text = placeholder })
  e.placeholder:SetPoint("LEFT", 10, 0)
  e:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
  e:SetScript("OnEnterPressed", function(self)
    self:ClearFocus()
    if onEnter then ns.Try("ui-edit", onEnter, self:GetText() or "") end
  end)
  e:SetScript("OnEditFocusGained", function(self) UI.SetBorderColor(self, "accent") end)
  e:SetScript("OnEditFocusLost", function(self) UI.SetBorderColor(self, "borderStrong") end)
  e:SetScript("OnTextChanged", function(self, user)
    local text = self:GetText() or ""
    if text == "" then self.placeholder:Show() else self.placeholder:Hide() end
    if onChange then ns.Try("ui-edit", onChange, text, user) end
  end)
  return e
end

-- Desplegable propio (UIDropDownMenu ensucia marcos y cambia entre clientes) -----------

local openPopup

local function closePopup()
  local p = openPopup
  openPopup = nil
  if p then
    p:Hide()
    if p.EnableKeyboard and not (InCombatLockdown and InCombatLockdown()) then p:EnableKeyboard(false) end
  end
end

local function mouseDown()
  return IsMouseButtonDown and (IsMouseButtonDown("LeftButton") or IsMouseButtonDown("RightButton")) or false
end
UI.ClosePopup = closePopup

function UI.Dropdown(parent, width, onSelect)
  local b = UI.Button(parent, "", "secondary", width, 30)
  b.label:ClearAllPoints()
  b.label:SetPoint("LEFT", 10, 0)
  b.label:SetPoint("RIGHT", -24, 0)
  b.label:SetJustifyH("LEFT")
  b.arrow = b:CreateTexture(nil, "ARTWORK")
  b.arrow:SetTexture(T.tex.arrowDown)
  b.arrow:SetTexCoord(0.25, 0.75, 0.25, 0.75)
  b.arrow:SetSize(12, 12)
  b.arrow:SetPoint("RIGHT", -8, 0)
  b.arrow:SetVertexColor(UI.Color("muted"))
  b.options = {}

  local popup = UI.Frame(b, "panel2", "borderStrong")
  popup:SetFrameStrata("FULLSCREEN_DIALOG")
  popup:SetPoint("TOPLEFT", b, "BOTTOMLEFT", 0, -2)
  popup:SetWidth(width)
  popup:Hide()
  popup:EnableMouse(true)
  popup.rows = {}
  b.popup = popup
  -- Un clic fuera la cierra. Solo corre mientras está abierta.
  popup:SetScript("OnUpdate", function(self)
    if mouseDown() and not self:IsMouseOver() and not b:IsMouseOver() then closePopup() end
  end)
  -- Escape cierra solo la lista, no la ventana. El resto de teclas sigue llegando al juego.
  -- En combate no se toca el teclado: Escape cierra la ventana entera y la lista con ella.
  popup:SetScript("OnKeyDown", function(self, key)
    if InCombatLockdown and InCombatLockdown() then return end
    self:SetPropagateKeyboardInput(key ~= "ESCAPE")
    if key == "ESCAPE" then closePopup() end
  end)

  function b:SetValue(value)
    self.value = value
    for _, o in ipairs(self.options) do
      if o.value == value then self:SetLabel(o.label) return end
    end
    self:SetLabel(self.options[1] and "Elige…" or "—")
  end

  function b:SetOptions(options)
    self.options = options or {}
    for i, o in ipairs(self.options) do
      local row = popup.rows[i]
      if not row then
        row = CreateFrame("Button", nil, popup)
        row:SetHeight(26)
        row.hl = UI.Fill(row, "rowHover", "HIGHLIGHT", 0)
        row.text = UI.Text(row, {})
        row.text:SetPoint("LEFT", 10, 0)
        row.text:SetPoint("RIGHT", -10, 0)
        row:SetScript("OnClick", function(r)
          closePopup()
          b:SetValue(r.value)
          if onSelect then ns.Try("ui-dropdown", onSelect, r.value) end
        end)
        popup.rows[i] = row
      end
      row:ClearAllPoints()
      row:SetPoint("TOPLEFT", 1, -1 - (i - 1) * 26)
      row:SetPoint("TOPRIGHT", -1, -1 - (i - 1) * 26)
      row.value = o.value
      row.text:SetText(o.label)
      row:Show()
    end
    for i = #self.options + 1, #popup.rows do popup.rows[i]:Hide() end
    popup:SetHeight(math.max(1, #self.options) * 26 + 2)
    self:SetValue(self.value)
  end

  b.onClick = function()
    if popup:IsShown() then return closePopup() end
    closePopup()
    if #b.options == 0 then return end
    popup:Show()
    openPopup = popup
    if popup.EnableKeyboard and not (InCombatLockdown and InCombatLockdown()) then
      popup:EnableKeyboard(true)
      popup:SetPropagateKeyboardInput(true)
    end
  end
  b:SetScript("OnHide", function() if openPopup == popup then closePopup() end end)
  return b
end

-- Aviso con barra lateral (ámbar = cuidado, rojo = error, verde = bien) -------------------

-- width: ancho con el que se dibuja; hace falta para medir el alto antes de que el
-- marco tenga posición (GetStringHeight de un texto sin ancho da una sola línea).
-- Pone un icono y lo oculta si el cliente no encuentra el archivo (SetTexture devuelve false).
function UI.SetIcon(tex, path)
  local ok = tex:SetTexture(path)
  tex:SetTexCoord(0.08, 0.92, 0.08, 0.92)
  tex:SetShown(ok ~= false)
end

function UI.Notice(parent, width)
  local f = CreateFrame("Frame", nil, parent)
  f.width = width
  f:SetHeight(28)
  f.bg = UI.Fill(f, "amberBg")
  f.bar = f:CreateTexture(nil, "ARTWORK")
  f.bar:SetPoint("TOPLEFT"); f.bar:SetPoint("BOTTOMLEFT"); f.bar:SetWidth(2)
  f.text = UI.Text(f, { wrap = true })
  f.text:SetPoint("LEFT", 12, 0)
  if width then f:SetWidth(width) end
  -- El texto lleva ancho explícito antes de medirlo: con anclas a los lados la altura sale de una línea.
  function f:Set(text, kind)
    local w = self.width or self:GetWidth()
    if w and w > 40 then self.text:SetWidth(w - 22) end
    kind = kind or "amber"
    local neutral = kind == "muted"
    local bgName = kind == "red" and "redBg" or kind == "accent" and "greenBg" or neutral and "panel2" or "amberBg"
    self.bg:SetColorTexture(UI.Color(bgName))
    self.bar:SetColorTexture(UI.Color(neutral and "borderStrong" or kind))
    self.text:SetText(text or "")
    UI.SetTextColor(self.text, (kind == "accent" or neutral) and "text" or kind)
    local h = math.max(28, (self.text:GetStringHeight() or 14) + 14)
    self:SetHeight(h)
    return h
  end
  return f
end

-- Estado vacío: qué falta y un botón que lleva a ello ----------------------------------------

function UI.Empty(parent)
  local f = CreateFrame("Frame", nil, parent)
  f.icon = f:CreateTexture(nil, "ARTWORK")
  f.icon:SetSize(48, 48)
  f.icon:SetPoint("TOP", 0, 0)
  f.iconBg = f:CreateTexture(nil, "BORDER")
  f.iconBg:SetAllPoints(f.icon)
  f.iconBg:SetColorTexture(UI.Color("panel2"))
  f.title = UI.Text(f, { size = T.size.h1, font = "title", justify = "CENTER" })
  f.title:SetPoint("TOP", f.icon, "BOTTOM", 0, -T.pad)
  f.title:SetWidth(440)
  f.text = UI.Text(f, { size = T.size.body, color = "muted", justify = "CENTER", wrap = true })
  f.text:SetPoint("TOP", f.title, "BOTTOM", 0, -T.gap)
  f.text:SetWidth(420)
  f.button = UI.Button(f, "", "primary", 220, 36)
  f.button:SetPoint("TOP", f.text, "BOTTOM", 0, -T.pad - 4)
  function f:Set(opts)
    UI.SetIcon(self.icon, opts.icon or T.tex.logo)
    self.title:SetText(opts.title or "")
    self.text:SetText(opts.text or "")
    if opts.button then
      self.button:SetLabel(opts.button)
      self.button.onClick = opts.onClick
      self.button:Show()
    else
      self.button:Hide()
    end
    self:Show()
  end
  f:Hide()
  return f
end

-- Lista con filas reutilizadas y rueda del ratón ---------------------------------------------
--
-- cfg.columns = { { title, width, align = "LEFT"|"RIGHT"|"CENTER", kind, get = function(row) } }
-- kinds: text (get -> texto, color), two (get -> principal, secundario), item (get -> id, nombre,
-- calidad, cantidad y, si la columna lleva sub = true, línea de debajo), money (get -> cobre, color, prefijo),
-- dots (get -> nivel), bar (get -> 0..1, cobre),
-- check (get -> marcado), badge (get -> salida), trend (get -> texto, color, tendencia: flecha y texto corto; nada si no hay).

local function makeCell(row, col, x, h)
  local cell = { kind = col.kind or "text" }
  local w = col.width
  local align = col.align or "LEFT"
  if cell.kind == "item" then
    cell.icon = row:CreateTexture(nil, "ARTWORK")
    local s = math.min(22, h - 8)
    cell.icon:SetSize(s, s)
    cell.icon:SetPoint("LEFT", x, 0)
    cell.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    cell.text = UI.Text(row, {})
    cell.text:SetWidth(w - s - 10)
    if col.sub then
      -- Segunda línea bajo el nombre (quién lo fabrica…): el nombre conserva todo el ancho de la columna.
      cell.text:SetPoint("BOTTOMLEFT", cell.icon, "RIGHT", 8, 1)
      cell.sub = UI.Text(row, { size = T.size.small, color = "muted" })
      cell.sub:SetPoint("TOPLEFT", cell.icon, "RIGHT", 8, -2)
      cell.sub:SetWidth(w - s - 10)
    else
      cell.text:SetPoint("LEFT", cell.icon, "RIGHT", 8, 0)
    end
  elseif cell.kind == "two" then
    cell.text = UI.Text(row, {})
    cell.text:SetPoint("TOPLEFT", x, -5)
    cell.text:SetWidth(w)
    cell.sub = UI.Text(row, { size = T.size.small, color = "muted" })
    cell.sub:SetPoint("BOTTOMLEFT", x, 5)
    cell.sub:SetWidth(w)
    cell.x, cell.w = x, w
  elseif cell.kind == "dots" then
    cell.dots = UI.Dots(row)
    if align == "CENTER" then
      cell.dots:SetPoint("LEFT", x + (w - cell.dots:GetWidth()) / 2, 0)
    else
      cell.dots:SetPoint("LEFT", x, 0)
    end
  elseif cell.kind == "check" then
    cell.box = UI.Frame(row, "panel2", "borderStrong")
    cell.box:SetSize(w, w)
    cell.box:SetPoint("LEFT", x, 0)
    cell.tick = cell.box:CreateTexture(nil, "OVERLAY")
    cell.tick:SetTexture(T.tex.check)
    cell.tick:SetVertexColor(UI.Color("accent"))
    cell.tick:SetSize(w + 6, w + 6)
    cell.tick:SetPoint("CENTER", 1, 0)
  elseif cell.kind == "bar" then
    cell.bar = UI.Bar(row, 6)
    cell.bar:SetPoint("LEFT", x, 0)
    cell.bar:SetWidth(math.floor(w * 0.42))
    cell.text = UI.Text(row, { font = "num", size = T.size.num, justify = "RIGHT" })
    cell.text:SetPoint("RIGHT", row, "LEFT", x + w, 0)
    cell.text:SetWidth(math.floor(w * 0.58) - 6)
  elseif cell.kind == "badge" then
    cell.text = UI.Text(row, { size = T.size.small, font = "title" })
    cell.text:SetPoint("LEFT", x, 0)
    cell.text:SetWidth(w)
    -- Marca opcional tras la salida: consejo («Vende», «Espera») o flecha de tendencia.
    cell.icon = UI.TrendIcon(row, T.chart.mark)
    cell.mark = UI.Text(row, { size = T.size.small, font = "title" })
    cell.x, cell.w = x, w
  elseif cell.kind == "trend" then
    cell.icon = UI.TrendIcon(row, T.chart.mark)
    cell.icon:SetPoint("LEFT", x, 0)
    cell.text = UI.Text(row, { size = T.size.small, font = "title" })
    cell.text:SetPoint("LEFT", x + T.chart.mark + 4, 0)
    cell.text:SetWidth(math.max(1, w - T.chart.mark - 4))
    cell.x, cell.w = x, w
  else
    local numeric = cell.kind == "money" or cell.kind == "num"
    cell.text = UI.Text(row, { justify = align, font = numeric and "num" or "body", size = numeric and T.size.num or T.size.body })
    cell.text:SetPoint("LEFT", x, 0)
    cell.text:SetWidth(w)
  end
  return cell
end

local function fillCell(cell, col, data)
  local a, b, c, d, e = col.get(data)
  local kind = cell.kind
  if kind == "item" then
    cell.icon:SetTexture(UI.ItemIcon(a))
    local name = UI.ItemName(a, b)
    if d and d > 1 then name = name .. UI.Paint(" ×" .. UI.Int(d), "muted") end
    cell.text:SetText(name)
    cell.text:SetTextColor(UI.QualityColor(c))
    if cell.sub then cell.sub:SetText(e or "") end
  elseif kind == "two" then
    cell.text:SetText(a or "")
    cell.sub:SetText(b or "")
    -- Si el lugar no cabe, se usa la versión corta (solo la zona) en vez de cortarlo.
    if d and UI.TextWidth(cell.sub) > cell.w then cell.sub:SetText(d) end
    if c then
      if not cell.tag then cell.tag = UI.Tag(cell.text:GetParent(), c) end
      cell.tag.text:SetText(c)
      local slack = UI.FitWidth(cell.text, cell.w - cell.tag:GetWidth() - 6)
      cell.tag:ClearAllPoints()
      cell.tag:SetPoint("LEFT", cell.text, "RIGHT", 6 - slack, 0)
      cell.tag:Show()
    else
      cell.text:SetWidth(cell.w)
      if cell.tag then cell.tag:Hide() end
    end
  elseif kind == "money" then
    -- get -> cobre, color, prefijo; si no cabe se redondea (UI.SetMoney) en vez de cortarse.
    UI.SetMoney(cell.text, a, nil, c)
    UI.SetTextColor(cell.text, b or col.color or "text")
  elseif kind == "dots" then
    cell.dots:SetLevel(a)
  elseif kind == "check" then
    cell.tick:SetShown(a and true or false)
    UI.SetBorderColor(cell.box, a and "accent" or "borderStrong")
  elseif kind == "bar" then
    cell.bar:SetValue(a)
    cell.text:SetText(b and UI.Money(b) or "")
  elseif kind == "badge" then
    local ch = T.channel[a] or T.channel["sin salida"]
    cell.text:SetText(a and ch.label or "")
    UI.SetTextColor(cell.text, ch.color)
    local word, color, trend = b, c, d
    local used = math.ceil(a and (cell.text:GetStringWidth() or 0) or 0)
    cell.text:SetWidth(math.max(1, (word or trend) and math.min(cell.w, used + 2) or cell.w))
    cell.icon:ClearAllPoints()
    cell.icon:SetPoint("LEFT", cell.x + used + 6, 0)
    cell.icon:SetTrend(not word and trend or nil)
    cell.mark:ClearAllPoints()
    cell.mark:SetPoint("LEFT", cell.x + used + 6, 0)
    cell.mark:SetWidth(math.max(1, cell.w - used - 6))
    cell.mark:SetText(word or "")
    UI.SetTextColor(cell.mark, color or "muted")
  elseif kind == "trend" then
    cell.icon:SetTrend(c)
    cell.text:ClearAllPoints()
    cell.text:SetPoint("LEFT", cell.x + (c and (T.chart.mark + 4) or 0), 0)
    cell.text:SetText(a or "")
    UI.SetTextColor(cell.text, b or "muted")
  else
    cell.text:SetText(a == nil and "" or tostring(a))
    UI.SetTextColor(cell.text, b or col.color or "text")
  end
end

function UI.List(parent, cfg)
  local list = CreateFrame("Frame", nil, parent)
  list.cfg = cfg
  list.rowH = cfg.rowH or T.row.h
  list.data = {}
  list.offset = 0
  list.rows = {}

  local header = CreateFrame("Frame", nil, list)
  header:SetPoint("TOPLEFT")
  header:SetPoint("TOPRIGHT")
  header:SetHeight(cfg.noHeader and 0.001 or T.row.header)
  local x = T.gap
  for _, col in ipairs(cfg.columns) do
    if not cfg.noHeader then
      local h = UI.Text(header, { size = T.size.small, color = "muted", justify = col.align or "LEFT" })
      h:SetPoint("LEFT", x, 0)
      h:SetWidth(col.width)
      h:SetText(col.title or "")
    end
    col.x = x
    x = x + col.width + T.gap
  end
  if not cfg.noHeader then
    local line = header:CreateTexture(nil, "ARTWORK")
    line:SetPoint("BOTTOMLEFT"); line:SetPoint("BOTTOMRIGHT"); line:SetHeight(1)
    line:SetColorTexture(UI.Color("border"))
  end
  list.header = header

  local body = CreateFrame("Frame", nil, list)
  body:SetPoint("TOPLEFT", header, "BOTTOMLEFT", 0, 0)
  body:SetPoint("BOTTOMRIGHT")
  body:EnableMouseWheel(true)
  list.body = body

  local thumb = body:CreateTexture(nil, "OVERLAY")
  thumb:SetWidth(3)
  thumb:SetColorTexture(UI.Color("borderStrong"))
  thumb:Hide()

  local function visibleCount()
    local h = body:GetHeight() or 0
    return math.max(1, math.floor(h / list.rowH))
  end

  local function getRow(i)
    local row = list.rows[i]
    if row then return row end
    row = CreateFrame("Button", nil, body)
    row:SetHeight(list.rowH)
    row:SetPoint("TOPLEFT", 0, -(i - 1) * list.rowH)
    row:SetPoint("TOPRIGHT", -6, -(i - 1) * list.rowH)
    row.alt = UI.Fill(row, "rowAlt", "BACKGROUND", 0)
    row.hl = UI.Fill(row, "rowHover", "BACKGROUND", 1)
    row.hl:Hide()
    row.sel = row:CreateTexture(nil, "ARTWORK")
    row.sel:SetPoint("TOPLEFT"); row.sel:SetPoint("BOTTOMLEFT"); row.sel:SetWidth(2)
    row.sel:SetColorTexture(UI.Color("accent"))
    row.sel:Hide()
    row.cells = {}
    for c, col in ipairs(cfg.columns) do row.cells[c] = makeCell(row, col, col.x, list.rowH) end
    row:SetScript("OnEnter", function(self)
      self.hl:Show()
      if cfg.onEnter and self.data then ns.Try("ui-list-enter", cfg.onEnter, self, self.data) end
    end)
    row:SetScript("OnLeave", function(self)
      if not self.selected then self.hl:Hide() end
      UI.HideTooltip()
    end)
    if cfg.itemOf then
      row.itemClicks = true
      row:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    end
    row:SetScript("OnClick", function(self, mouse)
      if not self.data then return end
      if cfg.itemOf then
        local id = ns.Try("ui-list-item", cfg.itemOf, self.data)
        if ns.Try("ui-item-click", UI.HandleItemClick, id, mouse) then return end
        -- Sin atajo, el derecho sobre algo que no es un objeto no hace nada (no repite el clic izquierdo).
        if mouse == "RightButton" then return end
      end
      if cfg.onClick then ns.Try("ui-list-click", cfg.onClick, self.data, self) end
    end)
    list.rows[i] = row
    return row
  end

  function list:Render()
    local n = visibleCount()
    local total = #self.data
    self.offset = math.max(0, math.min(self.offset, total - n))
    for i = 1, n do
      local data = self.data[self.offset + i]
      local row = getRow(i)
      if data then
        row.data = data
        row.alt:SetShown((self.offset + i) % 2 == 0)
        row.selected = cfg.isSelected and cfg.isSelected(data) or false
        row.sel:SetShown(row.selected or (cfg.isMarked and cfg.isMarked(data, self.offset + i)) or false)
        row.hl:SetShown(row.selected)
        row:SetAlpha(cfg.isDimmed and cfg.isDimmed(data) and 0.55 or 1)
        for c, col in ipairs(cfg.columns) do fillCell(row.cells[c], col, data) end
        row:Show()
      else
        row.data = nil
        row:Hide()
      end
    end
    for i = n + 1, #self.rows do self.rows[i]:Hide() end
    if total > n then
      local h = body:GetHeight() or 0
      local th = math.max(16, h * n / total)
      thumb:SetHeight(th)
      thumb:ClearAllPoints()
      thumb:SetPoint("TOPRIGHT", body, "TOPRIGHT", 0, -((h - th) * self.offset / math.max(1, total - n)))
      thumb:Show()
    else
      thumb:Hide()
    end
  end

  function list:SetData(data)
    self.data = data or {}
    self.offset = 0
    self:Render()
  end

  body:SetScript("OnMouseWheel", function(_, delta)
    list.offset = list.offset - delta * 3
    list:Render()
  end)
  body:SetScript("OnSizeChanged", function() list:Render() end)
  return list
end
