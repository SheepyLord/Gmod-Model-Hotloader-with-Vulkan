-- A stand-in for the life layer's natives (reports/life-api.md), for harnesses and until the build is there.
-- local install = dofile("life_stub.lua") install(native)   -- puts the functions into the table `native`
-- Same argument checks and answers as the natives ("nil, why" for a wrong argument). native.lifeCalls holds every call that
-- was taken: {name, arg, arg, ...}. native.lifeClock() is the clock (CurTime where there is one; a test may replace it).
local KINDS = {living = 511, limp = 511 - 16, driven = 511 - 16, dead = 1 + 2, dance = 32, posed = 32 + 2}
local MOODS = {pain = 0, fear = 0, surprise = 0, strain = 0, effort = 0, sad = 0, relief = 0, joy = 0, curious = 0, anger = 0, shy = 0, sadness = 0, curiosity = 0, sleepiness = 0, tired = 0, calm = 0, awake = 1, breath = 0, shiver = 0, tears = 0, fading = 0, held = 0, sweat = 0, blush = 0}
local TEMPER = {lively = true, timid = true, tempo = true}
local EVENTS = {}
for name in ("hit startle miss land lift release cold air cough gasp sigh yawn sob laugh swallow nod shake tilt blink wink faint wake death effort drop press nerve stiff gulp"):gmatch("%a+") do EVENTS[name] = true end
local SPEECH = {cry = true, grit = true, breath = true, voice = true, lips = true}
local HANDS = {auto = true, grip = true, support = true, fist = true, spread = true, rest = true, limp = true}
local SETTINGS = {on = {0, 1}, feeling = {0, 150}, idle = {0, 150}, breath = {0, 200}, gaze = {0, 1}, hands = {0, 1}, lips = {0, 1}, resting = {0, 32}, near = {100, 20000}, far = {100, 20000}}
local function num(v) return type(v) == "number" and v == v and v > -math.huge and v < math.huge end
local function vec(v) return v ~= nil and type(v) ~= "number" and type(v) ~= "string" and type(v) ~= "boolean" and pcall(function() return v.x + v.y + v.z end) and num(v.x) and num(v.y) and num(v.z) end
return function(native, known)
    -- known(instance): whether there is such an instance (a test may say so); every positive whole number by default.
    known = known or function(i) return num(i) and i > 0 and i == math.floor(i) end
    native.lifeCalls = {}
    native.lifeStates = {}
    native.lifeClock = native.lifeClock or function() return CurTime and CurTime() or os.clock() end
    native.LifeParts = {mood = 1, lids = 2, eyes = 4, head = 8, chest = 16, breath = 32, hands = 64, mouth = 128, shiver = 256, all = 511}
    local settings = {on = 1, feeling = 100, idle = 100, breath = 100, gaze = 1, hands = 1, lips = 1, resting = 8, near = 1200, far = 3500}
    local calls, states = native.lifeCalls, native.lifeStates
    local function took(...) calls[#calls + 1] = {...} return true end
    local function state(i)
        if not known(i) then return nil, "Expired instance handle" end
        if not states[i] then return nil, "The character has no life layer" end
        return states[i]
    end
    local function pairsOf(name, i, allowed, into, ...)
        local n = select("#", ...)
        if n == 0 or n % 2 ~= 0 then return nil, name .. " takes names and values" end
        local a = {...}
        for k = 1, n, 2 do
            if allowed[a[k]] == nil then return nil, "Unknown name " .. tostring(a[k]) end
            if not num(a[k + 1]) then return nil, "Expected a number for " .. a[k] end
        end
        for k = 1, n, 2 do into[a[k]] = math.min(1, math.max(0, a[k + 1])) end
        return took(name, i, ...)
    end
    function native.LifeVersion() return 2 end
    function native.SetLife(i, on, seed)
        if not known(i) then return nil, "Expired instance handle" end
        if on ~= true and on ~= false then return nil, "Expected true or false" end
        if on and not (num(seed) and seed >= 0 and seed <= 2147483647 and seed == math.floor(seed)) then return nil, "Invalid seed" end
        took("SetLife", i, on, seed)
        if not on then states[i] = nil return true end
        local s = states[i]
        if not s then
            s = {moods = {}, temper = {lively = .5, timid = .5, tempo = .5}, kind = "living", parts = KINDS.living, left = "auto", right = "auto",
                has = {lids = "each", wide = true, low = true, happy = true, worry = true, angry = true, up = true, down = true, a = true, i = true, u = true, e = true, o = true, grit = true,
                    smile = true, frown = true, look = "bones", yaw = 18, raise = 9, lower = 12, fingers = true, chest = true, tears = "shape", sweat = false, blush = "look"}}
            for k, v in pairs(MOODS) do s.moods[k] = v end
            states[i] = s
        end
        s.seed = seed
        return s.has
    end
    function native.LifeBody(i, kind, parts, seconds)
        local s, why = state(i) if not s then return nil, why end
        if not KINDS[kind] then return nil, "Unknown body " .. tostring(kind) end
        if parts ~= nil and not (num(parts) and parts >= 0 and parts <= 511 and parts == math.floor(parts)) then return nil, "Invalid parts" end
        if seconds ~= nil and not (num(seconds) and seconds >= 0) then return nil, "Invalid seconds" end
        s.kind, s.parts = kind, parts or KINDS[kind]
        return took("LifeBody", i, kind, parts, seconds)
    end
    function native.LifeMood(i, ...)
        local s, why = state(i) if not s then return nil, why end
        return pairsOf("LifeMood", i, MOODS, s.moods, ...)
    end
    function native.LifeTemper(i, ...)
        local s, why = state(i) if not s then return nil, why end
        return pairsOf("LifeTemper", i, TEMPER, s.temper, ...)
    end
    local function look(i, name, target, interest, seconds, offset)
        if not (num(interest) and interest >= -1 and interest <= 1) then return nil, "Invalid interest" end
        if seconds ~= nil and not (num(seconds) and seconds >= 0) then return nil, "Invalid seconds" end
        states[i].target, states[i].interest = target or nil, interest
        return took(name, i, target, interest, seconds, offset)
    end
    function native.LifeGaze(i, target, interest, seconds, offset)
        local s, why = state(i) if not s then return nil, why end
        if target == nil or target == false then return look(i, "LifeGaze", nil, num(interest) and interest or 0, seconds) end
        if type(target) == "number" then
            if not (num(target) and target >= 0 and target < 8192 and target == math.floor(target)) then return nil, "Invalid entity index" end
        elseif not vec(target) then return nil, "Expected a place or an entity index" end
        if offset ~= nil and not vec(offset) then return nil, "Invalid offset" end
        return look(i, "LifeGaze", target, interest, seconds, offset)
    end
    function native.LifeGazeSelf(i, bone, interest, seconds)
        local s, why = state(i) if not s then return nil, why end
        if not (num(bone) and bone >= 0 and bone < 256 and bone == math.floor(bone)) then return nil, "Invalid bone" end
        return look(i, "LifeGazeSelf", bone, interest, seconds)
    end
    function native.LifeEvent(i, kind, strength, direction, bone, seed)
        local s, why = state(i) if not s then return nil, why end
        if not EVENTS[kind] then return nil, "Unknown event " .. tostring(kind) end
        if not num(strength) then return nil, "Invalid strength" end
        if direction ~= nil and not vec(direction) then return nil, "Invalid direction" end
        if bone ~= nil and not (num(bone) and bone >= 0 and bone < 256 and bone == math.floor(bone)) then return nil, "Invalid bone" end
        if seed ~= nil and not (num(seed) and seed >= 0 and seed <= 255) then return nil, "Invalid seed" end
        s.event = kind
        return took("LifeEvent", i, kind, math.min(1, math.max(0, strength)), direction, bone, seed)
    end
    function native.LifeSpeak(i, envelope, rate, seed, kind, age)
        local s, why = state(i) if not s then return nil, why end
        if envelope == nil then s.speaks = nil return took("LifeSpeak", i) end
        if type(envelope) ~= "string" or #envelope == 0 or #envelope > 4096 then return nil, "Invalid envelope" end
        if not (num(rate) and rate >= 5 and rate <= 120) then return nil, "Invalid rate" end
        if kind ~= nil and not SPEECH[kind] then return nil, "Unknown sound " .. tostring(kind) end
        if age ~= nil and not (num(age) and age >= 0 and age <= 900) then return nil, "Invalid age" end
        s.speaks = native.lifeClock() + #envelope / rate - (age or 0)
        return took("LifeSpeak", i, envelope, rate, seed, kind, age)
    end
    function native.LifeHands(i, left, right)
        local s, why = state(i) if not s then return nil, why end
        for _, v in ipairs({left == false and "auto" or left or "?", right == false and "auto" or right or "?"}) do if not HANDS[v] then return nil, "Unknown hand " .. tostring(v) end end
        s.left, s.right = left, right
        return took("LifeHands", i, left, right)
    end
    function native.LifeBreath(i)
        local s, why = state(i) if not s then return nil, why end
        local rate = 14 + 26 * s.moods.breath
        local period = 60 / rate
        local t = native.lifeClock() % period
        return rate, .3 + .7 * s.moods.breath, period - t, (period * .4 - t) % period
    end
    function native.LifeInfo(i)
        if i == nil then
            local n = 0 for _ in pairs(states) do n = n + 1 end
            return {characters = n, resting = 0, ms = 0, stub = true}
        end
        local s, why = state(i) if not s then return nil, why end
        local moods = {} for k, v in pairs(s.moods) do moods[k] = v end
        return {stub = true, moods = moods, yaw = 0, pitch = 0, eyeYaw = 0, eyePitch = 0, lids = 0, mouth = 0, breath = 0, presence = 1, swell = 0, shoulder = 0, quiet = false, kind = s.kind, parts = s.parts, target = s.target, has = s.has}
    end
    function native.LifeSettings(...)
        local n = select("#", ...)
        if n == 0 or n % 2 ~= 0 then return nil, "LifeSettings takes names and values" end
        local a = {...}
        for k = 1, n, 2 do
            if not SETTINGS[a[k]] then return nil, "Unknown setting " .. tostring(a[k]) end
            if not num(a[k + 1]) then return nil, "Expected a number for " .. a[k] end
        end
        for k = 1, n, 2 do local r = SETTINGS[a[k]] settings[a[k]] = math.min(r[2], math.max(r[1], a[k + 1])) end
        native.lifeSettings = settings
        return took("LifeSettings", ...)
    end
    native.LifeReachWay = true
    function native.LifeReach(i, hand, bone, seconds, strength, way)
        local s, why = state(i) if not s then return nil, why end
        if hand == nil and bone == nil then return took("LifeReach", i) end
        if hand ~= nil and hand ~= "left" and hand ~= "right" then return nil, "Invalid hand" end
        if not num(bone) or not num(seconds) or not num(strength) then return nil, "Expected a bone, seconds and a strength" end
        return took("LifeReach", i, hand, bone, seconds, strength, way)
    end
    -- Six numbers: where her mouth is and which way it opens; nil while nobody has seen her pose, or far away.
    function native.LifeMouth(i)
        local s, why = state(i) if not s then return nil, why end
        return 0, 0, 60, 1, 0, 0
    end
    function native.LifeView() return true end
    local wet = {true, 1, 90}
    function native.WetSettings(on, strength, seconds)
        if on == nil then return wet[1], wet[2], wet[3] end
        if on ~= true and on ~= false then return nil, "Expected true or false" end
        if strength ~= nil and not (num(strength) and strength >= 0 and strength <= 1) then return nil, "Invalid strength" end
        if seconds ~= nil and not (num(seconds) and seconds >= 5 and seconds <= 600) then return nil, "Invalid seconds" end
        wet = {on, strength or wet[2], seconds or wet[3]}
        return true
    end
    function native.SetWet() return false end
    return native
end
