local _, ns = ...
local NPA = ns.NPA
local core = ns.Core
local coreState = core.state
local L = ns.L
local Media = ns.Media
local Voice = ns.Voice
local Profiles = ns.Profiles
local Display = ns.Display

local pairs, ipairs = pairs, ipairs
local math_floor, math_max = math.floor, math.max
local string_format = string.format
local CreateFrame = CreateFrame

local LSM                 = core.LSM
local NPA_VERSION         = core.VERSION
local NPA_MEDIA           = core.MEDIA
local IsAccessible        = core.IsAccessible
local SafeFiniteNumber    = core.SafeFiniteNumber
local SafeCall            = core.SafeCall
local SafeResult          = core.SafeResult
local Client              = ns.Client
local GetClassTheme       = core.GetClassTheme
local IsFullyImplemented  = core.IsFullyImplemented
local ShowConfirm         = core.ShowConfirm
local Msg                 = core.Msg
local Evaluate            = core.Evaluate
local SetLockState        = core.SetLockState
local VOICE_PRIO_LOW      = core.VOICE_PRIO_LOW
local VOICE_PRIO_NORMAL   = core.VOICE_PRIO_NORMAL
local VOICE_PRIO_HIGH     = core.VOICE_PRIO_HIGH
local VOICE_PRIO_CRITICAL = core.VOICE_PRIO_CRITICAL

local BUNDLED_FONTS       = Media.BUNDLED_FONTS
local DEFAULT_FONT_NAME   = Media.DEFAULT_FONT_NAME
local EXCLUDED_LSM_FONTS  = Media.EXCLUDED_LSM_FONTS
local ResolveUIFont       = Media.ResolveUIFont
local GetCurrentFontPath  = Media.GetCurrentFontPath
local GetFontFlags        = Media.GetFontFlags

local SOUND_NAMES               = Voice.SOUND_NAMES
local GetActiveClassVoicePrefix = Voice.GetActiveClassVoicePrefix
local GetSoundPath              = Voice.GetSoundPath
local IsTTSSound                = Voice.IsTTSSound
local ClassAwareSoundName       = Voice.ClassAwareSoundName
local StopCurrentVoice          = Voice.StopCurrent

local CORE_DEFAULTS = Profiles.CORE_DEFAULTS

local ClearHealthPresentation = Display.ClearHealthPresentation
local ApplyFlashStyle         = Display.ApplyFlashStyle
local ApplyDisplaySettings    = Display.ApplyDisplaySettings
local SetDisplaySlot          = Display.SetDisplaySlot
local ClampAlertOffset        = NPA.ClampAlertOffset

-- ============================================================
-- Options Panel (NemFramework)
-- ============================================================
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
    ns.ui = ns.ui or {}
    NPA.uiPanel      = panel
    NPA.optionsPanel = panel.root
    ns.ui.uiPanel      = panel
    ns.ui.optionsPanel = panel.root
    panel:Register()
    ns.ui.optionsCategoryID = panel.categoryID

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
        local focusLabel = focusedAlert and L[focusedAlert.label] or nil
        local hasFocus = type(focusLabel) == "string" and focusLabel ~= ""
        local summaryText = hasFocus
            and string_format("%s · %dpx · %s · %s",
                db.fontName or DEFAULT_FONT_NAME,
                db.fontSize or 25, OutlineDisplayText(), FlashDisplayText())
            or string_format("%s · %s · %dpx · %s · %s",
                L["Live HUD"], db.fontName or DEFAULT_FONT_NAME,
                db.fontSize or 25, OutlineDisplayText(), FlashDisplayText())
        preview:Update({
            fontPath   = GetCurrentFontPath(),
            fontSize   = db.fontSize or 25,
            fontFlags  = GetFontFlags(),
            flash      = db.flash and true or false,
            flashStyle = db.flashStyle or "pulse",
            unlocked   = coreState.unlocked and true or false,
            focusLabel = hasFocus and focusLabel or "",
            focusedRow = focusedAlert and focusedAlert.key or nil,
            summary    = summaryText,
            anchorText = string_format("%s (%d, %s%d)",
                db.point or "CENTER", db.x or 0, yVal >= 0 and "+" or "", yVal),
            lines      = previewLines,
        })
    end
    ns.ui.RefreshPreview = UpdatePreview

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
            StopCurrentVoice()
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
        label = L["Disable in Town / Rest Areas"],
        get   = function() return db.disableInTown ~= false end,
        set   = function(v)
            db.disableInTown = v and true or false
            Evaluate()
            if ns.ui.activeAlertGroup and ns.ui.activeAlertGroup.refreshStatusBanner then
                ns.ui.activeAlertGroup.refreshStatusBanner()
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
    ns.ui.fontDropdown = fontDD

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
    ns.ui.chanDropdown = chanDD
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
    ns.ui.prioCard = prioCard
    ns.ui.prioTierCols = tierCols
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
    ns.ui.BuildSoundItems = BuildSoundItems

    -- ============================================================
    -- Unsupported-Spec Gate (SW3 shared NemFramework gate card)
    -- ============================================================
    local gateCtrl = panel:CreateUnsupportedGate({
        title     = L["Spec Not Supported"],
        reason    = L["Only Pet Specs Supported"],
        getReason = function()
            local flavor = NPA.Flavor
            if flavor and flavor.getUnsupportedGate then
                return flavor.getUnsupportedGate(L)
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
        if mod.GetStatusBanner then
            local ok, info = SafeResult("StatusBanner:" .. (mod.specName or "?"), mod.GetStatusBanner, mod, db, L)
            if ok and info then return info end
        end
        if db.disableInTown ~= false and Client.IsResting() == true then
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
        local healSlider
        local extraThresholdWidgets = {}
        local extraThresholdFields = {}
        local hasHeal = (mod.hasHealPet or mod.healPetAlertIndex) and true or false
        local extraControls = (mod.GetThresholdControls and mod:GetThresholdControls(L)) or mod.thresholdControls
        local extraCount = (type(extraControls) == "table") and #extraControls or 0
        if hasHeal or extraCount > 0 then
            -- R4-5 + G1: Clean SPEC THRESHOLD card folding Heal Pet and declarative spec thresholds
            local threshBar = panel:Card(root, {
                title     = L["Spec Threshold"],
                padTop    = 8,
                padBottom = 10,
            })
            threshBar:SetPoint("TOPLEFT", root, "TOPLEFT", 0, 0)
            threshBar:SetPoint("TOPRIGHT", root, "TOPRIGHT", 0, 0)
            local thb = threshBar.body
            local rowY = 0
            local rowCount = 0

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
                rowCount = rowCount + 1
            end

            for i = 1, extraCount do
                local ctrl = extraControls[i]
                if ctrl and ctrl.kind == "segmented" then
                    local cLbl = thb:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
                    cLbl:SetPoint("TOPLEFT", thb, "TOPLEFT", 0, rowY - 4)
                    panel:Reface(cLbl, 12, "")
                    cLbl:SetText(ctrl.label)
                    cLbl:SetTextColor(1, 1, 1, 1)

                    local key, defaultVal = ctrl.key, ctrl.default
                    local seg = panel:SegmentedControl(thb, {
                        width = 240, height = 24,
                        items = ctrl.items,
                        get = function() return db[key] or defaultVal end,
                        set = function(v)
                            db[key] = v
                            Evaluate()
                        end,
                    })
                    seg:SetPoint("TOPRIGHT", thb, "TOPRIGHT", 0, rowY)
                    extraThresholdWidgets[#extraThresholdWidgets + 1] = seg
                    if ctrl.field then extraThresholdFields[ctrl.field] = seg end
                    rowY = rowY - 32
                    rowCount = rowCount + 1
                end
            end

            local bodyH = (rowCount > 1) and (24 + (rowCount - 1) * 32) or 24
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
            local silentTag
            if alert.noSound or not alert.defaultSound then
                silentTag = CreateFrame("Frame", nil, line1,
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
                if alert.legacyKey == "petInCC" and NPA.PetCC
                    and NPA.PetCC.IsLabelOnly and NPA.PetCC.IsLabelOnly() then
                    silentTag:EnableMouse(true)
                    silentTag:SetScript("OnEnter", function(s)
                        GameTooltip:SetOwner(s, "ANCHOR_RIGHT")
                        GameTooltip:SetText(L[alert.label], 1, 1, 1)
                        GameTooltip:AddLine(
                            L["Visual label only on WoW Forever until Forever crowd-control spell lists are verified."],
                            0.78, 0.84, 0.92, true)
                        GameTooltip:Show()
                    end)
                    silentTag:SetScript("OnLeave", function() GameTooltip:Hide() end)
                end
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
                silentTag    = silentTag,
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
            root                  = root,
            healSlider            = healSlider,
            extraThresholdWidgets = extraThresholdWidgets,
            statusBanner          = statusBanner,
            alertCards            = alertCards,
            refreshOffsetBoxes    = RefreshOffsetBoxes,
            refreshMuteButton     = RefreshMuteButton,
            refreshStatusBanner   = RefreshStatusBanner,
            reflow                = ReflowCards,
        }
        for fieldName, widget in pairs(extraThresholdFields) do
            group[fieldName] = widget
        end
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
        ns.ui.activeAlertGroup = group
        refreshActiveOffsetBoxes = group.refreshOffsetBoxes
        if group.healSlider then group.healSlider:Refresh() end
        for _, widget in ipairs(group.extraThresholdWidgets or {}) do
            widget:Refresh()
        end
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
    ns.ui.testBtn = panel.buttons[1]
    ns.ui.lockBtn = panel.buttons[2]
    NPA.RefreshOptions = function()
        if panel.root:IsShown() then Rebuild() end
    end
end

ns.Options = {}
