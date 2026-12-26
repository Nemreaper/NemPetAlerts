local _, ns = ...
local NPA = _G.NemPetAlerts
if not NPA then return end

-- On WoW Forever (Camelot), NPA.Flavor.petCCLabelOnly keeps AuraContainer drawing
-- the combat-safe CC label while voice cues stay disabled until a verified Forever
-- CC spell-ID list exists.
local function IsLabelOnlyMode()
    return (NPA.Flavor and NPA.Flavor.petCCLabelOnly == true) or false
end

-- ============================================================
-- Pet crowd control, drawn and voiced by the client
-- ============================================================
-- Lua cannot read a pet's auras in combat on 12.1, so the rule chain cannot know the pet is
-- crowd controlled. An AuraContainer can: the client matches the pet's auras against a filter
-- and shows one button per match. The label is a fontstring on that button, so it is visible
-- exactly while the pet carries a crowd control debuff, and no aura value ever reaches Lua.
-- C_UnitAuras.AddAuraSound does the same for the voice cue, one registration per spell ID.
--
-- What follows from that:
--   * This alert sits outside the priority chain. Whether the label is showing is not
--     readable, so it can neither hide a lower alert nor be hidden by a higher one.
--   * A button can be styled only while it is being created, or out of combat with aura
--     secrecy off. A style change made inside an arena lands when the arena ends.
--   * A setter called from addon code only marks the container dirty. Hiding and showing
--     the container is what makes the client parse again.
--   * The filter is a client token, so the label covers every crowd control debuff. The cue
--     is bound to spell IDs, so it covers only the ones in PetCrowdControlSpells.lua.

local L             = ns and ns.L
local Client        = (ns and ns.Client) or NPA._client
local Guard         = (ns and ns.Guard) or NPA._guard
local IsSecret      = Guard.IsSecret
local pcall, pairs, ipairs, type = pcall, pairs, ipairs, type

local UNIT              = "pet"
local NO_UNIT           = "none"
local GROUP_KEY         = "cc"
local FILTER            = "CROWD_CONTROL|HARMFUL"
local ALERT_KEY         = "petInCC"
local ELEMENT_SIZE      = 20
-- Below the ordinary (-25) and health (-50) collapsed rows so single-position PetCC
-- never collides with Pet alerts or sibling addons.
local SINGLE_POSITION_Y = -75
-- Inside instanced PvE a registration made in combat raises a blocked action instead of
-- failing, and pcall does not catch that.
local SOUND_SAFE_INSTANCES = { none = true, pvp = true, arena = true }
local MAX_SOUND_FAILURES   = 3
local STYLE_FIELDS = { "font", "size", "flags", "r", "g", "b", "text", "from", "to", "dur" }
local WHITE = { r = 1, g = 1, b = 1 }

local PetCC = {}
NPA.PetCC = PetCC

local state = {
    labels        = {},
    soundIDs      = {},
    want          = {},
    have          = {},
    soundApplied  = true,
    soundPath     = false,
    soundChannel  = false,
    soundFailures = 0,
    shown         = false,
    budget        = 1,
    preview       = false,
}

local function Log(fmt, ...)
    local diag = NPA.Diag
    if diag then diag:Log("petcc", fmt, ...) end
end

local reported = {}
local function LogOnce(key, fmt, ...)
    if reported[key] then return end
    reported[key] = true
    Log(fmt, ...)
end

local function FindAlert()
    local mod = NPA.activeModule
    if not mod or not mod.alerts then return nil end
    for _, alert in ipairs(mod.alerts) do
        if alert.legacyKey == ALERT_KEY then return alert end
    end
    return nil
end

local function ReadStyle(alert)
    local db, want = NPA.db, state.want
    local col = (db.alertColors and db.alertColors[alert.key]) or alert.defaultColor or WHITE
    local custom = db[alert._alertTextKey or (alert.key .. "AlertText")]
    want.font, want.size, want.flags = NPA.GetAlertFont()
    want.r, want.g, want.b = col.r, col.g, col.b
    want.text = (custom and custom ~= "") and custom or (L and L[alert.text]) or alert.text
    want.from, want.to, want.dur = NPA.GetFlashStyle()
end

local function StyleDiffers()
    local want, have = state.want, state.have
    for _, field in ipairs(STYLE_FIELDS) do
        if want[field] ~= have[field] then return true end
    end
    return false
end

local function ApplyText(label)
    local want = state.want
    -- Text first: a font the client rejects must still leave a readable label behind.
    label.text:SetText(want.text)
    label.text:SetTextColor(want.r, want.g, want.b)
    if want.font then NPA.ApplyAlertFont(label.text, want.font, want.size, want.flags) end
end

-- A static label is the same animation with both ends at full alpha, because an adopted
-- animation group cannot be detached from its button again.
local function ApplyFlash(label)
    if not label.fadeOut then return end
    local want = state.want
    label.fadeOut:SetFromAlpha(want.from)
    label.fadeOut:SetToAlpha(want.to)
    label.fadeOut:SetDuration(want.dur)
    label.fadeIn:SetFromAlpha(want.to)
    label.fadeIn:SetToAlpha(want.from)
    label.fadeIn:SetDuration(want.dur)
end

local function StylingRestricted()
    if Client.IsInCombat() ~= false then return true end
    return Client.ShouldAurasBeSecret()
end

local function Restyle()
    for index, label in ipairs(state.labels) do
        local ok, err = pcall(ApplyText, label)
        if ok then ok, err = pcall(ApplyFlash, label) end
        if not ok then LogOnce("restyle", "restyle of label %d failed: %s", index, tostring(err)) end
    end
    local want, have = state.want, state.have
    for _, field in ipairs(STYLE_FIELDS) do have[field] = want[field] end
end

-- Runs once per button the client pre-allocates, before the client restricts the button.
local function InitializeButton(button)
    local ok, err = pcall(function()
        pcall(button.SetFlattensRenderLayers, button, true)
        pcall(button.EnableMouse, button, false)
        button:SetSize(ELEMENT_SIZE, ELEMENT_SIZE)

        local text = button:CreateFontString(nil, "OVERLAY", "GameFontNormalHuge")
        text:SetPoint("CENTER", button, "CENTER", 0, 0)
        text:SetJustifyH("CENTER")
        text:SetShadowOffset(2, -2)

        local label = { button = button, text = text }
        state.labels[#state.labels + 1] = label
        ApplyText(label)

        -- The flash is optional. A client that refuses the animation still shows the label.
        local flashOk, flashErr = pcall(function()
            local group = button:CreateAnimationGroup()
            group:SetLooping("REPEAT")
            local fadeOut = group:CreateAnimation("Alpha")
            fadeOut:SetOrder(1)
            local fadeIn = group:CreateAnimation("Alpha")
            fadeIn:SetOrder(2)
            label.fadeOut, label.fadeIn = fadeOut, fadeIn
            ApplyFlash(label)
            button:AddAuraShownAnimation(group)
        end)
        if not flashOk then
            label.fadeOut, label.fadeIn = nil, nil
            LogOnce("flash", "label flash unavailable: %s", tostring(flashErr))
        end
    end)
    if not ok then LogOnce("init", "label button setup failed: %s", tostring(err)) end
end

local function Build(alert)
    ReadStyle(alert)
    local built
    local ok, err = pcall(function()
        local anchor = state.anchor
        if not anchor then
            anchor = CreateFrame("Frame", "NemPetAlertsPetCCAnchor", UIParent)
            anchor:SetSize(1, 1)
            anchor:SetFrameStrata("HIGH")
            state.anchor = anchor
        end

        built = CreateFrame("AuraContainer", "NemPetAlertsPetCCContainer", anchor,
            "CustomAuraContainerTemplate")
        -- Hidden while the group is declared: a visible container parses at once, before its
        -- group carries the filter, and that first parse is what would stay on screen.
        built:Hide()
        built:SetUnit(UNIT)

        local options = {
            maxFrameCount   = 1,
            initializeFrame = InitializeButton,
            layout = {
                elementSpacing = 0,
                lineSpacing    = 0,
                elementWidth   = ELEMENT_SIZE,
                elementHeight  = ELEMENT_SIZE,
            },
        }
        local sortMethod    = rawget(_G, "AuraContainerSortMethod")
        local sortDirection = rawget(_G, "AuraContainerSortDirection")
        if sortMethod and sortDirection then
            options.sortMethod    = sortMethod.AuraInstanceIDOnly
            options.sortDirection = sortDirection.Normal
        end
        built:AddAuraGroup(GROUP_KEY, FILTER, options)
        built:SetPoint("CENTER", anchor, "CENTER", 0, 0)

        if #state.labels == 0 then error("no label button was initialized") end
    end)

    if not ok then
        -- Containers cannot be destroyed. A half-built one stays hidden for the session and
        -- the rule chain keeps the alert, exactly as before this file existed.
        state.failed = true
        if built then pcall(built.Hide, built) end
        NPA._errors["PetCC:build"] = { msg = tostring(err), time = GetTime() }
        Log("engine label unavailable: %s", tostring(err))
        return false
    end

    state.container = built
    local want, have = state.want, state.have
    for _, field in ipairs(STYLE_FIELDS) do have[field] = want[field] end
    Log("engine label built with %d buttons", #state.labels)
    return true
end

local function BounceContainer(container)
    container:Hide()
    container:Show()
end

local function Bounce()
    local container = state.container
    if not container or not state.shown then return end
    local ok, err = pcall(BounceContainer, container)
    if not ok then LogOnce("bounce", "container refresh failed: %s", tostring(err)) end
end

local function SetShown(shown)
    if shown == state.shown then return end
    local container = state.container
    local ok, err = pcall(container.SetShown, container, shown)
    if not ok then
        LogOnce("shown", "container visibility change failed: %s", tostring(err))
        return
    end
    state.shown = shown
    Log("label %s", shown and "armed" or "disarmed")
end

-- A unit outside the visible world stops being filtered, and the container then matches
-- unrelated debuffs. Zero buttons is the only way to say "show nothing" for such a unit.
-- Visibility has no event, so this is re-asked on every pet and player event instead.
local function PetVisible()
    return Client.UnitIsVisible(UNIT)
end

local function SetBudget(budget)
    if budget == state.budget then return end
    local container = state.container
    local ok, err = pcall(container.SetAuraGroupMaxFrameCount, container, GROUP_KEY, budget)
    if not ok then
        LogOnce("budget", "button budget change failed: %s", tostring(err))
        return
    end
    state.budget = budget
    Bounce()
end

local function PlaceAnchor(alert)
    local db = NPA.db
    local scale = ((db and db.fontSize) or 25) / 25
    local y = ((db and db.singleAlertPosition) and SINGLE_POSITION_Y or NPA.ResolveAlertY(alert)) * scale
    if y == state.y then return end
    state.anchor:ClearAllPoints()
    state.anchor:SetPoint("CENTER", NPA.display, "CENTER", 0, y)
    state.y = y
end

-- The token keeps its name when a new pet takes it, so the container sees no change and
-- keeps the previous pet's auras. Pointing it at nobody and back is a change it does see.
local function RebindContainerUnit(container)
    container:SetUnit(NO_UNIT)
    container:SetUnit(UNIT)
end

local function RefreshOccupant()
    local container = state.container
    if not container then return end
    local ok, err = pcall(RebindContainerUnit, container)
    if not ok then LogOnce("occupant", "pet swap refresh failed: %s", tostring(err)) end
    Bounce()
end

-- ============================================================
-- Voice cue
-- ============================================================
local function CanChangeSounds()
    local inCombat = Client.IsInCombat()
    if inCombat == false then return true end
    if inCombat == nil then return false end
    local instanceType = Client.GetInstanceType()
    return instanceType ~= nil and SOUND_SAFE_INSTANCES[instanceType] == true
end

-- `live` is the label's own gate, so the cue is registered exactly while the label may show.
-- An unreadable resting state already leaves it false. Forever stays label-only until a
-- verified Forever CC spell-ID list exists.
local function SyncSounds(live, alert)
    if IsLabelOnlyMode() then return end
    if not Client.HasAuraSoundAPI() then return end
    local spellIDs = NPA.PetCrowdControlSpellIDs
    local trigger = Enum and Enum.UnitAuraSoundTrigger and Enum.UnitAuraSoundTrigger.Added
    if type(spellIDs) ~= "table" or trigger == nil then return end

    local path, channel
    if live then path, channel = NPA.ResolveAlertSound(alert.key, alert) end

    local wantPath = path or false
    local wantChannel = (path and channel) or false
    if state.soundApplied and state.soundPath == wantPath and state.soundChannel == wantChannel then
        return
    end
    -- Not recorded as applied, so the next event that reaches Sync asks again.
    if not CanChangeSounds() then return end

    local ids = state.soundIDs
    for index = #ids, 1, -1 do
        Client.RemoveAuraSound(ids[index])
        ids[index] = nil
    end

    if not path then
        state.soundApplied = true
        state.soundPath = false
        state.soundChannel = false
        Log("cue registrations removed")
        return
    end

    local info = { unitToken = UNIT, soundFileName = path, outputChannel = channel }
    local firstError
    for spellID in pairs(spellIDs) do
        info.spellID = spellID
        local ok, id = Client.AddAuraSound(trigger, info)
        if ok and not IsSecret(id) and type(id) == "number" then
            ids[#ids + 1] = id
        elseif not ok and not firstError then
            firstError = id
        end
    end

    if #ids > 0 then
        state.soundApplied = true
        state.soundPath = wantPath
        state.soundChannel = wantChannel
        state.soundFailures = 0
        Log("cue registered for %d spells: %s", #ids, tostring(path))
        return
    end

    state.soundFailures = state.soundFailures + 1
    if state.soundFailures >= MAX_SOUND_FAILURES then
        -- Recorded as applied so a client that refuses every registration is not asked 161
        -- times on each event. A settings change produces a new path/channel and one more try.
        state.soundApplied = true
        state.soundPath = wantPath
        state.soundChannel = wantChannel
        Log("cue registration abandoned: %s", tostring(firstError or "client returned no id"))
    else
        state.soundApplied = false
        state.soundPath = false
        state.soundChannel = false
    end
end

-- ============================================================
-- Sync
-- ============================================================
-- Called after every Evaluate and every settings redraw. Each step compares against what
-- was last applied, so an event that changes nothing costs a few table reads.
function PetCC.Sync()
    if state.failed then return end
    local db, display = NPA.db, NPA.display
    if not db or not display then return end

    local alert = FindAlert()
    local wanted = (db.enabled and alert and db[alert._enabledKey or (alert.key .. "Enabled")]) and true or false

    if not state.container then
        -- A build refused in combat would disable the label for the session. PLAYER_REGEN_ENABLED
        -- reaches Sync again, and the rule chain keeps the alert until the build lands.
        if not wanted or Client.IsInCombat() ~= false or not Build(alert) then return end
    end

    if wanted then
        ReadStyle(alert)
        PlaceAnchor(alert)
        if StyleDiffers() and not StylingRestricted() then Restyle() end
        SetBudget(PetVisible() and 1 or 0)
    end

    local live = wanted and NPA.LiveAlertsAllowed()
    SetShown(live and not state.preview)
    SyncSounds(live, alert)
end

-- True once the client owns the label. The rule chain then stops answering for this alert,
-- so the label and the cue are never produced twice.
function PetCC.IsActive()
    return state.container ~= nil and not state.failed
end

function PetCC.IsLabelOnly()
    return IsLabelOnlyMode()
end

function PetCC.CueCount()
    return #state.soundIDs
end

function PetCC.Status()
    return "engine=" .. tostring(PetCC.IsActive())
        .. "  armed=" .. tostring(state.shown)
        .. "  budget=" .. tostring(state.budget)
        .. "  labels=" .. tostring(#state.labels)
        .. "  cues=" .. tostring(#state.soundIDs)
        .. "  stylePending=" .. tostring(state.container ~= nil and StyleDiffers())
        .. "  editPreview=" .. tostring(state.preview)
        .. (IsLabelOnlyMode() and "  mode=label-only" or "")
end

-- ============================================================
-- Events
-- ============================================================
local events = CreateFrame("Frame")
events:SetScript("OnEvent", function(_, event, arg1)
    if event == "AURA_DATA_PROVIDER_SWITCH" then
        -- Edit Mode feeds every aura container placeholder auras and offers no opt-out.
        -- A hidden container never parses them.
        if IsSecret(arg1) then return end
        state.preview = arg1 ~= true
    elseif event == "UNIT_PET" then
        RefreshOccupant()
    elseif (event == "PLAYER_ENTERING_WORLD" or event == "PLAYER_REGEN_ENABLED")
        and not IsLabelOnlyMode() and #state.soundIDs == 0 and state.soundFailures > 0 then
        state.soundFailures = 0
        state.soundApplied = false
        state.soundPath = false
        state.soundChannel = false
    end
    if NPA.SafeCall("PetCC", PetCC.Sync) then NPA._errors.PetCC = nil end
end)
pcall(events.RegisterEvent, events, "AURA_DATA_PROVIDER_SWITCH")
pcall(events.RegisterEvent, events, "PLAYER_ENTERING_WORLD")
pcall(events.RegisterEvent, events, "PLAYER_REGEN_ENABLED")
pcall(events.RegisterUnitEvent, events, "UNIT_PET", "player")
