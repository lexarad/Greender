local ADDON, ns = ...

ns.VERSION = "0.8.0"
ns.DB_VERSION = 1
ns.MAX_ERRORS = 50
ns.MAX_LOG = 200
ns.MAX_SCANS = 3

local PREFIX = "|cff4fc36fGreender|r: "

-- Forever hereda los "valores secretos" del cliente moderno: no se comparan ni
-- se usan como clave sin comprobar antes que el cliente permite leerlos.
function ns.CanInspect(value)
  if issecretvalue then
    local ok, secret = pcall(issecretvalue, value)
    if not ok or secret then return false end
  end
  if canaccessvalue then
    local ok, accessible = pcall(canaccessvalue, value)
    if not ok or accessible == false then return false end
  end
  return true
end

function ns.SafeNum(value)
  if value == nil or not ns.CanInspect(value) then return nil end
  return tonumber(value)
end

function ns.SafeStr(value)
  if value == nil or not ns.CanInspect(value) then return nil end
  if type(value) == "string" then return value end
  local ok, text = pcall(tostring, value)
  if ok and type(text) == "string" then return text end
  return nil
end

function ns.Print(fmt, ...)
  local msg = select("#", ...) > 0 and string.format(fmt, ...) or fmt
  DEFAULT_CHAT_FRAME:AddMessage(PREFIX .. msg)
end

function ns.Now()
  return time()
end

local function appendCapped(list, entry, cap)
  list[#list + 1] = entry
  while #list > cap do table.remove(list, 1) end
end

function ns.Log(fmt, ...)
  if not GreenderDB then return end
  local msg = select("#", ...) > 0 and string.format(fmt, ...) or fmt
  appendCapped(GreenderDB.log, date("%Y-%m-%d %H:%M:%S") .. " " .. msg, ns.MAX_LOG)
  GreenderDB.meta.lastWrite = time()
end

local errorsThisSession = 0

function ns.RecordError(where, msg, stack)
  if not GreenderDB then return end
  appendCapped(GreenderDB.errors, {
    time = time(),
    where = where,
    msg = tostring(msg),
    stack = stack,
    version = ns.VERSION,
  }, ns.MAX_ERRORS)
  errorsThisSession = errorsThisSession + 1
  if errorsThisSession <= 3 then
    ns.Print("error en %s: %s (detalles en Ajustes, «Comprobar el addon»)", where, tostring(msg))
  end
end

-- Todo el código del addon entra por aquí: un error nunca rompe el juego y
-- queda en GreenderDB.errors con su traza.
function ns.Try(where, fn, ...)
  local args = { n = select("#", ...), ... }
  local stack
  local ok, result = xpcall(function()
    return fn(unpack(args, 1, args.n))
  end, function(err)
    stack = debugstack and debugstack(2) or ""
    return err
  end)
  if not ok then
    ns.RecordError(where, result, stack)
    return nil
  end
  return result
end

function ns.After(seconds, where, fn)
  C_Timer.After(seconds, function() ns.Try(where, fn) end)
end

-- Eventos: un único frame, varios oyentes por evento.
local eventFrame = CreateFrame("Frame")
local handlers = {}

function ns.On(event, key, fn)
  if not handlers[event] then
    handlers[event] = {}
    local ok = pcall(eventFrame.RegisterEvent, eventFrame, event)
    if not ok then
      handlers[event] = nil
      return false
    end
  end
  handlers[event][key] = fn
  return true
end

function ns.Off(event, key)
  local list = handlers[event]
  if not list then return end
  list[key] = nil
  if next(list) == nil then
    handlers[event] = nil
    pcall(eventFrame.UnregisterEvent, eventFrame, event)
  end
end

-- Avisos internos entre módulos (escaneo, sesión, subasta) para que la interfaz
-- se entere sin que el resto del addon dependa de ella.
local listeners = {}

function ns.Listen(topic, key, fn)
  listeners[topic] = listeners[topic] or {}
  listeners[topic][key] = fn
end

function ns.Notify(topic, ...)
  local list = listeners[topic]
  if not list then return end
  for key, fn in pairs(list) do
    ns.Try(topic .. ":" .. key, fn, ...)
  end
end

eventFrame:SetScript("OnEvent", function(_, event, ...)
  local list = handlers[event]
  if not list then return end
  for key, fn in pairs(list) do
    ns.Try(event .. ":" .. key, fn, ...)
  end
end)

-- Dinero en texto llano: 1 o 23 p 45 c
function ns.Money(copper)
  copper = tonumber(copper) or 0
  local sign = copper < 0 and "-" or ""
  copper = math.abs(math.floor(copper + 0.5))
  local g = math.floor(copper / 10000)
  local s = math.floor((copper % 10000) / 100)
  local c = copper % 100
  if g > 0 then return string.format("%s%d o %d p %d c", sign, g, s, c) end
  if s > 0 then return string.format("%s%d p %d c", sign, s, c) end
  return string.format("%s%d c", sign, c)
end

function ns.ItemIDFromLink(link)
  if type(link) ~= "string" then return nil end
  return tonumber(link:match("item:(%-?%d+)"))
end

-- Enlace moderno: item:id:encantamiento:gema1:gema2:gema3:gema4:sufijo:...
function ns.SuffixFromLink(link)
  if type(link) ~= "string" then return 0 end
  local fields = link:match("item:([%-%d:]+)")
  if not fields then return 0 end
  local i = 0
  for part in (fields .. ":"):gmatch("([^:]*):") do
    i = i + 1
    if i == 7 then return tonumber(part) or 0 end
  end
  return 0
end

function ns.ItemKey(itemID, suffix)
  if suffix and suffix ~= 0 then return itemID .. ":" .. suffix end
  return tostring(itemID)
end

function ns.NpcIDFromGUID(guid)
  guid = ns.SafeStr(guid)
  if not guid then return nil, nil end
  local kind = guid:match("^(%a+)")
  if kind == "Creature" or kind == "Vehicle" or kind == "GameObject" then
    local id = select(6, strsplit("-", guid))
    return kind, tonumber(id)
  end
  return kind, nil
end

function ns.CharKey()
  local name = UnitName("player")
  local realm = GetRealmName and GetRealmName() or "?"
  return (name or "?") .. "-" .. (realm or "?"), name, realm
end

local function initDB()
  GreenderDB = GreenderDB or {}
  local db = GreenderDB
  db.version = db.version or ns.DB_VERSION
  db.addonVersion = ns.VERSION
  db.meta = db.meta or {}
  db.meta.loginCount = db.meta.loginCount or 0
  db.meta.reloadCount = db.meta.reloadCount or 0
  db.meta.firstSeen = db.meta.firstSeen or time()
  db.errors = db.errors or {}
  db.log = db.log or {}
  db.scans = db.scans or {}
  db.chars = db.chars or {}
  db.sessions = db.sessions or {}
  db.disenchants = db.disenchants or {}
  db.diag = db.diag or {}
  db.merchants = type(db.merchants) == "table" and db.merchants or {}
end

-- Actualizar con el juego abierto y hacer /reload recarga los archivos que el cliente ya conocía,
-- con el código nuevo, pero no lee el .toc nuevo: los archivos añadidos no cargan. Cada versión
-- apunta aquí lo que trae en archivos nuevos (ruta dentro de ns).
ns.REQUIRED_MODULES = { "History", "UI.Chart", "UI.TooltipLine", "Merchant", "UI.Suaper", "Ledger",
  "Plan", "UI.Ways", "Sell", "UI.Vender" }

local function resolve(path)
  local node = ns
  for part in path:gmatch("[^%.]+") do
    if type(node) ~= "table" then return nil end
    node = node[part]
  end
  return node
end

local function tocVersion()
  local get = (C_AddOns and C_AddOns.GetAddOnMetadata) or GetAddOnMetadata
  if type(get) ~= "function" then return nil end
  local ok, v = pcall(get, ADDON, "Version")
  if ok and type(v) == "string" and v ~= "" then return v end
  return nil
end

-- nil hasta ADDON_LOADED, que llega cuando ya han cargado todos los archivos del addon.
local restart

function ns.CheckRestart()
  local missing = {}
  for _, path in ipairs(ns.REQUIRED_MODULES) do
    if resolve(path) == nil then missing[#missing + 1] = path end
  end
  local loaded = tocVersion()
  restart = { missing = missing, toc = loaded,
              needed = #missing > 0 or (loaded ~= nil and loaded ~= ns.VERSION) }
  return restart
end

function ns.NeedsRestart()
  return restart ~= nil and restart.needed or false
end

function ns.RestartInfo()
  return restart
end

ns.On("ADDON_LOADED", "core", function(name)
  if name ~= ADDON then return end
  initDB()
  ns.Try("restart-check", ns.CheckRestart)
  ns.Off("ADDON_LOADED", "core")
  if ns.OnDBReady then ns.OnDBReady() end
  ns.Notify("db-ready")
end)

ns.On("PLAYER_LOGIN", "core", function()
  local meta = GreenderDB.meta
  meta.loginCount = meta.loginCount + 1
  meta.lastLogin = time()
  ns.Log("login n=%d", meta.loginCount)
end)

local restartWarned = false
ns.On("PLAYER_ENTERING_WORLD", "core", function(isInitialLogin, isReloadingUi)
  if not restartWarned and ns.NeedsRestart() then
    restartWarned = true
    ns.Print("se ha actualizado a la %s. Cierra el juego del todo y vuelve a abrirlo para terminar. Con /reload no basta.", ns.VERSION)
  end
  if isReloadingUi then
    GreenderDB.meta.reloadCount = GreenderDB.meta.reloadCount + 1
    GreenderDB.meta.lastReload = time()
  end
end)

ns.On("PLAYER_LOGOUT", "core", function()
  GreenderDB.meta.lastLogout = time()
  GreenderDB.meta.lastWrite = time()
end)

-- Comandos: cada uno hace algo visible (la interfaz abre su sección). El chat
-- queda para una línea de confirmación como mucho.
ns.commands = {}

function ns.Command(name, help, fn)
  ns.commands[name] = { help = help, fn = fn }
end

ns.Command("errores", "abre la comprobación del addon (borrar: /gr errores borrar)", function(arg)
  if arg == "borrar" then
    wipe(GreenderDB.errors)
    ns.Print("errores borrados.")
  end
  if ns.Show then
    ns.Show("ajustes", { diag = true })
  elseif arg ~= "borrar" then
    ns.Print("%d errores guardados.", #GreenderDB.errors)
  end
end)

local ALIASES = {
  scan = "escanear", ["sesión"] = "sesion", session = "sesion", help = "ayuda", status = "estado",
  errors = "errores", me = "yo", ["rápido"] = "rapido", ["guía"] = "guia", pasos = "guia",
  options = "ajustes", opciones = "ajustes", config = "ajustes", price = "precio", bags = "bolsas",
  today = "hoy", farmear = "hoy", oro = "ganar", plan = "ganar", subastas = "subasta", ah = "subasta",
  venta = "vender", publicar = "vender", sell = "vender", verdes = "desencantar", desencantado = "materiales",
}

SLASH_GREENDER1 = "/greender"
SLASH_GREENDER2 = "/gr"
SlashCmdList["GREENDER"] = function(msg)
  ns.Try("slash", function()
    msg = strtrim(msg or "")
    local name, rest = msg:match("^(%S*)%s*(.-)$")
    name = (name or ""):lower()
    name = ALIASES[name] or name
    local cmd = ns.commands[name]
    if name == "" or not cmd then
      if ns.Show then
        if name ~= "" then ns.Print("no conozco «%s»: te abro la guía.", name) end
        return ns.Show(name == "" and nil or "guia")
      end
      if name ~= "" then ns.Print("no conozco «%s».", name) end
      return
    end
    cmd.fn(rest ~= "" and rest:lower() or nil, rest)
  end)
end
