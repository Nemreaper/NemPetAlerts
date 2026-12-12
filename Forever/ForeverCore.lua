local NPA = rawget(_G, "NemPetAlerts")
local projectID, camelotID = rawget(_G, "WOW_PROJECT_ID"), rawget(_G, "WOW_PROJECT_CAMELOT")
if type(NPA) ~= "table" or projectID == nil or projectID ~= camelotID then return end

local issecretvalue  = NPA.issecretvalue
local canaccessvalue = rawget(_G, "canaccessvalue") or function() return true end

local Forever = {}
NPA.Forever = Forever

-- One ChrSpecialization per class on Forever (wago 70862), so the class proves the spec.
Forever.SPEC_IDS = { HUNTER = 1485, WARLOCK = 1490 }

local FOREVER_PET_SPECS = {}
for _, specID in pairs(Forever.SPEC_IDS) do FOREVER_PET_SPECS[specID] = true end

function Forever.IsAccessible(value)
    if issecretvalue(value) or value == nil then return false end
    local ok, accessible = pcall(canaccessvalue, value)
    return ok and not issecretvalue(accessible) and accessible == true
end

function Forever.DebugValue(value)
    if issecretvalue(value) then return "<secret>" end
    if value == nil then return "nil" end
    if not Forever.IsAccessible(value) then return "<inaccessible>" end
    return tostring(value)
end

function Forever.PlayerClass()
    local ok, _, classFile = pcall(UnitClass, "player")
    if not ok or not Forever.IsAccessible(classFile) or type(classFile) ~= "string"
        or classFile == "" then
        return nil
    end
    return classFile
end

Forever.specRead = { source = "not_read" }

local function DiagLog(cat, fmt, ...)
    local diag = NPA.Diag
    if not diag then return false end
    if diag.IsActive and not diag:IsActive() then return false end
    return pcall(diag.Log, diag, cat, fmt, ...)
end

local originalGetSpecID = NPA.GetSpecID
local fallbackLogged = false

-- FindActiveModule and the test-mode guard both reach this through the NPA table.
NPA.GetSpecID = function(allowCache)
    local ok, raw = pcall(originalGetSpecID, allowCache)
    if not ok or not Forever.IsAccessible(raw) or type(raw) ~= "number" then raw = nil end
    local class = Forever.PlayerClass()
    local classSpec = class and Forever.SPEC_IDS[class]
    local resolved, source
    if classSpec then
        resolved = classSpec
        source = (raw == classSpec) and "live" or "class_fallback"
    elseif class then
        resolved, source = raw, "live"
    elseif raw and FOREVER_PET_SPECS[raw] then
        resolved, source = raw, "live_class_unreadable"
    else
        source = "class_unreadable"
    end
    local read = Forever.specRead
    read.raw, read.class, read.resolved, read.source = raw, class, resolved, source

    if source == "class_fallback" then
        if not fallbackLogged and DiagLog("spec",
            "Forever class fallback for %s: core spec read %s superseded, using %s; alerts running",
            tostring(class), tostring(raw), tostring(resolved)) then
            fallbackLogged = true
        end
    else
        fallbackLogged = false
    end
    return resolved
end

function Forever.DebugSpecLine()
    local ok, err = pcall(NPA.GetSpecID)
    if not ok then return "forever: spec read error " .. tostring(err) end
    local read = Forever.specRead
    return "forever: class=" .. Forever.DebugValue(read.class)
        .. "  specRaw=" .. Forever.DebugValue(read.raw)
        .. "  specResolved=" .. Forever.DebugValue(read.resolved)
        .. "  specSource=" .. tostring(read.source)
        .. "  project=" .. Forever.DebugValue(projectID)
end

-- The core prints module detail only when a module is active; a class without a Forever
-- module still needs the spec read in the same paste.
local originalRunDebug = NPA.RunDebug
function NPA:RunDebug(...)
    originalRunDebug(self, ...)
    if self.activeModule then return end
    local ok, line = pcall(Forever.DebugSpecLine)
    NPA.Msg(ok and line or ("ERROR(forever_core): " .. tostring(line)))
end
