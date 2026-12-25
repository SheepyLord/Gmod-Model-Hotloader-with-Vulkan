-- Which take of which name (both realms; no sound is played here, no file is opened).
--
-- bank.lua holds the names (S.bank): a group is {a = archive or nil for the game's own files, n = the name its files begin with, or
-- f = {{path, ...} a tier}, ms = {"653 702" the takes' lengths a tier}, level = dB, quiet = loudness at strength 0, gain = loudness,
-- loop = true, turn = percent of pitch it changes by itself}. The tiers are light to heavy; strength picks one.
-- voices.lua and its parts hold the voices (S.voiceData): see S.Voices below. All of these files are made by tools/sound/build_sounds.py.
local S = mmdhl.Sounds
local floor, min, max, random = math.floor, math.min, math.max, math.random
S.ROOT = "mmdhl_vanilla/"
S.bank = include("mmdhl/sounds/bank.lua")
S.voiceData = include("mmdhl/sounds/voices.lua")
for i = 1, S.voiceData.parts do
    if SERVER then AddCSLuaFile("mmdhl/sounds/voices_" .. i .. ".lua") end
    for who, clips in pairs(include("mmdhl/sounds/voices_" .. i .. ".lua")) do S.voiceData.clips[who] = clips end
end

-- A group's takes, put together at its first use: {{path, seconds}, ...} a tier.
local function takes(g)
    local t = {}
    for tier, lengths in ipairs(g.ms) do
        local list, i = {}, 0
        for ms in string.gmatch(lengths, "%d+") do
            i = i + 1
            list[i] = {g.f and g.f[tier][i] or string.format("%s%s_%d_%02d.wav", S.ROOT, g.n, tier, i), tonumber(ms) / 1000}
        end
        t[tier] = list
    end
    g.t, g.last = t, {}
    return t
end
S.Takes = takes

-- Chooses: the same dice gives the same take on every computer; without one it is thrown here, never the same take twice running.
function S.Choose(g, strength, dice)
    local t = g.t or takes(g)
    local tiers = #t
    local tier = tiers > 1 and min(tiers, 1 + floor(max(0, strength) * tiers)) or 1
    local list = t[tier]
    local n = #list
    local i
    if dice then i = floor(dice) % n + 1
    else
        i = random(n)
        if i == g.last[tier] then i = i % n + 1 end
        g.last[tier] = i
    end
    return list[i], tier
end
-- Where something with n takes begins on a map, 0 to n - 1: the same on every computer, another one on another map or day.
function S.First(what, n) return tonumber(util.CRC(what .. game.GetMap() .. os.date("%j"))) % n end
-- How loud, 0 to 1, for a strength.
function S.Loudness(g, strength)
    local quiet = g.quiet or 1
    return (quiet + (1 - quiet) * min(1, max(0, strength)) ^ 1.3) * (g.gain or 1)
end
-- path, level (dB), volume (0 to 1), seconds, pitch (percent); nil when there is no such name.
function S.Pick(name, strength, dice)
    local g = isstring(name) and name ~= "archives" and S.bank[name]
    if not g then return nil end
    strength = strength or .5
    local take = S.Choose(g, strength, dice)
    return take[1], g.level, S.Loudness(g, strength), take[2], 100
end

-- Voices ------------------------------------------------------------------------------------------------------------------------
-- S.voiceData = {list = {{id=, name=, gender=, style=, temper=, hz=, timbre=, kin=, turn=}, ...}, kinds = {[moment] = {kind=, level=,
--   gain=}}, clips = {[voice or timbre] = {[moment] = {"<ms>:<mouth>" or "<ms>:<mouth>|<file of another moment>", ...}}}}.
-- The mouth: one character a thirtieth of a second, S.Voices.MOUTH. What a voice has nothing of its own for comes from its timbre (breaths:
-- air without a tone fits everybody) or from its nearest relative in pitch, turned to its own height (turn, percent).
local V = {}
S.Voices = V
V.MOUTH = {}
do -- "#" is silence, "c" the loudest: 64 steps of characters that need no escape (no quotation mark, no backslash)
    local at = 0
    for c = 35, 126 do
        if c ~= 92 and at < 64 then V.MOUTH[c] = string.char(floor(at / 63 * 255 + .5)) at = at + 1 end
    end
end
local byVoice = {}
local made = {} -- voice .. moment -> list of clips
-- The Workshop GMA holds ordinary sound files. A source checkout without
-- recordings keeps the game's own sounds and never mounts a separate archive.
local here
local none = {}
function S.Lies(name)
    local a = S.bank.archives[name]
    return a and file.Exists("sound/" .. a.probe, "GAME") or false
end
function V.Here()
    if here == nil then
        here = true
        for _, name in ipairs({"cries", "women", "men"}) do
            local there
            if CLIENT then there = S.Open(name) else there = S.Lies(name) end
            if not there then here = false end
        end
    end
    return here
end
function V.List() return V.Here() and S.voiceData.list or none end
local function voice(id)
    if next(byVoice) == nil then for _, v in ipairs(S.voiceData.list) do byVoice[v.id] = v end end
    return byVoice[id]
end
-- The takes one of them has of a moment, added to a list as this voice says them, up to `most`.
local function add(list, v, from, moment, kind, most)
    local of = from and S.voiceData.clips[from]
    local rows = of and of[moment]
    if not rows then return false end
    -- (Air that all share comes from a throat of her size.)
    local turn = from == v.id and 100 or from == v.timbre and floor(V.Throat(v.id) * 100 + .5) or v.turn or 100
    for i, row in ipairs(rows) do
        if #list >= most then break end
        local ms, mouth, other = string.match(row, "^(%d+):([^|]*)|?(.*)$")
        list[#list + 1] = {path = string.format("%sv/%s/%s.wav", S.ROOT, from, other ~= "" and other or string.format("%s_%02d", moment, i)), seconds = tonumber(ms) / 1000,
            env = (string.gsub(mouth, ".", function(c) return V.MOUTH[string.byte(c)] end)), rate = 30, kind = kind.kind,
            level = kind.level, gain = kind.gain, pitch = turn}
    end
    return true
end
-- What somebody says again and again while she holds on for a minute, and most voices have twice or three times: below four of her own, her
-- nearest relative's are added at her height.
V.FEW = {strain = 4, sigh = 4, shiver = 4, cough = 4, fear = 4}
local function build(v, moment)
    local kind = S.voiceData.kinds[moment]
    if not kind then return false end
    for _, from in ipairs({v.id, v.timbre or false, v.kin or false}) do
        local list = {}
        if add(list, v, from, moment, kind, 1e9) then
            local few = from == v.id and v.kin and v.kin ~= v.id and V.FEW[moment]
            if few and #list < few then add(list, v, v.kin, moment, kind, few) end
            return list
        end
    end
    return false
end
local function clips(id, moment)
    local v = voice(id)
    if not v or not V.Here() then return false end
    local of = made[id]
    if not of then of = {} made[id] = of end
    local list = of[moment]
    if list == nil then list = build(v, moment) of[moment] = list end
    return list
end
-- The dice a moment begins with on a map: the same on the server, which throws it, and in each game, which has that clip handed over to the
-- engine ahead (play.lua). Another one on another map or day.
function V.First(id, moment)
    local list = clips(id, moment)
    return list and S.First(id .. moment, #list) or 0
end
-- All takes a voice has of a moment, as Clip gives them; nil when nobody has anything for it. Read only.
function V.Takes(id, moment) return clips(id, moment) or nil end
-- How small her throat is, by the height she speaks at: what turns air that all share (.88 to 1.14).
function V.Throat(id)
    local v = voice(id)
    return v and v.hz and min(1.14, max(.88, (v.hz / (v.gender == "male" and 110 or 270)) ^ .3)) or 1
end
-- The same clip for the same three on every computer; nil when nobody has anything for it.
function V.Clip(id, moment, n)
    local list = clips(id, moment)
    if not list then return nil end
    return list[(floor(n or 0) % #list) + 1]
end
-- A number for Clip that goes through all the takes before one comes again (whoever throws the dice asks for it here).
local bags = {}
function V.Dice(id, moment)
    local list = clips(id, moment)
    local n = list and #list or 1
    local key = id .. moment
    local bag = bags[key]
    local new = not bag
    if new then bag = {} bags[key] = bag end
    if #bag == 0 then
        for i = 1, n do bag[i] = i - 1 end
        for i = n, 2, -1 do local j = random(i) bag[i], bag[j] = bag[j], bag[i] end
        if n > 1 and bag[n] == bag.last then bag[n], bag[1] = bag[1], bag[n] end
        if new then
            local first = V.First(id, moment)
            for i = 1, n do if bag[i] == first then bag[i], bag[n] = bag[n], bag[i] break end end
        end
    end
    local i = bag[#bag]
    bag[#bag] = nil
    bag.last = i
    return i + n * random(0, max(0, floor(4096 / n) - 1))
end
