local _, ns = ...
local NPA = ns.NPA
local core = ns.Core
local coreState = core.state
local L = ns.L

local pairs, ipairs = pairs, ipairs
local math_max = math.max
local LSM = core.LSM
local NPA_ROOT = core.ROOT
local NPA_MEDIA = core.MEDIA
local VOICE_CLIP_DURATIONS = ns.VoiceDurations or {}
local IsAccessible = core.IsAccessible
local SafeFiniteNumber = core.SafeFiniteNumber
local SafeCall = core.SafeCall
local DiagLog = core.DiagLog
local issecretvalue = NPA.issecretvalue

local VOICE_PRIO_LOW      = core.VOICE_PRIO_LOW
local VOICE_PRIO_NORMAL   = core.VOICE_PRIO_NORMAL
local VOICE_PRIO_HIGH     = core.VOICE_PRIO_HIGH
local VOICE_PRIO_CRITICAL = core.VOICE_PRIO_CRITICAL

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

local CLASS_VOICE_PREFIX_COLON = {
    DEATHKNIGHT = "Death Knight:",
    HUNTER      = "Hunter:",
    MAGE        = "Mage:",
    WARLOCK     = "Warlock:",
}

local function GetActiveClassVoicePrefix()
    local mod = NPA.activeModule
    if not mod then return nil end
    return CLASS_VOICE_PREFIX[mod.class]
end

local function GetActiveClassVoicePrefixColon()
    local mod = NPA.activeModule
    if not mod then return nil end
    return CLASS_VOICE_PREFIX_COLON[mod.class]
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
    return type(name) == "string" and (name:find(":", 1, true) or 0) > 1
end
NPA.IsTTSSound = IsTTSSound

local function ClassAwareSoundName(alertKey, alert)
    local db = NPA.db
    local mod = NPA.activeModule
    if not alert and mod and mod.alertsByKey then
        alert = mod.alertsByKey[alertKey]
    end
    local soundNameKey = (alert and alert._soundNameKey) or (alertKey .. "SoundName")
    local stored = db and db[soundNameKey]
    if stored and not IsTTSSound(stored) then return stored end
    local prefixColon = GetActiveClassVoicePrefixColon()
    if stored and prefixColon and stored:find(prefixColon, 1, true) == 1 then
        return stored
    end
    if alert then return alert.defaultSound end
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
-- Sound Playback
-- ============================================================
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
    local Client = ns.Client
    local now = Client.GetTime()
    if now >= voice.expectedEnd then
        voice.handle = nil
        voice.priority = 0
        return "idle"
    end
    if not voice.handle or type(StopSound) ~= "function" then return "uninterruptible" end
    if voice.stopGeneration == voice.generation then return voice.stopStatus end
    local generation = voice.generation
    voice.stopGeneration, voice.stopStatus = generation, "uninterruptible"
    local ok, result = Client.StopSound(voice.handle)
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

    local ok, willPlay, handle = ns.Client.PlaySoundFile(path, (NPA.db and NPA.db.soundChannel) or "Master")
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
function NPA.ResolveAlertSound(alertKey, alert)
    local db = NPA.db
    if not db then return nil end
    local mod = NPA.activeModule
    if not alert and mod and mod.alertsByKey then
        alert = mod.alertsByKey[alertKey]
    end
    local soundEnabledKey = (alert and alert._soundEnabledKey) or (alertKey .. "SoundEnabled")
    if not db[soundEnabledKey] then return nil end
    if alert then
        if alert.noSound then return nil end
    elseif mod and mod.alerts then
        for _, a in ipairs(mod.alerts) do
            if a.key == alertKey and a.noSound then return nil end
        end
    end
    local soundName = ClassAwareSoundName(alertKey, alert)
    if IsTTSSound(soundName) and db.voiceEnabled == false then return nil end
    local path = GetSoundPath(soundName)
    if type(path) ~= "string" or path == "" then return nil end
    return path, db.soundChannel or "Master"
end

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

local function ClearPendingCue()
    pendingCue = nil
    NPA.CancelDeferred("cue")
end

local function HasPendingCue()
    return pendingCue ~= nil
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
                    local mod = NPA.activeModule
                    local spellMap = mod and mod.cueInvalidatingSpellIDs
                    if not (spellMap and spellMap[spellID]) then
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

ns.Voice = {
    SOUND_NAME_RENAMES        = SOUND_NAME_RENAMES,
    SOUND_NAMES               = SOUND_NAMES,
    VOICE_PEERS               = VOICE_PEERS,
    GetActiveClassVoicePrefix = GetActiveClassVoicePrefix,
    GetSoundPath              = GetSoundPath,
    IsTTSSound                = IsTTSSound,
    ClassAwareSoundName       = ClassAwareSoundName,
    StopCurrent               = _voiceStopCurrent,
    ResetCueEdges             = ResetCueEdges,
    MaybeFireDisplayCue       = MaybeFireDisplayCue,
    InvalidateEventCue        = InvalidateEventCue,
    ClearPendingCue           = ClearPendingCue,
    HasPendingCue             = HasPendingCue,
}
