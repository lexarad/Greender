local ADDON, ns = ...

-- Libro de oro: de dónde entra y en qué se va el dinero del personaje, por días. Solo mira cuánto cambia el dinero y
-- qué ventana está abierta; nunca recoge correo, compra ni vende. Queda en GreenderDB.ledger.

local L = {}
ns.Ledger = L

local KEEP_DAYS = 60
local QUEST_WAIT = 5     -- segundos entre el aviso de la misión y su dinero
local MAX_COMBINED = 12
local open = {}
local last, questMoney
local recent -- lo último apuntado como botín, por si el dinero de la misión llega antes que su aviso
local sales -- lo que falta por cobrar de los correos de venta de la subasta que hay en el buzón

local function add(kind, amount)
  local db = GreenderDB
  local day = ns.History and ns.History.Today()
  if type(db) ~= "table" or not day or amount == 0 then return end
  db.ledger = type(db.ledger) == "table" and db.ledger or {}
  local key = ns.CharKey()
  local char = type(db.ledger[key]) == "table" and db.ledger[key] or { days = {} }
  db.ledger[key] = char
  char.days = type(char.days) == "table" and char.days or {}
  -- Como texto: así un cliente que guarde la tabla como lista no la llena de huecos.
  local id = tostring(day)
  local row = char.days[id]
  if not row then
    row = {}
    char.days[id] = row
    for old in pairs(char.days) do
      if (tonumber(old) or 0) <= day - KEEP_DAYS then char.days[old] = nil end
    end
  end
  row[kind] = (row[kind] or 0) + amount
end

-- Correos de venta de la subasta que siguen en el buzón. El correo que se vacía al mirar ya no cuenta.
local function readInbox()
  if type(GetInboxNumItems) ~= "function" or type(GetInboxInvoiceInfo) ~= "function"
      or type(GetInboxHeaderInfo) ~= "function" then return end
  local list = {}
  for i = 1, ns.SafeNum(GetInboxNumItems()) or 0 do
    local okHead, _, _, _, _, money = pcall(GetInboxHeaderInfo, i)
    local okInv, kind = pcall(GetInboxInvoiceInfo, i)
    money = okHead and ns.SafeNum(money) or 0
    if okInv and ns.SafeStr(kind) == "seller" and money and money > 0 then list[money] = (list[money] or 0) + 1 end
  end
  sales = sales or {}
  for money, n in pairs(list) do sales[money] = math.max(sales[money] or 0, n) end
end

-- ¿Es `amount` la suma de ventas pendientes? Un correo o varios cobrados de golpe.
local function takeSale(amount)
  if not sales then return false end
  if (sales[amount] or 0) > 0 then
    sales[amount] = sales[amount] - 1
    return true
  end
  local list, total = {}, 0
  for money, n in pairs(sales) do
    for _ = 1, n do list[#list + 1] = money end
    total = total + money * n
  end
  if total == amount then
    sales = {}
    return true
  end
  -- Varios correos cobrados a la vez, pero no todos. Con muchos pendientes no se prueba: serían miles de sumas.
  if #list > MAX_COMBINED then return false end
  local function take(i, left)
    if left == 0 then return true end
    if left < 0 or i > #list then return false end
    if take(i + 1, left - list[i]) then
      sales[list[i]] = sales[list[i]] - 1
      return true
    end
    return take(i + 1, left)
  end
  return take(1, amount)
end

local function classify(delta)
  if questMoney and time() - questMoney.time > QUEST_WAIT then questMoney = nil end
  if questMoney and delta == questMoney.amount then
    questMoney = nil
    return "misiones"
  end
  if open.mail then
    if delta < 0 then return "correo" end
    return takeSale(delta) and "ventas" or "correo"
  end
  if open.auction then
    if delta < 0 and ns.Sell and ns.Sell.TakeDeposit(-delta) then return "deposito" end
    return delta < 0 and "subasta" or "ventas"
  end
  if open.merchant then return delta < 0 and "tienda" or "mercader" end
  if open.trade then return "tratos" end
  return delta > 0 and "botin" or "otros"
end

function L.Money()
  local now = ns.SafeNum(GetMoney())
  if not now then return end
  if last and now ~= last then
    local delta = now - last
    local kind = classify(delta)
    add(kind, delta)
    recent = kind == "botin" and { amount = delta, time = time() } or nil
  end
  last = now
end

local function window(name, show, hide, onShow)
  ns.On(show, "ledger", function()
    open[name] = true
    if onShow then ns.Try("Ledger", onShow) end
  end)
  -- El dinero del último clic puede llegar justo después de cerrar.
  ns.On(hide, "ledger", function()
    open[name] = "closing"
    ns.After(1, "Ledger", function() if open[name] == "closing" then open[name] = nil end end)
  end)
end

window("merchant", "MERCHANT_SHOW", "MERCHANT_CLOSED")
window("auction", "AUCTION_HOUSE_SHOW", "AUCTION_HOUSE_CLOSED")
window("mail", "MAIL_SHOW", "MAIL_CLOSED", function() sales = nil end)
window("trade", "TRADE_SHOW", "TRADE_CLOSED")
ns.On("MAIL_INBOX_UPDATE", "ledger", function() ns.Try("Ledger", readInbox) end)
ns.On("QUEST_TURNED_IN", "ledger", function(_, _, money)
  money = ns.SafeNum(money)
  if not money or money <= 0 then return end
  if recent and recent.amount == money and time() - recent.time <= QUEST_WAIT then
    add("botin", -money)
    add("misiones", money)
    recent = nil
  else
    questMoney = { amount = money, time = time() }
  end
end)
ns.On("PLAYER_MONEY", "ledger", function() ns.Try("Ledger", L.Money) end)
ns.On("PLAYER_ENTERING_WORLD", "ledger", function() last = ns.SafeNum(GetMoney()) end)
