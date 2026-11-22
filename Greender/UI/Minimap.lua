local ADDON, ns = ...
local UI = ns.UI
local T = UI.T

local button

-- Minimapas cuadrados de otros addons: en las esquinas «SQUARE» el botón sigue el borde.
local QUADS = {
  ROUND = { true, true, true, true },
  SQUARE = { false, false, false, false },
  ["CORNER-TOPLEFT"] = { false, false, false, true },
  ["CORNER-TOPRIGHT"] = { false, false, true, false },
  ["CORNER-BOTTOMLEFT"] = { false, true, false, false },
  ["CORNER-BOTTOMRIGHT"] = { true, false, false, false },
  ["SIDE-LEFT"] = { false, true, false, true },
  ["SIDE-RIGHT"] = { true, false, true, false },
  ["SIDE-TOP"] = { false, false, true, true },
  ["SIDE-BOTTOM"] = { true, true, false, false },
  ["TRICORNER-TOPLEFT"] = { false, true, true, true },
  ["TRICORNER-TOPRIGHT"] = { true, false, true, true },
  ["TRICORNER-BOTTOMLEFT"] = { true, true, false, true },
  ["TRICORNER-BOTTOMRIGHT"] = { true, true, true, false },
}

local function place()
  if not button or not Minimap then return end
  local angle = math.rad(tonumber(UI.DB().minimap.angle) or T.minimap.defaultAngle)
  local x, y = math.cos(angle), math.sin(angle)
  local q = 1
  if x < 0 then q = q + 1 end
  if y > 0 then q = q + 2 end
  local shape = GetMinimapShape and GetMinimapShape() or "ROUND"
  local quads = QUADS[shape] or QUADS.ROUND
  local w = (Minimap:GetWidth() or 140) / 2 + T.minimap.radius
  local h = (Minimap:GetHeight() or 140) / 2 + T.minimap.radius
  if quads[q] then
    x, y = x * w, y * h
  else
    local dw, dh = math.sqrt(2 * w * w) - T.minimap.radius, math.sqrt(2 * h * h) - T.minimap.radius
    x = math.max(-w, math.min(x * dw, w))
    y = math.max(-h, math.min(y * dh, h))
  end
  button:ClearAllPoints()
  button:SetPoint("CENTER", Minimap, "CENTER", x, y)
end

local function dragUpdate()
  local mx, my = Minimap:GetCenter()
  local px, py = GetCursorPosition()
  local scale = Minimap:GetEffectiveScale()
  px, py = px / scale, py / scale
  local deg = math.deg(math.atan2(py - my, px - mx)) % 360
  UI.DB().minimap.angle = math.floor(deg + 0.5)
  place()
end

local function tooltip(owner)
  UI.TextTooltip(owner, "Greender", {
    { "Clic", "abrir o cerrar" },
    { "Clic derecho", "ajustes" },
    { "Arrastrar", "mover el botón" },
  })
end

local function onClick(_, mouse)
  if mouse == "RightButton" then UI.Show("ajustes") else UI.Toggle() end
end

local function build()
  if button or not Minimap then return end
  local size = T.minimap.size
  button = CreateFrame("Button", "GreenderMinimapButton", Minimap)
  button:SetSize(size, size)
  button:SetFrameStrata("MEDIUM")
  button:SetFrameLevel(8)
  button:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  button:RegisterForDrag("LeftButton")
  button:SetHighlightTexture(T.tex.mmHighlight)

  local overlay = button:CreateTexture(nil, "OVERLAY")
  overlay:SetSize(53, 53)
  overlay:SetTexture(T.tex.mmBorder)
  overlay:SetPoint("TOPLEFT")
  local bg = button:CreateTexture(nil, "BACKGROUND")
  bg:SetSize(20, 20)
  bg:SetTexture(T.tex.mmBackground)
  bg:SetPoint("TOPLEFT", 7, -5)
  local icon = button:CreateTexture(nil, "ARTWORK")
  icon:SetSize(17, 17)
  icon:SetTexture(T.tex.logo)
  icon:SetPoint("TOPLEFT", 7, -6)
  button.icon = icon

  button:SetScript("OnClick", function(self, mouse) ns.Try("ui-minimap", onClick, self, mouse) end)
  button:SetScript("OnEnter", function(self) ns.Try("ui-minimap", tooltip, self) end)
  button:SetScript("OnLeave", UI.HideTooltip)
  button:SetScript("OnDragStart", function(self)
    self:LockHighlight()
    self:SetScript("OnUpdate", function() ns.Try("ui-minimap-drag", dragUpdate) end)
  end)
  button:SetScript("OnDragStop", function(self)
    self:SetScript("OnUpdate", nil)
    self:UnlockHighlight()
  end)
end

function UI.UpdateMinimap()
  if UI.DB().minimap.hide then
    if button then button:Hide() end
    return
  end
  build()
  if not button then return end
  place()
  button:Show()
end

ns.On("PLAYER_LOGIN", "ui-minimap", function() ns.Try("ui-minimap", UI.UpdateMinimap) end)

-- Compartimento de addons del cliente moderno (el .toc apunta a estas globales).
function Greender_OnAddonCompartmentClick(_, mouse)
  ns.Try("ui-compartment", onClick, nil, mouse)
end

function Greender_OnAddonCompartmentEnter(_, menuButton)
  ns.Try("ui-compartment", tooltip, menuButton or UIParent)
end

function Greender_OnAddonCompartmentLeave()
  UI.HideTooltip()
end
