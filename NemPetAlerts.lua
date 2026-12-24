local ADDON_NAME, ns = ...
local NPA = CreateFrame("Frame")
_G.NemPetAlerts = NPA

local L = ns.L
local VOICE_CLIP_DURATIONS = ns.VoiceDurations or {}

-- ============================================================
-- Upvalues
-- ============================================================
local pairs, ipairs           = pairs, ipairs
local math_floor, math_max    = math.floor, math.max
local string_format           = string.format
local CreateFrame             = CreateFrame
local C_UnitAuras             = C_UnitAuras
local C_SpellBook             = rawget(_G, "C_SpellBook")
local CopyTable               = CopyTable
local issecretvalue           = issecretvalue or function() return true end
local canaccessvalue          = rawget(_G, "canaccessvalue") or function() return true end

local function IsAccessible(value)
    if issecretvalue(value) or value == nil then return false end
    local ok, accessible = pcall(canaccessvalue, value)
    return ok and not issecretvalue(accessible) and accessible == true
end

local NPA_VERSION = "v12.1.26"

-- Shared Nem diagnostics logger, nil until PLAYER_LOGIN registers this addon as a source.
local NPADiag

-- One guarded entry point, so a call site never has to test for the logger itself.
-- Nothing is recorded until a session is running (/nemdiag start, /npa debug, or combat).
local function DiagLog(cat, fmt, ...)
    if NPADiag then NPADiag:Log(cat, fmt, ...) end
end

-- ============================================================
-- Cascade Isolation
-- ============================================================
NPA._errors = {}

local function SafeCall(label, func, ...)
    local ok, err = pcall(func, ...)
    if not ok then
        NPA._errors[label] = { msg = tostring(err), time = GetTime() }
        -- Only the newest error per label survives in _errors; the log keeps every one.
        if NPADiag then NPADiag:Log("err", "%s: %s", tostring(label), tostring(err)) end
    end
    return ok
end
NPA.SafeCall = SafeCall

local function ColorText(hex, text)
    return "|c" .. hex .. text .. "|r"
end

local function SafeResult(label, func, ...)
    local ok, result = pcall(func, ...)
    if not ok then
        NPA._errors[label] = { msg = tostring(result), time = GetTime() }
        if NPADiag then NPADiag:Log("err", "%s: %s", tostring(label), tostring(result)) end
        return false, nil
    end
    return true, result
end
NPA.SafeResult = SafeResult

-- A failed, secret or malformed predicate is UNKNOWN for that alert. Lower
-- independent checks still run. Only readable booleans supply edge evidence.
-- Error logging is latched until that check recovers.
local function CallPlain(func, ...)
    local result = func(...)
    if not IsAccessible(result) or type(result) ~= "boolean" then return nil end
    return result
end

NPA.unknownChecks = {}
NPA.checkEvidence = {}

-- Latched per label so a check that throws on every Evaluate logs once, not hundreds of
-- times. Cleared on a spec change, because the labels are shared across spec modules and
-- a stale latch would swallow the new spec's first failure.
local checkFailed = {}
function NPA.ResetCheckState()
    wipe(checkFailed)
    wipe(NPA.unknownChecks)
    wipe(NPA.checkEvidence)
end

local function Check(label, enabled, func, ...)
    NPA.unknownChecks[label] = nil
    NPA.checkEvidence[label] = nil
    if not enabled then NPA.checkEvidence[label] = false; return false end
    local ok, result = pcall(CallPlain, func, ...)
    if not ok then
        NPA.unknownChecks[label] = true
        if not checkFailed[label] then
            checkFailed[label] = true
            NPA._errors[label] = { msg = tostring(result), time = GetTime() }
            if NPADiag then NPADiag:Log("err", "check %s: %s", tostring(label), tostring(result)) end
        end
        return nil
    end
    if checkFailed[label] then
        checkFailed[label] = nil
        -- Retract the error as well as the latch. _errors is what /npa debug prints, and
        -- leaving a repaired check listed there sends the next bug report chasing a
        -- failure that already fixed itself.
        NPA._errors[label] = nil
        if NPADiag then NPADiag:Log("err", "check %s recovered", tostring(label)) end
    end
    if result == nil then NPA.unknownChecks[label] = true end
    NPA.checkEvidence[label] = result
    return result
end
NPA.Check = Check

-- ============================================================
-- Asset Paths
-- ============================================================
local NPA_FONTS  = "Interface\\AddOns\\NemPetAlerts\\Fonts\\"
local NPA_ROOT   = "Interface\\AddOns\\NemPetAlerts\\"
local NPA_MEDIA  = NPA_ROOT .. "Media\\"

-- ============================================================
-- Class Detection
-- ============================================================
local activeClass = nil

local function GetActiveClass()
    local ok, _, class = pcall(UnitClass, "player")
    if ok and IsAccessible(class) and type(class) == "string" and class ~= "" then return class end
end

-- ============================================================
-- Spec Module Registry
-- ============================================================
NPA.specModules     = {}
NPA.activeModule    = nil
NPA.activeModuleKey = nil

local PROFILE_ALERT_SUFFIXES = { "Enabled", "SoundEnabled", "SoundName", "AlertText" }
-- Consolidated hot-path helpers and scratch-free constants (keeps file-chunk locals well under Lua 5.1's 200 cap).
local hot = {
    deadOrMissingEvidence = { "fakeDeath", "petInCC", "healPet", "petPassive", "petNotAttacking" },
    partyUnits            = { "party1", "party2", "party3", "party4" },
    raidUnits             = {},
    singleTierMaps        = { [1] = { [1] = true }, [2] = { [2] = true }, [3] = { [3] = true }, [4] = { [4] = true } },
    riseOptsImmediate     = { immediate = true },
    riseOptsAnimated      = { immediate = false },
    flashStyleCacheUI     = nil,
    flashStyleCache       = {},
}
for i = 1, 40 do hot.raidUnits[i] = "raid" .. i end

function hot.ReadField(tbl, key)
    return tbl[key]
end

function hot.Equals(a, b)
    return a == b
end

function hot.ReadColorAlpha(color)
    local _, _, _, a = color:GetRGBA()
    return a
end

function hot.CheckNoPetSuppress(fn, arg)
    local value = NPA.ReadBoolean(fn, arg)
    if value == nil then
        NPA.unknownChecks.noPet = true
        return true
    end
    return value == true
end

function NPA:RegisterSpec(key, mod)
    assert(type(key) == "string" and key ~= "", "NPA spec key must be a non-empty string")
    assert(type(mod) == "table" and type(mod.alerts) == "table", key .. " has no alerts")
    local seenKeys, profileKeyMap = {}, {}
    local defaults = {}
    for defaultKey, value in pairs(mod.defaults or {}) do defaults[defaultKey] = value end
    for _, alert in ipairs(mod.alerts) do
        local legacyKey = alert and alert.key
        assert(type(legacyKey) == "string" and legacyKey ~= "", key .. " has an invalid alert key")
        assert(not seenKeys[legacyKey], key .. " has duplicate alert key " .. legacyKey)
        seenKeys[legacyKey] = true
        alert.legacyKey = legacyKey
        alert.key = key .. "__" .. legacyKey
        if legacyKey == "petNotAttacking" then
            mod._notAttackingEnabledKey = alert.key .. "Enabled"
        end
        for _, suffix in ipairs(PROFILE_ALERT_SUFFIXES) do
            local oldKey = legacyKey .. suffix
            local newKey = alert.key .. suffix
            profileKeyMap[oldKey] = newKey
            if defaults[oldKey] ~= nil then
                defaults[newKey] = defaults[oldKey]
                defaults[oldKey] = nil
            end
        end
    end
    local selectAlert = mod.GetHighestPriorityAlert
    mod.GetHighestPriorityAlert = function(module, db)
        wipe(NPA.unknownChecks)
        wipe(NPA.checkEvidence)
        local exists = NPA.PetExists()
        local dead
        if exists == true then dead = NPA.PetDead() end
        if exists == nil or (exists == true and dead == nil) then
            NPA.unknownChecks.all = true
            return nil
        end
        if exists == false or dead == true then
            NPA.ResetNotAttackingState()
            for _, label in ipairs(hot.deadOrMissingEvidence) do
                NPA.checkEvidence[label] = false
            end
            if exists == false then NPA.checkEvidence.tauntAuto = false end
        end
        if exists then
            NPA.checkEvidence.noPet = false
            if dead == false then NPA.checkEvidence.petDead = false end
        end
        return selectAlert(module, db)
    end
    local handleEvent = mod.OnEvent
    if handleEvent then
        mod.OnEvent = function(module, db, event, ...)
            if not db or not db.enabled then return true end
            if event:sub(1, 5) == "UNIT_" then
                local unit = ...
                if not IsAccessible(unit) or type(unit) ~= "string" then return true end
                if event == "UNIT_PET" and unit == "player" then
                    -- UNIT_PET invalidates unit-token continuity even if the new
                    -- pet is already present. No unproven GUID inference needed.
                    NPA.InterruptNotAttackingState()
                end
            end
            return handleEvent(module, db, event, ...)
        end
    end
    mod.defaults = defaults
    mod.profileKeyMap = profileKeyMap
    self.specModules[key] = mod
end

local function FindActiveModule(allowCache)
    activeClass = GetActiveClass()
    if not activeClass then return nil, nil end
    local currentSpecID = NPA.GetSpecID(allowCache)
    if not currentSpecID then return nil, nil end
    for key, mod in pairs(NPA.specModules) do
        if mod.class == activeClass then
            local ok, match = pcall(hot.Equals, mod.specID, currentSpecID)
            if ok and match then
                return key, mod, currentSpecID
            end
        end
    end
    return nil, nil, currentSpecID
end

local function IsFullyImplemented()
    return NPA.activeModule ~= nil
end

-- ============================================================
-- Class Theme Colors
-- ============================================================
local CLASS_THEME_DEFAULT = { r=0, g=0.8, b=1.0 }    -- #00CCFF

local function GetClassTheme()
    local cls = activeClass or GetActiveClass()
    if cls and C_ClassColor and C_ClassColor.GetClassColor then
        local col = C_ClassColor.GetClassColor(cls)
        if col then return col.r, col.g, col.b end
    end
    return CLASS_THEME_DEFAULT.r, CLASS_THEME_DEFAULT.g, CLASS_THEME_DEFAULT.b
end

-- ============================================================
-- LibSharedMedia
-- ============================================================
local LSM = LibStub and LibStub("LibSharedMedia-3.0", true)

-- ============================================================
-- Sounds
-- ============================================================
local VOICE_CLIPS = {
    ["Death Knight: Raise Ghoul"]   = NPA_MEDIA .. "deathknight_raise_ghoul.ogg",
    ["Death Knight: Ghoul in CC"]   = NPA_MEDIA .. "deathknight_ghoul_in_cc.ogg",
    ["Death Knight: Ghoul on Passive"]= NPA_MEDIA .. "deathknight_ghoul_on_passive.ogg",
    ["Death Knight: Ghoul Not Attacking"]= NPA_MEDIA .. "deathknight_ghoul_not_attacking.ogg",
    ["Hunter: Pet Died"]            = NPA_MEDIA .. "hunter_pet_died.ogg",
    ["Hunter: Call Pet"]            = NPA_MEDIA .. "hunter_call_pet.ogg",
    ["Hunter: Heal Pet"]            = NPA_MEDIA .. "hunter_heal_pet.ogg",
    ["Hunter: Pet in CC"]           = NPA_MEDIA .. "hunter_pet_in_cc.ogg",
    ["Hunter: Pet Not Attacking"]   = NPA_MEDIA .. "hunter_pet_not_attacking.ogg",
    ["Hunter: Pet on Passive"]      = NPA_MEDIA .. "hunter_pet_on_passive.ogg",
    ["Hunter: Toggle Pet Taunt"]    = NPA_MEDIA .. "hunter_toggle_pet_taunt.ogg",
    ["Hunter: Wake Up Pet"]         = NPA_MEDIA .. "hunter_wake_up_pet.ogg",
    ["Mage: Summon Water Ele"]      = NPA_MEDIA .. "mage_summon_water_ele.ogg",
    ["Mage: Summon Wele"]           = NPA_MEDIA .. "mage_summon_wele.ogg",
    ["Mage: Water Ele Died"]        = NPA_MEDIA .. "mage_water_ele_died.ogg",
    ["Mage: Wele Died"]             = NPA_MEDIA .. "mage_wele_died.ogg",
    ["Mage: Water Ele Health Low"]  = NPA_MEDIA .. "mage_water_ele_health_low.ogg",
    ["Mage: Wele Health Low"]       = NPA_MEDIA .. "mage_wele_health_low.ogg",
    ["Mage: Water Ele in CC"]       = NPA_MEDIA .. "mage_water_ele_in_cc.ogg",
    ["Mage: Wele in CC"]            = NPA_MEDIA .. "mage_wele_in_cc.ogg",
    ["Mage: Water Ele Not Attacking"]=NPA_MEDIA .. "mage_water_ele_not_attacking.ogg",
    ["Mage: Wele Not Attacking"]    = NPA_MEDIA .. "mage_wele_not_attacking.ogg",
    ["Mage: Water Ele on Passive"]  = NPA_MEDIA .. "mage_water_ele_on_passive.ogg",
    ["Mage: Wele on Passive"]       = NPA_MEDIA .. "mage_wele_on_passive.ogg",
    ["Warlock: Demon Died"]         = NPA_MEDIA .. "warlock_demon_died.ogg",
    ["Warlock: Summon Demon"]       = NPA_MEDIA .. "warlock_summon_demon.ogg",
    ["Warlock: Sacrifice Demon"]    = NPA_MEDIA .. "warlock_sacrifice_demon.ogg",
    ["Warlock: Heal Demon"]         = NPA_MEDIA .. "warlock_heal_demon.ogg",
    ["Warlock: Demon in CC"]        = NPA_MEDIA .. "warlock_demon_in_cc.ogg",
    ["Warlock: Demon Not Attacking"]= NPA_MEDIA .. "warlock_demon_not_attacking.ogg",
    ["Warlock: Demon on Passive"]   = NPA_MEDIA .. "warlock_demon_on_passive.ogg",
    ["Warlock: Toggle Demon Taunt"] = NPA_MEDIA .. "warlock_toggle_demon_taunt.ogg",
}

local CLASS_VOICE_PREFIX = {
    DEATHKNIGHT = "Death Knight",
    HUNTER      = "Hunter",
    MAGE        = "Mage",
    WARLOCK     = "Warlock",
}

local function GetActiveClassVoicePrefix()
    local mod = NPA.activeModule
    if not mod then return nil end
    return CLASS_VOICE_PREFIX[mod.class]
end

local BUNDLED_SOUNDS = {
    ["Bell"]             = NPA_MEDIA .. "Bell.ogg",
    ["Bleeper"]          = NPA_MEDIA .. "Bleeper.ogg",
    ["Drums"]            = NPA_MEDIA .. "Drums.ogg",
    ["Heartbeat Single"] = NPA_MEDIA .. "HeartbeatSingle.ogg",
    ["Lamp"]             = NPA_MEDIA .. "Lamp.ogg",
    ["Metal Gear Spotted"] = NPA_MEDIA .. "MetalGearSpotted.ogg",
    ["Oh No"]            = NPA_MEDIA .. "OhNo.ogg",
    ["Ping"]             = NPA_MEDIA .. "Ping.ogg",
    ["Redfox"]           = NPA_MEDIA .. "Redfox.ogg",
    ["Robot Blip"]       = NPA_MEDIA .. "RobotBlip.ogg",
    ["Sharp Punch"]      = NPA_MEDIA .. "SharpPunch.ogg",
    ["Shotgun"]          = NPA_MEDIA .. "Shotgun.ogg",
    ["Sonar"]            = NPA_MEDIA .. "Sonar.ogg",
    ["Sonarr"]           = NPA_MEDIA .. "Sonarr.ogg",
    ["Water Drop"]       = NPA_MEDIA .. "WaterDrop.ogg",
}

local SOUND_NAME_RENAMES = {
    HeartbeatSingle  = "Heartbeat Single",
    MetalGearSpotted = "Metal Gear Spotted",
    OhNo             = "Oh No",
    RobotBlip        = "Robot Blip",
    SharpPunch       = "Sharp Punch",
    WaterDrop        = "Water Drop",
}

if LSM then
    for name, path in pairs(BUNDLED_SOUNDS) do
        LSM:Register("sound", name, path)
    end
end

if LSM then
    for name, path in pairs(VOICE_CLIPS) do
        LSM:Register("sound", name, path)
    end
end

local function GetSoundPath(name)
    if not name then return BUNDLED_SOUNDS["Robot Blip"] end
    local override = L:GetSoundOverride(name)
    if override then return override end
    if BUNDLED_SOUNDS[name] then return BUNDLED_SOUNDS[name] end
    if VOICE_CLIPS[name]    then return VOICE_CLIPS[name]    end
    if LSM then
        local p = LSM:Fetch("sound", name)
        if type(p) == "string" then return p:gsub("/", "\\") end
    end
    return BUNDLED_SOUNDS["Robot Blip"]
end

local function IsTTSSound(name)
    return type(name) == "string" and name:match("^[^:]+:") ~= nil
end
NPA.IsTTSSound = IsTTSSound

local function GetTTSPrefix(name)
    return type(name) == "string" and name:match("^([^:]+):") or nil
end

local function ClassAwareSoundName(alertKey)
    local db = NPA.db
    local stored = db and db[alertKey .. "SoundName"]
    if stored and not IsTTSSound(stored) then return stored end
    local prefix = GetActiveClassVoicePrefix()
    if stored and prefix and GetTTSPrefix(stored) == prefix then
        return stored
    end
    local mod = NPA.activeModule
    if mod and mod.alerts then
        for _, a in ipairs(mod.alerts) do
            if a.key == alertKey then return a.defaultSound end
        end
    end
    return stored
end

local function SoundNameOrder(a, b)
    local aTTS, bTTS = IsTTSSound(a), IsTTSSound(b)
    if aTTS ~= bTTS then return aTTS end
    return a < b
end

local SOUND_NAMES = {}
do
    for k in pairs(BUNDLED_SOUNDS) do SOUND_NAMES[#SOUND_NAMES+1] = k end
    for k in pairs(VOICE_CLIPS)    do SOUND_NAMES[#SOUND_NAMES+1] = k end
    table.sort(SOUND_NAMES, SoundNameOrder)
end

function NPA:RegisterBundledSound(name, path)
    if type(name) ~= "string" or name == "" or type(path) ~= "string" or path == "" then
        return false
    end
    if BUNDLED_SOUNDS[name] or VOICE_CLIPS[name] then return true end
    VOICE_CLIPS[name] = path
    SOUND_NAMES[#SOUND_NAMES+1] = name
    table.sort(SOUND_NAMES, SoundNameOrder)
    if LSM then LSM:Register("sound", name, path) end
    return true
end

-- ============================================================
-- Fonts
-- ============================================================
-- All 32 quarantined faces restored by explicit author request on 2026-09-05.
-- Included font notices remain separate from the addon MIT licence.
local BUNDLED_FONTS = {
    ["Accidental Presidency"] = NPA_FONTS .. "Accidental Presidency.ttf",
    ["Action Man"] = NPA_FONTS .. "ActionMan.ttf",
    ["Alba Super"] = NPA_FONTS .. "ALBAS___.ttf",
    ["Arm Wrestler"] = NPA_FONTS .. "ArmWrestler.ttf",
    ["Avant Garde LT Book"] = NPA_FONTS .. "AvantGarde_LT_Book_Regular.ttf",
    ["Baars"] = NPA_FONTS .. "BAARS___.TTF",
    ["Blazed"] = NPA_FONTS .. "Blazed.ttf",
    ["Boris Black Bloxx"] = NPA_FONTS .. "BorisBlackBloxx.ttf",
    ["Boris Black Bloxx Dirty"] = NPA_FONTS .. "BorisBlackBloxxDirty.ttf",
    ["Century Gothic"] = NPA_FONTS .. "centurygothic.ttf",
    ["Collegia"] = NPA_FONTS .. "COLLEGIA.ttf",
    ["Continuum Medium"] = NPA_FONTS .. "ContinuumMedium.ttf",
    ["Die Die Die"] = NPA_FONTS .. "DieDieDie.ttf",
    ["Diogenes"] = NPA_FONTS .. "DIOGENES.ttf",
    ["Disko"] = NPA_FONTS .. "Disko.ttf",
    ["Expressway Bold"] = NPA_FONTS .. "Expressway-Bold.ttf",
    ["Fraks"] = NPA_FONTS .. "FRAKS___.ttf",
    ["Homespun"] = NPA_FONTS .. "Homespun.ttf",
    ["Impact"] = NPA_FONTS .. "impact.ttf",
    ["Mystik Orbs"] = NPA_FONTS .. "MystikOrbs.ttf",
    ["Pokemon Solid"] = NPA_FONTS .. "Pokemon Solid.ttf",
    ["Rock Show Whiplash"] = NPA_FONTS .. "Rock Show Whiplash.ttf",
    ["SF Diego Sans"] = NPA_FONTS .. "SF Diego Sans.ttf",
    ["Solange"] = NPA_FONTS .. "Solange.ttf",
    ["Starcine"] = NPA_FONTS .. "starcine.ttf",
    ["Trashco"] = NPA_FONTS .. "trashco.ttf",
    ["Verdana"] = NPA_FONTS .. "Verdana.ttf",
    ["Waltograph UI"] = NPA_FONTS .. "waltographUI.ttf",
    ["X360"] = NPA_FONTS .. "X360.ttf",
    ["Yanone Kaffeesatz"] = NPA_FONTS .. "YanoneKaffeesatz-Regular.ttf",

    ["Cabin"]                   = NPA_FONTS .. "Cabin-Regular.ttf",
    ["Celestia Medium Redux"]   = NPA_FONTS .. "CelestiaMediumRedux1.55.ttf",
    ["DejaVu Sans"]             = NPA_FONTS .. "DejaVuSans.ttf",
    ["DejaVu Sans Bold"]        = NPA_FONTS .. "DejaVuSans-Bold.ttf",
    ["Gotham Narrow Ultra"]     = NPA_FONTS .. "GothamNarrow-Ultra.ttf",
    ["JetBrains Mono"]          = NPA_FONTS .. "JetBrainsMono-Regular.ttf",
    ["Liberation Sans"]         = NPA_FONTS .. "LiberationSans-Regular.ttf",
    ["Liberation Serif"]        = NPA_FONTS .. "LiberationSerif-Regular.ttf",
    ["Nanum Gothic"]            = NPA_FONTS .. "NanumGothic-Regular.ttf",
    ["Nunito"]                  = NPA_FONTS .. "Nunito-Regular.ttf",
    ["Prototype"]               = NPA_FONTS .. "Prototype.ttf",
    ["PT Sans Narrow Bold"]     = NPA_FONTS .. "PTSansNarrow-Bold.ttf",
    ["Roboto Condensed Bold"]   = NPA_FONTS .. "RobotoCondensed-Bold.ttf",
    ["Ubuntu Condensed"]        = NPA_FONTS .. "Ubuntu-C.ttf",
    ["Ubuntu Light"]            = NPA_FONTS .. "Ubuntu-L.ttf",
}
local DEFAULT_FONT_NAME = "Gotham Narrow Ultra"
local ALERT_FALLBACK_FONT_NAME = "Roboto Condensed Bold"
local UI_FONT_NAME = "Prototype"
local UI_FALLBACK_FONT_NAME = "PT Sans Narrow Bold"
local REMOVED_FONTS = { ["Friz Quadrata"] = true }

if LSM then
    for name, path in pairs(BUNDLED_FONTS) do
        LSM:Register("font", name, path)
    end
end

local EXCLUDED_LSM_FONTS = {
    ["Friz Quadrata TT"] = true,
}

local CJK_LOCALES = { zhCN = true, zhTW = true, koKR = true }
local CYRILLIC_LOCALES = { ruRU = true }
-- Faces whose cmap carries no Cyrillic block. Measured per file; a ruRU client
-- selecting one of these would render tofu, so it is substituted. Every other
-- bundled face renders Cyrillic and the user's choice is honoured.
local NO_CYRILLIC_FONTS = {
    ["Accidental Presidency"] = true,
    ["Action Man"] = true,
    ["Alba Super"] = true,
    ["Arm Wrestler"] = true,
    ["Avant Garde LT Book"] = true,
    ["Baars"] = true,
    ["Blazed"] = true,
    ["Boris Black Bloxx"] = true,
    ["Boris Black Bloxx Dirty"] = true,
    ["Collegia"] = true,
    ["Continuum Medium"] = true,
    ["Die Die Die"] = true,
    ["Diogenes"] = true,
    ["Disko"] = true,
    ["Fraks"] = true,
    ["Mystik Orbs"] = true,
    ["Pokemon Solid"] = true,
    ["SF Diego Sans"] = true,
    ["Solange"] = true,
    ["Starcine"] = true,
    ["Trashco"] = true,
    ["Waltograph UI"] = true,
    ["Yanone Kaffeesatz"] = true,

    ["Cabin"] = true,
    ["Nanum Gothic"] = true,
    ["Prototype"] = true,
}
-- Faces whose cmap lacks the Latin-1 Supplement / Latin Extended-A accents these
-- locales require. Measured per file.
local LATIN_EXT_LOCALES = {
    deDE = true, frFR = true, esES = true, esMX = true, ptBR = true, itIT = true,
}
local NO_LATIN_EXT_FONTS = {
    ["Accidental Presidency"] = true,
    ["Action Man"] = true,
    ["Alba Super"] = true,
    ["Arm Wrestler"] = true,
    ["Die Die Die"] = true,
    ["Fraks"] = true,
    ["Mystik Orbs"] = true,
    ["SF Diego Sans"] = true,
    ["Trashco"] = true,

    ["Nanum Gothic"] = true,   -- 1/35
}
local CJK_FONT_CANDIDATES = {
    zhTW = { "Fonts\\ARKai_T.ttf", "Fonts\\bKAI00M.ttf", "Fonts\\ARHei.ttf", "Fonts\\bHEI00M.ttf", "Fonts\\ARKai_C.ttf" },
    zhCN = { "Fonts\\ARHei.ttf", "Fonts\\ARKai_C.ttf", "Fonts\\bHEI00M.ttf", "Fonts\\bKAI00M.ttf" },
    koKR = { "Fonts\\2002.ttf", "Fonts\\K_Pagetext.TTF", "Fonts\\bHEI00M.ttf" },
}
local cjkFontResolved, fontProbeFS, fontPathUsable = {}, nil, {}
local fontProbeSerial = 0
local function IsUsableFontPath(path)
    if type(path) ~= "string" or path == "" then return false end
    if fontPathUsable[path] ~= nil then return fontPathUsable[path] end
    if not UIParent or not UIParent.CreateFontString or type(CreateFont) ~= "function" then return false end
    -- Live 12.1 can reject a cold face through FontString:SetFont. Attaching
    -- a Font object initializes it before ordinary alert FontStrings use it.
    -- Verify readback rather than the setter's return value.
    local ok, loaded = pcall(function()
        -- Give each uncached path its own face, avoiding stale attachment state.
        fontProbeSerial = fontProbeSerial + 1
        local fontProbeObject = CreateFont(tostring(ADDON_NAME or "NemPetAlerts") .. "FontProbe" .. fontProbeSerial)
        fontProbeFS = fontProbeFS or UIParent:CreateFontString(nil, "ARTWORK")
        fontProbeObject:SetFont(path, 12, "")
        fontProbeFS:SetFontObject(fontProbeObject)
        return fontProbeFS:GetFont()
    end)
    fontPathUsable[path] = ok and type(loaded) == "string"
        and loaded:gsub("/", "\\"):lower() == path:gsub("/", "\\"):lower()
    return fontPathUsable[path]
end
local function ResolveCJKFont(locale)
    if cjkFontResolved[locale] ~= nil then return cjkFontResolved[locale] or nil end
    for _, path in ipairs(CJK_FONT_CANDIDATES[locale] or {}) do
        if IsUsableFontPath(path) then
            cjkFontResolved[locale] = path
            return path
        end
    end
    cjkFontResolved[locale] = false
    return nil
end
local function LocaleFontOverride()
    local loc = L.GetLocale and L:GetLocale()
    if CJK_LOCALES[loc] then return ResolveCJKFont(loc) or STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF" end
    return nil
end

local function IsCyrillicLocale()
    local loc = L.GetLocale and L:GetLocale()
    return CYRILLIC_LOCALES[loc] == true
end

local function IsLatinExtLocale()
    local loc = L.GetLocale and L:GetLocale()
    return LATIN_EXT_LOCALES[loc] == true
end

local function ResolveAvailableFontPath(name)
    local bundled = BUNDLED_FONTS[name]
    if bundled then return IsUsableFontPath(bundled) and bundled or nil end
    if LSM then
        local path = LSM:Fetch("font", name)
        if type(path) == "string" then
            path = path:gsub("/", "\\")
            if IsUsableFontPath(path) then return path end
        end
    end
    return nil
end

local function ResolveUIFont()
    local override = LocaleFontOverride()
    if override then return override end
    if IsCyrillicLocale() then return BUNDLED_FONTS[UI_FALLBACK_FONT_NAME] end
    return ResolveAvailableFontPath(UI_FONT_NAME) or BUNDLED_FONTS[UI_FALLBACK_FONT_NAME]
end
NPA.ResolveUIFont = ResolveUIFont

local function GetCurrentFontPath()
    local override = LocaleFontOverride()
    if override then return override end
    local db = NPA.db
    local name = db and db.fontName or DEFAULT_FONT_NAME
    if (IsCyrillicLocale() and NO_CYRILLIC_FONTS[name])
        or (IsLatinExtLocale() and NO_LATIN_EXT_FONTS[name]) then
        name = ALERT_FALLBACK_FONT_NAME
    end
    return ResolveAvailableFontPath(name) or BUNDLED_FONTS[ALERT_FALLBACK_FONT_NAME]
end

local function GetFontFlags()
    local db = NPA.db
    return (db and db.fontOutline) or "OUTLINE"
end

local FONT_NAME_RENAMES = {
    ["Fritz Quadrata"] = "Friz Quadrata",
}

local function NormalizeMediaNames(settings)
    if type(settings) ~= "table" then return end
    if FONT_NAME_RENAMES[settings.fontName] then
        settings.fontName = FONT_NAME_RENAMES[settings.fontName]
    end
    if REMOVED_FONTS[settings.fontName] then settings.fontName = DEFAULT_FONT_NAME end
    for key, value in pairs(settings) do
        if type(key) == "string" and key:match("SoundName$") and SOUND_NAME_RENAMES[value] then
            settings[key] = SOUND_NAME_RENAMES[value]
        end
    end
end

-- ============================================================
-- Saved-Variable Defaults
-- ============================================================
local CORE_DEFAULTS = {
    enabled          = true,
    voiceEnabled     = true,
    flash            = true,
    flashStyle       = "pulse",
    fontSize         = 25,
    fontName         = DEFAULT_FONT_NAME,
    fontOutline      = "OUTLINE",
    x                = 0,
    y                = 265, -- Clear of DPS (115) and Tank/Healer (180); rows span +50..-75 (315..190).
    point            = "CENTER",
    relativePoint    = "CENTER",
    relativeTo       = "UIParent",
    healPetThreshold = 50,
    soundChannel     = "Master",
    localeOverride   = "auto",
    -- Ordinary alerts collapse to -25, with the silent health display at -50. Saved
    -- alertOffsets values are ignored while this is set, never overwritten.
    singleAlertPosition = false,
    -- Suppress live alerts while resting (in cities/inns). Turning this off
    -- allows live alerts in town, e.g. on city training dummies.
    disableInTown    = true,
    ver              = 9,
}

-- Saved per-alert Y offsets are clamped to this on entry. The display frame is
-- only 160 tall, so anything past this is already far outside the drag handle.
local ALERT_OFFSET_LIMIT = 400

local CONFIRM_POPUP = "NEMPETALERTS_CONFIRM"
if not StaticPopupDialogs[CONFIRM_POPUP] then
    StaticPopupDialogs[CONFIRM_POPUP] = {
        text = "%s", button1 = YES, button2 = NO,
        OnAccept = function(self) local d = self.data; if d and d.onAccept then d.onAccept() end end,
        timeout = 0, whileDead = true, hideOnEscape = true, showAlert = true,
    }
end
local function ShowConfirm(msg, onAccept)
    StaticPopup_Show(CONFIRM_POPUP, msg, nil, { onAccept = onAccept })
end

local coreState = {
    unlocked             = false,
    testMode             = false,
    testTicker           = nil,
    currentMessage       = nil,
    lastDisplayedIdx     = nil,
    lastCueTime          = 0,
    suppressCueUntil     = 0,
    cueGeneration        = 0,
    petSettleUntil       = 0,
    lastFullEvaluateTime = 0,
}

local ACTIVATION_SUPPRESS   = 1.0

-- ============================================================
-- Saved-Variable Key Routing
-- ============================================================
local GLOBAL_KEYS = {
    enabled = true, voiceEnabled = true,
    flash = true, fontSize = true, fontName = true,
    x = true, y = true, point = true, relativePoint = true,
    relativeTo = true, ver = true,
}

-- ============================================================
-- Utility
-- ============================================================
local function MergeDefaults(dst, src)
    for k, v in pairs(src) do
        if type(v) == "table" then
            if type(dst[k]) ~= "table" then dst[k] = {} end
            MergeDefaults(dst[k], v)
        elseif dst[k] == nil then
            dst[k] = v
        end
    end
end

local PROFILE_MAX_FIELDS = 1024
local PROFILE_MAX_STRING = 512
local PROFILE_POINTS = {
    TOPLEFT=true, TOP=true, TOPRIGHT=true, LEFT=true, CENTER=true,
    RIGHT=true, BOTTOMLEFT=true, BOTTOM=true, BOTTOMRIGHT=true,
}
local PROFILE_CHANNELS = { Master=true, Music=true, SFX=true, Ambience=true, Dialog=true }
local PROFILE_OUTLINES = { [""]=true, OUTLINE=true, THICKOUTLINE=true }
local PROFILE_FLASH_STYLES = { pulse=true, fade=true }
local PROFILE_MAX_ORPHANS = 512
local PROFILE_ALERT_SUFFIX_TYPES = {
    Enabled = "boolean", SoundEnabled = "boolean", SoundName = "string", AlertText = "string",
}

local function IsFiniteProfileNumber(value)
    return type(value) == "number" and value == value and value > -1000000 and value < 1000000
end

local function OrphanedAlertSuffix(key)
    if not key:find("__", 1, true) then return nil end
    for suffix, expected in pairs(PROFILE_ALERT_SUFFIX_TYPES) do
        if #key > #suffix and key:sub(-#suffix) == suffix then
            local head = key:sub(1, #key - #suffix)
            if head:match("^[%a][%w]*__%a[%w]*$") then return expected end
        end
    end
    return nil
end

local function IsNamespacedAlertKey(key)
    return type(key) == "string" and #key <= 100
        and key:match("^[%a][%w]*__%a[%w]*$") ~= nil
end

local profileSchemaCache
local function BuildProfileSchema()
    local schema, alertKeys, legacyFields, legacyDestinations = {}, {}, {}, {}
    for key, value in pairs(CORE_DEFAULTS) do schema[key] = type(value) end
    for _, mod in pairs(NPA.specModules) do
        for key, value in pairs(mod.defaults or {}) do schema[key] = type(value) end
        for _, alert in ipairs(mod.alerts or {}) do
            local key = alert.key
            if key then
                alertKeys[key] = true
                for suffix, expected in pairs(PROFILE_ALERT_SUFFIX_TYPES) do
                    schema[key .. suffix] = expected
                    if alert.legacyKey then
                        local oldKey = alert.legacyKey .. suffix
                        local entry = legacyFields[oldKey]
                        if not entry then
                            entry = { expected = expected, destinations = {} }
                            legacyFields[oldKey] = entry
                        end
                        entry.destinations[#entry.destinations + 1] = key .. suffix
                    end
                end
                if alert.legacyKey then
                    local destinations = legacyDestinations[alert.legacyKey]
                    if not destinations then
                        destinations = {}
                        legacyDestinations[alert.legacyKey] = destinations
                    end
                    destinations[#destinations + 1] = key
                end
            end
        end
    end
    schema.alertColors  = "colors"
    schema.alertOffsets = "offsets"
    return schema, alertKeys, legacyFields, legacyDestinations
end

local function GetProfileSchema()
    if not profileSchemaCache then
        local schema, alertKeys, legacyFields, legacyDestinations = BuildProfileSchema()
        profileSchemaCache = {
            schema = schema, alertKeys = alertKeys,
            legacyFields = legacyFields, legacyDestinations = legacyDestinations,
        }
    end
    return profileSchemaCache.schema, profileSchemaCache.alertKeys,
        profileSchemaCache.legacyFields, profileSchemaCache.legacyDestinations
end

local function IsKnownLocale(locale)
    if locale == "auto" then return true end
    if L.IsRegisteredLocale and L:IsRegisteredLocale(locale) then return true end
    if not L.GetAvailableLocales then return false end
    for _, info in ipairs(L:GetAvailableLocales()) do
        if info.Key == locale then return true end
    end
    return false
end

function NPA.SanitizeImportedProfile(input)
    if type(input) ~= "table" then return nil end
    local schema, alertKeys, legacyFields, legacyDestinations = GetProfileSchema()
    local clean, legacyValues, fieldCount, orphanCount = {}, {}, 0, 0

    local function SanitizeScalar(key, value, expected)
        if type(value) ~= expected then return false end
        if expected == "number" then
            if not IsFiniteProfileNumber(value) then return false end
            if key == "fontSize" and (value < 1 or value > 100 or value ~= math_floor(value)) then return false end
            if key == "healPetThreshold" and (value < 1 or value > 99) then return false end
            if key == "feedPetThreshold" and (value ~= 1 and value ~= 2) then return false end
            if key == "ver" and (value < 0 or value > CORE_DEFAULTS.ver or value ~= math_floor(value)) then return false end
        elseif expected == "string" then
            if #value > PROFILE_MAX_STRING or value:find("%z") then return false end
            if key == "fontName" and FONT_NAME_RENAMES[value] then value = FONT_NAME_RENAMES[value] end
            if key:sub(-9) == "SoundName" and SOUND_NAME_RENAMES[value] then value = SOUND_NAME_RENAMES[value] end
            if (key == "point" or key == "relativePoint") and not PROFILE_POINTS[value] then return false end
            if key == "relativeTo" and value ~= "UIParent" then return false end
            if key == "soundChannel" and not PROFILE_CHANNELS[value] then return false end
            if key == "fontOutline" and not PROFILE_OUTLINES[value] then return false end
            if key == "flashStyle" and not PROFILE_FLASH_STYLES[value] then return false end
            if key == "localeOverride" and not IsKnownLocale(value) then return false end
        end
        return true, value
    end

    for key, value in pairs(input) do
        fieldCount = fieldCount + 1
        if fieldCount > PROFILE_MAX_FIELDS or type(key) ~= "string" or #key > 100 then return nil end
        local expected = schema[key]
        if expected == "colors" then
            if type(value) ~= "table" then return nil end
            local colors, legacyColors, colorCount = {}, {}, 0
            for alertKey, color in pairs(value) do
                colorCount = colorCount + 1
                if colorCount > 256 or (not alertKeys[alertKey] and not legacyDestinations[alertKey]
                   and not IsNamespacedAlertKey(alertKey))
                   or type(color) ~= "table" then return nil end
                local r, g, b = color.r, color.g, color.b
                if not IsFiniteProfileNumber(r) or not IsFiniteProfileNumber(g) or not IsFiniteProfileNumber(b)
                   or r < 0 or r > 1 or g < 0 or g > 1 or b < 0 or b > 1 then
                    return nil
                end
                if alertKeys[alertKey] or IsNamespacedAlertKey(alertKey) then
                    colors[alertKey] = { r=r, g=g, b=b }
                else
                    legacyColors[alertKey] = { r=r, g=g, b=b }
                end
            end
            for legacyKey, color in pairs(legacyColors) do
                for _, destination in ipairs(legacyDestinations[legacyKey]) do
                    if colors[destination] == nil then colors[destination] = { r=color.r, g=color.g, b=color.b } end
                end
            end
            clean.alertColors = colors
        elseif expected == "offsets" then
            if type(value) ~= "table" then return nil end
            local offsets, legacyOffsets, offsetCount = {}, {}, 0
            for alertKey, offset in pairs(value) do
                offsetCount = offsetCount + 1
                if offsetCount > 256 or (not alertKeys[alertKey] and not legacyDestinations[alertKey]
                   and not IsNamespacedAlertKey(alertKey)) then return nil end
                if not IsFiniteProfileNumber(offset) or offset ~= math_floor(offset)
                   or offset < -ALERT_OFFSET_LIMIT or offset > ALERT_OFFSET_LIMIT then return nil end
                if alertKeys[alertKey] or IsNamespacedAlertKey(alertKey) then
                    offsets[alertKey] = offset
                else
                    legacyOffsets[alertKey] = offset
                end
            end
            for legacyKey, offset in pairs(legacyOffsets) do
                for _, destination in ipairs(legacyDestinations[legacyKey]) do
                    if offsets[destination] == nil then offsets[destination] = offset end
                end
            end
            clean.alertOffsets = offsets
        elseif expected then
            local valid, sanitized = SanitizeScalar(key, value, expected)
            if not valid then return nil end
            clean[key] = sanitized
        elseif legacyFields[key] then
            local legacy = legacyFields[key]
            local valid, sanitized = SanitizeScalar(key, value, legacy.expected)
            if not valid then return nil end
            legacyValues[key] = sanitized
        else
            local orphanType = OrphanedAlertSuffix(key)
            if orphanType then
                local valid, sanitized = SanitizeScalar(key, value, orphanType)
                if valid then
                    orphanCount = orphanCount + 1
                    if orphanCount > PROFILE_MAX_ORPHANS then return nil end
                    clean[key] = sanitized
                end
            end
        end
    end

    for oldKey, value in pairs(legacyValues) do
        for _, destination in ipairs(legacyFields[oldKey].destinations) do
            if clean[destination] == nil then clean[destination] = value end
        end
    end
    if clean.ver == nil then clean.ver = 0 end
    return clean
end

local function MergeRecoveredProfile(target, recovered)
    for key, value in pairs(recovered or {}) do
        if key == "alertColors" or key == "alertOffsets" then
            target[key] = target[key] or {}
            for alertKey, alertValue in pairs(value) do target[key][alertKey] = alertValue end
        elseif key ~= "ver" then target[key] = value end
    end
end

function NPA.RepairSavedProfile(input)
    if type(input) ~= "table" then return nil end
    local clean = NPA.SanitizeImportedProfile(input)
    if clean then return clean end
    local schema, alertKeys, legacyFields, legacyDestinations = GetProfileSchema()
    local legacyRecovered, currentRecovered, recoveredVersion = {}, {}, 0
    if input.ver ~= nil then
        local versionOnly = NPA.SanitizeImportedProfile({ ver = input.ver })
        if versionOnly then recoveredVersion = versionOnly.ver end
    end
    for key in pairs(legacyFields) do
        if input[key] ~= nil then
            local partial = NPA.SanitizeImportedProfile({ [key] = input[key] })
            if partial then MergeRecoveredProfile(legacyRecovered, partial) end
        end
    end
    for key, expected in pairs(schema) do
        if expected ~= "colors" and expected ~= "offsets" and input[key] ~= nil then
            local partial = NPA.SanitizeImportedProfile({ [key] = input[key] })
            if partial then MergeRecoveredProfile(currentRecovered, partial) end
        end
    end
    local inputColors = type(input.alertColors) == "table" and input.alertColors or {}
    local inputOffsets = type(input.alertOffsets) == "table" and input.alertOffsets or {}
    for legacyKey in pairs(legacyDestinations) do
        if inputColors[legacyKey] ~= nil then
            local partial = NPA.SanitizeImportedProfile({ alertColors = { [legacyKey] = inputColors[legacyKey] } })
            if partial then MergeRecoveredProfile(legacyRecovered, partial) end
        end
        if inputOffsets[legacyKey] ~= nil then
            local partial = NPA.SanitizeImportedProfile({ alertOffsets = { [legacyKey] = inputOffsets[legacyKey] } })
            if partial then MergeRecoveredProfile(legacyRecovered, partial) end
        end
    end
    for alertKey in pairs(alertKeys) do
        if inputColors[alertKey] ~= nil then
            local partial = NPA.SanitizeImportedProfile({ alertColors = { [alertKey] = inputColors[alertKey] } })
            if partial then MergeRecoveredProfile(currentRecovered, partial) end
        end
        if inputOffsets[alertKey] ~= nil then
            local partial = NPA.SanitizeImportedProfile({ alertOffsets = { [alertKey] = inputOffsets[alertKey] } })
            if partial then MergeRecoveredProfile(currentRecovered, partial) end
        end
    end
    local orphanCount = 0
    for alertKey, color in pairs(inputColors) do
        if not alertKeys[alertKey] and IsNamespacedAlertKey(alertKey) then
            orphanCount = orphanCount + 1
            if orphanCount > PROFILE_MAX_ORPHANS then break end
            local partial = NPA.SanitizeImportedProfile({ alertColors = { [alertKey] = color } })
            if partial then MergeRecoveredProfile(currentRecovered, partial) end
        end
    end
    for alertKey, offset in pairs(inputOffsets) do
        if not alertKeys[alertKey] and IsNamespacedAlertKey(alertKey) then
            orphanCount = orphanCount + 1
            if orphanCount > PROFILE_MAX_ORPHANS then break end
            local partial = NPA.SanitizeImportedProfile({ alertOffsets = { [alertKey] = offset } })
            if partial then MergeRecoveredProfile(currentRecovered, partial) end
        end
    end
    local recovered = {}
    MergeRecoveredProfile(recovered, legacyRecovered)
    MergeRecoveredProfile(recovered, currentRecovered)
    recovered.ver = recoveredVersion
    recovered.alertColors = recovered.alertColors or {}
    recovered.alertOffsets = recovered.alertOffsets or {}
    return recovered
end

local function ValidProfileName(name)
    return type(name) == "string" and name ~= "" and #name <= PROFILE_MAX_STRING and not name:find("%z")
end

function NPA.RepairSavedVariables(store, charKey, defaultName)
    store = type(store) == "table" and store or {}
    -- A nil charKey is an UNKNOWN identity: repair the store without binding it.
    if type(charKey) ~= "string" then charKey = nil end
    defaultName = ValidProfileName(defaultName) and defaultName or "Default"
    local rawProfiles = type(store.profiles) == "table" and store.profiles or {}
    local rawKeys = type(store.profileKeys) == "table" and store.profileKeys or {}
    local profiles = {}
    local function RepairLegacyProfile(rawProfile)
        local legacy, fieldCount = {}, 0
        for key, value in pairs(rawProfile) do
            fieldCount = fieldCount + 1
            if fieldCount > PROFILE_MAX_FIELDS then break end
            if type(key) == "string" and #key <= 100 then
                if key == "alerts" then
                    if type(value) == "table" then
                        local alerts, count = {}, 0
                        for alertKey, enabled in pairs(value) do
                            count = count + 1
                            if count > 128 then break end
                            if type(alertKey) == "string" and #alertKey <= 100
                               and type(enabled) == "boolean" then alerts[alertKey] = enabled end
                        end
                        legacy.alerts = alerts
                    end
                elseif key == "global" then
                    if type(value) == "table" then
                        legacy.global = CopyTable(value)
                        legacy.global.ver = tonumber(legacy.global.ver) or 0
                    end
                elseif key == "specs" then
                    if type(value) == "table" then
                        legacy.specs = {}
                        for specKey, bucket in pairs(value) do
                            if ValidProfileName(specKey) and type(bucket) == "table" then
                                legacy.specs[specKey] = CopyTable(bucket)
                            end
                        end
                    end
                elseif key == "_pendingSpecMigration" then
                    if type(value) == "table" then legacy[key] = CopyTable(value) end
                elseif type(value) == "table" then
                    legacy[key] = CopyTable(value)
                else
                    legacy[key] = value
                end
            end
        end
        if rawProfile.global ~= nil or rawProfile.specs ~= nil then
            legacy.global = legacy.global or { ver = 4 }
            legacy.specs = legacy.specs or {}
        end
        local version = tonumber(rawProfile.ver)
        if version then legacy.ver = version end
        return legacy
    end
    local function RecoverProfile(name)
        if profiles[name] ~= nil or not ValidProfileName(name) or type(rawProfiles[name]) ~= "table" then return false end
        local rawProfile = rawProfiles[name]
        local legacyVersion = tonumber(rawProfile.ver)
        if (legacyVersion and legacyVersion < 7) or rawProfile.alerts ~= nil
           or rawProfile._pendingSpecMigration ~= nil
           or (rawProfile.global ~= nil and rawProfile.specs ~= nil) then
            profiles[name] = RepairLegacyProfile(rawProfile)
            return true
        end
        local profile = NPA.RepairSavedProfile(rawProfile)
        if not profile then return false end
        MergeDefaults(profile, CORE_DEFAULTS)
        profiles[name] = profile
        return true
    end
    if not RecoverProfile(defaultName) then
        profiles[defaultName] = {}
        MergeDefaults(profiles[defaultName], CORE_DEFAULTS)
    end
    local requested = charKey and rawKeys[charKey]
    if ValidProfileName(requested) then RecoverProfile(requested) end
    for name in pairs(rawProfiles) do RecoverProfile(name) end
    local profileKeys = {}
    if charKey then
        local activeName = ValidProfileName(requested) and profiles[requested] and requested or defaultName
        profileKeys[charKey] = activeName
    end
    for key, name in pairs(rawKeys) do
        if key ~= charKey and type(key) == "string" and #key <= PROFILE_MAX_STRING and not key:find("%z")
           and ValidProfileName(name) and profiles[name] then profileKeys[key] = name end
    end
    store.profiles, store.profileKeys = profiles, profileKeys
    return store
end

local function Msg(text)
    -- Mirrored so /npa debug, /npa status and /npa perf land in diagnostics as well as
    -- chat; that is what makes a readout copyable out of one window instead of scrollback.
    DiagLog("npa", "%s", tostring(text))
    if DEFAULT_CHAT_FRAME then
        DEFAULT_CHAT_FRAME:AddMessage(
            "|cff66ccffNem: Pet Alerts:|r " .. tostring(text))
    end
end

local function CmdLine(command, description)
    return "  " .. ColorText("ffffd700", command) .. "  —  " .. description
end

local function AliasCmdLine(command)
    return "  " .. string_format(L["(All commands also work with %s)"], ColorText("ffffd700", command))
end

local function ResolveRelativeFrame(db)
    if db.relativeTo and db.relativeTo ~= "UIParent" then
        return _G[db.relativeTo] or UIParent
    end
    return UIParent
end

NPA.Msg           = Msg
NPA.issecretvalue = issecretvalue

-- ============================================================
-- Sound Playback
-- ============================================================
local VOICE_PRIO_LOW      = 1
local VOICE_PRIO_NORMAL   = 2
local VOICE_PRIO_HIGH     = 3
local VOICE_PRIO_CRITICAL = 4
NPA.VOICE_PRIO_LOW      = VOICE_PRIO_LOW
NPA.VOICE_PRIO_NORMAL   = VOICE_PRIO_NORMAL
NPA.VOICE_PRIO_HIGH     = VOICE_PRIO_HIGH
NPA.VOICE_PRIO_CRITICAL = VOICE_PRIO_CRITICAL

local VOICE_COOLDOWN_SECONDS    = 4.0
-- Unknown/custom files have a bounded conservative reservation, not a measured
-- duration guarantee. Never truncate them at this deadline.
local VOICE_CUE_DURATION_GUESS  = 4.0

local function GetVoiceClipDuration(path)
    if type(path) ~= "string" or path:sub(1, #NPA_ROOT) ~= NPA_ROOT then
        return VOICE_CUE_DURATION_GUESS
    end
    local filename = type(path) == "string" and path:match("([^/\\]+)$")
    local locale = (L.GetLocale and L:GetLocale()) or "enUS"
    local localized = VOICE_CLIP_DURATIONS[locale]
    local english = VOICE_CLIP_DURATIONS.enUS or VOICE_CLIP_DURATIONS
    return (filename and localized and localized[filename])
        or (filename and english and english[filename])
        or VOICE_CUE_DURATION_GUESS
end
NPA.GetVoiceClipDuration = GetVoiceClipDuration

local voice = {
    generation      = 0,
    handle          = nil,
    priority        = 0,
    expectedEnd     = 0,
    lastEnd         = 0,
    perAlertLast    = {},
}

local function _voiceStopCurrent()
    local now = GetTime()
    if now >= voice.expectedEnd then
        voice.handle = nil
        voice.priority = 0
        return "idle"
    end
    if not voice.handle or type(StopSound) ~= "function" then return "uninterruptible" end
    if voice.stopGeneration == voice.generation then return voice.stopStatus end
    local generation = voice.generation
    voice.stopGeneration, voice.stopStatus = generation, "uninterruptible"
    local ok, result = pcall(StopSound, voice.handle)
    if not ok then
        if voice.generation == generation then voice.stopStatus = "error" end
        return "error"
    end
    if issecretvalue(result) or (result ~= nil and (not IsAccessible(result) or result == false)) then
        return "uninterruptible"
    end
    -- A normally returned stop request is not proof of physical acoustic silence.
    if voice.generation ~= generation then return "stopped" end
    voice.handle = nil
    voice.priority = 0
    voice.lastEnd = now
    voice.expectedEnd = now
    return "stopped"
end

local GetPendingVoicePriority

local function SafeFiniteNumber(value)
    return IsAccessible(value) and type(value) == "number"
        and value == value and value > -math.huge and value < math.huge
end

local function _voiceTick()
    if voice.handle and GetTime() >= voice.expectedEnd then
        voice.lastEnd  = voice.expectedEnd
        voice.handle   = nil
        voice.priority = 0
    end
end

-- Optional, versioned, dynamically queried by sibling addons. Expose no mutable ownership.
function NPA:GetManagedVoiceStateV1()
    local now = GetTime()
    _voiceTick()
    local expectedEnd = SafeFiniteNumber(voice.expectedEnd) and voice.expectedEnd or 0
    local active = expectedEnd > now
    local activePriority = (active and SafeFiniteNumber(voice.priority)) and voice.priority or 0
    local pendingPriority = GetPendingVoicePriority and GetPendingVoicePriority() or 0
    return {
        apiMajor        = 1,
        active          = active,
        busyUntil       = expectedEnd,
        generation      = voice.generation,
        priority        = activePriority,
        pendingPriority = pendingPriority,
        addonKey        = "pet",
    }
end

-- Optional DPS contract: only our owned gameplay handle is ever stopped. Retain
-- accepted-episode and recent-start history; do not invent automatic resumption.
-- CRITICAL (4) Pet clips are never interrupted by DPS cues.
function NPA:YieldManagedVoiceToDPSV1(dpsPriority)
    local now = GetTime()
    _voiceTick()
    local active = now < (voice.expectedEnd or 0)
    local activePriority = active and (voice.priority or 0) or 0
    if dpsPriority == nil then
        if active and activePriority >= VOICE_PRIO_CRITICAL then
            return false
        end
        return _voiceStopCurrent()
    end
    if not active then
        return false, "idle"
    end
    if not SafeFiniteNumber(dpsPriority) then
        return false, "invalid-priority"
    end
    if activePriority >= VOICE_PRIO_CRITICAL then
        return false, "protected"
    end
    if dpsPriority <= activePriority then
        return false, "lower-priority"
    end
    local status = _voiceStopCurrent()
    return status == "stopped", status
end

local VOICE_PEERS = {
    { global = "NemTankAlerts",   addonKey = "tank",   displayName = "Tank",   precedence = 3 },
    { global = "NemHealerAlerts", addonKey = "healer", displayName = "Healer", precedence = 2 },
    { global = "NemDPSAlerts",    addonKey = "dps",    displayName = "DPS",    precedence = 1 },
}
local SELF_VOICE_PRECEDENCE = 4 -- Pet (4) > Tank (3) > Healer (2) > DPS (1)
local PENDING_TIEBREAK_YIELD_SECONDS = 0.15
local PEER_VOICE_MAX_DEFER = 10.0
local PEER_PENDING_MAX_RETRIES = 2
local peerReservations = {}
local peerPendingYields = {}

local function PeerVoiceDeadline(now, myPriority)
    local prio = SafeFiniteNumber(myPriority) and myPriority or VOICE_PRIO_NORMAL
    local maxDeadline
    local pendingYieldUntil
    for _, peerInfo in ipairs(VOICE_PEERS) do
        local peer = rawget(_G, peerInfo.global)
        if IsAccessible(peer) and type(peer) == "table" then
            local method = rawget(peer, "GetManagedVoiceStateV1")
            if IsAccessible(method) and type(method) == "function" then
                local ok, state = pcall(method, peer)
                if ok and IsAccessible(state) and type(state) == "table"
                    and getmetatable(state) == nil then
                    local major, active = rawget(state, "apiMajor"), rawget(state, "active")
                    local deadline, generation = rawget(state, "busyUntil"), rawget(state, "generation")
                    if SafeFiniteNumber(major) and major == 1
                        and IsAccessible(active) and type(active) == "boolean"
                        and SafeFiniteNumber(deadline) and SafeFiniteNumber(generation)
                        and generation % 1 == 0 then
                        local clampedDeadline = math.min(deadline, now + PEER_VOICE_MAX_DEFER)
                        local res = peerReservations[peerInfo.global]
                        if not res or res.owner ~= peer or res.generation ~= generation then
                            res = { owner = peer, generation = generation, deadline = clampedDeadline }
                            peerReservations[peerInfo.global] = res
                        end
                        -- A repeated snapshot cannot move its own deadline and turn the audio wake
                        -- into a discovery loop. Only a new accepted peer generation owns a new interval.
                        deadline = math.min(clampedDeadline, res.deadline)
                        if active and deadline > now then
                            if not maxDeadline or deadline > maxDeadline then
                                maxDeadline = deadline
                            end
                        else
                            local peerPending = rawget(state, "pendingPriority")
                            if SafeFiniteNumber(peerPending) and peerPending > 0
                                and (peerPending > prio
                                    or (peerPending == prio and peerInfo.precedence > SELF_VOICE_PRECEDENCE)) then
                                local yieldRec = peerPendingYields[peerInfo.global]
                                if not yieldRec or yieldRec.owner ~= peer
                                    or yieldRec.generation ~= generation then
                                    yieldRec = {
                                        owner = peer,
                                        generation = generation,
                                        untilTime = now + PENDING_TIEBREAK_YIELD_SECONDS,
                                        retries = 0,
                                    }
                                    peerPendingYields[peerInfo.global] = yieldRec
                                end
                                if now < yieldRec.untilTime and yieldRec.retries < PEER_PENDING_MAX_RETRIES then
                                    yieldRec.retries = yieldRec.retries + 1
                                    if not pendingYieldUntil or yieldRec.untilTime > pendingYieldUntil then
                                        pendingYieldUntil = yieldRec.untilTime
                                    end
                                end
                            end
                        end
                    end
                end
            end
        end
    end
    return maxDeadline or pendingYieldUntil
end

local function _voiceTryPlay(path, alertKey, priority, isCurrent)
    local now = GetTime()
    _voiceTick()
    local generation = voice.generation
    local peerDeadline = PeerVoiceDeadline(now, priority)
    -- The optional peer can synchronously retire/replace this caller's intent.
    -- Validate after the callback, before deadline arithmetic or a physical start.
    if voice.generation ~= generation or not isCurrent() then return false end
    now = GetTime()
    local last = voice.perAlertLast[alertKey]
    local sameAlertDeadline = last and (last + VOICE_COOLDOWN_SECONDS) or 0
    local activeNow = now < (voice.expectedEnd or 0)
    local incomingPrio = SafeFiniteNumber(priority) and priority or VOICE_PRIO_NORMAL
    local activePrio = SafeFiniteNumber(voice.priority) and voice.priority or 0
    local lastPrio = SafeFiniteNumber(voice.lastPriority) and voice.lastPriority or 0
    local peerClear = (not peerDeadline) or (now >= peerDeadline)
    local preempted = false
    if activeNow and incomingPrio > activePrio and now >= sameAlertDeadline and peerClear then
        local stopStatus = _voiceStopCurrent()
        if not isCurrent() then return false end
        if stopStatus == "stopped" or stopStatus == "idle" then
            preempted = true
            now = GetTime()
        end
    elseif not activeNow and incomingPrio > lastPrio and now >= sameAlertDeadline and peerClear then
        preempted = true
    end
    local pacingDeadline = preempted and 0 or ((voice.lastStart or -math.huge) + 2.0)
    local deadline = math_max(voice.expectedEnd, pacingDeadline, sameAlertDeadline, peerDeadline or 0)
    if now < deadline then return false, deadline end
    if type(path) ~= "string" or path == "" then return false end

    local ok, willPlay, handle = pcall(PlaySoundFile, path, (NPA.db and NPA.db.soundChannel) or "Master")
    if not ok or not IsAccessible(willPlay) or willPlay ~= true then return false end
    voice.generation = voice.generation + 1
    voice.handle = SafeFiniteNumber(handle) and handle > 0 and handle % 1 == 0 and handle or nil
    voice.priority = incomingPrio
    voice.lastPriority = incomingPrio
    voice.expectedEnd = now + GetVoiceClipDuration(path)
    voice.lastStart = now
    voice.perAlertLast[alertKey] = now
    return true
end

function NPA:PlayAlertSound(alertKey, isCurrentIntent)
    local db = self.db
    if not db then return end
    if coreState and coreState.testMode then return end

    local enabledKey = alertKey .. "SoundEnabled"
    if not db[enabledKey] then
        DiagLog("snd", "%s suppressed (sound disabled)", tostring(alertKey))
        return
    end

    local soundName = ClassAwareSoundName(alertKey)
    local path      = GetSoundPath(soundName)

    local priority = VOICE_PRIO_NORMAL
    local mod = NPA.activeModule
    if mod and mod.alerts then
        for _, alert in ipairs(mod.alerts) do
            if alert.key == alertKey then
                if alert.noSound then return end
                priority = alert.priority or VOICE_PRIO_NORMAL
                break
            end
        end
    end

    -- Named before the play attempt: a voice cue can still be dropped by the
    -- priority and cooldown rules inside _voiceTryPlay, and the log should say so.
    DiagLog("snd", "%s requests '%s' tts=%s prio=%s path=%s",
        tostring(alertKey), tostring(soundName),
        tostring(IsTTSSound(soundName)), tostring(priority), tostring(path))

    if IsTTSSound(soundName) and db.voiceEnabled == false then return false end
    local generation, message = coreState.cueGeneration, coreState.currentMessage
    local function IsCurrent()
        return self.db == db and self.activeModule == mod and mod and db.enabled
            and not coreState.testMode and not coreState.playerDead and not coreState.loggedOut
            and coreState.cueGeneration == generation and coreState.currentMessage == message
            and db[enabledKey] and ClassAwareSoundName(alertKey) == soundName
            and not (IsTTSSound(soundName) and db.voiceEnabled == false)
            and (not isCurrentIntent or isCurrentIntent())
    end
    if not IsCurrent() then return false end
    -- All gameplay selections share admission; settings previews are separate.
    local started, deadline = _voiceTryPlay(path, alertKey, priority, IsCurrent)
    if not IsCurrent() then return false end
    return started, deadline
end

-- PetCC.lua registers its cue with the client instead of playing it, so it needs the file
-- PlayAlertSound would choose without the playback. Returns nil when the cue is switched off.
function NPA.ResolveAlertSound(alertKey)
    local db = NPA.db
    if not db or not db[alertKey .. "SoundEnabled"] then return nil end
    local mod = NPA.activeModule
    if mod and mod.alerts then
        for _, alert in ipairs(mod.alerts) do
            if alert.key == alertKey and alert.noSound then return nil end
        end
    end
    local soundName = ClassAwareSoundName(alertKey)
    if IsTTSSound(soundName) and db.voiceEnabled == false then return nil end
    local path = GetSoundPath(soundName)
    if type(path) ~= "string" or path == "" then return nil end
    return path, db.soundChannel or "Master"
end

-- ============================================================
-- Shared Pet Utilities
-- ============================================================
-- Typed reads are shared by every spec. UNKNOWN never becomes a missing pet.
function NPA.ReadBoolean(fn, ...)
    if type(fn) ~= "function" then return nil end
    local ok, value = pcall(fn, ...)
    if not ok or not IsAccessible(value) or type(value) ~= "boolean" then return nil end
    return value
end

function NPA.PetExists()
    return NPA.ReadBoolean(UnitExists, "pet")
end

function NPA.PetDead()
    return NPA.ReadBoolean(UnitIsDead, "pet")
end

function NPA.PetAlive()
    local exists = NPA.PetExists()
    if exists ~= true then return exists end
    local dead = NPA.PetDead()
    if dead == nil then return nil end
    return not dead
end

function NPA.ShouldSuppressNoPet()
    if coreState.petSettleUntil and GetTime() < coreState.petSettleUntil then
        NPA.unknownChecks.noPet = true
        return true
    end
    -- An unavailable suppression condition cannot establish permission to summon.
    if hot.CheckNoPetSuppress(IsMounted)
        or hot.CheckNoPetSuppress(IsFlying)
        or hot.CheckNoPetSuppress(UnitOnTaxi, "player")
        or hot.CheckNoPetSuppress(UnitInVehicle, "player")
        or hot.CheckNoPetSuppress(UnitIsDeadOrGhost, "player") then
        return true
    end
    if C_PlayerInfo and C_PlayerInfo.GetGlidingInfo then
        local ok, gliding, canGlide = pcall(C_PlayerInfo.GetGlidingInfo)
        if not ok or not IsAccessible(gliding) or not IsAccessible(canGlide)
            or type(gliding) ~= "boolean" or type(canGlide) ~= "boolean" then
            NPA.unknownChecks.noPet = true
            return true
        end
        if gliding or canGlide then return true end
    end
    return false
end

-- Combat aura inspection is deliberately closed. The API declaration does not
-- establish an exemption for GetUnitAuras or readable values inside its containers.
function NPA.ReadUnitAuras(unit, filter)
    if NPA.ReadBoolean(InCombatLockdown) ~= false then return nil end
    if not (C_UnitAuras and C_UnitAuras.GetUnitAuras) then return nil end
    local ok, auras = pcall(C_UnitAuras.GetUnitAuras, unit, filter)
    if not ok or not IsAccessible(auras) or type(auras) ~= "table" then return nil end
    return auras
end

function NPA.UnitHasAuraSpell(unit, filter, spellID)
    if not spellID then return nil end
    local auras = NPA.ReadUnitAuras(unit, filter)
    if not auras then return nil end
    local unknown = false
    for _, aura in ipairs(auras) do
        if IsAccessible(aura) and type(aura) == "table" then
            local id = aura.spellId
            if IsAccessible(id) and type(id) == "number" then
                if id == spellID then return true end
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

function NPA.PetIsCC()
    local alive = NPA.PetAlive()
    if alive ~= true then return alive end
    -- Once the client draws this alert (PetCC.lua) it also voices it, in and out of combat.
    -- Answering here as well would show the label and play the cue twice.
    if NPA.PetCC and NPA.PetCC.IsActive() then return nil end
    local auras = NPA.ReadUnitAuras("pet", "HARMFUL|CROWD_CONTROL")
    if not auras then return nil end
    local unknown = false
    for _, aura in ipairs(auras) do
        if IsAccessible(aura) and type(aura) == "table" and IsAccessible(aura.spellId)
            and type(aura.spellId) == "number" then return true end
        unknown = true
    end
    if unknown then return nil end
    return false
end

function NPA.PetActionEnabled(spellIDs, passive)
    local exists, ui = NPA.PetExists(), NPA.ReadBoolean(HasPetUI)
    if exists == false or ui == false then return false end
    if exists == nil or ui == nil then return nil end
    local unknown = false
    for i = 1, 10 do
        local ok, name, _, token, active, allowed, enabled, id = pcall(GetPetActionInfo, i)
        if not ok or issecretvalue(name) or issecretvalue(token) or issecretvalue(id) then
            unknown = true
        elseif name ~= nil then
            -- Live 69587 returns 1 for command tokens and nil for spell rows.
            -- This field identifies the row kind, not whether an action is enabled.
            local isToken = token == true or token == 1
            local isSpell = token == false or token == nil
            if type(name) ~= "string" or not (isToken or isSpell)
                or (isSpell and (type(id) ~= "number" or id <= 0 or id % 1 ~= 0)) then
                unknown = true
            elseif passive and isToken and name == "PET_MODE_PASSIVE" then
                if IsAccessible(active) and type(active) == "boolean" then return active end
                unknown = true
            elseif not passive and isSpell and type(id) == "number" and spellIDs[id] then
                if IsAccessible(allowed) and IsAccessible(enabled)
                    and type(allowed) == "boolean" and type(enabled) == "boolean" then
                    return allowed and enabled
                end
                unknown = true
            end
        end
    end
    if unknown then return nil end
    return false
end

function NPA.PetIsPassive()
    local alive, combat = NPA.PetAlive(), NPA.ReadBoolean(InCombatLockdown)
    if alive == false or combat == false then return false end
    if alive == nil or combat == nil then return nil end
    local okInstance, _, instanceType = pcall(IsInInstance)
    if not okInstance or not IsAccessible(instanceType) or type(instanceType) ~= "string" then
        return nil
    end
    if instanceType == "arena" or instanceType == "pvp" then
        return false
    end
    local petHasTarget = NPA.ReadBoolean(UnitExists, "pettarget")
    if petHasTarget == true then return false end
    if petHasTarget == nil then return nil end
    return NPA.PetActionEnabled(nil, true)
end

-- ============================================================
-- Pet Not Attacking Detection
-- ============================================================
local PET_NOT_ATTACKING_GRACE = 3

NPA.notAttackingState = {
    petNotAttackingStartTime = nil,
    petLastHadTargetTime     = nil,
    timer                    = nil,
    timerDeadline            = nil,
}

local function CancelNotAttackingTimer()
    local nas = NPA.notAttackingState
    if nas.timer then nas.timer:Cancel() end
    nas.timer = nil
    nas.timerDeadline = nil
end

function NPA.ResetNotAttackingState()
    local nas = NPA.notAttackingState
    CancelNotAttackingTimer()
    nas.petNotAttackingStartTime = nil
    nas.petLastHadTargetTime = nil
    nas.continuityUnknown = nil
end

function NPA.InterruptNotAttackingState()
    NPA.ResetNotAttackingState()
    NPA.notAttackingState.continuityUnknown = true
end

local function ScheduleNotAttackingCheck(deadline)
    local nas = NPA.notAttackingState
    if nas.timerDeadline == deadline and nas.timer then return end
    CancelNotAttackingTimer()
    nas.timerDeadline = deadline
    local timer
    timer = C_Timer.NewTimer(math_max(0, deadline - GetTime()), function()
        if nas.timer ~= timer then return end
        nas.timer = nil
        nas.timerDeadline = nil
        if NPA.Evaluate then NPA.Evaluate() end
    end)
    nas.timer = timer
end

local function HasLivingHostileTarget()
    local exists = NPA.ReadBoolean(UnitExists, "target")
    if exists ~= true then return exists end
    local hostile = NPA.ReadBoolean(rawget(_G, "UnitCanAttack"), "player", "target")
    if hostile ~= true then return hostile end
    local dead = NPA.ReadBoolean(UnitIsDead, "target")
    if dead == nil then return nil end
    if dead == true then return false end
    local targetInCombat = NPA.ReadBoolean(UnitAffectingCombat, "target")
    if targetInCombat ~= true then return targetInCombat end
    return true
end

function NPA.PetNotAttacking()
    local combat, alive = NPA.ReadBoolean(InCombatLockdown), NPA.PetAlive()
    if combat == nil or alive == nil then NPA.InterruptNotAttackingState(); return nil end
    if not combat or not alive then
        NPA.ResetNotAttackingState()
        return false
    end
    local hasTarget = HasLivingHostileTarget()
    if hasTarget == nil then
        NPA.InterruptNotAttackingState()
        return nil
    end
    if not hasTarget then
        NPA.ResetNotAttackingState()
        return false
    end

    local nas = NPA.notAttackingState
    local now = GetTime()
    local petHasTarget = NPA.ReadBoolean(UnitExists, "pettarget")
    if petHasTarget == nil then NPA.InterruptNotAttackingState(); return nil end
    if petHasTarget then
        nas.continuityUnknown = nil
        CancelNotAttackingTimer()
        nas.petLastHadTargetTime     = now
        nas.petNotAttackingStartTime = nil
        return false
    end

    -- 12.1 documents UnitAffectingCombat as returning a plain bool, so this is read
    -- directly. It used to be pushed through a hidden StatusBar to launder a secret
    -- value into a comparable one, which was never needed and reported true either way.
    local petInCombat = NPA.ReadBoolean(UnitAffectingCombat, "pet")
    if petInCombat == nil then NPA.InterruptNotAttackingState(); return nil end
    if petInCombat and nas.petLastHadTargetTime then
        local targetGraceEnd = nas.petLastHadTargetTime + 2
        if now < targetGraceEnd then
            nas.petNotAttackingStartTime = nil
            ScheduleNotAttackingCheck(targetGraceEnd)
            return false
        end
    end

    if not nas.petNotAttackingStartTime then
        nas.petNotAttackingStartTime = now
    end
    local alertAt = nas.petNotAttackingStartTime + PET_NOT_ATTACKING_GRACE
    if now < alertAt then
        ScheduleNotAttackingCheck(alertAt)
        if nas.continuityUnknown then return nil end
        return false
    end
    CancelNotAttackingTimer()
    return true
end

-- ============================================================
-- Taunt Group Condition
-- ============================================================
function NPA.IsTauntGroupConditionMet()
    local grouped = NPA.ReadBoolean(IsInGroup)
    if grouped ~= true then return grouped end
    local okCount, count = pcall(GetNumGroupMembers)
    if not okCount or not IsAccessible(count) or type(count) ~= "number"
        or count < 0 or count > 40 or count % 1 ~= 0 then return nil end
    if count < 2 then return false end
    local okInstance, _, instanceType = pcall(IsInInstance)
    if not okInstance or not IsAccessible(instanceType) or type(instanceType) ~= "string" then return nil end
    if instanceType == "arena" or instanceType == "pvp" then return false end
    if count >= 5 and (instanceType == "party" or instanceType == "raid") then return true end
    if count < 5 and instanceType ~= "party" and instanceType ~= "raid" then return false end
    local raid = NPA.ReadBoolean(IsInRaid)
    if raid == nil then return nil end
    local units = raid and hot.raidUnits or hot.partyUnits
    local unknown = false
    for i = 1, raid and count or 4 do
        local unit = units[i]
        local exists = NPA.ReadBoolean(UnitExists, unit)
        if exists == true then
            local okRole, role = pcall(UnitGroupRolesAssigned, unit)
            if okRole and IsAccessible(role) and type(role) == "string"
                and (role == "TANK" or role == "HEALER" or role == "DAMAGER" or role == "NONE") then
                if role == "TANK" then return true end
            else unknown = true end
        elseif exists == nil then
            unknown = true
        end
    end
    if unknown then return nil end
    return false
end

-- ============================================================
-- Pet Health Warning
-- ============================================================
local HEAL_PET_THRESHOLD = 50
local petHealthCurve
local petHealthCurveThreshold = nil

function NPA.GetPetHealthWarningAlpha()
    if NPA.PetAlive() ~= true then return nil end
    if not UnitHealthPercent or not C_CurveUtil then return nil end
    local useScalar = type(C_CurveUtil.CreateCurve) == "function"
    local useColor = not useScalar and type(C_CurveUtil.CreateColorCurve) == "function"
    if not useScalar and not useColor then return nil end
    local threshold = (NPA.db and NPA.db.healPetThreshold) or HEAL_PET_THRESHOLD
    if not petHealthCurve or petHealthCurveThreshold ~= threshold
        or hot.petHealthCurveIsColor ~= useColor then
        if useScalar then
            petHealthCurve = C_CurveUtil.CreateCurve()
            petHealthCurve:SetType(Enum.LuaCurveType.Step)
            petHealthCurve:AddPoint(0, 1)
            petHealthCurve:AddPoint(threshold / 100, 0)
            hot.petHealthCurveIsColor = false
        else
            petHealthCurve = C_CurveUtil.CreateColorCurve()
            petHealthCurve:SetType(Enum.LuaCurveType.Step)
            petHealthCurve:AddPoint(0, CreateColor(1, 1, 1, 1))
            petHealthCurve:AddPoint(threshold / 100, CreateColor(1, 1, 1, 0))
            hot.petHealthCurveIsColor = true
        end
        petHealthCurveThreshold = threshold
    end
    local ok, result = pcall(UnitHealthPercent, "pet", false, petHealthCurve)
    if not ok then return nil end
    if not hot.petHealthCurveIsColor then
        -- Opaque scalar display result, not evidence for a gameplay decision.
        -- Forward directly to SetAlpha without inspecting it.
        return result, true
    end
    -- Fallback ColorCurve path: extract and forward alpha without inspecting the color.
    local okAlpha, a = pcall(hot.ReadColorAlpha, result)
    if not okAlpha then return nil end
    -- Separate readable success from the opaque scalar. Callers never inspect alpha.
    return a, true
end

function NPA.ResetHealthCurve()
    petHealthCurve = nil
    petHealthCurveThreshold = nil
    hot.petHealthCurveIsColor = nil
end

-- ============================================================
-- Spec Helpers
-- ============================================================
-- 12.1 documents these only under C_SpecializationInfo; the bare globals are no
-- longer part of the surface, so calling one unguarded can throw. Resolve the
-- namespace member first and keep the global as a fallback only.
local function SpecFn(member, legacy)
    if type(C_SpecializationInfo) == "table" then
        local ok, fn = pcall(hot.ReadField, C_SpecializationInfo, member)
        if ok and type(fn) == "function" then return fn end
    end
    if type(legacy) == "function" then return legacy end
    return nil
end

-- A read that is missing, throwing, or answered with a 12.1 secret value is not a
-- reading at all. Collapsing all three to nil keeps every caller on one path.
local function PlainRead(fn, ...)
    if type(fn) ~= "function" then return nil end
    local ok, value = pcall(fn, ...)
    if not ok or not IsAccessible(value) then return nil end
    return value
end

-- Every spec's ShouldRun gates on this, and FindActiveModule bails when it is nil,
-- so an unreadable spec silences the whole addon with no error to show for it.
-- 12.1 can answer the read with a secret inside instanced content, which is why the
-- last plain reading is cached: a spec cannot change mid-encounter, so the cached
-- value is still the correct answer while the live one is gated. The cache is never
-- invalidated on spec-change events -- a live plain read always overwrites it, and
-- dropping it on an event that can fire mid-dungeon would re-open the blind spot.
local specIDCache = nil
local specIDDegraded = false   -- Latches the "live read is gated" log line to one per episode.

function NPA.GetSpecID(allowCache)
    local getIndex = SpecFn("GetSpecialization", GetSpecialization)
    local getInfo  = SpecFn("GetSpecializationInfo", GetSpecializationInfo)

    local idx = PlainRead(getIndex)
    if idx then
        -- isInspect and isPet are not optional on the 12.1 namespace member, so both
        -- are passed explicitly; the legacy global accepts the same two arguments.
        local specID = PlainRead(getInfo, idx, false, false)
        -- A talent tree mid-rebuild can answer with 0 or another non-spec number, and 0
        -- is truthy in Lua. Caching that would evict a good spec id and make the addon
        -- read as "unsupported spec" until the next clean read.
        if type(specID) ~= "number" or specID <= 0 then specID = nil end
        if specID then
            if specIDDegraded then
                DiagLog("spec", "GetSpecID live read recovered (%s)", tostring(specID))
                specIDDegraded = false
            end
            specIDCache = specID
            return specID
        end
    end

    -- Logged on the transition only: Evaluate reaches this every event, and an
    -- unconditional line would fill the whole ring during one dungeon pull.
    if not specIDDegraded then
        specIDDegraded = true
        if specIDCache then
            DiagLog("spec", "GetSpecID live read unavailable; using cached %s",
                tostring(specIDCache))
        else
            DiagLog("spec", "GetSpecID unresolved (idx=%s) -- all alerts stay suppressed",
                tostring(idx))
        end
    end
    if allowCache ~= false then return specIDCache end
    return nil
end

local function ReadSpellKnown(spellID)
    if C_SpellBook and C_SpellBook.IsSpellKnownOrInSpellBook then
        local bank = Enum and Enum.SpellBookSpellBank and Enum.SpellBookSpellBank.Player
        local known = C_SpellBook.IsSpellKnownOrInSpellBook(spellID, bank, true)
        if IsAccessible(known) and type(known) == "boolean" then return known end
    end
    if IsPlayerSpell then
        local known = IsPlayerSpell(spellID)
        if IsAccessible(known) and type(known) == "boolean" then return known end
    end
    if IsSpellKnownOrOverridesKnown then
        local known = IsSpellKnownOrOverridesKnown(spellID)
        if IsAccessible(known) and type(known) == "boolean" then return known end
    end
    return nil
end

-- Guarded, because both Warlock specs gate their entire Grimoire of Sacrifice branch on
-- this one read. That branch is control flow rather than an alert check, so Check cannot
-- cover it, and a throw here would black the chain out exactly the way the 12.1 aura
-- restriction did. Not knowing degrades to "not known", which falls through to the
-- ordinary pet chain.
function NPA.IsSpellKnownByPlayer(spellID)
    if not spellID then return nil end
    local ok, known = pcall(ReadSpellKnown, spellID)
    if not ok then return nil end
    return known
end

local Evaluate

local deferred = {}
function NPA.HasDeferred(key)
    return deferred[key] ~= nil
end

function NPA.CancelDeferred(onlyKey)
    if onlyKey then
        if deferred[onlyKey] then deferred[onlyKey]:Cancel(); deferred[onlyKey] = nil end
        return
    end
    for key, timer in pairs(deferred) do timer:Cancel(); deferred[key] = nil end
end

-- Replaceable event coalescing and finite known-expiry wakes, owned by this activation.
function NPA.Defer(key, delay, callback)
    if deferred[key] then deferred[key]:Cancel() end
    local mod = NPA.activeModule
    local timer
    timer = C_Timer.NewTimer(delay or 0, function()
        if deferred[key] ~= timer then return end
        deferred[key] = nil
        if NPA.activeModule ~= mod or not NPA.db or not NPA.db.enabled then return end
        callback()
    end)
    deferred[key] = timer
end

function hot.RunScheduledEvaluate()
    Evaluate()
end

function hot.StartPetSettleWindow()
    coreState.petSettleUntil = GetTime() + 1.5
    NPA.Defer("pet-settle", 1.5, NPA.Evaluate)
end

local function ScheduleEvaluate(delay)
    if delay and delay > 0 then
        NPA.Defer("evaluate-settle", delay, hot.RunScheduledEvaluate)
        return
    end
    if deferred["evaluate"] then return end
    NPA.Defer("evaluate", 0, hot.RunScheduledEvaluate)
end
NPA.ScheduleEvaluate = ScheduleEvaluate

local perf = {
    enabled = false,
    startedAt = 0,
    buckets = {},
    frame = { total = 0, evaluate = 0, events = 0 },
    worstFrame = { total = 0, evaluate = 0, events = 0 },
}

local function PerfNow()
    if debugprofilestop then return debugprofilestop() end
    return GetTime() * 1000
end

local function ResetPerf()
    wipe(perf.buckets)
    perf.startedAt = PerfNow()
    perf.frame.total, perf.frame.evaluate, perf.frame.events = 0, 0, 0
    perf.worstFrame.total, perf.worstFrame.evaluate, perf.worstFrame.events = 0, 0, 0
end

local function RecordPerf(label, elapsed, frameKind)
    if not perf.enabled then return end
    local bucket = perf.buckets[label]
    if not bucket then
        bucket = { calls = 0, total = 0, max = 0 }
        perf.buckets[label] = bucket
    end
    bucket.calls = bucket.calls + 1
    bucket.total = bucket.total + elapsed
    bucket.max = math_max(bucket.max, elapsed)

    if frameKind then
        perf.frame.total = perf.frame.total + elapsed
        perf.frame[frameKind] = perf.frame[frameKind] + elapsed
    end
end

local function RollPerfFrame()
    if perf.frame.total > perf.worstFrame.total then
        perf.worstFrame.total = perf.frame.total
        perf.worstFrame.evaluate = perf.frame.evaluate
        perf.worstFrame.events = perf.frame.events
    end
    perf.frame.total, perf.frame.evaluate, perf.frame.events = 0, 0, 0
end

local perfFrame = CreateFrame("Frame")


local function ReportPerf(state)
    RollPerfFrame()
    local elapsed = math_max(0.001, (PerfNow() - perf.startedAt) / 1000)
    Msg(string_format("Perf %s: %.1fs", state, elapsed))
    local labels = {}
    for label in pairs(perf.buckets) do labels[#labels + 1] = label end
    table.sort(labels)
    for _, label in ipairs(labels) do
        local bucket = perf.buckets[label]
        Msg(string_format("  %s calls=%d rate=%.1f/s avg=%.3fms max=%.3fms total=%.1fms",
            label, bucket.calls, bucket.calls / elapsed,
            bucket.total / bucket.calls, bucket.max, bucket.total))
    end
    Msg(string_format("  WORST FRAME total=%.3fms evaluate=%.3fms events=%.3fms",
        perf.worstFrame.total, perf.worstFrame.evaluate, perf.worstFrame.events))
end

function NPA:SetPerfEnabled(enabled)
    if enabled then
        ResetPerf()
        perf.enabled = true
        perfFrame:SetScript("OnUpdate", RollPerfFrame)
        Msg(L["Performance capture started."])
    elseif perf.enabled then
        ReportPerf("FINAL")
        perf.enabled = false
        perfFrame:SetScript("OnUpdate", nil)
    else
        Msg(L["Performance capture is already off."])
    end
end

function NPA:ReportPerf()
    if not perf.enabled then
        Msg(L["Performance capture is off. Use /npa perf on."])
        return
    end
    ReportPerf("LIVE")
end

-- ============================================================
-- Display Frame
-- ============================================================
function hot.SyncBreathTier(f, targetTier)
    local bg = f.breathGroup
    if not bg then return end
    local db = NPA.db
    local style = (db and db.flashStyle) or "pulse"
    local enabled = (db and db.flash) and true or false
    if f._syncedBreathGroup == bg
        and f._syncedBreathTier == targetTier
        and f._syncedBreathStyle == style
        and f._syncedBreathEnabled == enabled then
        return
    end
    if f._syncedBreathGroup == bg
        and (f._syncedBreathStyle ~= style or f._syncedBreathEnabled ~= enabled) then
        bg:Configure(style, enabled)
    end
    local tierMap
    if targetTier ~= 0 then
        tierMap = hot.singleTierMaps[targetTier] or { [targetTier] = true }
    end
    bg:SyncActiveTiers(tierMap)
    f._syncedBreathGroup   = bg
    f._syncedBreathTier    = targetTier
    f._syncedBreathStyle   = style
    f._syncedBreathEnabled = enabled
end

local function SyncHealBreath(shouldPlay)
    local f = NPA.display
    if not f or not f.healAnimFrame then return end
    local UI = ns.UI
    local db = NPA.db
    local style = (db and db.flashStyle) or "pulse"
    local enabled = (db and db.flash) and true or false
    local wantPlay = (shouldPlay and enabled) and true or false
    if UI and UI.ApplyBreathingAnimation then
        local ag = f.healFlashGroup
        local agPlaying = ag and ag.IsPlaying and ag:IsPlaying() and true or false
        if f._healBreathAnimFrame == f.healAnimFrame
            and f._healBreathStyle == style
            and f._healBreathEnabled == enabled
            and f._healBreathPlaying == wantPlay
            and ag ~= nil
            and agPlaying == wantPlay then
            return
        end
        local _, newAg = UI.ApplyBreathingAnimation(
            f.healAnimFrame, UI.PRIO_HIGH, style, enabled, wantPlay)
        f.healFlashGroup = newAg
        f._healBreathAnimFrame = f.healAnimFrame
        f._healBreathStyle = style
        f._healBreathEnabled = enabled
        f._healBreathPlaying = wantPlay
    elseif f.healAnimFrame.SetAlpha then
        f.healAnimFrame:SetAlpha(1)
    end
end

local function ClearHealthPresentation()
    local f = NPA.display
    if not f then return end
    SyncHealBreath(false)
    if f.healPetFrame and f.healPetFrame:IsShown() then
        pcall(f.healPetFrame.Hide, f.healPetFrame)
    end
    local mod = NPA.activeModule
    local idx = mod and mod.hasHealPet and mod.healPetAlertIndex
    local row = idx and f.alertRows and f.alertRows[idx]
    if row and row.textFS and row.textFS:IsShown() then
        row.textFS:Hide()
    end
end

-- Health is refreshed by Evaluate on UNIT_HEALTH / UNIT_MAXHEALTH and lifecycle events.
local function RefreshHealthPresentation()
    if NPA.ScheduleEvaluate then NPA.ScheduleEvaluate() end
end

local FLASH_STYLES = {
    pulse = { from = 1, to = 0.15, dur = 0.45 },
    fade  = { from = 1, to = 0.60, dur = 0.80 },
}

local function ApplyFlashStyle()
    local f = NPA.display
    if not f then return end
    local db = NPA.db
    local style = (db and db.flashStyle) or "pulse"
    local enabled = (db and db.flash) and true or false
    if f.breathGroup then
        f.breathGroup:Configure(style, enabled)
        f._syncedBreathGroup   = f.breathGroup
        f._syncedBreathStyle   = style
        f._syncedBreathEnabled = enabled
        f._syncedBreathTier    = nil
    end
    SyncHealBreath(f.healPetFrame and f.healPetFrame:IsShown())
end

-- Read by PetCC.lua, whose label is drawn on a client-owned button and has to match the
-- ordinary rows. A static display is reported as a flash between two equal alphas.
function NPA.GetAlertFont()
    return GetCurrentFontPath(), (NPA.db and NPA.db.fontSize) or 25, GetFontFlags()
end

-- Every live alert font goes through the options preview's multi-alphabet family, so custom
-- text in another script renders on the HUD as it does in the preview.
function NPA.ApplyAlertFont(fs, path, size, flags)
    local UI = ns.UI
    if UI and UI.ApplyFont then return UI.ApplyFont(fs, path, size, flags) end
    fs:SetFont(path, size, flags)
    return fs
end

function NPA.GetFlashStyle()
    local db = NPA.db
    local UI = ns.UI
    local rawStyle = (db and db.flashStyle) or "pulse"
    local enabled = (db and db.flash) and true or false
    if UI and UI.ResolveBreathSpec then
        if hot.flashStyleCacheUI ~= UI then
            wipe(hot.flashStyleCache)
            hot.flashStyleCacheUI = UI
        end
        local norm = "pulse"
        if not enabled then
            norm = "static"
        elseif type(rawStyle) == "string" then
            local lower = rawStyle:lower()
            if lower == "static" or lower == "fade" or lower == "pulse" then
                norm = lower
            end
        end
        local cached = hot.flashStyleCache[norm]
        if cached then
            return cached[1], cached[2], cached[3]
        end
        local spec = UI.ResolveBreathSpec(UI.PRIO_CRITICAL, rawStyle, enabled)
        local fromA, toA, dur
        if not spec.enabled then
            local fallback = UI.ResolveBreathSpec(UI.PRIO_CRITICAL, "pulse", true)
            fromA, toA, dur = 1, 1, fallback.duration
        else
            fromA, toA, dur = spec.fromAlpha, spec.toAlpha, spec.duration
        end
        hot.flashStyleCache[norm] = { fromA, toA, dur }
        return fromA, toA, dur
    end
    local s = FLASH_STYLES[rawStyle] or FLASH_STYLES.pulse
    if not enabled then return 1, 1, s.dur end
    return s.from, s.to, s.dur
end

-- ============================================================
-- ResolveAlertY
-- ============================================================
-- The single source of truth for an alert's vertical position. Precedence is
-- three-way: the single-position override beats a saved per-alert value, which
-- beats the spec file's default. Returns spec units, unscaled -- every caller
-- multiplies by the font scale itself, so a saved offset keeps its meaning when
-- the user changes font size.
local function ResolveAlertY(alert)
    if not alert then return 0 end
    local db = NPA.db
    if not db then return alert.yOffset or 0 end
    if db.singleAlertPosition then
        if (alert.legacyKey or alert.key) == "healPet" then return -50 end
        return -25
    end
    local saved = db.alertOffsets and db.alertOffsets[alert.key]
    return saved or alert.yOffset or 0
end
NPA.ResolveAlertY = ResolveAlertY

-- Typed input is clamped rather than rejected; a profile import is rejected
-- instead (see SanitizeImportedProfile). Returns nil for anything unparseable,
-- which clears the override back to the spec default.
local function ClampAlertOffset(value)
    local n = tonumber(value)
    if not IsFiniteProfileNumber(n) then return nil end
    n = math_floor(n + 0.5)
    if n >  ALERT_OFFSET_LIMIT then n =  ALERT_OFFSET_LIMIT end
    if n < -ALERT_OFFSET_LIMIT then n = -ALERT_OFFSET_LIMIT end
    return n
end
NPA.ClampAlertOffset = ClampAlertOffset

local function UpdateMoverBounds()
    local mover = NPA.mover
    local db = NPA.db
    local mod = NPA.activeModule
    if not mover or not mover.SetDynamicHeight or not db then return end
    local fs = db.fontSize or 25
    local scale = fs / 25
    local minY, maxY = 0, 0
    if mod and mod.alerts then
        for _, alert in ipairs(mod.alerts) do
            local y = ResolveAlertY(alert) * scale
            if y < minY then minY = y end
            if y > maxY then maxY = y end
        end
    end
    if db.singleAlertPosition then
        local ccY = -75 * scale
        if ccY < minY then minY = ccY end
    end
    local halfSpan = math_max(math.abs(minY), math.abs(maxY))
    local height = math_max(80, math_floor(halfSpan * 2 + fs + 28))
    mover:SetDynamicHeight(height)
    if mover.IsShown and mover:IsShown() and mover.RefreshCoords then
        mover:RefreshCoords()
    end
end

local function CreateDisplay()
    local db = NPA.db
    local UI = ns.UI

    local f = CreateFrame("Frame", "NemPetAlertsFrame", UIParent,
        BackdropTemplateMixin and "BackdropTemplate" or nil)
    f:SetSize(900, 160)
    f:SetPoint(db.point or "CENTER", ResolveRelativeFrame(db),
               db.relativePoint or "CENTER", db.x or 0, db.y or CORE_DEFAULTS.y)
    f:SetFrameStrata("HIGH")
    f:SetClampedToScreen(true)
    f:SetMovable(true)
    f:EnableMouse(false)

    if UI and UI.CreateMoverFrame then
        NPA.mover = UI.CreateMoverFrame(f, {
            name             = "NemPetAlertsMoverFrame",
            target           = f,
            frameParent      = f,
            title            = L["Alert frame unlocked. Drag to reposition."],
            width            = 900,
            height           = 160,
            minHeight        = 80,
            defaultY         = CORE_DEFAULTS.y,
            strata           = "DIALOG",
            fontPath         = ResolveUIFont(),
            theme            = GetClassTheme,
            snapThreshold    = 3,
            syncTargetHeight = false,
            canDrag          = function() return coreState.unlocked end,
            siblingGuide     = {
                y     = 115,
                label = L["Nem: DPS Alerts Lane (Y: 115)"],
                color = { 0.96, 0.62, 0.24 },
            },
            onDragStop = function(point, relativeToName, relativePoint, x, y)
                NPA.db.point         = point
                NPA.db.relativeTo    = relativeToName or "UIParent"
                NPA.db.relativePoint = relativePoint
                NPA.db.x             = x
                NPA.db.y             = y
                if NPA.RefreshPreview then NPA.RefreshPreview() end
            end,
        })
    end

    if UI and UI.CreateBreathingTierGroup then
        f.breathGroup = UI.CreateBreathingTierGroup(f, {
            flashStyle = db.flashStyle or "pulse",
            enabled    = db.flash ~= false,
            autoPlay   = false,
        })
        local breathPlaying = false
        f.flashGroup = {
            Play = function()
                breathPlaying = true
                f.breathGroup:Play()
            end,
            Stop = function()
                breathPlaying = false
                f.breathGroup:Stop()
            end,
            IsPlaying = function()
                if not breathPlaying then return false end
                for tierId = 1, 4 do
                    local ag = f.breathGroup.tiers[tierId] and f.breathGroup.tiers[tierId].ag
                    if ag and ag.IsPlaying and ag:IsPlaying() then return true end
                end
                return false
            end,
        }
    else
        local ag = f:CreateAnimationGroup()
        ag:SetLooping("REPEAT")
        local a1 = ag:CreateAnimation("Alpha")
        a1:SetFromAlpha(1); a1:SetToAlpha(0.15); a1:SetDuration(0.45); a1:SetOrder(1)
        local a2 = ag:CreateAnimation("Alpha")
        a2:SetFromAlpha(0.15); a2:SetToAlpha(1); a2:SetDuration(0.45); a2:SetOrder(2)
        f.flashGroup = ag
        f.flashAnims = { a1, a2 }
    end

    f.alertRows  = {}
    f.alertRowsByModule = {}

    -- ============================================================
    -- Heal-Pet Overlay Subframe (zero-CPU C++ AnimationGroup child)
    -- ============================================================
    -- A sibling keeps the ordinary alert animation independent of health alpha.
    local hpf = CreateFrame("Frame", "NemPetAlertsHealPetFrame", UIParent)
    hpf:SetFrameStrata("HIGH")
    hpf:SetSize(900, 60)
    hpf:SetPoint("CENTER", f, "CENTER", 0, 0)
    hpf:SetAlpha(0)
    hpf:Hide()
    f.healPetFrame = hpf

    local haf = CreateFrame("Frame", nil, hpf)
    haf:SetAllPoints(hpf)
    f.healAnimFrame = haf

    NPA.display = f

    if NPA.db and NPA.db.enabled then
        RefreshHealthPresentation()
    end

    ApplyFlashStyle()
end

local function HideRowFrame(row, immediate)
    if not row then return end
    local UI = ns.UI
    local frame = row.frame
    if frame then
        local shown = frame.IsShown and frame:IsShown()
        local dissolving = UI and UI.IsFrameDissolving and UI.IsFrameDissolving(frame)
        local riseAG = rawget(frame, "_nemRiseAG")
        local rising = riseAG and riseAG.IsPlaying and riseAG:IsPlaying()
        if not shown and not dissolving and not rising then
            if row.textFS and row.textFS:IsShown() then row.textFS:Hide() end
            return
        end
        if dissolving and not immediate then return end
        if UI and UI.DissolveFrame then
            local opts
            if immediate then
                opts = row._dissolveOptsImm
            else
                opts = row._dissolveOpts
            end
            if not opts then
                local onFinished = row._hideTextFS
                if not onFinished then
                    onFinished = function() row.textFS:Hide() end
                    row._hideTextFS = onFinished
                end
                opts = { immediate = immediate and true or false, onFinished = onFinished }
                if immediate then row._dissolveOptsImm = opts else row._dissolveOpts = opts end
            end
            UI.DissolveFrame(frame, opts)
            if immediate then row.textFS:Hide() end
        else
            frame:Hide()
            row.textFS:Hide()
        end
    elseif row.textFS and row.textFS:IsShown() then
        row.textFS:Hide()
    end
end

local function ShowRowFrame(row, immediate)
    if not row then return end
    local UI = ns.UI
    row.textFS:Show()
    if row.frame then
        if UI and UI.RiseFrame then
            UI.RiseFrame(row.frame, immediate and hot.riseOptsImmediate or hot.riseOptsAnimated)
        else
            row.frame:SetAlpha(1)
            row.frame:Show()
        end
    end
end

local function BuildAlertRows()
    local f   = NPA.display
    local db  = NPA.db
    local mod = NPA.activeModule
    if not f or not db or not mod then return end

    for _, row in ipairs(f.alertRows) do
        HideRowFrame(row, true)
    end

    ClearHealthPresentation()
    if f.testHealFrame then f.testHealFrame:Hide() end
    if f.testHealFS    then f.testHealFS:Hide()    end

    local fp = GetCurrentFontPath()
    local fs = db.fontSize or 25
    local scale = fs / 25
    local healPetIdx = mod.healPetAlertIndex
    local moduleKey = NPA.activeModuleKey or mod.specName or tostring(mod)
    local cached = f.alertRowsByModule[moduleKey]

    if cached then
        f.alertRows     = cached.rows
        f.testHealFS    = cached.testHealFS
        f.testHealFrame = cached.testHealFrame
    else
        f.alertRows = {}

        for i, alert in ipairs(mod.alerts) do
            local col = db.alertColors and db.alertColors[alert.key]
                        or alert.defaultColor
                        or { r=1, g=1, b=1 }
            local tier = alert.priority or VOICE_PRIO_NORMAL
            local rowFrame = nil
            local parent

            if mod.hasHealPet and i == healPetIdx then
                f.healPetFrame:ClearAllPoints()
                f.healPetFrame:SetPoint("CENTER", f, "CENTER", 0, ResolveAlertY(alert) * scale)
                parent = f.healAnimFrame or f.healPetFrame
            else
                local tierParent = (f.breathGroup and f.breathGroup:GetTierFrame(tier)) or f
                rowFrame = CreateFrame("Frame", nil, tierParent)
                rowFrame:SetSize(900, 40)
                rowFrame:SetPoint("CENTER", f, "CENTER", 0, ResolveAlertY(alert) * scale)
                if f.breathGroup then f.breathGroup:AttachRow(rowFrame, tier) end
                rowFrame:Hide()
                parent = rowFrame
            end

            local textFS = parent:CreateFontString(nil, "OVERLAY", "GameFontNormalHuge")
            NPA.ApplyAlertFont(textFS, fp, fs, GetFontFlags())
            textFS:SetTextColor(col.r, col.g, col.b)
            local customText = db[alert.key .. "AlertText"]
            textFS:SetText((customText and customText ~= "") and customText or L[alert.text])
            textFS:SetJustifyH("CENTER")
            textFS:SetShadowOffset(2, -2)
            textFS:SetPoint("CENTER", parent, "CENTER", 0, 0)
            textFS:Hide()

            f.alertRows[i] = {
                frame  = rowFrame,
                textFS = textFS,
                key    = alert.key,
                alert  = alert,
                tier   = tier,
            }
        end

        if mod.hasHealPet and healPetIdx then
            local def = mod.alerts[healPetIdx]
            local col = db.alertColors and db.alertColors[def.key]
                        or def.defaultColor or { r=1, g=1, b=1 }
            local healTierParent = (f.breathGroup and f.breathGroup:GetTierFrame(VOICE_PRIO_HIGH)) or f
            local testFrame = CreateFrame("Frame", nil, healTierParent)
            testFrame:SetSize(900, 40)
            testFrame:SetPoint("CENTER", f, "CENTER", 0, (db.singleAlertPosition and -25 or ResolveAlertY(def)) * scale)
            if f.breathGroup then f.breathGroup:AttachRow(testFrame, VOICE_PRIO_HIGH) end
            testFrame:Hide()

            local testFS = testFrame:CreateFontString(nil, "OVERLAY", "GameFontNormalHuge")
            NPA.ApplyAlertFont(testFS, fp, fs, GetFontFlags())
            testFS:SetTextColor(col.r, col.g, col.b)
            local testCustomText = db[def.key .. "AlertText"]
            testFS:SetText((testCustomText and testCustomText ~= "") and testCustomText or L[def.text])
            testFS:SetJustifyH("CENTER")
            testFS:SetShadowOffset(2, -2)
            testFS:SetPoint("CENTER", testFrame, "CENTER", 0, 0)
            testFS:Hide()
            f.testHealFrame = testFrame
            f.testHealFS = testFS
        else
            f.testHealFrame = nil
            f.testHealFS = nil
        end

        f.alertRowsByModule[moduleKey] = {
            rows          = f.alertRows,
            testHealFS    = f.testHealFS,
            testHealFrame = f.testHealFrame,
        }
    end
end

-- ============================================================
-- ApplyDisplaySettings
-- ============================================================
local function ApplyDisplaySettings()
    local db = NPA.db
    local f  = NPA.display
    if not f or not db then return end

    f:ClearAllPoints()
    f:SetPoint(db.point or "CENTER", ResolveRelativeFrame(db),
               db.relativePoint or "CENTER", db.x or 0, db.y or CORE_DEFAULTS.y)

    local fp = GetCurrentFontPath()
    local fs = db.fontSize or 25
    local scale = fs / 25
    local mod = NPA.activeModule
    local healPetIdx = mod and mod.healPetAlertIndex

    local function ApplyRow(i, row)
        local col = db.alertColors and db.alertColors[row.key]
                    or row.alert.defaultColor
                    or { r=1, g=1, b=1 }
        NPA.ApplyAlertFont(row.textFS, fp, fs, GetFontFlags())
        row.textFS:SetTextColor(col.r, col.g, col.b)
        local customText = db[row.key .. "AlertText"]
        row.textFS:SetText((customText and customText ~= "") and customText or L[row.alert.text])

        local y = ResolveAlertY(row.alert) * scale
        if mod and mod.hasHealPet and i == healPetIdx and f.healPetFrame then
            f.healPetFrame:ClearAllPoints()
            f.healPetFrame:SetPoint("CENTER", f, "CENTER", 0, y)
        elseif row.frame then
            row.frame:ClearAllPoints()
            row.frame:SetPoint("CENTER", f, "CENTER", 0, y)
        else
            row.textFS:ClearAllPoints()
            row.textFS:SetPoint("CENTER", f, "CENTER", 0, y)
        end
    end

    -- A failed health font or anchor must not stop later rows or the caller's
    -- Evaluate. Retry each row on the next settings update and clear recovered errors.
    for i, row in ipairs(f.alertRows) do
        local errorLabel = "AlertSettings:" .. row.key
        if SafeCall(errorLabel, ApplyRow, i, row) then NPA._errors[errorLabel] = nil end
    end

    if f.testHealFS then
        NPA.ApplyAlertFont(f.testHealFS, fp, fs, GetFontFlags())
        if mod and mod.healPetAlertIndex then
            local def = mod.alerts[mod.healPetAlertIndex]
            if def then
                local col = db.alertColors and db.alertColors[def.key]
                            or def.defaultColor or { r=1, g=1, b=1 }
                f.testHealFS:SetTextColor(col.r, col.g, col.b)
                local ct = db[def.key .. "AlertText"]
                f.testHealFS:SetText((ct and ct ~= "") and ct or L[def.text])
                local anchorTarget = f.testHealFrame or f.testHealFS
                anchorTarget:ClearAllPoints()
                -- Only the preview health text shares the single warning row.
                -- Live health keeps its independent presentation at ResolveAlertY(def).
                anchorTarget:SetPoint("CENTER", f, "CENTER", 0, (db.singleAlertPosition and -25 or ResolveAlertY(def)) * scale)
            end
        end
    end

    UpdateMoverBounds()
    if NPA.PetCC and SafeCall("PetCC", NPA.PetCC.Sync) then NPA._errors.PetCC = nil end
end

-- Published for the same reason SetDisplaySlot is: the offset tests need to drive a
-- real re-layout and then read the resulting anchor back off the frame.
NPA.ApplyDisplaySettings = ApplyDisplaySettings

-- ============================================================
-- Display-coupled audio cue
-- ============================================================
local cueEdges = {}
local pendingCue
local function ResetCueEdges()
    wipe(cueEdges)
    pendingCue = nil
    NPA.CancelDeferred("cue")
    coreState.lastDisplayedIdx = nil
    coreState.cueGeneration = coreState.cueGeneration + 1
end

-- One current semantic intent, never a queue of filenames. This wake reads only
-- cached event-qualified eligibility and current settings; it never evaluates pets.
local function CurrentCueIsValid(intent)
    local mod, db = NPA.activeModule, NPA.db
    local alert = mod and mod.alerts[intent.index]
    if pendingCue ~= intent or mod ~= intent.module or db ~= intent.db or not db or not db.enabled
        or coreState.testMode or coreState.playerDead or coreState.loggedOut
        or coreState.cueEvidenceInvalid or coreState.cueGeneration ~= intent.generation
        or coreState.currentMessage ~= intent.index or not alert or alert.key ~= intent.key
        or db[alert.key .. "Enabled"] == false or alert.noSound
        or NPA.unknownChecks.all or NPA.unknownChecks[alert.legacyKey]
        or NPA.checkEvidence[alert.legacyKey] == false then return false end
    return true
end

GetPendingVoicePriority = function()
    local intent = pendingCue
    if not intent or not CurrentCueIsValid(intent) then return 0 end
    local mod = NPA.activeModule
    local alert = mod and mod.alerts and mod.alerts[intent.index]
    if not alert or alert.noSound then return 0 end
    return alert.priority or VOICE_PRIO_NORMAL
end

local function DrainCurrentCue()
    local intent = pendingCue
    if not intent then return end
    if not CurrentCueIsValid(intent) then
        pendingCue = nil
        NPA.CancelDeferred("cue")
        return
    end
    local now = GetTime()
    local started, deadline
    if now < (coreState.suppressCueUntil or 0) then
        deadline = coreState.suppressCueUntil
    else
        local ok = SafeCall("DisplayCue", function()
            started, deadline = NPA:PlayAlertSound(intent.key, function() return CurrentCueIsValid(intent) end)
        end)
        if not ok then return end
        NPA._errors.DisplayCue = nil
    end
    -- Never acknowledge, clear, or schedule over a newer reentrant intent.
    if not CurrentCueIsValid(intent) then return end
    if started then
        cueEdges[intent.index] = true
        coreState.lastCueTime = now
        pendingCue = nil
        NPA.CancelDeferred("cue")
    elseif deadline and deadline > now then
        NPA.Defer("cue", deadline - now, function()
            if pendingCue == intent then DrainCurrentCue() end
        end)
    end
    -- Failed playback/unknown duration has no discovery/retry timer. A real event
    -- may retry the still-current unsuccessful episode.
end

local function MaybeFireDisplayCue(newIdx)
    local mod = NPA.activeModule
    for index in pairs(cueEdges) do
        local alert = mod and mod.alerts[index]
        local label = alert and alert.legacyKey
        if not alert or NPA.db[alert.key .. "Enabled"] == false
            or NPA.checkEvidence[label] == false
            or (newIdx == nil and not NPA.unknownChecks.all and not NPA.unknownChecks[label]) then
            cueEdges[index] = nil
        end
    end
    coreState.lastDisplayedIdx = newIdx
    if newIdx == nil or cueEdges[newIdx] or coreState.testMode then
        pendingCue = nil
        NPA.CancelDeferred("cue")
        return
    end
    local alert = mod and mod.alerts[newIdx]
    if not alert or alert.noSound then return end
    if not pendingCue or pendingCue.index ~= newIdx or pendingCue.module ~= mod
        or pendingCue.db ~= NPA.db or pendingCue.generation ~= coreState.cueGeneration then
        NPA.CancelDeferred("cue")
        pendingCue = { index = newIdx, key = alert.key, module = mod, db = NPA.db,
            generation = coreState.cueGeneration }
    end
    DrainCurrentCue()
end

-- ============================================================
-- SetDisplaySlot
-- ============================================================
local function SetDisplaySlot(idx, keepHealth, immediate)
    if idx == nil and NPA.unknownChecks.all then
        NPA.InterruptNotAttackingState()
        NPA.CancelDeferred("evaluate")
        NPA.CancelDeferred("evaluate-settle")
        NPA.CancelDeferred("cue")
    end
    local f = NPA.display
    if not f or not f.alertRows then return end
    local mod = NPA.activeModule
    if idx and mod and mod.alerts[idx] and NPA.db[mod.alerts[idx].key .. "Enabled"] == false then
        idx = nil
    end
    local healPetIdx = mod and mod.healPetAlertIndex
    -- Specs retain their heal fallback for compatibility, but it never owns the
    -- ordinary display slot or the display-coupled sound queue.
    if mod and mod.hasHealPet and idx == healPetIdx then idx = nil end

    if not idx then
        if not keepHealth then ClearHealthPresentation() end
        -- Logged on the transition only: this runs every Evaluate, so an
        -- unconditional line would bury the session in repeats.
        if coreState.currentMessage ~= nil then
            DiagLog("show", "CLEAR (was slot %s)", tostring(coreState.currentMessage))
        end
        if f.flashGroup:IsPlaying() then f.flashGroup:Stop() end
        hot.SyncBreathTier(f, 0)
        f:SetAlpha(1)
        for i, row in ipairs(f.alertRows) do
            if not (mod and mod.hasHealPet and i == healPetIdx) then
                HideRowFrame(row, immediate)
            end
        end
        if f.testHealFrame and f.testHealFrame:IsShown() then f.testHealFrame:Hide() end
        if f.testHealFS    and f.testHealFS:IsShown()    then f.testHealFS:Hide()    end
        coreState.currentMessage = nil
        SafeCall("DisplayCue", MaybeFireDisplayCue, nil)
        return
    end

    if coreState.currentMessage ~= idx then
        local alert = mod and mod.alerts and mod.alerts[idx]
        DiagLog("show", "SHOW slot=%s key=%s (was %s)",
            tostring(idx),
            tostring(alert and alert.key or "?"),
            tostring(coreState.currentMessage))
        for i, row in ipairs(f.alertRows) do
            if not (mod and mod.hasHealPet and i == healPetIdx) then
                if i == idx then
                    ShowRowFrame(row, immediate)
                else
                    HideRowFrame(row, immediate)
                end
            end
        end
        coreState.currentMessage = idx
    end

    local activeRow = f.alertRows[idx]
    local activeTier = (activeRow and activeRow.tier) or VOICE_PRIO_NORMAL
    hot.SyncBreathTier(f, activeTier)
    if NPA.db.flash then
        if not f.flashGroup:IsPlaying() then f.flashGroup:Play() end
    else
        if f.flashGroup:IsPlaying() then f.flashGroup:Stop() end
        f:SetAlpha(1)
    end

    SafeCall("DisplayCue", MaybeFireDisplayCue, idx)
end

NPA.SetDisplaySlot = SetDisplaySlot

-- Health is presentation-only: its secret alpha never chooses an alert, hides
-- an ordinary warning, or triggers sound. Its own guard contains display errors.
function hot.UpdateHealthPresentationBody()
    local f, mod, db = NPA.display, NPA.activeModule, NPA.db
    local idx = mod and mod.healPetAlertIndex
    local alert = idx and mod.alerts[idx]
    if not f or not f.healPetFrame or not mod or not mod.hasHealPet
        or not alert or not db or not db[alert.key .. "Enabled"]
        or NPA.unknownChecks.all or NPA.PetAlive() ~= true then
        ClearHealthPresentation()
        return
    end
    local alpha, known = NPA.GetPetHealthWarningAlpha()
    if known ~= true then ClearHealthPresentation(); return end
    f.healPetFrame:SetAlpha(alpha)
    if not f.alertRows[idx].textFS:IsShown() then
        f.alertRows[idx].textFS:Show()
    end
    if not f.healPetFrame:IsShown() then
        f.healPetFrame:Show()
    end
    SyncHealBreath(true)
end

local function UpdateHealthPresentation()
    local ok = SafeCall("HealPetPresentation", hot.UpdateHealthPresentationBody)
    if not ok then ClearHealthPresentation()
    else NPA._errors.HealPetPresentation = nil end
end

-- ============================================================
-- PetNeedsHealing
-- ============================================================
function NPA.PetNeedsHealing()
    return NPA.PetAlive()
end

-- ============================================================
-- Evaluate
-- ============================================================
local function StopTestMode()
    coreState.testMode = false
    coreState.testProfile = nil
    if coreState.testTicker then coreState.testTicker:Cancel(); coreState.testTicker = nil end
    if NPA.testBtn then NPA.testBtn:SetText(L["Test"]) end
end

function NPA._evaluateBody(presentationOnly)
    local db  = NPA.db
    local mod = NPA.activeModule
    local f   = NPA.display
    if not f then return end

    if not db or not db.enabled or coreState.playerDead or coreState.loggedOut then
        NPA.CancelDeferred()
        _voiceStopCurrent()
        NPA.ResetNotAttackingState()
        NPA.ResetCheckState()
        ResetCueEdges()
        SetDisplaySlot(nil, false, true)
        StopTestMode()
        return
    end

    if coreState.testMode then
        -- Preview is user-only presentation, never an exemption from life,
        -- module, profile or readable out-of-combat permission. Resting is
        -- allowed so players can preview and position alerts in cities/inns.
        if not mod or db ~= coreState.testProfile
            or (not presentationOnly and (NPA.ReadBoolean(UnitIsDeadOrGhost, "player") ~= false
                or NPA.ReadBoolean(InCombatLockdown) ~= false
                or NPA.GetSpecID(false) ~= mod.specID)) then
            StopTestMode()
            NPA.CancelDeferred()
            NPA.ResetNotAttackingState()
            ResetCueEdges()
            _voiceStopCurrent()
            SetDisplaySlot(nil, false, true)
            return
        end
        local testSlots = mod.testSlots or {}
        local healPetIdx = mod.healPetAlertIndex

        if f.testHealFrame then f.testHealFrame:Hide() end
        if f.testHealFS    then f.testHealFS:Hide()    end
        ClearHealthPresentation()

        local singleShown = false
        local activeTiers = {}
        for i, row in ipairs(f.alertRows) do
            local show = testSlots[i] and db[row.key .. "Enabled"] ~= false
                and (not db.singleAlertPosition or not singleShown)
            if show then singleShown = true end
            if mod.hasHealPet and i == healPetIdx then
                row.textFS:Hide()
                if show and f.testHealFS then
                    if f.testHealFrame then f.testHealFrame:Show() end
                    f.testHealFS:Show()
                    activeTiers[VOICE_PRIO_HIGH] = true
                end
            else
                if show then
                    ShowRowFrame(row, true)
                    activeTiers[row.tier or VOICE_PRIO_NORMAL] = true
                else
                    HideRowFrame(row, true)
                end
            end
        end

        coreState.currentMessage = "TEST"
        if f.breathGroup then
            f.breathGroup:SyncActiveTiers(activeTiers)
            f._syncedBreathTier = nil
        end
        if NPA.db.flash then
            if not f.flashGroup:IsPlaying() then f.flashGroup:Play() end
        else
            if f.flashGroup:IsPlaying() then f.flashGroup:Stop() end
            f:SetAlpha(1)
        end
        return
    end

    wipe(NPA.unknownChecks)
    wipe(NPA.checkEvidence)

    -- Combat requirements belong to the individual passive/not-attacking
    -- checks, never to the addon-wide evaluation path.
    if not mod then SetDisplaySlot(nil, false, true); return end
    if mod.ShouldRun then
        local shouldRunOk, shouldRun = SafeResult(
            mod._shouldRunLabel or ("ShouldRun:" .. (mod.specName or "?")),
            mod.ShouldRun, mod, db)
        if not shouldRunOk or not IsAccessible(shouldRun) or type(shouldRun) ~= "boolean" then
            NPA.unknownChecks.all = true
            SetDisplaySlot(nil, false, true); return
        elseif not shouldRun then
            _voiceStopCurrent()
            ResetCueEdges()
            NPA.ResetNotAttackingState()
            SetDisplaySlot(nil, false, true); return
        end
    end

    local resting = false
    if db.disableInTown ~= false then
        resting = NPA.ReadBoolean(IsResting)
    end
    local dead = NPA.ReadBoolean(UnitIsDeadOrGhost, "player")
    if resting ~= false or dead ~= false then
        if dead == true then _voiceStopCurrent(); ResetCueEdges() end
        if resting == nil or dead == nil then NPA.unknownChecks.all = true end
        NPA.CancelDeferred("evaluate")
        NPA.CancelDeferred("evaluate-settle")
        NPA.CancelDeferred("cue")
        NPA.ResetNotAttackingState()
        SetDisplaySlot(nil, false, true); return
    end

    if NPA.ReadBoolean(UnitHasVehicleUI, "player") ~= false then
        NPA.unknownChecks.all = true
        SetDisplaySlot(nil, false, true); return
    end

    -- Every gate that silences the whole addon has passed. Set before the rules run,
    -- so a rule that throws cannot take the client-drawn label down with it.
    coreState.liveAlerts = true

    if mod.PreEvaluate then
        local preEvaluateOk = SafeCall(
            mod._preEvaluateLabel or ("PreEvaluate:" .. (mod.specName or "?")),
            mod.PreEvaluate, mod, db)
        if not preEvaluateOk then
            NPA.unknownChecks.all = true
            SetDisplaySlot(nil, false, true); return
        end
    end

    local rulesStarted = perf.enabled and PerfNow() or nil
    local alertOk, alertIdx = SafeResult(
        mod._getAlertLabel or ("GetHighestPriorityAlert:" .. (mod.specName or "?")),
        mod.GetHighestPriorityAlert, mod, db)
    if rulesStarted then
        RecordPerf("RULES:" .. (NPA.activeModuleKey or mod.specName or "?"),
            PerfNow() - rulesStarted)
    end
    if not alertOk or (issecretvalue(alertIdx) or (alertIdx ~= nil and (not IsAccessible(alertIdx) or type(alertIdx) ~= "number"
        or alertIdx % 1 ~= 0 or not mod.alerts[alertIdx]))) then
        NPA.unknownChecks.all = true
        SetDisplaySlot(nil, false, true); return
    end
    -- Only a completed registered evaluation certifies source evidence again;
    -- an incidental redraw of the old slot is not a new observation.
    coreState.cueEvidenceInvalid = nil
    -- Keep health presentation intact here; UpdateHealthPresentation reconciles
    -- it immediately below without hide/show thrash on UNIT_HEALTH.
    SetDisplaySlot(alertIdx, true)
    UpdateHealthPresentation()
    coreState.lastFullEvaluateTime = GetTime()
end

Evaluate = function(presentationOnly)
    local evaluateStarted = perf.enabled and PerfNow() or nil
    coreState.liveAlerts = false
    local evaluateOk = SafeCall("Evaluate", NPA._evaluateBody, presentationOnly)
    if not evaluateOk then
        NPA.unknownChecks.all = true
        pcall(SetDisplaySlot, nil, false, true)
    end
    if NPA.PetCC and SafeCall("PetCC", NPA.PetCC.Sync) then NPA._errors.PetCC = nil end
    if evaluateStarted then
        RecordPerf("EVALUATE", PerfNow() - evaluateStarted, "evaluate")
    end
end

NPA.Evaluate = function() Evaluate() end

function NPA.OnPetHealth()
    local lastFull = coreState.lastFullEvaluateTime
    local dt = lastFull and (GetTime() - lastFull) or nil
    if coreState.liveAlerts == true
        and not coreState.testMode
        and not NPA.unknownChecks.all
        and not coreState.playerDead
        and not coreState.loggedOut
        and NPA.db and NPA.db.enabled
        and NPA.activeModule
        and dt and dt >= 0 and dt < 0.5
        and NPA.PetAlive() == true then
        UpdateHealthPresentation()
        return
    end
    Evaluate()
end

function NPA.LiveAlertsAllowed()
    return coreState.liveAlerts == true
end

-- ============================================================
-- Lock / Unlock
-- ============================================================
local function SetLockState(unlocked)
    coreState.unlocked = unlocked
    if unlocked then UpdateMoverBounds() end
    if NPA.mover then
        NPA.mover:SetShown(unlocked)
        if unlocked then
            if NPA.mover.RefreshTheme then NPA.mover:RefreshTheme() end
            if NPA.mover.RefreshCoords then NPA.mover:RefreshCoords() end
        end
    end
    if NPA.lockBtn then
        NPA.lockBtn:SetText(unlocked and L["Lock Frame"] or L["Unlock Frame"])
    end
    if NPA.RefreshPreview then NPA.RefreshPreview() end
    Msg(unlocked
        and string_format(L["Frame %s — drag to reposition."], ColorText("ff00ff00", L["unlocked"]))
         or string_format(L["Frame %s."], ColorText("ffff4444", L["locked"])))
end

-- ============================================================
-- Module Activation / Deactivation
-- ============================================================
local registeredExtraEvents = {}

local function DeactivateCurrentModule()
    coreState.petSettleUntil = 0
    coreState.lastFullEvaluateTime = 0
    NPA.CancelDeferred()
    StopTestMode()
    NPA.ResetNotAttackingState()
    NPA.ResetCheckState()
    ResetCueEdges()
    SetDisplaySlot(nil, false, true)
    local mod = NPA.activeModule
    if not mod then return end

    coreState.cueGeneration = coreState.cueGeneration + 1
    coreState.testMode = false
    if coreState.testTicker then coreState.testTicker:Cancel(); coreState.testTicker = nil end
    if NPA.testBtn then NPA.testBtn:SetText(L["Test"]) end
    _voiceStopCurrent()

    if mod.OnDeactivate then
        SafeCall("OnDeactivate:" .. (mod.specName or "?"), mod.OnDeactivate, mod, NPA.db)
    end
    if mod.ClearAllState then
        SafeCall("ClearAllState:" .. (mod.specName or "?"), mod.ClearAllState, mod)
    end

    for _, ev in ipairs(registeredExtraEvents) do
        NPA:UnregisterEvent(ev)
    end
    wipe(registeredExtraEvents)

    -- Check labels are shared across spec modules, so a latch left set by the outgoing
    -- spec would swallow the incoming spec's first failure for the same alert.
    NPA.ResetCheckState()

    NPA.activeModule    = nil
    NPA.activeModuleKey = nil
end

local function ActivateModule(key, mod)
    DeactivateCurrentModule()

    NPA.activeModule    = mod
    NPA.activeModuleKey = key

    local specLabel = mod.specName or "?"
    mod._shouldRunLabel   = "ShouldRun:" .. specLabel
    mod._preEvaluateLabel = "PreEvaluate:" .. specLabel
    mod._getAlertLabel    = "GetHighestPriorityAlert:" .. specLabel

    if mod.defaults then
        MergeDefaults(NPA.db, mod.defaults)
    end

    -- Restricted pet-health values make heal-sound triggering unreliable.
    NPA.db.healPetSoundEnabled = false

    NPA.db.alertColors = NPA.db.alertColors or {}
    for _, alert in ipairs(mod.alerts) do
        if not NPA.db.alertColors[alert.key] then
            NPA.db.alertColors[alert.key] = CopyTable(alert.defaultColor
                or { r=1, g=1, b=1 })
        end
    end

    if mod.extraEvents then
        for _, ev in ipairs(mod.extraEvents) do
            NPA:RegisterEvent(ev)
            registeredExtraEvents[#registeredExtraEvents+1] = ev
        end
    end
    if mod.extraUnitEvents then
        for _, spec in ipairs(mod.extraUnitEvents) do
            NPA:RegisterUnitEvent(spec[1], spec[2], spec[3])
            registeredExtraEvents[#registeredExtraEvents+1] = spec[1]
        end
    end

    coreState.lastDisplayedIdx = nil
    coreState.lastCueTime      = 0
    coreState.suppressCueUntil = GetTime() + ACTIVATION_SUPPRESS
    coreState.cueGeneration    = coreState.cueGeneration + 1

    local activateOk = true
    if mod.OnActivate and NPA.db.enabled then
        activateOk = SafeCall("OnActivate:" .. (mod.specName or "?"), function()
            mod:OnActivate(NPA.db)
        end)
    end

    if not activateOk then
        DeactivateCurrentModule()
        if NPA.PetCC and SafeCall("PetCC", NPA.PetCC.Sync) then NPA._errors.PetCC = nil end
        return
    end

    BuildAlertRows()
    ApplyDisplaySettings()

    Evaluate()

    if NPA.RefreshOptions then NPA.RefreshOptions(true) end
end

local function StartLiveSpecRefresh(allowTeardownOnUnknown)
    local key, mod, liveSpecID = FindActiveModule(false)
    local activated = false
    if not liveSpecID then
        if allowTeardownOnUnknown then DeactivateCurrentModule() end
    elseif key and mod then
        if key ~= NPA.activeModuleKey then
            ActivateModule(key, mod)
            activated = true
        end
    else
        DeactivateCurrentModule()
    end
    if NPA.RefreshOptions then NPA.RefreshOptions(false) end
    if not activated then ScheduleEvaluate() end
end

-- ============================================================
-- Init: Database
-- ============================================================
local function MigrateNamespacedProfile(profile)
    if type(profile) ~= "table" then return end
    profile.alertColors = type(profile.alertColors) == "table" and profile.alertColors or {}
    profile.alertOffsets = type(profile.alertOffsets) == "table" and profile.alertOffsets or {}
    local migratedLegacyKeys = {}
    for _, mod in pairs(NPA.specModules) do
        for _, alert in ipairs(mod.alerts or {}) do
            local legacyKey = alert.legacyKey
            if legacyKey then
                migratedLegacyKeys[legacyKey] = true
                for _, suffix in ipairs(PROFILE_ALERT_SUFFIXES) do
                    local oldKey, newKey = legacyKey .. suffix, alert.key .. suffix
                    if profile[newKey] == nil and profile[oldKey] ~= nil then profile[newKey] = profile[oldKey] end
                end
                if profile.alertColors[alert.key] == nil and profile.alertColors[legacyKey] ~= nil then
                    profile.alertColors[alert.key] = CopyTable(profile.alertColors[legacyKey])
                end
                if profile.alertOffsets[alert.key] == nil and profile.alertOffsets[legacyKey] ~= nil then
                    profile.alertOffsets[alert.key] = profile.alertOffsets[legacyKey]
                end
            end
        end
    end
    for legacyKey in pairs(migratedLegacyKeys) do
        for _, suffix in ipairs(PROFILE_ALERT_SUFFIXES) do profile[legacyKey .. suffix] = nil end
        profile.alertColors[legacyKey] = nil
        profile.alertOffsets[legacyKey] = nil
    end
    profile.ver = 8
end
NPA.MigrateNamespacedProfile = MigrateNamespacedProfile

local function AttachActiveSpecProfileRouting(db)
    local mt = getmetatable(db) or {}
    mt.__index = function(profile, key)
        local mod = NPA.activeModule
        local mapped = mod and mod.profileKeyMap and mod.profileKeyMap[key]
        if mapped then return rawget(profile, mapped) end
        return nil
    end
    mt.__newindex = function(profile, key, value)
        local mod = NPA.activeModule
        local mapped = mod and mod.profileKeyMap and mod.profileKeyMap[key]
        rawset(profile, mapped or key, value)
    end
    setmetatable(db, mt)
end

local function PlainOrEmpty(v)
    if type(v) ~= "string" then return nil end
    local isSecret = _G.issecretvalue
    if type(isSecret) == "function" then
        local ok, secret = pcall(isSecret, v)
        if not ok or secret then return nil end
    end
    return v
end

local function Plain(v)
    v = PlainOrEmpty(v)
    if not v or v == "" then return nil end
    return v
end

local function SafeIdentityReturn(ok, ...)
    if not ok then return nil end
    return ...
end

local function SafeIdentityCall(fn, ...)
    if type(fn) ~= "function" then return nil end
    return SafeIdentityReturn(pcall(fn, ...))
end

local function RegionalNames()
    local fn = _G.RegionalUniqueNamesEnabled
    if type(fn) ~= "function" then return false end
    local ok, enabled = pcall(fn)
    if not ok then return nil end
    local isSecret = _G.issecretvalue
    if type(isSecret) == "function" then
        local sok, secret = pcall(isSecret, enabled)
        if not sok or secret then return nil end
    end
    if type(enabled) ~= "boolean" then return nil end
    return enabled
end

local UNRESOLVED_CHAR_KEY = "<unresolved>"
local identityUnresolved = false

-- Returns charKey, regionalFirst, isRegionalTwoName. charKey is nil while the
-- identity is UNKNOWN; "Name - Realm" is used only when regional names are off.
local function ResolveCharKey()
    if RegionalNames() ~= false then
        local rawFirst, rawSurname = SafeIdentityCall(_G.UnitNameUnmodified, "player")
        local first, surname = Plain(rawFirst), Plain(rawSurname)
        if not first or not surname then
            local fbFirst, fbSurname = SafeIdentityCall(UnitName, "player")
            local pf, ps = Plain(fbFirst), Plain(fbSurname)
            if pf and ps then
                first, surname = pf, ps
            else
                first = first or pf
                surname = surname or ps
            end
        end
        if first and surname then
            return first .. " " .. surname, first, true
        end
        return nil, first, false
    end
    local name = Plain((SafeIdentityCall(_G.UnitNameUnmodified, "player")))
        or Plain((SafeIdentityCall(UnitName, "player")))
        or "?"
    local realm = PlainOrEmpty((SafeIdentityCall(GetRealmName))) or "Realm"
    return name .. " - " .. realm, nil, false
end
NPA.ResolveCharKey = ResolveCharKey
NPA.UNRESOLVED_CHAR_KEY = UNRESOLVED_CHAR_KEY

local function IsMigratableProfile(sv, name)
    if not ValidProfileName(name) then return false end
    if type(sv.profiles) == "table" then
        return type(sv.profiles[name]) == "table"
    end
    return true
end

local function MigrateRegionalProfileKey(sv, newKey, first)
    if type(sv) ~= "table" or type(sv.profileKeys) ~= "table" then return end
    if type(newKey) ~= "string" or newKey == "" or type(first) ~= "string" or first == "" then return end
    if sv.profileKeys[newKey] ~= nil then return end

    -- Legacy keys carry only the first name. Once another two-name character
    -- with that first name is bound, any legacy key could be either one's.
    local sibling = first .. " "
    for key in pairs(sv.profileKeys) do
        if type(key) == "string" and key ~= newKey and key:sub(1, #sibling) == sibling
            and not key:find(" - ", 1, true) then
            return
        end
    end

    -- A legacy key adopted once is tagged with its new owner and never adopted again.
    local claims = type(sv.regionalLegacyClaims) == "table" and sv.regionalLegacyClaims or nil
    local function Adopt(legacyKey, profileName)
        if not claims then
            claims = {}
            sv.regionalLegacyClaims = claims
        end
        claims[legacyKey] = newKey
        sv.profileKeys[newKey] = profileName
    end

    local blankKey = first .. " - "
    local blankProfile = sv.profileKeys[blankKey]
    if not (claims and claims[blankKey]) and IsMigratableProfile(sv, blankProfile) then
        Adopt(blankKey, blankProfile)
        return
    end

    local escapedFirst = first:gsub("([%(%)%.%%%+%-%*%?%[%]%^%$])", "%%%1")
    local legacyPattern = "^" .. escapedFirst .. " %- .+"
    local matchCount, matchedKey, matchedProfile = 0, nil, nil
    for key, profileName in pairs(sv.profileKeys) do
        if type(key) == "string" and key:match(legacyPattern) and not (claims and claims[key])
            and IsMigratableProfile(sv, profileName) then
            matchCount = matchCount + 1
            matchedKey, matchedProfile = key, profileName
            if matchCount > 1 then return end
        end
    end
    if matchCount == 1 then
        Adopt(matchedKey, matchedProfile)
    end
end
NPA.MigrateRegionalProfileKey = MigrateRegionalProfileKey

function NPA:InitDatabase()
    NemPetAlertsSV = type(NemPetAlertsSV) == "table" and NemPetAlertsSV or {}
    local sv = NemPetAlertsSV

    if not sv.profiles then
        if next(sv) ~= nil then
            local old = {}
            for k, v in pairs(sv) do old[k] = v; sv[k] = nil end
            sv.profiles = { Default = old }
        else
            sv.profiles = {}
        end
    end

    local charKey, regionalFirst, isRegionalTwoName = ResolveCharKey()
    if isRegionalTwoName then
        MigrateRegionalProfileKey(sv, charKey, regionalFirst)
    end
    sv = NPA.RepairSavedVariables(sv, charKey, "Default")
    NemPetAlertsSV = sv
    identityUnresolved = (charKey == nil)
    local UI = ns.UI
    local db
    if UI and UI.MakeProfileDB then
        UI.RestoreGothamFont(sv)
        local profileStore = sv
        local bindKey = charKey
        if not bindKey then
            -- Session-only key map so an unresolved identity never persists a guessed key.
            profileStore = { profiles = sv.profiles, profileKeys = {} }
            bindKey = UNRESOLVED_CHAR_KEY
        end
        self.profiles = UI.MakeProfileDB(profileStore, bindKey, "Default")
        db = self.profiles:ActiveTable()
    else
        sv.profiles.Default = sv.profiles.Default or {}
        db = sv.profiles.Default
    end

    if (db.ver or 0) < 7 then
    local isV4 = (type(db.global) == "table" and type(db.specs) == "table")

    if not isV4 then
        if (db.ver or 0) < 2 then
            if db.ver == 1 then
                local saved = {
                    enabled          = db.enabled,
                    flash            = db.flash,
                    fontSize         = db.fontSize,
                    fontName         = db.fontName,
                    x                = db.x,
                    y                = db.y,
                    point            = db.point,
                    relativePoint    = db.relativePoint,
                    relativeTo       = db.relativeTo,
                    healPetThreshold = db.healPetThreshold,
                }
                local soundMigration = {
                    sound            = db.sound,
                    ccSoundName      = db.ccSoundName,
                    petDeadSound     = db.petDeadSound,
                    petDeadSoundName = db.petDeadSoundName,
                }
                local alertsMigration = type(db.alerts) == "table" and CopyTable(db.alerts) or nil
                local colorsMigration = type(db.alertColors) == "table" and CopyTable(db.alertColors) or nil

                wipe(db)
                for k, v in pairs(CORE_DEFAULTS) do
                    if type(v) == "table" then db[k] = CopyTable(v) else db[k] = v end
                end
                for k, v in pairs(saved) do
                    if v ~= nil then db[k] = v end
                end
                if soundMigration.sound ~= nil then
                    db.ccSoundEnabled = soundMigration.sound
                end
                if soundMigration.ccSoundName then
                    db.ccSoundName = soundMigration.ccSoundName
                end
                if soundMigration.petDeadSound ~= nil then
                    db.petDeadSoundEnabled = soundMigration.petDeadSound
                end
                if soundMigration.petDeadSoundName then
                    db.petDeadSoundName = soundMigration.petDeadSoundName
                end
                if alertsMigration then
                    for alertKey, enabled in pairs(alertsMigration) do
                        if type(alertKey) == "string" and type(enabled) == "boolean" then
                            db[alertKey .. "Enabled"] = enabled
                        end
                    end
                end
                if colorsMigration then
                    db.alertColors = colorsMigration
                end
            elseif (db.ver or 0) == 0 and next(db) == nil then
                for k, v in pairs(CORE_DEFAULTS) do
                    if type(v) == "table" then db[k] = CopyTable(v) else db[k] = v end
                end
            else
                wipe(db)
                for k, v in pairs(CORE_DEFAULTS) do
                    if type(v) == "table" then db[k] = CopyTable(v) else db[k] = v end
                end
            end
            db.ver = 2
        end
        if (db.ver or 0) < 3 then
            db.scale = nil
            db.ver   = 3
        end

        local newGlobal = {}
        local pendingSpecData = {}
        for k, v in pairs(db) do
            if GLOBAL_KEYS[k] then
                newGlobal[k] = v
            else
                pendingSpecData[k] = v
            end
        end
        wipe(db)
        db.global = newGlobal
        db.specs  = {}
        if next(pendingSpecData) then
            db._pendingSpecMigration = pendingSpecData
        end
        db.global.ver = 4
    end

    if (db.global.ver or 0) < 6 then
        local CC_RENAME = {
            notAttackingEnabled      = "petInCCEnabled",
            notAttackingSoundEnabled = "petInCCSoundEnabled",
            notAttackingSoundName    = "petInCCSoundName",
            notAttackingAlertText    = "petInCCAlertText",
        }
        local function migrateCCKeys(t)
            if type(t) ~= "table" then return end
            for oldKey, newKey in pairs(CC_RENAME) do
                if t[oldKey] ~= nil and t[newKey] == nil then
                    t[newKey] = t[oldKey]
                end
                t[oldKey] = nil
            end
            if type(t.alertColors) == "table" then
                local c = t.alertColors
                if c.notAttacking ~= nil and c.petInCC == nil then
                    c.petInCC = c.notAttacking
                end
                c.notAttacking = nil
            end
        end
        if type(db.specs) == "table" then
            for _, specData in pairs(db.specs) do
                migrateCCKeys(specData)
            end
        end
        migrateCCKeys(db._pendingSpecMigration)
        db.global.ver = 6
    end

    if type(db.global) == "table" then
        local flat = {}
        for k, v in pairs(db.global) do
            flat[k] = (type(v) == "table") and CopyTable(v) or v
        end

        local WARLOCK_RENAME = {
            fakeDeathEnabled      = "sacrificeDemonEnabled",
            fakeDeathSoundEnabled = "sacrificeDemonSoundEnabled",
            fakeDeathSoundName    = "sacrificeDemonSoundName",
            fakeDeathAlertText    = "sacrificeDemonAlertText",
        }

        local function NamespacedAlertKey(specKey, legacyKey)
            if IsNamespacedAlertKey(legacyKey) then return legacyKey end
            local mod = specKey and NPA.specModules[specKey]
            for _, alert in ipairs(mod and mod.alerts or {}) do
                if alert.legacyKey == legacyKey then return alert.key end
            end
            return specKey and (specKey .. "__" .. legacyKey) or legacyKey
        end

        local function NamespacedProfileKey(specKey, key)
            if OrphanedAlertSuffix(key) then return key end
            local mod = specKey and NPA.specModules[specKey]
            local mapped = mod and mod.profileKeyMap and mod.profileKeyMap[key]
            if mapped then return mapped end
            if specKey then
                for _, suffix in ipairs(PROFILE_ALERT_SUFFIXES) do
                    if #key > #suffix and key:sub(-#suffix) == suffix then
                        return specKey .. "__" .. key
                    end
                end
            end
            return key
        end

        local function FoldBucket(bucket, isWarlock, specKey)
            if type(bucket) ~= "table" then return end
            local currentScalars, currentNested = {}, { alertColors = {}, alertOffsets = {} }
            for k, v in pairs(bucket) do
                if type(k) == "string" then
                    if k == "alertColors" or k == "alertOffsets" then
                        if type(flat[k]) ~= "table" then flat[k] = {} end
                        if type(v) == "table" then
                            for ck, cv in pairs(v) do
                                if type(ck) == "string" then
                                    local legacyKey = (isWarlock and ck == "fakeDeath") and "sacrificeDemon" or ck
                                    if IsNamespacedAlertKey(legacyKey) then
                                        local partial = NPA.SanitizeImportedProfile({ [k] = { [legacyKey] = cv } })
                                        if partial and partial[k] and partial[k][legacyKey] ~= nil then
                                            currentNested[k][legacyKey] = partial[k][legacyKey]
                                        end
                                    else
                                        local nk = NamespacedAlertKey(specKey, legacyKey)
                                        if flat[k][nk] == nil then
                                            flat[k][nk] = (type(cv) == "table") and CopyTable(cv) or cv
                                        end
                                    end
                                end
                            end
                        end
                    else
                        local nk = (isWarlock and WARLOCK_RENAME[k]) or k
                        if OrphanedAlertSuffix(nk) then
                            local partial = NPA.SanitizeImportedProfile({ [nk] = v })
                            if partial and partial[nk] ~= nil then currentScalars[nk] = partial[nk] end
                        else
                            nk = NamespacedProfileKey(specKey, nk)
                            if flat[nk] == nil then
                                flat[nk] = (type(v) == "table") and CopyTable(v) or v
                            end
                        end
                    end
                end
            end
            for key, value in pairs(currentScalars) do
                flat[key] = (type(value) == "table") and CopyTable(value) or value
            end
            for _, containerKey in ipairs({ "alertColors", "alertOffsets" }) do
                if type(flat[containerKey]) ~= "table" then flat[containerKey] = {} end
                for key, value in pairs(currentNested[containerKey]) do
                    flat[containerKey][key] = (type(value) == "table") and CopyTable(value) or value
                end
            end
        end

        local playerClass = GetActiveClass()
        local ordered = {}
        if type(db.specs) == "table" then
            for specKey in pairs(db.specs) do ordered[#ordered + 1] = specKey end
        end
        table.sort(ordered, function(a, b)
            local ca = NPA.specModules[a] and NPA.specModules[a].class
            local cb = NPA.specModules[b] and NPA.specModules[b].class
            local pa = (ca == playerClass) and 0 or 1
            local pb = (cb == playerClass) and 0 or 1
            if pa ~= pb then return pa < pb end
            return a < b
        end)
        for _, specKey in ipairs(ordered) do
            local cls = NPA.specModules[specKey] and NPA.specModules[specKey].class
            FoldBucket(db.specs[specKey], cls == "WARLOCK", specKey)
        end

        FoldBucket(db._pendingSpecMigration, false)

        wipe(db)
        for k, v in pairs(flat) do db[k] = v end
    end
    db.ver = 7
    end

    if (db.ver or 0) < 8 then MigrateNamespacedProfile(db) end

    local repaired = NPA.RepairSavedProfile(db)
    if repaired then
        wipe(db)
        for key, value in pairs(repaired) do db[key] = type(value) == "table" and CopyTable(value) or value end
    end

    if (db.ver or 0) < 9 then
        if (db.point == nil or db.point == "CENTER")
            and (db.relativePoint == nil or db.relativePoint == "CENTER")
            and (db.relativeTo == nil or db.relativeTo == "UIParent")
            and (db.x == nil or db.x == 0)
            and db.y == 140 then
            db.y = CORE_DEFAULTS.y
        end
    end

    MergeDefaults(db, CORE_DEFAULTS)
    NormalizeMediaNames(db)
    db.ver = 9
    AttachActiveSpecProfileRouting(db)
    self.db = db
end

-- ============================================================
-- Test Mode
-- ============================================================
function NPA:ToggleTest()
    if not IsFullyImplemented() then return false end
    if not self.db or not self.db.enabled then
        Msg(L["Addon is disabled. Use |cffffd700/npa on|r first."])
        return false
    end
    if not coreState.testMode and (coreState.playerDead or coreState.loggedOut
        or NPA.ReadBoolean(UnitIsDeadOrGhost, "player") ~= false
        or NPA.ReadBoolean(InCombatLockdown) ~= false
        or NPA.GetSpecID(false) ~= self.activeModule.specID) then
        Msg(L["Test mode is unavailable during combat."])
        return false
    end
    coreState.testMode = not coreState.testMode
    if coreState.testMode then
        coreState.testProfile = self.db
        NPA.CancelDeferred()
        ResetCueEdges()
        _voiceStopCurrent()
        if not coreState.testTicker then
            local ticker
            -- lint:allow: test mode presentation only
            ticker = C_Timer.NewTicker(0.1, function()
                if coreState.testTicker == ticker and coreState.testMode then Evaluate(true) end
            end)
            coreState.testTicker = ticker
        end
    else
        if coreState.testTicker then coreState.testTicker:Cancel(); coreState.testTicker = nil end
        coreState.currentMessage = nil
        SetDisplaySlot(nil, false, true)
        coreState.suppressCueUntil = GetTime() + ACTIVATION_SUPPRESS
    end
    if NPA.testBtn then
        NPA.testBtn:SetText(coreState.testMode and L["Stop Test"] or L["Test"])
    end
    Evaluate()
    return true
end

-- ============================================================
-- Init: Slash Commands
-- ============================================================
function NPA:InitCommands()
    local function HandleNPACommand(input)
        input = (input or ""):lower():match("^%s*(.-)%s*$")

        if input == "perf on" then self:SetPerfEnabled(true); return end
        if input == "perf off" then self:SetPerfEnabled(false); return end
        if input == "perf" then self:ReportPerf(); return end

        local NEEDS_SUPPORT = {
            on=true, off=true, toggle=true, test=true,
            lock=true, unlock=true, reset=true,
        }
        if NEEDS_SUPPORT[input] and not IsFullyImplemented() then
            Msg(L["Your current spec is not supported."])
            return
        end

        local mod = self.activeModule
        if mod and mod.slashCommands and mod.slashCommands[input] then
            SafeCall("SlashCommand:" .. input, mod.slashCommands[input], mod, self.db)
            return
        end

        if input == "on" then
            self.db.enabled = true
            Evaluate()
            if NPA.RefreshOptions then NPA.RefreshOptions() end
            Msg(string_format(L["Addon %s."], ColorText("ff00ff41", L["enabled"])))
            return
        end

        if input == "off" then
            self.db.enabled = false
            ClearHealthPresentation()
            coreState.cueGeneration = coreState.cueGeneration + 1
            _voiceStopCurrent()
            if NPA.ResetNotAttackingState then NPA.ResetNotAttackingState() end
            if mod and mod.ClearAllState then
                SafeCall("ClearAllState:" .. (mod.specName or "?"), mod.ClearAllState, mod)
            end
            if coreState.testMode then StopTestMode() end
            SetDisplaySlot(nil, false, true)
            if NPA.display then NPA.display:SetAlpha(1) end
            Evaluate()
            if NPA.RefreshOptions then NPA.RefreshOptions() end
            Msg(string_format(L["Addon %s."], ColorText("ffff4040", L["disabled"])))
            return
        end

        if input == "toggle" then
            if self.db.enabled then
                self.db.enabled = false
                ClearHealthPresentation()
                coreState.cueGeneration = coreState.cueGeneration + 1
                _voiceStopCurrent()
                if NPA.ResetNotAttackingState then NPA.ResetNotAttackingState() end
                if mod and mod.ClearAllState then
                    SafeCall("ClearAllState:" .. (mod.specName or "?"), mod.ClearAllState, mod)
                end
                if coreState.testMode then StopTestMode() end
                SetDisplaySlot(nil, false, true)
                if NPA.display then NPA.display:SetAlpha(1) end
                Msg(string_format(L["Addon %s."], ColorText("ffff4040", L["disabled"])))
            else
                self.db.enabled = true
                Msg(string_format(L["Addon %s."], ColorText("ff00ff41", L["enabled"])))
            end
            Evaluate()
            if NPA.RefreshOptions then NPA.RefreshOptions() end
            return
        end

        if input == "test" then
            if not self.db.enabled then
                Msg(L["Addon is disabled. Use |cffffd700/npa on|r first."])
                return
            end
            if not NPA:ToggleTest() then return end
            Msg(coreState.testMode
                and string_format(L["Test mode %s."], ColorText("ff00ff41", L["on"]))
                 or string_format(L["Test mode %s."], ColorText("ffff4040", L["off"])))
            return
        end

        if input == "status" then
            local enabledStr = self.db.enabled
                and L["|cff00ff41Enabled|r"] or L["|cffff4040Disabled|r"]
            local testStr = coreState.testMode
                and L["|cffffff00On|r"] or L["Off"]
            local classStr = activeClass or L["Unknown"]
            Msg(string_format(L["Status: %s  |  Test Mode: %s  |  Class: %s"],
                enabledStr, testStr, classStr))

            local specLabel = (mod and mod.specName) or L["Unsupported"]
            local peers = {}
            for _, peerInfo in ipairs(VOICE_PEERS) do
                local peer = rawget(_G, peerInfo.global)
                if IsAccessible(peer) and type(peer) == "table"
                    and type(rawget(peer, "GetManagedVoiceStateV1")) == "function" then
                    peers[#peers + 1] = peerInfo.displayName or peerInfo.addonKey
                end
            end
            local peerSummary = (#peers > 0) and table.concat(peers, ", ") or L["None"]
            local summaryParts = { "Spec: " .. specLabel }
            if self.db.disableInTown ~= false and NPA.ReadBoolean(IsResting) == true then
                summaryParts[#summaryParts + 1] = "Town: Paused"
            end
            if NPA.PetCC then
                local cueCount = NPA.PetCC.CueCount and NPA.PetCC.CueCount() or 0
                summaryParts[#summaryParts + 1] = string_format("PetCC: engine=%s cues=%d",
                    tostring(NPA.PetCC.IsActive()), cueCount)
            end
            summaryParts[#summaryParts + 1] = "Voice Peers: " .. peerSummary
            Msg(table.concat(summaryParts, "  |  "))

            local errorCount = 0
            for _ in pairs(NPA._errors) do errorCount = errorCount + 1 end
            Msg(string_format("Errors logged: %d", errorCount))
            if errorCount > 0 then
                for label, entry in pairs(NPA._errors) do
                    Msg(string_format("  [%s] %s (at %.1fs)",
                        label, entry.msg or "?", entry.time or 0))
                end
            end
            return
        end

        if input == "help" then
            Msg(L["|cffffd700Nem: Pet Alerts — Commands:|r"])
            Msg(CmdLine("/npa", L["Open options"]))
            Msg(CmdLine("/npa on", L["Enable addon"]))
            Msg(CmdLine("/npa off", L["Disable addon"]))
            Msg(CmdLine("/npa toggle", L["Toggle on/off"]))
            Msg(CmdLine("/npa test", L["Toggle test mode"]))
            Msg(CmdLine("/npa status", L["Show current status"]))
            Msg(CmdLine("/npa reset", L["Reset all settings"]))
            Msg(CmdLine("/npa resettext", L["Clear custom alert text"]))
            Msg(CmdLine("/npa perf on|off", L["Capture performance timings"]))
            Msg(CmdLine("/npa version", L["Show addon version"]))
            Msg(CmdLine("/npa help", L["Show this list"]))
            Msg(AliasCmdLine("/petalerts"))
            if mod and mod.slashCommands then
                for cmd, _ in pairs(mod.slashCommands) do
                    Msg("  " .. ColorText("ffffd700", "/npa " .. cmd) .. L["  —  (spec-specific)"])
                end
            end
            return
        end

        if input == "version" then
            Msg("Nem: Pet Alerts " .. NPA_VERSION)
            return
        end

        if input == "reset" then
            ShowConfirm(L["Restore all settings to defaults?"], function()
                NPA:RestoreDefaults()
                if NPA.RefreshOptions then NPA.RefreshOptions() end
                Msg(L["Defaults restored."])
            end)
            return
        end

        if input == "resettext" then
            local function doClear()
                local n = NPA:ClearAlertTextOverrides()
                if NPA.RefreshOptions then NPA.RefreshOptions() end
                Msg(string_format(L["Custom alert text cleared: %s"], n))
            end
            ShowConfirm(L["Clear custom alert text in all profiles?"], doClear)
            return
        end

        if input == "unlock" then SetLockState(true);  return end
        if input == "lock"   then SetLockState(false); return end

        if input == "debug" then
            -- Force a session on so the readout is captured, then show it for copying.
            if NemDiagnostics then
                if not NemDiagnostics:IsActive() then NemDiagnostics:Start("debug") end
                NemDiagnostics:Mark("/npa debug")
            end
            NPA:RunDebug()
            if NemDiagnostics then NemDiagnostics:Show() end
            return
        end

        if NPA.uiPanel then
            if InCombatLockdown() then
                Msg(L["Can't open options during combat."])
                return
            end
            NPA._panelWasOpen = true
            NPA.uiPanel:Open()
        end
    end

    SLASH_NEMPETALERTS1 = "/npa"
    SLASH_NEMPETALERTS2 = "/petalerts"
    SlashCmdList.NEMPETALERTS = HandleNPACommand

    if AddonCompartmentFrame then
        AddonCompartmentFrame:RegisterAddon({
            text = "Nem: Pet Alerts", notCheckable = true,
            func = function()
                if InCombatLockdown() then
                    Msg(L["Can't open options during combat."])
                elseif NPA.uiPanel then
                    NPA._panelWasOpen = true
                    NPA.uiPanel:Open()
                end
            end,
        })
    end
end

-- ============================================================
-- Debug Command
-- ============================================================
local function DebugValue(value)
    if issecretvalue(value) then return "<secret>" end
    if value == nil then return "nil" end
    if not IsAccessible(value) then return "<inaccessible>" end
    local valueType = type(value)
    if valueType == "boolean" or valueType == "number" or valueType == "string" then
        return valueType .. ":" .. tostring(value)
    end
    return "<" .. valueType .. ">"
end

local function DebugRead(func, ...)
    if type(func) ~= "function" then return "<unavailable>" end
    local ok, value = pcall(func, ...)
    if not ok then return "<error> " .. DebugValue(value) end
    return DebugValue(value)
end

-- User-requested snapshot only. Keep raw field types visible instead of turning
-- an unreadable or legacy-shaped API result into a misleading false value.
local function DebugPetActions()
    Msg("petBar: HasPetUI=" .. DebugRead(HasPetUI)
        .. "  PetHasActionBar=" .. DebugRead(rawget(_G, "PetHasActionBar"))
        .. "  combat=" .. DebugRead(InCombatLockdown))
    Msg("petBar: tauntGroup=" .. DebugRead(NPA.IsTauntGroupConditionMet)
        .. "  passive=" .. DebugRead(NPA.PetIsPassive)
        .. "  tauntUnknown=" .. DebugValue(NPA.unknownChecks.tauntAuto)
        .. "  passiveUnknown=" .. DebugValue(NPA.unknownChecks.petPassive))
    local okInstance, _, instanceType = pcall(IsInInstance)
    Msg("petBar: instance=" .. (okInstance and DebugValue(instanceType) or "<error>"))
    for i = 1, 10 do
        local ok, name, _, token, active, allowed, enabled, id = pcall(GetPetActionInfo, i)
        if ok then
            Msg(string_format("petBar[%d]: name=%s token=%s active=%s allowed=%s enabled=%s id=%s",
                i, DebugValue(name), DebugValue(token), DebugValue(active),
                DebugValue(allowed), DebugValue(enabled), DebugValue(id)))
        else
            Msg(string_format("petBar[%d]: <error> %s", i, DebugValue(name)))
        end
    end
end

function NPA:RunDebug()
    local db  = self.db
    local mod = self.activeModule
    local ok, err

    Msg("--- NemPetAlerts Debug ---")

    ok, err = pcall(function()
        Msg("class=" .. tostring(activeClass)
            .. "  module=" .. tostring(self.activeModuleKey)
            .. "  specID=" .. tostring(NPA.GetSpecID())
            .. "  enabled=" .. tostring(db and db.enabled))
    end)
    if not ok then Msg("ERROR(1): " .. tostring(err)) end

    ok, err = pcall(function()
        Msg("petExists=" .. tostring(NPA.PetExists())
            .. "  petAlive=" .. tostring(NPA.PetAlive())
            .. "  petDead=" .. tostring(NPA.PetExists() and UnitIsDead("pet") or "n/a"))
    end)
    if not ok then Msg("ERROR(2): " .. tostring(err)) end

    ok, err = pcall(function()
        Msg("inGroup=" .. tostring(IsInGroup())
            .. "  inRaid=" .. tostring(IsInRaid())
            .. "  members=" .. tostring(GetNumGroupMembers()))
    end)
    if not ok then Msg("ERROR(3): " .. tostring(err)) end

    ok, err = pcall(function()
        Msg("CC(live)=" .. tostring(NPA.PetIsCC())
            .. "  passive=" .. tostring(NPA.PetIsPassive())
            .. "  notAttacking=" .. tostring(NPA.PetNotAttacking()))
        if NPA.PetCC then Msg("CC label: " .. NPA.PetCC.Status()) end
    end)
    if not ok then Msg("ERROR(4): " .. tostring(err)) end

    ok, err = pcall(DebugPetActions)
    if not ok then Msg("ERROR(petBar): " .. DebugValue(err)) end

    ok, err = pcall(function()
        Msg("locale=" .. tostring(GetLocale())
            .. "  override=" .. tostring(db and db.localeOverride)
            .. "  channel=" .. tostring(db and db.soundChannel)
            .. "  flash=" .. tostring(db and db.flash))
    end)
    if not ok then Msg("ERROR(5): " .. tostring(err)) end

    ok, err = pcall(function()
        Msg("slot=" .. tostring(coreState.currentMessage)
            .. "  testMode=" .. tostring(coreState.testMode)
            .. "  unlocked=" .. tostring(coreState.unlocked)
            .. "  resting=" .. tostring(IsResting()))
    end)
    if not ok then Msg("ERROR(6): " .. tostring(err)) end

    -- Per-alert census. Tracker state alone cannot show whether an enabled alert
    -- reached the screen, or which sound file its key actually resolves to.
    ok, err = pcall(function()
        if not (mod and mod.alerts) then
            Msg("alerts: <no active module>")
            return
        end
        local rows = NPA.display and NPA.display.alertRows
        for i, alert in ipairs(mod.alerts) do
            local key      = alert.key
            local row      = rows and rows[i]
            local sound    = ClassAwareSoundName(key)
            local override = db and db[key .. "AlertText"]
            Msg(string_format("  %-16s on=%-5s shown=%-5s snd=%-5s '%s'%s",
                tostring(key),
                tostring(db and db[key .. "Enabled"]),
                tostring((row and row.textFS and row.textFS:IsShown()) and true or false),
                alert.noSound and "n/a" or tostring(db and db[key .. "SoundEnabled"]),
                tostring(sound),
                override and ("  text*='" .. tostring(override) .. "'") or ""))
            Msg(string_format("  %-16s path=%s", "", tostring(GetSoundPath(sound))))
        end
    end)
    if not ok then Msg("ERROR(7): " .. tostring(err)) end

    -- Caught errors are cleared per label, so the census here is "newest per site",
    -- not a full history; the diagnostics log keeps every occurrence.
    ok, err = pcall(function()
        local count = 0
        for label, entry in pairs(NPA._errors) do
            count = count + 1
            Msg(string_format("  ERR [%s] %s (at %.1fs)",
                tostring(label), tostring(entry.msg or "?"), entry.time or 0))
        end
        Msg("errors logged: " .. count)
    end)
    if not ok then Msg("ERROR(8): " .. tostring(err)) end

    if mod and mod.Debug then
        SafeCall("Debug:" .. (mod.specName or "?"), mod.Debug, mod, db)
    end
end

-- Custom alert text is saved per profile as "<alertKey>AlertText" and masks the
-- localized default, so a stale override silently hides a translation problem.
-- RestoreDefaults only reaches the active spec in the active profile; this walks
-- every profile so a locale can be checked against true defaults.
function NPA:ClearAlertTextOverrides()
    local sv = NemPetAlertsSV
    if type(sv) ~= "table" or type(sv.profiles) ~= "table" then return 0 end
    local cleared = 0
    for _, profile in pairs(sv.profiles) do
        if type(profile) == "table" then
            for key in pairs(profile) do
                if type(key) == "string" and key:match("AlertText$") then
                    profile[key] = nil
                    cleared = cleared + 1
                end
            end
        end
    end
    return cleared
end

-- Per-alert Y offsets mask the spec-file defaults the same way custom text masks
-- the localized strings, so the grid can only be checked against true defaults by
-- walking every profile rather than just the active one.
function NPA:ClearAlertOffsets()
    local sv = NemPetAlertsSV
    if type(sv) ~= "table" or type(sv.profiles) ~= "table" then return 0 end
    local cleared = 0
    for _, profile in pairs(sv.profiles) do
        if type(profile) == "table" and type(profile.alertOffsets) == "table" then
            for key in pairs(profile.alertOffsets) do
                profile.alertOffsets[key] = nil
                cleared = cleared + 1
            end
        end
    end
    return cleared
end

-- ============================================================
-- Options Panel (NemFramework)
-- ============================================================
function NPA:RestoreDefaults()
    local db  = self.db
    local mod = self.activeModule
    -- Language is a client-level preference, not a spec setting, so it survives
    -- the wipe below. Resetting it would silently flip the UI back to English.
    local savedLocale = IsKnownLocale(db.localeOverride) and db.localeOverride or "auto"
    if mod and mod.ClearAllState then
        SafeCall("ClearAllState:" .. (mod.specName or "?"), mod.ClearAllState, mod)
    end

    for key, value in pairs(CORE_DEFAULTS) do
        if key ~= "localeOverride" then
            db[key] = type(value) == "table" and CopyTable(value) or value
        end
    end
    db.localeOverride = savedLocale

    if mod then
        local prefix = (NPA.activeModuleKey or "") .. "__"
        for key in pairs(db) do
            if type(key) == "string" and key:sub(1, #prefix) == prefix then db[key] = nil end
        end
        if type(db.alertColors) == "table" then
            for key in pairs(db.alertColors) do
                if type(key) == "string" and key:sub(1, #prefix) == prefix then db.alertColors[key] = nil end
            end
        end
        if type(db.alertOffsets) == "table" then
            for key in pairs(db.alertOffsets) do
                if type(key) == "string" and key:sub(1, #prefix) == prefix then db.alertOffsets[key] = nil end
            end
        end
        if mod.defaults then MergeDefaults(db, mod.defaults) end
    end

    if mod and mod.alerts then
        db.alertColors = db.alertColors or {}
        for _, alert in ipairs(mod.alerts) do
            db.alertColors[alert.key] = CopyTable(alert.defaultColor or { r = 1, g = 1, b = 1 })
        end
    end

    db.healPetSoundEnabled = false
    coreState.cueGeneration = coreState.cueGeneration + 1
    _voiceStopCurrent()
    coreState.testMode = false
    if coreState.testTicker then coreState.testTicker:Cancel(); coreState.testTicker = nil end
    if NPA.ResetNotAttackingState then NPA.ResetNotAttackingState() end
    if NPA.ResetHealthCurve then NPA.ResetHealthCurve() end
    ApplyFlashStyle()
    ApplyDisplaySettings()
    Evaluate()
end

function NPA:BuildOptionsPanel()
    local db = self.db
    local UI = ns.UI
    if not UI then return end

    -- The Pet In CC cue is registered with the client, so an audio setting reaches it only
    -- when PetCC re-registers.
    local function SyncPetCCAudio()
        if NPA.PetCC and SafeCall("PetCC", NPA.PetCC.Sync) then NPA._errors.PetCC = nil end
    end

    local PAL = UI.PALETTE
    local panel = UI:CreatePanel({
        floating        = true,
        frameName       = "NemPetAlertsOptionsPanel",
        name            = "Nem: Pet Alerts",
        title           = "Nem: Pet Alerts",
        version         = NPA_VERSION,
        slashHint       = "/npa",
        logo            = NPA_MEDIA .. "logo",
        emblemFrame     = NPA_MEDIA .. "emblem-frame",
        emblemMark      = NPA_MEDIA .. "emblem-mark",
        description     = L["Pet status warnings for all pet classes. Type /npa to open this panel."],
        stubDescription = L["Opens in a movable dark-slate window so Blizzard's Settings menu never covers your combat HUD while positioning or testing alerts."],
        openButtonText  = L["Open Configuration"],
        slashCommands   = {
            { "/npa",        L["Open options"] },
            { "/npa test",   L["Toggle test mode"] },
            { "/npa toggle", L["Toggle on/off"] },
            { "/npa reset",  L["Reset all settings"] },
        },
        theme           = GetClassTheme,
        uiFont          = ResolveUIFont,
    })
    NPA.uiPanel      = panel
    NPA.optionsPanel = panel.root
    panel:Register()
    NPA.optionsCategoryID = panel.categoryID

    -- ============================================================
    -- Smart Audio Preview Interruption (M5)
    -- ============================================================
    local previewSoundHandle = nil
    local function PlayPreviewSound(alertKey)
        if not alertKey then return end
        local mod = NPA.activeModule
        if mod and mod.alerts then
            for _, alert in ipairs(mod.alerts) do
                if alert.key == alertKey and alert.noSound then return end
            end
        end
        if previewSoundHandle and type(StopSound) == "function" then
            pcall(StopSound, previewSoundHandle)
            previewSoundHandle = nil
        end
        local path = GetSoundPath(ClassAwareSoundName(alertKey))
        if type(path) ~= "string" or path == "" then return end
        local ok, willPlay, handle = pcall(PlaySoundFile, path, db.soundChannel or "Master")
        if ok and IsAccessible(willPlay) and willPlay == true
            and SafeFiniteNumber(handle) and handle > 0 and handle % 1 == 0 then
            previewSoundHandle = handle
        end
    end

    -- ============================================================
    -- Collapsible Live HUD Preview (Tactical Calibration Stage)
    -- ============================================================
    local preview = panel:CreateHudPreview({
        height               = 96,
        collapseText         = L["Collapse"],
        expandText           = L["Expand"],
        steadyText           = L["Steady Inspect"],
        resumeText           = L["Resume Pulse"],
        cueText              = L["Play Cue"],
        onPlayCue            = function(focusedKey)
            PlayPreviewSound(focusedKey)
        end,
        defaultCollapsedTabs = { [3] = true, [4] = true },
    })

    local OUTLINE_OPTS = {
        { text = L["None"],          value = "" },
        { text = L["Outline"],       value = "OUTLINE" },
        { text = L["Thick Outline"], value = "THICKOUTLINE" },
    }
    local function OutlineDisplayText()
        local v = db.fontOutline or "OUTLINE"
        for _, o in ipairs(OUTLINE_OPTS) do if o.value == v then return o.text end end
        return L["Outline"]
    end

    local FLASH_OPTS = {
        { text = L["Intense Pulse"], value = "pulse" },
        { text = L["Subtle Fade"],   value = "fade" },
        { text = L["Static"],        value = "static" },
    }
    local function CurrentFlashValue()
        return (not db.flash) and "static" or (db.flashStyle or "pulse")
    end
    local function FlashDisplayText()
        local v = CurrentFlashValue()
        for _, o in ipairs(FLASH_OPTS) do if o.value == v then return o.text end end
        return L["Intense Pulse"]
    end

    local previewAlertKey = nil
    local function UpdatePreview()
        if not preview then return end
        local mod = NPA.activeModule
        local previewLines = {}
        local focusedAlert = nil
        if mod and mod.alerts then
            if previewAlertKey then
                for _, alert in ipairs(mod.alerts) do
                    if alert.key == previewAlertKey then
                        focusedAlert = alert
                        local savedText = db[alert.key .. "AlertText"]
                        local col = (db.alertColors and db.alertColors[alert.key])
                            or alert.defaultColor or { r = 1, g = 1, b = 1 }
                        previewLines[1] = {
                            text     = (savedText and savedText ~= "") and savedText or L[alert.text],
                            color    = col,
                            priority = alert.priority or (alert.noSound and VOICE_PRIO_HIGH or VOICE_PRIO_NORMAL),
                        }
                        break
                    end
                end
            end
            if #previewLines == 0 then
                local limit = db.singleAlertPosition and 1 or 3
                for _, alert in ipairs(mod.alerts) do
                    if db[alert.key .. "Enabled"] ~= false then
                        if not focusedAlert then focusedAlert = alert end
                        local savedText = db[alert.key .. "AlertText"]
                        local col = (db.alertColors and db.alertColors[alert.key])
                            or alert.defaultColor or { r = 1, g = 1, b = 1 }
                        previewLines[#previewLines + 1] = {
                            text     = (savedText and savedText ~= "") and savedText or L[alert.text],
                            color    = col,
                            priority = alert.priority or (alert.noSound and VOICE_PRIO_HIGH or VOICE_PRIO_NORMAL),
                        }
                        if #previewLines >= limit then break end
                    end
                end
            end
        end
        local yVal = db.y or CORE_DEFAULTS.y
        preview:Update({
            fontPath   = GetCurrentFontPath(),
            fontSize   = db.fontSize or 25,
            fontFlags  = GetFontFlags(),
            flash      = db.flash and true or false,
            flashStyle = db.flashStyle or "pulse",
            unlocked   = coreState.unlocked and true or false,
            focusLabel = focusedAlert and L[focusedAlert.label] or nil,
            focusedRow = focusedAlert and focusedAlert.key or nil,
            summary    = string_format("%s · %s · %dpx · %s · %s",
                L["Live HUD"], db.fontName or DEFAULT_FONT_NAME,
                db.fontSize or 25, OutlineDisplayText(), FlashDisplayText()),
            anchorText = string_format("%s (%d, %s%d)",
                db.point or "CENTER", db.x or 0, yVal >= 0 and "+" or "", yVal),
            lines      = previewLines,
        })
    end
    NPA.RefreshPreview = UpdatePreview

    -- ============================================================
    -- Sidebar Navigation (4 tabs) + Pinned Quick Toggles
    -- ============================================================
    local _, alertsT = panel:AddTab(L["Alerts"])
    local _, dispT   = panel:AddTab(L["Display"])
    local _, audT    = panel:AddTab(L["Audio"])
    local _, proT    = panel:AddTab(L["Profiles"])

    local function SetAddonEnabled(v)
        db.enabled = v and true or false
        if not db.enabled then
            ClearHealthPresentation(); SetDisplaySlot(nil, false, true)
            coreState.cueGeneration = coreState.cueGeneration + 1
            _voiceStopCurrent()
            if NPA.ResetNotAttackingState then NPA.ResetNotAttackingState() end
            local mod = NPA.activeModule
            if mod and mod.ClearAllState then
                SafeCall("ClearAllState:" .. (mod.specName or "?"), mod.ClearAllState, mod)
            end
            if NPA.display then NPA.display:SetAlpha(1) end
            coreState.testMode = false
            if coreState.testTicker then coreState.testTicker:Cancel(); coreState.testTicker = nil end
            if NPA.testBtn then NPA.testBtn:SetText(L["Test"]) end
        end
        Evaluate()
        UpdatePreview()
    end

    local syncSingleToggles
    local refreshActiveOffsetBoxes

    local swQuickEnable = panel:AddQuickToggle({
        label = L["Enable Addon"],
        get   = function() return db.enabled end,
        set   = SetAddonEnabled,
    })
    local swQuickSingle = panel:AddQuickToggle({
        label = L["Single Alert Mode"],
        get   = function() return db.singleAlertPosition end,
        set   = function(v)
            db.singleAlertPosition = v and true or false
            if syncSingleToggles then syncSingleToggles() end
            if refreshActiveOffsetBoxes then refreshActiveOffsetBoxes() end
            ApplyDisplaySettings()
            Evaluate()
            UpdatePreview()
        end,
    })
    local swQuickTown = panel:AddQuickToggle({
        label = L["Disable in Town"],
        get   = function() return db.disableInTown ~= false end,
        set   = function(v)
            db.disableInTown = v and true or false
            Evaluate()
            if NPA.activeAlertGroup and NPA.activeAlertGroup.refreshStatusBanner then
                NPA.activeAlertGroup.refreshStatusBanner()
            end
            UpdatePreview()
        end,
    })
    syncSingleToggles = function()
        if swQuickSingle then swQuickSingle:Refresh() end
    end

    -- ============================================================
    -- Display Tab (Tab 2 — Bounded 560px Sparse Form)
    -- ============================================================
    local dispContent = dispT.content
    local typoCard = panel:Card(dispContent, {
        title    = L["HUD Typography"],
        subtitle = L["Gotham Narrow Ultra default"],
        maxWidth = 560,
    })
    typoCard:SetPoint("TOPLEFT", dispContent, "TOPLEFT", 0, 0)

    local tb = typoCard.body
    local function WhiteRowLabel(parent, text, y)
        local fs = parent:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
        fs:SetPoint("TOPLEFT", parent, "TOPLEFT", 2, y)
        fs:SetText(text)
        fs:SetTextColor(1, 1, 1, 1)
        panel:Reface(fs, 12, "")
        return fs
    end

    -- R3-7: unified 264px column width giving 3-segment controls >= 10px side padding while aligning one crisp right edge
    local CTRL_X = 152
    local CTRL_W = 264

    -- Alert Font (Flat scrollable LSM preview dropdown)
    WhiteRowLabel(tb, L["Alert Font"], -6)
    local function GetFontItems()
        local fonts = {}
        for name, path in pairs(BUNDLED_FONTS) do fonts[name] = path end
        if LSM then
            local lsmFonts = LSM:HashTable(LSM.MediaType and LSM.MediaType.FONT or "font")
            if lsmFonts then
                for fn, fp in pairs(lsmFonts) do
                    if not fonts[fn] and not EXCLUDED_LSM_FONTS[fn] then fonts[fn] = fp:gsub("/", "\\") end
                end
            end
        end
        local names = {}
        for name in pairs(fonts) do names[#names + 1] = name end
        table.sort(names)
        local items = {}
        for _, fontName in ipairs(names) do
            items[#items + 1] = { text = fontName, value = fontName, font = fonts[fontName] }
        end
        return items
    end
    local fontDD = panel:FlatDropdown(tb, {
        name      = "NemPetAlertsFontDrop",
        width     = CTRL_W,
        height    = 24,
        menuWidth = CTRL_W,
        itemsFn   = GetFontItems,
        get       = function() return db.fontName or DEFAULT_FONT_NAME end,
        set       = function(n)
            db.fontName = n
            ApplyDisplaySettings()
            UpdatePreview()
        end,
    })
    fontDD:SetPoint("TOPLEFT", tb, "TOPLEFT", CTRL_X, -2)
    NPA.fontDropdown = fontDD

    -- Font Size (FillSlider)
    WhiteRowLabel(tb, L["Font Size"], -38)
    local fsSlider = panel:FillSlider(tb, {
        min   = 1, max = 100, step = 1, width = CTRL_W,
        get   = function() return db.fontSize or 25 end,
        set   = function(v) db.fontSize = v; ApplyDisplaySettings(); UpdatePreview() end,
    })
    fsSlider:SetPoint("TOPLEFT", tb, "TOPLEFT", CTRL_X, -34)

    -- Font Outline (SegmentedControl aligned cleanly to CTRL_W)
    WhiteRowLabel(tb, L["Font Outline"], -70)
    local segOutline = panel:SegmentedControl(tb, {
        width = CTRL_W, height = 24,
        items = OUTLINE_OPTS,
        get   = function() return db.fontOutline or "OUTLINE" end,
        set   = function(v) db.fontOutline = v; ApplyDisplaySettings(); UpdatePreview() end,
    })
    segOutline:SetPoint("TOPLEFT", tb, "TOPLEFT", CTRL_X, -66)

    -- Flash Style (SegmentedControl aligned cleanly to CTRL_W)
    WhiteRowLabel(tb, L["Flash Style"], -102)
    local segFlash = panel:SegmentedControl(tb, {
        width = CTRL_W, height = 24,
        items = FLASH_OPTS,
        get   = CurrentFlashValue,
        set   = function(v)
            if v == "static" then
                db.flash = false
                if NPA.display then
                    local f = NPA.display
                    if f.flashGroup and f.flashGroup:IsPlaying() then f.flashGroup:Stop() end
                    f:SetAlpha(1)
                end
                ApplyFlashStyle()
            else
                db.flash = true
                db.flashStyle = v
                ApplyFlashStyle()
            end
            Evaluate()
            UpdatePreview()
        end,
    })
    segFlash:SetPoint("TOPLEFT", tb, "TOPLEFT", CTRL_X, -98)
    local typoH = typoCard:FitHeight(124)

    -- Localization card (Single Alert Mode lives strictly in sidebar)
    local behCard = panel:Card(dispContent, {
        title    = L["Localization"],
        maxWidth = 560,
    })
    behCard:SetPoint("TOPLEFT", typoCard, "BOTTOMLEFT", 0, -10)

    local bb = behCard.body
    WhiteRowLabel(bb, L["Language"], -6)
    local function LangDisplayText()
        local ov = db.localeOverride
        if not ov or ov == "auto" then return L["Auto (client default)"] end
        return L:GetDisplayName(ov)
    end
    local langDD = panel:FlatDropdown(bb, {
        name    = "NemPetAlertsLangDrop",
        width   = CTRL_W,
        height  = 24,
        getText = LangDisplayText,
        get     = function() return db.localeOverride or "auto" end,
        itemsFn = function()
            local items = {
                { text = L["Auto (client default)"], value = "auto" },
            }
            for _, info in ipairs(L:GetAvailableLocales()) do
                items[#items + 1] = { text = info.Name, value = info.Key }
            end
            return items
        end,
        set     = function(key)
            db.localeOverride = key
            ReloadUI()
        end,
    })
    langDD:SetPoint("TOPLEFT", bb, "TOPLEFT", CTRL_X, -2)
    local behH = behCard:FitHeight(28)
    dispT.scroll:SetContentHeight(typoH + behH + 20)

    -- ============================================================
    -- Audio Tab (Tab 3 — Bounded 560px Sparse Form)
    -- ============================================================
    local audContent = audT.content
    local audCard = panel:Card(audContent, {
        title    = L["Global Audio Settings"],
        maxWidth = 560,
    })
    audCard:SetPoint("TOPLEFT", audContent, "TOPLEFT", 0, 0)

    local ab = audCard.body
    WhiteRowLabel(ab, L["Enable Voice Alerts"], -5)
    local swVoice = panel:ToggleSwitch(ab, {
        get = function() return db.voiceEnabled end,
        set = function(v) db.voiceEnabled = v and true or false; SyncPetCCAudio() end,
    })
    swVoice:SetPoint("TOPLEFT", ab, "TOPLEFT", CTRL_X, -5)

    local CHANNELS = {
        { text = L["Master"],   value = "Master" },
        { text = L["Music"],    value = "Music" },
        { text = L["Effects"],  value = "SFX" },
        { text = L["Ambience"], value = "Ambience" },
        { text = L["Dialog"],   value = "Dialog" },
    }
    WhiteRowLabel(ab, L["Output Channel"], -37)
    local chanDD = panel:FlatDropdown(ab, {
        width  = CTRL_W,
        height = 24,
        items  = CHANNELS,
        get    = function() return db.soundChannel or "Master" end,
        set    = function(v) db.soundChannel = v; SyncPetCCAudio() end,
    })
    chanDD:SetPoint("TOPLEFT", ab, "TOPLEFT", CTRL_X, -33)
    NPA.chanDropdown = chanDD
    local audH = audCard:FitHeight(60)

    -- M9 / P1: Full-width 4-column horizontal priority legend strips with 16px card margins
    local prioCard = panel:Card(audContent, {
        title    = L["Voice Queue Priority Reference"],
        subtitle = L["Higher priority plays first · All sounds share queue pacing"],
    })
    prioCard:SetPoint("TOPLEFT", audCard, "BOTTOMLEFT", 0, -10)
    prioCard:SetPoint("TOPRIGHT", audCard, "BOTTOMRIGHT", 0, -10)

    local pb = prioCard.body
    pb:ClearAllPoints()
    pb:SetPoint("TOPLEFT", prioCard, "TOPLEFT", 16, -(prioCard.headerHeight or 38))
    pb:SetPoint("BOTTOMRIGHT", prioCard, "BOTTOMRIGHT", -16, prioCard.bottomPadding or 14)

    local TIERS = {
        { name = "CRITICAL (4)", desc = L["Highest priority"], bar = { 0.94, 0.35, 0.35 }, title = { 1.0,  0.54, 0.54 } },
        { name = "HIGH (3)",     desc = L["Urgent / CC"],     bar = { 0.96, 0.68, 0.28 }, title = { 1.0,  0.76, 0.42 } },
        { name = "NORMAL (2)",   desc = L["Standard alerts"], bar = { 0.72, 0.78, 0.88 }, title = { 0.88, 0.91, 0.96 } },
        { name = "LOW (1)",      desc = L["Maintenance"],     bar = { 0.44, 0.50, 0.60 }, title = { 0.58, 0.64, 0.72 } },
    }
    local tierCols = {}
    for i, tier in ipairs(TIERS) do
        tierCols[i] = panel:PriorityLegendStrip(pb, {
            name   = tier.name,
            desc   = tier.desc,
            bar    = tier.bar,
            title  = tier.title,
            height = 38,
        })
    end
    local function LayoutPriorityLegend()
        local cardW = (prioCard.GetWidth and prioCard:GetWidth()) or 0
        local audW = (audContent.GetWidth and audContent:GetWidth()) or 0
        local pbW = (pb.GetWidth and pb:GetWidth()) or 0
        local innerW
        if cardW > 120 then
            innerW = cardW - 32
        elseif audW > 120 then
            innerW = audW - 32
        elseif pbW > 120 then
            innerW = pbW
        else
            innerW = 640
        end
        local gap = 8
        local tileW = math_floor((innerW - 3 * gap) / 4)
        for i, col in ipairs(tierCols) do
            local w = (i == 4) and (innerW - (tileW + gap) * 3) or tileW
            col:SetWidth(w)
            col:ClearAllPoints()
            col:SetPoint("TOPLEFT", pb, "TOPLEFT", (i - 1) * (tileW + gap), 0)
        end
    end
    LayoutPriorityLegend()
    pb:SetScript("OnSizeChanged", LayoutPriorityLegend)
    if prioCard.HookScript then prioCard:HookScript("OnSizeChanged", LayoutPriorityLegend) end
    if audContent.HookScript then audContent:HookScript("OnSizeChanged", LayoutPriorityLegend) end
    NPA.prioCard = prioCard
    NPA.prioTierCols = tierCols
    local prioH = prioCard:FitHeight(38)
    audT.scroll:SetContentHeight(audH + prioH + 20)

    -- ============================================================
    -- Profiles Tab (Tab 4)
    -- ============================================================
    panel:BuildProfilesTab(proT, {
        mgr    = NPA.profiles,
        reload = ReloadUI,
        wrap   = function(active) return { _npa = true, v = NPA_VERSION, data = active } end,
        unwrap = function(p)
            if type(p) ~= "table" or p._npa ~= true or type(p.v) ~= "string" or type(p.data) ~= "table" then return nil end
            local clean = NPA.SanitizeImportedProfile(p.data)
            if clean then clean.ver = CORE_DEFAULTS.ver end
            return clean
        end,
        text = {
            profilesTitle        = L["Profiles"],
            importExportTitle    = L["Import / Export"],
            importExportSubtitle = L["Share or paste a Nem profile string"],
            importPlaceholder    = L["Paste a Nem profile string here to import, or click Export..."],
            current              = L["Current Profile"],
            new                  = L["New Profile"],
            newPlaceholder       = L["Profile name..."],
            selectPlaceholder    = L["Select…"],
            add                  = L["Add"],
            existing             = L["Existing Profiles"],
            copyFrom             = L["Copy From"],
            delete               = L["Delete a Profile"],
            export               = L["Export"],
            import               = L["Import"],
            copied               = L["Copied!"],
            exported             = L["Profile exported. Press Ctrl+C to copy."],
            imported             = L["Settings imported. Reloading UI..."],
            invalid              = L["That import string is not valid."],
            notMine              = L["That string is not a Nem: Pet Alerts profile."],
            confirmImport        = L["Overwrite the active profile with the imported settings?"],
            confirmCopy          = L["Overwrite the active profile with \"%s\"?"],
            confirmDelete        = L["Delete the profile \"%s\"?"],
        },
    })

    -- ============================================================
    -- Sound-trigger dropdown items (class TTS cues first, then generic tones)
    -- ============================================================
    local SILENT_HEAL_VOICE_CLIPS = {
        ["Hunter: Heal Pet"]           = true,
        ["Mage: Water Ele Health Low"] = true,
        ["Mage: Wele Health Low"]      = true,
        ["Warlock: Heal Demon"]        = true,
    }

    local function BuildSoundItems()
        local activePrefix = GetActiveClassVoicePrefix()
        local ttsMatch = activePrefix and ("^" .. activePrefix .. ":") or nil
        local function ShowName(name)
            if SILENT_HEAL_VOICE_CLIPS[name] then return false end
            if IsTTSSound(name) then return ttsMatch and name:find(ttsMatch) ~= nil end
            return true
        end
        local hasTTS, hasGeneric = false, false
        for _, name in ipairs(SOUND_NAMES) do
            if ShowName(name) then
                if IsTTSSound(name) then hasTTS = true else hasGeneric = true end
            end
        end
        local showHeaders = hasTTS and hasGeneric
        local ttsHeader, genericHeader = false, false
        local items = {}
        for _, name in ipairs(SOUND_NAMES) do
            if ShowName(name) then
                if IsTTSSound(name) then
                    if showHeaders and not ttsHeader then
                        items[#items + 1] = { header = true, text = L["Class TTS"] }
                        ttsHeader = true
                    end
                else
                    if showHeaders and not genericHeader then
                        items[#items + 1] = { header = true, text = L["Generic"] }
                        genericHeader = true
                    end
                end
                -- Only the display text is localized. The sound NAME is
                -- unchanged; it stays the SavedVariables key.
                items[#items + 1] = { text = L[name], value = name }
            end
        end
        return items
    end
    NPA.BuildSoundItems = BuildSoundItems

    -- ============================================================
    -- Unsupported-Spec Gate (SW3 shared NemFramework gate card)
    -- ============================================================
    local gateCtrl = panel:CreateUnsupportedGate({
        title     = L["Spec Not Supported"],
        reason    = L["Only Pet Specs Supported"],
        getReason = function()
            if NPA.Forever then
                return L["Only Hunter and Warlock are supported on WoW Forever."], L["Class Not Supported"]
            end
            return L["Only Pet Specs Supported"], L["Spec Not Supported"]
        end,
    })

    local function ShowGate()
        if gateCtrl then gateCtrl:Show() end
    end
    local function HideGate()
        if gateCtrl then gateCtrl:Hide() end
    end

    -- ============================================================
    -- Dynamic Unified Alerts Workspace (per active spec, cached)
    -- ============================================================
    local PRIO_BADGES = {
        [VOICE_PRIO_CRITICAL] = { tag = "CRIT", bg = { 0.94, 0.27, 0.27, 0.16 }, color = { 1.0,  0.48, 0.48 }, border = { 0.94, 0.27, 0.27, 0.48 } },
        [VOICE_PRIO_HIGH]     = { tag = "HIGH", bg = { 0.96, 0.62, 0.04, 0.15 }, color = { 1.0,  0.75, 0.36 }, border = { 0.96, 0.62, 0.04, 0.45 } },
        [VOICE_PRIO_NORMAL]   = { tag = "NORM", bg = { 0.58, 0.64, 0.72, 0.14 }, color = { 0.80, 0.84, 0.90 }, border = { 0.58, 0.64, 0.72, 0.34 } },
        [VOICE_PRIO_LOW]      = { tag = "LOW",  bg = { 0.40, 0.45, 0.54, 0.12 }, color = { 0.58, 0.64, 0.72 }, border = { 0.40, 0.45, 0.54, 0.28 } },
    }
    local PRIO_VIS = { tag = "VIS", bg = { 0.38, 0.58, 0.88, 0.14 }, color = { 0.68, 0.80, 0.96 }, border = { 0.68, 0.80, 0.96, 0.40 } }

    local dynamicByModule = {}
    local visibleDynamic

    local function GetContextBannerInfo(mod)
        if not mod then return nil end
        local specID = mod.specID
        if specID == 254 and NPA.IsSpellKnownByPlayer(1223323) == false then
            return {
                tone = "warn",
                text = L["No pet talent active (Unbreakable Bond) — live alerts are paused until talented."],
            }
        end
        if specID == 64 and NPA.IsSpellKnownByPlayer(31687) == false then
            return {
                tone = "warn",
                text = L["No pet talent active (Summon Water Elemental) — live alerts are paused until talented."],
            }
        end
        if (specID == 265 or specID == 267) and NPA.IsSpellKnownByPlayer(108503) == true then
            return {
                tone = "info",
                text = L["Grimoire of Sacrifice active — live alerts track your sacrifice buff."],
            }
        end
        if NPA.Forever and NPA.ForeverTalents then
            if mod.class == "HUNTER" and NPA.ForeverTalents.IsTaken("loneWolf") == true then
                return {
                    tone = "info",
                    text = L["Lone Wolf active — Call Pet alerts are paused."],
                }
            end
            if mod.class == "WARLOCK" and NPA.ForeverTalents.IsTaken("demonicSacrifice") == true then
                return {
                    tone = "info",
                    text = L["Demonic Sacrifice active — live alerts track your sacrifice buff."],
                }
            end
        end
        if db.disableInTown ~= false and NPA.ReadBoolean(IsResting) == true then
            return {
                tone = "muted",
                text = L["In rested area — live alerts paused (use Test to preview)."],
            }
        end
        return nil
    end

    local function CountPetCCSpells()
        local ids = NPA.PetCrowdControlSpellIDs
        if type(ids) ~= "table" then return 0 end
        local n = 0
        for _ in pairs(ids) do n = n + 1 end
        return n
    end

    local function BuildDynamic(mod)
        local root = CreateFrame("Frame", nil, alertsT.content)
        root:SetPoint("TOPLEFT", alertsT.content, "TOPLEFT", 0, 0)
        root:SetPoint("TOPRIGHT", alertsT.content, "TOPRIGHT", 0, 0)

        local topOffset = 0
        local healSlider, feedSeg
        local hasHeal = (mod.hasHealPet or mod.healPetAlertIndex) and true or false
        local hasFeed = mod.hasFeedPet and true or false
        if hasHeal or hasFeed then
            -- R4-5 + G1: Clean SPEC THRESHOLD card folding both Heal Pet and Forever Feed Pet thresholds
            local threshBar = panel:Card(root, {
                title     = L["Spec Threshold"],
                padTop    = 8,
                padBottom = 10,
            })
            threshBar:SetPoint("TOPLEFT", root, "TOPLEFT", 0, 0)
            threshBar:SetPoint("TOPRIGHT", root, "TOPRIGHT", 0, 0)
            local thb = threshBar.body
            local rowY = 0

            if hasHeal then
                local thLbl = thb:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
                thLbl:SetPoint("TOPLEFT", thb, "TOPLEFT", 0, rowY - 4)
                panel:Reface(thLbl, 12, "")
                thLbl:SetText(L["Heal Pet Threshold"])
                thLbl:SetTextColor(1, 1, 1, 1)

                healSlider = panel:FillSlider(thb, {
                    min = 1, max = 99, step = 1, width = 240, suffix = "%",
                    get = function() return db.healPetThreshold or 50 end,
                    set = function(v)
                        db.healPetThreshold = v
                        NPA.ResetHealthCurve()
                        Evaluate()
                    end,
                })
                healSlider:SetPoint("TOPRIGHT", thb, "TOPRIGHT", 0, rowY)
                rowY = rowY - 32
            end

            if hasFeed then
                local fbLbl = thb:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
                fbLbl:SetPoint("TOPLEFT", thb, "TOPLEFT", 0, rowY - 4)
                panel:Reface(fbLbl, 12, "")
                fbLbl:SetText(L["Feed Pet Threshold"])
                fbLbl:SetTextColor(1, 1, 1, 1)

                feedSeg = panel:SegmentedControl(thb, {
                    width = 240, height = 24,
                    items = {
                        { value = 1, text = L["Unhappy"] },
                        { value = 2, text = L["Content"] },
                    },
                    get = function() return db.feedPetThreshold or 1 end,
                    set = function(v)
                        db.feedPetThreshold = v
                        Evaluate()
                    end,
                })
                feedSeg:SetPoint("TOPRIGHT", thb, "TOPRIGHT", 0, rowY)
            end

            local bodyH = (hasHeal and hasFeed) and 56 or 24
            local threshH = threshBar:FitHeight(bodyH)
            topOffset = threshH + 10
        end

        -- M3: Context-aware spec / talent / town status banner above Spec Alerts
        local statusBanner = CreateFrame("Frame", nil, root,
            BackdropTemplateMixin and "BackdropTemplate" or nil)
        statusBanner:SetHeight(28)
        statusBanner:SetPoint("TOPLEFT", root, "TOPLEFT", 0, -topOffset)
        statusBanner:SetPoint("TOPRIGHT", root, "TOPRIGHT", 0, -topOffset)
        if statusBanner.SetBackdrop then
            statusBanner:SetBackdrop({
                bgFile = "Interface\\Buttons\\WHITE8x8",
                edgeFile = "Interface\\Buttons\\WHITE8x8",
                tile = false, edgeSize = 1,
                insets = { left = 1, right = 1, top = 1, bottom = 1 },
            })
            statusBanner:SetBackdropColor(PAL.BG_RAISED[1], PAL.BG_RAISED[2], PAL.BG_RAISED[3], 0.92)
            statusBanner:SetBackdropBorderColor(0.96, 0.68, 0.28, 0.50)
        end
        local bannerBar = statusBanner:CreateTexture(nil, "ARTWORK")
        bannerBar:SetWidth(3)
        bannerBar:SetPoint("TOPLEFT", statusBanner, "TOPLEFT", 1, -1)
        bannerBar:SetPoint("BOTTOMLEFT", statusBanner, "BOTTOMLEFT", 1, 1)
        bannerBar:SetColorTexture(0.96, 0.68, 0.28, 1)

        local bannerFS = statusBanner:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        bannerFS:SetPoint("LEFT", statusBanner, "LEFT", 10, 0)
        bannerFS:SetPoint("RIGHT", statusBanner, "RIGHT", -10, 0)
        bannerFS:SetJustifyH("LEFT")
        panel:Reface(bannerFS, 11, "")
        bannerFS:SetTextColor(0.92, 0.94, 0.98, 1)
        statusBanner.textFS = bannerFS
        statusBanner:Hide()

        local alertsCard = panel:Card(root, {
            title    = L["Spec Alerts"],
            subtitle = L["Visual & audio controls per alert"],
            padBottom = 12,
        })
        alertsCard:SetPoint("TOPLEFT", root, "TOPLEFT", 0, -topOffset)
        alertsCard:SetPoint("TOPRIGHT", root, "TOPRIGHT", 0, -topOffset)
        local listBody = alertsCard.body

        local bannerOffset = 0
        local ReflowCards
        local function RefreshStatusBanner()
            local info = GetContextBannerInfo(mod)
            if info then
                local cr, cg, cb
                if info.tone == "warn" then
                    cr, cg, cb = 0.96, 0.68, 0.28
                elseif info.tone == "info" then
                    local tr, tg, tblue = GetClassTheme()
                    cr, cg, cb = UI.ComputeLightColor(tr, tg, tblue)
                else
                    cr, cg, cb = 0.58, 0.68, 0.84
                end
                bannerBar:SetColorTexture(cr, cg, cb, 1)
                if statusBanner.SetBackdropBorderColor then
                    statusBanner:SetBackdropBorderColor(cr, cg, cb, 0.50)
                end
                bannerFS:SetText(info.text)
                statusBanner:Show()
                bannerOffset = 36
            else
                bannerFS:SetText("")
                statusBanner:Hide()
                bannerOffset = 0
            end
            alertsCard:ClearAllPoints()
            alertsCard:SetPoint("TOPLEFT", root, "TOPLEFT", 0, -(topOffset + bannerOffset))
            alertsCard:SetPoint("TOPRIGHT", root, "TOPRIGHT", 0, -(topOffset + bannerOffset))
            if ReflowCards then ReflowCards() end
        end

        -- Toolbar: Search filter (M8 built-in search glyph + clear button) + Compact Rows + Mute All
        local toolbar = CreateFrame("Frame", nil, listBody)
        toolbar:SetHeight(24)
        toolbar:SetPoint("TOPLEFT", listBody, "TOPLEFT", 0, 0)
        toolbar:SetPoint("TOPRIGHT", listBody, "TOPRIGHT", 0, 0)

        local compactMode = false
        local filterText = ""

        local searchBox = panel:CreateSearchBox(toolbar, {
            width       = 210,
            height      = 24,
            placeholder = L["Filter alerts..."],
            onTextChanged = function(_, txt)
                filterText = (txt or ""):lower():match("^%s*(.-)%s*$")
                if ReflowCards then ReflowCards() end
            end,
        })
        searchBox:SetPoint("LEFT", toolbar, "LEFT", 0, 0)

        local muteBtn = panel:FlatButton(toolbar, {
            text = L["Mute All"], width = 92, height = 24, fontSize = 11,
        })
        muteBtn:SetPoint("RIGHT", toolbar, "RIGHT", 0, 0)

        local compactBtn = panel:FlatButton(toolbar, {
            text = L["Compact Rows"], width = 104, height = 24, fontSize = 11,
            onClick = function(self)
                compactMode = not compactMode
                self:SetVariant(compactMode and "primary" or "default")
                if ReflowCards then ReflowCards() end
            end,
        })
        compactBtn:SetPoint("RIGHT", muteBtn, "LEFT", -6, 0)

        local listHost = CreateFrame("Frame", nil, listBody)
        listHost:SetPoint("TOPLEFT", toolbar, "BOTTOMLEFT", 0, -6)
        listHost:SetPoint("TOPRIGHT", toolbar, "BOTTOMRIGHT", 0, -6)

        local alertCards = {}
        local offsetRows = {}
        local soundWidgets = {}

        local function AllSoundAlertsMuted()
            local anySound = false
            for _, alert in ipairs(mod.alerts) do
                if alert.defaultSound and not alert.noSound then
                    anySound = true
                    if db[alert.key .. "SoundEnabled"] ~= false then return false end
                end
            end
            return anySound
        end

        local function RefreshMuteButton()
            local muted = AllSoundAlertsMuted()
            muteBtn:SetText(muted and L["Unmute All"] or L["Mute All"])
            muteBtn:SetVariant(muted and "primary" or "default")
        end

        muteBtn:SetScript("OnClick", function()
            local target = AllSoundAlertsMuted()
            for _, alert in ipairs(mod.alerts) do
                if alert.defaultSound and not alert.noSound then
                    db[alert.key .. "SoundEnabled"] = target
                end
            end
            for _, sw in ipairs(soundWidgets) do sw.refresh() end
            RefreshMuteButton()
            SyncPetCCAudio()
        end)

        local function RefreshOffsetBoxes()
            local editable = not db.singleAlertPosition
            for _, entry in ipairs(offsetRows) do
                local box = entry.box
                if box.SetLocked then
                    box:SetLocked(not editable)
                else
                    if box.SetEnabled then box:SetEnabled(editable) end
                    box:EnableMouse(editable)
                    if not editable then
                        box:ClearFocus()
                        local lc = PAL.TEXT_LOCKED or PAL.TEXT_SECONDARY
                        box:SetTextColorOverride(lc[1], lc[2], lc[3])
                    else
                        box:SetTextColorOverride(1, 1, 1)
                    end
                    box:SetAlpha(1)
                end
                entry.lockIcon:SetShown(not editable)
                entry.lockHit:SetShown(not editable)
            end
        end

        local firstVisibleAlertKey = nil
        local function GetActivePreviewKey()
            if previewAlertKey then return previewAlertKey end
            for _, entry in ipairs(alertCards) do
                if entry.card:IsShown() and db[entry.alert.key .. "Enabled"] ~= false then
                    return entry.alert.key
                end
            end
            if firstVisibleAlertKey then return firstVisibleAlertKey end
            return mod.alerts[1] and mod.alerts[1].key or nil
        end

        local function RefreshPreviewRowSelection()
            for _, entry in ipairs(alertCards) do
                if entry.paintPreview then entry.paintPreview() end
            end
        end

        for _, alert in ipairs(mod.alerts) do
            local k = alert.key
            local function GetAlertColor()
                return (db.alertColors and db.alertColors[k])
                    or alert.defaultColor or { r = 1, g = 1, b = 1 }
            end

            local card = CreateFrame("Frame", nil, listHost,
                BackdropTemplateMixin and "BackdropTemplate" or nil)
            card:SetHeight(58)
            card:EnableMouse(true)
            if card.SetBackdrop then
                card:SetBackdrop({
                    bgFile = "Interface\\Buttons\\WHITE8x8",
                    edgeFile = "Interface\\Buttons\\WHITE8x8",
                    tile = false, edgeSize = 1,
                    insets = { left = 1, right = 1, top = 1, bottom = 1 },
                })
                card:SetBackdropColor(0, 0, 0, 0)
                card:SetBackdropBorderColor(0, 0, 0, 0)
            end
            panel:ApplyMachinedPlate(card, PAL.BG_RAISED)

            -- E5: Subtle left class wash + class inner border when clicked to preview in Live HUD
            local previewWash = card:CreateTexture(nil, "ARTWORK", nil, -1)
            previewWash:SetWidth(120)
            previewWash:SetPoint("TOPLEFT", card, "TOPLEFT", 4, -1)
            previewWash:SetPoint("BOTTOMLEFT", card, "BOTTOMLEFT", 4, 1)
            if previewWash.SetBlendMode then previewWash:SetBlendMode("ADD") end
            previewWash:Hide()
            card.previewWash = previewWash

            local rowHovered = false
            local function PaintRowPreview(r, g, b)
                if not r then r, g, b = panel.theme() end
                local t = UI.ComputeAccentTiers(r, g, b)
                local selected = (GetActivePreviewKey() == k)
                if selected then
                    if card.SetBackdropBorderColor then
                        card:SetBackdropBorderColor(t.lr, t.lg, t.lb, math_max(0.55, t.strokeAlpha * 0.85))
                    end
                    if previewWash.SetColorTexture then previewWash:SetColorTexture(1, 1, 1, 1) end
                    if previewWash.SetGradient and CreateColor then
                        previewWash:SetGradient("HORIZONTAL",
                            CreateColor(t.r, t.g, t.b, t.cardBleedA),
                            CreateColor(t.r, t.g, t.b, 0))
                    end
                    if previewWash.SetBlendMode then previewWash:SetBlendMode("ADD") end
                    previewWash:Show()
                else
                    previewWash:Hide()
                    if card.SetBackdropBorderColor then
                        if rowHovered then
                            card:SetBackdropBorderColor(1, 1, 1, 0.16)
                        else
                            card:SetBackdropBorderColor(0, 0, 0, 0)
                        end
                    end
                end
            end
            panel:TrackColor(PaintRowPreview)

            card:SetScript("OnEnter", function()
                rowHovered = true
                PaintRowPreview()
            end)
            card:SetScript("OnLeave", function()
                rowHovered = false
                PaintRowPreview()
            end)
            card:SetScript("OnMouseUp", function(_, button)
                if button and button ~= "LeftButton" then return end
                if previewAlertKey == k then
                    previewAlertKey = nil
                else
                    previewAlertKey = k
                end
                RefreshPreviewRowSelection()
                UpdatePreview()
            end)

            -- 3px solid left-edge HUD color bar (updates live on color picker change)
            local colorBar = card:CreateTexture(nil, "ARTWORK")
            colorBar:SetWidth(3)
            colorBar:SetPoint("TOPLEFT", card, "TOPLEFT", 1, -1)
            colorBar:SetPoint("BOTTOMLEFT", card, "BOTTOMLEFT", 1, 1)
            do
                local c0 = GetAlertColor()
                colorBar:SetColorTexture(c0.r, c0.g, c0.b, 1)
            end

            -- Line 1
            local line1 = CreateFrame("Frame", nil, card)
            line1:SetHeight(24)
            line1:SetPoint("TOPLEFT", card, "TOPLEFT", 10, -4)
            line1:SetPoint("TOPRIGHT", card, "TOPRIGHT", -8, -4)

            local eyeIcon = panel:KitIcon(line1, "eye", 13, "ARTWORK")
            eyeIcon:SetPoint("LEFT", line1, "LEFT", 0, 0)

            local function UpdateCardVisualState()
                local on = db[k .. "Enabled"] ~= false
                card:SetAlpha(on and 1 or 0.50)
                if on then
                    eyeIcon:SetVertexColor(0.86, 0.90, 0.96, 1)
                else
                    eyeIcon:SetVertexColor(PAL.TEXT_MUTED[1], PAL.TEXT_MUTED[2], PAL.TEXT_MUTED[3], 0.85)
                end
            end

            local enSwitch = panel:ToggleSwitch(line1, {
                width = 28, height = 15,
                get   = function() return db[k .. "Enabled"] ~= false end,
                set   = function(v)
                    db[k .. "Enabled"] = v and true or false
                    UpdateCardVisualState()
                    RefreshPreviewRowSelection()
                    Evaluate()
                    UpdatePreview()
                end,
            })
            enSwitch:SetPoint("LEFT", eyeIcon, "RIGHT", 5, 0)

            local eb -- forward-declared so live color picker updates Text: color immediately
            local swatch
            if db.alertColors and db.alertColors[k] then
                swatch = panel:ColorSwatch(line1, {
                    size = 11,
                    get  = function() return db.alertColors[k] end,
                    set  = function(r, g, b)
                        db.alertColors[k] = { r = r, g = g, b = b }
                        colorBar:SetColorTexture(r, g, b, 1)
                        if eb and eb.SetTextColorOverride then eb:SetTextColorOverride(r, g, b) end
                        ApplyDisplaySettings()
                        UpdatePreview()
                    end,
                })
                swatch:SetPoint("LEFT", enSwitch, "RIGHT", 7, 0)
            end

            local lbl = line1:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
            lbl:SetPoint("LEFT", swatch or enSwitch, "RIGHT", 7, 0)
            lbl:SetJustifyH("LEFT")
            lbl:SetText(L[alert.label])
            lbl:SetTextColor(1, 1, 1, 1)
            panel:Reface(lbl, 12, "")

            -- M9: Standardized 18px priority chip (CRIT / HIGH / NORM / LOW / VIS)
            local pInfo = alert.noSound and PRIO_VIS or (PRIO_BADGES[alert.priority or VOICE_PRIO_NORMAL] or PRIO_BADGES[VOICE_PRIO_NORMAL])
            local prioBox = panel:PriorityChip(line1, pInfo)
            prioBox:SetPoint("LEFT", lbl, "RIGHT", 6, 0)

            -- M3: Compact PetCC 161-cue engine badge on Retail petInCC rows
            local ccBadge
            if alert.legacyKey == "petInCC" and NPA.PetCC
                and not (NPA.PetCC.IsLabelOnly and NPA.PetCC.IsLabelOnly()) then
                local ccSpellCount = CountPetCCSpells()
                ccBadge = CreateFrame("Frame", nil, line1,
                    BackdropTemplateMixin and "BackdropTemplate" or nil)
                ccBadge:SetSize(72, 18)
                ccBadge:SetPoint("LEFT", prioBox, "RIGHT", 5, 0)
                ccBadge:EnableMouse(true)
                if ccBadge.SetBackdrop then
                    ccBadge:SetBackdrop({
                        bgFile = "Interface\\Buttons\\WHITE8x8",
                        edgeFile = "Interface\\Buttons\\WHITE8x8",
                        tile = false, edgeSize = 1,
                        insets = { left = 1, right = 1, top = 1, bottom = 1 },
                    })
                    ccBadge:SetBackdropColor(0.28, 0.65, 1.0, 0.14)
                    ccBadge:SetBackdropBorderColor(0.28, 0.65, 1.0, 0.44)
                end
                local ccFS = ccBadge:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
                ccFS:SetPoint("CENTER", 0, 0)
                ccFS:SetText(string_format(L["%d CC cues"], ccSpellCount))
                ccFS:SetTextColor(0.62, 0.85, 1.0, 1)
                panel:Reface(ccFS, 9, "")
                ccBadge.label = ccFS
                ccBadge:SetScript("OnEnter", function(s)
                    GameTooltip:SetOwner(s, "ANCHOR_RIGHT")
                    GameTooltip:SetText(L[alert.label], 1, 1, 1)
                    GameTooltip:AddLine(string_format(
                        L["Combat-safe engine alert (%d CC voice cues armed)"], ccSpellCount),
                        0.68, 0.86, 1.0, true)
                    GameTooltip:Show()
                end)
                ccBadge:SetScript("OnLeave", function() GameTooltip:Hide() end)
            end

            -- Right side of Line 1 (anchored right-to-left)
            local rightAnchor
            local soundRefresh
            if alert.noSound or not alert.defaultSound then
                local silentTag = CreateFrame("Frame", nil, line1,
                    BackdropTemplateMixin and "BackdropTemplate" or nil)
                silentTag:SetSize(160, 22)
                silentTag:SetPoint("RIGHT", line1, "RIGHT", 0, 0)
                if silentTag.SetBackdrop then
                    silentTag:SetBackdrop({
                        bgFile = "Interface\\Buttons\\WHITE8x8",
                        edgeFile = "Interface\\Buttons\\WHITE8x8",
                        tile = false, edgeSize = 1,
                        insets = { left = 1, right = 1, top = 1, bottom = 1 },
                    })
                    silentTag:SetBackdropColor(PAL.BG_WELL[1], PAL.BG_WELL[2], PAL.BG_WELL[3], 0.70)
                    silentTag:SetBackdropBorderColor(PAL.BORDER_NEUTRAL[1], PAL.BORDER_NEUTRAL[2], PAL.BORDER_NEUTRAL[3], 0.10)
                end
                local sFS = silentTag:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
                sFS:SetPoint("CENTER", 0, 0)
                sFS:SetText(L["Visual-only · Silent"])
                sFS:SetTextColor(PAL.TEXT_SECONDARY[1], PAL.TEXT_SECONDARY[2], PAL.TEXT_SECONDARY[3], 1)
                panel:Reface(sFS, 10, "")
                rightAnchor = silentTag
            else
                local playBtn = panel:FlatButton(line1, {
                    icon     = "play-triangle",
                    iconSize = 10,
                    width    = 24,
                    height   = 24,
                    tooltip  = L["Play voice cue"],
                    onClick  = function()
                        PlayPreviewSound(k)
                    end,
                })
                playBtn:SetPoint("RIGHT", line1, "RIGHT", 0, 0)

                local ddS = panel:FlatDropdown(line1, {
                    width     = 220,
                    height    = 22,
                    menuWidth = 250,
                    itemsFn   = BuildSoundItems,
                    get       = function() return ClassAwareSoundName(k) end,
                    getText   = function() return L[ClassAwareSoundName(k) or ""] end,
                    set       = function(v) db[k .. "SoundName"] = v; SyncPetCCAudio() end,
                })
                ddS:SetPoint("RIGHT", playBtn, "LEFT", -4, 0)

                local sfxSwitch
                local sfxIcon = panel:KitIcon(line1, "speaker", 13, "ARTWORK")

                local function SyncSoundState()
                    local on = db[k .. "SoundEnabled"] ~= false
                    ddS:SetAlpha(on and 1 or 0.40)
                    playBtn:SetAlpha(on and 1 or 0.45)
                    sfxIcon:SetCell(on and "speaker" or "speaker-muted")
                    if on then
                        sfxIcon:SetVertexColor(0.86, 0.90, 0.96, 1)
                    else
                        sfxIcon:SetVertexColor(PAL.TEXT_MUTED[1], PAL.TEXT_MUTED[2], PAL.TEXT_MUTED[3], 0.85)
                    end
                end

                sfxSwitch = panel:ToggleSwitch(line1, {
                    width = 26, height = 15,
                    get   = function() return db[k .. "SoundEnabled"] ~= false end,
                    set   = function(v)
                        db[k .. "SoundEnabled"] = v and true or false
                        SyncSoundState()
                        RefreshMuteButton()
                        SyncPetCCAudio()
                    end,
                })
                sfxSwitch:SetPoint("RIGHT", ddS, "LEFT", -6, 0)
                sfxIcon:SetPoint("RIGHT", sfxSwitch, "LEFT", -5, 0)
                SyncSoundState()

                soundRefresh = function()
                    sfxSwitch:Refresh()
                    ddS:Refresh()
                    SyncSoundState()
                end
                soundWidgets[#soundWidgets + 1] = { refresh = soundRefresh }
                rightAnchor = sfxIcon
            end

            -- Y-offset EditBox + lock glyph when Single Alert Mode is ON + "Y:" label
            local yb = panel:FlatEditBox(line1, {
                width = 44, height = 22, maxLetters = 5, justify = "CENTER", whiteText = true,
            })
            yb:SetPoint("RIGHT", rightAnchor, "LEFT", -10, 0)

            local lockIcon = panel:KitIcon(line1, "lock", 11, "OVERLAY")
            lockIcon:SetPoint("RIGHT", yb, "LEFT", -3, 0)
            local lockCol = PAL.TEXT_LOCKED or PAL.TEXT_SECONDARY
            lockIcon:SetVertexColor(lockCol[1], lockCol[2], lockCol[3], 1)
            lockIcon:Hide()

            local yLbl = line1:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
            yLbl:SetPoint("RIGHT", yb, "LEFT", -17, 0)
            yLbl:SetText("Y:")
            yLbl:SetTextColor(PAL.TEXT_SECONDARY[1], PAL.TEXT_SECONDARY[2], PAL.TEXT_SECONDARY[3], 1)
            panel:Reface(yLbl, 10, "")

            -- Hover target covering locked Y: field + lock glyph so tooltip always fires while disabled
            local lockHit = CreateFrame("Frame", nil, line1)
            lockHit:SetPoint("TOPLEFT", lockIcon, "TOPLEFT", -2, 4)
            lockHit:SetPoint("BOTTOMRIGHT", yb, "BOTTOMRIGHT", 0, 0)
            lockHit:EnableMouse(true)
            lockHit:SetScript("OnEnter", function(s)
                GameTooltip:SetOwner(s, "ANCHOR_RIGHT")
                GameTooltip:SetText(L["Vertical Position"], 1, 1, 1)
                GameTooltip:AddLine(L["Locked while Single Alert Mode is enabled"], 1, 0.72, 0.30, true)
                GameTooltip:Show()
            end)
            lockHit:SetScript("OnLeave", function() GameTooltip:Hide() end)
            lockHit:Hide()

            offsetRows[#offsetRows + 1] = { box = yb, lockIcon = lockIcon, lockHit = lockHit }

            local function ShowSavedOffset(s)
                local savedY = db.alertOffsets and db.alertOffsets[k]
                s:SetText(tostring(savedY or alert.yOffset or 0))
                s:SetCursorPosition(0)
            end
            ShowSavedOffset(yb)

            yb:HookScript("OnEnter", function(s)
                GameTooltip:SetOwner(s, "ANCHOR_RIGHT")
                GameTooltip:SetText(L["Vertical Position"], 1, 1, 1)
                GameTooltip:AddLine(L["Height of this alert above or below the frame anchor. Blank restores the default."], nil, nil, nil, true)
                GameTooltip:Show()
            end)
            yb:HookScript("OnLeave", function() GameTooltip:Hide() end)
            yb:SetScript("OnEnterPressed", function(s) s:ClearFocus() end)
            yb:SetScript("OnEscapePressed", function(s) ShowSavedOffset(s); s:ClearFocus() end)
            yb:SetScript("OnEditFocusLost", function(s)
                local n = ClampAlertOffset(s:GetText())
                if n == nil or n == (alert.yOffset or 0) then
                    if db.alertOffsets then db.alertOffsets[k] = nil end
                else
                    db.alertOffsets = db.alertOffsets or {}
                    db.alertOffsets[k] = n
                end
                ShowSavedOffset(s)
                ApplyDisplaySettings()
            end)

            -- Line 2: Editable Text: input rendered in this alert's own HUD color (D1)
            local line2 = CreateFrame("Frame", nil, card)
            line2:SetHeight(22)
            line2:SetPoint("TOPLEFT", line1, "BOTTOMLEFT", 46, -3)
            line2:SetPoint("TOPRIGHT", line1, "BOTTOMRIGHT", 0, -3)

            local txtLbl = line2:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
            txtLbl:SetPoint("LEFT", line2, "LEFT", 0, 0)
            txtLbl:SetText(L["Text:"])
            txtLbl:SetTextColor(PAL.TEXT_SECONDARY[1], PAL.TEXT_SECONDARY[2], PAL.TEXT_SECONDARY[3], 1)
            panel:Reface(txtLbl, 10, "")

            local resetBtn = panel:FlatButton(line2, {
                text = L["Reset"], width = 54, height = 20, fontSize = 10,
            })
            resetBtn:SetPoint("RIGHT", line2, "RIGHT", 0, 0)
            resetBtn:Hide()

            local initCol = GetAlertColor()
            eb = panel:FlatEditBox(line2, {
                height    = 20,
                maxLetters = 80,
                textColor = { initCol.r, initCol.g, initCol.b },
            })
            eb:SetPoint("LEFT", txtLbl, "RIGHT", 6, 0)
            eb:SetPoint("RIGHT", line2, "RIGHT", 0, 0)

            local function SyncResetButton()
                local saved = db[k .. "AlertText"]
                local hasCustom = (saved ~= nil and saved ~= "")
                resetBtn:SetShown(hasCustom)
                eb:ClearAllPoints()
                eb:SetPoint("LEFT", txtLbl, "RIGHT", 6, 0)
                if hasCustom then
                    eb:SetPoint("RIGHT", resetBtn, "LEFT", -6, 0)
                else
                    eb:SetPoint("RIGHT", line2, "RIGHT", 0, 0)
                end
            end

            local function RefreshTextBox()
                local saved = db[k .. "AlertText"]
                local curCol = GetAlertColor()
                colorBar:SetColorTexture(curCol.r, curCol.g, curCol.b, 1)
                eb:SetTextColorOverride(curCol.r, curCol.g, curCol.b)
                eb:SetText((saved and saved ~= "") and saved or L[alert.text])
                eb:SetCursorPosition(0)
                SyncResetButton()
            end
            RefreshTextBox()

            resetBtn:SetScript("OnClick", function()
                db[k .. "AlertText"] = nil
                RefreshTextBox()
                ApplyDisplaySettings()
                UpdatePreview()
            end)

            eb:SetScript("OnEnterPressed", function(s) s:ClearFocus() end)
            eb:SetScript("OnEscapePressed", function(s) RefreshTextBox(); s:ClearFocus() end)
            eb:SetScript("OnEditFocusLost", function(s)
                local t = s:GetText()
                if t == "" or t == L[alert.text] then
                    db[k .. "AlertText"] = nil
                    s:SetText(L[alert.text])
                else
                    db[k .. "AlertText"] = t
                end
                s:SetCursorPosition(0)
                SyncResetButton()
                ApplyDisplaySettings()
                UpdatePreview()
            end)

            UpdateCardVisualState()

            alertCards[#alertCards + 1] = {
                card         = card,
                line2        = line2,
                alert        = alert,
                editBox      = eb,
                offsetBox    = yb,
                resetBtn     = resetBtn,
                ccBadge      = ccBadge,
                paintPreview = PaintRowPreview,
                refresh = function()
                    enSwitch:Refresh()
                    if swatch then swatch:Refresh() end
                    ShowSavedOffset(yb)
                    RefreshTextBox()
                    if soundRefresh then soundRefresh() end
                    UpdateCardVisualState()
                    PaintRowPreview()
                end,
            }
        end

        ReflowCards = function()
            local y = 0
            local cardH = compactMode and 33 or 58
            local rowGap = 4
            firstVisibleAlertKey = nil
            for _, entry in ipairs(alertCards) do
                local match = true
                if filterText ~= "" then
                    local lblLow = (L[entry.alert.label] or ""):lower()
                    local txtLow = (entry.editBox:GetText() or ""):lower()
                    match = (lblLow:find(filterText, 1, true) ~= nil)
                        or (txtLow:find(filterText, 1, true) ~= nil)
                end
                if match then
                    if not firstVisibleAlertKey then
                        firstVisibleAlertKey = entry.alert.key
                    end
                    entry.card:SetHeight(cardH)
                    entry.line2:SetShown(not compactMode)
                    entry.card:ClearAllPoints()
                    entry.card:SetPoint("TOPLEFT", listHost, "TOPLEFT", 0, -y)
                    entry.card:SetPoint("TOPRIGHT", listHost, "TOPRIGHT", 0, -y)
                    if entry.card._plateFill then
                        entry.card._plateFill:SetColorTexture(PAL.BG_RAISED[1], PAL.BG_RAISED[2], PAL.BG_RAISED[3], PAL.BG_RAISED[4])
                    end
                    entry.card:Show()
                    y = y + cardH + rowGap
                else
                    entry.card:Hide()
                end
            end
            local listH = math_max(33, y > 0 and (y - rowGap) or 33)
            listHost:SetHeight(listH)
            local cardTotalH = alertsCard:FitHeight(24 + 6 + listH)
            local totalH = topOffset + bannerOffset + cardTotalH + 8
            root:SetHeight(totalH)
            alertsT.scroll:SetContentHeight(totalH, true)
            RefreshPreviewRowSelection()
        end

        RefreshOffsetBoxes()
        RefreshMuteButton()
        RefreshStatusBanner()

        local group = {
            root                = root,
            healSlider          = healSlider,
            feedSeg             = feedSeg,
            statusBanner        = statusBanner,
            alertCards          = alertCards,
            refreshOffsetBoxes  = RefreshOffsetBoxes,
            refreshMuteButton   = RefreshMuteButton,
            refreshStatusBanner = RefreshStatusBanner,
            reflow              = ReflowCards,
        }
        dynamicByModule[mod] = group
        return group
    end

    local function Rebuild()
        local mod = NPA.activeModule
        if not IsFullyImplemented() or not mod or not mod.alerts then
            if visibleDynamic then visibleDynamic.root:Hide() end
            visibleDynamic = nil
            refreshActiveOffsetBoxes = nil
            panel:SetTabBadge(1, nil)
            ShowGate()
            panel:RefreshTheme()
            return
        end
        HideGate()

        panel:SetSpecBadge(mod.specName or "")
        panel:SetTabBadge(1, #mod.alerts)

        if swQuickEnable then swQuickEnable:Refresh() end
        if syncSingleToggles then syncSingleToggles() end
        if swQuickTown then swQuickTown:Refresh() end
        fontDD:Refresh()
        fsSlider:Refresh()
        segOutline:Refresh()
        segFlash:Refresh()
        langDD:Refresh()
        swVoice:Refresh()
        chanDD:Refresh()
        panel:RefreshButtons()

        local group = dynamicByModule[mod] or BuildDynamic(mod)
        if visibleDynamic ~= group then
            if visibleDynamic then visibleDynamic.root:Hide() end
            previewAlertKey = nil
            group.root:Show()
            visibleDynamic = group
        end
        NPA.activeAlertGroup = group
        refreshActiveOffsetBoxes = group.refreshOffsetBoxes
        if group.healSlider then group.healSlider:Refresh() end
        if group.feedSeg then group.feedSeg:Refresh() end
        for _, entry in ipairs(group.alertCards) do
            entry.refresh()
        end
        group.refreshOffsetBoxes()
        group.refreshMuteButton()
        if group.refreshStatusBanner then group.refreshStatusBanner() else group.reflow() end
        UpdatePreview()
        panel:RefreshTheme()
    end

    panel.onShow = Rebuild

    -- ============================================================
    -- Footer Action Bar (Restore Defaults right-aligned, quiet tertiary)
    -- ============================================================
    panel:SetButtons({
        { text = L["Test"], variant = "primary",
          getText = function() return coreState.testMode and L["Stop Test"] or L["Test"] end,
          onClick = function() NPA:ToggleTest() end },
        { text = L["Unlock Frame"],
          getText = function() return coreState.unlocked and L["Lock Frame"] or L["Unlock Frame"] end,
          onClick = function() SetLockState(not coreState.unlocked) end },
        { text = L["Center Position"], onClick = function()
            db.x, db.y = CORE_DEFAULTS.x, CORE_DEFAULTS.y
            db.point, db.relativePoint, db.relativeTo = CORE_DEFAULTS.point, CORE_DEFAULTS.relativePoint, CORE_DEFAULTS.relativeTo
            ApplyDisplaySettings(); UpdatePreview(); Msg(L["Position centered."])
        end },
        { text = L["Restore Defaults"], variant = "danger", align = "right", onClick = function()
            ShowConfirm(L["Restore all settings to defaults?"], function()
                NPA:RestoreDefaults()
                if panel.root:IsShown() then Rebuild() end
                Msg(L["Defaults restored."])
            end)
        end },
    })
    NPA.testBtn = panel.buttons[1]
    NPA.lockBtn = panel.buttons[2]
    NPA.RefreshOptions = function()
        if panel.root:IsShown() then Rebuild() end
    end
end

-- ============================================================
-- PLAYER_LOGIN
-- ============================================================
local function WriteDiagnosticSnapshot(diag)
    local mod = NPA.activeModule
    diag:Log("snap", "spec=%s id=%s", tostring(NPA.activeModuleKey or "none"),
        tostring(mod and mod.specID or 0))
    if not mod or not mod.alerts then return end

    local rows = NPA.display and NPA.display.alertRows or {}
    local current = coreState.currentMessage
    for index, alert in ipairs(mod.alerts) do
        local row = rows[index]
        local shown = row and row.textFS and row.textFS:IsShown() or false
        local active = type(current) == "number" and current == index
        diag:Log("snap", "%s shown=%s active=%s available=%s known=%s armed=%s readyIn=%s duration=%s mode=%s charges=%s/%s",
            alert.key,
            tostring(shown),
            tostring(active),
            tostring(NPA.db and NPA.db[alert.key .. "Enabled"] ~= false),
            tostring(current ~= "TEST"),
            "false", "-", "-", "rule", "-", "-")
    end
end

function NPA:OnLogin()
    if not self.db or identityUnresolved then self:InitDatabase() end
    activeClass = GetActiveClass()

    -- Published on NPA so spec modules can log through the same source tag.
    if NemDiagnostics then
        NPADiag  = NemDiagnostics:RegisterSource("NemPetAlerts", NPA_VERSION, "npa")
        NPA.Diag = NPADiag
        if NemDiagnostics.RegisterAlertSnapshotProvider then
            NemDiagnostics:RegisterAlertSnapshotProvider("NemPetAlerts", WriteDiagnosticSnapshot)
        end
    end

    local loc = self.db.localeOverride
    if not loc or loc == "auto" then loc = GetLocale() end
    L:ApplyLocale(loc)

    CreateDisplay()
    self:BuildOptionsPanel()
    self:InitCommands()

    local key, mod = FindActiveModule()
    if key and mod then
        ActivateModule(key, mod)
    end
    ApplyDisplaySettings()
end

-- ============================================================
-- Event Handler
-- ============================================================
local function CallModuleEvent(mod, db, event, ...)
    if not mod or not mod.OnEvent then return true, false end
    local eventStarted = perf.enabled and PerfNow() or nil
    local labels = mod._onEventLabels
    if not labels then
        labels = {}
        mod._onEventLabels = labels
    end
    local errLabel = labels[event]
    if not errLabel then
        errLabel = "OnEvent:" .. (mod.specName or "?") .. ":" .. tostring(event)
        labels[event] = errLabel
    end
    local ok, handled = SafeResult(errLabel, mod.OnEvent, mod, db, event, ...)
    if not ok then
        -- The callback did not establish a falling edge. Hide unproven advice
        -- without donating its successfully announced semantic episode.
        NPA.unknownChecks.all = true
        coreState.cueEvidenceInvalid = true
        pendingCue = nil
        NPA.CancelDeferred("cue")
    end
    if eventStarted then
        RecordPerf("MODULE EVENTS", PerfNow() - eventStarted, "events")
    end
    return ok, handled
end

-- Retire audio authority synchronously, before a coalesced evaluator can run.
-- Keep accepted episode history: invalidation is not a proven falling edge.
local function InvalidateEventCue(event, unit, _, spellID)
    if event:sub(1, 5) == "UNIT_" then
        -- Health is presentation-only and silent; it never invalidates ordinary voice cues.
        if event == "UNIT_HEALTH" or event == "UNIT_MAXHEALTH" then return end
        -- Unknown identity cannot validate the old observation.
        if IsAccessible(unit) then
            if event == "UNIT_PET" then
                if unit ~= "player" then return end
            elseif event == "UNIT_TARGET" then
                if unit ~= "pet" then return end
            elseif unit ~= "player" and unit ~= "pet" then
                return
            elseif event == "UNIT_SPELLCAST_SUCCEEDED" then
                if IsAccessible(spellID) and type(spellID) == "number" then
                    if spellID ~= 209997 and spellID ~= 210000 and spellID ~= 108503 and spellID ~= 18788 then
                        return
                    end
                elseif unit == "pet" then
                    local intent = pendingCue
                    local mod = NPA.activeModule
                    local alert = intent and mod and mod.alerts and mod.alerts[intent.index]
                    if not alert or alert.legacyKey ~= "fakeDeath" then return end
                end
            end
        end
    elseif event == "SPELL_UPDATE_COOLDOWN" then
        local intent = pendingCue
        local mod = NPA.activeModule
        local alert = intent and mod and mod.alerts and mod.alerts[intent.index]
        if not alert or alert.legacyKey ~= "noPet" then return end
    elseif event == "PLAYER_SPECIALIZATION_CHANGED" then
        if not IsAccessible(unit) or unit ~= "player" then return end
    end
    coreState.cueEvidenceInvalid = true
    pendingCue = nil
    NPA.CancelDeferred("cue")
end

NPA:SetScript("OnEvent", function(self, event, ...)
    if event == "ADDON_LOADED" then
        local addonName = ...
        if addonName == ADDON_NAME then
            self:InitDatabase()
        end
        return
    end
    -- This closed observation channel cannot revoke independently proven
    -- pending advice when its event is deliberately ignored.
    if event == "UNIT_AURA" and NPA.ReadBoolean(InCombatLockdown) ~= false then return end
    InvalidateEventCue(event, ...)
    if event == "PLAYER_DEAD" or event == "PLAYER_LOGOUT" then
        if event == "PLAYER_DEAD" then coreState.playerDead = true else coreState.loggedOut = true end
        StopTestMode()
    elseif event == "PLAYER_ALIVE" or event == "PLAYER_UNGHOST"
        or event == "PLAYER_ENTERING_WORLD" or event == "PLAYER_LOGIN"
        or (event == "UNIT_FLAGS" and IsAccessible((...)) and (...) == "player") then
        -- A provisional/unknown resurrection can recover on later readable
        -- player life flags; an audio/preview timer never reconciles this latch.
        if NPA.ReadBoolean(UnitIsDeadOrGhost, "player") == false then coreState.playerDead = false end
        if event == "PLAYER_ENTERING_WORLD" or event == "PLAYER_LOGIN" then coreState.loggedOut = false end
    end
    if event == "PLAYER_REGEN_DISABLED" then
        if coreState.testMode or coreState.testTicker then StopTestMode(); SetDisplaySlot(nil, false, true) end
    end

    if event == "PLAYER_LOGIN" then
        self:OnLogin()
        return
    end

    local mod = self.activeModule
    local db  = self.db

    if event == "PLAYER_SPECIALIZATION_CHANGED" or event == "ACTIVE_PLAYER_SPECIALIZATION_CHANGED" then
        local unit = ...
        if event == "PLAYER_SPECIALIZATION_CHANGED" and (not IsAccessible(unit) or unit ~= "player") then return end
        StartLiveSpecRefresh(true)
        return
    end

    if not db or not db.enabled then Evaluate(); return end

    if event == "PLAYER_DEAD" or event == "PLAYER_LOGOUT" then
        coreState.liveAlerts = false
        coreState.petSettleUntil = 0
        coreState.lastFullEvaluateTime = 0
        NPA.CancelDeferred()
        NPA.ResetNotAttackingState()
        NPA.ResetCheckState()
        ResetCueEdges()
        _voiceStopCurrent()
        if mod and mod.ClearAllState then SafeCall("ClearAllState", mod.ClearAllState, mod) end
        SetDisplaySlot(nil, false, true)
        if NPA.PetCC and SafeCall("PetCC", NPA.PetCC.Sync) then NPA._errors.PetCC = nil end
        return
    end

    if event == "PLAYER_TALENT_UPDATE"
    or event == "TRAIT_CONFIG_UPDATED" then
        local newKey, newMod = FindActiveModule()
        -- Talent and trait events fire while the tree is still rebuilding and can
        -- briefly report no spec at all. Only an explicit spec change is trusted to
        -- mean the spec really became unsupported; otherwise the active module is kept,
        -- because tearing it down and rebuilding it blanks the display for a frame.
        if newKey ~= self.activeModuleKey and newKey then
            DiagLog("spec", "%s: module %s -> %s", tostring(event),
                tostring(self.activeModuleKey), tostring(newKey))
            if newKey and newMod then
                ActivateModule(newKey, newMod)
            else
                DeactivateCurrentModule()
                if self.display then
                    SetDisplaySlot(nil, false, true)
                end
                if self.RefreshOptions then self.RefreshOptions(true) end
            end
        else
            local eventOk = CallModuleEvent(mod, db, event, ...)
            if not eventOk and self.display then
                SetDisplaySlot(nil, false, true)
            end
        end
        ScheduleEvaluate()
        return
    end

    if event == "PLAYER_REGEN_ENABLED" and (specIDDegraded or not self.activeModule) then
        StartLiveSpecRefresh(false)
    elseif event == "SPELLS_CHANGED" or event == "PLAYER_ENTERING_WORLD" then
        StartLiveSpecRefresh(false)
    end

    mod = self.activeModule
    db = self.db
    if not mod then return end
    if not db or not db.enabled then Evaluate(); return end

    if event == "PLAYER_ENTERING_WORLD" then
        ApplyDisplaySettings()
        hot.StartPetSettleWindow()
        local eventOk = CallModuleEvent(mod, db, event, ...)
        if not eventOk then SetDisplaySlot(nil, false, true) end
        ScheduleEvaluate()
        return
    end

    if event == "PLAYER_MOUNT_DISPLAY_CHANGED" then
        if NPA.ReadBoolean(IsMounted) == false then
            hot.StartPetSettleWindow()
        end
    elseif event == "UNIT_EXITED_VEHICLE" then
        local unit = ...
        if IsAccessible(unit) and unit == "player" then
            hot.StartPetSettleWindow()
        end
    end

    local eventOk, handled = CallModuleEvent(mod, db, event, ...)
    if not eventOk then
        SetDisplaySlot(nil, false, true)
    end
    if not handled then
        ScheduleEvaluate()
    end
end)

-- ============================================================
-- Core Event Registration
-- ============================================================
NPA:RegisterEvent("ADDON_LOADED")
NPA:RegisterEvent("PLAYER_LOGIN")
NPA:RegisterEvent("PLAYER_ENTERING_WORLD")
NPA:RegisterUnitEvent("PLAYER_SPECIALIZATION_CHANGED", "player")
NPA:RegisterEvent("ACTIVE_PLAYER_SPECIALIZATION_CHANGED")
NPA:RegisterEvent("PLAYER_TALENT_UPDATE")
NPA:RegisterEvent("TRAIT_CONFIG_UPDATED")
NPA:RegisterEvent("PLAYER_UPDATE_RESTING")
NPA:RegisterEvent("PLAYER_REGEN_DISABLED")
NPA:RegisterEvent("PLAYER_REGEN_ENABLED")
NPA:RegisterEvent("SPELLS_CHANGED")
NPA:RegisterEvent("PLAYER_DEAD")
NPA:RegisterEvent("PLAYER_LOGOUT")
NPA:RegisterEvent("PLAYER_ALIVE")
NPA:RegisterEvent("PLAYER_UNGHOST")
NPA:RegisterEvent("PLAYER_CAN_GLIDE_CHANGED")
NPA:RegisterEvent("PLAYER_IS_GLIDING_CHANGED")
NPA:RegisterEvent("PET_ATTACK_START")
NPA:RegisterEvent("PET_ATTACK_STOP")
NPA:RegisterEvent("PLAYER_TARGET_CHANGED")
NPA:RegisterUnitEvent("UNIT_TARGET", "pet")

-- Lightweight target-flags listener: WoW RegisterUnitEvent accepts at most two units per frame,
-- so UNIT_FLAGS("target") stays separate from NPA's ("player", "pet") filter and schedules
-- Evaluate when PetNotAttacking grace/alert is active or a hostile target enters combat.
local targetFlagsFrame = CreateFrame("Frame")
targetFlagsFrame:SetScript("OnEvent", function(_, event, unit)
    if event ~= "UNIT_FLAGS" or not IsAccessible(unit) or unit ~= "target" then return end
    local mod = NPA.activeModule
    if not mod or not NPA.db or not NPA.db.enabled then return end
    local nas = NPA.notAttackingState
    local activeIdx = coreState.currentMessage
    local activeAlert = type(activeIdx) == "number" and mod.alerts and mod.alerts[activeIdx]
    local isNotAttacking = activeAlert and activeAlert.legacyKey == "petNotAttacking"
    if (nas and nas.petNotAttackingStartTime ~= nil) or isNotAttacking then
        if isNotAttacking and pendingCue then
            coreState.cueEvidenceInvalid = true
            pendingCue = nil
            NPA.CancelDeferred("cue")
        end
        ScheduleEvaluate()
    elseif mod._notAttackingEnabledKey and NPA.db[mod._notAttackingEnabledKey] ~= false
        and NPA.ReadBoolean(InCombatLockdown) == true
        and NPA.PetAlive() == true
        and NPA.ReadBoolean(UnitExists, "pettarget") == false
        and HasLivingHostileTarget() == true then
        ScheduleEvaluate()
    end
end)
targetFlagsFrame:RegisterUnitEvent("UNIT_FLAGS", "target")
NPA.targetFlagsFrame = targetFlagsFrame
