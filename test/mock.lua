-- Minimal Roblox mock: enough to execute the hub without an executor.
-- No Drawing, no Rayfield (HttpGet returns nil), so this exercises the
-- headless path: config defaults, helpers, loot scan, arrest scan, loops.
local log = {}
local function say(...) log[#log + 1] = table.concat({ ... }, " ") end

-- forward: CFrame helpers are defined far below, but inst() needs to sync
-- Position <-> CFrame the way a real BasePart does before they exist
local _mkcf

local function inst(class, name)
    local o = { ClassName = class, Name = name or class, _children = {}, _attrs = {}, CanCollide = true }
    function o:IsA(c)
        if c == "BasePart" then return self.ClassName == "Part" or self.ClassName == "BasePart" end
        return self.ClassName == c or c == "Instance"
    end
    function o:FindFirstChild(n, rec)
        for _, ch in ipairs(self._children) do if ch.Name == n then return ch end end
        if rec then
            for _, ch in ipairs(self._children) do
                local f = ch:FindFirstChild(n, true)
                if f then return f end
            end
        end
        return nil
    end
    function o:WaitForChild(n)
        return self:FindFirstChild(n)
    end
    function o:FindFirstChildWhichIsA(c) return nil end
    function o:FindFirstChildOfClass(c)
        for _, ch in ipairs(self._children) do if ch.ClassName == c then return ch end end
    end
    function o:GetChildren() return self._children end
    function o:GetDescendants()
        local out = {}
        local function walk(n)
            for _, ch in ipairs(n._children) do out[#out + 1] = ch; walk(ch) end
        end
        walk(self)
        return out
    end
    function o:GetAttribute(k) return self._attrs[k] end
    function o:SetAttribute(k, v) self._attrs[k] = v end
    function o:GetPivot() return { Position = self.Position or Vector3.new(0, 0, 0) } end
    function o:GetAttributeChangedSignal() return { Connect = function() end } end
    function o:FindFirstAncestorWhichIsA() return nil end
    function o:IsDescendantOf() return true end
    function o:Destroy() end
    o._children = {}
    function o:Add(ch) self._children[#self._children + 1] = ch; ch.Parent = self; return ch end
    -- a real BasePart keeps Position and CFrame as two views of the same
    -- transform. the hub writes Position and reads CFrame (and the platform
    -- reads its own CFrame back), so the mock has to do the same.
    if class == "Part" or class == "BasePart" or class == "MeshPart" then
        setmetatable(o, {
            __index = function(t, k)
                local cf = rawget(t, "_cf")
                if k == "CFrame" then return cf end
                if k == "Position" then return cf and cf.Position or nil end
            end,
            __newindex = function(t, k, v)
                if k == "CFrame" then rawset(t, "_cf", v)
                elseif k == "Position" then
                    local cf = rawget(t, "_cf")
                    rawset(t, "_cf", _mkcf(v, cf and cf.Yaw or 0))
                else rawset(t, k, v) end
            end,
        })
    end
    return o
end

-- the hub creates the platform itself, so Instance.new has to exist here
Instance = {
    new = function(class)
        local o = inst(class, class)
        o.CFrame = CFrame.new(Vector3.new(0, 0, 0))
        o.Size = Vector3.new(1, 1, 1)
        o.AssemblyLinearVelocity = Vector3.new(0, 0, 0)
        return o
    end,
}

-- vector
local function vec(x, y, z)
    local v = { X = x or 0, Y = y or 0, Z = z or 0 }
    local mt = {}
    mt.__index = mt
    mt.__add = function(a, b) return vec(a.X + b.X, a.Y + b.Y, a.Z + b.Z) end
    mt.__sub = function(a, b) return vec(a.X - b.X, a.Y - b.Y, a.Z - b.Z) end
    mt.__mul = function(a, b)
        if type(b) == "number" then return vec(a.X * b, a.Y * b, a.Z * b) end
        return vec(a.X * b.X, a.Y * b.Y, a.Z * b.Z)
    end
    mt.__unm = function(a) return vec(-a.X, -a.Y, -a.Z) end
    mt.Magnitude = nil
    mt.__index = function(t, k)
        if k == "Magnitude" then return math.sqrt(t.X ^ 2 + t.Y ^ 2 + t.Z ^ 2) end
        if k == "Unit" then
            local m = math.sqrt(t.X ^ 2 + t.Y ^ 2 + t.Z ^ 2)
            if m == 0 then return vec(0, 0, 0) end
            return vec(t.X / m, t.Y / m, t.Z / m)
        end
        if k == "Dot" then
            return function(self2, o) return self2.X * o.X + self2.Y * o.Y + self2.Z * o.Z end
        end
        return mt[k]
    end
    return setmetatable(v, mt)
end
Vector3 = { new = function(x, y, z) return vec(x, y, z) end }
local function v2(x, y)
    local v = { X = x or 0, Y = y or 0 }
    return setmetatable(v, { __index = { Magnitude = function(t) return math.sqrt(t.X ^ 2 + t.Y ^ 2) end } })
end
Vector2 = { new = function(x, y) return v2(x, y) end }
-- cframe: translation + yaw, enough for the anti-aim and car-tuple code paths
local function mkcf(pos, yaw)
    local cf = { Position = pos, Yaw = yaw or 0, LookVector = Vector3.new(0, 0, -1) }
    -- identity-ish transforms: the tests only assert the payload is built and
    -- shaped like the game's tuple
    cf.PointToObjectSpace = function(self, v) return v - self.Position end
    cf.VectorToObjectSpace = function(self, v) return v end
    return setmetatable(cf, {
        __add = function(a, b)
            if b.Position then
                return mkcf(a.Position + b.Position, a.Yaw + (b.Yaw or 0))
            end
            return mkcf(a.Position + b, a.Yaw)
        end,
        __mul = function(a, b)
            if b.Position then return mkcf(a.Position + b.Position, a.Yaw + (b.Yaw or 0)) end
            return a
        end,
    })
end
CFrame = {
    new = function(p) return mkcf(p or Vector3.new(0, 0, 0)) end,
    Angles = function(_, y) return mkcf(Vector3.new(0, 0, 0), y) end,
}
_mkcf = mkcf
RaycastParams = {
    new = function()
        return { FilterType = nil, IgnoreWater = nil, FilterDescendantsInstances = {}, AddToFilter = function() end }
    end,
}
Color3 = {
    new = function(r, g, b) return { R = r or 0, G = g or 0, B = b or 0 } end,
    fromRGB = function(r, g, b) return Color3.new(r / 255, g / 255, b / 255) end,
}
UDim2 = { new = function() return {} end, fromOffset = function() return {} end }
Enum = setmetatable({}, {
    __index = function(_, k)
        return setmetatable({}, { __index = function(_, k2) return k .. "." .. k2 end })
    end,
})
typeof = function(v)
    if type(v) == "table" and v.ClassName then return "Instance" end
    if type(v) == "table" and v.X then return "Vector3" end
    return type(v)
end

-- Roblox's math.clamp, absent from vanilla Lua
math.clamp = math.clamp or function(v, lo, hi)
    if v < lo then return lo end
    if v > hi then return hi end
    return v
end

-- any mouse simulation must be counted: autoshoot is not allowed to use it
mouseCalls = 0
mouse1click = function() mouseCalls = mouseCalls + 1 end
mouse1press = function() mouseCalls = mouseCalls + 1 end
mouse1release = function() mouseCalls = mouseCalls + 1 end

-- services
local services = {}
local function svc(name, tbl)
    services[name] = tbl
    return tbl
end

local players = {}
local lp = inst("Player", "LocalPlayer")
lp.GetAttribute = function(self, k) return self._attrs[k] end
lp.SetAttribute = function(self, k, v) self._attrs[k] = v end
lp.GetAttributeChangedSignal = function() return { Connect = function() end } end
lp.CharacterAdded = { Connect = function() end }
lp.WaitForChild = function() return nil end

local lpChar = inst("Model", "LPChar")
local lpRoot = inst("Part", "HumanoidRootPart"); lpRoot.Position = Vector3.new(0, 3, 0)
lpRoot.Size = Vector3.new(1, 2, 1)
lpRoot.CFrame = CFrame.new(Vector3.new(0, 3, 0))
lpRoot.AssemblyLinearVelocity = Vector3.new(0, 0, 0)
local lpArm = inst("Part", "LeftArm"); lpArm.Position = Vector3.new(1, 3, 0)
lpArm.CFrame = CFrame.new(Vector3.new(1, 3, 0))
lpArm.AssemblyLinearVelocity = Vector3.new(0, 0, 0)
local lpHum = inst("Humanoid", "Humanoid"); lpHum.Health = 100; lpHum.MaxHealth = 100; lpHum.AutoRotate = true
lpHum.HipHeight = 2
lpChar:Add(lpRoot); lpChar:Add(lpArm); lpChar:Add(lpHum)
lp.Character = lpChar
players[1] = lp

local RS = inst("ReplicatedStorage", "ReplicatedStorage")
local combat = inst("RemoteEvent", "Combat")
local combatSent = {}
combat.FireServer = function(self, ...) combatSent[#combatSent + 1] = { ... } end
-- GunFeel: the real module table the game's CombatClient holds via require().
-- Patching its fields is how no-spread / no-recoil work.
local gunFeel = inst("ModuleScript", "GunFeel")
gunFeel._module = {
    SPREAD_EASE = 0.9,
    recoilStep = function() return Vector2.new(5, 5) end,
    kickStep = function() return 7, 3 end,
    pointKick = function() end,
    pointStep = function() return 4, 4 end,
    bodyKick = function() end,
}
require = function(mod) return mod._module end
local inventory = inst("RemoteEvent", "Inventory")
-- weapon Config: reloadTime is what fast reload divides
local wconfig = inst("ModuleScript", "Config")
wconfig._module = {
    rc556_m1 = { kind = "gun", reloadTime = 2.467, rpm = 660, rr = { cd = 0.0909 } },
    dp9_m1 = { kind = "gun", reloadTime = 2, rpm = 600, rr = { cd = 0.1 } },
    Fists = { kind = "melee" },
}
local weapons = inst("Folder", "RobRushWeapons"); weapons:Add(combat); weapons:Add(gunFeel); weapons:Add(wconfig)-- CarHit: carOf walks up from a part looking for a Model with CarKey + Chassis
local carHitMod = inst("ModuleScript", "CarHit")
carHitMod._module = {
    carOf = function(part)
        local p = part.Parent
        for _ = 1, 4 do
            if not p then return nil end
            if p.ClassName == "Model" and p:GetAttribute("CarKey") and p:FindFirstChild("Chassis") then
                return p, true
            end
            p = p.Parent
        end
        return nil
    end,
}
local chrFolder = inst("Folder", "RobRushCharacter"); chrFolder:Add(inventory); chrFolder:Add(carHitMod)
-- CarPhysics: step() is what CarClient drives, and it reads vTop/a0 off the
-- table derive() built. scaling those two is vehicle speed-up.
local carPhysics = inst("ModuleScript", "CarPhysics")
carPhysics._module = {
    derive = function() return { vTop = 25.4, a0 = 9 } end,
    step = function(self, dt, input)
        self.lastInput = input
        return "stepped"
    end,
}
local carsFolder = inst("Folder", "RobRushCars"); carsFolder:Add(carPhysics)
RS:Add(weapons); RS:Add(chrFolder); RS:Add(carsFolder)
RS.WaitForChild = function(self, n)
    for _, c in ipairs(self._children) do if c.Name == n then return c end end
    return nil
end
RS.FindFirstChild = function(self, n)
    for _, c in ipairs(self._children) do if c.Name == n then return c end end
    return nil
end

local cam = inst("Camera", "Camera")
cam.CFrame = CFrame.new(Vector3.new(0, 5, 0))
cam.ViewportSize = Vector2.new(1280, 720)
cam.WorldToViewportPoint = function(self, p) return Vector2.new(640, 360), true end

local workspaceObj = inst("Workspace", "Workspace")
workspaceObj.CurrentCamera = cam
workspaceObj.DescendantAdded = { Connect = function() end }
workspaceObj.Raycast = function(self, o, d, params) return nil end

local tagged = { RRLootNode = {}, RRPickup = {} }
local lootNode = inst("Model", "LootNode")
lootNode.Position = Vector3.new(10, 3, 10)
workspaceObj:Add(lootNode)
local promptAt = inst("Attachment", "RRLootPromptAt")
local lootPrompt = inst("ProximityPrompt", "RRLootPrompt")
lootPrompt.HoldDuration = 0.6
lootPrompt.RequiresLineOfSight = true
lootPrompt.MaxActivationDistance = 6
lootPrompt.InputHoldBegin = function() say("PROMPT_BEGIN") end
lootPrompt.InputHoldEnd = function() say("PROMPT_END") end
promptAt:Add(lootPrompt)
lootNode:Add(promptAt)
tagged.RRLootNode[1] = lootNode

-- second player, dead ahead of the camera at 40 studs
local other = inst("Player", "Criminal1")
other:SetAttribute("RRRole", "Criminal")
local char = inst("Model", "Criminal1Char")
local head = inst("Part", "Head"); head.Position = Vector3.new(0, 5, -40); head.Size = Vector3.new(1, 1, 1)
local torso = inst("Part", "UpperTorso"); torso.Position = Vector3.new(0, 3, -40); torso.Size = Vector3.new(1, 1, 1)
local legs = inst("Part", "LeftUpperLeg"); legs.Position = Vector3.new(0, 1, -40); legs.Size = Vector3.new(1, 1, 1)
local hrp2 = inst("Part", "HumanoidRootPart"); hrp2.Position = Vector3.new(0, 3, -40); hrp2.Size = Vector3.new(1, 1, 1)
local hum = inst("Humanoid", "Humanoid"); hum.Health = 100; hum.MaxHealth = 100
char:Add(head); char:Add(torso); char:Add(legs); char:Add(hrp2); char:Add(hum)
workspaceObj:Add(char)
other.Character = char
players[2] = other

svc("Players", {
    LocalPlayer = lp,
    GetPlayers = function() return players end,
    PlayerRemoving = { Connect = function() end },
})
svc("ReplicatedStorage", RS)
svc("RunService", {
    RenderStepped = { Connect = function(self, fn) _G.__RENDER = fn end },
    Heartbeat = { Connect = function() end },
})
svc("UserInputService", { InputBegan = { Connect = function() end } })
svc("CollectionService", {
    GetTagged = function(_, tag) return tagged[tag] or {} end,
    GetInstanceAddedSignal = function() return { Connect = function() end } end,
})
svc("Lighting", { Ambient = Color3.new(), OutdoorAmbient = Color3.new(), Brightness = 1, ClockTime = 14, FogEnd = 1000 })
svc("ProximityPromptService", {})
svc("HttpService", {
    JSONEncode = function(_, t) return "{}" end,
    JSONDecode = function(_, s) return {} end,
})

local gameObj = {
    GetService = function(_, n)
        if n == "Workspace" then return workspaceObj end
        return services[n] or {}
    end,
    HttpGet = function() return nil end,
    PlaceId = 106029229464386,
}
game = gameObj
workspace = workspaceObj
getgenv = function() return _G end
getfenv = function() return _G end
task = { spawn = function(f) f() end, wait = function() end, delay = function() end }
wait = function() end
loadstring = function() return function() end end
typeof = typeof

local chunk = assert(loadfile and loadfile(arg and arg[1] or "dist/RobRush.lua"))
-- luajit/lua path; under lune this differs, see run.py
chunk()

say("LOADED_OK")
say("cfg silent=" .. tostring(RR.cfg.aim.silent))
say("cfg rapid=" .. tostring(RR.cfg.rapid.count))
say("prompts scanned=" .. tostring(#RR.prompts or -1))

-- exercise loot path
RR.cfg.loot.blink = false
RR.cfg.loot.auto = true
RR.cfg.loot.range = 500
local ok, err = pcall(function() RR.takeNow() end)
say("loot pcall ok=" .. tostring(ok) .. " err=" .. tostring(err))

-- the loot node prompt must actually have been driven
local fired = false
for _, l in ipairs(log) do if l == "PROMPT_END" then fired = true end end
say("loot fired prompt=" .. tostring(fired))
say("loot hold zeroed=" .. tostring(lootPrompt.HoldDuration == 0))
say("loot los off=" .. tostring(lootPrompt.RequiresLineOfSight == false))

-- silent aim rewrite: a target part set by hand must replace hit pos + instance
local fakePart = { Position = Vector3.new(1, 2, 3), Name = "Head", Parent = true }
RR.cfg.aim.silent = true
RR.setAimTarget(fakePart)
local args = { "shoot", false, Vector3.new(0, 0, 0), nil, nil }
RR.rewriteShoot(args)
say("rewrite pos=" .. tostring(args[3] == fakePart.Position) .. " inst=" .. tostring(args[4] == fakePart))

-- pellet table form (shotgun) must be rewritten element by element
local multi = { "shoot", false, { Vector3.new(), Vector3.new() }, { "a", "b" }, nil }
RR.rewriteShoot(multi)
say("rewrite multi=" .. tostring(multi[3][1] == fakePart.Position and multi[4][2] == fakePart))

-- wallbang: the ray died on geometry (hit instance = wall, pos = wall face).
-- turning silent aim off must still replace that wall with the player.
RR.cfg.aim.silent = false
RR.cfg.aim.wallbang = true
local wallHit = { "shoot", false, Vector3.new(0, 0, -12), "WallPart", nil }
RR.rewriteShoot(wallHit)
say("wallbang pos=" .. tostring(wallHit[3] == fakePart.Position) .. " inst=" .. tostring(wallHit[4] == fakePart))

-- with both features off the packet must keep the wall it actually hit
RR.cfg.aim.wallbang = false
local untouched = { "shoot", false, Vector3.new(0, 0, -12), "WallPart", nil }
RR.rewriteShoot(untouched)
say("wallbang off=" .. tostring(untouched[3].Z == -12 and untouched[4] == "WallPart"))

-- non-shoot packets must pass through untouched
local other = { "reload" }
RR.rewriteShoot(other)
say("passthrough=" .. tostring(#other == 1 and other[1] == "reload"))

-- exercise the aim scan: the second player sits dead ahead, FOV 360
RR.cfg.aim.fov = 360
RR.cfg.aim.part = "Head"
RR.cfg.aim.wallbang = true
local part = RR.scanTarget()
say("scanTarget=" .. tostring(part ~= nil) .. " name=" .. tostring(part and part.Name))

-- esp render pass (no Drawing in the mock, must be a no-op)
RR.cfg.esp.enabled = true
if _G.__RENDER then
    local ok2, err2 = pcall(_G.__RENDER, 0.033)
    say("render ok=" .. tostring(ok2) .. " err=" .. tostring(err2))
end

-- autoshoot must not touch the mouse: it has to send the shoot packet itself
local shotPart = RR.scanTarget()
local before = #combatSent
RR.shootDirect(shotPart)
local sent = combatSent[#combatSent]
say("shootDirect fired=" .. tostring(#combatSent == before + 1))
say("shootDirect packet=" .. tostring(sent and sent[1] == "shoot" and sent[4] == shotPart))
say("shootDirect no mouse=" .. tostring(mouseCalls == 0))

-- role colours: red criminal, blue police, white civilian. the second return is
-- the Drawing alpha: 0 when visible, faint when behind a wall.
local crim = { GetAttribute = function(_, k) if k == "RRRole" then return "Criminal" end end }
local cop = { GetAttribute = function(_, k) if k == "RRRole" then return "Police" end end }
local civ = { GetAttribute = function(_, k) if k == "RRRole" then return "Civilian" end end }
local cr, ca = RR.espColors(crim, true)
local cp, cpa = RR.espColors(cop, true)
local cv, cva = RR.espColors(civ, true)
say("color criminal=" .. tostring(cr.R > 0.9 and cr.G < 0.3 and cr.B < 0.3))
say("color police=" .. tostring(cp.B > 0.9 and cp.R < 0.4))
say("color civilian=" .. tostring(cv.R > 0.99 and cv.G > 0.99 and cv.B > 0.99))
say("alpha visible=" .. tostring(ca == 0 and cpa == 0 and cva == 0))
local _, hiddenA = RR.espColors(crim, false)
say("alpha hidden=" .. tostring(hiddenA and hiddenA > 0.3))
-- hidden keeps the same hue, only opacity drops
local hiddenC = RR.espColors(crim, false)
say("hidden keeps hue=" .. tostring(hiddenC.R == cr.R and hiddenC.G == cr.G))

-- party vs team. RRParty is an opt-in party id, RRRole is the spawned team.
-- "" and nil both mean "no party" and must never match.
local function fakePlr(role, party)
    return { GetAttribute = function(_, k)
        if k == "RRRole" then return role end
        if k == "RRParty" then return party end
    end }
end
lp:SetAttribute("RRParty", "")
say("party empty no match=" .. tostring(RR.sameParty(fakePlr("Criminal", "")) == false))
lp:SetAttribute("RRParty", "abc")
say("party match=" .. tostring(RR.sameParty(fakePlr("Criminal", "abc")) == true))
say("party diff=" .. tostring(RR.sameParty(fakePlr("Criminal", "xyz")) == false))

-- criminal vs criminal is fair game; police vs police is not
lp:SetAttribute("RRRole", "Criminal")
RR.cfg.aim.policecheck = true
say("civ can kill civ=" .. tostring(RR.sameRoleBlocked(fakePlr("Criminal")) == false))
lp:SetAttribute("RRRole", "Police")
say("cop blocked cop=" .. tostring(RR.sameRoleBlocked(fakePlr("Police")) == true))
say("cop can kill crim=" .. tostring(RR.sameRoleBlocked(fakePlr("Criminal")) == false))
RR.cfg.aim.policecheck = false
say("cop check off=" .. tostring(RR.sameRoleBlocked(fakePlr("Police")) == false))
RR.cfg.aim.policecheck = true
lp:SetAttribute("RRRole", "Criminal")
lp:SetAttribute("RRParty", nil)

-- hitbox expander: scale up, restore exactly, and re-grow without stacking
local otherChar = other.Character
RR.cfg.hitbox.scale = 2
RR.cfg.hitbox.enabled = true
RR.growHitboxes()
say("hitbox grew=" .. tostring(head.Size.X == 2 and head.Size.Y == 2))
RR.growHitboxes()
say("hitbox no stack=" .. tostring(head.Size.X == 2))
RR.shrinkHitboxes()
say("hitbox restored=" .. tostring(head.Size.X == 1 and head.Size.Y == 1))
RR.cfg.hitbox.enabled = false

-- proximity alert: fires once on approach, not every tick
RR.cfg.alerts.enabled = true
RR.cfg.alerts.range = 60
RR.cfg.alerts.party = false
say("alert fired=" .. tostring(RR.proximityStep() == 1))
say("alert no spam=" .. tostring(RR.proximityStep() == 0))
-- out of range re-arms the entry
RR.cfg.alerts.range = 10
RR.proximityStep()
RR.cfg.alerts.range = 60
say("alert rearmed=" .. tostring(RR.proximityStep() == 1))
RR.cfg.alerts.enabled = false

-- no spread / no recoil patch the GunFeel module the game itself calls
local gf = gunFeel._module
RR.cfg.accuracy.nospread = true
RR.cfg.accuracy.norecoil = false
say("accuracy applied=" .. tostring(RR.applyAccuracy()))
say("nospread ease=" .. tostring(gf.SPREAD_EASE == 0))
say("norecoil untouched=" .. tostring(gf.recoilStep().X == 5))

RR.cfg.accuracy.norecoil = true
RR.applyAccuracy()
local r = gf.recoilStep()
local kx, ky = gf.kickStep()
say("norecoil zero=" .. tostring(r.X == 0 and r.Y == 0 and kx == 0 and ky == 0))

-- turning them back off must restore the originals exactly
RR.cfg.accuracy.nospread = false
RR.cfg.accuracy.norecoil = false
RR.applyAccuracy()
say("accuracy restored=" .. tostring(gf.SPREAD_EASE == 0.9 and gf.recoilStep().X == 5 and gf.kickStep() == 7))

-- fast reload divides reloadTime on the Config table the game itself reads
local wc = wconfig._module
RR.cfg.reload.fast = true
RR.cfg.reload.speed = 4
say("reload applied=" .. tostring(RR.applyReload()))
say("fast reload=" .. tostring(math.abs(wc.rc556_m1.reloadTime - 2.467 / 4) < 1e-9))
RR.cfg.reload.speed = 2
RR.applyReload()
say("fast reload rescale=" .. tostring(math.abs(wc.rc556_m1.reloadTime - 2.467 / 2) < 1e-9))
RR.cfg.reload.fast = false
RR.applyReload()
say("reload restored=" .. tostring(wc.rc556_m1.reloadTime == 2.467 and wc.dp9_m1.reloadTime == 2))

-- instant reload drives reloadTime and the shotgun shell timings to the floor
wconfig._module.shotgun_m1 = {
    kind = "gun", reloadTime = 2.467,
    shells = { preTime = 0.917, castTime = 0.917, postTime = 0.417 },
}
RR.cfg.reload.instant = true
RR.cfg.reload.speed = 1
RR.applyReload()
local sg = wc.shotgun_m1
say("instant reload=" .. tostring(sg.reloadTime < 0.06 and sg.shells.castTime < 0.06 and sg.shells.postTime < 0.06))
say("instant no div0=" .. tostring(sg.reloadTime > 0))
RR.cfg.reload.instant = false
RR.applyReload()
say("instant restored=" .. tostring(sg.reloadTime == 2.467 and sg.shells.preTime == 0.917 and sg.shells.castTime == 0.917))

-- rapid fire divides the real fire cooldown (Config[weapon].rr.cd), which is
-- what gates the game's own fire loop, and keeps rpm in step
RR.cfg.rapid.enabled = true
RR.cfg.rapid.count = 4
say("rapid applied=" .. tostring(RR.applyRapid()))
say("rapid cd=" .. tostring(math.abs(wc.rc556_m1.rr.cd - 0.0909 / 4) < 1e-9))
say("rapid rpm=" .. tostring(math.abs(wc.rc556_m1.rpm - 60 / (0.0909 / 4)) < 1e-6))
RR.cfg.rapid.enabled = false
RR.cfg.rapid.count = 1
RR.applyRapid()
say("rapid restored=" .. tostring(wc.rc556_m1.rr.cd == 0.0909 and wc.rc556_m1.rpm == 660))

-- anti aim turns the character without moving it: the guard is a position
-- check, so the root position must stay byte identical while facing changes
lpRoot.CFrame = CFrame.new(Vector3.new(0, 3, 0))
local prePos = lpRoot.Position
RR.cfg.antiaim.axis = "Yaw"
say("antiaim step=" .. tostring(RR.antiAimStep(0.5) == true))
-- vector equality is by value in Roblox; the mock returns fresh tables
local function sameVec(a, b)
    return a and b and math.abs(a.X - b.X) < 1e-9 and math.abs(a.Y - b.Y) < 1e-9 and math.abs(a.Z - b.Z) < 1e-9
end
say("antiaim keeps pos=" .. tostring(sameVec(lpRoot.Position, prePos)))
say("antiaim turns=" .. tostring(math.abs(lpRoot.CFrame.Yaw) > 0.001))
say("antiaim autorotate off=" .. tostring(lpHum.AutoRotate == false))
local y1 = lpRoot.CFrame.Yaw
RR.antiAimStep(0.5)
say("antiaim spins=" .. tostring(lpRoot.CFrame.Yaw ~= y1))
RR.antiAimReset()
say("antiaim restore=" .. tostring(lpHum.AutoRotate == true and sameVec(lpRoot.Position, prePos)))
say("antiaim static=" .. tostring(math.abs(RR.antiAimYaw("Static", 0) - math.pi) < 1e-9))

-- vehicle speed scales p.vTop / p.a0, the two numbers CarPhysics.step reads.
-- the base must be captured once, or the multiplier compounds every frame.
say("vehicle applied=" .. tostring(RR.applyVehicle()))
local sim = { p = carPhysics._module.derive() }
RR.cfg.vehicle.enabled = true
RR.cfg.vehicle.speed = 2
RR.cfg.vehicle.accel = 3
carPhysics._module.step(sim, 0.016, { throttle = 1 })
say("vehicle vtop=" .. tostring(math.abs(sim.p.vTop - 25.4 * 2) < 1e-9))
say("vehicle a0=" .. tostring(math.abs(sim.p.a0 - 9 * 3) < 1e-9))
say("vehicle passes through=" .. tostring(sim.lastInput ~= nil))
-- a second frame must not compound
carPhysics._module.step(sim, 0.016, { throttle = 1 })
say("vehicle no compound=" .. tostring(math.abs(sim.p.vTop - 25.4 * 2) < 1e-9))
-- the game re-derives on an RRUp_ change; the new base must be picked up
sim.p.vTop = 30
carPhysics._module.step(sim, 0.016, { throttle = 1 })
say("vehicle rederive=" .. tostring(math.abs(sim.p.vTop - 30 * 2) < 1e-9))
RR.vehicleReset()
say("vehicle restored=" .. tostring(math.abs(sim.p.vTop - 30) < 1e-9 and math.abs(sim.p.a0 - 9) < 1e-9))
RR.cfg.vehicle.enabled = false

-- auto reload: only fires when the equipped mag is at or below the threshold
lp:SetAttribute("RRWeaponSlot", 0)
lp:SetAttribute("RRMag_0", 12)
RR.cfg.reload.threshold = 5
local before = #combatSent
say("autoreload idle=" .. tostring(RR.autoReloadStep() == false and #combatSent == before))
lp:SetAttribute("RRMag_0", 3)
say("autoreload fired=" .. tostring(RR.autoReloadStep() == true))
local last = combatSent[#combatSent]
say("autoreload packet=" .. tostring(last[1] == "reload"))
say("autoreload cooldown=" .. tostring(RR.autoReloadStep() == false))

-- hook install without getrawmetatable must fail soft, not throw
local ok3 = RR.installHook()
say("installHook=" .. tostring(ok3))

-- collision: noclip strips every BasePart in the character and remembers the
-- old value, so turning it off puts back what was there rather than true
lpRoot.CanCollide = false -- the game had this one off already
lpArm.CanCollide = true
RR.cfg.collision.noclip = true
local did = RR.collisionStep()
say("noclip stripped=" .. tostring(did.parts and did.parts > 0 and lpRoot.CanCollide == false))
RR.cfg.collision.noclip = false
RR.collisionStep()
say("noclip released=" .. tostring(lpArm.CanCollide == true and lpRoot.CanCollide == false))

-- ground follow uses the raycast hit, not a hardcoded height
workspaceObj.Raycast = function(self, o, d, params)
    return { Position = Vector3.new(0, 0, 0), Instance = { ClassName = "Part" }, Normal = Vector3.new(0, 1, 0) }
end
lpRoot.Position = Vector3.new(0, 12, 0)
lpRoot.CFrame = CFrame.new(Vector3.new(0, 12, 0))
RR.cfg.collision.groundfollow = true
RR.collisionStep()
say("ground follow=" .. tostring(math.abs(lpRoot.Position.Y - RR.standHeight(lpRoot)) < 1e-6))
say("ground follow no fall=" .. tostring(lpRoot.AssemblyLinearVelocity.Y == 0))
RR.cfg.collision.groundfollow = false
workspaceObj.Raycast = function(self, o, d, params) return nil end
-- no hit means no write: standing over the void must not teleport you to 0
lpRoot.Position = Vector3.new(0, 12, 0)
RR.cfg.collision.groundfollow = true
RR.collisionStep()
say("ground follow no hit=" .. tostring(lpRoot.Position.Y == 12))
RR.cfg.collision.groundfollow = false

-- platform: a real anchored floor. height is latched at enable time, so moving
-- the root's Y must not drag the disc along with it
local enableY = lpRoot.Position.Y
RR.cfg.platform.enabled = true
RR.cfg.platform.follow = true
RR.collisionStep()
local part = RR.platformPart and RR.platformPart()
say("platform spawn=" .. tostring(part ~= nil and part.Anchored == true and part.Parent == workspace))
lpRoot.Position = Vector3.new(6, 3, 0)
RR.collisionStep()
say("platform follows=" .. tostring(math.abs(part.CFrame.Position.X - 6) < 1e-6))
say("platform level=" .. tostring(math.abs(part.CFrame.Position.Y - (enableY - RR.standHeight(lpRoot))) < 1e-6))
RR.cfg.platform.follow = false
lpRoot.Position = Vector3.new(20, 3, 0)
RR.collisionStep()
say("platform parks=" .. tostring(math.abs(part.CFrame.Position.X - 6) < 1e-6))
-- the one-way catch: descending through the disc from above snaps you to its
-- top; a rising root is left alone so you can jump off
RR.cfg.platform.follow = true
local topY = part.CFrame.Position.Y
lpRoot.Position = Vector3.new(6, topY + 1, 0)
RR.collisionStep()
lpRoot.Position = Vector3.new(6, topY - 0.5, 0)
lpRoot.AssemblyLinearVelocity = Vector3.new(0, -5, 0)
RR.collisionStep()
say("platform lands=" .. tostring(math.abs(lpRoot.Position.Y - (topY + RR.standHeight(lpRoot))) < 1e-6))
lpRoot.Position = Vector3.new(6, topY - 2, 0)
lpRoot.AssemblyLinearVelocity = Vector3.new(0, 5, 0)
RR.collisionStep()
say("platform jump off=" .. tostring(lpRoot.AssemblyLinearVelocity.Y == 5))
RR.cfg.platform.enabled = false
RR.collisionStep()
say("platform despawn=" .. tostring(RR.platformPart() == nil))

-- a respawn replaces the root, so the latched height has to follow the new one
-- instead of leaving the disc across the map
RR.cfg.platform.enabled = true
RR.cfg.platform.follow = true
RR.collisionStep()
local fakeRoot = inst("Part", "HumanoidRootPart")
fakeRoot.Size = Vector3.new(1, 2, 1)
fakeRoot.Position = Vector3.new(0, 40, 0)
lpChar._children = { fakeRoot, lpArm, lpHum }
RR.collisionStep()
say("platform respawn=" .. tostring(math.abs(RR.platformPart().CFrame.Position.Y - (40 - RR.standHeight(fakeRoot))) < 1e-6))
RR.cfg.platform.enabled = false
RR.collisionStep()

for _, l in ipairs(log) do print(l) end
