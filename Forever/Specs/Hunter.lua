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
local SPEC_ID = Forever.SPEC_IDS.HUNTER

-- Spell IDs
local SPELL_CALL_PET  = 883         -- SpellID
local SPELL_FEED_PET_EFFECT = 1539  -- SpellID
local GROWL_RANK_IDS = {
    2649, 14916, 14917, 14918, 14919, 14920, 14921,   -- SpellID
}

-- Talents
local TALENT_LONE_WOLF = "loneWolf"
local LONE_WOLF_SPELL  = 415370      -- SpellID
local LONE_WOLF_NODE   = 105007
local LONE_WOLF_ENTRY  = 129671
local CLASS_TREE       = 1091
Talents.Register(TALENT_LONE_WOLF, LONE_WOLF_NODE, LONE_WOLF_ENTRY, { LONE_WOLF_SPELL }, "HUNTER", CLASS_TREE)

-- Blizzard's PetHappiness.lua: 1 Unhappy, 2 Content, 3 Happy.
local HAPPINESS_UNHAPPY = 1
local HAPPINESS_CONTENT = 2
local HAPPINESS_HAPPY   = 3
local LOW_AMMO_THRESHOLD = 200

-- State
local state = {
    petResurrecting    = false,
}

-- Alert Definitions
local ALERTS = {
    { key = "petDead",         label = "Pet Died",             text = "* PET DIED *",              defaultColor = { r=1.0,    g=0.2039, b=0.1569 }, yOffset = 112, defaultSound = "Hunter: Pet Died",          soundLabel = "Pet Died",            priority = NPA.VOICE_PRIO_CRITICAL },
    { key = "noPet",           label = "Call Pet",             text = "* CALL PET *",              defaultColor = { r=0.9098, g=0.4118, b=0.0    }, yOffset =  56, defaultSound = "Hunter: Call Pet",          soundLabel = "Call Pet",            priority = NPA.VOICE_PRIO_CRITICAL },
    { key = "tauntAuto",       label = "Pet Taunt Autocast",   text = "* TURN OFF PET TAUNT *",    defaultColor = { r=0.9059, g=0.2667, b=1.0    }, yOffset =  28, defaultSound = "Hunter: Toggle Pet Taunt",  soundLabel = "Pet Taunt Autocast",  priority = NPA.VOICE_PRIO_HIGH },
    { key = "petInCC",    label = "Pet In CC",            text = "* PET IN CC *",             defaultColor = { r=0.2824, g=0.6549, b=1.0    }, yOffset = -56, defaultSound = "Hunter: Pet in CC",         soundLabel = "Pet CC",              priority = NPA.VOICE_PRIO_CRITICAL, noSound = true },
    { key = "healPet",         label = "Heal Pet",             text = "* HEAL PET *",              defaultColor = { r=0.1882, g=1.0,    b=0.3098 }, yOffset =  84, defaultSound = "Hunter: Heal Pet",          soundLabel = "Heal Pet",            noSound = true },
    { key = "petPassive",      label = "Pet On Passive",       text = "* PET ON PASSIVE *",        defaultColor = { r=1.0,    g=0.5843, b=0.1333 }, yOffset =   0, defaultSound = "Hunter: Pet on Passive",    soundLabel = "Pet On Passive",      priority = NPA.VOICE_PRIO_LOW },
    { key = "petNotAttacking", label = "Pet Not Attacking",    text = "* PET NOT ATTACKING *",     defaultColor = { r=1.0,    g=0.8588, b=0.0    }, yOffset = -28, defaultSound = "Hunter: Pet Not Attacking", soundLabel = "Pet Not Attacking",   priority = NPA.VOICE_PRIO_HIGH },
    { key = "feedPet",         label = "Feed Pet",             text = "* FEED PET *",              defaultColor = { r=0.4588, g=0.8510, b=0.8039 }, yOffset = 140, defaultSound = "Hunter: Feed Pet",          soundLabel = "Feed Pet",            priority = NPA.VOICE_PRIO_LOW },
    { key = "lowAmmo",         label = "Low Ammo",             text = "* LOW AMMO *",              defaultColor = { r=1.0,    g=0.65,   b=0.2    }, yOffset = 168, defaultSound = "Hunter: Low Ammo",          soundLabel = "Low Ammo",            priority = NPA.VOICE_PRIO_LOW },
}

-- Test Slots
local TEST_SLOTS = { [1]=true, [2]=true, [3]=true, [4]=true, [5]=true, [6]=true, [7]=true, [8]=true, [9]=true }

-- Defaults
local DEFAULTS = {
    petDeadEnabled              = true,
    petDeadSoundEnabled         = true,
    petDeadSoundName            = "Hunter: Pet Died",
    noPetEnabled                = true,
    noPetSoundEnabled           = true,
    noPetSoundName              = "Hunter: Call Pet",
    tauntAutoEnabled            = true,
    tauntAutoSoundEnabled       = true,
    tauntAutoSoundName          = "Hunter: Toggle Pet Taunt",
    petInCCEnabled         = true,
    petInCCSoundEnabled    = false,
    petInCCSoundName       = "Hunter: Pet in CC",
    healPetEnabled              = true,
    petPassiveEnabled           = true,
    petPassiveSoundEnabled      = true,
    petPassiveSoundName         = "Hunter: Pet on Passive",
    petNotAttackingEnabled      = true,
    petNotAttackingSoundEnabled = true,
    petNotAttackingSoundName    = "Hunter: Pet Not Attacking",
    feedPetEnabled              = true,
    feedPetSoundEnabled         = true,
    feedPetSoundName            = "Hunter: Feed Pet",
    feedPetThreshold            = 1,
    lowAmmoEnabled              = false,
    lowAmmoSoundEnabled         = true,
    lowAmmoSoundName            = "Hunter: Low Ammo",
}

-- Growl Detection
local GROWL_IDS = {}
for _, spellID in ipairs(GROWL_RANK_IDS) do GROWL_IDS[spellID] = true end
local function IsGrowlAutocastEnabled()
    return NPA.PetActionEnabled(GROWL_IDS)
end

-- Both reads must hold, kept as one named function so the priority chain can hand it to
-- Check as a single predicate instead of building a closure on every evaluation.
local function ShouldWarnTauntAutocast()
    return NPA.IsTauntGroupConditionMet() and IsGrowlAutocastEnabled()
end

-- Happiness Detection
local function ReadPetHappiness()
    local petInfo = rawget(_G, "C_PetInfo")
    local getHappiness = type(petInfo) == "table" and petInfo.GetPetHappiness
    if type(getHappiness) ~= "function" then return nil end
    local ok, happiness = pcall(getHappiness)
    if not ok or not IsAccessible(happiness) or type(happiness) ~= "number"
        or happiness % 1 ~= 0 or happiness < 1 or happiness > HAPPINESS_HAPPY then
        return nil
    end
    return happiness
end

local function IsHunterPet()
    if type(HasPetUI) ~= "function" then return nil end
    local ok, _, isHunterPet = pcall(HasPetUI)
    if not ok or not IsAccessible(isHunterPet) or type(isHunterPet) ~= "boolean" then return nil end
    return isHunterPet
end

-- A reminder, not a warning: it fires only when every input is proven, and anything unreadable
-- (combat included) is a plain "no" rather than UNKNOWN (David, 2026-11-10).
local function PetNeedsFeeding()
    if NPA.PetAlive() ~= true then return false end
    if NPA.ReadBoolean(InCombatLockdown) ~= false then return false end
    if IsHunterPet() ~= true then return false end
    local happiness = ReadPetHappiness()
    if happiness == nil then return false end
    local threshold = (NPA.db and NPA.db.feedPetThreshold == HAPPINESS_CONTENT)
        and HAPPINESS_CONTENT or HAPPINESS_UNHAPPY
    if happiness > threshold then return false end
    for _, read in ipairs({ { IsMounted }, { UnitOnTaxi, "player" }, { UnitInVehicle, "player" },
        { UnitIsDeadOrGhost, "player" } }) do
        if NPA.ReadBoolean(read[1], read[2]) ~= false then return false end
    end
    return NPA.UnitHasAuraSpell("pet", "HELPFUL", SPELL_FEED_PET_EFFECT) == false
end

local function HunterNeedsAmmo()
    if NPA.ReadBoolean(InCombatLockdown) ~= false then return false end
    for _, read in ipairs({ { IsMounted }, { UnitOnTaxi, "player" }, { UnitInVehicle, "player" },
        { UnitIsDeadOrGhost, "player" } }) do
        if NPA.ReadBoolean(read[1], read[2]) ~= false then return false end
    end
    local unitUsesAmmo = rawget(_G, "UnitUsesAmmo")
    if type(unitUsesAmmo) == "function" then
        if NPA.ReadBoolean(unitUsesAmmo, "player") ~= true then return false end
    end
    local ammoSlot = rawget(_G, "INVSLOT_AMMO")
    if type(ammoSlot) ~= "number" then ammoSlot = 0 end
    local getSlotCount = rawget(_G, "GetInventoryItemCount")
    if type(getSlotCount) ~= "function" then return false end
    local okCount, count = pcall(getSlotCount, "player", ammoSlot)
    if not okCount or not IsAccessible(count) or type(count) ~= "number" or count < 0 then
        return false
    end
    local getSlotItemID = rawget(_G, "GetInventoryItemID")
    local cItem = rawget(_G, "C_Item")
    local getItemCount = type(cItem) == "table" and cItem.GetItemCount
    if type(getSlotItemID) == "function" and type(getItemCount) == "function" then
        local okID, itemID = pcall(getSlotItemID, "player", ammoSlot)
        if okID and IsAccessible(itemID) and type(itemID) == "number" and itemID > 0 then
            local okBag, bagCount = pcall(getItemCount, itemID)
            if okBag and IsAccessible(bagCount) and type(bagCount) == "number" and bagCount > count then
                count = bagCount
            end
        end
    end
    return count < LOW_AMMO_THRESHOLD
end

-- Module Table
local HunterForever = {
    class             = "HUNTER",
    specID            = SPEC_ID,
    specName          = "Forever Hunter",
    alerts            = ALERTS,
    testSlots         = TEST_SLOTS,
    defaults          = DEFAULTS,
    state             = state,
    hasHealPet        = true,
    hasFeedPet        = true,
    healPetAlertIndex = 5,

    extraEvents = {
        "PLAYER_MOUNT_DISPLAY_CHANGED",
        "PET_BAR_UPDATE",
        "PET_BAR_UPDATE_USABLE",
        "PET_UI_UPDATE",
        "GROUP_ROSTER_UPDATE",
        "BAG_UPDATE_DELAYED",
        "PLAYER_EQUIPMENT_CHANGED",
    },

    extraUnitEvents = {
        { "UNIT_PET", "player" },
        { "UNIT_AURA", "player", "pet" },
        { "UNIT_FLAGS", "player", "pet" },
        { "UNIT_ENTERED_VEHICLE", "player" },
        { "UNIT_EXITED_VEHICLE", "player" },
        { "UNIT_HEALTH", "pet" },
        { "UNIT_MAXHEALTH", "pet" },
        { "UNIT_HAPPINESS", "pet" },
        { "UNIT_INVENTORY_CHANGED", "player" },
    },
}

-- ShouldRun
function HunterForever:ShouldRun(db)
    if not db.enabled then return false end
    local specID = NPA.GetSpecID()
    if specID == nil then return nil end
    return specID == SPEC_ID
end

-- ClearAllState
function HunterForever:ClearAllState()
    state.petResurrecting    = false
    NPA.ResetNotAttackingState()
end

-- A known "no Call Pet" is a level 1-9 Hunter, not a missing pet.
local function CallPetSlot()
    local known = NPA.IsSpellKnownByPlayer(SPELL_CALL_PET)
    if known == nil then NPA.unknownChecks.noPet = true; return nil end
    if known == false then NPA.checkEvidence.noPet = false; return nil end
    return 2
end

-- GetHighestPriorityAlert
function HunterForever:GetHighestPriorityAlert(db)
    if NPA.PetAlive() == false then NPA.checkEvidence.feedPet = false end

    if not NPA.PetExists() then
        local loneWolf = Talents.IsTaken(TALENT_LONE_WOLF)
        if loneWolf == true then
            state.petResurrecting = false
            NPA.checkEvidence.petDead = false
            NPA.checkEvidence.noPet = false
            if Check("lowAmmo", db.lowAmmoEnabled, HunterNeedsAmmo) then return 9 end
            return nil
        end
        if loneWolf == nil then
            NPA.unknownChecks.noPet = true
            if state.petResurrecting then NPA.unknownChecks.petDead = true end
            return nil
        end
        if db.petDeadEnabled and state.petResurrecting and not NPA.ShouldSuppressNoPet() then return 1 end
        if db.noPetEnabled and not NPA.ShouldSuppressNoPet() then
            local slot = CallPetSlot()
            if slot then return slot end
        end
        if Check("lowAmmo", db.lowAmmoEnabled, HunterNeedsAmmo) then return 9 end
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
    if Check("tauntAuto",       db.tauntAutoEnabled,       ShouldWarnTauntAutocast) then return 3 end
    if Check("petInCC",         db.petInCCEnabled,         NPA.PetIsCC)             then return 4 end
    if Check("petNotAttacking", db.petNotAttackingEnabled, NPA.PetNotAttacking)     then return 7 end
    if Check("petPassive",      db.petPassiveEnabled,      NPA.PetIsPassive)        then return 6 end
    if Check("feedPet",         db.feedPetEnabled,         PetNeedsFeeding)         then return 8 end
    if Check("lowAmmo",         db.lowAmmoEnabled,         HunterNeedsAmmo)         then return 9 end
    if Check("healPet",         db.healPetEnabled,         NPA.PetNeedsHealing)     then return 5 end

    return nil
end

-- OnEvent
function HunterForever:OnEvent(db, event, ...)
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

    if event == "UNIT_HAPPINESS" then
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
function HunterForever:Debug(db)
    local ok, err = pcall(function()
        NPA.Msg(Forever.DebugSpecLine())
        NPA.Msg(Talents.DebugLine({ TALENT_LONE_WOLF }))
        NPA.Msg("spec=HunterForever"
            .. "  petExists=" .. DebugValue(NPA.PetExists())
            .. "  petDead=" .. DebugValue(NPA.PetDead())
            .. "  petRes=" .. tostring(state.petResurrecting)
            .. "  callPet=" .. DebugValue(NPA.IsSpellKnownByPlayer(SPELL_CALL_PET))
            .. "  hunterPet=" .. DebugValue(IsHunterPet())
            .. "  happiness=" .. DebugValue(ReadPetHappiness())
            .. "  feeding=" .. DebugValue(NPA.UnitHasAuraSpell("pet", "HELPFUL", SPELL_FEED_PET_EFFECT))
            .. "  feedUnknown=" .. tostring(NPA.unknownChecks.feedPet)
            .. "  specID=" .. DebugValue(NPA.GetSpecID()))
    end)
    if not ok then NPA.Msg("ERROR(hunter_forever): " .. tostring(err)) end
end

-- Register
NPA:RegisterSpec("HunterForever", HunterForever)
