local ADDON, ns = ...
local UI = ns.UI

-- Cada comando abre la sección donde se ve lo que hace; el chat queda para una línea como mucho.

local function section(id)
  return function() ns.Show(id) end
end

ns.Command("ganar", "todas las formas de ganar oro hoy", section("ganar"))
ns.Command("hoy", "qué farmear hoy", section("hoy"))
ns.Command("bolsas", "qué hacer con lo que llevas", section("bolsas"))
ns.Command("vender", "poner en la subasta lo que llevas", section("vender"))
ns.Command("materiales", "vender materiales de desencantamiento", function()
  if UI.OpenSellMaterials then UI.OpenSellMaterials() else ns.Show("vender", { materials = true }) end
end)
ns.Command("desencantar", "comprar equipo verde para desencantar", function()
  ns.Show("ganar", { view = "disenchant" })
end)
ns.Command("subasta", "escaneo y buscador de precios", section("subasta"))
ns.Command("guia", "primeros pasos", section("guia"))
ns.Command("ayuda", "primeros pasos y atajos", function()
  ns.Show("guia")
  ns.Print("en cualquier objeto de Greender: clic derecho, buscarlo en la subasta; Mayús+clic, enlazarlo en el chat.")
end)
ns.Command("ajustes", "ajustes y comprobación", section("ajustes"))
ns.Command("estado", "último escaneo", section("subasta"))

ns.Command("precio", "busca el precio de un objeto", function(_, raw)
  local text = raw and raw:gsub("^%s+", ""):gsub("%s+$", "") or ""
  ns.Show("subasta", text ~= "" and { search = text } or nil)
end)

local function scanCommand(start)
  return function()
    if not ns.ahOpen then
      ns.Print("ve a la casa de subastas y habla con el subastador; luego pulsa Escanear.")
      return ns.Show("subasta")
    end
    ns.Show("subasta")
    start()
  end
end

ns.Command("escanear", "escaneo completo si está disponible; si no, el rápido", scanCommand(function()
  -- Con un completo reciente no escanea: Subasta enseña «Precios al día» y cuándo se podrá repetir.
  if ns.FreshFullScan() then return ns.Print("precios al día. " .. (UI.ScanState().caption or "")) end
  ns.StartBest()
end))
ns.Command("rapido", "escaneo rápido y vigilados", scanCommand(function() ns.StartBrowse(true) end))
ns.Command("vigilados", "solo los objetos vigilados", scanCommand(function() ns.StartDeep() end))
