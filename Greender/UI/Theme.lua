local ADDON, ns = ...

-- Todas las medidas, colores y fuentes de la interfaz viven aquí: el visor que
-- dibuja la ventana a imagen y cualquier retoque de diseño tocan solo este archivo.

local UI = {}
ns.UI = UI

local T = {
  window = { w = 880, h = 580 },
  nav = { w = 184, itemH = 40, icon = 20 },
  header = { h = 56, logo = 32 },
  pad = 16,
  gap = 8,
  row = { h = 28, tall = 36, header = 24 },
  radius = 0,
  minimap = { size = 31, radius = 10, defaultAngle = 200 },
  scale = { min = 0.7, max = 1.3, step = 0.1 },

  font = {
    title = "Fonts\\FRIZQT__.TTF",
    body = "Fonts\\FRIZQT__.TTF",
    num = "Fonts\\ARIALN.TTF",
  },
  size = {
    hero = 24, big = 30, h1 = 18, h2 = 15, step = 16, body = 13, small = 11, num = 14, tiny = 10,
  },

  color = {
    bg = { 0.06, 0.08, 0.07, 1 },
    panel = { 0.085, 0.11, 0.095, 1 },
    panel2 = { 0.11, 0.14, 0.12, 1 },
    nav = { 0.05, 0.065, 0.058, 1 },
    border = { 0.17, 0.21, 0.19, 1 },
    borderStrong = { 0.24, 0.30, 0.27, 1 },
    rowAlt = { 1, 1, 1, 0.025 },
    rowHover = { 0.31, 0.765, 0.435, 0.10 },
    rowActive = { 0.31, 0.765, 0.435, 0.16 },
    accent = { 0.31, 0.765, 0.435, 1 },
    accentHover = { 0.38, 0.84, 0.51, 1 },
    accentDim = { 0.31, 0.765, 0.435, 0.35 },
    onAccent = { 0.03, 0.06, 0.04, 1 },
    amber = { 0.96, 0.72, 0.28, 1 },
    amberBg = { 0.96, 0.72, 0.28, 0.08 },
    red = { 0.92, 0.34, 0.30, 1 },
    redBg = { 0.92, 0.34, 0.30, 0.08 },
    greenBg = { 0.31, 0.765, 0.435, 0.08 },
    text = { 0.92, 0.94, 0.92, 1 },
    muted = { 0.58, 0.63, 0.60, 1 },
    faint = { 0.40, 0.45, 0.42, 1 },
    disabled = { 0.30, 0.34, 0.32, 1 },
    purple = { 0.70, 0.52, 0.95, 1 },
  },

  -- Colores de calidad por si el cliente no expone ITEM_QUALITY_COLORS.
  quality = {
    [0] = { 0.62, 0.62, 0.62 }, [1] = { 1, 1, 1 }, [2] = { 0.12, 1, 0 }, [3] = { 0, 0.44, 0.87 },
    [4] = { 0.64, 0.21, 0.93 }, [5] = { 1, 0.5, 0 }, [6] = { 0.9, 0.8, 0.5 }, [7] = { 0, 0.8, 1 },
  },

  tex = {
    white = "Interface\\Buttons\\WHITE8X8",
    logo = "Interface\\AddOns\\Greender\\Media\\logo",
    dot = "Interface\\AddOns\\Greender\\Media\\dot",
    question = "Interface\\Icons\\INV_Misc_QuestionMark",
    check = "Interface\\Buttons\\UI-CheckBox-Check",
    arrowDown = "Interface\\Buttons\\UI-ScrollBar-ScrollDownButton-Up",
    gold = "Interface\\MoneyFrame\\UI-GoldIcon",
    silver = "Interface\\MoneyFrame\\UI-SilverIcon",
    copper = "Interface\\MoneyFrame\\UI-CopperIcon",
    mmBorder = "Interface\\Minimap\\MiniMap-TrackingBorder",
    mmBackground = "Interface\\Minimap\\UI-Minimap-Background",
    mmHighlight = "Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight",
  },

  -- Solo iconos que ya usa algún addon instalado en Forever (Leatrix Plus, Details, QuestieTrace, Attune).
  icon = {
    ganar = "Interface\\Icons\\INV_Misc_Coin_01",
    hoy = "Interface\\Icons\\INV_Misc_Map_01",
    bolsas = "Interface\\Icons\\INV_Misc_Bag_07",
    vender = "Interface\\Icons\\INV_Misc_Note_02",
    subasta = "Interface\\Icons\\INV_Ore_Gold_01",
    suaper = "Interface\\Icons\\INV_Crate_01",
    fabricar = "Interface\\Icons\\Trade_Tailoring",
    sesion = "Interface\\Icons\\INV_Misc_PocketWatch_01",
    guia = "Interface\\Icons\\INV_Misc_Book_09",
    ajustes = "Interface\\Icons\\INV_Misc_Gear_01",
  },

  channel = {
    subasta = { label = "Subasta", color = "accent" },
    mercader = { label = "Mercader", color = "muted" },
    desencantar = { label = "Desencantar", color = "purple" },
    ["sin salida"] = { label = "Sin salida", color = "faint" },
  },
  reliability = { alta = 3, media = 2, baja = 1 },

  -- Gráfica de precios: eje de precios a la izquierda, días abajo.
  chart = {
    axisW = 72, bottom = 18, top = 14, right = 12,
    line = 2, dot = 7, dotNow = 11, median = 1, mark = 12,
    line_c = { 0.31, 0.765, 0.435, 1 },
    aux = { 0.58, 0.63, 0.60, 1 },
    grid = { 1, 1, 1, 0.07 },
    medianC = { 0.96, 0.72, 0.28, 0.55 },
    hover = { 1, 1, 1, 0.18 },
    today = { 0.31, 0.765, 0.435, 0.07 },
  },
  -- Se lee como vendedor: caro y subiendo es buena noticia; barato y bajando, mala.
  trend = {
    up = { label = "Subiendo", short = "sube", color = "accent" },
    down = { label = "Bajando", short = "baja", color = "red" },
    flat = { label = "Estable", short = "estable", color = "muted" },
  },
  level = {
    cheap = { label = "Barato", short = "barato", color = "amber" },
    normal = { label = "Normal", short = "normal", color = "muted" },
    expensive = { label = "Caro", short = "caro", color = "accent" },
  },
}

UI.T = T

function UI.Color(name)
  local c = T.color[name] or T.color.text
  return c[1], c[2], c[3], c[4] or 1
end

function UI.Hex(name)
  local r, g, b = UI.Color(name)
  return string.format("ff%02x%02x%02x", math.floor(r * 255 + 0.5), math.floor(g * 255 + 0.5), math.floor(b * 255 + 0.5))
end

function UI.Paint(text, name)
  return "|c" .. UI.Hex(name) .. tostring(text) .. "|r"
end
