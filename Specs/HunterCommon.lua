local _, ns = ...
local NPA = _G.NemPetAlerts
if not NPA then return end

local Client     = (ns and ns.Client) or NPA._client
local UnitIsDead = function() return NPA.PetDead() end
local Check      = NPA.Check

-- Spell IDs
local SPELL_UNBREAKABLE_BOND = 1223323     -- SpellID
local SPELL_GROWL            = 2649        -- SpellID
local SPELL_PLAY_DEAD        = 209997      -- SpellID
local SPELL_WAKE_UP          = 210000      -- SpellID

local GROWL_IDS = { [SPELL_GROWL] = true }
local function IsGrowlAutocastEnabled()
    return NPA.PetActionEnabled(GROWL_IDS)
end

-- Both reads must hold, kept as one named function so the priority chain can hand it to
-- Check as a single predicate instead of building a closure on every evaluation.
local function ShouldWarnTauntAutocast()
    return NPA.IsTauntGroupConditionMet() and IsGrowlAutocastEnabled()
end

local function DetectPetFakeDeathDirect()
    local alive = NPA.PetAlive()
    if alive ~= true then return alive end
    local feigning = Client.UnitIsFeignDeath("pet")
    if feigning ~= nil then return feigning end
    return NPA.UnitHasAuraSpell("pet", "HELPFUL", SPELL_PLAY_DEAD)
end

local function BuildAlerts()
    return {
        { key = "petDead",         label = "Pet Died",           text = "* PET DIED *",           defaultColor = { r=1.0,    g=0.2039, b=0.1569 }, yOffset = 112, defaultSound = "Hunter: Pet Died",          soundLabel = "Pet Died",           priority = NPA.VOICE_PRIO_CRITICAL },
        { key = "fakeDeath",       label = "Wake Up Pet",        text = "* WAKE UP PET *",        defaultColor = { r=0.7608, g=0.4471, b=1.0    }, yOffset = 140, defaultSound = "Hunter: Wake Up Pet",       soundLabel = "Wake Up Pet",        priority = NPA.VOICE_PRIO_HIGH },
        { key = "noPet",           label = "Call Pet",           text = "* CALL PET *",           defaultColor = { r=0.9098, g=0.4118, b=0.0    }, yOffset =  56, defaultSound = "Hunter: Call Pet",          soundLabel = "Call Pet",           priority = NPA.VOICE_PRIO_CRITICAL },
        { key = "tauntAuto",       label = "Pet Taunt Autocast", text = "* TURN OFF PET TAUNT *", defaultColor = { r=0.9059, g=0.2667, b=1.0    }, yOffset =  28, defaultSound = "Hunter: Toggle Pet Taunt",  soundLabel = "Pet Taunt Autocast", priority = NPA.VOICE_PRIO_HIGH },
        { key = "petInCC",         label = "Pet In CC",          text = "* PET IN CC *",          defaultColor = { r=0.2824, g=0.6549, b=1.0    }, yOffset = -56, defaultSound = "Hunter: Pet in CC",         soundLabel = "Pet CC",             priority = NPA.VOICE_PRIO_CRITICAL },
        { key = "healPet",         label = "Heal Pet",           text = "* HEAL PET *",           defaultColor = { r=0.1882, g=1.0,    b=0.3098 }, yOffset =  84, defaultSound = "Hunter: Heal Pet",          soundLabel = "Heal Pet",           noSound = true },
        { key = "petPassive",      label = "Pet On Passive",     text = "* PET ON PASSIVE *",     defaultColor = { r=1.0,    g=0.5843, b=0.1333 }, yOffset =   0, defaultSound = "Hunter: Pet on Passive",    soundLabel = "Pet On Passive",     priority = NPA.VOICE_PRIO_LOW },
        { key = "petNotAttacking", label = "Pet Not Attacking",  text = "* PET NOT ATTACKING *",  defaultColor = { r=1.0,    g=0.8588, b=0.0    }, yOffset = -28, defaultSound = "Hunter: Pet Not Attacking", soundLabel = "Pet Not Attacking",  priority = NPA.VOICE_PRIO_HIGH },
    }
end

local function BuildDefaults()
    return {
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
        petInCCEnabled              = true,
        petInCCSoundEnabled         = true,
        petInCCSoundName            = "Hunter: Pet in CC",
        healPetEnabled              = true,
        petPassiveEnabled           = true,
        petPassiveSoundEnabled      = true,
        petPassiveSoundName         = "Hunter: Pet on Passive",
        petNotAttackingEnabled      = true,
        petNotAttackingSoundEnabled = true,
        petNotAttackingSoundName    = "Hunter: Pet Not Attacking",
    }
end

local function MakeHunterSpec(cfg)
    local specID = cfg.specID
    local petTalentSpellID = cfg.petTalentSpellID
    local state = {
        petFakeDeathActive = nil,
        wakeOverrideUntil  = 0,
        petResurrecting    = false,
    }

    local function HasPetTalent()
        if not petTalentSpellID then return true end
        return NPA.IsSpellKnownByPlayer(petTalentSpellID)
    end

    local function PetHasPlayDead()
        local alive = NPA.PetAlive()
        if alive ~= true then return alive end
        if state.wakeOverrideUntil > Client.GetTime() then return false end
        if state.feignPending then return true end
        local observed = DetectPetFakeDeathDirect()
        if observed ~= nil then
            state.petFakeDeathActive = observed
            return observed
        end
        return state.petFakeDeathActive
    end

    local mod = {
        class             = "HUNTER",
        specID            = specID,
        specName          = cfg.specName,
        alerts            = BuildAlerts(),
        testSlots         = { [1]=true, [2]=true, [3]=true, [4]=true, [5]=true, [6]=true, [7]=true, [8]=true },
        defaults          = BuildDefaults(),
        state             = state,
        hasHealPet              = true,
        healPetAlertIndex       = 6,
        cueInvalidatingSpellIDs = {
            [SPELL_PLAY_DEAD] = true,
            [SPELL_WAKE_UP]   = true,
        },

        extraEvents = {
            "GROUP_ROSTER_UPDATE",
        },

        extraUnitEvents = {
            { "UNIT_SPELLCAST_SUCCEEDED", "player", "pet" },
        },
    }

    function mod:ShouldRun(db)
        if not db.enabled then return false end
        local currentSpecID = NPA.GetSpecID()
        if currentSpecID == nil then return nil end
        if currentSpecID ~= specID then return false end
        if petTalentSpellID then return HasPetTalent() end
        return true
    end

    if petTalentSpellID then
        function mod:GetStatusBanner(_, L)
            if HasPetTalent() == false then
                return {
                    tone = "warn",
                    text = L["No pet talent active (Unbreakable Bond) — live alerts are paused until talented."],
                }
            end
            return nil
        end
    end

    function mod:ClearAllState()
        state.petFakeDeathActive = nil
        state.feignPending       = false
        state.wakeOverrideUntil  = 0
        state.petResurrecting    = false
        NPA.ResetNotAttackingState()
    end

    function mod:GetHighestPriorityAlert(db)
        if not NPA.PetExists() then
            if db.petDeadEnabled and state.petResurrecting and not NPA.ShouldSuppressNoPet() then return 1 end
            if db.noPetEnabled and not NPA.ShouldSuppressNoPet() and HasPetTalent() then
                return 3
            end
            return nil
        end

        if NPA.PetAlive() == true then state.petResurrecting = false end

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

    function mod:OnPetChanged()
        state.petFakeDeathActive = nil
        state.feignPending       = false
        NPA.CancelDeferred("wake")
        NPA.CancelDeferred("feign-settle")
        state.wakeOverrideUntil  = 0
        if NPA.PetAlive() == true then
            state.petResurrecting = false
        end
    end

    function mod:OnUnitAura(_, unit)
        if unit == "pet" and state.wakeOverrideUntil <= Client.GetTime() then
            state.petFakeDeathActive = DetectPetFakeDeathDirect()
        end
    end

    function mod:OnCombatLeft()
        state.feignPending = false
        NPA.CancelDeferred("feign-settle")
        state.petFakeDeathActive = DetectPetFakeDeathDirect()
    end

    function mod:OnSpellCastSucceeded(_, unitTarget, _, spellID)
        if unitTarget ~= "pet" and unitTarget ~= "player" then return true end
        if NPA.issecretvalue(spellID) or type(spellID) ~= "number" then
            if unitTarget == "player" then
                state.petFakeDeathActive = nil
                state.feignPending = false
                state.wakeOverrideUntil = 0
                NPA.CancelDeferred("wake")
                NPA.CancelDeferred("feign-settle")
                NPA.Evaluate()
            elseif state.wakeOverrideUntil <= Client.GetTime() then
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
            state.wakeOverrideUntil = Client.GetTime() + 1.5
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

    function mod:Debug()
        local ok, err = pcall(function()
            local talentPart = petTalentSpellID
                and ("  hasPetTalent=" .. tostring(HasPetTalent())) or ""
            NPA.Msg("spec=" .. cfg.debugTag
                .. talentPart
                .. "  fakeDeath=" .. tostring(state.petFakeDeathActive)
                .. "  petRes=" .. tostring(state.petResurrecting)
                .. "  specID=" .. tostring(NPA.GetSpecID()))
        end)
        if not ok then NPA.Msg("ERROR(" .. cfg.errTag .. "): " .. tostring(err)) end
    end

    return mod
end

NPA:RegisterSpec("HunterBeastMastery", MakeHunterSpec({
    specID   = 253,
    specName = "Beast Mastery Hunter",
    debugTag = "BeastMastery",
    errTag   = "hunter_bm",
}))

NPA:RegisterSpec("HunterMarksmanship", MakeHunterSpec({
    specID           = 254,
    specName         = "Marksmanship Hunter",
    debugTag         = "Marksmanship",
    errTag           = "hunter_mm",
    petTalentSpellID = SPELL_UNBREAKABLE_BOND,
}))

NPA:RegisterSpec("HunterSurvival", MakeHunterSpec({
    specID   = 255,
    specName = "Survival Hunter",
    debugTag = "Survival",
    errTag   = "hunter_sv",
}))
