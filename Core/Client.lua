local _, ns = ...
local NPA = ns.NPA
local Guard = ns.Guard

local pcall, type, rawget = pcall, type, rawget
local IsAccessible = Guard.IsAccessible
local IsSecret = Guard.IsSecret

local Client = {}
ns.Client = Client
NPA._client = Client

-- ============================================================
-- Fail-Closed Typed Reads
-- ============================================================
local ReadBoolean = Guard.ReadBool
local PlainRead   = Guard.ReadPlain
Client.ReadBoolean = ReadBoolean
Client.PlainRead   = PlainRead

-- ============================================================
-- Time & Player Identity
-- ============================================================
function Client.GetTime()
    return GetTime()
end

function Client.GetPlayerClass()
    local ok, _, class = pcall(UnitClass, "player")
    if ok and IsAccessible(class) and type(class) == "string" and class ~= "" then
        return class
    end
    return nil
end

function Client.GetLocale()
    return GetLocale()
end

-- ============================================================
-- Combat, Transit, Life & Unit Predicates
-- ============================================================
function Client.IsInCombat()
    return ReadBoolean(InCombatLockdown)
end

function Client.IsResting()
    return ReadBoolean(IsResting)
end

function Client.IsMounted()
    return ReadBoolean(IsMounted)
end

function Client.IsFlying()
    return ReadBoolean(IsFlying)
end

function Client.IsOnTaxi()
    return ReadBoolean(UnitOnTaxi, "player")
end

function Client.IsInVehicle()
    return ReadBoolean(UnitInVehicle, "player")
end

function Client.HasVehicleUI()
    return ReadBoolean(UnitHasVehicleUI, "player")
end

function Client.IsPlayerDeadOrGhost()
    return ReadBoolean(UnitIsDeadOrGhost, "player")
end

function Client.GetGlidingInfo()
    local info = C_PlayerInfo
    if type(info) ~= "table" or type(info.GetGlidingInfo) ~= "function" then
        return false, false, false
    end
    local ok, gliding, canGlide = pcall(info.GetGlidingInfo)
    if not ok or not IsAccessible(gliding) or not IsAccessible(canGlide)
        or type(gliding) ~= "boolean" or type(canGlide) ~= "boolean" then
        return nil, nil, true
    end
    return gliding, canGlide, true
end

function Client.UnitExists(unit)
    return ReadBoolean(UnitExists, unit)
end

function Client.UnitIsDead(unit)
    return ReadBoolean(UnitIsDead, unit)
end

function Client.UnitIsFeignDeath(unit)
    return ReadBoolean(UnitIsFeignDeath, unit)
end

function Client.UnitCanAttack(attacker, target)
    return ReadBoolean(rawget(_G, "UnitCanAttack"), attacker, target)
end

function Client.UnitAffectingCombat(unit)
    return ReadBoolean(UnitAffectingCombat, unit)
end

function Client.UnitIsVisible(unit)
    local fn = rawget(_G, "UnitIsVisible")
    if type(fn) ~= "function" then return true end
    local visible = ReadBoolean(fn, unit)
    if visible == nil then return true end
    return visible
end

-- ============================================================
-- Pet Bar & Group / Instance
-- ============================================================
function Client.HasPetUI()
    return ReadBoolean(HasPetUI)
end

function Client.GetPetActionInfo(slot)
    return pcall(GetPetActionInfo, slot)
end

function Client.IsInGroup()
    return ReadBoolean(IsInGroup)
end

function Client.IsInRaid()
    return ReadBoolean(IsInRaid)
end

function Client.GetNumGroupMembers()
    local ok, count = pcall(GetNumGroupMembers)
    if not ok or not IsAccessible(count) or type(count) ~= "number"
        or count < 0 or count > 40 or count % 1 ~= 0 then
        return nil
    end
    return count
end

function Client.GetInstanceType()
    local ok, _, instanceType = pcall(IsInInstance)
    if not ok or not IsAccessible(instanceType) or type(instanceType) ~= "string" then
        return nil
    end
    return instanceType
end

function Client.GetUnitGroupRole(unit)
    local ok, role = pcall(UnitGroupRolesAssigned, unit)
    if ok and IsAccessible(role) and type(role) == "string"
        and (role == "TANK" or role == "HEALER" or role == "DAMAGER" or role == "NONE") then
        return role
    end
    return nil
end

-- ============================================================
-- Auras & PetCC Engine Surface
-- ============================================================
function Client.GetUnitAuras(unit, filter)
    if Client.IsInCombat() ~= false then return nil end
    local api = C_UnitAuras
    if type(api) ~= "table" or type(api.GetUnitAuras) ~= "function" then return nil end
    local ok, auras = pcall(api.GetUnitAuras, unit, filter)
    if not ok or not IsAccessible(auras) or type(auras) ~= "table" then return nil end
    return auras
end

function Client.ShouldAurasBeSecret()
    local secrets = rawget(_G, "C_Secrets")
    if type(secrets) ~= "table" or type(secrets.ShouldAurasBeSecret) ~= "function" then
        return false
    end
    local ok, secret = pcall(secrets.ShouldAurasBeSecret)
    return (not ok) or IsSecret(secret) or secret == true
end

function Client.HasAuraSoundAPI()
    local api = C_UnitAuras
    return type(api) == "table"
        and type(api.AddAuraSound) == "function"
        and type(api.RemoveAuraSound) == "function"
end

function Client.AddAuraSound(trigger, info)
    local api = C_UnitAuras
    if type(api) ~= "table" or type(api.AddAuraSound) ~= "function" then
        return false, "AddAuraSound unavailable"
    end
    return pcall(api.AddAuraSound, trigger, info)
end

function Client.RemoveAuraSound(id)
    local api = C_UnitAuras
    if type(api) ~= "table" or type(api.RemoveAuraSound) ~= "function" then
        return false
    end
    return pcall(api.RemoveAuraSound, id)
end

-- ============================================================
-- Spells & Specializations (with pluggable flavor adapter)
-- ============================================================
local function ReadField(tbl, key)
    return tbl[key]
end

local function SpecFn(member, legacy)
    if type(C_SpecializationInfo) == "table" then
        local ok, fn = pcall(ReadField, C_SpecializationInfo, member)
        if ok and type(fn) == "function" then return fn end
    end
    if type(legacy) == "function" then return legacy end
    return nil
end

function Client.ReadRawSpecID()
    local getIndex = SpecFn("GetSpecialization", GetSpecialization)
    local getInfo  = SpecFn("GetSpecializationInfo", GetSpecializationInfo)
    local idx = PlainRead(getIndex)
    if not idx then return nil, nil end
    local specID = PlainRead(getInfo, idx, false, false)
    if type(specID) ~= "number" or specID <= 0 then specID = nil end
    return specID, idx
end

local specIDAdapter = nil
function Client.SetSpecIDAdapter(fn)
    specIDAdapter = type(fn) == "function" and fn or nil
end

function Client.ResolveSpecID(baseReader, allowCache)
    if specIDAdapter then
        return specIDAdapter(baseReader, allowCache)
    end
    return baseReader(allowCache)
end

local inactiveDebugProvider = nil
function Client.SetInactiveDebugProvider(fn)
    inactiveDebugProvider = type(fn) == "function" and fn or nil
end

function Client.GetInactiveDebugLine()
    if not inactiveDebugProvider then return nil end
    local ok, line = pcall(inactiveDebugProvider)
    if ok then return line end
    return "ERROR(client_debug): " .. tostring(line)
end

local function ReadSpellKnownRaw(spellID)
    local spellBook = rawget(_G, "C_SpellBook")
    if type(spellBook) == "table" and type(spellBook.IsSpellKnownOrInSpellBook) == "function" then
        local bank = Enum and Enum.SpellBookSpellBank and Enum.SpellBookSpellBank.Player
        local known = spellBook.IsSpellKnownOrInSpellBook(spellID, bank, true)
        if IsAccessible(known) and type(known) == "boolean" then return known end
    end
    if type(IsPlayerSpell) == "function" then
        local known = IsPlayerSpell(spellID)
        if IsAccessible(known) and type(known) == "boolean" then return known end
    end
    if type(IsSpellKnownOrOverridesKnown) == "function" then
        local known = IsSpellKnownOrOverridesKnown(spellID)
        if IsAccessible(known) and type(known) == "boolean" then return known end
    end
    return nil
end

function Client.IsSpellKnown(spellID)
    if not spellID then return nil end
    local ok, known = pcall(ReadSpellKnownRaw, spellID)
    if not ok then return nil end
    return known
end

function Client.GetSpellCooldown(spellID)
    local cSpell = rawget(_G, "C_Spell")
    local getCD = type(cSpell) == "table" and cSpell.GetSpellCooldown
    if type(getCD) ~= "function" then return nil end
    local ok, info = pcall(getCD, spellID)
    if not ok or IsSecret(info) or type(info) ~= "table" then return nil end
    return info
end

-- ============================================================
-- Audio & Health Curve
-- ============================================================
function Client.PlaySoundFile(path, channel)
    if type(PlaySoundFile) ~= "function" then return false, false, nil end
    return pcall(PlaySoundFile, path, channel)
end

function Client.StopSound(handle)
    if type(StopSound) ~= "function" then return false, nil end
    return pcall(StopSound, handle)
end

function Client.GetUnitHealthPercent(unit, curve)
    if type(UnitHealthPercent) ~= "function" then return false, nil end
    return pcall(UnitHealthPercent, unit, false, curve)
end
