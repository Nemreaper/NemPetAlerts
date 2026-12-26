local _, ns = ...
local NPA = ns.NPA

local pcall, type, rawget, ipairs = pcall, type, rawget, ipairs
local math_huge = math.huge

local Guard = {}
ns.Guard = Guard
NPA._guard = Guard

local function ReadFieldRaw(tbl, key)
    return tbl[key]
end

-- Dynamic global resolution so test harnesses that replace issecretvalue / canaccessvalue
-- at runtime take effect immediately.
function Guard.IsSecret(value)
    local fn = rawget(_G, "issecretvalue")
    if type(fn) ~= "function" then return false end
    local ok, secret = pcall(fn, value)
    return (not ok) or secret == true
end

function Guard.IsAccessible(value)
    if value == nil or Guard.IsSecret(value) then return false end
    local canAccess = rawget(_G, "canaccessvalue")
    if type(canAccess) ~= "function" then return true end
    local ok, accessible = pcall(canAccess, value)
    return ok and not Guard.IsSecret(accessible) and accessible == true
end

function Guard.GetSecretColorCap()
    local enumTbl = rawget(_G, "Enum")
    local caps = type(enumTbl) == "table" and enumTbl.SecretCapability
    local colorCap = type(caps) == "table" and caps.Color
    if type(colorCap) == "number" then return colorCap end
    return nil
end

function Guard.HasSecretColorCap(value)
    if not Guard.IsSecret(value) then return true end
    local colorCap = Guard.GetSecretColorCap()
    if not colorCap then return true end
    local fn = rawget(_G, "hasallsecretcaps")
    if type(fn) ~= "function" then return false end
    local ok, hasCap = pcall(fn, value, colorCap)
    return ok and not Guard.IsSecret(hasCap) and hasCap == true
end

function Guard.IsFiniteNumber(value)
    return Guard.IsAccessible(value)
        and type(value) == "number"
        and value == value
        and value > -math_huge
        and value < math_huge
end

function Guard.ReadPlain(fn, ...)
    if type(fn) ~= "function" then return nil end
    local ok, value = pcall(fn, ...)
    if not ok or not Guard.IsAccessible(value) then return nil end
    return value
end

function Guard.ReadBool(fn, ...)
    if type(fn) ~= "function" then return nil end
    local ok, value = pcall(fn, ...)
    if not ok or not Guard.IsAccessible(value) or type(value) ~= "boolean" then return nil end
    return value
end

function Guard.ReadNumber(fn, ...)
    if type(fn) ~= "function" then return nil end
    local ok, value = pcall(fn, ...)
    if not ok or not Guard.IsFiniteNumber(value) then return nil end
    return value
end

function Guard.ReadString(fn, ...)
    if type(fn) ~= "function" then return nil end
    local ok, value = pcall(fn, ...)
    if not ok or not Guard.IsAccessible(value) or type(value) ~= "string" then return nil end
    return value
end

-- ok=false means the read itself failed or produced a secret; ok=true, nil means absent.
function Guard.ReadField(source, key)
    if not Guard.IsAccessible(source) or type(source) ~= "table" then return false, nil end
    local ok, value = pcall(ReadFieldRaw, source, key)
    if not ok or Guard.IsSecret(value) then return false, nil end
    if value ~= nil and not Guard.IsAccessible(value) then return false, nil end
    return true, value
end

function Guard.DebugValue(value, typed)
    if Guard.IsSecret(value) then return "<secret>" end
    if value == nil then return "nil" end
    if not Guard.IsAccessible(value) then return "<inaccessible>" end
    local valueType = type(value)
    if typed then
        if valueType == "boolean" or valueType == "number" or valueType == "string" then
            return valueType .. ":" .. tostring(value)
        end
        return "<" .. valueType .. ">"
    end
    return tostring(value)
end

-- Shared 3-state aura check for either a single spellID (number) or a spellID lookup set (table).
-- Returns true (found), false (proven absent), or nil (UNKNOWN / closed in combat).
function Guard.UnitHasAnyAuraSpell(unit, filter, spellSetOrID)
    if not spellSetOrID then return nil end
    local auras = NPA.ReadUnitAuras(unit, filter)
    if not auras then return nil end
    local isTable = type(spellSetOrID) == "table"
    local unknown = false
    for _, aura in ipairs(auras) do
        if Guard.IsAccessible(aura) and type(aura) == "table" then
            local id = aura.spellId
            if Guard.IsAccessible(id) and type(id) == "number" then
                if isTable then
                    if spellSetOrID[id] then return true end
                elseif id == spellSetOrID then
                    return true
                end
            else
                unknown = true
            end
        else
            unknown = true
        end
    end
    if unknown then return nil end
    return false
end

-- Zero-allocation 3-state check for mounted / taxi / vehicle / dead-or-ghost.
-- Returns true if any condition is proven true, nil if any is unknown, false if all are proven false.
function Guard.PlayerInTransitOrDead()
    local Client = ns.Client
    local mounted = Client.IsMounted()
    if mounted == true then return true end
    local taxi = Client.IsOnTaxi()
    if taxi == true then return true end
    local vehicle = Client.IsInVehicle()
    if vehicle == true then return true end
    local dead = Client.IsPlayerDeadOrGhost()
    if dead == true then return true end
    if mounted == nil or taxi == nil or vehicle == nil or dead == nil then return nil end
    return false
end
