# Nem: Pet Alerts — Changelog

---

## v12.1.29 — December 26, 2026

### Addon Icon & Pet Health Guard Hardening

- **Added miniature hex-only AddOn List icon.** Wired `Media/addon-icon.tga` as the `## IconTexture` in both Retail and WoW Forever `.toc` files while keeping existing logo assets intact.
- **Added Patch 12.2 `SecretCapability.Color` forward-compatibility hardening.** Gated pet-health `ColorCurve` -> `SetAlpha` handling on `Enum.SecretCapability.Color` with fail-closed capability checks when present (and a `ColorCurve:Evaluate` fallback path if needed), while preserving the zero-allocation scalar curve path on 12.1.7 live.
- **Fixed `nil` pet-health alpha guard edge case.** Rejected `nil` results from `UnitHealthPercent` or `ColorCurve:GetRGBA()` before reaching `SetAlpha`, clearing health presentation instead of passing `nil`.

## v12.1.28 — December 25, 2026

### Live HUD Preview & Hot-Path Performance

- **Moved the Live HUD Preview alert-name pill into the top header strip.** Updated the header strip layout in `NemFramework` and trimmed the redundant `Live HUD · ` prefix from the preview summary when focused.
- **Reduced combat hot-path and diagnostics allocations.** Pooled `NPA.Defer`, cached `PetCC` and `VoiceEngine` keys to eliminate hot-path string concatenation and inline closures, and pooled `NemDiagnostics` ring-buffer slots.

## v12.1.27 — December 25, 2026

### Core Architecture & Combat Safety

- **Split core runtime into focused `Core/` modules.** Separated client access, display, guards, media catalog, options, profiles, and voice scheduling into modular `Core/` files while keeping well clear of Lua 5.1 local-variable limits.
- **Unified secret-value guards and pet event routing.** Consolidated combat secrecy checks in `ns.Guard`, introduced the `ns.Client` adapter, collapsed duplicated Hunter and Warlock spec code into shared factories, and eliminated WoW Forever table churn.

### Diagnostics & Localization

- **Upgraded shared `/nemdiag` diagnostics to v4 rev 4.** Synced shared `NemDiagnostics.lua` to v4 rev 4 across the Nem suite, narrowed internal UI handles, and standardized the rest-area toggle label across all 11 locales.

## v12.1.26 — December 24, 2026

### Pet Detection, Unholy & Combat Stability

- **Fixed Unholy Death Knight `Raise Dead` cooldown and dead ghoul detection.** Handled secret cooldown values cleanly so `Raise Dead` no longer false-fires while on cooldown, and switched pet checks to `PetAlive` so a dead ghoul corpse no longer hides the `Summon Ghoul` prompt.
- **Added a pet settle window after dismounting, exiting vehicles, and loading screens.** Suppressed transient missing-pet alerts for 1.5 seconds after `PLAYER_ENTERING_WORLD`, dismounting, and vehicle exits while the client respawns your pet, and suppressed all live alerts while in a vehicle UI.
- **Prevented false `Pet Not Attacking` alerts on out-of-combat targets.** Required the active hostile target to be in combat before triggering `Pet Not Attacking`, and hardened `PLAYER_REGEN_DISABLED` and target combat transitions against event ordering races.
- **Fixed alert dissolve animations and settle timers.** Stopped repeated dissolve restarts while a row is already fading out, ensured hidden health text clears cleanly, and separated delayed settle timers from immediate `ScheduleEvaluate` calls so they do not cancel each other.

### Hot-Path Performance

- **Optimized `UNIT_HEALTH` updates and pet health curves.** Routed `UNIT_HEALTH` and `UNIT_MAXHEALTH` through a lightweight presentation fast path without interrupting voice cues, and switched pet health warning curves to scalar `C_CurveUtil.CreateCurve()` when available to reduce garbage collection.

### WoW Forever

- **Enabled combat-safe label-only Pet In CC alerts on WoW Forever.** Enabled the client-drawn `Pet In CC` / `Demon In CC` HUD label on WoW Forever (`Camelot`) for Hunters and Warlocks, keeping the CC voice cue off until a verified Forever CC spell list is ready.

## v12.1.25 — December 23, 2026

### Hot-Path Performance & Combat Stability

- **Reduced pet combat `UNIT_HEALTH` garbage collection.** Hoisted hot-path `pcall` helpers, cached per-event error labels and flash-style lookups, reused unit ID and animation/dissolve option tables, and skipped redundant breath-group and frame hide work on unchanged state during combat evaluations.
- **Hardened shared diagnostics (`NemDiagnostics` v3 rev 3).** Guarded `FormatLog` format strings and stringified `SafeText` output with `canaccessvalue`, and coerced non-string/non-number log arguments for Lua 5.1 safety.

### Addon Metadata & Visual Polish

- **Added Combat addon category and refreshed logo.** Added `## Category-enUS: Combat` to Retail and WoW Forever `.toc` files and updated `Media/logo.tga` to the approved V4A recolored icon.

## v12.1.24 — December 22, 2026

### Hot-Path Performance

- **Reduced per-evaluation closure and string allocations.** Hoisted the `Evaluate` body to eliminate per-call closure creation and cached per-module error labels.

## v12.1.23 — December 20, 2026

### Pet Detection, Dungeon Taunt & Performance

- **Separated default HUD position from Nem: DPS Alerts.** Moved the default Pet HUD vertical offset to `y=265` (`PetCC` single-mode `-75`), with untouched-default migration clearing `NemDpsAlerts` at `y=115`.
- **Smarter passive and not-attacking gates.** Suppressed `petPassive` while your pet has a target or while in Arena/PvP, and gated `PetNotAttacking` on a valid living hostile target so it clears immediately on target death.
- **Expanded dungeon and raid taunt eligibility.** 2–4 player party and raid dungeon/raid groups with an active tank now qualify for pet taunt warnings, closing mid-dungeon disconnect gaps.
- **Zero-CPU health pulse animation.** Replaced the `healFlashTicker` `OnUpdate` loop with a C++ `AnimationGroup` health pulse.
- **Sacrifice grace, Raise Dead gate, and class defaults.** Added a 1.5-second cast grace for Warlock `Grimoire of Sacrifice` and WoW Forever `Demonic Sacrifice`, gated Unholy Death Knight `Raise Dead` on its 30-second cooldown, and defaulted `healPet` off for Frost Mage and Unholy Death Knight.

### WoW Forever & 11-Locale Voice Audio

- **Configurable Feed Pet threshold and opt-in supply alerts.** Added a configurable WoW Forever Hunter `Feed Pet` happiness threshold (`1` Unhappy / `2` Content) plus opt-in out-of-combat Hunter `Low Ammo` and Warlock `Low Soul Shards` alerts with dedicated ElevenLabs voice audio across all 11 supported locales (including Traditional Chinese `Feed Pet`).

### Voice Coordination, Stack Layout & Profiles

- **CRITICAL-protected 4-addon voice coordination.** Added cross-suite 4-addon voice coordination and intra-addon priority preemption.
- **HUD and framework polish.** Updated to a `28px` deduplicated stack, loadout status banners, and phase-locked `NemFramework` breathing, mover, and preview motion with built-in bounded DEFLATE profile import.

## v12.1.22 — December 19, 2026

### Reliability & Combat Stability

- **Immediate teardown on death and logout.** `PLAYER_DEAD` and `PLAYER_LOGOUT` now clear active pet alerts and disarm **Pet In CC** right away, so warnings and aura sounds do not linger until the next unit-flag update.
- **Scoped unit events across all Retail and WoW Forever specs.** Core specialization tracking and all Retail and WoW Forever pet spec modules now filter `UNIT_PET`, `UNIT_AURA`, `UNIT_FLAGS`, `UNIT_ENTERED_VEHICLE`, `UNIT_EXITED_VEHICLE`, and `PLAYER_SPECIALIZATION_CHANGED` to `player` and `pet` via `RegisterUnitEvent`, cutting unnecessary group and raid event traffic.
- **Cleaner deferred audio cues and spec switching.** Deferred display cues now discard stale cue generations on profile or state resets, and spec activation avoids redundant re-evaluation passes.
- **Hardened shared diagnostics.** Upgraded `NemDiagnostics` (v3 rev 2) with secret-value and accessibility guards, safe log formatting, hardened character identity tracking, and revision-aware singleton upgrades across the Nem suite.

### Profiles & WoW Forever

- **Hardened regional two-name character identity.** Unresolved regional character identities now stay session-only instead of saving a placeholder profile key, and automatically re-resolve on login.
- **One-time legacy profile migration.** Legacy profile keys adopted during regional two-name migration are now claimed once per character so another character sharing the same first name cannot overwrite or reuse them.

### Options Panel & Localization

- **Updated Audio priority legend across all 11 locales.** Updated the **Voice Queue Priority Reference** subtitle and **CRITICAL (4)** tier label across English and all 10 translated locales to accurately reflect shared audio queue pacing.

## v12.1.21 — December 14, 2026

### Localization — Complete 10-Language Options Panel

- **Full options panel translations.** Completed translations across all 10 supported non-English languages (German, Spanish EU/MX, French, Italian, Korean, Portuguese, Russian, Simplified Chinese, and Traditional Chinese) for every `/npa` options tab, alert row control, pet heal threshold and town toggle controls, voice priority label, HUD typography setting, profile import/export message, and bundled sound effect names.

## v12.1.20 — December 13, 2026

### UI & Visual Polish

- **Updated NemFramework V4 emblem collar and V4A addon icons.** Updated the header emblem collar (`Media/emblem-frame.tga`) to the V4 flat-top 6-bar segmented hex design and refreshed the per-addon emblem mark (`Media/emblem-mark.tga`) and unified Nem Orange V4A addon logo (`Media/logo.tga`).
- **Crisper small-icon rendering.** Enabled trilinear filtering with pixel-snap guards on header emblem, logo, and class/spec gate emblem textures.
- **Preserved full V4A logo colors.** Removed vertex tinting on `Media/logo.tga` fallback slots so full V4A colors remain intact.

## v12.1.19 — December 13, 2026

### Reliability & Combat Stability

- **Preserved active alerts when spec reads are restricted in combat.** `SPELLS_CHANGED`, `PLAYER_ENTERING_WORLD`, and `PLAYER_REGEN_ENABLED` no longer deactivate the active spec module when `GetSpecialization` or `GetSpecializationInfo` returns a restricted value mid-encounter.
- **Prevented Hunter rotation casts from cancelling queued voice cues.** Ordinary player/pet spellcasts no longer cancel deferred voice alerts waiting on cooldown or peer voice reservations, and Hunter `UNIT_SPELLCAST_SUCCEEDED` listeners are now unit-filtered to `player` and `pet`.
- **Synced Pet In CC teardown on activation errors.** If a spec module fails during activation, `PetCC` is immediately resynced so its label and aura sounds do not stay armed.
- **Fixed legacy font migration ordering.** Profiles still storing the legacy `"Fritz Quadrata"` font name now normalize cleanly to the default alert font on load.

### WoW Forever

- **Fixed Demon Died priority with Demonic Sacrifice + Demonic Pact.** When a Forever Warlock's demon dies and despawns while the Demonic Sacrifice buff is already active under Demonic Pact, the addon now shows **Demon Died** instead of **Summon Demon**.
- **Kept Forever-only voice names out of Retail enUS locale.** Regenerated `Locales/enUS.lua` so the Forever-only `"Hunter: Feed Pet"` voice key stays scoped to `Forever/ForeverVoices.lua`.

## v12.1.18 — December 5, 2026

### Patch 12.2 PTR Compatibility

- **Updated interface support for Patch 12.2.** Added interface `120200` alongside current Retail interfaces so the addon loads cleanly on the Patch 12.2 PTR and at launch without out-of-date warnings.

## v12.1.17 — November 29, 2026

### Pet In CC — Voice Cue Matches the Label

The **Pet In CC** voice cue now follows the same rules as its on-screen label, so you never hear a warning you cannot see.

- **Respects Disable in Town.** The cue stays quiet in cities and inns whenever live alerts are suppressed there, and plays again the moment you leave or turn **Disable in Town** off.
- **Respects the addon's live-alert gates.** If live alerts are off for any reason, the Pet In CC cue is off too.

### Pet In CC — Audio Settings Apply Instantly

Changing sound settings now updates the **Pet In CC** cue right away, with no `/reload` required.

- **Mute All, voice, channel, and sound choice.** Toggling **Mute All**, voice alerts, the sound channel, or the Pet In CC sound selection takes effect on the very next cue.

### Live Alerts — Non-Latin Text on the HUD

Live alert text and the **Pet In CC** label now use the same multi-alphabet font fallback as the options preview.

- **Readable custom text.** Alert text written in Cyrillic, Korean, or Chinese renders on the HUD exactly as it does in the preview instead of showing blank boxes.
- **Font changes stick.** Switching fonts no longer leaves a stale typeface on alert text that was already on screen.

### Pet In CC — Reloading in Combat

Fixed **Pet In CC** staying disabled for the rest of the session after a `/reload` in the middle of combat.

- **Builds after combat.** The label now waits until you leave combat to set itself up, then works normally from that point on.

## v12.1.16 — November 28, 2026

### Options Panel — Disable in Town Toggle

Added a **Disable in Town** quick toggle to the `/npa` sidebar right below **Enable Addon** and **Single Alert Mode** so you can choose whether live pet warnings stay quiet in cities and inns.

- **On by default.** Existing setups keep the previous behavior where live pet warnings and Pet In CC voice cues stay muted while resting.
- **Practice on city dummies.** Turning **Disable in Town** off lets live warnings and Pet In CC voice cues fire in rested areas immediately, with no `/reload` required.
- **Test mode always works in town.** Clicking **Test** or running `/npa test` previews your alerts in cities and inns regardless of whether **Disable in Town** is on or off.

### Options Panel — Language Dropdown Font Fix

Fixed non-Latin language names showing as blank boxes in the **Language** dropdown on the Display tab.

- **Readable native names.** Russian, Korean, Simplified Chinese, and Traditional Chinese now display their real names both in the open dropdown list and on the closed dropdown button.
- **Consistent typography.** The options panel keeps its clean English lettering while falling back to the game's built-in Cyrillic and East Asian fonts whenever non-Latin characters appear.

## v12.1.15 — November 28, 2026

### Options Panel — Visual Polish & Live Row Preview (NemFramework v3.7)

The `/npa` options window has been refined for clearer contrast, richer class-colored lighting, and easier alert previewing.

- **Clearer surfaces and readability.** Raised contrast between the window background, cards, and recessed input fields, brightened locked and secondary labels, and refined the faceted addon emblem and watermark artwork.
- **Class-colored bay lighting.** Added a subtle class-colored ambient glow across the options canvas that adapts to your class color.
- **Click-to-preview alerts.** Selecting an alert row in the Alerts tab now highlights and previews that specific warning inside the Live HUD preview pane.
- **Center-snap while dragging.** Dragging the unlocked alert anchor near the middle of the screen now snaps cleanly to horizontal center.
- **Tighter tab layout.** Streamlined alert row spacing and cleaned up section headings in the options panel.

### WoW Forever — Two-Name Character Profiles

Fixed per-character profile storage on WoW Forever 1.60.1 so characters using two-part names without a realm name keep their own profiles reliably.

- **Full two-name profile keys.** Characters on realms with regional two-part names are now tracked by their full first and last name instead of a name with a blank realm suffix.
- **Automatic profile carry-over.** Existing saved profiles from earlier WoW Forever logins are migrated automatically on login so you do not lose your current alert setup.

## v12.1.14 — November 27, 2026

### Options Panel — Machined Lit Slate Overhaul (NemFramework v3.5)

The `/npa` options window has been rebuilt with the NemFramework v3 and v3.5 Machined Lit Slate visual design, replacing legacy Blizzard UI controls with crisp, custom-rendered hardware styling and clearer layouts across every tab.

- **Layered slate surfaces and depth.** Added a four-tier cool-slate surface hierarchy with a soft 9-slice drop shadow, anodized brushed chrome grain, top-lit chamfered control plates, and recessed shadowed input wells.
- **Custom flat glyph kit and header trim.** Replaced legacy Blizzard dropdown chrome and close buttons with flat custom vector glyphs, seated the addon emblem in a recessed hex bezel, and separated the title bar with a full-width milled metallic seam.
- **Additive class light pipes and subtle lattice.** Replaced muddy khaki and moss tinted highlights with clean additive class-colored light pipes and added a faint bottom-right hex lattice accent on sparse tabs.
- **Compact Spec Thresholds and clearer tabs.** Consolidated the Spec Threshold controls into a compact inline bar, aligned the Display tab controls cleanly, and added a readable Audio priority legend.
- **Live HUD preview and smoother scrolling.** Updated the collapsible HUD preview with a live class-colored position dot and targeting reticle, plus top and bottom scroll fades with an auto-hiding scrollbar.
- **Active sidebar tab visibility fix.** Fixed sidebar tab layering so the active tab remains clearly highlighted and never disappears behind its background plate.

## v12.1.13 — November 26, 2026

### Options Panel — Redesigned Floating Window

The `/npa` options panel now opens in a standalone, resizable 880x600 dark-slate window that you can move and size freely while setting up your alerts.

- **Collapsible live HUD preview.** Preview how your pet warnings look and sit on screen right inside the options window, and collapse the preview pane whenever you want more room for settings.
- **Unified Alerts tab.** Every alert now uses a cleaner two-line layout with built-in search, a compact view toggle, quick mute, and per-alert reset controls.
- **Blizzard Settings launcher.** Selecting Nem: Pet Alerts in Blizzard's Settings menu now shows a clean launcher panel with a button to open the standalone `/npa` options window.
- **Test mode works while resting.** Running `/npa test` now previews your alerts even when you are in a city or inn.

## v12.1.12 — November 19, 2026

### All Specs — Pet In CC Works in Combat Again

The Pet In CC warning now appears while you are in combat, including in arenas and battlegrounds.
Since patch 12.1 the game hides pet debuffs from addons during combat, so the warning had stopped
showing exactly when it mattered. The game now shows the warning text and plays the voice cue
itself, the moment your pet is crowd-controlled.

- **Shown alongside other warnings.** Pet In CC no longer shares one slot with the other pet
  warnings. It appears at its own height together with whatever else is active. In Single Alert
  Mode it sits one row above the shared position, so two texts never overlap.
- **Voice cue.** The text appears for every crowd-control effect. The voice cue plays for stuns,
  incapacitates, disorients, roots and silences cast by players. Some creature abilities in
  dungeons and raids show the text without the voice. This cue can overlap another Nem voice cue.
- **Changes made mid-fight apply afterwards.** The game locks the look of this warning during
  combat and for a whole arena match. If you change its text, colour, font or flash style there,
  the new look appears when the fight or match ends.
- **Known limits.** A pet that is far out of sight can show the warning incorrectly until it
  comes back. WoW Forever is unchanged.

This rebuild follows the game's own interface code and has not been tested in a live arena yet.

## v12.1.11 — November 18, 2026

### Compatibility

Marked as compatible with the upcoming World of Warcraft patch 12.1.7, so the addon will not show
as out of date when the patch arrives. A check against the 12.1.7 test build found no changes to
the game functions and events the addon uses. The alerts have not been tested in game on 12.1.7
yet, because the patch is not live. Nothing changes on 12.1.5.

## v12.1.10 — November 10, 2026

### New: WoW Forever Support

The addon now runs on the WoW Forever client as well as on retail, from the same download.

Hunters and Warlocks get the same warnings as on retail: pet died, call or summon your pet, pet
taunt left on in a group, pet crowd-controlled, pet on passive, pet not attacking, and the
heal-pet health bar. Mages and Death Knights have no pet module on Forever. Forever keeps its own
saved settings, so changes made there do not carry over from your retail profiles.

- **Every rank works.** Growl, Torment and Suffering are recognized at every rank.
- **No early nags.** Call Pet and Summon Demon are not suggested before you have learned them.
- **Lone Wolf.** With Lone Wolf talented, the addon never asks a Hunter to call a pet.
- **New Feed Pet warning (Hunter, Forever only).** Out of combat, the addon reminds you to feed
  your pet when it is Unhappy. It stays quiet while you are mounted, on a flight path, in a
  vehicle, dead, resting, or while your pet is already eating, and whenever the game does not let
  it read your pet. It speaks "Feed Pet" in your game's language, like the other pet warnings;
  Traditional Chinese clients hear the English recording for now.
- **No Wake Up warning on Forever,** because Play Dead does not exist there.
- **Demonic Sacrifice.** With Demonic Sacrifice talented, the addon asks you to sacrifice your
  demon out of combat and stays quiet while the sacrifice buff is up. With Soul Link and without
  Demonic Pact it treats you as a demon-keeping Warlock and never asks for a sacrifice. With
  Demonic Pact it still asks you to summon a demon while the sacrifice buff is up.
- **Known limits.** A demon controlled with Subjugate Demon, an Infernal from Inferno, and Eye of
  Kilrogg can take your pet's place while they are out. The demon warnings then follow that unit,
  so with Demonic Sacrifice talented you can see Sacrifice Demon or Heal Demon for it.
- **Tested by the community.** If a warning misbehaves on WoW Forever, type `/npa debug` and paste
  the output into your bug report. It shows how the addon read your class, your talents and your
  pet.

Nothing changes on retail: the same files load and every warning behaves as before.

## v12.1.9 — October 13, 2026

### Patch 12.1.5 Compatibility

Updated for World of Warcraft 12.1.5. The addon is no longer flagged as out-of-date and is enabled by default again after the patch — no feature changes in this release.

## v12.1.8 — September 14, 2026

### All Specs — Pet and DPS Announcements Take Turns

Pet announcements now give compatible Nem: DPS Alerts announcements priority. A waiting Pet
warning is checked again before it speaks, so a warning that has already cleared is not announced.
Pet Alerts continues to work on its own when the DPS addon is absent.

Normal gameplay sounds are spaced at least two seconds apart, with at least four seconds between
starts of the same warning. Bundled recordings have time to finish before another Pet cue starts.

### All Specs — Reliable Pending Warnings

A warning that could not start its sound can retry while it is still relevant. Unrelated addon
loads and combat aura updates no longer erase a valid warning that is waiting to speak.
Briefly unavailable information no longer causes an already announced warning to repeat.

Death, disabling the addon, and changes to specialization or settings cancel outdated speech.
Test previews stop when they become unavailable and cannot return after they have been canceled.

### Hunter — Wake Up and Pet Changes

Wake Up updates without briefly clearing other pet warnings. Replacing the pet restarts the
wait before a targetless pet is reported as not attacking.

### Affliction and Destruction — Independent Pet Warnings

Living-pet warnings can continue when the game withholds information about Grimoire of Sacrifice.
Warnings that depend on that missing information still wait for a readable answer.

### Voice Cues — Shorter Localized Recordings

Shortened 19 recordings across German, Spanish from Spain and Mexico, Italian, Brazilian Portuguese,
and Traditional Chinese. Their playback timing now follows the replacement clips.

## v12.1.7 — September 12, 2026

### All Specs — Pet Alert Reliability

Pet Taunt and Pet on Passive warnings now recognize the pet's action-bar settings correctly
on the current client.

Removed the general Combat Only option. Only Pet on Passive and Pet Not Attacking require
combat. Other reminders can appear before combat when their normal conditions are met.

Changing Single Alert Mode now continues updating other warnings if Heal Pet encounters a
font or positioning error. Debug snapshots include more pet-bar details to help diagnose
missing warnings.

### All Specs — Single Alert Test Preview

Test mode now shows one enabled alert on the shared row when Single Alert Mode is on.
Changing the checkbox updates the preview immediately, and switching it off restores
your saved alert heights. Disabled alerts stay hidden during the preview.

### General — Updated Addon Icon

Refreshed the addon icon.

## v12.1.6 — September 8, 2026

### All Specs — Stacked Pet Warnings and Heal Pet Have Separate Positions

Heal Pet can now appear alongside other pet warnings and always stays silent.
In Single Alert Mode, ordinary pet warnings use Y = -25 and Heal Pet uses Y = -50,
relative to the alert frame, leaving space above for other Nem alerts when frame anchors and font sizes match.
Your individual alert heights are remembered and restored when Single Alert Mode is turned off.

### All Specs — Health and Sound Failures Stay Separate

A problem updating Heal Pet or playing an alert sound no longer clears other pet warnings.
Heal Pet also animates independently, so another warning's flashing does not affect its visibility.
Heal Pet visibility now follows the game's health-color curve even when combat restrictions
prevent the addon from reading its value.

### All Specs — Damaged Settings Recover Selectively

Malformed saved settings no longer break the addon at login. Valid profiles and fields are kept,
invalid values return to safe defaults, and specialization-specific alert choices stay separated
while older profiles migrate without losing unknown future settings.

### All Specs — Hidden Combat Data No Longer Becomes a False Alert

Specialization and locale reads now wait when World of Warcraft marks the result inaccessible.
Warlock Grimoire of Sacrifice alerts also stay quiet when spell knowledge is unknown instead of
guessing which alert set should run, then recover when the game provides a readable answer.

Pet warnings also wait when the game hides pet or action information, without repeating a voice
cue simply because the information became readable again. Buff-dependent checks wait until combat
ends when the game blocks access. Pet health displays update when health changes, and disabled
death reminders stay hidden when a dead pet disappears.

Hunters' Play Dead and Wake Up reminders recover when the pet's state changes. Death, disabling
the addon, and changing specialization cancel pending reminders so old checks cannot revive them.

### All Specs — Safer Test, Movement, and Font Controls

Entering combat cancels the visual Test preview immediately. Live alert text remains mouse-inert,
while a dedicated mover overlay handles repositioning. Returning to a specialization's options
now shows its current text, heights, sounds, and flash settings correctly.

Combat Only and Enable Voice Alerts controls are available in General and Audio settings.
Turning off voice alerts leaves ordinary alert sounds and sound previews available. Missing
regional option and test labels have been translated, and Single Alert Mode wording is consistent.

### Fonts — Restored Choices and Reliable Loading

All 32 previously removed font choices are available again. Alert text defaults to Gotham Narrow
Ultra, and addon menus use Prototype. Saved font choices remain selectable, with alternate fonts
used where needed to display the selected language.

Gotham and Prototype no longer get replaced by Roboto when settings load. A one-time repair
restores Gotham for profiles affected by the earlier replacement, while later deliberate font
changes remain intact. Font initialization also fixes Gotham silently displaying as a thinner
fallback on first use. Original font notices remain included with the bundled files.

### Voice Cues — Timing Follows the Selected Language

Voice overlap protection now uses the recorded duration of the selected language's cue instead of
assuming the English length. This keeps translated lines from being cut off or blocking the next
warning longer than necessary.

## v12.1.5 — August 21, 2026

### All Specs — Alert Positions Now Stay Put Between Updates

Every alert appears at its own height on screen. Until now those heights were fixed, and anyone
who edited them by hand lost the change the next time an update was installed.

You can now set them yourself. Type `/npa`, open the Visual tab, and each alert in the Alert
Text & Colors list has a number box beside its text. Higher numbers move that alert up, lower
numbers move it down, and emptying the box puts it back to normal. Your values are saved with
the rest of your settings, so an update no longer resets them, and they travel with profile
import and export.

There is also a new **All alerts share one position** checkbox above the list. Turn it on and
every alert appears in the same place, exactly where the alert frame is anchored — handy if you
keep a fixed spot on your interface and would rather not track several heights. Only one alert
is ever on screen at a time, so nothing overlaps. Your individual heights are remembered while
the checkbox is on, and turning it back off restores them exactly as they were.

### All Specs — Even Spacing, And The Summon Reminder Sits On The Anchor

The gaps between alerts were slightly uneven and the whole group sat a few pixels below the
alert frame's centre. Spacing is now even, and the summon reminder — Call Pet, Summon Demon,
Raise Ghoul or Summon Water Ele, depending on your class — sits exactly on the frame's anchor
point, so the alert you react to fastest appears where the frame says it will. Nothing else
moves by more than eight pixels.

---

## v12.1.4 — August 16, 2026

### All Specs — One Broken Alert No Longer Takes The Others Down With It

Your alerts were worked out in a single run, one after another down the list. If any one of them ran
into a problem, everything below it was skipped — which is how a single blocked buff read silenced
six alerts at once in dungeons, the fault fixed in v12.1.3.

Every alert is now worked out on its own. One that runs into trouble is treated as simply not
firing, and the rest carry on as normal. The order alerts appear in, and which one wins when several
apply at once, are unchanged.

### Warlocks — Grimoire of Sacrifice Is No Longer A Single Point Of Failure

Affliction and Destruction pick which alerts to run by first checking whether you know Grimoire of
Sacrifice. That one check sat outside the protection above, so a problem reading it could still
silence the whole specialization. It is now protected as well, and falls back to your ordinary pet
alerts when it cannot get an answer.

### All Specs — Pet Not Attacking Reads Your Pet's Combat State Directly

This alert used to pass your pet's combat state through a hidden progress bar, a workaround for an
older client restriction that no longer applies — and one that gave the same answer whatever it was
handed. It now reads the state directly, so the alert can tell a pet that is fighting from one that
is standing idle.

### Diagnostics — A Problem That Fixed Itself No Longer Stays On The List

When a check ran into trouble and then started working again, `/npa debug` went on listing the old
problem. The list is now cleared as soon as the check recovers, so what you copy out describes what
is actually wrong at that moment.

## v12.1.3 — August 16, 2026

### All Specs — Most Alerts Went Silent The Moment Combat Started

Patch 12.1 changed the rules for how an addon may read a unit's buffs once combat begins, and Nem:
Pet Alerts was still reading them the old way. The refused read stopped the alert check partway
through its list, so only the alerts checked before that point survived. Pet Died and Wake Up Pet
still appeared; Pet Taunt, Pet In CC, Pet On Passive, Pet Not Attacking and Heal Pet were never
reached at all. This was most obvious in dungeons, where a fight starts the moment you pull.

Buff reads now use the method patch 12.1 permits, and every alert fires again.

### All Specs — Heal Pet Left A Faint Line Behind Other Alerts

Heal Pet is drawn on its own timer so its fade can follow your pet's health smoothly. That timer did
not check whether another alert had taken over the display, so putting your pet on passive while
Heal Pet was showing left a faint, slowly pulsing Heal Pet line sitting underneath the alert that
replaced it. Heal Pet now steps aside completely while another alert is on screen, and returns as
soon as that alert clears.

### All Specs — Alerts No Longer Blink Off During A Talent Change

Changing a talent briefly made the addon believe your specialization was no longer supported. It
would clear whatever alert was on screen, then bring it back a fraction of a second later. Talent
and loadout changes are no longer treated as a change of specialization, so the display stays put.

Specialization detection was also rebuilt on the interface patch 12.1 provides, replacing two older
calls that 12.1 no longer documents.

### New: Diagnostics Log — A Copyable Record of What Went Wrong

Nem: Pet Alerts now shares the diagnostics window the other Nem addons use. When an alert misbehaves,
the log captures the problems the addon caught along the way and shows them in a window you can
select and copy out of, so a bug report can carry the details instead of a description from memory.

- **`/nems`** — start recording.
- **`/neme`** — stop recording.
- **`/nemo`** — open the window.
- **`/nemm <note>`** — drop a labelled marker, so you can find a moment in the log.
- **`/nemc`** — clear the log.
- **`/nemdiag`** — the full command, with filtering and paging options.

Recording also starts on its own when you enter combat, which is usually when something goes wrong.
If you would rather it only ever record when you ask, `/nemdiag auto` turns that off.

The log carries far more than errors. Everything Nem: Pet Alerts prints to chat is written into it as
well, so `/npa status` and `/npa perf` are copyable out of one window instead of hunted for in
scrollback. While a session is recording it also notes which alert took the display and when it let
go of it, every sound it asked to play, and every reason a voice cue was skipped — muted, still on
cooldown, outranked by a higher alert, or too close behind the previous cue.

**`/npa debug`** is the one command to run before reporting a problem. It starts a recording, writes a
full report into it, and opens the window ready to copy. The report lists your class, specialization
and active alert set, your language, output channel and screen-flash setting, what the display is
currently showing, and then every alert in turn — whether it is switched on, whether it is on screen
right now, whether its sound is enabled, which sound file it resolved to, and any custom text you
have given it. Anything the addon caught and worked around is listed at the end.

If you run more than one Nem addon, they all write to this same window, so one copy-paste covers
everything that was happening at the time.

### All Specs — Language Survives a Defaults Restore

Restoring defaults no longer resets your chosen language back to Auto. Language is a client-level preference rather than a per-spec setting, so `/npa reset` and the Restore Defaults button now leave it alone. Because nothing about the language changes, neither one prompts a UI reload any more.

## v12.1.2 — August 9, 2026

### All Specs — Ten New Languages

Nem: Pet Alerts is now available in German, Spanish (Spain and Latin America), French, Italian, Korean, Portuguese, Russian, and Simplified Chinese, alongside the existing English and Traditional Chinese. Pick a language under General → Localization, or leave it on Auto to follow your game client.

Sound names in the audio picker now display in your language too. The underlying sound is unchanged, so existing settings and profiles carry over untouched.

### All Specs — Spoken Voice Cues In Your Language

Every class voice cue is now recorded in German, Spanish (Spain and Latin America), French, Italian, Korean, Portuguese, Russian, and Simplified Chinese, joining the existing English and Traditional Chinese recordings. Playing on one of those clients now speaks the cue in that language instead of English. Sound names are unchanged, so your existing sound choices and profiles carry over untouched.

### All Specs — Custom Alert Text

`/npa resettext` clears any custom alert text you have saved across every profile, restoring the built-in wording. Useful after switching languages, since custom text you entered previously stays in whatever language you typed it in.

## v12.1.1 — August 7, 2026

### All Specs — More Reliable Alerts

Pet status warnings now clear and re-evaluate correctly when your pet changes state, you change specs, or glide state changes. “Pet Not Attacking” warnings wait through the proper grace period, and long voice cues no longer overlap or suppress higher-priority warnings. Class TTS also recognizes multi-word class names correctly.

### All Specs — Safer Settings and Profiles

The options panel applies changes immediately and restores every active-profile setting consistently. Transitions between supported and unsupported specs now cleanly update the panel. Profile imports reject malformed or oversized data without damaging the active profile, while saved media names continue to migrate correctly.

### All Specs — Display and Diagnostics

Alert text, flash styles, and pet-health visuals keep their intended state through settings changes and spec switches. `/npa perf` provides a lightweight way to inspect performance when diagnosing an issue.

## v12.1.0 — July 30, 2026

### Patch 12.1 Compatibility

Updated for World of Warcraft 12.1. The addon now declares support for 12.1 while remaining
fully current on 12.0.7, so it won't be flagged as out-of-date on either client.

### Pet Health Warning — Fixed a Possible Error on the Low-Health Alert

The pet low-health warning fades the alert in as your pet drops toward your heal threshold.
The code that reads that fade value could raise a Lua error instead of quietly skipping the
warning if the game returned it in an unexpected form. It now falls back cleanly, so the rest
of the addon keeps working no matter what that call returns.

This is a defensive fix — the low-health warning itself is unchanged, and behaves exactly as
it did before.

## v12.0.29 — June 20, 2026

### Localization — Traditional Chinese (繁體中文) Complete

Traditional Chinese is now a fully translated language rather than the English-fallback stub registered in v12.0.27. Every on-screen alert, options-panel label, button, and chat message reads in Traditional Chinese — choose it under **Display → Language**, or it selects automatically on a Traditional Chinese client. A full set of 26 Traditional Chinese voice cues ships alongside the text and automatically replaces the English audio whenever the language is active.

This release also fixes a related rendering bug: on-screen alert text could appear as empty boxes in Chinese and Korean locales. The alert text now falls back to a CJK-capable font in those locales, the same way the options panel already did, so the characters display correctly.

### Options Panel — Reset Confirmation & Consistent Behavior

Resetting to defaults now asks for confirmation first — both the **Restore Defaults** button and the `/npa reset` command show a Yes/No prompt before resetting, so a stray click or a mistyped command can't undo your setup instantly. This matches the confirmation Nem: Healer Alerts already uses.

The two reset paths now also do exactly the same thing. `/npa reset` previously took a different route that could leave some settings — such as your heal threshold — unchanged; it now restores every setting to its default, identical to the button.

## v12.0.28 — June 16, 2026

### Patch 12.0.7 Compatibility

Updated for World of Warcraft 12.0.7. The addon is no longer flagged as out-of-date and is enabled by default again after the patch — no feature changes in this release.

## v12.0.27 — June 14, 2026

### Options Panel — Redesigned with Tabs

The options panel has been rebuilt with a tabbed layout, so related settings are grouped together instead of stacked in one long scroll:

- **General** — enable the addon, set the alert font, size, and a new **Font Outline** style (None, Outline, or Thick Outline), and choose the display language.
- **Audio** — pick the sound for each alert, now with a new **Output Channel** setting. You can play your alerts through Master, Music, Effects, Ambience, or Dialog, and the matching volume slider controls them. Previously every sound played on Master; if you keep your game muted but want alerts audible (or the reverse), you can now route them to whichever channel suits you.
- **Visual** — every alert's on-screen text and color now lives in one place: a toggle, a color box, and a custom text field per alert in a single list. This tab also folds the screen-flash effect into a single **Flash Style** choice — **Static** (off), **Subtle Fade** (slow and soft), or **Intense Pulse** (fast and bright), replacing the old on/off checkbox — and adds a **Heal Threshold** slider that sets the health percentage at which the heal-pet warning appears.
- **Profiles** — save your whole setup as a named profile and switch between them, with each character choosing its own. Create a new profile, copy settings from an existing one, delete profiles you no longer need, and import or export a profile as a copy-paste string to share a setup or move it between characters.

On a class or specialization Nem: Pet Alerts doesn't support, the panel shows a single, clearly worded message instead of a partly filled window, consistent with Nem: Healer Alerts.

### Localization — Language Support Added

Nem: Pet Alerts can now be displayed in other languages. A new **Language** selector in the Display options lets you pick the addon's language or leave it on **Auto (client default)**, which follows your WoW client language. Every on-screen alert, options-panel label, button, and chat message now routes through a translation layer.

This release ships the full English text and the translation framework; additional languages can now be added without further code changes. A Traditional Chinese (繁體中文) entry is registered as a starting point and currently falls back to English until translated. Anything not yet translated always falls back to readable English, so nothing ever shows up blank.

Mirrors the localization system already used by Nem: Healer Alerts, so both addons share the same approach.

## v12.0.26 — May 31, 2026

### Settings — Now Account-Wide

Every per-alert setting is now shared across your entire account. Enable toggles, sound choices, colors, and custom alert text persist across **both** spec changes and character changes — set them once on any character and they apply everywhere, for every pet class. Previously each spec kept its own settings, so you had to configure every spec separately and start over again on each alt. That's gone; there's now one shared configuration.

This also closes a long-standing annoyance where a setting you changed during a spec swap could quietly revert on your next reload. With a single shared configuration there's nothing spec-specific left to drop, so it can't happen anymore. Your existing settings carry over automatically the first time you log in on v12.0.26; if the same alert was set up differently on two specs, the version from your current class wins.

Because sounds are shared now too, the addon is smarter about class-specific voice clips: if you pick one of the bundled class voice packs as your shared choice and then play a different pet class, it automatically falls back to that class's matching default cue instead of playing the wrong class's voice. Generic sounds — Bell, Sonar, Whistle, and the rest — play everywhere unchanged.

### Pet in CC — Countdown Timer Removed

The crowd-control countdown timer added in v12.0.25 has been removed. In Mythic+, raid, and rated PvP, the game hides how much time is left on crowd-control effects, so the timer had no reliable number to count down from in exactly the content where it mattered most. Rather than show a timer that silently breaks in instances, it's gone. The "PET IN CC" alert itself is unaffected — it still fires whenever your pet is crowd-controlled. Only the numeric countdown underneath it is removed.

### Heal Pet — Overlay Fixed in Instanced Content

The Heal Pet overlay could still break and disappear in Mythic+, raid, and rated PvP after the v12.0.25 changes. In that content the game hides your pet's exact health, and the overlay was still depending on it — so it failed in the very places you most need it. It no longer relies on that hidden health value, and it fades in and out correctly across all content again.

Turning the addon off now also fully stops the Heal Pet overlay in the background — previously it kept updating quietly even with the addon disabled.

### Warlock — Voidwalker Taunt Detection

The Taunt Autocast warning now recognizes the Voidwalker's Threatening Presence. Previously the addon didn't account for this ability when checking whether your demon's taunt was set correctly, so Voidwalker users could get an inaccurate warning. Fixed.

### Alert Fonts — Friz Quadrata Bundled

The Friz Quadrata font now ships with the addon, so it's available in the Alert Font dropdown without relying on another addon to provide it. A duplicate Friz Quadrata entry that could show up in the dropdown has been hidden — one clean entry instead of two.

### Bug Fixes

- **Options panel now refreshes when you switch specs with it open.** Changing specs while the options window was open could leave its rows showing the previous spec's alerts until you reopened it. The panel now refreshes on a spec change so it always matches your active spec.

## v12.0.25 — May 17, 2026

### Alert System — Cascade Isolation, TTS Priority Queue, and Event-Driven Evaluation

Every alert and module hook now runs inside an isolation boundary. Previously, a single failing alert — for example, picking a missing or malformed sound for Heal Pet — could throw a Lua error mid-evaluation and silence every other alert in the addon until the user reloaded the UI. One bad row took the whole panel offline. Now a fault in any individual alert is caught and contained: the failing alert stops firing, but every other alert keeps working as if nothing happened. The error is recorded with a timestamp instead of vanishing into the chat log, and `/npa status` lists any logged errors so you can see at a glance whether anything has gone wrong since you logged in. No more silent failure modes — if something breaks, you'll see it the next time you check status.

Voice clips — the bundled "Class: ..." TTS sounds — now route through a four-tier priority queue (LOW / NORMAL / HIGH / CRITICAL) modeled after the cue system in Nem: Healer Alerts. Higher-priority clips preempt lower-priority ones, identical-priority clips drop instead of stacking on top of each other, and each individual alert has a 4-second per-alert cooldown so a flickering condition can't machine-gun the same cue. A 1.5-second grace window at combat start lets the very first cue at pull time skip the normal post-cue gap, so you hear it immediately rather than waiting for the queue to settle. Generic SFX (Bell, Sonar, Whistle, and the rest of the non-voice library) bypass the queue entirely and overlap freely — the queue exists only to keep the voice pack from talking over itself. Priority assignments per alert: Pet Dead and Call Pet are CRITICAL, Pet in CC / Pet Not Attacking / Wake Up Pet are HIGH, and Pet on Passive / Pet Taunt Autocast are NORMAL — so a "PET DEAD" cue can talk over a "PET ON PASSIVE" cue, but not the other way around.

The Heal Pet alert is now driven by the ColorCurve API instead of a raw health-percentage read. In WoW 12.0+ restricted-aura content — Mythic+, raid, rated PvP — pet health is masked as a secret value, which broke the old "is the pet below the threshold" boolean check: any attempt to read the number out of the engine threw, and the alert went silent in exactly the content where you most want it. The overlay now refreshes its alpha at 500ms via a ColorCurve hook that produces a secret-safe alpha value, and that alpha is fed directly into the overlay frame — the tainted health number never enters Lua as a number, so the restricted contexts are no longer a wall. The visual overlay works in M+, raid, and rated PvP again. As a related constraint: the Heal Pet *voice cue* is disabled at the engine level for the foreseeable future because there is no API path to a reliable boolean ("is the pet below threshold, yes or no") in those restricted contexts — ColorCurve gives you a graduated alpha, not a crossing event. The sound row for Heal Pet is hidden in the options panel to reflect that, but your previously selected sound name is preserved in saved variables, so if the API ever opens up the row will reappear with your old choice intact.

The 0.25-second polling ticker that used to re-run every alert four times a second is gone. Alert state changes are now driven entirely by the WoW events that already cover them — UNIT_HEALTH, UNIT_AURA, UNIT_PET, UNIT_TARGET, PLAYER_REGEN_DISABLED, PLAYER_REGEN_ENABLED — so the addon only does work when something actually changed instead of waking up four times a second to ask. The Frost Mage and Unholy Death Knight modules previously ran their own private 0.25-second "wait for the pet to appear" fallback ticker on top of the global one; that's been replaced by pure UNIT_PET handling with a single-shot 0.5-second safety net at module activation, which exists only to cover the narrow case where UNIT_PET fires before the module finishes registering its handler. The 500ms Heal Pet alpha refresh is the only periodic ticker that survives, and it survives only because the ColorCurve API genuinely requires polling — there is no event to listen to.

`/npa test` now cycles alerts visually only — sounds do not play during the test loop. Test cycles previously poured every alert's cue into the voice queue at full speed, which both polluted the per-alert cooldowns (so a real alert that fired right after the test ended could get suppressed) and turned the test mode into a wall of overlapping TTS. The test loop is now strictly a visual sanity check: walk through what each alert looks like on screen, with no sonic clutter and no impact on the queue's state.

### Alert Sounds — Display-Coupled Cue Gating

Audio cues now fire when an alert actually appears on screen, not when the underlying condition first becomes true. If a higher-priority alert is already showing — say "WAKE UP PET" — and a lower-priority condition becomes true at the same time — say "PET ON PASSIVE" — the lower alert's cue is held silent. The moment you wake the pet and the lower alert pops up on screen, you hear its cue.

A 0.5-second grace gap between consecutive cues keeps rapid alert switches from dogpiling audio. If a queued cue's alert vanishes from the screen before the gap elapses, the cue drops — you don't hear sound for an alert you never actually saw. Critical-priority alerts — "PET DIED" and "CALL PET" — bypass this grace and fire as soon as they appear, since those cues are time-sensitive enough that a delay would defeat the point.

Logging in or switching specs no longer triggers a wave of cues for whatever was already true at the moment you arrived: a 1-second silence on activation lets the addon settle without blasting you on entry. The same brief silence applies when leaving `/npa test`, so the test loop can never tail off into an unexpected real cue.

Voice preemption between alerts is also fixed: when a higher-priority cue interrupts a lower-priority one (for example, "CALL PET" cutting in over "WAKE UP PET"), the higher cue actually plays through. Previously the lower cue would be cut off mid-word but the higher cue would silently drop, leaving you with the hard stop and no replacement audio.

### Pet in CC — Countdown Timer

When the "Pet in CC" alert is active, a countdown timer now appears directly below the alert text showing the remaining duration of the longest crowd-control aura on your pet. The timer renders in white at roughly 70% of your configured font size, anchored just below the main alert — visible enough to read at a glance without competing with the alert itself.

The timer updates at ~10Hz and clears automatically within a tick of the CC expiring, driven by the existing UNIT_AURA event chain. A per-character "Show CC Timer" checkbox in Alert Options (default on) lets you turn it off if you prefer the plain alert. In `/npa test`, the timer loops a synthetic 5.0 → 0.1 → 5.0 countdown so you can see what it looks like without needing an active CC.

### Hunter — Voice Pack and Full Sound Coverage

The Hunter module now ships a dedicated set of voice cues — seven bundled TTS sounds, one per sounded alert. Open any sound dropdown in the options panel and they appear under a new "Class TTS" header at the bottom: Pet Died, Wake Up Pet, Call Pet, Toggle Pet Taunt, Pet in CC, Pet on Passive, Pet Not Attacking. They are now the default sound for every Hunter alert that plays sound — first-time installs (and anyone who hits Restore Defaults) hear the new voice pack out of the gate. Previous sound choices stored on existing characters are preserved.

Every sounded Hunter alert now plays its sound on the rising edge of the alert firing — previously only "Pet Died" and "Pet in CC" actually played anything. Wake Up Pet, Call Pet, Pet Taunt Autocast, Pet on Passive, and Pet Not Attacking now each fire their cue once when the condition first becomes true and stay silent until the condition clears and re-occurs. No spam if a state lingers; one chirp per real transition.

Sounds are suppressed on initial spec activation so logging in or reloading with an active alert (e.g., a passive pet in combat) doesn't immediately blast a cue — the first transition you hear is one that happens after you finish loading.

### Hunter — Bug Fixes

- **Wake Up Pet alert no longer sticks on screen.** After casting Wake Up Pet on a feigning pet, the "WAKE UP PET" alert could remain visible even though the pet was already up and acting normally. The alert now clears reliably as soon as the pet is woken and stays cleared. Affects Beast Mastery, Marksmanship, and Survival.

### Sound Dropdowns — Scrollable and Wider

Every sound dropdown in the options panel now scrolls when the list is long, matching the behavior of the Alert Font dropdown. With the Hunter voice pack added, the sound list is now too long to fit comfortably on screen — the new scroll mode keeps the dropdown a fixed height and lets you scroll through the full list instead of running off the bottom of the panel.

Sound dropdowns also widened from 160px to 220px to fit the longer Class TTS labels without truncation. The Preview button stays anchored to the dropdown's right edge and shifts over with it.

### Warlock — Voice Pack and Full Sound Coverage

The Warlock module now ships a dedicated set of voice cues — eight bundled TTS sounds covering every alert. Open any sound dropdown on a Warlock spec and they appear under "Class TTS": Demon Died, Sacrifice Demon, Summon Demon, Toggle Demon Taunt, Demon in CC, Demon on Passive, Demon Not Attacking, and Heal Demon. They are now the default sound for every sounded Warlock alert across Affliction, Demonology, and Destruction.

Previously the only Warlock sounds were the generic "OhNo" (Demon Died) and "Sonarr" (Demon in CC); the other six alerts were silent by default. Every sounded Warlock alert now plays its dedicated voice clip on the rising edge of the alert firing — one chirp per real transition.

The Heal Demon clip is bundled but the alert stays silent for now, mirroring Hunter's Heal Pet treatment — pet health detection is blocked by the restricted-aura API in M+, raid, and rated PvP, so the cue can't fire reliably. The clip is in the box ready for the day that API restriction lifts.

### Frost Mage — Voice Pack and Full Sound Coverage

The Frost Mage module now ships a dedicated set of Water Elemental voice cues. Each of the six sounded Frost Mage alerts comes in two pronunciations — the full "Water Ele" and the shortened "Wele" — so every Class TTS dropdown on a Frost Mage gets twelve new entries: Summon Water Ele, Water Ele Died, Water Ele in CC, Water Ele Not Attacking, Water Ele on Passive, and Water Ele Health Low, plus a matching "Wele" line for each. Pick whichever pronunciation reads more naturally to you. The "Water Ele" set is the default on fresh installs and after Restore Defaults; previous sound choices on existing characters are preserved.

Every sounded Frost Mage alert now plays its dedicated voice clip on the rising edge of the alert firing — previously the spec leaned on the generic "OhNo" (Pet Died) and "Sonarr" (Pet in CC), and was silent for Summon Water Ele, Pet on Passive, and Pet Not Attacking entirely.

The Water Ele Health Low clip is bundled but the alert itself stays silent for now, matching the Hunter and Warlock heal treatments — pet health detection is blocked by the restricted-aura API in M+, raid, and rated PvP, so the cue can't fire reliably. The clip sits ready in the dropdown for the day that API restriction lifts.

### Sound Dropdowns — Per-Class TTS Filter

The Class TTS section of every sound dropdown is now filtered to the active spec's class. On a Frost Mage you see only the Water Elemental cues; on a Hunter you see only the Hunter pet cues; on a Warlock only the demon cues. Previously the dropdown listed every Class TTS clip in the bundled pack regardless of which spec you were configuring, which made the list noisy — picking "Warlock: Demon Died" as your Frost Mage's Pet Died sound technically worked but obviously wasn't the design intent.

Generic SFX (Bell, Sonar, RobotBlip, and the rest of the non-voice library) continue to appear in full so any class can fall back to a pure-tone sound. Specs that don't yet ship a class voice pack get a Generic-only dropdown with no orphan "Class TTS" header.

### Unholy Death Knight — Voice Pack and Default Sound Coverage

The Unholy Death Knight module now ships a dedicated set of Ghoul voice cues — four bundled TTS sounds covering every sounded alert: Raise Ghoul, Ghoul in CC, Ghoul on Passive, and Ghoul Not Attacking. Open any sound dropdown on Unholy DK and they appear under "Class TTS". They are now the default sound for every sounded Unholy DK alert; previous sound choices on existing characters are preserved.

Heal Ghoul stays intentionally silent — no clip is bundled. Pet health detection is blocked by the restricted-aura API in M+, raid, and rated PvP, so the cue can't fire reliably, mirroring the Hunter, Warlock, and Frost Mage heal treatments.

### Per-Spec Settings — Independent Configuration

Sound choices, alert toggles, colors, and custom alert text now save independently per spec. Previously, choosing "Hunter: Pet Died" as your Pet Died sound on a Hunter would silently overwrite the demon-pack default that a Warlock spec expected — every per-alert setting was sharing a single account-wide slot regardless of which spec was active. That cross-spec bleed is gone: Hunter, Warlock, Mage, and DK each maintain their own sound dropdowns, toggles, color picks, and custom text, and switching specs no longer disturbs any of them.

What stays shared across all specs, because they are display-level decisions: master enable/disable, alert font and font size, frame position, and the screen-flash effect.

Existing characters with customizations from earlier versions: on first `/reload` after the upgrade, your existing per-alert settings transfer to whichever spec you log in to first. Other specs you haven't activated yet start fresh on the new defaults — which is the correction that lets the new Warlock voice pack actually take effect on Warlock specs and the Hunter pack on Hunters. **Restore Defaults** in the options panel now factory-resets the active spec's per-alert settings (sounds, toggles, colors, custom text) without touching other specs or your global display settings, so wholesale wiping one spec back to its new defaults is a single click.

### Options Panel — Show CC Timer Promoted to Display

The "Show CC Timer" checkbox has moved from each spec's Alert Options section up to the global Display section, sitting underneath Flash Animation. It is now a single account-wide toggle — flipping it once applies to every pet spec. Previously every spec had its own copy of the same checkbox, which made it easy to think you'd disabled the CC timer when you'd only disabled it on one spec. Existing per-spec values are migrated into the new global on first `/reload`.

### Heal Pet Threshold — Default Raised to 50%

The default Heal Pet Threshold for fresh installs is now 50% (was 30%). Existing characters keep whatever value they already had set; clicking **Restore Defaults** on a spec will reset that spec's threshold to the new 50% default along with the other per-spec defaults.

### Warlock — Felguard Taunt Autocast Detection Fix

The "TURN OFF DEMON TAUNT" alert now fires correctly when the Felguard's Threatening Presence autocast is enabled in a group with a tank. Previously the alert only fired for the Voidwalker's Suffering — the Felguard case was looking for the wrong spell ID, so the pet bar scan never matched and the alert silently never appeared. Voidwalker behavior is unchanged.

### Display — Alert Spacing Auto-Scales with Font Size

The vertical spacing between stacked alerts (and the position of the Pet in CC timer beneath the CC alert) now scales with your chosen Font Size. Previously the gaps were fixed in absolute pixels tuned for the 25px default — so at a 10px font, alerts sat with wide empty bands between them that looked orphaned, and at 50px the stack stayed cramped against itself. The slider now adjusts both the text height and the inter-alert gap proportionally, so any font size you pick produces a clean, evenly-spaced stack with no manual tuning needed.

---

## v12.0.24 — May 9, 2026

### All Warlock Specs — "Summon Demon" / "Demon Died" False Alerts In Combat

The "SUMMON DEMON" and "DEMON DIED" alerts no longer fire incorrectly during combat when you are talented into Grimoire of Sacrifice. Previously both alerts could lock on for the rest of the fight in Mythic+, battlegrounds, arenas, or open-world combat — even though the Sacrifice buff was active. The "DEMON DIED" alert specifically fired every time you sacrificed your demon mid-pull, since the brief dead-state during sacrifice was being treated as a real pet death.

Both alerts now stay silent during combat, and for 1.5 seconds afterward to give the buff state time to settle. The alert state then re-evaluates automatically at 1.5s and 2.5s after combat ends without polling anything in between.

The "Sacrifice Demon" alert (the one telling you to sacrifice when you have the talent but no buff yet) is unaffected and still fires the same way out of combat.

**What changed under the hood:** in restricted execution contexts (M+ combat, rated PvP, and certain open-world combat scenarios) the WoW engine masks the Sacrifice buff's spell ID as a secret value, making the buff invisible to addons regardless of which aura API they use — the index walk and `C_UnitAuras.GetPlayerAuraBySpellID` both return as if the buff weren't there. Since direct buff inspection cannot work in those contexts, the talent branches in each Warlock spec's `GetHighestPriorityAlert` (both the no-pet path and the dead-pet path) and the `sacSuppressed` check in `PreEvaluate` now treat any active combat as "buff present" for a Grimoire-of-Sacrifice warlock. A new `state.sacGraceUntil` field, set to `GetTime() + 1.5` on `PLAYER_REGEN_ENABLED` (only when the talent is taken), extends that suppression for 1.5 seconds after combat ends; two `C_Timer.After` one-shots at 1.5s and 2.5s force re-evaluation once the engine has uncovered the aura, so the alert state catches up promptly without any polling. As a small secondary win, the buff scan now tries `GetPlayerAuraBySpellID` as a fast path before falling back to the 40-aura index walk in unrestricted contexts. Applied identically to Affliction, Demonology, and Destruction.

### Options Panel — Brought Up To Suite Standards

The options panel has been rebuilt to match the canonical Nem: Alerts suite layout. Most of these changes are layout polish, but one — the removal of the Alert Text Scale slider — will be visible if you customized it.

- **Alert Text Scale slider removed.** The Display section now controls alert text sizing with the **Font Size** slider alone, matching the rest of the suite. If you previously had Alert Text Scale set to anything other than the default (1.0), your alert text will appear at a different size on first login after this update — adjust **Font Size** up or down to compensate. Your saved scale value is cleared automatically.
- **Alert Font dropdown moved.** The font selector now lives in the **Display** section (right column, beneath the Font Size slider) instead of in Alert Options. Same dropdown, same fonts — just a more sensible home.
- **Sounds section alignment.** The sound dropdown next to each row was sitting 40px too far right. It now lines up with the dropdowns in the other Nem: Alerts addons.
- **Alerts grid spacing.** The alert checkboxes were a few pixels off in column position and a few pixels tight in row spacing. Both now match the suite standard, so the section feels less cramped.
- **Heal Pet Threshold reformatting.** The input is now labeled "Heal Pet Threshold (%)" with the percent baked into the label — the separate "%" suffix is gone. Functionality is unchanged.
- **Alert Options spacing.** Closed the oversized gap between the Heal Pet Threshold row and the eight alert text edit boxes underneath it. The block now sits at the same tightness as the equivalent section in Nem: Healer Alerts.
- **Class-colored text inputs.** Every text input on the options panel — the Heal Pet Threshold field and all eight alert text override boxes in Alert Options — now renders its text in your active spec's class color, matching the slider value field, section borders, and scrollbar thumb. Switching specs retints them automatically.
- **Pixel-level alignment polish.** The Font Size slider and Alert Font dropdown in the Display section nudged a few pixels right so they sit directly above the right column of alert checkboxes. The alert text override boxes in Alert Options shifted similarly so each box's left edge lines up with the checkbox icon directly above it. Nothing functional — the panel just looks cleaner now.
- **Scrollbar bottom flush with Alert Options.** When scrolled all the way down, the bottom of the Alert Options section box now lines up exactly with the bottom of the scrollbar track — the previous ~16px of empty padding below the box is gone. Top edge alignment is unchanged.

**What changed under the hood:** the panel now exposes the canonical `specHelpers` contract (`MakeCheckbox`, `MakeCheckboxAt`, `MakeCheckboxRow`, `MakeCheckboxWithNumeric`, `MakeNumericInput`, `Spacer`) and calls `mod:BuildAlertOptions(box, db, specHelpers)` on the active module, matching the rest of the Nem: Alerts suite. Each pet spec now declares its own `BuildAlertOptions` block that registers the heal pet threshold via `helpers:MakeNumericInput`. The Alert Font dropdown is created once at panel-init time (parented to `displayBox` so hide/show propagates) instead of being rebuilt on every spec change. Saved variables bumped to `ver=3`; one-shot migration scrubs the stale `db.scale` field.

---

## v12.0.23 — May 8, 2026

### All Warlock Specs — Sacrifice Demon Alert Fix

The "SACRIFICE DEMON" alert now fires correctly when you have the Grimoire of Sacrifice talent taken and your demon is still summoned. Previously the alert was silently suppressed as long as your demon was alive — even though the whole point of the talent is that the demon shouldn't be out at all. Affects Affliction, Demonology, and Destruction.

**What changed under the hood:** in the sac-talented branch of each Warlock spec's priority resolver, the heal-pet check was firing first and claiming the display slot with an invisible heal-pet alert (alpha=0 when the pet is healthy), preventing the sacrifice alert from ever rendering. The heal-pet check is now bypassed entirely when Grimoire of Sacrifice is talented — pet health is irrelevant if the demon's purpose is to be sacrificed. Pet death detection (the "DEMON DIED" alert) is unaffected and still fires as before.

### Options Panel — Bottom Button Alignment

The four buttons at the bottom of the options panel (Test, Unlock Frame, Center Position, Restore Defaults) are now all the same width and remain perfectly centered as a group. Previously each button was a different size, which left the row looking uneven and slightly off-center.

### Options Panel — Display Sliders Repositioned

The Alert Text Scale and Font Size sliders in the Display section have moved back to the standard position used by the rest of the Nem: Alerts suite. Previously they sat 40px farther to the right than the matching sliders in Nem: Healer Alerts.

### Options Panel — Scrollbar Color on Spec Change

The thin scrollbar on the right side of the options panel now updates its color to match your active spec's class color when you change specs. Previously the thumb could keep the previous spec's color (or the default cyan) until a UI reload.

---

## v12.0.22 — April 24, 2026

## Core Refactor — NPA / NHA Alignment

Structural refactor to align **Nem: Pet Alerts** and **Nem: Healer Alerts** to a shared core layout. No gameplay behavior changes.

### What changed

- **Database access** — all reads and writes now route through a single internal alias. Behavior is unchanged.
- **Event debouncing** — burst events (e.g. spec change firing multiple events at once) now coalesce into a single re-evaluate instead of one per event.
- **File layout** — sections reorganized to match the canonical NHA structure.
- **`IsFullyImplemented`** moved to sit immediately after `FindActiveModule`.

### Bug fix

- `CreateDisplay` was ignoring the saved frame anchor and hardcoding `CENTER`. The frame still ended up in the right spot because `ApplyDisplaySettings` ran immediately after, but the initial placement could flicker on login for non-center anchors. Fixed.

### Slash command cleanup

- `/npa off` and `/npa toggle` now fully reset alert state instead of just hiding the display.
- Duplicate test-mode teardown logic removed from both commands — both now delegate to `ToggleTest()`.

### Dead code removed

- `CORE_DEFAULTS.alertColors = {}` — redundant; `ActivateModule` always initializes this.

### Spec module contract

- The optional `Debug` hook is now officially documented in the spec module contract.

---

## v12.0.21 — April 22, 2026

## Bug Fix — Spec Detection Broken in Patch 12.0.5

`GetSpecialization()` can return a secret value in certain restricted execution contexts since patch 12.0.5. The previous code passed that value directly into `GetSpecializationInfo()` and then compared the result to a plain number — both operations throw a Lua error when a secret value is involved, causing the addon to fail to identify the active spec on login or spec swap.

### Fix

- `GetSpecID()` now wraps `GetSpecializationInfo()` in `pcall` and checks the return with `issecretvalue()` before using it
- A secondary fallback walks spec slots 1–4 to find a non-secret specID that matches the player's class and a registered module, then verifies the active slot with a second `pcall`
- `FindActiveModule()` wraps the `mod.specID == currentSpecID` comparison in `pcall` as an additional safeguard, so a secret value that slips through `GetSpecID()` fails silently instead of crashing the addon

---

## v12.0.20 — April 19, 2026

## Options Panel — Layout and Spec Cleanup

### Dynamic Section Sizing

The Sounds, Alerts, and Alert Options sections now resize and reposition themselves dynamically based on the active spec's alert count. Sections no longer have hardcoded heights or positions — each section measures its content and the sections below it flow accordingly. The total scroll content height is also recalculated each time, so the scrollbar always reflects the true panel size.

### Frost Mage — Alert Cleanup

Removed two inapplicable alerts from the Frost Mage module:

- **Wake Up Pet** (Hunter only)
- **Taunt** (Hunter/Warlock only)

These were placeholder entries carried over from the shared layout. The Mage module now has 6 clean alerts with updated indices, test slots, defaults, and `healPetAlertIndex`.

### Unholy Death Knight — Alert Cleanup

Removed three inapplicable alerts from the Unholy Death Knight module (`DeathKnightUnholy.lua`):

- **Pet Died** (no reliable Ghoul death detection)
- **Wake Up Pet** (Hunter only)
- **Taunt** (Hunter/Warlock only)

The DK module now has 5 clean alerts with updated indices, test slots, defaults, and `healPetAlertIndex`.

### Subtitle

Updated the options panel subtitle from the explicit class list to: *"Pet status warnings for all pet classes. Type /npa to open this panel."*

---

## v12.0.19 — April 18, 2026

## Options Panel — Alert Options Section (new)

A dedicated fourth section, **Alert Options**, now appears below the Alerts section. The panel is fully scrollable with a slim class-colored scrollbar on the right margin.

### Scrollbar

The options panel now scrolls instead of overflowing the WoW Settings UI boundary. A 4px scrollbar with drag, click-to-jump, and mousewheel support sits in the right margin and only appears when content exceeds the visible area.

### Alert Options Section

- **Font picker** moved here from the Display section
- **Heal Pet Threshold** moved here from sitting inline next to the alert checkbox. The edit box is now class-colored and registered to update with the panel theme
- **Alert text editors** — every alert for the active spec gets a labeled two-column edit box. Edits apply live on focus-lost. Clearing a box resets it to the built-in default. Values are saved per character
- **Restore Defaults button** added as a fourth button alongside Test, Unlock Frame, and Center Position. Resets alert colors, alert texts, font, scale, font size, heal pet threshold, and frame position back to built-in defaults

### Display Section

- Checkboxes (Enable Addon, Flash Animation) shifted to x=8 with 40px row spacing, matching the Sounds section layout
- Display section height tightened to remove excess empty space
- Font picker removed from this section
- Min/max labels removed from both sliders

### Sounds Section

- Dropdowns shifted right to align their left edge with the slider tracks above

### Buttons

- **Reset Position** renamed to **Center Position**
- Four buttons now: Test, Unlock Frame, Center Position, Restore Defaults

---

## v12.0.18 — April 16, 2026

### Changes

- All alerts are now suppressed while the player is resting (in a city or inn)
- Alerts resume immediately upon leaving the resting area
- Registers `PLAYER_UPDATE_RESTING` so the display clears/restores instantly on zone change

---

## v12.0.17 — April 12, 2026

## Options Panel Improvements

- Non-pet specs now show a clean "Spec Not Supported" panel on first click — no more blank panel or flashing options
- All unsupported specs now show the same unified message instead of separate "Class Not Supported" handling
- Options panel uses the default cyan theme for non-pet specs instead of showing class colors

## Code Cleanup

- Removed overlay system — the unsupported-spec panel is now built directly into the UI rather than layered on top
- Removed class-based support checks (`SUPPORTED_CLASSES`, `IsSupportedClass`) — support is now determined entirely by whether a spec module is active
- Slash commands now show a clearer message for unsupported specs

---

## v12.0.16 — April 11, 2026

## Full Spec Support

Nem: Pet Alerts now works on a **per-spec system** instead of grouping support by class. The addon now loads the correct module for your active specialization, making spec swaps cleaner and more accurate.

### Supported Specs

- Beast Mastery Hunter
- Marksmanship Hunter
- Survival Hunter
- Affliction Warlock
- Demonology Warlock
- Destruction Warlock
- Frost Mage
- Unholy Death Knight

### What changed

- The addon now loads the correct alert module based on your active spec
- Switching specs now fully updates the addon immediately
- Each supported spec now has its own independent module
- Internal structure was cleaned up for consistency and easier maintenance
- TOC updated to load all spec files correctly

No settings reset or migration is needed.

---

## v12.0.15 — April 5, 2026

## Quality of Life

- Test mode is now fully disabled for unsupported classes
- Unsupported classes can no longer use addon control slash commands

This prevents confusion and avoids exposing features that do not work for that class.

---

## v12.0.14 — April 5, 2026

## Unsupported Class Improvements

Unsupported classes now get a cleaner and clearer experience.

### New Features

- A **Class Not Supported** message in the options panel
- A visible list of supported classes
- Four new bundled sounds:
  - Bell
  - Lamp
  - Ping
  - Redfox

### Changes

- Unsupported classes now use a cleaner blue panel theme
- Mage and Death Knight option panels now show for all specs in those classes
- The addon now skips unnecessary settings logic on unsupported classes
- Bundled sound list was cleaned up

### Notes

- On first install, unsupported classes are disabled by default
- Existing saved settings on older characters are unchanged

---

## v12.0.13 — March 30, 2026

## Slash Commands

Added chat commands for easier addon control:

- `/npa on`
- `/npa off`
- `/npa toggle`
- `/npa test`
- `/npa status`
- `/npa help`
- `/npa version`

Also added:

- `/petalerts` as a full alias for `/npa`

### Changes

- `/npa` is now the main slash command
- `/nem` was removed to avoid conflicts with future Nem addons
- Slash command behavior now better matches the options panel
- Help text formatting was improved
- Options subtitle updated to reference `/npa`

---

## v12.0.12 — March 27, 2026

## Visual Updates

- Default alert colors were updated for new installs and resets
- Alert order in the right column of the options panel was improved

Existing custom colors are unchanged.

---

## v12.0.11 — March 25, 2026

## New Feature: Pet Not Attacking

Added a new alert that warns when your pet is in combat but not actively attacking. Uses a short grace period to avoid false warnings, resets cleanly when combat ends, and works in M+ and rated PvP.

### New Features

- **Pet Not Attacking** alert and checkbox in the options panel
- Per-class alert text
- Alert layout rebuilt into a cleaner 6-row stack

### Changes

- Test mode now shows complete coverage for all supported classes
- Options panel alert ordering improved
- Heal Pet behavior cleaned up across classes
- Test mode no longer hides frames for spec-gated classes

### Bug Fixes

- Fixed Heal Pet and similar alerts not showing correctly in test mode without a pet active
- Fixed Pet Not Attacking timer keeping stale state between pulls
- Fixed Death Knight test mode showing too few alerts

---

## v12.0.10 — March 24, 2026

## New Features

- Added two new bundled sounds:
  - Bleeper
  - MetalGearSpotted

### Changes

- Wake Up Pet now appears immediately when Play Dead is used
- Wake Up Pet now correctly takes priority over Heal Pet while fake death is active

### Removed

- Heal Pet sound trigger was removed for now

WoW currently restricts safe health value handling in some content, which makes a reliable sound trigger impossible right now.

---

## v12.0.9 — March 23, 2026

## New Features

- **Heal Pet threshold setting**
  - Set the health percent where the alert appears
  - Range: 1-99%
  - Default: 30%
- **Heal Pet alert**
  - Warns when your pet drops below the selected health threshold
- **Pet On Passive alert**
  - Warns when your pet is set to Passive during combat
- **Class-colored options panel**
  - The panel now matches your class theme

### Changes

- The options panel was reorganized into:
  - Display
  - Sounds
  - Alerts

---

## v12.0.8 — March 22, 2026

## Sound Options Update

### New Features

- Sound dropdowns for:
  - Pet CC
  - Pet Died
- Preview buttons for sound testing
- New bundled sounds:
  - RobotBlip
  - SharpPunch
  - Shotgun
  - WaterDrop
- LibSharedMedia sound support

### Changes

- Sound selection is now saved per character

---

## v12.0.7 — March 20, 2026

## Options Panel Upgrade

- Added a font picker with preview
- Added a scale slider
- Added a font size slider
- Redesigned the options panel with cleaner section styling

---

## v12.0.6 — March 18, 2026

## Frame and Positioning Update

### New Features

- AddOn Compartment support
- Draggable alert frame
- Lock / Unlock button
- Reset Position button
- Saved frame position between sessions

### Changes

- Frame position saving is now more reliable across different resolutions

---

## v12.0.5 — March 16, 2026

## Fixes and Background Improvements

### New Features

- Better suppression while mounted, flying, or on flight paths
- Faster Water Elemental death detection
- Locale-safe Warlock taunt spell handling

### Changes

- Warlock taunt detection improved
- Pet alive check cleaned up
- Pet CC detection improved
- Party taunt checking cleaned up

### Bug Fixes

- Fixed false No Pet alerts during travel
- Fixed wrong Felguard taunt spell ID
- Fixed fake death detection crashes
- Fixed Pet In CC triggering on slows and snares
- Fixed Grimoire of Sacrifice wrongly triggering pet death sound

---

## v12.0.4 — March 15, 2026

## Multi-Class Expansion

### New Features

Added support for:

- Warlock
- Frost Mage
- Unholy Death Knight

Also added on-demand tickers for Mage and Death Knight.

### Changes

- Addon renamed to **Nem: Pet Alerts**
- Saved variables renamed to `NemPetAlertsSV`

---

## v12.0.3 — March 13, 2026

## New Features

- Added Pet Died sound: **OhNo.ogg**

---

## v12.0.2 — March 10, 2026

## Bug Fixes

- Fixed a taint crash in `UNIT_SPELLCAST_SUCCEEDED`

---

## v12.0.1 — March 9, 2026

## Bug Fixes

- Fixed a taint crash in fake death detection
- Removed the polling ticker and made detection fully event-driven
- Added bundled sound: **Sonar.ogg**

---

## v12.0.0 — March 7, 2026

## Initial Release

First release of **Nem: Pet Alerts**.

### Included Alerts

- No Pet
- Pet Died
- Pet Fake Death
- Turn Off Autocast Taunt
- Pet In CC

### Included Features

- CC sound
- options panel
- test mode
- draggable frame

### Hunter Support

- Beast Mastery
- Survival
- Marksmanship with Unbreakable Bond
