local ADDON_NAME, ns = ...
local NPA = ns.NPA
local core = ns.Core
local L = ns.L

local pairs, ipairs = pairs, ipairs
local LSM = core.LSM
local NPA_FONTS = core.FONTS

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

ns.Media = {
    BUNDLED_FONTS            = BUNDLED_FONTS,
    DEFAULT_FONT_NAME        = DEFAULT_FONT_NAME,
    ALERT_FALLBACK_FONT_NAME = ALERT_FALLBACK_FONT_NAME,
    UI_FONT_NAME             = UI_FONT_NAME,
    UI_FALLBACK_FONT_NAME    = UI_FALLBACK_FONT_NAME,
    REMOVED_FONTS            = REMOVED_FONTS,
    EXCLUDED_LSM_FONTS       = EXCLUDED_LSM_FONTS,
    FONT_NAME_RENAMES        = FONT_NAME_RENAMES,
    ResolveUIFont            = ResolveUIFont,
    GetCurrentFontPath       = GetCurrentFontPath,
    GetFontFlags             = GetFontFlags,
}
