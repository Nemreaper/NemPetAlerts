local _, ns = ...
local NPA = ns.NPA
local core = ns.Core
local coreState = core.state
local Guard = ns.Guard
local L = ns.L
local Media = ns.Media
local Voice = ns.Voice

local pairs, ipairs = pairs, ipairs
local math_floor = math.floor
local CopyTable = CopyTable
local SafeCall = core.SafeCall
local GetActiveClass = core.GetActiveClass
local PROFILE_ALERT_SUFFIXES = core.PROFILE_ALERT_SUFFIXES

local DEFAULT_FONT_NAME  = Media.DEFAULT_FONT_NAME
local REMOVED_FONTS      = Media.REMOVED_FONTS
local FONT_NAME_RENAMES  = Media.FONT_NAME_RENAMES
local SOUND_NAME_RENAMES = Voice.SOUND_NAME_RENAMES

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
-- Profile Schema, Sanitization & Repair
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
    local schema, alertKeys, legacyFields, legacyDestinations, validators = {}, {}, {}, {}, {}
    for key, value in pairs(CORE_DEFAULTS) do schema[key] = type(value) end
    for _, mod in pairs(NPA.specModules) do
        for key, value in pairs(mod.defaults or {}) do schema[key] = type(value) end
        for key, fn in pairs(mod.scalarValidators or {}) do
            if type(fn) == "function" then validators[key] = fn end
        end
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
    return schema, alertKeys, legacyFields, legacyDestinations, validators
end

local function GetProfileSchema()
    if not profileSchemaCache then
        local schema, alertKeys, legacyFields, legacyDestinations, validators = BuildProfileSchema()
        profileSchemaCache = {
            schema = schema, alertKeys = alertKeys,
            legacyFields = legacyFields, legacyDestinations = legacyDestinations,
            validators = validators,
        }
    end
    return profileSchemaCache.schema, profileSchemaCache.alertKeys,
        profileSchemaCache.legacyFields, profileSchemaCache.legacyDestinations,
        profileSchemaCache.validators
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
    local schema, alertKeys, legacyFields, legacyDestinations, validators = GetProfileSchema()
    local clean, legacyValues, fieldCount, orphanCount = {}, {}, 0, 0

    local function SanitizeScalar(key, value, expected)
        if type(value) ~= expected then return false end
        if expected == "number" then
            if not IsFiniteProfileNumber(value) then return false end
            if key == "fontSize" and (value < 1 or value > 100 or value ~= math_floor(value)) then return false end
            if key == "healPetThreshold" and (value < 1 or value > 99) then return false end
            if key == "ver" and (value < 0 or value > CORE_DEFAULTS.ver or value ~= math_floor(value)) then return false end
            local specValidator = validators[key]
            if specValidator and specValidator(value) ~= true then return false end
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

-- ============================================================
-- Init: Database & Migrations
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
    if not Guard.IsAccessible(v) or type(v) ~= "string" then return nil end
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
    return Guard.ReadBool(fn)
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
    Voice.StopCurrent()
    coreState.testMode = false
    if coreState.testTicker then coreState.testTicker:Cancel(); coreState.testTicker = nil end
    if NPA.ResetNotAttackingState then NPA.ResetNotAttackingState() end
    if NPA.ResetHealthCurve then NPA.ResetHealthCurve() end
    ns.Display.ApplyFlashStyle()
    ns.Display.ApplyDisplaySettings()
    core.Evaluate()
end

ns.Profiles = {
    CORE_DEFAULTS         = CORE_DEFAULTS,
    ALERT_OFFSET_LIMIT    = ALERT_OFFSET_LIMIT,
    MergeDefaults         = MergeDefaults,
    IsFiniteProfileNumber = IsFiniteProfileNumber,
    IsKnownLocale         = IsKnownLocale,
    IsIdentityUnresolved  = function() return identityUnresolved end,
    InvalidateSchemaCache = function() profileSchemaCache = nil end,
}
