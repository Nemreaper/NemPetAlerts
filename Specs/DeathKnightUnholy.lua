local NPA = _G.NemPetAlerts
if not NPA then return end

local Check          = NPA.Check

-- Spec Constants
local SPEC_ID = 252

-- State
local state = {}

-- Alert Definitions
local ALERTS = {
    { key = "noPet",           label = "Raise Ghoul",         text = "* RAISE GHOUL *",            defaultColor = { r=0.9098, g=0.4118, b=0.0    }, yOffset =   0, defaultSound = "Death Knight: Raise Ghoul",          soundLabel = "Raise Ghoul",          priority = NPA.VOICE_PRIO_CRITICAL },
    { key = "petInCC",    label = "Ghoul In CC",          text = "* GHOUL IN CC *",           defaultColor = { r=0.2824, g=0.6549, b=1.0    }, yOffset = -75, defaultSound = "Death Knight: Ghoul in CC",          soundLabel = "Ghoul CC",             priority = NPA.VOICE_PRIO_HIGH },
    { key = "healPet",         label = "Heal Ghoul",           text = "* HEAL GHOUL *",            defaultColor = { r=0.1882, g=1.0,    b=0.3098 }, yOffset =  25,                                                                                                          noSound = true },
    { key = "petPassive",      label = "Ghoul On Passive",     text = "* GHOUL ON PASSIVE *",      defaultColor = { r=1.0,    g=0.5843, b=0.1333 }, yOffset = -25, defaultSound = "Death Knight: Ghoul on Passive",     soundLabel = "Ghoul On Passive",     priority = NPA.VOICE_PRIO_NORMAL },
    { key = "petNotAttacking", label = "Ghoul Not Attacking",  text = "* GHOUL NOT ATTACKING *",   defaultColor = { r=1.0,    g=0.8588, b=0.0    }, yOffset = -50, defaultSound = "Death Knight: Ghoul Not Attacking",  soundLabel = "Ghoul Not Attacking",  priority = NPA.VOICE_PRIO_HIGH },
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
    healPetEnabled              = true,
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
    NPA.ResetNotAttackingState()
end

-- GetHighestPriorityAlert
function DeathKnightUnholy:GetHighestPriorityAlert(db)
    if NPA.PetExists() then
        -- Every check is isolated: one that errors stays unknown for its own alert
        -- only, and the chain below it still runs. Order and priority are unchanged.
        if Check("petInCC",         db.petInCCEnabled,         NPA.PetIsCC)         then return 2 end
        if Check("petPassive",      db.petPassiveEnabled,      NPA.PetIsPassive)    then return 4 end
        if Check("petNotAttacking", db.petNotAttackingEnabled, NPA.PetNotAttacking) then return 5 end
        if Check("healPet",         db.healPetEnabled,         NPA.PetNeedsHealing) then return 3 end
        return nil
    else
        if db.noPetEnabled and not NPA.ShouldSuppressNoPet() then
            return 1
        end
        return nil
    end
end

-- OnEvent
function DeathKnightUnholy:OnEvent(db, event, ...)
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
        NPA.Evaluate()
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
