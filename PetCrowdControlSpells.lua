-- GENERATED DATA. Do not hand-edit.
-- Debuff spell IDs for crowd control that players apply, used only to register the
-- pet crowd control voice cue with C_UnitAuras.AddAuraSound.
--
-- Source: DRList-1.0 Spells.lua, retail list, spell list version 82
-- (https://github.com/wardz/DRList-1.0), categories: stun, incapacitate, disorient, root, silence.
--
-- DRList-1.0 is Copyright (C) 2019-2026 Wardz and is used under the MIT License:
--
-- Permission is hereby granted, free of charge, to any person obtaining a copy of this
-- software and associated documentation files (the "Software"), to deal in the Software
-- without restriction, including without limitation the rights to use, copy, modify, merge,
-- publish, distribute, sublicense, and/or sell copies of the Software, and to permit persons
-- to whom the Software is furnished to do so, subject to the following conditions:
--
-- The above copyright notice and this permission notice shall be included in all copies or
-- substantial portions of the Software.
--
-- THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED,
-- INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR
-- PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE
-- FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR
-- OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER
-- DEALINGS IN THE SOFTWARE.

local NPA = _G.NemPetAlerts
if not NPA then return end

NPA.PetCrowdControlSpellIDs = {
    -- stun (49)
    [408] = true, -- Kidney Shot
    [853] = true, -- Hammer of Justice
    [1833] = true, -- Cheap Shot
    [5211] = true, -- Mighty Bash
    [20549] = true, -- War Stomp (Racial, Tauren)
    [24394] = true, -- Intimidation
    [30283] = true, -- Shadowfury
    [46968] = true, -- Shockwave
    [64044] = true, -- Psychic Horror
    [89766] = true, -- Axe Toss
    [91797] = true, -- Monstrous Blow (Mutated Ghoul)
    [91800] = true, -- Gnaw (Ghoul)
    [108194] = true, -- Asphyxiate (Unholy)
    [117526] = true, -- Binding Shot
    [118345] = true, -- Pulverize (Primal Earth Elemental)
    [118905] = true, -- Static Charge (Capacitor Totem)
    [119381] = true, -- Leg Sweep
    [132168] = true, -- Shockwave (Protection)
    [132169] = true, -- Storm Bolt
    [145047] = true, -- Shockwave (Proving Grounds PvE)
    [163505] = true, -- Rake (Prowl)
    [171017] = true, -- Meteor Strike (Infernal)
    [171018] = true, -- Meteor Strike (Abyssal)
    [179057] = true, -- Chaos Nova
    [199085] = true, -- Warpath
    [200166] = true, -- Metamorphosis (PvE stun effect)
    [200200] = true, -- Holy Word: Chastise Censure
    [202244] = true, -- Overrun
    [202346] = true, -- Double Barrel
    [203123] = true, -- Maim
    [205630] = true, -- Illidan's Grasp (Primary effect)
    [208618] = true, -- Illidan's Grasp (Secondary effect)
    [210141] = true, -- Zombie Explosion
    [211881] = true, -- Fel Eruption
    [221562] = true, -- Asphyxiate (Blood)
    [255723] = true, -- Bull Rush (Racial, Highmountain Tauren)
    [255941] = true, -- Wake of Ashes
    [287254] = true, -- Dead of Winter
    [305485] = true, -- Lightning Lasso
    [325321] = true, -- Wild Hunt's Charge
    [332423] = true, -- Sparkling Driftglobe Core (Kyrian Covenant)
    [357021] = true, -- Consecutive Concussion
    [372245] = true, -- Terror of the Skies
    [377048] = true, -- Absolute Zero (Breath of Sindragosa)
    [385954] = true, -- Shield Charge
    [389831] = true, -- Snowdrift
    [408544] = true, -- Seismic Slam
    [458605] = true, -- Leg Sweep 2
    [1234195] = true, -- Void Nova
    -- incapacitate (50)
    [99] = true, -- Incapacitating Roar
    [118] = true, -- Polymorph
    [710] = true, -- Banish
    [1776] = true, -- Gouge
    [2637] = true, -- Hibernate
    [3355] = true, -- Freezing Trap
    [6770] = true, -- Sap
    [6789] = true, -- Mortal Coil
    [9484] = true, -- Shackle Undead
    [20066] = true, -- Repentance
    [28271] = true, -- Polymorph (Turtle)
    [28272] = true, -- Polymorph (Pig)
    [51514] = true, -- Hex
    [61025] = true, -- Polymorph (Snake)
    [61305] = true, -- Polymorph (Black Cat)
    [61721] = true, -- Polymorph (Rabbit)
    [61780] = true, -- Polymorph (Turkey)
    [82691] = true, -- Ring of Frost
    [107079] = true, -- Quaking Palm (Racial, Pandaren)
    [115078] = true, -- Paralysis
    [126819] = true, -- Polymorph (Porcupine)
    [161353] = true, -- Polymorph (Polar Bear Cub)
    [161354] = true, -- Polymorph (Monkey)
    [161355] = true, -- Polymorph (Penguin)
    [161372] = true, -- Polymorph (Peacock)
    [196942] = true, -- Hex (Voodoo Totem)
    [197214] = true, -- Sundering
    [198909] = true, -- Song of Chi-ji
    [200196] = true, -- Holy Word: Chastise
    [203337] = true, -- Freezing Trap (Honor talent)
    [210873] = true, -- Hex (Raptor)
    [211004] = true, -- Hex (Spider)
    [211010] = true, -- Hex (Snake)
    [211015] = true, -- Hex (Cockroach)
    [213691] = true, -- Scatter Shot
    [217832] = true, -- Imprison
    [221527] = true, -- Imprison (Honor talent)
    [269352] = true, -- Hex (Skeletal Hatchling)
    [277778] = true, -- Hex (Zandalari Tendonripper)
    [277784] = true, -- Hex (Wicker Mongrel)
    [277787] = true, -- Polymorph (Baby Direhorn)
    [277792] = true, -- Polymorph (Bumblebee)
    [309328] = true, -- Hex (Living Honey)
    [321395] = true, -- Polymorph (Mawrat)
    [357768] = true, -- Paralysis 2 (Perpetual Paralysis?)
    [378441] = true, -- Time Stop
    [383121] = true, -- Mass Polymorph
    [391622] = true, -- Polymorph (Duck)
    [460396] = true, -- Polymorph (Mosswool)
    [461489] = true, -- Polymorph (Mosswool) 2
    -- disorient (24)
    [605] = true, -- Mind Control
    [1513] = true, -- Scare Beast
    [2094] = true, -- Blind
    [5246] = true, -- Intimidating Shout
    [5484] = true, -- Howl of Terror
    [6358] = true, -- Seduction (Succubus)
    [8122] = true, -- Psychic Scream
    [10326] = true, -- Turn Evil
    [31661] = true, -- Dragon's Breath
    [33786] = true, -- Cyclone
    [105421] = true, -- Blinding Light
    [118699] = true, -- Fear
    [130616] = true, -- Fear (Horrify)
    [202274] = true, -- Hot Trub
    [205364] = true, -- Dominate Mind
    [207167] = true, -- Blinding Sleet
    [207685] = true, -- Sigil of Misery
    [261589] = true, -- Seduction (Grimoire of Sacrifice)
    [316593] = true, -- Intimidating Shout (Menace Main Target)
    [316595] = true, -- Intimidating Shout (Menace Other Targets)
    [324263] = true, -- Sulfuric Emission (Soulbind Ability)
    [331866] = true, -- Agent of Chaos (Venthyr Covenant)
    [353084] = true, -- Ring of Fire
    [360806] = true, -- Sleep Walk
    -- root (26)
    [122] = true, -- Frost Nova
    [339] = true, -- Entangling Roots
    [33395] = true, -- Freeze
    [39965] = true, -- Frost Grenade (Item)
    [55536] = true, -- Frostweave Net (Item)
    [64695] = true, -- Earthgrab (Totem effect)
    [75148] = true, -- Embersilk Net (Item)
    [102359] = true, -- Mass Entanglement
    [114404] = true, -- Void Tendril's Grasp
    [116706] = true, -- Disable
    [162480] = true, -- Steel Trap
    [170855] = true, -- Entangling Roots (Nature's Grasp)
    [199042] = true, -- Thunderstruck (Protection PvP Talent)
    [201158] = true, -- Super Sticky Tar
    [204085] = true, -- Deathchill (Chains of Ice)
    [212638] = true, -- Tracker's Net
    [233395] = true, -- Deathchill (Remorseless Winter)
    [235963] = true, -- Entangling Roots (Earthen Grasp)
    [268966] = true, -- Hooked Deep Sea Net (Item)
    [324382] = true, -- Clash
    [342375] = true, -- Tormenting Backlash (Torghast PvE)
    [355689] = true, -- Landslide
    [378760] = true, -- Frostbite
    [386770] = true, -- Freezing Cold
    [393456] = true, -- Entrapment (Tar Trap)
    [454787] = true, -- Ice Prison
    -- silence (12)
    [1330] = true, -- Garrote
    [15487] = true, -- Silence
    [47476] = true, -- Strangulate
    [196364] = true, -- Unstable Affliction Silence Effect
    [202933] = true, -- Spider Sting
    [204490] = true, -- Sigil of Silence
    [217824] = true, -- Shield of Virtue
    [354831] = true, -- Wailing Arrow 1
    [355596] = true, -- Wailing Arrow 2
    [356727] = true, -- Spider Venom
    [374776] = true, -- Tightening Grasp
    [410065] = true, -- Reactive Resin
}
