local NPA = _G.NemPetAlerts
if not NPA then return end

local Check          = NPA.Check

-- Spec Constants
local SPEC_ID = 252
local SPELL_RAISE_DEAD = 46584 -- 30s CD on Unholy (spec 252)

-- State
local state = {
    raiseDeadDeferDeadline = nil,
}

local function IsRaiseDeadOnCooldown()
    local cSpell = rawget(_G, "C_Spell")
    local getCD = type(cSpell) == "table" and cSpell.GetSpellCooldown
    if type(getCD) ~= "function" then return nil, nil end
    local ok, info = pcall(getCD, SPELL_RAISE_DEAD)
    if not ok or NPA.issecretvalue(info) or type(info) ~= "table" then return nil, nil end
    local isActive = info.isActive
    if NPA.issecretvalue(isActive) or type(isActive) ~= "boolean" then
        return nil, nil
    end
    if isActive == false then
        return false, nil
    end
    local isOnGCD = info.isOnGCD
    if not NPA.issecretvalue(isOnGCD) and isOnGCD == true then
        return false, nil
    end
    local startTime, duration = info.startTime, info.duration
    if not NPA.issecretvalue(startTime) and not NPA.issecretvalue(duration)
        and type(startTime) == "number" and type(duration) == "number"
        and startTime == startTime and duration == duration
        and startTime > 0 and duration > 0 then
        local remaining = (startTime + duration) - GetTime()
        if remaining > 0 then
            return true, remaining
        end
        return false, nil
    end
    return true, nil
end

local function SyncRaiseDeadDefer(remaining)
    if type(remaining) ~= "number" or remaining ~= remaining or remaining <= 0 then
        state.raiseDeadDeferDeadline = nil
        NPA.CancelDeferred("raise-dead-cd")
        return false
    end
    local delay = remaining + 0.05
    local targetDeadline = GetTime() + delay
    if NPA.HasDeferred("raise-dead-cd") and state.raiseDeadDeferDeadline
        and math.abs(targetDeadline - state.raiseDeadDeferDeadline) < 0.1 then
        return false
    end
    state.raiseDeadDeferDeadline = targetDeadline
    NPA.Defer("raise-dead-cd", delay, function()
        state.raiseDeadDeferDeadline = nil
        NPA.Evaluate()
    end)
    return true
end

-- Alert Definitions
local ALERTS = {
    { key = "noPet",           label = "Raise Ghoul",         text = "* RAISE GHOUL *",            defaultColor = { r=0.9098, g=0.4118, b=0.0    }, yOffset =  28, defaultSound = "Death Knight: Raise Ghoul",          soundLabel = "Raise Ghoul",          priority = NPA.VOICE_PRIO_CRITICAL },
    { key = "petInCC",    label = "Ghoul In CC",          text = "* GHOUL IN CC *",           defaultColor = { r=0.2824, g=0.6549, b=1.0    }, yOffset = -56, defaultSound = "Death Knight: Ghoul in CC",          soundLabel = "Ghoul CC",             priority = NPA.VOICE_PRIO_CRITICAL },
    { key = "healPet",         label = "Heal Ghoul",           text = "* HEAL GHOUL *",            defaultColor = { r=0.1882, g=1.0,    b=0.3098 }, yOffset =  56,                                                                                                          noSound = true },
    { key = "petPassive",      label = "Ghoul On Passive",     text = "* GHOUL ON PASSIVE *",      defaultColor = { r=1.0,    g=0.5843, b=0.1333 }, yOffset =   0, defaultSound = "Death Knight: Ghoul on Passive",     soundLabel = "Ghoul On Passive",     priority = NPA.VOICE_PRIO_LOW },
    { key = "petNotAttacking", label = "Ghoul Not Attacking",  text = "* GHOUL NOT ATTACKING *",   defaultColor = { r=1.0,    g=0.8588, b=0.0    }, yOffset = -28, defaultSound = "Death Knight: Ghoul Not Attacking",  soundLabel = "Ghoul Not Attacking",  priority = NPA.VOICE_PRIO_HIGH },
}

-- Test Slots
local TEST_SLOTS = { [1]=true, [2]=true, [3]=true, [4]=true, [5]=true }

-- Defaults
local DEFAULTS = {
    noPetEnabled                = true,
    noPetSoundEnabled           = true,
    noPetSoundName              = "Death Knight: Raise Ghoul",
    petInCCEnabled         = true,
    petInCCSoundEnabled    = true,
    petInCCSoundName       = "Death Knight: Ghoul in CC",
    healPetEnabled              = false,
    petPassiveEnabled           = true,
    petPassiveSoundEnabled      = true,
    petPassiveSoundName         = "Death Knight: Ghoul on Passive",
    petNotAttackingEnabled      = true,
    petNotAttackingSoundEnabled = true,
    petNotAttackingSoundName    = "Death Knight: Ghoul Not Attacking",
}

-- Module Table
local DeathKnightUnholy = {
    class             = "DEATHKNIGHT",
    specID            = SPEC_ID,
    specName          = "Unholy Death Knight",
    alerts            = ALERTS,
    testSlots         = TEST_SLOTS,
    defaults          = DEFAULTS,
    state             = state,
    hasHealPet        = true,
    healPetAlertIndex = 3,

    extraEvents = {
        "PLAYER_MOUNT_DISPLAY_CHANGED",
        "PET_BAR_UPDATE",
        "PET_BAR_UPDATE_USABLE",
        "PET_UI_UPDATE",
        "SPELL_UPDATE_COOLDOWN",
    },

    extraUnitEvents = {
        { "UNIT_PET", "player" },
        { "UNIT_AURA", "player", "pet" },
        { "UNIT_FLAGS", "player", "pet" },
        { "UNIT_ENTERED_VEHICLE", "player" },
        { "UNIT_EXITED_VEHICLE", "player" },
        { "UNIT_HEALTH", "pet" },
        { "UNIT_MAXHEALTH", "pet" },
    },
}

-- ShouldRun
function DeathKnightUnholy:ShouldRun(db)
    if not db.enabled then return false end
    local specID = NPA.GetSpecID()
    if specID == nil then return nil end
    return specID == SPEC_ID
end

-- OnActivate
function DeathKnightUnholy:OnActivate(db)
    if NPA.PetAlive() ~= true then
        NPA.ScheduleEvaluate(0.5)
    end
end

-- ClearAllState
function DeathKnightUnholy:ClearAllState()
    state.raiseDeadDeferDeadline = nil
    NPA.CancelDeferred("raise-dead-cd")
    NPA.ResetNotAttackingState()
end

-- GetHighestPriorityAlert
function DeathKnightUnholy:GetHighestPriorityAlert(db)
    local alive = NPA.PetAlive()
    if alive == true then
        state.raiseDeadDeferDeadline = nil
        NPA.CancelDeferred("raise-dead-cd")
        -- Every check is isolated: one that errors stays unknown for its own alert
        -- only, and the chain below it still runs. Order and priority are unchanged.
        if Check("petInCC",         db.petInCCEnabled,         NPA.PetIsCC)         then return 2 end
        if Check("petNotAttacking", db.petNotAttackingEnabled, NPA.PetNotAttacking) then return 5 end
        if Check("petPassive",      db.petPassiveEnabled,      NPA.PetIsPassive)    then return 4 end
        if Check("healPet",         db.healPetEnabled,         NPA.PetNeedsHealing) then return 3 end
        return nil
    elseif alive == false then
        if db.noPetEnabled and not NPA.ShouldSuppressNoPet() then
            local onCD, remaining = IsRaiseDeadOnCooldown()
            if onCD == nil then
                NPA.unknownChecks.noPet = true
                NPA.checkEvidence.noPet = nil
                SyncRaiseDeadDefer(nil)
                return nil
            end
            if onCD then
                NPA.checkEvidence.noPet = false
                SyncRaiseDeadDefer(remaining)
                return nil
            end
            state.raiseDeadDeferDeadline = nil
            NPA.CancelDeferred("raise-dead-cd")
            NPA.checkEvidence.noPet = true
            return 1
        end
        if NPA.unknownChecks.noPet then
            NPA.checkEvidence.noPet = nil
        end
        return nil
    end
    return nil
end

-- OnEvent
function DeathKnightUnholy:OnEvent(db, event, ...)
    if event == "SPELL_UPDATE_COOLDOWN" then
        if NPA.PetAlive() == true then return true end
        local onCD, remaining = IsRaiseDeadOnCooldown()
        if onCD == true then
            SyncRaiseDeadDefer(remaining)
            return true
        end
        if onCD == nil then
            SyncRaiseDeadDefer(nil)
            NPA.Evaluate()
            return true
        end
        if state.raiseDeadDeferDeadline then
            state.raiseDeadDeferDeadline = nil
            NPA.CancelDeferred("raise-dead-cd")
        end
        NPA.Evaluate()
        return true
    end

    if event == "UNIT_PET" then
        local unit = ...
        if unit == "player" then
            NPA.Evaluate()
            NPA.ScheduleEvaluate(0.1)
        end
        return true
    end

    if event == "UNIT_AURA" then
        if NPA.ReadBoolean(InCombatLockdown) ~= false then return true end
        local unit = ...
        if unit == "pet" or unit == "player" then
            NPA.ScheduleEvaluate(0.1)
        end
        return true
    end

    if event == "UNIT_HEALTH" or event == "UNIT_MAXHEALTH" then
        NPA.OnPetHealth()
        return true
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
        NPA.Evaluate()
        return true
    end

    return false
end

-- Debug
function DeathKnightUnholy:Debug(db)
    local ok, err = pcall(function()
        NPA.Msg("spec=Unholy"
            .. "  isUnholy=" .. tostring(NPA.GetSpecID() == SPEC_ID)
            .. "  specID=" .. tostring(NPA.GetSpecID()))
    end)
    if not ok then NPA.Msg("ERROR(dk_unholy): " .. tostring(err)) end
end

-- Register
NPA:RegisterSpec("DeathKnightUnholy", DeathKnightUnholy)
