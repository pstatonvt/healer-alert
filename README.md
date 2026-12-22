![Healer Alert](assets/banner.png)

# Healer Alert

When you're the healer and get stunned, feared, silenced or otherwise can't cast,
Healer Alert tells your group in chat:

> Ashwyn is stunned, unable to cast (4s)

## Features

- Speaks up only when you can't heal: **stuns, fears, incapacitates (polymorph,
  sap, sleep), mind control, silences and healing lockouts**. Roots, snares and
  disarms are ignored, because you can still heal through them
- **Healing lockouts** name the school: when a Kick, Pummel or Counterspell
  locks the school your heals use, it says "Ashwyn is Holy locked, unable to
  cast". A lock on a school you don't heal with (a priest's Shadow, a druid's
  Arcane) is ignored
- Only when you're the healer: your group role if you set one. Without one it
  uses your [Role Lock](https://github.com/pstatonvt/role-lock) role, then your
  talents (most points in Holy, Discipline or Restoration), then your class
  (priest, paladin, druid or shaman). Each character can also be set to Always
  or Never
- Choose the channel: **Say** (default), **Yell**, **Group** (party, raid or
  instance chat, picked for you) or **Off**
- Edit the wording: `{name}`, `{status}` and `{time}` are filled in
- Optional "can cast again" line, and a "healer down" line when you die
- Spam control: one line per crowd control, a minimum gap between lines (8 s by
  default), very short stuns ignored, at most 6 lines a minute, nothing when solo
- On-screen banner with a countdown that also says whether your group was told,
  plus an optional sound
- Choose where it works: dungeons, raids, outdoor groups, battlegrounds (off by
  default), solo (banner only)
- Minimap button (works with button collectors such as Keyring) and a settings
  page under Esc > Options > AddOns

## How it works, and what the game allows

- It speaks up only when you can't heal. Crowd control is read from the game's
  loss-of-control data, the same data behind the "Stunned 3.2" box under your
  character. This client hides which kind it is, so it counts in combat when
  the game also says you've lost control of your character (stun, fear,
  incapacitate, mind control); the line then says "crowd-controlled" without
  a time. **Silences** leave you in control, so they're told apart from roots
  by your heals: when a hidden loss of control makes your heal unusable (and
  not because you're out of mana or in a form), you're silenced. If the game
  doesn't show that, a silence is still caught the moment you try to cast and
  the game says "Can't do that while silenced". Roots, snares and disarms are never
  announced, and neither are portals, elevators or cutscenes (out of combat).
- **Healing lockouts.** When the game says which school is locked, that's
  used. This client hides it, so a lockout is recognised when your own cast is
  interrupted at the same moment a new loss of control starts on you (moving
  or pressing Esc interrupts a cast too, but starts no loss of control). The
  locked school is the one of the spell you were casting: Holy for priests and
  paladins, Nature for druids and shamans, except Mind Blast, Mind Flay, Mind
  Control, Mind Soothe, Mind Vision, Mana Burn and Starfire, which lock a school
  you don't heal with. The game hides the time left, so the line has none; the
  alert ends when that loss of control does.
- The alert banner has an X to close it, never stays up more than 30 seconds
  without a known time, and is cleared by any loading screen.
- The game only allows automatic **/say and /yell inside instances**. Outdoors
  Healer Alert uses party or raid chat instead.
- During **boss fights, Mythic+ and rated PvP**, the game blocks all chat sent by
  addons. Healer Alert checks this first and shows "chat blocked" on the banner
  instead of sending.

## Usage

- `/healeralert` or `/healalert` opens the options window
- `/healeralert on` / `off` turns it on or off for this character
- `/healeralert channel say | yell | group | off`
- `/healeralert mode auto | always | never` sets when this character counts as the healer
- `/healeralert test` previews the banner and message (nothing is sent)
- `/healeralert test send` really sends one sample line
- `/healeralert test lockout` previews a healing lockout line ("Holy locked")
- `/healeralert status` shows what this client allows and what the addon sees
- `/healeralert log` lists the last 30 decisions (sent, blocked, skipped, and why)
- `/healeralert minimap` shows or hides the minimap button
- `/healeralert reset` resets the window and banner positions
- Minimap button: left-click for options, right-click to turn it on or off, drag to move

## Installation

Install from CurseForge, or copy this folder into
`World of Warcraft\<flavor>\Interface\AddOns\HealerAlert`.

## Support

Enjoying it? [Buy me a coffee](https://buymeacoffee.com/pstaton)
