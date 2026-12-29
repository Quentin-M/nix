-- Drives System Settings → Privacy & Security for grants.sh, one short step per call: the shell does the
-- waiting, so Hammerspoon never blocks. Usage: dofile("grants.lua")(step, app)
local settings = hs.application.get("com.apple.systempreferences")
local root = settings and hs.axuielement.applicationElement(settings)

local function find(e, match, depth)
  if depth > 25 then return end
  if match(e) then return e end
  for _, c in ipairs(e:attributeValue("AXChildren") or {}) do
    local hit = find(c, match, depth + 1)
    if hit then return hit end
  end
end

local function first(match)
  for _, w in ipairs(root:attributeValue("AXWindows") or {}) do
    local hit = find(w, match, 0)
    if hit then return hit end
  end
end

local function is(role, attribute, text)
  return function(e)
    return e:attributeValue("AXRole") == role and (e:attributeValue(attribute) or ""):lower() == text:lower()
  end
end

local steps = {}

function steps.title()
  local w = first(function(e) return e:attributeValue("AXRole") == "AXWindow" end)
  return w and w:attributeValue("AXTitle") or ""
end

-- on, off or missing
function steps.state(app)
  local switch = first(is("AXCheckBox", "AXIdentifier", app .. "_Toggle"))
  if not switch then return "missing" end
  return tostring(switch:attributeValue("AXValue")) == "1" and "on" or "off"
end

function steps.press(app)
  local switch = first(is("AXCheckBox", "AXIdentifier", app .. "_Toggle"))
  return switch and switch:performAction("AXPress") and "ok" or "failed"
end

function steps.add()
  local button = first(is("AXButton", "AXDescription", "Add"))
  return button and button:performAction("AXPress") and "ok" or "failed"
end

local function panel() return first(is("AXSheet", "AXIdentifier", "open-panel")) or first(is("AXWindow", "AXIdentifier", "open-panel")) end

function steps.panel() return panel() and "open" or "none" end

-- The file panel opens in /Applications, each app an icon named after it.
function steps.select(app)
  local p = panel()
  local icon = p and find(p, is("AXGroup", "AXIdentifier", app), 0)
  if not icon then return "missing" end
  local e = icon
  while e and not e:isAttributeSettable("AXSelectedChildren") do e = e:attributeValue("AXParent") end
  if e then e:setAttributeValue("AXSelectedChildren", {icon}) end
  if icon:isAttributeSettable("AXSelected") then icon:setAttributeValue("AXSelected", true) end
  return "ok"
end

function steps.open()
  local p = panel()
  local button = p and find(p, is("AXButton", "AXIdentifier", "OKButton"), 0)
  return button and button:attributeValue("AXEnabled") and button:performAction("AXPress") and "ok" or "failed"
end

function steps.cancel()
  local p = panel()
  local button = p and find(p, is("AXButton", "AXIdentifier", "CancelButton"), 0)
  return button and button:performAction("AXPress") and "ok" or "failed"
end

-- Microphone has no Add button, only the app can ask: press Grant in Muesli's own settings, then Allow in
-- the prompt macOS shows. Each call moves one step on; "granted" ends it.
local direct = {}

local function labelled(e, text)
  return e:attributeValue("AXRole") == "AXButton" and (e:attributeValue("AXTitle") == text or e:attributeValue("AXDescription") == text)
end

function direct.microphone(bundle)
  local app
  for _, a in ipairs(hs.application.runningApplications()) do
    if a:bundleID() == bundle then app = a end
  end
  if not app then return "closed" end
  local seen, result = false, nil
  local function step(e)
    local role = e:attributeValue("AXRole")
    if role == "AXStaticText" then
      local text = e:attributeValue("AXValue")
      if seen and text == "Granted" then result = "granted" end
      if seen and not result then result = "unknown" end
      seen = seen or text == "Microphone"
    elseif seen and labelled(e, "Grant") then
      e:performAction("AXPress")
      result = "asked"
    end
    return result ~= nil
  end
  local windows = hs.axuielement.applicationElement(app):attributeValue("AXWindows") or {}
  for _, w in ipairs(windows) do if find(w, step, 0) then return result end end
  for _, w in ipairs(windows) do
    local tab = find(w, function(e)
      return labelled(e, "Settings")
    end, 0)
    if tab then tab:performAction("AXPress") return "opening" end
  end
  return "no window"
end

-- Accepts only a microphone prompt that names this app.
function direct.allow(app)
  for _, a in ipairs(hs.application.runningApplications()) do
    if a:bundleID() == "com.apple.UserNotificationCenter" then
      for _, w in ipairs(hs.axuielement.applicationElement(a):attributeValue("AXWindows") or {}) do
        local ours = find(w, function(e)
          local text = e:attributeValue("AXRole") == "AXStaticText" and tostring(e:attributeValue("AXValue")):lower() or ""
          return text:find("“" .. app:lower() .. "”", 1, true) and text:find("access your microphone", 1, true) and true
        end, 0)
        local button = ours and find(w, is("AXButton", "AXTitle", "Allow"), 0)
        if button then button:performAction("AXPress") return "ok" end
      end
    end
  end
  return "none"
end

return function(step, app)
  if direct[step] then return direct[step](app) end
  return root and steps[step](app) or "closed"
end
