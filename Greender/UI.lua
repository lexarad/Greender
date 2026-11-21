local ADDON, ns = ...

-- Panel junto a la subasta: dos botones y una barra de progreso. No toca la
-- ventana de la subasta ni los botones de Blizzard ni de otros addons.

local panel

local function button(parent, text, width, onClick)
  local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
  b:SetSize(width, 24)
  b:SetText(text)
  b:SetScript("OnClick", function() ns.Try("ui-click", onClick) end)
  return b
end

local function buildPanel()
  panel = CreateFrame("Frame", "GreenderAuctionPanel", UIParent, "BackdropTemplate")
  panel:SetSize(220, 132)
  panel:SetFrameStrata("HIGH")
  if panel.SetBackdrop then
    panel:SetBackdrop({
      bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
      edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
      edgeSize = 14, insets = { left = 3, right = 3, top = 3, bottom = 3 },
    })
    panel:SetBackdropColor(0.05, 0.08, 0.06, 0.92)
  end

  local title = panel:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  title:SetPoint("TOP", 0, -10)
  title:SetText("|cff4fc36fGreender|r")

  panel.full = button(panel, "Escanear todo", 196, function() ns.StartBest() end)
  panel.full:SetPoint("TOP", 0, -30)
  panel.quick = button(panel, "Rápido + vigilados", 196, function() ns.StartBrowse(true) end)
  panel.quick:SetPoint("TOP", panel.full, "BOTTOM", 0, -4)

  local bar = CreateFrame("StatusBar", nil, panel)
  bar:SetSize(196, 10)
  bar:SetPoint("TOP", panel.quick, "BOTTOM", 0, -8)
  bar:SetStatusBarTexture("Interface\\TargetingFrame\\UI-StatusBar")
  bar:SetStatusBarColor(0.31, 0.76, 0.44)
  bar:SetMinMaxValues(0, 1)
  bar:SetValue(0)
  local bg = bar:CreateTexture(nil, "BACKGROUND")
  bg:SetAllPoints()
  bg:SetColorTexture(0, 0, 0, 0.5)
  panel.bar = bar

  local text = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  text:SetPoint("TOP", bar, "BOTTOM", 0, -5)
  text:SetWidth(200)
  text:SetJustifyH("CENTER")
  panel.text = text
end

local function idleText()
  local wait = ns.ReplicateWait()
  if not ns.HasAPI("C_AuctionHouse.ReplicateItems") then return "Solo escaneo rápido en este cliente." end
  if wait > 0 then return string.format("Escaneo completo en %d min.", math.ceil(wait / 60)) end
  return "Listo para escanear."
end

function ns.UIStatus(message, fraction)
  if not panel then return end
  panel.text:SetText(message or "")
  if fraction then panel.bar:SetValue(fraction) end
end

local idleTicking = false

local function refreshIdle()
  if not panel or not panel:IsShown() or ns.IsBusy() then return end
  panel.text:SetText(idleText())
  if idleTicking then return end
  idleTicking = true
  ns.After(30, "ui-idle", function()
    idleTicking = false
    refreshIdle()
  end)
end

function ns.UIOnAuctionShow()
  if not panel then buildPanel() end
  panel:ClearAllPoints()
  if AuctionHouseFrame then
    panel:SetPoint("TOPLEFT", AuctionHouseFrame, "TOPRIGHT", 6, -24)
  else
    panel:SetPoint("CENTER", UIParent, "CENTER", 300, 100)
  end
  panel.bar:SetValue(0)
  panel:Show()
  refreshIdle()
end

ns.On("AUCTION_HOUSE_CLOSED", "ui", function()
  if panel then panel:Hide() end
end)

-- Indicador de sesión de farmeo ---------------------------------------------

local tracker

local function buildTracker()
  tracker = CreateFrame("Frame", "GreenderSessionTracker", UIParent)
  tracker:SetSize(230, 20)
  tracker:SetPoint("TOP", UIParent, "TOP", 0, -120)
  tracker:SetMovable(true)
  tracker:EnableMouse(true)
  tracker:RegisterForDrag("LeftButton")
  tracker:SetScript("OnDragStart", tracker.StartMoving)
  tracker:SetScript("OnDragStop", tracker.StopMovingOrSizing)
  tracker:SetClampedToScreen(true)
  tracker.text = tracker:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  tracker.text:SetAllPoints()
end

local ticking = false

local function updateTracker()
  local s = GreenderDB and GreenderDB.activeSession
  if not s then
    if tracker then tracker:Hide() end
    return
  end
  if not tracker then buildTracker() end
  local minutes = math.floor((time() - s.start) / 60)
  local kills = math.max(s.killCounts.died or 0, s.killCounts.xp, s.killCounts.loot)
  tracker.text:SetText(string.format("|cff4fc36fGreender|r · %d min · %d muertes · %s", minutes, kills, ns.Money(s.lootMoney)))
  tracker:Show()
  if not ticking then
    ticking = true
    ns.After(5, "ui-tracker", function()
      ticking = false
      updateTracker()
    end)
  end
end

function ns.UISession()
  updateTracker()
end

ns.On("PLAYER_ENTERING_WORLD", "ui", function()
  ns.After(1, "ui-tracker", updateTracker)
end)
