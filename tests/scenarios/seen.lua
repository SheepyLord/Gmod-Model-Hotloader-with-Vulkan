-- A character that was just spawned waits until it is drawn, and nobody alive stays hidden: the server's part of
-- mmdhl/seen.lua as shipped, on a made-up game. (The client's part: hotloader_handover_harness.lua, scenario `watched`.)
-- usage: luajit hotloader_seen_harness.lua <scenario> <the add-on's lua/mmdhl folder>
local scenario, folder = arg[1], arg[2]
local function check(ok, why) if not ok then error("FAIL " .. tostring(why), 2) end end
local now, timers, hooks, sent, receive, said, cvars = 50, {}, {}, {}, nil, {}, {}
CLIENT, SERVER, FCVAR_ARCHIVE, MOVETYPE_NONE, MOVETYPE_STEP, MASK_SOLID_BRUSHONLY, MASK_NPCSOLID_BRUSHONLY = false, true, 128, 0, 3, 16395, 147467
local V = {} V.__index = V
function Vector(x, y, z) return setmetatable({x = x or 0, y = y or 0, z = z or 0}, V) end
V.__add = function(a, b) return Vector(a.x + b.x, a.y + b.y, a.z + b.z) end V.__sub = function(a, b) return Vector(a.x - b.x, a.y - b.y, a.z - b.z) end V.__unm = function(a) return Vector(-a.x, -a.y, -a.z) end
function V:DistToSqr(b) return (self.x - b.x) ^ 2 + (self.y - b.y) ^ 2 + (self.z - b.z) ^ 2 end
-- The made-up world: a floor 6 thick at 0 with nothing under it, and walls (boxes {x1, y1, x2, y2}) without an end, or
-- from one height to another ({x1, y1, x2, y2, z1, z2}: a ceiling).
-- hill(x, y): how high the ground is there (terrain: under it there is room again, and a floor, 400 deeper); nil: the flat floor.
local walls, hill = {}, nil
local function under(x, y, r) local h = -1e9 for _, d in ipairs({{-r, -r}, {-r, r}, {r, -r}, {r, r}, {0, 0}}) do h = math.max(h, hill(x + d[1], y + d[2])) end return h end
local function solid(x, y, z, low, high, r) if hill then local h = under(x, y, r or 11) return z + low < h and z + high > h - 30 or z + low < h - 430 end if z + high > -6 and z + low < 0 then return true end r = r or 11 for _, w in ipairs(walls) do if x > w[1] - r and x < w[3] + r and y > w[2] - r and y < w[4] + r and z + high > (w[5] or -1e9) and z + low < (w[6] or 1e9) then return true end end return false end
function IsValid(v) return type(v) == "table" and v.valid ~= false end
function isnumber(v) return type(v) == "number" end
function CurTime() return now end
function MsgN(text) said[#said + 1] = text end
function CreateConVar(name, default) cvars[name] = default return {GetFloat = function() return tonumber(cvars[name]) end} end
util = {AddNetworkString = function() end,
    IsInWorld = function(at) return (hill or at.z > 0) and not solid(at.x, at.y, at.z, 0, 0, 0) end,
    TraceHull = function(t)
        local a, b = t.start, t.endpos
        local r = t.maxs.x
        if solid(a.x, a.y, a.z, t.mins.z, t.maxs.z, r) then return {StartSolid = true, Hit = true, HitPos = a, HitNormal = Vector()} end
        local z = a.z while z > b.z do z = z - 1 if solid(a.x, a.y, z, t.mins.z, t.maxs.z, r) then return {StartSolid = false, Hit = true, HitPos = Vector(a.x, a.y, z + 1), HitNormal = Vector(0, 0, 1)} end end
        return {StartSolid = false, Hit = false, HitPos = b, HitNormal = Vector()}
    end,
    TraceLine = function(t) for k = 0, 60 do local s = k / 60 local x, y, z = t.start.x + (t.endpos.x - t.start.x) * s, t.start.y + (t.endpos.y - t.start.y) * s, t.start.z + (t.endpos.z - t.start.z) * s
        if hill and z < hill(x, y) then return {Fraction = s} end
        for _, w in ipairs(walls) do if x > w[1] and x < w[3] and y > w[2] and y < w[4] and z > (w[5] or -1e9) and z < (w[6] or 1e9) then return {Fraction = s} end end end return {Fraction = 1} end}
timer = {Exists = function(id) return timers[id] ~= nil end, Remove = function(id) timers[id] = nil end,
    Create = function(id, every, _, f) timers[id] = {every = every, at = now + every, f = f} end}
hook = {Add = function(event, id, f) hooks[event] = f end}
local message
net = {Start = function() message = {} end, WriteUInt = function(v) message[#message + 1] = v end, Send = function(to) message.to = to sent[#sent + 1] = message end, Receive = function(_, f) receive = f end,
    ReadUInt = function() return table.remove(message, 1) end}
local entities, players = {}, {}
function Entity(index) return entities[index] or {valid = false} end
player = {GetHumans = function() return players end}
game = {SinglePlayer = function() return false end}
local bodies = {}
mmdhl = {active = {Waiting = function(npc) return bodies[npc] == true end}}
dofile(folder .. "/seen.lua")
local S = mmdhl.seen
local function person(sees) local p = {valid = true, sees = sees ~= false, MMDHLCatalogAt = 1} p.pos = Vector(200, 0, 1) function p:TestPVS(what) check(what.GetPos, "asked for the entity, not for a place") return self.sees end function p:GetPos() return self.pos end function p:EyePos() return self.pos + Vector(0, 0, 64) end players[#players + 1] = p return p end
local function soldier(fields)
    local e = {valid = true, health = 60, solid = true, move = MOVETYPE_STEP, nw = {}, took = 2, conditions = {}, index = #entities + 1, now = 1}
    function e:EntIndex() return self.index end function e:GetCreationID() return self.index end
    function e:IsNPC() return true end function e:Health() return self.health end function e:IsSolid() return self.solid end function e:SetNotSolid(v) self.solid = not v end
    function e:GetNPCState() return self.state or 1 end function e:SetSchedule(s) self.now = s self.sent = s end
    function e:GetMoveType() return self.move end function e:SetMoveType(v) self.move = v end function e:GetParent() return {valid = false} end
    function e:GetNoDraw() return self.hidden == true end function e:SetNoDraw(v) self.hidden = v self.nw.MMDHLNoDraw = v end function e:DrawShadow() end
    function e:GetNW2Bool(k, d) local v = self.nw[k] if v == nil then return d end return v end function e:SetNW2Bool(k, v) self.nw[k] = v end
    e.born = now function e:GetCreationTime() return self.born end function e:OBBMins() return Vector(-16, -16, 0) end function e:OBBMaxs() return Vector(16, 16, 72) end
    e.pos = Vector(0, 0, 1) e.going = Vector() function e:GetPos() return self.pos end function e:SetPos(at) self.pos = at end function e:GetVelocity() return self.going end function e:SetVelocity(v) self.going = self.going + v end
    function e:WorldSpaceCenter() return self.pos + Vector(0, 0, 36) end function e:GetInternalVariable() return self.took end function e:SetSaveValue(_, v) self.took = v end
    -- (What the game does with the two: it is frozen, and it goes on.)
    -- (A freeze and a thaw are heeded with its next thought; slow: that has not come yet. A thaw nobody needed stays, and ends the next freeze.)
    function e:SetCondition(c) if c == 67 then if self.thaws then self.thaws = nil elseif not self.slow then self.now = 73 end elseif c == 68 then if self.now == 73 then self.now = 1 else self.thaws = true end end end
    function e:ClearCondition(c) if c == 68 then self.thaws = nil end end function e:GetCurrentSchedule() return self.now end
    for k, v in pairs(fields or {}) do e[k] = v end
    entities[e.index] = e
    return e
end
local function run(seconds)
    for _ = 1, math.ceil(seconds / .05) do now = now + .05 for id, t in pairs(timers) do if now >= t.at then t.at = now + t.every t.f() end end end
end
local function appears(e) hooks.MMDHLCharacterAppeared(e, {kind = "npc", hidden = e:GetNoDraw()}) end
local function says(p, e) message = {e.index} receive(0, p) end
local function waits(e) return e.solid == false and e.move == MOVETYPE_NONE and e.now == 73 and e.took == 0 and e.MMDHLUnseen == true end
local function free(e) return e.solid == true and e.move == MOVETYPE_STEP and e.now ~= 73 and e.took == 2 and e.MMDHLUnseen == nil end
local scenarios = {}

-- It stands still and nothing hits it until those who could see it have it on their screens.
function scenarios.hold()
    local a, b, away = person(), person(), person(false)
    local e = soldier() appears(e)
    check(waits(e), "it waits") check(#sent == 1 and #sent[1].to == 2 and sent[1][1] == e.index, "the two who could see it are asked, not the third")
    run(.5) check(waits(e), "still")
    says(away, e) check(waits(e), "somebody who was not asked has no say") says(a, e) check(waits(e), "one of the two is not both") says(a, e) check(waits(e), "nor is the same one twice")
    says(b, e) check(free(e), "both have it: it goes on") check(S.last.why == "drawn" and S.last.after < .6, "after half a second")
    says(b, e) check(free(e), "a late answer does nothing")
    -- What the game's own beginning undid is done again.
    local f = soldier() appears(f) f.now = 1 run(.3) check(waits(f), "frozen again")
end
-- Nobody answers: it goes on after four seconds, or after as long as the setting says; at 0 it does not wait.
function scenarios.no_answer()
    person()
    local e = soldier() appears(e) run(3.8) check(waits(e), "not yet") run(.6) check(free(e) and S.last.why == "waited", "after four seconds it goes on")
    cvars.mmdhl_spawn_wait = 1 local f = soldier() appears(f) run(1.4) check(free(f), "after one")
    cvars.mmdhl_spawn_wait = 0 local g = soldier() appears(g) check(free(g) and #sent == 2, "not at all")
end
-- A guest without the Model Hotloader (no RTX, no package) can never say that he sees anybody: he is not asked, and nobody stands still
-- for four seconds because he is near (ADR 0584).
function scenarios.guest_without_it()
    local plain = person() plain.MMDHLCatalogAt = nil
    local e = soldier() appears(e) check(free(e) and #sent == 0, "alone with one of them it does not wait")
    local with = person() local f = soldier() appears(f) check(waits(f) and #sent[1].to == 1 and sent[1].to[1] == with, "only who can answer is asked")
    says(with, f) check(free(f), "and that is enough")
end
-- Who does not wait: where nobody is, whoever a body stands in for already, dances, is hidden, dead, or stood still and was not
-- solid by somebody else's wish.
function scenarios.who_does_not_wait()
    local p = person(false) local e = soldier() appears(e) check(free(e) and #sent == 0, "nobody sees the place") p.sees = true
    local taken = soldier() bodies[taken] = true appears(taken) check(free(taken), "its body stands in for it")
    local dancer = soldier() dancer.nw.MMDVMDNPCDancing = true appears(dancer) check(free(dancer), "a dancer")
    local dead = soldier({health = 0}) appears(dead) check(dead.solid and dead.took == 2, "a dead one")
    local ghost = soldier({solid = false}) appears(ghost) check(ghost.now == 1 and ghost.took == 2, "one that is not solid by its own")
    local statue = soldier({move = MOVETYPE_NONE}) appears(statue) check(statue.solid and statue.now == 1, "one that somebody froze")
    local hidden = soldier({hidden = true}) appears(hidden) check(hidden.solid and hidden.now == 1, "one that somebody hides")
    check(#sent == 0, "and nobody was asked for any of them")
end
-- Hidden for a body that is not there any more, or marked as if there were one: seen, solid and awake within half a second, said
-- once. One that waits for its body stays hidden, and so does one that somebody else hides.
function scenarios.hidden_for_nobody()
    person()
    local e = soldier({hidden = true, solid = false, move = MOVETYPE_NONE, now = 73}) e.nw.MMDHLNoDraw, e.nw.MMDHLActiveTaken, e.MMDHLHidden = true, true, true
    bodies[e] = true S.Watch(e) run(3) check(e.hidden and #said == 0, "while its body is there it stays hidden")
    bodies[e] = nil run(.6) check(not e.hidden and e.solid and e.move == MOVETYPE_STEP and e.now == 1 and not e.nw.MMDHLActiveTaken and not e.nw.MMDHLNoDraw, "seen again") check(#said == 1, "said")
    e.hidden, e.MMDHLHidden = true, true run(1) check(not e.hidden and #said == 1, "the second time without a word")
    e.hidden = true e.nw.MMDHLNoDraw = true run(2) check(e.hidden, "hidden by somebody else: none of ours") e.hidden = false run(.3) check(not e.nw.MMDHLNoDraw, "and the players are told what is so")
end
-- F7 in a fight and F8 afterwards: the game gives back an NPC hidden for a body, and the body, and nobody knows that the two belong together. She is
-- seen and awake within a second, and the body goes. Whoever is hidden for a body that is there stays so, and so does that body and a library ragdoll.
function scenarios.after_a_quick_load()
    person() timer.Simple = timer.Simple or function(_, f) f() end
    local e = soldier({hidden = true, solid = false, move = MOVETYPE_NONE, now = 73}) e.MMDHLHidden = true
    appears(e) run(1.2) check(free(e) and not e.hidden and not e.MMDHLHidden, "seen, solid and awake again")
    local gone, stands = {}, {} mmdhl.active.Has = function(b) return stands[b] == true end
    local function body(marked) local b = {valid = true, MMDHLStandsIn = marked or nil} function b:IsValid() return self.valid end function b:Remove() self.valid = false gone[self] = true end return b end
    local lost, own, doll = body(true), body(true), body(false) stands[own] = true
    for _, b in ipairs({lost, own, doll}) do hooks.MMDHLCharacterAppeared(b, {kind = "ragdoll"}) end run(.1)
    check(gone[lost] and not gone[own] and not gone[doll], "the body nobody has goes, and no other")
    local f = soldier({hidden = true, solid = false, move = MOVETYPE_NONE, now = 73}) f.MMDHLHidden = true bodies[f] = true appears(f) run(2) check(f.hidden and not f.solid, "hidden for a body that is there")
    local g = soldier({hidden = true}) appears(g) run(2) check(g.hidden, "hidden by somebody else: none of ours")
end
-- Put into a wall or under the floor (the NPC tab does that before a window, on a floor that is thin): it is put where there is
-- room and where the player sees it, before it waits for him; one that falls out of the world later as well. Whoever stands where he
-- can stand stays there, close to a wall too.
function scenarios.buried()
    local p = person()
    local e = soldier() e.pos = Vector(20, 0, -71) appears(e) check(e.pos.x == 20 and e.pos.z > 0 and e.pos.z < 4, "up on the floor: " .. e.pos.z) check(waits(e) and #said == 1, "and then it waits, said once")
    walls = {{-30, -400, 30, 400}} local f = soldier() f.pos = Vector(4, 0, 1) appears(f) check(f.pos.x > 41 and f.pos.x < 100 and f.pos.z > 0, "out of the wall, on the player's side: " .. f.pos.x)
    local far = soldier() far.pos = Vector(-60, 0, -71) appears(far) check(far.pos.x > 41 and far.pos.z > 0, "behind the wall there is room, but he would not see it: " .. far.pos.x)
    local g = soldier() g.pos = Vector(42, 0, 1) appears(g) check(g.pos.x > 46 and g.pos.x < 52 and math.abs(g.pos.y) < 1, "beside a wall, a corner of its box in it: a step off it, or it could not walk: " .. g.pos.x)
    local n = soldier() n.pos = Vector(47, 0, 1) appears(n) check(n.pos.x == 47, "clear of it, it stays") walls = {}
    says(p, e) says(p, f) says(p, g) local h = soldier() h.pos = Vector(-50, 60, 1) appears(h) says(p, h) check(h.pos.x == -50, "in the open it stays")
    run(3) h.pos = Vector(-50, 60, -900) h.going = Vector(0, 0, -600) run(.8) check(h.pos.z > 0 and h.going.z == 0, "it does not fall for ever: " .. h.pos.z)
    -- Its own beginning lets it drop through the floor a tenth of a second after its spawn, while it waits: up again before anybody sees it.
    local k = soldier() k.pos = Vector(60, 90, 1) appears(k) run(.1) k.pos = Vector(60, 90, -71) run(.35) check(k.pos.z > 0 and waits(k), "dropped by its own beginning: " .. k.pos.z) says(p, k)
    -- (In the air it falls as everybody does.)
    h.pos = Vector(-50, 60, 900) h.going = Vector(0, 0, -600) run(.8) check(h.pos.z == 900, "from a roof it falls") h.going = Vector()
end
-- On stairs and on slopes it stays where it was put: the next step reaches into the corner of its box, and that is no wall. And under a
-- hill there is room and a floor, where nobody would ever see it: never there.
function scenarios.stairs_and_hills()
    local p = person() p.pos = Vector(-60, 0, 1)
    local ways = {stairs = function(x) return x < 0 and 0 or 8 * math.floor(x / 12 + 1) end, ramp = function(x) return x < 0 and 0 or x * .7 end, steep = function(x) return x < 0 and 0 or x * 1.1 end}
    for name, way in pairs(ways) do hill = function(x) return way(x) end
        for x = 4, 220, 9 do local e = soldier() e.pos = Vector(x, 0, hill(x) + 3) appears(e) says(p, e)
            local free = not util.TraceHull({start = e.pos, endpos = e.pos, mins = e:OBBMins(), maxs = e:OBBMaxs()}).StartSolid
            check(e.pos.x == x and e.pos.z >= hill(x) and e.pos.z <= hill(x) + 28 and free, name .. ": put from " .. x .. " to " .. e.pos.x .. ", " .. e.pos.z - hill(x) .. " over the ground, its box free " .. tostring(free))
            -- Its own beginning lets it drop once more: not through the hill to what is under it.
            run(.1) e.pos = Vector(x, 0, hill(x) - 400) run(.3) check(e.pos.z >= hill(x) and e.pos.z <= hill(x) + 28, name .. ": left under the hill at " .. x .. ": " .. e.pos.z - hill(x)) end
    end
    -- One that goes down by itself is let go, and after its first seconds a hill is a hill.
    hill = function() return 0 end local w = soldier() w.pos = Vector(-90, 0, 1) appears(w) says(p, w) run(.2) w.pos = Vector(-90, 0, -90) hill = function() return -91 end run(.4) check(w.pos.z == -90, "a lift has taken it down, nothing is over it: " .. w.pos.z)
    -- In a place too low for it, where he is on his knees, it is not lifted onto the ceiling, out of his sight.
    hill = nil walls = {{-1000, -1000, 1000, 1000, 45, 56}} local eye = p.EyePos function p:EyePos() return Vector(self.pos.x, self.pos.y, 29) end
    local low = soldier() low.pos = Vector(-80, 0, 1) appears(low) check(low.pos.z < 20, "not onto the ceiling: " .. low.pos.z) walls = {} p.EyePos = eye
    -- One that is under it comes up, on the side he sees; none is put where he cannot see it.
    hill = function(x) return x < 0 and 0 or x * .5 end local e = soldier() e.pos = Vector(90, 0, hill(90) - 71) appears(e) check(e.pos.z >= hill(e.pos.x) and e.pos.z < hill(e.pos.x) + 24, "up on the hill: " .. e.pos.x .. " " .. e.pos.z)
    hill = function(x) return x < 0 and 0 or 300 end local f = soldier() f.pos = Vector(400, 0, 225) appears(f) check(f.pos.z == 225 or f.pos.x < 0, "behind the cliff he sees no place: it is left where it was, not put under the hill") hill = nil
end
-- A map's own scene has it: left alone. Sent somewhere in the tick of its spawn: it goes there after its wait.
function scenarios.scripts_and_orders()
    NPC_STATE_SCRIPT = 4 local p = person()
    local actor = soldier({state = 4}) appears(actor) check(free(actor) and #sent == 0, "in a scene it is not held")
    local e = soldier({now = 72}) appears(e) check(waits(e), "it waits") says(p, e) check(e.sent == 72 and e.solid, "and then it runs where it was sent")
    local f = soldier({now = 43}) appears(f) says(p, f) check(f.sent == nil, "any other thought is its own again")
    -- Seen before its first thought it was never frozen: no thaw is left behind, or its next freeze (its body stands in for it) would not hold.
    local g = soldier({slow = true}) appears(g) says(p, g) check(g.solid and not g.thaws, "no thaw is left behind") g.slow = nil
    bodies[g] = true run(.3) check(g.now == 73, "while its body stands in for it it is frozen") g.now = 43 run(.3) check(g.now == 73, "whatever has woken it") bodies[g] = nil
end
-- Nothing runs when there is nobody to look after.
function scenarios.at_rest()
    local p = person() check(timers["MMDHL.Seen"] == nil, "nobody: no timer")
    local e = soldier() appears(e) check(timers["MMDHL.Seen"], "somebody") says(p, e) run(12) check(timers["MMDHL.Seen"] == nil, "ten seconds later it is over")
    S.Watch(e) run(30) check(timers["MMDHL.Seen"], "one that the engine has had is looked after") e.valid = false run(.5) check(timers["MMDHL.Seen"] == nil, "until it is gone")
    local f = soldier() appears(f) f.valid = false run(.5) check(timers["MMDHL.Seen"] == nil and next(S.held) == nil, "one that goes while it waits")
end
assert(scenarios[scenario], "which scenario?")()
print("PASS " .. scenario)
