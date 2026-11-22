local ADDON, ns = ...
local UI = ns.UI

-- Línea «Greender  6 p 20 c · barato (-22 %) · bajando» en la descripción de cada objeto del juego.
-- La descripción se repinta muchas veces por segundo sobre las bolsas: el texto se guarda un rato por objeto.

local CACHE_SECONDS = 20
local cache = {}

local function now()
  return (GetTime and GetTime()) or time()
end

function UI.TooltipEnabled()
  return not UI.DB().tooltipOff
end

function UI.SetTooltipEnabled(on)
  UI.DB().tooltipOff = not on or nil
  cache = {}
end

function UI.TooltipLine(id)
  id = tonumber(id)
  if not id or id <= 0 then return nil end
  local hit = cache[id]
  local t = now()
  if hit and t - hit.t < CACHE_SECONDS then return hit.text or nil end
  local price = UI.E("Price", id)
  local min = type(price) == "table" and tonumber(price.min) or nil
  local summary = UI.TrendSummary(UI.E("Trend", id))
  local text
  if min or summary then
    text = (min and UI.Money(min) or UI.Paint("sin precio hoy", "faint")) .. (summary and (UI.Paint(" · ", "faint") .. summary) or "")
  end
  cache[id] = { t = t, text = text or false }
  return text
end

local function idFrom(tooltip, data)
  local id = type(data) == "table" and tonumber(data.id)
  if id then return id end
  if tooltip.GetItem then
    local ok, _, link = pcall(tooltip.GetItem, tooltip)
    if ok and type(link) == "string" then return tonumber(link:match("item:(%d+)")) end
  end
  return nil
end

local function add(tooltip, data)
  if tooltip ~= GameTooltip and tooltip ~= ItemRefTooltip then return end
  if tooltip.IsForbidden and tooltip:IsForbidden() then return end
  if not UI.TooltipEnabled() then return end
  local text = UI.TooltipLine(idFrom(tooltip, data))
  if not text then return end
  tooltip:AddDoubleLine("Greender", text, 0.31, 0.765, 0.435, 1, 1, 1)
  tooltip:Show()
end

local function onItem(tooltip, data)
  local ok, err = pcall(add, tooltip, data)
  if not ok and ns.RecordError then ns.RecordError("ui-tooltip", err) end
end

-- Como Auctionator y Questie: el procesador de descripciones del cliente moderno y, si no está, el guion clásico.
local function hook()
  if TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall and Enum and Enum.TooltipDataType
    and Enum.TooltipDataType.Item then
    TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, onItem)
    return "processor"
  end
  local n = 0
  for _, tip in ipairs({ GameTooltip or false, ItemRefTooltip or false }) do
    if tip and tip.HookScript and (not tip.HasScript or tip:HasScript("OnTooltipSetItem")) then
      tip:HookScript("OnTooltipSetItem", onItem)
      n = n + 1
    end
  end
  return n > 0 and "script" or nil
end

local ok, how = pcall(hook)
UI.tooltipHook = ok and how or nil
if not ok and ns.RecordError then ns.RecordError("ui-tooltip-hook", how) end
