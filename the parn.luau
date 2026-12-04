local SCRIPT_ID = "SimpleESP_Script"
local env = (type(getgenv) == "function" and getgenv()) or _G

-- ปิดและล้างการทำงานของรอบเก่าทั้งหมดก่อนหากรันซ้ำ
if type(env[SCRIPT_ID]) == "table" and type(env[SCRIPT_ID].Cleanup) == "function" then
	pcall(env[SCRIPT_ID].Cleanup)
end

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local CollectionService = game:GetService("CollectionService")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Lighting = game:GetService("Lighting")

local localPlayer = Players.LocalPlayer
local playerGui = localPlayer:WaitForChild("PlayerGui")

-- ลบ UI เก่าออกเผื่อกรณีเคยรันเวอร์ชันก่อนหน้า
local oldGui = playerGui:FindFirstChild("SimpleESP_UI")
if oldGui then
	oldGui:Destroy()
end
local oldMarkers = playerGui:FindFirstChild("PranHub_Markers")
if oldMarkers then
	oldMarkers:Destroy()
end

-- ตรวจจับโซนปัจจุบัน (Lobby vs Pran)
local LOBBY_PLACE_ID = 82610847982078
local PRAN_PLACE_ID = 88776416366388

local function detectCurrentZone()
	if game.PlaceId == LOBBY_PLACE_ID then
		return "Lobby"
	elseif game.PlaceId == PRAN_PLACE_ID then
		return "Pran"
	end
	if workspace:FindFirstChild("Ghosts") or workspace:FindFirstChild("Animals") then
		return "Pran"
	end
	return "Lobby"
end

local currentZone = detectCurrentZone()

-- โหลดรายชื่ออาวุธประชิดจากระบบเกม (ถ้ามี)
local swordToolsMap = {}
local swordConfigTable = nil
pcall(function()
	local systems = ReplicatedStorage:FindFirstChild("Systems")
	local combat = systems and systems:FindFirstChild("Combat")
	local swordConfigMod = combat and combat:FindFirstChild("SwordConfig")
	if swordConfigMod then
		local cfg = require(swordConfigMod)
		if type(cfg) == "table" then
			swordConfigTable = cfg
			if type(cfg.Tools) == "table" then
				swordToolsMap = cfg.Tools
			end
		end
	end
end)

-- โหลด MobileActions สำหรับสั่งวิ่ง (Sprint) และ Dash ตามระบบจริงของเกม
local mobileActions = nil
pcall(function()
	local systems = ReplicatedStorage:FindFirstChild("Systems")
	local mobile = systems and systems:FindFirstChild("Mobile")
	local mod = mobile and mobile:FindFirstChild("MobileActions")
	if mod then
		mobileActions = require(mod)
	end
end)

local isScriptSprinting = false
local function setGameSprinting(enabled)
	if not mobileActions or type(mobileActions.Fire) ~= "function" then
		return
	end
	if enabled then
		if not isScriptSprinting then
			isScriptSprinting = true
			pcall(mobileActions.Fire, "Sprint", "Begin")
		end
	else
		if isScriptSprinting then
			isScriptSprinting = false
			pcall(mobileActions.Fire, "Sprint", "End")
		end
	end
end

local function triggerGameDash()
	if not mobileActions or type(mobileActions.Fire) ~= "function" then
		return
	end
	pcall(mobileActions.Fire, "Dash", "Begin")
end

-- โหลดค่า GachaConfig ของระบบ Perk (ถ้ามี)
local perkGachaCfg = {
	SingleCost = 50,
	PlusDiscount = 0.2,
	Cooldown = 3,
	MaxDistance = 20,
	NpcTag = "PerkNPC",
	CanRoll5 = true,
}
pcall(function()
	local systems = ReplicatedStorage:FindFirstChild("Systems")
	local perks = systems and systems:FindFirstChild("Perks")
	local gacha = perks and perks:FindFirstChild("Gacha")
	local cfgMod = gacha and gacha:FindFirstChild("GachaConfig")
	if cfgMod then
		local cfg = require(cfgMod)
		if type(cfg) == "table" then
			if type(cfg.Cost) == "table" and tonumber(cfg.Cost.SoulOrbs) then
				perkGachaCfg.SingleCost = tonumber(cfg.Cost.SoulOrbs)
			end
			if tonumber(cfg.PlusDiscount) then
				perkGachaCfg.PlusDiscount = tonumber(cfg.PlusDiscount)
			end
			if tonumber(cfg.Cooldown) then
				perkGachaCfg.Cooldown = tonumber(cfg.Cooldown)
			end
			if tonumber(cfg.MaxDistance) then
				perkGachaCfg.MaxDistance = tonumber(cfg.MaxDistance)
			end
			if type(cfg.NpcTag) == "string" then
				perkGachaCfg.NpcTag = cfg.NpcTag
			end
			if type(cfg.RollCounts) == "table" then
				perkGachaCfg.CanRoll5 = false
				for _, c in ipairs(cfg.RollCounts) do
					if c == 5 then
						perkGachaCfg.CanRoll5 = true
						break
					end
				end
			end
		end
	end
end)

-- ตั้งค่าสถานะเริ่มต้น
local isRunning = true
local instanceToken = {}
local state = {
	activeTab = currentZone, -- เปิดหน้าตามโซนที่อยู่ (Lobby หรือ Pran)
	enabled = true, -- Monster ESP
	campfireESP = true, -- Campfire ESP
	fullbright = false,
	passObstaclesManual = false,
	autoHeal = false,
	killAura = false,
	killAuraRange = 14,
	autoSkill = false,
	autoFireLighting = false,
	autoPossession = false,
	noFallDamage = false,
	antiKnockback = false,
	autoExitByDay = false,
	autoExitTargetDay = 5,
	autoExitOnBoss = false,
	autoExitOnFlyingGhost = false,
	autoExitPreBoss = false,
	autoExitOnBloodMoon = false,
	autoFarmAnimals = false,
	autoFarmMonsters = false,
	autoDigChests = false,
	autoChopWood = false,
	autoMineOre = false,
	autoRollPerk = false,
	autoJoinForest = false,
	selectedDifficulty = "NORMAL",
	selectedWeapon = nil,
	selectAllAnimals = true,
	selectedAnimals = {}, -- [SpeciesName] = true
	pillPos = nil, -- { x = number, y = number }
	perkTargets = {}, -- [perkId] = true (หยุดสุ่มเมื่อได้ Perk เหล่านี้)
	perkStopRarity = nil, -- หยุดเมื่อได้ระดับนี้ขึ้นไป (Rare / Epic / Legendary / Mythical)
}

-- ==========================================
-- ระบบเซฟและโหลดตั้งค่าอัตโนมัติ (รองรับทั้ง PC และมือถือ)
-- ==========================================
local configManager = {}
do
	local HttpService = game:GetService("HttpService")
	local hasWrite = (type(writefile) == "function")
	local hasRead = (type(readfile) == "function")
	local hasIsFile = (type(isfile) == "function")
	local hasFolders = (type(isfolder) == "function" and type(makefolder) == "function")
	local VALID_DIFFS = { NORMAL = true, HARD = true, NIGHTMARE = true }

	configManager.canSave = (hasWrite and hasRead)
	configManager.folderName = "PranHub"
	configManager.filePath = hasFolders and "PranHub/config.json" or "PranHub_config.json"

	local function ensureFolder()
		if hasFolders then
			pcall(function()
				if not isfolder(configManager.folderName) then
					makefolder(configManager.folderName)
				end
			end)
		end
	end

	function configManager.save()
		if not configManager.canSave then
			return false
		end
		ensureFolder()
		local animalList = {}
		for sp, selected in pairs(state.selectedAnimals) do
			if selected == true then
				table.insert(animalList, sp)
			end
		end
		table.sort(animalList)

		local perkTargetList = {}
		for id, selected in pairs(state.perkTargets) do
			if selected == true then
				table.insert(perkTargetList, id)
			end
		end
		table.sort(perkTargetList)

		local payload = {
			perkTargets = perkTargetList,
			perkStopRarity = state.perkStopRarity,
			enabled = state.enabled == true,
			campfireESP = state.campfireESP == true,
			fullbright = state.fullbright == true,
			passObstaclesManual = state.passObstaclesManual == true,
			autoHeal = state.autoHeal == true,
			killAura = state.killAura == true,
			killAuraRange = tonumber(state.killAuraRange) or 14,
			autoSkill = state.autoSkill == true,
			autoFireLighting = state.autoFireLighting == true,
			autoPossession = state.autoPossession == true,
			noFallDamage = state.noFallDamage == true,
			antiKnockback = state.antiKnockback == true,
			autoExitByDay = state.autoExitByDay == true,
			autoExitTargetDay = math.max(1, math.floor(tonumber(state.autoExitTargetDay) or 5)),
			autoExitOnBoss = state.autoExitOnBoss == true,
			autoExitOnFlyingGhost = state.autoExitOnFlyingGhost == true,
			autoExitPreBoss = state.autoExitPreBoss == true,
			autoExitOnBloodMoon = state.autoExitOnBloodMoon == true,
			autoJoinForest = state.autoJoinForest == true,
			selectedDifficulty = VALID_DIFFS[state.selectedDifficulty] and state.selectedDifficulty or "NORMAL",
			selectedWeapon = (type(state.selectedWeapon) == "string") and state.selectedWeapon or nil,
			selectAllAnimals = state.selectAllAnimals == true,
			selectedAnimals = animalList,
			pillPos = (type(state.pillPos) == "table" and tonumber(state.pillPos.x) and tonumber(state.pillPos.y))
				and { x = math.floor(state.pillPos.x), y = math.floor(state.pillPos.y) } or nil,
		}

		local ok = pcall(function()
			writefile(configManager.filePath, HttpService:JSONEncode(payload))
		end)
		return ok
	end

	function configManager.load()
		if not configManager.canSave then
			return false
		end
		if hasIsFile then
			local okExist, exists = pcall(isfile, configManager.filePath)
			if not okExist or not exists then
				return false
			end
		end
		local okRead, raw = pcall(readfile, configManager.filePath)
		if not okRead or type(raw) ~= "string" or raw == "" then
			return false
		end
		local okDec, data = pcall(function()
			return HttpService:JSONDecode(raw)
		end)
		if not okDec or type(data) ~= "table" then
			return false
		end

		if type(data.enabled) == "boolean" then state.enabled = data.enabled end
		if type(data.campfireESP) == "boolean" then state.campfireESP = data.campfireESP end
		if type(data.fullbright) == "boolean" then state.fullbright = data.fullbright end
		if type(data.passObstaclesManual) == "boolean" then state.passObstaclesManual = data.passObstaclesManual end
		if type(data.autoHeal) == "boolean" then state.autoHeal = data.autoHeal end
		if type(data.killAura) == "boolean" then state.killAura = data.killAura end
		if tonumber(data.killAuraRange) then
			local r = tonumber(data.killAuraRange)
			if r == 10 or r == 14 or r == 18 then
				state.killAuraRange = r
			end
		end
		if type(data.autoJoinForest) == "boolean" then state.autoJoinForest = data.autoJoinForest end
		if type(data.autoSkill) == "boolean" then state.autoSkill = data.autoSkill end
		if type(data.autoFireLighting) == "boolean" then state.autoFireLighting = data.autoFireLighting end
		if type(data.autoPossession) == "boolean" then state.autoPossession = data.autoPossession end
		if type(data.noFallDamage) == "boolean" then state.noFallDamage = data.noFallDamage end
		if type(data.antiKnockback) == "boolean" then state.antiKnockback = data.antiKnockback end
		if type(data.autoExitByDay) == "boolean" then state.autoExitByDay = data.autoExitByDay end
		if tonumber(data.autoExitTargetDay) then
			state.autoExitTargetDay = math.max(1, math.floor(tonumber(data.autoExitTargetDay)))
		end
		if type(data.autoExitOnBoss) == "boolean" then state.autoExitOnBoss = data.autoExitOnBoss end
		if type(data.autoExitOnFlyingGhost) == "boolean" then state.autoExitOnFlyingGhost = data.autoExitOnFlyingGhost end
		if type(data.autoExitPreBoss) == "boolean" then state.autoExitPreBoss = data.autoExitPreBoss end
		if type(data.autoExitOnBloodMoon) == "boolean" then state.autoExitOnBloodMoon = data.autoExitOnBloodMoon end
		if type(data.selectedDifficulty) == "string" and VALID_DIFFS[data.selectedDifficulty] then
			state.selectedDifficulty = data.selectedDifficulty
		end
		if type(data.selectedWeapon) == "string" and data.selectedWeapon ~= "" then
			state.selectedWeapon = data.selectedWeapon
		end
		if type(data.selectAllAnimals) == "boolean" then
			state.selectAllAnimals = data.selectAllAnimals
		end
		if type(data.selectedAnimals) == "table" then
			table.clear(state.selectedAnimals)
			for _, sp in ipairs(data.selectedAnimals) do
				if type(sp) == "string" and sp ~= "" then
					state.selectedAnimals[sp] = true
				end
			end
		end
		if type(data.pillPos) == "table" and tonumber(data.pillPos.x) and tonumber(data.pillPos.y) then
			state.pillPos = { x = tonumber(data.pillPos.x), y = tonumber(data.pillPos.y) }
		end
		if type(data.perkTargets) == "table" then
			table.clear(state.perkTargets)
			for _, id in ipairs(data.perkTargets) do
				if type(id) == "string" and id ~= "" then
					state.perkTargets[id] = true
				end
			end
		end
		if data.perkStopRarity == "Rare" or data.perkStopRarity == "Epic" or data.perkStopRarity == "Legendary" or data.perkStopRarity == "Mythical" then
			state.perkStopRarity = data.perkStopRarity
		end
		return true
	end

	function configManager.reset()
		state.enabled = true
		state.campfireESP = true
		state.fullbright = false
		state.passObstaclesManual = false
		state.autoHeal = false
		state.killAura = false
		state.killAuraRange = 14
		state.autoSkill = false
		state.autoFireLighting = false
		state.autoPossession = false
		state.noFallDamage = false
		state.antiKnockback = false
		state.autoExitByDay = false
		state.autoExitTargetDay = 5
		state.autoExitOnBoss = false
		state.autoExitOnFlyingGhost = false
		state.autoExitPreBoss = false
		state.autoExitOnBloodMoon = false
		state.autoJoinForest = false
		state.selectedDifficulty = "NORMAL"
		state.selectAllAnimals = true
		table.clear(state.selectedAnimals)
		state.pillPos = nil
		table.clear(state.perkTargets)
		state.perkStopRarity = nil
		return configManager.save()
	end
end

configManager.load()

local connections = {}
local trackedMonsters = {} -- [Model] = { highlight = Highlight, conns = { RBXScriptConnection } }
local trackedCampfires = {} -- [Instance] = { highlight = Highlight, billboard = BillboardGui, label = TextLabel, part = BasePart }
local screenGui

-- ==========================================
-- หมวด Pran: ระบบเดินทะลุต้นไม้และหิน (เปิดอัตโนมัติใน Auto Farm ทุกอัน + ไม่ปิดพื้นดิน)
-- ==========================================
local OBSTACLE_MAP_FOREST_FOLDERS = {
	"JungleForest",
	"NewTrees",
	"ForestReplacements",
	"TreeSamples",
	"RocksDesign",
	"JungleDensify",
	"HauntedProps",
}

local OBSTACLE_WORKSPACE_MODELS = {
	["AcaciaTree_Old Main Tree"] = true,
	["Tree_NoRoots_Square"] = true,
	["Normal Tree"] = true,
}

local disabledObstacleParts = {} -- [BasePart] = true
local obstacleConns = {}
local obstacleTaskVersion = 0
local obstaclesCurrentlyDisabled = false

local function getObstacleContainers()
	local containers = {}
	local mf = workspace:FindFirstChild("Map_Forest")
	if mf then
		for _, folderName in ipairs(OBSTACLE_MAP_FOREST_FOLDERS) do
			local f = mf:FindFirstChild(folderName)
			if f then
				table.insert(containers, f)
			end
		end
	end
	for _, child in ipairs(workspace:GetChildren()) do
		if OBSTACLE_WORKSPACE_MODELS[child.Name] then
			table.insert(containers, child)
		end
	end
	return containers
end

local function disablePartCollision(part)
	if part:IsA("BasePart") and part.CanCollide then
		disabledObstacleParts[part] = true
		part.CanCollide = false
	end
end

local function clearObstacleConns()
	for _, conn in ipairs(obstacleConns) do
		if typeof(conn) == "RBXScriptConnection" and conn.Connected then
			conn:Disconnect()
		end
	end
	table.clear(obstacleConns)
end

local function shouldPassObstacles()
	return state.passObstaclesManual
		or state.autoFarmAnimals
		or state.autoFarmMonsters
		or state.autoDigChests
		or state.autoChopWood
		or state.autoMineOre
end

local setPassObstaclesBtnVisual -- ผูกหลังสร้างปุ่ม UI

local function syncPassObstacles()
	local wantDisabled = shouldPassObstacles()
	if wantDisabled == obstaclesCurrentlyDisabled then
		return
	end
	obstaclesCurrentlyDisabled = wantDisabled
	obstacleTaskVersion += 1
	local myVersion = obstacleTaskVersion
	clearObstacleConns()

	if wantDisabled then
		local containers = getObstacleContainers()
		for _, container in ipairs(containers) do
			table.insert(obstacleConns, container.DescendantAdded:Connect(function(desc)
				if isRunning and obstaclesCurrentlyDisabled then
					disablePartCollision(desc)
				end
			end))
		end

		task.spawn(function()
			local processed = 0
			for _, container in ipairs(containers) do
				if not isRunning or obstacleTaskVersion ~= myVersion then
					return
				end
				for _, desc in ipairs(container:GetDescendants()) do
					if not isRunning or obstacleTaskVersion ~= myVersion then
						return
					end
					disablePartCollision(desc)
					processed += 1
					if processed % 1500 == 0 then
						task.wait()
					end
				end
			end
		end)
	else
		local toRestore = {}
		for part in pairs(disabledObstacleParts) do
			table.insert(toRestore, part)
		end
		table.clear(disabledObstacleParts)

		task.spawn(function()
			for i, part in ipairs(toRestore) do
				if part and part.Parent then
					part.CanCollide = true
				end
				if i % 1500 == 0 then
					task.wait()
				end
			end
		end)
	end
end

local function restoreObstaclesImmediate()
	obstaclesCurrentlyDisabled = false
	obstacleTaskVersion += 1
	clearObstacleConns()
	for part in pairs(disabledObstacleParts) do
		if part and part.Parent then
			part.CanCollide = true
		end
	end
	table.clear(disabledObstacleParts)
end

-- ==========================================
-- หมวด Pran: ระบบ Fullbright (แก้จอกระพริบจาก WorldClient / SanityEffects)
-- ==========================================
local FULLBRIGHT_VALUES = {
	Brightness = 2,
	ClockTime = 14,
	FogStart = 0,
	FogEnd = 100000,
	GlobalShadows = false,
	Ambient = Color3.fromRGB(165, 165, 165),
	OutdoorAmbient = Color3.fromRGB(165, 165, 165),
	ExposureCompensation = 0.15,
	ColorShift_Top = Color3.new(0, 0, 0),
	ColorShift_Bottom = Color3.new(0, 0, 0),
}

local DISABLE_EFFECT_NAMES = {
	ForestGloom = true,
	MorningGrade = true,
	SanityColor = true,
}

local savedLighting = nil
local savedAtmospheres = {}
local savedEffects = {}
local watchedLightingChildren = {}
local applyingFullbright = false

local function enforceAtmosphere(atmo)
	if not isRunning or not state.fullbright or not atmo or not atmo.Parent then
		return
	end
	if not savedAtmospheres[atmo] then
		savedAtmospheres[atmo] = {
			Density = atmo.Density,
			Haze = atmo.Haze,
			Glare = atmo.Glare,
		}
	end
	if atmo.Density ~= 0 then atmo.Density = 0 end
	if atmo.Haze ~= 0 then atmo.Haze = 0 end
	if atmo.Glare ~= 0 then atmo.Glare = 0 end
end

local function enforceEffect(effect)
	if not isRunning or not state.fullbright or not effect or not effect.Parent then
		return
	end
	if savedEffects[effect] == nil then
		savedEffects[effect] = effect.Enabled
	end
	if effect.Enabled then
		effect.Enabled = false
	end
end

local function watchLightingChild(child)
	if watchedLightingChildren[child] then
		return
	end

	if child:IsA("Atmosphere") then
		watchedLightingChildren[child] = true
		table.insert(connections, child.Changed:Connect(function(prop)
			if not isRunning or not state.fullbright or applyingFullbright then
				return
			end
			if prop == "Density" or prop == "Haze" or prop == "Glare" then
				applyingFullbright = true
				enforceAtmosphere(child)
				applyingFullbright = false
			end
		end))
		if state.fullbright then
			applyingFullbright = true
			enforceAtmosphere(child)
			applyingFullbright = false
		end
	elseif child:IsA("ColorCorrectionEffect") and DISABLE_EFFECT_NAMES[child.Name] then
		watchedLightingChildren[child] = true
		table.insert(connections, child:GetPropertyChangedSignal("Enabled"):Connect(function()
			if not isRunning or not state.fullbright or applyingFullbright then
				return
			end
			applyingFullbright = true
			enforceEffect(child)
			applyingFullbright = false
		end))
		if state.fullbright then
			applyingFullbright = true
			enforceEffect(child)
			applyingFullbright = false
		end
	end
end

local function applyFullbright()
	if applyingFullbright then
		return
	end
	applyingFullbright = true

	if not savedLighting then
		savedLighting = {}
		for prop in pairs(FULLBRIGHT_VALUES) do
			savedLighting[prop] = Lighting[prop]
		end
	end

	for prop, targetVal in pairs(FULLBRIGHT_VALUES) do
		if Lighting[prop] ~= targetVal then
			Lighting[prop] = targetVal
		end
	end

	for _, child in ipairs(Lighting:GetChildren()) do
		watchLightingChild(child)
		if child:IsA("Atmosphere") then
			enforceAtmosphere(child)
		elseif child:IsA("ColorCorrectionEffect") and DISABLE_EFFECT_NAMES[child.Name] then
			enforceEffect(child)
		end
	end

	applyingFullbright = false
end

local function restoreLighting()
	applyingFullbright = true

	if savedLighting then
		for prop, origVal in pairs(savedLighting) do
			pcall(function()
				Lighting[prop] = origVal
			end)
		end
		savedLighting = nil
	end

	for atmo, props in pairs(savedAtmospheres) do
		if atmo and atmo.Parent then
			atmo.Density = props.Density
			atmo.Haze = props.Haze
			atmo.Glare = props.Glare
		end
	end
	table.clear(savedAtmospheres)

	for effect, wasEnabled in pairs(savedEffects) do
		if effect and effect.Parent then
			effect.Enabled = wasEnabled
		end
	end
	table.clear(savedEffects)

	applyingFullbright = false
end

table.insert(connections, Lighting.Changed:Connect(function(prop)
	if not isRunning or not state.fullbright or applyingFullbright then
		return
	end
	local targetVal = FULLBRIGHT_VALUES[prop]
	if targetVal ~= nil and Lighting[prop] ~= targetVal then
		applyingFullbright = true
		Lighting[prop] = targetVal
		applyingFullbright = false
	end
end))

table.insert(connections, Lighting.ChildAdded:Connect(watchLightingChild))
for _, child in ipairs(Lighting:GetChildren()) do
	watchLightingChild(child)
end

-- ==========================================
-- หมวด Pran: ระบบ ESP มอนสเตอร์ในป่า (workspace.Ghosts เท่านั้น)
-- ==========================================
local function removeMonsterESP(model)
	local entry = trackedMonsters[model]
	if not entry then
		return
	end
	trackedMonsters[model] = nil

	for _, conn in ipairs(entry.conns) do
		if typeof(conn) == "RBXScriptConnection" and conn.Connected then
			conn:Disconnect()
		end
	end

	if entry.highlight and entry.highlight.Parent then
		entry.highlight:Destroy()
	end
end

local function isBossMonster(model, humanoid, ghostsFolder)
	local bossFolder = ghostsFolder and ghostsFolder:FindFirstChild("Boss")
	if bossFolder and model:IsDescendantOf(bossFolder) then
		return true
	end
	if humanoid and humanoid.MaxHealth >= 300 then
		return true
	end
	return false
end

local function applyMonsterESP(humanoid, ghostsFolder)
	if not isRunning or not humanoid or not humanoid:IsA("Humanoid") then
		return
	end
	local model = humanoid.Parent
	if not model or not model:IsA("Model") or trackedMonsters[model] then
		return
	end
	if humanoid.Health <= 0 then
		return
	end

	local existing = model:FindFirstChild("SimpleESP_Highlight")
	if existing then
		existing:Destroy()
	end

	local boss = isBossMonster(model, humanoid, ghostsFolder)

	local highlight = Instance.new("Highlight")
	highlight.Name = "SimpleESP_Highlight"
	highlight.FillColor = boss and Color3.fromRGB(255, 190, 0) or Color3.fromRGB(255, 55, 55)
	highlight.OutlineColor = Color3.fromRGB(255, 255, 255)
	highlight.FillTransparency = 0.55
	highlight.OutlineTransparency = 0
	highlight.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
	highlight.Enabled = state.enabled
	highlight.Parent = model

	local monsterConns = {}
	table.insert(monsterConns, humanoid.Died:Connect(function()
		removeMonsterESP(model)
	end))
	table.insert(monsterConns, humanoid:GetPropertyChangedSignal("Health"):Connect(function()
		if humanoid.Health <= 0 then
			removeMonsterESP(model)
		end
	end))
	table.insert(monsterConns, model.AncestryChanged:Connect(function(_, parent)
		if not parent or (ghostsFolder and not model:IsDescendantOf(ghostsFolder)) then
			removeMonsterESP(model)
		end
	end))

	trackedMonsters[model] = {
		highlight = highlight,
		conns = monsterConns,
	}
end

local function updateAllMonsterESPVisibility()
	for model, entry in pairs(trackedMonsters) do
		if model.Parent and entry.highlight and entry.highlight.Parent then
			entry.highlight.Enabled = state.enabled
		else
			removeMonsterESP(model)
		end
	end
end

local function bindGhostsFolder(ghostsFolder)
	if not isRunning or not ghostsFolder then
		return
	end

	for _, desc in ipairs(ghostsFolder:GetDescendants()) do
		if desc:IsA("Humanoid") then
			applyMonsterESP(desc, ghostsFolder)
		end
	end

	table.insert(connections, ghostsFolder.DescendantAdded:Connect(function(desc)
		if not isRunning then return end
		if desc:IsA("Humanoid") then
			applyMonsterESP(desc, ghostsFolder)
		end
	end))

	table.insert(connections, ghostsFolder.DescendantRemoving:Connect(function(desc)
		if trackedMonsters[desc] then
			removeMonsterESP(desc)
		elseif desc:IsA("Humanoid") and desc.Parent and trackedMonsters[desc.Parent] then
			removeMonsterESP(desc.Parent)
		end
	end))
end

-- ==========================================
-- หมวด Pran: ระบบ ESP แคมป์ไฟ & บ้านต้นไม้ (Diamond Marker + StreamingEnabled Cache)
-- ==========================================
local campfireMarkers = {}
do
	local TREEHOUSE_POS = Vector3.new(3213.60009765625, 176, 81.5999984741211)
	local TREEHOUSE_FILL = Color3.fromRGB(110, 225, 245)
	local TREEHOUSE_ACCENT = Color3.fromRGB(255, 215, 95)
	local CAMPFIRE_FILL = Color3.fromRGB(255, 145, 35)
	local CAMPFIRE_ACCENT = Color3.fromRGB(255, 235, 145)

	local markerGui = nil
	local cachedMarkers = {} -- array of { id, title, isTreehouse, pos, part, target, container, diamond, arrow, label }

	local function ensureMarkerGui()
		if markerGui and markerGui.Parent then
			return markerGui
		end
		local existing = playerGui:FindFirstChild("PranHub_Markers")
		if existing then
			existing:Destroy()
		end
		markerGui = Instance.new("ScreenGui")
		markerGui.Name = "PranHub_Markers"
		markerGui.ResetOnSpawn = false
		markerGui.IgnoreGuiInset = true
		markerGui.DisplayOrder = 4
		markerGui.Enabled = state.campfireESP
		markerGui.Parent = playerGui
		return markerGui
	end

	local function createMarkerWidget(entry)
		local gui = ensureMarkerGui()
		local fillCol = entry.isTreehouse and TREEHOUSE_FILL or CAMPFIRE_FILL
		local accentCol = entry.isTreehouse and TREEHOUSE_ACCENT or CAMPFIRE_ACCENT

		local holder = Instance.new("Frame")
		holder.Name = "Marker_" .. tostring(entry.id)
		holder.Size = UDim2.fromOffset(120, 44)
		holder.AnchorPoint = Vector2.new(0.5, 0.5)
		holder.BackgroundTransparency = 1
		holder.Visible = false
		holder.Parent = gui

		local diamond = Instance.new("Frame")
		diamond.Name = "Diamond"
		diamond.Size = UDim2.fromOffset(12, 12)
		diamond.Position = UDim2.fromScale(0.5, 0.34)
		diamond.AnchorPoint = Vector2.new(0.5, 0.5)
		diamond.Rotation = 45
		diamond.BackgroundColor3 = fillCol
		diamond.BorderSizePixel = 0
		diamond.Parent = holder

		local stroke = Instance.new("UIStroke")
		stroke.Color = accentCol
		stroke.Thickness = 1.6
		stroke.Parent = diamond

		local arrow = Instance.new("TextLabel")
		arrow.Name = "Arrow"
		arrow.Size = UDim2.fromOffset(14, 14)
		arrow.Position = UDim2.fromScale(0.5, 0.02)
		arrow.AnchorPoint = Vector2.new(0.5, 0.5)
		arrow.BackgroundTransparency = 1
		arrow.Text = "▲"
		arrow.TextColor3 = accentCol
		arrow.TextStrokeTransparency = 0.25
		arrow.TextSize = 11
		arrow.Font = Enum.Font.GothamBold
		arrow.Visible = false
		arrow.Parent = holder

		local label = Instance.new("TextLabel")
		label.Name = "Label"
		label.Size = UDim2.new(1, 0, 0, 16)
		label.Position = UDim2.new(0, 0, 0.58, 0)
		label.BackgroundTransparency = 1
		label.TextColor3 = entry.isTreehouse and TREEHOUSE_ACCENT or Color3.fromRGB(255, 205, 105)
		label.TextStrokeTransparency = 0.2
		label.TextSize = 11
		label.Font = Enum.Font.GothamBold
		label.Text = entry.title
		label.Parent = holder

		entry.container = holder
		entry.diamond = diamond
		entry.arrow = arrow
		entry.label = label
	end

	local function registerCachedMarker(pos, title, isTreehouse, target, anchorPart)
		if typeof(pos) ~= "Vector3" then
			return nil
		end
		-- รวมจุดที่ใกล้กันไม่เกิน 14 studs เพื่อไม่ให้ซ้ำซ้อน (เช่น UpTreeFireBox กับ Treehouse ที่ pre-seed ไว้)
		for _, m in ipairs(cachedMarkers) do
			if (m.pos - pos).Magnitude <= 14 or (isTreehouse and m.isTreehouse) then
				m.pos = pos
				if anchorPart and anchorPart.Parent then
					m.part = anchorPart
				end
				if target and target.Parent then
					m.target = target
				end
				if isTreehouse then
					m.isTreehouse = true
					m.title = "Treehouse"
				end
				return m
			end
		end

		local entry = {
			id = #cachedMarkers + 1,
			title = isTreehouse and "Treehouse" or (title or "Campfire"),
			isTreehouse = isTreehouse == true,
			pos = pos,
			part = anchorPart,
			target = target,
		}
		createMarkerWidget(entry)
		table.insert(cachedMarkers, entry)
		return entry
	end

	function campfireMarkers.register(pos, title, isTreehouse, target, anchorPart)
		return registerCachedMarker(pos, title, isTreehouse, target, anchorPart)
	end

	function campfireMarkers.setEnabled(enabled)
		if markerGui and markerGui.Parent then
			markerGui.Enabled = enabled == true
		end
	end

	function campfireMarkers.updateRender()
		if not isRunning or not state.campfireESP then
			if markerGui and markerGui.Parent then
				markerGui.Enabled = false
			end
			return
		end
		if markerGui and markerGui.Parent and not markerGui.Enabled then
			markerGui.Enabled = true
		end
		local cam = workspace.CurrentCamera
		if not cam then
			return
		end
		local vp = cam.ViewportSize
		if vp.X <= 1 or vp.Y <= 1 then
			return
		end

		local char = localPlayer.Character
		local myRoot = char and char:FindFirstChild("HumanoidRootPart")
		local refPos = myRoot and myRoot.Position or cam.CFrame.Position
		local margin = 28
		local cx, cy = vp.X * 0.5, vp.Y * 0.5

		for _, m in ipairs(cachedMarkers) do
			if m.container and m.container.Parent then
				if m.part and m.part.Parent then
					m.pos = m.part.Position
				end
				local worldPos = m.pos + Vector3.new(0, 2.5, 0)
				local screenPos, onScreen = cam:WorldToViewportPoint(worldPos)
				local dist = math.floor((refPos - m.pos).Magnitude)

				local sx, sy = screenPos.X, screenPos.Y
				local behind = (screenPos.Z < 0)
				local offEdge = behind or sx < margin or sx > (vp.X - margin) or sy < margin or sy > (vp.Y - margin)

				if offEdge then
					if behind then
						sx = vp.X - sx
						sy = vp.Y - sy
					end
					local dx = sx - cx
					local dy = sy - cy
					local angle = math.atan2(dy, dx)
					local maxX = cx - margin
					local maxY = cy - margin
					local scaleX = math.abs(dx) > 0.001 and (maxX / math.abs(dx)) or math.huge
					local scaleY = math.abs(dy) > 0.001 and (maxY / math.abs(dy)) or math.huge
					local s = math.min(scaleX, scaleY)
					sx = cx + dx * s
					sy = cy + dy * s

					m.container.Position = UDim2.fromOffset(math.floor(sx), math.floor(sy))
					m.arrow.Visible = true
					m.arrow.Rotation = math.deg(angle) + 90
				else
					m.container.Position = UDim2.fromOffset(math.floor(sx), math.floor(sy))
					m.arrow.Visible = false
				end

				m.label.Text = string.format("%s [%dm]", m.title, dist)
				m.container.Visible = true
			end
		end
	end

	function campfireMarkers.init()
		ensureMarkerGui()
		if currentZone == "Pran" then
			registerCachedMarker(TREEHOUSE_POS, "Treehouse", true, nil, nil)
		end
		RunService:BindToRenderStep(SCRIPT_ID .. "_Markers", Enum.RenderPriority.Camera.Value + 5, campfireMarkers.updateRender)
	end

	function campfireMarkers.cleanup()
		pcall(function()
			RunService:UnbindFromRenderStep(SCRIPT_ID .. "_Markers")
		end)
		table.clear(cachedMarkers)
		if markerGui and markerGui.Parent then
			markerGui:Destroy()
		end
		markerGui = nil
	end
end

local function removeCampfireESP(target)
	local entry = trackedCampfires[target]
	if not entry then
		return
	end
	trackedCampfires[target] = nil
	if entry.highlight and entry.highlight.Parent then
		entry.highlight:Destroy()
	end
	if entry.billboard and entry.billboard.Parent then
		entry.billboard:Destroy()
	end
end

local function isCampfireCandidate(inst)
	if not inst or not inst.Parent then
		return false
	end
	if not (inst:IsA("Model") or inst:IsA("BasePart")) then
		return false
	end
	-- ข้ามตัวละครผู้เล่น มอนสเตอร์ และสัตว์
	if localPlayer.Character and inst:IsDescendantOf(localPlayer.Character) then
		return false
	end
	local ghosts = workspace:FindFirstChild("Ghosts")
	if ghosts and inst:IsDescendantOf(ghosts) then
		return false
	end
	local animals = workspace:FindFirstChild("Animals")
	if animals and inst:IsDescendantOf(animals) then
		return false
	end

	local n = string.lower(inst.Name)
	if string.find(n, "firefly") then
		return false
	end

	-- ตรวจชื่อแคมป์ไฟ / กองไฟ / กล่องจุดไฟบนห้าง / แคมป์นายพราน
	if inst:IsA("Model") then
		if n == "uptreefirebox"
			or string.find(n, "campfire")
			or string.find(n, "bonfire")
			or string.find(n, "firebox")
			or string.find(n, "firepit")
			or inst:FindFirstChild("FireLightingPrompt", true) ~= nil
		then
			return true
		end
	elseif inst:IsA("BasePart") then
		-- จับกรณีที่เป็น Part เดี่ยวไม่อยู่ใน Model แคมป์ไฟที่ถูก track แล้ว
		if n == "campfire" or n == "bonfire" or n == "firepit" or n == "firelightingprompt" then
			local parentModel = inst:FindFirstAncestorOfClass("Model")
			if parentModel and parentModel ~= workspace and isCampfireCandidate(parentModel) then
				return false
			end
			return true
		end
	end

	return false
end

local function getCampfireAnchorPart(target)
	if target:IsA("BasePart") then
		return target
	end
	if target:IsA("Model") then
		return target:FindFirstChild("FireLightingPrompt")
			or target:FindFirstChild("UpTreeFire")
			or target.PrimaryPart
			or target:FindFirstChildWhichIsA("BasePart", true)
	end
	return nil
end

local function applyCampfireESP(target, customTitle)
	if not isRunning or not target or not target.Parent or trackedCampfires[target] then
		return
	end
	local anchor = getCampfireAnchorPart(target)
	if not anchor then
		return
	end

	local isTreehouse = (string.lower(target.Name) == "uptreefirebox")
		or (customTitle == "Treehouse")
		or (customTitle == "Tree Campfire")

	local oldHL = target:FindFirstChild("CampfireESP_Highlight")
	if oldHL then oldHL:Destroy() end
	local oldBB = anchor:FindFirstChild("CampfireESP_Tag")
	if oldBB then oldBB:Destroy() end

	local highlight = Instance.new("Highlight")
	highlight.Name = "CampfireESP_Highlight"
	highlight.FillColor = isTreehouse and Color3.fromRGB(110, 225, 245) or Color3.fromRGB(255, 140, 20)
	highlight.OutlineColor = isTreehouse and Color3.fromRGB(255, 215, 95) or Color3.fromRGB(255, 240, 140)
	highlight.FillTransparency = 0.45
	highlight.OutlineTransparency = 0
	highlight.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
	highlight.Enabled = state.campfireESP
	highlight.Parent = target

	campfireMarkers.register(anchor.Position, isTreehouse and "Treehouse" or (customTitle or "Campfire"), isTreehouse, target, anchor)

	trackedCampfires[target] = {
		highlight = highlight,
		part = anchor,
		title = isTreehouse and "Treehouse" or (customTitle or "Campfire"),
	}
end

local function scanCampfires()
	for _, child in ipairs(workspace:GetChildren()) do
		if child.Name == "HunterCamp" then
			local campAnchor = child:FindFirstChild("HP_Lantern", true)
				or child:FindFirstChild("HP_Chest", true)
				or child:FindFirstChildWhichIsA("Model")
			if campAnchor then
				applyCampfireESP(campAnchor, "Hunter Camp")
			end
		elseif isCampfireCandidate(child) then
			local titleText = (child.Name == "UpTreeFireBox") and "Treehouse" or "Campfire"
			applyCampfireESP(child, titleText)
		end
	end

	-- สแกนหาแคมป์ไฟ/กองไฟเพิ่มเติมใน Map_Forest หรือชั้นลึกของ workspace
	for _, desc in ipairs(workspace:GetDescendants()) do
		if desc:IsA("ProximityPrompt") then
			local pn = string.lower(desc.Name .. " " .. tostring(desc.ActionText) .. " " .. tostring(desc.ObjectText))
			if string.find(pn, "fire") or string.find(pn, "camp") or string.find(pn, "จุดไฟ") or string.find(pn, "กองไฟ") then
				local parentModel = desc:FindFirstAncestorOfClass("Model")
				local target = (parentModel and parentModel ~= workspace) and parentModel or desc.Parent
				if target and not trackedCampfires[target] then
					applyCampfireESP(target, (target.Name == "UpTreeFireBox") and "Treehouse" or "Campfire")
				end
			end
		elseif isCampfireCandidate(desc) then
			applyCampfireESP(desc, (desc.Name == "UpTreeFireBox") and "Treehouse" or "Campfire")
		end
	end
end

local function updateAllCampfireESPVisibility()
	campfireMarkers.setEnabled(state.campfireESP)
	for target, entry in pairs(trackedCampfires) do
		if target and target.Parent and entry.part and entry.part.Parent then
			if entry.highlight then entry.highlight.Enabled = state.campfireESP end
		else
			removeCampfireESP(target)
		end
	end
end

campfireMarkers.init()

-- สแกนแคมป์ไฟที่เพิ่ง stream เข้ามาใหม่เป็นระยะ (เบา ไม่กินเฟรม)
task.spawn(function()
	scanCampfires()
	while isRunning do
		if state.campfireESP then
			for target, entry in pairs(trackedCampfires) do
				if not target.Parent or not entry.part or not entry.part.Parent then
					removeCampfireESP(target)
				end
			end
		end
		task.wait(1.0)
	end
end)

table.insert(connections, workspace.ChildAdded:Connect(function(child)
	if not isRunning then return end
	if isCampfireCandidate(child) then
		task.delay(0.2, function()
			if isRunning then
				applyCampfireESP(child, (child.Name == "UpTreeFireBox") and "Treehouse" or "Campfire")
			end
		end)
	end
end))

-- ==========================================
-- ระบบช่วยเคลื่อนที่ + กระโดดข้ามขอบพื้น/เนิน + จัดการ ShiftLock (ใช้ร่วมกันทุก Auto Farm)
-- ==========================================
local setPranStatus -- ผูกหลังสร้างปุ่ม UI
local savedShiftLockWasOn = false

local function getSmoothShiftLock()
	local char = localPlayer.Character
	local move = char and char:FindFirstChild("Movement")
	local customSL = move and move:FindFirstChild("CustomShiftLock")
	local smoothMod = customSL and customSL:FindFirstChild("SmoothShiftLock")
	if not smoothMod then
		return nil
	end
	local ok, sl = pcall(require, smoothMod)
	if ok and type(sl) == "table" and type(sl.ToggleShiftLock) == "function" then
		return sl
	end
	return nil
end

local function suspendShiftLockForFarm()
	local sl = getSmoothShiftLock()
	if sl and type(sl.IsEnabled) == "function" and sl:IsEnabled() then
		savedShiftLockWasOn = true
		pcall(function()
			sl:ToggleShiftLock(false)
		end)
	end
	local char = localPlayer.Character
	local myHum = char and char:FindFirstChildOfClass("Humanoid")
	if myHum and not myHum.AutoRotate then
		myHum.AutoRotate = true
	end
end

local function restoreShiftLockAfterFarm()
	if not savedShiftLockWasOn then
		return
	end
	savedShiftLockWasOn = false
	local sl = getSmoothShiftLock()
	if sl then
		pcall(function()
			sl:ToggleShiftLock(true)
		end)
	end
end

local function anyAutoFarmActive()
	return state.autoFarmAnimals
		or state.autoFarmMonsters
		or state.autoDigChests
		or state.autoChopWood
		or state.autoMineOre
end

local function stopAutoFarmMovement()
	setGameSprinting(false)
	local char = localPlayer.Character
	local myHum = char and char:FindFirstChildOfClass("Humanoid")
	local myRoot = char and char:FindFirstChild("HumanoidRootPart")
	if myHum and myHum.Parent and myRoot and myRoot.Parent then
		myHum:MoveTo(myRoot.Position)
	end
	if not anyAutoFarmActive() then
		restoreShiftLockAfterFarm()
	end
end

-- ตรวจว่ามีขอบพื้น/ขั้นบันไดดินขวางอยู่ตรงหน้าแข้งหรือไม่ (แก้ติดขอบบล็อกแบบในรูป)
local function isStepLedgeAhead(char, myRoot, flatDir)
	if flatDir.Magnitude < 0.1 then
		return false
	end
	local dir = flatDir.Unit
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { char }
	params.RespectCanCollide = true

	-- ยิง Ray ระดับหน้าแข้ง (-1.6 studs) และข้อเท้า (-2.2 studs) ไปข้างหน้า 4 studs
	for _, yOff in ipairs({ -1.6, -2.2 }) do
		local hit = workspace:Raycast(myRoot.Position + Vector3.new(0, yOff, 0), dir * 4.0, params)
		if hit and math.abs(hit.Normal.Y) < 0.72 then
			return true
		end
	end
	return false
end

-- กระโดดข้ามขอบพื้นอย่างมั่นใจ (ไม่ติดค้าง JumpStateDisabled จากตอนฟัน)
local function triggerSafeJump(char, myHum)
	if not char or not myHum or not myHum.Parent then
		return false
	end
	if char:GetAttribute("Attacking") ~= nil or char:GetAttribute("DashLock") == true then
		return false
	end
	if myHum.FloorMaterial == Enum.Material.Air then
		return false
	end
	if not myHum:GetStateEnabled(Enum.HumanoidStateType.Jumping) then
		myHum:SetStateEnabled(Enum.HumanoidStateType.Jumping, true)
	end
	myHum.Jump = true
	pcall(function()
		myHum:ChangeState(Enum.HumanoidStateType.Jumping)
	end)
	return true
end

-- อัปเดตการวิ่ง + กระโดดข้ามขอบพื้น + Dash (เฉพาะตอนกล้องหันตรงเป้าหมาย)
local function stepChaseMovement(ctx, char, myHum, myRoot, targetPos, leadVel, stopDist)
	local now = os.clock()
	local myPos = myRoot.Position
	local toTarget = targetPos - myPos
	local flatTo = Vector3.new(toTarget.X, 0, toTarget.Z)
	local dist = toTarget.Magnitude
	local flatDist = flatTo.Magnitude
	local heightDiff = targetPos.Y - myPos.Y

	if char:GetAttribute("ShiftLockOn") == true or not myHum.AutoRotate then
		suspendShiftLockForFarm()
	end

	-- ตรวจขั้นบันได/ขอบพื้นข้างหน้า (ทำงานแม้เป้าหมายอยู่ใกล้ < 6 studs!)
	local stepAhead = isStepLedgeAhead(char, myRoot, flatTo)
	local horizSpeed = Vector3.new(myRoot.AssemblyLinearVelocity.X, 0, myRoot.AssemblyLinearVelocity.Z).Magnitude

	if horizSpeed < 2.2 and flatDist > stopDist * 0.6 and char:GetAttribute("Attacking") == nil then
		ctx.stuckTime = (ctx.stuckTime or 0) + (now - (ctx.lastStepTime or now))
	else
		ctx.stuckTime = 0
	end
	ctx.lastStepTime = now

	-- สั่ง MoveTo ลื่น ๆ ทุก 0.12 วินาที (ถ้าติดค้างนานให้เบี่ยงข้างเล็กน้อยเพื่อหลบขอบชัน)
	if now - (ctx.lastMoveToTime or 0) >= 0.12 then
		ctx.lastMoveToTime = now
		local dest = targetPos
		if leadVel and dist > 5 then
			local flatVel = Vector3.new(leadVel.X, 0, leadVel.Z)
			if flatVel.Magnitude > 24 then
				flatVel = flatVel.Unit * 24
			end
			dest = targetPos + flatVel * 0.25
		end
		if (ctx.stuckTime or 0) > 1.1 and flatTo.Magnitude > 0.1 then
			local side = Vector3.new(-flatTo.Z, 0, flatTo.X).Unit
			local sign = ((math.floor(now) % 2) == 0) and 1 or -1
			dest = dest + side * (5 * sign)
		end
		myHum:MoveTo(dest)
	end

	-- กระโดดอัตโนมัติทันทีที่เจอขอบพื้น/เป้าหมายอยู่สูงกว่า/ความเร็วตกค้างท่าวิ่ง
	local needJump = (stepAhead and flatDist > 1.5)
		or (heightDiff > 1.2 and flatDist < 12)
		or ((ctx.stuckTime or 0) >= 0.35 and flatDist > 2)

	if needJump and (now - (ctx.lastJumpTime or 0) >= 1.0) then
		if triggerSafeJump(char, myHum) then
			ctx.lastJumpTime = now
		end
	end

	-- เปิด Sprint ตามระบบเกม (ไม่ยิงซ้ำตอนกำลังฟัน)
	local exhausted = (localPlayer:GetAttribute("SprintExhausted") == true)
	local isAttacking = (char:GetAttribute("Attacking") ~= nil)
	if exhausted then
		ctx.wasExhausted = true
	elseif not isAttacking then
		if not isScriptSprinting then
			setGameSprinting(true)
		elseif ctx.wasExhausted then
			ctx.wasExhausted = false
			isScriptSprinting = false
			setGameSprinting(true)
		end
	end

	-- กด Dash เฉพาะเมื่อกล้องหันตรงไปทางเป้าหมายจริง ๆ และไม่มีขอบดินขวาง
	if not exhausted and not isAttacking and not stepAhead and dist >= 12 and dist <= 45 and (now - (ctx.lastDashTime or 0) >= 2.5) then
		local cam = workspace.CurrentCamera
		local camLook = cam and cam.CFrame.LookVector
		local flatCamLook = camLook and Vector3.new(camLook.X, 0, camLook.Z)
		if flatTo.Magnitude > 0.1 and flatCamLook and flatCamLook.Magnitude > 0.1 then
			if flatTo.Unit:Dot(flatCamLook.Unit) > 0.92 then
				ctx.lastDashTime = now
				triggerGameDash()
			end
		end
	end

	return dist, heightDiff, stepAhead
end

-- ==========================================
-- ระบบอาวุธประชิด + รายชื่อสัตว์ป่า
-- ==========================================
local DEFAULT_ANIMAL_SPECIES = {
	"Boar",
	"Deer",
	"Eagle",
	"Owl",
	"Peacock",
	"Rabbit",
	"Rooster",
	"Songbird",
}

local function getAnimalSpeciesName(animal)
	return animal:GetAttribute("Species") or animal.Name
end

local function getAvailableAnimalSpecies()
	local counts = {}
	for _, sp in ipairs(DEFAULT_ANIMAL_SPECIES) do
		counts[sp] = 0
	end

	local animalsFolder = workspace:FindFirstChild("Animals")
	if animalsFolder then
		for _, animal in ipairs(animalsFolder:GetChildren()) do
			if animal:IsA("Model") then
				local hum = animal:FindFirstChildOfClass("Humanoid")
				if hum and hum.Health > 0 then
					local sp = getAnimalSpeciesName(animal)
					counts[sp] = (counts[sp] or 0) + 1
				end
			end
		end
	end

	local list = {}
	for sp, cnt in pairs(counts) do
		table.insert(list, { name = sp, count = cnt })
	end
	table.sort(list, function(a, b)
		return a.name < b.name
	end)
	return list
end

local function isAnimalSelected(animal)
	if state.selectAllAnimals then
		return true
	end
	local sp = getAnimalSpeciesName(animal)
	return state.selectedAnimals[sp] == true
end

local function isCharacterPossessed()
	local char = localPlayer.Character
	if not char then
		return false
	end
	return char:GetAttribute("InPossession") == true or char:GetAttribute("Possessed") == true
end

local UTILITY_TOOL_NAMES = {
	Pickaxe = true,
	Axe = true,
	Shovel = true,
}

-- ==========================================
-- ระบบยิงปืน (Rifle / Double Barrel) + ตรวจ LOS / Strafe / Kite / Reload
-- ==========================================
local gunCombat = {}
do
	local gunConfigMod = nil
	pcall(function()
		local systems = ReplicatedStorage:FindFirstChild("Systems")
		local combat = systems and systems:FindFirstChild("Combat")
		local mod = combat and combat:FindFirstChild("GunConfig")
		if mod then
			gunConfigMod = require(mod)
		end
	end)

	local FALLBACK_GUN_CONFIGS = {
		["Rifle"] = {
			Shot = { Range = 800, FalloffStart = 400, FalloffMinFactor = 0.7 },
			FireCooldown = 0.45,
			MagSize = 6,
			AmmoAttr = "Ammo_Rifle",
			ReloadSpeed = 1,
			SeedMax = 1073741824,
		},
		["Double Barrel"] = {
			Shot = { Range = 80, FalloffStart = 25, FalloffMinFactor = 0.5 },
			FireCooldown = 0.55,
			MagSize = 2,
			AmmoAttr = "Ammo_Shells",
			ReloadSpeed = 1,
			SeedMax = 1073741824,
		},
	}

	local function getGunRemotes()
		local systems = ReplicatedStorage:FindFirstChild("Systems")
		local combat = systems and systems:FindFirstChild("Combat")
		local remotes = combat and combat:FindFirstChild("Remotes")
		if not remotes then
			return nil, nil
		end
		return remotes:FindFirstChild("GunFire"), remotes:FindFirstChild("GunReload")
	end

	function gunCombat.getConfig(toolName)
		if type(toolName) ~= "string" then
			return nil
		end
		if gunConfigMod and type(gunConfigMod.For) == "function" then
			local ok, cfg = pcall(gunConfigMod.For, toolName)
			if ok and type(cfg) == "table" then
				return cfg
			end
		end
		return FALLBACK_GUN_CONFIGS[toolName]
	end

	function gunCombat.isGun(tool)
		if not tool or not tool:IsA("Tool") then
			return false
		end
		if UTILITY_TOOL_NAMES[tool.Name] then
			return false
		end
		if tool:GetAttribute("Mag") ~= nil then
			return true
		end
		return gunCombat.getConfig(tool.Name) ~= nil
	end

	function gunCombat.getAmmoStatus(tool)
		if not tool then
			return 0, 0
		end
		local cfg = gunCombat.getConfig(tool.Name) or FALLBACK_GUN_CONFIGS["Rifle"]
		local mag = tonumber(tool:GetAttribute("Mag"))
		if mag == nil then
			mag = tonumber(cfg.MagSize) or 6
		end
		local ammoAttr = cfg.AmmoAttr or "Ammo_Rifle"
		local reserve = tonumber(localPlayer:GetAttribute(ammoAttr)) or 0
		return mag, reserve, cfg
	end

	function gunCombat.hasAmmo(tool)
		local mag, reserve = gunCombat.getAmmoStatus(tool)
		return mag > 0 or reserve > 0
	end

	function gunCombat.hasClearLOS(char, originPos, targetModel, targetPos)
		local dir = targetPos - originPos
		local dist = dir.Magnitude
		if dist < 1.5 then
			return true
		end
		local ignore = { char, targetModel }
		local params = RaycastParams.new()
		params.FilterType = Enum.RaycastFilterType.Exclude
		params.RespectCanCollide = false

		local curOrigin = originPos
		local remain = dist
		local unitDir = dir.Unit
		for _ = 1, 5 do
			params.FilterDescendantsInstances = ignore
			local hit = workspace:Raycast(curOrigin, unitDir * remain, params)
			if not hit or not hit.Instance then
				return true
			end
			local inst = hit.Instance
			if inst:IsDescendantOf(targetModel) then
				return true
			end
			-- ข้ามใบไม้/พุ่มไม้โปร่งแสงที่ไม่บังกระสุน
			local lowerName = string.lower(inst.Name)
			if inst.Transparency >= 0.5
				or string.find(lowerName, "leaf")
				or string.find(lowerName, "leaves")
				or string.find(lowerName, "foliage")
				or string.find(lowerName, "grass")
			then
				table.insert(ignore, inst)
				curOrigin = hit.Position + unitDir * 0.25
				remain = (targetPos - curOrigin).Magnitude
				if remain <= 0.5 then
					return true
				end
			else
				return false
			end
		end
		return false
	end

	function gunCombat.stepGunCombat(ctx, char, myHum, myRoot, tool, targetModel, targetRoot, isMonster, labelName)
		local now = os.clock()
		local mag, reserve, cfg = gunCombat.getAmmoStatus(tool)
		local gunFire, gunReload = getGunRemotes()

		if mag <= 0 then
			if reserve > 0 then
				if gunReload and (now - (ctx.lastReloadTime or 0) >= 1.1) then
					ctx.lastReloadTime = now
					local perkMult = math.clamp(tonumber(localPlayer:GetAttribute("PerkReloadMultiplier")) or 1, 1, 2)
					local reloadSpeed = (tonumber(cfg.ReloadSpeed) or 1) * perkMult
					pcall(function()
						gunReload:FireServer(tool, reloadSpeed)
					end)
				end
				if setPranStatus then
					setPranStatus(string.format("%s: Reloading (%d left)...", tool.Name, reserve), Color3.fromRGB(245, 205, 110))
				end
				return "reloading"
			else
				return "out_of_ammo"
			end
		end

		local myPos = myRoot.Position
		local tPos = targetRoot.Position
		local toTarget = tPos - myPos
		local flatTo = Vector3.new(toTarget.X, 0, toTarget.Z)
		local dist = toTarget.Magnitude
		local shotCfg = type(cfg.Shot) == "table" and cfg.Shot or {}
		local maxRange = tonumber(shotCfg.Range) or 800
		local falloffStart = tonumber(shotCfg.FalloffStart) or 400
		local desiredMax = math.min(falloffStart, isMonster and 110 or 130)
		local kiteMin = isMonster and math.min(28, math.max(12, falloffStart * 0.8)) or 14

		local aimOrigin = myPos + Vector3.new(0, 1.5, 0)
		local aimTarget = tPos + Vector3.new(0, 0.4, 0)
		local clearLOS = gunCombat.hasClearLOS(char, aimOrigin, targetModel, aimTarget)

		if dist > desiredMax then
			stepChaseMovement(ctx, char, myHum, myRoot, tPos, nil, desiredMax * 0.85)
		elseif isMonster and dist < kiteMin and flatTo.Magnitude > 0.1 then
			-- ถอยรักษาระยะปลอดภัยจากมอนสเตอร์ (25-32 studs สำหรับ Rifle)
			local awayDir = -flatTo.Unit
			local sideDir = Vector3.new(-flatTo.Z, 0, flatTo.X).Unit
			local strafeSign = ((math.floor(now / 1.5) % 2) == 0) and 1 or -1
			local kitePos = myPos + awayDir * 14 + sideDir * (6 * strafeSign)
			stepChaseMovement(ctx, char, myHum, myRoot, kitePos, nil, 2)
		elseif not clearLOS and flatTo.Magnitude > 0.1 then
			-- โดนต้นไม้/หินบัง -> เดินเบี่ยงซ้าย-ขวาอัตโนมัติเพื่อหาแนวเล็ง
			local sideDir = Vector3.new(-flatTo.Z, 0, flatTo.X).Unit
			local strafeSign = ((math.floor(now / 1.2) % 2) == 0) and 1 or -1
			local strafePos = myPos + sideDir * (10 * strafeSign) + flatTo.Unit * 3
			stepChaseMovement(ctx, char, myHum, myRoot, strafePos, nil, 2)
		else
			setGameSprinting(false)
			if myHum.Parent and myRoot.Parent then
				myHum:MoveTo(myRoot.Position)
			end
		end

		if flatTo.Magnitude > 0.2 then
			myRoot.CFrame = CFrame.lookAt(myPos, Vector3.new(tPos.X, myPos.Y, tPos.Z))
		end

		local cooldown = tonumber(cfg.FireCooldown) or 0.45
		if clearLOS and dist <= maxRange and gunFire and (now - (ctx.lastGunFireTime or 0) >= cooldown) then
			ctx.lastGunFireTime = now
			local aimDir = (aimTarget - aimOrigin).Unit
			local seedMax = tonumber(cfg.SeedMax) or 1073741824
			local seed = math.random(1, seedMax)
			pcall(function()
				gunFire:FireServer(tool, aimDir, seed)
			end)
		end

		if setPranStatus then
			local losTag = clearLOS and "" or " [Strafe]"
			setPranStatus(
				string.format("%s: %s (%dm | %d/%d)%s", tool.Name, labelName, math.floor(dist), mag, reserve, losTag),
				isMonster and Color3.fromRGB(255, 145, 120) or Color3.fromRGB(130, 225, 165)
			)
		end

		return "ok", dist
	end
end

-- ==========================================
-- ระบบ Auto Skill (Z / X / C ผ่าน MobileActions)
-- ==========================================
local skillHelper = {}
do
	local function isReadyAtReady(holder, attrName)
		if not holder or not holder.GetAttribute then
			return true
		end
		local readyAt = tonumber(holder:GetAttribute(attrName))
		if not readyAt or readyAt <= 0 then
			return true
		end
		local nowRef = (readyAt > 1e9) and workspace:GetServerTimeNow() or os.clock()
		return readyAt <= nowRef
	end

	local function checkAttrReady(char, tool, attrName)
		return isReadyAtReady(localPlayer, attrName)
			and isReadyAtReady(char, attrName)
			and isReadyAtReady(tool, attrName)
	end

	function skillHelper.tryUseSkills(ctx, char, tool)
		if not state.autoSkill or not mobileActions or type(mobileActions.Fire) ~= "function" then
			return
		end
		if not char or not tool or not tool:IsA("Tool") or gunCombat.isGun(tool) then
			return
		end
		if tool:GetAttribute("NoSkill") == true then
			return
		end

		local now = os.clock()
		if now - (ctx.lastSkillTime or 0) < 0.45 then
			return
		end

		-- ตรวจเงื่อนไข SwordConfig.SkillUnlocked (ถ้ามี)
		local unlocked = true
		if swordConfigTable and type(swordConfigTable.SkillUnlocked) == "function" then
			local ok, res = pcall(swordConfigTable.SkillUnlocked, localPlayer, tool)
			if ok and res == false then
				unlocked = false
			end
		end
		if not unlocked then
			return
		end

		local toolName = tool.Name
		local isDuo = (toolName == "DuoSwords" or toolName == "DuoSwordsOld" or tool:GetAttribute("DuoSwords") == true)
		local hasAkom = (tool:GetAttribute("AkomSkill") == true or localPlayer:GetAttribute("AkomSkill") == true or char:GetAttribute("AkomSkill") == true)

		local fired = false
		if isDuo then
			if checkAttrReady(char, tool, "DuoSwordSkillReadyAt") then
				pcall(mobileActions.Fire, "Skill", "Begin")
				fired = true
			elseif checkAttrReady(char, tool, "DuoSpinReadyAt") then
				pcall(mobileActions.Fire, "SkillX", "Begin")
				fired = true
			elseif checkAttrReady(char, tool, "DuoVReadyAt") then
				pcall(mobileActions.Fire, "SkillC", "Begin")
				fired = true
			end
		elseif hasAkom then
			if checkAttrReady(char, tool, "AkomSkillReadyAt") then
				pcall(mobileActions.Fire, "Skill", "Begin")
				fired = true
			elseif checkAttrReady(char, tool, "AkomSkill2ReadyAt") then
				pcall(mobileActions.Fire, "SkillX", "Begin")
				fired = true
			end
		else
			if checkAttrReady(char, tool, "SwordSkillReadyAt") then
				pcall(mobileActions.Fire, "Skill", "Begin")
				fired = true
			end
		end

		if fired then
			ctx.lastSkillTime = now
		end
	end
end

local function isMeleeTool(tool)
	if not tool or not tool:IsA("Tool") then
		return false
	end
	if UTILITY_TOOL_NAMES[tool.Name] then
		return false
	end
	if tool:GetAttribute("NoAttack") == true or tool:GetAttribute("Mag") ~= nil then
		return false
	end
	if swordToolsMap[tool.Name] or tool:FindFirstChild("SwordClient") ~= nil then
		return true
	end
	return false
end

local function isCombatTool(tool)
	return isMeleeTool(tool) or gunCombat.isGun(tool)
end

local function getOwnedMeleeWeapons()
	local names = {}
	local seen = {}

	local function scan(container)
		if not container then return end
		for _, child in ipairs(container:GetChildren()) do
			if isMeleeTool(child) and not seen[child.Name] then
				seen[child.Name] = true
				table.insert(names, child.Name)
			end
		end
	end

	scan(localPlayer.Character)
	scan(localPlayer:FindFirstChild("Backpack"))

	table.sort(names)
	return names
end

local function getOwnedCombatWeapons()
	local names = {}
	local seen = {}

	local function scan(container)
		if not container then return end
		for _, child in ipairs(container:GetChildren()) do
			if isCombatTool(child) and not seen[child.Name] then
				seen[child.Name] = true
				table.insert(names, child.Name)
			end
		end
	end

	scan(localPlayer.Character)
	scan(localPlayer:FindFirstChild("Backpack"))

	table.sort(names)
	return names
end

local function findToolByName(toolName, requireMelee)
	if not toolName then return nil end
	local char = localPlayer.Character
	if char then
		local t = char:FindFirstChild(toolName)
		if t and t:IsA("Tool") and (not requireMelee or isMeleeTool(t)) then
			return t
		end
	end
	local bp = localPlayer:FindFirstChild("Backpack")
	if bp then
		local t = bp:FindFirstChild(toolName)
		if t and t:IsA("Tool") and (not requireMelee or isMeleeTool(t)) then
			return t
		end
	end
	return nil
end

local refreshWeaponButton

local function ensureSelectedWeapon()
	local owned = getOwnedCombatWeapons()
	if #owned == 0 then
		state.selectedWeapon = nil
		if refreshWeaponButton then refreshWeaponButton() end
		return nil
	end

	if state.selectedWeapon then
		for _, n in ipairs(owned) do
			if n == state.selectedWeapon then
				if refreshWeaponButton then refreshWeaponButton() end
				return state.selectedWeapon
			end
		end
	end

	state.selectedWeapon = owned[1]
	if refreshWeaponButton then refreshWeaponButton() end
	return state.selectedWeapon
end

local function equipSelectedWeapon(humanoid, activeFlagFn)
	local weaponName = ensureSelectedWeapon()
	if not weaponName then
		return nil
	end

	local tool = findToolByName(weaponName, false)
	if not tool or not isCombatTool(tool) then
		return nil
	end

	if tool.Parent ~= localPlayer.Character then
		humanoid:EquipTool(tool)
		local waited = 0
		while isRunning and activeFlagFn() and waited < 0.55 do
			task.wait(0.05)
			waited += 0.05
		end
	end

	if tool.Parent == localPlayer.Character then
		return tool
	end
	return nil
end

local function equipFallbackMeleeWeapon(humanoid, activeFlagFn)
	local ownedMelee = getOwnedMeleeWeapons()
	if #ownedMelee == 0 then
		return nil
	end
	local tool = findToolByName(ownedMelee[1], true)
	if not tool then
		return nil
	end
	if tool.Parent ~= localPlayer.Character then
		humanoid:EquipTool(tool)
		local waited = 0
		while isRunning and activeFlagFn() and waited < 0.55 do
			task.wait(0.05)
			waited += 0.05
		end
	end
	if tool.Parent == localPlayer.Character then
		return tool
	end
	return nil
end

local function getModelRoot(model)
	return model:FindFirstChild("HumanoidRootPart")
		or model.PrimaryPart
		or model:FindFirstChild("RootPart")
		or model:FindFirstChildWhichIsA("BasePart", true)
end

-- ==========================================
-- หมวด Pran: Auto Farm Animals
-- ==========================================
local function getNearestAliveAnimal(myPos, skipUntilMap)
	local animalsFolder = workspace:FindFirstChild("Animals")
	if not animalsFolder then
		return nil, nil, nil
	end

	local now = os.clock()
	local bestAnimal, bestHum, bestRoot = nil, nil, nil
	local bestDist = math.huge

	for _, animal in ipairs(animalsFolder:GetChildren()) do
		if animal:IsA("Model") and isAnimalSelected(animal) then
			local skipUntil = skipUntilMap[animal]
			if not skipUntil or now >= skipUntil then
				local hum = animal:FindFirstChildOfClass("Humanoid")
				local root = getModelRoot(animal)
				if hum and hum.Health > 0 and root then
					local dist = (root.Position - myPos).Magnitude
					if dist < bestDist then
						bestDist = dist
						bestAnimal = animal
						bestHum = hum
						bestRoot = root
					end
				end
			end
		end
	end

	return bestAnimal, bestHum, bestRoot
end

local function startAutoFarmAnimalsLoop()
	local skipUntilMap = {}

	task.spawn(function()
		while isRunning do
			if not state.autoFarmAnimals then
				task.wait(0.2)
				continue
			end

			local char = localPlayer.Character
			local myHum = char and char:FindFirstChildOfClass("Humanoid")
			local myRoot = char and char:FindFirstChild("HumanoidRootPart")

			if not myHum or myHum.Health <= 0 or not myRoot then
				setGameSprinting(false)
				task.wait(0.3)
				continue
			end

			if isCharacterPossessed() then
				setGameSprinting(false)
				task.wait(0.15)
				continue
			end

			local tool = equipSelectedWeapon(myHum, function() return state.autoFarmAnimals end)
			if tool and gunCombat.isGun(tool) and not gunCombat.hasAmmo(tool) then
				local fallbackMelee = equipFallbackMeleeWeapon(myHum, function() return state.autoFarmAnimals end)
				if fallbackMelee then
					tool = fallbackMelee
				else
					if setPranStatus then setPranStatus("Out of ammo! (No melee)", Color3.fromRGB(255, 140, 120)) end
					stopAutoFarmMovement()
					task.wait(0.5)
					continue
				end
			end
			if not tool then
				if setPranStatus then setPranStatus("No combat weapon found!", Color3.fromRGB(255, 140, 120)) end
				stopAutoFarmMovement()
				task.wait(0.5)
				continue
			end

			local animal, aHum, aRoot = getNearestAliveAnimal(myRoot.Position, skipUntilMap)
			if not animal then
				if setPranStatus then setPranStatus("Searching animals...", Color3.fromRGB(215, 210, 140)) end
				stopAutoFarmMovement()
				table.clear(skipUntilMap)
				task.wait(0.4)
				continue
			end

			suspendShiftLockForFarm()

			local speciesName = getAnimalSpeciesName(animal)
			local lastHp = aHum.Health
			local lastProgressTime = os.clock()
			local lastDist = (aRoot.Position - myRoot.Position).Magnitude
			local lastActivateTime = 0
			local lastTargetPos = aRoot.Position
			local lastSampleTime = os.clock()
			local ctx = {}

			if not gunCombat.isGun(tool) then
				myHum:MoveTo(aRoot.Position)
			end

			while isRunning
				and state.autoFarmAnimals
				and isAnimalSelected(animal)
				and animal.Parent
				and aHum.Parent
				and aHum.Health > 0
				and aRoot.Parent
				and myHum.Parent
				and myHum.Health > 0
				and myRoot.Parent
			do
				if isCharacterPossessed() then
					setGameSprinting(false)
					myHum:MoveTo(myRoot.Position)
					task.wait(0.12)
					continue
				end

				if tool.Parent ~= char then
					tool = equipSelectedWeapon(myHum, function() return state.autoFarmAnimals end)
					if not tool then break end
				end

				local now = os.clock()
				local aPos = aRoot.Position
				local dt = math.max(now - lastSampleTime, 0.05)
				local vel = (aPos - lastTargetPos) / dt
				lastTargetPos = aPos
				lastSampleTime = now

				if gunCombat.isGun(tool) then
					local gunRes, gDist = gunCombat.stepGunCombat(ctx, char, myHum, myRoot, tool, animal, aRoot, false, speciesName)
					if gunRes == "out_of_ammo" then
						local fallbackMelee = equipFallbackMeleeWeapon(myHum, function() return state.autoFarmAnimals end)
						if fallbackMelee then
							tool = fallbackMelee
						else
							if setPranStatus then setPranStatus("Out of ammo! (No melee)", Color3.fromRGB(255, 140, 120)) end
							break
						end
					else
						local dCheck = gDist or (aPos - myRoot.Position).Magnitude
						if aHum.Health < lastHp or dCheck < lastDist - 1.5 then
							lastHp = aHum.Health
							lastDist = dCheck
							lastProgressTime = now
						elseif now - lastProgressTime > 15 then
							skipUntilMap[animal] = now + 15
							break
						end
					end
				else
					local dist, heightDiff, stepAhead = stepChaseMovement(ctx, char, myHum, myRoot, aPos, vel, 5.5)

					if setPranStatus then
						setPranStatus(string.format("Animal: %s (%dm)", speciesName, math.floor(dist)), Color3.fromRGB(130, 225, 165))
					end

					if aHum.Health < lastHp or dist < lastDist - 1.5 then
						lastHp = aHum.Health
						lastDist = dist
						lastProgressTime = now
					elseif now - lastProgressTime > 12 then
						skipUntilMap[animal] = now + 15
						break
					end

					-- อย่าเพิ่งฟันถ้าเป้าหมายอยู่บนขั้นดินสูงกว่าเรา (ให้กระโดดขึ้นไปก่อน จะได้ไม่โดนล็อกกระโดด)
					local canSwing = (dist <= 5.8) and (heightDiff <= 1.6) and (not stepAhead or dist <= 3.2)
					if canSwing then
						skillHelper.tryUseSkills(ctx, char, tool)
						if now - lastActivateTime >= 0.16 then
							lastActivateTime = now
							pcall(function()
								tool:Activate()
							end)
						end
					end
				end

				task.wait(0.05)
			end

			if not anyAutoFarmActive() then
				stopAutoFarmMovement()
				if setPranStatus then setPranStatus("Idle", Color3.fromRGB(175, 185, 200)) end
			elseif myHum.Parent and myRoot.Parent then
				myHum:MoveTo(myRoot.Position)
			end

			task.wait(0.12)
		end
	end)
end

-- ==========================================
-- หมวด Pran: Auto Farm Monsters (workspace.Ghosts)
-- ==========================================
local function getNearestAliveMonster(myPos, skipUntilMap)
	local ghostsFolder = workspace:FindFirstChild("Ghosts")
	if not ghostsFolder then
		return nil, nil, nil
	end

	local now = os.clock()
	local bestModel, bestHum, bestRoot = nil, nil, nil
	local bestDist = math.huge

	for _, desc in ipairs(ghostsFolder:GetDescendants()) do
		if desc:IsA("Humanoid") and desc.Health > 0 then
			local model = desc.Parent
			if model and model:IsA("Model") then
				local skipUntil = skipUntilMap[model]
				if not skipUntil or now >= skipUntil then
					local root = getModelRoot(model)
					if root then
						local dist = (root.Position - myPos).Magnitude
						if dist < bestDist then
							bestDist = dist
							bestModel = model
							bestHum = desc
							bestRoot = root
						end
					end
				end
			end
		end
	end

	return bestModel, bestHum, bestRoot
end

local function startAutoFarmMonstersLoop()
	local skipUntilMap = {}

	task.spawn(function()
		while isRunning do
			if not state.autoFarmMonsters then
				task.wait(0.2)
				continue
			end

			local char = localPlayer.Character
			local myHum = char and char:FindFirstChildOfClass("Humanoid")
			local myRoot = char and char:FindFirstChild("HumanoidRootPart")

			if not myHum or myHum.Health <= 0 or not myRoot then
				setGameSprinting(false)
				task.wait(0.3)
				continue
			end

			if isCharacterPossessed() then
				setGameSprinting(false)
				task.wait(0.15)
				continue
			end

			local tool = equipSelectedWeapon(myHum, function() return state.autoFarmMonsters end)
			if tool and gunCombat.isGun(tool) and not gunCombat.hasAmmo(tool) then
				local fallbackMelee = equipFallbackMeleeWeapon(myHum, function() return state.autoFarmMonsters end)
				if fallbackMelee then
					tool = fallbackMelee
				else
					if setPranStatus then setPranStatus("Out of ammo! (No melee)", Color3.fromRGB(255, 140, 120)) end
					stopAutoFarmMovement()
					task.wait(0.5)
					continue
				end
			end
			if not tool then
				if setPranStatus then setPranStatus("No combat weapon found!", Color3.fromRGB(255, 140, 120)) end
				stopAutoFarmMovement()
				task.wait(0.5)
				continue
			end

			local monster, mHum, mRoot = getNearestAliveMonster(myRoot.Position, skipUntilMap)
			if not monster then
				if setPranStatus then setPranStatus("Waiting for monsters...", Color3.fromRGB(215, 210, 140)) end
				stopAutoFarmMovement()
				table.clear(skipUntilMap)
				task.wait(0.5)
				continue
			end

			suspendShiftLockForFarm()

			local lastHp = mHum.Health
			local lastProgressTime = os.clock()
			local lastDist = (mRoot.Position - myRoot.Position).Magnitude
			local lastActivateTime = 0
			local lastTargetPos = mRoot.Position
			local lastSampleTime = os.clock()
			local ctx = {}

			if not gunCombat.isGun(tool) then
				myHum:MoveTo(mRoot.Position)
			end

			while isRunning
				and state.autoFarmMonsters
				and monster.Parent
				and mHum.Parent
				and mHum.Health > 0
				and mRoot.Parent
				and myHum.Parent
				and myHum.Health > 0
				and myRoot.Parent
			do
				if isCharacterPossessed() then
					setGameSprinting(false)
					myHum:MoveTo(myRoot.Position)
					task.wait(0.12)
					continue
				end

				if tool.Parent ~= char then
					tool = equipSelectedWeapon(myHum, function() return state.autoFarmMonsters end)
					if not tool then break end
				end

				local now = os.clock()
				local mPos = mRoot.Position
				local dt = math.max(now - lastSampleTime, 0.05)
				local vel = (mPos - lastTargetPos) / dt
				lastTargetPos = mPos
				lastSampleTime = now

				if gunCombat.isGun(tool) then
					local gunRes, gDist = gunCombat.stepGunCombat(ctx, char, myHum, myRoot, tool, monster, mRoot, true, monster.Name)
					if gunRes == "out_of_ammo" then
						local fallbackMelee = equipFallbackMeleeWeapon(myHum, function() return state.autoFarmMonsters end)
						if fallbackMelee then
							tool = fallbackMelee
						else
							if setPranStatus then setPranStatus("Out of ammo! (No melee)", Color3.fromRGB(255, 140, 120)) end
							break
						end
					else
						local dCheck = gDist or (mPos - myRoot.Position).Magnitude
						if mHum.Health < lastHp or dCheck < lastDist - 1.5 then
							lastHp = mHum.Health
							lastDist = dCheck
							lastProgressTime = now
						elseif now - lastProgressTime > 16 then
							skipUntilMap[monster] = now + 12
							break
						end
					end
				else
					local dist, heightDiff, stepAhead = stepChaseMovement(ctx, char, myHum, myRoot, mPos, vel, 5.8)

					if setPranStatus then
						setPranStatus(string.format("Monster: %s (%dm)", monster.Name, math.floor(dist)), Color3.fromRGB(255, 145, 120))
					end

					if mHum.Health < lastHp or dist < lastDist - 1.5 then
						lastHp = mHum.Health
						lastDist = dist
						lastProgressTime = now
					elseif now - lastProgressTime > 15 then
						skipUntilMap[monster] = now + 12
						break
					end

					local canSwing = (dist <= 6.2) and (heightDiff <= 2.2) and (not stepAhead or dist <= 3.5)
					if canSwing then
						skillHelper.tryUseSkills(ctx, char, tool)
						if now - lastActivateTime >= 0.16 then
							lastActivateTime = now
							pcall(function()
								tool:Activate()
							end)
						end
					end
				end

				task.wait(0.05)
			end

			if not anyAutoFarmActive() then
				stopAutoFarmMovement()
				if setPranStatus then setPranStatus("Idle", Color3.fromRGB(175, 185, 200)) end
			elseif myHum.Parent and myRoot.Parent then
				myHum:MoveTo(myRoot.Position)
			end

			task.wait(0.12)
		end
	end)
end

-- ==========================================
-- หมวด Pran: Monster Kill Aura (ฟันมอนสเตอร์ใน workspace.Ghosts ที่เข้ามาใกล้โดยอัตโนมัติ)
-- ==========================================
local function startMonsterKillAuraLoop()
	task.spawn(function()
		local lastActivateTime = 0
		local wasInCombat = false

		while isRunning do
			if not state.killAura then
				if wasInCombat then
					wasInCombat = false
					if not anyAutoFarmActive() and setPranStatus then
						setPranStatus("Idle", Color3.fromRGB(175, 185, 200))
					end
				end
				task.wait(0.18)
				continue
			end

			local char = localPlayer.Character
			local myHum = char and char:FindFirstChildOfClass("Humanoid")
			local myRoot = char and char:FindFirstChild("HumanoidRootPart")

			if not myHum or myHum.Health <= 0 or not myRoot or isCharacterPossessed() then
				task.wait(0.25)
				continue
			end

			local ghostsFolder = workspace:FindFirstChild("Ghosts")
			local bestMonster, bestRoot, bestDist = nil, nil, tonumber(state.killAuraRange) or 14

			if ghostsFolder then
				local myPos = myRoot.Position
				for _, desc in ipairs(ghostsFolder:GetDescendants()) do
					if desc:IsA("Humanoid") and desc.Health > 0 then
						local model = desc.Parent
						if model and model:IsA("Model") then
							local root = getModelRoot(model)
							if root then
								local d = (root.Position - myPos).Magnitude
								if d <= bestDist then
									bestDist = d
									bestMonster = model
									bestRoot = root
								end
							end
						end
					end
				end
			end

			if bestMonster and bestRoot then
				wasInCombat = true

				-- ใช้อาวุธประชิดที่ถืออยู่ หรือสลับถืออาวุธประชิดที่เลือกไว้โดยอัตโนมัติ
				local tool = nil
				for _, child in ipairs(char:GetChildren()) do
					if isMeleeTool(child) then
						tool = child
						break
					end
				end
				if not tool then
					tool = equipSelectedWeapon(myHum, function() return state.killAura end)
					if tool and not isMeleeTool(tool) then
						tool = equipFallbackMeleeWeapon(myHum, function() return state.killAura end)
					end
				end

				if tool and tool.Parent == char then
					-- หันหน้าเข้าหามอนสเตอร์ในแนวราบ (ไม่เปลี่ยนตำแหน่ง ปลอดภัยจาก Anti-Cheat)
					local myPos = myRoot.Position
					local mPos = bestRoot.Position
					local flat = Vector3.new(mPos.X - myPos.X, 0, mPos.Z - myPos.Z)
					if flat.Magnitude > 0.2 then
						myRoot.CFrame = CFrame.lookAt(myPos, Vector3.new(mPos.X, myPos.Y, mPos.Z))
					end

					local now = os.clock()
					if now - lastActivateTime >= 0.16 then
						lastActivateTime = now
						pcall(function()
							tool:Activate()
						end)
					end

					if not anyAutoFarmActive() and setPranStatus then
						setPranStatus(string.format("Kill Aura: %s (%dm)", bestMonster.Name, math.floor(bestDist)), Color3.fromRGB(255, 120, 120))
					end
				elseif not anyAutoFarmActive() and setPranStatus then
					setPranStatus("Kill Aura: No melee weapon!", Color3.fromRGB(255, 140, 120))
				end

				task.wait(0.05)
			else
				if wasInCombat then
					wasInCombat = false
					if not anyAutoFarmActive() and setPranStatus then
						setPranStatus("Idle", Color3.fromRGB(175, 185, 200))
					end
				end
				task.wait(0.12)
			end
		end
	end)
end
-- ==========================================
local function getPromptWorldPos(prompt)
	if not prompt or not prompt.Parent then
		return nil
	end
	local p = prompt.Parent
	if p:IsA("Attachment") then
		return p.WorldPosition
	elseif p:IsA("BasePart") then
		return p.Position
	elseif p:IsA("Model") then
		local r = getModelRoot(p)
		return r and r.Position
	end
	return nil
end

local function getKeyCountForTier(tier)
	if not tier then
		return 1
	end
	local attrVal = tonumber(localPlayer:GetAttribute("DigKey_T" .. tostring(tier)))
	if attrVal ~= nil then
		return attrVal
	end
	-- fallback นับจาก Tool ในกระเป๋าที่มี Attribute DigKeyTier
	local function checkContainer(container)
		if not container then return 0 end
		for _, c in ipairs(container:GetChildren()) do
			if c:IsA("Tool") and tonumber(c:GetAttribute("DigKeyTier")) == tier then
				return tonumber(c:GetAttribute("Count")) or 1
			end
		end
		return 0
	end
	return checkContainer(localPlayer.Character) + checkContainer(localPlayer:FindFirstChild("Backpack"))
end

local function findKeyToolByTier(tier)
	if not tier then return nil end
	local function scan(container)
		if not container then return nil end
		for _, c in ipairs(container:GetChildren()) do
			if c:IsA("Tool") and tonumber(c:GetAttribute("DigKeyTier")) == tier then
				return c
			end
		end
		return nil
	end
	return scan(localPlayer.Character) or scan(localPlayer:FindFirstChild("Backpack"))
end

local function getPromptChestTier(prompt, targetModel)
	local text = tostring(prompt and prompt.ActionText or "")
	local fromText = tonumber(string.match(text, "Tier%s*(%d+)"))
	if fromText then
		return fromText
	end
	if targetModel and targetModel.GetAttribute then
		local fromAttr = tonumber(targetModel:GetAttribute("ChestTier"))
		if fromAttr then
			return fromAttr
		end
	end
	return nil
end

local function isDigOrChestPrompt(prompt)
	if not prompt or not prompt:IsA("ProximityPrompt") or not prompt.Enabled then
		return false, false
	end
	local parentName = prompt.Parent and string.lower(prompt.Parent.Name) or ""
	local text = string.lower(prompt.Name .. " " .. tostring(prompt.ActionText) .. " " .. tostring(prompt.ObjectText) .. " " .. parentName)
	local isOpenChest = string.find(text, "open chest")
		or string.find(text, "unlock")
		or string.find(text, "เปิดกล่อง")
	local isDig = (prompt.Name == "DigPrompt") or string.find(text, "dig") or string.find(text, "ขุด")
	local digFolder = workspace:FindFirstChild("DigSites")
	local localDigFolder = workspace:FindFirstChild("LocalDigSites")
	if (digFolder and prompt:IsDescendantOf(digFolder)) or (localDigFolder and prompt:IsDescendantOf(localDigFolder)) then
		isDig = true
	end
	return (isDig or isOpenChest), (isOpenChest == true)
end

local function findPromptInTarget(targetKey, sitePos, allowDisabled)
	if targetKey and targetKey.Parent then
		if targetKey:IsA("ProximityPrompt") and (allowDisabled or targetKey.Enabled) then
			return targetKey
		end
		for _, d in ipairs(targetKey:GetDescendants()) do
			if d:IsA("ProximityPrompt") and (allowDisabled or d.Enabled) then
				return d
			end
		end
	end

	if sitePos then
		local function searchIn(container)
			if not container then
				return nil
			end
			local bestPrompt, bestDist = nil, 16
			for _, d in ipairs(container:GetDescendants()) do
				if d:IsA("ProximityPrompt") and (allowDisabled or d.Enabled) then
					local pName = string.lower(d.Name .. " " .. tostring(d.ActionText) .. " " .. tostring(d.ObjectText))
					if d.Name == "DigPrompt" or string.find(pName, "dig") or string.find(pName, "chest") or string.find(pName, "open") then
						local pPos = getPromptWorldPos(d)
						if pPos then
							local dist = (pPos - sitePos).Magnitude
							if dist < bestDist then
								bestDist = dist
								bestPrompt = d
							end
						end
					end
				end
			end
			return bestPrompt
		end

		local found = searchIn(workspace:FindFirstChild("LocalDigSites"))
			or searchIn(workspace:FindFirstChild("DigSites"))
			or searchIn(workspace)
		if found then
			return found
		end
	end

	return nil
end

local function findNearestDigTarget(myPos, skipUntilMap)
	local now = os.clock()
	local bestTarget, bestPrompt, bestPos = nil, nil, nil
	local bestDist = math.huge

	local function scanContainer(container)
		if not container then
			return
		end
		for _, desc in ipairs(container:GetDescendants()) do
			local valid, isOpenChest = isDigOrChestPrompt(desc)
			if valid then
				local targetKey = desc:FindFirstAncestorOfClass("Model") or desc
				local skipUntil = skipUntilMap[targetKey]
				if not skipUntil or now >= skipUntil then
					-- ถ้าเป็นจุดที่ขุดครบแล้วรอเปิด ("Open chest (Tier X key)") ให้เช็คก่อนว่ามีกุญแจ Tier นั้นไหม
					local tier = getPromptChestTier(desc, targetKey)
					if not (isOpenChest and tier and getKeyCountForTier(tier) <= 0) then
						local pos = getPromptWorldPos(desc)
						if pos then
							local dist = (pos - myPos).Magnitude
							local weightedDist = (isOpenChest and dist < 35) and (dist * 0.1) or dist
							if weightedDist < bestDist then
								bestDist = weightedDist
								bestTarget = targetKey
								bestPrompt = desc
								bestPos = pos
							end
						end
					end
				end
			end
		end
	end

	-- สแกนเฉพาะโฟลเดอร์จุดขุดก่อนเพื่อลดภาระ CPU บนมือถือ แล้วค่อย fallback เป็น workspace ถ้ายังไม่เจอ
	local digFolder = workspace:FindFirstChild("DigSites")
	local localDigFolder = workspace:FindFirstChild("LocalDigSites")
	if digFolder then scanContainer(digFolder) end
	if localDigFolder then scanContainer(localDigFolder) end
	if not bestPrompt then
		scanContainer(workspace)
	end

	return bestTarget, bestPrompt, bestPos
end

local function triggerPromptSafely(prompt)
	if not prompt or not prompt.Parent or not prompt.Enabled then
		return false
	end

	pcall(function()
		prompt.RequiresLineOfSight = false
	end)

	local hold = tonumber(prompt.HoldDuration) or 0
	if hold <= 0 then
		if type(fireproximityprompt) == "function" then
			pcall(fireproximityprompt, prompt)
			return true
		end
		local ok = pcall(function()
			prompt:InputHoldBegin()
			task.wait(0.08)
			prompt:InputHoldEnd()
		end)
		return ok
	end

	local started = pcall(function()
		prompt:InputHoldBegin()
	end)

	if started then
		local t0 = os.clock()
		local waitDur = hold + 0.18
		while isRunning and state.autoDigChests and prompt.Parent and prompt.Enabled and (os.clock() - t0) < waitDur do
			task.wait(0.05)
		end
		pcall(function()
			prompt:InputHoldEnd()
		end)
		return true
	elseif type(fireproximityprompt) == "function" then
		pcall(fireproximityprompt, prompt)
		return true
	end

	return false
end

-- รอจนกว่าอนิเมชันขุดจะจบ (DigPrompt.Enabled จะปิดระหว่างขุด 2-4 วิ แล้วค่อยเปิดใหม่เป็นสเตจถัดไป)
local function waitUntilDigStageReady(targetKey, sitePos, prevActionText, timeoutSec)
	local t0 = os.clock()
	local sawDisabled = false

	while isRunning and state.autoDigChests and (os.clock() - t0) < timeoutSec do
		local p = findPromptInTarget(targetKey, sitePos, true)
		if not p or not p.Parent then
			-- จุดขุด/กล่องหายไปแล้ว (เปิดเสร็จสมบูรณ์)
			return nil, "gone"
		end

		if not p.Enabled then
			sawDisabled = true
		else
			-- ถ้า ActionText เปลี่ยนไปเป็นสเตจถัดไปแล้ว หรือเพิ่งกลับมา Enabled หลังจบอนิเมชันขุด
			if p.ActionText ~= prevActionText then
				return p, "changed"
			end
			if sawDisabled then
				return p, "reenabled"
			end
			-- ถ้าผ่านไป 1.5 วิแล้วยัง Enabled และข้อความเดิมเป๊ะ แสดงว่ารอบนั้นอาจยังไม่ติด ให้ลองกดซ้ำได้
			if (os.clock() - t0) >= 1.5 then
				return p, "unchanged"
			end
		end

		task.wait(0.1)
	end

	local finalPrompt = findPromptInTarget(targetKey, sitePos, false)
	if finalPrompt then
		return finalPrompt, "timeout_enabled"
	end
	return nil, "timeout_disabled"
end

local function startAutoDigChestsLoop()
	local skipUntilMap = {}

	task.spawn(function()
		while isRunning do
			if not state.autoDigChests then
				task.wait(0.2)
				continue
			end

			local char = localPlayer.Character
			local myHum = char and char:FindFirstChildOfClass("Humanoid")
			local myRoot = char and char:FindFirstChild("HumanoidRootPart")

			if not myHum or myHum.Health <= 0 or not myRoot or isCharacterPossessed() then
				setGameSprinting(false)
				task.wait(0.25)
				continue
			end

			local targetKey, prompt, targetPos = findNearestDigTarget(myRoot.Position, skipUntilMap)
			if not prompt or not targetPos then
				if setPranStatus then setPranStatus("No DigSites found", Color3.fromRGB(215, 210, 140)) end
				stopAutoFarmMovement()
				table.clear(skipUntilMap)
				task.wait(0.6)
				continue
			end

			suspendShiftLockForFarm()

			-- ถือพลั่ว (Shovel) อัตโนมัติถ้ามีในกระเป๋า
			local shovel = findToolByName("Shovel", false)
			if shovel and shovel.Parent ~= char then
				pcall(function()
					myHum:EquipTool(shovel)
				end)
			end

			local maxActDist = math.max(5, math.min((prompt.MaxActivationDistance or 14) - 2.5, 9))
			local lastProgressTime = os.clock()
			local lastDist = (targetPos - myRoot.Position).Magnitude
			local ctx = {}
			local reached = false

			myHum:MoveTo(targetPos)

			while isRunning
				and state.autoDigChests
				and prompt.Parent
				and prompt.Enabled
				and myHum.Parent
				and myHum.Health > 0
				and myRoot.Parent
			do
				local livePos = getPromptWorldPos(prompt) or targetPos
				local dist = stepChaseMovement(ctx, char, myHum, myRoot, livePos, nil, maxActDist)

				if setPranStatus then
					local act = prompt.ActionText ~= "" and prompt.ActionText or "DigSite"
					setPranStatus(string.format("%s (%dm)", act, math.floor(dist)), Color3.fromRGB(240, 200, 95))
				end

				if dist <= maxActDist then
					reached = true
					break
				end

				local now = os.clock()
				if dist < lastDist - 1.5 then
					lastDist = dist
					lastProgressTime = now
				elseif now - lastProgressTime > 14 then
					skipUntilMap[targetKey] = now + 20
					break
				end

				task.wait(0.05)
			end

			-- หยุดเดินแล้วทำลำดับ ขุด 3 ครั้ง (Dig 0/3 -> 1/3 -> 2/3) + เปิดกล่อง 1 ครั้ง (Open chest)
			if reached and isRunning and state.autoDigChests then
				setGameSprinting(false)
				if myHum.Parent and myRoot.Parent then
					myHum:MoveTo(myRoot.Position)
				end
				task.wait(0.15)

				local sitePos = getPromptWorldPos(prompt) or targetPos
				local activePrompt = findPromptInTarget(targetKey, sitePos, false) or prompt
				local stuckSameCount = 0

				for attempt = 1, 8 do
					if not isRunning or not state.autoDigChests or not activePrompt or not activePrompt.Parent or not activePrompt.Enabled then
						break
					end

					local actText = tostring(activePrompt.ActionText or "")
					local lowerAct = string.lower(actText)
					local isOpenStage = string.find(lowerAct, "open") ~= nil or string.find(lowerAct, "เปิด") ~= nil

					if isOpenStage then
						-- เช็คกุญแจก่อนกดเปิดกล่อง
						local tier = getPromptChestTier(activePrompt, targetKey)
						if tier and getKeyCountForTier(tier) <= 0 then
							if setPranStatus then
								setPranStatus(string.format("Need Tier %d Key (skip)", tier), Color3.fromRGB(255, 145, 115))
							end
							skipUntilMap[targetKey] = os.clock() + 30
							break
						end
						-- ถ้ารอบแรกยังเปิดไม่ติด ลองถือ Tool กุญแจ Tier นั้นด้วย
						if stuckSameCount >= 1 and tier then
							local keyTool = findKeyToolByTier(tier)
							if keyTool and keyTool.Parent ~= char then
								pcall(function() myHum:EquipTool(keyTool) end)
								task.wait(0.2)
							end
						end
					else
						-- ขั้นขุดดิน: ต้องถือพลั่ว (Shovel) เสมอตามเงื่อนไขเกม
						local curShovel = findToolByName("Shovel", false)
						if curShovel and curShovel.Parent ~= char then
							pcall(function() myHum:EquipTool(curShovel) end)
							task.wait(0.25)
						end
					end

					-- เช็คระยะให้ยังอยู่ในระยะกด Prompt
					local pPos = getPromptWorldPos(activePrompt)
					if pPos and myRoot.Parent and (pPos - myRoot.Position).Magnitude > maxActDist + 1.5 then
						myHum:MoveTo(pPos)
						task.wait(0.3)
						if myHum.Parent and myRoot.Parent then
							myHum:MoveTo(myRoot.Position)
						end
					end

					if setPranStatus then
						setPranStatus(actText ~= "" and (actText .. "...") or "Digging...", isOpenStage and Color3.fromRGB(115, 225, 150) or Color3.fromRGB(240, 205, 95))
					end

					triggerPromptSafely(activePrompt)

					if isOpenStage then
						-- หลังสั่งเปิดกล่อง รอให้ Prompt ปิดลง (เปิดสำเร็จ)
						local nextP, reason = waitUntilDigStageReady(targetKey, sitePos, actText, 3.0)
						if not nextP then
							-- เปิดกล่องเสร็จเรียบร้อย!
							if setPranStatus then
								setPranStatus("Chest Opened!", Color3.fromRGB(115, 225, 150))
							end
							break
						elseif reason == "unchanged" then
							stuckSameCount += 1
							if stuckSameCount >= 2 then
								skipUntilMap[targetKey] = os.clock() + 20
								break
							end
							activePrompt = nextP
						else
							activePrompt = nextP
						end
					else
						-- ขั้นขุดดิน: รอจนจบอนิเมชันขุด (สูงสุด 7 วิ) จน Prompt กลับมาเปิดเป็นสเตจถัดไป (1/3 -> 2/3 -> Open chest)
						local nextP, reason = waitUntilDigStageReady(targetKey, sitePos, actText, 7.0)
						if not nextP then
							break
						end
						if reason == "unchanged" then
							stuckSameCount += 1
							if stuckSameCount >= 2 then
								skipUntilMap[targetKey] = os.clock() + 20
								break
							end
						else
							stuckSameCount = 0
						end
						activePrompt = nextP
					end
				end
			end

			if not anyAutoFarmActive() then
				stopAutoFarmMovement()
				if setPranStatus then setPranStatus("Idle", Color3.fromRGB(175, 185, 200)) end
			end

			task.wait(0.15)
		end
	end)
end

-- ==========================================
-- หมวด Lobby: ระบบ Auto Roll Perk (สุ่มจนกว่า Soul Orbs จะหมด)
-- ==========================================
local setPerkStatus
local setAutoRollToggleState

-- ==========================================
-- ตัวช่วย "หยุดเมื่อได้ Perk ที่ต้องการ" (อ่านรายชื่อ Perk จาก Catalog ของเกม)
-- ==========================================
local perkTools = { list = {}, byId = {}, rank = {} }
do
	local RARITY_ORDER = { "Common", "Uncommon", "Rare", "Epic", "Legendary", "Mythical" }
	for i, r in ipairs(RARITY_ORDER) do
		perkTools.rank[r] = i
	end
	perkTools.rarities = RARITY_ORDER
	perkTools.rarityColors = {
		Common = Color3.fromRGB(176, 184, 196),
		Uncommon = Color3.fromRGB(94, 214, 130),
		Rare = Color3.fromRGB(96, 165, 250),
		Epic = Color3.fromRGB(192, 132, 252),
		Legendary = Color3.fromRGB(251, 191, 36),
		Mythical = Color3.fromRGB(248, 113, 113),
	}

	pcall(function()
		local systems = ReplicatedStorage:FindFirstChild("Systems")
		local perks = systems and systems:FindFirstChild("Perks")
		local catMod = perks and perks:FindFirstChild("Catalog")
		if not catMod then return end
		local cat = require(catMod)
		if type(cat) ~= "table" or type(cat.Definitions) ~= "table" then return end
		local ids = (type(cat.Order) == "table" and #cat.Order > 0) and cat.Order or nil
		if not ids then
			ids = {}
			for id in pairs(cat.Definitions) do
				table.insert(ids, id)
			end
		end
		for _, id in ipairs(ids) do
			local d = cat.Definitions[id]
			if type(d) == "table" then
				local entry = {
					id = tostring(d.Id or id),
					name = tostring(d.Name or id),
					rarity = tostring(d.Rarity or "Common"),
				}
				perkTools.byId[entry.id] = entry
				table.insert(perkTools.list, entry)
			end
		end
		table.sort(perkTools.list, function(a, b)
			local ra, rb = perkTools.rank[a.rarity] or 0, perkTools.rank[b.rarity] or 0
			if ra ~= rb then
				return ra > rb -- หายากอยู่บนสุด
			end
			return a.name < b.name
		end)
	end)

	function perkTools.nameOf(id)
		local e = perkTools.byId[tostring(id)]
		return e and e.name or tostring(id)
	end

	-- คืนค่า true ถ้า perkId นี้ตรงเป้าหมาย (ติ๊กเลือกชื่อไว้ หรือระดับหายากถึงเกณฑ์ที่ตั้งไว้)
	function perkTools.isTarget(id)
		id = tostring(id)
		if state.perkTargets[id] then
			return true
		end
		local minRarity = state.perkStopRarity
		if minRarity then
			local e = perkTools.byId[id]
			local need = perkTools.rank[minRarity]
			if e and need and (perkTools.rank[e.rarity] or 0) >= need then
				return true
			end
		end
		return false
	end

	function perkTools.hasAnyTarget()
		if state.perkStopRarity then
			return true
		end
		for _ in pairs(state.perkTargets) do
			return true
		end
		return false
	end

	function perkTools.targetCount()
		local n = 0
		for _ in pairs(state.perkTargets) do
			n += 1
		end
		return n
	end
end

local function getSoulOrbs()
	return tonumber(localPlayer:GetAttribute("SoulOrbs")) or 0
end

local function getSingleRollCost()
	local base = perkGachaCfg.SingleCost or 50
	if localPlayer:GetAttribute("RobloxPlus") == true and perkGachaCfg.PlusDiscount > 0 then
		return math.max(1, math.floor(base * (1 - perkGachaCfg.PlusDiscount) + 0.5))
	end
	return base
end

local function getPerkRollRemote()
	local systems = ReplicatedStorage:FindFirstChild("Systems")
	local perks = systems and systems:FindFirstChild("Perks")
	local gacha = perks and perks:FindFirstChild("Gacha")
	return gacha and gacha:FindFirstChild("Roll")
end

local function getPerkNpcPosition()
	local tagged = CollectionService:GetTagged(perkGachaCfg.NpcTag)
	for _, npc in ipairs(tagged) do
		if npc:IsA("BasePart") then
			return npc.Position
		elseif npc:IsA("Model") then
			local part = npc:FindFirstChild("HumanoidRootPart") or npc.PrimaryPart or npc:FindFirstChildWhichIsA("BasePart")
			if part then
				return part.Position
			end
		end
	end
	local shaman = workspace:FindFirstChild("Shaman")
	if shaman then
		local part = shaman:FindFirstChild("HumanoidRootPart") or shaman.PrimaryPart or shaman:FindFirstChildWhichIsA("BasePart")
		if part then
			return part.Position
		end
	end
	return nil
end

local function sleepInterruptible(seconds, checkFn)
	local t0 = os.clock()
	while isRunning and checkFn() and (os.clock() - t0) < seconds do
		task.wait(0.1)
	end
end

local function startAutoRollPerkLoop()
	task.spawn(function()
		local totalRolled = 0

		while isRunning do
			if not state.autoRollPerk then
				totalRolled = 0
				task.wait(0.2)
				continue
			end

			local rollRemote = getPerkRollRemote()
			if not rollRemote then
				state.autoRollPerk = false
				if setAutoRollToggleState then setAutoRollToggleState(false) end
				if setPerkStatus then setPerkStatus("Perk Gacha: Lobby Only", Color3.fromRGB(235, 130, 120)) end
				continue
			end

			local singleCost = getSingleRollCost()
			local soul = getSoulOrbs()
			if soul < singleCost then
				state.autoRollPerk = false
				if setAutoRollToggleState then setAutoRollToggleState(false) end
				if setPerkStatus then
					setPerkStatus(string.format("Done! Rolled %dx | Soul: %d", totalRolled, soul), Color3.fromRGB(115, 225, 150))
				end
				continue
			end

			local npcPos = getPerkNpcPosition()
			local char = localPlayer.Character
			local myHum = char and char:FindFirstChildOfClass("Humanoid")
			local myRoot = char and char:FindFirstChild("HumanoidRootPart")

			if npcPos and myHum and myRoot then
				local dist = (npcPos - myRoot.Position).Magnitude
				local maxAllowed = math.max(8, (perkGachaCfg.MaxDistance or 20) - 4)
				if dist > maxAllowed then
					if setPerkStatus then
						setPerkStatus(string.format("Walking to Shaman (%dm)...", math.floor(dist)), Color3.fromRGB(235, 210, 130))
					end
					myHum:MoveTo(npcPos)
					local walkStart = os.clock()
					while isRunning and state.autoRollPerk and myHum.Parent and myRoot.Parent do
						local curDist = (npcPos - myRoot.Position).Magnitude
						if curDist <= maxAllowed then
							break
						end
						if os.clock() - walkStart > 20 then
							break
						end
						myHum:MoveTo(npcPos)
						task.wait(0.2)
					end
					if myHum.Parent and myRoot.Parent then
						myHum:MoveTo(myRoot.Position)
					end
					if not isRunning or not state.autoRollPerk then
						continue
					end
				end
			end

			soul = getSoulOrbs()
			if soul < singleCost then
				continue
			end
			local rollCount = (perkGachaCfg.CanRoll5 and soul >= singleCost * 5) and 5 or 1

			if setPerkStatus then
				setPerkStatus(string.format("Rolling x%d... | Soul: %d", rollCount, soul), Color3.fromRGB(235, 210, 130))
			end

			local okCall, res = pcall(function()
				return rollRemote:InvokeServer("Roll", {}, rollCount)
			end)

			if not isRunning or not state.autoRollPerk then
				continue
			end

			if okCall and type(res) == "table" and res.ok then
				local rolledNow = (type(res.results) == "table" and #res.results > 0) and #res.results or rollCount
				totalRolled += rolledNow
				local remain = getSoulOrbs()

				-- เช็คว่าสุ่มได้ Perk เป้าหมายหรือยัง ถ้าได้ให้หยุดทันที
				local hitEntry = nil
				if type(res.results) == "table" and perkTools.hasAnyTarget() then
					for _, item in ipairs(res.results) do
						if type(item) == "table" and item.perkId and perkTools.isTarget(item.perkId) then
							hitEntry = perkTools.byId[tostring(item.perkId)] or { name = tostring(item.perkId), rarity = "?" }
							break
						end
					end
				end

				if hitEntry then
					state.autoRollPerk = false
					if setAutoRollToggleState then setAutoRollToggleState(false) end
					if setPerkStatus then
						setPerkStatus(
							string.format("GOT: %s (%s) after %dx | Soul: %d", hitEntry.name, hitEntry.rarity, totalRolled, remain),
							perkTools.rarityColors[hitEntry.rarity] or Color3.fromRGB(115, 225, 150)
						)
					end
					continue
				end

				if setPerkStatus then
					setPerkStatus(string.format("Rolled %dx total | Soul: %d", totalRolled, remain), Color3.fromRGB(115, 225, 150))
				end
				if remain < singleCost then
					state.autoRollPerk = false
					if setAutoRollToggleState then setAutoRollToggleState(false) end
					if setPerkStatus then
						setPerkStatus(string.format("Done! Rolled %dx | Soul: %d", totalRolled, remain), Color3.fromRGB(115, 225, 150))
					end
				else
					sleepInterruptible((perkGachaCfg.Cooldown or 3) + 0.2, function()
						return state.autoRollPerk
					end)
				end
			else
				local reason = (okCall and type(res) == "table" and res.reason) and tostring(res.reason) or "Roll failed"
				local lower = string.lower(reason)
				if string.find(lower, "cool") or string.find(lower, "wait") or string.find(lower, "fast") then
					if setPerkStatus then
						setPerkStatus("Cooldown... | Soul: " .. tostring(getSoulOrbs()), Color3.fromRGB(235, 210, 130))
					end
					sleepInterruptible(1.2, function()
						return state.autoRollPerk
					end)
				elseif string.find(lower, "far") or string.find(lower, "near") or string.find(lower, "close") or string.find(lower, "dist") then
					if setPerkStatus then
						setPerkStatus("Move closer to Shaman!", Color3.fromRGB(255, 150, 110))
					end
					sleepInterruptible(1.0, function()
						return state.autoRollPerk
					end)
				else
					state.autoRollPerk = false
					if setAutoRollToggleState then setAutoRollToggleState(false) end
					if setPerkStatus then
						setPerkStatus(reason .. " | Soul: " .. tostring(getSoulOrbs()), Color3.fromRGB(255, 130, 120))
					end
				end
			end
		end
	end)
end

-- ==========================================
-- หมวด Pran: ระบบตัดต้นไม้ (มีด), ขุดแร่ (Pickaxe), และ Auto Heal (Bandage)
-- ==========================================
local gatherAndHeal = {}
do
	local function getClosestPointOnPart(part, refPos)
		local localPos = part.CFrame:PointToObjectSpace(refPos)
		local half = part.Size * 0.5
		local clamped = Vector3.new(
			math.clamp(localPos.X, -half.X, half.X),
			math.clamp(localPos.Y, -half.Y, half.Y),
			math.clamp(localPos.Z, -half.Z, half.Z)
		)
		return part.CFrame:PointToWorldSpace(clamped)
	end

	local function getResourceKey(part)
		if not part or not part.Parent then
			return part
		end
		local model = part:FindFirstAncestorOfClass("Model")
		if model and model ~= workspace and model.Parent ~= nil then
			-- อย่าใช้ Model ใหญ่ระดับแมพ (เช่น MapBarrier หรือขนาดเกิน 120 studs)
			local okSize, ext = pcall(function()
				return model:GetExtentsSize()
			end)
			if okSize and ext and (ext.X > 120 or ext.Y > 120 or ext.Z > 120) then
				return part
			end
			local pName = model.Parent.Name
			local lowerName = string.lower(model.Name)
			if pName == "Map_Forest"
				and not string.find(lowerName, "tree")
				and not string.find(lowerName, "boulder")
				and not string.find(lowerName, "rock")
			then
				return part
			end
			return model
		end
		return part
	end

	local function isModelMarkedBroken(resourceKey)
		if not resourceKey or not resourceKey.GetAttribute then
			return false
		end
		return resourceKey:GetAttribute("Broken") == true
			or resourceKey:GetAttribute("Fallen") == true
			or resourceKey:GetAttribute("Destroyed") == true
			or resourceKey:GetAttribute("Felled") == true
			or resourceKey:GetAttribute("Respawning") == true
	end

	local function isDestructibleIntact(part, resourceKey)
		if not part or not part.Parent or not part:IsDescendantOf(workspace) then
			return false
		end
		if not part.Anchored or not part.CanQuery or part.Transparency >= 0.5 then
			return false
		end
		if not CollectionService:HasTag(part, "Destructible") then
			return false
		end
		if resourceKey and isModelMarkedBroken(resourceKey) then
			return false
		end
		return true
	end

	local function findKnifeTool()
		-- ตัดต้นไม้ต้องใช้มีด/ดาบ (ไม่ใช้ Pickaxe)
		for _, preferred in ipairs({ "Machete", "DuoSwords", "DuoSwordsOld" }) do
			local t = findToolByName(preferred, true)
			if t then
				return t
			end
		end
		local owned = getOwnedMeleeWeapons()
		for _, name in ipairs(owned) do
			if name ~= "Pickaxe" then
				local t = findToolByName(name, true)
				if t then
					return t
				end
			end
		end
		return nil
	end

	local function equipSpecificTool(humanoid, tool, activeFn)
		if not tool or not tool.Parent then
			return nil
		end
		if tool.Parent ~= localPlayer.Character then
			humanoid:EquipTool(tool)
			local waited = 0
			while isRunning and activeFn() and waited < 0.55 do
				task.wait(0.05)
				waited += 0.05
			end
		end
		if tool.Parent == localPlayer.Character then
			return tool
		end
		return nil
	end

	local STANDING_TREE_FOLDERS = {
		JungleForest = true,
		ForestReplacements = true,
		NewTrees = true,
		TreeSamples = true,
	}

	local function isInStandingTreeFolder(inst)
		local mf = workspace:FindFirstChild("Map_Forest")
		if not mf then
			return true
		end
		if inst:IsDescendantOf(mf) then
			local cur = inst
			while cur and cur.Parent and cur.Parent ~= mf do
				cur = cur.Parent
			end
			if cur and cur.Parent == mf then
				return STANDING_TREE_FOLDERS[cur.Name] == true
			end
		end
		return false
	end

	local function isMatchingResourcePart(inst, mode, myPos)
		if not inst or not inst:IsA("BasePart") then
			return false, nil
		end
		local matMatch = false
		if mode == "Ore" then
			matMatch = (inst.Material == Enum.Material.Slate)
		elseif mode == "Wood" then
			if (inst.Material == Enum.Material.Wood or inst.Material == Enum.Material.WoodPlanks) and isInStandingTreeFolder(inst) then
				local lname = string.lower(inst.Name)
				if not string.find(lname, "branch") and not string.find(lname, "twig") and not string.find(lname, "leaf") then
					matMatch = true
				end
			end
		end
		if not matMatch then
			return false, nil
		end

		local surfacePos = getClosestPointOnPart(inst, myPos)
		local bottomY = inst.Position.Y - (inst.Size.Y * 0.5)
		local reachable = (surfacePos.Y <= myPos.Y + 6.5) and (bottomY <= myPos.Y + 5)
		if mode == "Wood" then
			reachable = reachable and (bottomY <= 78 or math.abs(surfacePos.Y - myPos.Y) <= 8)
		end
		if not reachable then
			return false, nil
		end
		return true, surfacePos
	end

	-- หาชิ้นส่วนที่ยังตี/ขุดได้อยู่ภายในต้นไม้/ก้อนหินเดิม (เลือก Trunk ก่อนรากเล็ก ๆ)
	local function findNextPartInSameModel(resourceKey, mode, myPos, skipParts)
		if not resourceKey or not resourceKey.Parent then
			return nil, nil
		end
		if resourceKey:IsA("BasePart") then
			if not skipParts[resourceKey] and isDestructibleIntact(resourceKey, resourceKey) then
				local ok, surf = isMatchingResourcePart(resourceKey, mode, myPos)
				if ok then return resourceKey, surf end
			end
			return nil, nil
		end

		local bestPart, bestSurf, bestScore = nil, nil, math.huge
		for _, desc in ipairs(resourceKey:GetDescendants()) do
			if desc:IsA("BasePart") and not skipParts[desc] and isDestructibleIntact(desc, resourceKey) then
				local ok, surf = isMatchingResourcePart(desc, mode, myPos)
				if ok then
					local dist = (surf - myPos).Magnitude
					-- สำหรับต้นไม้ ให้ความสำคัญกับลำต้น (Trunk) ก่อนรากเล็ก ๆ
					local bonus = 0
					if mode == "Wood" then
						local ln = string.lower(desc.Name)
						if string.find(ln, "trunk") then
							bonus = -15
						elseif string.find(ln, "root") then
							bonus = 8
						end
					end
					local score = dist + bonus
					if score < bestScore then
						bestScore = score
						bestPart = desc
						bestSurf = surf
					end
				end
			end
		end
		return bestPart, bestSurf
	end

	local function findNearestResourcePart(myPos, mode, skipUntilMap)
		local now = os.clock()
		local bestPart, bestKey, bestSurface = nil, nil, nil
		local bestScore = math.huge

		for _, inst in ipairs(CollectionService:GetTagged("Destructible")) do
			if inst:IsA("BasePart") then
				local resourceKey = getResourceKey(inst)
				local skipKeyUntil = skipUntilMap[resourceKey]
				local skipPartUntil = skipUntilMap[inst]
				if (not skipKeyUntil or now >= skipKeyUntil) and (not skipPartUntil or now >= skipPartUntil) then
					if isDestructibleIntact(inst, resourceKey) then
						local ok, surfacePos = isMatchingResourcePart(inst, mode, myPos)
						if ok then
							local dist = (surfacePos - myPos).Magnitude
							local penalty = 0
							if mode == "Wood" then
								local ln = string.lower(inst.Name)
								if string.find(ln, "trunk") then
									penalty = -6
								elseif string.find(ln, "root") then
									penalty = 6
								end
							end
							local score = dist + penalty
							if score < bestScore then
								bestScore = score
								bestPart = inst
								bestKey = resourceKey
								bestSurface = surfacePos
							end
						end
					end
				end
			end
		end

		return bestPart, bestKey, bestSurface
	end

	-- ฟังสัญญาณจากเซิร์ฟเวอร์โดยตรง (WoodChopSound / MiningStoneSound / BreakSound)
	-- เพื่อรู้แน่นอนว่าฟันโดนจริง และต้นไม้ล้ม/หินแตกจริงแล้วค่อยย้าย!
	local lastServerHitTime = { Wood = 0, Ore = 0 }
	local lastServerBreak = {
		Wood = { time = 0, pos = nil },
		Ore = { time = 0, pos = nil },
	}

	pcall(function()
		local systems = ReplicatedStorage:FindFirstChild("Systems")
		local combat = systems and systems:FindFirstChild("Combat")
		local remotes = combat and combat:FindFirstChild("Remotes")
		if not remotes then return end

		local woodChopRemote = remotes:FindFirstChild("WoodChopSound")
		if woodChopRemote and woodChopRemote:IsA("RemoteEvent") then
			table.insert(connections, woodChopRemote.OnClientEvent:Connect(function(attacker)
				if attacker == localPlayer then
					lastServerHitTime.Wood = os.clock()
				end
			end))
		end

		local miningRemote = remotes:FindFirstChild("MiningStoneSound")
		if miningRemote and miningRemote:IsA("RemoteEvent") then
			table.insert(connections, miningRemote.OnClientEvent:Connect(function(attacker)
				if attacker == localPlayer then
					lastServerHitTime.Ore = os.clock()
				end
			end))
		end

		local breakRemote = remotes:FindFirstChild("BreakSound")
		if breakRemote and breakRemote:IsA("RemoteEvent") then
			table.insert(connections, breakRemote.OnClientEvent:Connect(function(pos, kind)
				if typeof(pos) == "Vector3" then
					if kind == "wood" then
						lastServerBreak.Wood = { time = os.clock(), pos = pos }
					elseif kind == "stone" then
						lastServerBreak.Ore = { time = os.clock(), pos = pos }
					end
				end
			end))
		end
	end)

	local function runGatherLoop(mode)
		local skipUntilMap = {}
		local isOre = (mode == "Ore")
		local attrName = isOre and "Iron" or "Wood"
		local function isActive()
			if isOre then
				return state.autoMineOre
			end
			return state.autoChopWood
		end

		task.spawn(function()
			while isRunning do
				if not isActive() then
					task.wait(0.2)
					continue
				end

				local char = localPlayer.Character
				local myHum = char and char:FindFirstChildOfClass("Humanoid")
				local myRoot = char and char:FindFirstChild("HumanoidRootPart")

				if not myHum or myHum.Health <= 0 or not myRoot or isCharacterPossessed() then
					setGameSprinting(false)
					task.wait(0.25)
					continue
				end

				-- เลือกเครื่องมือให้ตรงงาน: ขุดแร่ = Pickaxe, ตัดต้นไม้ = มีด (Machete)
				local neededTool = isOre and findToolByName("Pickaxe", false) or findKnifeTool()
				if not neededTool then
					if setPranStatus then
						setPranStatus(isOre and "Need Pickaxe!" or "Need Knife/Machete!", Color3.fromRGB(255, 130, 120))
					end
					stopAutoFarmMovement()
					task.wait(0.6)
					continue
				end

				local tool = equipSpecificTool(myHum, neededTool, isActive)
				if not tool then
					task.wait(0.3)
					continue
				end

				local part, resourceKey, surfacePos = findNearestResourcePart(myRoot.Position, mode, skipUntilMap)
				if not part or not resourceKey or not surfacePos then
					if setPranStatus then
						setPranStatus(isOre and "Searching Ore..." or "Searching Trees...", Color3.fromRGB(215, 210, 140))
					end
					stopAutoFarmMovement()
					table.clear(skipUntilMap)
					task.wait(0.5)
					continue
				end

				suspendShiftLockForFarm()

				-- บันทึกสถานะเริ่มต้นของต้นไม้/ก้อนหิน: ตีอยู่กับต้น/ก้อนนี้จนกว่าต้นจะล้มหรือหินจะขุดไม่ได้จริง ๆ แล้วค่อยย้าย
				local startTime = os.clock()
				local initPos = part.Position
				local initUp = part.CFrame.UpVector
				local lastGainCount = tonumber(localPlayer:GetAttribute(attrName)) or 0
				local lastValidHitTime = nil
				local swingStartedAt = nil
				local brokenSubParts = {}

				local lastDist = (surfacePos - myRoot.Position).Magnitude
				local lastProgressTime = startTime
				local lastActivateTime = 0
				local ctx = {}
				local modelFinished = false

				myHum:MoveTo(surfacePos)

				while isRunning
					and isActive()
					and myHum.Parent
					and myHum.Health > 0
					and myRoot.Parent
				do
					local now = os.clock()

					-- 1. สำหรับต้นไม้: ถ้าเซิร์ฟเวอร์ส่ง BreakSound("wood") ใกล้ต้นนี้ = ต้นไม้ล้มแล้ว -> ย้ายไปต้นต่อไป!
					if not isOre then
						local brk = lastServerBreak.Wood
						if swingStartedAt and brk and brk.time >= swingStartedAt and brk.pos then
							if (brk.pos - myRoot.Position).Magnitude <= 35 or (part.Parent and (brk.pos - part.Position).Magnitude <= 45) then
								modelFinished = true
								break
							end
						end
					end

					-- 2. เช็คว่าชิ้นส่วนปัจจุบันแตก/ล้ม/หายไปหรือยัง
					local partGoneOrFell = (not isDestructibleIntact(part, resourceKey))
						or ((part.Position - initPos).Magnitude > 4.0)
						or (part.CFrame.UpVector:Dot(initUp) < 0.75)

					if partGoneOrFell then
						brokenSubParts[part] = true
						-- เช็คว่าในต้นไม้/ก้อนหินเดิมยังมีชิ้นส่วนที่ยังขุด/ตัดได้อีกหรือไม่ (ไม่หนีทิ้งหิน/ต้นไม้ที่ยังไม่หมด!)
						local nextPart, nextSurf = findNextPartInSameModel(resourceKey, mode, myRoot.Position, brokenSubParts)
						if nextPart and nextSurf then
							part = nextPart
							initPos = part.Position
							initUp = part.CFrame.UpVector
							lastValidHitTime = now
							lastProgressTime = now
							myHum:MoveTo(nextSurf)
						else
							-- ไม่มีชิ้นส่วนที่ขุด/ตัดได้เหลือในต้น/ก้อนนี้แล้ว -> ย้ายไปต้น/ก้อนต่อไป!
							modelFinished = true
							break
						end
					end

					if tool.Parent ~= char then
						local reTool = isOre and findToolByName("Pickaxe", false) or findKnifeTool()
						tool = equipSpecificTool(myHum, reTool, isActive)
						if not tool then break end
					end

					local liveSurface = getClosestPointOnPart(part, myRoot.Position)
					local curCount = tonumber(localPlayer:GetAttribute(attrName)) or 0
					if curCount > lastGainCount then
						lastGainCount = curCount
						lastValidHitTime = now
						lastProgressTime = now
					end
					if swingStartedAt and lastServerHitTime[mode] >= swingStartedAt then
						if not lastValidHitTime or lastServerHitTime[mode] > lastValidHitTime then
							lastValidHitTime = lastServerHitTime[mode]
							lastProgressTime = now
						end
					end

					local distToSurface = (liveSurface - myRoot.Position).Magnitude

					if setPranStatus then
						local label = isOre and "Mine Ore" or "Chop Wood"
						local col = isOre and Color3.fromRGB(160, 210, 255) or Color3.fromRGB(145, 225, 150)
						setPranStatus(string.format("%s (%dm) | %s: %d", label, math.floor(distToSurface), attrName, curCount), col)
					end

					if distToSurface > 4.2 then
						stepChaseMovement(ctx, char, myHum, myRoot, liveSurface, nil, 3.8)
					else
						setGameSprinting(false)
						if distToSurface > 2.2 then
							myHum:MoveTo(liveSurface)
						else
							local toSurf = Vector3.new(liveSurface.X - myRoot.Position.X, 0, liveSurface.Z - myRoot.Position.Z)
							if toSurf.Magnitude > 0.1 then
								myHum:MoveTo(myRoot.Position + toSurf.Unit * 0.5)
							end
						end

						if not swingStartedAt then
							swingStartedAt = now
							lastValidHitTime = now
						end

						if now - lastActivateTime >= 0.16 then
							lastActivateTime = now
							pcall(function()
								tool:Activate()
							end)
						end

						-- ตีต่อไปเรื่อย ๆ ตราบใดที่ยังฟันโดน (WoodChopSound / MiningStoneSound / ของเพิ่ม)
						-- ถ้าชิ้นนี้ตีไม่เข้าเกิน 4.0 วิ ลองหาชิ้นอื่นในต้น/ก้อนเดียวกันก่อน ถ้าไม่มีค่อยย้ายไปต้น/ก้อนถัดไป!
						if (now - (lastValidHitTime or swingStartedAt)) > 4.0 then
							brokenSubParts[part] = true
							local nextPart, nextSurf = findNextPartInSameModel(resourceKey, mode, myRoot.Position, brokenSubParts)
							if nextPart and nextSurf then
								part = nextPart
								initPos = part.Position
								initUp = part.CFrame.UpVector
								lastValidHitTime = now
								myHum:MoveTo(nextSurf)
							else
								modelFinished = true
								break
							end
						end
					end

					if distToSurface < lastDist - 1.5 then
						lastDist = distToSurface
						lastProgressTime = now
					elseif not swingStartedAt and (now - lastProgressTime > 12) then
						skipUntilMap[resourceKey] = now + 25
						skipUntilMap[part] = now + 25
						break
					end

					task.wait(0.06)
				end

				-- เมื่อต้นไม้ล้มหรือหินขุดไม่ได้แล้ว: ข้ามทั้ง Model ต้น/ก้อนนี้แล้วย้ายไปต้น/ก้อนถัดไป
				if modelFinished then
					local untilTime = os.clock() + 120
					skipUntilMap[resourceKey] = untilTime
					skipUntilMap[part] = untilTime
					if setPranStatus then
						setPranStatus(isOre and "Rock done -> Next..." or "Tree fell -> Next...", Color3.fromRGB(115, 225, 150))
					end
				end

				if not anyAutoFarmActive() then
					stopAutoFarmMovement()
					if setPranStatus then setPranStatus("Idle", Color3.fromRGB(175, 185, 200)) end
				elseif myHum.Parent and myRoot.Parent then
					myHum:MoveTo(myRoot.Position)
				end

				task.wait(0.12)
			end
		end)
	end

	function gatherAndHeal.startAll()
		runGatherLoop("Wood")
		runGatherLoop("Ore")

		-- ลูป Auto Heal (ใช้ BandageSelfHeal อัตโนมัติเมื่อเลือดลด <= 75% และมี Bandage)
		task.spawn(function()
			local lastHealFire = 0
			while isRunning do
				if state.autoHeal then
					local char = localPlayer.Character
					local hum = char and char:FindFirstChildOfClass("Humanoid")
					local bandages = tonumber(localPlayer:GetAttribute("Bandage_Count")) or 0
					if hum and hum.Health > 0 and hum.MaxHealth > 0 and hum.Health <= hum.MaxHealth * 0.75 and bandages > 0 then
						local healEnd = tonumber(localPlayer:GetAttribute("BandageHealEnd")) or 0
						local nowServer = workspace:GetServerTimeNow()
						if nowServer >= healEnd and (os.clock() - lastHealFire) >= 1.2 then
							local systems = ReplicatedStorage:FindFirstChild("Systems")
							local items = systems and systems:FindFirstChild("Items")
							local healRemote = items and items:FindFirstChild("BandageSelfHeal")
							if healRemote then
								lastHealFire = os.clock()
								pcall(function()
									healRemote:FireServer()
								end)
							end
						end
					end
				end
				task.wait(0.25)
			end
		end)
	end
end

-- ==========================================
-- หมวด Pran: ระบบเอาชีวิตรอดและมินิเกมอัตโนมัติ (Fire Lighting, Possession, No Fall, Anti-KB)
-- ==========================================
local survivalTools = {}
do
	local fireLightingActive = false

	local function getFireLightingEvent()
		local systems = ReplicatedStorage:FindFirstChild("Systems")
		if not systems then return nil end
		local fl = systems:FindFirstChild("FireLighting")
		local ev = fl and fl:FindFirstChild("FireLightingEvent")
		if ev and ev:IsA("RemoteEvent") then
			return ev
		end
		local found = systems:FindFirstChild("FireLightingEvent", true)
		if found and found:IsA("RemoteEvent") then
			return found
		end
		return nil
	end

	local function getPossessionEvent()
		local systems = ReplicatedStorage:FindFirstChild("Systems")
		local pos = systems and systems:FindFirstChild("Possession")
		local ev = pos and pos:FindFirstChild("PossessionEvent")
		if ev and ev:IsA("RemoteEvent") then
			return ev
		end
		return nil
	end

	local function isFireMinigameOpen()
		local char = localPlayer.Character
		if char and char:GetAttribute("InFireLighting") == true then
			return true
		end
		local gui = playerGui:FindFirstChild("FireMinigame")
		if gui and gui:IsA("ScreenGui") and gui.Enabled then
			for _, d in ipairs(gui:GetChildren()) do
				if d:IsA("GuiObject") and d.Visible then
					return true
				end
			end
		end
		return fireLightingActive
	end

	local function tapGuiButtons(guiRoot, namePattern)
		if not guiRoot or type(firesignal) ~= "function" then
			return
		end
		for _, desc in ipairs(guiRoot:GetDescendants()) do
			if (desc:IsA("TextButton") or desc:IsA("ImageButton")) and desc.Visible and desc.Active then
				local ok = true
				if namePattern then
					ok = string.find(string.lower(desc.Name), namePattern) ~= nil
				end
				if ok then
					pcall(firesignal, desc.Activated)
				end
			end
		end
	end

	local function bindFireLightingRemote()
		local ev = getFireLightingEvent()
		if not ev then return end
		table.insert(connections, ev.OnClientEvent:Connect(function(action)
			if not isRunning then return end
			local a = string.lower(tostring(action or ""))
			if a == "start" or a == "begin" then
				fireLightingActive = true
			elseif a == "stop" or a == "end" or a == "cancel" or a == "finish" or a == "done" or a == "success" or a == "fail" then
				fireLightingActive = false
			end
		end))
	end

	local function startFireLightingLoop()
		task.spawn(function()
			while isRunning do
				if state.autoFireLighting and not isCharacterPossessed() and isFireMinigameOpen() then
					local ev = getFireLightingEvent()
					if ev then
						pcall(function()
							ev:FireServer("Hit")
						end)
					end
					local gui = playerGui:FindFirstChild("FireMinigame")
					if gui and gui:IsA("ScreenGui") and gui.Enabled then
						tapGuiButtons(gui, "spark")
					end
					task.wait(0.22 + math.random() * 0.10)
				else
					task.wait(0.15)
				end
			end
		end)
	end

	local function startPossessionLoop()
		task.spawn(function()
			while isRunning do
				if state.autoPossession and isCharacterPossessed() then
					local ev = getPossessionEvent()
					if ev then
						pcall(function()
							ev:FireServer("Hit")
						end)
						pcall(function()
							ev:FireServer("Tap")
						end)
					end
					for _, gui in ipairs(playerGui:GetChildren()) do
						if gui:IsA("ScreenGui") and gui.Enabled and string.find(string.lower(gui.Name), "possess") then
							tapGuiButtons(gui, nil)
						end
					end
					if setPranStatus then
						setPranStatus("Auto Possession: Clearing...", Color3.fromRGB(235, 145, 255))
					end
					task.wait(0.14)
				else
					task.wait(0.15)
				end
			end
		end)
	end

	local function bindPhysicsProtections()
		table.insert(connections, RunService.Heartbeat:Connect(function()
			if not isRunning then return end
			if not state.noFallDamage and not state.antiKnockback then
				return
			end

			local char = localPlayer.Character
			if not char then return end
			local myRoot = char:FindFirstChild("HumanoidRootPart")
			local myHum = char:FindFirstChildOfClass("Humanoid")
			if not myRoot or not myHum or myHum.Health <= 0 then
				return
			end

			local possessed = isCharacterPossessed()

			-- 1. No Fall Damage: ตรวจพื้นด้านล่าง 14 studs เมื่อตกเร็วกว่า -42 แล้วลดความเร็วแกน Y เป็น -30 ก่อนแตะพื้น
			if state.noFallDamage and not possessed then
				local vel = myRoot.AssemblyLinearVelocity
				if vel.Y < -42 then
					local params = RaycastParams.new()
					params.FilterType = Enum.RaycastFilterType.Exclude
					params.FilterDescendantsInstances = { char }
					params.RespectCanCollide = true
					local hit = workspace:Raycast(myRoot.Position, Vector3.new(0, -14, 0), params)
					if hit then
						myRoot.AssemblyLinearVelocity = Vector3.new(vel.X, -30, vel.Z)
					end
				end
			end

			-- 2. Anti-Knockback: ลบแรงผลักแปลกปลอมและจำกัดความเร็วแนวราบ (ยกเว้นตอน Dash / ปีนบันได / Possession)
			if state.antiKnockback and not possessed then
				local isClimbing = (char:GetAttribute("Climbing") == true)
					or (char:GetAttribute("LadderSnap") == true)
					or (myHum:GetState() == Enum.HumanoidStateType.Climbing)
				local isDashing = (char:GetAttribute("Dashing") == true)
					or (char:GetAttribute("DashLock") == true)
					or (myRoot:FindFirstChild("DashVelocity") ~= nil)

				for _, child in ipairs(myRoot:GetChildren()) do
					if child:IsA("LinearVelocity") or child:IsA("BodyVelocity") or child:IsA("VectorForce") then
						if child.Name ~= "DashVelocity" and child.Name ~= "DashAttachment" then
							local att0 = child:IsA("LinearVelocity") and child.Attachment0 or (child:IsA("VectorForce") and child.Attachment0 or nil)
							if not (att0 and att0.Name == "DashAttachment") then
								pcall(function()
									child:Destroy()
								end)
							end
						end
					end
				end

				if not isDashing and not isClimbing then
					local vel = myRoot.AssemblyLinearVelocity
					local horiz = Vector3.new(vel.X, 0, vel.Z)
					if horiz.Magnitude > 38 then
						local clamped = horiz.Unit * 24
						myRoot.AssemblyLinearVelocity = Vector3.new(clamped.X, vel.Y, clamped.Z)
					end
				end
			end
		end))
	end

	function survivalTools.startAll()
		bindFireLightingRemote()
		startFireLightingLoop()
		startPossessionLoop()
		bindPhysicsProtections()
	end
end

-- ==========================================
-- หมวด World: สถานะโลก, พยากรณ์บอส 5 วัน และ Auto Extract (ExitVote)
-- ==========================================
local stopAllFarmModesUI = nil -- ผูกจาก buildFarmTab

local worldSystem = {}
do
	local worldConfig = nil
	local ghostSpawnConfig = nil
	pcall(function()
		local systems = ReplicatedStorage:FindFirstChild("Systems")
		local worldFolder = systems and systems:FindFirstChild("World")
		local wc = worldFolder and worldFolder:FindFirstChild("WorldConfig")
		if wc then
			worldConfig = require(wc)
		end
		local ghosts = systems and systems:FindFirstChild("Ghosts")
		local gsc = ghosts and ghosts:FindFirstChild("GhostSpawnConfig")
		if gsc then
			ghostSpawnConfig = require(gsc)
		end
	end)

	local exitVoteState = {
		available = false,
		leaving = false,
		voted = false,
		votes = 0,
		need = 1,
		total = 1,
		countdown = nil,
	}
	local lastVoteSentAt = 0
	local lastTriggerReason = nil

	local function getWorldFolder()
		local systems = ReplicatedStorage:FindFirstChild("Systems")
		return systems and systems:FindFirstChild("World")
	end

	local function getExitVoteRemote()
		local wf = getWorldFolder()
		local ev = wf and wf:FindFirstChild("ExitVote")
		if ev and ev:IsA("RemoteEvent") then
			return ev
		end
		return nil
	end

	local function getBossForDay(dayNum)
		if ghostSpawnConfig and type(ghostSpawnConfig.BossFor) == "function" then
			local ok, bossName = pcall(ghostSpawnConfig.BossFor, dayNum)
			if ok and type(bossName) == "string" and bossName ~= "" then
				return bossName
			end
		end
		return nil
	end

	local function hasActiveBoss()
		local ghostsFolder = workspace:FindFirstChild("Ghosts")
		if not ghostsFolder then return false, nil end
		local bossFolder = ghostsFolder:FindFirstChild("Boss")
		if bossFolder then
			for _, desc in ipairs(bossFolder:GetDescendants()) do
				if desc:IsA("Humanoid") and desc.Health > 0 and desc.Parent then
					return true, desc.Parent.Name
				end
			end
		end
		for _, desc in ipairs(ghostsFolder:GetDescendants()) do
			if desc:IsA("Humanoid") and desc.Health > 0 and desc.MaxHealth >= 300 and desc.Parent then
				return true, desc.Parent.Name
			end
		end
		return false, nil
	end

	local function hasActiveFlyingGhost()
		local ghostsFolder = workspace:FindFirstChild("Ghosts")
		if not ghostsFolder then return false, nil end
		for _, desc in ipairs(ghostsFolder:GetDescendants()) do
			if desc:IsA("Humanoid") and desc.Health > 0 and desc.Parent and desc.Parent:IsA("Model") then
				local model = desc.Parent
				local lowerName = string.lower(model.Name)
				local isFlying = string.find(lowerName, "kahuk") ~= nil
					or string.find(lowerName, "krasue") ~= nil
					or model:GetAttribute("FlapAnchor") ~= nil
					or model:GetAttribute("FlapPeriod") ~= nil
					or desc:GetAttribute("FlapAnchor") ~= nil
					or desc:GetAttribute("FlapPeriod") ~= nil
				if isFlying then
					return true, model.Name
				end
			end
		end
		return false, nil
	end

	function worldSystem.formatCountdown(sec)
		local s = math.max(0, math.floor(tonumber(sec) or 0))
		local m = math.floor(s / 60)
		local r = s % 60
		return string.format("%02d:%02d", m, r)
	end

	function worldSystem.getSnapshot()
		local wf = getWorldFolder()
		local day = (wf and tonumber(wf:GetAttribute("WorldDay"))) or 1
		local dayMin = (wf and tonumber(wf:GetAttribute("DayMin"))) or 4
		local nightMin = (wf and tonumber(wf:GetAttribute("NightMin"))) or 3
		local dayVariant = (wf and wf:GetAttribute("DayVariant")) or "Clear"
		local nightVariant = (wf and wf:GetAttribute("NightVariant")) or "Normal"

		local dawn = (worldConfig and tonumber(worldConfig.Dawn)) or 6
		local dusk = (worldConfig and tonumber(worldConfig.Dusk)) or 18
		local hour = dawn
		if wf and worldConfig and type(worldConfig.Now) == "function" then
			local ok, h = pcall(worldConfig.Now, wf)
			if ok and tonumber(h) then
				hour = tonumber(h)
			end
		else
			hour = Lighting.ClockTime
		end

		local isDay = (hour >= dawn and hour < dusk)
		local secLeft = 0
		if isDay then
			local span = math.max(0.1, dusk - dawn)
			secLeft = ((dusk - hour) / span) * (dayMin * 60)
		else
			local nightSpan = math.max(0.1, 24 - (dusk - dawn))
			local hrsLeft = (hour >= dusk) and ((24 - hour) + dawn) or (dawn - hour)
			secLeft = (hrsLeft / nightSpan) * (nightMin * 60)
		end

		local tonightBoss = getBossForDay(day)
		local nextBossDay, nextBossName = nil, nil
		for d = day, day + 20 do
			local bn = getBossForDay(d)
			if bn then
				nextBossDay = d
				nextBossName = bn
				break
			end
		end

		local forecast = {}
		for offset = 1, 5 do
			local fd = day + offset
			local bn = getBossForDay(fd)
			table.insert(forecast, {
				day = fd,
				boss = bn,
			})
		end

		return {
			inForest = (currentZone == "Pran" and wf ~= nil),
			day = day,
			hour = hour,
			isDay = isDay,
			secondsToTransition = secLeft,
			dayVariant = tostring(dayVariant),
			nightVariant = tostring(nightVariant),
			tonightBoss = tonightBoss,
			nextBossDay = nextBossDay,
			nextBossName = nextBossName,
			forecast = forecast,
			exitState = exitVoteState,
			lastTriggerReason = lastTriggerReason,
		}
	end

	local function stopAllFarmsForExtract()
		state.autoFarmAnimals = false
		state.autoFarmMonsters = false
		state.autoDigChests = false
		state.autoChopWood = false
		state.autoMineOre = false
		if stopAllFarmModesUI then
			pcall(stopAllFarmModesUI)
		end
		syncPassObstacles()
		stopAutoFarmMovement()
	end

	local function evaluateAutoExtract()
		if currentZone ~= "Pran" then
			return nil
		end
		local snap = worldSystem.getSnapshot()
		if not snap.inForest then
			return nil
		end

		if state.autoExitByDay then
			local targetDay = math.max(1, math.floor(tonumber(state.autoExitTargetDay) or 5))
			if snap.day >= targetDay then
				return string.format("Target Day %d reached", targetDay)
			end
		end

		if state.autoExitOnBoss then
			local bossUp, bossName = hasActiveBoss()
			if bossUp then
				return "Boss Spawned: " .. tostring(bossName or "Boss")
			end
		end

		if state.autoExitOnFlyingGhost then
			local flyUp, flyName = hasActiveFlyingGhost()
			if flyUp then
				return "Flying Ghost: " .. tostring(flyName or "Ghost")
			end
		end

		if state.autoExitPreBoss then
			if snap.tonightBoss and snap.isDay and snap.secondsToTransition <= 45 then
				return string.format("Pre-Boss (%s in %s)", snap.tonightBoss, worldSystem.formatCountdown(snap.secondsToTransition))
			end
		end

		if state.autoExitOnBloodMoon then
			if snap.nightVariant == "BloodMoon" and (not snap.isDay or snap.secondsToTransition <= 30) then
				return "BloodMoon Detected"
			end
		end

		return nil
	end

	function worldSystem.startAll()
		local ev = getExitVoteRemote()
		if ev then
			table.insert(connections, ev.OnClientEvent:Connect(function(action, payload)
				if not isRunning then return end
				if action == "State" and type(payload) == "table" then
					exitVoteState = payload
				end
			end))
			if currentZone == "Pran" then
				pcall(function()
					ev:FireServer("Get")
				end)
			end
		end

		task.spawn(function()
			while isRunning do
				local reason = evaluateAutoExtract()
				if reason then
					lastTriggerReason = reason
					stopAllFarmsForExtract()
					if setPranStatus then
						setPranStatus("Auto Extract: " .. reason, Color3.fromRGB(110, 225, 245))
					end

					local remote = getExitVoteRemote()
					local now = os.clock()
					if remote and not exitVoteState.voted and not exitVoteState.leaving and (now - lastVoteSentAt >= 3.0) then
						lastVoteSentAt = now
						pcall(function()
							remote:FireServer("Vote")
						end)
					end
				end
				task.wait(0.5)
			end
		end)
	end
end

-- ==========================================
-- ฟังก์ชันปิดการทำงานและล้างทรัพยากรทั้งหมด
-- ==========================================
local function cleanup()
	if not isRunning then
		return
	end
	isRunning = false
	state.autoHeal = false
	state.killAura = false
	state.autoSkill = false
	state.autoFireLighting = false
	state.autoPossession = false
	state.noFallDamage = false
	state.antiKnockback = false
	state.autoExitByDay = false
	state.autoExitOnBoss = false
	state.autoExitOnFlyingGhost = false
	state.autoExitPreBoss = false
	state.autoExitOnBloodMoon = false
	state.autoFarmAnimals = false
	state.autoFarmMonsters = false
	state.autoDigChests = false
	state.autoChopWood = false
	state.autoMineOre = false
	state.autoRollPerk = false
	state.autoJoinForest = false
	state.passObstaclesManual = false
	stopAutoFarmMovement()

	pcall(function()
		RunService:UnbindFromRenderStep(SCRIPT_ID .. "_Fullbright")
	end)
	campfireMarkers.cleanup()

	for _, conn in ipairs(connections) do
		if typeof(conn) == "RBXScriptConnection" and conn.Connected then
			conn:Disconnect()
		end
	end
	table.clear(connections)

	local modelsToRemove = {}
	for model in pairs(trackedMonsters) do
		table.insert(modelsToRemove, model)
	end
	for _, model in ipairs(modelsToRemove) do
		removeMonsterESP(model)
	end

	local campfiresToRemove = {}
	for target in pairs(trackedCampfires) do
		table.insert(campfiresToRemove, target)
	end
	for _, target in ipairs(campfiresToRemove) do
		removeCampfireESP(target)
	end

	restoreObstaclesImmediate()
	restoreLighting()

	if screenGui and screenGui.Parent then
		screenGui:Destroy()
	end
	screenGui = nil

	if env[SCRIPT_ID] == instanceToken then
		env[SCRIPT_ID] = nil
	end
end

instanceToken.Cleanup = cleanup
env[SCRIPT_ID] = instanceToken

RunService:BindToRenderStep(SCRIPT_ID .. "_Fullbright", Enum.RenderPriority.Last.Value + 1000, function()
	if isRunning and state.fullbright then
		applyFullbright()
	end
end)

local existingGhosts = workspace:FindFirstChild("Ghosts")
if existingGhosts then
	bindGhostsFolder(existingGhosts)
end
table.insert(connections, workspace.ChildAdded:Connect(function(child)
	if isRunning and child.Name == "Ghosts" then
		bindGhostsFolder(child)
	end
end))

-- ==========================================
-- สร้าง UI โฉมใหม่ (Pran Hub v2 - รองรับทั้งมือถือและ PC เต็มรูปแบบ)
-- ==========================================
local function buildPranHubUI()
	local TweenService = game:GetService("TweenService")
	local PathfindingService = game:GetService("PathfindingService")

	local isTouchDevice = UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled
	local BASE_W = 496
	local BASE_H = 332

	-- ชุดสีธีม Obsidian & Emerald (สะอาดตา อ่านง่ายทั้งจอมือถือและจอคอม)
	local THEME = {
		WindowBg = Color3.fromRGB(15, 18, 25),
		SidebarBg = Color3.fromRGB(11, 13, 19),
		HeaderBg = Color3.fromRGB(18, 22, 31),
		CardBg = Color3.fromRGB(22, 26, 37),
		ControlBg = Color3.fromRGB(30, 36, 50),
		ControlHover = Color3.fromRGB(39, 47, 65),
		InputBg = Color3.fromRGB(14, 17, 24),
		Border = Color3.fromRGB(45, 54, 72),
		BorderSoft = Color3.fromRGB(34, 41, 56),
		Accent = Color3.fromRGB(34, 197, 94),
		AccentDark = Color3.fromRGB(22, 138, 66),
		Blue = Color3.fromRGB(59, 130, 246),
		Amber = Color3.fromRGB(217, 145, 36),
		Danger = Color3.fromRGB(225, 68, 68),
		TextPrimary = Color3.fromRGB(241, 245, 249),
		TextSecondary = Color3.fromRGB(148, 163, 184),
		TextMuted = Color3.fromRGB(100, 116, 139),
		SwitchOff = Color3.fromRGB(48, 56, 74),
		Knob = Color3.fromRGB(248, 250, 252),
	}

	local function applyFont(obj, weight)
		local ok = pcall(function()
			local w = (weight == "Bold" and Enum.FontWeight.Bold)
				or (weight == "SemiBold" and Enum.FontWeight.SemiBold)
				or (weight == "Medium" and Enum.FontWeight.Medium)
				or Enum.FontWeight.Regular
			obj.FontFace = Font.new("rbxasset://fonts/families/GothamSSm.json", w, Enum.FontStyle.Normal)
		end)
		if not ok then
			obj.Font = (weight == "Bold" and Enum.Font.SourceSansBold)
				or (weight == "SemiBold" and Enum.Font.SourceSansSemibold)
				or Enum.Font.SourceSans
		end
	end

	local function addCorner(parent, radius)
		local c = Instance.new("UICorner")
		c.CornerRadius = UDim.new(0, radius)
		c.Parent = parent
		return c
	end

	local function addStroke(parent, color, thickness, transparency)
		local s = Instance.new("UIStroke")
		s.Color = color or THEME.Border
		s.Thickness = thickness or 1
		s.Transparency = transparency or 0
		s.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
		s.Parent = parent
		return s
	end

	local function tweenObj(obj, duration, props, style, dir)
		if not obj or not obj.Parent then
			return
		end
		pcall(function()
			TweenService:Create(
				obj,
				TweenInfo.new(duration or 0.16, style or Enum.EasingStyle.Quad, dir or Enum.EasingDirection.Out),
				props
			):Play()
		end)
	end

	local function getViewportSize()
		local cam = workspace.CurrentCamera
		if cam and cam.ViewportSize.X > 0 and cam.ViewportSize.Y > 0 then
			return cam.ViewportSize
		end
		return Vector2.new(1280, 720)
	end

	-- ScreenGui หลัก (IgnoreGuiInset + DisplayOrder สูงกว่าปุ่มควบคุมมือถือของเกม)
	screenGui = Instance.new("ScreenGui")
	screenGui.Name = "SimpleESP_UI"
	screenGui.ResetOnSpawn = false
	screenGui.IgnoreGuiInset = true
	screenGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	screenGui.DisplayOrder = 100
	screenGui.Parent = playerGui

	-- ==========================================
	-- ปุ่มลอยสำหรับเปิด/ซ่อน UI (รองรับทัชสกรีนมือถือ + ลากย้ายได้อิสระ)
	-- ==========================================
	local togglePill = Instance.new("TextButton")
	togglePill.Name = "PranTogglePill"
	togglePill.AnchorPoint = Vector2.new(0, 0)
	togglePill.Size = UDim2.fromOffset(102, 34)
	if type(state.pillPos) == "table" and tonumber(state.pillPos.x) and tonumber(state.pillPos.y) then
		togglePill.Position = UDim2.fromOffset(tonumber(state.pillPos.x), tonumber(state.pillPos.y))
	else
		togglePill.Position = UDim2.fromOffset(16, 56)
	end
	togglePill.BackgroundColor3 = THEME.WindowBg
	togglePill.BackgroundTransparency = 0.08
	togglePill.BorderSizePixel = 0
	togglePill.AutoButtonColor = false
	togglePill.Text = ""
	togglePill.ZIndex = 20
	togglePill.Parent = screenGui
	addCorner(togglePill, 17)
	local pillStroke = addStroke(togglePill, THEME.Border, 1.2, 0.1)

	local pillScale = Instance.new("UIScale")
	pillScale.Scale = 1
	pillScale.Parent = togglePill

	local pillDot = Instance.new("Frame")
	pillDot.Name = "StatusDot"
	pillDot.Size = UDim2.fromOffset(8, 8)
	pillDot.Position = UDim2.new(0, 12, 0.5, -4)
	pillDot.BackgroundColor3 = THEME.Blue
	pillDot.BorderSizePixel = 0
	pillDot.ZIndex = 21
	pillDot.Parent = togglePill
	addCorner(pillDot, 99)

	local pillLabel = Instance.new("TextLabel")
	pillLabel.Size = UDim2.new(1, -28, 1, 0)
	pillLabel.Position = UDim2.fromOffset(25, 0)
	pillLabel.BackgroundTransparency = 1
	pillLabel.Text = "Pran Hub"
	pillLabel.TextColor3 = THEME.TextPrimary
	pillLabel.TextSize = 13
	pillLabel.TextXAlignment = Enum.TextXAlignment.Left
	pillLabel.ZIndex = 21
	applyFont(pillLabel, "Bold")
	pillLabel.Parent = togglePill

	local function refreshActivityIndicators()
		local active = anyAutoFarmActive() or state.killAura or state.autoRollPerk or state.autoJoinForest
		local col = active and THEME.Accent or THEME.Blue
		tweenObj(pillDot, 0.2, { BackgroundColor3 = col })
		tweenObj(pillStroke, 0.2, { Color = active and THEME.AccentDark or THEME.Border })
	end

	-- ==========================================
	-- หน้าต่างหลัก (Responsive Scale + จัดหมวดหมู่ด้วย Sidebar)
	-- ==========================================
	local mainFrame = Instance.new("Frame")
	mainFrame.Name = "MainWindow"
	mainFrame.AnchorPoint = Vector2.new(0.5, 0.5)
	mainFrame.Size = UDim2.fromOffset(BASE_W, BASE_H)
	mainFrame.BackgroundColor3 = THEME.WindowBg
	mainFrame.BorderSizePixel = 0
	mainFrame.ClipsDescendants = true
	mainFrame.Active = true
	mainFrame.ZIndex = 5
	mainFrame.Parent = screenGui
	addCorner(mainFrame, 12)
	addStroke(mainFrame, THEME.Border, 1.2, 0.05)

	local windowScale = Instance.new("UIScale")
	windowScale.Scale = 1
	windowScale.Parent = mainFrame

	local currentFitScale = 1
	local isWindowOpen = true

	local function clampWindowPosition()
		local vp = getViewportSize()
		local halfW = (BASE_W * currentFitScale) * 0.5
		local halfH = (BASE_H * currentFitScale) * 0.5
		local pad = 8
		local minX = math.min(vp.X * 0.5, halfW + pad)
		local maxX = math.max(vp.X * 0.5, vp.X - halfW - pad)
		local minY = math.min(vp.Y * 0.5, halfH + pad)
		local maxY = math.max(vp.Y * 0.5, vp.Y - halfH - pad)
		local curX = mainFrame.Position.X.Offset
		local curY = mainFrame.Position.Y.Offset
		mainFrame.Position = UDim2.fromOffset(
			math.clamp(curX, minX, maxX),
			math.clamp(curY, minY, maxY)
		)
	end

	local function clampPillPosition()
		local vp = getViewportSize()
		local w = 102 * pillScale.Scale
		local h = 34 * pillScale.Scale
		local curX = togglePill.Position.X.Offset
		local curY = togglePill.Position.Y.Offset
		togglePill.Position = UDim2.fromOffset(
			math.clamp(curX, 8, math.max(8, vp.X - w - 8)),
			math.clamp(curY, 8, math.max(8, vp.Y - h - 8))
		)
	end

	local function updateResponsiveLayout(recenter)
		local vp = getViewportSize()
		local smallScreen = (vp.Y <= 480) or (vp.X <= 760) or isTouchDevice
		local marginX = smallScreen and 20 or 48
		local marginY = smallScreen and 26 or 64
		local maxScale = smallScreen and 0.98 or 1.05
		local fit = math.min((vp.X - marginX) / BASE_W, (vp.Y - marginY) / BASE_H)
		currentFitScale = math.clamp(fit, 0.56, maxScale)

		if isWindowOpen then
			windowScale.Scale = currentFitScale
		end
		pillScale.Scale = smallScreen and math.clamp(vp.Y / 400, 0.88, 1.02) or 1

		if recenter then
			mainFrame.Position = UDim2.fromOffset(math.floor(vp.X * 0.5), math.floor(vp.Y * 0.5))
		end
		clampWindowPosition()
		clampPillPosition()
	end

	updateResponsiveLayout(true)

	-- ฟังการเปลี่ยนขนาดหน้าจอ / หมุนจอมือถือ
	local camViewportConn = nil
	local function bindCameraViewport()
		if camViewportConn and camViewportConn.Connected then
			camViewportConn:Disconnect()
		end
		local cam = workspace.CurrentCamera
		if cam then
			camViewportConn = cam:GetPropertyChangedSignal("ViewportSize"):Connect(function()
				if isRunning then
					updateResponsiveLayout(false)
				end
			end)
			table.insert(connections, camViewportConn)
		end
	end
	bindCameraViewport()
	table.insert(connections, workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(function()
		if isRunning then
			bindCameraViewport()
			updateResponsiveLayout(false)
		end
	end))

	local function setWindowOpen(open)
		isWindowOpen = open
		if open then
			mainFrame.Visible = true
			clampWindowPosition()
			windowScale.Scale = currentFitScale * 0.92
			tweenObj(windowScale, 0.18, { Scale = currentFitScale }, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
		else
			tweenObj(windowScale, 0.12, { Scale = currentFitScale * 0.90 }, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
			task.delay(0.12, function()
				if isRunning and not isWindowOpen and mainFrame and mainFrame.Parent then
					mainFrame.Visible = false
				end
			end)
		end
	end

	-- ระบบลากแบบรองรับทั้งเมาส์และนิ้วสัมผัส (กันนิ้วจอยเกมตีกันด้วย activeDragInput)
	local function enableUnifiedDrag(handle, target, clampFn, onTap, onDragEnd)
		local dragging = false
		local activeInput = nil
		local startInputPos = nil
		local startObjPos = nil
		local movedDistance = 0

		table.insert(connections, handle.InputBegan:Connect(function(input)
			if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
				dragging = true
				activeInput = input
				startInputPos = input.Position
				startObjPos = target.Position
				movedDistance = 0
			end
		end))

		table.insert(connections, UserInputService.InputChanged:Connect(function(input)
			if not dragging then
				return
			end
			local isMatch = (input.UserInputType == Enum.UserInputType.MouseMovement and activeInput and activeInput.UserInputType == Enum.UserInputType.MouseButton1)
				or (input.UserInputType == Enum.UserInputType.Touch and input == activeInput)
			if isMatch then
				local delta = input.Position - startInputPos
				movedDistance = math.max(movedDistance, delta.Magnitude)
				if movedDistance >= 4 or not onTap then
					target.Position = UDim2.fromOffset(
						math.floor(startObjPos.X.Offset + delta.X),
						math.floor(startObjPos.Y.Offset + delta.Y)
					)
					if clampFn then
						clampFn()
					end
				end
			end
		end))

		table.insert(connections, UserInputService.InputEnded:Connect(function(input)
			if not dragging then
				return
			end
			local isEnd = (input == activeInput)
				or (activeInput and activeInput.UserInputType == Enum.UserInputType.MouseButton1 and input.UserInputType == Enum.UserInputType.MouseButton1)
			if isEnd then
				dragging = false
				activeInput = nil
				if clampFn then
					clampFn()
				end
				if onTap and movedDistance < 10 then
					onTap()
				elseif onDragEnd and movedDistance >= 10 then
					onDragEnd()
				end
			end
		end))
	end

	enableUnifiedDrag(togglePill, togglePill, clampPillPosition, function()
		setWindowOpen(not isWindowOpen)
	end, function()
		state.pillPos = { x = togglePill.Position.X.Offset, y = togglePill.Position.Y.Offset }
		configManager.save()
	end)

	local resetUICallbacks = {}

	-- ==========================================
	-- แถบด้านซ้าย (Sidebar Navigation)
	-- ==========================================
	local SIDEBAR_W = 120

	local sidebar = Instance.new("Frame")
	sidebar.Name = "Sidebar"
	sidebar.Size = UDim2.new(0, SIDEBAR_W, 1, 0)
	sidebar.Position = UDim2.fromOffset(0, 0)
	sidebar.BackgroundColor3 = THEME.SidebarBg
	sidebar.BorderSizePixel = 0
	sidebar.ZIndex = 6
	sidebar.Parent = mainFrame

	local sidebarLine = Instance.new("Frame")
	sidebarLine.Size = UDim2.new(0, 1, 1, 0)
	sidebarLine.Position = UDim2.new(1, -1, 0, 0)
	sidebarLine.BackgroundColor3 = THEME.BorderSoft
	sidebarLine.BorderSizePixel = 0
	sidebarLine.ZIndex = 7
	sidebarLine.Parent = sidebar

	-- โลโก้ + ชื่อ Hub ด้านบนซ้าย (ใช้ลากหน้าต่างได้ด้วย)
	local brandBox = Instance.new("Frame")
	brandBox.Name = "BrandBox"
	brandBox.Size = UDim2.new(1, 0, 0, 58)
	brandBox.BackgroundTransparency = 1
	brandBox.ZIndex = 7
	brandBox.Parent = sidebar

	local brandBadge = Instance.new("Frame")
	brandBadge.Size = UDim2.fromOffset(26, 26)
	brandBadge.Position = UDim2.fromOffset(12, 11)
	brandBadge.BackgroundColor3 = THEME.Accent
	brandBadge.BorderSizePixel = 0
	brandBadge.ZIndex = 8
	brandBadge.Parent = brandBox
	addCorner(brandBadge, 7)

	local badgeGrad = Instance.new("UIGradient")
	badgeGrad.Color = ColorSequence.new(Color3.fromRGB(52, 211, 153), Color3.fromRGB(16, 155, 88))
	badgeGrad.Rotation = 45
	badgeGrad.Parent = brandBadge

	local badgeLetter = Instance.new("TextLabel")
	badgeLetter.Size = UDim2.fromScale(1, 1)
	badgeLetter.BackgroundTransparency = 1
	badgeLetter.Text = "P"
	badgeLetter.TextColor3 = Color3.fromRGB(10, 20, 14)
	badgeLetter.TextSize = 15
	badgeLetter.ZIndex = 9
	applyFont(badgeLetter, "Bold")
	badgeLetter.Parent = brandBadge

	local brandTitle = Instance.new("TextLabel")
	brandTitle.Size = UDim2.new(1, -46, 0, 16)
	brandTitle.Position = UDim2.fromOffset(44, 10)
	brandTitle.BackgroundTransparency = 1
	brandTitle.Text = "PRAN"
	brandTitle.TextColor3 = THEME.TextPrimary
	brandTitle.TextSize = 14
	brandTitle.TextXAlignment = Enum.TextXAlignment.Left
	brandTitle.ZIndex = 8
	applyFont(brandTitle, "Bold")
	brandTitle.Parent = brandBox

	local zoneTag = Instance.new("TextLabel")
	zoneTag.Size = UDim2.new(1, -46, 0, 13)
	zoneTag.Position = UDim2.fromOffset(44, 26)
	zoneTag.BackgroundTransparency = 1
	zoneTag.Text = (currentZone == "Lobby") and "LOBBY" or "FOREST"
	zoneTag.TextColor3 = (currentZone == "Lobby") and THEME.Blue or THEME.Accent
	zoneTag.TextSize = 10
	zoneTag.TextXAlignment = Enum.TextXAlignment.Left
	zoneTag.ZIndex = 8
	applyFont(zoneTag, "Bold")
	zoneTag.Parent = brandBox

	-- กล่องปุ่มแท็บด้านซ้าย
	local navHolder = Instance.new("Frame")
	navHolder.Size = UDim2.new(1, -16, 1, -124)
	navHolder.Position = UDim2.fromOffset(8, 62)
	navHolder.BackgroundTransparency = 1
	navHolder.ZIndex = 7
	navHolder.Parent = sidebar

	local navLayout = Instance.new("UIListLayout")
	navLayout.Padding = UDim.new(0, 6)
	navLayout.SortOrder = Enum.SortOrder.LayoutOrder
	navLayout.Parent = navHolder

	-- กล่องข้อมูลย่อด้านล่าง Sidebar (Soul Orbs ใน Lobby / Bandage ใน Forest)
	local sideStats = Instance.new("Frame")
	sideStats.Size = UDim2.new(1, -16, 0, 48)
	sideStats.Position = UDim2.new(0, 8, 1, -56)
	sideStats.BackgroundColor3 = THEME.CardBg
	sideStats.BorderSizePixel = 0
	sideStats.ZIndex = 7
	sideStats.Parent = sidebar
	addCorner(sideStats, 8)
	addStroke(sideStats, THEME.BorderSoft, 1, 0)

	local sideStatVal = Instance.new("TextLabel")
	sideStatVal.Size = UDim2.new(1, -12, 0, 18)
	sideStatVal.Position = UDim2.fromOffset(8, 6)
	sideStatVal.BackgroundTransparency = 1
	sideStatVal.TextColor3 = THEME.TextPrimary
	sideStatVal.TextSize = 12
	sideStatVal.TextXAlignment = Enum.TextXAlignment.Left
	sideStatVal.TextTruncate = Enum.TextTruncate.AtEnd
	sideStatVal.ZIndex = 8
	applyFont(sideStatVal, "SemiBold")
	sideStatVal.Parent = sideStats

	local sideHint = Instance.new("TextLabel")
	sideHint.Size = UDim2.new(1, -12, 0, 14)
	sideHint.Position = UDim2.fromOffset(8, 26)
	sideHint.BackgroundTransparency = 1
	sideHint.Text = isTouchDevice and "Tap pill to hide" or "Press [INS/END] to hide"
	sideHint.TextColor3 = THEME.TextMuted
	sideHint.TextSize = 10
	sideHint.TextXAlignment = Enum.TextXAlignment.Left
	sideHint.ZIndex = 8
	applyFont(sideHint, "Medium")
	sideHint.Parent = sideStats

	local function refreshSideStat()
		if not isRunning or not sideStatVal.Parent then
			return
		end
		if currentZone == "Lobby" then
			sideStatVal.Text = "Soul: " .. tostring(getSoulOrbs())
			sideStatVal.TextColor3 = Color3.fromRGB(147, 197, 253)
		else
			local b = tonumber(localPlayer:GetAttribute("Bandage_Count")) or 0
			sideStatVal.Text = "Bandage: " .. tostring(b)
			sideStatVal.TextColor3 = Color3.fromRGB(134, 239, 172)
		end
	end
	refreshSideStat()
	table.insert(connections, localPlayer:GetAttributeChangedSignal("SoulOrbs"):Connect(refreshSideStat))
	table.insert(connections, localPlayer:GetAttributeChangedSignal("Bandage_Count"):Connect(refreshSideStat))

	-- ==========================================
	-- พื้นที่ด้านขวา (Header + Content Scroll + Footer Status)
	-- ==========================================
	local rightPane = Instance.new("Frame")
	rightPane.Name = "RightPane"
	rightPane.Size = UDim2.new(1, -SIDEBAR_W, 1, 0)
	rightPane.Position = UDim2.fromOffset(SIDEBAR_W, 0)
	rightPane.BackgroundTransparency = 1
	rightPane.ZIndex = 6
	rightPane.Parent = mainFrame

	local topBar = Instance.new("Frame")
	topBar.Name = "TopBar"
	topBar.Size = UDim2.new(1, 0, 0, 42)
	topBar.BackgroundColor3 = THEME.HeaderBg
	topBar.BorderSizePixel = 0
	topBar.ZIndex = 7
	topBar.Parent = rightPane

	local topBarLine = Instance.new("Frame")
	topBarLine.Size = UDim2.new(1, 0, 0, 1)
	topBarLine.Position = UDim2.new(0, 0, 1, -1)
	topBarLine.BackgroundColor3 = THEME.BorderSoft
	topBarLine.BorderSizePixel = 0
	topBarLine.ZIndex = 8
	topBarLine.Parent = topBar

	local pageTitleLabel = Instance.new("TextLabel")
	pageTitleLabel.Size = UDim2.new(1, -88, 0, 18)
	pageTitleLabel.Position = UDim2.fromOffset(14, 5)
	pageTitleLabel.BackgroundTransparency = 1
	pageTitleLabel.Text = "Farm"
	pageTitleLabel.TextColor3 = THEME.TextPrimary
	pageTitleLabel.TextSize = 14
	pageTitleLabel.TextXAlignment = Enum.TextXAlignment.Left
	pageTitleLabel.ZIndex = 8
	applyFont(pageTitleLabel, "Bold")
	pageTitleLabel.Parent = topBar

	local pageSubLabel = Instance.new("TextLabel")
	pageSubLabel.Size = UDim2.new(1, -88, 0, 14)
	pageSubLabel.Position = UDim2.fromOffset(14, 23)
	pageSubLabel.BackgroundTransparency = 1
	pageSubLabel.Text = "Auto farm & target filters"
	pageSubLabel.TextColor3 = THEME.TextSecondary
	pageSubLabel.TextSize = 11
	pageSubLabel.TextXAlignment = Enum.TextXAlignment.Left
	pageSubLabel.TextTruncate = Enum.TextTruncate.AtEnd
	pageSubLabel.ZIndex = 8
	applyFont(pageSubLabel, "Regular")
	pageSubLabel.Parent = topBar

	local minBtn = Instance.new("TextButton")
	minBtn.Name = "MinimizeBtn"
	minBtn.Size = UDim2.fromOffset(28, 26)
	minBtn.Position = UDim2.new(1, -68, 0.5, -13)
	minBtn.BackgroundColor3 = THEME.ControlBg
	minBtn.BorderSizePixel = 0
	minBtn.Text = "–"
	minBtn.TextColor3 = THEME.TextPrimary
	minBtn.TextSize = 16
	minBtn.ZIndex = 9
	applyFont(minBtn, "Bold")
	minBtn.Parent = topBar
	addCorner(minBtn, 6)

	local closeBtn = Instance.new("TextButton")
	closeBtn.Name = "CloseBtn"
	closeBtn.Size = UDim2.fromOffset(28, 26)
	closeBtn.Position = UDim2.new(1, -35, 0.5, -13)
	closeBtn.BackgroundColor3 = Color3.fromRGB(68, 28, 34)
	closeBtn.BorderSizePixel = 0
	closeBtn.Text = "×"
	closeBtn.TextColor3 = Color3.fromRGB(255, 130, 130)
	closeBtn.TextSize = 17
	closeBtn.ZIndex = 9
	applyFont(closeBtn, "Bold")
	closeBtn.Parent = topBar
	addCorner(closeBtn, 6)

	table.insert(connections, minBtn.Activated:Connect(function()
		setWindowOpen(false)
	end))
	table.insert(connections, closeBtn.Activated:Connect(cleanup))

	-- ลากหน้าต่างได้ทั้งจากแถบหัวเรื่องด้านขวาและแถบโลโก้ด้านซ้าย (เมาส์ + นิ้วสัมผัส)
	enableUnifiedDrag(topBar, mainFrame, clampWindowPosition, nil)
	enableUnifiedDrag(brandBox, mainFrame, clampWindowPosition, nil)

	-- แถบสถานะด้านล่าง (Footer Bar)
	local footerBar = Instance.new("Frame")
	footerBar.Name = "FooterBar"
	footerBar.Size = UDim2.new(1, 0, 0, 28)
	footerBar.Position = UDim2.new(0, 0, 1, -28)
	footerBar.BackgroundColor3 = THEME.SidebarBg
	footerBar.BorderSizePixel = 0
	footerBar.ZIndex = 7
	footerBar.Parent = rightPane

	local footerLine = Instance.new("Frame")
	footerLine.Size = UDim2.new(1, 0, 0, 1)
	footerLine.Position = UDim2.fromOffset(0, 0)
	footerLine.BackgroundColor3 = THEME.BorderSoft
	footerLine.BorderSizePixel = 0
	footerLine.ZIndex = 8
	footerLine.Parent = footerBar

	local footerDot = Instance.new("Frame")
	footerDot.Size = UDim2.fromOffset(7, 7)
	footerDot.Position = UDim2.new(0, 12, 0.5, -3)
	footerDot.BackgroundColor3 = THEME.TextMuted
	footerDot.BorderSizePixel = 0
	footerDot.ZIndex = 8
	footerDot.Parent = footerBar
	addCorner(footerDot, 99)

	local pranStatusLabel = Instance.new("TextLabel")
	pranStatusLabel.Name = "PranStatusLabel"
	pranStatusLabel.Size = UDim2.new(1, -30, 1, 0)
	pranStatusLabel.Position = UDim2.fromOffset(25, 0)
	pranStatusLabel.BackgroundTransparency = 1
	pranStatusLabel.TextSize = 12
	pranStatusLabel.TextColor3 = THEME.TextSecondary
	pranStatusLabel.TextXAlignment = Enum.TextXAlignment.Left
	pranStatusLabel.TextTruncate = Enum.TextTruncate.AtEnd
	pranStatusLabel.Text = "Idle"
	pranStatusLabel.ZIndex = 8
	applyFont(pranStatusLabel, "Medium")
	pranStatusLabel.Parent = footerBar

	setPranStatus = function(msg, color)
		if not isRunning or not pranStatusLabel or not pranStatusLabel.Parent then
			return
		end
		local col = color or THEME.TextSecondary
		pranStatusLabel.Text = msg
		pranStatusLabel.TextColor3 = col
		footerDot.BackgroundColor3 = (msg == "Idle") and THEME.TextMuted or col
	end

	-- กล่องเก็บหน้าแต่ละแท็บ
	local pagesHolder = Instance.new("Frame")
	pagesHolder.Name = "PagesHolder"
	pagesHolder.Size = UDim2.new(1, 0, 1, -70)
	pagesHolder.Position = UDim2.fromOffset(0, 42)
	pagesHolder.BackgroundTransparency = 1
	pagesHolder.ZIndex = 6
	pagesHolder.Parent = rightPane

	-- ==========================================
	-- ตัวช่วยสร้าง Component UI (Card, Switch, ActionRow, Page)
	-- ==========================================
	local tabEntries = {} -- [name] = { page, btn, indicator, label, title, subtitle }

	local function createPage(tabKey, tabLabel, headerTitle, headerSub, order)
		local navBtn = Instance.new("TextButton")
		navBtn.Name = "Tab_" .. tabKey
		navBtn.LayoutOrder = order
		navBtn.Size = UDim2.new(1, 0, 0, 36)
		navBtn.BackgroundColor3 = THEME.SidebarBg
		navBtn.BorderSizePixel = 0
		navBtn.AutoButtonColor = false
		navBtn.Text = ""
		navBtn.ZIndex = 8
		navBtn.Parent = navHolder
		addCorner(navBtn, 8)

		local indicator = Instance.new("Frame")
		indicator.Size = UDim2.new(0, 3, 0, 18)
		indicator.Position = UDim2.new(0, 4, 0.5, -9)
		indicator.BackgroundColor3 = THEME.Accent
		indicator.BorderSizePixel = 0
		indicator.Visible = false
		indicator.ZIndex = 9
		indicator.Parent = navBtn
		addCorner(indicator, 99)

		local navText = Instance.new("TextLabel")
		navText.Size = UDim2.new(1, -18, 1, 0)
		navText.Position = UDim2.fromOffset(14, 0)
		navText.BackgroundTransparency = 1
		navText.Text = tabLabel
		navText.TextColor3 = THEME.TextSecondary
		navText.TextSize = 13
		navText.TextXAlignment = Enum.TextXAlignment.Left
		navText.ZIndex = 9
		applyFont(navText, "SemiBold")
		navText.Parent = navBtn

		local scroll = Instance.new("ScrollingFrame")
		scroll.Name = tabKey .. "Page"
		scroll.Size = UDim2.fromScale(1, 1)
		scroll.BackgroundTransparency = 1
		scroll.BorderSizePixel = 0
		scroll.ScrollBarThickness = 3
		scroll.ScrollBarImageColor3 = Color3.fromRGB(70, 82, 108)
		scroll.ScrollingDirection = Enum.ScrollingDirection.Y
		scroll.ElasticBehavior = Enum.ElasticBehavior.WhenScrollable
		scroll.CanvasSize = UDim2.fromOffset(0, 0)
		scroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
		scroll.Visible = false
		scroll.ZIndex = 7
		scroll.Parent = pagesHolder

		local pad = Instance.new("UIPadding")
		pad.PaddingTop = UDim.new(0, 10)
		pad.PaddingBottom = UDim.new(0, 12)
		pad.PaddingLeft = UDim.new(0, 12)
		pad.PaddingRight = UDim.new(0, 12)
		pad.Parent = scroll

		local list = Instance.new("UIListLayout")
		list.Padding = UDim.new(0, 10)
		list.SortOrder = Enum.SortOrder.LayoutOrder
		list.Parent = scroll

		tabEntries[tabKey] = {
			page = scroll,
			btn = navBtn,
			indicator = indicator,
			label = navText,
			title = headerTitle,
			subtitle = headerSub,
		}

		return scroll
	end

	local function setActiveTab(tabKey)
		if not tabEntries[tabKey] then
			tabKey = "Farm"
		end
		state.activeTab = tabKey
		for k, info in pairs(tabEntries) do
			local active = (k == tabKey)
			info.page.Visible = active
			info.indicator.Visible = active
			tweenObj(info.btn, 0.14, { BackgroundColor3 = active and THEME.CardBg or THEME.SidebarBg })
			tweenObj(info.label, 0.14, { TextColor3 = active and THEME.TextPrimary or THEME.TextSecondary })
			if active then
				pageTitleLabel.Text = info.title
				pageSubLabel.Text = info.subtitle
			end
		end
	end

	local function createSectionCard(parent, titleText, rightBadgeText, order)
		local card = Instance.new("Frame")
		card.Name = "Card_" .. titleText:gsub("%s+", "")
		card.LayoutOrder = order or 1
		card.Size = UDim2.new(1, 0, 0, 0)
		card.AutomaticSize = Enum.AutomaticSize.Y
		card.BackgroundColor3 = THEME.CardBg
		card.BorderSizePixel = 0
		card.ZIndex = 8
		card.Parent = parent
		addCorner(card, 10)
		addStroke(card, THEME.BorderSoft, 1, 0)

		local pad = Instance.new("UIPadding")
		pad.PaddingTop = UDim.new(0, 9)
		pad.PaddingBottom = UDim.new(0, 9)
		pad.PaddingLeft = UDim.new(0, 10)
		pad.PaddingRight = UDim.new(0, 10)
		pad.Parent = card

		local layout = Instance.new("UIListLayout")
		layout.Padding = UDim.new(0, 6)
		layout.SortOrder = Enum.SortOrder.LayoutOrder
		layout.Parent = card

		local head = Instance.new("Frame")
		head.LayoutOrder = 0
		head.Size = UDim2.new(1, 0, 0, 16)
		head.BackgroundTransparency = 1
		head.ZIndex = 9
		head.Parent = card

		local lbl = Instance.new("TextLabel")
		lbl.Size = UDim2.new(0.6, 0, 1, 0)
		lbl.BackgroundTransparency = 1
		lbl.Text = string.upper(titleText)
		lbl.TextColor3 = THEME.TextMuted
		lbl.TextSize = 10
		lbl.TextXAlignment = Enum.TextXAlignment.Left
		lbl.ZIndex = 9
		applyFont(lbl, "Bold")
		lbl.Parent = head

		if rightBadgeText then
			local badge = Instance.new("TextLabel")
			badge.Size = UDim2.new(0.4, 0, 1, 0)
			badge.Position = UDim2.fromScale(0.6, 0)
			badge.BackgroundTransparency = 1
			badge.Text = rightBadgeText
			badge.TextColor3 = THEME.Accent
			badge.TextSize = 10
			badge.TextXAlignment = Enum.TextXAlignment.Right
			badge.ZIndex = 9
			applyFont(badge, "SemiBold")
			badge.Parent = head
		end

		return card
	end

	-- สวิตช์แบบ Pill เลื่อนลื่น ๆ (กดง่ายบนมือถือ ไม่ลั่นตอนปัดจอ)
	local function createSwitchRow(parent, titleText, descText, initialValue, order, onToggle)
		local hasDesc = (descText ~= nil and descText ~= "")
		local row = Instance.new("TextButton")
		row.Name = "Switch_" .. titleText:gsub("[^%w]", "")
		row.LayoutOrder = order or 1
		row.Size = UDim2.new(1, 0, 0, hasDesc and 44 or 36)
		row.BackgroundColor3 = THEME.ControlBg
		row.BorderSizePixel = 0
		row.AutoButtonColor = false
		row.Text = ""
		row.ZIndex = 9
		row.Parent = parent
		addCorner(row, 8)

		local titleLbl = Instance.new("TextLabel")
		titleLbl.Size = UDim2.new(1, -66, 0, 18)
		titleLbl.Position = hasDesc and UDim2.fromOffset(10, 5) or UDim2.new(0, 10, 0.5, -9)
		titleLbl.BackgroundTransparency = 1
		titleLbl.Text = titleText
		titleLbl.TextColor3 = THEME.TextPrimary
		titleLbl.TextSize = 13
		titleLbl.TextXAlignment = Enum.TextXAlignment.Left
		titleLbl.TextTruncate = Enum.TextTruncate.AtEnd
		titleLbl.ZIndex = 10
		applyFont(titleLbl, "SemiBold")
		titleLbl.Parent = row

		local descLbl = nil
		if hasDesc then
			descLbl = Instance.new("TextLabel")
			descLbl.Size = UDim2.new(1, -66, 0, 14)
			descLbl.Position = UDim2.fromOffset(10, 24)
			descLbl.BackgroundTransparency = 1
			descLbl.Text = descText
			descLbl.TextColor3 = THEME.TextSecondary
			descLbl.TextSize = 11
			descLbl.TextXAlignment = Enum.TextXAlignment.Left
			descLbl.TextTruncate = Enum.TextTruncate.AtEnd
			descLbl.ZIndex = 10
			applyFont(descLbl, "Regular")
			descLbl.Parent = row
		end

		local track = Instance.new("Frame")
		track.Size = UDim2.fromOffset(40, 22)
		track.Position = UDim2.new(1, -50, 0.5, -11)
		track.BackgroundColor3 = THEME.SwitchOff
		track.BorderSizePixel = 0
		track.ZIndex = 10
		track.Parent = row
		addCorner(track, 99)

		local knob = Instance.new("Frame")
		knob.Size = UDim2.fromOffset(16, 16)
		knob.Position = UDim2.new(0, 3, 0.5, -8)
		knob.BackgroundColor3 = THEME.Knob
		knob.BorderSizePixel = 0
		knob.ZIndex = 11
		knob.Parent = track
		addCorner(knob, 99)

		local value = (initialValue == true)
		local function refresh(instant)
			local targetColor = value and THEME.Accent or THEME.SwitchOff
			local targetPos = value and UDim2.new(1, -19, 0.5, -8) or UDim2.new(0, 3, 0.5, -8)
			if instant then
				track.BackgroundColor3 = targetColor
				knob.Position = targetPos
			else
				tweenObj(track, 0.16, { BackgroundColor3 = targetColor })
				tweenObj(knob, 0.16, { Position = targetPos })
			end
		end
		refresh(true)

		local function setValue(newVal)
			value = (newVal == true)
			refresh(false)
			refreshActivityIndicators()
		end

		local function setSubtitle(newDesc, color)
			if descLbl and descLbl.Parent then
				descLbl.Text = newDesc
				if color then
					descLbl.TextColor3 = color
				end
			end
		end

		table.insert(connections, row.Activated:Connect(function()
			value = not value
			refresh(false)
			onToggle(value)
			refreshActivityIndicators()
		end))

		return {
			row = row,
			setValue = setValue,
			setSubtitle = setSubtitle,
		}
	end

	-- แถวปุ่มเลือกค่า (เช่น Weapon / Animal Filter)
	local function createActionRow(parent, titleText, pillText, pillColor, order, onActivate)
		local row = Instance.new("TextButton")
		row.Name = "Action_" .. titleText:gsub("[^%w]", "")
		row.LayoutOrder = order or 1
		row.Size = UDim2.new(1, 0, 0, 38)
		row.BackgroundColor3 = THEME.ControlBg
		row.BorderSizePixel = 0
		row.AutoButtonColor = false
		row.Text = ""
		row.ZIndex = 9
		row.Parent = parent
		addCorner(row, 8)

		local lbl = Instance.new("TextLabel")
		lbl.Size = UDim2.new(0.42, 0, 1, 0)
		lbl.Position = UDim2.fromOffset(10, 0)
		lbl.BackgroundTransparency = 1
		lbl.Text = titleText
		lbl.TextColor3 = THEME.TextPrimary
		lbl.TextSize = 13
		lbl.TextXAlignment = Enum.TextXAlignment.Left
		lbl.ZIndex = 10
		applyFont(lbl, "SemiBold")
		lbl.Parent = row

		local pill = Instance.new("TextLabel")
		pill.Size = UDim2.new(0.55, -14, 0, 24)
		pill.Position = UDim2.new(0.45, 4, 0.5, -12)
		pill.BackgroundColor3 = pillColor or Color3.fromRGB(43, 68, 108)
		pill.BorderSizePixel = 0
		pill.Text = pillText
		pill.TextColor3 = THEME.TextPrimary
		pill.TextSize = 12
		pill.TextTruncate = Enum.TextTruncate.AtEnd
		pill.ZIndex = 10
		applyFont(pill, "SemiBold")
		pill.Parent = row
		addCorner(pill, 6)

		table.insert(connections, row.Activated:Connect(onActivate))
		return row, pill
	end

	-- สร้าง 4 หน้าหลัก (Farm, Visuals, World, Lobby)
	local farmPage = createPage("Farm", "Farm", "Auto Farm", "Weapons, animal filter & 5 farm modes", 1)
	local visualsPage = createPage("Visuals", "Visuals", "Visuals & Utility", "ESP overlays, survival & minigames", 2)
	local worldPage = createPage("World", "World", "World & Extract", "Day/Night status, boss forecast & auto extract", 3)
	local lobbyPage = createPage("Lobby", "Lobby", "Lobby Automation", "Auto join forest, perk gacha & codes", 4)

	for tabKey, info in pairs(tabEntries) do
		table.insert(connections, info.btn.Activated:Connect(function()
			setActiveTab(tabKey)
		end))
	end

	-- ==========================================
	-- แท็บ 1: FARM (Weapon + Inline Animal Filter + 5 Auto Farm Modes)
	-- ==========================================
	local function buildFarmTab()
		local loadoutCard = createSectionCard(farmPage, "Loadout & Target", nil, 1)

		local _, weaponPill = createActionRow(loadoutCard, "Combat Weapon", "None", Color3.fromRGB(39, 68, 114), 1, function()
			local owned = getOwnedCombatWeapons()
			if #owned == 0 then
				state.selectedWeapon = nil
				if refreshWeaponButton then refreshWeaponButton() end
				return
			end
			local currentIdx = 0
			for i, name in ipairs(owned) do
				if name == state.selectedWeapon then
					currentIdx = i
					break
				end
			end
			state.selectedWeapon = owned[(currentIdx % #owned) + 1]
			if refreshWeaponButton then refreshWeaponButton() end
			configManager.save()
		end)

		refreshWeaponButton = function()
			if weaponPill and weaponPill.Parent then
				weaponPill.Text = (state.selectedWeapon or "None") .. "  ↻"
			end
		end
		ensureSelectedWeapon()

		-- แถวเปิด/ปิดตัวเลือกชนิดสัตว์แบบพับเก็บได้ในหน้าเดียว (ไม่ล้นจอมือถือ!)
		local filterExpanded = false
		local animalDrawer = Instance.new("Frame")
		animalDrawer.Name = "AnimalFilterDrawer"
		animalDrawer.LayoutOrder = 3
		animalDrawer.Size = UDim2.new(1, 0, 0, 0)
		animalDrawer.AutomaticSize = Enum.AutomaticSize.Y
		animalDrawer.BackgroundColor3 = THEME.InputBg
		animalDrawer.BorderSizePixel = 0
		animalDrawer.Visible = false
		animalDrawer.ZIndex = 9
		animalDrawer.Parent = loadoutCard
		addCorner(animalDrawer, 8)
		addStroke(animalDrawer, THEME.BorderSoft, 1, 0)

		local drawerPad = Instance.new("UIPadding")
		drawerPad.PaddingTop = UDim.new(0, 8)
		drawerPad.PaddingBottom = UDim.new(0, 8)
		drawerPad.PaddingLeft = UDim.new(0, 8)
		drawerPad.PaddingRight = UDim.new(0, 8)
		drawerPad.Parent = animalDrawer

		local drawerLayout = Instance.new("UIListLayout")
		drawerLayout.Padding = UDim.new(0, 6)
		drawerLayout.SortOrder = Enum.SortOrder.LayoutOrder
		drawerLayout.Parent = animalDrawer

		local drawerTop = Instance.new("Frame")
		drawerTop.LayoutOrder = 1
		drawerTop.Size = UDim2.new(1, 0, 0, 28)
		drawerTop.BackgroundTransparency = 1
		drawerTop.ZIndex = 10
		drawerTop.Parent = animalDrawer

		local allAnimalsBtn = Instance.new("TextButton")
		allAnimalsBtn.Size = UDim2.new(1, -74, 1, 0)
		allAnimalsBtn.BackgroundColor3 = THEME.AccentDark
		allAnimalsBtn.BorderSizePixel = 0
		allAnimalsBtn.Text = "All Animals: ON"
		allAnimalsBtn.TextColor3 = THEME.TextPrimary
		allAnimalsBtn.TextSize = 12
		allAnimalsBtn.ZIndex = 11
		applyFont(allAnimalsBtn, "Bold")
		allAnimalsBtn.Parent = drawerTop
		addCorner(allAnimalsBtn, 6)

		local refreshAnimalsBtn = Instance.new("TextButton")
		refreshAnimalsBtn.Size = UDim2.fromOffset(68, 28)
		refreshAnimalsBtn.Position = UDim2.new(1, -68, 0, 0)
		refreshAnimalsBtn.BackgroundColor3 = THEME.ControlBg
		refreshAnimalsBtn.BorderSizePixel = 0
		refreshAnimalsBtn.Text = "Refresh"
		refreshAnimalsBtn.TextColor3 = THEME.TextSecondary
		refreshAnimalsBtn.TextSize = 11
		refreshAnimalsBtn.ZIndex = 11
		applyFont(refreshAnimalsBtn, "SemiBold")
		refreshAnimalsBtn.Parent = drawerTop
		addCorner(refreshAnimalsBtn, 6)

		local gridHolder = Instance.new("Frame")
		gridHolder.LayoutOrder = 2
		gridHolder.Size = UDim2.new(1, 0, 0, 0)
		gridHolder.AutomaticSize = Enum.AutomaticSize.Y
		gridHolder.BackgroundTransparency = 1
		gridHolder.ZIndex = 10
		gridHolder.Parent = animalDrawer

		local gridLayout = Instance.new("UIGridLayout")
		gridLayout.CellPadding = UDim2.fromOffset(6, 6)
		gridLayout.CellSize = UDim2.new(0.5, -3, 0, 28)
		gridLayout.SortOrder = Enum.SortOrder.LayoutOrder
		gridLayout.Parent = gridHolder

		local animalRowButtons = {}
		local targetAnimalPill

		local function refreshAnimalFilterUI()
			allAnimalsBtn.Text = "All Animals: " .. (state.selectAllAnimals and "ON" or "OFF")
			allAnimalsBtn.BackgroundColor3 = state.selectAllAnimals and THEME.AccentDark or THEME.ControlBg

			local chosenList = {}
			for sp, btn in pairs(animalRowButtons) do
				local selected = (not state.selectAllAnimals) and (state.selectedAnimals[sp] == true)
				if selected then
					table.insert(chosenList, sp)
				end
				btn.BackgroundColor3 = selected and THEME.AccentDark or THEME.ControlBg
				btn.TextColor3 = selected and THEME.TextPrimary or THEME.TextSecondary
			end
			table.sort(chosenList)

			if targetAnimalPill and targetAnimalPill.Parent then
				local arrow = filterExpanded and " ▴" or " ▾"
				if state.selectAllAnimals or #chosenList == 0 then
					targetAnimalPill.Text = "All Animals" .. arrow
				elseif #chosenList <= 2 then
					targetAnimalPill.Text = table.concat(chosenList, ", ") .. arrow
				else
					targetAnimalPill.Text = string.format("%d Selected%s", #chosenList, arrow)
				end
			end
		end

		local function rebuildAnimalFilterList()
			for _, child in ipairs(gridHolder:GetChildren()) do
				if child:IsA("TextButton") then
					child:Destroy()
				end
			end
			table.clear(animalRowButtons)

			local speciesList = getAvailableAnimalSpecies()
			local gridRows = math.max(1, math.ceil(#speciesList / 2))
			gridHolder.Size = UDim2.new(1, 0, 0, gridRows * 34 - 6)
			for i, item in ipairs(speciesList) do
				local sp = item.name
				local chip = Instance.new("TextButton")
				chip.Name = "Species_" .. sp
				chip.LayoutOrder = i
				chip.BackgroundColor3 = THEME.ControlBg
				chip.BorderSizePixel = 0
				chip.Text = string.format("%s (%d)", sp, item.count)
				chip.TextColor3 = THEME.TextSecondary
				chip.TextSize = 12
				chip.TextTruncate = Enum.TextTruncate.AtEnd
				chip.ZIndex = 11
				applyFont(chip, "SemiBold")
				chip.Parent = gridHolder
				addCorner(chip, 6)

				animalRowButtons[sp] = chip

				table.insert(connections, chip.Activated:Connect(function()
					if state.selectAllAnimals then
						state.selectAllAnimals = false
						table.clear(state.selectedAnimals)
						state.selectedAnimals[sp] = true
					else
						if state.selectedAnimals[sp] then
							state.selectedAnimals[sp] = nil
						else
							state.selectedAnimals[sp] = true
						end
						local anyLeft = false
						for _ in pairs(state.selectedAnimals) do
							anyLeft = true
							break
						end
						if not anyLeft then
							state.selectAllAnimals = true
						end
					end
					refreshAnimalFilterUI()
					configManager.save()
				end))
			end
			refreshAnimalFilterUI()
		end

		table.insert(resetUICallbacks, refreshAnimalFilterUI)

		local _, filterPill = createActionRow(loadoutCard, "Animal Filter", "All Animals ▾", Color3.fromRGB(76, 56, 126), 2, function()
			filterExpanded = not filterExpanded
			animalDrawer.Visible = filterExpanded
			if filterExpanded then
				rebuildAnimalFilterList()
			else
				refreshAnimalFilterUI()
			end
		end)
		targetAnimalPill = filterPill

		rebuildAnimalFilterList()

		table.insert(connections, allAnimalsBtn.Activated:Connect(function()
			state.selectAllAnimals = true
			table.clear(state.selectedAnimals)
			refreshAnimalFilterUI()
			configManager.save()
		end))

		table.insert(connections, refreshAnimalsBtn.Activated:Connect(function()
			rebuildAnimalFilterList()
		end))

		-- การ์ด Kill Aura (ฟันมอนสเตอร์ที่เข้ามาใกล้ให้อัตโนมัติ + เลือกระยะได้ + เซฟลง Config)
		local auraCard = createSectionCard(farmPage, "Monster Kill Aura", "Auto-Save", 2)

		local auraSwitch = createSwitchRow(
			auraCard,
			"Kill Aura (Monsters)",
			"Auto-equips melee & attacks nearby ghosts",
			state.killAura,
			1,
			function(v)
				state.killAura = v
				configManager.save()
			end
		)

		local auraRangeBar = Instance.new("Frame")
		auraRangeBar.Name = "KillAuraRangeBar"
		auraRangeBar.LayoutOrder = 2
		auraRangeBar.Size = UDim2.new(1, 0, 0, 30)
		auraRangeBar.BackgroundColor3 = THEME.InputBg
		auraRangeBar.BorderSizePixel = 0
		auraRangeBar.ZIndex = 9
		auraRangeBar.Parent = auraCard
		addCorner(auraRangeBar, 8)
		addStroke(auraRangeBar, THEME.BorderSoft, 1, 0)

		local arPad = Instance.new("UIPadding")
		arPad.PaddingTop = UDim.new(0, 3)
		arPad.PaddingBottom = UDim.new(0, 3)
		arPad.PaddingLeft = UDim.new(0, 3)
		arPad.PaddingRight = UDim.new(0, 3)
		arPad.Parent = auraRangeBar

		local arLayout = Instance.new("UIListLayout")
		arLayout.FillDirection = Enum.FillDirection.Horizontal
		arLayout.Padding = UDim.new(0, 4)
		arLayout.SortOrder = Enum.SortOrder.LayoutOrder
		arLayout.Parent = auraRangeBar

		local AURA_RANGES = { 10, 14, 18 }
		local auraRangeBtns = {}

		local function refreshAuraRangeBtns()
			for _, r in ipairs(AURA_RANGES) do
				local b = auraRangeBtns[r]
				if b then
					local active = (state.killAuraRange == r)
					tweenObj(b, 0.14, {
						BackgroundColor3 = active and THEME.Danger or THEME.InputBg,
						TextColor3 = active and THEME.TextPrimary or THEME.TextSecondary,
					})
				end
			end
		end

		for i, r in ipairs(AURA_RANGES) do
			local b = Instance.new("TextButton")
			b.Name = "AuraRange_" .. tostring(r)
			b.LayoutOrder = i
			b.Size = UDim2.new(1 / 3, -3, 1, 0)
			b.BackgroundColor3 = THEME.InputBg
			b.BorderSizePixel = 0
			b.AutoButtonColor = false
			b.Text = string.format("Range: %dm", r)
			b.TextColor3 = THEME.TextSecondary
			b.TextSize = 11
			b.ZIndex = 10
			applyFont(b, "Bold")
			b.Parent = auraRangeBar
			addCorner(b, 6)
			auraRangeBtns[r] = b

			table.insert(connections, b.Activated:Connect(function()
				state.killAuraRange = r
				refreshAuraRangeBtns()
				configManager.save()
			end))
		end
		refreshAuraRangeBtns()

		local autoSkillSwitch = createSwitchRow(
			auraCard,
			"Auto Skill (Z / X / C)",
			"Triggers weapon skills via MobileActions",
			state.autoSkill,
			3,
			function(v)
				state.autoSkill = v
				configManager.save()
			end
		)

		table.insert(resetUICallbacks, function()
			auraSwitch.setValue(state.killAura)
			autoSkillSwitch.setValue(state.autoSkill)
			refreshAuraRangeBtns()
		end)

		-- การ์ดโหมด Auto Farm ทั้ง 5 โหมด (เปิดได้ทีละ 1 โหมด + เปิด Pass Trees/Rocks อัตโนมัติ)
		local farmCard = createSectionCard(farmPage, "Auto Farm Modes", "Pass Trees Auto-ON", 3)
		local farmSwitches = {}

		local function setActiveFarmMode(modeName, enabled)
			state.autoFarmAnimals = (modeName == "Animals") and enabled or false
			state.autoFarmMonsters = (modeName == "Monsters") and enabled or false
			state.autoDigChests = (modeName == "Dig") and enabled or false
			state.autoChopWood = (modeName == "Chop") and enabled or false
			state.autoMineOre = (modeName == "Mine") and enabled or false

			if farmSwitches.Animals then farmSwitches.Animals.setValue(state.autoFarmAnimals) end
			if farmSwitches.Monsters then farmSwitches.Monsters.setValue(state.autoFarmMonsters) end
			if farmSwitches.Dig then farmSwitches.Dig.setValue(state.autoDigChests) end
			if farmSwitches.Chop then farmSwitches.Chop.setValue(state.autoChopWood) end
			if farmSwitches.Mine then farmSwitches.Mine.setValue(state.autoMineOre) end

			syncPassObstacles()
			refreshActivityIndicators()

			if not anyAutoFarmActive() then
				stopAutoFarmMovement()
				if setPranStatus then setPranStatus("Idle", THEME.TextSecondary) end
			end
		end

		stopAllFarmModesUI = function()
			if farmSwitches.Animals then farmSwitches.Animals.setValue(false) end
			if farmSwitches.Monsters then farmSwitches.Monsters.setValue(false) end
			if farmSwitches.Dig then farmSwitches.Dig.setValue(false) end
			if farmSwitches.Chop then farmSwitches.Chop.setValue(false) end
			if farmSwitches.Mine then farmSwitches.Mine.setValue(false) end
			refreshActivityIndicators()
		end

		farmSwitches.Animals = createSwitchRow(farmCard, "Auto Farm Animals", "Hunts filtered animals (Melee / Rifle)", state.autoFarmAnimals, 1, function(v)
			setActiveFarmMode("Animals", v)
		end)
		farmSwitches.Monsters = createSwitchRow(farmCard, "Auto Farm Monsters", "Targets Ghosts & Bosses automatically", state.autoFarmMonsters, 2, function(v)
			setActiveFarmMode("Monsters", v)
		end)
		farmSwitches.Dig = createSwitchRow(farmCard, "Auto Dig Chests", "Digs 3 stages with Shovel & opens chest", state.autoDigChests, 3, function(v)
			setActiveFarmMode("Dig", v)
		end)
		farmSwitches.Chop = createSwitchRow(farmCard, "Auto Chop Wood", "Uses knife until each tree falls", state.autoChopWood, 4, function(v)
			setActiveFarmMode("Chop", v)
		end)
		farmSwitches.Mine = createSwitchRow(farmCard, "Auto Mine Ore", "Uses Pickaxe until rock breaks", state.autoMineOre, 5, function(v)
			setActiveFarmMode("Mine", v)
		end)
	end
	buildFarmTab()

	-- ==========================================
	-- แท็บ 2: VISUALS (ESP + World & Auto Heal + Config)
	-- ==========================================
	local function buildVisualsTab()
		local espCard = createSectionCard(visualsPage, "ESP Overlays", nil, 1)

		local monsterSwitch = createSwitchRow(espCard, "Monster ESP", "Normal = Red • Boss = Gold highlight", state.enabled, 1, function(v)
			state.enabled = v
			updateAllMonsterESPVisibility()
			configManager.save()
		end)

		local campfireSwitch = createSwitchRow(espCard, "Campfire ESP", "Diamond markers for Campfires & Treehouse", state.campfireESP, 2, function(v)
			state.campfireESP = v
			if v then
				scanCampfires()
			end
			updateAllCampfireESPVisibility()
			configManager.save()
		end)

		local worldCard = createSectionCard(visualsPage, "World & Survival", nil, 2)

		local fbSwitch = createSwitchRow(worldCard, "Fullbright", "Clear vision day & night (no flicker)", state.fullbright, 1, function(v)
			state.fullbright = v
			if v then
				applyFullbright()
			else
				restoreLighting()
			end
			configManager.save()
		end)

		local passSwitch = createSwitchRow(worldCard, "Pass Trees / Rocks", "Walk through trees & boulders safely", state.passObstaclesManual, 2, function(v)
			state.passObstaclesManual = v
			syncPassObstacles()
			configManager.save()
		end)
		setPassObstaclesBtnVisual = passSwitch.setValue

		local initBandages = tonumber(localPlayer:GetAttribute("Bandage_Count")) or 0
		local healSwitch = createSwitchRow(
			worldCard,
			"Auto Heal",
			string.format("Bandage: %d • Uses automatically at <= 75%% HP", initBandages),
			state.autoHeal,
			3,
			function(v)
				state.autoHeal = v
				configManager.save()
			end
		)

		table.insert(connections, localPlayer:GetAttributeChangedSignal("Bandage_Count"):Connect(function()
			if not isRunning then return end
			local cnt = tonumber(localPlayer:GetAttribute("Bandage_Count")) or 0
			healSwitch.setSubtitle(
				string.format("Bandage: %d • Uses automatically at <= 75%% HP", cnt),
				cnt > 0 and THEME.TextSecondary or Color3.fromRGB(245, 145, 130)
			)
		end))

		local fireLightSwitch = createSwitchRow(worldCard, "Auto Fire Lighting", "Completes campfire lighting minigame automatically", state.autoFireLighting, 4, function(v)
			state.autoFireLighting = v
			configManager.save()
		end)

		local possessSwitch = createSwitchRow(worldCard, "Auto Possession", "Pauses farm & clears possession minigame", state.autoPossession, 5, function(v)
			state.autoPossession = v
			configManager.save()
		end)

		local noFallSwitch = createSwitchRow(worldCard, "No Fall Damage", "Clamps vertical fall velocity right before landing", state.noFallDamage, 6, function(v)
			state.noFallDamage = v
			configManager.save()
		end)

		local antiKBSwitch = createSwitchRow(worldCard, "Anti-Knockback", "Blocks monster knockback (preserves Dash & Climb)", state.antiKnockback, 7, function(v)
			state.antiKnockback = v
			configManager.save()
		end)

		-- การ์ด 3: ระบบเซฟและรีเซ็ตตั้งค่า (Auto-Save Config)
		local cfgCard = createSectionCard(visualsPage, "Config & Save", configManager.canSave and "Auto-Save ON" or "Unsupported", 3)

		local cfgStatus = Instance.new("TextLabel")
		cfgStatus.Name = "ConfigStatusLabel"
		cfgStatus.LayoutOrder = 1
		cfgStatus.Size = UDim2.new(1, 0, 0, 16)
		cfgStatus.BackgroundTransparency = 1
		cfgStatus.TextSize = 11
		cfgStatus.TextColor3 = THEME.TextSecondary
		cfgStatus.TextXAlignment = Enum.TextXAlignment.Left
		cfgStatus.TextTruncate = Enum.TextTruncate.AtEnd
		cfgStatus.Text = configManager.canSave and ("File: " .. configManager.filePath) or "Executor does not support writefile"
		cfgStatus.ZIndex = 10
		applyFont(cfgStatus, "Medium")
		cfgStatus.Parent = cfgCard

		local cfgBtnRow = Instance.new("Frame")
		cfgBtnRow.LayoutOrder = 2
		cfgBtnRow.Size = UDim2.new(1, 0, 0, 32)
		cfgBtnRow.BackgroundTransparency = 1
		cfgBtnRow.ZIndex = 9
		cfgBtnRow.Parent = cfgCard

		local saveNowBtn = Instance.new("TextButton")
		saveNowBtn.Name = "SaveConfigBtn"
		saveNowBtn.Size = UDim2.new(0.5, -4, 1, 0)
		saveNowBtn.Position = UDim2.fromOffset(0, 0)
		saveNowBtn.BackgroundColor3 = THEME.AccentDark
		saveNowBtn.BorderSizePixel = 0
		saveNowBtn.Text = "Save Now"
		saveNowBtn.TextColor3 = THEME.TextPrimary
		saveNowBtn.TextSize = 12
		saveNowBtn.ZIndex = 10
		applyFont(saveNowBtn, "Bold")
		saveNowBtn.Parent = cfgBtnRow
		addCorner(saveNowBtn, 7)

		local resetCfgBtn = Instance.new("TextButton")
		resetCfgBtn.Name = "ResetConfigBtn"
		resetCfgBtn.Size = UDim2.new(0.5, -4, 1, 0)
		resetCfgBtn.Position = UDim2.new(0.5, 4, 0, 0)
		resetCfgBtn.BackgroundColor3 = Color3.fromRGB(110, 38, 44)
		resetCfgBtn.BorderSizePixel = 0
		resetCfgBtn.Text = "Reset Default"
		resetCfgBtn.TextColor3 = Color3.fromRGB(255, 195, 195)
		resetCfgBtn.TextSize = 12
		resetCfgBtn.ZIndex = 10
		applyFont(resetCfgBtn, "Bold")
		resetCfgBtn.Parent = cfgBtnRow
		addCorner(resetCfgBtn, 7)

		table.insert(connections, saveNowBtn.Activated:Connect(function()
			local ok = configManager.save()
			if ok then
				cfgStatus.Text = "Saved! (" .. configManager.filePath .. ")"
				cfgStatus.TextColor3 = THEME.Accent
			else
				cfgStatus.Text = "Save failed (no writefile support)"
				cfgStatus.TextColor3 = THEME.Danger
			end
		end))

		table.insert(connections, resetCfgBtn.Activated:Connect(function()
			configManager.reset()
			monsterSwitch.setValue(state.enabled)
			campfireSwitch.setValue(state.campfireESP)
			fbSwitch.setValue(state.fullbright)
			passSwitch.setValue(state.passObstaclesManual)
			healSwitch.setValue(state.autoHeal)
			fireLightSwitch.setValue(state.autoFireLighting)
			possessSwitch.setValue(state.autoPossession)
			noFallSwitch.setValue(state.noFallDamage)
			antiKBSwitch.setValue(state.antiKnockback)
			updateAllMonsterESPVisibility()
			updateAllCampfireESPVisibility()
			restoreLighting()
			syncPassObstacles()
			togglePill.Position = UDim2.fromOffset(16, 56)
			clampPillPosition()
			for _, fn in ipairs(resetUICallbacks) do
				pcall(fn)
			end
			cfgStatus.Text = "Reset to default settings!"
			cfgStatus.TextColor3 = Color3.fromRGB(147, 197, 253)
		end))
	end
	buildVisualsTab()

	-- ==========================================
	-- แท็บ 3: WORLD (World Status & Forecast + Auto Extract Normal)
	-- ==========================================
	local function buildWorldTab()
		local statusCard = createSectionCard(worldPage, "World Status & Forecast", "Live", 1)

		local dayHeader = Instance.new("TextLabel")
		dayHeader.Name = "DayHeaderLabel"
		dayHeader.LayoutOrder = 1
		dayHeader.Size = UDim2.new(1, 0, 0, 20)
		dayHeader.BackgroundTransparency = 1
		dayHeader.Text = "Day 1 • Day  (00:00 to Dusk)"
		dayHeader.TextColor3 = THEME.TextPrimary
		dayHeader.TextSize = 13
		dayHeader.TextXAlignment = Enum.TextXAlignment.Left
		dayHeader.ZIndex = 10
		applyFont(dayHeader, "Bold")
		dayHeader.Parent = statusCard

		local variantRow = Instance.new("TextLabel")
		variantRow.Name = "VariantLabel"
		variantRow.LayoutOrder = 2
		variantRow.Size = UDim2.new(1, 0, 0, 16)
		variantRow.BackgroundTransparency = 1
		variantRow.Text = "Day: Clear  •  Night: Normal"
		variantRow.TextColor3 = Color3.fromRGB(245, 205, 105)
		variantRow.TextSize = 11
		variantRow.TextXAlignment = Enum.TextXAlignment.Left
		variantRow.ZIndex = 10
		applyFont(variantRow, "SemiBold")
		variantRow.Parent = statusCard

		local bossRow = Instance.new("TextLabel")
		bossRow.Name = "BossInfoLabel"
		bossRow.LayoutOrder = 3
		bossRow.Size = UDim2.new(1, 0, 0, 16)
		bossRow.BackgroundTransparency = 1
		bossRow.Text = "Tonight: None  •  Next Boss: Day 5"
		bossRow.TextColor3 = Color3.fromRGB(255, 185, 95)
		bossRow.TextSize = 11
		bossRow.TextXAlignment = Enum.TextXAlignment.Left
		bossRow.ZIndex = 10
		applyFont(bossRow, "SemiBold")
		bossRow.Parent = statusCard

		local forecastBox = Instance.new("Frame")
		forecastBox.Name = "ForecastBox"
		forecastBox.LayoutOrder = 4
		forecastBox.Size = UDim2.new(1, 0, 0, 0)
		forecastBox.AutomaticSize = Enum.AutomaticSize.Y
		forecastBox.BackgroundColor3 = THEME.InputBg
		forecastBox.BorderSizePixel = 0
		forecastBox.ZIndex = 9
		forecastBox.Parent = statusCard
		addCorner(forecastBox, 8)
		addStroke(forecastBox, THEME.BorderSoft, 1, 0)

		local fPad = Instance.new("UIPadding")
		fPad.PaddingTop = UDim.new(0, 6)
		fPad.PaddingBottom = UDim.new(0, 6)
		fPad.PaddingLeft = UDim.new(0, 8)
		fPad.PaddingRight = UDim.new(0, 8)
		fPad.Parent = forecastBox

		local fLayout = Instance.new("UIListLayout")
		fLayout.Padding = UDim.new(0, 3)
		fLayout.SortOrder = Enum.SortOrder.LayoutOrder
		fLayout.Parent = forecastBox

		local forecastLabels = {}
		for i = 1, 5 do
			local fl = Instance.new("TextLabel")
			fl.Name = "Forecast_" .. tostring(i)
			fl.LayoutOrder = i
			fl.Size = UDim2.new(1, 0, 0, 14)
			fl.BackgroundTransparency = 1
			fl.Text = string.format("Day %d: Normal", i + 1)
			fl.TextColor3 = THEME.TextSecondary
			fl.TextSize = 11
			fl.TextXAlignment = Enum.TextXAlignment.Left
			fl.ZIndex = 10
			applyFont(fl, "Medium")
			fl.Parent = forecastBox
			forecastLabels[i] = fl
		end

		-- การ์ด 2: Auto Extract (Normal)
		local extractCard = createSectionCard(worldPage, "Auto Extract (Normal)", "Keeps 100% Loot", 2)

		local exitDaySwitch = createSwitchRow(extractCard, "Exit at Target Day", "Auto-votes Extract when target day arrives", state.autoExitByDay, 1, function(v)
			state.autoExitByDay = v
			configManager.save()
		end)

		local stepperRow = Instance.new("Frame")
		stepperRow.Name = "TargetDayStepper"
		stepperRow.LayoutOrder = 2
		stepperRow.Size = UDim2.new(1, 0, 0, 32)
		stepperRow.BackgroundColor3 = THEME.InputBg
		stepperRow.BorderSizePixel = 0
		stepperRow.ZIndex = 9
		stepperRow.Parent = extractCard
		addCorner(stepperRow, 8)
		addStroke(stepperRow, THEME.BorderSoft, 1, 0)

		local stepTitle = Instance.new("TextLabel")
		stepTitle.Size = UDim2.new(1, -130, 1, 0)
		stepTitle.Position = UDim2.fromOffset(10, 0)
		stepTitle.BackgroundTransparency = 1
		stepTitle.Text = "Target Extract Day"
		stepTitle.TextColor3 = THEME.TextSecondary
		stepTitle.TextSize = 12
		stepTitle.TextXAlignment = Enum.TextXAlignment.Left
		stepTitle.ZIndex = 10
		applyFont(stepTitle, "SemiBold")
		stepTitle.Parent = stepperRow

		local minusBtn = Instance.new("TextButton")
		minusBtn.Name = "DayMinusBtn"
		minusBtn.Size = UDim2.fromOffset(28, 24)
		minusBtn.Position = UDim2.new(1, -118, 0.5, -12)
		minusBtn.BackgroundColor3 = THEME.ControlBg
		minusBtn.BorderSizePixel = 0
		minusBtn.Text = "–"
		minusBtn.TextColor3 = THEME.TextPrimary
		minusBtn.TextSize = 14
		minusBtn.ZIndex = 10
		applyFont(minusBtn, "Bold")
		minusBtn.Parent = stepperRow
		addCorner(minusBtn, 6)

		local dayValLabel = Instance.new("TextLabel")
		dayValLabel.Name = "TargetDayLabel"
		dayValLabel.Size = UDim2.fromOffset(54, 24)
		dayValLabel.Position = UDim2.new(1, -86, 0.5, -12)
		dayValLabel.BackgroundTransparency = 1
		dayValLabel.Text = "Day " .. tostring(state.autoExitTargetDay)
		dayValLabel.TextColor3 = THEME.Accent
		dayValLabel.TextSize = 12
		dayValLabel.ZIndex = 10
		applyFont(dayValLabel, "Bold")
		dayValLabel.Parent = stepperRow

		local plusBtn = Instance.new("TextButton")
		plusBtn.Name = "DayPlusBtn"
		plusBtn.Size = UDim2.fromOffset(28, 24)
		plusBtn.Position = UDim2.new(1, -32, 0.5, -12)
		plusBtn.BackgroundColor3 = THEME.ControlBg
		plusBtn.BorderSizePixel = 0
		plusBtn.Text = "+"
		plusBtn.TextColor3 = THEME.TextPrimary
		plusBtn.TextSize = 14
		plusBtn.ZIndex = 10
		applyFont(plusBtn, "Bold")
		plusBtn.Parent = stepperRow
		addCorner(plusBtn, 6)

		local function refreshTargetDayLabel()
			dayValLabel.Text = "Day " .. tostring(math.max(1, math.floor(tonumber(state.autoExitTargetDay) or 5)))
		end

		table.insert(connections, minusBtn.Activated:Connect(function()
			state.autoExitTargetDay = math.max(1, (tonumber(state.autoExitTargetDay) or 5) - 1)
			refreshTargetDayLabel()
			configManager.save()
		end))
		table.insert(connections, plusBtn.Activated:Connect(function()
			state.autoExitTargetDay = math.min(999, (tonumber(state.autoExitTargetDay) or 5) + 1)
			refreshTargetDayLabel()
			configManager.save()
		end))

		local exitBossSwitch = createSwitchRow(extractCard, "Exit on Boss Spawn", "Triggers when Boss spawns (MaxHP >= 300)", state.autoExitOnBoss, 3, function(v)
			state.autoExitOnBoss = v
			configManager.save()
		end)

		local exitFlySwitch = createSwitchRow(extractCard, "Exit on Flying Ghost", "Triggers on Kahuk / Krasue / FlapAnchor", state.autoExitOnFlyingGhost, 4, function(v)
			state.autoExitOnFlyingGhost = v
			configManager.save()
		end)

		local exitPreBossSwitch = createSwitchRow(extractCard, "Pre-Boss Extract", "Extracts ~45s before Dusk on a Boss day", state.autoExitPreBoss, 5, function(v)
			state.autoExitPreBoss = v
			configManager.save()
		end)

		local exitBloodSwitch = createSwitchRow(extractCard, "Exit on BloodMoon", "Extracts when BloodMoon night is active", state.autoExitOnBloodMoon, 6, function(v)
			state.autoExitOnBloodMoon = v
			configManager.save()
		end)

		local extractStatusLabel = Instance.new("TextLabel")
		extractStatusLabel.Name = "ExtractStatusLabel"
		extractStatusLabel.LayoutOrder = 7
		extractStatusLabel.Size = UDim2.new(1, 0, 0, 18)
		extractStatusLabel.BackgroundTransparency = 1
		extractStatusLabel.Text = (currentZone == "Pran") and "Status: Ready" or "Status: Forest Only"
		extractStatusLabel.TextColor3 = Color3.fromRGB(147, 197, 253)
		extractStatusLabel.TextSize = 11
		extractStatusLabel.TextXAlignment = Enum.TextXAlignment.Left
		extractStatusLabel.TextTruncate = Enum.TextTruncate.AtEnd
		extractStatusLabel.ZIndex = 10
		applyFont(extractStatusLabel, "Medium")
		extractStatusLabel.Parent = extractCard

		table.insert(resetUICallbacks, function()
			exitDaySwitch.setValue(state.autoExitByDay)
			refreshTargetDayLabel()
			exitBossSwitch.setValue(state.autoExitOnBoss)
			exitFlySwitch.setValue(state.autoExitOnFlyingGhost)
			exitPreBossSwitch.setValue(state.autoExitPreBoss)
			exitBloodSwitch.setValue(state.autoExitOnBloodMoon)
		end)

		local function getVariantColor(variantName)
			if variantName == "BloodMoon" then
				return Color3.fromRGB(248, 113, 113)
			elseif variantName == "SafeNight" then
				return Color3.fromRGB(94, 224, 140)
			elseif variantName == "ThickFog" then
				return Color3.fromRGB(168, 178, 196)
			elseif variantName == "GoldenMist" or variantName == "Clear" then
				return Color3.fromRGB(251, 191, 36)
			end
			return THEME.TextSecondary
		end

		-- อัปเดตสถานะโลกและพยากรณ์ทุก 0.5 วินาที
		task.spawn(function()
			while isRunning do
				if dayHeader and dayHeader.Parent then
					local snap = worldSystem.getSnapshot()
					if snap.inForest then
						local phaseStr = snap.isDay and "Day" or "Night"
						local nextPhase = snap.isDay and "Dusk" or "Dawn"
						dayHeader.Text = string.format(
							"Day %d • %s  (%s to %s)",
							snap.day,
							phaseStr,
							worldSystem.formatCountdown(snap.secondsToTransition),
							nextPhase
						)
						local activeVar = snap.isDay and snap.dayVariant or snap.nightVariant
						variantRow.Text = string.format("Day: %s  •  Night: %s", snap.dayVariant, snap.nightVariant)
						variantRow.TextColor3 = getVariantColor(activeVar)

						local tonightText = snap.tonightBoss and snap.tonightBoss or "None"
						local nextText = snap.nextBossDay and string.format("Day %d (%s)", snap.nextBossDay, tostring(snap.nextBossName)) or "None"
						bossRow.Text = string.format("Tonight: %s  •  Next Boss: %s", tonightText, nextText)
						bossRow.TextColor3 = snap.tonightBoss and Color3.fromRGB(255, 125, 115) or Color3.fromRGB(255, 195, 100)

						for i, item in ipairs(snap.forecast) do
							local fl = forecastLabels[i]
							if fl and fl.Parent then
								if item.boss then
									fl.Text = string.format("Day %d: BOSS — %s", item.day, item.boss)
									fl.TextColor3 = Color3.fromRGB(255, 180, 95)
								else
									fl.Text = string.format("Day %d: Normal", item.day)
									fl.TextColor3 = THEME.TextSecondary
								end
							end
						end

						local es = snap.exitState or {}
						if es.leaving then
							extractStatusLabel.Text = string.format("Extracting... (%ds)", math.floor(tonumber(es.countdown) or 0))
							extractStatusLabel.TextColor3 = THEME.Accent
						elseif es.voted then
							extractStatusLabel.Text = string.format("Voted to Extract (%d/%d)", tonumber(es.votes) or 1, tonumber(es.need) or 1)
							extractStatusLabel.TextColor3 = Color3.fromRGB(110, 225, 245)
						elseif snap.lastTriggerReason then
							extractStatusLabel.Text = "Triggered: " .. tostring(snap.lastTriggerReason)
							extractStatusLabel.TextColor3 = Color3.fromRGB(251, 191, 36)
						else
							extractStatusLabel.Text = string.format("Status: Monitoring (Votes %d/%d)", tonumber(es.votes) or 0, tonumber(es.need) or 1)
							extractStatusLabel.TextColor3 = Color3.fromRGB(147, 197, 253)
						end
					else
						dayHeader.Text = "In Lobby — Enter Forest for live data"
						variantRow.Text = "Day: --  •  Night: --"
						variantRow.TextColor3 = THEME.TextMuted
						bossRow.Text = "Tonight: --  •  Next Boss: Day 5"
						bossRow.TextColor3 = THEME.TextMuted
						extractStatusLabel.Text = "Status: Forest Only"
						extractStatusLabel.TextColor3 = THEME.TextMuted
					end
				end
				task.wait(0.5)
			end
		end)
	end
	buildWorldTab()

	-- ==========================================
	-- แท็บ 3: LOBBY (Auto Join Forest + Auto Roll Perk + Codes)
	-- ==========================================
	local function buildLobbyTab()
		-- การ์ด 1: Auto Join Forest (เลือกความยากแบบ 3 ปุ่มในแถวเดียว + สวิตช์เดินเข้าป่า)
		local joinCard = createSectionCard(lobbyPage, "Auto Join Forest", nil, 1)

		local DIFFICULTIES = { "NORMAL", "HARD", "NIGHTMARE" }
		local DIFF_COLORS = {
			NORMAL = Color3.fromRGB(30, 148, 86),
			HARD = Color3.fromRGB(198, 122, 34),
			NIGHTMARE = Color3.fromRGB(190, 52, 58),
		}

		local diffBar = Instance.new("Frame")
		diffBar.Name = "DifficultyBar"
		diffBar.LayoutOrder = 1
		diffBar.Size = UDim2.new(1, 0, 0, 32)
		diffBar.BackgroundColor3 = THEME.InputBg
		diffBar.BorderSizePixel = 0
		diffBar.ZIndex = 9
		diffBar.Parent = joinCard
		addCorner(diffBar, 8)
		addStroke(diffBar, THEME.BorderSoft, 1, 0)

		local diffPad = Instance.new("UIPadding")
		diffPad.PaddingTop = UDim.new(0, 3)
		diffPad.PaddingBottom = UDim.new(0, 3)
		diffPad.PaddingLeft = UDim.new(0, 3)
		diffPad.PaddingRight = UDim.new(0, 3)
		diffPad.Parent = diffBar

		local diffLayout = Instance.new("UIListLayout")
		diffLayout.FillDirection = Enum.FillDirection.Horizontal
		diffLayout.Padding = UDim.new(0, 4)
		diffLayout.SortOrder = Enum.SortOrder.LayoutOrder
		diffLayout.Parent = diffBar

		local diffButtons = {}
		local forestStatusLabel = Instance.new("TextLabel")
		forestStatusLabel.Name = "ForestJoinStatusLabel"
		forestStatusLabel.LayoutOrder = 3
		forestStatusLabel.Size = UDim2.new(1, 0, 0, 18)
		forestStatusLabel.BackgroundTransparency = 1
		forestStatusLabel.TextSize = 11
		forestStatusLabel.TextColor3 = Color3.fromRGB(147, 197, 253)
		forestStatusLabel.TextXAlignment = Enum.TextXAlignment.Left
		forestStatusLabel.TextTruncate = Enum.TextTruncate.AtEnd
		forestStatusLabel.Text = (currentZone == "Lobby") and ("Ready (" .. state.selectedDifficulty .. ")") or "Auto Join: Lobby Only"
		forestStatusLabel.ZIndex = 10
		applyFont(forestStatusLabel, "Medium")
		forestStatusLabel.Parent = joinCard

		local function setForestStatus(msg, color)
			if not isRunning or not forestStatusLabel or not forestStatusLabel.Parent then
				return
			end
			forestStatusLabel.Text = msg
			forestStatusLabel.TextColor3 = color or Color3.fromRGB(147, 197, 253)
		end

		local function refreshDiffButtons()
			for _, d in ipairs(DIFFICULTIES) do
				local b = diffButtons[d]
				if b then
					local active = (state.selectedDifficulty == d)
					tweenObj(b, 0.14, {
						BackgroundColor3 = active and (DIFF_COLORS[d] or THEME.Blue) or THEME.InputBg,
						TextColor3 = active and THEME.TextPrimary or THEME.TextSecondary,
					})
				end
			end
		end

		for i, d in ipairs(DIFFICULTIES) do
			local b = Instance.new("TextButton")
			b.Name = "Diff_" .. d
			b.LayoutOrder = i
			b.Size = UDim2.new(1 / 3, -3, 1, 0)
			b.BackgroundColor3 = THEME.InputBg
			b.BorderSizePixel = 0
			b.AutoButtonColor = false
			b.Text = d
			b.TextColor3 = THEME.TextSecondary
			b.TextSize = 11
			b.ZIndex = 10
			applyFont(b, "Bold")
			b.Parent = diffBar
			addCorner(b, 6)
			diffButtons[d] = b

			table.insert(connections, b.Activated:Connect(function()
				state.selectedDifficulty = d
				refreshDiffButtons()
				configManager.save()
				if not state.autoJoinForest then
					setForestStatus((currentZone == "Lobby") and ("Ready (" .. d .. ")") or "Auto Join: Lobby Only", Color3.fromRGB(147, 197, 253))
				end
			end))
		end
		refreshDiffButtons()
		table.insert(resetUICallbacks, function()
			refreshDiffButtons()
			if not state.autoJoinForest then
				setForestStatus((currentZone == "Lobby") and ("Ready (" .. state.selectedDifficulty .. ")") or "Auto Join: Lobby Only", Color3.fromRGB(147, 197, 253))
			end
		end)

		local joinSwitch

		local function getForestPadTarget()
			local tz = workspace:FindFirstChild("TeleportZones")
			if not tz then return nil end
			local pad = tz:FindFirstChild("Pad_1") or tz:FindFirstChildWhichIsA("Model")
			if not pad then return nil end
			local floor = pad:FindFirstChild("Floor") or pad:FindFirstChild("ZoneContainer") or pad:FindFirstChildWhichIsA("BasePart")
			if not floor then return nil end
			return floor.Position + Vector3.new(0, 2, 0)
		end

		local function getQueueRemote()
			local remotes = ReplicatedStorage:FindFirstChild("Remotes")
			return remotes and remotes:FindFirstChild("QueueRemote")
		end

		local function walkToPad(char, myHum, myRoot, destPos)
			local path = PathfindingService:CreatePath({
				AgentRadius = 2.5,
				AgentHeight = 5,
				AgentCanJump = true,
				WaypointSpacing = 6,
			})
			local okPath = pcall(function()
				path:ComputeAsync(myRoot.Position, destPos)
			end)

			local ctx = {}
			if okPath and path.Status == Enum.PathStatus.Success then
				local waypoints = path:GetWaypoints()
				for i, wp in ipairs(waypoints) do
					if not isRunning or not state.autoJoinForest then return false end
					if localPlayer:GetAttribute("InPartyRoom") == true then return true end
					if not myHum.Parent or myHum.Health <= 0 or not myRoot.Parent then return false end
					if wp.Action == Enum.PathWaypointAction.Jump then
						triggerSafeJump(char, myHum)
					end

					local wpStart = os.clock()
					myHum:MoveTo(wp.Position)
					while isRunning and state.autoJoinForest and myHum.Parent and myRoot.Parent do
						if localPlayer:GetAttribute("InPartyRoom") == true then return true end
						local distToPad = (destPos - myRoot.Position).Magnitude
						setForestStatus(string.format("Walking to Forest (%dm)...", math.floor(distToPad)), Color3.fromRGB(245, 205, 110))

						local wpFlatDist = Vector3.new(wp.Position.X - myRoot.Position.X, 0, wp.Position.Z - myRoot.Position.Z).Magnitude
						if wpFlatDist <= 4.5 or (i == #waypoints and distToPad <= 8) then
							break
						end
						if os.clock() - wpStart > 5 then
							break
						end
						stepChaseMovement(ctx, char, myHum, myRoot, wp.Position, nil, 3.5)
						task.wait(0.06)
					end
				end
			end

			local fallbackStart = os.clock()
			while isRunning and state.autoJoinForest and myHum.Parent and myRoot.Parent do
				if localPlayer:GetAttribute("InPartyRoom") == true then return true end
				local distToPad = (destPos - myRoot.Position).Magnitude
				setForestStatus(string.format("Entering Forest Pad (%dm)...", math.floor(distToPad)), Color3.fromRGB(245, 205, 110))
				stepChaseMovement(ctx, char, myHum, myRoot, destPos, nil, 3.0)
				if distToPad <= 6 and (os.clock() - fallbackStart) > 3 then break end
				if os.clock() - fallbackStart > 25 then break end
				task.wait(0.06)
			end

			return localPlayer:GetAttribute("InPartyRoom") == true
		end

		local isJoiningForest = false

		local function runAutoJoinForest()
			if isJoiningForest then
				return
			end
			isJoiningForest = true
			task.spawn(function()
				local queueRemote = getQueueRemote()
				local padPos = getForestPadTarget()
				if not queueRemote or not padPos then
					isJoiningForest = false
					setForestStatus("Saved ON (Auto-runs in Lobby)", Color3.fromRGB(147, 197, 253))
					return
				end

				local char = localPlayer.Character
				local myHum = char and char:FindFirstChildOfClass("Humanoid")
				local myRoot = char and char:FindFirstChild("HumanoidRootPart")
				if not myHum or myHum.Health <= 0 or not myRoot then
					isJoiningForest = false
					setForestStatus("Character not ready", Color3.fromRGB(245, 130, 125))
					return
				end

				if localPlayer:GetAttribute("InPartyRoom") ~= true then
					suspendShiftLockForFarm()
					local entered = walkToPad(char, myHum, myRoot, padPos)
					setGameSprinting(false)
					if myHum.Parent and myRoot.Parent then
						myHum:MoveTo(myRoot.Position)
					end

					if not isRunning or not state.autoJoinForest then
						isJoiningForest = false
						restoreShiftLockAfterFarm()
						setForestStatus("Cancelled", THEME.TextSecondary)
						return
					end

					if not entered then
						local waitStart = os.clock()
						while isRunning and state.autoJoinForest and localPlayer:GetAttribute("InPartyRoom") ~= true and (os.clock() - waitStart) < 3.0 do
							task.wait(0.1)
						end
					end

					if localPlayer:GetAttribute("InPartyRoom") ~= true then
						isJoiningForest = false
						restoreShiftLockAfterFarm()
						setForestStatus("Could not reach Pad_1, retrying...", Color3.fromRGB(245, 140, 125))
						return
					end
				end

				local chosenMode = state.selectedDifficulty
				setForestStatus("Setting mode: " .. chosenMode .. "...", Color3.fromRGB(147, 197, 253))
				pcall(function()
					queueRemote:FireServer("SetMode", chosenMode)
				end)

				local tSet = os.clock()
				while isRunning and state.autoJoinForest and (os.clock() - tSet) < 0.7 do
					task.wait(0.1)
				end
				if not isRunning or not state.autoJoinForest then
					isJoiningForest = false
					setForestStatus("Cancelled", THEME.TextSecondary)
					return
				end

				setForestStatus("Starting " .. chosenMode .. "...", THEME.Accent)
				pcall(function()
					queueRemote:FireServer("Play")
				end)

				local tPlay = os.clock()
				while isRunning and state.autoJoinForest and (os.clock() - tPlay) < 2.5 do
					task.wait(0.15)
				end
				if isRunning and state.autoJoinForest and localPlayer:GetAttribute("InPartyRoom") == true then
					pcall(function()
						queueRemote:FireServer("Play")
					end)
				end

				isJoiningForest = false
				setForestStatus("Entering Forest (" .. chosenMode .. ")!", THEME.Accent)
			end)
		end

		joinSwitch = createSwitchRow(joinCard, "Auto Join Forest", "Walks to Pad_1, sets mode & clicks Play (Saved)", state.autoJoinForest, 2, function(v)
			state.autoJoinForest = v
			configManager.save()
			if v then
				runAutoJoinForest()
			else
				setGameSprinting(false)
				local char = localPlayer.Character
				local myHum = char and char:FindFirstChildOfClass("Humanoid")
				local myRoot = char and char:FindFirstChild("HumanoidRootPart")
				if myHum and myRoot then
					myHum:MoveTo(myRoot.Position)
				end
				restoreShiftLockAfterFarm()
				setForestStatus("Stopped (" .. state.selectedDifficulty .. ")", THEME.TextSecondary)
			end
		end)

		table.insert(resetUICallbacks, function()
			if joinSwitch then joinSwitch.setValue(state.autoJoinForest) end
		end)

		-- ถ้าเซฟเปิด Auto Join Forest ไว้ และตอนนี้โหลดอยู่ใน Lobby ให้เริ่มเดินเข้าป่าอัตโนมัติ
		if state.autoJoinForest then
			if currentZone == "Lobby" then
				setForestStatus("Auto-starting (" .. state.selectedDifficulty .. ")...", Color3.fromRGB(245, 205, 110))
				task.delay(1.5, function()
					if isRunning and state.autoJoinForest and not isJoiningForest then
						runAutoJoinForest()
					end
				end)
			else
				setForestStatus("Saved ON (Auto-runs in Lobby)", Color3.fromRGB(147, 197, 253))
			end
		end

		-- การ์ด 2: Auto Roll Perk
		local perkCard = createSectionCard(lobbyPage, "Perk Gacha", nil, 2)

		local perkSwitch = createSwitchRow(
			perkCard,
			"Auto Roll Perk",
			string.format("Soul: %d • %d/roll", getSoulOrbs(), getSingleRollCost()),
			state.autoRollPerk,
			1,
			function(v)
				state.autoRollPerk = v
				if not v and setPerkStatus then
					setPerkStatus("Stopped | Soul: " .. tostring(getSoulOrbs()), THEME.TextSecondary)
				end
			end
		)
		setAutoRollToggleState = perkSwitch.setValue

		local perkStatusLabel = Instance.new("TextLabel")
		perkStatusLabel.Name = "PerkStatusLabel"
		perkStatusLabel.LayoutOrder = 2
		perkStatusLabel.Size = UDim2.new(1, 0, 0, 18)
		perkStatusLabel.BackgroundTransparency = 1
		perkStatusLabel.TextSize = 11
		perkStatusLabel.TextColor3 = Color3.fromRGB(147, 197, 253)
		perkStatusLabel.TextXAlignment = Enum.TextXAlignment.Left
		perkStatusLabel.TextTruncate = Enum.TextTruncate.AtEnd
		perkStatusLabel.Text = string.format("Soul: %d (%d/roll) | Ready", getSoulOrbs(), getSingleRollCost())
		perkStatusLabel.ZIndex = 10
		applyFont(perkStatusLabel, "Medium")
		perkStatusLabel.Parent = perkCard

		setPerkStatus = function(msg, color)
			if not isRunning or not perkStatusLabel or not perkStatusLabel.Parent then
				return
			end
			perkStatusLabel.Text = msg
			perkStatusLabel.TextColor3 = color or Color3.fromRGB(147, 197, 253)
			perkSwitch.setSubtitle(string.format("Soul: %d • %d/roll", getSoulOrbs(), getSingleRollCost()))
		end

		table.insert(connections, localPlayer:GetAttributeChangedSignal("SoulOrbs"):Connect(function()
			if not isRunning then return end
			perkSwitch.setSubtitle(string.format("Soul: %d • %d/roll", getSoulOrbs(), getSingleRollCost()))
			if not state.autoRollPerk then
				setPerkStatus(string.format("Soul: %d (%d/roll) | Ready", getSoulOrbs(), getSingleRollCost()), Color3.fromRGB(147, 197, 253))
			end
		end))

		-- ส่วนเลือกเป้าหมาย: หยุดสุ่มเมื่อได้ Perk ที่ต้องการ (เซิร์ฟเวอร์เป็นคนสุ่ม ล็อกผลไม่ได้ แต่สุ่มต่อให้เองจนกว่าจะได้)
		do
			local stopLabel = Instance.new("TextLabel")
			stopLabel.LayoutOrder = 3
			stopLabel.Size = UDim2.new(1, 0, 0, 14)
			stopLabel.BackgroundTransparency = 1
			stopLabel.Text = "STOP ROLLING WHEN YOU GET"
			stopLabel.TextColor3 = THEME.TextMuted
			stopLabel.TextSize = 10
			stopLabel.TextXAlignment = Enum.TextXAlignment.Left
			stopLabel.ZIndex = 10
			applyFont(stopLabel, "Bold")
			stopLabel.Parent = perkCard

			-- แถวเลือกระดับความหายากขั้นต่ำ
			local rarityBar = Instance.new("Frame")
			rarityBar.Name = "PerkRarityBar"
			rarityBar.LayoutOrder = 4
			rarityBar.Size = UDim2.new(1, 0, 0, 30)
			rarityBar.BackgroundColor3 = THEME.InputBg
			rarityBar.BorderSizePixel = 0
			rarityBar.ZIndex = 9
			rarityBar.Parent = perkCard
			addCorner(rarityBar, 8)
			addStroke(rarityBar, THEME.BorderSoft, 1, 0)

			local rbPad = Instance.new("UIPadding")
			rbPad.PaddingTop = UDim.new(0, 3)
			rbPad.PaddingBottom = UDim.new(0, 3)
			rbPad.PaddingLeft = UDim.new(0, 3)
			rbPad.PaddingRight = UDim.new(0, 3)
			rbPad.Parent = rarityBar

			local rbLayout = Instance.new("UIListLayout")
			rbLayout.FillDirection = Enum.FillDirection.Horizontal
			rbLayout.Padding = UDim.new(0, 3)
			rbLayout.SortOrder = Enum.SortOrder.LayoutOrder
			rbLayout.Parent = rarityBar

			local RARITY_OPTIONS = {
				{ key = nil, text = "Off" },
				{ key = "Rare", text = "Rare+" },
				{ key = "Epic", text = "Epic+" },
				{ key = "Legendary", text = "Legend+" },
				{ key = "Mythical", text = "Mythic" },
			}
			local rarityButtons = {}

			local function refreshRarityButtons()
				for i, opt in ipairs(RARITY_OPTIONS) do
					local b = rarityButtons[i]
					if b then
						local active = (state.perkStopRarity == opt.key)
						local col = opt.key and perkTools.rarityColors[opt.key] or THEME.TextSecondary
						tweenObj(b, 0.14, {
							BackgroundColor3 = active and (opt.key and col or THEME.ControlBg) or THEME.InputBg,
							TextColor3 = active and (opt.key and Color3.fromRGB(12, 14, 20) or THEME.TextPrimary) or col,
						})
					end
				end
			end

			for i, opt in ipairs(RARITY_OPTIONS) do
				local b = Instance.new("TextButton")
				b.Name = "PerkRarity_" .. (opt.key or "Off")
				b.LayoutOrder = i
				b.Size = UDim2.new(1 / #RARITY_OPTIONS, -3, 1, 0)
				b.BackgroundColor3 = THEME.InputBg
				b.BorderSizePixel = 0
				b.AutoButtonColor = false
				b.Text = opt.text
				b.TextColor3 = THEME.TextSecondary
				b.TextSize = 11
				b.ZIndex = 10
				applyFont(b, "Bold")
				b.Parent = rarityBar
				addCorner(b, 6)
				rarityButtons[i] = b

				table.insert(connections, b.Activated:Connect(function()
					state.perkStopRarity = opt.key
					refreshRarityButtons()
					configManager.save()
				end))
			end
			refreshRarityButtons()

			-- ลิ้นชักเลือก Perk รายตัว (กดชื่อเพื่อเลือก/ยกเลิก)
			local perkDrawerOpen = false
			local perkPickPill

			local perkDrawer = Instance.new("Frame")
			perkDrawer.Name = "PerkPickDrawer"
			perkDrawer.LayoutOrder = 6
			perkDrawer.Size = UDim2.new(1, 0, 0, 196)
			perkDrawer.BackgroundColor3 = THEME.InputBg
			perkDrawer.BorderSizePixel = 0
			perkDrawer.Visible = false
			perkDrawer.ZIndex = 9
			perkDrawer.Parent = perkCard
			addCorner(perkDrawer, 8)
			addStroke(perkDrawer, THEME.BorderSoft, 1, 0)

			local pdTop = Instance.new("Frame")
			pdTop.Size = UDim2.new(1, -16, 0, 26)
			pdTop.Position = UDim2.fromOffset(8, 8)
			pdTop.BackgroundTransparency = 1
			pdTop.ZIndex = 10
			pdTop.Parent = perkDrawer

			local pdHint = Instance.new("TextLabel")
			pdHint.Size = UDim2.new(1, -74, 1, 0)
			pdHint.BackgroundTransparency = 1
			pdHint.Text = "Tap perks to target"
			pdHint.TextColor3 = THEME.TextSecondary
			pdHint.TextSize = 11
			pdHint.TextXAlignment = Enum.TextXAlignment.Left
			pdHint.ZIndex = 11
			applyFont(pdHint, "Medium")
			pdHint.Parent = pdTop

			local pdClear = Instance.new("TextButton")
			pdClear.Size = UDim2.fromOffset(68, 26)
			pdClear.Position = UDim2.new(1, -68, 0, 0)
			pdClear.BackgroundColor3 = THEME.ControlBg
			pdClear.BorderSizePixel = 0
			pdClear.Text = "Clear All"
			pdClear.TextColor3 = THEME.TextSecondary
			pdClear.TextSize = 11
			pdClear.ZIndex = 11
			applyFont(pdClear, "SemiBold")
			pdClear.Parent = pdTop
			addCorner(pdClear, 6)

			local pdScroll = Instance.new("ScrollingFrame")
			pdScroll.Size = UDim2.new(1, -16, 1, -48)
			pdScroll.Position = UDim2.fromOffset(8, 40)
			pdScroll.BackgroundTransparency = 1
			pdScroll.BorderSizePixel = 0
			pdScroll.ScrollBarThickness = 3
			pdScroll.ScrollBarImageColor3 = Color3.fromRGB(70, 82, 108)
			pdScroll.CanvasSize = UDim2.fromOffset(0, 0)
			pdScroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
			pdScroll.ZIndex = 10
			pdScroll.Parent = perkDrawer

			local pdGrid = Instance.new("UIGridLayout")
			pdGrid.CellPadding = UDim2.fromOffset(5, 5)
			pdGrid.CellSize = UDim2.new(0.5, -5, 0, 30)
			pdGrid.SortOrder = Enum.SortOrder.LayoutOrder
			pdGrid.Parent = pdScroll

			local perkChips = {}

			local function refreshPerkPickUI()
				local count = perkTools.targetCount()
				if perkPickPill and perkPickPill.Parent then
					local arrow = perkDrawerOpen and " ▴" or " ▾"
					perkPickPill.Text = (count == 0) and ("None" .. arrow) or (count .. " selected" .. arrow)
				end
				for id, chip in pairs(perkChips) do
					local selected = state.perkTargets[id] == true
					local entry = perkTools.byId[id]
					local col = entry and perkTools.rarityColors[entry.rarity] or THEME.TextSecondary
					chip.BackgroundColor3 = selected and col or THEME.ControlBg
					chip.TextColor3 = selected and Color3.fromRGB(12, 14, 20) or col
				end
			end

			for i, entry in ipairs(perkTools.list) do
				local chip = Instance.new("TextButton")
				chip.Name = "Perk_" .. entry.id
				chip.LayoutOrder = i
				chip.BackgroundColor3 = THEME.ControlBg
				chip.BorderSizePixel = 0
				chip.AutoButtonColor = false
				chip.Text = entry.name
				chip.TextSize = 11
				chip.TextTruncate = Enum.TextTruncate.AtEnd
				chip.TextColor3 = perkTools.rarityColors[entry.rarity] or THEME.TextSecondary
				chip.ZIndex = 11
				applyFont(chip, "SemiBold")
				chip.Parent = pdScroll
				addCorner(chip, 6)
				perkChips[entry.id] = chip

				table.insert(connections, chip.Activated:Connect(function()
					if state.perkTargets[entry.id] then
						state.perkTargets[entry.id] = nil
					else
						state.perkTargets[entry.id] = true
					end
					refreshPerkPickUI()
					configManager.save()
				end))
			end

			table.insert(connections, pdClear.Activated:Connect(function()
				table.clear(state.perkTargets)
				refreshPerkPickUI()
				configManager.save()
			end))

			local _, pickPill = createActionRow(perkCard, "Target Perks", "None ▾", Color3.fromRGB(76, 56, 126), 5, function()
				perkDrawerOpen = not perkDrawerOpen
				perkDrawer.Visible = perkDrawerOpen
				refreshPerkPickUI()
			end)
			perkPickPill = pickPill
			refreshPerkPickUI()

			if #perkTools.list == 0 then
				pickPill.Text = "Not available"
			end

			table.insert(resetUICallbacks, function()
				refreshRarityButtons()
				refreshPerkPickUI()
			end)
		end

		-- การ์ด 3: Redeem Codes
		local codeCard = createSectionCard(lobbyPage, "Redeem Codes", nil, 3)

		local redeemAllBtn = Instance.new("TextButton")
		redeemAllBtn.Name = "RedeemAllBtn"
		redeemAllBtn.LayoutOrder = 1
		redeemAllBtn.Size = UDim2.new(1, 0, 0, 34)
		redeemAllBtn.BackgroundColor3 = THEME.Amber
		redeemAllBtn.BorderSizePixel = 0
		redeemAllBtn.Text = "Redeem All Codes"
		redeemAllBtn.TextColor3 = THEME.TextPrimary
		redeemAllBtn.TextSize = 13
		redeemAllBtn.ZIndex = 10
		applyFont(redeemAllBtn, "Bold")
		redeemAllBtn.Parent = codeCard
		addCorner(redeemAllBtn, 8)

		local codeInputRow = Instance.new("Frame")
		codeInputRow.LayoutOrder = 2
		codeInputRow.Size = UDim2.new(1, 0, 0, 34)
		codeInputRow.BackgroundTransparency = 1
		codeInputRow.ZIndex = 9
		codeInputRow.Parent = codeCard

		local codeBox = Instance.new("TextBox")
		codeBox.Size = UDim2.new(1, -82, 1, 0)
		codeBox.BackgroundColor3 = THEME.InputBg
		codeBox.BorderSizePixel = 0
		codeBox.ClearTextOnFocus = false
		codeBox.TextSize = 13
		codeBox.TextColor3 = THEME.TextPrimary
		codeBox.PlaceholderColor3 = THEME.TextMuted
		codeBox.PlaceholderText = "Enter code..."
		codeBox.Text = ""
		codeBox.TextXAlignment = Enum.TextXAlignment.Left
		codeBox.ZIndex = 10
		applyFont(codeBox, "Regular")
		codeBox.Parent = codeInputRow
		addCorner(codeBox, 8)
		addStroke(codeBox, THEME.BorderSoft, 1, 0)

		local codeBoxPad = Instance.new("UIPadding")
		codeBoxPad.PaddingLeft = UDim.new(0, 10)
		codeBoxPad.PaddingRight = UDim.new(0, 8)
		codeBoxPad.Parent = codeBox

		local redeemOneBtn = Instance.new("TextButton")
		redeemOneBtn.Name = "RedeemOneBtn"
		redeemOneBtn.Size = UDim2.fromOffset(76, 34)
		redeemOneBtn.Position = UDim2.new(1, -76, 0, 0)
		redeemOneBtn.BackgroundColor3 = THEME.AccentDark
		redeemOneBtn.BorderSizePixel = 0
		redeemOneBtn.Text = "Redeem"
		redeemOneBtn.TextColor3 = THEME.TextPrimary
		redeemOneBtn.TextSize = 13
		redeemOneBtn.ZIndex = 10
		applyFont(redeemOneBtn, "Bold")
		redeemOneBtn.Parent = codeInputRow
		addCorner(redeemOneBtn, 8)

		local codeStatusLabel = Instance.new("TextLabel")
		codeStatusLabel.Name = "CodeStatusLabel"
		codeStatusLabel.LayoutOrder = 3
		codeStatusLabel.Size = UDim2.new(1, 0, 0, 18)
		codeStatusLabel.BackgroundTransparency = 1
		codeStatusLabel.TextSize = 11
		codeStatusLabel.TextColor3 = THEME.TextSecondary
		codeStatusLabel.TextXAlignment = Enum.TextXAlignment.Left
		codeStatusLabel.TextTruncate = Enum.TextTruncate.AtEnd
		codeStatusLabel.Text = "Checking codes..."
		codeStatusLabel.ZIndex = 10
		applyFont(codeStatusLabel, "Medium")
		codeStatusLabel.Parent = codeCard

		local function setCodeStatus(msg, color)
			if not isRunning or not codeStatusLabel or not codeStatusLabel.Parent then
				return
			end
			codeStatusLabel.Text = msg
			codeStatusLabel.TextColor3 = color or THEME.TextSecondary
		end

		local function getCodesRemotes()
			local systems = ReplicatedStorage:FindFirstChild("Systems")
			local codesFolder = systems and systems:FindFirstChild("Codes")
			if not codesFolder then return nil, nil end
			return codesFolder:FindFirstChild("Redeem"), codesFolder:FindFirstChild("Board")
		end

		local isRedeeming = false

		local function redeemSingleCode(rawCode)
			if isRedeeming then return end
			local code = (tostring(rawCode or ""):gsub("^%s+", "")):gsub("%s+$", "")
			if code == "" then
				setCodeStatus("Please enter a code first", Color3.fromRGB(245, 195, 95))
				return
			end
			local redeemRemote = getCodesRemotes()
			if not redeemRemote then
				setCodeStatus("Codes: Lobby Only", Color3.fromRGB(245, 130, 125))
				return
			end

			isRedeeming = true
			setCodeStatus("Redeeming " .. code .. "...", Color3.fromRGB(245, 205, 110))
			local ok, res = pcall(function()
				return redeemRemote:InvokeServer(code)
			end)
			isRedeeming = false

			if ok and type(res) == "table" then
				if res.ok then
					codeBox.Text = ""
					setCodeStatus("OK: " .. code .. " redeemed!", THEME.Accent)
				elseif res.needGroup then
					setCodeStatus("Join group first to redeem!", Color3.fromRGB(245, 130, 125))
				else
					setCodeStatus(tostring(res.reason or "Invalid / Claimed"), Color3.fromRGB(245, 130, 125))
				end
			else
				setCodeStatus("Redeem failed, try again", Color3.fromRGB(245, 130, 125))
			end
		end

		local function redeemAllCodes()
			if isRedeeming then return end
			local redeemRemote, boardRemote = getCodesRemotes()
			if not redeemRemote or not boardRemote then
				setCodeStatus("Codes: Lobby Only", Color3.fromRGB(245, 130, 125))
				return
			end

			isRedeeming = true
			redeemAllBtn.Text = "Loading Codes..."
			setCodeStatus("Fetching code board...", Color3.fromRGB(245, 205, 110))

			local okBoard, board = pcall(function()
				return boardRemote:InvokeServer()
			end)

			if not okBoard or type(board) ~= "table" or not board.ok or type(board.rows) ~= "table" then
				isRedeeming = false
				redeemAllBtn.Text = "Redeem All Codes"
				setCodeStatus("Failed to load code board", Color3.fromRGB(245, 130, 125))
				return
			end

			local toRedeem = {}
			for _, row in ipairs(board.rows) do
				if type(row) == "table" and row.code and not row.claimed then
					table.insert(toRedeem, tostring(row.code))
				end
			end

			if #toRedeem == 0 then
				isRedeeming = false
				redeemAllBtn.Text = "Redeem All Codes"
				setCodeStatus("All board codes already claimed!", THEME.Accent)
				return
			end

			local successCount = 0
			local needGroupHit = false
			local lastReason = nil

			for i, code in ipairs(toRedeem) do
				if not isRunning then break end
				redeemAllBtn.Text = string.format("Redeeming (%d/%d)...", i, #toRedeem)
				setCodeStatus("Trying: " .. code, Color3.fromRGB(245, 205, 110))

				local okCall, res = pcall(function()
					return redeemRemote:InvokeServer(code)
				end)

				if okCall and type(res) == "table" then
					if res.ok then
						successCount += 1
					elseif res.needGroup then
						needGroupHit = true
						break
					else
						lastReason = res.reason
					end
				end

				if i < #toRedeem then
					task.wait(0.35)
				end
			end

			isRedeeming = false
			if redeemAllBtn and redeemAllBtn.Parent then
				redeemAllBtn.Text = "Redeem All Codes"
			end

			if needGroupHit then
				setCodeStatus("Join the game group first!", Color3.fromRGB(245, 130, 125))
			elseif successCount > 0 then
				setCodeStatus(string.format("Redeemed %d/%d codes!", successCount, #toRedeem), THEME.Accent)
			else
				setCodeStatus(tostring(lastReason or "No codes redeemed"), Color3.fromRGB(245, 165, 120))
			end
		end

		table.insert(connections, redeemAllBtn.Activated:Connect(function()
			task.spawn(redeemAllCodes)
		end))
		table.insert(connections, redeemOneBtn.Activated:Connect(function()
			task.spawn(redeemSingleCode, codeBox.Text)
		end))
		table.insert(connections, codeBox.FocusLost:Connect(function(enterPressed)
			if enterPressed then
				task.spawn(redeemSingleCode, codeBox.Text)
			end
		end))

		task.spawn(function()
			local _, boardRemote = getCodesRemotes()
			if not boardRemote then
				setCodeStatus("Codes: Lobby Only", THEME.TextMuted)
				return
			end
			local ok, board = pcall(function()
				return boardRemote:InvokeServer()
			end)
			if ok and type(board) == "table" and board.ok and type(board.rows) == "table" then
				local unclaimed = 0
				for _, row in ipairs(board.rows) do
					if type(row) == "table" and not row.claimed then
						unclaimed += 1
					end
				end
				if unclaimed > 0 then
					setCodeStatus(string.format("Found %d unclaimed codes", unclaimed), Color3.fromRGB(147, 197, 253))
				else
					setCodeStatus("All codes already claimed", THEME.Accent)
				end
			else
				setCodeStatus("Ready to redeem", THEME.TextSecondary)
			end
		end)
	end
	buildLobbyTab()

	-- เปิดแท็บเริ่มต้นตามโซนปัจจุบันอัตโนมัติ (Lobby -> Lobby, Forest -> Farm)
	setActiveTab(currentZone == "Lobby" and "Lobby" or "Farm")
	refreshActivityIndicators()

	-- อัปเดตรายชื่ออาวุธอัตโนมัติเมื่อเก็บ/เปลี่ยนไอเทม
	local function bindBackpackEvents(bp)
		if not bp then return end
		table.insert(connections, bp.ChildAdded:Connect(ensureSelectedWeapon))
		table.insert(connections, bp.ChildRemoved:Connect(ensureSelectedWeapon))
	end
	bindBackpackEvents(localPlayer:FindFirstChild("Backpack"))
	table.insert(connections, localPlayer.ChildAdded:Connect(function(child)
		if child.Name == "Backpack" then
			bindBackpackEvents(child)
			ensureSelectedWeapon()
		end
	end))
	table.insert(connections, localPlayer.CharacterAdded:Connect(function()
		task.wait(0.3)
		ensureSelectedWeapon()
	end))

	-- กดปุ่ม Insert หรือ End บนคีย์บอร์ดเพื่อเปิด/ซ่อน UI (สำหรับ PC)
	table.insert(connections, UserInputService.InputBegan:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.Keyboard and (input.KeyCode == Enum.KeyCode.Insert or input.KeyCode == Enum.KeyCode.End) then
			if UserInputService:GetFocusedTextBox() then
				return
			end
			setWindowOpen(not isWindowOpen)
		end
	end))
end
buildPranHubUI()

-- ใช้งานค่าที่โหลดจาก Config ทันที (Fullbright / Pass Trees & Rocks)
if state.fullbright then
	applyFullbright()
end
if state.passObstaclesManual then
	syncPassObstacles()
end

-- เริ่มลูปการทำงานพื้นหลังทั้งหมด
startAutoFarmAnimalsLoop()
startAutoFarmMonstersLoop()
startMonsterKillAuraLoop()
startAutoDigChestsLoop()
gatherAndHeal.startAll()
startAutoRollPerkLoop()
survivalTools.startAll()
worldSystem.startAll()
