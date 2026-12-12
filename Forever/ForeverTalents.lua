local NPA = rawget(_G, "NemPetAlerts")
local projectID, camelotID = rawget(_G, "WOW_PROJECT_ID"), rawget(_G, "WOW_PROJECT_CAMELOT")
if type(NPA) ~= "table" or projectID == nil or projectID ~= camelotID then return end

local Forever = NPA.Forever
if not Forever then return end

local IsAccessible = Forever.IsAccessible
local C_SpellBook  = rawget(_G, "C_SpellBook")

local Talents = {}
NPA.ForeverTalents = Talents

local function Num(value)
    if not IsAccessible(value) or type(value) ~= "number" then return nil end
    return value
end

-- ok=false means the read itself failed or produced a secret, which is not the same as absent.
local function RawField(source, key)
    if not IsAccessible(source) or type(source) ~= "table" then return false end
    local ok, value = pcall(function() return source[key] end)
    if not ok or NPA.issecretvalue(value) then return false end
    return true, value
end

local function Field(source, key)
    local ok, value = RawField(source, key)
    if not ok then return nil end
    return value
end

local function Call(fn, ...)
    if type(fn) ~= "function" then return false end
    return pcall(fn, ...)
end

local function Bool(fn, ...)
    local ok, value = Call(fn, ...)
    if not ok or not IsAccessible(value) or type(value) ~= "boolean" then return nil end
    return value
end

local COMBAT_CONFIG_TYPES = { [1] = true, [4] = true }   -- Enum.TraitConfigType Combat, CamelotCombat

local function ValidateConfig(configID)
    if not (C_Traits and C_Traits.GetConfigInfo) then return nil, "no_GetConfigInfo" end
    local ok, info = Call(C_Traits.GetConfigInfo, configID)
    if not ok or info == nil then return nil, "config_info_unreadable" end
    local configType = Num(Field(info, "type"))
    if configType ~= nil and not COMBAT_CONFIG_TYPES[configType] then return nil, "not_combat_config" end
    local treeID = Num(Field(Field(info, "treeIDs"), 1))
    if treeID == nil then return nil, "config_tree_unreadable" end
    return treeID
end

-- C_ClassTalents.GetActiveConfigID, then the Camelot spec-group fallback, the same order
-- Blizzard's Camelot ClassTalentsFrame uses.
function Talents.GetActiveConfigID()
    local candidates = {}
    if C_ClassTalents and C_ClassTalents.GetActiveConfigID then
        local ok, id = Call(C_ClassTalents.GetActiveConfigID)
        id = ok and Num(id) or nil
        if id and id > 0 then candidates[#candidates + 1] = { id, "active" } end
    end
    if C_SpecializationInfo and C_SpecializationInfo.GetActiveSpecGroup
        and C_SpecializationInfo.GetCombatConfigIDForSpecGroup then
        local okGroup, group = Call(C_SpecializationInfo.GetActiveSpecGroup)
        group = okGroup and Num(group) or nil
        if group then
            local ok, id = Call(C_SpecializationInfo.GetCombatConfigIDForSpecGroup, group)
            id = ok and Num(id) or nil
            if id and id > 0 then candidates[#candidates + 1] = { id, "specGroup" .. group } end
        end
    end
    local lastReason = "no_config_id"
    for _, candidate in ipairs(candidates) do
        local treeID, reason = ValidateConfig(candidate[1])
        if treeID then return candidate[1], treeID, candidate[2] end
        lastReason = reason
    end
    return nil, nil, lastReason
end

function Talents.HasStagedChanges(configID)
    if not (C_Traits and C_Traits.ConfigHasStagedChanges) then return nil end
    return Bool(C_Traits.ConfigHasStagedChanges, configID)
end

function Talents.IsConfigPopulated(configID)
    if not (C_ClassTalents and C_ClassTalents.IsConfigPopulated) then return nil end
    return Bool(C_ClassTalents.IsConfigPopulated, configID)
end

-- true | false | nil. entryIDsWithCommittedRanks is committed-only. activeRank is used only
-- when that field is absent and staged changes are proven absent, because it may include
-- staged ranks.
function Talents.NodeTaken(configID, staged, nodeID, entryID)
    if not (C_Traits and C_Traits.GetNodeInfo) then return nil end
    local ok, node = Call(C_Traits.GetNodeInfo, configID, nodeID)
    if not ok or node == nil then return nil end
    -- The client answers a moved or foreign node with an empty struct, not an error.
    if Num(Field(node, "ID")) ~= nodeID then return nil end

    local readable, committed = RawField(node, "entryIDsWithCommittedRanks")
    if not readable then return nil end
    if committed ~= nil then
        if type(committed) ~= "table" then return nil end
        local okLen, count = pcall(function() return #committed end)
        if not okLen or Num(count) == nil then return nil end
        local sawUnreadable = false
        for i = 1, count do
            local id = Num(Field(committed, i))
            if id == nil then
                sawUnreadable = true
            elseif entryID == nil or id == entryID then
                return true
            end
        end
        if sawUnreadable then return nil end
        return false
    end

    if staged ~= false then return nil end
    local rank = Num(Field(node, "activeRank"))
    if rank == nil or rank < 0 then return nil end
    if rank == 0 then return false end
    if entryID then
        local activeID = Num(Field(Field(node, "activeEntry"), "entryID"))
        if activeID == nil then return nil end
        return activeID == entryID
    end
    return true
end

local spellsReady = false

function Talents.SpellsReady() return spellsReady end

local function SpellKnown(spellID)
    if C_SpellBook and C_SpellBook.IsSpellKnownOrInSpellBook then
        local bank = Enum and Enum.SpellBookSpellBank and Enum.SpellBookSpellBank.Player
        local known = Bool(C_SpellBook.IsSpellKnownOrInSpellBook, spellID, bank, true)
        if known ~= nil then return known end
    end
    if C_SpellBook and C_SpellBook.IsSpellKnown then
        local known = Bool(C_SpellBook.IsSpellKnown, spellID)
        if known ~= nil then return known end
    end
    return nil
end

-- A spellbook "false" counts only after the first SPELLS_CHANGED; an unloaded book is not evidence.
function Talents.AnySpellKnown(spellIDs)
    local sawFalse, sawUnknown = false, false
    for _, spellID in ipairs(spellIDs or {}) do
        local known = SpellKnown(spellID)
        if known == true then return true end
        if known == false then sawFalse = true else sawUnknown = true end
    end
    if sawFalse and not sawUnknown and spellsReady then return false end
    return nil
end

local registry, byKey = {}, {}

-- Read on talent events only, so Evaluate reads a cached value and never scans the tree.
function Talents.Register(key, nodeID, entryID, spellIDs, class, treeID)
    if byKey[key] then return byKey[key] end
    local entry = { key = key, nodeID = nodeID, entryID = entryID, spellIDs = spellIDs,
        class = class, treeID = treeID, reason = "not_read" }
    registry[#registry + 1] = entry
    byKey[key] = entry
    return entry
end

-- Last readable answer: true / false, or nil (UNKNOWN) until one read succeeds.
function Talents.IsTaken(key)
    local entry = byKey[key]
    return entry and entry.value
end

function Talents.State(key)
    local entry = byKey[key]
    if not entry then return nil, "unregistered" end
    return entry.value, entry.reason, entry.event
end

local function ReadContext()
    local configID, treeID, source = Talents.GetActiveConfigID()
    local ctx = { configID = configID, treeID = treeID, source = source }
    if configID then
        ctx.populated = Talents.IsConfigPopulated(configID)
        ctx.staged = Talents.HasStagedChanges(configID)
    end
    return ctx
end

-- An unloaded config or another class's tree leaves the node UNKNOWN, so the spellbook answers;
-- only staged changes keep the last known value.
local function ReadEntry(entry, ctx)
    local skipped
    if ctx.configID then
        if entry.treeID and ctx.treeID ~= entry.treeID then
            skipped = "tree_mismatch_" .. tostring(ctx.treeID)
        elseif ctx.populated == false then
            skipped = "not_loaded"
        else
            local taken = Talents.NodeTaken(ctx.configID, ctx.staged, entry.nodeID, entry.entryID)
            if taken ~= nil then return taken, "node" end
        end
        if ctx.staged == true then return nil, skipped or "staged_changes" end
    end
    local known = Talents.AnySpellKnown(entry.spellIDs)
    if known ~= nil then return known, "spell" end
    if ctx.configID == nil then return nil, ctx.source or "no_config_id" end
    return nil, skipped or "node_unreadable"
end

Talents.context = {}
local retryOutOfCombat = false

function Talents.Refresh(event)
    local okCtx, ctx = pcall(ReadContext)
    if not okCtx or type(ctx) ~= "table" then ctx = { source = "context_error" } end
    Talents.context = ctx
    local class = Forever.PlayerClass()
    local changed, unknown = false, false
    for _, entry in ipairs(registry) do
        if entry.class == nil or entry.class == class then
            local ok, value, reason = pcall(ReadEntry, entry, ctx)
            if not ok then value, reason = nil, "read_error" end
            entry.reason, entry.event = reason, event
            if value == nil then
                unknown = true
            elseif entry.value ~= value then
                entry.value = value
                changed = true
            end
        end
    end
    retryOutOfCombat = unknown
    if changed and NPA.activeModule then NPA.Evaluate() end
    return changed
end

local function NeverRead()
    local class = Forever.PlayerClass()
    for _, entry in ipairs(registry) do
        if (entry.class == nil or entry.class == class) and entry.value == nil then return true end
    end
    return false
end

Talents.EVENTS = {
    "PLAYER_LOGIN", "PLAYER_ENTERING_WORLD",
    "TRAIT_CONFIG_LIST_UPDATED", "TRAIT_CONFIG_CREATED", "TRAIT_CONFIG_UPDATED", "TRAIT_NODE_CHANGED",
    "CONFIG_COMMIT_FAILED", "ACTIVE_COMBAT_CONFIG_CHANGED", "ACTIVE_TALENT_GROUP_CHANGED",
    "PLAYER_TALENT_UPDATE", "TALENTS_INVOLUNTARILY_RESET", "PLAYER_LEVEL_UP",
    "SPELLS_CHANGED", "LEARNED_SPELL_IN_SKILL_LINE", "PLAYER_REGEN_ENABLED",
}

function Talents.OnEvent(_, event, arg1)
    if event == "SPELLS_CHANGED" then
        -- Fires on every shapeshift. Only the first one adds evidence (the spellbook is loaded).
        local first = not spellsReady
        spellsReady = true
        if not first and not NeverRead() then return end
    elseif event == "PLAYER_REGEN_ENABLED" then
        if not retryOutOfCombat then return end
    elseif event == "TRAIT_CONFIG_UPDATED" then
        local active = Talents.GetActiveConfigID()
        if active ~= nil and Num(arg1) ~= nil and arg1 ~= active then return end  -- a saved loadout
    end
    Talents.Refresh(event)
end

if type(CreateFrame) == "function" then
    local frame = CreateFrame("Frame")
    for _, event in ipairs(Talents.EVENTS) do pcall(frame.RegisterEvent, frame, event) end
    pcall(frame.RegisterUnitEvent, frame, "PLAYER_SPECIALIZATION_CHANGED", "player")
    frame:SetScript("OnEvent", Talents.OnEvent)
    Talents.frame = frame
end

function Talents.DebugLine(keys)
    local ctx = Talents.context or {}
    local parts = { "talents: config=" .. Forever.DebugValue(ctx.configID)
        .. "  tree=" .. Forever.DebugValue(ctx.treeID)
        .. "  configSource=" .. tostring(ctx.source)
        .. "  populated=" .. Forever.DebugValue(ctx.populated)
        .. "  staged=" .. Forever.DebugValue(ctx.staged)
        .. "  spellsReady=" .. tostring(spellsReady) }
    for _, key in ipairs(keys) do
        local value, reason, event = Talents.State(key)
        parts[#parts + 1] = key .. "=" .. tostring(value) .. "(" .. tostring(reason)
            .. (event and ("@" .. tostring(event)) or "") .. ")"
    end
    return table.concat(parts, "  ")
end
