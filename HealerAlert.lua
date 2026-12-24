local ADDON_NAME = ...
local ADDON_TITLE = "Healer Alert"

-- Healer Alert: when you're the healer and lose the ability to cast (stun, fear,
-- incapacitate, mind control, silence), tell the group in chat.
--
-- Client notes (Forever, 12.x engine; see README "How it works"):
--  * COMBAT_LOG_EVENT_UNFILTERED is forbidden on this client: never named here.
--  * Auras raise errors in combat, so they aren't used.
--  * Loss of control comes from C_LossOfControl; any field may be secret in
--    combat, so every read goes through Field() and secrets are never compared.
--  * Chat: SAY/YELL need a key press outdoors (we switch to group chat there),
--    and all addon chat is blocked during C_ChatInfo.InChatMessagingLockdown().

-------------------------------------------------------------------------------
-- Style
-------------------------------------------------------------------------------
local FONT = STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF"
local FLAT = "Interface\\Buttons\\WHITE8x8"
local MEDIA = "Interface\\AddOns\\" .. ADDON_NAME .. "\\media\\"

local ACCENT = { 1.00, 0.49, 0.04 }
local DANGER = { 0.85, 0.25, 0.25 }
local GOOD = { 0.32, 0.86, 0.42 }
local PANEL_BG = { 0.06, 0.06, 0.07, 0.97 }
local PANEL_BORDER = { 0, 0, 0, 1 }
local HEADER_BG = { 0.10, 0.10, 0.12, 1 }
local WIDGET_BG = { 0.13, 0.13, 0.15, 1 }
local WIDGET_BORDER = { 0.30, 0.30, 0.32, 1 }
local INPUT_BG = { 0.03, 0.03, 0.04, 1 }
local TEXT_MAIN = { 0.92, 0.92, 0.92 }
local TEXT_DIM = { 0.58, 0.58, 0.62 }

-------------------------------------------------------------------------------
-- Game data
-------------------------------------------------------------------------------
-- Loss-of-control types that stop casting, by our own category.
-- Roots, snares, disarms and melee-only pacify are ignored: you can still heal.
local LOC_CATEGORY = {
    STUN = "stun", STUN_MECHANIC = "stun",
    FEAR = "fear", FEAR_MECHANIC = "fear",
    CONFUSE = "incap",
    CHARM = "charm", POSSESS = "charm",
    SILENCE = "silence", PACIFYSILENCE = "silence",
    SCHOOL_INTERRUPT = "lockout",
}
local CATEGORY_ORDER = { "stun", "fear", "incap", "charm", "silence", "lockout" }
local CATEGORY_INFO = {
    stun = { label = "Stuns", word = "stunned", rank = 5,
        tip = "Stuns, including Hammer of Justice, War Stomp and knockdowns." },
    fear = { label = "Fears", word = "feared", rank = 4, tip = "Fears and horrors: you run around out of control." },
    incap = { label = "Incapacitates", word = "incapacitated", rank = 3,
        tip = "Polymorph, Sap, Gouge, sleeps and other effects that stop you until they break." },
    charm = { label = "Mind control", word = "mind-controlled", rank = 6,
        tip = "Mind control and charms: you fight for the enemy." },
    silence = { label = "Silences", word = "silenced", rank = 2, tip = "Silences: you can move but can't cast." },
    lockout = { label = "Healing lockouts", word = "locked out", rank = 0,
        tip = "An interrupt (Kick, Pummel, Counterspell...) locks the school of the spell you were casting.\n" ..
            "When that's the school your heals use (Holy for priests and paladins, Nature for druids\n" ..
            "and shamans), it says so, like \"Holy locked\". A lock on another school, such as a priest's\n" ..
            "Shadow, is ignored: you can still heal." },
    unknown = { word = "crowd-controlled", rank = 1 },
}
-- Spell schools (bit flags), named with the game's own words when it has them.
local SCHOOLS = {
    { bit = 1, key = "STRING_SCHOOL_PHYSICAL", name = "Physical" },
    { bit = 2, key = "STRING_SCHOOL_HOLY", name = "Holy" },
    { bit = 4, key = "STRING_SCHOOL_FIRE", name = "Fire" },
    { bit = 8, key = "STRING_SCHOOL_NATURE", name = "Nature" },
    { bit = 16, key = "STRING_SCHOOL_FROST", name = "Frost" },
    { bit = 32, key = "STRING_SCHOOL_SHADOW", name = "Shadow" },
    { bit = 64, key = "STRING_SCHOOL_ARCANE", name = "Arcane" },
}
local SCHOOL_HOLY, SCHOOL_NATURE, SCHOOL_SHADOW, SCHOOL_ARCANE = 2, 8, 32, 64
-- The school each healing class heals with: a lock on it means no heals until it ends.
local HEAL_SCHOOL = { PRIEST = SCHOOL_HOLY, PALADIN = SCHOOL_HOLY, DRUID = SCHOOL_NATURE, SHAMAN = SCHOOL_NATURE }
-- Spells with a cast time that healers cast outside their healing school (English names).
-- When the game hides the locked school, the interrupted spell tells us; anything not
-- listed is taken to be in the healing school.
local OFF_SCHOOL_SPELLS = {
    ["Mind Blast"] = SCHOOL_SHADOW, ["Mind Flay"] = SCHOOL_SHADOW, ["Mind Control"] = SCHOOL_SHADOW,
    ["Mind Soothe"] = SCHOOL_SHADOW, ["Mind Vision"] = SCHOOL_SHADOW, ["Mana Burn"] = SCHOOL_ARCANE,
    ["Starfire"] = SCHOOL_ARCANE,
}
-- The game's own "Can't do that while ..." errors, a late backup when loss of control can't be read.
local UI_ERROR_CATEGORY = {
    SPELL_FAILED_SILENCED = "silence", SPELL_FAILED_STUNNED = "stun", SPELL_FAILED_CONFUSED = "incap",
    SPELL_FAILED_FLEEING = "fear", SPELL_FAILED_CHARMED = "charm",
}

local CHANNEL_CHOICES = {
    { label = "Say", value = "say", tooltip = "/say: everyone nearby sees it, also as a speech bubble.\nOutdoors the game only allows /say from a key press, so it goes to group chat there." },
    { label = "Yell", value = "yell", tooltip = "/yell: a wider area than /say.\nOutdoors it goes to group chat instead, like /say." },
    { label = "Group", value = "group", tooltip = "Party, raid or instance chat, whichever your group uses." },
    { label = "Off", value = "off", tooltip = "Nothing in chat: only the on-screen alert." },
}
local MODE_CHOICES = {
    { label = "Auto", value = "auto", tooltip = "You count as the healer when your group role is Healer.\nWith no group role: Role Lock's role if you have Role Lock,\nthen your talents (most points in a healing tree),\nthen your class (priest, paladin, druid or shaman)." },
    { label = "Always", value = "always", tooltip = "Always treat this character as the healer." },
    { label = "Never", value = "never", tooltip = "Never treat this character as the healer." },
}

-------------------------------------------------------------------------------
-- Saved variables
-------------------------------------------------------------------------------
local DEFAULT_TEMPLATES = {
    start = "{name} is {status}, unable to cast {time}",
    again = "{name} can cast again",
    death = "{name} has died, no more heals",
}

-- Account-wide: HealerAlertDB
local DEFAULTS = {
    optionsScale = 115,
    channel = "say",
    includeTime = true,
    againEnabled = false,
    deathEnabled = true,
    minGap = 8,          -- seconds between messages
    minDuration = 1.5,   -- ignore shorter crowd control when its length is known
    showBanner = true,
    playSound = true,
    showMinimap = true,
    minimapAngle = 225,
    cats = { stun = true, fear = true, incap = true, charm = true, silence = true, lockout = true },
    where = { dungeon = true, raid = true, outdoors = true, pvp = false, solo = false },
}
-- Per character: HealerAlertCharDB = { enabled = true, mode = "auto", hinted = true }

local BOOLEANS = { "includeTime", "againEnabled", "deathEnabled", "showBanner", "playSound", "showMinimap" }
local LIMITS = { minGap = { 3, 30 }, minDuration = { 0, 5 } }
local WHERE_KEYS = { "dungeon", "raid", "outdoors", "pvp", "solo" }
local LOG_SIZE = 30
local TEMPLATE_MAX = 200

local db, charDB

local function IsNumber(v)
    return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

local function IsChoice(list, v)
    for _, c in ipairs(list) do
        if c.value == v then return true end
    end
    return false
end

local function SanitizePosition(p)
    if type(p) ~= "table" or type(p[1]) ~= "string" or not IsNumber(p[3]) or not IsNumber(p[4]) then
        return nil
    end
    return { p[1], type(p[2]) == "string" and p[2] or p[1], p[3], p[4] }
end

local function SanitizeBoolTable(t, defaults)
    if type(t) ~= "table" then t = {} end
    for k, v in pairs(defaults) do
        if type(t[k]) ~= "boolean" then t[k] = v end
    end
    for k in pairs(t) do
        if defaults[k] == nil then t[k] = nil end
    end
    return t
end

local function CleanTemplate(s)
    if type(s) ~= "string" then return nil end
    s = s:gsub("|", ""):gsub("[\r\n\t]", " "):gsub("^%s+", ""):gsub("%s+$", "")
    if s == "" then return nil end
    if #s > TEMPLATE_MAX then s = s:sub(1, TEMPLATE_MAX) end
    return s
end

local function SanitizeDB(d)
    d.anyLoss = nil -- 1.0.2's "any hidden loss of control" rule is gone (it announced roots)
    if not IsChoice(CHANNEL_CHOICES, d.channel) then d.channel = DEFAULTS.channel end
    for _, key in ipairs(BOOLEANS) do
        if type(d[key]) ~= "boolean" then d[key] = DEFAULTS[key] end
    end
    for key, r in pairs(LIMITS) do
        d[key] = IsNumber(d[key]) and math.max(r[1], math.min(r[2], d[key])) or DEFAULTS[key]
    end
    d.minimapAngle = IsNumber(d.minimapAngle) and (d.minimapAngle % 360) or DEFAULTS.minimapAngle
    d.cats = SanitizeBoolTable(d.cats, DEFAULTS.cats)
    d.where = SanitizeBoolTable(d.where, DEFAULTS.where)
    if type(d.templates) ~= "table" then d.templates = {} end
    for k, v in pairs(DEFAULT_TEMPLATES) do
        d.templates[k] = CleanTemplate(d.templates[k]) or v
    end
    for k in pairs(d.templates) do
        if not DEFAULT_TEMPLATES[k] then d.templates[k] = nil end
    end
    d.optionsScale = IsNumber(d.optionsScale) and math.max(80, math.min(175, math.floor(d.optionsScale + 0.5))) or DEFAULTS.optionsScale
    d.optionsPosition = SanitizePosition(d.optionsPosition)
    d.bannerPosition = SanitizePosition(d.bannerPosition)
    -- The decision log and client facts: plain strings, numbers and booleans only.
    local log = {}
    if type(d.log) == "table" then
        for _, line in ipairs(d.log) do
            if type(line) == "string" then log[#log + 1] = line:sub(1, 200) end
        end
    end
    while #log > LOG_SIZE do table.remove(log, 1) end
    d.log = log
    local facts = {}
    if type(d.facts) == "table" then
        for k, v in pairs(d.facts) do
            local t = type(v)
            if type(k) == "string" and (t == "string" or t == "boolean" or (t == "number" and IsNumber(v))) then
                facts[k] = (t == "string") and v:sub(1, 200) or v
            end
        end
    end
    d.facts = facts
end

local function SanitizeCharDB(c)
    if type(c.enabled) ~= "boolean" then c.enabled = true end
    if not IsChoice(MODE_CHOICES, c.mode) then c.mode = "auto" end
    if type(c.hinted) ~= "boolean" then c.hinted = nil end
end

local function LoadSaved()
    if type(HealerAlertDB) ~= "table" then HealerAlertDB = {} end
    for k, v in pairs(DEFAULTS) do
        if HealerAlertDB[k] == nil and type(v) ~= "table" then HealerAlertDB[k] = v end
    end
    db = HealerAlertDB
    SanitizeDB(db)
    if type(HealerAlertCharDB) ~= "table" then HealerAlertCharDB = {} end
    charDB = HealerAlertCharDB
    SanitizeCharDB(charDB)
end

-------------------------------------------------------------------------------
-- Chat, errors and the decision log
-------------------------------------------------------------------------------
local function Print(msg)
    print("|cffff7d0a" .. ADDON_TITLE .. "|r: " .. msg)
end

local reportedErrors = 0
local function ReportError(err)
    if reportedErrors >= 3 then return end
    reportedErrors = reportedErrors + 1
    Print("error (please report it): " .. tostring(err))
end

local function Safe(fn, ...)
    local ok, err = pcall(fn, ...)
    if not ok then ReportError(err) end
    return ok
end

local function Stamp()
    if type(date) == "function" then
        local ok, s = pcall(date, "%H:%M:%S")
        if ok and type(s) == "string" then return s end
    end
    return string.format("%.1f", GetTime())
end

-- One line per decision, kept in saved variables so a session can be checked afterwards.
local function Log(text)
    if not db then return end
    db.log[#db.log + 1] = Stamp() .. " " .. text
    while #db.log > LOG_SIZE do table.remove(db.log, 1) end
end

local function Fact(key, value)
    if db then db.facts[key] = value end
end

-------------------------------------------------------------------------------
-- Reading the client safely
-------------------------------------------------------------------------------
local function IsSecret(v)
    if issecretvalue then
        local ok, s = pcall(issecretvalue, v)
        if ok and s == true then return true end
    end
    if issecrettable then
        local ok, s = pcall(issecrettable, v)
        if ok and s == true then return true end
    end
    return false
end

-- t[key] as a plain value plus "ok", or nil plus "secret" (a secret table or value).
local function Field(t, key)
    if t == nil then return nil, "ok" end
    if IsSecret(t) then return nil, "secret" end
    local ok, v = pcall(function() return t[key] end)
    if not ok or IsSecret(v) then return nil, "secret" end
    return v, "ok"
end

-- fn(...) as a plain boolean, or nil when absent, raising or secret.
local function SafeBool(fn, ...)
    if type(fn) ~= "function" then return nil end
    local ok, v = pcall(fn, ...)
    if not ok or IsSecret(v) then return nil end
    return v and true or false
end

local function InCombat()
    return SafeBool(InCombatLockdown) or false
end

local function PlayerName()
    local ok, n = pcall(UnitName, "player")
    if ok and type(n) == "string" and not IsSecret(n) and n ~= "" then return n end
    return nil
end

local function InGroup(category)
    if not IsInGroup then return false end
    return SafeBool(IsInGroup, category) or false
end

local function InRaid()
    return IsInRaid and (SafeBool(IsInRaid) or false) or false
end

local function InInstance()
    if not IsInInstance then return false, "none" end
    local ok, inside, kind = pcall(IsInInstance)
    if not ok or IsSecret(inside) or IsSecret(kind) then return false, "none" end
    return inside and true or false, type(kind) == "string" and kind or "none"
end

local function PlayerClass()
    if type(UnitClass) ~= "function" then return nil end
    local ok, _, file = pcall(UnitClass, "player")
    if ok and type(file) == "string" and not IsSecret(file) then return file end
    return nil
end

-- The school this character heals with, or nil for a class with no heals of its own.
local function HealSchool()
    return HEAL_SCHOOL[PlayerClass() or ""]
end

local function HasBit(mask, b)
    return math.floor(mask / b) % 2 == 1
end

-- "Holy", "Holy and Shadow"; nil when the mask names no school or more than two.
local function SchoolNames(mask)
    if not IsNumber(mask) or mask <= 0 then return nil end
    local names = {}
    for _, s in ipairs(SCHOOLS) do
        if HasBit(mask, s.bit) then
            local n = rawget(_G, s.key)
            names[#names + 1] = (type(n) == "string" and n ~= "" and not IsSecret(n)) and n or s.name
        end
    end
    if #names == 0 or #names > 2 then return nil end
    return table.concat(names, " and ")
end

-- "Holy locked", or nil when the school can't be named.
local function LockWord(mask)
    local names = SchoolNames(mask)
    return names and (names .. " locked") or nil
end

-- A spell's name from its ID, or nil when it can't be read.
local function SpellName(id)
    if type(id) ~= "number" or IsSecret(id) then return nil end
    local fn = C_Spell and C_Spell.GetSpellName
    local ok, name = false, nil
    if type(fn) == "function" then
        ok, name = pcall(fn, id)
    elseif type(GetSpellInfo) == "function" then
        ok, name = pcall(GetSpellInfo, id)
    end
    if ok and type(name) == "string" and not IsSecret(name) and name ~= "" then return name end
    return nil
end

local LE_INSTANCE = LE_PARTY_CATEGORY_INSTANCE or 2
local LE_HOME = LE_PARTY_CATEGORY_HOME or 1

-------------------------------------------------------------------------------
-- Am I the healer, and should the addon speak here?
-------------------------------------------------------------------------------
local ROLE_LABEL = { HEALER = "Healer", TANK = "Tank", DAMAGER = "Damage" }

local function GroupRole()
    if not UnitGroupRolesAssigned then return nil end
    local ok, r = pcall(UnitGroupRolesAssigned, "player")
    if ok and type(r) == "string" and not IsSecret(r) and ROLE_LABEL[r] then return r end
    return nil
end

-- Role Lock's saved role for this character, when Role Lock is installed.
local function RoleLockRole()
    local c = rawget(_G, "RoleLockCharDB")
    if type(c) ~= "table" then return nil end
    local r = rawget(c, "role")
    return ROLE_LABEL[r] and r or nil
end

-- Talents. On Forever a group role is only ever set by hand, and most players never set
-- one, so without this the addon stayed quiet for nearly everyone. Each class has one
-- talent tree split into groups (the old talent tabs); the group with the most points is
-- your spec. These are the game's IDs for the healing groups.
local HEALING_TALENT_GROUPS = {
    [11340] = "Restoration", -- druid
    [11486] = "Holy",        -- paladin
    [11608] = "Discipline",  -- priest
    [11615] = "Holy",        -- priest
    [11362] = "Restoration", -- shaman
}
local talentRole, talentNote -- "HEALER" / "OTHER" / nil (no points or unreadable), and a reason
local talentsStale = true

-- fn(...) as a plain value, or nil when absent, raising or secret.
local function SafeCall(fn, ...)
    if type(fn) ~= "function" then return nil end
    local ok, v = pcall(fn, ...)
    if not ok or IsSecret(v) then return nil end
    return v
end

-- "HEALER" or "OTHER" from the talent group with the most points, plus a reason;
-- nil plus a reason when there are no points or the client doesn't say.
local function ReadTalentRole()
    local ct, tr = rawget(_G, "C_ClassTalents"), rawget(_G, "C_Traits")
    if type(ct) ~= "table" or type(tr) ~= "table" then return nil, "no talent API" end
    local configID = SafeCall(ct.GetActiveConfigID)
    if type(configID) ~= "number" then return nil, "talents not loaded" end
    local trees = Field(SafeCall(tr.GetConfigInfo, configID), "treeIDs")
    local treeID = type(trees) == "table" and Field(trees, 1) or nil
    if type(treeID) ~= "number" then return nil, "no talent tree" end
    local groups = SafeCall(tr.GetGroupDisplayInfoByTreeID, treeID)
    local ids = {}
    if type(groups) == "table" then
        for i = 1, math.min(#groups, 20) do
            local id = Field(groups[i], "groupID")
            if type(id) == "number" then ids[#ids + 1] = id end
        end
    end
    if #ids == 0 then return nil, "no talent groups" end
    local spentList = SafeCall(tr.GetGroupCurrencyInfo, configID, ids)
    if type(spentList) ~= "table" then return nil, "talent points unreadable" end
    local bestID, bestSpent = nil, 0
    for i = 1, math.min(#spentList, 20) do
        local info = spentList[i]
        local id = Field(info, "traitNodeGroupID")
        local currencies = Field(info, "currencyInfos")
        local spent = Field(type(currencies) == "table" and Field(currencies, 1) or nil, "spent")
        if type(id) == "number" and IsNumber(spent) and spent > 0
            and (spent > bestSpent or (spent == bestSpent and id < bestID)) then
            bestID, bestSpent = id, spent
        end
    end
    if not bestID then return nil, "no talent points spent" end
    if HEALING_TALENT_GROUPS[bestID] then return "HEALER", HEALING_TALENT_GROUPS[bestID] .. " talents" end
    return "OTHER", "talents not in a healing tree"
end

-- Talents are read out of combat and kept; a change in combat is read when combat ends.
local function RefreshTalents()
    if InCombat() then
        talentsStale = true
        return
    end
    talentsStale = false
    local ok, role, note = pcall(ReadTalentRole)
    if not ok then role, note = nil, "talent read failed" end
    talentRole, talentNote = role, note
    Fact("talents", tostring(role or "none") .. ": " .. tostring(note))
end

-- true/false plus a short reason.
local function IsHealer()
    if charDB.mode == "always" then return true, "healer mode Always" end
    if charDB.mode == "never" then return false, "healer mode is Never" end
    local g = InGroup() and GroupRole() or nil
    if g == "HEALER" then return true, "group role Healer" end
    if g then return false, "your group role is " .. ROLE_LABEL[g] end
    local rl = RoleLockRole()
    if rl == "HEALER" then return true, "Role Lock role Healer" end
    if rl then return false, "your Role Lock role is " .. ROLE_LABEL[rl] end
    if talentsStale then RefreshTalents() end
    if talentRole == "HEALER" then return true, talentNote end
    if talentRole == "OTHER" then return false, "your " .. talentNote end
    if HEAL_SCHOOL[PlayerClass() or ""] then return true, "healing class" end
    return false, "not a healing class (set Healer to Always to use it anyway)"
end

-- active, reason, solo
local function Context()
    if not charDB.enabled then return false, "turned off on this character", false end
    local healer, why = IsHealer()
    if not healer then return false, why, false end
    if not InGroup() then
        if db.where.solo then return true, "solo: on-screen alert only", true end
        return false, "solo", false
    end
    local inside, kind = InInstance()
    if inside then
        if kind == "raid" then
            if db.where.raid then return true, "healer in a raid", false end
            return false, "raids are turned off", false
        elseif kind == "pvp" or kind == "arena" then
            if db.where.pvp then return true, "healer in PvP", false end
            return false, "battlegrounds and arenas are turned off", false
        end
        if db.where.dungeon then return true, "healer in a dungeon", false end
        return false, "dungeons are turned off", false
    end
    if db.where.outdoors then return true, "healer in a group outdoors", false end
    return false, "outdoor groups are turned off", false
end

-------------------------------------------------------------------------------
-- Chat channel and sending
-------------------------------------------------------------------------------
local CHANNEL_LABEL = { SAY = "/say", YELL = "/yell", PARTY = "party chat", RAID = "raid chat",
    INSTANCE_CHAT = "instance chat" }
local blockedThisSession = {} -- chat types the game blocked for us; skipped until /reload

local function GroupChannel()
    if InGroup(LE_INSTANCE) then return "INSTANCE_CHAT" end
    if InRaid() then return "RAID" end
    if InGroup(LE_HOME) or InGroup() then return "PARTY" end
    return nil
end

-- chatType or nil, plus a note on why.
local function ResolveChannel()
    local ch = db.channel
    if ch == "off" then return nil, "chat is set to Off" end
    local note
    if ch == "say" or ch == "yell" then
        local want = (ch == "say") and "SAY" or "YELL"
        if blockedThisSession[want] then
            note = CHANNEL_LABEL[want] .. " was blocked earlier, so group chat"
        elseif not InInstance() then
            note = "outdoors, so group chat"
        else
            return want
        end
    end
    local g = GroupChannel()
    if not g then return nil, "not in a group" end
    if blockedThisSession[g] then return nil, CHANNEL_LABEL[g] .. " was blocked earlier this session" end
    return g, note
end

-- true when the game is blocking addon chat right now (boss fights, Mythic+, rated PvP).
local function ChatLockdown()
    local fn = C_ChatInfo and C_ChatInfo.InChatMessagingLockdown
    if type(fn) ~= "function" then return false end
    local ok, v = pcall(fn)
    if not ok then return false end
    if IsSecret(v) then return true end
    if v then Fact("lockdownSeen", true) end
    return v and true or false
end

local function Utf8Cut(s, n)
    if #s <= n then return s end
    s = s:sub(1, n)
    local i = #s
    while i > 0 do
        local b = s:byte(i)
        if b < 0x80 then break end
        if b >= 0xC0 then
            local need = (b >= 0xF0 and 4) or (b >= 0xE0 and 3) or 2
            if #s - i + 1 < need then s = s:sub(1, i - 1) end
            break
        end
        i = i - 1
    end
    return s
end

local function TimeText(remaining)
    if not db.includeTime or not IsNumber(remaining) or remaining < 1 then return "" end
    return "(" .. math.floor(remaining + 0.95) .. "s)"
end

local function Escape(s) return (s:gsub("%%", "%%%%")) end

-- What {status} says: "stunned", or for a lockout the school, like "Holy locked".
local function StatusWord(cat, word)
    return word or (CATEGORY_INFO[cat] or CATEGORY_INFO.unknown).word
end

local function FillTemplate(kind, cat, remaining, word)
    local t = db.templates[kind] or DEFAULT_TEMPLATES[kind]
    local s = t:gsub("{name}", Escape(PlayerName() or "The healer"))
    s = s:gsub("{status}", Escape(StatusWord(cat, word)))
    s = s:gsub("{time}", Escape(TimeText(remaining)))
    s = s:gsub("|", ""):gsub("%s+", " "):gsub("%(%s*%)", ""):gsub("%s+([,%.!?%)])", "%1")
    s = s:gsub("^%s+", ""):gsub("%s+$", "")
    return Utf8Cut(s, 255)
end

local sendTimes = {}  -- GetTime() of recent sends, for the per-minute cap
local lastSentAt = -1000
local MAX_PER_MINUTE = 6

local function RecentSends()
    local now, keep = GetTime(), {}
    for _, t in ipairs(sendTimes) do
        if now - t < 60 then keep[#keep + 1] = t end
    end
    sendTimes = keep
    return #keep
end

local function SendLine(text, chatType)
    local fn = (C_ChatInfo and C_ChatInfo.SendChatMessage) or SendChatMessage
    if type(fn) ~= "function" then return false, "no SendChatMessage" end
    local ok, err = pcall(fn, text, chatType)
    if not ok then return false, tostring(err) end
    return true
end

-------------------------------------------------------------------------------
-- UI helpers (the house style, shared with Role Lock)
-------------------------------------------------------------------------------
local function SetTexColor(tex, c, a)
    tex:SetColorTexture(c[1], c[2], c[3], a or c[4] or 1)
end

local function AddBackdrop(frame, bgColor, borderColor)
    local border = frame:CreateTexture(nil, "BACKGROUND", nil, -8)
    border:SetAllPoints(frame)
    SetTexColor(border, borderColor)
    local bg = frame:CreateTexture(nil, "BACKGROUND", nil, -7)
    bg:SetPoint("TOPLEFT", frame, "TOPLEFT", 1, -1)
    bg:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -1, 1)
    SetTexColor(bg, bgColor)
    return bg, border
end

local function CreateText(parent, size, color, justify, flags)
    local fs = parent:CreateFontString(nil, "OVERLAY")
    fs:SetFont(FONT, size, flags or "")
    fs:SetTextColor(color[1], color[2], color[3])
    fs:SetJustifyH(justify or "LEFT")
    return fs
end

local function ShowTooltip(owner, text)
    if not text then return end
    GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
    GameTooltip:SetText(text, 1, 1, 1, 1, true)
    GameTooltip:Show()
end

local function CreateFlatButton(parent, text, w, h)
    local b = CreateFrame("Button", nil, parent)
    b:SetSize(w, h)
    b.bgTex, b.borderTex = AddBackdrop(b, WIDGET_BG, PANEL_BORDER)
    b.label = CreateText(b, 11, TEXT_MAIN, "CENTER")
    b.label:SetPoint("CENTER", b, "CENTER", 0, 0)
    b.label:SetText(text)
    b.hoverColor = ACCENT
    b.restColor = PANEL_BORDER
    b:SetScript("OnEnter", function(self)
        if self:IsEnabled() then SetTexColor(self.borderTex, self.hoverColor) end
        ShowTooltip(self, self.tooltip)
    end)
    b:SetScript("OnLeave", function(self)
        SetTexColor(self.borderTex, self.restColor)
        GameTooltip:Hide()
    end)
    b:SetScript("OnMouseDown", function(self)
        if self:IsEnabled() then self.label:SetPoint("CENTER", self, "CENTER", 1, -1) end
    end)
    b:SetScript("OnMouseUp", function(self) self.label:SetPoint("CENTER", self, "CENTER", 0, 0) end)
    return b
end

local function CreateSectionHeader(parent, text, y)
    local fs = CreateText(parent, 10, ACCENT)
    fs:SetPoint("TOPLEFT", parent, "TOPLEFT", 16, y)
    fs:SetText(string.upper(text))
    local line = parent:CreateTexture(nil, "ARTWORK")
    line:SetHeight(1)
    line:SetPoint("LEFT", fs, "RIGHT", 8, 0)
    line:SetPoint("RIGHT", parent, "RIGHT", -16, 0)
    line:SetColorTexture(1, 1, 1, 0.08)
    return fs
end

local function CreateCheckbox(parent, label, getter, setter, tooltip)
    local b = CreateFrame("Button", nil, parent)
    b:SetSize(120, 18)
    local box = CreateFrame("Frame", nil, b)
    box:SetSize(14, 14)
    box:SetPoint("LEFT", b, "LEFT", 0, 0)
    local _, border = AddBackdrop(box, WIDGET_BG, WIDGET_BORDER)
    local mark = box:CreateTexture(nil, "ARTWORK")
    mark:SetPoint("TOPLEFT", box, "TOPLEFT", 3, -3)
    mark:SetPoint("BOTTOMRIGHT", box, "BOTTOMRIGHT", -3, 3)
    SetTexColor(mark, ACCENT)
    local text = CreateText(b, 11, TEXT_MAIN)
    text:SetPoint("LEFT", box, "RIGHT", 8, 0)
    text:SetText(label)
    b.label = text
    b:SetWidth(14 + 8 + math.ceil(text:GetStringWidth()) + 4)

    function b:Refresh() mark:SetShown(getter() and true or false) end
    b:SetScript("OnClick", function(self)
        setter(not getter())
        self:Refresh()
    end)
    b:SetScript("OnEnter", function(self)
        SetTexColor(border, ACCENT)
        ShowTooltip(self, tooltip)
    end)
    b:SetScript("OnLeave", function()
        SetTexColor(border, WIDGET_BORDER)
        GameTooltip:Hide()
    end)
    b:Refresh()
    return b
end

-- Joined buttons; the selected one is lit.
local function CreateSegmented(parent, options, getter, setter, width)
    width = width or 52
    local holder = CreateFrame("Frame", nil, parent)
    holder:SetSize(#options * (width - 1) + 1, 20)
    local buttons = {}
    for i, opt in ipairs(options) do
        local b = CreateFlatButton(holder, opt.label, width, 20)
        b:SetPoint("LEFT", holder, "LEFT", (i - 1) * (width - 1), 0)
        b.tooltip = opt.tooltip
        b:SetScript("OnClick", function()
            if getter() ~= opt.value then
                setter(opt.value)
                holder:Refresh()
            end
        end)
        buttons[i] = b
    end
    function holder:Refresh()
        for i, opt in ipairs(options) do
            local b = buttons[i]
            local on = getter() == opt.value
            b.restColor = on and ACCENT or PANEL_BORDER
            SetTexColor(b.borderTex, b.restColor)
            local c = on and ACCENT or TEXT_MAIN
            b.label:SetTextColor(c[1], c[2], c[3])
        end
    end
    holder:Refresh()
    return holder
end

local function CreateSlider(parent, label, minV, maxV, step, formatter, getter, setter, tooltip)
    local holder = CreateFrame("Frame", nil, parent)
    holder:SetSize(196, 34)
    holder:EnableMouse(true)
    holder:SetScript("OnEnter", function(self) ShowTooltip(self, tooltip) end)
    holder:SetScript("OnLeave", function() GameTooltip:Hide() end)

    local title = CreateText(holder, 11, TEXT_DIM)
    title:SetPoint("TOPLEFT", holder, "TOPLEFT", 0, 0)
    title:SetText(label)
    local valueText = CreateText(holder, 11, TEXT_MAIN, "RIGHT")
    valueText:SetPoint("TOPRIGHT", holder, "TOPRIGHT", 0, 0)

    local s = CreateFrame("Slider", nil, holder)
    s:SetOrientation("HORIZONTAL")
    s:SetHeight(14)
    s:SetPoint("BOTTOMLEFT", holder, "BOTTOMLEFT", 0, 0)
    s:SetPoint("BOTTOMRIGHT", holder, "BOTTOMRIGHT", 0, 0)
    s:SetHitRectInsets(0, 0, -4, -4)

    local track = s:CreateTexture(nil, "BACKGROUND")
    track:SetHeight(4)
    track:SetPoint("LEFT", s, "LEFT", 0, 0)
    track:SetPoint("RIGHT", s, "RIGHT", 0, 0)
    track:SetColorTexture(0.20, 0.20, 0.22, 1)

    s:SetThumbTexture(FLAT)
    local thumb = s:GetThumbTexture()
    thumb:SetSize(8, 14)
    thumb:SetVertexColor(0.95, 0.95, 0.95, 1)
    thumb:SetDrawLayer("OVERLAY")

    local fill = s:CreateTexture(nil, "ARTWORK")
    fill:SetHeight(4)
    fill:SetPoint("LEFT", track, "LEFT", 0, 0)
    fill:SetPoint("RIGHT", thumb, "CENTER", 0, 0)
    SetTexColor(fill, ACCENT)

    s:SetMinMaxValues(minV, maxV)
    s:SetValueStep(step)
    if s.SetObeyStepOnDrag then s:SetObeyStepOnDrag(true) end

    local function Snap(v)
        return math.floor((v - minV) / step + 0.5) * step + minV
    end

    s:SetScript("OnValueChanged", function(_, v)
        if not IsNumber(v) then return end
        v = Snap(v)
        valueText:SetText(formatter(v))
        if v ~= getter() then setter(v) end
    end)
    s:EnableMouseWheel(true)
    s:SetScript("OnMouseWheel", function(self, delta)
        self:SetValue(math.min(maxV, math.max(minV, self:GetValue() + delta * step)))
    end)
    holder.slider = s

    function holder:Refresh()
        s:SetValue(getter())
        valueText:SetText(formatter(getter()))
    end
    holder:Refresh()
    return holder
end

-- A one-line text box: Enter or clicking away saves, Esc undoes.
local function CreateInput(parent, w, getter, setter, tooltip)
    local e = CreateFrame("EditBox", nil, parent)
    e:SetSize(w, 20)
    e:SetAutoFocus(false)
    e:SetFont(FONT, 11, "")
    e:SetTextColor(TEXT_MAIN[1], TEXT_MAIN[2], TEXT_MAIN[3])
    e:SetTextInsets(6, 6, 0, 0)
    e:SetMaxLetters(TEMPLATE_MAX)
    local _, border = AddBackdrop(e, INPUT_BG, WIDGET_BORDER)
    local function Commit(self)
        setter(self:GetText() or "")
        self:SetText(getter())
    end
    e:SetScript("OnEditFocusGained", function() SetTexColor(border, ACCENT) end)
    e:SetScript("OnEditFocusLost", function(self)
        SetTexColor(border, WIDGET_BORDER)
        Commit(self)
    end)
    e:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
    e:SetScript("OnEscapePressed", function(self)
        self:SetText(getter())
        self:ClearFocus()
    end)
    e:SetScript("OnEnter", function(self) ShowTooltip(self, tooltip) end)
    e:SetScript("OnLeave", function() GameTooltip:Hide() end)
    function e:Refresh()
        if not self:HasFocus() then self:SetText(getter()) end
    end
    e:Refresh()
    return e
end

-- Positions are stored as { point, relativePoint, x, y } against UIParent.
local function ApplyFramePosition(frame, key, point, x, y)
    frame:ClearAllPoints()
    local p = db[key]
    if p then
        -- Saved positions are in UIParent units. Offsets use the scaled frame's units.
        local ratio = UIParent:GetEffectiveScale() / frame:GetEffectiveScale()
        frame:SetPoint(p[1], UIParent, p[2], p[3] * ratio, p[4] * ratio)
    else
        frame:SetPoint(point, UIParent, point, x, y)
    end
end

local function SaveFramePosition(frame, key)
    local x, y = frame:GetLeft(), frame:GetTop()
    if not x or not y then return end
    local scale = frame:GetEffectiveScale() / UIParent:GetEffectiveScale()
    db[key] = { "TOPLEFT", "BOTTOMLEFT", x * scale, y * scale }
end

-- Only the settings window scales. Keep the preferred percentage across resolution changes.
local function AddScaleControls(f, bar, close)
    local zhCN = GetLocale and GetLocale() == "zhCN"
    local plus = CreateFlatButton(bar, "+", 22, 20)
    plus:SetPoint("RIGHT", close, "LEFT", -10, 0)
    plus.tooltip = zhCN and "放大设置窗口（每次 5%，最大 175%，受屏幕尺寸限制）" or "Enlarge settings by 5%"
    local reset = CreateFlatButton(bar, "", 52, 20)
    reset:SetPoint("RIGHT", plus, "LEFT", -2, 0)
    reset.tooltip = zhCN and "点击恢复默认缩放（115%），仅影响设置窗口。" or "Reset settings scale to 115%"
    local minus = CreateFlatButton(bar, "-", 22, 20)
    minus:SetPoint("RIGHT", reset, "LEFT", -2, 0)
    minus.tooltip = zhCN and "缩小设置窗口（每次 5%，最小 80%）" or "Shrink settings by 5%"

    function f:ApplyOptionsScale()
        local fit = math.floor(100 * math.min((UIParent:GetWidth() - 12) / self:GetWidth(),
            (UIParent:GetHeight() - 12) / self:GetHeight()))
        if fit <= 0 then return end
        local pct = math.min(db.optionsScale, fit)
        self:SetScale(pct / 100)
        reset.label:SetText(pct .. "%")
        plus:SetEnabled(pct < math.min(175, fit))
        minus:SetEnabled(pct > 80)
        ApplyFramePosition(self, "optionsPosition", "CENTER", 0, 30)
    end
    local function ChangeScale(delta)
        local current = math.floor(f:GetScale() * 100 + 0.5)
        db.optionsScale = delta and math.min(175, math.max(80, current + delta)) or DEFAULTS.optionsScale
        f:ApplyOptionsScale()
    end
    plus:SetScript("OnClick", function() ChangeScale(5) end)
    minus:SetScript("OnClick", function() ChangeScale(-5) end)
    reset:SetScript("OnClick", function() ChangeScale() end)
    pcall(f.RegisterEvent, f, "UI_SCALE_CHANGED")
    pcall(f.RegisterEvent, f, "DISPLAY_SIZE_CHANGED")
    f:SetScript("OnEvent", function(self) if self:IsShown() then self:ApplyOptionsScale() end end)
end

-- A dark window with a title bar that drags it; Esc closes it.
local function CreateWindow(name, w, h, positionKey, defaultY, subtitleText)
    local f = CreateFrame("Frame", name, UIParent)
    f:SetSize(w, h)
    f:SetFrameStrata("DIALOG")
    f:SetClampedToScreen(true)
    f:SetMovable(true)
    if f.SetDontSavePosition then f:SetDontSavePosition(true) end
    f:EnableMouse(true)
    f:Hide()
    AddBackdrop(f, PANEL_BG, PANEL_BORDER)
    if UISpecialFrames then table.insert(UISpecialFrames, name) end
    ApplyFramePosition(f, positionKey, "CENTER", 0, defaultY)

    local bar = CreateFrame("Frame", nil, f)
    bar:SetPoint("TOPLEFT", f, "TOPLEFT", 1, -1)
    bar:SetPoint("TOPRIGHT", f, "TOPRIGHT", -1, -1)
    bar:SetHeight(32)
    bar:EnableMouse(true)
    bar:RegisterForDrag("LeftButton")
    bar:SetScript("OnDragStart", function() f:StartMoving() end)
    bar:SetScript("OnDragStop", function()
        f:StopMovingOrSizing()
        SaveFramePosition(f, positionKey)
        ApplyFramePosition(f, positionKey, "CENTER", 0, defaultY)
    end)
    local barBg = bar:CreateTexture(nil, "BACKGROUND")
    barBg:SetAllPoints(bar)
    SetTexColor(barBg, HEADER_BG)
    local line = bar:CreateTexture(nil, "ARTWORK")
    line:SetHeight(1)
    line:SetPoint("BOTTOMLEFT", bar, "BOTTOMLEFT", 0, 0)
    line:SetPoint("BOTTOMRIGHT", bar, "BOTTOMRIGHT", 0, 0)
    SetTexColor(line, ACCENT, 0.8)

    local logo = bar:CreateTexture(nil, "ARTWORK")
    logo:SetTexture(MEDIA .. "icon")
    logo:SetSize(20, 20)
    logo:SetPoint("LEFT", bar, "LEFT", 8, 0)
    local title = CreateText(bar, 14, ACCENT)
    title:SetPoint("LEFT", logo, "RIGHT", 6, 0)
    title:SetText(ADDON_TITLE)
    if subtitleText then
        local sub = CreateText(bar, 11, TEXT_DIM)
        sub:SetPoint("LEFT", title, "RIGHT", 6, -1)
        sub:SetText(subtitleText)
    end

    local close = CreateFlatButton(bar, "X", 20, 20)
    close:SetPoint("RIGHT", bar, "RIGHT", -6, 0)
    close.hoverColor = DANGER
    close:SetScript("OnClick", function() f:Hide() end)
    f.closeButton = close
    AddScaleControls(f, bar, close)
    return f
end

local function GetVersion()
    local fn = (C_AddOns and C_AddOns.GetAddOnMetadata) or GetAddOnMetadata
    if not fn then return nil end
    local ok, v = pcall(fn, ADDON_NAME, "Version")
    return ok and type(v) == "string" and v or nil
end

-------------------------------------------------------------------------------
-- On-screen banner
-------------------------------------------------------------------------------
local banner
local bannerMoving = false
local BANNER_MAX = 30 -- seconds an alert with no known time may stay on screen
local state -- current crowd control (defined fully under Announcing)

local function CreateBanner()
    local f = CreateFrame("Frame", "HealerAlertBanner", UIParent)
    f:SetSize(330, 58)
    f:SetFrameStrata("HIGH")
    f:SetClampedToScreen(true)
    f:SetMovable(true)
    if f.SetDontSavePosition then f:SetDontSavePosition(true) end
    f:EnableMouse(false)
    f:Hide()
    AddBackdrop(f, PANEL_BG, ACCENT)
    ApplyFramePosition(f, "bannerPosition", "TOP", 0, -170)

    local stripe = f:CreateTexture(nil, "ARTWORK")
    stripe:SetPoint("TOPLEFT", f, "TOPLEFT", 1, -1)
    stripe:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 1, 1)
    stripe:SetWidth(4)
    SetTexColor(stripe, ACCENT)

    local icon = f:CreateTexture(nil, "ARTWORK")
    icon:SetTexture(MEDIA .. "icon")
    icon:SetSize(38, 38)
    icon:SetPoint("LEFT", f, "LEFT", 14, 0)

    f.title = CreateText(f, 19, ACCENT, "LEFT", "OUTLINE")
    f.title:SetPoint("TOPLEFT", icon, "TOPRIGHT", 10, -1)
    f.timer = CreateText(f, 19, TEXT_MAIN, "RIGHT", "OUTLINE")
    f.timer:SetPoint("TOPRIGHT", f, "TOPRIGHT", -30, -10)

    -- Close: hides it for this crowd control (it comes back for the next one).
    local close = CreateFlatButton(f, "X", 16, 16)
    close:SetPoint("TOPRIGHT", f, "TOPRIGHT", -5, -5)
    close.hoverColor = DANGER
    close.tooltip = "Hide this alert"
    close:SetScript("OnClick", function()
        if bannerMoving then return end
        f:Hide()
        if state then state.dismissed = true end
    end)
    f.closeButton = close
    AddScaleControls(f, bar, close)
    f.sub = CreateText(f, 11, TEXT_DIM)
    f.sub:SetPoint("BOTTOMLEFT", icon, "BOTTOMRIGHT", 10, 1)
    f.sub:SetPoint("RIGHT", f, "RIGHT", -12, 0)

    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", function(self) if bannerMoving then self:StartMoving() end end)
    f:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        SaveFramePosition(self, "bannerPosition")
        ApplyFramePosition(self, "bannerPosition", "TOP", 0, -170)
    end)

    local acc = 0
    f:SetScript("OnUpdate", function(self, dt)
        acc = acc + dt
        if acc < 0.1 then return end
        acc = 0
        local now = GetTime()
        if self.expires then
            local left = self.expires - now
            if left > 0 then
                self.timer:SetText(left < 10 and string.format("%.1f", left) or tostring(math.floor(left + 0.5)))
            else
                self.timer:SetText("")
            end
        end
        -- Never stays up for good: 30 s when the game gave no time, else 5 s past it.
        local limit = self.expires and (self.expires + 5) or (self.shownAt and self.shownAt + BANNER_MAX)
        if not bannerMoving and ((self.hideAt and now >= self.hideAt) or (limit and now >= limit)) then
            self.hideAt = nil
            self:Hide()
        end
    end)
    return f
end

local function ShowBanner(cat, remaining, subText, word)
    if not banner then banner = CreateBanner() end
    if bannerMoving then return end
    banner.title:SetText(string.upper(StatusWord(cat, word)))
    banner.title:SetTextColor(ACCENT[1], ACCENT[2], ACCENT[3])
    banner.expires = IsNumber(remaining) and (GetTime() + remaining) or nil
    banner.timer:SetText("")
    banner.sub:SetText(subText or "")
    banner.hideAt = nil
    banner.shownAt = GetTime()
    banner:Show()
end

local function SetBannerSub(text)
    if banner and banner:IsShown() and not bannerMoving then banner.sub:SetText(text) end
end

local function SetBannerExpiry(remaining)
    if banner and banner:IsShown() and IsNumber(remaining) then banner.expires = GetTime() + remaining end
end

local function EndBanner()
    if not banner or not banner:IsShown() or bannerMoving then return end
    banner.title:SetText("YOU CAN CAST")
    banner.title:SetTextColor(GOOD[1], GOOD[2], GOOD[3])
    banner.expires = nil
    banner.timer:SetText("")
    banner.hideAt = GetTime() + 1.5
end

local RefreshOptions -- defined below

local function SetBannerMoving(on)
    if not banner then banner = CreateBanner() end
    bannerMoving = on and true or false
    banner:EnableMouse(bannerMoving)
    if bannerMoving then
        banner.title:SetText("STUNNED")
        banner.title:SetTextColor(ACCENT[1], ACCENT[2], ACCENT[3])
        banner.timer:SetText("4.0")
        banner.expires, banner.hideAt = nil, nil
        banner.sub:SetText("Drag me, then click Done in the options.")
        banner:Show()
    else
        banner:Hide()
    end
    if RefreshOptions then RefreshOptions() end
end

local function PlayAlertSound()
    if not db.playSound or not PlaySound then return end
    local id = (SOUNDKIT and SOUNDKIT.RAID_WARNING) or 8959
    pcall(PlaySound, id, "Master")
end

-------------------------------------------------------------------------------
-- Detecting loss of control
-------------------------------------------------------------------------------
local locCount, locGet -- resolved at login
local supports = { loc = false, locEvents = false, controlEvents = false, uiErrors = false, interrupts = false }

local function ResolveLossOfControl()
    local c = rawget(_G, "C_LossOfControl")
    if type(c) ~= "table" then return "absent" end
    if type(c.GetActiveLossOfControlDataCountByUnit) == "function" and type(c.GetActiveLossOfControlDataByUnit) == "function" then
        locCount = function() return c.GetActiveLossOfControlDataCountByUnit("player") end
        locGet = function(i) return c.GetActiveLossOfControlDataByUnit("player", i) end
        return "by unit"
    end
    if type(c.GetActiveLossOfControlDataCount) == "function" and type(c.GetActiveLossOfControlData) == "function" then
        locCount = function() return c.GetActiveLossOfControlDataCount() end
        locGet = function(i) return c.GetActiveLossOfControlData(i) end
        return "plain"
    end
    return "absent"
end

local function Worse(a, b) -- "secret" beats "ok"
    if a == "secret" or b == "secret" then return "secret" end
    return a or b
end

-- The number of loss-of-control entries on you, or nil when it can't be read.
local function LocCountNow()
    if not locCount then return nil end
    local ok, n = pcall(locCount)
    if not ok or IsSecret(n) or not IsNumber(n) then return nil end
    return n
end

-- A readable interrupt lockout: nil when it locks a school your heals don't use,
-- else "lockout" plus the word for it ("Holy locked"; nil when the school is hidden).
local function LockoutEntry(d)
    local school, ss = Field(d, "lockoutSchool")
    if ss == "secret" or not IsNumber(school) or school <= 0 then return "lockout", nil end
    local heal = HealSchool()
    if heal and not HasBit(school, heal) then return nil end -- you can still heal
    return "lockout", LockWord(school)
end

-- Active entries as { cat, remaining, word } plus "ok" and the entry count,
-- or nil plus "absent" / "error" / "secret".
local function ReadLossOfControl()
    if not locCount then return nil, "absent" end
    local ok, n = pcall(locCount)
    if not ok then return nil, "error" end
    if IsSecret(n) then
        Fact(InCombat() and "locCombat" or "locOutOfCombat", "count secret")
        return nil, "secret"
    end
    if not IsNumber(n) or n < 1 then return {}, "ok", IsNumber(n) and n or nil end
    if n > (db.facts.locCountMax or 0) then Fact("locCountMax", n) end
    local list, typeState, timeState = {}, nil, nil
    for i = 1, math.min(n, 8) do
        local ok2, d = pcall(locGet, i)
        if ok2 and d ~= nil then
            local lt, ls = Field(d, "locType")
            local tr, ts = Field(d, "timeRemaining")
            local cat, word
            if ls == "secret" then
                cat = "unknown"
            elseif type(lt) == "string" then
                cat = LOC_CATEGORY[lt]
                -- Every type name this client reports, so unexpected names show up in the saved file.
                local seen = db.facts.locTypesSeen or ""
                if not (("," .. seen .. ","):find("," .. lt .. ",", 1, true)) and #seen < 180 then
                    Fact("locTypesSeen", seen == "" and lt or (seen .. "," .. lt))
                end
            end
            if cat == "lockout" then cat, word = LockoutEntry(d) end
            if cat then
                list[#list + 1] = { cat = cat, word = word, remaining = (IsNumber(tr) and tr > 0) and tr or nil }
            end
            typeState, timeState = Worse(typeState, ls), Worse(timeState, ts)
        end
    end
    if typeState then
        Fact(InCombat() and "locCombat" or "locOutOfCombat", "type " .. typeState .. ", time " .. (timeState or "?"))
    end
    return list, "ok", n
end

-------------------------------------------------------------------------------
-- Interrupt lockouts when the game hides the loss-of-control type
-------------------------------------------------------------------------------
-- This client hides which kind of loss of control you have, so a lockout is recognised by
-- two things happening together: your own cast is interrupted, and a new loss of control
-- starts on you without taking control of your character away. Moving or pressing Esc
-- interrupts a cast too, but starts no loss of control, so those never count.
local LOCK_PAIR_WINDOW = 0.25 -- seconds between the interrupt and the loss of control
local LOCK_MAX = 10           -- longest a lockout is held when we can see it end (Counterspell)
local LOCK_GUESS = 5          -- how long one is held when the game hides the entry count
local interruptAt, interruptSpell -- your last interrupted cast
local locAddedAt, locBaseline     -- the last new loss of control on you, and the count before it
local hiddenLock                  -- { word, start, untilTime, baseline }

local function TryHiddenLock()
    if not interruptAt or not locAddedAt or math.abs(interruptAt - locAddedAt) > LOCK_PAIR_WINDOW then return end
    local now, baseline = GetTime(), locBaseline
    local spell = SpellName(interruptSpell)
    interruptAt, locAddedAt, interruptSpell = nil, nil, nil -- one pair, one lockout
    local heal = HealSchool()
    local school = (spell and OFF_SCHOOL_SPELLS[spell]) or heal
    if heal and school and not HasBit(school, heal) then
        Log((LockWord(school) or "locked out") .. " (" .. spell .. " interrupted): you can still heal, ignored")
        return
    end
    hiddenLock = { word = school and LockWord(school) or nil, start = now, baseline = baseline,
        untilTime = now + (baseline and LOCK_MAX or LOCK_GUESS) }
    Fact("lockoutsSeen", (db.facts.lockoutsSeen or 0) + 1)
    Log("interrupted with a loss of control: " .. (hiddenLock.word or "locked out") ..
        (spell and (" (" .. spell .. ")") or ""))
end

-- The hidden lockout while it lasts: its word, or nil once it's over.
local function HiddenLockActive(now, lostControl, count)
    local lock = hiddenLock
    if not lock then return nil end
    local over = now >= lock.untilTime
        or lostControl -- control taken away: a stun did the interrupting, not a lockout
        or (lock.baseline and count and count <= lock.baseline) -- its loss-of-control entry is gone
    if over then
        hiddenLock = nil
        return nil
    end
    return lock.word or CATEGORY_INFO.lockout.word
end

local function FullControl()
    if type(HasFullControl) ~= "function" then return nil end
    local ok, v = pcall(HasFullControl)
    if not ok then return nil end
    if IsSecret(v) then
        Fact("fullControl", "secret")
        return nil
    end
    return v and true or false
end

-------------------------------------------------------------------------------
-- Silences without a cast attempt
-------------------------------------------------------------------------------
-- A silence leaves you in control of your character, so in combat (type hidden) it looks
-- like a root. What tells them apart: a silence makes your heals unusable, a root doesn't.
-- One known heal per class is checked (rank 1 IDs; all ranks stay in the spell book).
local HEAL_PROBE = {
    PRIEST = { 2050, 2054, 2061 },  -- Lesser Heal, Heal, Flash Heal
    PALADIN = { 635, 19750 },       -- Holy Light, Flash of Light
    DRUID = { 5185, 774 },          -- Healing Touch, Rejuvenation
    SHAMAN = { 331, 8004 },         -- Healing Wave, Lesser Healing Wave
}
-- Forms that stop heals on their own (cat, bear, moonkin, Ghost Wolf, Shadowform).
-- A paladin's auras count as forms too, but don't stop heals, so paladins aren't checked.
local FORM_CLASSES = { DRUID = true, SHAMAN = true, PRIEST = true }
local PROBE_SETTLE = 0.3       -- seconds heals must stay unusable before it counts
local SILENCE_HOLD_MAX = 10    -- longest an error-caught silence is held by its hidden entry
local healSeenUsable = false   -- the check has read "usable" at least once: it works here
local unusableSince, probeCounted

-- true / false whether your heal can be cast now; nil when it can't be told
-- (no known heal, unreadable, or only out of mana).
local function HealUsable()
    local list = HEAL_PROBE[PlayerClass() or ""]
    if not list then return nil end
    local usableFn = (C_Spell and C_Spell.IsSpellUsable) or rawget(_G, "IsUsableSpell")
    if type(usableFn) ~= "function" then return nil end
    local knownFn = rawget(_G, "IsPlayerSpell") or rawget(_G, "IsSpellKnown")
    for _, id in ipairs(list) do
        if type(knownFn) ~= "function" or SafeBool(knownFn, id) then
            local ok, usable, noMana = pcall(usableFn, id)
            if ok then
                if IsSecret(usable) or IsSecret(noMana) then
                    if InCombat() then Fact("healUsableCombat", "secret") end
                    return nil
                end
                if InCombat() then Fact("healUsableCombat", "readable") end
                if usable then return true end
                if noMana then return nil end -- out of mana says nothing about a silence
                return false
            end
        end
    end
    return nil
end

local function InHealBlockingForm()
    if not FORM_CLASSES[PlayerClass() or ""] then return false end
    local form = SafeCall(rawget(_G, "GetShapeshiftForm"))
    return form ~= 0 -- unreadable counts as blocking: never guess a silence
end

-- true while a hidden loss of control has made your heals unusable without taking control away.
local function SilencedByProbe(now, inCombat, full, sawUnknown, locStatus)
    local usable = HealUsable()
    if usable then
        healSeenUsable, unusableSince = true, nil
        return false
    end
    if usable == nil or not healSeenUsable or not inCombat or full ~= true
        or not (sawUnknown or locStatus == "secret") or hiddenLock or InHealBlockingForm() then
        unusableSince = nil
        return false
    end
    if not unusableSince then unusableSince, probeCounted = now, false end
    if now - unusableSince < PROBE_SETTLE then return false end
    if not probeCounted then
        probeCounted = true
        Fact("silenceChecksHit", (db.facts.silenceChecksHit or 0) + 1)
    end
    return true
end

local pauseUntil = 0
local inCinematic = false
local controlLostSince        -- HasFullControl() went false at this time
local controlFlagStuck = false -- the flag stayed off too long; ignored until it turns back on
local CONTROL_LOST_MAX = 15   -- seconds the flag alone may hold a crowd control
local reported = nil          -- { cat, untilTime } from a "Can't do that while ..." error

local function PausedReason()
    if GetTime() < pauseUntil then return "loading" end
    if SafeBool(UnitIsDeadOrGhost, "player") then return "dead" end
    if SafeBool(UnitOnTaxi, "player") then return "flight path" end
    if SafeBool(UnitInVehicle, "player") then return "vehicle" end
    if inCinematic then return "cutscene" end
    return nil
end

local function AnyHardCategory()
    return db.cats.stun or db.cats.fear or db.cats.incap or db.cats.charm
end

-- The crowd control stopping you right now: category, seconds left (or nil), source,
-- and for a lockout the words for it ("Holy locked", or nil).
local function CurrentControl()
    if PausedReason() then return nil end
    local entries, locStatus, count = ReadLossOfControl()
    local best, bestRank, bestLeft, bestWord, sawUnknown, explained = nil, -1, nil, nil, false, false
    if entries then
        for _, e in ipairs(entries) do
            if e.cat == "unknown" then
                sawUnknown = true
            else
                explained = true -- a readable type: a turned-off one mustn't sneak in through the backup below
            end
            if e.cat ~= "unknown" and db.cats[e.cat] then
                local r = CATEGORY_INFO[e.cat].rank
                -- Too short to announce: ranks below anything that will be.
                if e.remaining and e.remaining < db.minDuration then r = r - 100 end
                if r > bestRank then best, bestRank, bestLeft, bestWord = e.cat, r, e.remaining, e.word end
            end
        end
    end
    if best then return best, bestLeft, "loss of control", bestWord end

    local now = GetTime()
    -- In combat this client hides the type, so a hidden loss of control alone could be a root
    -- (you can still heal). It only counts when the game also says you've lost control of your
    -- character (stun, fear, incapacitate, mind control). Silences are caught below: by your
    -- heals turning unusable, or by the game's "Can't do that while silenced" error.
    -- This client hides the type out of combat too, and portals, elevators and cutscenes also
    -- take control away (a mage portal triggered an alert in 1.0.3). So a hidden-type crowd
    -- control only counts in combat. The control flag alone (no loss-of-control entry at all)
    -- is trusted only when loss-of-control data can't be read; when it can, a real crowd
    -- control always shows up there.
    local inCombat = InCombat()
    local flagAlone = (locStatus == "absent") or (locStatus ~= "ok" and inCombat)
    local full = FullControl()
    if full == false and not explained and ((sawUnknown and inCombat) or (not sawUnknown and flagAlone)) then
        controlLostSince = controlLostSince or now
        -- On this client the "full control" flag can stay off long after a stun ends
        -- (seen in game: over a minute). Without loss-of-control data to back it up,
        -- stop trusting it after a while, until the flag comes back on.
        if not sawUnknown and now - controlLostSince > CONTROL_LOST_MAX then
            if not controlFlagStuck then
                controlFlagStuck = true
                Fact("controlFlagStuck", Stamp())
                Log("control flag still off after " .. CONTROL_LOST_MAX .. "s with no loss-of-control data: ignoring it")
            end
        -- A blip of lost control (a knockback, a cutscene starting) shouldn't count.
        elseif AnyHardCategory() and (sawUnknown or now - controlLostSince >= 0.15) then
            return "unknown", nil, sawUnknown and "loss of control" or "control lost"
        end
    elseif full ~= false then
        controlLostSince, controlFlagStuck = nil, false
    end
    if reported and db.cats[reported.cat] then
        -- A silence lasts while its hidden loss-of-control entry does, not only 3 s past the error.
        local held = reported.cat == "silence" and sawUnknown and full ~= false
            and now < reported.start + SILENCE_HOLD_MAX
        if now < reported.untilTime or held then return reported.cat, nil, "game error" end
    end
    local lockWord = HiddenLockActive(now, full == false and not controlFlagStuck, count)
    if lockWord and db.cats.lockout then return "lockout", nil, "interrupt", lockWord end
    if db.cats.silence and SilencedByProbe(now, inCombat, full, sawUnknown, locStatus) then
        return "silence", nil, "heals unusable"
    end
    return nil
end

-------------------------------------------------------------------------------
-- Announcing
-------------------------------------------------------------------------------
state = nil             -- current crowd control: { cat, start, announced, sentAt, dismissed }
local deadAnnounced = false

local function ChannelName(chatType) return CHANNEL_LABEL[chatType] or chatType end

-- kind: "start", "again", "death". Returns true when a line went to chat.
local function Announce(kind, cat, remaining, force, word)
    local text = FillTemplate(kind, cat, remaining, word)
    local now = GetTime()
    local chatType, note = ResolveChannel()
    if not chatType then
        Log(kind .. " not sent: " .. note .. " | " .. text)
        return false, note
    end
    if not force then
        if kind == "start" and now - lastSentAt < db.minGap then
            Log(kind .. " not sent: under " .. db.minGap .. "s since the last message")
            return false, "too soon after the last message"
        end
        if RecentSends() >= MAX_PER_MINUTE then
            Log(kind .. " not sent: " .. MAX_PER_MINUTE .. " messages in the last minute")
            return false, "too many messages this minute"
        end
    end
    if ChatLockdown() then
        Log(kind .. " blocked: chat lockdown (boss fight or Mythic+) | " .. text)
        Fact("lastSend", Stamp() .. " blocked by chat lockdown")
        return false, "chat blocked during boss fight"
    end
    local ok, err = SendLine(text, chatType)
    if not ok then
        Log(kind .. " failed in " .. ChannelName(chatType) .. ": " .. tostring(err))
        Fact("lastSend", Stamp() .. " " .. chatType .. " error: " .. tostring(err))
        return false, "chat error"
    end
    lastSentAt = now
    sendTimes[#sendTimes + 1] = now
    Log(kind .. " sent to " .. ChannelName(chatType) .. (note and (" (" .. note .. ")") or "") .. " | " .. text)
    Fact("lastSend", Stamp() .. " " .. chatType .. " sent")
    return true, "told group in " .. ChannelName(chatType)
end

local UpdateMinimapButton -- defined below

local function StartControl(cat, remaining, source, word)
    state = { cat = cat, word = word, start = GetTime(), announced = false }
    local active, why, solo = Context()
    local what = StatusWord(cat, word) .. (remaining and string.format(" %.1fs", remaining) or "") .. " (" .. source .. ")"
    if not active then
        Log(what .. ": not announced, " .. why)
        return
    end
    if remaining and remaining < db.minDuration then
        Log(what .. ": shorter than " .. db.minDuration .. "s, ignored")
        state.ignored = true
        return
    end
    if db.showBanner then
        ShowBanner(cat, remaining, "", word)
        PlayAlertSound()
    end
    if solo then
        Log(what .. ": solo, on-screen only")
        SetBannerSub("Solo: nothing sent to chat")
        return
    end
    local sent, result = Announce("start", cat, remaining, nil, word)
    state.announced = sent
    if sent then state.sentAt = GetTime() end
    SetBannerSub(sent and ("Told your group (" .. string.gsub(result, "^told group in ", "") .. ")") or ("Not sent: " .. result))
    Log(what .. (sent and ": announced" or ": not sent"))
end

local function ChainControl(cat, remaining, source, word)
    local old = StatusWord(state.cat, state.word)
    if state.ignored then
        -- The first one was too short to mention; this one gets its own chance.
        state = nil
        StartControl(cat, remaining, source, word)
        return
    end
    state.cat, state.word = cat, word
    local status = StatusWord(cat, word)
    if banner and banner:IsShown() then
        banner.title:SetText(string.upper(status))
        if remaining then SetBannerExpiry(remaining) end
    end
    local active, _, solo = Context()
    if not active or solo then return end
    -- A new kind of crowd control: say it again only once the minimum gap has passed.
    if GetTime() - lastSentAt >= db.minGap then
        local sent, result = Announce("start", cat, remaining, nil, word)
        if sent then state.announced, state.sentAt = true, GetTime() end
        SetBannerSub(sent and ("Told your group again (" .. status .. ")") or ("Not sent: " .. result))
    else
        Log(old .. " -> " .. status .. " (" .. source .. "): within the gap, not repeated")
    end
end

local function EndControl()
    local s = state
    state = nil
    if not s then return end
    local lasted = GetTime() - s.start
    Log("control ended after " .. string.format("%.1f", lasted) .. "s")
    EndBanner()
    -- Not when control "ended" because you died, zoned or boarded a flight path.
    if PausedReason() then return end
    -- Ended by the stuck-flag cutoff: we don't know you can act, so don't say so.
    if controlFlagStuck then return end
    if s.announced and db.againEnabled and s.sentAt and GetTime() - s.sentAt >= 2 then
        local active, _, solo = Context()
        if active and not solo then Announce("again", s.cat) end
    end
end

local lastRemaining
local function Update()
    local cat, remaining, source, word = CurrentControl()
    if cat and not state then
        StartControl(cat, remaining, source, word)
    elseif cat and state then
        local oldRank = (CATEGORY_INFO[state.cat] or CATEGORY_INFO.unknown).rank
        local newRank = (CATEGORY_INFO[cat] or CATEGORY_INFO.unknown).rank
        if state.ignored and (cat ~= state.cat or (remaining and remaining >= db.minDuration)) then
            ChainControl(cat, remaining, source, word) -- restarts: the ignored one was too short
        elseif cat ~= state.cat and newRank > oldRank then
            ChainControl(cat, remaining, source, word)
        elseif cat ~= state.cat then
            -- A weaker one is left (say the stun ended but a silence goes on): update quietly.
            state.cat, state.word = cat, word
            if banner and banner:IsShown() and not bannerMoving and not state.ignored then
                banner.title:SetText(string.upper(StatusWord(cat, word)))
                if remaining then SetBannerExpiry(remaining) end
            end
        elseif remaining and remaining ~= lastRemaining then
            SetBannerExpiry(remaining)
        end
    elseif not cat and state then
        EndControl()
    end
    lastRemaining = remaining
end

local function OnDeath()
    if deadAnnounced then return end
    deadAnnounced = true
    hiddenLock = nil
    if state then
        state = nil
        if banner and banner:IsShown() and not bannerMoving then banner:Hide() end
    end
    if not db.deathEnabled then return end
    local active, why, solo = Context()
    if not active then
        Log("died: not announced, " .. why)
        return
    end
    if solo then return end
    Announce("death")
end

-------------------------------------------------------------------------------
-- Options window
-------------------------------------------------------------------------------
local options

local function ActiveText()
    if not charDB.enabled then return "|cff8f8f99Off on this character.|r" end
    local active, why = Context()
    if active then
        local chatType, note = ResolveChannel()
        local where = chatType and ChannelName(chatType) or ("on-screen only: " .. (note or ""))
        return "|cff52dc6bActive|r: " .. why .. ", " .. where
    end
    return "|cff8f8f99Waiting|r: " .. why
end

local function SampleLine(kind)
    return FillTemplate(kind, "stun", 4)
end

local function CreateOptions()
    local version = GetVersion()
    local f = CreateWindow("HealerAlertOptions", 460, 600, "optionsPosition", 30,
        "Options" .. (version and ("   v" .. version) or ""))
    local controls = {}
    local function Track(c) controls[#controls + 1] = c; return c end

    local function AddCheck(label, get, set, x, y, tooltip)
        local cb = CreateCheckbox(f, label, get, function(v) set(v); RefreshOptions() end, tooltip)
        cb:SetPoint("TOPLEFT", f, "TOPLEFT", x, y)
        return Track(cb)
    end
    local function DbCheck(label, key, x, y, tooltip, after)
        return AddCheck(label, function() return db[key] end, function(v)
            db[key] = v
            if after then after() end
        end, x, y, tooltip)
    end
    local function Label(text, x, y)
        local fs = CreateText(f, 11, TEXT_DIM)
        fs:SetPoint("TOPLEFT", f, "TOPLEFT", x, y)
        fs:SetText(text)
        return fs
    end

    -- This character
    f.charHeader = CreateSectionHeader(f, "This character", -46)
    AddCheck("Announce on this character", function() return charDB.enabled end,
        function(v) charDB.enabled = v; if UpdateMinimapButton then UpdateMinimapButton() end end, 16, -64,
        "Turn Healer Alert on or off for this character only.\nRight-clicking the minimap button does the same.")
    Label("Healer", 246, -66)
    local mode = CreateSegmented(f, MODE_CHOICES, function() return charDB.mode end,
        function(v) charDB.mode = v; RefreshOptions() end, 54)
    mode:SetPoint("TOPLEFT", f, "TOPLEFT", 284, -62)
    Track(mode)
    f.activeText = CreateText(f, 10, TEXT_DIM)
    f.activeText:SetPoint("TOPLEFT", f, "TOPLEFT", 16, -88)
    f.activeText:SetPoint("RIGHT", f, "RIGHT", -16, 0)

    -- Where
    CreateSectionHeader(f, "Where", -110)
    local function WhereCheck(label, key, x, y, tooltip)
        return AddCheck(label, function() return db.where[key] end, function(v) db.where[key] = v end, x, y, tooltip)
    end
    WhereCheck("Dungeons", "dungeon", 16, -128, "Announce in dungeons.")
    WhereCheck("Raids", "raid", 136, -128, "Announce in raids.")
    WhereCheck("Outdoors in a group", "outdoors", 246, -128,
        "Announce in a group outside instances.\nThe game only allows /say and /yell from a key press outdoors, so these go to party or raid chat.")
    WhereCheck("Battlegrounds and arenas", "pvp", 16, -150,
        "Off by default: /say and /yell are heard by nearby enemies too.")
    WhereCheck("Solo: on-screen alert only", "solo", 246, -150,
        "When you're not in a group, show the on-screen alert. Nothing is sent to chat.")

    -- What counts
    CreateSectionHeader(f, "What counts as unable to cast", -178)
    for i, cat in ipairs(CATEGORY_ORDER) do
        local info = CATEGORY_INFO[cat]
        local col, row = (i - 1) % 3, math.floor((i - 1) / 3)
        AddCheck(info.label, function() return db.cats[cat] end, function(v) db.cats[cat] = v end,
            16 + col * 140, -196 - row * 22, info.tip .. "\nAnnounced as \"" .. info.word .. "\".")
    end

    -- Message
    CreateSectionHeader(f, "Message", -246)
    Label("Channel", 16, -268)
    local channel = CreateSegmented(f, CHANNEL_CHOICES, function() return db.channel end,
        function(v) db.channel = v; RefreshOptions() end, 58)
    channel:SetPoint("TOPLEFT", f, "TOPLEFT", 110, -264)
    Track(channel)

    local TEMPLATE_TIP = "Words in braces are filled in:\n{name} your name\n{status} stunned, feared, silenced, Holy locked...\n{time} how long, like (4s), when known\n\nPress Enter to save, Esc to undo. Clear it to get the default back."
    local rows = {
        { kind = "start", label = "When CC'd" },
        { kind = "again", label = "Can cast again" },
        { kind = "death", label = "When I die" },
    }
    for i, r in ipairs(rows) do
        local y = -294 - (i - 1) * 26
        Label(r.label, 16, y - 4)
        local input = CreateInput(f, 334, function() return db.templates[r.kind] end, function(v)
            db.templates[r.kind] = CleanTemplate(v) or DEFAULT_TEMPLATES[r.kind]
            RefreshOptions()
        end, TEMPLATE_TIP)
        input:SetPoint("TOPLEFT", f, "TOPLEFT", 110, y)
        f["input_" .. r.kind] = input
        Track(input)
    end
    DbCheck("Include how long", "includeTime", 16, -374,
        "Add the time left, like (4s), when the game tells us.\nIn combat this client may hide it; then it's left out.")
    DbCheck("Say when I can cast again", "againEnabled", 146, -374,
        "After an announced crowd control ends, send the \"Can cast again\" line.\nOnly when it lasted at least 2 seconds.")
    DbCheck("Say when I die", "deathEnabled", 330, -374, "Send the \"When I die\" line when you die as the healer.")
    f.preview = CreateText(f, 10, TEXT_DIM)
    f.preview:SetPoint("TOPLEFT", f, "TOPLEFT", 16, -398)
    f.preview:SetPoint("RIGHT", f, "RIGHT", -16, 0)

    -- Spam control
    CreateSectionHeader(f, "Spam control", -424)
    local gap = CreateSlider(f, "Time between messages", 3, 30, 1, function(v) return v .. " s" end,
        function() return db.minGap end, function(v) db.minGap = v end,
        "A new crowd control is announced only when at least this long has passed since the last message.")
    gap:SetPoint("TOPLEFT", f, "TOPLEFT", 16, -442)
    Track(gap)
    local short = CreateSlider(f, "Ignore shorter than", 0, 5, 0.5,
        function(v) return v == 0 and "off" or (string.format("%.1f", v) .. " s") end,
        function() return db.minDuration end, function(v) db.minDuration = v end,
        "Skip very short stuns.\nOnly works when the game tells us how long it lasts.")
    short:SetPoint("TOPLEFT", f, "TOPLEFT", 248, -442)
    Track(short)

    -- On screen
    CreateSectionHeader(f, "On screen", -492)
    DbCheck("Alert banner", "showBanner", 16, -510,
        "Show a banner when you're crowd-controlled, with the time left and whether your group was told.")
    DbCheck("Sound", "playSound", 136, -510, "Play the raid warning sound with the banner.")
    DbCheck("Minimap button", "showMinimap", 246, -510,
        "Show the Healer Alert button on the minimap.\nYou can also type /healeralert minimap.",
        function() UpdateMinimapButton() end)

    local move = CreateFlatButton(f, "Move banner", 100, 22)
    move:SetPoint("TOPLEFT", f, "TOPLEFT", 16, -540)
    move.tooltip = "Show the banner so you can drag it where you want it."
    move:SetScript("OnClick", function() SetBannerMoving(not bannerMoving) end)
    f.moveButton = move
    local preview = CreateFlatButton(f, "Preview", 80, 22)
    preview:SetPoint("LEFT", move, "RIGHT", 8, 0)
    preview.tooltip = "Show the banner and print the message in your chat only. Nothing is sent."
    preview:SetScript("OnClick", function() SlashCmdList.HEALERALERT("test") end)
    local send = CreateFlatButton(f, "Send test", 90, 22)
    send:SetPoint("LEFT", preview, "RIGHT", 8, 0)
    send.tooltip = "Really send one sample line to your channel, to check it works here.\nUses the same channel rules as a real alert."
    send:SetScript("OnClick", function() SlashCmdList.HEALERALERT("test send") end)
    local status = CreateFlatButton(f, "Status", 80, 22)
    status:SetPoint("LEFT", send, "RIGHT", 8, 0)
    status.tooltip = "Print what this client allows, in chat (/healeralert status)."
    status:SetScript("OnClick", function() SlashCmdList.HEALERALERT("status") end)

    f.footer = CreateText(f, 10, TEXT_DIM)
    f.footer:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 16, 12)
    f.footer:SetText("/healeralert help for commands   ·   /healeralert log for recent decisions")

    function f:Refresh()
        self.charHeader:SetText(string.upper("This character" .. (PlayerName() and (": " .. PlayerName()) or "")))
        self.activeText:SetText(ActiveText())
        self.preview:SetText("Preview: |cffdddddd" .. SampleLine("start") .. "|r")
        self.moveButton.label:SetText(bannerMoving and "Done" or "Move banner")
        for _, c in ipairs(controls) do c:Refresh() end
    end
    f:SetScript("OnShow", function(self) self:ApplyOptionsScale(); self:Refresh() end)
    f:SetScript("OnHide", function() if bannerMoving then SetBannerMoving(false) end end)
    return f
end

RefreshOptions = function()
    if options and options:IsShown() then options:Refresh() end
end

local function ToggleOptions()
    if not options then options = CreateOptions() end
    options:SetShown(not options:IsShown())
end

local function OpenOptions()
    if not options then options = CreateOptions() end
    options:Show()
end

local function RegisterSettingsPage()
    local panel = CreateFrame("Frame")
    panel.name = ADDON_TITLE
    local title = CreateText(panel, 16, ACCENT)
    title:SetPoint("TOPLEFT", panel, "TOPLEFT", 16, -16)
    title:SetText(ADDON_TITLE)
    local desc = CreateText(panel, 12, TEXT_MAIN)
    desc:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -10)
    desc:SetText("When you're the healer and get stunned, feared, silenced or otherwise can't cast,\n" ..
        "Healer Alert tells your group in chat.\n\n" ..
        "All settings are in the Healer Alert window. You can also type /healeralert.")
    local open = CreateFlatButton(panel, "Open Options", 120, 24)
    open:SetPoint("TOPLEFT", desc, "BOTTOMLEFT", 0, -14)
    open:SetScript("OnClick", function()
        if not InCombat() and HideUIPanel then
            if SettingsPanel and SettingsPanel:IsShown() then
                pcall(HideUIPanel, SettingsPanel)
            elseif InterfaceOptionsFrame and InterfaceOptionsFrame:IsShown() then
                pcall(HideUIPanel, InterfaceOptionsFrame)
            end
        end
        OpenOptions()
    end)
    if Settings and Settings.RegisterCanvasLayoutCategory and Settings.RegisterAddOnCategory then
        Settings.RegisterAddOnCategory(Settings.RegisterCanvasLayoutCategory(panel, ADDON_TITLE))
    elseif InterfaceOptions_AddCategory then
        InterfaceOptions_AddCategory(panel)
    end
end

-------------------------------------------------------------------------------
-- Minimap button
-------------------------------------------------------------------------------
local minimapButton

local function PositionMinimapButton()
    local angle = math.rad(db.minimapAngle)
    local radius = (Minimap:GetWidth() or 140) / 2 + 10
    minimapButton:ClearAllPoints()
    minimapButton:SetPoint("CENTER", Minimap, "CENTER", math.cos(angle) * radius, math.sin(angle) * radius)
end

local function SetEnabled(on)
    charDB.enabled = on and true or false
    if not charDB.enabled and state then
        state = nil
        if banner and banner:IsShown() and not bannerMoving then banner:Hide() end
    end
    UpdateMinimapButton()
    RefreshOptions()
    Print(charDB.enabled and "on for this character." or "off for this character. Type /healeralert on to turn it back on.")
end

local function CreateMinimapButton()
    if not Minimap or minimapButton then return end
    local b = CreateFrame("Button", "HealerAlertMinimapButton", Minimap)
    b:SetSize(31, 31)
    b:SetFrameStrata("MEDIUM")
    b:SetFrameLevel(8)
    b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    b:RegisterForDrag("LeftButton")
    b:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")
    local bg = b:CreateTexture(nil, "BACKGROUND")
    bg:SetTexture("Interface\\Minimap\\UI-Minimap-Background")
    bg:SetSize(20, 20)
    bg:SetPoint("TOPLEFT", b, "TOPLEFT", 7, -5)
    local icon = b:CreateTexture(nil, "ARTWORK")
    icon:SetTexture(MEDIA .. "icon")
    icon:SetSize(18, 18)
    icon:SetPoint("TOPLEFT", b, "TOPLEFT", 7, -6)
    b.icon = icon -- button collectors (Keyring, MBB...) read .icon
    local border = b:CreateTexture(nil, "OVERLAY")
    border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
    border:SetSize(53, 53)
    border:SetPoint("TOPLEFT", b, "TOPLEFT", 0, 0)

    b:SetScript("OnClick", function(_, button)
        if button == "RightButton" then SetEnabled(not charDB.enabled) else ToggleOptions() end
    end)
    b:SetScript("OnDragStart", function(self)
        self:SetScript("OnUpdate", function()
            local mx, my = Minimap:GetCenter()
            local cx, cy = GetCursorPosition()
            local scale = Minimap:GetEffectiveScale()
            if mx and cx then
                db.minimapAngle = math.deg(math.atan2(cy / scale - my, cx / scale - mx)) % 360
                PositionMinimapButton()
            end
        end)
    end)
    b:SetScript("OnDragStop", function(self) self:SetScript("OnUpdate", nil) end)
    b:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_LEFT")
        GameTooltip:AddLine(ADDON_TITLE, ACCENT[1], ACCENT[2], ACCENT[3])
        GameTooltip:AddLine(ActiveText(), 1, 1, 1, true)
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine("Left-click: options", 1, 1, 1)
        GameTooltip:AddLine("Right-click: turn " .. (charDB.enabled and "off" or "on") .. " for this character", 1, 1, 1)
        GameTooltip:AddLine("Drag: move this button", TEXT_DIM[1], TEXT_DIM[2], TEXT_DIM[3])
        GameTooltip:Show()
    end)
    b:SetScript("OnLeave", function() GameTooltip:Hide() end)
    minimapButton = b
end

UpdateMinimapButton = function()
    if not minimapButton then return end
    local icon = minimapButton.icon
    if icon.SetDesaturated then icon:SetDesaturated(not charDB.enabled) end
    icon:SetAlpha(charDB.enabled and 1 or 0.6)
    if db.showMinimap then
        PositionMinimapButton()
        minimapButton:Show()
    else
        minimapButton:Hide()
    end
end

-------------------------------------------------------------------------------
-- Slash commands
-------------------------------------------------------------------------------
local initialized = false

local function Mark(v)
    if v == true then return "|cff52dc6byes|r" end
    if v == false then return "|cffdf4040no|r" end
    return "|cff8f8f99" .. tostring(v) .. "|r"
end

local function PrintStatus()
    local f = db.facts
    local build = GetBuildInfo and select(1, GetBuildInfo()) or "?"
    Print("status (client " .. tostring(build) .. ")")
    local active, why = Context()
    print("  Now: " .. (active and "|cff52dc6bactive|r" or "|cff8f8f99waiting|r") .. " (" .. why .. ")")
    local g = InGroup() and GroupRole()
    print("  Healer mode: " .. charDB.mode .. "   group role: " .. (g and ROLE_LABEL[g] or "none") ..
        "   Role Lock role: " .. (RoleLockRole() and ROLE_LABEL[RoleLockRole()] or "none") ..
        "   talents: " .. (talentRole == "HEALER" and "healer" or talentRole == "OTHER" and "not healing" or "unknown") ..
        " (" .. tostring(talentNote or "not read yet") .. ")")
    print("  Loss-of-control API: " .. Mark(f.locApi) .. "   events: " .. Mark(supports.locEvents) ..
        "   events seen: " .. tostring(f.locEventsSeen or 0))
    print("  Loss-of-control fields out of combat: " .. Mark(f.locOutOfCombat or "not seen yet") ..
        "   in combat: " .. Mark(f.locCombat or "not seen yet"))
    print("  Types seen: " .. Mark(f.locTypesSeen or "none yet") .. "   most at once: " .. tostring(f.locCountMax or 0))
    local full = FullControl()
    print("  HasFullControl: " .. Mark(type(HasFullControl) == "function" and (full == nil and (f.fullControl or "unknown") or "readable") or "absent") ..
        "   control events: " .. Mark(supports.controlEvents) .. "   seen: " .. Mark(f.controlLostSeen or false))
    print("  \"Can't do that while...\" errors: " .. Mark(supports.uiErrors) .. "   seen: " .. Mark(f.uiErrorSeen or false))
    local heal = HealSchool()
    print("  Interrupts: " .. Mark(supports.interrupts) .. "   seen: " .. tostring(f.interruptsSeen or 0) ..
        "   healing lockouts recognised: " .. tostring(f.lockoutsSeen or 0) ..
        "   your healing school: " .. Mark(heal and SchoolNames(heal) or "any"))
    print("  Silence check (heals unusable): " .. Mark(HEAL_PROBE[PlayerClass() or ""] and true or false) ..
        "   read usable: " .. Mark(healSeenUsable) .. "   in combat: " .. Mark(f.healUsableCombat or "not seen yet") ..
        "   silences caught: " .. tostring(f.silenceChecksHit or 0))
    local lockFn = C_ChatInfo and C_ChatInfo.InChatMessagingLockdown
    print("  Chat lockdown check: " .. Mark(type(lockFn) == "function") .. "   locked now: " .. Mark(ChatLockdown()) ..
        "   ever seen locked: " .. Mark(f.lockdownSeen or false))
    local inside, kind = InInstance()
    local chatType, note = ResolveChannel()
    print("  In instance: " .. Mark(inside) .. " (" .. kind .. ")   channel now: " ..
        (chatType and ChannelName(chatType) or "none") .. (note and (" (" .. note .. ")") or ""))
    print("  Last send: " .. Mark(f.lastSend or "nothing sent yet") .. (f.blocked and ("   game blocked: " .. Mark(f.blocked)) or ""))
    local auraFn = C_Secrets and C_Secrets.ShouldAurasBeSecret
    print("  Auras secret now: " .. Mark(type(auraFn) == "function" and (SafeBool(auraFn) and true or false) or "absent"))
end

local function PrintLog()
    Print("recent decisions (newest last):")
    if #db.log == 0 then print("  nothing yet.") end
    for _, line in ipairs(db.log) do print("  " .. line) end
end

local function PrintHelp()
    Print("commands:")
    print("  /healeralert - open the options window")
    print("  /healeralert on | off - turn it on or off for this character")
    print("  /healeralert channel say | yell | group | off")
    print("  /healeralert mode auto | always | never - when this character counts as the healer")
    print("  /healeralert test - preview the banner and message (nothing sent)")
    print("  /healeralert test send - really send one sample line")
    print("  /healeralert test lockout - preview a healing lockout (add send to really send it)")
    print("  /healeralert status - what this client allows and what the addon sees")
    print("  /healeralert log - the last " .. LOG_SIZE .. " decisions")
    print("  /healeralert minimap - show or hide the minimap button")
    print("  /healeralert reset - reset window and banner positions")
end

local function RunTest(sendIt, lockout)
    local active, why = Context()
    local cat, left, word = "stun", 4, nil
    if lockout then cat, left, word = "lockout", 5, LockWord(HealSchool() or SCHOOL_HOLY) end
    local text = FillTemplate("start", cat, left, word)
    if db.showBanner then
        ShowBanner(cat, left, "Test", word)
        if banner then banner.hideAt = GetTime() + 4 end
        PlayAlertSound()
    end
    local chatType, note = ResolveChannel()
    if not sendIt then
        Print("test: \"" .. text .. "\"")
        print("  Would go to: " .. (chatType and ChannelName(chatType) or "nowhere") .. (note and (" (" .. note .. ")") or ""))
        print("  Right now the addon is " .. (active and "active" or "waiting") .. ": " .. why .. ".")
        return
    end
    if not chatType then
        Print("test not sent: " .. tostring(note) .. ".")
        return
    end
    local sent, result = Announce("start", cat, left, true, word)
    if banner then SetBannerSub(sent and ("Test: " .. result) or ("Test not sent: " .. result)) end
    Print(sent and ("test sent to " .. ChannelName(chatType) .. ".") or ("test not sent: " .. tostring(result) .. "."))
end

SLASH_HEALERALERT1 = "/healeralert"
SLASH_HEALERALERT2 = "/healalert"
SlashCmdList.HEALERALERT = function(msg)
    if not initialized then
        Print("still loading, try again in a moment.")
        return
    end
    local line = string.lower((msg or ""):match("^%s*(.-)%s*$"))
    local cmd, arg = line:match("^(%S*)%s*(.-)$")
    if cmd == "" then
        ToggleOptions()
    elseif cmd == "options" or cmd == "config" or cmd == "settings" then
        OpenOptions()
    elseif cmd == "on" then
        SetEnabled(true)
    elseif cmd == "off" then
        SetEnabled(false)
    elseif cmd == "channel" and IsChoice(CHANNEL_CHOICES, arg) then
        db.channel = arg
        RefreshOptions()
        Print("channel set to " .. arg .. ".")
    elseif cmd == "mode" and IsChoice(MODE_CHOICES, arg) then
        charDB.mode = arg
        RefreshOptions()
        Print("healer mode on this character: " .. arg .. ".")
    elseif cmd == "test" then
        RunTest(arg:find("send", 1, true) ~= nil, arg:find("lock", 1, true) ~= nil)
    elseif cmd == "status" then
        PrintStatus()
    elseif cmd == "log" then
        PrintLog()
    elseif cmd == "minimap" then
        db.showMinimap = not db.showMinimap
        UpdateMinimapButton()
        RefreshOptions()
        Print(db.showMinimap and "minimap button shown." or "minimap button hidden. Type /healeralert minimap to bring it back.")
    elseif cmd == "reset" then
        db.optionsPosition, db.bannerPosition = nil, nil
        if options then ApplyFramePosition(options, "optionsPosition", "CENTER", 0, 30) end
        if banner then ApplyFramePosition(banner, "bannerPosition", "TOP", 0, -170) end
        Print("window and banner positions reset.")
    else
        PrintHelp()
    end
end

-------------------------------------------------------------------------------
-- Events
-------------------------------------------------------------------------------
local eventFrame = CreateFrame("Frame")

local function TryRegister(event)
    return (pcall(eventFrame.RegisterEvent, eventFrame, event))
end

local function UIErrorCategory(...)
    for i = 1, select("#", ...) do
        local v = select(i, ...)
        if type(v) == "string" and not IsSecret(v) then
            for key, cat in pairs(UI_ERROR_CATEGORY) do
                local text = rawget(_G, key)
                if type(text) == "string" and text ~= "" and v == text then return cat end
            end
        end
    end
    return nil
end

local function Initialize()
    LoadSaved()
    local api = ResolveLossOfControl()
    supports.loc = api ~= "absent"
    Fact("locApi", api)
    local build = GetBuildInfo and select(1, GetBuildInfo())
    if type(build) == "string" then Fact("build", build) end

    supports.locEvents = TryRegister("LOSS_OF_CONTROL_ADDED")
    supports.locEvents = TryRegister("LOSS_OF_CONTROL_UPDATE") and supports.locEvents
    supports.controlEvents = TryRegister("PLAYER_CONTROL_LOST")
    TryRegister("PLAYER_CONTROL_GAINED")
    supports.uiErrors = TryRegister("UI_ERROR_MESSAGE")
    supports.interrupts = (pcall(eventFrame.RegisterUnitEvent, eventFrame, "UNIT_SPELLCAST_INTERRUPTED", "player"))
        or TryRegister("UNIT_SPELLCAST_INTERRUPTED")
    for _, e in ipairs({ "PLAYER_ENTERING_WORLD", "PLAYER_DEAD", "PLAYER_ALIVE", "PLAYER_UNGHOST",
        "GROUP_ROSTER_UPDATE", "PLAYER_ROLES_ASSIGNED", "CINEMATIC_START", "CINEMATIC_STOP",
        "PLAY_MOVIE", "STOP_MOVIE", "ADDON_ACTION_BLOCKED", "ADDON_ACTION_FORBIDDEN",
        "PLAYER_TALENT_UPDATE", "TRAIT_CONFIG_UPDATED", "ACTIVE_TALENT_GROUP_CHANGED",
        "PLAYER_SPECIALIZATION_CHANGED", "PLAYER_REGEN_ENABLED" }) do
        TryRegister(e)
    end
    Safe(RegisterSettingsPage)
    Safe(CreateMinimapButton)
    Safe(UpdateMinimapButton)
    pauseUntil = GetTime() + 3
    initialized = true
end

local handlers = {
    -- Newer clients pass the unit first; older ones pass an index. Only other units are skipped.
    LOSS_OF_CONTROL_ADDED = function(unit)
        if IsSecret(unit) then
            Fact("locEventUnit", "secret")
            return
        end
        if type(unit) == "string" and unit ~= "player" then
            Fact("locEventUnit", unit:sub(1, 20))
            return
        end
        Fact("locEventsSeen", (db.facts.locEventsSeen or 0) + 1)
        Log("game: loss-of-control event")
        local n = LocCountNow()
        locAddedAt, locBaseline = GetTime(), n and math.max(0, n - 1) or nil
        TryHiddenLock()
        Update()
    end,
    -- Your own cast was interrupted (also by moving or Esc: only counts paired with a loss of control).
    UNIT_SPELLCAST_INTERRUPTED = function(unit, _, spellID)
        if IsSecret(unit) or unit ~= "player" then return end
        Fact("interruptsSeen", (db.facts.interruptsSeen or 0) + 1)
        interruptAt, interruptSpell = GetTime(), spellID
        TryHiddenLock()
        Update()
    end,
    LOSS_OF_CONTROL_UPDATE = function(unit)
        if IsSecret(unit) or (type(unit) == "string" and unit ~= "player") then return end
        Update()
    end,
    PLAYER_CONTROL_LOST = function()
        Fact("controlLostSeen", true)
        Log("game: control lost")
        Update()
    end,
    PLAYER_CONTROL_GAINED = function()
        Log("game: control regained")
        Update()
    end,
    UI_ERROR_MESSAGE = function(...)
        local cat = UIErrorCategory(...)
        if not cat then return end
        Fact("uiErrorSeen", cat)
        reported = { cat = cat, start = GetTime(), untilTime = GetTime() + 3 }
        Update()
    end,
    PLAYER_ENTERING_WORLD = function()
        pauseUntil = GetTime() + 3
        state, reported, controlLostSince = nil, nil, nil
        hiddenLock, interruptAt, locAddedAt, unusableSince = nil, nil, nil, nil
        talentsStale = true
        -- A loading screen ends whatever was going on: never leave an alert behind.
        if banner and banner:IsShown() and not bannerMoving then banner:Hide() end
        if not charDB.hinted then
            charDB.hinted = true
            C_Timer.After(5, function()
                Print("ready. Type /healeralert for options; it speaks up when you're the healer and can't cast.")
            end)
        end
    end,
    PLAYER_DEAD = OnDeath,
    PLAYER_ALIVE = function()
        if not SafeBool(UnitIsDeadOrGhost, "player") then deadAnnounced = false end
    end,
    PLAYER_UNGHOST = function() deadAnnounced = false end,
    GROUP_ROSTER_UPDATE = function() RefreshOptions() end,
    PLAYER_ROLES_ASSIGNED = function() RefreshOptions() end,
    PLAYER_TALENT_UPDATE = function() talentsStale = true end,
    TRAIT_CONFIG_UPDATED = function() talentsStale = true end,
    ACTIVE_TALENT_GROUP_CHANGED = function() talentsStale = true end,
    PLAYER_SPECIALIZATION_CHANGED = function() talentsStale = true end,
    PLAYER_REGEN_ENABLED = function() if talentsStale then RefreshTalents() end end,
    CINEMATIC_START = function() inCinematic = true end,
    CINEMATIC_STOP = function() inCinematic = false; pauseUntil = GetTime() + 1 end,
    PLAY_MOVIE = function() inCinematic = true end,
    STOP_MOVIE = function() inCinematic = false; pauseUntil = GetTime() + 1 end,
    ADDON_ACTION_BLOCKED = function(addon, fn)
        if addon ~= ADDON_NAME then return end
        -- The game refused a chat line: stop using that channel until /reload.
        local what = type(fn) == "string" and not IsSecret(fn) and fn or "?"
        Fact("blocked", what)
        Log("the game blocked " .. what)
        if what:find("SendChatMessage") then
            blockedThisSession.SAY, blockedThisSession.YELL = true, true
            Print("the game blocked an automatic chat line. /say and /yell now go to group chat until /reload.")
        end
    end,
}
handlers.ADDON_ACTION_FORBIDDEN = handlers.ADDON_ACTION_BLOCKED

eventFrame:RegisterEvent("PLAYER_LOGIN")
eventFrame:SetScript("OnEvent", function(_, event, ...)
    if event == "PLAYER_LOGIN" then
        local ok, err = pcall(Initialize)
        if not ok then Print("failed to load: " .. tostring(err)) end
        return
    end
    if not initialized then return end
    local handler = handlers[event]
    if handler then Safe(handler, ...) end
end)

-- 10 checks a second: catches crowd control the events miss and ends it on time.
local elapsed = 0
eventFrame:SetScript("OnUpdate", function(_, dt)
    if not initialized or not charDB.enabled then return end
    elapsed = elapsed + dt
    if elapsed < 0.1 then return end
    elapsed = 0
    Safe(Update)
end)
