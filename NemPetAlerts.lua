local ADDON_NAME, ns = ...
local NPA = CreateFrame("Frame")
_G.NemPetAlerts = NPA
ns.NPA = NPA

local L = ns.L

-- ============================================================
-- Upvalues
-- ============================================================
local pairs, ipairs  = pairs, ipairs
local math_max       = math.max
local string_format  = string.format
local CreateFrame    = CreateFrame
local CopyTable      = CopyTable
local issecretvalue  = issecretvalue or function() return true end

local function IsAccessible(value)
    return ns.Guard.IsAccessible(value)
end

local function SafeFiniteNumber(value)
    return ns.Guard.IsFiniteNumber(value)
end

-- Flavor descriptor populated by Retail defaults here and overridden by ForeverCore.lua.
NPA.Flavor = {
    id                    = "retail",
    isForever             = false,
    petCCLabelOnly        = false,
    unsupportedGateTitle  = nil,
    unsupportedGateReason = nil,
}

local NPA_VERSION = "v12.1.29"

-- Shared Nem diagnostics logger, nil until PLAYER_LOGIN registers this addon as a source.
local NPADiag

-- One guarded entry point, so a call site never has to test for the logger itself.
-- Nothing is recorded until a session is running (/nemdiag start, /npa debug, or combat).
local function DiagLog(cat, fmt, ...)
    if NPADiag then NPADiag:Log(cat, fmt, ...) end
end

-- ============================================================
-- Cascade Isolation
-- ============================================================
NPA._errors = {}

local function SafeCall(label, func, ...)
    local ok, err = pcall(func, ...)
    if not ok then
        NPA._errors[label] = { msg = tostring(err), time = GetTime() }
        -- Only the newest error per label survives in _errors; the log keeps every one.
        if NPADiag then NPADiag:Log("err", "%s: %s", tostring(label), tostring(err)) end
    end
    return ok
end
NPA.SafeCall = SafeCall

local function ColorText(hex, text)
    return "|c" .. hex .. text .. "|r"
end

local function SafeResult(label, func, ...)
    local ok, result = pcall(func, ...)
    if not ok then
        NPA._errors[label] = { msg = tostring(result), time = GetTime() }
        if NPADiag then NPADiag:Log("err", "%s: %s", tostring(label), tostring(result)) end
        return false, nil
    end
    return true, result
end
NPA.SafeResult = SafeResult

-- A failed, secret or malformed predicate is UNKNOWN for that alert. Lower
-- independent checks still run. Only readable booleans supply edge evidence.
-- Error logging is latched until that check recovers.
local function CallPlain(func, ...)
    local result = func(...)
    if not IsAccessible(result) or type(result) ~= "boolean" then return nil end
    return result
end

NPA.unknownChecks = {}
NPA.checkEvidence = {}

-- Latched per label so a check that throws on every Evaluate logs once, not hundreds of
-- times. Cleared on a spec change, because the labels are shared across spec modules and
-- a stale latch would swallow the new spec's first failure.
local checkFailed = {}
function NPA.ResetCheckState()
    wipe(checkFailed)
    wipe(NPA.unknownChecks)
    wipe(NPA.checkEvidence)
end

local function Check(label, enabled, func, ...)
    NPA.unknownChecks[label] = nil
    NPA.checkEvidence[label] = nil
    if not enabled then NPA.checkEvidence[label] = false; return false end
    local ok, result = pcall(CallPlain, func, ...)
    if not ok then
        NPA.unknownChecks[label] = true
        if not checkFailed[label] then
            checkFailed[label] = true
            NPA._errors[label] = { msg = tostring(result), time = GetTime() }
            if NPADiag then NPADiag:Log("err", "check %s: %s", tostring(label), tostring(result)) end
        end
        return nil
    end
    if checkFailed[label] then
        checkFailed[label] = nil
        -- Retract the error as well as the latch. _errors is what /npa debug prints, and
        -- leaving a repaired check listed there sends the next bug report chasing a
        -- failure that already fixed itself.
        NPA._errors[label] = nil
        if NPADiag then NPADiag:Log("err", "check %s recovered", tostring(label)) end
    end
    if result == nil then NPA.unknownChecks[label] = true end
    NPA.checkEvidence[label] = result
    return result
end
NPA.Check = Check

-- ============================================================
-- Asset Paths
-- ============================================================
local NPA_FONTS = "Interface\\AddOns\\NemPetAlerts\\Fonts\\"
local NPA_ROOT  = "Interface\\AddOns\\NemPetAlerts\\"
local NPA_MEDIA = NPA_ROOT .. "Media\\"

-- ============================================================
-- Class Detection
-- ============================================================
local activeClass = nil

local function GetActiveClass()
    return ns.Client.GetPlayerClass()
end

-- ============================================================
-- Spec Module Registry
-- ============================================================
NPA.specModules     = {}
NPA.activeModule    = nil
NPA.activeModuleKey = nil

local PROFILE_ALERT_SUFFIXES = { "Enabled", "SoundEnabled", "SoundName", "AlertText" }
-- Consolidated hot-path helpers and scratch-free constants (keeps file-chunk locals well under Lua 5.1's 200 cap).
local hot = {
    deadOrMissingEvidence = { "fakeDeath", "petInCC", "healPet", "petPassive", "petNotAttacking" },
    partyUnits            = { "party1", "party2", "party3", "party4" },
    raidUnits             = {},
    singleTierMaps        = { [1] = { [1] = true }, [2] = { [2] = true }, [3] = { [3] = true }, [4] = { [4] = true } },
    riseOptsImmediate     = { immediate = true },
    riseOptsAnimated      = { immediate = false },
    flashStyleCacheUI     = nil,
    flashStyleCache       = {},
}
for i = 1, 40 do hot.raidUnits[i] = "raid" .. i end

function hot.ReadField(tbl, key)
    return tbl[key]
end

function hot.Equals(a, b)
    return a == b
end

function hot.ReadColorAlpha(color)
    local _, _, _, a = color:GetRGBA()
    return a
end

function hot.EvaluateColorCurve(curve, x)
    return curve:Evaluate(x)
end

function hot.CheckNoPetSuppress(fn, arg)
    local value = NPA.ReadBoolean(fn, arg)
    if value == nil then
        NPA.unknownChecks.noPet = true
        return true
    end
    return value == true
end

local BASE_PET_EVENTS = {
    "PLAYER_MOUNT_DISPLAY_CHANGED",
    "PET_BAR_UPDATE",
    "PET_BAR_UPDATE_USABLE",
    "PET_UI_UPDATE",
}

local BASE_PET_UNIT_EVENTS = {
    { "UNIT_PET", "player" },
    { "UNIT_AURA", "player", "pet" },
    { "UNIT_FLAGS", "player", "pet" },
    { "UNIT_ENTERED_VEHICLE", "player" },
    { "UNIT_EXITED_VEHICLE", "player" },
    { "UNIT_HEALTH", "pet" },
    { "UNIT_MAXHEALTH", "pet" },
}

local function DispatchSpecEvent(module, db, event, ...)
    if event == "UNIT_PET" then
        local unit = ...
        if unit == "player" then
            if module.OnPetChanged then
                module:OnPetChanged(db)
            elseif module.state and module.state.petResurrecting ~= nil and NPA.PetAlive() == true then
                module.state.petResurrecting = false
            end
            NPA.Evaluate()
            NPA.ScheduleEvaluate(0.1)
        end
        return true
    end

    if event == "UNIT_AURA" then
        if ns.Client.IsInCombat() ~= false then return true end
        local unit = ...
        if module.OnUnitAura then
            module:OnUnitAura(db, unit)
        end
        if unit == "pet" or unit == "player" then
            NPA.ScheduleEvaluate(0.1)
        end
        return true
    end

    if event == "UNIT_HEALTH" or event == "UNIT_MAXHEALTH" then
        NPA.OnPetHealth()
        return true
    end

    if event == "UNIT_SPELLCAST_SUCCEEDED" then
        if module.OnSpellCastSucceeded then
            return module:OnSpellCastSucceeded(db, ...)
        end
        return false
    end

    if event == "UNIT_FLAGS" or event == "PLAYER_MOUNT_DISPLAY_CHANGED" then
        local unit = (event == "UNIT_FLAGS") and (...) or "player"
        if unit == "player" or unit == "pet" then
            NPA.Evaluate()
            if unit == "player" then NPA.ScheduleEvaluate(0.1) end
        end
        return true
    end

    if event == "UNIT_ENTERED_VEHICLE" or event == "UNIT_EXITED_VEHICLE" then
        local unit = ...
        if unit == "player" then
            NPA.Evaluate()
            NPA.ScheduleEvaluate(0.1)
        end
        return true
    end

    if event == "UNIT_TARGET" then
        local unit = ...
        if unit == "pet" then NPA.Evaluate() end
        return true
    end

    if event == "PLAYER_REGEN_DISABLED" then
        NPA.ResetNotAttackingState()
        NPA.Evaluate()
        NPA.ScheduleEvaluate()
        return true
    end

    if event == "PLAYER_REGEN_ENABLED" then
        NPA.ResetNotAttackingState()
        if module.OnCombatLeft then
            module:OnCombatLeft(db)
        end
        NPA.Evaluate()
        return true
    end

    if module.OnCustomEvent then
        return module:OnCustomEvent(db, event, ...)
    end
    return false
end

function NPA:RegisterSpec(key, mod)
    assert(type(key) == "string" and key ~= "", "NPA spec key must be a non-empty string")
    assert(type(mod) == "table" and type(mod.alerts) == "table", key .. " has no alerts")
    local seenKeys, profileKeyMap = {}, {}
    local defaults = {}
    for defaultKey, value in pairs(mod.defaults or {}) do defaults[defaultKey] = value end
    for _, alert in ipairs(mod.alerts) do
        local legacyKey = alert and alert.key
        assert(type(legacyKey) == "string" and legacyKey ~= "", key .. " has an invalid alert key")
        assert(not seenKeys[legacyKey], key .. " has duplicate alert key " .. legacyKey)
        seenKeys[legacyKey] = true
        alert.legacyKey = legacyKey
        alert.key = key .. "__" .. legacyKey
        alert._enabledKey = alert.key .. "Enabled"
        alert._alertTextKey = alert.key .. "AlertText"
        alert._soundEnabledKey = alert.key .. "SoundEnabled"
        alert._soundNameKey = alert.key .. "SoundName"
        if not mod.alertsByKey then mod.alertsByKey = {} end
        mod.alertsByKey[alert.key] = alert
        if legacyKey == "petNotAttacking" then
            mod._notAttackingEnabledKey = alert.key .. "Enabled"
        end
        for _, suffix in ipairs(PROFILE_ALERT_SUFFIXES) do
            local oldKey = legacyKey .. suffix
            local newKey = alert.key .. suffix
            profileKeyMap[oldKey] = newKey
            if defaults[oldKey] ~= nil then
                defaults[newKey] = defaults[oldKey]
                defaults[oldKey] = nil
            end
        end
    end
    local selectAlert = mod.GetHighestPriorityAlert
    mod.GetHighestPriorityAlert = function(module, db)
        wipe(NPA.unknownChecks)
        wipe(NPA.checkEvidence)
        local exists = NPA.PetExists()
        local dead
        if exists == true then dead = NPA.PetDead() end
        if exists == nil or (exists == true and dead == nil) then
            NPA.unknownChecks.all = true
            return nil
        end
        if exists == false or dead == true then
            NPA.ResetNotAttackingState()
            for _, label in ipairs(hot.deadOrMissingEvidence) do
                NPA.checkEvidence[label] = false
            end
            if exists == false then NPA.checkEvidence.tauntAuto = false end
        end
        if exists then
            NPA.checkEvidence.noPet = false
            if dead == false then NPA.checkEvidence.petDead = false end
        end
        return selectAlert(module, db)
    end
    local handleEvent = mod.OnEvent
    mod.OnEvent = function(module, db, event, ...)
        if not db or not db.enabled then return true end
        if event:sub(1, 5) == "UNIT_" then
            local unit = ...
            if not IsAccessible(unit) or type(unit) ~= "string" then return true end
            if event == "UNIT_PET" and unit == "player" then
                -- UNIT_PET invalidates unit-token continuity even if the new
                -- pet is already present. No unproven GUID inference needed.
                NPA.InterruptNotAttackingState()
            end
        end
        if handleEvent then
            return handleEvent(module, db, event, ...)
        end
        return DispatchSpecEvent(module, db, event, ...)
    end
    mod.defaults = defaults
    mod.profileKeyMap = profileKeyMap
    self.specModules[key] = mod
    if ns.Profiles and ns.Profiles.InvalidateSchemaCache then
        ns.Profiles.InvalidateSchemaCache()
    end
end

local function FindActiveModule(allowCache)
    activeClass = GetActiveClass()
    if not activeClass then return nil, nil end
    local currentSpecID = NPA.GetSpecID(allowCache)
    if not currentSpecID then return nil, nil end
    for key, mod in pairs(NPA.specModules) do
        if mod.class == activeClass then
            local ok, match = pcall(hot.Equals, mod.specID, currentSpecID)
            if ok and match then
                return key, mod, currentSpecID
            end
        end
    end
    return nil, nil, currentSpecID
end

local function IsFullyImplemented()
    return NPA.activeModule ~= nil
end

-- ============================================================
-- Class Theme Colors
-- ============================================================
local CLASS_THEME_DEFAULT = { r=0, g=0.8, b=1.0 }    -- #00CCFF

local function GetClassTheme()
    local cls = activeClass or GetActiveClass()
    if cls and C_ClassColor and C_ClassColor.GetClassColor then
        local col = C_ClassColor.GetClassColor(cls)
        if col then return col.r, col.g, col.b end
    end
    return CLASS_THEME_DEFAULT.r, CLASS_THEME_DEFAULT.g, CLASS_THEME_DEFAULT.b
end

-- ============================================================
-- LibSharedMedia & Voice Priority Constants
-- ============================================================
local LSM = LibStub and LibStub("LibSharedMedia-3.0", true)

local VOICE_PRIO_LOW      = 1
local VOICE_PRIO_NORMAL   = 2
local VOICE_PRIO_HIGH     = 3
local VOICE_PRIO_CRITICAL = 4
NPA.VOICE_PRIO_LOW      = VOICE_PRIO_LOW
NPA.VOICE_PRIO_NORMAL   = VOICE_PRIO_NORMAL
NPA.VOICE_PRIO_HIGH     = VOICE_PRIO_HIGH
NPA.VOICE_PRIO_CRITICAL = VOICE_PRIO_CRITICAL

-- ============================================================
-- Shared Core State & Utility
-- ============================================================
local CONFIRM_POPUP = "NEMPETALERTS_CONFIRM"
if not StaticPopupDialogs[CONFIRM_POPUP] then
    StaticPopupDialogs[CONFIRM_POPUP] = {
        text = "%s", button1 = YES, button2 = NO,
        OnAccept = function(self) local d = self.data; if d and d.onAccept then d.onAccept() end end,
        timeout = 0, whileDead = true, hideOnEscape = true, showAlert = true,
    }
end
local function ShowConfirm(msg, onAccept)
    StaticPopup_Show(CONFIRM_POPUP, msg, nil, { onAccept = onAccept })
end

local coreState = {
    unlocked             = false,
    testMode             = false,
    testTicker           = nil,
    currentMessage       = nil,
    lastDisplayedIdx     = nil,
    lastCueTime          = 0,
    suppressCueUntil     = 0,
    cueGeneration        = 0,
    petSettleUntil       = 0,
    lastFullEvaluateTime = 0,
}

local ACTIVATION_SUPPRESS = 1.0

local function Msg(text)
    -- Mirrored so /npa debug, /npa status and /npa perf land in diagnostics as well as
    -- chat; that is what makes a readout copyable out of one window instead of scrollback.
    DiagLog("npa", "%s", tostring(text))
    if DEFAULT_CHAT_FRAME then
        DEFAULT_CHAT_FRAME:AddMessage(
            "|cff66ccffNem: Pet Alerts:|r " .. tostring(text))
    end
end

local function CmdLine(command, description)
    return "  " .. ColorText("ffffd700", command) .. "  —  " .. description
end

local function AliasCmdLine(command)
    return "  " .. string_format(L["(All commands also work with %s)"], ColorText("ffffd700", command))
end

local function ResolveRelativeFrame(db)
    if db.relativeTo and db.relativeTo ~= "UIParent" then
        return _G[db.relativeTo] or UIParent
    end
    return UIParent
end

NPA.Msg           = Msg
NPA.issecretvalue = issecretvalue

-- ============================================================
-- Shared Pet Utilities
-- ============================================================
-- Typed reads are shared by every spec. UNKNOWN never becomes a missing pet.
function NPA.ReadBoolean(fn, ...)
    return ns.Client.ReadBoolean(fn, ...)
end

function NPA.PetExists()
    return ns.Client.UnitExists("pet")
end

function NPA.PetDead()
    return ns.Client.UnitIsDead("pet")
end

function NPA.PetAlive()
    local exists = NPA.PetExists()
    if exists ~= true then return exists end
    local dead = NPA.PetDead()
    if dead == nil then return nil end
    return not dead
end

function NPA.ShouldSuppressNoPet()
    local Client = ns.Client
    if coreState.petSettleUntil and Client.GetTime() < coreState.petSettleUntil then
        NPA.unknownChecks.noPet = true
        return true
    end
    -- An unavailable suppression condition cannot establish permission to summon.
    local transitOrDead = ns.Guard.PlayerInTransitOrDead()
    if transitOrDead == nil then NPA.unknownChecks.noPet = true; return true end
    if transitOrDead == true then return true end
    local flying = Client.IsFlying()
    if flying == nil then NPA.unknownChecks.noPet = true; return true end
    if flying == true then return true end
    local gliding, canGlide, supported = Client.GetGlidingInfo()
    if supported then
        if gliding == nil or canGlide == nil then
            NPA.unknownChecks.noPet = true
            return true
        end
        if gliding or canGlide then return true end
    end
    return false
end

-- Combat aura inspection is deliberately closed. The API declaration does not
-- establish an exemption for GetUnitAuras or readable values inside its containers.
function NPA.ReadUnitAuras(unit, filter)
    return ns.Client.GetUnitAuras(unit, filter)
end

function NPA.UnitHasAuraSpell(unit, filter, spellID)
    return ns.Guard.UnitHasAnyAuraSpell(unit, filter, spellID)
end

function NPA.PetIsCC()
    local alive = NPA.PetAlive()
    if alive ~= true then return alive end
    -- Once the client draws this alert (PetCC.lua) it also voices it, in and out of combat.
    -- Answering here as well would show the label and play the cue twice.
    if NPA.PetCC and NPA.PetCC.IsActive() then return nil end
    local auras = NPA.ReadUnitAuras("pet", "HARMFUL|CROWD_CONTROL")
    if not auras then return nil end
    local unknown = false
    for _, aura in ipairs(auras) do
        if IsAccessible(aura) and type(aura) == "table" and IsAccessible(aura.spellId)
            and type(aura.spellId) == "number" then return true end
        unknown = true
    end
    if unknown then return nil end
    return false
end

function NPA.PetActionEnabled(spellIDs, passive)
    local Client = ns.Client
    local exists, ui = NPA.PetExists(), Client.HasPetUI()
    if exists == false or ui == false then return false end
    if exists == nil or ui == nil then return nil end
    local unknown = false
    for i = 1, 10 do
        local ok, name, _, token, active, allowed, enabled, id = Client.GetPetActionInfo(i)
        if not ok or issecretvalue(name) or issecretvalue(token) or issecretvalue(id) then
            unknown = true
        elseif name ~= nil then
            -- Live 69587 returns 1 for command tokens and nil for spell rows.
            -- This field identifies the row kind, not whether an action is enabled.
            local isToken = token == true or token == 1
            local isSpell = token == false or token == nil
            if type(name) ~= "string" or not (isToken or isSpell)
                or (isSpell and (type(id) ~= "number" or id <= 0 or id % 1 ~= 0)) then
                unknown = true
            elseif passive and isToken and name == "PET_MODE_PASSIVE" then
                if IsAccessible(active) and type(active) == "boolean" then return active end
                unknown = true
            elseif not passive and isSpell and type(id) == "number" and spellIDs[id] then
                if IsAccessible(allowed) and IsAccessible(enabled)
                    and type(allowed) == "boolean" and type(enabled) == "boolean" then
                    return allowed and enabled
                end
                unknown = true
            end
        end
    end
    if unknown then return nil end
    return false
end

function NPA.PetIsPassive()
    local Client = ns.Client
    local alive, combat = NPA.PetAlive(), Client.IsInCombat()
    if alive == false or combat == false then return false end
    if alive == nil or combat == nil then return nil end
    local instanceType = Client.GetInstanceType()
    if not instanceType then return nil end
    if instanceType == "arena" or instanceType == "pvp" then
        return false
    end
    local petHasTarget = Client.UnitExists("pettarget")
    if petHasTarget == true then return false end
    if petHasTarget == nil then return nil end
    return NPA.PetActionEnabled(nil, true)
end

-- ============================================================
-- Pet Not Attacking Detection
-- ============================================================
local PET_NOT_ATTACKING_GRACE = 3

NPA.notAttackingState = {
    petNotAttackingStartTime = nil,
    petLastHadTargetTime     = nil,
    timer                    = nil,
    timerDeadline            = nil,
}

local function CancelNotAttackingTimer()
    local nas = NPA.notAttackingState
    if nas.timer then nas.timer:Cancel() end
    nas.timer = nil
    nas.timerDeadline = nil
end

function NPA.ResetNotAttackingState()
    local nas = NPA.notAttackingState
    CancelNotAttackingTimer()
    nas.petNotAttackingStartTime = nil
    nas.petLastHadTargetTime = nil
    nas.continuityUnknown = nil
end

function NPA.InterruptNotAttackingState()
    NPA.ResetNotAttackingState()
    NPA.notAttackingState.continuityUnknown = true
end

local function OnNotAttackingTimerFired(firedTimer)
    local nas = NPA.notAttackingState
    if not nas.timer then return end
    if firedTimer ~= nil and firedTimer ~= nas.timer then return end
    nas.timer = nil
    nas.timerDeadline = nil
    if NPA.Evaluate then NPA.Evaluate() end
end

local function ScheduleNotAttackingCheck(deadline)
    local nas = NPA.notAttackingState
    if nas.timerDeadline == deadline and nas.timer then return end
    CancelNotAttackingTimer()
    nas.timerDeadline = deadline
    nas.timer = C_Timer.NewTimer(math_max(0, deadline - GetTime()), OnNotAttackingTimerFired)
end

local function HasLivingHostileTarget()
    local Client = ns.Client
    local exists = Client.UnitExists("target")
    if exists ~= true then return exists end
    local hostile = Client.UnitCanAttack("player", "target")
    if hostile ~= true then return hostile end
    local dead = Client.UnitIsDead("target")
    if dead == nil then return nil end
    if dead == true then return false end
    local targetInCombat = Client.UnitAffectingCombat("target")
    if targetInCombat ~= true then return targetInCombat end
    return true
end

function NPA.PetNotAttacking()
    local Client = ns.Client
    local combat, alive = Client.IsInCombat(), NPA.PetAlive()
    if combat == nil or alive == nil then NPA.InterruptNotAttackingState(); return nil end
    if not combat or not alive then
        NPA.ResetNotAttackingState()
        return false
    end
    local hasTarget = HasLivingHostileTarget()
    if hasTarget == nil then
        NPA.InterruptNotAttackingState()
        return nil
    end
    if not hasTarget then
        NPA.ResetNotAttackingState()
        return false
    end

    local nas = NPA.notAttackingState
    local now = Client.GetTime()
    local petHasTarget = Client.UnitExists("pettarget")
    if petHasTarget == nil then NPA.InterruptNotAttackingState(); return nil end
    if petHasTarget then
        nas.continuityUnknown = nil
        CancelNotAttackingTimer()
        nas.petLastHadTargetTime     = now
        nas.petNotAttackingStartTime = nil
        return false
    end

    -- 12.1 documents UnitAffectingCombat as returning a plain bool, so this is read
    -- directly. It used to be pushed through a hidden StatusBar to launder a secret
    -- value into a comparable one, which was never needed and reported true either way.
    local petInCombat = Client.UnitAffectingCombat("pet")
    if petInCombat == nil then NPA.InterruptNotAttackingState(); return nil end
    if petInCombat and nas.petLastHadTargetTime then
        local targetGraceEnd = nas.petLastHadTargetTime + 2
        if now < targetGraceEnd then
            nas.petNotAttackingStartTime = nil
            ScheduleNotAttackingCheck(targetGraceEnd)
            return false
        end
    end

    if not nas.petNotAttackingStartTime then
        nas.petNotAttackingStartTime = now
    end
    local alertAt = nas.petNotAttackingStartTime + PET_NOT_ATTACKING_GRACE
    if now < alertAt then
        ScheduleNotAttackingCheck(alertAt)
        if nas.continuityUnknown then return nil end
        return false
    end
    CancelNotAttackingTimer()
    return true
end

-- ============================================================
-- Taunt Group Condition
-- ============================================================
function NPA.IsTauntGroupConditionMet()
    local Client = ns.Client
    local grouped = Client.IsInGroup()
    if grouped ~= true then return grouped end
    local count = Client.GetNumGroupMembers()
    if count == nil then return nil end
    if count < 2 then return false end
    local instanceType = Client.GetInstanceType()
    if not instanceType then return nil end
    if instanceType == "arena" or instanceType == "pvp" then return false end
    if count >= 5 and (instanceType == "party" or instanceType == "raid") then return true end
    if count < 5 and instanceType ~= "party" and instanceType ~= "raid" then return false end
    local raid = Client.IsInRaid()
    if raid == nil then return nil end
    local units = raid and hot.raidUnits or hot.partyUnits
    local unknown = false
    for i = 1, raid and count or 4 do
        local unit = units[i]
        local exists = Client.UnitExists(unit)
        if exists == true then
            local role = Client.GetUnitGroupRole(unit)
            if role then
                if role == "TANK" then return true end
            else unknown = true end
        elseif exists == nil then
            unknown = true
        end
    end
    if unknown then return nil end
    return false
end

-- ============================================================
-- Pet Health Warning
-- ============================================================
local HEAL_PET_THRESHOLD = 50
local petHealthCurve
local petHealthCurveThreshold = nil

function NPA.GetPetHealthWarningAlpha()
    if NPA.PetAlive() ~= true then return nil end
    if not UnitHealthPercent or not C_CurveUtil then return nil end
    -- On 12.2+, SetAlpha requires SecretCapability.Color. Scalar CreateCurve()
    -- only yields Scalar|Format caps, so require CreateColorCurve() when
    -- Enum.SecretCapability.Color exists; keep zero-alloc CreateCurve() on 12.1.7.
    local requireColorCap = ns.Guard.GetSecretColorCap() ~= nil
    local hasColor = type(C_CurveUtil.CreateColorCurve) == "function"
    local hasScalar = type(C_CurveUtil.CreateCurve) == "function"
    local useColor, useScalar
    if requireColorCap then
        useColor = hasColor
        useScalar = false
    else
        useScalar = hasScalar
        useColor = not useScalar and hasColor
    end
    if not useScalar and not useColor then return nil end
    local threshold = (NPA.db and NPA.db.healPetThreshold) or HEAL_PET_THRESHOLD
    if not petHealthCurve or petHealthCurveThreshold ~= threshold
        or hot.petHealthCurveIsColor ~= useColor then
        if useScalar then
            petHealthCurve = C_CurveUtil.CreateCurve()
            petHealthCurve:SetType(Enum.LuaCurveType.Step)
            petHealthCurve:AddPoint(0, 1)
            petHealthCurve:AddPoint(threshold / 100, 0)
            hot.petHealthCurveIsColor = false
        else
            petHealthCurve = C_CurveUtil.CreateColorCurve()
            petHealthCurve:SetType(Enum.LuaCurveType.Step)
            petHealthCurve:AddPoint(0, CreateColor(1, 1, 1, 1))
            petHealthCurve:AddPoint(threshold / 100, CreateColor(1, 1, 1, 0))
            hot.petHealthCurveIsColor = true
        end
        petHealthCurveThreshold = threshold
    end
    local ok, result = ns.Client.GetUnitHealthPercent("pet", petHealthCurve)
    if not ok or result == nil then return nil end
    if not hot.petHealthCurveIsColor then
        -- Opaque scalar display result, not evidence for a gameplay decision.
        -- Forward directly to SetAlpha without inspecting it.
        return result, true
    end
    -- ColorCurve path: extract and forward alpha without inspecting the color.
    local okAlpha, a = pcall(hot.ReadColorAlpha, result)
    if okAlpha and a ~= nil and (not requireColorCap or ns.Guard.HasSecretColorCap(a)) then
        -- Separate readable success from the opaque scalar. Callers never inspect alpha.
        return a, true
    end
    -- 12.2 fallback: if UnitHealthPercent(unit, false, colorCurve) did not attach
    -- SecretCapability.Color, evaluate the scalar percent through ColorCurve:Evaluate.
    if requireColorCap then
        local okPct, pct = ns.Client.GetUnitHealthPercent("pet", nil)
        if okPct and pct ~= nil then
            local okEval, color = pcall(hot.EvaluateColorCurve, petHealthCurve, pct)
            if okEval then
                local okEvalAlpha, evalAlpha = pcall(hot.ReadColorAlpha, color)
                if okEvalAlpha and evalAlpha ~= nil and ns.Guard.HasSecretColorCap(evalAlpha) then
                    return evalAlpha, true
                end
            end
        end
    end
    return nil
end

function NPA.ResetHealthCurve()
    petHealthCurve = nil
    petHealthCurveThreshold = nil
    hot.petHealthCurveIsColor = nil
end

-- ============================================================
-- Spec Helpers
-- ============================================================
-- Every spec's ShouldRun gates on this, and FindActiveModule bails when it is nil,
-- so an unreadable spec silences the whole addon with no error to show for it.
-- 12.1 can answer the read with a secret inside instanced content, which is why the
-- last plain reading is cached: a spec cannot change mid-encounter, so the cached
-- value is still the correct answer while the live one is gated. The cache is never
-- invalidated on spec-change events -- a live plain read always overwrites it, and
-- dropping it on an event that can fire mid-dungeon would re-open the blind spot.
local specIDCache = nil
local specIDDegraded = false   -- Latches the "live read is gated" log line to one per episode.

local function ReadBaseSpecID(allowCache)
    local specID, idx = ns.Client.ReadRawSpecID()
    if specID then
        if specIDDegraded then
            DiagLog("spec", "GetSpecID live read recovered (%s)", tostring(specID))
            specIDDegraded = false
        end
        specIDCache = specID
        return specID
    end

    -- Logged on the transition only: Evaluate reaches this every event, and an
    -- unconditional line would fill the whole ring during one dungeon pull.
    if not specIDDegraded then
        specIDDegraded = true
        if specIDCache then
            DiagLog("spec", "GetSpecID live read unavailable; using cached %s",
                tostring(specIDCache))
        else
            DiagLog("spec", "GetSpecID unresolved (idx=%s) -- all alerts stay suppressed",
                tostring(idx))
        end
    end
    if allowCache ~= false then return specIDCache end
    return nil
end

function NPA.GetSpecID(allowCache)
    return ns.Client.ResolveSpecID(ReadBaseSpecID, allowCache)
end

-- Guarded, because both Warlock specs gate their entire Grimoire of Sacrifice branch on
-- this one read. That branch is control flow rather than an alert check, so Check cannot
-- cover it, and a throw here would black the chain out exactly the way the 12.1 aura
-- restriction did. Not knowing degrades to "not known", which falls through to the
-- ordinary pet chain.
function NPA.IsSpellKnownByPlayer(spellID)
    return ns.Client.IsSpellKnown(spellID)
end

local Evaluate

local deferred = {}
local deferredPool = {}
function NPA.HasDeferred(key)
    return deferred[key] ~= nil
end

function NPA.CancelDeferred(onlyKey)
    if onlyKey then
        if deferred[onlyKey] then deferred[onlyKey]:Cancel(); deferred[onlyKey] = nil end
        local slot = deferredPool[onlyKey]
        if slot then
            slot.gen = slot.gen + 1
            slot.mod = nil
            slot.callback = nil
        end
        return
    end
    for key, timer in pairs(deferred) do
        timer:Cancel()
        deferred[key] = nil
        local slot = deferredPool[key]
        if slot then
            slot.gen = slot.gen + 1
            slot.mod = nil
            slot.callback = nil
        end
    end
end

-- Replaceable event coalescing and finite known-expiry wakes, owned by this activation.
-- Explicitly keeps cancellable C_Timer.NewTimer while pooling one runner closure per key.
function NPA.Defer(key, delay, callback)
    if deferred[key] then deferred[key]:Cancel() end
    local slot = deferredPool[key]
    if not slot then
        slot = { gen = 0, mod = nil, callback = nil, runner = nil }
        slot.runner = function(firedTimer)
            local active = deferred[key]
            if not active then return end
            if firedTimer ~= nil and firedTimer ~= active then return end
            deferred[key] = nil
            local mod = slot.mod
            local cb = slot.callback
            slot.mod = nil
            slot.callback = nil
            if NPA.activeModule ~= mod or not NPA.db or not NPA.db.enabled then return end
            if cb then cb() end
        end
        deferredPool[key] = slot
    end
    slot.gen = slot.gen + 1
    slot.mod = NPA.activeModule
    slot.callback = callback
    deferred[key] = C_Timer.NewTimer(delay or 0, slot.runner)
end

function hot.RunScheduledEvaluate()
    Evaluate()
end

function hot.StartPetSettleWindow()
    coreState.petSettleUntil = GetTime() + 1.5
    NPA.Defer("pet-settle", 1.5, NPA.Evaluate)
end

local function ScheduleEvaluate(delay)
    if delay and delay > 0 then
        NPA.Defer("evaluate-settle", delay, hot.RunScheduledEvaluate)
        return
    end
    if deferred["evaluate"] then return end
    NPA.Defer("evaluate", 0, hot.RunScheduledEvaluate)
end
NPA.ScheduleEvaluate = ScheduleEvaluate

local perf = {
    enabled = false,
    startedAt = 0,
    buckets = {},
    frame = { total = 0, evaluate = 0, events = 0 },
    worstFrame = { total = 0, evaluate = 0, events = 0 },
}

local function PerfNow()
    if debugprofilestop then return debugprofilestop() end
    return GetTime() * 1000
end

local function ResetPerf()
    wipe(perf.buckets)
    perf.startedAt = PerfNow()
    perf.frame.total, perf.frame.evaluate, perf.frame.events = 0, 0, 0
    perf.worstFrame.total, perf.worstFrame.evaluate, perf.worstFrame.events = 0, 0, 0
end

local function RecordPerf(label, elapsed, frameKind)
    if not perf.enabled then return end
    local bucket = perf.buckets[label]
    if not bucket then
        bucket = { calls = 0, total = 0, max = 0 }
        perf.buckets[label] = bucket
    end
    bucket.calls = bucket.calls + 1
    bucket.total = bucket.total + elapsed
    bucket.max = math_max(bucket.max, elapsed)

    if frameKind then
        perf.frame.total = perf.frame.total + elapsed
        perf.frame[frameKind] = perf.frame[frameKind] + elapsed
    end
end

local function RollPerfFrame()
    if perf.frame.total > perf.worstFrame.total then
        perf.worstFrame.total = perf.frame.total
        perf.worstFrame.evaluate = perf.frame.evaluate
        perf.worstFrame.events = perf.frame.events
    end
    perf.frame.total, perf.frame.evaluate, perf.frame.events = 0, 0, 0
end

local perfFrame = CreateFrame("Frame")

local function ReportPerf(state)
    RollPerfFrame()
    local elapsed = math_max(0.001, (PerfNow() - perf.startedAt) / 1000)
    Msg(string_format("Perf %s: %.1fs", state, elapsed))
    local labels = {}
    for label in pairs(perf.buckets) do labels[#labels + 1] = label end
    table.sort(labels)
    for _, label in ipairs(labels) do
        local bucket = perf.buckets[label]
        Msg(string_format("  %s calls=%d rate=%.1f/s avg=%.3fms max=%.3fms total=%.1fms",
            label, bucket.calls, bucket.calls / elapsed,
            bucket.total / bucket.calls, bucket.max, bucket.total))
    end
    Msg(string_format("  WORST FRAME total=%.3fms evaluate=%.3fms events=%.3fms",
        perf.worstFrame.total, perf.worstFrame.evaluate, perf.worstFrame.events))
end

function NPA:SetPerfEnabled(enabled)
    if enabled then
        ResetPerf()
        perf.enabled = true
        perfFrame:SetScript("OnUpdate", RollPerfFrame)
        Msg(L["Performance capture started."])
    elseif perf.enabled then
        ReportPerf("FINAL")
        perf.enabled = false
        perfFrame:SetScript("OnUpdate", nil)
    else
        Msg(L["Performance capture is already off."])
    end
end

function NPA:ReportPerf()
    if not perf.enabled then
        Msg(L["Performance capture is off. Use /npa perf on."])
        return
    end
    ReportPerf("LIVE")
end

-- ============================================================
-- PetNeedsHealing
-- ============================================================
function NPA.PetNeedsHealing()
    return NPA.PetAlive()
end

-- ============================================================
-- Evaluate
-- ============================================================
local function StopTestMode()
    coreState.testMode = false
    coreState.testProfile = nil
    if coreState.testTicker then coreState.testTicker:Cancel(); coreState.testTicker = nil end
    if NPA.testBtn then NPA.testBtn:SetText(L["Test"]) end
end

function NPA._evaluateBody(presentationOnly)
    local db  = NPA.db
    local mod = NPA.activeModule
    local f   = NPA.display
    if not f then return end

    local Display = ns.Display
    local Voice   = ns.Voice

    if not db or not db.enabled or coreState.playerDead or coreState.loggedOut then
        NPA.CancelDeferred()
        Voice.StopCurrent()
        NPA.ResetNotAttackingState()
        NPA.ResetCheckState()
        Voice.ResetCueEdges()
        Display.SetDisplaySlot(nil, false, true)
        StopTestMode()
        return
    end

    if coreState.testMode then
        -- Preview is user-only presentation, never an exemption from life,
        -- module, profile or readable out-of-combat permission. Resting is
        -- allowed so players can preview and position alerts in cities/inns.
        if not mod or db ~= coreState.testProfile
            or (not presentationOnly and (NPA.ReadBoolean(UnitIsDeadOrGhost, "player") ~= false
                or NPA.ReadBoolean(InCombatLockdown) ~= false
                or NPA.GetSpecID(false) ~= mod.specID)) then
            StopTestMode()
            NPA.CancelDeferred()
            NPA.ResetNotAttackingState()
            Voice.ResetCueEdges()
            Voice.StopCurrent()
            Display.SetDisplaySlot(nil, false, true)
            return
        end
        local testSlots = mod.testSlots or {}
        local healPetIdx = mod.healPetAlertIndex

        if f.testHealFrame then f.testHealFrame:Hide() end
        if f.testHealFS    then f.testHealFS:Hide()    end
        Display.ClearHealthPresentation()

        local singleShown = false
        local activeTiers = {}
        for i, row in ipairs(f.alertRows) do
            local show = testSlots[i] and db[row.key .. "Enabled"] ~= false
                and (not db.singleAlertPosition or not singleShown)
            if show then singleShown = true end
            if mod.hasHealPet and i == healPetIdx then
                row.textFS:Hide()
                if show and f.testHealFS then
                    if f.testHealFrame then f.testHealFrame:Show() end
                    f.testHealFS:Show()
                    activeTiers[VOICE_PRIO_HIGH] = true
                end
            else
                if show then
                    Display.ShowRowFrame(row, true)
                    activeTiers[row.tier or VOICE_PRIO_NORMAL] = true
                else
                    Display.HideRowFrame(row, true)
                end
            end
        end

        coreState.currentMessage = "TEST"
        if f.breathGroup then
            f.breathGroup:SyncActiveTiers(activeTiers)
            f._syncedBreathTier = nil
        end
        if NPA.db.flash then
            if not f.flashGroup:IsPlaying() then f.flashGroup:Play() end
        else
            if f.flashGroup:IsPlaying() then f.flashGroup:Stop() end
            f:SetAlpha(1)
        end
        return
    end

    wipe(NPA.unknownChecks)
    wipe(NPA.checkEvidence)

    -- Combat requirements belong to the individual passive/not-attacking
    -- checks, never to the addon-wide evaluation path.
    if not mod then Display.SetDisplaySlot(nil, false, true); return end
    if mod.ShouldRun then
        local shouldRunOk, shouldRun = SafeResult(
            mod._shouldRunLabel or ("ShouldRun:" .. (mod.specName or "?")),
            mod.ShouldRun, mod, db)
        if not shouldRunOk or not IsAccessible(shouldRun) or type(shouldRun) ~= "boolean" then
            NPA.unknownChecks.all = true
            Display.SetDisplaySlot(nil, false, true); return
        elseif not shouldRun then
            Voice.StopCurrent()
            Voice.ResetCueEdges()
            NPA.ResetNotAttackingState()
            Display.SetDisplaySlot(nil, false, true); return
        end
    end

    local resting = false
    if db.disableInTown ~= false then
        resting = NPA.ReadBoolean(IsResting)
    end
    local dead = NPA.ReadBoolean(UnitIsDeadOrGhost, "player")
    if resting ~= false or dead ~= false then
        if dead == true then Voice.StopCurrent(); Voice.ResetCueEdges() end
        if resting == nil or dead == nil then NPA.unknownChecks.all = true end
        NPA.CancelDeferred("evaluate")
        NPA.CancelDeferred("evaluate-settle")
        NPA.CancelDeferred("cue")
        NPA.ResetNotAttackingState()
        Display.SetDisplaySlot(nil, false, true); return
    end

    if NPA.ReadBoolean(UnitHasVehicleUI, "player") ~= false then
        NPA.unknownChecks.all = true
        Display.SetDisplaySlot(nil, false, true); return
    end

    -- Every gate that silences the whole addon has passed. Set before the rules run,
    -- so a rule that throws cannot take the client-drawn label down with it.
    coreState.liveAlerts = true

    if mod.PreEvaluate then
        local preEvaluateOk = SafeCall(
            mod._preEvaluateLabel or ("PreEvaluate:" .. (mod.specName or "?")),
            mod.PreEvaluate, mod, db)
        if not preEvaluateOk then
            NPA.unknownChecks.all = true
            Display.SetDisplaySlot(nil, false, true); return
        end
    end

    local rulesStarted = perf.enabled and PerfNow() or nil
    local alertOk, alertIdx = SafeResult(
        mod._getAlertLabel or ("GetHighestPriorityAlert:" .. (mod.specName or "?")),
        mod.GetHighestPriorityAlert, mod, db)
    if rulesStarted then
        RecordPerf("RULES:" .. (NPA.activeModuleKey or mod.specName or "?"),
            PerfNow() - rulesStarted)
    end
    if not alertOk or (issecretvalue(alertIdx) or (alertIdx ~= nil and (not IsAccessible(alertIdx) or type(alertIdx) ~= "number"
        or alertIdx % 1 ~= 0 or not mod.alerts[alertIdx]))) then
        NPA.unknownChecks.all = true
        Display.SetDisplaySlot(nil, false, true); return
    end
    -- Only a completed registered evaluation certifies source evidence again;
    -- an incidental redraw of the old slot is not a new observation.
    coreState.cueEvidenceInvalid = nil
    -- Keep health presentation intact here; UpdateHealthPresentation reconciles
    -- it immediately below without hide/show thrash on UNIT_HEALTH.
    Display.SetDisplaySlot(alertIdx, true)
    Display.UpdateHealthPresentation()
    coreState.lastFullEvaluateTime = GetTime()
end

Evaluate = function(presentationOnly)
    local evaluateStarted = perf.enabled and PerfNow() or nil
    coreState.liveAlerts = false
    local evaluateOk = SafeCall("Evaluate", NPA._evaluateBody, presentationOnly)
    if not evaluateOk then
        NPA.unknownChecks.all = true
        pcall(ns.Display.SetDisplaySlot, nil, false, true)
    end
    if NPA.PetCC and SafeCall("PetCC", NPA.PetCC.Sync) then NPA._errors.PetCC = nil end
    if evaluateStarted then
        RecordPerf("EVALUATE", PerfNow() - evaluateStarted, "evaluate")
    end
end

NPA.Evaluate = function() Evaluate() end

function NPA.OnPetHealth()
    local lastFull = coreState.lastFullEvaluateTime
    local dt = lastFull and (GetTime() - lastFull) or nil
    if coreState.liveAlerts == true
        and not coreState.testMode
        and not NPA.unknownChecks.all
        and not coreState.playerDead
        and not coreState.loggedOut
        and NPA.db and NPA.db.enabled
        and NPA.activeModule
        and dt and dt >= 0 and dt < 0.5
        and NPA.PetAlive() == true then
        ns.Display.UpdateHealthPresentation()
        return
    end
    Evaluate()
end

function NPA.LiveAlertsAllowed()
    return coreState.liveAlerts == true
end

-- ============================================================
-- Lock / Unlock
-- ============================================================
local function SetLockState(unlocked)
    coreState.unlocked = unlocked
    if unlocked then ns.Display.UpdateMoverBounds() end
    local ui = ns.ui
    if ui and ui.mover then
        ui.mover:SetShown(unlocked)
        if unlocked then
            if ui.mover.RefreshTheme then ui.mover:RefreshTheme() end
            if ui.mover.RefreshCoords then ui.mover:RefreshCoords() end
        end
    end
    if ui and ui.lockBtn then
        ui.lockBtn:SetText(unlocked and L["Lock Frame"] or L["Unlock Frame"])
    end
    if ui and ui.RefreshPreview then ui.RefreshPreview() end
    Msg(unlocked
        and string_format(L["Frame %s — drag to reposition."], ColorText("ff00ff00", L["unlocked"]))
         or string_format(L["Frame %s."], ColorText("ffff4444", L["locked"])))
end

-- ============================================================
-- Module Activation / Deactivation
-- ============================================================
local registeredExtraEvents = {}

local function DeactivateCurrentModule()
    coreState.petSettleUntil = 0
    coreState.lastFullEvaluateTime = 0
    NPA.CancelDeferred()
    StopTestMode()
    NPA.ResetNotAttackingState()
    NPA.ResetCheckState()
    ns.Voice.ResetCueEdges()
    ns.Display.SetDisplaySlot(nil, false, true)
    local mod = NPA.activeModule
    if not mod then return end

    coreState.cueGeneration = coreState.cueGeneration + 1
    coreState.testMode = false
    if coreState.testTicker then coreState.testTicker:Cancel(); coreState.testTicker = nil end
    if NPA.testBtn then NPA.testBtn:SetText(L["Test"]) end
    ns.Voice.StopCurrent()

    if mod.OnDeactivate then
        SafeCall("OnDeactivate:" .. (mod.specName or "?"), mod.OnDeactivate, mod, NPA.db)
    end
    if mod.ClearAllState then
        SafeCall("ClearAllState:" .. (mod.specName or "?"), mod.ClearAllState, mod)
    end

    for _, ev in ipairs(registeredExtraEvents) do
        NPA:UnregisterEvent(ev)
    end
    wipe(registeredExtraEvents)

    -- Check labels are shared across spec modules, so a latch left set by the outgoing
    -- spec would swallow the incoming spec's first failure for the same alert.
    NPA.ResetCheckState()

    NPA.activeModule    = nil
    NPA.activeModuleKey = nil
end

local function ActivateModule(key, mod)
    DeactivateCurrentModule()

    NPA.activeModule    = mod
    NPA.activeModuleKey = key

    local specLabel = mod.specName or "?"
    mod._shouldRunLabel   = "ShouldRun:" .. specLabel
    mod._preEvaluateLabel = "PreEvaluate:" .. specLabel
    mod._getAlertLabel    = "GetHighestPriorityAlert:" .. specLabel

    if mod.defaults then
        ns.Profiles.MergeDefaults(NPA.db, mod.defaults)
    end

    -- Restricted pet-health values make heal-sound triggering unreliable.
    NPA.db.healPetSoundEnabled = false

    NPA.db.alertColors = NPA.db.alertColors or {}
    for _, alert in ipairs(mod.alerts) do
        if not NPA.db.alertColors[alert.key] then
            NPA.db.alertColors[alert.key] = CopyTable(alert.defaultColor
                or { r=1, g=1, b=1 })
        end
    end

    for _, ev in ipairs(BASE_PET_EVENTS) do
        NPA:RegisterEvent(ev)
        registeredExtraEvents[#registeredExtraEvents+1] = ev
    end
    if mod.extraEvents then
        for _, ev in ipairs(mod.extraEvents) do
            NPA:RegisterEvent(ev)
            registeredExtraEvents[#registeredExtraEvents+1] = ev
        end
    end
    for _, spec in ipairs(BASE_PET_UNIT_EVENTS) do
        NPA:RegisterUnitEvent(spec[1], spec[2], spec[3])
        registeredExtraEvents[#registeredExtraEvents+1] = spec[1]
    end
    if mod.extraUnitEvents then
        for _, spec in ipairs(mod.extraUnitEvents) do
            NPA:RegisterUnitEvent(spec[1], spec[2], spec[3])
            registeredExtraEvents[#registeredExtraEvents+1] = spec[1]
        end
    end

    coreState.lastDisplayedIdx = nil
    coreState.lastCueTime      = 0
    coreState.suppressCueUntil = GetTime() + ACTIVATION_SUPPRESS
    coreState.cueGeneration    = coreState.cueGeneration + 1

    local activateOk = true
    if mod.OnActivate and NPA.db.enabled then
        activateOk = SafeCall("OnActivate:" .. (mod.specName or "?"), function()
            mod:OnActivate(NPA.db)
        end)
    end

    if not activateOk then
        DeactivateCurrentModule()
        if NPA.PetCC and SafeCall("PetCC", NPA.PetCC.Sync) then NPA._errors.PetCC = nil end
        return
    end

    ns.Display.BuildAlertRows()
    ns.Display.ApplyDisplaySettings()

    Evaluate()

    if NPA.RefreshOptions then NPA.RefreshOptions(true) end
end

local function StartLiveSpecRefresh(allowTeardownOnUnknown)
    local key, mod, liveSpecID = FindActiveModule(false)
    local activated = false
    if not liveSpecID then
        if allowTeardownOnUnknown then DeactivateCurrentModule() end
    elseif key and mod then
        if key ~= NPA.activeModuleKey then
            ActivateModule(key, mod)
            activated = true
        end
    else
        DeactivateCurrentModule()
    end
    if NPA.RefreshOptions then NPA.RefreshOptions(false) end
    if not activated then ScheduleEvaluate() end
end

-- ============================================================
-- Test Mode
-- ============================================================
function NPA:ToggleTest()
    if not IsFullyImplemented() then return false end
    if not self.db or not self.db.enabled then
        Msg(L["Addon is disabled. Use |cffffd700/npa on|r first."])
        return false
    end
    if not coreState.testMode and (coreState.playerDead or coreState.loggedOut
        or NPA.ReadBoolean(UnitIsDeadOrGhost, "player") ~= false
        or NPA.ReadBoolean(InCombatLockdown) ~= false
        or NPA.GetSpecID(false) ~= self.activeModule.specID) then
        Msg(L["Test mode is unavailable during combat."])
        return false
    end
    coreState.testMode = not coreState.testMode
    if coreState.testMode then
        coreState.testProfile = self.db
        NPA.CancelDeferred()
        ns.Voice.ResetCueEdges()
        ns.Voice.StopCurrent()
        if not coreState.testTicker then
            local ticker
            -- lint:allow: test mode presentation only
            ticker = C_Timer.NewTicker(0.1, function()
                if coreState.testTicker == ticker and coreState.testMode then Evaluate(true) end
            end)
            coreState.testTicker = ticker
        end
    else
        if coreState.testTicker then coreState.testTicker:Cancel(); coreState.testTicker = nil end
        coreState.currentMessage = nil
        ns.Display.SetDisplaySlot(nil, false, true)
        coreState.suppressCueUntil = GetTime() + ACTIVATION_SUPPRESS
    end
    if NPA.testBtn then
        NPA.testBtn:SetText(coreState.testMode and L["Stop Test"] or L["Test"])
    end
    Evaluate()
    return true
end

-- ============================================================
-- Init: Slash Commands
-- ============================================================
function NPA:InitCommands()
    local function HandleNPACommand(input)
        input = (input or ""):lower():match("^%s*(.-)%s*$")

        if input == "perf on" then self:SetPerfEnabled(true); return end
        if input == "perf off" then self:SetPerfEnabled(false); return end
        if input == "perf" then self:ReportPerf(); return end

        local NEEDS_SUPPORT = {
            on=true, off=true, toggle=true, test=true,
            lock=true, unlock=true, reset=true,
        }
        if NEEDS_SUPPORT[input] and not IsFullyImplemented() then
            Msg(L["Your current spec is not supported."])
            return
        end

        local mod = self.activeModule
        if mod and mod.slashCommands and mod.slashCommands[input] then
            SafeCall("SlashCommand:" .. input, mod.slashCommands[input], mod, self.db)
            return
        end

        if input == "on" then
            self.db.enabled = true
            Evaluate()
            if NPA.RefreshOptions then NPA.RefreshOptions() end
            Msg(string_format(L["Addon %s."], ColorText("ff00ff41", L["enabled"])))
            return
        end

        if input == "off" then
            self.db.enabled = false
            ns.Display.ClearHealthPresentation()
            coreState.cueGeneration = coreState.cueGeneration + 1
            ns.Voice.StopCurrent()
            if NPA.ResetNotAttackingState then NPA.ResetNotAttackingState() end
            if mod and mod.ClearAllState then
                SafeCall("ClearAllState:" .. (mod.specName or "?"), mod.ClearAllState, mod)
            end
            if coreState.testMode then StopTestMode() end
            ns.Display.SetDisplaySlot(nil, false, true)
            if NPA.display then NPA.display:SetAlpha(1) end
            Evaluate()
            if NPA.RefreshOptions then NPA.RefreshOptions() end
            Msg(string_format(L["Addon %s."], ColorText("ffff4040", L["disabled"])))
            return
        end

        if input == "toggle" then
            if self.db.enabled then
                self.db.enabled = false
                ns.Display.ClearHealthPresentation()
                coreState.cueGeneration = coreState.cueGeneration + 1
                ns.Voice.StopCurrent()
                if NPA.ResetNotAttackingState then NPA.ResetNotAttackingState() end
                if mod and mod.ClearAllState then
                    SafeCall("ClearAllState:" .. (mod.specName or "?"), mod.ClearAllState, mod)
                end
                if coreState.testMode then StopTestMode() end
                ns.Display.SetDisplaySlot(nil, false, true)
                if NPA.display then NPA.display:SetAlpha(1) end
                Msg(string_format(L["Addon %s."], ColorText("ffff4040", L["disabled"])))
            else
                self.db.enabled = true
                Msg(string_format(L["Addon %s."], ColorText("ff00ff41", L["enabled"])))
            end
            Evaluate()
            if NPA.RefreshOptions then NPA.RefreshOptions() end
            return
        end

        if input == "test" then
            if not self.db.enabled then
                Msg(L["Addon is disabled. Use |cffffd700/npa on|r first."])
                return
            end
            if not NPA:ToggleTest() then return end
            Msg(coreState.testMode
                and string_format(L["Test mode %s."], ColorText("ff00ff41", L["on"]))
                 or string_format(L["Test mode %s."], ColorText("ffff4040", L["off"])))
            return
        end

        if input == "status" then
            local enabledStr = self.db.enabled
                and L["|cff00ff41Enabled|r"] or L["|cffff4040Disabled|r"]
            local testStr = coreState.testMode
                and L["|cffffff00On|r"] or L["Off"]
            local classStr = activeClass or L["Unknown"]
            Msg(string_format(L["Status: %s  |  Test Mode: %s  |  Class: %s"],
                enabledStr, testStr, classStr))

            local specLabel = (mod and mod.specName) or L["Unsupported"]
            local peers = {}
            for _, peerInfo in ipairs(ns.Voice.VOICE_PEERS) do
                local peer = rawget(_G, peerInfo.global)
                if IsAccessible(peer) and type(peer) == "table"
                    and type(rawget(peer, "GetManagedVoiceStateV1")) == "function" then
                    peers[#peers + 1] = peerInfo.displayName or peerInfo.addonKey
                end
            end
            local peerSummary = (#peers > 0) and table.concat(peers, ", ") or L["None"]
            local summaryParts = { "Spec: " .. specLabel }
            if self.db.disableInTown ~= false and NPA.ReadBoolean(IsResting) == true then
                summaryParts[#summaryParts + 1] = "Town: Paused"
            end
            if NPA.PetCC then
                local cueCount = NPA.PetCC.CueCount and NPA.PetCC.CueCount() or 0
                summaryParts[#summaryParts + 1] = string_format("PetCC: engine=%s cues=%d",
                    tostring(NPA.PetCC.IsActive()), cueCount)
            end
            summaryParts[#summaryParts + 1] = "Voice Peers: " .. peerSummary
            Msg(table.concat(summaryParts, "  |  "))

            local errorCount = 0
            for _ in pairs(NPA._errors) do errorCount = errorCount + 1 end
            Msg(string_format("Errors logged: %d", errorCount))
            if errorCount > 0 then
                for label, entry in pairs(NPA._errors) do
                    Msg(string_format("  [%s] %s (at %.1fs)",
                        label, entry.msg or "?", entry.time or 0))
                end
            end
            return
        end

        if input == "help" then
            Msg(L["|cffffd700Nem: Pet Alerts — Commands:|r"])
            Msg(CmdLine("/npa", L["Open options"]))
            Msg(CmdLine("/npa on", L["Enable addon"]))
            Msg(CmdLine("/npa off", L["Disable addon"]))
            Msg(CmdLine("/npa toggle", L["Toggle on/off"]))
            Msg(CmdLine("/npa test", L["Toggle test mode"]))
            Msg(CmdLine("/npa status", L["Show current status"]))
            Msg(CmdLine("/npa reset", L["Reset all settings"]))
            Msg(CmdLine("/npa resettext", L["Clear custom alert text"]))
            Msg(CmdLine("/npa perf on|off", L["Capture performance timings"]))
            Msg(CmdLine("/npa version", L["Show addon version"]))
            Msg(CmdLine("/npa help", L["Show this list"]))
            Msg(AliasCmdLine("/petalerts"))
            if mod and mod.slashCommands then
                for cmd, _ in pairs(mod.slashCommands) do
                    Msg("  " .. ColorText("ffffd700", "/npa " .. cmd) .. L["  —  (spec-specific)"])
                end
            end
            return
        end

        if input == "version" then
            Msg("Nem: Pet Alerts " .. NPA_VERSION)
            return
        end

        if input == "reset" then
            ShowConfirm(L["Restore all settings to defaults?"], function()
                NPA:RestoreDefaults()
                if NPA.RefreshOptions then NPA.RefreshOptions() end
                Msg(L["Defaults restored."])
            end)
            return
        end

        if input == "resettext" then
            local function doClear()
                local n = NPA:ClearAlertTextOverrides()
                if NPA.RefreshOptions then NPA.RefreshOptions() end
                Msg(string_format(L["Custom alert text cleared: %s"], n))
            end
            ShowConfirm(L["Clear custom alert text in all profiles?"], doClear)
            return
        end

        if input == "unlock" then SetLockState(true);  return end
        if input == "lock"   then SetLockState(false); return end

        if input == "debug" then
            -- Force a session on so the readout is captured, then show it for copying.
            if NemDiagnostics then
                if not NemDiagnostics:IsActive() then NemDiagnostics:Start("debug") end
                NemDiagnostics:Mark("/npa debug")
            end
            NPA:RunDebug()
            if NemDiagnostics then NemDiagnostics:Show() end
            return
        end

        if NPA.uiPanel then
            if InCombatLockdown() then
                Msg(L["Can't open options during combat."])
                return
            end
            if ns.ui then ns.ui.panelWasOpen = true end
            NPA.uiPanel:Open()
        end
    end

    SLASH_NEMPETALERTS1 = "/npa"
    SLASH_NEMPETALERTS2 = "/petalerts"
    SlashCmdList.NEMPETALERTS = HandleNPACommand

    if AddonCompartmentFrame then
        AddonCompartmentFrame:RegisterAddon({
            text = "Nem: Pet Alerts", notCheckable = true,
            func = function()
                if InCombatLockdown() then
                    Msg(L["Can't open options during combat."])
                elseif NPA.uiPanel then
                    if ns.ui then ns.ui.panelWasOpen = true end
                    NPA.uiPanel:Open()
                end
            end,
        })
    end
end

-- ============================================================
-- Debug Command
-- ============================================================
local function DebugValue(value)
    return ns.Guard.DebugValue(value, true)
end

local function DebugRead(func, ...)
    if type(func) ~= "function" then return "<unavailable>" end
    local ok, value = pcall(func, ...)
    if not ok then return "<error> " .. DebugValue(value) end
    return DebugValue(value)
end

-- User-requested snapshot only. Keep raw field types visible instead of turning
-- an unreadable or legacy-shaped API result into a misleading false value.
local function DebugPetActions()
    Msg("petBar: HasPetUI=" .. DebugRead(HasPetUI)
        .. "  PetHasActionBar=" .. DebugRead(rawget(_G, "PetHasActionBar"))
        .. "  combat=" .. DebugRead(InCombatLockdown))
    Msg("petBar: tauntGroup=" .. DebugRead(NPA.IsTauntGroupConditionMet)
        .. "  passive=" .. DebugRead(NPA.PetIsPassive)
        .. "  tauntUnknown=" .. DebugValue(NPA.unknownChecks.tauntAuto)
        .. "  passiveUnknown=" .. DebugValue(NPA.unknownChecks.petPassive))
    local okInstance, _, instanceType = pcall(IsInInstance)
    Msg("petBar: instance=" .. (okInstance and DebugValue(instanceType) or "<error>"))
    for i = 1, 10 do
        local ok, name, _, token, active, allowed, enabled, id = pcall(GetPetActionInfo, i)
        if ok then
            Msg(string_format("petBar[%d]: name=%s token=%s active=%s allowed=%s enabled=%s id=%s",
                i, DebugValue(name), DebugValue(token), DebugValue(active),
                DebugValue(allowed), DebugValue(enabled), DebugValue(id)))
        else
            Msg(string_format("petBar[%d]: <error> %s", i, DebugValue(name)))
        end
    end
end

function NPA:RunDebug()
    local db  = self.db
    local mod = self.activeModule
    local ok, err

    Msg("--- NemPetAlerts Debug ---")

    ok, err = pcall(function()
        Msg("class=" .. tostring(activeClass)
            .. "  module=" .. tostring(self.activeModuleKey)
            .. "  specID=" .. tostring(NPA.GetSpecID())
            .. "  enabled=" .. tostring(db and db.enabled))
    end)
    if not ok then Msg("ERROR(1): " .. tostring(err)) end

    ok, err = pcall(function()
        Msg("petExists=" .. tostring(NPA.PetExists())
            .. "  petAlive=" .. tostring(NPA.PetAlive())
            .. "  petDead=" .. tostring(NPA.PetExists() and UnitIsDead("pet") or "n/a"))
    end)
    if not ok then Msg("ERROR(2): " .. tostring(err)) end

    ok, err = pcall(function()
        Msg("inGroup=" .. tostring(IsInGroup())
            .. "  inRaid=" .. tostring(IsInRaid())
            .. "  members=" .. tostring(GetNumGroupMembers()))
    end)
    if not ok then Msg("ERROR(3): " .. tostring(err)) end

    ok, err = pcall(function()
        Msg("CC(live)=" .. tostring(NPA.PetIsCC())
            .. "  passive=" .. tostring(NPA.PetIsPassive())
            .. "  notAttacking=" .. tostring(NPA.PetNotAttacking()))
        if NPA.PetCC then Msg("CC label: " .. NPA.PetCC.Status()) end
    end)
    if not ok then Msg("ERROR(4): " .. tostring(err)) end

    ok, err = pcall(DebugPetActions)
    if not ok then Msg("ERROR(petBar): " .. DebugValue(err)) end

    ok, err = pcall(function()
        Msg("locale=" .. tostring(GetLocale())
            .. "  override=" .. tostring(db and db.localeOverride)
            .. "  channel=" .. tostring(db and db.soundChannel)
            .. "  flash=" .. tostring(db and db.flash))
    end)
    if not ok then Msg("ERROR(5): " .. tostring(err)) end

    ok, err = pcall(function()
        Msg("slot=" .. tostring(coreState.currentMessage)
            .. "  testMode=" .. tostring(coreState.testMode)
            .. "  unlocked=" .. tostring(coreState.unlocked)
            .. "  resting=" .. tostring(IsResting()))
    end)
    if not ok then Msg("ERROR(6): " .. tostring(err)) end

    -- Per-alert census. Tracker state alone cannot show whether an enabled alert
    -- reached the screen, or which sound file its key actually resolves to.
    ok, err = pcall(function()
        if not (mod and mod.alerts) then
            Msg("alerts: <no active module>")
            return
        end
        local rows = NPA.display and NPA.display.alertRows
        for i, alert in ipairs(mod.alerts) do
            local key      = alert.key
            local row      = rows and rows[i]
            local sound    = ns.Voice.ClassAwareSoundName(key)
            local override = db and db[key .. "AlertText"]
            Msg(string_format("  %-16s on=%-5s shown=%-5s snd=%-5s '%s'%s",
                tostring(key),
                tostring(db and db[key .. "Enabled"]),
                tostring((row and row.textFS and row.textFS:IsShown()) and true or false),
                alert.noSound and "n/a" or tostring(db and db[key .. "SoundEnabled"]),
                tostring(sound),
                override and ("  text*='" .. tostring(override) .. "'") or ""))
            Msg(string_format("  %-16s path=%s", "", tostring(ns.Voice.GetSoundPath(sound))))
        end
    end)
    if not ok then Msg("ERROR(7): " .. tostring(err)) end

    -- Caught errors are cleared per label, so the census here is "newest per site",
    -- not a full history; the diagnostics log keeps every occurrence.
    ok, err = pcall(function()
        local count = 0
        for label, entry in pairs(NPA._errors) do
            count = count + 1
            Msg(string_format("  ERR [%s] %s (at %.1fs)",
                tostring(label), tostring(entry.msg or "?"), entry.time or 0))
        end
        Msg("errors logged: " .. count)
    end)
    if not ok then Msg("ERROR(8): " .. tostring(err)) end

    if mod and mod.Debug then
        SafeCall("Debug:" .. (mod.specName or "?"), mod.Debug, mod, db)
    elseif ns.Client and ns.Client.GetInactiveDebugLine then
        local line = ns.Client.GetInactiveDebugLine()
        if line then Msg(line) end
    end
end

-- ============================================================
-- PLAYER_LOGIN
-- ============================================================
local function WriteDiagnosticSnapshot(diag)
    local mod = NPA.activeModule
    diag:Log("snap", "spec=%s id=%s", tostring(NPA.activeModuleKey or "none"),
        tostring(mod and mod.specID or 0))
    if not mod or not mod.alerts then return end

    local rows = NPA.display and NPA.display.alertRows or {}
    local current = coreState.currentMessage
    for index, alert in ipairs(mod.alerts) do
        local row = rows[index]
        local shown = row and row.textFS and row.textFS:IsShown() or false
        local active = type(current) == "number" and current == index
        diag:Log("snap", "%s shown=%s active=%s available=%s known=%s armed=%s readyIn=%s duration=%s mode=%s charges=%s/%s",
            alert.key,
            tostring(shown),
            tostring(active),
            tostring(NPA.db and NPA.db[alert.key .. "Enabled"] ~= false),
            tostring(current ~= "TEST"),
            "false", "-", "-", "rule", "-", "-")
    end
end

function NPA:OnLogin()
    if not self.db or ns.Profiles.IsIdentityUnresolved() then self:InitDatabase() end
    activeClass = GetActiveClass()

    -- Published on NPA so spec modules can log through the same source tag.
    if NemDiagnostics then
        NPADiag  = NemDiagnostics:RegisterSource("NemPetAlerts", NPA_VERSION, "npa")
        NPA.Diag = NPADiag
        if NemDiagnostics.RegisterAlertSnapshotProvider then
            NemDiagnostics:RegisterAlertSnapshotProvider("NemPetAlerts", WriteDiagnosticSnapshot)
        end
    end

    local loc = self.db.localeOverride
    if not loc or loc == "auto" then loc = GetLocale() end
    L:ApplyLocale(loc)

    ns.Display.CreateDisplay()
    self:BuildOptionsPanel()
    self:InitCommands()

    local key, mod = FindActiveModule()
    if key and mod then
        ActivateModule(key, mod)
    end
    ns.Display.ApplyDisplaySettings()
end

-- ============================================================
-- Event Handler
-- ============================================================
local function CallModuleEvent(mod, db, event, ...)
    if not mod or not mod.OnEvent then return true, false end
    local eventStarted = perf.enabled and PerfNow() or nil
    local labels = mod._onEventLabels
    if not labels then
        labels = {}
        mod._onEventLabels = labels
    end
    local errLabel = labels[event]
    if not errLabel then
        errLabel = "OnEvent:" .. (mod.specName or "?") .. ":" .. tostring(event)
        labels[event] = errLabel
    end
    local ok, handled = SafeResult(errLabel, mod.OnEvent, mod, db, event, ...)
    if not ok then
        -- The callback did not establish a falling edge. Hide unproven advice
        -- without donating its successfully announced semantic episode.
        NPA.unknownChecks.all = true
        coreState.cueEvidenceInvalid = true
        ns.Voice.ClearPendingCue()
    end
    if eventStarted then
        RecordPerf("MODULE EVENTS", PerfNow() - eventStarted, "events")
    end
    return ok, handled
end

NPA:SetScript("OnEvent", function(self, event, ...)
    if event == "ADDON_LOADED" then
        local addonName = ...
        if addonName == ADDON_NAME then
            self:InitDatabase()
        end
        return
    end
    -- This closed observation channel cannot revoke independently proven
    -- pending advice when its event is deliberately ignored.
    if event == "UNIT_AURA" and NPA.ReadBoolean(InCombatLockdown) ~= false then return end
    ns.Voice.InvalidateEventCue(event, ...)
    if event == "PLAYER_DEAD" or event == "PLAYER_LOGOUT" then
        if event == "PLAYER_DEAD" then coreState.playerDead = true else coreState.loggedOut = true end
        StopTestMode()
    elseif event == "PLAYER_ALIVE" or event == "PLAYER_UNGHOST"
        or event == "PLAYER_ENTERING_WORLD" or event == "PLAYER_LOGIN"
        or (event == "UNIT_FLAGS" and IsAccessible((...)) and (...) == "player") then
        -- A provisional/unknown resurrection can recover on later readable
        -- player life flags; an audio/preview timer never reconciles this latch.
        if NPA.ReadBoolean(UnitIsDeadOrGhost, "player") == false then coreState.playerDead = false end
        if event == "PLAYER_ENTERING_WORLD" or event == "PLAYER_LOGIN" then coreState.loggedOut = false end
    end
    if event == "PLAYER_REGEN_DISABLED" then
        if coreState.testMode or coreState.testTicker then StopTestMode(); ns.Display.SetDisplaySlot(nil, false, true) end
    end

    if event == "PLAYER_LOGIN" then
        self:OnLogin()
        return
    end

    local mod = self.activeModule
    local db  = self.db

    if event == "PLAYER_SPECIALIZATION_CHANGED" or event == "ACTIVE_PLAYER_SPECIALIZATION_CHANGED" then
        local unit = ...
        if event == "PLAYER_SPECIALIZATION_CHANGED" and (not IsAccessible(unit) or unit ~= "player") then return end
        StartLiveSpecRefresh(true)
        return
    end

    if not db or not db.enabled then Evaluate(); return end

    if event == "PLAYER_DEAD" or event == "PLAYER_LOGOUT" then
        coreState.liveAlerts = false
        coreState.petSettleUntil = 0
        coreState.lastFullEvaluateTime = 0
        NPA.CancelDeferred()
        NPA.ResetNotAttackingState()
        NPA.ResetCheckState()
        ns.Voice.ResetCueEdges()
        ns.Voice.StopCurrent()
        if mod and mod.ClearAllState then SafeCall("ClearAllState", mod.ClearAllState, mod) end
        ns.Display.SetDisplaySlot(nil, false, true)
        if NPA.PetCC and SafeCall("PetCC", NPA.PetCC.Sync) then NPA._errors.PetCC = nil end
        return
    end

    if event == "PLAYER_TALENT_UPDATE"
    or event == "TRAIT_CONFIG_UPDATED" then
        local newKey, newMod = FindActiveModule()
        -- Talent and trait events fire while the tree is still rebuilding and can
        -- briefly report no spec at all. Only an explicit spec change is trusted to
        -- mean the spec really became unsupported; otherwise the active module is kept,
        -- because tearing it down and rebuilding it blanks the display for a frame.
        if newKey ~= self.activeModuleKey and newKey then
            DiagLog("spec", "%s: module %s -> %s", tostring(event),
                tostring(self.activeModuleKey), tostring(newKey))
            if newKey and newMod then
                ActivateModule(newKey, newMod)
            else
                DeactivateCurrentModule()
                if self.display then
                    ns.Display.SetDisplaySlot(nil, false, true)
                end
                if self.RefreshOptions then self.RefreshOptions(true) end
            end
        else
            local eventOk = CallModuleEvent(mod, db, event, ...)
            if not eventOk and self.display then
                ns.Display.SetDisplaySlot(nil, false, true)
            end
        end
        ScheduleEvaluate()
        return
    end

    if event == "PLAYER_REGEN_ENABLED" and (specIDDegraded or not self.activeModule) then
        StartLiveSpecRefresh(false)
    elseif event == "SPELLS_CHANGED" or event == "PLAYER_ENTERING_WORLD" then
        StartLiveSpecRefresh(false)
    end

    mod = self.activeModule
    db = self.db
    if not mod then return end
    if not db or not db.enabled then Evaluate(); return end

    if event == "PLAYER_ENTERING_WORLD" then
        ns.Display.ApplyDisplaySettings()
        hot.StartPetSettleWindow()
        local eventOk = CallModuleEvent(mod, db, event, ...)
        if not eventOk then ns.Display.SetDisplaySlot(nil, false, true) end
        ScheduleEvaluate()
        return
    end

    if event == "PLAYER_MOUNT_DISPLAY_CHANGED" then
        if NPA.ReadBoolean(IsMounted) == false then
            hot.StartPetSettleWindow()
        end
    elseif event == "UNIT_EXITED_VEHICLE" then
        local unit = ...
        if IsAccessible(unit) and unit == "player" then
            hot.StartPetSettleWindow()
        end
    end

    local eventOk, handled = CallModuleEvent(mod, db, event, ...)
    if not eventOk then
        ns.Display.SetDisplaySlot(nil, false, true)
    end
    if not handled then
        ScheduleEvaluate()
    end
end)

-- ============================================================
-- Core Event Registration
-- ============================================================
NPA:RegisterEvent("ADDON_LOADED")
NPA:RegisterEvent("PLAYER_LOGIN")
NPA:RegisterEvent("PLAYER_ENTERING_WORLD")
NPA:RegisterUnitEvent("PLAYER_SPECIALIZATION_CHANGED", "player")
NPA:RegisterEvent("ACTIVE_PLAYER_SPECIALIZATION_CHANGED")
NPA:RegisterEvent("PLAYER_TALENT_UPDATE")
NPA:RegisterEvent("TRAIT_CONFIG_UPDATED")
NPA:RegisterEvent("PLAYER_UPDATE_RESTING")
NPA:RegisterEvent("PLAYER_REGEN_DISABLED")
NPA:RegisterEvent("PLAYER_REGEN_ENABLED")
NPA:RegisterEvent("SPELLS_CHANGED")
NPA:RegisterEvent("PLAYER_DEAD")
NPA:RegisterEvent("PLAYER_LOGOUT")
NPA:RegisterEvent("PLAYER_ALIVE")
NPA:RegisterEvent("PLAYER_UNGHOST")
NPA:RegisterEvent("PLAYER_CAN_GLIDE_CHANGED")
NPA:RegisterEvent("PLAYER_IS_GLIDING_CHANGED")
NPA:RegisterEvent("PET_ATTACK_START")
NPA:RegisterEvent("PET_ATTACK_STOP")
NPA:RegisterEvent("PLAYER_TARGET_CHANGED")
NPA:RegisterUnitEvent("UNIT_TARGET", "pet")

-- Lightweight target-flags listener: WoW RegisterUnitEvent accepts at most two units per frame,
-- so UNIT_FLAGS("target") stays separate from NPA's ("player", "pet") filter and schedules
-- Evaluate when PetNotAttacking grace/alert is active or a hostile target enters combat.
local targetFlagsFrame = CreateFrame("Frame")
targetFlagsFrame:SetScript("OnEvent", function(_, event, unit)
    if event ~= "UNIT_FLAGS" or not IsAccessible(unit) or unit ~= "target" then return end
    local mod = NPA.activeModule
    if not mod or not NPA.db or not NPA.db.enabled then return end
    local nas = NPA.notAttackingState
    local activeIdx = coreState.currentMessage
    local activeAlert = type(activeIdx) == "number" and mod.alerts and mod.alerts[activeIdx]
    local isNotAttacking = activeAlert and activeAlert.legacyKey == "petNotAttacking"
    if (nas and nas.petNotAttackingStartTime ~= nil) or isNotAttacking then
        if isNotAttacking and ns.Voice.HasPendingCue() then
            coreState.cueEvidenceInvalid = true
            ns.Voice.ClearPendingCue()
        end
        ScheduleEvaluate()
    elseif mod._notAttackingEnabledKey and NPA.db[mod._notAttackingEnabledKey] ~= false
        and NPA.ReadBoolean(InCombatLockdown) == true
        and NPA.PetAlive() == true
        and NPA.ReadBoolean(UnitExists, "pettarget") == false
        and HasLivingHostileTarget() == true then
        ScheduleEvaluate()
    end
end)
targetFlagsFrame:RegisterUnitEvent("UNIT_FLAGS", "target")
ns.targetFlagsFrame = targetFlagsFrame

ns.Core = {
    ADDON_NAME             = ADDON_NAME,
    VERSION                = NPA_VERSION,
    ROOT                   = NPA_ROOT,
    MEDIA                  = NPA_MEDIA,
    FONTS                  = NPA_FONTS,
    LSM                    = LSM,
    PROFILE_ALERT_SUFFIXES = PROFILE_ALERT_SUFFIXES,
    ACTIVATION_SUPPRESS    = ACTIVATION_SUPPRESS,
    VOICE_PRIO_LOW         = VOICE_PRIO_LOW,
    VOICE_PRIO_NORMAL      = VOICE_PRIO_NORMAL,
    VOICE_PRIO_HIGH        = VOICE_PRIO_HIGH,
    VOICE_PRIO_CRITICAL    = VOICE_PRIO_CRITICAL,
    state                  = coreState,
    hot                    = hot,
    IsAccessible           = IsAccessible,
    SafeFiniteNumber       = SafeFiniteNumber,
    DiagLog                = DiagLog,
    SafeCall               = SafeCall,
    SafeResult             = SafeResult,
    ColorText              = ColorText,
    GetActiveClass         = GetActiveClass,
    GetClassTheme          = GetClassTheme,
    IsFullyImplemented     = IsFullyImplemented,
    ShowConfirm            = ShowConfirm,
    Msg                    = Msg,
    ResolveRelativeFrame   = ResolveRelativeFrame,
    Evaluate               = Evaluate,
    StopTestMode           = StopTestMode,
    SetLockState           = SetLockState,
}
