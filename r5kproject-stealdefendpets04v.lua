--[[
  r5k menu v0.4
]]

local env = (getgenv and getgenv()) or _G

if type(env.__R5K_MENU) == "table" and type(env.__R5K_MENU.Unload) == "function" then
	pcall(env.__R5K_MENU.Unload)
end

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local StarterGui = game:GetService("StarterGui")
local VirtualUser = game:GetService("VirtualUser")
local Workspace = game:GetService("Workspace")

local LocalPlayer = Players.LocalPlayer
if not LocalPlayer then
	warn("[r5k menu v0.4] LocalPlayer is nil")
	return
end

--------------------------------------------------------------------------------
-- Konfiguracja i stan
--------------------------------------------------------------------------------
local Config = {
	-- Auto Roll, Auto Buy & Stop on Rarity
	RollPromptText = "Roll!",
	BuyKeywords = { "buy", "purchase" },
	RollRemotePath = nil,
	RollRemoteArgs = nil,
	RollDelay = 0.5,
	BuyDelay = 0.65,
	BuyRange = 55,
	AutoBuyWithRoll = false,
	StopOnAutoBuyRare = true,
	StopRarities = { "legendary", "mythical", "godly", "secret", "divine" },
	StopSubstring = false,
	StopRadius = 60,
	WatchPlayerGui = true,
	StopConfirmSeconds = 0.4,
	RevealPlaceholder = "???",
	Debug = false,

	-- Kategorie dla Auto Buy
	BuyCategories = {
		["Walls and Laser Doors"] = false,
		["Defenses"] = false,
	},

	-- Ruch i fizyka
	SpeedEnabled = false,
	Speed = 32,
	JumpBoostEnabled = false,
	JumpPower = 65,
	AutoJumpEnabled = false,
	NoclipEnabled = false,
	VerticalEnabled = false,
	VerticalSpeed = 42,
	KeyUp = Enum.KeyCode.E,
	KeyDown = Enum.KeyCode.Q,
	MenuToggleKey = Enum.KeyCode.Insert,
	FloorEnabled = false,
	FloorY = nil,
	FloorSize = 512,
	FloorThickness = 4,
	FloorSnap = 32,
	GodEnabled = false,

	-- Odchodzenie na daleki dystans od przeciwnika
	EvadeEnabled = false,
	EvadeRadius = 35,
	EvadeDistance = 75,

	-- TP / Alert / Replay
	HomePos = nil,
	AlertEnabled = false,
	AlertRadius = 60,
	StealTargetSwap = true,

	-- Bypass
	AntiAfkEnabled = false,
	AntiRagdollEnabled = false,
	AntiSitEnabled = false,

	-- ESP
	ESPEnabled = false,
	ShowName = true,
	ShowDistance = true,
	ShowHealth = true,
	ShowFill = true,
}

local CategoryKeywords = {
	["Walls and Laser Doors"] = { "wall", "door", "laser", "wooden", "stone", "brick", "steel", "quartz", "diamond", "magma", "dragonscale", "void", "celestial", "galaxy", "hacker", "demon", "heavenly" },
	["Defenses"] = { "mud", "dog", "slingshot", "trap", "bell", "crossbow", "guard", "siren", "coal", "cannon", "golem", "eye", "plate", "hellhound", "turret", "sigil", "angel" },
}

local stopSet = {}
for _, r in ipairs(Config.StopRarities) do
	stopSet[string.lower(r)] = true
end

local State = {
	running = true,
	autoRoll = false,
	autoBuy = false,
	stopOnRare = true,
	rarePending = false,
	rollsCount = 0,
	buysCount = 0,
	minimized = false,
	hidden = false,
	activeTab = "AUTO ROLL",
	lastBuy = 0,
	lastEvadeMove = 0,
	lastEvadeJump = 0,
}

local connections = {}
local labelConns = {}
local painters = {}
local snapshotBaseline = function() end
local unloaded = false

local function track(conn)
	connections[#connections + 1] = conn
	return conn
end

--------------------------------------------------------------------------------
-- Pomocniki
--------------------------------------------------------------------------------
local function getCharacter()
	return LocalPlayer.Character
end

local function getHumanoid()
	local char = getCharacter()
	return char and char:FindFirstChildOfClass("Humanoid")
end

local function getRoot()
	local char = getCharacter()
	return char and (char:FindFirstChild("HumanoidRootPart") or char.PrimaryPart)
end

local function finiteVec(v)
	return typeof(v) == "Vector3"
		and v.X == v.X and v.Y == v.Y and v.Z == v.Z
		and math.abs(v.X) < 1e6 and math.abs(v.Y) < 1e6 and math.abs(v.Z) < 1e6
end

local function resolvePath(path)
	if type(path) ~= "string" or path == "" then return nil end
	local inst = game
	for part in string.gmatch(path, "[^%.]+") do
		inst = inst and inst:FindFirstChild(part)
	end
	return inst ~= game and inst or nil
end

local function getGuiParent()
	local pg = LocalPlayer:FindFirstChildOfClass("PlayerGui") or LocalPlayer:WaitForChild("PlayerGui", 10)
	if gethui then
		local ok, holder = pcall(gethui)
		if ok and typeof(holder) == "Instance" and holder ~= pg then
			return holder
		end
	end
	return pg
end

local guiParent = getGuiParent()
local statusLabel, rollsLabel, buysLabel, alertLabel, targetLabel, logLabel, floorYBox, droppedLabel, gui, winFrame, miniBtn
local rollMsg = "idle"

local function setStatus(text)
	if statusLabel and statusLabel.Parent then
		statusLabel.Text = tostring(text)
	end
end

local function refreshFooterCounts()
	if rollsLabel and rollsLabel.Parent then
		rollsLabel.Text = "rolls: " .. tostring(State.rollsCount)
	end
	if buysLabel and buysLabel.Parent then
		buysLabel.Text = "buy: " .. tostring(State.buysCount)
	end
end

--------------------------------------------------------------------------------
-- Ruch, fizyka i ucieczka na dystans
--------------------------------------------------------------------------------
local originalSpeed = setmetatable({}, { __mode = "k" })
local originalJump = setmetatable({}, { __mode = "k" })
local applyingMoveProps = false

local function applySpeedAndJump()
	if applyingMoveProps then return end
	local hum = getHumanoid()
	if not hum then return end

	applyingMoveProps = true
	pcall(function()
		if Config.SpeedEnabled then
			if originalSpeed[hum] == nil then
				originalSpeed[hum] = hum.WalkSpeed
			end
			if hum.WalkSpeed ~= Config.Speed then
				hum.WalkSpeed = Config.Speed
			end
		elseif originalSpeed[hum] ~= nil then
			hum.WalkSpeed = originalSpeed[hum]
			originalSpeed[hum] = nil
		end

		if Config.JumpBoostEnabled then
			if originalJump[hum] == nil then
				originalJump[hum] = hum.UseJumpPower and hum.JumpPower or hum.JumpHeight
			end
			if hum.UseJumpPower then
				if hum.JumpPower ~= Config.JumpPower then
					hum.JumpPower = Config.JumpPower
				end
			else
				local targetH = math.max(7.2, Config.JumpPower * 0.28)
				if hum.JumpHeight ~= targetH then
					hum.JumpHeight = targetH
				end
			end
		elseif originalJump[hum] ~= nil then
			if hum.UseJumpPower then
				hum.JumpPower = originalJump[hum]
			else
				hum.JumpHeight = originalJump[hum]
			end
			originalJump[hum] = nil
		end

		if Config.AutoJumpEnabled and hum.FloorMaterial ~= Enum.Material.Air then
			hum.Jump = true
		end
	end)
	applyingMoveProps = false
end

local function restoreSpeedAndJump()
	local hum = getHumanoid()
	if not hum then return end
	pcall(function()
		if originalSpeed[hum] ~= nil then
			hum.WalkSpeed = originalSpeed[hum]
			originalSpeed[hum] = nil
		end
		if originalJump[hum] ~= nil then
			if hum.UseJumpPower then
				hum.JumpPower = originalJump[hum]
			else
				hum.JumpHeight = originalJump[hum]
			end
			originalJump[hum] = nil
		end
	end)
end

local originalCollide = setmetatable({}, { __mode = "k" })

local function applyNoclip()
	if not Config.NoclipEnabled then return end
	local char = getCharacter()
	if not char then return end
	for _, part in ipairs(char:GetDescendants()) do
		if part:IsA("BasePart") and part.CanCollide then
			if originalCollide[part] == nil then
				originalCollide[part] = true
			end
			part.CanCollide = false
		end
	end
end

local function restoreNoclip()
	for part, wasCollidable in pairs(originalCollide) do
		if part and part.Parent and wasCollidable then
			pcall(function() part.CanCollide = true end)
		end
		originalCollide[part] = nil
	end
end

local vert = { keyUp = false, keyDown = false }

local function climbInput()
	return (vert.keyUp and 1 or 0) - (vert.keyDown and 1 or 0)
end

local function applyVertical()
	if not Config.VerticalEnabled then return end
	local root = getRoot()
	if not root then return end
	local v = root.AssemblyLinearVelocity
	root.AssemblyLinearVelocity = Vector3.new(v.X, climbInput() * Config.VerticalSpeed, v.Z)
end

track(UserInputService.InputBegan:Connect(function(input, processed)
	if input.KeyCode == Config.MenuToggleKey and not processed then
		State.hidden = not State.hidden
		if gui then
			gui.Enabled = not State.hidden
		end
		return
	end
	if processed then return end
	if input.KeyCode == Config.KeyUp then
		vert.keyUp = true
	elseif input.KeyCode == Config.KeyDown then
		vert.keyDown = true
	end
end))

track(UserInputService.InputEnded:Connect(function(input)
	if input.KeyCode == Config.KeyUp then
		vert.keyUp = false
	elseif input.KeyCode == Config.KeyDown then
		vert.keyDown = false
	end
end))

local godHum, godConn
local originalDeadEnabled = setmetatable({}, { __mode = "k" })

local function applyGod()
	if not Config.GodEnabled then return end
	local hum = getHumanoid()
	if not hum then return end
	if hum ~= godHum then
		if godConn then godConn:Disconnect() end
		godHum = hum
		godConn = hum.HealthChanged:Connect(function(h)
			if Config.GodEnabled and h > 0 and h < hum.MaxHealth then
				hum.Health = hum.MaxHealth
			end
		end)
	end
	if originalDeadEnabled[hum] == nil then
		originalDeadEnabled[hum] = hum:GetStateEnabled(Enum.HumanoidStateType.Dead)
	end
	if hum:GetStateEnabled(Enum.HumanoidStateType.Dead) then
		hum:SetStateEnabled(Enum.HumanoidStateType.Dead, false)
	end
	if hum.Health > 0 and hum.Health < hum.MaxHealth then
		hum.Health = hum.MaxHealth
	end
end

local function restoreGod()
	if godConn then godConn:Disconnect() godConn = nil end
	godHum = nil
	local hum = getHumanoid()
	if hum and originalDeadEnabled[hum] ~= nil then
		pcall(function()
			hum:SetStateEnabled(Enum.HumanoidStateType.Dead, originalDeadEnabled[hum])
		end)
		originalDeadEnabled[hum] = nil
	end
end

local floorPart

local function setFloorY(y)
	Config.FloorY = y
	if floorYBox and floorYBox.Parent then
		floorYBox.Text = y and string.format("%.2f", y) or ""
	end
end

local function destroyFloor()
	if floorPart then
		pcall(function() floorPart:Destroy() end)
		floorPart = nil
	end
end

local function ensureFloor()
	if floorPart and floorPart.Parent then
		return floorPart
	end
	local p = Instance.new("Part")
	p.Name = "r5k_Floor"
	p.Anchored = true
	p.CanCollide = true
	p.CanTouch = false
	p.CastShadow = false
	p.Material = Enum.Material.SmoothPlastic
	p.Color = Color3.fromRGB(56, 189, 248)
	p.Transparency = 0.72
	p.Size = Vector3.new(Config.FloorSize, Config.FloorThickness, Config.FloorSize)
	p.Parent = Workspace
	floorPart = p
	return p
end

local function updateFloor()
	if not (Config.FloorEnabled and Config.FloorY) then return end
	local root = getRoot()
	if not root then return end
	local p = ensureFloor()
	local snap = Config.FloorSnap
	local pos = root.Position
	local target = Vector3.new(
		math.floor(pos.X / snap + 0.5) * snap,
		Config.FloorY - Config.FloorThickness / 2,
		math.floor(pos.Z / snap + 0.5) * snap
	)
	if p.Position ~= target then
		p.Position = target
	end
end

local function makeRayParams()
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	local ignore = {}
	if getCharacter() then
		ignore[#ignore + 1] = getCharacter()
	end
	if floorPart then
		ignore[#ignore + 1] = floorPart
	end
	params.FilterDescendantsInstances = ignore
	params.IgnoreWater = false
	return params
end

local WATER_WORDS = { "water", "river", "lake", "ocean", "pool", "sea" }

local function looksLikeWater(result)
	if not result then return false end
	if result.Material == Enum.Material.Water then
		return true, "terrain water"
	end
	local inst = result.Instance
	for _ = 1, 4 do
		if not inst or inst == Workspace then break end
		local lowered = string.lower(inst.Name)
		for _, word in ipairs(WATER_WORDS) do
			if string.find(lowered, word, 1, true) then
				return true, "part '" .. inst.Name .. "'"
			end
		end
		inst = inst.Parent
	end
	return false
end

local function detectWaterY()
	local root = getRoot()
	if not root then return nil, "no character" end
	local params = makeRayParams()
	local origin = root.Position
	for _, radius in ipairs({ 0, 6, 12, 20, 30, 45, 70 }) do
		local steps = radius == 0 and 1 or 16
		for i = 1, steps do
			local a = (i / steps) * math.pi * 2
			local from = origin + Vector3.new(math.cos(a) * radius, 6, math.sin(a) * radius)
			local result = Workspace:Raycast(from, Vector3.new(0, -80, 0), params)
			if result then
				local isWater, how = looksLikeWater(result)
				if isWater then
					return result.Position.Y, how
				end
			end
		end
	end
	return nil, "no water found"
end

local function getFeetY()
	local root = getRoot()
	local hum = getHumanoid()
	if not (root and hum) then return nil end
	local result = Workspace:Raycast(root.Position, Vector3.new(0, -12, 0), makeRayParams())
	if result then
		return result.Position.Y
	end
	local offset = root.Size.Y / 2 + hum.HipHeight
	if hum.RigType == Enum.HumanoidRigType.R6 then
		offset += 2
	end
	return root.Position.Y - offset
end

local function setFloorEnabled(on)
	Config.FloorEnabled = on
	if not on then
		destroyFloor()
		return
	end
	if Config.FloorY then return end
	local y, how = detectWaterY()
	if y then
		setFloorY(y)
		setStatus(string.format("Floor ON (%s) Y=%.2f", how, y))
		return
	end
	local feet = getFeetY()
	if feet then
		setFloorY(feet)
		setStatus("Floor ON at feet height")
	else
		Config.FloorEnabled = false
		setStatus("No character yet")
	end
end

local function getOtherRoots()
	local list = {}
	for _, plr in ipairs(Players:GetPlayers()) do
		if plr ~= LocalPlayer and plr.Character then
			local hrp = plr.Character:FindFirstChild("HumanoidRootPart") or plr.Character.PrimaryPart
			local hum = plr.Character:FindFirstChildOfClass("Humanoid")
			if hrp and finiteVec(hrp.Position) and (not hum or hum.Health > 0) then
				list[#list + 1] = hrp
			end
		end
	end
	return list
end

local function applyLongRangeEvade()
	if not Config.EvadeEnabled then return end
	local root = getRoot()
	local hum = getHumanoid()
	if not (root and hum) then return end

	local fleeVec = Vector3.zero
	local closestDist = math.huge

	for _, troot in ipairs(getOtherRoots()) do
		local deltaXZ = Vector3.new(root.Position.X - troot.Position.X, 0, root.Position.Z - troot.Position.Z)
		local dist = deltaXZ.Magnitude
		if dist <= Config.EvadeRadius then
			if dist < closestDist then
				closestDist = dist
			end
			local dir = dist > 0.05 and deltaXZ.Unit or Vector3.new(1, 0, 0)
			local weight = (Config.EvadeRadius - dist + 6) / math.max(dist, 2)
			fleeVec += dir * weight
		end
	end

	if fleeVec.Magnitude > 0.05 then
		local moveDir = fleeVec.Unit
		local goal = root.Position + moveDir * math.max(14, Config.EvadeDistance * 0.5)
		if Config.FloorEnabled and Config.FloorY then
			goal = Vector3.new(goal.X, Config.FloorY + 3, goal.Z)
		end
		if os.clock() - State.lastEvadeMove >= 0.08 then
			State.lastEvadeMove = os.clock()
			pcall(function()
				hum:MoveTo(goal)
			end)
		end
		if closestDist <= Config.EvadeRadius * 0.55 and os.clock() - State.lastEvadeJump >= 0.6 then
			State.lastEvadeJump = os.clock()
			pcall(function()
				hum.Jump = true
			end)
		end
		setStatus(string.format("EVADE %dm (goal %dm)", math.floor(closestDist), Config.EvadeDistance))
	end
end

--------------------------------------------------------------------------------
-- Bypass
--------------------------------------------------------------------------------
track(LocalPlayer.Idled:Connect(function()
	if not Config.AntiAfkEnabled or unloaded then return end
	pcall(function()
		VirtualUser:CaptureController()
		VirtualUser:ClickButton2(Vector2.new())
	end)
end))

local function applyBypassStates()
	local hum = getHumanoid()
	if not hum then return end
	if Config.AntiRagdollEnabled then
		pcall(function()
			hum:SetStateEnabled(Enum.HumanoidStateType.Ragdoll, false)
			hum:SetStateEnabled(Enum.HumanoidStateType.FallingDown, false)
			if hum:GetState() == Enum.HumanoidStateType.Ragdoll or hum:GetState() == Enum.HumanoidStateType.FallingDown then
				hum:ChangeState(Enum.HumanoidStateType.GettingUp)
			end
		end)
	end
	if Config.AntiSitEnabled then
		pcall(function()
			hum:SetStateEnabled(Enum.HumanoidStateType.Seated, false)
			if hum.Sit then
				hum.Sit = false
				hum.Jump = true
			end
		end)
	end
end

local function restoreBypassStates()
	local hum = getHumanoid()
	if not hum then return end
	pcall(function()
		hum:SetStateEnabled(Enum.HumanoidStateType.Ragdoll, true)
		hum:SetStateEnabled(Enum.HumanoidStateType.FallingDown, true)
		hum:SetStateEnabled(Enum.HumanoidStateType.Seated, true)
	end)
end

local blockState = env.__R5K_NET
if type(blockState) ~= "table" then
	blockState = { enabled = false, pattern = "", dropped = 0, logging = false, log = {}, logMax = 40 }
	env.__R5K_NET = blockState
end
blockState.enabled = false
blockState.logging = false
blockState.dropped = 0

local function refreshDroppedLabel()
	if droppedLabel and droppedLabel.Parent then
		droppedLabel.Text = "Blocked calls: " .. tostring(blockState.dropped)
	end
end

local blockSupported = type(hookmetamethod) == "function"
	and type(getnamecallmethod) == "function"
	and type(checkcaller) == "function"

local function describeArg(v)
	local t = typeof(v)
	if t == "string" then
		return string.format("%q", string.sub(v, 1, 60))
	elseif t == "Instance" then
		return v.ClassName .. ":" .. v.Name
	elseif t == "table" then
		return "table"
	end
	return tostring(v)
end

local function recordCall(remote, name, ...)
	local n = select("#", ...)
	local parts = {}
	for i = 1, math.min(n, 8) do
		parts[i] = describeArg((select(i, ...)))
	end
	if n > 8 then
		parts[#parts + 1] = "..."
	end
	local text = name .. "(" .. table.concat(parts, ", ") .. ")"
	local log = blockState.log
	local last = log[#log]
	if last and last.remote == remote and last.text == text then
		last.count += 1
		return
	end
	log[#log + 1] = { remote = remote, name = name, text = text, n = n, args = { ... }, count = 1 }
	if #log > blockState.logMax then
		table.remove(log, 1)
	end
end

local function installBlockHook()
	if env.__R5K_NET_HOOKED then return true end
	if not blockSupported then return false end
	local ok = pcall(function()
		local old
		local function hook(self, ...)
			local method = getnamecallmethod()
			if (method == "FireServer" or method == "InvokeServer")
				and (blockState.enabled or blockState.logging)
				and not checkcaller() then
				local okInfo, isRemote, name = pcall(function()
					local cls = self.ClassName
					return cls == "RemoteEvent" or cls == "RemoteFunction", self.Name
				end)
				if okInfo and isRemote then
					if blockState.logging then
						pcall(recordCall, self, name, ...)
					end
					if blockState.enabled and blockState.pattern ~= ""
						and string.find(string.lower(name), blockState.pattern, 1, true) then
						blockState.dropped += 1
						refreshDroppedLabel()
						return nil
					end
					if setnamecallmethod then
						setnamecallmethod(method)
					end
				end
			end
			return old(self, ...)
		end
		old = hookmetamethod(game, "__namecall", (newcclosure or function(f) return f end)(hook))
	end)
	if ok then env.__R5K_NET_HOOKED = true end
	return ok
end

--------------------------------------------------------------------------------
-- Target, TP, Alert & Replay
--------------------------------------------------------------------------------
local targetPlayer

local function refreshTargetLabel()
	if not targetLabel then return end
	if targetPlayer and targetPlayer.Parent then
		targetLabel.Text = targetPlayer.DisplayName .. " (@" .. targetPlayer.Name .. ")"
	else
		targetLabel.Text = "no target"
	end
end

local function cycleTarget(dir)
	local list = {}
	for _, plr in ipairs(Players:GetPlayers()) do
		if plr ~= LocalPlayer then
			list[#list + 1] = plr
		end
	end
	table.sort(list, function(a, b) return a.Name < b.Name end)
	if #list == 0 then
		targetPlayer = nil
		refreshTargetLabel()
		return
	end
	local idx = table.find(list, targetPlayer)
	if not idx then
		idx = dir > 0 and 0 or #list + 1
	end
	idx += dir
	if idx > #list then idx = 1 elseif idx < 1 then idx = #list end
	targetPlayer = list[idx]
	refreshTargetLabel()
end

track(Players.PlayerRemoving:Connect(function(plr)
	if plr == targetPlayer then
		targetPlayer = nil
		refreshTargetLabel()
	end
end))

local function safeTeleport(cf)
	local char = getCharacter()
	local root = getRoot()
	if not (char and root) then
		return false, "no character/HRP"
	end
	if root.Anchored then
		root.Anchored = false
	end
	pcall(function()
		root.AssemblyLinearVelocity = Vector3.zero
		root.AssemblyAngularVelocity = Vector3.zero
	end)
	local okPivot = pcall(function()
		char:PivotTo(cf)
	end)
	if not okPivot then
		root.CFrame = cf
	end
	return true, "ok"
end

local function getTargetRoot(plr)
	local c = plr and plr.Character
	return c and (c:FindFirstChild("HumanoidRootPart") or c.PrimaryPart)
end

local function teleportToTarget(offset)
	if not targetPlayer then
		return false, "no target selected"
	end
	if not targetPlayer.Parent then
		return false, "target left"
	end
	local troot = getTargetRoot(targetPlayer)
	if not troot then
		return false, "target has no HRP"
	end
	return safeTeleport(troot.CFrame * (offset or CFrame.new(0, 0, 3)))
end

local function saveHome()
	local root = getRoot()
	if not root then return false end
	Config.HomePos = root.CFrame
	return true
end

local function goHome()
	if not Config.HomePos then
		return false, "no Home saved"
	end
	return safeTeleport(Config.HomePos)
end

local logIndex = 0

local function refreshLogLabel()
	if not logLabel then return end
	local n = #blockState.log
	local e = blockState.log[logIndex]
	if e then
		logLabel.Text = string.format("[%d/%d] x%d %s", logIndex, n, e.count, e.text)
	elseif n == 0 then
		logLabel.Text = "Log empty. Toggle Log remotes ON."
	else
		logLabel.Text = "Use < or > (" .. n .. " entries)"
	end
end

local function stepLog(dir)
	local n = #blockState.log
	if n == 0 then
		logIndex = 0
	elseif logIndex == 0 then
		logIndex = n
	else
		logIndex = math.clamp(logIndex + dir, 1, n)
	end
	refreshLogLabel()
end

local function swapForTarget(v)
	if v == LocalPlayer or not targetPlayer then return v end
	local t = typeof(v)
	if t == "Instance" then
		if v:IsA("Player") then
			return targetPlayer
		end
		if v:IsA("Model") then
			local owner = Players:GetPlayerFromCharacter(v)
			if owner and owner ~= LocalPlayer then
				return targetPlayer.Character or v
			end
		end
	elseif t == "string" then
		local plr = Players:FindFirstChild(v)
		if plr and plr:IsA("Player") and plr ~= LocalPlayer then
			return targetPlayer.Name
		end
	end
	return v
end

local function replayEntry(entry)
	if not entry then return false, "no log entry" end
	local remote = entry.remote
	if not (remote and remote.Parent) then
		return false, "remote missing"
	end
	local args = table.clone(entry.args)
	if Config.StealTargetSwap and targetPlayer then
		for i = 1, entry.n do
			args[i] = swapForTarget(args[i])
		end
	end
	local isFunction = remote.ClassName == "RemoteFunction"
	task.spawn(function()
		local ok, err = pcall(function()
			if isFunction then
				remote:InvokeServer(table.unpack(args, 1, entry.n))
			else
				remote:FireServer(table.unpack(args, 1, entry.n))
			end
		end)
		if not ok then
			setStatus("Replay err: " .. tostring(err))
		end
	end)
	return true, "replayed"
end

local function updateAlert()
	if not alertLabel then return end
	if not Config.AlertEnabled then
		alertLabel.Text = "Alert: OFF"
		alertLabel.TextColor3 = Color3.fromRGB(148, 163, 184)
		return
	end
	local center = Config.HomePos and Config.HomePos.Position
	if not center then
		local root = getRoot()
		center = root and root.Position
	end
	if not center then return end

	local nearest, nearestDist, count = nil, math.huge, 0
	for _, plr in ipairs(Players:GetPlayers()) do
		if plr ~= LocalPlayer then
			local proot = getTargetRoot(plr)
			if proot then
				local d = (proot.Position - center).Magnitude
				if d <= Config.AlertRadius then
					count += 1
					if d < nearestDist then
						nearest, nearestDist = plr, d
					end
				end
			end
		end
	end
	if nearest then
		alertLabel.TextColor3 = Color3.fromRGB(248, 113, 113)
		alertLabel.Text = string.format("%d near %s: %s (%dm)",
			count, Config.HomePos and "base" or "you", nearest.Name, math.floor(nearestDist))
	else
		alertLabel.TextColor3 = Color3.fromRGB(52, 211, 153)
		alertLabel.Text = "Clear within " .. Config.AlertRadius .. "m"
	end
end

--------------------------------------------------------------------------------
-- ESP
--------------------------------------------------------------------------------
local espFolder = Instance.new("Folder")
espFolder.Name = "r5k_ESP"
espFolder.Parent = guiParent

local espData = {}

local function espColor(plr)
	if plr.Team and plr.TeamColor then
		return plr.TeamColor.Color
	end
	return Color3.fromRGB(248, 113, 113)
end

local function clearESPInstances(d)
	if d.hl then pcall(function() d.hl:Destroy() end) d.hl = nil end
	if d.bb then pcall(function() d.bb:Destroy() end) d.bb = nil end
	d.lbl, d.hum, d.hrp = nil, nil, nil
end

local function attachESP(plr, d, char)
	clearESPInstances(d)
	d.char = char
	task.spawn(function()
		local hrp = char:WaitForChild("HumanoidRootPart", 10)
		local hum = char:FindFirstChildOfClass("Humanoid") or char:WaitForChild("Humanoid", 10)
		if not (hrp and hum) or unloaded then return end
		if espData[plr] ~= d or d.char ~= char then return end

		local color = espColor(plr)

		local hl = Instance.new("Highlight")
		hl.Adornee = char
		hl.FillColor = color
		hl.OutlineColor = Color3.new(1, 1, 1)
		hl.FillTransparency = Config.ShowFill and 0.65 or 1
		hl.OutlineTransparency = 0
		hl.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
		hl.Parent = espFolder

		local bb = Instance.new("BillboardGui")
		bb.Adornee = hrp
		bb.AlwaysOnTop = true
		bb.LightInfluence = 0
		bb.ResetOnSpawn = false
		bb.Size = UDim2.fromOffset(190, 50)
		bb.StudsOffsetWorldSpace = Vector3.new(0, 3.3, 0)
		bb.Parent = espFolder

		local lbl = Instance.new("TextLabel")
		lbl.BackgroundTransparency = 1
		lbl.Size = UDim2.fromScale(1, 1)
		lbl.Font = Enum.Font.GothamBold
		lbl.TextSize = 12
		lbl.RichText = true
		lbl.TextColor3 = color
		lbl.TextStrokeTransparency = 0.35
		lbl.Text = ""
		lbl.Parent = bb

		d.hl, d.bb, d.lbl, d.hum, d.hrp = hl, bb, lbl, hum, hrp
	end)
end

local function destroyESP(plr)
	local d = espData[plr]
	if not d then return end
	espData[plr] = nil
	if d.charConn then d.charConn:Disconnect() end
	clearESPInstances(d)
end

local function createESP(plr)
	if plr == LocalPlayer or espData[plr] then return end
	local d = {}
	espData[plr] = d
	d.charConn = plr.CharacterAdded:Connect(function(char)
		attachESP(plr, d, char)
	end)
	if plr.Character then
		attachESP(plr, d, plr.Character)
	end
end

local function setESPEnabled(on)
	Config.ESPEnabled = on
	if on then
		for _, plr in ipairs(Players:GetPlayers()) do
			createESP(plr)
		end
	else
		for plr in pairs(espData) do
			destroyESP(plr)
		end
	end
end

local function refreshESPFill()
	for _, d in pairs(espData) do
		if d.hl then
			d.hl.FillTransparency = Config.ShowFill and 0.65 or 1
		end
	end
end

local function updateESPText()
	if not Config.ESPEnabled then return end
	local myRoot = getRoot()
	for plr, d in pairs(espData) do
		local lbl, hum, hrp = d.lbl, d.hum, d.hrp
		if lbl and hum and hrp and hrp.Parent then
			local lines = {}
			if Config.ShowName then
				lines[#lines + 1] = plr.DisplayName ~= plr.Name
					and (plr.DisplayName .. " (@" .. plr.Name .. ")")
					or plr.Name
			end
			if Config.ShowDistance and myRoot then
				lines[#lines + 1] = string.format("[%dm]", math.floor((hrp.Position - myRoot.Position).Magnitude))
			end
			if Config.ShowHealth then
				local maxHp = hum.MaxHealth
				local frac = maxHp > 0 and math.clamp(hum.Health / maxHp, 0, 1) or 0
				lines[#lines + 1] = string.format(
					'<font color="#%s">%d/%d HP</font>',
					Color3.fromHSV(frac * 0.33, 0.9, 1):ToHex(),
					math.ceil(hum.Health),
					math.ceil(maxHp)
				)
			end
			lbl.Text = table.concat(lines, "\n")
		end
	end
end

track(Players.PlayerAdded:Connect(function(plr)
	if Config.ESPEnabled then
		createESP(plr)
	end
end))
track(Players.PlayerRemoving:Connect(destroyESP))

--------------------------------------------------------------------------------
-- Auto Roll + Auto Buy + Stop on Rarity (PetDefender logic)
--------------------------------------------------------------------------------
local rollPrompts = {}
local buyPrompts = {}

local function considerPrompt(inst)
	if not inst:IsA("ProximityPrompt") then return end
	local act = string.lower(inst.ActionText or "")
	local obj = string.lower(inst.ObjectText or "")
	if act == string.lower(Config.RollPromptText) then
		rollPrompts[inst] = true
	end
	for _, kw in ipairs(Config.BuyKeywords) do
		if string.find(act, kw, 1, true) or string.find(obj, kw, 1, true) then
			buyPrompts[inst] = true
			break
		end
	end
end

for _, inst in ipairs(Workspace:GetDescendants()) do
	considerPrompt(inst)
end
track(Workspace.DescendantAdded:Connect(considerPrompt))
track(Workspace.DescendantRemoving:Connect(function(inst)
	rollPrompts[inst] = nil
	buyPrompts[inst] = nil
end))

local function promptPosition(prompt)
	local p = prompt.Parent
	if p and p:IsA("BasePart") then return p.Position end
	if p and p:IsA("Attachment") then return p.WorldPosition end
end

local function hasBuyCategoryEnabled()
	for _, v in pairs(Config.BuyCategories) do
		if v then return true end
	end
	return false
end

local function matchesBuyCategory(desc)
	if not hasBuyCategoryEnabled() then return true end
	local low = string.lower(desc or "")
	for catName, enabled in pairs(Config.BuyCategories) do
		if enabled then
			local kws = CategoryKeywords[catName]
			if kws then
				for _, kw in ipairs(kws) do
					if string.find(low, kw, 1, true) then
						return true
					end
				end
			end
		end
	end
	return false
end

local function rollOnce()
	if Config.RollRemotePath then
		local remote = resolvePath(Config.RollRemotePath)
		if not remote then return false, "RollRemotePath not found" end
		if Config.RollRemoteArgs == nil then return false, "RollRemoteArgs unset" end
		local args = Config.RollRemoteArgs
		if remote:IsA("RemoteEvent") then
			remote:FireServer(table.unpack(args))
			State.rollsCount += 1
			refreshFooterCounts()
			return true, "remote fired"
		end
		if remote:IsA("RemoteFunction") then
			task.spawn(function() remote:InvokeServer(table.unpack(args)) end)
			State.rollsCount += 1
			refreshFooterCounts()
			return true, "remote invoked"
		end
		return false, "path is not a remote"
	end

	if type(fireproximityprompt) ~= "function" then
		return false, "executor lacks fireproximityprompt"
	end
	local root = getRoot()
	if not root then
		return false, "no character"
	end

	local best, bestDist
	for prompt in pairs(rollPrompts) do
		if prompt.Parent and prompt.Enabled then
			local pos = promptPosition(prompt)
			if pos and finiteVec(pos) then
				local d = (pos - root.Position).Magnitude
				if d <= prompt.MaxActivationDistance and (not bestDist or d < bestDist) then
					best, bestDist = prompt, d
				end
			end
		end
	end
	if not best then
		return false, "no Roll prompt in range"
	end

	local ok = pcall(fireproximityprompt, best)
	if ok then
		State.rollsCount += 1
		refreshFooterCounts()
		return true, "rolled"
	end
	return false, "prompt error"
end

local function buyOnce()
	if os.clock() - State.lastBuy < Config.BuyDelay then
		return false, "buy cooldown"
	end
	State.lastBuy = os.clock()

	if type(fireproximityprompt) ~= "function" then
		return false, "no fireproximityprompt"
	end
	local root = getRoot()
	if not root then
		return false, "no character"
	end

	local best, bestDist
	for prompt in pairs(buyPrompts) do
		if prompt.Parent and prompt.Enabled then
			local p, gp = prompt.Parent, prompt.Parent and prompt.Parent.Parent
			local desc = table.concat({
				p and p.Name or "",
				gp and gp.Name or "",
				prompt.ObjectText or "",
				prompt.ActionText or "",
			}, " ")
			if matchesBuyCategory(desc) then
				local pos = promptPosition(prompt)
				if pos and finiteVec(pos) then
					local d = (pos - root.Position).Magnitude
					if d <= math.max(prompt.MaxActivationDistance, Config.BuyRange) and (not bestDist or d < bestDist) then
						best, bestDist = prompt, d
					end
				end
			end
		end
	end
	if not best then
		return false, "no Buy prompt in range"
	end

	local ok = pcall(fireproximityprompt, best)
	if ok then
		State.buysCount += 1
		refreshFooterCounts()
		return true, "bought"
	end
	return false, "buy prompt error"
end

local function normalize(text)
	text = string.gsub(text or "", "<[^>]+>", "")
	return string.lower((string.gsub(text, "[^%a]", "")))
end

local function isRareText(text)
	local n = normalize(text)
	if stopSet[n] then return true end
	if Config.StopSubstring then
		for r in pairs(stopSet) do
			if string.find(n, r, 1, true) then return true end
		end
	end
	return false
end

local candidates, ignored, seenSince = {}, {}, {}

local function labelShown(label)
	if not (label and label.Parent) or label.TextTransparency >= 0.95 then return false end
	local o = label
	while o do
		if o:IsA("GuiObject") and not o.Visible then return false end
		if o:IsA("CanvasGroup") and o.GroupTransparency >= 0.95 then return false end
		if o:IsA("LayerCollector") then return o.Enabled end
		o = o.Parent
	end
	return false
end

local function labelWorldPos(label)
	local g = label:FindFirstAncestorWhichIsA("LayerCollector")
	if not g or not (g:IsA("BillboardGui") or g:IsA("SurfaceGui")) then return nil end
	local a = g.Adornee or g.Parent
	if a and a:IsA("BasePart") then return a.Position end
	if a and a:IsA("Attachment") then return a.WorldPosition end
end

local function tagRevealing(label)
	local g = label:FindFirstAncestorWhichIsA("BillboardGui") or label:FindFirstAncestorWhichIsA("SurfaceGui")
	if not g then return false end
	for _, o in ipairs(g:GetDescendants()) do
		if o:IsA("TextLabel") and string.find(o.Text, Config.RevealPlaceholder, 1, true) and labelShown(o) then
			return true
		end
	end
	return false
end

local function considerLabel(inst)
	if not (inst:IsA("TextLabel") or inst:IsA("TextButton")) then return end
	if labelConns[inst] then return end
	local function onText()
		if Config.Debug and (inst.Name == "Rarity" or isRareText(inst.Text)) then
			print(("[r5k menu v0.4] %.2f %s = %q"):format(os.clock(), inst:GetFullName(), inst.Text))
		end
		if isRareText(inst.Text) then
			candidates[inst] = true
			ignored[inst] = nil
		else
			candidates[inst] = nil
		end
	end
	labelConns[inst] = inst:GetPropertyChangedSignal("Text"):Connect(onText)
	onText()
end

local function forgetLabel(inst)
	candidates[inst], ignored[inst] = nil, nil
	local c = labelConns[inst]
	if c then
		c:Disconnect()
		labelConns[inst] = nil
	end
end

local function watchRoot(root)
	for _, inst in ipairs(root:GetDescendants()) do
		considerLabel(inst)
	end
	track(root.DescendantAdded:Connect(considerLabel))
	track(root.DescendantRemoving:Connect(forgetLabel))
end

watchRoot(Workspace)
if Config.WatchPlayerGui then
	local pg = LocalPlayer:FindFirstChildOfClass("PlayerGui")
	if pg then watchRoot(pg) end
end

snapshotBaseline = function()
	for label in pairs(candidates) do
		ignored[label] = true
	end
end

local function onRareFound(label)
	State.autoRoll = false
	if Config.StopOnAutoBuyRare then
		State.autoBuy = false
	end
	if painters.autoRoll then painters.autoRoll() end
	if painters.autoBuy then painters.autoBuy() end
	rollMsg = ("STOPPED on '%s'"):format(tostring(label.Text))
	setStatus(rollMsg)
	pcall(function()
		StarterGui:SetCore("SendNotification", {
			Title = "r5k menu v0.4",
			Text = "Rare roll: " .. tostring(label.Text),
			Duration = 8,
		})
	end)
end

local function checkCandidates()
	local watching = (State.autoRoll or (State.autoBuy and Config.StopOnAutoBuyRare)) and State.stopOnRare
	if not watching then
		State.rarePending = false
		return
	end
	local root = getRoot()
	local pending = false
	for label in pairs(candidates) do
		local live = false
		if not label.Parent then
			candidates[label], seenSince[label] = nil, nil
		elseif not ignored[label] and labelShown(label) and isRareText(label.Text) then
			live = true
			if not label:FindFirstAncestorWhichIsA("PlayerGui") then
				local pos = labelWorldPos(label)
				if pos and root and finiteVec(pos) then
					live = (pos - root.Position).Magnitude <= Config.StopRadius
				end
			end
			if live and tagRevealing(label) then
				live = false
			end
		end
		if live then
			local t0 = seenSince[label] or os.clock()
			seenSince[label] = t0
			if os.clock() - t0 >= Config.StopConfirmSeconds then
				State.rarePending = false
				onRareFound(label)
				return
			end
			pending = true
		else
			seenSince[label] = nil
		end
	end
	State.rarePending = pending
end

--------------------------------------------------------------------------------
-- GUI
--------------------------------------------------------------------------------
local function buildGUI()
	if not guiParent then return end

	local C = {
		bg = Color3.fromRGB(11, 14, 22),
		panel = Color3.fromRGB(17, 22, 35),
		card = Color3.fromRGB(23, 30, 47),
		cardAlt = Color3.fromRGB(28, 36, 56),
		btn = Color3.fromRGB(33, 43, 67),
		border = Color3.fromRGB(56, 76, 118),
		accent = Color3.fromRGB(56, 189, 248),
		accentSoft = Color3.fromRGB(22, 56, 84),
		green = Color3.fromRGB(52, 211, 153),
		red = Color3.fromRGB(248, 113, 113),
		text = Color3.fromRGB(241, 245, 249),
		muted = Color3.fromRGB(148, 163, 184),
		onBg = Color3.fromRGB(20, 92, 62),
		onFg = Color3.fromRGB(134, 239, 172),
		offBg = Color3.fromRGB(48, 52, 66),
		offFg = Color3.fromRGB(203, 213, 225),
	}

	local sg = Instance.new("ScreenGui")
	sg.Name = "r5k_v04"
	sg.ResetOnSpawn = false
	sg.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	sg.DisplayOrder = 99999
	sg.Parent = guiParent
	gui = sg

	local mb = Instance.new("TextButton")
	mb.Size = UDim2.fromOffset(158, 34)
	mb.Position = UDim2.fromOffset(16, 16)
	mb.BackgroundColor3 = C.panel
	mb.TextColor3 = C.accent
	mb.Font = Enum.Font.GothamBold
	mb.TextSize = 12
	mb.Text = "[ + ] r5k menu v0.4"
	mb.Visible = false
	mb.Parent = sg
	Instance.new("UICorner", mb).CornerRadius = UDim.new(0, 8)
	local ms = Instance.new("UIStroke", mb)
	ms.Color = C.border
	ms.Thickness = 1
	miniBtn = mb

	local win = Instance.new("Frame")
	win.Size = UDim2.fromOffset(610, 450)
	win.Position = UDim2.fromOffset(42, 46)
	win.BackgroundColor3 = C.bg
	win.BorderSizePixel = 0
	win.Active = true
	win.Parent = sg
	Instance.new("UICorner", win).CornerRadius = UDim.new(0, 10)
	local ws = Instance.new("UIStroke", win)
	ws.Color = C.border
	ws.Thickness = 1.2
	winFrame = win

	local top = Instance.new("Frame")
	top.Size = UDim2.new(1, 0, 0, 42)
	top.BackgroundColor3 = C.panel
	top.BorderSizePixel = 0
	top.Active = true
	top.Parent = win
	Instance.new("UICorner", top).CornerRadius = UDim.new(0, 10)

	local topFix = Instance.new("Frame")
	topFix.Size = UDim2.new(1, 0, 0, 10)
	topFix.Position = UDim2.new(0, 0, 1, -10)
	topFix.BackgroundColor3 = C.panel
	topFix.BorderSizePixel = 0
	topFix.Parent = top

	local badge = Instance.new("Frame")
	badge.Size = UDim2.fromOffset(8, 8)
	badge.Position = UDim2.fromOffset(14, 17)
	badge.BackgroundColor3 = C.green
	badge.BorderSizePixel = 0
	badge.Parent = top
	Instance.new("UICorner", badge).CornerRadius = UDim.new(1, 0)

	local title = Instance.new("TextLabel")
	title.Size = UDim2.new(1, -110, 1, 0)
	title.Position = UDim2.fromOffset(30, 0)
	title.BackgroundTransparency = 1
	title.Font = Enum.Font.GothamBold
	title.TextSize = 13
	title.TextXAlignment = Enum.TextXAlignment.Left
	title.TextColor3 = C.text
	title.Text = "r5k menu v0.4"
	title.Parent = top

	local subTitle = Instance.new("TextLabel")
	subTitle.Size = UDim2.new(0, 180, 1, 0)
	subTitle.Position = UDim2.new(1, -252, 0, 0)
	subTitle.BackgroundTransparency = 1
	subTitle.Font = Enum.Font.Code
	subTitle.TextSize = 11
	subTitle.TextXAlignment = Enum.TextXAlignment.Right
	subTitle.TextColor3 = C.muted
	subTitle.Text = "ROLL + BUY + MOVE + EVADE"
	subTitle.Parent = top

	local minB = Instance.new("TextButton")
	minB.Size = UDim2.fromOffset(28, 26)
	minB.Position = UDim2.new(1, -64, 0.5, -13)
	minB.BackgroundColor3 = C.btn
	minB.TextColor3 = C.text
	minB.Font = Enum.Font.GothamBold
	minB.TextSize = 13
	minB.Text = "-"
	minB.Parent = top
	Instance.new("UICorner", minB).CornerRadius = UDim.new(0, 6)

	local clsB = Instance.new("TextButton")
	clsB.Size = UDim2.fromOffset(28, 26)
	clsB.Position = UDim2.new(1, -32, 0.5, -13)
	clsB.BackgroundColor3 = Color3.fromRGB(110, 34, 42)
	clsB.TextColor3 = C.text
	clsB.Font = Enum.Font.GothamBold
	clsB.TextSize = 12
	clsB.Text = "X"
	clsB.Parent = top
	Instance.new("UICorner", clsB).CornerRadius = UDim.new(0, 6)

	do
		local drag, sInp, sPos
		track(top.InputBegan:Connect(function(i)
			if i.UserInputType == Enum.UserInputType.MouseButton1 or i.UserInputType == Enum.UserInputType.Touch then
				drag, sInp, sPos = true, i.Position, win.Position
			end
		end))
		track(UserInputService.InputChanged:Connect(function(i)
			if drag and (i.UserInputType == Enum.UserInputType.MouseMovement or i.UserInputType == Enum.UserInputType.Touch) then
				local d = i.Position - sInp
				win.Position = UDim2.fromOffset(sPos.X.Offset + d.X, sPos.Y.Offset + d.Y)
			end
		end))
		track(UserInputService.InputEnded:Connect(function(i)
			if i.UserInputType == Enum.UserInputType.MouseButton1 or i.UserInputType == Enum.UserInputType.Touch then
				drag = false
			end
		end))
	end

	track(minB.MouseButton1Click:Connect(function()
		State.minimized = true
		win.Visible = false
		mb.Visible = true
	end))
	track(mb.MouseButton1Click:Connect(function()
		State.minimized = false
		mb.Visible = false
		win.Visible = true
	end))
	track(clsB.MouseButton1Click:Connect(function()
		if type(env.__R5K_MENU) == "table" and type(env.__R5K_MENU.Unload) == "function" then
			env.__R5K_MENU.Unload()
		end
	end))

	local side = Instance.new("Frame")
	side.Size = UDim2.fromOffset(132, 450 - 42 - 30)
	side.Position = UDim2.fromOffset(0, 42)
	side.BackgroundColor3 = C.panel
	side.BorderSizePixel = 0
	side.Parent = win
	Instance.new("UIListLayout", side).Padding = UDim.new(0, 6)
	local sp = Instance.new("UIPadding", side)
	sp.PaddingTop, sp.PaddingLeft, sp.PaddingRight = UDim.new(0, 10), UDim.new(0, 8), UDim.new(0, 8)

	local body = Instance.new("Frame")
	body.Size = UDim2.fromOffset(610 - 132, 450 - 42 - 30)
	body.Position = UDim2.fromOffset(132, 42)
	body.BackgroundTransparency = 1
	body.Parent = win

	local foot = Instance.new("Frame")
	foot.Size = UDim2.new(1, 0, 0, 30)
	foot.Position = UDim2.new(0, 0, 1, -30)
	foot.BackgroundColor3 = C.panel
	foot.BorderSizePixel = 0
	foot.Parent = win
	Instance.new("UICorner", foot).CornerRadius = UDim.new(0, 10)

	statusLabel = Instance.new("TextLabel")
	statusLabel.Size = UDim2.new(0.60, -10, 1, 0)
	statusLabel.Position = UDim2.fromOffset(12, 0)
	statusLabel.BackgroundTransparency = 1
	statusLabel.Font = Enum.Font.Code
	statusLabel.TextSize = 11
	statusLabel.TextXAlignment = Enum.TextXAlignment.Left
	statusLabel.TextColor3 = C.accent
	statusLabel.Text = "idle"
	statusLabel.Parent = foot

	rollsLabel = Instance.new("TextLabel")
	rollsLabel.Size = UDim2.new(0.20, 0, 1, 0)
	rollsLabel.Position = UDim2.new(0.60, 0, 0, 0)
	rollsLabel.BackgroundTransparency = 1
	rollsLabel.Font = Enum.Font.Code
	rollsLabel.TextSize = 11
	rollsLabel.TextXAlignment = Enum.TextXAlignment.Right
	rollsLabel.TextColor3 = C.green
	rollsLabel.Text = "rolls: 0"
	rollsLabel.Parent = foot

	buysLabel = Instance.new("TextLabel")
	buysLabel.Size = UDim2.new(0.20, -12, 1, 0)
	buysLabel.Position = UDim2.new(0.80, 0, 0, 0)
	buysLabel.BackgroundTransparency = 1
	buysLabel.Font = Enum.Font.Code
	buysLabel.TextSize = 11
	buysLabel.TextXAlignment = Enum.TextXAlignment.Right
	buysLabel.TextColor3 = C.text
	buysLabel.Text = "buy: 0"
	buysLabel.Parent = foot

	local pages, pBtns = {}, {}
	local function addPage(name, ord)
		local sf = Instance.new("ScrollingFrame")
		sf.Size = UDim2.fromScale(1, 1)
		sf.BackgroundTransparency = 1
		sf.BorderSizePixel = 0
		sf.ScrollBarThickness = 4
		sf.CanvasSize = UDim2.fromOffset(0, 0)
		sf.AutomaticCanvasSize = Enum.AutomaticSize.Y
		sf.Visible = false
		sf.Parent = body
		Instance.new("UIListLayout", sf).Padding = UDim.new(0, 6)
		local pd = Instance.new("UIPadding", sf)
		pd.PaddingTop, pd.PaddingLeft, pd.PaddingRight, pd.PaddingBottom = UDim.new(0, 10), UDim.new(0, 10), UDim.new(0, 10), UDim.new(0, 10)

		local b = Instance.new("TextButton")
		b.LayoutOrder = ord
		b.Size = UDim2.new(1, 0, 0, 32)
		b.BackgroundColor3 = C.btn
		b.TextColor3 = C.muted
		b.Font = Enum.Font.GothamBold
		b.TextSize = 11
		b.Text = name
		b.Parent = side
		Instance.new("UICorner", b).CornerRadius = UDim.new(0, 6)

		track(b.MouseButton1Click:Connect(function()
			State.activeTab = name
			for k, p in pairs(pages) do
				p.Visible = (k == name)
				pBtns[k].BackgroundColor3 = (k == name) and C.accentSoft or C.btn
				pBtns[k].TextColor3 = (k == name) and C.accent or C.muted
			end
		end))
		pages[name], pBtns[name] = sf, b
		return sf
	end

	local function addToggle(parent, txt, getV, setV, pKey)
		local row = Instance.new("Frame")
		row.Size = UDim2.new(1, 0, 0, 34)
		row.BackgroundColor3 = C.card
		row.BorderSizePixel = 0
		row.Parent = parent
		Instance.new("UICorner", row).CornerRadius = UDim.new(0, 7)

		local l = Instance.new("TextLabel")
		l.Size = UDim2.new(1, -78, 1, 0)
		l.Position = UDim2.fromOffset(12, 0)
		l.BackgroundTransparency = 1
		l.Font = Enum.Font.GothamMedium
		l.TextSize = 12
		l.TextXAlignment = Enum.TextXAlignment.Left
		l.TextColor3 = C.text
		l.Text = txt
		l.Parent = row

		local b = Instance.new("TextButton")
		b.Size = UDim2.fromOffset(56, 24)
		b.Position = UDim2.new(1, -64, 0.5, -12)
		b.Font = Enum.Font.GothamBold
		b.TextSize = 11
		b.Parent = row
		Instance.new("UICorner", b).CornerRadius = UDim.new(0, 6)

		local function paint()
			local v = getV() and true or false
			b.BackgroundColor3 = v and C.onBg or C.offBg
			b.TextColor3 = v and C.onFg or C.offFg
			b.Text = v and "ON" or "OFF"
		end
		paint()
		if pKey then painters[pKey] = paint end
		track(b.MouseButton1Click:Connect(function()
			setV(not (getV() and true or false))
			paint()
		end))
	end

	local function addNumber(parent, txt, getV, setV, minV, maxV, step)
		local row = Instance.new("Frame")
		row.Size = UDim2.new(1, 0, 0, 34)
		row.BackgroundColor3 = C.card
		row.BorderSizePixel = 0
		row.Parent = parent
		Instance.new("UICorner", row).CornerRadius = UDim.new(0, 7)

		local l = Instance.new("TextLabel")
		l.Size = UDim2.new(1, -162, 1, 0)
		l.Position = UDim2.fromOffset(12, 0)
		l.BackgroundTransparency = 1
		l.Font = Enum.Font.GothamMedium
		l.TextSize = 12
		l.TextXAlignment = Enum.TextXAlignment.Left
		l.TextColor3 = C.text
		l.Text = txt
		l.Parent = row

		local box = Instance.new("TextBox")
		box.Size = UDim2.fromOffset(66, 24)
		box.Position = UDim2.new(1, -144, 0.5, -12)
		box.BackgroundColor3 = C.btn
		box.TextColor3 = C.accent
		box.Font = Enum.Font.Code
		box.TextSize = 11
		box.Text = tostring(getV())
		box.ClearTextOnFocus = false
		box.Parent = row
		Instance.new("UICorner", box).CornerRadius = UDim.new(0, 5)

		local minusB = Instance.new("TextButton")
		minusB.Size = UDim2.fromOffset(30, 24)
		minusB.Position = UDim2.new(1, -72, 0.5, -12)
		minusB.BackgroundColor3 = C.btn
		minusB.TextColor3 = C.text
		minusB.Font = Enum.Font.GothamBold
		minusB.TextSize = 12
		minusB.Text = "-"
		minusB.Parent = row
		Instance.new("UICorner", minusB).CornerRadius = UDim.new(0, 5)

		local plusB = Instance.new("TextButton")
		plusB.Size = UDim2.fromOffset(30, 24)
		plusB.Position = UDim2.new(1, -38, 0.5, -12)
		plusB.BackgroundColor3 = C.btn
		plusB.TextColor3 = C.text
		plusB.Font = Enum.Font.GothamBold
		plusB.TextSize = 12
		plusB.Text = "+"
		plusB.Parent = row
		Instance.new("UICorner", plusB).CornerRadius = UDim.new(0, 5)

		local st = step or 2
		local function commit(val)
			local n = tonumber(val)
			if n and n == n then
				n = math.clamp(n, minV, maxV)
				setV(n)
				box.Text = string.format(st < 1 and "%.2f" or "%d", n)
			else
				box.Text = tostring(getV())
			end
		end

		track(box.FocusLost:Connect(function() commit(box.Text) end))
		track(minusB.MouseButton1Click:Connect(function() commit(tonumber(box.Text) - st) end))
		track(plusB.MouseButton1Click:Connect(function() commit(tonumber(box.Text) + st) end))
		return box
	end

	local function addAction(parent, txt, cb, accent)
		local b = Instance.new("TextButton")
		b.Size = UDim2.new(1, 0, 0, 32)
		b.BackgroundColor3 = accent and C.accentSoft or C.btn
		b.TextColor3 = accent and C.accent or C.text
		b.Font = Enum.Font.GothamBold
		b.TextSize = 12
		b.Text = txt
		b.Parent = parent
		Instance.new("UICorner", b).CornerRadius = UDim.new(0, 7)
		track(b.MouseButton1Click:Connect(function() if cb then cb() end end))
		return b
	end

	local function addInfo(parent, txt, col)
		local l = Instance.new("TextLabel")
		l.Size = UDim2.new(1, 0, 0, 28)
		l.BackgroundColor3 = C.cardAlt
		l.Font = Enum.Font.Code
		l.TextSize = 11
		l.TextColor3 = col or C.muted
		l.TextWrapped = true
		l.Text = "  " .. txt
		l.TextXAlignment = Enum.TextXAlignment.Left
		l.Parent = parent
		Instance.new("UICorner", l).CornerRadius = UDim.new(0, 7)
		return l
	end

	local pRoll   = addPage("AUTO ROLL", 1)
	local pMove   = addPage("MOVE", 2)
	local pEvade  = addPage("EVADE / TP", 3)
	local pBypass = addPage("BYPASS", 4)
	local pEsp    = addPage("ESP", 5)

	-- AUTO ROLL + AUTO BUY + RARITY CHIPS
	addToggle(pRoll, "Auto Roll", function() return State.autoRoll end, function(v)
		State.autoRoll = v
		if v then snapshotBaseline() end
	end, "autoRoll")
	addToggle(pRoll, "Auto Buy", function() return State.autoBuy end, function(v)
		State.autoBuy = v
		if v then snapshotBaseline() end
	end, "autoBuy")
	addToggle(pRoll, "Auto Buy during Auto Roll", function() return Config.AutoBuyWithRoll end, function(v) Config.AutoBuyWithRoll = v end)
	addToggle(pRoll, "Stop on rarity", function() return State.stopOnRare end, function(v) State.stopOnRare = v end)
	addToggle(pRoll, "Stop Auto Buy on rarity", function() return Config.StopOnAutoBuyRare end, function(v) Config.StopOnAutoBuyRare = v end)

	local chipHolder = Instance.new("Frame")
	chipHolder.Size = UDim2.new(1, 0, 0, 62)
	chipHolder.BackgroundColor3 = C.card
	chipHolder.BorderSizePixel = 0
	chipHolder.Parent = pRoll
	Instance.new("UICorner", chipHolder).CornerRadius = UDim.new(0, 7)

	local chips = {
		{ "Legendary", "legendary" },
		{ "Mythical",  "mythical"  },
		{ "Godly",     "godly"     },
		{ "Secret",    "secret"    },
		{ "Divine",    "divine"    },
	}
	for i, c in ipairs(chips) do
		local col = (i - 1) % 3
		local row = math.floor((i - 1) / 3)
		local b = Instance.new("TextButton")
		b.Size = UDim2.new(0.315, 0, 0, 23)
		b.Position = UDim2.new(0.015 + col * 0.325, 0, 0, 6 + row * 28)
		b.Font = Enum.Font.GothamBold
		b.TextSize = 11
		b.TextColor3 = C.text
		b.Parent = chipHolder
		Instance.new("UICorner", b).CornerRadius = UDim.new(0, 6)
		local function paintChip()
			local active = stopSet[c[2]] == true
			b.BackgroundColor3 = active and C.onBg or C.offBg
			b.TextColor3 = active and C.onFg or C.offFg
			b.Text = c[1]
		end
		paintChip()
		track(b.Activated:Connect(function()
			stopSet[c[2]] = (not stopSet[c[2]]) or nil
			paintChip()
		end))
	end

	addToggle(pRoll, "Filter Buy: Walls & Laser Doors", function() return Config.BuyCategories["Walls and Laser Doors"] end, function(v)
		Config.BuyCategories["Walls and Laser Doors"] = v
	end)
	addToggle(pRoll, "Filter Buy: Defenses", function() return Config.BuyCategories["Defenses"] end, function(v)
		Config.BuyCategories["Defenses"] = v
	end)
	addNumber(pRoll, "Roll delay (s)", function() return Config.RollDelay end, function(v) Config.RollDelay = v end, 0.1, 30, 0.1)
	addNumber(pRoll, "Buy delay (s)", function() return Config.BuyDelay end, function(v) Config.BuyDelay = v end, 0.1, 30, 0.1)
	addNumber(pRoll, "Stop confirm (s)", function() return Config.StopConfirmSeconds end, function(v) Config.StopConfirmSeconds = v end, 0.05, 5, 0.1)
	addNumber(pRoll, "Stop radius", function() return Config.StopRadius end, function(v) Config.StopRadius = v end, 10, 250, 10)
	addAction(pRoll, "ROLL ONCE", function()
		local _, msg = rollOnce()
		rollMsg = tostring(msg)
		setStatus("roll: " .. rollMsg)
	end, true)
	addAction(pRoll, "BUY ONCE", function()
		local _, msg = buyOnce()
		setStatus("buy: " .. tostring(msg))
	end)

	-- MOVE
	addToggle(pMove, "Speed Boost", function() return Config.SpeedEnabled end, function(v)
		Config.SpeedEnabled = v
		if not v then restoreSpeedAndJump() applySpeedAndJump() end
	end)
	addNumber(pMove, "WalkSpeed", function() return Config.Speed end, function(v) Config.Speed = v end, 8, 200, 4)

	addToggle(pMove, "Jump Boost", function() return Config.JumpBoostEnabled end, function(v)
		Config.JumpBoostEnabled = v
		if not v then restoreSpeedAndJump() applySpeedAndJump() end
	end)
	addNumber(pMove, "JumpPower", function() return Config.JumpPower end, function(v) Config.JumpPower = v end, 20, 250, 5)
	addToggle(pMove, "Auto Jump", function() return Config.AutoJumpEnabled end, function(v) Config.AutoJumpEnabled = v end)

	addToggle(pMove, "Vertical [E = UP / Q = DOWN]", function() return Config.VerticalEnabled end, function(v) Config.VerticalEnabled = v end)
	addNumber(pMove, "VerticalSpeed", function() return Config.VerticalSpeed end, function(v) Config.VerticalSpeed = v end, 5, 250, 6)

	addToggle(pMove, "NoClip", function() return Config.NoclipEnabled end, function(v)
		Config.NoclipEnabled = v
		if not v then restoreNoclip() end
	end)

	addToggle(pMove, "Floor / Water Walk", function() return Config.FloorEnabled end, function(v) setFloorEnabled(v) end)
	floorYBox = addNumber(pMove, "Floor Y", function() return Config.FloorY or 0 end, function(v) Config.FloorY = v end, -500, 5000, 2)
	addToggle(pMove, "God Mode (Client)", function() return Config.GodEnabled end, function(v)
		Config.GodEnabled = v
		if not v then restoreGod() end
	end)

	-- EVADE / TP
	addToggle(pEvade, "Long-Range Evade", function() return Config.EvadeEnabled end, function(v) Config.EvadeEnabled = v end)
	addNumber(pEvade, "Evade Detect (m)", function() return Config.EvadeRadius end, function(v) Config.EvadeRadius = v end, 10, 180, 5)
	addNumber(pEvade, "Safe Distance (m)", function() return Config.EvadeDistance end, function(v) Config.EvadeDistance = v end, 25, 250, 10)

	targetLabel = addInfo(pEvade, "no target", C.accent)
	addAction(pEvade, "PREV TARGET (<)", function() cycleTarget(-1) end)
	addAction(pEvade, "NEXT TARGET (>)", function() cycleTarget(1) end)
	addAction(pEvade, "TP TO TARGET", function()
		local ok, msg = teleportToTarget(CFrame.new(0, 0, 3))
		setStatus(ok and "TP to target: ok" or msg)
	end)
	addAction(pEvade, "SAVE HOME", function()
		setStatus(saveHome() and "Home saved" or "No root")
	end)
	addAction(pEvade, "GO HOME", function()
		local ok, msg = goHome()
		setStatus(ok and "Home TP: ok" or msg)
	end)
	alertLabel = addInfo(pEvade, "Alert: OFF", C.muted)
	addToggle(pEvade, "Proximity Alert", function() return Config.AlertEnabled end, function(v) Config.AlertEnabled = v end)
	addNumber(pEvade, "Alert Radius (m)", function() return Config.AlertRadius end, function(v) Config.AlertRadius = v end, 10, 250, 10)

	-- BYPASS
	addToggle(pBypass, "Anti-AFK", function() return Config.AntiAfkEnabled end, function(v) Config.AntiAfkEnabled = v end)
	addToggle(pBypass, "Anti-Ragdoll", function() return Config.AntiRagdollEnabled end, function(v)
		Config.AntiRagdollEnabled = v
		if not v then restoreBypassStates() end
	end)
	addToggle(pBypass, "Anti-Sit", function() return Config.AntiSitEnabled end, function(v)
		Config.AntiSitEnabled = v
		if not v then restoreBypassStates() end
	end)
	droppedLabel = addInfo(pBypass, "Blocked calls: 0", C.green)
	logLabel = addInfo(pBypass, "Log empty. Toggle Log remotes ON.", C.muted)
	addToggle(pBypass, "Log Remotes", function() return blockState.logging end, function(v)
		if v and not installBlockHook() then
			setStatus("Hook unsupported on executor")
			return
		end
		blockState.logging = v
		refreshLogLabel()
	end)
	addAction(pBypass, "PREV LOG (<)", function() stepLog(-1) end)
	addAction(pBypass, "NEXT LOG (>)", function() stepLog(1) end)
	addAction(pBypass, "REPLAY SELECTED LOG", function()
		local ok, msg = replayEntry(blockState.log[logIndex])
		setStatus(ok and msg or msg)
	end)

	-- ESP
	addToggle(pEsp, "ESP Enabled", function() return Config.ESPEnabled end, function(v) setESPEnabled(v) end)
	addToggle(pEsp, "Show Name", function() return Config.ShowName end, function(v) Config.ShowName = v end)
	addToggle(pEsp, "Show Distance", function() return Config.ShowDistance end, function(v) Config.ShowDistance = v end)
	addToggle(pEsp, "Show Health", function() return Config.ShowHealth end, function(v) Config.ShowHealth = v end)
	addToggle(pEsp, "Show Fill", function() return Config.ShowFill end, function(v) Config.ShowFill = v refreshESPFill() end)

	pages[State.activeTab].Visible = true
	pBtns[State.activeTab].BackgroundColor3 = C.accentSoft
	pBtns[State.activeTab].TextColor3 = C.accent
end

buildGUI()

--------------------------------------------------------------------------------
-- Pętle i czyszczenie
--------------------------------------------------------------------------------
track(RunService.Stepped:Connect(function()
	if unloaded or not State.running then return end
	pcall(function()
		applySpeedAndJump()
		applyNoclip()
		applyVertical()
		updateFloor()
		applyGod()
		applyBypassStates()
		applyLongRangeEvade()
		updateAlert()
		updateESPText()
	end)
end))

task.spawn(function()
	while State.running and not unloaded do
		local ok, err = pcall(checkCandidates)
		if not ok then
			rollMsg = "rare check error"
			warn("[r5k menu v0.4]", err)
		end
		task.wait(0.15)
	end
end)

task.spawn(function()
	while State.running and not unloaded do
		if not State.rarePending then
			if State.autoRoll then
				local ok, _, msg = pcall(rollOnce)
				rollMsg = ok and tostring(msg) or "error (see console)"
				setStatus("roll: " .. rollMsg)
			end
			if State.autoBuy or (State.autoRoll and Config.AutoBuyWithRoll) then
				pcall(buyOnce)
			end
		end
		task.wait(math.max(0.1, math.min(Config.RollDelay, 0.25)))
	end
end)

local function unload()
	if unloaded then return end
	unloaded = true
	State.running = false
	State.autoRoll = false
	State.autoBuy = false
	Config.SpeedEnabled = false
	Config.JumpBoostEnabled = false
	Config.AutoJumpEnabled = false
	Config.NoclipEnabled = false
	Config.VerticalEnabled = false
	Config.FloorEnabled = false
	Config.GodEnabled = false
	Config.EvadeEnabled = false
	blockState.enabled = false
	blockState.logging = false

	for _, c in ipairs(connections) do pcall(function() c:Disconnect() end) end
	table.clear(connections)
	for _, c in pairs(labelConns) do pcall(function() c:Disconnect() end) end
	table.clear(labelConns)

	restoreSpeedAndJump()
	restoreNoclip()
	restoreGod()
	restoreBypassStates()
	destroyFloor()

	for plr in pairs(espData) do destroyESP(plr) end
	if espFolder then pcall(function() espFolder:Destroy() end) end
	if gui then pcall(function() gui:Destroy() end) end

	if env.__R5K_MENU == env.__R5K_SELF then
		env.__R5K_MENU = nil
	end
end

local api = { Unload = unload, Config = Config, State = State }
env.__R5K_SELF = api
env.__R5K_MENU = api
setStatus("fireproximityprompt: " .. tostring(type(fireproximityprompt) == "function"))