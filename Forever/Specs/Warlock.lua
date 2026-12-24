local NPA = rawget(_G, "NemPetAlerts")
local projectID, camelotID = rawget(_G, "WOW_PROJECT_ID"), rawget(_G, "WOW_PROJECT_CAMELOT")
if type(NPA) ~= "table" or projectID == nil or projectID ~= camelotID then return end

local Forever = NPA.Forever
local Talents = NPA.ForeverTalents
if not (Forever and Talents) then return end

local UnitIsDead     = function() return NPA.PetDead() end
local Check          = NPA.Check
local IsAccessible   = Forever.IsAccessible
local DebugValue     = Forever.DebugValue

-- Spec Constants
local SPEC_ID = Forever.SPEC_IDS.WARLOCK

-- Spell IDs
local SAC_BUFF_IDS = {
    [18789] = true,   -- SpellID
    [18790] = true,   -- SpellID
    [18791] = true,   -- SpellID
    [18792] = true,   -- SpellID
}
local TAUNT_SPELL_IDS = {
    [3716]  = true,   -- SpellID
    [7809]  = true,   -- SpellID
    [7810]  = true,   -- SpellID
    [7811]  = true,   -- SpellID
    [11774] = true,   -- SpellID
    [11775] = true,   -- SpellID
    [17735] = true,   -- SpellID
    [17750] = true,   -- SpellID
    [17751] = true,   -- SpellID
    [17752] = true,   -- SpellID
}
local SUMMON_SPELL_IDS = {
    688, 697, 712, 713, 691,   -- SpellID
}

-- Talents
local TALENT_SACRIFICE = "demonicSacrifice"
local TALENT_SOUL_LINK = "soulLink"
local TALENT_PACT      = "demonicPact"
local SACRIFICE_SPELL  = 18788       -- SpellID
local SACRIFICE_NODE   = 105900
local SACRIFICE_ENTRY  = 130630
local SOUL_LINK_SPELL  = 19028       -- SpellID
local SOUL_LINK_NODE   = 105892
local SOUL_LINK_ENTRY  = 130622
local PACT_SPELL       = 425464      -- SpellID
local PACT_NODE        = 105890
local PACT_ENTRY       = 130620
local CLASS_TREE       = 1116
Talents.Register(TALENT_SACRIFICE, SACRIFICE_NODE, SACRIFICE_ENTRY, { SACRIFICE_SPELL }, "WARLOCK", CLASS_TREE)
Talents.Register(TALENT_SOUL_LINK, SOUL_LINK_NODE, SOUL_LINK_ENTRY, { SOUL_LINK_SPELL }, "WARLOCK", CLASS_TREE)
Talents.Register(TALENT_PACT, PACT_NODE, PACT_ENTRY, { PACT_SPELL }, "WARLOCK", CLASS_TREE)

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
    { key = "petInCC",    label = "Demon In CC",            text = "* DEMON IN CC *",            defaultColor = { r=0.2824, g=0.6549, b=1.0    }, yOffset = -56, defaultSound = "Warlock: Demon in CC",         soundLabel = "Demon CC",            priority = NPA.VOICE_PRIO_CRITICAL, noSound = true },
    { key = "healPet",         label = "Heal Demon",             text = "* HEAL DEMON *",             defaultColor = { r=0.1882, g=1.0,    b=0.3098 }, yOffset =  84, defaultSound = "Warlock: Heal Demon",          soundLabel = "Heal Demon",          noSound = true },
    { key = "petPassive",      label = "Demon On Passive",       text = "* DEMON ON PASSIVE *",       defaultColor = { r=1.0,    g=0.5843, b=0.1333 }, yOffset =   0, defaultSound = "Warlock: Demon on Passive",    soundLabel = "Demon On Passive",    priority = NPA.VOICE_PRIO_LOW },
    { key = "petNotAttacking", label = "Demon Not Attacking",    text = "* DEMON NOT ATTACKING *",    defaultColor = { r=1.0,    g=0.8588, b=0.0    }, yOffset = -28, defaultSound = "Warlock: Demon Not Attacking", soundLabel = "Demon Not Attacking", priority = NPA.VOICE_PRIO_HIGH },
    { key = "lowSoulShards",   label = "Low Soul Shards",        text = "* LOW SOUL SHARDS *",        defaultColor = { r=0.68,   g=0.45,   b=1.0    }, yOffset = 168, defaultSound = "Warlock: Low Soul Shards",     soundLabel = "Low Soul Shards",     priority = NPA.VOICE_PRIO_LOW },
}

-- Test Slots
local TEST_SLOTS = { [1]=true, [2]=true, [3]=true, [4]=true, [5]=true, [6]=true, [7]=true, [8]=true, [9]=true }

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
    petInCCSoundEnabled    = false,
    petInCCSoundName       = "Warlock: Demon in CC",
    healPetEnabled              = true,
    petPassiveEnabled           = true,
    petPassiveSoundEnabled      = true,
    petPassiveSoundName         = "Warlock: Demon on Passive",
    petNotAttackingEnabled      = true,
    petNotAttackingSoundEnabled = true,
    petNotAttackingSoundName    = "Warlock: Demon Not Attacking",
    lowSoulShardsEnabled        = false,
    lowSoulShardsSoundEnabled   = true,
    lowSoulShardsSoundName      = "Warlock: Low Soul Shards",
}

local ITEM_SOUL_SHARD = 6265
local LOW_SOUL_SHARDS_THRESHOLD = 3
local DRAIN_SOUL_RANK_IDS = { 1120, 8288, 8289, 11675 } -- SpellID

local function AnyDrainSoulKnown()
    for _, spellID in ipairs(DRAIN_SOUL_RANK_IDS) do
        if NPA.IsSpellKnownByPlayer(spellID) == true then return true end
    end
    return false
end

local function WarlockNeedsSoulShards()
    if NPA.ReadBoolean(InCombatLockdown) ~= false then return false end
    for _, read in ipairs({ { IsMounted }, { UnitOnTaxi, "player" }, { UnitInVehicle, "player" },
        { UnitIsDeadOrGhost, "player" } }) do
        if NPA.ReadBoolean(read[1], read[2]) ~= false then return false end
    end
    if not AnyDrainSoulKnown() then return false end
    local cItem = rawget(_G, "C_Item")
    local getItemCount = type(cItem) == "table" and cItem.GetItemCount
    if type(getItemCount) ~= "function" then return false end
    local ok, count = pcall(getItemCount, ITEM_SOUL_SHARD)
    if not ok or not IsAccessible(count) or type(count) ~= "number" or count < 0 then
        return false
    end
    return count < LOW_SOUL_SHARDS_THRESHOLD
end

-- Sacrifice Buff Detection
-- One aura pass covers every demon's buff.
local function IsWarlockSacBuffActive()
    local auras = NPA.ReadUnitAuras("player", "HELPFUL")
    if not auras then return nil end
    local unknown = false
    for _, aura in ipairs(auras) do
        if IsAccessible(aura) and type(aura) == "table" then
            local id = aura.spellId
            if IsAccessible(id) and type(id) == "number" then
                if SAC_BUFF_IDS[id] then return true end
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

-- Sacrifice is the Destruction-style flow only when Soul Link does not want the demon kept
-- out, which Pact overrides. Any unproven talent leaves the decision UNKNOWN.
local function SacrificeKnown()
    local sacrifice = Talents.IsTaken(TALENT_SACRIFICE)
    local soulLink  = Talents.IsTaken(TALENT_SOUL_LINK)
    local pact      = Talents.IsTaken(TALENT_PACT)
    if sacrifice == false then return false, pact end
    local keepsDemon
    if soulLink == false or pact == true then
        keepsDemon = false
    elseif soulLink == true and pact == false then
        keepsDemon = true
    end
    if keepsDemon == true then return false, pact end
    if sacrifice == nil or keepsDemon == nil then return nil, pact end
    return true, pact
end

local function AnySummonKnown()
    local sawUnknown = false
    for _, spellID in ipairs(SUMMON_SPELL_IDS) do
        local known = NPA.IsSpellKnownByPlayer(spellID)
        if known == true then return true end
        if known == nil then sawUnknown = true end
    end
    if sawUnknown then return nil end
    return false
end

-- A known "no summon" is a Warlock below the first summon, not a missing demon.
local function SummonDemonSlot()
    local known = AnySummonKnown()
    if known == nil then NPA.unknownChecks.noPet = true; return nil end
    if known == false then NPA.checkEvidence.noPet = false; return nil end
    return 3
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
local WarlockForever = {
    class             = "WARLOCK",
    specID            = SPEC_ID,
    specName          = "Forever Warlock",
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
        "BAG_UPDATE_DELAYED",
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
function WarlockForever:ShouldRun(db)
    if not db.enabled then return false end
    local specID = NPA.GetSpecID()
    if specID == nil then return nil end
    return specID == SPEC_ID
end

-- ClearAllState
function WarlockForever:ClearAllState()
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
function WarlockForever:GetHighestPriorityAlert(db)
    local sacrificeKnown, pact = SacrificeKnown()
    if sacrificeKnown == nil then return SelectIndependentLivingWarning(db) end
    if sacrificeKnown == false or NPA.PetAlive() == false then
        NPA.checkEvidence.sacrificeDemon = false
    end
    if sacrificeKnown then
        local sacrificed = IsWarlockSacBuffActive()
        if sacrificed == nil then return SelectIndependentLivingWarning(db) end
        if sacrificed then
            -- Pact keeps the buff with a demon out, so a missing demon is still worth a summon.
            if pact == nil then return SelectIndependentLivingWarning(db) end
            NPA.checkEvidence.sacrificeDemon = false
            if not pact then
                if Check("lowSoulShards", db.lowSoulShardsEnabled, WarlockNeedsSoulShards) then return 9 end
                return nil
            end
        end
        if not NPA.PetExists() then
            if sacrificed and pact and db.petDeadEnabled and state.petResurrecting
                and not NPA.ShouldSuppressNoPet() then
                return 1
            end
            if NPA.ReadBoolean(InCombatLockdown) ~= false or GetTime() < state.sacGraceUntil then
                return nil
            end
            if not NPA.ShouldSuppressNoPet() then
                return db.noPetEnabled and SummonDemonSlot() or nil
            end
            return nil
        elseif UnitIsDead("pet") then
            if not (sacrificed and pact)
                and (NPA.ReadBoolean(InCombatLockdown) ~= false or GetTime() < state.sacGraceUntil) then
                return nil
            end
        elseif not sacrificed then
            -- Isolated the same way as the main chain below. The surrounding Demonic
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
            local slot = SummonDemonSlot()
            if slot then return slot end
        end
        if Check("lowSoulShards", db.lowSoulShardsEnabled, WarlockNeedsSoulShards) then return 9 end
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
    if Check("lowSoulShards",   db.lowSoulShardsEnabled,   WarlockNeedsSoulShards)  then return 9 end
    if Check("healPet",         db.healPetEnabled,         NPA.PetNeedsHealing)     then return 6 end

    return nil
end

-- OnEvent
function WarlockForever:OnEvent(db, event, ...)
    if event == "UNIT_SPELLCAST_SUCCEEDED" then
        local unit, _, spellID = ...
        if unit == "player" and IsAccessible(spellID)
            and type(spellID) == "number" and spellID == SACRIFICE_SPELL then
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
        if Talents.IsTaken(TALENT_SACRIFICE) then
            state.sacGraceUntil = GetTime() + 1.5
            NPA.Defer("sacrifice-grace", 1.5, NPA.Evaluate)
        end
        NPA.Evaluate()
        return true
    end

    return false
end

-- Debug
function WarlockForever:Debug(db)
    local ok, err = pcall(function()
        local sacrificeKnown, pact = SacrificeKnown()
        NPA.Msg(Forever.DebugSpecLine())
        NPA.Msg(Talents.DebugLine({ TALENT_SACRIFICE, TALENT_SOUL_LINK, TALENT_PACT }))
        NPA.Msg("spec=WarlockForever"
            .. "  sacrificeFlow=" .. tostring(sacrificeKnown)
            .. "  pact=" .. tostring(pact)
            .. "  sacBuff=" .. DebugValue(IsWarlockSacBuffActive())
            .. "  summonKnown=" .. DebugValue(AnySummonKnown())
            .. "  petExists=" .. DebugValue(NPA.PetExists())
            .. "  petDead=" .. DebugValue(NPA.PetDead())
            .. "  petRes=" .. tostring(state.petResurrecting)
            .. "  graceLeft=" .. string.format("%.1f", math.max(0, state.sacGraceUntil - GetTime()))
            .. "  specID=" .. DebugValue(NPA.GetSpecID()))
    end)
    if not ok then NPA.Msg("ERROR(warlock_forever): " .. tostring(err)) end
end

-- Register
NPA:RegisterSpec("WarlockForever", WarlockForever)
