"""Feature tests for Healer Alert on the fake WoW client.

Needs lupa (pip install lupa) and the wow-addon skill harness (or set WOW_HARNESS).
Run: python tests/test_healeralert.py
Passing means the logic works against a fake API; it does not prove the real client behaves the same.
"""
import os
import sys

from lupa import lua51

try:
    sys.stdout.reconfigure(encoding="utf-8", errors="replace")
except Exception:
    pass

HARNESS = os.environ.get("WOW_HARNESS", os.path.expanduser("~/.claude/skills/wow-addon/scripts/wow_harness.lua"))
TOC = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "HealerAlert.toc")
failures = []
all_errors = []


def check(name, cond):
    print(("PASS " if cond else "FAIL ") + name)
    if not cond:
        failures.append(name)


def L(t):
    return [t[i] for i in range(1, len(t) + 1)] if t is not None else []


def session(saved="", scenario="{}", login=True):
    lua = lua51.LuaRuntime(unpack_returned_tuples=True)
    sc = lua.execute("return " + scenario)
    lua.eval("function(h, t, s) local f = assert(loadfile(h)); f(t, s) end")(HARNESS, TOC, sc)
    if saved:
        lua.execute(saved)
    g = lua.globals()
    if login:
        g.Login()
    return lua, g


def done(g):
    all_errors.extend(L(g.ERRORS))


def sent(g):
    return [(s[1], s[2]) for s in L(g.SENT)]


def texts(g):
    return [s[0] for s in sent(g)]


def chat_has(g, text):
    return any(text in line for line in L(g.Chat()))


def log_has(g, text):
    return any(text in line for line in L(g.HealerAlertDB.log))


def shown(f):
    return f is not None and f.IsShown(f)


def healer_in_dungeon(lua, g, size=5, kind="party"):
    g.JoinGroup(size, kind == "raid")
    lua.execute('ROLES.player = "HEALER"')
    g.EnterInstance(kind)
    g.Tick(40)  # past the 3-second pause after entering the world


STUN_LINE = "Tester is stunned, unable to cast (4s)"

# ---------------------------------------------------------------------------
# 1. Fresh install: defaults, hint, settings page, minimap button.
lua, g = session()
g.Tick(60)
db = g.HealerAlertDB
check("default channel is say", db.channel == "say")
check("default gap 8s", db.minGap == 8)
check("lockouts off by default", db.cats.lockout is False and db.cats.stun is True)
check("character on, mode auto", g.HealerAlertCharDB.enabled is True and g.HealerAlertCharDB.mode == "auto")
check("login hint once", chat_has(g, "ready. Type /healeralert"))
check("settings page registered", g.SETTINGS_REGISTERED is True)
mm = g.HealerAlertMinimapButton
check("minimap button with .icon (Keyring)", mm is not None and mm.icon is not None and shown(mm))
check("records the loss-of-control API", db.facts.locApi == "by unit")
done(g)

# 2. Healer in a dungeon gets stunned: /say, banner, sound.
lua, g = session()
healer_in_dungeon(lua, g)
sounds = g.SOUNDS
g.ApplyCC("STUN", 4)
check("stun sends one /say line", sent(g) == [(STUN_LINE, "SAY")])
b = g.HealerAlertBanner
check("banner shown", shown(b))
check("banner says STUNNED", b.title._text == "STUNNED")
check("banner says the group was told", "Told your group (/say)" in b.sub._text)
check("sound played", g.SOUNDS > sounds)
g.Tick(20)
check("banner timer counts down", b.timer._text in ("2.0", "2.1", "1.9"))
g.Tick(25)
check("banner switches to YOU CAN CAST", b.title._text == "YOU CAN CAST")
g.Tick(20)
check("banner hides after", not shown(b))
check("no 'can cast again' by default", len(sent(g)) == 1)
check("decision logged", log_has(g, "start sent to /say"))
done(g)

# 3. Spam control: a second stun inside the 8s gap is not sent; after it, it is.
lua, g = session()
healer_in_dungeon(lua, g)
g.ApplyCC("STUN", 2)
g.Tick(30)
g.ApplyCC("STUN", 2)
check("second stun 3s later not sent", len(sent(g)) == 1)
check("gap logged", log_has(g, "under 8s"))
g.Tick(60)
g.ApplyCC("STUN", 2)
check("stun after the gap is sent", len(sent(g)) == 2)
done(g)

# 4. Chains: weaker CC updates quietly; stronger CC inside the gap isn't repeated.
lua, g = session()
healer_in_dungeon(lua, g)
g.ApplyCC("STUN", 6)
g.Tick(5)
g.ApplyCC("SILENCE", 10)
check("weaker silence during a stun: no new message", len(sent(g)) == 1)
g.ApplyCC("CHARM", 6)
check("mind control inside the gap: not repeated", len(sent(g)) == 1)
check("banner shows the strongest", g.HealerAlertBanner.title._text == "MIND-CONTROLLED")
g.Tick(90)
check("silence still on after the stun: no new message", len(sent(g)) == 1)
done(g)

lua, g = session()
healer_in_dungeon(lua, g)
g.ApplyCC("SILENCE", 20)
g.Tick(90)
g.ApplyCC("STUN", 4)
check("stronger CC after the gap: announced again", texts(g) == ["Tester is silenced, unable to cast (20s)", STUN_LINE])
done(g)

# 5. What counts.
for loc, expect in [("FEAR", "feared"), ("CONFUSE", "incapacitated"), ("CHARM", "mind-controlled"),
                    ("SILENCE", "silenced"), ("PACIFYSILENCE", "silenced"), ("STUN_MECHANIC", "stunned")]:
    lua, g = session()
    healer_in_dungeon(lua, g)
    g.ApplyCC(loc, 5)
    check(f"{loc} announced as {expect}", texts(g) == [f"Tester is {expect}, unable to cast (5s)"])
    done(g)
for loc in ["ROOT", "DISARM", "SCHOOL_INTERRUPT"]:
    lua, g = session()
    healer_in_dungeon(lua, g)
    g.ApplyCC(loc, 5)
    g.Tick(10)
    check(f"{loc} not announced by default", sent(g) == [])
    done(g)
lua, g = session('HealerAlertDB = { cats = { lockout = true } }')
healer_in_dungeon(lua, g)
g.ApplyCC("SCHOOL_INTERRUPT", 4)
check("lockout announced when turned on", texts(g) == ["Tester is locked out, unable to cast (4s)"])
done(g)
lua, g = session('HealerAlertDB = { cats = { stun = false } }')
healer_in_dungeon(lua, g)
g.ApplyCC("STUN", 4)
g.Tick(10)
check("stuns turned off: nothing", sent(g) == [])
done(g)

# 6. Short CC ignored; a longer one right after still counts.
lua, g = session()
healer_in_dungeon(lua, g)
g.ApplyCC("STUN", 1)
g.Tick(2)
check("1s stun ignored", sent(g) == [] and not shown(g.HealerAlertBanner))
g.ApplyCC("FEAR", 6)
check("fear during the short stun is announced", texts(g) == ["Tester is feared, unable to cast (6s)"])
done(g)

# 7. Who counts as the healer.
lua, g = session()
g.JoinGroup(5)
lua.execute('ROLES.player = "DAMAGER"')
g.EnterInstance("party")
g.Tick(40)
g.ApplyCC("STUN", 4)
g.Tick(5)
check("damage role: nothing sent", sent(g) == [])
check("reason logged", log_has(g, "your group role is Damage"))
g.ClearCC()
g.Tick(5)
g.RunSlash("/healeralert mode always")
g.ApplyCC("STUN", 4)
check("mode always: sent", len(sent(g)) == 1)
check("mode saved per character", g.HealerAlertCharDB.mode == "always")
done(g)

lua, g = session('RoleLockCharDB = { role = "HEALER" }')
g.JoinGroup(5)
g.EnterInstance("party")
g.Tick(40)
g.ApplyCC("STUN", 4)
check("no group role, Role Lock says Healer: sent", len(sent(g)) == 1)
done(g)

lua, g = session('RoleLockCharDB = { role = "HEALER" }\nHealerAlertCharDB = { mode = "never" }')
g.JoinGroup(5)
lua.execute('ROLES.player = "HEALER"')
g.EnterInstance("party")
g.Tick(40)
g.ApplyCC("STUN", 4)
check("mode never: nothing", sent(g) == [])
done(g)

# 8. Solo.
lua, g = session('HealerAlertCharDB = { mode = "always" }')
g.EnterInstance("party")
g.Tick(40)
g.ApplyCC("STUN", 4)
check("solo: nothing by default", sent(g) == [] and not shown(g.HealerAlertBanner))
done(g)
lua, g = session('HealerAlertCharDB = { mode = "always" }\nHealerAlertDB = { where = { solo = true } }')
g.Tick(40)
g.ApplyCC("STUN", 4)
check("solo turned on: banner only", sent(g) == [] and shown(g.HealerAlertBanner))
check("banner says solo", "Solo" in g.HealerAlertBanner.sub._text)
done(g)

# 9. Channels: outdoors, raids, Dungeon Finder groups, yell, off.
lua, g = session()
g.JoinGroup(5)
lua.execute('ROLES.player = "HEALER"')
g.Tick(40)
g.ApplyCC("STUN", 4)
check("outdoors: /say goes to party chat", sent(g) == [(STUN_LINE, "PARTY")])
check("nothing refused by the game", L(g.BLOCKED) == [])
done(g)
lua, g = session()
g.JoinGroup(20, True)
lua.execute('ROLES.player = "HEALER"')
g.Tick(40)
g.ApplyCC("STUN", 4)
check("outdoors in a raid: raid chat", sent(g) == [(STUN_LINE, "RAID")])
done(g)
lua, g = session('HealerAlertDB = { channel = "group" }')
lua.execute("GROUP.instanceGroup = true")
healer_in_dungeon(lua, g)
g.ApplyCC("STUN", 4)
check("Dungeon Finder group: instance chat", sent(g) == [(STUN_LINE, "INSTANCE_CHAT")])
done(g)
lua, g = session('HealerAlertDB = { channel = "yell" }')
healer_in_dungeon(lua, g, 20, "raid")
g.ApplyCC("STUN", 4)
check("yell in a raid instance", sent(g) == [(STUN_LINE, "YELL")])
done(g)
lua, g = session('HealerAlertDB = { channel = "pvp" }')
check("junk channel repaired", g.HealerAlertDB.channel == "say")
done(g)
lua, g = session('HealerAlertDB = { channel = "off" }')
healer_in_dungeon(lua, g)
g.ApplyCC("STUN", 4)
check("channel off: banner, no chat", sent(g) == [] and shown(g.HealerAlertBanner))
check("banner says why", "chat is set to Off" in g.HealerAlertBanner.sub._text)
done(g)
lua, g = session()
g.JoinGroup(10)
lua.execute('ROLES.player = "HEALER"')
g.EnterInstance("pvp")
g.Tick(40)
g.ApplyCC("STUN", 4)
check("battlegrounds off by default", sent(g) == [])
done(g)

# 10. Chat lockdown (boss fights): nothing attempted, banner says so.
lua, g = session()
healer_in_dungeon(lua, g)
lua.execute("CHAT_LOCKDOWN = true")
g.ApplyCC("STUN", 4)
check("lockdown: nothing sent", sent(g) == [])
check("lockdown: nothing even tried", L(g.BLOCKED) == [])
check("banner says chat blocked", "chat blocked during boss fight" in g.HealerAlertBanner.sub._text)
check("lockdown recorded", g.HealerAlertDB.facts.lockdownSeen is True)
lua.execute("CHAT_LOCKDOWN = false")
g.Tick(100)
g.ApplyCC("STUN", 4)
check("after lockdown: sent again", len(sent(g)) == 1)
done(g)

# 11. The game blocks /say anyway: switch to group chat for the session.
lua, g = session()
healer_in_dungeon(lua, g)
g.Fire("ADDON_ACTION_BLOCKED", "HealerAlert", "SendChatMessage()")
check("blocked once: player told", chat_has(g, "now go to group chat"))
g.ApplyCC("STUN", 4)
check("then uses party chat", sent(g) == [(STUN_LINE, "PARTY")])
check("blocked recorded", g.HealerAlertDB.facts.blocked == "SendChatMessage()")
g.Fire("ADDON_ACTION_BLOCKED", "SomeOtherAddon", "SendChatMessage()")
done(g)

# 12. Secret values in combat.
lua, g = session(scenario="{ locSecretInCombat = true }")
healer_in_dungeon(lua, g)
g.EnterCombat()
g.ApplyCC("STUN", 4)
check("secret fields: generic wording, no time", texts(g) == ["Tester is crowd-controlled, unable to cast"])
check("secret fields recorded", g.HealerAlertDB.facts.locCombat == "type secret, time secret")
g.Tick(50)
g.Tick(100)
g.ApplyCC("SILENCE", 6)
g.Tick(2)
check("hidden silence: nothing in the first moment", len(sent(g)) == 1)
g.Tick(3)
check("hidden silence: announced as crowd-controlled", texts(g) == ["Tester is crowd-controlled, unable to cast"] * 2)
check("source logged", log_has(g, "(hidden loss of control): announced"))
g.LeaveCombat()
done(g)

# 12a. "Any loss of control" off: the old rule (the control flag must confirm a hidden type).
lua, g = session('HealerAlertDB = { anyLoss = false }', scenario="{ locSecretInCombat = true }")
healer_in_dungeon(lua, g)
g.EnterCombat()
g.ApplyCC("SILENCE", 6)
g.Tick(10)
check("option off: hidden silence alone not guessed", sent(g) == [])
g.UIError("SPELL_FAILED_SILENCED")
check("'Can't do that while silenced' announces it", texts(g) == ["Tester is silenced, unable to cast"])
check("error recorded", g.HealerAlertDB.facts.uiErrorSeen == "silence")
g.Tick(100)
g.ApplyCC("STUN", 4)
check("option off: hidden stun still caught via the control flag", texts(g)[-1:] == ["Tester is crowd-controlled, unable to cast"])
done(g)

# 12a2. The accepted cost, and its limits.
lua, g = session(scenario="{ locSecretInCombat = true }")
healer_in_dungeon(lua, g)
g.EnterCombat()
g.ApplyCC("ROOT", 4)
g.Tick(5)
check("hidden root in combat: announced (type unknown)", texts(g) == ["Tester is crowd-controlled, unable to cast"])
g.Tick(50)
check("hidden root: ends with the entry", log_has(g, "control ended after"))
done(g)
lua, g = session(scenario="{ locSecretInCombat = true }")
healer_in_dungeon(lua, g)
g.ApplyCC("ROOT", 4)
g.Tick(10)
check("readable root out of combat: still ignored", sent(g) == [])
g.ClearCC()
g.EnterCombat()
g.ApplyCC("SCHOOL_INTERRUPT", 0.2)
g.Tick(10)
check("hidden 0.2s blip: not announced", sent(g) == [])
done(g)
lua, g = session('HealerAlertDB = { cats = { stun = false, fear = false, incap = false, charm = false } }',
                 scenario="{ locSecretInCombat = true }")
healer_in_dungeon(lua, g)
g.EnterCombat()
g.ApplyCC("SILENCE", 6)
g.Tick(10)
check("all hard types off: hidden loss not announced", sent(g) == [])
done(g)

lua, g = session(scenario="{ locSecretInCombat = true, locRowSecret = true }")
healer_in_dungeon(lua, g)
g.EnterCombat()
g.ApplyCC("FEAR", 4)
check("whole row secret: still announced", texts(g) == ["Tester is crowd-controlled, unable to cast"])
done(g)

lua, g = session(scenario="{ locCountSecret = true }")
healer_in_dungeon(lua, g)
g.EnterCombat()
g.ApplyCC("STUN", 4)
g.Tick(3)
check("secret count: HasFullControl backup", texts(g) == ["Tester is crowd-controlled, unable to cast"])
check("count secret recorded", g.HealerAlertDB.facts.locCombat == "count secret")
done(g)

lua, g = session(scenario="{ noLossOfControl = true }")
healer_in_dungeon(lua, g)
g.ApplyCC("STUN", 4)
check("no LoC API: nothing in the first instant", sent(g) == [])
g.Tick(3)
check("no LoC API: HasFullControl backup", texts(g) == ["Tester is crowd-controlled, unable to cast"])
check("API recorded absent", g.HealerAlertDB.facts.locApi == "absent")
done(g)

lua, g = session(scenario="{ plainLossOfControl = true }")
healer_in_dungeon(lua, g)
g.ApplyCC("STUN", 4)
check("old non-unit LoC functions work", sent(g) == [(STUN_LINE, "SAY")])
check("API recorded plain", g.HealerAlertDB.facts.locApi == "plain")
done(g)

# 12b. The control flag sticks off with no loss-of-control data (seen in game, 1.0.0).
lua, g = session('HealerAlertDB = { againEnabled = true }', scenario="{ noLossOfControl = true }")
healer_in_dungeon(lua, g)
lua.execute("CONTROL_FLAG_STUCK = true")
g.Tick(3)
check("stuck flag: announced once as crowd-controlled", texts(g) == ["Tester is crowd-controlled, unable to cast"])
g.Tick(200)
check("stuck flag: banner gone after the cap", not shown(g.HealerAlertBanner))
check("stuck flag: no 'can cast again' for a guess", len(sent(g)) == 1)
check("stuck flag: logged", log_has(g, "ignoring it"))
check("stuck flag: recorded", g.HealerAlertDB.facts.controlFlagStuck is not None)
g.Tick(300)
check("stuck flag: not announced again while it stays off", len(sent(g)) == 1)
g.UIError("SPELL_FAILED_STUNNED")
check("stuck flag: a real stun error still announces", texts(g)[-1:] == ["Tester is stunned, unable to cast"])
g.Tick(100)
lua.execute("CONTROL_FLAG_STUCK = false")
g.Tick(5)
lua.execute("CONTROL_FLAG_STUCK = true")
g.Tick(100)
check("flag back on resets: next loss of control counts", texts(g)[-1:] == ["Tester is crowd-controlled, unable to cast"])
done(g)

lua, g = session(scenario="{ noLossOfControl = true }")
healer_in_dungeon(lua, g)
g.ApplyCC("FEAR", 8)
g.Tick(3)
check("long fear by flag alone: announced", len(sent(g)) == 1)
g.Tick(90)
check("fear ends normally before the cap", log_has(g, "control ended after 7.") or log_has(g, "control ended after 8."))
done(g)

lua, g = session()
healer_in_dungeon(lua, g)
g.ApplyCC("ROOT", 4)
g.ApplyCC("STUN", 4)
check("type names recorded", g.HealerAlertDB.facts.locTypesSeen == "ROOT,STUN")
check("count recorded", g.HealerAlertDB.facts.locCountMax == 2)
check("events logged", log_has(g, "game: loss-of-control event") and log_has(g, "game: control lost"))
done(g)

# 13. Can cast again, death.
lua, g = session('HealerAlertDB = { againEnabled = true }')
healer_in_dungeon(lua, g)
g.ApplyCC("STUN", 4)
g.Tick(45)
check("'can cast again' after it ends", texts(g) == [STUN_LINE, "Tester can cast again"])
done(g)
lua, g = session('HealerAlertDB = { againEnabled = true, minDuration = 0 }')
healer_in_dungeon(lua, g)
g.ApplyCC("STUN", 1)
g.Tick(15)
check("no 'can cast again' for a 1s stun", texts(g) == ["Tester is stunned, unable to cast (1s)"])
done(g)

lua, g = session('HealerAlertDB = { againEnabled = true }')
healer_in_dungeon(lua, g)
g.ApplyCC("STUN", 6)
g.Tick(25)
g.Die()
g.Tick(60)
check("death sends the death line", texts(g) == ["Tester is stunned, unable to cast (6s)", "Tester has died, no more heals"])
check("no 'can cast again' after dying", "Tester can cast again" not in texts(g))
g.Fire("PLAYER_DEAD")
check("death not repeated", len(sent(g)) == 2)
g.Revive()
g.Tick(100)
g.Die()
check("next death announced", len(sent(g)) == 3)
done(g)
lua, g = session('HealerAlertDB = { deathEnabled = false }')
healer_in_dungeon(lua, g)
g.Die()
check("death message off", sent(g) == [])
done(g)

# 14. Per-minute cap.
lua, g = session('HealerAlertDB = { minGap = 3, minDuration = 0 }')
healer_in_dungeon(lua, g)
for _ in range(15):
    g.ApplyCC("STUN", 1)
    g.Tick(35)
check("at most 6 messages a minute", len(sent(g)) <= 6)
check("cap logged", log_has(g, "6 messages in the last minute"))
done(g)

# 15. Pauses: loading, taxi, turned off.
lua, g = session()
g.JoinGroup(5)
lua.execute('ROLES.player = "HEALER"')
g.EnterInstance("party")
g.Tick(5)
g.ApplyCC("STUN", 2)
g.Tick(5)
check("nothing in the first 3s after zoning", sent(g) == [])
done(g)
lua, g = session()
healer_in_dungeon(lua, g)
g.SetTaxi(True)
g.Tick(10)
check("flight path doesn't count", sent(g) == [])
g.SetTaxi(False)
g.RunSlash("/healeralert off")
g.ApplyCC("STUN", 4)
g.Tick(5)
check("off: nothing", sent(g) == [])
check("minimap icon dimmed", g.HealerAlertMinimapButton.icon._alpha < 1)
g.Click(g.HealerAlertMinimapButton, "RightButton")
check("right-click turns it back on", g.HealerAlertCharDB.enabled is True)
done(g)

# 16. Templates and the options window.
lua, g = session()
healer_in_dungeon(lua, g)
g.RunSlash("/healeralert")
opt = g.HealerAlertOptions
check("options open", shown(opt))
check("Esc closes it", "HealerAlertOptions" in L(g.UISpecialFrames))
check("preview line shows the message", STUN_LINE in opt.preview._text)
check("active line", "Active" in opt.activeText._text)
box = opt.input_start
g.Type(box, "OOM? No: {name} {status} {time} |cffff0000help|r")
g.Run("focus lost", box._scripts.OnEditFocusLost, box)
check("template saved, pipes removed", g.HealerAlertDB.templates.start == "OOM? No: {name} {status} {time} cffff0000helpr")
g.ApplyCC("STUN", 4)
check("custom template used", texts(g) == ["OOM? No: Tester stunned (4s) cffff0000helpr"])
g.Type(box, "   ")
g.Run("focus lost", box._scripts.OnEditFocusLost, box)
check("empty template restores default", g.HealerAlertDB.templates.start == "{name} is {status}, unable to cast {time}")
for label in ["Include how long", "Say when I can cast again", "Say when I die", "Dungeons", "Raids",
              "Outdoors in a group", "Battlegrounds and arenas", "Solo: on-screen alert only", "Stuns", "Fears",
              "Incapacitates", "Mind control", "Silences", "Interrupt lockouts",
              "Any loss of control when the game hides its type", "Alert banner", "Sound",
              "Minimap button", "Announce on this character"]:
    btn = g.FindButton(label)
    check(f"checkbox '{label}' clickable twice", btn is not None and g.Click(btn) and g.Click(btn))
before = dict(db_channel=g.HealerAlertDB.channel)
g.Click(g.FindButton("Group"))
check("channel segmented: Group", g.HealerAlertDB.channel == "group")
g.Click(g.FindButton("Say"))
g.Click(g.FindButton("Never"))
check("mode segmented: Never", g.HealerAlertCharDB.mode == "never")
g.Click(g.FindButton("Auto"))
sliders = [o for o in L(g.FindAll(lua.eval("function(o) return o._kind == 'Slider' end")))]
check("two sliders", len(sliders) == 2)
sliders[0].SetValue(sliders[0], 12)
sliders[1].SetValue(sliders[1], 2.5)
check("gap slider saves", g.HealerAlertDB.minGap == 12)
check("short slider saves", g.HealerAlertDB.minDuration == 2.5)
g.Click(g.FindButton("Move banner"))
check("move banner shows it", shown(g.HealerAlertBanner) and g.HealerAlertBanner.title._text == "STUNNED")
g.Click(g.FindButton("Done"))
check("done hides it", not shown(g.HealerAlertBanner))
n = len(sent(g))
g.Click(g.FindButton("Preview"))
check("preview sends nothing", len(sent(g)) == n and chat_has(g, "test: \"Tester is stunned"))
g.Tick(100)
g.Click(g.FindButton("Send test"))
check("send test sends one line", len(sent(g)) == n + 1)
g.Click(g.FindButton("Status"))
check("status prints", chat_has(g, "Loss-of-control API"))
g.Click(opt.closeButton)
check("X closes", not shown(opt))
done(g)

# 17. Slash commands.
lua, g = session()
g.Tick(40)
for cmd in ["/healeralert help", "/healeralert status", "/healeralert log", "/healeralert test",
            "/healeralert test send", "/healeralert channel yell", "/healeralert mode always",
            "/healeralert minimap", "/healeralert minimap", "/healeralert reset", "/healalert"]:
    g.RunSlash(cmd)
check("channel command", g.HealerAlertDB.channel == "yell")
check("test send solo explains", chat_has(g, "test not sent: not in a group"))
g.EnterCombat()
g.RunSlash("/healeralert status")
g.LeaveCombat()
done(g)

# 18. Junk saved variables are repaired; reload keeps settings; no secrets saved.
junk = '''HealerAlertDB = { channel = 5, minGap = -4, minDuration = 99, cats = "x", where = { dungeon = "yes", moon = true },
  templates = { start = 123, again = "", bogus = "x" }, log = { 1, "ok", {} }, facts = { a = {}, b = "fine" },
  optionsPosition = { "TOP" }, showBanner = "yes", minimapAngle = 0/0 }
HealerAlertCharDB = { enabled = "no", mode = "sometimes" }'''
lua, g = session(junk)
db = g.HealerAlertDB
check("junk: gap clamped", db.minGap == 3)
check("junk: duration clamped", db.minDuration == 5)
check("junk: cats rebuilt", db.cats.stun is True)
check("junk: where repaired", db.where.dungeon is True and db.where.moon is None)
check("junk: templates", db.templates.start == "{name} is {status}, unable to cast {time}" and db.templates.bogus is None)
check("junk: log keeps strings", L(db.log) == ["ok"])
check("junk: facts keep plain values", db.facts.a is None and db.facts.b == "fine")
check("junk: bad position dropped", db.optionsPosition is None)
check("junk: angle", db.minimapAngle == 225)
check("junk: character repaired", g.HealerAlertCharDB.enabled is True and g.HealerAlertCharDB.mode == "auto")
done(g)

lua, g = session(scenario="{ locSecretInCombat = true }")
healer_in_dungeon(lua, g)
g.EnterCombat()
g.ApplyCC("STUN", 4)
g.Tick(50)
g.LeaveCombat()
g.RunSlash("/healeralert channel group")
saved = g.SaveVariables()
done(g)
lua, g = session(saved)
check("reload keeps channel", g.HealerAlertDB.channel == "group")
check("reload keeps the log", len(L(g.HealerAlertDB.log)) > 0)
done(g)

# ---------------------------------------------------------------------------
print()
if all_errors:
    print(f"FAIL {len(all_errors)} Lua error(s):")
    for e in dict.fromkeys(all_errors):
        print("  " + e)
else:
    print("PASS no Lua errors in any session")
print()
total = len(failures) + (1 if all_errors else 0)
print(f"{total} failure(s)")
sys.exit(1 if total else 0)
