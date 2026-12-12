--[[
    ROB RUSH - client hub
    loadstring(game:HttpGet("https://raw.githubusercontent.com/ntn11225566-star/robrush-hub/main/RobRush.lua"))()

    menu  : Rayfield Gen2 (https://sirius.menu/gen2)
    toggle: INSERT   |   unload: END

    Built against place 106029229464386 / 134478737307892 dumps.
    Remotes used: RobRushWeapons.Combat, RobRushCharacter.Inventory,
    ProximityPromptService, CollectionService tags RRLootNode / RRPickup.
]]

if getgenv and getgenv().RR_LOADED then
    return
end
if getgenv then getgenv().RR_LOADED = true end

local Players = game:GetService("Players")
local RS = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UIS = game:GetService("UserInputService")
local CS = game:GetService("CollectionService")
local Lighting = game:GetService("Lighting")
local LP = Players.LocalPlayer
local unpackFn = table.unpack or unpack

local RR = {}
_G.RR = RR

-- ============================================================================
-- config
-- ============================================================================
local cfg = {
    esp = {
        enabled = false,
        box = true,
        name = true,
        health = true,
        distance = true,
        role = true,
        weapon = true,
        tracer = true,
        skeleton = false,
        chams = false,
        wallcheck = true,
        maxdist = 800,
        rate = 30,
    },
    aim = {
        silent = false,
        autoshoot = false,
        part = "Head",
        fov = 360,
        teamcheck = true,
        policecheck = true,
        wallbang = false,
        vehicles = true,
        mode = "Crosshair",
        rate = 12,
    },
    rapid = { enabled = false, count = 1, delay = 0 },
    loot = {
        auto = false,
        range = 150,
        blink = true,
        instant = false,
        promptdist = 60,
    },
    misc = {
        fullbright = false,
        walkspeed = 16,
        jump = 50,
        applyspeed = false,
    },
    hitbox = {
        enabled = false,
        scale = 2,
    },
    accuracy = {
        nospread = false,
        norecoil = false,
    },
    reload = {
        auto = false,
        fast = false,
        instant = false,
        speed = 3,
        threshold = 0,
    },
    alerts = {
        enabled = false,
        range = 60,
        party = true,
    },
    antiaim = {
        enabled = false,
        axis = "Yaw",
        speed = 20,
    },
    vehicle = {
        enabled = false,
        speed = 2,
        accel = 2,
    },
    collision = {
        noclip = false,
        car = false,
        groundfollow = false,
    },
    platform = {
        enabled = false,
        follow = false,
    },
}
RR.cfg = cfg

-- ============================================================================
-- helpers
-- ============================================================================
local function notify(title, content)
    if RR.window then
        pcall(function()
            RR.window:Notify({ title = title, content = content, duration = 5 })
        end)
    else
        pcall(function() print(("[ROBRUSH] %s - %s"):format(title, tostring(content))) end)
    end
end
RR.notify = notify

local function aliveChar(plr)
    local char = plr.Character
    if not char or not char.Parent then return nil end
    local hum = char:FindFirstChildOfClass("Humanoid")
    if not hum or hum.Health <= 0 then return nil end
    if char:GetAttribute("RRState") == "Dead" then return nil end
    local hrp = char:FindFirstChild("HumanoidRootPart")
    if not hrp then return nil end
    return char, hum, hrp
end

-- mirrors the game's own partyOf(): RRParty is an id string and "" counts as
-- no party. without the "" guard two party-less players would compare equal
-- and the check would skip the whole server.
local function sameParty(plr)
    local mine = LP:GetAttribute("RRParty")
    if type(mine) ~= "string" or mine == "" then return false end
    return mine == plr:GetAttribute("RRParty")
end

local function roleOf(plr)
    return plr:GetAttribute("RRRole")
end

-- party and team are different. RRParty is an opt-in group id; RRRole is the
-- team the server spawned you on. criminals hurt each other freely, police do
-- not hurt police. only that role pair is skipped, and only on the client: the
-- server still decides whether a bullet actually lands.
local function sameRoleBlocked(plr)
    if not cfg.aim.policecheck then return false end
    return roleOf(LP) == "Police" and roleOf(plr) == "Police"
end
RR.sameParty = sameParty
RR.sameRoleBlocked = sameRoleBlocked

-- ============================================================================
-- vehicles
-- ============================================================================
-- CombatClient never raycasts straight at a seated player: the car hull is in
-- the way, so it converts the shot into car space and lets CarHit re-cast
-- through the hull (CarHit.cast, SEATED_RAY collision group). a rewrite that
-- only swaps hitPos/hitInstance leaves the original car tuple behind, so the
-- shot keeps resolving against the car body. rebuilding that tuple for the new
-- target is what makes a seated enemy actually hittable.
local CarHit

local function loadCarHit()
    if CarHit then return CarHit end
    pcall(function()
        CarHit = require(RS:WaitForChild("RobRushCharacter", 20):WaitForChild("CarHit", 20))
    end)
    return CarHit
end

local function carOf(part)
    local ch = loadCarHit()
    if not ch or not part then return nil end
    local ok, car = pcall(ch.carOf, part)
    return (ok and car) or nil
end

-- {carModel, pointInCarSpace, directionInCarSpace}, the exact shape
-- CombatClient builds from chassis:PointToObjectSpace / VectorToObjectSpace.
local function carHitFor(car, origin, targetPos)
    if not car or not origin or not targetPos then return false end
    local ok, payload = pcall(function()
        local chassis = car:FindFirstChild("Chassis")
        if not chassis then return false end
        local delta = targetPos - origin
        if delta.Magnitude < 1e-3 then return false end
        local cf = chassis.CFrame
        return { car, cf:PointToObjectSpace(origin), cf:VectorToObjectSpace(delta.Unit) }
    end)
    return (ok and payload) or false
end
RR.carOf = carOf
RR.carHitFor = carHitFor

-- ============================================================================
-- raycast / visibility
-- ============================================================================
local rayParams = RaycastParams.new()
rayParams.FilterType = Enum.RaycastFilterType.Exclude
rayParams.IgnoreWater = true

-- every character is excluded, so only the map can block a check. a player
-- standing in front of your target is not cover.
local espFrame = 0
local filterCache, filterFrame = nil, -1
local function charFilter()
    if filterFrame == espFrame then return filterCache end
    local list = {}
    for _, p in ipairs(Players:GetPlayers()) do
        if p.Character then list[#list + 1] = p.Character end
    end
    if workspace.CurrentCamera then list[#list + 1] = workspace.CurrentCamera end
    filterCache, filterFrame = list, espFrame
    return list
end

-- white = wall between you and them, green = clear line of sight.
-- extra may name one model to ignore: for a seated target the car itself sits
-- between the camera and their body, so testing through it is the only way to
-- learn whether the car is exposed or behind a building.
local function visibleFromCamera(part, extra)
    local cam = workspace.CurrentCamera
    if not cam or not part then return false end
    local list = charFilter()
    if extra then
        local copy = {}
        for i, v in ipairs(list) do copy[i] = v end
        copy[#copy + 1] = extra
        rayParams.FilterDescendantsInstances = copy
    else
        rayParams.FilterDescendantsInstances = list
    end
    local origin = cam.CFrame.Position
    local res = workspace:Raycast(origin, part.Position - origin, rayParams)
    return res == nil
end

-- ============================================================================
-- aim target
-- ============================================================================
local aim = { target = nil, part = nil, at = 0 }

local function aimPart(char, mode)
    if mode == "Head" then
        return char:FindFirstChild("Head") or char:FindFirstChild("HumanoidRootPart")
    elseif mode == "Torso" then
        return char:FindFirstChild("UpperTorso")
            or char:FindFirstChild("LowerTorso")
            or char:FindFirstChild("HumanoidRootPart")
    elseif mode == "Legs" then
        return char:FindFirstChild("LeftUpperLeg")
            or char:FindFirstChild("RightUpperLeg")
            or char:FindFirstChild("HumanoidRootPart")
    end
    local pool = {}
    for _, n in ipairs({ "Head", "UpperTorso", "LowerTorso", "HumanoidRootPart" }) do
        local p = char:FindFirstChild(n)
        if p then pool[#pool + 1] = p end
    end
    return pool[math.random(1, math.max(1, #pool))]
end

local function scanTarget()
    local cam = workspace.CurrentCamera
    if not cam then return nil end
    local camPos = cam.CFrame.Position
    local look = cam.CFrame.LookVector
    local best, bestPart, bestScore = nil, nil, math.huge

    for _, plr in ipairs(Players:GetPlayers()) do
        if plr ~= LP and not (cfg.aim.teamcheck and sameParty(plr)) and not sameRoleBlocked(plr) then
            local char, hum = aliveChar(plr)
            if char then
                local part = aimPart(char, cfg.aim.part)
                if part then
                    local delta = part.Position - camPos
                    local dist = delta.Magnitude
                    if dist > 1 then
                        local ang = math.deg(math.acos(math.clamp(look:Dot(delta.Unit), -1, 1)))
                        if cfg.aim.fov >= 360 or ang <= cfg.aim.fov then
                            -- a seated player is wrapped in the car hull, so test
                            -- line of sight with that car excluded
                            local seated = hum and hum.SeatPart ~= nil
                            local ok = cfg.aim.wallbang or not cfg.aim.wallcheck
                                or visibleFromCamera(part, seated and carOf(part) or nil)
                            if ok then
                                local score
                                if cfg.aim.mode == "Nearest" then
                                    score = dist
                                else
                                    score = ang * 10 + dist * 0.01
                                end
                                if score < bestScore then
                                    best, bestPart, bestScore = plr, part, score
                                end
                            end
                        end
                    end
                end
            end
        end
    end

    aim.target, aim.part = best, bestPart
    return bestPart
end
aim.scan = scanTarget
RR.scanTarget = scanTarget

-- cached target part for the shoot hook (cheap read, never raycasts there)
local function targetPart()
    if aim.part and aim.part.Parent then return aim.part end
    return nil
end
aim.targetPart = targetPart

-- let the aim scan (or a caller) pin a part without a full rescan
function RR.setAimTarget(part)
    aim.part = part
end

-- ============================================================================
-- remotes
-- ============================================================================
local Combat, Inventory
pcall(function()
    local weapons = RS:WaitForChild("RobRushWeapons", 20)
    if weapons then Combat = weapons:WaitForChild("Combat", 20) end
    local chr = RS:WaitForChild("RobRushCharacter", 20)
    if chr then Inventory = chr:WaitForChild("Inventory", 20) end
end)

local function fire(remote, ...)
    if not remote then return end
    local args = { ... }
    local ok, err = pcall(function() remote:FireServer(unpackFn(args)) end)
    if not ok then notify("remote failed", tostring(err)) end
end

-- ============================================================================
-- hooks: silent aim + rapid fire
-- ============================================================================
-- pure: given the args of Combat:FireServer("shoot", ...), return the args to
-- send. kept separate from the namecall hook so it is testable without an
-- executor metatable.
--
-- wallbang rewrites the packet too, not just target picking: the client's own
-- raycast stops at the wall and reports the wall instance, so claiming the
-- player instead is what makes the shot penetrate.
--
-- args[5] (carHit) has to be rewritten as well. a seated player sits inside the
-- car hull, so the client converts that shot into car-local space and lets
-- CarHit re-cast through the hull. leaving the old tuple in place keeps the
-- server resolving against the car body, which is exactly why a target in a
-- vehicle could not be hit before.
function RR.rewriteShoot(args)
    if type(args) ~= "table" or args[1] ~= "shoot" then return args end

    if cfg.aim.silent or cfg.aim.wallbang then
        local part = targetPart()
        if part then
            local pos = part.Position
            local origin = args[2]
            local car = cfg.aim.vehicles and carOf(part) or nil
            local carHit = car and carHitFor(car, origin, pos) or false

            -- pellet lists are plain tables; a single hit is a Vector3 (typeof
            -- "Vector3", never "table"), so this split is unambiguous.
            if typeof(args[3]) == "table" then
                for i = 1, #args[3] do args[3][i] = pos end
                for i = 1, #args[4] do args[4][i] = part end
                if type(args[5]) == "table" then
                    for i = 1, #args[5] do args[5][i] = carHit end
                end
            else
                args[3] = pos
                args[4] = part
                args[5] = carHit or nil
            end
        end
    end
    return args
end

local hooked = false

local function installHook()
    if hooked or not Combat then return false end
    if typeof(getrawmetatable) ~= "function" or typeof(setreadonly) ~= "function" then
        return false
    end
    local ok = pcall(function()
        local mt = getrawmetatable(game)
        local old = mt.__namecall
        if not old then return end
        setreadonly(mt, false)
        mt.__namecall = newcclosure(function(self, ...)
            local method = getnamecallmethod()
            if method == "FireServer" and self == Combat then
                local n = select("#", ...)
                local args = { ... }
                if args[1] == "shoot" then
                    RR.rewriteShoot(args)

                    -- burst: every extra packet goes out in this same frame when
                    -- the delay is 0, which is the default. spawning one task per
                    -- packet and waiting in it only spread the shots out, so the
                    -- server saw them as separate (rate limited) shots.
                    if cfg.rapid.enabled and cfg.rapid.count > 1 then
                        local count = cfg.rapid.count
                        local delay = cfg.rapid.delay
                        task.spawn(function()
                            for _ = 2, count do
                                if delay > 0 then task.wait(delay) end
                                pcall(old, self, unpackFn(args, 1, n))
                            end
                        end)
                    end

                    return old(self, unpackFn(args, 1, n))
                end
            end
            return old(self, ...)
        end)
        setreadonly(mt, true)
    end)
    hooked = ok
    if not hooked then notify("hook failed", "executor blocks namecall hook") end
    return hooked
end
RR.installHook = installHook

-- ============================================================================
-- no spread / no recoil
-- ============================================================================
-- GunFeel is a module table, and CombatClient keeps the same table (require
-- cache), so patching fields here changes what the game itself calls. No packet
-- forgery needed.
--
-- spread: computeShot does `spread = u42.value * GunFeel.SPREAD_EASE`, so a 0
--   ease zeroes the random cone while leaving the weapon's own pellet pattern.
-- recoil: the camera offset comes from recoilStep (aim) and kickStep (fov/roll).
--   Both are replaced with constants, so the view never moves off the crosshair.
local GunFeel, accuracyOrig, accuracyOn = nil, nil, false

local function loadGunFeel()
    if GunFeel then return GunFeel end
    pcall(function()
        GunFeel = require(RS:WaitForChild("RobRushWeapons", 20):WaitForChild("GunFeel", 20))
    end)
    return GunFeel
end

local function applyAccuracy()
    local gf = loadGunFeel()
    if not gf then return false end

    if cfg.accuracy.nospread or cfg.accuracy.norecoil then
        if not accuracyOn then
            accuracyOrig = {
                SPREAD_EASE = gf.SPREAD_EASE,
                recoilStep = gf.recoilStep,
                kickStep = gf.kickStep,
                pointKick = gf.pointKick,
                pointStep = gf.pointStep,
                bodyKick = gf.bodyKick,
            }
            accuracyOn = true
        end

        if cfg.accuracy.nospread then
            gf.SPREAD_EASE = 0
        elseif accuracyOrig.SPREAD_EASE ~= nil then
            gf.SPREAD_EASE = accuracyOrig.SPREAD_EASE
        end

        if cfg.accuracy.norecoil then
            gf.recoilStep = function() return Vector2.new(0, 0) end
            gf.kickStep = function() return 0, 0 end
            gf.pointKick = function() end
            gf.pointStep = function() return 0, 0 end
            gf.bodyKick = function() end
        else
            gf.recoilStep = accuracyOrig.recoilStep
            gf.kickStep = accuracyOrig.kickStep
            gf.pointKick = accuracyOrig.pointKick
            gf.pointStep = accuracyOrig.pointStep
            gf.bodyKick = accuracyOrig.bodyKick
        end
    elseif accuracyOn then
        gf.SPREAD_EASE = accuracyOrig.SPREAD_EASE
        gf.recoilStep = accuracyOrig.recoilStep
        gf.kickStep = accuracyOrig.kickStep
        gf.pointKick = accuracyOrig.pointKick
        gf.pointStep = accuracyOrig.pointStep
        gf.bodyKick = accuracyOrig.bodyKick
        accuracyOn = false
    end
    return true
end
RR.applyAccuracy = applyAccuracy

-- ============================================================================
-- auto reload / instant reload
-- ============================================================================
-- CombatClient reads reloadTime from the same Config table (require cache) and
-- refills the mag in its own task.delay(reloadTime), so shortening that number
-- is the reload. Shotguns additionally pace each shell with shells.castTime, so
-- those timings are scaled by the same factor.
--
-- The server owns the real ammo count: it writes RRMag_N back and the client
-- mirrors it, so a reload the server rejects simply reverts the HUD instead of
-- desyncing. That is also why instant reload can still be refused server side.
local WeaponConfig, reloadOrig = nil, nil

-- the game drives its reload animation and mag refill off these numbers, and a
-- 0 would divide by zero in the HUD's reload progress ((now - t) / reloadTime),
-- so instant is a small epsilon rather than literally 0.
local RELOAD_INSTANT = 0.05

local function loadWeaponConfig()
    if WeaponConfig then return WeaponConfig end
    pcall(function()
        WeaponConfig = require(RS:WaitForChild("RobRushWeapons", 20):WaitForChild("Config", 20))
    end)
    return WeaponConfig
end

local function applyReload()
    local conf = loadWeaponConfig()
    if not conf then return false end
    reloadOrig = reloadOrig or {}
    local speed = math.max(1, cfg.reload.speed)

    for name, def in pairs(conf) do
        if type(def) == "table" then
            reloadOrig[name] = reloadOrig[name] or {}
            local o = reloadOrig[name]

            local function tune(key, value)
                if type(value) ~= "number" then return nil end
                if o[key] == nil then o[key] = value end
                if cfg.reload.instant then
                    return math.min(o[key], RELOAD_INSTANT)
                elseif cfg.reload.fast then
                    return o[key] / speed
                end
                return o[key]
            end

            if def.reloadTime ~= nil then def.reloadTime = tune("reloadTime", def.reloadTime) end

            -- shotguns load shell by shell, each paced by these timings
            local shells = def.shells
            if type(shells) == "table" then
                for _, k in ipairs({ "preTime", "castTime", "postTime" }) do
                    if shells[k] ~= nil then shells[k] = tune(k, shells[k]) end
                end
            end
        end
    end
    return true
end
RR.applyReload = applyReload

-- ============================================================================
-- rapid fire
-- ============================================================================
-- Duplicating the packet alone is weak: the game's own fire loop is gated by
-- Config[weapon].rr.cd (`local v183 = v182.rr and v182.rr.cd or 60 / v182.rpm`),
-- so it keeps re-arming at the stock rate and the duplicates land in the same
-- rejected window. Dividing that cd raises the real rate of fire; the hook's
-- burst then stacks on top of it.
local rapidOrig = nil

local function applyRapid()
    local conf = loadWeaponConfig()
    if not conf then return false end
    rapidOrig = rapidOrig or {}

    for name, def in pairs(conf) do
        local rr = type(def) == "table" and def.rr
        if type(rr) == "table" and type(rr.cd) == "number" then
            rapidOrig[name] = rapidOrig[name] or { cd = rr.cd, rpm = def.rpm }
            local o = rapidOrig[name]
            if cfg.rapid.enabled and cfg.rapid.count > 1 then
                rr.cd = o.cd / cfg.rapid.count
                if type(def.rpm) == "number" then def.rpm = 60 / rr.cd end
            else
                rr.cd = o.cd
                if type(def.rpm) == "number" then def.rpm = o.rpm end
            end
        end
    end
    return true
end
RR.applyRapid = applyRapid

-- ============================================================================
-- anti aim
-- ============================================================================
-- Fake yaw/spin does not beat the game's own AimAssist: it targets
-- `HumanoidRootPart.Position + (0, 0.6, 0)`, a point on the yaw axis, so
-- rotating around it moves that point by zero.
--
-- What it does beat is the hit point. Every shooter builds `hitPos` from the
-- victim's part world positions on the *shooter's* client. Spinning the
-- character makes Head / UpperTorso / limbs orbit the root every frame, so the
-- position the shooter's client resolves is already stale by the time the
-- packet reaches the server. Same reason it wrecks manual aim.
--
-- Only rotation changes. `HRP.Position` is written back byte-identical, because
-- RRACGuardClient is a position check and a moved root is what trips it.
local aaState = { hrp = nil, hum = nil, autoRotate = nil, angle = 0, axis = "Yaw" }

local function antiAimReset()
    local hum, hrp = aaState.hum, aaState.hrp
    if hum and aaState.autoRotate ~= nil then
        pcall(function() hum.AutoRotate = aaState.autoRotate end)
    end
    if hrp and hrp.Parent then
        pcall(function() hrp.CFrame = CFrame.new(hrp.Position) * CFrame.Angles(0, 0, 0) end)
    end
    aaState.hrp, aaState.hum, aaState.autoRotate = nil, nil, nil
    aaState.angle, aaState.axis = 0, "Yaw"
end
RR.antiAimReset = antiAimReset

-- pure: how far to turn this frame. Yaw = steady spin, Jitter = random flick.
local function antiAimYaw(axis, angle)
    if axis == "Jitter" then return math.rad(math.random(-180, 180)) end
    if axis == "Static" then return math.rad(180) end
    return angle
end
RR.antiAimYaw = antiAimYaw

local function antiAimStep(dt)
    local char = LP.Character
    local hum = char and char:FindFirstChildOfClass("Humanoid")
    local hrp = char and char:FindFirstChild("HumanoidRootPart")
    if not hum or not hrp or not hrp.Parent or hum.Health <= 0 then
        aaState.hrp = nil
        return false
    end

    if aaState.hrp ~= hrp or aaState.hum ~= hum or aaState.axis ~= cfg.antiaim.axis then
        antiAimReset()
        aaState.hrp, aaState.hum = hrp, hum
        aaState.axis = cfg.antiaim.axis
        aaState.autoRotate = hum.AutoRotate
        pcall(function() hum.AutoRotate = false end)
    end

    aaState.angle = (aaState.angle + dt * math.rad(math.max(1, cfg.antiaim.speed))) % (math.pi * 2)
    local yaw = antiAimYaw(cfg.antiaim.axis, aaState.angle)

    -- same position, different facing: the guard only looks at position
    local pos = hrp.Position
    hrp.CFrame = CFrame.new(pos) * CFrame.Angles(0, yaw, 0)
    return true
end
RR.antiAimStep = antiAimStep

-- ============================================================================
-- vehicle speed
-- ============================================================================
-- CarPhysics runs entirely on the driving client: CarClient does
-- `sim = CarPhysics.new(model, data)` and calls `sim:step(dt, input)`, which
-- writes chassis.Force.Force and chassis.Torque.Torque itself. So the top speed
-- and the acceleration are local numbers, not server ones.
--
-- step() reads two fields off `sim.p`, the table CarPhysics.derive() builds from
-- CarData plus the RRUp_* upgrade attributes:
--   p.vTop -> `1 - (v / (p.vTop * ...))^2.2`, the term that fades acceleration
--            out at top speed
--   p.a0   -> the raw acceleration scale
-- Scaling both is the whole speed-up. Wrapping step instead of derive covers
-- cars that already exist when the hub loads.
local CarPhysics, vehicleOrig = nil, nil
-- weak: sims are recreated every time a car is entered, and a dead one must not
-- be kept alive by this table
local vehicleSeen = setmetatable({}, { __mode = "k" })

local function loadCarPhysics()
    if CarPhysics then return CarPhysics end
    pcall(function()
        local cars = RS:WaitForChild("RobRushCars", 20)
        if cars then CarPhysics = require(cars:WaitForChild("CarPhysics", 20)) end
    end)
    return CarPhysics
end

local function vehicleScale(p)
    local speed = cfg.vehicle.enabled and math.max(1, cfg.vehicle.speed) or 1
    local accel = cfg.vehicle.enabled and math.max(1, cfg.vehicle.accel) or 1

    -- derive() rewrites these fields whenever an RRUp_ upgrade attribute
    -- changes, so the base is re-read whenever the value is not what we last
    -- wrote. re-applying a multiplier to an already scaled value would
    -- compound every frame.
    local wrote = p.__rrWrote
    if wrote == nil or p.vTop ~= wrote.vTop then
        p.__rrBase = p.__rrBase or {}
        p.__rrBase.vTop = p.vTop
    end
    if wrote == nil or p.a0 ~= wrote.a0 then
        p.__rrBase = p.__rrBase or {}
        p.__rrBase.a0 = p.a0
    end

    local base = p.__rrBase
    p.vTop = base.vTop * speed
    p.a0 = base.a0 * accel
    p.__rrWrote = { vTop = p.vTop, a0 = p.a0 }
    return p.vTop, p.a0
end
RR.vehicleScale = vehicleScale

local function applyVehicle()
    local cp = loadCarPhysics()
    if not cp then return false end
    if vehicleOrig then return true end
    vehicleOrig = cp.step
    cp.step = function(self, dt, input)
        if type(self) == "table" and type(self.p) == "table" then
            vehicleSeen[self.p] = true
            pcall(vehicleScale, self.p)
        end
        return vehicleOrig(self, dt, input)
    end
    return true
end
RR.applyVehicle = applyVehicle

-- the scale is written into p, so it has to be taken back out when the feature
-- is switched off - the game's own derive() will not do it for us
local function vehicleReset()
    local cp = loadCarPhysics()
    if cp and vehicleOrig then
        pcall(function() cp.step = vehicleOrig end)
        vehicleOrig = nil
    end
    for p in pairs(vehicleSeen) do
        if type(p) == "table" and type(p.__rrBase) == "table" then
            if type(p.__rrBase.vTop) == "number" then p.vTop = p.__rrBase.vTop end
            if type(p.__rrBase.a0) == "number" then p.a0 = p.__rrBase.a0 end
            p.__rrWrote = nil
        end
    end
    vehicleSeen = setmetatable({}, { __mode = "k" })
end
RR.vehicleReset = vehicleReset

-- ============================================================================
-- collision / platform
-- ============================================================================
-- Noclip is CanCollide=false on every part in the character. That is a local
-- change: it only stops *your* client from resolving collisions, which is the
-- whole point, and nothing about it can be validated from the hit packets.
--
-- The catch is that CanCollide=false also means the floor stops holding you, so
-- "ground follow" and "platform" are the same primitive: keep the root at a
-- given height by writing the Y back every frame. Ground follow takes that
-- height from a downward raycast; platform takes it from a part you can place.
local groundParams = RaycastParams.new()
groundParams.FilterType = Enum.RaycastFilterType.Exclude
groundParams.IgnoreWater = true

local platformPart, platformY = nil, nil
local lastRootY = nil
-- the root the height was latched against. a respawn hands you a new root and
-- the old latched height is somewhere across the map, so it has to re-latch.
local platformRoot = nil

-- every part in the model that is not already off, cached so it can be put back
local collOrig = setmetatable({}, { __mode = "k" })

local function stripCollision(inst)
    if not inst then return 0 end
    local n = 0
    for _, d in ipairs(inst:GetDescendants()) do
        if d:IsA("BasePart") then
            if collOrig[d] == nil then collOrig[d] = d.CanCollide end
            if d.CanCollide ~= false then
                pcall(function() d.CanCollide = false end)
                n = n + 1
            end
        end
    end
    return n
end
RR.stripCollision = stripCollision

-- restores the original values, including the ones that were already false
local function releaseCollision()
    local n = 0
    for part, value in pairs(collOrig) do
        if part.Parent then
            pcall(function() part.CanCollide = value end)
            n = n + 1
        end
    end
    collOrig = setmetatable({}, { __mode = "k" })
    return n
end
RR.releaseCollision = releaseCollision

-- every character is excluded: the map is the only thing worth landing on, and
-- another player standing under you is not a floor
local function groundFilter()
    local list = charFilter()
    local out = {}
    for i, v in ipairs(list) do out[i] = v end
    if platformPart then out[#out + 1] = platformPart end
    return out
end

-- the character's root sits (HipHeight + rootYSize/2) above the surface it
-- stands on. this is the game's own groundOffset (RobRushCharacter), so ground
-- follow puts the root exactly where the humanoid would have put it, and the
-- result does not look like a hover on a different rig.
local function standHeight(hrp)
    local hum = hrp and hrp.Parent and hrp.Parent:FindFirstChildOfClass("Humanoid")
    local hip = (hum and hum.HipHeight) or 2
    return hip + hrp.Size.Y / 2
end
RR.standHeight = standHeight

-- standing height, not a constant: see standHeight
local function groundHeight(hrp)
    groundParams.FilterDescendantsInstances = groundFilter()
    local hit = workspace:Raycast(hrp.Position, Vector3.new(0, -40, 0), groundParams)
    if not hit then return nil end
    return hit.Position.Y + standHeight(hrp)
end
RR.groundHeight = groundHeight
-- read-only handles for the test; nil when the part is gone
RR.platformPart = function() return platformPart end

-- snap the root to y and kill the vertical speed, otherwise the humanoid pulls
-- back to where physics wanted it and the two fight every frame
local function snapY(hrp, targetY)
    local p = hrp.Position
    if math.abs(targetY - p.Y) < 1e-3 then return false end
    local vel = hrp.AssemblyLinearVelocity
    hrp.Position = Vector3.new(p.X, targetY, p.Z)
    hrp.AssemblyLinearVelocity = Vector3.new(vel.X, 0, vel.Z)
    return true
end
RR.snapY = snapY

local function ensurePlatform()
    if platformPart and platformPart.Parent then return platformPart end
    if not Instance or not Instance.new then return nil end
    local ok, part = pcall(function()
        local p = Instance.new("Part")
        p.Name = "RRPlatform"
        p.Size = Vector3.new(6, 0.4, 6)
        p.Anchored = true
        p.CanCollide = true
        p.Transparency = 1
        p.Massless = true
        p.Parent = workspace
        return p
    end)
    platformPart = ok and part or nil
    return platformPart
end
RR.ensurePlatform = ensurePlatform

local function destroyPlatform()
    if platformPart then
        pcall(function() platformPart:Destroy() end)
    end
    platformPart, platformY = nil, nil
    lastRootY = nil
    platformRoot = nil
end
RR.destroyPlatform = destroyPlatform

-- one pass for both features: noclip strips, ground follow snaps, platform parks
-- a real part under you. returns what it actually did, so the test can see it.
local function collisionStep()
    local char = LP.Character
    local hrp = char and char:FindFirstChild("HumanoidRootPart")
    local did = {}

    if cfg.collision.noclip then
        did.parts = stripCollision(char)
        if cfg.collision.car and hrp then
            local car = carOf(hrp)
            if car then did.car = stripCollision(car) end
        end
    elseif next(collOrig) then
        did.released = releaseCollision()
    end

    if not hrp then return did end

    if cfg.collision.groundfollow then
        local y = groundHeight(hrp)
        if y then did.ground = snapY(hrp, y) end
    end

    -- the part is a real anchored floor, so it holds you while you stand on it.
    -- noclip turns your own collision off, though, and then you fall straight
    -- through, so there is a code catch as well: only inside the footprint,
    -- only when you were above it last frame and are below it now. that makes
    -- it one-way, which is what lets you jump off and land back on.
    if cfg.platform.enabled then
        local part = ensurePlatform()
        if part then
            local pos = hrp.Position
            local stand = standHeight(hrp)
            -- height is latched once, when it is turned on, or again after a
            -- respawn. follow only decides whether the disc travels with you
            -- horizontally; if it tracked Y too you would just be glued to it
            -- instead of standing on it.
            if platformY == nil or platformRoot ~= hrp then
                platformY = pos.Y - stand
                platformRoot = hrp
            end
            local c = part.CFrame.Position
            local at = cfg.platform.follow
                and Vector3.new(pos.X, platformY, pos.Z)
                or Vector3.new(c.X, platformY, c.Z)
            part.CFrame = CFrame.new(at)
            -- one-way catch: you were above the disc last frame and are below
            -- it now, inside its footprint, still descending. snap you to the
            -- top. jumping up is unaffected, which is what makes it one-way.
            local top = platformY + 0.2
            local inside = math.abs(pos.X - at.X) <= 3 and math.abs(pos.Z - at.Z) <= 3
            local prev = lastRootY or pos.Y
            if inside and prev >= top and pos.Y < top and hrp.AssemblyLinearVelocity.Y <= 0 then
                did.platform = snapY(hrp, top + stand - 0.2)
            end
            lastRootY = hrp.Position.Y
        end
    elseif platformPart then
        destroyPlatform()
    end

    return did
end
RR.collisionStep = collisionStep

local reloadAt = -math.huge
local function autoReloadStep()
    if not Combat then return false end
    local slot = LP:GetAttribute("RRWeaponSlot")
    if slot == nil then return false end
    local mag = LP:GetAttribute("RRMag_" .. slot)
    if mag == nil or mag > cfg.reload.threshold then return false end
    local char = LP.Character
    if char and char:GetAttribute("RRReloading") then return false end
    if os.clock() - reloadAt < 0.4 then return false end
    reloadAt = os.clock()
    return (pcall(function() Combat:FireServer("reload") end))
end
RR.autoReloadStep = autoReloadStep

-- ============================================================================
-- fire the shoot packet ourselves instead of simulating a mouse click. same
-- shape CombatClient:fire() sends: ("shoot", origin, hitPos, hitInstance, car)
-- ============================================================================
-- damage is computed server side from the weapon Config and the hit part; the
-- packet carries no damage value. rapid fire is the only real lever, and it is
-- applied in the namecall hook, which also catches this call - so send exactly
-- one packet here or it would multiply twice.
local function shootDirect(part)
    if not Combat or not part or not part.Parent then return false end
    local origin
    local char = LP.Character
    if char then
        local head = char:FindFirstChild("Head")
        if head then origin = head.Position end
    end
    if not origin then
        local cam = workspace.CurrentCamera
        if not cam then return false end
        origin = cam.CFrame.Position
    end
    -- same tuple CombatClient builds when the hit target is inside a vehicle
    local car = cfg.aim.vehicles and carOf(part) or nil
    local carHit = car and carHitFor(car, origin, part.Position) or nil
    return (pcall(function()
        Combat:FireServer("shoot", origin, part.Position, part, carHit)
    end))
end
RR.shootDirect = shootDirect

-- ============================================================================
-- teleport
-- ============================================================================
local function hrp()
    local char = LP.Character
    return char and char:FindFirstChild("HumanoidRootPart")
end

local function blinkTo(pos)
    local root = hrp()
    if not root then return nil end
    local back = root.CFrame
    root.CFrame = CFrame.new(pos + Vector3.new(0, 3, 0))
    return back
end
RR.blinkTo = blinkTo

-- ============================================================================
-- prompt overrides (instant interaction)
-- ============================================================================
local prompts = {}

local function addPrompt(p)
    if p:IsA("ProximityPrompt") then prompts[#prompts + 1] = p end
end

local function scanPrompts()
    prompts = {}
    local seen = {}
    local function add(p)
        if p and p:IsA("ProximityPrompt") and not seen[p] then
            seen[p] = true
            prompts[#prompts + 1] = p
        end
    end
    for _, d in ipairs(workspace:GetDescendants()) do add(d) end
    for _, tag in ipairs({ "RRLootNode", "RRPickup" }) do
        for _, node in ipairs(CS:GetTagged(tag)) do
            for _, d in ipairs(node:GetDescendants()) do add(d) end
        end
    end
    RR.prompts = prompts
end
scanPrompts()
workspace.DescendantAdded:Connect(addPrompt)

local function promptPos(p)
    local parent = p.Parent
    if not parent then return nil end
    if parent:IsA("Attachment") then return parent.WorldPosition end
    if parent:IsA("BasePart") then return parent.Position end
    if parent:IsA("Model") then return parent:GetPivot().Position end
    return nil
end

local function applyPrompts()
    local dist = cfg.loot.promptdist
    for i = #prompts, 1, -1 do
        local p = prompts[i]
        if not p.Parent then
            table.remove(prompts, i)
        else
            if p.MaxActivationDistance < dist then
                p.MaxActivationDistance = dist
            end
            if p.RequiresLineOfSight then
                p.RequiresLineOfSight = false
            end
            if p.HoldDuration > 0 then
                p.HoldDuration = 0
            end
        end
    end
end

local function triggerPrompt(p)
    pcall(function()
        p:InputHoldBegin()
        task.wait(0.05)
        p:InputHoldEnd()
    end)
end

-- ============================================================================
-- loot
-- ============================================================================
local lootCooldown = {}

local function lootNodes()
    local out = {}
    for _, v in ipairs(CS:GetTagged("RRLootNode")) do out[#out + 1] = v end
    for _, v in ipairs(CS:GetTagged("RRPickup")) do out[#out + 1] = v end
    return out
end

local function nodePos(node)
    if node:IsA("BasePart") then return node.Position end
    local ok, pivot = pcall(function() return node:GetPivot().Position end)
    if ok and pivot then return pivot end
    local part = node:FindFirstChildWhichIsA("BasePart", true)
    return part and part.Position
end

-- the game's own container prompt sits under <node>.RRLootPromptAt.RRLootPrompt
local function nodePrompt(node)
    local at = node:FindFirstChild("RRLootPromptAt")
    if at then
        local p = at:FindFirstChild("RRLootPrompt")
        if p and p:IsA("ProximityPrompt") then return p end
    end
    for _, d in ipairs(node:GetDescendants()) do
        if d:IsA("ProximityPrompt") and (d.Name == "RRLootPrompt" or d.Name == "RRPickupPrompt") then
            return d
        end
    end
    return nil
end

local function takeNode(node)
    local prompt = nodePrompt(node)
    if prompt then
        if prompt.HoldDuration > 0 then prompt.HoldDuration = 0 end
        prompt.RequiresLineOfSight = false
        prompt.MaxActivationDistance = math.max(prompt.MaxActivationDistance, cfg.loot.promptdist)
        triggerPrompt(prompt)
        return true
    end
    -- no prompt (pickup already on the floor): ask the inventory to take all
    if Inventory then
        pcall(function()
            Inventory:FireServer("flow", node, true)
            Inventory:FireServer("takeall", node)
            Inventory:FireServer("flow", node, false)
        end)
        return true
    end
    return false
end

local function autoLootStep()
    local root = hrp()
    if not root then return end
    local now = os.clock()
    local taken = 0
    for _, node in ipairs(lootNodes()) do
        -- -inf, not 0: os.clock() starts near zero, so a plain 0 default would
        -- block every node for the first 3 s of the session.
        if node.Parent and now - (lootCooldown[node] or -math.huge) > 3 then
            local pos = nodePos(node)
            if pos and (pos - root.Position).Magnitude <= cfg.loot.range then
                lootCooldown[node] = now
                if cfg.loot.blink then
                    local back = blinkTo(pos)
                    task.wait(0.08)
                    if takeNode(node) then taken = taken + 1 end
                    task.wait(0.08)
                    if back then
                        local r = hrp()
                        if r then r.CFrame = back end
                    end
                else
                    if takeNode(node) then taken = taken + 1 end
                end
            end
        end
    end
    return taken
end
RR.takeNow = autoLootStep
RR.lootNodes = lootNodes
RR.nodePos = nodePos
RR.nodePrompt = nodePrompt
RR.prompts = prompts

-- ============================================================================
-- arrest
-- ============================================================================
local function arrestNearest()
    local root = hrp()
    if not root then return end
    local best, bestDist = nil, math.huge
    for _, plr in ipairs(Players:GetPlayers()) do
        if plr ~= LP and not sameParty(plr) then
            local char, _, hrp2 = aliveChar(plr)
            if char and roleOf(plr) == "Criminal" then
                local d = (hrp2.Position - root.Position).Magnitude
                if d < bestDist then best, bestDist = char, d end
            end
        end
    end
    if not best then
        notify("arrest", "no criminal in range")
        return
    end
    local prompt
    for _, d in ipairs(best:GetDescendants()) do
        if d:IsA("ProximityPrompt") and (d.Name == "RRArrest" or d.Name == "RRImprison") then
            prompt = d
            break
        end
    end
    if not prompt then
        notify("arrest", "target has no arrest prompt")
        return
    end
    local pos = promptPos(prompt) or best:GetPivot().Position
    local back = blinkTo(pos)
    task.wait(0.1)
    triggerPrompt(prompt)
    task.wait(0.15)
    if back then
        local r = hrp()
        if r then r.CFrame = back end
    end
    notify("arrest", ("triggered on %s"):format(best.Name))
end
RR.arrestNearest = arrestNearest

-- ============================================================================
-- proximity alerts
-- ============================================================================
-- fires a notification once per player on approach, then again only after they
-- leave and come back (or after the re-arm timer). no remote calls, purely local
-- distance math, so the guard has nothing to see.
local proxSeen = {}

local function proximityStep()
    if not cfg.alerts.enabled then return 0 end
    local root = hrp()
    if not root then return 0 end

    local myPos = root.Position
    local hits = 0
    local now = os.clock()

    for _, plr in ipairs(Players:GetPlayers()) do
        if plr ~= LP then
            local char, _, theirRoot = aliveChar(plr)
            if char then
                local dist = (theirRoot.Position - myPos).Magnitude
                local skip = cfg.alerts.party and sameParty(plr)
                if not skip and dist <= cfg.alerts.range then
                    if not proxSeen[plr] then
                        proxSeen[plr] = now
                        hits = hits + 1
                        local role = roleOf(plr) or "?"
                        notify(
                            "player nearby",
                            ("%s (%s) - %dm"):format(plr.Name, role, math.floor(dist))
                        )
                    end
                else
                    proxSeen[plr] = nil
                end
            else
                proxSeen[plr] = nil
            end
        end
    end

    -- no pruning needed: a rejoin hands back a new Player object, so a stale key
    -- simply never matches again.
    return hits
end
RR.proximityStep = proximityStep

-- ============================================================================
-- ESP (Drawing API)
-- ============================================================================
local DRAW = (typeof(Drawing) == "table") and Drawing or nil
local FONTS = DRAW and DRAW.Fonts or nil

local function dnew(class)
    if not DRAW then return nil end
    local ok, obj = pcall(function() return DRAW.new(class) end)
    return ok and obj or nil
end

local esp = { objs = {}, nextCheck = {} }

-- role decides the hue, line of sight only dims it: red = criminal,
-- blue = police, white = civilian. behind a wall = same colour, 40% as bright.
local ROLE_COLORS = {
    Criminal = Color3.fromRGB(255, 60, 60),
    Police = Color3.fromRGB(70, 150, 255),
    Civilian = Color3.fromRGB(255, 255, 255),
}

-- role decides the hue; visibility decides opacity + thickness. returns the
-- colour and the Drawing alpha to use: solid and thick when in the open, faint
-- and thin behind a wall. dimming the rgb alone was unreadable at a glance.
local HIDDEN_ALPHA = 0.55
local function espColors(plr, vis)
    local c = ROLE_COLORS[roleOf(plr)] or Color3.fromRGB(255, 255, 255)
    return c, (vis and 0 or HIDDEN_ALPHA)
end
RR.espColors = espColors

local function makeESP()
    local o = {}
    o.box = dnew("Square")
    o.box.Thickness = 1
    o.box.Filled = false
    o.box.Transparency = 1
    o.box.Color = Color3.new(1, 1, 1)
    o.box.Visible = false

    o.healthBg = dnew("Square")
    o.healthBg.Thickness = 1
    o.healthBg.Filled = false
    o.healthBg.Transparency = 1
    o.healthBg.Color = Color3.new(0, 0, 0)
    o.healthBg.Visible = false

    o.health = dnew("Square")
    o.health.Thickness = 0
    o.health.Filled = true
    o.health.Transparency = 1
    o.health.Color = Color3.fromRGB(60, 255, 120)
    o.health.Visible = false

    o.name = dnew("Text")
    o.name.Center = true
    o.name.Outline = true
    o.name.Size = 14
    o.name.Color = Color3.new(1, 1, 1)
    o.name.Visible = false
    if FONTS then o.name.Font = FONTS.UI or FONTS.Plex or 2 end

    o.info = dnew("Text")
    o.info.Center = true
    o.info.Outline = true
    o.info.Size = 13
    o.info.Color = Color3.new(1, 1, 1)
    o.info.Visible = false
    if FONTS then o.info.Font = FONTS.UI or FONTS.Plex or 2 end

    o.tracer = dnew("Line")
    o.tracer.Thickness = 1
    o.tracer.Transparency = 1
    o.tracer.Color = Color3.new(1, 1, 1)
    o.tracer.Visible = false

    o.bones = {}
    for i = 1, 20 do
        local l = dnew("Line")
        l.Thickness = 1
        l.Transparency = 1
        l.Color = Color3.new(1, 1, 1)
        l.Visible = false
        o.bones[i] = l
    end

    o.highlight = nil
    return o
end

local SKELETON = {
    { "Head", "UpperTorso" },
    { "UpperTorso", "LowerTorso" },
    { "UpperTorso", "LeftUpperArm" },
    { "LeftUpperArm", "LeftLowerArm" },
    { "LeftLowerArm", "LeftHand" },
    { "UpperTorso", "RightUpperArm" },
    { "RightUpperArm", "RightLowerArm" },
    { "RightLowerArm", "RightHand" },
    { "LowerTorso", "LeftUpperLeg" },
    { "LeftUpperLeg", "LeftLowerLeg" },
    { "LeftLowerLeg", "LeftFoot" },
    { "LowerTorso", "RightUpperLeg" },
    { "RightUpperLeg", "RightLowerLeg" },
    { "RightLowerLeg", "RightFoot" },
}

local function hideESP(o)
    for _, k in ipairs({ "box", "healthBg", "health", "name", "info", "tracer" }) do
        if o[k] then o[k].Visible = false end
    end
    for _, l in ipairs(o.bones) do l.Visible = false end
    if o.highlight then
        pcall(function() o.highlight:Destroy() end)
        o.highlight = nil
    end
end

local function destroyESP(o)
    hideESP(o)
    for _, k in ipairs({ "box", "healthBg", "health", "name", "info", "tracer" }) do
        if o[k] then pcall(function() o[k]:Remove() end) end
    end
    for _, l in ipairs(o.bones) do pcall(function() l:Remove() end) end
end

local function updatePlayerESP(plr, o, cam)
    local char, hum, root = aliveChar(plr)
    if not char then
        hideESP(o)
        return
    end

    local head = char:FindFirstChild("Head")
    if not head then
        hideESP(o)
        return
    end

    local camPos = cam.CFrame.Position
    local dist = (root.Position - camPos).Magnitude
    if dist > cfg.esp.maxdist then
        hideESP(o)
        return
    end

    local topPos = head.Position + Vector3.new(0, 0.6, 0)
    local botPos = root.Position - Vector3.new(0, 2.6, 0)

    local top, onTop = cam:WorldToViewportPoint(topPos)
    local bot, onBot = cam:WorldToViewportPoint(botPos)
    if not (onTop or onBot) then
        hideESP(o)
        return
    end

    local height = math.abs(bot.Y - top.Y)
    if height < 4 then height = 4 end
    local width = height * 0.45
    local x = top.X - width / 2
    local y = top.Y

    local now = os.clock()
    local vis
    if cfg.esp.wallcheck then
        local nextAt = esp.nextCheck[plr] or 0
        if now >= nextAt then
            esp.nextCheck[plr] = now + 0.15
            o.visible = visibleFromCamera(head)
        end
        vis = o.visible ~= false
    else
        vis = true
    end

    local color, alpha = espColors(plr, vis)

    if cfg.esp.box then
        o.box.Visible = true
        o.box.Position = Vector2.new(x, y)
        o.box.Size = Vector2.new(width, height)
        o.box.Color = color
        o.box.Transparency = alpha
        o.box.Thickness = vis and 2 or 1
    else
        o.box.Visible = false
    end

    if cfg.esp.health then
        local hp = math.clamp(hum.Health / math.max(1, hum.MaxHealth), 0, 1)
        local barW = 3
        local barX = x - barW - 3
        o.healthBg.Visible = true
        o.healthBg.Position = Vector2.new(barX, y)
        o.healthBg.Size = Vector2.new(barW, height)
        o.healthBg.Color = Color3.new(0, 0, 0)
        o.healthBg.Transparency = alpha
        o.health.Visible = true
        o.health.Position = Vector2.new(barX, y + height * (1 - hp))
        o.health.Size = Vector2.new(barW, height * hp)
        o.health.Transparency = alpha
        o.health.Color = Color3.fromRGB(
            math.floor(255 * (1 - hp)),
            math.floor(255 * hp),
            60
        )
    else
        o.healthBg.Visible = false
        o.health.Visible = false
    end

    if cfg.esp.name then
        o.name.Visible = true
        o.name.Text = plr.Name
        o.name.Position = Vector2.new(x + width / 2, y - 16)
        o.name.Color = color
        o.name.Size = vis and 14 or 13
        o.name.Transparency = alpha
    else
        o.name.Visible = false
    end

    if cfg.esp.distance or cfg.esp.role or cfg.esp.weapon then
        local bits = {}
        if cfg.esp.role then
            local r = roleOf(plr)
            if r then bits[#bits + 1] = r end
        end
        if cfg.esp.weapon then
            local w = char:GetAttribute("Weapon")
            if w and w ~= "" then bits[#bits + 1] = tostring(w) end
        end
        if cfg.esp.distance then bits[#bits + 1] = ("%dm"):format(math.floor(dist)) end
        o.info.Visible = true
        o.info.Text = table.concat(bits, " | ")
        o.info.Position = Vector2.new(x + width / 2, y + height + 4)
        o.info.Color = color
        o.info.Transparency = alpha
    else
        o.info.Visible = false
    end

    if cfg.esp.tracer then
        local screen = cam.ViewportSize
        o.tracer.Visible = true
        o.tracer.From = Vector2.new(screen.X / 2, screen.Y)
        o.tracer.To = Vector2.new(x + width / 2, y + height)
        o.tracer.Color = color
        o.tracer.Transparency = alpha
        o.tracer.Thickness = vis and 2 or 1
    else
        o.tracer.Visible = false
    end

    if cfg.esp.skeleton then
        local idx = 0
        for _, pair in ipairs(SKELETON) do
            local a = char:FindFirstChild(pair[1])
            local b = char:FindFirstChild(pair[2])
            if a and b then
                local pa, oa = cam:WorldToViewportPoint(a.Position)
                local pb, ob = cam:WorldToViewportPoint(b.Position)
                if oa and ob then
                    idx = idx + 1
                    local line = o.bones[idx]
                    if line then
                        line.Visible = true
                        line.From = Vector2.new(pa.X, pa.Y)
                        line.To = Vector2.new(pb.X, pb.Y)
                        line.Color = color
                        line.Transparency = alpha
                        line.Thickness = vis and 2 or 1
                    end
                end
            end
        end
        for i = idx + 1, #o.bones do o.bones[i].Visible = false end
    else
        for _, l in ipairs(o.bones) do l.Visible = false end
    end

    if cfg.esp.chams then
        if not o.highlight or o.highlight.Parent ~= char then
            if o.highlight then pcall(function() o.highlight:Destroy() end) end
            local h = Instance.new("Highlight")
            h.Name = "RRChams"
            h.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
            h.FillColor = color
            h.FillTransparency = math.max(alpha, 0.35)
            h.OutlineColor = color
            h.OutlineTransparency = alpha
            h.Parent = char
            o.highlight = h
        else
            o.highlight.FillColor = color
            o.highlight.FillTransparency = math.max(alpha, 0.35)
            o.highlight.OutlineColor = color
            o.highlight.OutlineTransparency = alpha
        end
    elseif o.highlight then
        pcall(function() o.highlight:Destroy() end)
        o.highlight = nil
    end
end

local function updateESP()
    if not DRAW then return end
    local cam = workspace.CurrentCamera
    if not cam then return end

    if not cfg.esp.enabled then
        for _, o in pairs(esp.objs) do hideESP(o) end
        return
    end

    espFrame = espFrame + 1

    for _, plr in ipairs(Players:GetPlayers()) do
        if plr ~= LP then
            local o = esp.objs[plr]
            if not o then
                o = makeESP()
                esp.objs[plr] = o
            end
            updatePlayerESP(plr, o, cam)
        end
    end
end

Players.PlayerRemoving:Connect(function(plr)
    local o = esp.objs[plr]
    if o then
        destroyESP(o)
        esp.objs[plr] = nil
    end
    esp.nextCheck[plr] = nil
end)

-- ============================================================================
-- hitbox expander
-- ============================================================================
-- grows the local copy of every other player's parts. the client's own shot
-- raycast (GunFeel.castPellet) runs against these replicas, so a bigger target
-- is easier to hit; the server still sees the original sizes.
local hitboxOrig = {}

local function shrinkAll()
    for part, size in pairs(hitboxOrig) do
        if part.Parent then pcall(function() part.Size = size end) end
    end
    hitboxOrig = {}
end
RR.shrinkHitboxes = shrinkAll

local function growHitboxes()
    local scale = cfg.hitbox.scale
    for _, plr in ipairs(Players:GetPlayers()) do
        if plr ~= LP then
            local char = plr.Character
            if char then
                for _, d in ipairs(char:GetDescendants()) do
                    if d:IsA("BasePart") and not hitboxOrig[d] then
                        hitboxOrig[d] = d.Size
                        pcall(function()
                            d.Size = d.Size * scale
                        end)
                    end
                end
            end
        end
    end
end
RR.growHitboxes = growHitboxes

local function applyHitbox()
    if not cfg.hitbox.enabled then
        if next(hitboxOrig) then shrinkAll() end
        return
    end
    growHitboxes()
end

-- ============================================================================
-- misc
-- ============================================================================
local origLighting = nil

local function setFullbright(on)
    if on then
        if not origLighting then
            origLighting = {
                Ambient = Lighting.Ambient,
                OutdoorAmbient = Lighting.OutdoorAmbient,
                Brightness = Lighting.Brightness,
                ClockTime = Lighting.ClockTime,
                FogEnd = Lighting.FogEnd,
            }
        end
        Lighting.Ambient = Color3.new(1, 1, 1)
        Lighting.OutdoorAmbient = Color3.new(1, 1, 1)
        Lighting.Brightness = 2
        Lighting.ClockTime = 14
        Lighting.FogEnd = 100000
    elseif origLighting then
        Lighting.Ambient = origLighting.Ambient
        Lighting.OutdoorAmbient = origLighting.OutdoorAmbient
        Lighting.Brightness = origLighting.Brightness
        Lighting.ClockTime = origLighting.ClockTime
        Lighting.FogEnd = origLighting.FogEnd
        origLighting = nil
    end
end

local function applyMovement()
    local char = LP.Character
    local hum = char and char:FindFirstChildOfClass("Humanoid")
    if not hum then return end
    if cfg.misc.applyspeed then
        hum.WalkSpeed = cfg.misc.walkspeed
        hum.UseJumpPower = true
        hum.JumpPower = cfg.misc.jump
    end
end

-- ============================================================================
-- UI (Rayfield Gen2)
-- ============================================================================
local Rayfield
local okRay = pcall(function()
    Rayfield = loadstring(game:HttpGet("https://sirius.menu/gen2"))()
end)

if not okRay or not Rayfield then
    notify("ROBRUSH", "Rayfield failed to load - running headless")
end

local function buildUI()
    if not Rayfield then return end

    local window = Rayfield:CreateWindow({
        name = "ROB RUSH",
        subtitle = "hub",
        sidebarLayout = true,
        theme = "cobalt",
        configuration = { autoSave = true, autoLoad = true, fileName = "RobRushHub" },
    })
    RR.window = window

    -- ------------------------------------------------------------------ aim
    local aimTab = window:CreateTab({ name = "Aim" })

    aimTab:CreateSection({ name = "Silent aim" })

    aimTab:CreateToggle({
        name = "Enable silent aim",
        description = "Rewrites the target inside the shoot packet. No camera movement.",
        flag = "aim_silent",
        value = cfg.aim.silent,
        callback = function(v)
            cfg.aim.silent = v
            installHook()
        end,
    })

    aimTab:CreateDropdown({
        name = "Target bone",
        options = { "Head", "Torso", "Legs", "Random" },
        value = cfg.aim.part,
        flag = "aim_part",
        callback = function(v)
            cfg.aim.part = (type(v) == "table") and v[1] or v
        end,
    })

    aimTab:CreateSlider({
        name = "FOV",
        description = "360 = full circle, no angle limit.",
        range = { 1, 360 },
        increment = 1,
        value = cfg.aim.fov,
        suffix = "deg",
        flag = "aim_fov",
        callback = function(v) cfg.aim.fov = v end,
    })

    aimTab:CreateToggle({
        name = "Auto shoot",
        description = "Sends the shot packet itself when a target is visible. Your mouse is never touched.",
        flag = "aim_autoshoot",
        value = cfg.aim.autoshoot,
        callback = function(v) cfg.aim.autoshoot = v end,
    })

    aimTab:CreateSlider({
        name = "Auto shoot rate",
        range = { 1, 30 },
        increment = 1,
        value = cfg.aim.rate,
        suffix = "/s",
        flag = "aim_rate",
        callback = function(v) cfg.aim.rate = v end,
    })

    aimTab:CreateToggle({
        name = "Wallbang",
        description = "Shots pass through walls. Rewrites the hit to the player even when the ray dies on geometry.",
        flag = "aim_wallbang",
        value = cfg.aim.wallbang,
        callback = function(v)
            cfg.aim.wallbang = v
            installHook()
        end,
    })

    aimTab:CreateToggle({
        name = "Vehicles",
        description = "Aim at players sitting in cars. Rebuilds the car hit payload so the shot resolves against the passenger, not the hull.",
        flag = "aim_vehicles",
        value = cfg.aim.vehicles,
        callback = function(v)
            cfg.aim.vehicles = v
            installHook()
        end,
    })

    aimTab:CreateToggle({
        name = "Party check",
        description = "Skip your party, not your team. Criminals still shoot criminals; cops skip cops.",
        flag = "aim_party",
        value = cfg.aim.teamcheck,
        callback = function(v) cfg.aim.teamcheck = v end,
    })

    aimTab:CreateToggle({
        name = "Skip fellow cops",
        description = "When you are Police, never lock onto another Police.",
        flag = "aim_police",
        value = cfg.aim.policecheck,
        callback = function(v) cfg.aim.policecheck = v end,
    })

    aimTab:CreateDropdown({
        name = "Target priority",
        options = { "Crosshair", "Nearest" },
        value = cfg.aim.mode,
        flag = "aim_mode",
        callback = function(v)
            cfg.aim.mode = (type(v) == "table") and v[1] or v
        end,
    })

    aimTab:CreateButton({
        name = "Test shot",
        description = "One silent shot at the current target. No mouse involved.",
        callback = function()
            local part = scanTarget()
            if part and shootDirect(part) then
                notify("aim", "shot sent at " .. aim.target.Name)
            else
                notify("aim", "no target")
            end
        end,
    })

    -- -------------------------------------------------------------- visuals
    local visTab = window:CreateTab({ name = "Visuals" })

    visTab:CreateSection({ name = "Player ESP" })

    visTab:CreateToggle({
        name = "Enable ESP",
        flag = "esp_enabled",
        value = cfg.esp.enabled,
        callback = function(v) cfg.esp.enabled = v end,
    })

    visTab:CreateToggle({
        name = "Box",
        flag = "esp_box",
        value = cfg.esp.box,
        callback = function(v) cfg.esp.box = v end,
    })

    visTab:CreateToggle({
        name = "Name",
        flag = "esp_name",
        value = cfg.esp.name,
        callback = function(v) cfg.esp.name = v end,
    })

    visTab:CreateToggle({
        name = "Health bar",
        flag = "esp_health",
        value = cfg.esp.health,
        callback = function(v) cfg.esp.health = v end,
    })

    visTab:CreateToggle({
        name = "Distance",
        flag = "esp_dist",
        value = cfg.esp.distance,
        callback = function(v) cfg.esp.distance = v end,
    })

    visTab:CreateToggle({
        name = "Role",
        flag = "esp_role",
        value = cfg.esp.role,
        callback = function(v) cfg.esp.role = v end,
    })

    visTab:CreateToggle({
        name = "Weapon",
        flag = "esp_weapon",
        value = cfg.esp.weapon,
        callback = function(v) cfg.esp.weapon = v end,
    })

    visTab:CreateToggle({
        name = "Tracer",
        flag = "esp_tracer",
        value = cfg.esp.tracer,
        callback = function(v) cfg.esp.tracer = v end,
    })

    visTab:CreateToggle({
        name = "Skeleton",
        flag = "esp_skel",
        value = cfg.esp.skeleton,
        callback = function(v) cfg.esp.skeleton = v end,
    })

    visTab:CreateToggle({
        name = "Chams",
        flag = "esp_chams",
        value = cfg.esp.chams,
        callback = function(v) cfg.esp.chams = v end,
    })

    visTab:CreateToggle({
        name = "Wall check",
        description = "White = behind a wall, green = clear line of sight.",
        flag = "esp_wall",
        value = cfg.esp.wallcheck,
        callback = function(v) cfg.esp.wallcheck = v end,
    })

    visTab:CreateSlider({
        name = "Max distance",
        range = { 50, 3000 },
        increment = 50,
        value = cfg.esp.maxdist,
        suffix = "m",
        flag = "esp_maxdist",
        callback = function(v) cfg.esp.maxdist = v end,
    })

    visTab:CreateSlider({
        name = "ESP refresh",
        range = { 10, 60 },
        increment = 5,
        value = cfg.esp.rate,
        suffix = "hz",
        flag = "esp_rate",
        callback = function(v) cfg.esp.rate = v end,
    })

    visTab:CreateSection({ name = "World" })

    visTab:CreateToggle({
        name = "Fullbright",
        flag = "misc_fullbright",
        value = cfg.misc.fullbright,
        callback = function(v)
            cfg.misc.fullbright = v
            setFullbright(v)
        end,
    })

    visTab:CreateSection({ name = "Proximity alerts" })

    visTab:CreateToggle({
        name = "Alert when someone is near",
        description = "Notification with name, role and distance the moment a player enters range.",
        flag = "alert_enabled",
        value = cfg.alerts.enabled,
        callback = function(v)
            cfg.alerts.enabled = v
            if not v then
                for k in pairs(proxSeen) do proxSeen[k] = nil end
            end
        end,
    })

    visTab:CreateSlider({
        name = "Alert range",
        range = { 10, 300 },
        increment = 5,
        value = cfg.alerts.range,
        suffix = "m",
        flag = "alert_range",
        callback = function(v) cfg.alerts.range = v end,
    })

    visTab:CreateToggle({
        name = "Ignore party",
        flag = "alert_party",
        value = cfg.alerts.party,
        callback = function(v) cfg.alerts.party = v end,
    })

    -- --------------------------------------------------------------- combat
    local combatTab = window:CreateTab({ name = "Combat" })

    combatTab:CreateSection({ name = "Damage" })

    combatTab:CreateSlider({
        name = "Damage multiplier",
        description = "The packet carries no damage value - the server computes it. This divides the weapon's fire cooldown and sends the shot that many times, so it multiplies packets per second. 1x = off.",
        range = { 1, 10 },
        increment = 1,
        value = cfg.rapid.count,
        suffix = "x",
        flag = "rapid_count",
        callback = function(v)
            cfg.rapid.count = v
            cfg.rapid.enabled = v > 1
            applyRapid()
            installHook()
        end,
    })

    combatTab:CreateSlider({
        name = "Delay between",
        description = "0 ms sends the whole burst in the same frame, which is the strongest and the most obvious.",
        range = { 0, 200 },
        increment = 5,
        value = math.floor(cfg.rapid.delay * 1000),
        suffix = "ms",
        flag = "rapid_delay",
        callback = function(v) cfg.rapid.delay = v / 1000 end,
    })

    combatTab:CreateSection({ name = "Hitbox expander" })

    combatTab:CreateToggle({
        name = "Enable hitbox expander",
        description = "Scales other players' parts up on your client. Easier to hit, including with silent aim.",
        flag = "hitbox_on",
        value = cfg.hitbox.enabled,
        callback = function(v)
            cfg.hitbox.enabled = v
            applyHitbox()
        end,
    })

    combatTab:CreateSlider({
        name = "Hitbox scale",
        range = { 1, 10 },
        increment = 0.5,
        value = cfg.hitbox.scale,
        suffix = "x",
        flag = "hitbox_scale",
        callback = function(v)
            cfg.hitbox.scale = v
            if cfg.hitbox.enabled then
                shrinkAll()
                growHitboxes()
            end
        end,
    })

    combatTab:CreateSection({ name = "Accuracy" })

    combatTab:CreateToggle({
        name = "No spread",
        description = "Bullets fly exactly where you aim. Removes the random cone, keeps the pellet pattern.",
        flag = "acc_nospread",
        value = cfg.accuracy.nospread,
        callback = function(v)
            cfg.accuracy.nospread = v
            applyAccuracy()
        end,
    })

    combatTab:CreateToggle({
        name = "No recoil",
        description = "Camera kick, fov punch, roll and crosshair jump are all zeroed.",
        flag = "acc_norecoil",
        value = cfg.accuracy.norecoil,
        callback = function(v)
            cfg.accuracy.norecoil = v
            applyAccuracy()
        end,
    })

    combatTab:CreateSection({ name = "Reload" })

    combatTab:CreateToggle({
        name = "Auto reload",
        description = "Sends the reload as soon as the equipped mag hits the threshold.",
        flag = "reload_auto",
        value = cfg.reload.auto,
        callback = function(v) cfg.reload.auto = v end,
    })

    combatTab:CreateSlider({
        name = "Auto reload at",
        range = { 0, 20 },
        increment = 1,
        value = cfg.reload.threshold,
        suffix = " rounds",
        flag = "reload_threshold",
        callback = function(v) cfg.reload.threshold = v end,
    })

    combatTab:CreateToggle({
        name = "Instant reload",
        description = "Reload finishes immediately. Sets reloadTime and every shell timing to the smallest safe value; the server still owns the real ammo count.",
        flag = "reload_instant",
        value = cfg.reload.instant,
        callback = function(v)
            cfg.reload.instant = v
            if v then
                cfg.reload.fast = false
                cfg.reload.speed = 1
            end
            applyReload()
        end,
    })

    combatTab:CreateToggle({
        name = "Fast reload",
        description = "Divides every weapon's reloadTime and shell timings by the multiplier below. Ignored while Instant reload is on.",
        flag = "reload_fast",
        value = cfg.reload.fast,
        callback = function(v)
            cfg.reload.fast = v
            if v then cfg.reload.instant = false end
            applyReload()
        end,
    })

    combatTab:CreateSlider({
        name = "Reload speed",
        range = { 1, 10 },
        increment = 0.5,
        value = cfg.reload.speed,
        suffix = "x",
        flag = "reload_speed",
        callback = function(v)
            cfg.reload.speed = v
            if cfg.reload.fast then applyReload() end
        end,
    })

    -- ------------------------------------------------------------- anti aim
    combatTab:CreateSection({ name = "Anti aim" })

    combatTab:CreateToggle({
        name = "Anti aim",
        description = "Turns your character every frame without moving it. Their client builds the hit point from your part positions, so the point it aims at keeps changing. Yaw is only rotation - the root position is written back identical, because the guard is a position check.",
        flag = "antiaim_on",
        value = cfg.antiaim.enabled,
        callback = function(v)
            cfg.antiaim.enabled = v
            if not v then antiAimReset() end
        end,
    })

    combatTab:CreateDropdown({
        name = "Anti aim mode",
        options = { "Yaw", "Jitter", "Static" },
        value = cfg.antiaim.axis,
        flag = "antiaim_axis",
        callback = function(v)
            cfg.antiaim.axis = (type(v) == "table") and v[1] or v
            antiAimReset()
        end,
    })

    combatTab:CreateSlider({
        name = "Anti aim speed",
        description = "Degrees per second of body rotation. Only used by Yaw.",
        range = { 1, 180 },
        increment = 1,
        value = cfg.antiaim.speed,
        suffix = "deg/s",
        flag = "antiaim_speed",
        callback = function(v) cfg.antiaim.speed = v end,
    })

    -- ------------------------------------------------------------- vehicle
    combatTab:CreateSection({ name = "Vehicle" })

    combatTab:CreateToggle({
        name = "Vehicle speed",
        description = "Scales the driving physics the game runs on your own client: top speed and acceleration. CarPhysics.step writes chassis Force itself, so this is a local number, not a packet.",
        flag = "vehicle_on",
        value = cfg.vehicle.enabled,
        callback = function(v)
            cfg.vehicle.enabled = v
            applyVehicle()
        end,
    })

    combatTab:CreateSlider({
        name = "Top speed",
        description = "Multiplies p.vTop, the term that fades acceleration out at top speed.",
        range = { 1, 5 },
        increment = 0.5,
        value = cfg.vehicle.speed,
        suffix = "x",
        flag = "vehicle_speed",
        callback = function(v) cfg.vehicle.speed = v end,
    })

    combatTab:CreateSlider({
        name = "Acceleration",
        description = "Multiplies p.a0, the raw acceleration scale.",
        range = { 1, 5 },
        increment = 0.5,
        value = cfg.vehicle.accel,
        suffix = "x",
        flag = "vehicle_accel",
        callback = function(v) cfg.vehicle.accel = v end,
    })

    -- ----------------------------------------------------------------- loot
    local lootTab = window:CreateTab({ name = "Loot" })

    lootTab:CreateSection({ name = "Auto loot" })

    lootTab:CreateToggle({
        name = "Enable auto loot",
        description = "Takes every loot node inside range.",
        flag = "loot_auto",
        value = cfg.loot.auto,
        callback = function(v) cfg.loot.auto = v end,
    })

    lootTab:CreateToggle({
        name = "Blink to node",
        description = "Teleport in, take, teleport back.",
        flag = "loot_blink",
        value = cfg.loot.blink,
        callback = function(v) cfg.loot.blink = v end,
    })

    lootTab:CreateSlider({
        name = "Loot range",
        range = { 10, 500 },
        increment = 10,
        value = cfg.loot.range,
        suffix = "m",
        flag = "loot_range",
        callback = function(v) cfg.loot.range = v end,
    })

    lootTab:CreateSection({ name = "Interaction" })

    lootTab:CreateToggle({
        name = "Instant interaction",
        description = "All prompts become instant, line-of-sight free, long range.",
        flag = "loot_instant",
        value = cfg.loot.instant,
        callback = function(v) cfg.loot.instant = v end,
    })

    lootTab:CreateSlider({
        name = "Prompt distance",
        range = { 10, 500 },
        increment = 10,
        value = cfg.loot.promptdist,
        suffix = "m",
        flag = "loot_promptdist",
        callback = function(v) cfg.loot.promptdist = v end,
    })

    lootTab:CreateButton({
        name = "Take all loot now",
        callback = function()
            autoLootStep()
            notify("loot", "takeall sent to every node in range")
        end,
    })

    lootTab:CreateButton({
        name = "Arrest nearest criminal",
        description = "Blink, trigger the arrest prompt, blink back.",
        callback = function()
            task.spawn(arrestNearest)
        end,
    })

    -- ----------------------------------------------------------------- misc
    local miscTab = window:CreateTab({ name = "Misc" })

    miscTab:CreateSection({ name = "Movement" })

    miscTab:CreateToggle({
        name = "Apply walk speed",
        flag = "misc_applyspeed",
        value = cfg.misc.applyspeed,
        callback = function(v)
            cfg.misc.applyspeed = v
            applyMovement()
        end,
    })

    miscTab:CreateSlider({
        name = "Walk speed",
        range = { 16, 200 },
        increment = 1,
        value = cfg.misc.walkspeed,
        flag = "misc_ws",
        callback = function(v)
            cfg.misc.walkspeed = v
            applyMovement()
        end,
    })

    miscTab:CreateSlider({
        name = "Jump power",
        range = { 50, 300 },
        increment = 5,
        value = cfg.misc.jump,
        flag = "misc_jump",
        callback = function(v)
            cfg.misc.jump = v
            applyMovement()
        end,
    })

    miscTab:CreateSection({ name = "Collision" })

    miscTab:CreateToggle({
        name = "Noclip",
        description = "CanCollide off on your own parts. Local only, so nothing about it reaches the server.",
        flag = "coll_noclip",
        value = cfg.collision.noclip,
        callback = function(v)
            cfg.collision.noclip = v
            collisionStep()
        end,
    })

    miscTab:CreateToggle({
        name = "Noclip car too",
        description = "Also strips collision from the car you are sitting in.",
        flag = "coll_car",
        value = cfg.collision.car,
        callback = function(v) cfg.collision.car = v end,
    })

    miscTab:CreateToggle({
        name = "Ground follow",
        description = "Holds your root at the height of whatever is below you, so noclip still walks on the map.",
        flag = "coll_ground",
        value = cfg.collision.groundfollow,
        callback = function(v) cfg.collision.groundfollow = v end,
    })

    miscTab:CreateSection({ name = "Platform" })

    miscTab:CreateToggle({
        name = "Platform on",
        description = "Spawns an invisible anchored part under you, at the height you turned it on.",
        flag = "plat_on",
        value = cfg.platform.enabled,
        callback = function(v)
            cfg.platform.enabled = v
            if not v then destroyPlatform() end
        end,
    })

    miscTab:CreateToggle({
        name = "Platform follows me",
        description = "Off parks it where you turned the feature on and you walk back off it.",
        flag = "plat_follow",
        value = cfg.platform.follow,
        callback = function(v) cfg.platform.follow = v end,
    })

    miscTab:CreateSection({ name = "Hub" })

    miscTab:CreateButton({
        name = "Unload",
        callback = function()
            if getgenv then getgenv().RR_LOADED = nil end
            if RR.window then pcall(function() RR.window:Unload() end) end
            for _, o in pairs(esp.objs) do destroyESP(o) end
            shrinkAll()
            cfg.accuracy.nospread, cfg.accuracy.norecoil = false, false
            applyAccuracy()
            cfg.reload.fast = false
            cfg.reload.instant = false
            applyReload()
            cfg.rapid.enabled = false
            cfg.rapid.count = 1
            applyRapid()
            cfg.antiaim.enabled = false
            antiAimReset()
            cfg.vehicle.enabled = false
            vehicleReset()
            cfg.collision.noclip, cfg.collision.car, cfg.collision.groundfollow = false, false, false
            releaseCollision()
            cfg.platform.enabled, cfg.platform.follow = false, false
            destroyPlatform()
            cfg.alerts.enabled = false
            for k in pairs(proxSeen) do proxSeen[k] = nil end
            setFullbright(false)
        end,
    })

    window:Notify({
        title = "ROB RUSH",
        content = "Loaded. INSERT toggles the menu.",
        duration = 6,
    })
end

task.spawn(function()
    pcall(buildUI)
end)

-- ============================================================================
-- loops
-- ============================================================================
local espAccum = 0
local shootAccum = 0
local promptAccum = 0
local lootAccum = 0
local hitboxAccum = 0
local alertAccum = 0
local reloadAccum = 0

RunService.RenderStepped:Connect(function(dt)
    -- aim target, cheap: rescan every frame but only when needed
    if cfg.aim.silent or cfg.aim.autoshoot or cfg.aim.wallbang then
        scanTarget()
    end

    -- anti aim must run after the physics step has written the body, hence
    -- RenderStepped and not Heartbeat
    if cfg.antiaim.enabled then
        pcall(antiAimStep, dt)
    end

    -- collision is cheap and every toggle in it needs a per-frame pass: a
    -- respawn hands you fresh parts with CanCollide back on
    if cfg.collision.noclip or cfg.collision.groundfollow or cfg.platform.enabled then
        pcall(collisionStep)
    end

    -- esp
    espAccum = espAccum + dt
    local interval = 1 / math.max(1, cfg.esp.rate)
    if espAccum >= interval then
        espAccum = 0
        pcall(updateESP)
    end

    -- autoshoot
    if cfg.aim.autoshoot then
        shootAccum = shootAccum + dt
        if shootAccum >= 1 / math.max(1, cfg.aim.rate) then
            shootAccum = 0
            -- send the shoot packet directly; no mouse input at all
            if aim.part and aim.part.Parent then
                shootDirect(aim.part)
            end
        end
    end

    -- prompts
    if cfg.loot.instant then
        promptAccum = promptAccum + dt
        if promptAccum >= 0.2 then
            promptAccum = 0
            pcall(applyPrompts)
        end
    end

    -- loot
    if cfg.loot.auto then
        lootAccum = lootAccum + dt
        if lootAccum >= 1 then
            lootAccum = 0
            task.spawn(function() pcall(autoLootStep) end)
        end
    end

    -- hitbox: re-grow on a slow tick so respawned characters are covered too
    if cfg.hitbox.enabled then
        hitboxAccum = hitboxAccum + dt
        if hitboxAccum >= 0.5 then
            hitboxAccum = 0
            pcall(growHitboxes)
        end
    end

    -- proximity alerts, 4x a second is plenty for a walk-in trigger
    if cfg.alerts.enabled then
        alertAccum = alertAccum + dt
        if alertAccum >= 0.25 then
            alertAccum = 0
            pcall(proximityStep)
        end
    end

    -- auto reload: check 10x a second, the remote has its own cooldown guard
    if cfg.reload.auto then
        reloadAccum = reloadAccum + dt
        if reloadAccum >= 0.1 then
            reloadAccum = 0
            pcall(autoReloadStep)
        end
    end
end)

LP.CharacterAdded:Connect(function()
    task.wait(0.5)
    applyMovement()
end)

installHook()
