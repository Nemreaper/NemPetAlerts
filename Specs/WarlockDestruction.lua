local NPA = _G.NemPetAlerts
if not NPA then return end

local UnitIsDead     = function() return NPA.PetDead() end
local Check          = NPA.Check

-- Spec Constants
local SPEC_ID = 267

-- Spell IDs
local SPELL_GRIMOIRE_OF_SACRIFICE = 108503        -- SpellID
local SPELL_SAC_BUFF              = 196099        -- SpellID
local TAUNT_SPELL_IDS = {
    [17735]  = true,   -- SpellID
    [112042] = true,   -- SpellID
    [134477] = true,   -- SpellID
}

-- State
local state = {
    petResurrecting = false,
    sacGraceUntil   = 0,
}

-- Alert Definitions
local ALERTS = {
    { key = "petDead",         label = "Demon Died",             text = "* DEMON DIED *",             defaultColor = { r=1.0,    g=0.2039, b=0.1569 }, yOffset = 112, defaultSound = "Warlock: Demon Died",          soundLabel = "Demon Died",          priority = NPA.VOICE_PRIO_CRITICAL },
    { key = "sacrificeDemon",       label = "Sacrifice Demon",        text = "* SACRIFICE DEMON *",        defaultColor = { r=0.7608, g=0.4471, b=1.0    }, yOffset = 140, defaultSound = "Warlock: Sacrifice Demon",     soundLabel = "Sacrifice Demon",     priority = NPA.VOICE_PRIO_NORMAL },
    { key = "noPet",           label = "Summon Demon",           text = "* SUMMON DEMON *",           defaultColor = { r=0.9098, g=0.4118, b=0.0    }, yOffset =  56, defaultSound = "Warlock: Summon Demon",        soundLabel = "Summon Demon",        priority = NPA.VOICE_PRIO_CRITICAL },
    { key = "tauntAuto",       label = "Demon Taunt Autocast",   text = "* TURN OFF DEMON TAUNT *",   defaultColor = { r=0.9059, g=0.2667, b=1.0    }, yOffset =  28, defaultSound = "Warlock: Toggle Demon Taunt",  soundLabel = "Demon Taunt",         priority = NPA.VOICE_PRIO_HIGH },
    { key = "petInCC",    label = "Demon In CC",            text = "* DEMON IN CC *",            defaultColor = { r=0.2824, g=0.6549, b=1.0    }, yOffset = -56, defaultSound = "Warlock: Demon in CC",         soundLabel = "Demon CC",            priority = NPA.VOICE_PRIO_CRITICAL },
    { key = "healPet",         label = "Heal Demon",             text = "* HEAL DEMON *",             defaultColor = { r=0.1882, g=1.0,    b=0.3098 }, yOffset =  84, defaultSound = "Warlock: Heal Demon",          soundLabel = "Heal Demon",          noSound = true },
    { key = "petPassive",      label = "Demon On Passive",       text = "* DEMON ON PASSIVE *",       defaultColor = { r=1.0,    g=0.5843, b=0.1333 }, yOffset =   0, defaultSound = "Warlock: Demon on Passive",    soundLabel = "Demon On Passive",    priority = NPA.VOICE_PRIO_LOW },
    { key = "petNotAttacking", label = "Demon Not Attacking",    text = "* DEMON NOT ATTACKING *",    defaultColor = { r=1.0,    g=0.8588, b=0.0    }, yOffset = -28, defaultSound = "Warlock: Demon Not Attacking", soundLabel = "Demon Not Attacking", priority = NPA.VOICE_PRIO_HIGH },
}

-- Test Slots
local TEST_SLOTS = { [1]=true, [2]=true, [3]=true, [4]=true, [5]=true, [6]=true, [7]=true, [8]=true }

-- Defaults
local DEFAULTS = {
    petDeadEnabled              = true,
    petDeadSoundEnabled         = true,
    petDeadSoundName            = "Warlock: Demon Died",
    sacrificeDemonEnabled            = true,
    sacrificeDemonSoundEnabled       = true,
    sacrificeDemonSoundName          = "Warlock: Sacrifice Demon",
    noPetEnabled                = true,
    noPetSoundEnabled           = true,
    noPetSoundName              = "Warlock: Summon Demon",
    tauntAutoEnabled            = true,
    tauntAutoSoundEnabled       = true,
    tauntAutoSoundName          = "Warlock: Toggle Demon Taunt",
    petInCCEnabled         = true,
    petInCCSoundEnabled    = true,
    petInCCSoundName       = "Warlock: Demon in CC",
    healPetEnabled              = true,
    petPassiveEnabled           = true,
    petPassiveSoundEnabled      = true,
    petPassiveSoundName         = "Warlock: Demon on Passive",
    petNotAttackingEnabled      = true,
    petNotAttackingSoundEnabled = true,
    petNotAttackingSoundName    = "Warlock: Demon Not Attacking",
}

-- Sacrifice Buff Detection
local function IsWarlockSacBuffActive()
    return NPA.UnitHasAuraSpell("player", "HELPFUL", SPELL_SAC_BUFF)
end

-- Taunt Autocast Detection
local function IsWarlockPetTauntAutocastEnabled()
    return NPA.PetActionEnabled(TAUNT_SPELL_IDS)
end

-- Both reads must hold, kept as one named function so the priority chain can hand it to
-- Check as a single predicate instead of building a closure on every evaluation.
local function ShouldWarnTauntAutocast()
    return NPA.IsTauntGroupConditionMet() and IsWarlockPetTauntAutocastEnabled()
end

-- Module Table
local WarlockDestruction = {
    class             = "WARLOCK",
    specID            = SPEC_ID,
    specName          = "Destruction Warlock",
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
        { "UNIT_SPELLCAST_SUCCEEDED", "player" },
    },
}

-- ShouldRun
function WarlockDestruction:ShouldRun(db)
    if not db.enabled then return false end
    local specID = NPA.GetSpecID()
    if specID == nil then return nil end
    return specID == SPEC_ID
end

-- ClearAllState
function WarlockDestruction:ClearAllState()
    state.petResurrecting = false
    state.sacGraceUntil   = 0
    NPA.CancelDeferred("sacrifice-grace")
    NPA.ResetNotAttackingState()
end

-- Sacrifice uncertainty cannot negate separately proven facts about a living pet.
-- No combat aura fallback: only the dependent summon/sacrifice decisions stay unknown.
local function SelectIndependentLivingWarning(db)
    NPA.unknownChecks.sacrificeDemon = true
    NPA.unknownChecks.noPet = true
    if NPA.PetAlive() ~= true then
        NPA.unknownChecks.petDead = true
        return nil
    end
    if Check("tauntAuto", db.tauntAutoEnabled, ShouldWarnTauntAutocast) then return 4 end
    if Check("petInCC", db.petInCCEnabled, NPA.PetIsCC) then return 5 end
    if Check("petNotAttacking", db.petNotAttackingEnabled, NPA.PetNotAttacking) then return 8 end
    if Check("petPassive", db.petPassiveEnabled, NPA.PetIsPassive) then return 7 end
    return nil
end

-- GetHighestPriorityAlert
function WarlockDestruction:GetHighestPriorityAlert(db)
    local sacrificeKnown = NPA.IsSpellKnownByPlayer(SPELL_GRIMOIRE_OF_SACRIFICE)
    if sacrificeKnown == nil then return SelectIndependentLivingWarning(db) end
    if sacrificeKnown == false or NPA.PetAlive() == false then
        NPA.checkEvidence.sacrificeDemon = false
    end
    if sacrificeKnown then
        local sacrificed = IsWarlockSacBuffActive()
        if sacrificed == nil then return SelectIndependentLivingWarning(db) end
        if sacrificed then
            NPA.checkEvidence.sacrificeDemon = false
            return nil
        end
        if not NPA.PetExists() then
            if NPA.ReadBoolean(InCombatLockdown) ~= false or GetTime() < state.sacGraceUntil then
                return nil
            end
            if not NPA.ShouldSuppressNoPet() then
                return db.noPetEnabled and 3 or nil
            end
            return nil
        elseif UnitIsDead("pet") then
            if NPA.ReadBoolean(InCombatLockdown) ~= false or GetTime() < state.sacGraceUntil then
                return nil
            end
        else
            -- Isolated the same way as the main chain below. The surrounding Grimoire of
            -- Sacrifice branch stays control flow, not a priority entry.
            if Check("tauntAuto",       db.tauntAutoEnabled,       ShouldWarnTauntAutocast) then return 4 end
            if Check("petInCC",         db.petInCCEnabled,         NPA.PetIsCC)             then return 5 end
            if Check("petNotAttacking", db.petNotAttackingEnabled, NPA.PetNotAttacking)     then return 8 end
            if Check("petPassive",      db.petPassiveEnabled,      NPA.PetIsPassive)        then return 7 end
            if db.sacrificeDemonEnabled then return 2 end
            return nil
        end
    end

    if not NPA.PetExists() then
        if db.petDeadEnabled and state.petResurrecting and not NPA.ShouldSuppressNoPet() then return 1 end
        if db.noPetEnabled and not NPA.ShouldSuppressNoPet() then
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
    if Check("tauntAuto",       db.tauntAutoEnabled,       ShouldWarnTauntAutocast) then return 4 end
    if Check("petInCC",         db.petInCCEnabled,         NPA.PetIsCC)             then return 5 end
    if Check("petNotAttacking", db.petNotAttackingEnabled, NPA.PetNotAttacking)     then return 8 end
    if Check("petPassive",      db.petPassiveEnabled,      NPA.PetIsPassive)        then return 7 end
    if Check("healPet",         db.healPetEnabled,         NPA.PetNeedsHealing)     then return 6 end

    return nil
end

-- OnEvent
function WarlockDestruction:OnEvent(db, event, ...)
    if event == "UNIT_SPELLCAST_SUCCEEDED" then
        local unit, _, spellID = ...
        if unit == "player" and not NPA.issecretvalue(spellID)
            and type(spellID) == "number" and spellID == SPELL_GRIMOIRE_OF_SACRIFICE then
            state.sacGraceUntil = GetTime() + 1.5
            NPA.Defer("sacrifice-grace", 1.5, NPA.Evaluate)
            NPA.Evaluate()
        end
        return true
    end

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
        if NPA.IsSpellKnownByPlayer(SPELL_GRIMOIRE_OF_SACRIFICE) then
            state.sacGraceUntil = GetTime() + 1.5
            NPA.Defer("sacrifice-grace", 1.5, NPA.Evaluate)
        end
        NPA.Evaluate()
        return true
    end

    return false
end

-- Debug
function WarlockDestruction:Debug(db)
    local ok, err = pcall(function()
        NPA.Msg("spec=Destruction"
            .. "  sacTalent=" .. tostring(NPA.IsSpellKnownByPlayer(SPELL_GRIMOIRE_OF_SACRIFICE))
            .. "  sacBuff=" .. tostring(IsWarlockSacBuffActive())
            .. "  specID=" .. tostring(NPA.GetSpecID()))
    end)
    if not ok then NPA.Msg("ERROR(warlock_dest): " .. tostring(err)) end
end

-- Register
NPA:RegisterSpec("WarlockDestruction", WarlockDestruction)
