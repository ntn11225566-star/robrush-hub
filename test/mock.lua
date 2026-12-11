-- Minimal Roblox mock: enough to execute the hub without an executor.
-- No Drawing, no Rayfield (HttpGet returns nil), so this exercises the
-- headless path: config defaults, helpers, loot scan, arrest scan, loops.
local log = {}
local function say(...) log[#log + 1] = table.concat({ ... }, " ") end

local function inst(class, name)
    local o = { ClassName = class, Name = name or class, _children = {}, _attrs = {} }
    function o:IsA(c) return self.ClassName == c or c == "Instance" end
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
    return o
end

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
CFrame = {
    new = function(p) return { Position = p or Vector3.new(0, 0, 0), LookVector = Vector3.new(0, 0, -1) } end,
}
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

-- services
local services = {}
local function svc(name, tbl)
    services[name] = tbl
    return tbl
end

local players = {}
local lp = inst("Player", "LocalPlayer")
lp.Character = nil
lp.GetAttribute = function(self, k) return self._attrs[k] end
lp.SetAttribute = function(self, k, v) self._attrs[k] = v end
lp.GetAttributeChangedSignal = function() return { Connect = function() end } end
lp.CharacterAdded = { Connect = function() end }
lp.WaitForChild = function() return nil end
players[1] = lp

local RS = inst("ReplicatedStorage", "ReplicatedStorage")
local combat = inst("RemoteEvent", "Combat")
local inventory = inst("RemoteEvent", "Inventory")
local weapons = inst("Folder", "RobRushWeapons"); weapons:Add(combat)
local chrFolder = inst("Folder", "RobRushCharacter"); chrFolder:Add(inventory)
RS:Add(weapons); RS:Add(chrFolder)
RS.WaitForChild = function(self, n)
    for _, c in ipairs(self._children) do if c.Name == n then return c end end
    return nil
end
RS.FindFirstChild = function(self, n)
    for _, c in ipairs(self._children) do if c.Name == n then return c end end
    return nil
end

local tagged = { RRLootNode = {}, RRPickup = {} }
local lootNode = inst("Model", "LootNode")
lootNode.Position = Vector3.new(10, 3, 10)
local promptAt = inst("Attachment", "RRLootPromptAt")
local lootPrompt = inst("ProximityPrompt", "RRLootPrompt")
lootPrompt.HoldDuration = 0.6
lootPrompt.RequiresLineOfSight = true
lootPrompt.MaxActivationDistance = 6
lootPrompt.InputHoldBegin = function() say("PROMPT_BEGIN") end
lootPrompt.InputHoldEnd = function() say("PROMPT_END") end
promptAt:Add(lootPrompt)
lootNode:Add(promptAt)
lootNode.FindFirstChildWhichIsA = function(self, c) return self.Position and { Position = self.Position } or nil end
tagged.RRLootNode[1] = lootNode

local cam = inst("Camera", "Camera")
cam.CFrame = CFrame.new(Vector3.new(0, 5, 0))
cam.ViewportSize = Vector2.new(1280, 720)
cam.WorldToViewportPoint = function(self, p) return Vector2.new(640, 360), true end

local workspaceObj = inst("Workspace", "Workspace")
workspaceObj.CurrentCamera = cam
workspaceObj.DescendantAdded = { Connect = function() end }
workspaceObj.Raycast = function(self, o, d, params) return nil end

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

-- non-shoot packets must pass through untouched
local other = { "reload" }
RR.rewriteShoot(other)
say("passthrough=" .. tostring(#other == 1 and other[1] == "reload"))

-- exercise the aim scan with no other players
local part = RR.scanTarget and RR.scanTarget()
say("scanTarget=" .. tostring(part))

-- esp render pass (no Drawing in the mock, must be a no-op)
RR.cfg.esp.enabled = true
if _G.__RENDER then
    local ok2, err2 = pcall(_G.__RENDER, 0.033)
    say("render ok=" .. tostring(ok2) .. " err=" .. tostring(err2))
end

-- hook install without getrawmetatable must fail soft, not throw
local ok3 = RR.installHook()
say("installHook=" .. tostring(ok3))

for _, l in ipairs(log) do print(l) end
