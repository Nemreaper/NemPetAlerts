local _, ns = ...
local NPA = ns.NPA
local core = ns.Core
local coreState = core.state
local hot = core.hot
local L = ns.L

local ipairs = ipairs
local math_floor, math_max = math.floor, math.max
local CreateFrame = CreateFrame

local GetCurrentFontPath    = ns.Media.GetCurrentFontPath
local GetFontFlags          = ns.Media.GetFontFlags
local ResolveUIFont         = ns.Media.ResolveUIFont
local CORE_DEFAULTS         = ns.Profiles.CORE_DEFAULTS
local ALERT_OFFSET_LIMIT    = ns.Profiles.ALERT_OFFSET_LIMIT
local IsFiniteProfileNumber = ns.Profiles.IsFiniteProfileNumber
local MaybeFireDisplayCue   = ns.Voice.MaybeFireDisplayCue
local SafeCall              = core.SafeCall
local DiagLog               = core.DiagLog
local GetClassTheme         = core.GetClassTheme
local ResolveRelativeFrame  = core.ResolveRelativeFrame
local VOICE_PRIO_NORMAL     = core.VOICE_PRIO_NORMAL
local VOICE_PRIO_HIGH       = core.VOICE_PRIO_HIGH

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
        elseif rawStyle == "static" or rawStyle == "fade" or rawStyle == "pulse" then
            norm = rawStyle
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
    local mover = ns.ui and ns.ui.mover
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
        ns.ui = ns.ui or {}
        ns.ui.mover = UI.CreateMoverFrame(f, {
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
                if ns.ui and ns.ui.RefreshPreview then ns.ui.RefreshPreview() end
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
    if known ~= true or alpha == nil or not ns.Guard.HasSecretColorCap(alpha) then
        ClearHealthPresentation()
        return
    end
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

ns.Display = {
    ClearHealthPresentation  = ClearHealthPresentation,
    ApplyFlashStyle          = ApplyFlashStyle,
    UpdateMoverBounds        = UpdateMoverBounds,
    CreateDisplay            = CreateDisplay,
    HideRowFrame             = HideRowFrame,
    ShowRowFrame             = ShowRowFrame,
    BuildAlertRows           = BuildAlertRows,
    ApplyDisplaySettings     = ApplyDisplaySettings,
    SetDisplaySlot           = SetDisplaySlot,
    UpdateHealthPresentation = UpdateHealthPresentation,
}
