-- Playing (client): S.Play, S.Loop, and S.Emit under them, which every sound of ours goes through.
--
-- The engine has 64 channels for sounds that come and go: voices, steps, guns, everybody's add-ons; the 65th cuts one off that still
-- sounds. So nothing starts that could not be heard where the player is, and no more than S.A_SECOND in a second and S.A_FRAME in a
-- frame (voices come from life_voice.lua, which counts for itself). Walls (10 dB), distance and side are the engine's own work.
local S = mmdhl.Sounds
local min, max, floor, random, log10 = math.min, math.max, math.floor, math.random, math.log10
S.A_SECOND, S.A_FRAME = 40, 10
S.LOOPS = 8          -- loops at a time
S.FORGOTTEN = .5     -- seconds without a word after which a loop goes quiet by itself
S.FAINT = -32        -- dB under its own loudness: past it nobody hears a sound beside anything else
S.DULL = 30          -- the engine's effect for what sounds under water while the ear is above it
S.CROWDS = {["glass underfoot"] = 3, ["glass bits"] = 8, ["glass blows"] = 3} -- sounds at a time over all names that belong to one crowd (g.crowd)
S.count = {played = 0, far = 0, busy = 0}

local open = {}
function S.Open(name)
    if open[name] == nil then open[name] = S.Lies(name) end
    return open[name]
end
local loaded, soundedAt, go = false, -1
hook.Add("InitPostEntity", "MMDHL.Sounds", function()
    hook.Remove("InitPostEntity", "MMDHL.Sounds")
    for name in pairs(S.bank.archives) do S.Open(name) end
    loaded = true
    go()
end)
function S.Has(name)
    local g = isstring(name) and name ~= "archives" and S.bank[name] or nil
    return g ~= nil and (g.a == nil or S.Open(g.a))
end

-- What distance takes, in dB, as the engine does it: nothing within 36 units at 60 dB (twice as far each 6 dB more), then 6 dB for each
-- doubling, and 4 dB more every 1200 units.
local near = {}
function S.Loss(level, distance)
    local n = near[level]
    if not n then n = 36 * 10 ^ ((level - 60) / 20) near[level] = n end
    return (distance > n and 20 * log10(n / distance) or 0) - distance / 300
end

local tokens, tokensAt, frame, inFrame = S.A_FRAME * 2, 0, 0, 0
local function room()
    local now, f = RealTime(), FrameNumber()
    if f ~= frame then frame, inFrame = f, 0 end
    tokens = min(S.A_FRAME * 2, tokens + max(0, now - tokensAt) * S.A_SECOND)
    tokensAt = now
    if tokens < 1 or inFrame >= S.A_FRAME then return false end
    tokens, inFrame = tokens - 1, inFrame + 1
    return true
end

-- What comes in crowds shares a few places: whoever wades through dice is heard, not each foot in each heap, and a shop front that falls is one
-- crash, not each of thirty pieces. The thin last third of a sound does not count, a loop does while it is heard.
local crowds, loops = {}, {}
local function crowded(g)
    local list, now, n = crowds[g.crowd], RealTime(), 0
    if not list then list = {} crowds[g.crowd] = list end
    for i = #list, 1, -1 do
        if now >= list[i] or list[i] > now + 60 then list[i] = list[#list] list[#list] = nil else n = n + 1 end
    end
    for loop in pairs(loops) do if loop.group.crowd == g.crowd and loop.volume > 0 then n = n + 1 end end
    return n >= (S.CROWDS[g.crowd] or 3), list
end

-- One file at a place or on an entity. Returns true, or nil and why.
function S.Emit(path, at, level, volume, pitch, channel, dsp)
    if volume <= .004 then return nil, "far" end
    local place = isvector(at) and at
    if not place then
        if not IsValid(at) then return nil, "none" end
        place = at:WorldSpaceCenter()
    end
    if S.Loss(level, EyePos():Distance(place)) + 20 * log10(volume) < S.FAINT then S.count.far = S.count.far + 1 return nil, "far" end
    if not room() then S.count.busy = S.count.busy + 1 return nil, "busy" end
    S.count.played = S.count.played + 1
    soundedAt = RealTime()
    pitch = floor(min(255, max(20, pitch)) + .5)
    if isvector(at) then EmitSound(path, at, 0, channel or CHAN_AUTO, min(1, volume), level, 0, pitch, dsp or 0)
    else at:EmitSound(path, level, pitch, min(1, volume), channel or CHAN_AUTO, 0, dsp or 0) end
    return true
end

function S.Play(name, at, strength, pitch, volume, dice)
    local g = isstring(name) and S.bank[name]
    if not g or not g.ms or g.a and not S.Open(g.a) then return nil, "none" end
    strength = strength or .5
    local full, crowd = false, nil
    if g.crowd then full, crowd = crowded(g) end
    if full then S.count.busy = S.count.busy + 1 return nil, "busy" end
    local take, tier = S.Choose(g, strength, dice)
    -- (The first time one is heard on a map: the take that was handed over ahead, whatever the dice says. On every computer the same one.)
    local first = g.first and g.first[tier]
    local handed = first and S.Takes(g)[tier][first]
    if handed and S.Known(handed[1]) then take = handed else handed = nil end
    local turn = (pitch or 100) * (g.pitch or 1) * (1 + (random() * 2 - 1) * (g.turn or 3) / 100)
    local done, why = S.Emit(take[1], at, g.level, S.Loudness(g, strength) * (volume or 1), turn)
    if not done then return nil, why end
    if first then g.first[tier] = nil if handed then g.last[tier] = first end end
    if crowd then crowd[#crowd + 1] = RealTime() + take[2] * 66 / turn end
    return take[2] * 100 / turn
end

-- Handing over ahead -------------------------------------------------------------------------------------------------------------
-- The first play of a clip takes it from the disk up into the engine while the game stands still: 1.4 ms on a quick disk, at times 11;
-- every later one takes 0.06. SoundDuration does the same work at a moment one can choose. So the few clips that will probably be heard
-- first are handed over before: one at a time, for a hundredth of the time at most, only while nothing of ours sounds, never while a map loads,
-- each once a map. Everything else pays at its own first play. Nothing runs when the list is empty.
-- (Never file.AsyncRead: the game gives an answer that is still under way when a map ends to the next map's Lua.)
S.A_HAND = .05 -- seconds between two, at least, and a hundred times what the last one took: a hundredth of the time, on a slow disk too
S.QUIET = .25  -- seconds without a sound of ours before the next
-- What comes first, counted in the sessions of the round these sounds were made in: name, strength's tier. (Who falls into water goes in
-- with the feet.)
local FIRST = {
    ["water."] = {{"water.limb", 3}, {"water.limb", 2}, {"water.body", 3}, {"water.crate", 3}, {"water.rise", 1}, {"water.fallback", 2}},
    ["glass."] = {{"glass.break_medium", 1}, {"glass.break_large", 1}, {"glass.body", 1}, {"glass.ring", 1}, {"glass.shatter", 1}, {"glass.crack", 2}},
}
-- ... and of a voice: two cries, the gasp of a startle, the ground, a pull, and getting her breath back.
local FIRST_OF_A_VOICE = {"hurt1", "hurt2", "startle", "land", "effort", "in2", "out2"}
local hands, handAt, handTo, handing = {}, 1, 0, false
local asked, ready = {}, {} -- what was asked for; the clips the engine has
local function hand()
    local item = hands[handAt]
    if not item then handAt, handTo, handing = 1, 0, false return end
    if RealTime() - soundedAt < S.QUIET then timer.Simple(S.QUIET, hand) return end
    hands[handAt] = nil
    handAt = handAt + 1
    local began = SysTime()
    if istable(item) then -- a voice's moment: the clip its first dice means
        local clip = S.Voices.Clip(item[1], item[2], S.Voices.First(item[1], item[2]))
        item = clip and clip.path
    end
    if item and not ready[item] then SoundDuration(item) ready[item] = true end
    timer.Simple(max(S.A_HAND, (SysTime() - began) * 100), hand)
end
go = function() if loaded and not handing and handAt <= handTo then handing = true timer.Simple(S.A_HAND, hand) end end
local function add(item) handTo = handTo + 1 hands[handTo] = item end
-- One take of a name's tier, which S.Play then plays the first time that tier is heard.
local function addTake(name, tier)
    local g = S.bank[name]
    if not g or not g.ms or g.loop or g.a and not S.Open(g.a) then return end
    local list = S.Takes(g)[tier]
    if not list or g.last[tier] then return end
    g.first = g.first or {}
    g.first[tier] = S.First(name .. tier, #list) + 1
    add(list[g.first[tier]][1])
end
-- Something may sound soon. what: "water." or "glass." (the six that come first there), a name ("glass.crack": one take for each strength), or a
-- short list of paths. Returns whether nothing is left to hand over.
function S.Ready(what)
    if istable(what) then
        for _, path in ipairs(what) do if isstring(path) and not asked[path] then asked[path] = true add(path) end end
    elseif isstring(what) and not asked[what] then
        asked[what] = true
        if FIRST[what] then for _, f in ipairs(FIRST[what]) do addTake(f[1], f[2]) end
        elseif what ~= "archives" and S.bank[what] and S.bank[what].ms then for tier = 1, #S.bank[what].ms do addTake(what, tier) end end
    end
    go()
    return handAt > handTo and not handing
end
-- Whether the engine has a clip already.
function S.Known(path) return ready[path] == true end
function S.Voices.Ready(id)
    if isstring(id) and not asked[id] and S.Voices.Here() then
        asked[id] = true
        for _, moment in ipairs(FIRST_OF_A_VOICE) do add({id, moment}) end
        go()
    end
    return handAt > handTo and not handing
end

-- Loops -------------------------------------------------------------------------------------------------------------------------
-- The game keeps one patch of a file on an entity: of two, both set the volume of the same sound, and the end of the one ends the other.
-- So a loop that is asked for again is handed back while it runs, and ended at once where it still fades.
local fading = {}
local LOOP = {}
LOOP.__index = LOOP
local function watch()
    local now, any = RealTime(), false
    for loop in pairs(loops) do
        if not IsValid(loop.ent) then loop:Stop(0)
        elseif now - loop.at > S.FORGOTTEN then loop:Stop(.25)
        else any = true end
    end
    if not any then timer.Remove("MMDHL.Sounds.Loops") end
end
function LOOP:Set(strength, pitch, fade)
    self.at = RealTime()
    if self.gone then return end
    local volume = min(1, S.Loudness(self.group, strength)) * (strength > 0 and 1 or 0)
    pitch = floor(min(255, max(20, pitch or 100)) + .5)
    if math.abs(volume - self.volume) >= .02 or volume == 0 and self.volume ~= 0 then self.patch:ChangeVolume(volume, fade or .1) self.volume = volume end
    if math.abs(pitch - self.pitch) >= 1 then self.patch:ChangePitch(pitch, fade or .1) self.pitch = pitch end
end
function LOOP:Stop(fade)
    if self.gone then return end
    self.gone = true
    loops[self] = nil
    fade = fade or .2
    if fade > 0 and self.volume > 0 and IsValid(self.ent) then
        self.patch:FadeOut(fade)
        self.till = RealTime() + fade
        fading[#fading + 1] = self
    else self.patch:Stop() end
end
function S.Loop(name, ent)
    local g = isstring(name) and S.bank[name]
    if not g or not g.loop or not IsValid(ent) or g.a and not S.Open(g.a) then return nil, "none" end
    local take = S.Choose(g, .5, ent:EntIndex())
    local n, now = 0, RealTime()
    for loop in pairs(loops) do
        if loop.ent == ent and loop.file == take[1] then loop.at = now return loop end
        n = n + 1
    end
    for i = #fading, 1, -1 do
        local old = fading[i]
        local same = old.ent == ent and old.file == take[1]
        if same then old.patch:Stop() end
        if same or now >= old.till or not IsValid(old.ent) then fading[i] = fading[#fading] fading[#fading] = nil end
    end
    if n >= S.LOOPS or g.crowd and crowded(g) then return nil, "busy" end
    local patch = CreateSound(ent, take[1])
    if not patch then return nil, "none" end
    patch:SetSoundLevel(g.level)
    patch:PlayEx(0, 100)
    local loop = setmetatable({ent = ent, file = take[1], group = g, patch = patch, volume = 0, pitch = 100, at = now}, LOOP)
    loops[loop] = true
    if not timer.Exists("MMDHL.Sounds.Loops") then timer.Create("MMDHL.Sounds.Loops", .1, 0, watch) end
    return loop
end
S.loops = loops
