local ADDON, ns = ...
local UI = ns.UI
local T = UI.T

local ROW_H = 64
local TOP = 16
local OPEN_DELAY = 3

local function hasSessions(st)
  return (st.sessionsCount and st.sessionsCount > 0) or (GreenderDB and #GreenderDB.sessions > 0) or false
end

local STEPS = {
  { text = "Ve a la casa de subastas y habla con el subastador.",
    hint = function(st) return not st.ahOpen and "Los subastadores están en las capitales." or nil end,
    done = function(st, seen) return seen.ah or st.hasScan end },
  { text = "Pulsa el botón verde Escanear. Greender mira los precios. Tarda un minuto. El escaneo solo lee.",
    done = function(st) return st.hasScan end, button = "Ir a Subasta", go = "subasta" },
  { text = "Abre Greender (escribe /gr o pulsa el botón del minimapa) y mira Farmear: te dice dónde ir.",
    done = function(st, seen) return st.hasScan and seen.hoy end, button = "Ver Farmear", go = "hoy" },
  { text = "Ve allí y mata bichos. Greender cuenta solo lo que ganas.",
    done = function(st) return hasSessions(st) end, button = "Ver la sesión", go = "sesion" },
  { text = "Al volver, mira Bolsas: qué vender y dónde.",
    done = function(st, seen) return hasSessions(st) and seen.bolsas end, button = "Ver Bolsas", go = "bolsas" },
}

function UI.GuideProgress()
  local st = UI.Status()
  local seen = UI.DB().guide.seen
  local result, currentIdx = {}, nil
  for i, step in ipairs(STEPS) do
    local ok = step.done(st, seen) and true or false
    result[i] = ok
    if not ok and not currentIdx then currentIdx = i end
  end
  return result, currentIdx
end

local function updateDot()
  local guide = UI.DB().guide
  local _, cur = UI.GuideProgress()
  if not cur and not guide.done then guide.done = time() end
  UI.SetNavDot("guia", cur ~= nil and not guide.dismissed)
end

local function build(p)
  p.bar = UI.Bar(p, 4)
  p.bar:SetPoint("TOPLEFT", 0, 0)
  p.bar:SetPoint("TOPRIGHT", 0, 0)

  p.rows = {}
  for i, step in ipairs(STEPS) do
    local r = UI.Card(p)
    r:SetPoint("TOPLEFT", 0, -TOP - (i - 1) * (ROW_H + T.gap))
    r:SetPoint("TOPRIGHT", 0, -TOP - (i - 1) * (ROW_H + T.gap))
    r:SetHeight(ROW_H)
    r.badge = UI.StepBadge(r, 40)
    r.badge:SetPoint("LEFT", T.pad - 4, 0)
    r.text = UI.Text(r, { size = T.size.step, wrap = true })
    r.text:SetPoint("LEFT", r.badge, "RIGHT", T.pad, 0)
    r.text:SetPoint("RIGHT", -170, 0)
    r.text:SetText(step.text)
    if step.hint then
      r.hint = UI.Text(r, { size = T.size.body, color = "muted" })
      r.hint:SetPoint("TOPLEFT", r.text, "BOTTOMLEFT", 0, -4)
    end
    if step.button then
      r.button = UI.Button(r, step.button, "primary", 140, 32, function() UI.Show(step.go) end)
      r.button:SetPoint("RIGHT", -T.pad, 0)
    end
    p.rows[i] = r
  end

  local y = -TOP - #STEPS * (ROW_H + T.gap) - T.gap
  local finish = UI.Card(p)
  finish:SetPoint("TOPLEFT", 0, y)
  finish:SetPoint("TOPRIGHT", 0, y)
  finish:SetHeight(72)
  finish.title = UI.Text(finish, { size = T.size.h2, font = "title", text = "Ya sabes usar Greender" })
  finish.title:SetPoint("TOPLEFT", T.pad, -T.pad)
  finish.text = UI.Text(finish, { size = T.size.small, color = "muted",
    text = "Cada día: escanea en la subasta y mira Ganar." })
  finish.text:SetPoint("TOPLEFT", finish.title, "BOTTOMLEFT", 0, -6)
  finish.button = UI.Button(finish, "Ver cómo ganar", "primary", 140, 32, function() UI.Show("ganar") end)
  finish.button:SetPoint("RIGHT", -T.pad, 0)
  p.finish = finish

  p.dismiss = UI.Button(p, "No volver a mostrar", "ghost", 170, 28, function()
    UI.DB().guide.dismissed = true
    updateDot()
    UI.Hide()
  end)
  p.dismiss:SetPoint("BOTTOMLEFT", 0, 0)
  p.again = UI.Text(p, { size = T.size.small, color = "faint", justify = "RIGHT",
    text = "Vuelve aquí cuando quieras con /gr ayuda." })
  p.again:SetPoint("BOTTOMRIGHT", 0, 8)
end

local function refresh(p)
  local done, cur = UI.GuideProgress()
  local st = UI.Status()
  local count = 0
  for i = 1, #STEPS do if done[i] then count = count + 1 end end
  p.bar:SetValue(count / #STEPS)
  for i, r in ipairs(p.rows) do
    local state = done[i] and "done" or (i == cur and "current" or "todo")
    r.badge:SetState(i, state)
    if state == "current" then
      r._bg:SetColorTexture(UI.Color("greenBg"))
      UI.SetBorderColor(r, "accent")
      UI.SetTextColor(r.text, "text")
    else
      r._bg:SetColorTexture(UI.Color("panel"))
      UI.SetBorderColor(r, "border")
      UI.SetTextColor(r.text, state == "done" and "muted" or "faint")
    end
    if r.button then r.button:SetShown(state == "current") end
    if r.hint then
      local hint = state == "current" and STEPS[i].hint(st) or nil
      r.hint:SetText(hint or "")
      r.hint:SetShown(hint ~= nil)
      r.text:ClearAllPoints()
      r.text:SetPoint("LEFT", r.badge, "RIGHT", T.pad, hint and 8 or 0)
      r.text:SetPoint("RIGHT", -170, hint and 8 or 0)
    end
  end
  if cur then
    p.finish:Hide()
    UI.SetContext(string.format("Paso %d de %d", cur, #STEPS))
  else
    p.finish:Show()
    UI.SetContext(UI.Paint("Completado", "accent"))
  end
  p.dismiss:SetShown(cur ~= nil and not UI.DB().guide.dismissed)
  updateDot()
end

UI.Register("guia", {
  title = "Primeros pasos", icon = T.icon.guia, order = 10, bottom = true,
  Build = build,
  Refresh = refresh,
})

ns.Listen("ah", "guide", function(open)
  if open then UI.DB().guide.seen.ah = true end
  updateDot()
end)
ns.Listen("scan-done", "guide", updateDot)
ns.Listen("session", "guide", updateDot)
UI.OnShown = function() updateDot() end

-- Hasta que se complete o se descarte, la ventana se abre sola en la guía al entrar: no al
-- recargar la interfaz, nunca en combate (espera a salir) y como mucho una vez al día por personaje.
-- Si no se abre, el punto verde de «Primeros pasos» sigue avisando.
-- Quien ya ha llegado a «Hoy» (paso 3) sabe usar la ventana: desde ahí la guía no se abre sola.
local AUTO_OPEN_LAST_STEP = 3

local function autoOpen()
  local guide = UI.DB().guide
  local _, cur = UI.GuideProgress()
  if guide.dismissed or guide.done or not cur or cur > AUTO_OPEN_LAST_STEP then return end
  if UI.IsOpen() or ns.NeedsRestart() then return end
  local key = ns.CharKey and ns.CharKey() or "?"
  local today = date("%Y-%m-%d")
  guide.opened = type(guide.opened) == "table" and guide.opened or {}
  if guide.opened[key] == today then return end
  if InCombatLockdown and InCombatLockdown() then
    ns.On("PLAYER_REGEN_ENABLED", "ui-guide", function()
      ns.Off("PLAYER_REGEN_ENABLED", "ui-guide")
      ns.Try("ui-guide-open", autoOpen)
    end)
    return
  end
  guide.opened[key] = today
  UI.Show("guia")
end

local opened = false
ns.On("PLAYER_ENTERING_WORLD", "ui-guide", function(isInitialLogin, isReloadingUi)
  if opened then return end
  opened = true
  if isReloadingUi then return end
  ns.After(OPEN_DELAY, "ui-guide-open", autoOpen)
end)
