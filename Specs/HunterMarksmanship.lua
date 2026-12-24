local NPA = _G.NemPetAlerts
if not NPA then return end

local UnitIsDead     = function() return NPA.PetDead() end
local Check          = NPA.Check

-- Spec Constants
local SPEC_ID = 254

-- Spell IDs
local SPELL_UNBREAKABLE_BOND = 1223323     -- SpellID
local SPELL_GROWL            = 2649        -- SpellID
local SPELL_PLAY_DEAD        = 209997      -- SpellID
local SPELL_WAKE_UP          = 210000      -- SpellID

-- State
local state = {
    petFakeDeathActive = nil,
    wakeOverrideUntil  = 0,
    petResurrecting    = false,
}

-- Alert Definitions
local ALERTS = {
    { key = "petDead",         label = "Pet Died",             text = "* PET DIED *",              defaultColor = { r=1.0,    g=0.2039, b=0.1569 }, yOffset = 112, defaultSound = "Hunter: Pet Died",          soundLabel = "Pet Died",            priority = NPA.VOICE_PRIO_CRITICAL },
    { key = "fakeDeath",       label = "Wake Up Pet",          text = "* WAKE UP PET *",           defaultColor = { r=0.7608, g=0.4471, b=1.0    }, yOffset = 140, defaultSound = "Hunter: Wake Up Pet",       soundLabel = "Wake Up Pet",         priority = NPA.VOICE_PRIO_HIGH },
    { key = "noPet",           label = "Call Pet",             text = "* CALL PET *",              defaultColor = { r=0.9098, g=0.4118, b=0.0    }, yOffset =  56, defaultSound = "Hunter: Call Pet",          soundLabel = "Call Pet",            priority = NPA.VOICE_PRIO_CRITICAL },
    { key = "tauntAuto",       label = "Pet Taunt Autocast",   text = "* TURN OFF PET TAUNT *",    defaultColor = { r=0.9059, g=0.2667, b=1.0    }, yOffset =  28, defaultSound = "Hunter: Toggle Pet Taunt",  soundLabel = "Pet Taunt Autocast",  priority = NPA.VOICE_PRIO_HIGH },
    { key = "petInCC",    label = "Pet In CC",            text = "* PET IN CC *",             defaultColor = { r=0.2824, g=0.6549, b=1.0    }, yOffset = -56, defaultSound = "Hunter: Pet in CC",         soundLabel = "Pet CC",              priority = NPA.VOICE_PRIO_CRITICAL },
    { key = "healPet",         label = "Heal Pet",             text = "* HEAL PET *",              defaultColor = { r=0.1882, g=1.0,    b=0.3098 }, yOffset =  84, defaultSound = "Hunter: Heal Pet",          soundLabel = "Heal Pet",            noSound = true },
    { key = "petPassive",      label = "Pet On Passive",       text = "* PET ON PASSIVE *",        defaultColor = { r=1.0,    g=0.5843, b=0.1333 }, yOffset =   0, defaultSound = "Hunter: Pet on Passive",    soundLabel = "Pet On Passive",      priority = NPA.VOICE_PRIO_LOW },
    { key = "petNotAttacking", label = "Pet Not Attacking",    text = "* PET NOT ATTACKING *",     defaultColor = { r=1.0,    g=0.8588, b=0.0    }, yOffset = -28, defaultSound = "Hunter: Pet Not Attacking", soundLabel = "Pet Not Attacking",   priority = NPA.VOICE_PRIO_HIGH },
}

-- Test Slots
local TEST_SLOTS = { [1]=true, [2]=true, [3]=true, [4]=true, [5]=true, [6]=true, [7]=true, [8]=true }

-- Defaults
local DEFAULTS = {
    petDeadEnabled              = true,
    petDeadSoundEnabled         = true,
    petDeadSoundName            = "Hunter: Pet Died",
    fakeDeathEnabled            = true,
    fakeDeathSoundEnabled       = true,
    fakeDeathSoundName          = "Hunter: Wake Up Pet",
    noPetEnabled                = true,
    noPetSoundEnabled           = true,
    noPetSoundName              = "Hunter: Call Pet",
    tauntAutoEnabled            = true,
    tauntAutoSoundEnabled       = true,
    tauntAutoSoundName          = "Hunter: Toggle Pet Taunt",
    petInCCEnabled         = true,
    petInCCSoundEnabled    = true,
    petInCCSoundName       = "Hunter: Pet in CC",
    healPetEnabled              = true,
    petPassiveEnabled           = true,
    petPassiveSoundEnabled      = true,
    petPassiveSoundName         = "Hunter: Pet on Passive",
    petNotAttackingEnabled      = true,
    petNotAttackingSoundEnabled = true,
    petNotAttackingSoundName    = "Hunter: Pet Not Attacking",
}

-- Talent Helpers
local function MMHasPetTalent()
    return NPA.IsSpellKnownByPlayer(SPELL_UNBREAKABLE_BOND)
end

-- Fake Death Detection
local function DetectPetFakeDeathDirect()
    local alive = NPA.PetAlive()
    if alive ~= true then return alive end
    local feigning = NPA.ReadBoolean(UnitIsFeignDeath, "pet")
    if feigning ~= nil then return feigning end
    return NPA.UnitHasAuraSpell("pet", "HELPFUL", SPELL_PLAY_DEAD)
end

local function PetHasPlayDead()
    local alive = NPA.PetAlive()
    if alive ~= true then return alive end
    if state.wakeOverrideUntil > GetTime() then return false end
    if state.feignPending then return true end
    local observed = DetectPetFakeDeathDirect()
    if observed ~= nil then
        state.petFakeDeathActive = observed
        return observed
    end
    return state.petFakeDeathActive
end

-- Growl Detection
local GROWL_IDS = { [SPELL_GROWL] = true }
local function IsGrowlAutocastEnabled()
    return NPA.PetActionEnabled(GROWL_IDS)
end

-- Both reads must hold, kept as one named function so the priority chain can hand it to
-- Check as a single predicate instead of building a closure on every evaluation.
local function ShouldWarnTauntAutocast()
    return NPA.IsTauntGroupConditionMet() and IsGrowlAutocastEnabled()
end

-- Module Table
local HunterMarksmanship = {
    class             = "HUNTER",
    specID            = SPEC_ID,
    specName          = "Marksmanship Hunter",
    alerts            = ALERTS,
    testSlots         = TEST_SLOTS,
    defaults          = DEFAULTS,
    state             = state,
    hasHealPet        = true,
    healPetAlertIndex = 6,

    extraEvents = {
        "PLAYER_MOUNT_DISPLAY_CHANGED",
        "PET_BAR_UPDATE",
        "PET_BAR_UPDATE_USABLE",
        "PET_UI_UPDATE",
        "GROUP_ROSTER_UPDATE",
    },

    extraUnitEvents = {
        { "UNIT_PET", "player" },
        { "UNIT_AURA", "player", "pet" },
        { "UNIT_FLAGS", "player", "pet" },
        { "UNIT_ENTERED_VEHICLE", "player" },
        { "UNIT_EXITED_VEHICLE", "player" },
        { "UNIT_HEALTH", "pet" },
        { "UNIT_MAXHEALTH", "pet" },
        { "UNIT_SPELLCAST_SUCCEEDED", "player", "pet" },
    },
}

-- ShouldRun
function HunterMarksmanship:ShouldRun(db)
    if not db.enabled then return false end
    local specID = NPA.GetSpecID()
    if specID == nil then return nil end
    if specID ~= SPEC_ID then return false end
    return MMHasPetTalent()
end

-- ClearAllState
function HunterMarksmanship:ClearAllState()
    state.petFakeDeathActive = nil
    state.feignPending = false
    state.wakeOverrideUntil  = 0
    state.petResurrecting    = false
    NPA.ResetNotAttackingState()
end

-- GetHighestPriorityAlert
function HunterMarksmanship:GetHighestPriorityAlert(db)
    if not NPA.PetExists() then
        if db.petDeadEnabled and state.petResurrecting and not NPA.ShouldSuppressNoPet() then return 1 end
        if db.noPetEnabled and not NPA.ShouldSuppressNoPet() and MMHasPetTalent() then
            return 3
        end
        return nil
    end

    if NPA.PetAlive() == true then state.petResurrecting = false end

    -- Every check is isolated: one that errors stays unknown for its own alert only,
    -- and the chain below it still runs. Order and priority are unchanged. The state
    -- write stays outside Check, so nothing that mutates module state hides in a pcall.
    if Check("petDead", db.petDeadEnabled, UnitIsDead, "pet") then
        state.petResurrecting = true
        return 1
    end
    if Check("fakeDeath",       db.fakeDeathEnabled,       PetHasPlayDead)          then return 2 end
    if Check("tauntAuto",       db.tauntAutoEnabled,       ShouldWarnTauntAutocast) then return 4 end
    if Check("petInCC",         db.petInCCEnabled,         NPA.PetIsCC)             then return 5 end
    if Check("petNotAttacking", db.petNotAttackingEnabled, NPA.PetNotAttacking)     then return 8 end
    if Check("petPassive",      db.petPassiveEnabled,      NPA.PetIsPassive)        then return 7 end
    if Check("healPet",         db.healPetEnabled,         NPA.PetNeedsHealing)     then return 6 end

    return nil
end

-- OnEvent
function HunterMarksmanship:OnEvent(db, event, ...)
    if event == "UNIT_PET" then
        local unit = ...
        if unit == "player" then
            state.petFakeDeathActive = nil
            state.feignPending = false
            NPA.CancelDeferred("wake")
            NPA.CancelDeferred("feign-settle")
            state.wakeOverrideUntil  = 0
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
        if unit == "pet" and state.wakeOverrideUntil <= GetTime() then
            state.petFakeDeathActive = DetectPetFakeDeathDirect()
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
        local unitTarget, _, spellID = ...
        if unitTarget ~= "pet" and unitTarget ~= "player" then return true end
        if issecretvalue(spellID) or type(spellID) ~= "number" then
            if unitTarget == "player" then
                state.petFakeDeathActive = nil
                state.feignPending = false
                state.wakeOverrideUntil = 0
                NPA.CancelDeferred("wake")
                NPA.CancelDeferred("feign-settle")
                NPA.Evaluate()
            elseif state.wakeOverrideUntil <= GetTime() then
                state.petFakeDeathActive = nil
                state.feignPending = false
                NPA.CancelDeferred("feign-settle")
                NPA.Evaluate()
            end
            return true
        end
        if spellID == SPELL_PLAY_DEAD then
            NPA.CancelDeferred("wake")
            state.petFakeDeathActive = true
            state.feignPending = true
            state.wakeOverrideUntil = 0
            NPA.Evaluate()
            NPA.Defer("feign-settle", 0.1, function()
                state.feignPending = false
                NPA.Evaluate()
            end)
        elseif spellID == SPELL_WAKE_UP then
            state.petFakeDeathActive = false
            state.feignPending = false
            NPA.CancelDeferred("wake")
            NPA.CancelDeferred("feign-settle")
            state.wakeOverrideUntil  = GetTime() + 1.5
            -- Reevaluate the resolved fake-death fact, not the unrelated slot.
            NPA.Evaluate()
            NPA.ScheduleEvaluate(0.1)
            NPA.Defer("wake", 1.6, function()
                state.wakeOverrideUntil = 0
                NPA.Evaluate()
            end)
        end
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
        state.feignPending = false
        NPA.CancelDeferred("feign-settle")
        state.petFakeDeathActive = DetectPetFakeDeathDirect()
        NPA.ResetNotAttackingState()
        NPA.Evaluate()
        return true
    end

    return false
end

-- Debug
function HunterMarksmanship:Debug(db)
    local ok, err = pcall(function()
        NPA.Msg("spec=Marksmanship"
            .. "  hasPetTalent=" .. tostring(MMHasPetTalent())
            .. "  fakeDeath=" .. tostring(state.petFakeDeathActive)
            .. "  petRes=" .. tostring(state.petResurrecting)
            .. "  specID=" .. tostring(NPA.GetSpecID()))
    end)
    if not ok then NPA.Msg("ERROR(hunter_mm): " .. tostring(err)) end
end

-- Register
NPA:RegisterSpec("HunterMarksmanship", HunterMarksmanship)
