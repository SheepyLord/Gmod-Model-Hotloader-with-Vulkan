-- The Model Hotloader loads a character's pictures before the character stands there (mmdhl/pictures.lua). The shipped file
-- runs in both realms of one generated listen server. Loading a picture moves a clock by what it costs in the game.
-- usage: luajit hotloader_pictures_harness.lua <mmdhl/pictures.lua> <scenario> [<mmdhl/ui.lua>, for `library`]
local path, scenario = arg[1], arg[2]
local function check(ok, why) if not ok then error("FAIL " .. scenario .. ": " .. why, 2) end return ok end
function isstring(v) return type(v) == "string" end
function istable(v) return type(v) == "table" end
function isfunction(v) return type(v) == "function" end
function IsValid(v) return type(v) == "table" and v.valid ~= false end
local clock, errors = 100, {}
function SysTime() return clock end
local stamp -- the game's time stands still during a frame
function RealTime() return stamp or clock end
function ErrorNoHalt(text) errors[#errors + 1] = text end
local V = {} V.__index = V V.__add = function(a, b) return setmetatable({a[1] + b[1]}, V) end V.__mul = function(a, n) return setmetatable({a[1] * n}, V) end
local function vector(x) return setmetatable({x}, V) end

-- Both realms, and what goes over the wire between them.
local wire = {}
local function realm(server)
    local R = {hooks = {}, timers = {}, receivers = {}}
    R.env = {
        SERVER = server, CLIENT = not server, mmdhl = {},
        hook = {Add = function(event, id, fn) R.hooks[event] = R.hooks[event] or {} R.hooks[event][id] = fn end,
            Remove = function(event, id) if R.hooks[event] then R.hooks[event][id] = nil end end},
        timer = {Create = function(key, every, times, fn) check(times == 0 and not R.timers[key], "timer " .. key) R.timers[key] = fn end, Remove = function(key) R.timers[key] = nil end},
        util = {AddNetworkString = function(name) check(server and name == "mmdhl_pictures", "net string") end, TraceLine = function(t) return {start = t.start, HitPos = t.endpos} end},
        net = {},
    }
    local message
    R.env.net.Start = function(name) message = {name = name, from = R} end
    R.env.net.WriteUInt = function(v, bits) check(bits == 16 and v >= 0 and v < 65536, "number " .. v) message[#message + 1] = v end
    R.env.net.WriteString = function(v) message[#message + 1] = v end
    R.env.net.Broadcast = function() check(server, "only the host") wire[#wire + 1] = message end
    R.env.net.SendToServer = function() check(not server, "only a client") wire[#wire + 1] = message end
    R.env.net.Receive = function(name, fn) R.receivers[name] = fn end
    R.env.net.ReadUInt = function() return table.remove(R.incoming, 1) end
    R.env.net.ReadString = R.env.net.ReadUInt
    setmetatable(R.env, {__index = _G})
    return R
end
local host, client = realm(true), realm(false)
local me = {name = "me"}
function me:GetShootPos() return vector(0) end
function me:EyeAngles() return {Forward = function() return vector(self.looks or 1) end} end
function me:GetVehicle() end
-- What the client has on its disk, and what each picture costs to load: once.
local loads, longest, requested, disk = {}, 0, {}, {}
local function manifest(id) return "mmd_hotloader/assets/" .. id .. "/manifest.json" end
local function model(letter, sizes)
    local id = letter:rep(64)
    disk[manifest(id)] = {id = id, sizes = sizes}
    return id
end
local mounted, there = {}, {}
client.env.file = {Exists = function(name, where) check(where == "DATA", "where") return disk[name] ~= nil end}
client.env.mmdhl.native = {RequestAsset = function(id) requested[id] = (requested[id] or 0) + 1 return true end}
client.env.mmdhl.DescribeAsset = function(id)
    local row = disk[manifest(id)]
    if row.broken then return nil, "broken" end
    row.asked = (row.asked or 0) + 1
    if row.asked < 4 then return nil end
    local materials = {}
    for i, ms in ipairs(row.sizes) do materials[i] = {path = "mmd/" .. id:sub(1, 16) .. "/" .. i, ms = ms} end
    return {materials = materials}
end
client.env.mmdhl.native.AssetInfo = client.env.mmdhl.DescribeAsset
client.env.math = setmetatable({Clamp = function(v, low, high) return math.min(math.max(v, low), high) end}, {__index = math}) client.env.RealFrameTime = function() return .016 end
client.env.mmdhl.InCache = function(path) return disk["mmd_hotloader/" .. path] ~= nil end
client.env.mmdhl.MountPackage = function(name) mounted[name] = true return true end
client.env.Material = function(name)
    local id, i = name:match("^mmd/(%x+)/(%d+)$") id = id:sub(1, 1):rep(64)
    check(mounted["data/mmd_hotloader/assets/" .. id .. "/materials-v5.gma"], "a picture before its archive is mounted")
    if not there[name] then
        there[name] = true loads[#loads + 1] = name clock = clock + disk[manifest(id)].sizes[tonumber(i)] / 1000
    end
    return {IsError = function() return false end, GetTexture = function() return {} end}
end
local spawned = {}
host.env.Spawn_NPC = function(p, name, weapon, tr) spawned[#spawned + 1] = {p = p, name = name, weapon = weapon, tr = tr, at = clock} return {name = name} end
local npcs = {}
host.env.list = {GetForEdit = function(kind) check(kind == "NPC", "list") return npcs end}
host.env.mmdhl.actorRegistrations = {}
for _, R in ipairs({host, client}) do local f = assert(loadfile(path)) setfenv(f, R.env) f() end
local P, C = host.env.mmdhl.pictures, client.env.mmdhl.pictures
for _, fn in pairs(host.hooks.Initialize) do fn() end

local silent, blind, late -- the client answers nothing; it draws no frames; it has just begun to again
local function deliver()
    local mail = wire wire = {}
    for _, m in ipairs(mail) do
        local to = m.from == host and client or host
        if not (silent and to == host) then to.incoming = {m[1], m[2]} to.receivers[m.name](nil, me) end
    end
end
-- One frame of the client, which is what a player feels, then a tick of the host's timers.
local views = 1 -- another addon or a headset draws a second view in the same frame
local function frame()
    deliver()
    local before = clock stamp = clock
    for _, fn in pairs(client.hooks.Think or {}) do fn() end
    local between = clock
    if not blind then for _ = 1, views do for _, fn in pairs(client.hooks.PostRender or {}) do fn() end end check(between == before or late, "the game's thread was held up in the middle of a frame") end
    longest = math.max(longest, clock - before)
    clock = clock + .016 stamp = nil
    local due = {} for _, fn in pairs(host.timers) do due[#due + 1] = fn end
    for _, fn in ipairs(due) do fn() end
end
local function idle() return next(client.hooks.Think or {}) == nil and next(client.hooks.PostRender or {}) == nil and next(host.timers) == nil and #wire == 0 end

local function previewThink()
    local f = assert(io.open(arg[3], "rb")) local ui = f:read("*a"):gsub("\r", "") f:close()
    local from = assert(ui:find("  if IsValid(mmdhl.previewOwner) and mmdhl.previewOwner~=self and", 1, true), "the window's preview has moved")
    local to = assert(ui:find("\n end\n local width=", from, true))
    local think = assert(loadstring("local self,native=... " .. ui:sub(from, to), "ui.lua"))
    setfenv(think, client.env)
    client.env.util.TableToJSON = function() return "{}" end
    client.env.mmdhl.PanelVisible = function(panel) return panel.visible ~= false end
    return think, {ScaleMultiplier = {GetValue = function() return 1 end}, SetStatus = function(self, text) self.status = text end}
end

if scenario == "spawn" then
    -- Fifteen large pictures and fifty small ones: 1.2 seconds in one call of the game's, one large one in the longest frame here.
    local sizes = {} for i = 1, 15 do sizes[i] = 70 + i end for i = 16, 65 do sizes[i] = .3 end
    local id = model("a", sizes)
    local ready = P.Ask(me, id)
    check(ready() == false, "nobody has loaded anything yet")
    local frames = 0
    while not ready() do frame() frames = frames + 1 check(frames < 200, "never ready") end
    check(#loads == 65, #loads .. " pictures") check(longest < .09, "the longest frame bears " .. longest * 1000 .. " ms")
    check(frames < 45, frames .. " frames") check(requested[id] == 1, "the model was not read ahead")
    -- What its first draw makes of its materials is made before it comes, some in a frame.
    local made, answered = 0
    client.env.mmdhl.ReadyMaterials = function(which, info, rest) check(#info.materials == 3 and #loads == 68 and not answered, "too early or too late") for _ = 1, 9 do clock = clock + .001 made = made + 1 rest() end end
    local other = model("c", {1, 1, 1}) longest = 0
    local soon, n = P.Ask(me, other), 0 while not soon() do frame() n = n + 1 check(n < 60, "never ready") end answered = true
    check(made == 9 and longest < .0045, made .. " made, a frame of " .. longest * 1000 .. " ms")
    local seen = model("d", {1}) for _ = 1, 20 do if C.Loaded(seen) then break end frame() end check(C.Loaded(seen) and made == 9, "made for a preview")
    client.env.mmdhl.ReadyMaterials = nil loads[70], loads[69], loads[68], loads[67], loads[66] = nil
    -- The next one of its model waits for nothing, and nobody is asked again.
    for _ = 1, 10 do frame() end check(idle(), "something still runs")
    check(P.Ready(me, id) and P.Ask(me, id)() == true and #wire == 0, "asked again")
    -- Another player's client is another matter.
    check(not P.Ready({name = "friend"}, id), "his friend's client was never asked")
elseif scenario == "disk" then
    -- The natives read the archive first, beside the game: no picture before that, and a disk that never ends is not waited for.
    local id = model("a", {40, 40}) local frames, asked = 0, 0
    client.env.mmdhl.native.PicturesRead = function(which) check(which == id and mounted["data/mmd_hotloader/assets/" .. id .. "/materials-v5.gma"], "which archive") asked = asked + 1 check(#loads == 0, "a picture was loaded while the disk still reads") return asked > 20 end
    local ready = P.Ask(me, id) while not ready() do frame() frames = frames + 1 check(frames < 40, "it never comes") end check(#loads == 2 and asked == 21, #loads .. " pictures, asked " .. asked .. " times")
    client.env.mmdhl.native.PicturesRead = function() return false end
    local began = clock ready = P.Ask(me, model("b", {40})) while #loads < 3 do frame() check(clock - began < 12, "it waits for a disk that never ends") end check(clock - began > 9.9, "it did not wait for the disk")
elseif scenario == "overlap" then
    local id = model("a", {40, 40})
    local archive = "mmd_hotloader/assets/" .. id .. "/materials-v5.gma"
    disk[archive] = true
    local calls = 0
    client.env.mmdhl.native.PicturesRead = function(which)
        calls = calls + 1
        check(which == id and requested[id] == 1 and #loads == 0, "wrong model or sequence")
        if calls == 1 then
            check(not disk[manifest(id)].asked and not mounted["data/" .. archive], "late archive read")
            return false
        end
        check(mounted["data/" .. archive], "polling before the archive is mounted")
        return calls == 4
    end
    local ready = P.Ask(me, id)
    for i = 1, 20 do if ready() then break end frame() end
    check(ready() and calls == 4 and #loads == 2, "the file and fit did not overlap")
    local preview = model("b", {1})
    local path = "mmd_hotloader/assets/" .. preview .. "/materials-v5.gma"
    disk[path] = true
    client.env.mmdhl.native.PicturesRead = function(which)
        check(which == preview and mounted["data/" .. path], "early preview read")
        return true
    end
    for i = 1, 20 do if C.Loaded(preview) then break end frame() end
    check(#loads == 3, "preview did not finish")
elseif scenario == "feed" then
    -- The natives hand the game a character's pictures in strips, some thousandths of a second a frame, from the click on
    -- while the model is being read. The game's own loading then finds them there. (What one costs is taken off its material.)
    local natives, said = client.env.mmdhl.native, {}
    client.env.MsgN = function(text) said[#said + 1] = text end client.env.mmdhl.Localize = function(v) return v end
    local log, steps, answer = {}, 6
    client.env.math = setmetatable({Clamp = function(v, low, high) return math.min(math.max(v, low), high) end}, {__index = math})
    local pace, shares = .016, {} client.env.RealFrameTime = function() return pace end
    natives.PicturesRead = function(id) log[#log + 1] = "read" return true end
    natives.FeedPictures = function(id, seconds)
        if not id then log[#log + 1] = "end" return end
        -- With no seconds it only reads what the archive holds, which has to come before the game opens it.
        if seconds == 0 then check(not mounted["data/mmd_hotloader/assets/" .. id .. "/materials-v5.gma"], "opened after the mount") log[#log + 1] = "open" return false end
        check(mounted["data/mmd_hotloader/assets/" .. id .. "/materials-v5.gma"], "a feed without its archive") shares[#shares + 1] = seconds
        local row = disk[manifest(id)] row.fed = (row.fed or 0) + 1 log[#log + 1] = "feed" clock = clock + .004
        if answer then return answer(row) end
        if row.fed < steps then return false, row.fed, steps end
        for i in ipairs(row.sizes) do there["mmd/" .. id:sub(1, 16) .. "/" .. i] = true end
        return true, steps, steps
    end
    local function character(letter, archived) local id = model(letter, {90, 90, 90}) disk["mmd_hotloader/assets/" .. id .. "/materials-v5.gma"] = archived or nil log, longest = {}, 0 return id end
    local function run(id, most) local ready, n = P.Ask(me, id), 0 while not ready() do frame() n = n + 1 check(n < (most or 60), "never ready: " .. table.concat(log, " ")) end return n end
    -- An archive that is there: given from the first frame, before anybody asks for the model's description.
    local id = character("a", true) disk[manifest(id)].asked = -40
    P.Ask(me, id) for _ = 1, 6 do frame() end check(log[1] == "open" and disk[manifest(id)].fed >= 3 and disk[manifest(id)].asked < 0, "it waits for the model") disk[manifest(id)].asked = 3 for _ = 1, 12 do frame() end
    check(P.Ready(me, id) and longest < .006 and #loads == 0, "a slow frame: " .. longest * 1000 .. " ms, " .. #loads .. " loaded by the game")
    check(log[#log] == "end" and not table.concat(log, " "):find("read") and select(2, table.concat(log, " "):gsub("end", "")) == 1, "the pictures were not let go once, or the archive was read as well: " .. table.concat(log, " "))
    -- A frame gives a fifth of its time, within bounds.
    for _, s in ipairs(shares) do check(math.abs(s - .0032) < 1e-9, "a share of " .. s * 1000 .. " ms at 60 frames a second") end
    for given, wanted in pairs({[.004] = .0015, [.033] = .0066, [.2] = .008}) do pace, shares = given, {} run(character(given == .004 and "5" or given == .033 and "6" or "7", true)) check(#shares == steps and math.abs(shares[2] - wanted) < 1e-9, "a share of " .. shares[2] * 1000 .. " ms") end
    pace = .016
    -- One that is made with the model: given afterwards.
    id = character("b") run(id) check(disk[manifest(id)].fed == steps and disk[manifest(id)].asked >= 4 and longest < .006 and log[#log] == "end", "a new archive")
    -- Natives that cannot do it on this game are asked once; it goes on in the game's own way, and the player hears of it once.
    answer = function() return nil, "another game" end
    id = character("c", true) run(id) check(disk[manifest(id)].fed == 1 and #loads == 3 and table.concat(log, " "):find("^open feed read") and #said == 1 and said[1]:find("another game", 1, true), "refused: " .. table.concat(log, " "))
    id = character("d") run(id) check(disk[manifest(id)].fed == 1 and #loads == 6 and #said == 1, "refused again")
    -- They give up half way: the rest is loaded by the game.
    answer = function(row) if row.fed < 3 then return false, 1, 9 end return nil, "it broke" end
    id = character("e") run(id) check(disk[manifest(id)].fed == 3 and #loads == 9 and #said == 2, "half way")
    -- They never end: the wait does, and they are told to stop.
    answer = function() return false, 1, 9 end
    id = character("f") local began = clock run(id, 900) while not idle() do frame() check(clock - began < 13, "a feed that never ends") end check(clock - began > 9.9 and clock - began < 12 and #loads == 12 and log[#log] ~= "feed" and table.concat(log, " "):find("end"), "a feed that never ends: " .. clock - began)
    -- A preview given up for another one: what was given of it is let go before the next one's begins.
    answer = nil steps = 20
    local first, second = character("1"), character("2") C.Loaded(first) for _ = 1, 9 do frame() end check(disk[manifest(first)].fed and disk[manifest(first)].fed < 20, "the first one")
    log = {} steps = 3 for _ = 1, 30 do if C.Loaded(second) then break end frame() end
    check(C.Loaded(second) and log[1] == "end" and log[2] == "feed" and log[#log] == "end", "an abandoned preview: " .. table.concat(log, " "))
    -- A game that draws no frames (its window is minimised) goes on as well.
    blind = true id = character("4", true) run(id) check(disk[manifest(id)].fed == steps and longest < .006, "without frames: " .. tostring(disk[manifest(id)].fed)) blind = nil
    views = 2 id = character("9", true) run(id) check(disk[manifest(id)].fed == steps and longest < .006, "twice in a frame with two views") views = 1
    -- Natives that wait for the render thread do it once before each step's lookups, never in the middle of a frame.
    -- A step's share of the frame counts from there, so a long wait does not leave one picture for a frame.
    local settled, small = 0, {} for i = 1, 40 do small[i] = .3 end
    natives.SettleDrawing = function() settled = settled + 1 clock = clock + .012 end answer = function() return nil, "another game" end
    local before = #loads id = model("8", small) local took = run(id)
    check(#loads == before + 40 and settled >= 4 and settled < 7 and took < 30, #loads - before .. " pictures in " .. took .. " frames, " .. settled .. " waits") natives.SettleDrawing, answer = nil
    -- An error while its materials are looked up: let go as well.
    local id2 = character("3") local material = client.env.Material client.env.Material = function() error("no such thing") end
    P.Ask(me, id2) for _ = 1, 20 do frame() end check(log[#log] == "end" and #errors == 1, "an error leaves the pictures held") client.env.Material = material errors = {}
elseif scenario == "random" then
    -- Many characters and previews at once, natives that give, refuse, break off or never end, archives that are missing or
    -- cannot be mounted, broken models, frames that are not drawn. Every question is answered, and what was begun is let go.
    math.randomseed(tonumber(arg[4])) local rnd, natives, held, begun, ended = math.random, client.env.mmdhl.native, nil, 0, 0
    client.env.MsgN = function() end client.env.mmdhl.Localize = function(v) return v end
    client.env.math = setmetatable({Clamp = function(v, low, high) return math.min(math.max(v, low), high) end}, {__index = math}) client.env.RealFrameTime = function() return .016 end
    local bad, mode = {}, {}
    natives.FeedPictures = function(id, seconds)
        if not id then if held then ended = ended + 1 end held = nil return end
        local m = mode[id] if m.feed == "refused" then held = nil return nil, "no" end
        if held ~= id then if held then bad[#bad + 1] = "another one begins before the last was let go" end held = id begun = begun + 1 end
        if seconds > 0 and not mounted["data/mmd_hotloader/assets/" .. id .. "/materials-v5.gma"] then bad[#bad + 1] = "fed before its archive is mounted" end
        if seconds == 0 then return false end
        m.fed = (m.fed or 0) + 1 clock = clock + rnd() * .004
        if m.feed == "breaks" and m.fed > 3 then held = nil return nil, "broke" end
        if m.feed ~= "never" and m.fed >= m.steps then for i in ipairs(disk[manifest(id)].sizes) do there["mmd/" .. id:sub(1, 16) .. "/" .. i] = true end return true, 1, 1 end
        return false, 1, 2
    end
    natives.PicturesRead = rnd() < .5 and function(id) return rnd() < .3 end or nil
    natives.SettleDrawing = rnd() < .5 and function() clock = clock + rnd() * .003 if rnd() < .1 then return nil, "no lock" end end or nil
    natives.RequestAsset = function(id) if mode[id].request == "refused" then return nil, "deleted" end return true end
    client.env.mmdhl.MountPackage = function(name) local id = name:match("assets/(%x+)/") if mode[id].mount == "refused" then return false end mounted[name] = true return true end
    client.env.mmdhl.ReadyMaterials = function(_, _, rest) for _ = 1, rnd(0, 5) do clock = clock + rnd() * .002 rest() end if rnd() < .03 then error("planted") end end
    client.env.mmdhl.PanelVisible = function(panel) return panel.visible ~= false end
    local panel = {} client.env.mmdhl.previewOwner = panel
    local ids = {} for i = 1, 14 do local id = model(("0123456789abcdef"):sub(i, i), {}) ids[i] = id
        for k = 1, rnd(1, 12) do disk[manifest(id)].sizes[k] = rnd() < .3 and rnd() * 60 or rnd() end disk[manifest(id)].broken = rnd() < .1 or nil disk[manifest(id)].asked = -rnd(0, 12)
        if rnd() < .7 then disk["mmd_hotloader/assets/" .. id .. "/materials-v5.gma"] = true end
        mode[id] = {steps = rnd(1, 9), feed = ({"refused", "breaks", "never"})[rnd(1, 12)], mount = rnd() < .1 and "refused" or nil, request = rnd() < .08 and "refused" or nil} end
    -- As the harness has it, pictures are looked up only after the mount; the game's own check of that is kept.
    local waits, asks, slowest = {}, 0, 0 local often = rnd() < .3 and .2 or .04 for i = 1, 14 do disk[manifest(ids[i])].asked = math.max(-3, disk[manifest(ids[i])].asked) end
    for round = 1, 900 do
        if rnd() < .08 then local id = ids[rnd(#ids)] asks = asks + 1 waits[#waits + 1] = {ready = P.Ask(me, id), at = clock} end
        if rnd() < often then C.Loaded(ids[rnd(#ids)], panel) end
        if rnd() < .02 then panel.visible = rnd() < .5 end
        if rnd() < .02 then blind = rnd() < .5 or nil late = true end
        frame()
        for i = #waits, 1, -1 do if waits[i].ready() then slowest = math.max(slowest, clock - waits[i].at) table.remove(waits, i) end end
    end
    blind = nil panel.visible = false for _ = 1, 12000 do frame() if idle() then break end end
    for i = #waits, 1, -1 do if waits[i].ready() then table.remove(waits, i) end end
    local planted = 0 for _, e in ipairs(errors) do if e:find("planted", 1, true) then planted = planted + 1 else bad[#bad + 1] = e end end
    print(("seed %s: %d asked, %d open, %d begun, %d let go, %d errors planted, slowest answer %.1f s, idle %s, held %s, faults %d %s"):format(arg[4], asks, #waits, begun, ended, planted, slowest, tostring(idle()), tostring(held ~= nil), #bad, tostring(bad[1])))
    check(#bad == 0 and #waits == 0 and idle() and not held, "see above") errors = {}
elseif scenario == "limit" then
    -- A client that does not answer holds nobody up for good. The time counts from when everything else is ready.
    silent = true
    local ready = P.Ask(me, model("a", {5, 5}))
    clock = clock + 60 check(ready() == false, "the time began before anybody waited")
    clock = clock + 5.9 check(ready() == false, "too early") clock = clock + .2 check(ready() == true, "it waits for ever")
    check(not P.Ready(me, ("a"):rep(64)), "nobody has said that they are there")
    -- A late answer changes nothing and breaks nothing.
    silent = false for _ = 1, 40 do frame() end check(#errors == 0, tostring(errors[1]))
    -- Whoever has left the game waits for nothing.
    local gone = {name = "gone"} local his = P.Ask(gone, model("b", {5})) check(his() == false) gone.valid = false check(his() == true, "waits for somebody who left")
elseif scenario == "absent" then
    -- A client without the model, one that cannot read it, and words that are no model: an answer at once or no question.
    local ready, frames = P.Ask(me, ("c"):rep(64)), 0
    while not ready() do frame() frames = frames + 1 check(frames < 6, "waits for a model that is not there") end
    check(#loads == 0 and not next(requested), "asked the natives for it")
    local id = model("d", {5}) disk[manifest(id)].broken = true
    ready, frames = P.Ask(me, id), 0
    while not ready() do frame() frames = frames + 1 check(frames < 8, "waits for a broken model") end
    for _, word in ipairs({"", "../x", ("g"):rep(64), 7, {}}) do check(P.Ask(me, word)() == true and #wire == 0, "asked for " .. tostring(word)) end
    check(P.Ask(nil, model("e", {5}))() == true and #wire == 0, "asked for nobody")
elseif scenario == "flood" then
    -- However many models a server asks for at once, eight wait at most and the rest is answered without loading.
    local ready = {}
    for i = 0, 14 do ready[#ready + 1] = P.Ask(me, model(("%x"):format(i), {3, 3})) end
    for _ = 1, 400 do frame() end
    for i, fn in ipairs(ready) do check(fn(), "number " .. i .. " waits") end
    check(#loads == 16, #loads .. " pictures loaded for fifteen requests") check(idle(), "something still runs")
    -- A client can answer only for itself, and only what it was asked.
    local id = model("f", {3}) local mine = P.Ask(me, id) wire = {}
    host.incoming = {15 + 1} host.receivers.mmdhl_pictures(nil, {name = "somebody else"}) check(mine() == false, "somebody else answered for him")
    host.incoming = {999} host.receivers.mmdhl_pictures(nil, me) check(mine() == false, "an answer to nothing")
    host.incoming = {16} host.receivers.mmdhl_pictures(nil, me) check(mine() == true, "his own answer")
elseif scenario == "library" then
    -- The library window's own lines, cut out of PANEL:Think: it describes and draws a character only when its pictures are there.
    local think, window = previewThink()
    local M, described, drawn, fromWindow = client.env.mmdhl, 0, 0
    local read = M.DescribeAsset
    M.DescribeAsset = function(id)
        if fromWindow then described = described + 1 end
        return read(id)
    end
    M.native.AssetInfo = M.DescribeAsset
    M.Decode = function(v, e) if v == nil then return nil, e end return v end
    M.native.CreatePreview = function() drawn = drawn + 1 return 7 end
    local function look(id, most)
        window.selected = id window.previewError = nil
        for i = 1, most do
            if window.previewAsset == id or window.previewError then return i end
            fromWindow = true think(window, M.native) fromWindow = false
            frame()
        end
        return most
    end
    local frames = look(model("a", {40, 40, 40}), 40)
    check(window.previewAsset and drawn == 1 and #loads == 3 and frames < 14, "no preview, " .. frames .. " frames") check(described == 1, "described " .. described .. " times") check(longest < .05, "the longest frame bears " .. longest * 1000 .. " ms")
    -- One that cannot be read says so.
    local id = model("b", {5}) disk[manifest(id)].broken = true look(id, 20) check(window.previewError == "broken" and window.status == "broken", "it does not say what is wrong")
elseif scenario == "discard" or scenario == "legacy" then
    -- RequestAsset starts the native load. The result stays outside the model cache, even when
    -- finished, until AssetInfo or CollectAssetLoad takes it. The old module has only AssetInfo.
    local think, window = previewThink()
    local M, N = client.env.mmdhl, client.env.mmdhl.native
    local pending, models, broken, drawn = {}, {}, {}, {}
    local peak, starts, polls = 0, 0, 0
    local function count()
        local n = 0 for _ in pairs(pending) do n = n + 1 end
        return n
    end
    N.RequestAsset = function(id)
        requested[id] = (requested[id] or 0) + 1
        if not pending[id] and not models[id] then
            starts = starts + 1 pending[id] = clock + .20
            peak = math.max(peak, count())
        end
        return true
    end
    local function collect(id)
        if not pending[id] then return true end
        if pending[id] > clock then return false end
        pending[id] = nil
        if broken[id] then return nil, "broken" end
        models[id] = {materials = {{path = "mmd/" .. id:sub(1, 16) .. "/1"}}}
        return true
    end
    if scenario == "discard" then N.CollectAssetLoad = function(id) polls = polls + 1 return collect(id) end end
    N.AssetInfo = function(id)
        local _, err = collect(id)
        return models[id], err
    end
    M.DescribeAsset = N.AssetInfo
    M.Decode = function(v, e) return v, e end
    N.CreatePreview = function(id)
        check(models[id] ~= nil, "a preview was made after its model was evicted")
        drawn[#drawn + 1] = id
        return 7
    end
    local function look(id, n)
        for _ = 1, n do
            if window.previewAsset ~= id and not window.previewError then
                window.selected = id
                think(window, N)
            end
            frame()
        end
    end
    local ids = {}
    for i = 0, 15 do ids[i + 1] = model(("%x"):format(i), {1}) end
    broken[ids[1]] = true
    for i = 1, 16 do look(ids[i], 1) end
    look(ids[16], 70)
    print(("peak=%d starts=%d left=%d polls=%d"):format(peak, starts, count(), polls))
    check(peak <= 2 and count() == 0 and starts <= 5, "abandoned native loads piled up")
    check(#loads == 1 and #drawn == 1 and drawn[1] == ids[16], "a passed-over character got a preview")
    check(requested[ids[16]] == 1, "the window asked for the same load each frame")
    check(idle() and (scenario == "legacy" or polls > 0), "no work left, but still polling")
    -- A closed or hidden window stops before the first texture. A non-preview caller can
    -- claim a load first. A failed load and a model already removed must release their slots.
    look(ids[9], 2) window.visible = false
    for _ = 1, 30 do frame() end
    check(idle() and #loads == 1 and count() == 0, "a hidden window still loaded pictures")
    window.visible = true
    look(ids[10], 1) M.previewOwner = nil
    for _ = 1, 15 do frame() end
    check(idle() and #loads == 1 and count() == 0, "a closed window left a model")
    look(ids[11], 1) M.previewOwner = nil
    pending[ids[11]] = nil -- another caller took it, then the model went
    if scenario == "legacy" then clock = clock + 61 end
    for _ = 1, 3 do frame() end
    check(idle(), "waiting for a model that no longer exists")
    -- Once evicted, even a previously previewed model comes back.
    models[ids[16]] = nil window.previewAsset = nil
    look(ids[16], 32)
    check(count() == 0 and #drawn == 2 and requested[ids[16]] == 2, "eviction did not trigger a fresh request")
    -- A spawn can take the preview over without starting its model a second time.
    look(ids[13], 2)
    local ready = P.Ask(me, ids[13])
    look(ids[13], 40)
    check(ready() and requested[ids[13]] == 1 and drawn[3] == ids[13], "a preview and spawn fought for a model")
    check(idle(), "work remained after the spawn")
elseif scenario == "npc" then
    local id = model("a", {40, 40, 40})
    npcs.mmd_1 = {Model = "models/mmd/1.mdl", Class = "npc_citizen"} npcs.npc_zombie = {Class = "npc_zombie"}
    host.env.mmdhl.actorRegistrations["models/mmd/1.mdl"] = {rig = {asset = id}}
    local spawn = host.env.Spawn_NPC
    -- Anybody else comes in the same call, with the game's own answer.
    check(spawn(me, "npc_zombie", "weapon_pistol").name == "npc_zombie" and #spawned == 1 and spawned[1].tr == nil, "another NPC")
    check(spawn(me, "unknown").name == "unknown" and spawn(me, nil) ~= nil and #spawned == 3, "a name nobody knows")
    -- He clicks twice and looks away: both come a moment later, once each, where he pointed.
    me.looks = 3 check(spawn(me, "mmd_1", "weapon_smg1") == nil and spawn(me, "mmd_1") == nil and #spawned == 3, "it did not wait")
    me.looks = 9 local frames = 0
    while #spawned < 5 do frame() frames = frames + 1 check(frames < 40, "they never come") end
    for _ = 1, 20 do frame() end
    check(#spawned == 5 and spawned[4].tr.HitPos[1] == 3 * 2048 and spawned[5].tr.HitPos[1] == 3 * 2048, "where he looks now, not where he pointed")
    check(longest < .05, "the longest frame bears " .. longest * 1000 .. " ms") check(idle(), "something still runs")
    local weapons = {spawned[4].weapon or "none", spawned[5].weapon or "none"} table.sort(weapons) check(weapons[1] == "none" and weapons[2] == "weapon_smg1", "their weapons")
    -- From then on it is the game's own call again, with a place somebody else chose.
    local tr = {HitPos = "there"} check(spawn(me, "mmd_1", nil, tr).name == "mmd_1" and spawned[6].tr == tr, "it waits again")
    -- Read again while the game runs, nothing is wrapped twice.
    P.Wrap() check(host.env.Spawn_NPC == spawn, "wrapped twice")
    -- He leaves while his NPC waits.
    host.env.mmdhl.actorRegistrations["models/mmd/1.mdl"].rig.asset = model("b", {5}) local friend = setmetatable({name = "friend"}, {__index = me})
    spawn(friend, "mmd_1") friend.valid = false for _ = 1, 10 do frame() end check(#spawned == 6 and next(host.timers) == nil, "an NPC for somebody who left")
    -- Nobody can pile them up without end.
    for _ = 1, 40 do spawn(me, "mmd_1") end check(#spawned == 6 + 24, (#spawned - 6) .. " came at once of 40")
elseif scenario == "preview" then
    -- He clicks through the library: only the one he stays at is loaded to the end, one picture a frame.
    local sizes = {} for i = 1, 12 do sizes[i] = 50 end
    local a, b, d = model("a", sizes), model("b", sizes), model("d", sizes)
    check(C.Loaded(a) == false, "there before it was asked for")
    for _ = 1, 9 do frame() C.Loaded(a) end local some = #loads check(some > 2 and some < 12, some .. " of the first one's")
    check(C.Loaded(b) == false) for _ = 1, 40 do frame() if C.Loaded(b) then break end end
    check(C.Loaded(b) == true and #loads == some + 12, "the first one was loaded on: " .. #loads) check(#wire == 0, "a preview tells the host") check(longest < .06, "the longest frame bears " .. longest * 1000 .. " ms")
    for _ = 1, 5 do frame() end check(idle(), "something still runs")
    -- A character that is to come goes before a preview, which goes on afterwards with what is left.
    check(C.Loaded(a) == false) for _ = 1, 4 do frame() end
    local ready, frames = P.Ask(me, d), 0 while not ready() do frame() C.Loaded(a) frames = frames + 1 check(frames < 25, "it waits for the preview") end
    local before = 0 for _, name in ipairs(loads) do if name:find("aaaa", 1, true) then before = before + 1 end end check(before < 12, "the preview went first")
    for _ = 1, 30 do frame() if C.Loaded(a) then break end end check(C.Loaded(a) and #loads == 36, #loads .. " pictures of three models")
    -- What is there needs no second look, and what cannot be loaded does not keep its preview waiting: that says what is wrong.
    check(C.Loaded(d) and C.Loaded(b) and C.Loaded("no model") and C.Loaded(nil), "it asks for what is there")
    local gone = ("e"):rep(64) check(C.Loaded(gone) == false) for _ = 1, 3 do frame() end check(C.Loaded(gone) == true, "a preview waits for a model that is not there")
    for _ = 1, 5 do frame() end check(idle(), "something still runs")
    -- One he has previewed comes without a wait longer than the way there and back.
    ready = P.Ask(me, b) for _ = 1, 8 do frame() end check(ready() and #loads == 36, "loaded twice")
else
    error("unknown scenario " .. tostring(scenario))
end
check(#errors == 0, tostring(errors[1]))
print("PASS " .. scenario)
