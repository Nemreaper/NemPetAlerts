local _, ns = ...
local NPA = rawget(_G, "NemPetAlerts")
local projectID, camelotID = rawget(_G, "WOW_PROJECT_ID"), rawget(_G, "WOW_PROJECT_CAMELOT")
if type(NPA) ~= "table" or projectID == nil or projectID ~= camelotID then return end

local Client = ns and ns.Client
local Guard  = (ns and ns.Guard) or NPA._guard

local Forever = {}
NPA.Forever = Forever

-- Populate core's flavor descriptor so PetCC and OptionsPanel carry zero Forever checks.
if NPA.Flavor then
    NPA.Flavor.id = "forever"
    NPA.Flavor.isForever = true
    NPA.Flavor.petCCLabelOnly = true
    NPA.Flavor.getUnsupportedGate = function(L)
        return L["Only Hunter and Warlock are supported on WoW Forever."], L["Class Not Supported"]
    end
end

-- One ChrSpecialization per class on Forever (wago 70862), so the class proves the spec.
Forever.SPEC_IDS = { HUNTER = 1485, WARLOCK = 1490 }

local FOREVER_PET_SPECS = {}
for _, specID in pairs(Forever.SPEC_IDS) do FOREVER_PET_SPECS[specID] = true end

Forever.IsAccessible = Guard.IsAccessible

function Forever.DebugValue(value)
    return Guard.DebugValue(value, false)
end

function Forever.PlayerClass()
    return Client and Client.GetPlayerClass() or nil
end

Forever.specRead = { source = "not_read" }

local function DiagLog(cat, fmt, ...)
    local diag = NPA.Diag
    if not diag then return false end
    if diag.IsActive and not diag:IsActive() then return false end
    return pcall(diag.Log, diag, cat, fmt, ...)
end

local fallbackLogged = false

-- Registered on ns.Client so FindActiveModule and the test-mode guard resolve through
-- the adapter seam without monkey-patching NPA.GetSpecID.
local function ResolveForeverSpecID(baseReader, allowCache)
    local ok, raw = pcall(baseReader, allowCache)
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

if Client and Client.SetSpecIDAdapter then
    Client.SetSpecIDAdapter(ResolveForeverSpecID)
end
if Client and Client.SetInactiveDebugProvider then
    Client.SetInactiveDebugProvider(Forever.DebugSpecLine)
end
