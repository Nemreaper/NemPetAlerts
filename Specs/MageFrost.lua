local NPA = _G.NemPetAlerts
if not NPA then return end

local UnitIsDead     = function() return NPA.PetDead() end
local Check          = NPA.Check

-- Spec Constants
local SPEC_ID = 64

-- Spell IDs
local SPELL_SUMMON_WATER_ELEMENTAL = 31687        -- SpellID

-- State
local state = {
    petResurrecting = false,
}

-- Alert Definitions
local ALERTS = {
    { key = "petDead",         label = "Water Ele Died",          text = "* WATER ELE DIED *",          defaultColor = { r=1.0,    g=0.2039, b=0.1569 }, yOffset =  84, defaultSound = "Mage: Water Ele Died",          soundLabel = "Water Ele Died",          priority = NPA.VOICE_PRIO_CRITICAL },
    { key = "noPet",           label = "Summon Water Ele",        text = "* SUMMON WATER ELE *",        defaultColor = { r=0.9098, g=0.4118, b=0.0    }, yOffset =  28, defaultSound = "Mage: Summon Water Ele",        soundLabel = "Summon Water Ele",        priority = NPA.VOICE_PRIO_CRITICAL },
    { key = "petInCC",    label = "Water Ele In CC",         text = "* WATER ELE IN CC *",         defaultColor = { r=0.2824, g=0.6549, b=1.0    }, yOffset = -56, defaultSound = "Mage: Water Ele in CC",         soundLabel = "Water Ele CC",            priority = NPA.VOICE_PRIO_CRITICAL },
    { key = "healPet",         label = "Water Ele Health Low",    text = "* WATER ELE HEALTH LOW *",    defaultColor = { r=0.1882, g=1.0,    b=0.3098 }, yOffset =  56, defaultSound = "Mage: Water Ele Health Low",    soundLabel = "Water Ele Health Low",    noSound = true },
    { key = "petPassive",      label = "Water Ele On Passive",    text = "* WATER ELE ON PASSIVE *",    defaultColor = { r=1.0,    g=0.5843, b=0.1333 }, yOffset =   0, defaultSound = "Mage: Water Ele on Passive",    soundLabel = "Water Ele On Passive",    priority = NPA.VOICE_PRIO_LOW },
    { key = "petNotAttacking", label = "Water Ele Not Attacking", text = "* WATER ELE NOT ATTACKING *", defaultColor = { r=1.0,    g=0.8588, b=0.0    }, yOffset = -28, defaultSound = "Mage: Water Ele Not Attacking", soundLabel = "Water Ele Not Attacking", priority = NPA.VOICE_PRIO_HIGH },
}

-- Test Slots
local TEST_SLOTS = { [1]=true, [2]=true, [3]=true, [4]=true, [5]=true, [6]=true }

-- Defaults
local DEFAULTS = {
    petDeadEnabled              = true,
    petDeadSoundEnabled         = true,
    petDeadSoundName            = "Mage: Water Ele Died",
    noPetEnabled                = true,
    noPetSoundEnabled           = true,
    noPetSoundName              = "Mage: Summon Water Ele",
    petInCCEnabled         = true,
    petInCCSoundEnabled    = true,
    petInCCSoundName       = "Mage: Water Ele in CC",
    healPetEnabled              = false,
    petPassiveEnabled           = true,
    petPassiveSoundEnabled      = true,
    petPassiveSoundName         = "Mage: Water Ele on Passive",
    petNotAttackingEnabled      = true,
    petNotAttackingSoundEnabled = true,
    petNotAttackingSoundName    = "Mage: Water Ele Not Attacking",
}

-- Module Table
local MageFrost = {
    class             = "MAGE",
    specID            = SPEC_ID,
    specName          = "Frost Mage",
    alerts            = ALERTS,
    testSlots         = TEST_SLOTS,
    defaults          = DEFAULTS,
    state             = state,
    hasHealPet        = true,
    healPetAlertIndex = 4,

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
function MageFrost:ShouldRun(db)
    if not db.enabled then return false end
    local specID = NPA.GetSpecID()
    if specID == nil then return nil end
    if specID ~= SPEC_ID then return false end
    return NPA.IsSpellKnownByPlayer(SPELL_SUMMON_WATER_ELEMENTAL)
end

-- OnActivate
function MageFrost:OnActivate(db)
    if NPA.PetAlive() ~= true then
        NPA.ScheduleEvaluate(0.5)
    end
end

-- ClearAllState
function MageFrost:ClearAllState()
    state.petResurrecting = false
    NPA.ResetNotAttackingState()
end

-- GetHighestPriorityAlert
function MageFrost:GetHighestPriorityAlert(db)
    if NPA.PetExists() then
        if NPA.PetAlive() == true then state.petResurrecting = false end
        -- Every check is isolated: one that errors stays unknown for its own alert
        -- only, and the chain below it still runs. Order and priority are unchanged.
        -- The state write stays outside Check, so nothing that mutates module state
        -- hides in a pcall.
        if Check("petDead", db.petDeadEnabled, UnitIsDead, "pet") then
            state.petResurrecting = true
            return 1
        end
        if Check("petInCC",         db.petInCCEnabled,         NPA.PetIsCC)         then return 3 end
        if Check("petNotAttacking", db.petNotAttackingEnabled, NPA.PetNotAttacking) then return 6 end
        if Check("petPassive",      db.petPassiveEnabled,      NPA.PetIsPassive)    then return 5 end
        if Check("healPet",         db.healPetEnabled,         NPA.PetNeedsHealing) then return 4 end
        return nil
    else
        if db.petDeadEnabled and state.petResurrecting and not NPA.ShouldSuppressNoPet() then return 1 end
        if db.noPetEnabled and not NPA.ShouldSuppressNoPet() then
            return 2
        end
        return nil
    end
end

-- OnEvent
function MageFrost:OnEvent(db, event, ...)
    if event == "UNIT_PET" then
        local unit = ...
        if unit == "player" then
            if NPA.PetAlive() == true then
                state.petResurrecting = false
            end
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
function MageFrost:Debug(db)
    local ok, err = pcall(function()
        NPA.Msg("spec=Frost"
            .. "  hasSummon=" .. tostring(NPA.IsSpellKnownByPlayer(SPELL_SUMMON_WATER_ELEMENTAL))
            .. "  petRes=" .. tostring(state.petResurrecting)
            .. "  specID=" .. tostring(NPA.GetSpecID()))
    end)
    if not ok then NPA.Msg("ERROR(mage_frost): " .. tostring(err)) end
end

-- Register
NPA:RegisterSpec("MageFrost", MageFrost)
