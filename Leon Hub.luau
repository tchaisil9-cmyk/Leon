local SCRIPT_VERSION = "v1.9"
local ENV_REGISTRY_KEY = "__rbxs_ctx_9f3a2c"
local ENV_SLEEPRUN_KEY = "__rbxs_sr_9f3a2c"
local ENV_RELOAD_KEY = "__rbxs_rc_9f3a2c"

local function getRuntimeEnv()
	if type(getgenv) == "function" then
		local ok, e = pcall(getgenv)
		if ok and type(e) == "table" then
			return e
		end
	end
	return nil
end

local runtimeEnv = getRuntimeEnv()

local capGuard = {}
do
	local getId = (type(getthreadidentity) == "function" and getthreadidentity)
		or (type(getidentity) == "function" and getidentity)
		or (type(syn) == "table" and type(syn.get_thread_identity) == "function" and syn.get_thread_identity)
		or nil
	local setId = (type(setthreadidentity) == "function" and setthreadidentity)
		or (type(setidentity) == "function" and setidentity)
		or (type(syn) == "table" and type(syn.set_thread_identity) == "function" and syn.set_thread_identity)
		or nil
	local baseId = 8
	if getId then
		local okId, curId = pcall(getId)
		if okId and type(curId) == "number" and curId >= 3 then
			baseId = curId
		end
	end

	function capGuard.restore()
		if setId then
			pcall(setId, baseId)
		end
	end

	function capGuard.call(fn, ...)
		if type(fn) ~= "function" then
			return false, "not a function"
		end
		local results = table.pack(pcall(fn, ...))
		if setId then
			pcall(setId, baseId)
		end
		return table.unpack(results, 1, results.n)
	end

	function capGuard.req(mod)
		if typeof(mod) ~= "Instance" then
			return false, nil
		end
		local ok, res = pcall(require, mod)
		if setId then
			pcall(setId, baseId)
		end
		return ok, res
	end
end

local function safeService(serviceName)
	local svc = game:GetService(serviceName)
	if type(cloneref) == "function" then
		local ok, cloned = pcall(cloneref, svc)
		if ok and cloned then
			return cloned
		end
	end
	return svc
end

local Players = safeService("Players")
local ReplicatedStorage = safeService("ReplicatedStorage")
local CollectionService = safeService("CollectionService")
local RunService = safeService("RunService")
local UserInputService = safeService("UserInputService")
local Lighting = safeService("Lighting")

local function genNodeName(prefix)
	local chars = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789"
	local buf = table.create(12)
	for i = 1, 12 do
		local idx = math.random(1, #chars)
		buf[i] = string.sub(chars, idx, idx)
	end
	return (prefix or "Obj_") .. table.concat(buf)
end

local RUN_TAG = genNodeName("RS_")

-- รอเกมและ LocalPlayer โหลดเสร็จก่อน (แก้ปัญหามือถือบางเครื่องรันเร็วเกินไปแล้ว LocalPlayer เป็น nil)
if not game:IsLoaded() then
	pcall(function() game.Loaded:Wait() end)
end
local localPlayer = Players.LocalPlayer
while not localPlayer do
	task.wait(0.1)
	localPlayer = Players.LocalPlayer
end
local playerGui = localPlayer:FindFirstChildOfClass("PlayerGui") or localPlayer:WaitForChild("PlayerGui", 15)

local cachedUiParent = nil
local cachedRenderParent = nil

local function isWritableCoreGui(coreGui)
	if typeof(coreGui) ~= "Instance" then
		return false
	end
	local okProbe = pcall(function()
		local probe = Instance.new("Folder")
		probe.Parent = coreGui
		probe:Destroy()
	end)
	return okProbe == true
end

-- Container สำหรับวัตถุเรนเดอร์ 3D (เช่น HandleAdornment): ใช้ CoreGui ที่เขียนได้ หรือ fallback ไป PlayerGui
local function getRenderableUiParent()
	if typeof(cachedRenderParent) == "Instance" then
		if cachedRenderParent == playerGui then
			if playerGui and playerGui.Parent then
				return playerGui
			end
		else
			return cachedRenderParent
		end
	end
	local okCore, coreGui = pcall(function()
		return safeService("CoreGui")
	end)
	if okCore and isWritableCoreGui(coreGui) then
		cachedRenderParent = coreGui
		return cachedRenderParent
	end
	local pg = (playerGui and playerGui.Parent) and playerGui
		or (localPlayer and (localPlayer:FindFirstChildOfClass("PlayerGui") or localPlayer:WaitForChild("PlayerGui", 15)))
	if typeof(pg) == "Instance" then
		playerGui = pg
		cachedRenderParent = pg
		return cachedRenderParent
	end
	return nil
end

-- Container สำหรับ UI หลักและ Marker: แคชผลลัพธ์ (gethui -> CoreGui -> PlayerGui)
local function getUiRootParent()
	if typeof(cachedUiParent) == "Instance" then
		if cachedUiParent == playerGui then
			if playerGui and playerGui.Parent then
				return playerGui
			end
		else
			return cachedUiParent
		end
	end
	if type(gethui) == "function" then
		local ok, hui = pcall(gethui)
		if ok and typeof(hui) == "Instance" then
			cachedUiParent = hui
			return cachedUiParent
		end
	end
	local renderParent = getRenderableUiParent()
	if typeof(renderParent) == "Instance" then
		cachedUiParent = renderParent
		return cachedUiParent
	end
	return nil
end

local function attachToParentSafely(inst, preferRenderable)
	if typeof(inst) ~= "Instance" then
		return false
	end
	local target = preferRenderable and getRenderableUiParent() or getUiRootParent()
	if typeof(target) == "Instance" then
		local ok = pcall(function()
			inst.Parent = target
		end)
		if ok and inst.Parent == target then
			return true
		end
	end
	local fallback = (playerGui and playerGui.Parent) and playerGui
		or (localPlayer and localPlayer:FindFirstChildOfClass("PlayerGui"))
	if typeof(fallback) == "Instance" and fallback ~= target then
		local okFb = pcall(function()
			inst.Parent = fallback
		end)
		if okFb and inst.Parent == fallback then
			return true
		end
	end
	return false
end

-- ปิดและล้างการทำงานของรอบเก่าทั้งหมดก่อนหากรันซ้ำ (เก็บเฉพาะใน getgenv ไม่ใช้ Global ปกติของเกม)
if runtimeEnv and type(runtimeEnv[ENV_REGISTRY_KEY]) == "table" and type(runtimeEnv[ENV_REGISTRY_KEY].Cleanup) == "function" then
	pcall(runtimeEnv[ENV_REGISTRY_KEY].Cleanup)
else
	local oldRelay = nil
	pcall(function()
		local container = getUiRootParent()
		if typeof(container) == "Instance" then
			local found = container:FindFirstChild(ENV_REGISTRY_KEY)
			if found and found:IsA("BindableEvent") then
				oldRelay = found
			end
		end
	end)
	if oldRelay then
		pcall(function()
			oldRelay:Fire()
		end)
		task.wait(0.05)
		pcall(function()
			if oldRelay.Parent then
				oldRelay:Destroy()
			end
		end)
	end
end

-- ล้าง UI เก่าค้างเผื่อกรณีเคยรันเวอร์ชันก่อนหน้า
local uiParentInit = getUiRootParent()
for _, legacyName in ipairs({ "LeonHub_UI", "LeonHub_Markers" }) do
	if playerGui then
		local old = playerGui:FindFirstChild(legacyName)
		if old then old:Destroy() end
	end
	if typeof(uiParentInit) == "Instance" and uiParentInit ~= playerGui then
		local oldHui = uiParentInit:FindFirstChild(legacyName)
		if oldHui then oldHui:Destroy() end
	end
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
	if workspace:FindFirstChild("Ghosts") or workspace:FindFirstChild("Beasts") or workspace:FindFirstChild("Animals") then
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
		local okCfg, cfg = capGuard.req(swordConfigMod)
		if okCfg and type(cfg) == "table" then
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
		local okMod, m = capGuard.req(mod)
		if okMod and type(m) == "table" then
			mobileActions = m
		end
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
			capGuard.call(mobileActions.Fire, "Sprint", "Begin")
		end
	else
		if isScriptSprinting then
			isScriptSprinting = false
			capGuard.call(mobileActions.Fire, "Sprint", "End")
		end
	end
end

local function triggerGameDash()
	if not mobileActions or type(mobileActions.Fire) ~= "function" then
		return
	end
	capGuard.call(mobileActions.Fire, "Dash", "Begin")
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
		local okCfg, cfg = capGuard.req(cfgMod)
		if okCfg and type(cfg) == "table" then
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
local killAuraEngaged = false
local bossFarmEngaged = false
local farmBusy = { monster = false, animal = false, dig = false, chop = false }
local autoEatEngaged = false
local sleepSystem = { isBusy = false }
local forestNpcSystem = { isBusy = false }
local soloGuard = { enabled = true, paused = false, triggered = false, statusText = "Standby" }
local instanceToken = {}
local state = {
	activeTab = "Home",
	language = "TH", -- "TH" | "EN"
	themeName = "Midnight", -- "Midnight" | "Crimson" | "Emerald" | "NeonCyber" | "GoldRoyal" | "Mono"
	enabled = true, -- Monster ESP
	campfireESP = true,
	npcESP = false,
	animalESP = false,
	banditESP = false,
	playerESP = false,
	digESP = false,
	chestESP = false,
	banditDropESP = false,
	fullbright = false,
	removeFog = false,
	passObstaclesManual = false,
	autoHeal = false,
	autoEatCooked = false,
	killAura = false,
	killAuraRange = 20,
	showKillAuraRange = false,
	autoSkill = false,
	autoFireLighting = false,
	autoPossession = false,
	antiKnockback = false,
	infiniteStamina = false,
	autoDodgeTiger = false,
	autoRejoin = false,
	soloGuardEnabled = true,
	autoCook = false,
	autoCookLoop = true,
	autoCookCount = 3,
	autoCookAllMeat = true,
	autoCookSpecies = {}, -- [SpeciesName] = true
	autoExitByDay = false,
	autoExitTargetDay = 5,
	autoExitOnBoss = false,
	autoExitOnFlyingGhost = false,
	autoExitPreBoss = false,
	autoExitOnBloodMoon = false,
	autoExitOnSecondLife = false,
	autoExitOnOutOfAmmo = false,
	autoExitAmmoType = "Rifle Ammo", -- "Rifle Ammo" | "Shotgun Shells" | "Pistol Ammo"
	autoSleepAtNight = false,
	autoClimbDownDawn = true,
	autoSnipeTreehouse = false,
	autoFarmAnimals = false,
	autoFarmMonsters = false,
	autoFarmBosses = false,
	autoNightMonsters = false,
	autoDigChests = false,
	digTimeMode = "All", -- "All" | "Day"
	autoOpenChests = false,
	chestTimeMode = "All", -- "All" | "Night"
	chestTierFilter = { [1] = true, [2] = true, [3] = true },
	autoFarmBandits = false,
	autoChopWood = false,
	autoMineOre = false,
	autoRollPerk = false,
	autoSellMeat = false,
	autoBuyAmmo = false,
	buyAmmoType = "Rifle Ammo", -- "Rifle Ammo" | "Shotgun Shells" | "Pistol Ammo"
	buyAmmoTarget = 500,
	autoBuyBandage = false,
	buyBandageTarget = 10,
	autoMerchantBuy = false,
	merchantTargets = {
		["Bandage"] = 10,
		["Rifle Ammo"] = 500,
		["Shotgun Shells"] = 0,
		["Pistol Ammo"] = 0,
	},
	autoMonkLearn = false,
	notifyMerchantSpawn = false,
	notifyMonkSpawn = false,
	autoJoinForest = false,
	selectedDifficulty = "NORMAL",
	selectedMeleeWeapon = nil,
	selectedGunWeapon = nil,
	animalWeaponMode = "Auto", -- "Melee" | "Gun" | "Auto"
	animalUseSkill = false, -- true = ใช้สกิล | false = ไม่ใช้สกิล
	monsterWeaponMode = "Auto", -- "Melee" | "Gun" | "Auto" (สำหรับ Auto Monsters / Auto Bosses)
	monsterUseSkill = false, -- true = ใช้สกิล | false = ไม่ใช้สกิล (เฉพาะเมื่อมอนเดินพื้น > 2 ตัว)
	mineOreMode = "Normal", -- "Normal" | "Center"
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
	local VALID_DIFFS = { EASY = true, NORMAL = true, HARD = true, NIGHTMARE = true }
	local VALID_THEMES = { Midnight = true, Crimson = true, Emerald = true, NeonCyber = true, GoldRoyal = true, Mono = true }
	local VALID_LANGS = { TH = true, EN = true }

	configManager.canSave = (hasWrite and hasRead)
	configManager.folderName = "LeonHub"
	configManager.filePath = hasFolders and "LeonHub/config.json" or "LeonHub_config.json"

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

		local cookSpeciesList = {}
		for sp, selected in pairs(state.autoCookSpecies) do
			if selected == true then
				table.insert(cookSpeciesList, sp)
			end
		end
		table.sort(cookSpeciesList)

		local payload = {
			language = VALID_LANGS[state.language] and state.language or "TH",
			themeName = VALID_THEMES[state.themeName] and state.themeName or "Midnight",
			perkTargets = perkTargetList,
			perkStopRarity = state.perkStopRarity,
			enabled = state.enabled == true,
			campfireESP = state.campfireESP == true,
			npcESP = state.npcESP == true,
			animalESP = state.animalESP == true,
			banditESP = state.banditESP == true,
			playerESP = state.playerESP == true,
			digESP = state.digESP == true,
			chestESP = state.chestESP == true,
			banditDropESP = state.banditDropESP == true,
			fullbright = state.fullbright == true,
			removeFog = state.removeFog == true,
			passObstaclesManual = state.passObstaclesManual == true,
			autoHeal = state.autoHeal == true,
			autoEatCooked = state.autoEatCooked == true,
			killAura = state.killAura == true,
			killAuraRange = tonumber(state.killAuraRange) or 20,
			showKillAuraRange = state.showKillAuraRange == true,
			autoSkill = state.autoSkill == true,
			autoFireLighting = state.autoFireLighting == true,
			autoPossession = state.autoPossession == true,
			antiKnockback = state.antiKnockback == true,
			infiniteStamina = state.infiniteStamina == true,
			autoDodgeTiger = state.autoDodgeTiger == true,
			autoRejoin = state.autoRejoin == true,
			soloGuardEnabled = state.soloGuardEnabled ~= false,
			autoCook = state.autoCook == true,
			autoCookLoop = state.autoCookLoop == true,
			autoCookCount = math.clamp(math.floor(tonumber(state.autoCookCount) or 3), 1, 99),
			autoCookAllMeat = state.autoCookAllMeat == true,
			autoCookSpecies = cookSpeciesList,
			autoExitByDay = state.autoExitByDay == true,
			autoExitTargetDay = math.max(1, math.floor(tonumber(state.autoExitTargetDay) or 5)),
			autoExitOnBoss = state.autoExitOnBoss == true,
			autoExitOnFlyingGhost = state.autoExitOnFlyingGhost == true,
			autoExitPreBoss = state.autoExitPreBoss == true,
			autoExitOnBloodMoon = state.autoExitOnBloodMoon == true,
			autoExitOnSecondLife = state.autoExitOnSecondLife == true,
			autoExitOnOutOfAmmo = state.autoExitOnOutOfAmmo == true,
			autoExitAmmoType = (state.autoExitAmmoType == "Rifle Ammo" or state.autoExitAmmoType == "Shotgun Shells" or state.autoExitAmmoType == "Pistol Ammo") and state.autoExitAmmoType or "Rifle Ammo",
			autoSleepAtNight = state.autoSleepAtNight == true,
			autoClimbDownDawn = state.autoClimbDownDawn == true,
			autoSnipeTreehouse = state.autoSnipeTreehouse == true,
			autoFarmAnimals = state.autoFarmAnimals == true,
			autoFarmMonsters = state.autoFarmMonsters == true,
			autoFarmBosses = state.autoFarmBosses == true,
			autoDigChests = state.autoDigChests == true,
			digTimeMode = (state.digTimeMode == "Day") and "Day" or "All",
			autoOpenChests = state.autoOpenChests == true,
			chestTimeMode = (state.chestTimeMode == "Night") and "Night" or "All",
			chestTierFilter = {
				["1"] = state.chestTierFilter[1] ~= false,
				["2"] = state.chestTierFilter[2] ~= false,
				["3"] = state.chestTierFilter[3] ~= false,
			},
			autoFarmBandits = state.autoFarmBandits == true,
			autoChopWood = state.autoChopWood == true,
			autoMineOre = state.autoMineOre == true,
			autoRollPerk = state.autoRollPerk == true,
			autoJoinForest = state.autoJoinForest == true,
			autoSellMeat = state.autoSellMeat == true,
			autoBuyAmmo = state.autoBuyAmmo == true,
			buyAmmoType = (state.buyAmmoType == "Rifle Ammo" or state.buyAmmoType == "Shotgun Shells" or state.buyAmmoType == "Pistol Ammo") and state.buyAmmoType or "Rifle Ammo",
			buyAmmoTarget = math.clamp(math.floor(tonumber(state.buyAmmoTarget) or 500), 1, 999999),
			autoBuyBandage = state.autoBuyBandage == true,
			buyBandageTarget = math.clamp(math.floor(tonumber(state.buyBandageTarget) or 10), 1, 10),
			autoMerchantBuy = state.autoMerchantBuy == true,
			merchantTargets = {
				["Bandage"] = math.clamp(math.floor(tonumber(state.merchantTargets and state.merchantTargets["Bandage"]) or 0), 0, 10),
				["Rifle Ammo"] = math.clamp(math.floor(tonumber(state.merchantTargets and state.merchantTargets["Rifle Ammo"]) or 0), 0, 3000),
				["Shotgun Shells"] = math.clamp(math.floor(tonumber(state.merchantTargets and state.merchantTargets["Shotgun Shells"]) or 0), 0, 3000),
				["Pistol Ammo"] = math.clamp(math.floor(tonumber(state.merchantTargets and state.merchantTargets["Pistol Ammo"]) or 0), 0, 3000),
			},
			autoMonkLearn = state.autoMonkLearn == true,
			notifyMerchantSpawn = state.notifyMerchantSpawn == true,
			notifyMonkSpawn = state.notifyMonkSpawn == true,
			selectedDifficulty = VALID_DIFFS[state.selectedDifficulty] and state.selectedDifficulty or "NORMAL",
			selectedMeleeWeapon = (type(state.selectedMeleeWeapon) == "string") and state.selectedMeleeWeapon or nil,
			selectedGunWeapon = (type(state.selectedGunWeapon) == "string") and state.selectedGunWeapon or nil,
			animalWeaponMode = (state.animalWeaponMode == "Melee" or state.animalWeaponMode == "Gun" or state.animalWeaponMode == "Auto") and state.animalWeaponMode or "Auto",
			animalUseSkill = state.animalUseSkill == true,
			monsterWeaponMode = (state.monsterWeaponMode == "Melee" or state.monsterWeaponMode == "Gun" or state.monsterWeaponMode == "Auto") and state.monsterWeaponMode or "Auto",
			monsterUseSkill = state.monsterUseSkill == true,
			mineOreMode = (state.mineOreMode == "Center") and "Center" or "Normal",
			autoNightMonsters = state.autoNightMonsters == true,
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

		if type(data.language) == "string" and VALID_LANGS[data.language] then state.language = data.language end
		if type(data.themeName) == "string" and VALID_THEMES[data.themeName] then state.themeName = data.themeName end
		if type(data.enabled) == "boolean" then state.enabled = data.enabled end
		if type(data.campfireESP) == "boolean" then state.campfireESP = data.campfireESP end
		if type(data.npcESP) == "boolean" then state.npcESP = data.npcESP end
		if type(data.animalESP) == "boolean" then state.animalESP = data.animalESP end
		if type(data.banditESP) == "boolean" then state.banditESP = data.banditESP end
		if type(data.playerESP) == "boolean" then state.playerESP = data.playerESP end
		if type(data.digESP) == "boolean" then state.digESP = data.digESP end
		if type(data.chestESP) == "boolean" then state.chestESP = data.chestESP end
		if type(data.banditDropESP) == "boolean" then state.banditDropESP = data.banditDropESP end
		if type(data.fullbright) == "boolean" then state.fullbright = data.fullbright end
		if type(data.removeFog) == "boolean" then state.removeFog = data.removeFog end
		if type(data.passObstaclesManual) == "boolean" then state.passObstaclesManual = data.passObstaclesManual end
		if type(data.autoHeal) == "boolean" then state.autoHeal = data.autoHeal end
		if type(data.autoEatCooked) == "boolean" then state.autoEatCooked = data.autoEatCooked end
		if type(data.killAura) == "boolean" then state.killAura = data.killAura end
		if type(data.showKillAuraRange) == "boolean" then state.showKillAuraRange = data.showKillAuraRange end
		if tonumber(data.killAuraRange) then
			local r = tonumber(data.killAuraRange)
			if r == 10 or r == 20 or r == 30 then
				state.killAuraRange = r
			else
				state.killAuraRange = 20
			end
		end
		if type(data.autoJoinForest) == "boolean" then state.autoJoinForest = data.autoJoinForest end
		if type(data.autoSellMeat) == "boolean" then state.autoSellMeat = data.autoSellMeat end
		if type(data.autoBuyAmmo) == "boolean" then state.autoBuyAmmo = data.autoBuyAmmo end
		if data.buyAmmoType == "Rifle Ammo" or data.buyAmmoType == "Shotgun Shells" or data.buyAmmoType == "Pistol Ammo" then
			state.buyAmmoType = data.buyAmmoType
		end
		if tonumber(data.buyAmmoTarget) then
			state.buyAmmoTarget = math.clamp(math.floor(tonumber(data.buyAmmoTarget)), 1, 999999)
		end
		if type(data.autoBuyBandage) == "boolean" then state.autoBuyBandage = data.autoBuyBandage end
		if tonumber(data.buyBandageTarget) then
			state.buyBandageTarget = math.clamp(math.floor(tonumber(data.buyBandageTarget)), 1, 10)
		end
		if type(data.autoSkill) == "boolean" then state.autoSkill = data.autoSkill end
		if type(data.autoFireLighting) == "boolean" then state.autoFireLighting = data.autoFireLighting end
		if type(data.autoPossession) == "boolean" then state.autoPossession = data.autoPossession end
		if type(data.antiKnockback) == "boolean" then state.antiKnockback = data.antiKnockback end
		if type(data.infiniteStamina) == "boolean" then state.infiniteStamina = data.infiniteStamina end
		if type(data.autoDodgeTiger) == "boolean" then state.autoDodgeTiger = data.autoDodgeTiger end
		if type(data.autoRejoin) == "boolean" then state.autoRejoin = data.autoRejoin end
		if type(data.soloGuardEnabled) == "boolean" then state.soloGuardEnabled = data.soloGuardEnabled end
		if type(data.autoCook) == "boolean" then state.autoCook = data.autoCook end
		if type(data.autoCookLoop) == "boolean" then state.autoCookLoop = data.autoCookLoop end
		if tonumber(data.autoCookCount) then
			state.autoCookCount = math.clamp(math.floor(tonumber(data.autoCookCount)), 1, 99)
		end
		if type(data.autoCookAllMeat) == "boolean" then state.autoCookAllMeat = data.autoCookAllMeat end
		if type(data.autoCookSpecies) == "table" then
			table.clear(state.autoCookSpecies)
			for _, sp in ipairs(data.autoCookSpecies) do
				if type(sp) == "string" and sp ~= "" then
					state.autoCookSpecies[sp] = true
				end
			end
		end
		if type(data.autoExitByDay) == "boolean" then state.autoExitByDay = data.autoExitByDay end
		if tonumber(data.autoExitTargetDay) then
			state.autoExitTargetDay = math.max(1, math.floor(tonumber(data.autoExitTargetDay)))
		end
		if type(data.autoExitOnBoss) == "boolean" then state.autoExitOnBoss = data.autoExitOnBoss end
		if type(data.autoExitOnFlyingGhost) == "boolean" then state.autoExitOnFlyingGhost = data.autoExitOnFlyingGhost end
		if type(data.autoExitPreBoss) == "boolean" then state.autoExitPreBoss = data.autoExitPreBoss end
		if type(data.autoExitOnBloodMoon) == "boolean" then state.autoExitOnBloodMoon = data.autoExitOnBloodMoon end
		if type(data.autoExitOnSecondLife) == "boolean" then state.autoExitOnSecondLife = data.autoExitOnSecondLife end
		if type(data.autoExitOnOutOfAmmo) == "boolean" then state.autoExitOnOutOfAmmo = data.autoExitOnOutOfAmmo end
		if data.autoExitAmmoType == "Rifle Ammo" or data.autoExitAmmoType == "Shotgun Shells" or data.autoExitAmmoType == "Pistol Ammo" then
			state.autoExitAmmoType = data.autoExitAmmoType
		end
		if type(data.autoSleepAtNight) == "boolean" then state.autoSleepAtNight = data.autoSleepAtNight end
		if type(data.autoClimbDownDawn) == "boolean" then state.autoClimbDownDawn = data.autoClimbDownDawn end
		if type(data.autoSnipeTreehouse) == "boolean" then state.autoSnipeTreehouse = data.autoSnipeTreehouse end
		if type(data.autoMerchantBuy) == "boolean" then state.autoMerchantBuy = data.autoMerchantBuy end
		if type(data.merchantTargets) == "table" then
			local caps = { ["Bandage"] = 10, ["Rifle Ammo"] = 3000, ["Shotgun Shells"] = 3000, ["Pistol Ammo"] = 3000 }
			for k, maxV in pairs(caps) do
				if tonumber(data.merchantTargets[k]) ~= nil then
					state.merchantTargets[k] = math.clamp(math.floor(tonumber(data.merchantTargets[k])), 0, maxV)
				end
			end
		end
		if type(data.autoMonkLearn) == "boolean" then state.autoMonkLearn = data.autoMonkLearn end
		if type(data.notifyMerchantSpawn) == "boolean" then state.notifyMerchantSpawn = data.notifyMerchantSpawn end
		if type(data.notifyMonkSpawn) == "boolean" then state.notifyMonkSpawn = data.notifyMonkSpawn end
		if type(data.autoFarmAnimals) == "boolean" then state.autoFarmAnimals = data.autoFarmAnimals end
		if type(data.autoFarmMonsters) == "boolean" then state.autoFarmMonsters = data.autoFarmMonsters end
		if type(data.autoFarmBosses) == "boolean" then state.autoFarmBosses = data.autoFarmBosses end
		if type(data.autoDigChests) == "boolean" then state.autoDigChests = data.autoDigChests end
		if data.digTimeMode == "All" or data.digTimeMode == "Day" then state.digTimeMode = data.digTimeMode end
		if type(data.autoOpenChests) == "boolean" then state.autoOpenChests = data.autoOpenChests end
		if data.chestTimeMode == "All" or data.chestTimeMode == "Night" then state.chestTimeMode = data.chestTimeMode end
		if type(data.chestTierFilter) == "table" then
			for t = 1, 3 do
				local v = data.chestTierFilter[tostring(t)]
				if v == nil then v = data.chestTierFilter[t] end
				if type(v) == "boolean" then
					state.chestTierFilter[t] = v
				end
			end
		end
		if type(data.autoFarmBandits) == "boolean" then state.autoFarmBandits = data.autoFarmBandits end
		if type(data.autoChopWood) == "boolean" then state.autoChopWood = data.autoChopWood end
		if type(data.autoMineOre) == "boolean" then state.autoMineOre = data.autoMineOre end
		-- Gathering: Dig & OpenChest เปิดคู่กันได้ แต่ไม่ซ้อนกับ Chop / Mine
		if state.autoDigChests or state.autoOpenChests then
			state.autoChopWood = false
			state.autoMineOre = false
		elseif state.autoChopWood then
			state.autoMineOre = false
		end
		if type(data.autoRollPerk) == "boolean" then state.autoRollPerk = data.autoRollPerk end
		if type(data.autoNightMonsters) == "boolean" then state.autoNightMonsters = data.autoNightMonsters end
		if type(data.selectedDifficulty) == "string" and VALID_DIFFS[data.selectedDifficulty] then
			state.selectedDifficulty = data.selectedDifficulty
		end
		if type(data.selectedMeleeWeapon) == "string" and data.selectedMeleeWeapon ~= "" then
			state.selectedMeleeWeapon = data.selectedMeleeWeapon
		end
		if type(data.selectedGunWeapon) == "string" and data.selectedGunWeapon ~= "" then
			state.selectedGunWeapon = data.selectedGunWeapon
		end
		if data.animalWeaponMode == "Melee" or data.animalWeaponMode == "Gun" or data.animalWeaponMode == "Auto" then
			state.animalWeaponMode = data.animalWeaponMode
		end
		if type(data.animalUseSkill) == "boolean" then
			state.animalUseSkill = data.animalUseSkill
		end
		if data.monsterWeaponMode == "Melee" or data.monsterWeaponMode == "Gun" or data.monsterWeaponMode == "Auto" then
			state.monsterWeaponMode = data.monsterWeaponMode
		end
		if type(data.monsterUseSkill) == "boolean" then
			state.monsterUseSkill = data.monsterUseSkill
		end
		if data.mineOreMode == "Normal" or data.mineOreMode == "Center" then
			state.mineOreMode = data.mineOreMode
		end
		if type(data.selectedWeapon) == "string" and data.selectedWeapon ~= "" then
			local lw = string.lower(data.selectedWeapon)
			local looksGun = string.find(lw, "gun", 1, true) ~= nil
				or string.find(lw, "rifle", 1, true) ~= nil
				or string.find(lw, "barrel", 1, true) ~= nil
				or string.find(lw, "shotgun", 1, true) ~= nil
				or string.find(lw, "pistol", 1, true) ~= nil
			if looksGun then
				if not state.selectedGunWeapon then
					state.selectedGunWeapon = data.selectedWeapon
				end
			else
				if not state.selectedMeleeWeapon then
					state.selectedMeleeWeapon = data.selectedWeapon
				end
			end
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
		state.language = "TH"
		state.themeName = "Midnight"
		state.enabled = true
		state.campfireESP = true
		state.npcESP = false
		state.animalESP = false
		state.banditESP = false
		state.playerESP = false
		state.digESP = false
		state.chestESP = false
		state.banditDropESP = false
		state.fullbright = false
		state.removeFog = false
		state.passObstaclesManual = false
		state.autoHeal = false
		state.autoEatCooked = false
		state.killAura = false
		state.killAuraRange = 20
		state.showKillAuraRange = false
		state.autoSkill = false
		state.autoFireLighting = false
		state.autoPossession = false
		state.antiKnockback = false
		state.infiniteStamina = false
		state.autoDodgeTiger = false
		state.autoRejoin = false
		state.soloGuardEnabled = true
		state.autoCook = false
		state.autoCookLoop = true
		state.autoCookCount = 3
		state.autoCookAllMeat = true
		table.clear(state.autoCookSpecies)
		state.autoExitByDay = false
		state.autoExitTargetDay = 5
		state.autoExitOnBoss = false
		state.autoExitOnFlyingGhost = false
		state.autoExitPreBoss = false
		state.autoExitOnBloodMoon = false
		state.autoExitOnSecondLife = false
		state.autoExitOnOutOfAmmo = false
		state.autoExitAmmoType = "Rifle Ammo"
		state.autoSleepAtNight = false
		state.autoClimbDownDawn = true
		state.autoSnipeTreehouse = false
		state.autoFarmAnimals = false
		state.autoFarmMonsters = false
		state.autoFarmBosses = false
		state.autoDigChests = false
		state.digTimeMode = "All"
		state.autoOpenChests = false
		state.chestTimeMode = "All"
		state.chestTierFilter = { [1] = true, [2] = true, [3] = true }
		state.autoFarmBandits = false
		state.autoChopWood = false
		state.autoMineOre = false
		state.autoRollPerk = false
		state.autoNightMonsters = false
		state.autoJoinForest = false
		state.autoSellMeat = false
		state.autoBuyAmmo = false
		state.buyAmmoType = "Rifle Ammo"
		state.buyAmmoTarget = 500
		state.autoBuyBandage = false
		state.buyBandageTarget = 10
		state.autoMerchantBuy = false
		state.merchantTargets = { ["Bandage"] = 10, ["Rifle Ammo"] = 500, ["Shotgun Shells"] = 0, ["Pistol Ammo"] = 0 }
		state.autoMonkLearn = false
		state.notifyMerchantSpawn = false
		state.notifyMonkSpawn = false
		state.selectedDifficulty = "NORMAL"
		state.animalWeaponMode = "Auto"
		state.animalUseSkill = false
		state.monsterWeaponMode = "Auto"
		state.monsterUseSkill = false
		state.mineOreMode = "Normal"
		state.selectedMeleeWeapon = nil
		state.selectedGunWeapon = nil
		state.selectAllAnimals = true
		table.clear(state.selectedAnimals)
		state.pillPos = nil
		table.clear(state.perkTargets)
		state.perkStopRarity = nil
		return configManager.save()
	end
end

pcall(configManager.load)

local connections = {}
local trackedMonsters = {} -- [Model] = { highlight = Highlight, conns = { RBXScriptConnection } }
local trackedCampfires = {} -- [Instance] = { highlight = Highlight, billboard = BillboardGui, label = TextLabel, part = BasePart }
local screenGui
local markerGui
local cleanupRelay
local auraRingAdorn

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
	-- ไม่ใส่ AcaciaTree_Old Main Tree (ต้นห้าง) เพื่อกันเดินทะลุลำต้นห้างไปปีนบันไดจากด้านหลัง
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
	if soloGuard.paused then
		return false
	end
	if state.passObstaclesManual then
		return true
	end
	if currentZone ~= "Pran" then
		return false
	end
	-- ยกเว้นหมวด Sleep (ไม่เปิดเดินทะลุต้นไม้/หินตอนใช้โหมดนอน/ห้าง)
	if sleepSystem.isBusy or state.autoSleepAtNight or state.autoSnipeTreehouse then
		return false
	end
	return state.autoFarmAnimals
		or state.autoFarmMonsters
		or state.autoFarmBandits
		or state.autoFarmBosses
		or state.autoDigChests
		or state.autoOpenChests
		or (state.autoMineOre and state.mineOreMode == "Center")
		or forestNpcSystem.isBusy
end

local setPassObstaclesBtnVisual -- ผูกหลังสร้างปุ่ม UI

local function syncPassObstacles()
	local wantDisabled = shouldPassObstacles()
	if setPassObstaclesBtnVisual then
		pcall(setPassObstaclesBtnVisual, wantDisabled)
	end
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
	if not isRunning or (not state.fullbright and not state.removeFog) or not atmo or not atmo.Parent then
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
			if not isRunning or (not state.fullbright and not state.removeFog) or applyingFullbright then
				return
			end
			if prop == "Density" or prop == "Haze" or prop == "Glare" then
				applyingFullbright = true
				enforceAtmosphere(child)
				applyingFullbright = false
			end
		end))
		if state.fullbright or state.removeFog then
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
	if not state.fullbright and not state.removeFog then
		return
	end
	applyingFullbright = true

	if not savedLighting then
		savedLighting = {}
		for prop in pairs(FULLBRIGHT_VALUES) do
			savedLighting[prop] = Lighting[prop]
		end
	end

	if state.fullbright then
		for prop, targetVal in pairs(FULLBRIGHT_VALUES) do
			if Lighting[prop] ~= targetVal then
				Lighting[prop] = targetVal
			end
		end
	elseif state.removeFog then
		if Lighting.FogStart ~= 0 then Lighting.FogStart = 0 end
		if Lighting.FogEnd ~= 100000 then Lighting.FogEnd = 100000 end
	end

	for _, child in ipairs(Lighting:GetChildren()) do
		watchLightingChild(child)
		if child:IsA("Atmosphere") then
			enforceAtmosphere(child)
		elseif state.fullbright and child:IsA("ColorCorrectionEffect") and DISABLE_EFFECT_NAMES[child.Name] then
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

	if isRunning and (state.fullbright or state.removeFog) then
		applyFullbright()
	end
end

table.insert(connections, Lighting.Changed:Connect(function(prop)
	if not isRunning or (not state.fullbright and not state.removeFog) or applyingFullbright then
		return
	end
	if state.fullbright then
		local targetVal = FULLBRIGHT_VALUES[prop]
		if targetVal ~= nil and Lighting[prop] ~= targetVal then
			applyingFullbright = true
			Lighting[prop] = targetVal
			applyingFullbright = false
		end
	elseif state.removeFog then
		if prop == "FogEnd" and Lighting.FogEnd ~= 100000 then
			applyingFullbright = true
			Lighting.FogEnd = 100000
			applyingFullbright = false
		elseif prop == "FogStart" and Lighting.FogStart ~= 0 then
			applyingFullbright = true
			Lighting.FogStart = 0
			applyingFullbright = false
		end
	end
end))

table.insert(connections, Lighting.ChildAdded:Connect(watchLightingChild))
for _, child in ipairs(Lighting:GetChildren()) do
	watchLightingChild(child)
end

-- ==========================================
-- หมวด Pran: ระบบสแกนมอนสเตอร์และบอส (workspace.Ghosts + workspace.Beasts + บอสระดับบน เช่น Preta/SueaSaming)
-- ==========================================
local function isStandaloneBossModel(child)
	if not child or not child:IsA("Model") then
		return false
	end
	if child == localPlayer.Character or Players:GetPlayerFromCharacter(child) then
		return false
	end
	local lowerName = string.lower(child.Name)
	return string.find(lowerName, "preta", 1, true) ~= nil
		or string.find(lowerName, "sueasaming", 1, true) ~= nil
		or string.find(lowerName, "saming", 1, true) ~= nil
end

local function getMonsterContainers()
	local containers = {}
	local ghostsFolder = workspace:FindFirstChild("Ghosts")
	if ghostsFolder then
		table.insert(containers, ghostsFolder)
	end
	local beastsFolder = workspace:FindFirstChild("Beasts")
	if beastsFolder then
		table.insert(containers, beastsFolder)
	end
	for _, child in ipairs(workspace:GetChildren()) do
		if isStandaloneBossModel(child) then
			table.insert(containers, child)
		end
	end
	return containers
end

local function isTigerAnimalModel(model)
	if not model or not model:IsA("Model") then
		return false
	end
	local lowerName = string.lower(model.Name)
	if string.find(lowerName, "saming", 1, true) ~= nil
		or string.find(lowerName, "suea", 1, true) ~= nil
		or model:GetAttribute("Phase") ~= nil
	then
		return false
	end
	local sp = model:GetAttribute("Species")
	if type(sp) == "string" and string.lower(sp) == "tiger" then
		return true
	end
	return lowerName == "tiger" or string.find(lowerName, "tiger", 1, true) ~= nil
end

local function forEachAliveMonster(callback)
	local seen = {}
	local function visitFolder(folder)
		if not folder then
			return true
		end
		for _, desc in ipairs(folder:GetDescendants()) do
			if desc:IsA("Humanoid") and desc.Health > 0 then
				local model = desc.Parent
				if model and model:IsA("Model") and not seen[model] and not isTigerAnimalModel(model) then
					seen[model] = true
					if callback(model, desc, folder) == false then
						return false
					end
				end
			end
		end
		return true
	end

	if not visitFolder(workspace:FindFirstChild("Ghosts")) then
		return
	end
	if not visitFolder(workspace:FindFirstChild("Beasts")) then
		return
	end
	for _, child in ipairs(workspace:GetChildren()) do
		if isStandaloneBossModel(child) and not seen[child] then
			local hum = child:FindFirstChildOfClass("Humanoid")
			if hum and hum.Health > 0 then
				seen[child] = true
				if callback(child, hum, workspace) == false then
					return
				end
			end
		end
	end
end

-- ==========================================
-- หมวด Pran: ระบบ ESP มอนสเตอร์ในป่า (Ghosts + Beasts + Preta/SueaSaming)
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
	if isTigerAnimalModel(model) then
		return false
	end
	local gFolder = ghostsFolder or workspace:FindFirstChild("Ghosts")
	local bossFolder = gFolder and gFolder:FindFirstChild("Boss")
	if bossFolder and model:IsDescendantOf(bossFolder) then
		return true
	end
	local lowerName = string.lower(model.Name)
	if string.find(lowerName, "preta", 1, true) ~= nil
		or string.find(lowerName, "sueasaming", 1, true) ~= nil
		or string.find(lowerName, "suea saming", 1, true) ~= nil
		or string.find(lowerName, "saming", 1, true) ~= nil
		or string.find(lowerName, "kahuk", 1, true) ~= nil
		or string.find(lowerName, "krasue", 1, true) ~= nil
	then
		return true
	end
	if humanoid and humanoid.MaxHealth >= 300 then
		return true
	end
	return false
end

local function applyMonsterESP(humanoid, containerFolder)
	if not isRunning or not humanoid or not humanoid:IsA("Humanoid") then
		return
	end
	local model = humanoid.Parent
	if not model or not model:IsA("Model") or trackedMonsters[model] or isTigerAnimalModel(model) then
		return
	end
	if humanoid.Health <= 0 then
		return
	end

	local boss = isBossMonster(model, humanoid, workspace:FindFirstChild("Ghosts"))

	local highlight = Instance.new("Highlight")
	highlight.Name = genNodeName("HL_")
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
		if not parent or (containerFolder and containerFolder ~= workspace and not model:IsDescendantOf(containerFolder)) then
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

local function bindGhostsFolder(monsterFolder)
	if not isRunning or not monsterFolder then
		return
	end

	for _, desc in ipairs(monsterFolder:GetDescendants()) do
		if desc:IsA("Humanoid") then
			applyMonsterESP(desc, monsterFolder)
		end
	end

	table.insert(connections, monsterFolder.DescendantAdded:Connect(function(desc)
		if not isRunning then return end
		if desc:IsA("Humanoid") then
			applyMonsterESP(desc, monsterFolder)
		end
	end))

	table.insert(connections, monsterFolder.DescendantRemoving:Connect(function(desc)
		if trackedMonsters[desc] then
			removeMonsterESP(desc)
		elseif desc:IsA("Humanoid") and desc.Parent and trackedMonsters[desc.Parent] then
			removeMonsterESP(desc.Parent)
		end
	end))
end

local function bindStandaloneBossModel(model)
	if not isRunning or not isStandaloneBossModel(model) then
		return
	end
	local hum = model:FindFirstChildOfClass("Humanoid")
	if hum then
		applyMonsterESP(hum, workspace)
	end
	table.insert(connections, model.ChildAdded:Connect(function(child)
		if not isRunning then return end
		if child:IsA("Humanoid") then
			applyMonsterESP(child, workspace)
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

	local cachedMarkers = {} -- array of { id, title, isTreehouse, pos, part, target, container, diamond, arrow, label }

	local function ensureMarkerGui()
		if markerGui and markerGui.Parent then
			return markerGui
		end
		markerGui = Instance.new("ScreenGui")
		markerGui.Name = genNodeName("SG_")
		markerGui.ResetOnSpawn = false
		markerGui.IgnoreGuiInset = true
		markerGui.DisplayOrder = 4
		markerGui.Enabled = state.campfireESP
		attachToParentSafely(markerGui, false)
		return markerGui
	end

	local function createMarkerWidget(entry)
		local gui = ensureMarkerGui()
		local fillCol = entry.isTreehouse and TREEHOUSE_FILL or CAMPFIRE_FILL
		local accentCol = entry.isTreehouse and TREEHOUSE_ACCENT or CAMPFIRE_ACCENT

		local holder = Instance.new("Frame")
		holder.Name = genNodeName("UI_")
		holder.Size = UDim2.fromOffset(120, 44)
		holder.AnchorPoint = Vector2.new(0.5, 0.5)
		holder.BackgroundTransparency = 1
		holder.Visible = false
		holder.Parent = gui

		local diamond = Instance.new("Frame")
		diamond.Name = genNodeName("UI_")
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
		arrow.Name = genNodeName("UI_")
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
		label.Name = genNodeName("UI_")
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
		RunService:BindToRenderStep(RUN_TAG .. "_Markers", Enum.RenderPriority.Camera.Value + 5, campfireMarkers.updateRender)
	end

	function campfireMarkers.cleanup()
		pcall(function()
			RunService:UnbindFromRenderStep(RUN_TAG .. "_Markers")
		end)
		table.clear(cachedMarkers)
		if markerGui and markerGui.Parent then
			markerGui:Destroy()
		end
		markerGui = nil
	end
end

-- ==========================================
-- ระบบ NPC ESP (พระธุดงค์ / พ่อค้าเร่ / NPC ที่เกิดในแมพ)
-- ==========================================
local npcEsp = {}
do
	local trackedNpcs = {} -- [Model] = { highlight, billboard, label, part, name, color }
	local NPC_TAGS = {
		{ tag = "WanderingMonk", label = "Monk (พระ)", color = Color3.fromRGB(251, 191, 36) },
		{ tag = "WanderingMerchant", label = "Wandering Merchant", color = Color3.fromRGB(56, 189, 248) },
		{ tag = "MerchantNPC", label = "Merchant", color = Color3.fromRGB(56, 189, 248) },
		{ tag = "Merchant", label = "Merchant", color = Color3.fromRGB(56, 189, 248) },
		{ tag = "ShopNPC", label = "Shop NPC", color = Color3.fromRGB(56, 189, 248) },
		{ tag = "EnhanceNPC", label = "Enhance NPC", color = Color3.fromRGB(192, 132, 252) },
		{ tag = "PerkNPC", label = "Perk NPC", color = Color3.fromRGB(244, 114, 182) },
		{ tag = "DuoSkillNPC", label = "Duo Skill NPC", color = Color3.fromRGB(52, 211, 153) },
	}
	local SKIP_FOLDERS = { Ghosts = true, Animals = true, Beasts = true, Bandits = true }

	local function getNpcRootPart(inst)
		if not inst then return nil end
		if inst:IsA("BasePart") then return inst end
		if inst:IsA("Model") then
			return inst:FindFirstChild("Head")
				or inst:FindFirstChild("HumanoidRootPart")
				or inst.PrimaryPart
				or inst:FindFirstChildWhichIsA("BasePart")
		end
		return nil
	end

	local function isExcludedModel(model)
		if not model or not model.Parent or not model:IsA("Model") then
			return true
		end
		if Players:GetPlayerFromCharacter(model) then
			return true
		end
		local lower = string.lower(model.Name)
		if lower == "viewmodel" or lower == "monkoutfit_r6" or string.find(lower, "preta", 1, true) or string.find(lower, "saming", 1, true) then
			return true
		end
		local p = model.Parent
		while p and p ~= workspace do
			if SKIP_FOLDERS[p.Name] or Players:GetPlayerFromCharacter(p) then
				return true
			end
			p = p.Parent
		end
		return false
	end

	local function classifyNpcModel(model)
		if isExcludedModel(model) then
			return nil, nil
		end
		for _, def in ipairs(NPC_TAGS) do
			if CollectionService:HasTag(model, def.tag) then
				return def.label, def.color
			end
		end
		if model:GetAttribute("MonkName") then
			return "Monk (พระ)", Color3.fromRGB(251, 191, 36)
		end
		local lower = string.lower(model.Name)
		if string.find(lower, "monk", 1, true) then
			return "Monk (พระ)", Color3.fromRGB(251, 191, 36)
		elseif string.find(lower, "merchant", 1, true) or string.find(lower, "trader", 1, true) or string.find(lower, "mr.game", 1, true) or string.find(lower, "shopkeeper", 1, true) then
			return "Merchant", Color3.fromRGB(56, 189, 248)
		end
		-- เช็ก ProximityPrompt เฉพาะของ NPC (ไม่นับ RevivePrompt / DragCorpsePrompt ของศพผู้เล่น)
		local hasHum = (model:FindFirstChildOfClass("Humanoid") ~= nil)
		for _, d in ipairs(model:GetDescendants()) do
			if d:IsA("ProximityPrompt") then
				local pn = string.lower(d.Name)
				if pn == "monkprompt" then
					return "Monk (พระ)", Color3.fromRGB(251, 191, 36)
				elseif string.find(pn, "merchant", 1, true) or string.find(pn, "shop", 1, true) then
					return "Merchant", Color3.fromRGB(56, 189, 248)
				elseif hasHum and pn ~= "reviveprompt" and pn ~= "dragcorpseprompt" and not string.find(pn, "dig", 1, true) and not string.find(pn, "roast", 1, true) then
					local cleanName = (model.Name:gsub("_%d+$", ""))
					return (cleanName ~= "" and cleanName or "NPC"), Color3.fromRGB(56, 189, 248)
				end
			end
		end
		return nil, nil
	end

	local function removeNpc(model)
		local entry = trackedNpcs[model]
		if not entry then return end
		trackedNpcs[model] = nil
		if entry.highlight and entry.highlight.Parent then
			pcall(function() entry.highlight:Destroy() end)
		end
		if entry.billboard and entry.billboard.Parent then
			pcall(function() entry.billboard:Destroy() end)
		end
	end

	local function trackNpc(inst, forcedLabel, forcedColor)
		if not inst or not inst.Parent then return end
		local model = inst:IsA("Model") and inst or inst:FindFirstAncestorOfClass("Model") or inst
		if trackedNpcs[model] then return end
		local root = getNpcRootPart(model)
		if not root then return end

		local label, color = forcedLabel, forcedColor
		if not label then
			label, color = classifyNpcModel(model)
		end
		if not label then return end
		color = color or Color3.fromRGB(56, 189, 248)

		local hl = Instance.new("Highlight")
		hl.Name = genNodeName("HL_")
		hl.FillColor = color
		hl.OutlineColor = Color3.new(1, 1, 1)
		hl.FillTransparency = 0.55
		hl.OutlineTransparency = 0
		hl.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
		hl.Enabled = (state.npcESP == true)
		hl.Adornee = model
		hl.Parent = model

		local bb = Instance.new("BillboardGui")
		bb.Name = genNodeName("BB_")
		bb.Adornee = root
		bb.Size = UDim2.fromOffset(170, 26)
		bb.StudsOffset = Vector3.new(0, 3.6, 0)
		bb.AlwaysOnTop = true
		bb.MaxDistance = 0
		bb.Enabled = (state.npcESP == true)
		bb.Parent = root

		local lbl = Instance.new("TextLabel")
		lbl.Size = UDim2.fromScale(1, 1)
		lbl.BackgroundTransparency = 1
		lbl.Font = Enum.Font.GothamBold
		lbl.TextSize = 13
		lbl.TextColor3 = color
		lbl.TextStrokeTransparency = 0.25
		lbl.TextStrokeColor3 = Color3.new(0, 0, 0)
		lbl.Text = label
		lbl.Parent = bb

		trackedNpcs[model] = {
			highlight = hl,
			billboard = bb,
			label = lbl,
			part = root,
			name = label,
			color = color,
		}
	end

	function npcEsp.scanAll()
		for _, def in ipairs(NPC_TAGS) do
			for _, inst in ipairs(CollectionService:GetTagged(def.tag)) do
				trackNpc(inst, def.label, def.color)
			end
		end
		for _, child in ipairs(workspace:GetChildren()) do
			if child:IsA("Model") and not trackedNpcs[child] then
				local lbl, col = classifyNpcModel(child)
				if lbl then
					trackNpc(child, lbl, col)
				end
			end
		end
		local mf = workspace:FindFirstChild("Map_Forest")
		if mf then
			for _, child in ipairs(mf:GetChildren()) do
				if child:IsA("Model") and not trackedNpcs[child] then
					local lbl, col = classifyNpcModel(child)
					if lbl then
						trackNpc(child, lbl, col)
					end
				end
			end
		end
	end

	function npcEsp.refreshVisibility()
		local show = (state.npcESP == true)
		if show then
			npcEsp.scanAll()
		end
		for model, entry in pairs(trackedNpcs) do
			if not model.Parent or not entry.part or not entry.part.Parent then
				removeNpc(model)
			else
				if entry.highlight then entry.highlight.Enabled = show end
				if entry.billboard then entry.billboard.Enabled = show end
			end
		end
	end

	function npcEsp.start()
		if type(npcEsp.extraStart) == "function" then
			npcEsp.extraStart()
		end
		for _, def in ipairs(NPC_TAGS) do
			table.insert(connections, CollectionService:GetInstanceAddedSignal(def.tag):Connect(function(inst)
				if isRunning then
					task.defer(trackNpc, inst, def.label, def.color)
				end
			end))
			table.insert(connections, CollectionService:GetInstanceRemovedSignal(def.tag):Connect(function(inst)
				local m = inst:IsA("Model") and inst or inst:FindFirstAncestorOfClass("Model") or inst
				removeNpc(m)
			end))
		end

		npcEsp.scanAll()

		task.spawn(function()
			local lastScan = os.clock()
			while isRunning do
				if state.npcESP then
					local now = os.clock()
					if now - lastScan >= 1.5 then
						lastScan = now
						npcEsp.scanAll()
					end
					local char = localPlayer.Character
					local myRoot = char and char:FindFirstChild("HumanoidRootPart")
					local myPos = myRoot and myRoot.Position
					for model, entry in pairs(trackedNpcs) do
						if not model.Parent or not entry.part or not entry.part.Parent then
							removeNpc(model)
						else
							if entry.highlight and not entry.highlight.Enabled then
								entry.highlight.Enabled = true
							end
							if entry.billboard and not entry.billboard.Enabled then
								entry.billboard.Enabled = true
							end
							if myPos and entry.label then
								local dist = math.floor((entry.part.Position - myPos).Magnitude)
								entry.label.Text = string.format("%s [%dm]", entry.name, dist)
							end
						end
					end
					task.wait(0.25)
				else
					task.wait(0.6)
				end
			end
		end)
	end

	function npcEsp.cleanup()
		local keys = {}
		for model in pairs(trackedNpcs) do
			table.insert(keys, model)
		end
		for _, model in ipairs(keys) do
			removeNpc(model)
		end
		if type(npcEsp.extraCleanup) == "function" then
			pcall(npcEsp.extraCleanup)
		end
	end
end

-- ==========================================
-- ระบบ Extra ESP 6 หมวด: Animals (ตามฟิลเตอร์), Bandits, Players, DigSites, Chests (ตาม Tier 1/2/3), Bandit Drops
-- ==========================================
do
	local trackedExtra = {} -- [Instance] = { kind, highlight, billboard, label, part, baseName, color }

	local TIER_COLORS = {
		[1] = Color3.fromRGB(56, 189, 248),  -- Tier 1: ฟ้า
		[2] = Color3.fromRGB(192, 132, 252), -- Tier 2: ม่วง
		[3] = Color3.fromRGB(250, 204, 21),  -- Tier 3: ทอง
	}

	local function destroyExtraEntry(key)
		local e = trackedExtra[key]
		if not e then return end
		trackedExtra[key] = nil
		if e.highlight and e.highlight.Parent then
			pcall(function() e.highlight:Destroy() end)
		end
		if e.billboard and e.billboard.Parent then
			pcall(function() e.billboard:Destroy() end)
		end
	end

	local function getAttachPart(inst)
		if not inst or not inst.Parent then return nil end
		if inst:IsA("BasePart") then return inst end
		if inst:IsA("Attachment") and inst.Parent and inst.Parent:IsA("BasePart") then return inst.Parent end
		if inst:IsA("ProximityPrompt") then
			local p = inst.Parent
			if p and p:IsA("BasePart") then return p end
			if p and p:IsA("Attachment") and p.Parent and p.Parent:IsA("BasePart") then return p.Parent end
		end
		if inst:IsA("Model") then
			return inst:FindFirstChild("Head")
				or inst:FindFirstChild("HumanoidRootPart")
				or inst.PrimaryPart
				or inst:FindFirstChildWhichIsA("BasePart", true)
		end
		return nil
	end

	local function ensureExtraEntry(key, kind, adornTarget, part, baseName, color, useHighlight, yOffset)
		if not key or not part or not part.Parent then return end
		local existing = trackedExtra[key]
		if existing then
			existing.baseName = baseName
			existing.color = color
			existing.part = part
			if existing.label and existing.label.Parent then
				existing.label.TextColor3 = color
			end
			if existing.highlight and existing.highlight.Parent then
				existing.highlight.FillColor = color
				existing.highlight.OutlineColor = color
			end
			return existing
		end

		local hl = nil
		if useHighlight and adornTarget and adornTarget.Parent then
			hl = Instance.new("Highlight")
			hl.Name = RUN_TAG .. "_ExtraHL"
			hl.Adornee = adornTarget
			hl.FillColor = color
			hl.OutlineColor = color
			hl.FillTransparency = 0.68
			hl.OutlineTransparency = 0.1
			hl.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
			hl.Parent = adornTarget
		end

		local bb = Instance.new("BillboardGui")
		bb.Name = RUN_TAG .. "_ExtraBB"
		bb.Adornee = part
		bb.Size = UDim2.fromOffset(170, 22)
		bb.StudsOffset = Vector3.new(0, yOffset or 3.2, 0)
		bb.AlwaysOnTop = true
		bb.MaxDistance = 2500
		bb.Parent = part

		local lbl = Instance.new("TextLabel")
		lbl.Size = UDim2.fromScale(1, 1)
		lbl.BackgroundTransparency = 1
		lbl.Text = baseName
		lbl.TextColor3 = color
		lbl.TextStrokeColor3 = Color3.fromRGB(0, 0, 0)
		lbl.TextStrokeTransparency = 0.25
		lbl.TextSize = 12
		lbl.Font = Enum.Font.GothamBold
		lbl.Parent = bb

		local entry = {
			kind = kind,
			highlight = hl,
			billboard = bb,
			label = lbl,
			part = part,
			baseName = baseName,
			color = color,
		}
		trackedExtra[key] = entry
		return entry
	end

	local function parseSpeciesQuick(modelName)
		local s = tostring(modelName or "")
		s = s:gsub("_%d+$", ""):gsub("%d+$", ""):gsub("^%s+", ""):gsub("%s+$", "")
		return s
	end

	local function isAnimalAllowedByFilter(model)
		if state.selectAllAnimals then
			return true
		end
		local f = state.selectedAnimals
		if type(f) ~= "table" then
			return false
		end
		local attrSp = model:GetAttribute("Species") or model:GetAttribute("AnimalType") or model:GetAttribute("Type")
		if type(attrSp) == "string" and attrSp ~= "" and f[attrSp] == true then
			return true
		end
		local sp = parseSpeciesQuick(model.Name)
		if f[sp] == true then
			return true
		end
		local lower = string.lower(model.Name)
		for k, v in pairs(f) do
			if v == true and string.find(lower, string.lower(tostring(k)), 1, true) then
				return true
			end
		end
		return false
	end

	local function scanExtraEspOnce()
		local seen = {}
		local myRoot = localPlayer.Character and localPlayer.Character:FindFirstChild("HumanoidRootPart")
		local myPos = myRoot and myRoot.Position

		-- 1) Animals ESP (เฉพาะสัตว์ที่เปิดใน Animal Filter — รวมทั้ง workspace.Animals และ workspace.Beasts เช่น Tiger)
		if state.animalESP then
			for _, folderName in ipairs({ "Animals", "Beasts" }) do
				local folder = workspace:FindFirstChild(folderName)
				if folder then
					for _, m in ipairs(folder:GetChildren()) do
						if m:IsA("Model") then
							local lm = string.lower(m.Name)
							if not string.find(lm, "saming", 1, true) and not string.find(lm, "preta", 1, true) and isAnimalAllowedByFilter(m) then
								local hum = m:FindFirstChildOfClass("Humanoid")
								if hum and hum.Health > 0 then
									local part = getAttachPart(m)
									if part then
										seen[m] = true
										local sp = parseSpeciesQuick(m.Name)
										local col = (folderName == "Beasts") and Color3.fromRGB(251, 191, 36) or Color3.fromRGB(74, 222, 128)
										ensureExtraEntry(m, "animal", m, part, sp, col, true, 3.2)
									end
								end
							end
						end
					end
				end
			end
		end

		-- 2) Bandits ESP (กองโจร)
		if state.banditESP then
			local banditsFolder = workspace:FindFirstChild("Bandits")
			if banditsFolder then
				for _, desc in ipairs(banditsFolder:GetDescendants()) do
					if desc:IsA("Humanoid") and desc.Health > 0 and desc.Parent and desc.Parent:IsA("Model") then
						local m = desc.Parent
						local part = getAttachPart(m)
						if part then
							seen[m] = true
							ensureExtraEntry(m, "bandit", m, part, "Bandit", Color3.fromRGB(251, 146, 60), true, 3.5)
						end
					end
				end
			end
		end

		-- 3) Players ESP (ผู้เล่นอื่น)
		if state.playerESP then
			for _, plr in ipairs(Players:GetPlayers()) do
				if plr ~= localPlayer and plr.Character then
					local ch = plr.Character
					local hum = ch:FindFirstChildOfClass("Humanoid")
					local part = getAttachPart(ch)
					if hum and hum.Health > 0 and part then
						seen[ch] = true
						local hpPct = (hum.MaxHealth > 0) and math.floor((hum.Health / hum.MaxHealth) * 100) or 100
						ensureExtraEntry(ch, "player", ch, part, string.format("%s (%d%%)", plr.Name, hpPct), Color3.fromRGB(34, 211, 238), true, 3.8)
					end
				end
			end
		end

		-- 4 & 5) DigSites ESP (หลุมขุด) + Chests ESP (กล่องแยกสีตาม Tier 1/2/3 และกรองตาม chestTierFilter)
		if state.digESP or state.chestESP then
			local function scanDigContainer(container)
				if not container then return end
				for _, desc in ipairs(container:GetDescendants()) do
					if desc:IsA("ProximityPrompt") and desc.Enabled then
						local parentName = desc.Parent and string.lower(desc.Parent.Name) or ""
						local txt = string.lower(desc.Name .. " " .. tostring(desc.ActionText) .. " " .. tostring(desc.ObjectText) .. " " .. parentName)
						local isOpen = (string.find(txt, "open chest", 1, true) ~= nil)
							or (string.find(txt, "unlock", 1, true) ~= nil)
							or (string.find(txt, "เปิดกล่อง", 1, true) ~= nil)
							or (string.find(txt, "เปิดหีบ", 1, true) ~= nil)
						local targetModel = desc:FindFirstAncestorOfClass("Model")
						local key = targetModel or desc
						local part = getAttachPart(desc) or (targetModel and getAttachPart(targetModel))
						if part then
							if isOpen and state.chestESP then
								local tier = tonumber(string.match(tostring(desc.ActionText or ""), "Tier%s*(%d+)"))
									or (targetModel and tonumber(targetModel:GetAttribute("ChestTier")))
									or 1
								if not state.chestTierFilter or state.chestTierFilter[tier] ~= false then
									seen[key] = true
									local col = TIER_COLORS[tier] or TIER_COLORS[1]
									ensureExtraEntry(key, "chest", targetModel or part, part, string.format("Chest T%d", tier), col, true, 3.0)
								end
							elseif (not isOpen) and state.digESP then
								seen[key] = true
								ensureExtraEntry(key, "dig", nil, part, "● DigSite", Color3.fromRGB(250, 204, 21), false, 2.6)
							end
						end
					end
				end
			end
			scanDigContainer(workspace:FindFirstChild("DigSites"))
			scanDigContainer(workspace:FindFirstChild("LocalDigSites"))
			for _, child in ipairs(workspace:GetChildren()) do
				if child:IsA("Model") and string.find(string.lower(child.Name), "digsite", 1, true) then
					scanDigContainer(child)
				end
			end
		end

		-- 6) Bandit Drops ESP (ของดรอปโจร — ป้ายอย่างเดียวไม่ใส่ Highlight)
		if state.banditDropESP then
			local drops = workspace:FindFirstChild("BanditDrops")
			if drops then
				for _, item in ipairs(drops:GetChildren()) do
					local part = getAttachPart(item)
					if part then
						seen[item] = true
						ensureExtraEntry(item, "drop", nil, part, "★ " .. tostring(item.Name), Color3.fromRGB(253, 224, 71), false, 2.4)
					end
				end
			end
		end

		-- ลบรายการที่หายไปหรือถูกปิด ESP / ไม่ตรงฟิลเตอร์แล้ว และอัปเดตระยะ (m)
		local toRemove = {}
		for key, entry in pairs(trackedExtra) do
			if not seen[key] or not key.Parent or not entry.part or not entry.part.Parent then
				table.insert(toRemove, key)
			elseif entry.label and entry.label.Parent then
				if myPos then
					local d = math.floor((entry.part.Position - myPos).Magnitude)
					entry.label.Text = string.format("%s [%dm]", entry.baseName, d)
				else
					entry.label.Text = entry.baseName
				end
			end
		end
		for _, k in ipairs(toRemove) do
			destroyExtraEntry(k)
		end
	end

	function npcEsp.extraRefresh()
		if isRunning then
			pcall(scanExtraEspOnce)
		end
	end

	function npcEsp.extraCleanup()
		local keys = {}
		for k in pairs(trackedExtra) do
			table.insert(keys, k)
		end
		for _, k in ipairs(keys) do
			destroyExtraEntry(k)
		end
	end

	local extraStarted = false
	function npcEsp.extraStart()
		if extraStarted then return end
		extraStarted = true
		task.spawn(function()
			while isRunning do
				local anyOn = state.animalESP or state.banditESP or state.playerESP or state.digESP or state.chestESP or state.banditDropESP
				if anyOn then
					pcall(scanExtraEspOnce)
					task.wait(0.4)
				else
					if next(trackedExtra) ~= nil then
						npcEsp.extraCleanup()
					end
					task.wait(0.7)
				end
			end
		end)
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

	local highlight = Instance.new("Highlight")
	highlight.Name = genNodeName("HL_")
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

pcall(campfireMarkers.init)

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
		or state.autoFarmBandits
		or state.autoFarmBosses
		or state.autoDigChests
		or state.autoOpenChests
		or state.autoChopWood
		or state.autoMineOre
		or sleepSystem.isBusy
		or forestNpcSystem.isBusy
end

-- ขับ Humanoid:Move(dir, false) หลัง ControlModule ทุกเฟรมขณะสคริปต์เดิน
-- เพื่อให้ MoveDirection > 0 และเกมเล่นอนิเมชันวิ่งปกติ (ขาไม่ค้าง/ไม่ลอย)
local setChaseDriveTarget
do
	local chaseDriveTarget = nil
	local chaseDriveUntil = 0
	local CHASE_MOVE_STEP = RUN_TAG .. "_ChaseMove"

	setChaseDriveTarget = function(destPos, holdSec)
		if destPos and not soloGuard.paused then
			chaseDriveTarget = destPos
			chaseDriveUntil = os.clock() + (holdSec or 0.35)
		else
			chaseDriveTarget = nil
			chaseDriveUntil = 0
		end
	end

	RunService:BindToRenderStep(CHASE_MOVE_STEP, Enum.RenderPriority.Character.Value + 4, function()
		if not isRunning then
			pcall(function() RunService:UnbindFromRenderStep(CHASE_MOVE_STEP) end)
			return
		end
		if soloGuard.paused then
			chaseDriveTarget = nil
			chaseDriveUntil = 0
			return
		end
		if not chaseDriveTarget or os.clock() > chaseDriveUntil then
			chaseDriveTarget = nil
			return
		end
		local ch = localPlayer.Character
		local hum = ch and ch:FindFirstChildOfClass("Humanoid")
		local hrp = ch and ch:FindFirstChild("HumanoidRootPart")
		if not hum or hum.Health <= 0 or not hrp or hrp.Anchored then
			return
		end
		local flat = Vector3.new(chaseDriveTarget.X - hrp.Position.X, 0, chaseDriveTarget.Z - hrp.Position.Z)
		if flat.Magnitude > 0.6 then
			hum:Move(flat.Unit, false)
		else
			chaseDriveTarget = nil
			hum:Move(Vector3.zero, false)
		end
	end)
end

local function stopAutoFarmMovement()
	setChaseDriveTarget(nil)
	setGameSprinting(false)
	local char = localPlayer.Character
	local myHum = char and char:FindFirstChildOfClass("Humanoid")
	local myRoot = char and char:FindFirstChild("HumanoidRootPart")
	if myHum and myHum.Parent and myRoot and myRoot.Parent then
		myHum:Move(Vector3.zero, false)
		myHum:MoveTo(myRoot.Position)
	end
	if not anyAutoFarmActive() then
		restoreShiftLockAfterFarm()
	end
end

-- หลบต้นไม้/ก้อนหินด้านหน้าอัตโนมัติ (เมื่อไม่ได้เปิดเดินทะลุ เพื่อไม่ให้ชนค้างและไม่โดนเซิร์ฟเวอร์ดึงกลับ)
local function steerAroundObstacle(char, myRoot, flatTo)
	if shouldPassObstacles() or flatTo.Magnitude < 2.5 then
		return flatTo
	end
	local dir = flatTo.Unit
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { char }
	params.RespectCanCollide = true

	local origin = myRoot.Position + Vector3.new(0, 0.3, 0)
	local fwdHit = workspace:Raycast(origin, dir * 5.5, params)
	if not fwdHit or math.abs(fwdHit.Normal.Y) >= 0.65 then
		return flatTo
	end

	-- ลองเช็กซ้าย-ขวา (45° และ 75°) แล้วเลือกด้านที่โล่งกว่า
	local bestDir = nil
	local bestClear = 0
	for _, angDeg in ipairs({ 45, -45, 75, -75 }) do
		local rad = math.rad(angDeg)
		local ca, sa = math.cos(rad), math.sin(rad)
		local cand = Vector3.new(dir.X * ca - dir.Z * sa, 0, dir.X * sa + dir.Z * ca).Unit
		local h = workspace:Raycast(origin, cand * 8.5, params)
		local clearDist = h and h.Distance or 9.0
		if clearDist > bestClear then
			bestClear = clearDist
			bestDir = cand
		end
	end
	if bestDir and bestClear >= 3.0 then
		return bestDir * math.min(flatTo.Magnitude, 10)
	end
	return flatTo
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

-- กระโดดข้ามขอบพื้นอย่างมั่นใจ (ไม่ติดค้าง JumpStateDisabled จากตอนฟัน/วิ่ง)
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

local stepChaseMovement
do
	local globalSprintBurstStart = nil
	local globalSprintRestUntil = 0
	local lastObservedPos = nil
	local lastObservedAt = 0

	-- อัปเดตการวิ่ง + กระโดดข้ามขอบพื้น + สลับจังหวะสปรินต์ร่วมกันทุก Auto Farm (กันโดนดึงกลับระยะไกล)
	stepChaseMovement = function(ctx, char, myHum, myRoot, targetPos, leadVel, stopDist)
		if soloGuard.paused then
			stopAutoFarmMovement()
			return (targetPos - myRoot.Position).Magnitude, 0, false
		end
		local now = os.clock()
		local myPos = myRoot.Position

		-- ตรวจจับถ้าโดนเซิร์ฟเวอร์ดึงกลับ (ตำแหน่งเด้ง > 16 studs ภายใน < 0.35 วิ) -> พักสปรินต์ทันที 3 วิ
		if lastObservedPos and (now - lastObservedAt) < 0.35 then
			local jumpDist = Vector3.new(myPos.X - lastObservedPos.X, 0, myPos.Z - lastObservedPos.Z).Magnitude
			if jumpDist > 16 then
				globalSprintBurstStart = nil
				globalSprintRestUntil = now + 3.0
				setGameSprinting(false)
			end
		end
		lastObservedPos = myPos
		lastObservedAt = now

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

		-- สั่งเดินผ่าน _ChaseMove ทุก 0.12 วินาที (ถ้าติดค้างนานให้เบี่ยงข้างเล็กน้อยเพื่อหลบขอบชัน)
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
			elseif not shouldPassObstacles() then
				local steered = steerAroundObstacle(char, myRoot, Vector3.new(dest.X - myPos.X, 0, dest.Z - myPos.Z))
				dest = Vector3.new(myPos.X + steered.X, dest.Y, myPos.Z + steered.Z)
			end
			setChaseDriveTarget(dest, 0.35)
		end

		-- กระโดดเฉพาะตอนติดขอบ/เนินจริง ๆ (ไม่กระโดดพร่ำเพรื่อบนพื้นเรียบจะได้ไม่ดูลอย ๆ)
		local needJump = (stepAhead and flatDist > 2.0 and horizSpeed < 14)
			or (heightDiff > 2.2 and flatDist < 8 and horizSpeed < 10)
			or ((ctx.stuckTime or 0) >= 0.65 and flatDist > 2.2)

		if needJump and (now - (ctx.lastJumpTime or 0) >= 1.1) then
			if triggerSafeJump(char, myHum) then
				ctx.lastJumpTime = now
			end
		end

		-- เปิด Sprint แบบแชร์ตัวจับเวลาร่วมกันทุกหมวดฟาร์ม (แก้บัคเปลี่ยนเป้าแล้วลืมพักสปรินต์)
		-- วิ่งสปรินต์ครั้งละ 4.0 วิ แล้วเดินพัก 2.2 วิ เพื่อไม่ให้ความเร็วเฉลี่ยเกินเกณฑ์จนโดนดึงกลับ
		local exhausted = (localPlayer:GetAttribute("SprintExhausted") == true)
		local isAttacking = (char:GetAttribute("Attacking") ~= nil)
		if exhausted then
			ctx.wasExhausted = true
			globalSprintBurstStart = nil
			setGameSprinting(false)
		elseif not isAttacking then
			if now < globalSprintRestUntil then
				setGameSprinting(false)
			elseif state.infiniteStamina then
				if not isScriptSprinting then
					globalSprintBurstStart = now
					setGameSprinting(true)
				else
					if not globalSprintBurstStart then
						globalSprintBurstStart = now
					elseif (now - globalSprintBurstStart) >= 4.0 then
						globalSprintBurstStart = nil
						globalSprintRestUntil = now + 2.2
						setGameSprinting(false)
					end
				end
			else
				globalSprintBurstStart = nil
				if not isScriptSprinting then
					ctx.wasExhausted = false
					setGameSprinting(true)
				elseif ctx.wasExhausted then
					ctx.wasExhausted = false
					isScriptSprinting = false
					setGameSprinting(true)
				end
			end
		end

		return dist, heightDiff, stepAhead
	end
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
	"Tiger",
}

local function getAnimalSpeciesName(animal)
	if isTigerAnimalModel(animal) then
		return "Tiger"
	end
	return animal:GetAttribute("Species") or animal.Name
end

local function getAvailableAnimalSpecies()
	local counts = {}
	for _, sp in ipairs(DEFAULT_ANIMAL_SPECIES) do
		counts[sp] = 0
	end

	local animalData = ReplicatedStorage:FindFirstChild("AnimalData")
	if animalData then
		for _, child in ipairs(animalData:GetChildren()) do
			if type(child.Name) == "string" and child.Name ~= "" and counts[child.Name] == nil then
				counts[child.Name] = 0
			end
		end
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

	-- เสือโคร่ง (สัตว์ใหม่) เกิดใน workspace.Beasts
	local beastsFolder = workspace:FindFirstChild("Beasts")
	if beastsFolder then
		for _, beast in ipairs(beastsFolder:GetChildren()) do
			if isTigerAnimalModel(beast) then
				local hum = beast:FindFirstChildOfClass("Humanoid")
				if hum and hum.Health > 0 then
					local sp = getAnimalSpeciesName(beast)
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

local isMeleeTool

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
			local okMod, loaded = capGuard.req(mod)
			if okMod and type(loaded) == "table" then
				gunConfigMod = loaded
			end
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
		["DuoGuns"] = {
			Shot = { Range = 170, FalloffStart = 80, FalloffMinFactor = 0.6 },
			FireCooldown = 0.16,
			MagSize = 32,
			AmmoAttr = "Ammo_Pistol",
			ReloadSpeed = 1,
			SeedMax = 1073741824,
		},
	}

	local function getGunRemotes()
		local systems = ReplicatedStorage:FindFirstChild("Systems")
		local combat = systems and systems:FindFirstChild("Combat")
		local remotes = combat and combat:FindFirstChild("Remotes")
		if not remotes then
			return nil, nil, nil
		end
		return remotes:FindFirstChild("GunFire"), remotes:FindFirstChild("GunReload"), remotes:FindFirstChild("DuoGunsShot")
	end

	function gunCombat.getConfig(toolName)
		if type(toolName) ~= "string" then
			return nil
		end
		if gunConfigMod and type(gunConfigMod.For) == "function" then
			local ok, cfg = capGuard.call(gunConfigMod.For, toolName)
			if ok and type(cfg) == "table" then
				return cfg
			end
		end
		return FALLBACK_GUN_CONFIGS[toolName]
	end

	function gunCombat.isDuoGun(tool)
		if not tool or not tool:IsA("Tool") then
			return false
		end
		return tool:FindFirstChild("DuoGunsClient") ~= nil
	end

	function gunCombat.isGun(tool)
		if not tool or not tool:IsA("Tool") then
			return false
		end
		if UTILITY_TOOL_NAMES[tool.Name] then
			return false
		end
		if isMeleeTool and isMeleeTool(tool) then
			return false
		end
		if tool:FindFirstChild("GunClient") ~= nil or tool:FindFirstChild("DuoGunsClient") ~= nil or tool:GetAttribute("Mag") ~= nil then
			return true
		end
		return false
	end

	function gunCombat.getAmmoStatus(tool)
		if not tool then
			return 0, 0
		end
		local isDuo = gunCombat.isDuoGun(tool)
		local cfg = gunCombat.getConfig(tool.Name) or (isDuo and FALLBACK_GUN_CONFIGS["DuoGuns"] or FALLBACK_GUN_CONFIGS["Rifle"])
		local mag = tonumber(tool:GetAttribute("Mag"))
		if mag == nil then
			mag = tonumber(cfg.MagSize) or (isDuo and 32 or 6)
		end
		local ammoAttr = isDuo and "Ammo_Pistol" or (cfg.AmmoAttr or "Ammo_Rifle")
		local reserve = tonumber(localPlayer:GetAttribute(ammoAttr)) or 0
		return mag, reserve, cfg
	end

	function gunCombat.hasAmmo(tool)
		local mag, reserve = gunCombat.getAmmoStatus(tool)
		return mag > 0 or reserve > 0
	end

	function gunCombat.isShotgun(tool)
		if not tool or not tool:IsA("Tool") then
			return false
		end
		if gunCombat.isDuoGun(tool) then
			return false
		end
		if tool.Name == "Double Barrel" then
			return true
		end
		local cfg = gunCombat.getConfig(tool.Name)
		local spread = (type(cfg) == "table" and type(cfg.Shot) == "table") and (tonumber(cfg.Shot.Spread) or 0) or 0
		return spread >= 3
	end

	local function findToolLocal(toolName)
		if type(toolName) ~= "string" or toolName == "" then
			return nil
		end
		for _, cont in ipairs({ localPlayer.Character, localPlayer:FindFirstChild("Backpack") }) do
			if cont then
				local t = cont:FindFirstChild(toolName)
				if t and t:IsA("Tool") then
					return t
				end
			end
		end
		return nil
	end

	function gunCombat.findOwnedRifle()
		local r = findToolLocal("Rifle")
		if r and gunCombat.isGun(r) and gunCombat.hasAmmo(r) then
			return r
		end
		return nil
	end

	function gunCombat.findOwnedDuoGun()
		-- ถ้าผู้ใช้เลือก DuoGun ไว้แล้วและมีกระสุน ใช้กระบอกที่เลือกก่อน
		if type(state.selectedGunWeapon) == "string" and state.selectedGunWeapon ~= "" then
			local sel = findToolLocal(state.selectedGunWeapon)
			if sel and gunCombat.isDuoGun(sel) and gunCombat.hasAmmo(sel) then
				return sel
			end
		end
		for _, name in ipairs({ "Tiger DuoGun", "TOP DuoGun", "CC DuoGun", "Black DuoGun", "DuoGuns", "DuoGunsRed", "DuoGunsWhite" }) do
			local t = findToolLocal(name)
			if t and gunCombat.isDuoGun(t) and gunCombat.hasAmmo(t) then
				return t
			end
		end
		for _, cont in ipairs({ localPlayer.Character, localPlayer:FindFirstChild("Backpack") }) do
			if cont then
				for _, c in ipairs(cont:GetChildren()) do
					if c:IsA("Tool") and gunCombat.isDuoGun(c) and gunCombat.hasAmmo(c) then
						return c
					end
				end
			end
		end
		return nil
	end

	function gunCombat.selectGunForCombat(preferredType, dist, isPreta, isFlying)
		local d = tonumber(dist) or 0
		-- ผีเปรตบังคับใช้ปืนไรเฟิลอย่างเดียว
		if isPreta or preferredType == "Rifle" then
			return gunCombat.findOwnedRifle()
		end

		local chosen = nil
		if preferredType == "DuoGun" or preferredType == "Pistol" then
			chosen = gunCombat.findOwnedDuoGun()
		else
			local selTool = findToolLocal(state.selectedGunWeapon)
			if selTool and gunCombat.isGun(selTool) and gunCombat.hasAmmo(selTool) then
				-- ห้ามใช้ลูกซองยิงตัวบิน
				if not (isFlying and gunCombat.isShotgun(selTool)) then
					chosen = selTool
				end
			end
			if not chosen then
				chosen = gunCombat.findOwnedDuoGun() or gunCombat.findOwnedRifle()
			end
		end

		-- กฎสลับปืนตามระยะ: ถ้าเป้าหมายอยู่ไกลเกินระยะหวังผลของปืนที่เลือก -> สลับไปใช้ปืนไรเฟิลยิงแทนอัตโนมัติ
		if chosen then
			local _, _, cfg = gunCombat.getAmmoStatus(chosen)
			local effRange = gunCombat.getShootRange(chosen, cfg, false, isFlying)
			if d > effRange then
				local rifle = gunCombat.findOwnedRifle()
				if rifle then
					return rifle
				end
			end
			return chosen
		end

		return gunCombat.findOwnedRifle()
	end

	function gunCombat.tryDash(ctx, char, myHum, myRoot, moveDir, cooldown)
		if not mobileActions or type(mobileActions.Fire) ~= "function" then
			return false
		end
		local now = os.clock()
		local cd = tonumber(cooldown) or 1.8
		if (now - (ctx.lastDashTime or 0)) < cd then
			return false
		end
		ctx.lastDashTime = now
		if moveDir and moveDir.Magnitude > 0.1 and myRoot and myRoot.Parent then
			local flat = Vector3.new(moveDir.X, 0, moveDir.Z)
			if flat.Magnitude > 0.1 then
				setChaseDriveTarget(myRoot.Position + flat.Unit * 14, 0.35)
			end
		end
		pcall(function()
			capGuard.call(mobileActions.Fire, "Dash", "Begin")
		end)
		return true
	end

	function gunCombat.getShootRange(tool, cfg, isPreta, isOverheadFlying)
		local isDuo = gunCombat.isDuoGun(tool)
		if isDuo then
			local reachMult = 1
			if gunConfigMod and type(gunConfigMod.ReachOf) == "function" then
				local okR, rInfo = capGuard.call(gunConfigMod.ReachOf, tool and tool.Name)
				if okR and type(rInfo) == "table" and tonumber(rInfo.Range) then
					reachMult = tonumber(rInfo.Range)
				end
			elseif tool and (tool.Name == "TOP DuoGun" or tool.Name == "CC DuoGun" or tool.Name == "Tiger DuoGun") then
				reachMult = 1.5
			end
			local rawDuoRange = 170 * reachMult
			return math.floor(rawDuoRange * 0.88), rawDuoRange
		end

		local shotCfg = (type(cfg) == "table" and type(cfg.Shot) == "table") and cfg.Shot or {}
		local rawRange = tonumber(shotCfg.Range) or 80
		local spread = tonumber(shotCfg.Spread) or 0
		local falloffStart = tonumber(shotCfg.FalloffStart) or 25

		-- ไรเฟิล (ระยะ 800, ไม่มี spread) ใช้ระยะเต็ม 800
		if rawRange >= 400 and spread <= 1 then
			return rawRange, rawRange
		end

		-- ปืนลูกซอง (Double Barrel: Range=80, FalloffStart=25, Spread=6) เข้าใกล้ให้ลูกปรายโดนเต็มๆ (<= 34 studs)
		local hardCap = math.max(18, math.floor(rawRange * 0.88))
		if spread >= 3 then
			return math.min(hardCap, math.max(28, math.floor(falloffStart * 1.35))), rawRange
		end
		return hardCap, rawRange
	end

	function gunCombat.findContainingObstacle(char, myRoot)
		local containers = getObstacleContainers()
		if #containers == 0 then
			return nil
		end
		local params = OverlapParams.new()
		params.FilterType = Enum.RaycastFilterType.Include
		params.FilterDescendantsInstances = containers
		params.RespectCanCollide = false

		local headPart = char:FindFirstChild("Head")
		local checkPos = headPart and ((myRoot.Position + headPart.Position) * 0.5) or myRoot.Position
		local hits = workspace:GetPartBoundsInBox(CFrame.new(checkPos), Vector3.new(2.8, 4.2, 2.8), params)
		for _, part in ipairs(hits) do
			if part:IsA("BasePart") and part.Transparency < 0.5 and part.CanQuery ~= false then
				local lowerName = string.lower(part.Name)
				if not (string.find(lowerName, "leaf")
					or string.find(lowerName, "leaves")
					or string.find(lowerName, "foliage")
					or string.find(lowerName, "grass")
					or string.find(lowerName, "bush")
					or string.find(lowerName, "canopy"))
				then
					local rel = part.CFrame:PointToObjectSpace(checkPos)
					local half = part.Size * 0.5 + Vector3.new(1.0, 1.4, 1.0)
					if math.abs(rel.X) <= half.X and math.abs(rel.Y) <= half.Y and math.abs(rel.Z) <= half.Z then
						return part
					end
				end
			end
		end
		return nil
	end

	function gunCombat.hasClearLOS(char, originPos, targetModel, targetPos, canPierce)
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
		for _ = 1, 6 do
			params.FilterDescendantsInstances = ignore
			local hit = workspace:Raycast(curOrigin, unitDir * remain, params)
			if not hit or not hit.Instance then
				return true
			end
			local inst = hit.Instance
			if inst:IsDescendantOf(targetModel) then
				return true
			end
			-- ถ้าปืนทะลุเป้าหมายได้ (เช่น Rifle) ให้ข้ามสิ่งมีชีวิตตัวอื่นที่ขวางทาง
			if canPierce then
				local hitModel = inst:FindFirstAncestorOfClass("Model")
				if hitModel and hitModel:FindFirstChildOfClass("Humanoid") then
					table.insert(ignore, hitModel)
					curOrigin = hit.Position + unitDir * 0.25
					remain = (targetPos - curOrigin).Magnitude
					if remain <= 0.5 then
						return true
					end
					continue
				end
			end
			-- ข้ามใบไม้/พุ่มไม้โปร่งแสงที่ไม่บังกระสุน
			local lowerName = string.lower(inst.Name)
			if inst.Transparency >= 0.5
				or inst.CanQuery == false
				or string.find(lowerName, "leaf")
				or string.find(lowerName, "leaves")
				or string.find(lowerName, "foliage")
				or string.find(lowerName, "grass")
				or string.find(lowerName, "bush")
				or string.find(lowerName, "canopy")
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

	local function isGunReloading()
		local endsAt = tonumber(localPlayer:GetAttribute("GunReloadEndsAt"))
		if not endsAt or endsAt <= 0 then
			return false
		end
		local nowRef = (endsAt > 1e8) and workspace:GetServerTimeNow() or os.clock()
		return endsAt > nowRef
	end

	function gunCombat.getSamingPhase(model)
		if not model or not model.Name then
			return 0
		end
		local ln = string.lower(model.Name)
		if string.find(ln, "saming", 1, true) or string.find(ln, "sueasaming", 1, true) then
			return tonumber(model:GetAttribute("Phase")) or 1
		end
		return 0
	end

	function gunCombat.stepGunCombat(ctx, char, myHum, myRoot, tool, targetModel, targetRoot, isMonster, labelName, targetHum)
		if soloGuard.paused then
			stopAutoFarmMovement()
			return "paused", 0, false, nil
		end
		local now = os.clock()
		local isDuo = gunCombat.isDuoGun(tool)
		local isShot = gunCombat.isShotgun(tool)
		local mag, reserve, cfg = gunCombat.getAmmoStatus(tool)
		local gunFire, gunReload, duoGunsShot = getGunRemotes()

		-- ตรวจจับการยิงไม่โดน (Miss Detection) ใช้ร่วมกันทุกโหมด: ถ้ายิงเป้าหมายตัวเดิมไม่เข้า -> สลับเล็ง -> เปลี่ยนเป้าหมายทันที
		local tHum = targetHum or (targetModel and targetModel:FindFirstChildOfClass("Humanoid"))
		if tHum and tHum.Parent then
			if ctx._missTarget ~= targetModel then
				ctx._missTarget = targetModel
				ctx._missLastHp = tHum.Health
				ctx._missPendingAt = nil
				ctx._missPendingHp = nil
				ctx._missCount = 0
			elseif tHum.Health < (ctx._missLastHp or tHum.Health) then
				ctx._missLastHp = tHum.Health
				ctx._missPendingAt = nil
				ctx._missPendingHp = nil
				ctx._missCount = 0
			elseif ctx._missPendingAt ~= nil then
				local checkDelay = isDuo and 0.42 or 0.38
				if (now - ctx._missPendingAt) >= checkDelay then
					local noDmg = (tHum.Health >= (ctx._missPendingHp or ctx._missLastHp or tHum.Health))
					ctx._missPendingAt = nil
					ctx._missPendingHp = nil
					if noDmg then
						ctx._missCount = (ctx._missCount or 0) + 1
						local flipAt = isDuo and 2 or 1
						local skipAt = isDuo and 4 or 2
						if ctx._missCount == flipAt then
							ctx.preferAimPart = (ctx.preferAimPart == "head") and "body" or "head"
						elseif ctx._missCount >= skipAt then
							ctx._missCount = 0
							ctx._missTarget = nil
							ctx.preferAimPart = "body"
							return "missed_skip", (targetRoot.Position - myRoot.Position).Magnitude, false, nil
						end
					end
				end
			end
		end

		local myPos = myRoot.Position
		local tPos = targetRoot.Position
		local toTarget = tPos - myPos
		local flatTo = Vector3.new(toTarget.X, 0, toTarget.Z)
		local dist = toTarget.Magnitude
		local shotCfg = type(cfg.Shot) == "table" and cfg.Shot or {}
		local falloffStart = tonumber(shotCfg.FalloffStart) or 25
		local isPreta = (targetModel ~= nil and string.find(string.lower(targetModel.Name), "preta", 1, true) ~= nil)
		local isOverheadFlying = isMonster and (tPos.Y - myPos.Y >= 10)
		local maxShootRange, maxRange = gunCombat.getShootRange(tool, cfg, isPreta, isOverheadFlying)
		local kiteMin = isPreta and 58 or (isOverheadFlying and 10 or (isMonster and math.min(28, math.max(12, falloffStart * 0.8)) or 14))
		local reloadSafeDist = isPreta and 62 or (isOverheadFlying and 12 or 28)

		local reloadingAttr = isGunReloading()
		if mag <= 0 or reloadingAttr then
			if mag <= 0 and reserve <= 0 and not reloadingAttr then
				return "out_of_ammo", dist
			end
			if mag <= 0 and reserve > 0 and gunReload and not reloadingAttr and (now - (ctx.lastReloadTime or 0) >= 1.85) then
				ctx.lastReloadTime = now
				if isDuo then
					pcall(function()
						gunReload:FireServer(tool, 1)
					end)
				else
					local perkMult = math.clamp(tonumber(localPlayer:GetAttribute("PerkReloadMultiplier")) or 1, 1, 2)
					local reloadSpeed = (tonumber(cfg.ReloadSpeed) or 1) * perkMult
					pcall(function()
						gunReload:FireServer(tool, reloadSpeed)
					end)
				end
			end
			-- ระหว่างรีโหลดกับมอนสเตอร์/ผีเปรต: ถอยรักษาระยะปลอดภัยอย่ายืนนิ่งให้โดนตี
			if isMonster and flatTo.Magnitude > 0.1 then
				if dist < reloadSafeDist then
					local awayDir = -flatTo.Unit
					local sideDir = Vector3.new(-flatTo.Z, 0, flatTo.X).Unit
					local strafeSign = ((math.floor(now / 1.5) % 2) == 0) and 1 or -1
					local kitePos = myPos + awayDir * math.max(12, (reloadSafeDist + 6) - dist) + sideDir * (5 * strafeSign)
					stepChaseMovement(ctx, char, myHum, myRoot, kitePos, nil, 2)
				else
					setGameSprinting(false)
					if myHum.Parent and myRoot.Parent then
						myHum:MoveTo(myRoot.Position)
					end
				end
			end
			if setPranStatus then
				setPranStatus(string.format("%s: Reloading (%d left)...", tool.Name, reserve), Color3.fromRGB(245, 205, 110))
			end
			return "reloading", dist
		end

		-- กฎสำหรับฟาร์มสัตว์: ถ้าตัวละครกำลังอยู่ในต้นไม้หรือหิน ให้เดินออกมาก่อนยิง
		if not isMonster and dist <= maxShootRange then
			local insideObs = gunCombat.findContainingObstacle(char, myRoot)
			if insideObs then
				local away = Vector3.new(myPos.X - insideObs.Position.X, 0, myPos.Z - insideObs.Position.Z)
				local exitDir
				if flatTo.Magnitude > 0.5 then
					local fwd = flatTo.Unit
					local side = Vector3.new(-fwd.Z, 0, fwd.X)
					if away.Magnitude > 0.4 and away.Unit:Dot(fwd) > 0.25 then
						-- อยู่ฝั่งหน้าต้นไม้/หินแล้ว -> เดินออกตรงๆ ไปทางสัตว์เลย
						exitDir = away.Unit
					else
						-- อยู่กลางหรือฝั่งหลัง -> เดินเบี่ยงออกด้านข้าง + เดินหน้า จะได้ไม่ถอยเด้งเข้าต้นไม้เดิมซ้ำ
						local sideSign = (away:Dot(side) >= 0) and 1 or -1
						exitDir = (side * (0.85 * sideSign) + fwd * 0.55).Unit
					end
				else
					exitDir = (away.Magnitude > 0.4) and away.Unit or myRoot.CFrame.LookVector
				end
				local obsRadius = math.max(insideObs.Size.X, insideObs.Size.Z) * 0.5
				local exitPos = Vector3.new(insideObs.Position.X, myPos.Y, insideObs.Position.Z) + exitDir * (obsRadius + 4.5)
				stepChaseMovement(ctx, char, myHum, myRoot, exitPos, nil, 1.5)
				if setPranStatus then
					setPranStatus(string.format("%s: Exiting Tree/Rock...", labelName), Color3.fromRGB(245, 205, 110))
				end
				return "exiting_obstacle", dist, false, (ctx.preferAimPart or "body")
			end
		end

		local headPart = char:FindFirstChild("Head")
		local aimOrigin = (headPart or myRoot).Position
		local canPierce = (shotCfg.Pierce == true)
		local bodyTarget = targetRoot.Position
		local targetHead = targetModel:FindFirstChild("Head")
		local headTarget = (targetHead and targetHead:IsA("BasePart"))
			and targetHead.Position
			or (targetRoot.Position + Vector3.new(0, 1.1, 0))

		local aimTarget = bodyTarget
		local aimPartUsed = "body"
		local clearLOS = false
		if ctx.preferAimPart == "head" then
			aimTarget = headTarget
			aimPartUsed = "head"
			clearLOS = gunCombat.hasClearLOS(char, aimOrigin, targetModel, headTarget, canPierce)
		else
			clearLOS = gunCombat.hasClearLOS(char, aimOrigin, targetModel, bodyTarget, canPierce)
			if not clearLOS then
				-- ลองเล็งส่วนหัว/ช่วงบนของเป้าหมาย เผื่อเนินดินหรือหญ้าเตี้ยๆ บังช่วงตัว
				if gunCombat.hasClearLOS(char, aimOrigin, targetModel, headTarget, canPierce) then
					aimTarget = headTarget
					aimPartUsed = "head"
					clearLOS = true
				end
			end
		end
		local isStandingStill = false
		local losTag = (aimPartUsed == "head" and clearLOS) and " [Head]" or ""

		if dist > maxShootRange then
			local approachStop = isPreta and math.max(60, maxShootRange * 0.88)
				or (isShot and math.min(24, math.max(12, maxShootRange * 0.72)))
				or math.max(12, maxShootRange * 0.78)
			stepChaseMovement(ctx, char, myHum, myRoot, tPos, nil, approachStop)
			losTag = " [Approach]"
		elseif isMonster and dist < kiteMin and flatTo.Magnitude > 1.0 then
			-- ถอยรักษาระยะปลอดภัย (ผีเปรตถอยไกลถึง ~65 studs ก่อนยิง)
			local awayDir = -flatTo.Unit
			local sideDir = Vector3.new(-flatTo.Z, 0, flatTo.X).Unit
			local strafeSign = ((math.floor(now / 2.4) % 2) == 0) and 1 or -1
			local retreatStep = isPreta and math.max(18, 65 - dist) or 14
			local kitePos = myPos + awayDir * retreatStep + sideDir * (6 * strafeSign)
			stepChaseMovement(ctx, char, myHum, myRoot, kitePos, nil, 2)
			if isPreta and dist < 46 then
				losTag = " [Retreat]"
			end
		elseif not clearLOS then
			-- โดนต้นไม้/หิน/เนินบัง -> วิ่งเข้าหาเป้าหมายตรงๆ แทนการเดินสลับซ้ายขวาอยู่กับที่
			if not isMonster then
				if dist > 18 then
					stepChaseMovement(ctx, char, myHum, myRoot, tPos, nil, 8)
					losTag = " [Approach]"
				else
					-- อยู่ใกล้แล้วแต่ยังติดหิน/ขอบเนิน -> เบี่ยงด้านเดียวค้างไว้ 2.5 วิพร้อมเดินหน้า
					if not ctx.losStrafeSign or (now - (ctx.losStrafeAt or 0)) >= 2.5 then
						ctx.losStrafeAt = now
						ctx.losStrafeSign = (ctx.losStrafeSign == 1) and -1 or 1
					end
					if flatTo.Magnitude > 1.0 then
						local sideDir = Vector3.new(-flatTo.Z, 0, flatTo.X).Unit
						local sidestepPos = myPos + flatTo.Unit * 8 + sideDir * (6 * ctx.losStrafeSign)
						stepChaseMovement(ctx, char, myHum, myRoot, sidestepPos, nil, 2)
					else
						stepChaseMovement(ctx, char, myHum, myRoot, tPos, nil, 2)
					end
					losTag = " [Reposition]"
				end
			else
				if dist > 40 then
					stepChaseMovement(ctx, char, myHum, myRoot, tPos, nil, 28)
					losTag = " [Approach]"
				else
					if not ctx.losStrafeSign or (now - (ctx.losStrafeAt or 0)) >= 2.5 then
						ctx.losStrafeAt = now
						ctx.losStrafeSign = (ctx.losStrafeSign == 1) and -1 or 1
					end
					if flatTo.Magnitude > 1.0 then
						local sideDir = Vector3.new(-flatTo.Z, 0, flatTo.X).Unit
						local strafePos = myPos + sideDir * (9 * ctx.losStrafeSign) + flatTo.Unit * 5
						stepChaseMovement(ctx, char, myHum, myRoot, strafePos, nil, 2)
					else
						local strafePos = myPos + Vector3.new(8 * ctx.losStrafeSign, 0, 0)
						stepChaseMovement(ctx, char, myHum, myRoot, strafePos, nil, 2)
					end
					losTag = " [Strafe]"
				end
			end
		else
			isStandingStill = true
			setChaseDriveTarget(nil)
			setGameSprinting(false)
			if myHum.Parent and myRoot.Parent then
				myHum:Move(Vector3.zero, false)
				myHum:MoveTo(myRoot.Position)
			end
		end

		local cooldown = isDuo and 0.16 or (tonumber(cfg.FireCooldown) or 0.45)
		local activeFireRemote = isDuo and duoGunsShot or gunFire
		-- ผีเปรต: ถอยออกมาระยะปลอดภัย (>= 46 studs) ก่อนค่อยเริ่มยิง
		local safeToFire = (not isPreta) or (dist >= 46)
		local canFireNow = safeToFire and clearLOS and dist <= maxShootRange and activeFireRemote ~= nil and (now - (ctx.lastGunFireTime or 0) >= cooldown)
		-- หันหน้าเข้าเป้าหมายเฉพาะตอนยืนนิ่งหรือเฟรมที่ยิงจริง เพื่อไม่ให้ขวางการเดิน/Strafe ของ Humanoid:MoveTo
		if (isStandingStill or canFireNow) and flatTo.Magnitude > 0.2 then
			myRoot.CFrame = CFrame.lookAt(myPos, Vector3.new(tPos.X, myPos.Y, tPos.Z))
		end

		if canFireNow then
			ctx.lastGunFireTime = now
			if tHum and tHum.Parent and ctx._missPendingAt == nil then
				ctx._missPendingAt = now
				ctx._missPendingHp = tHum.Health
			end
			-- ดักหน้าเล็กน้อยสำหรับเป้าหมายที่กำลังเคลื่อนที่เพื่อให้ปืนทุกกระบอกยิงโดนแม่นขึ้น
			local leadAim = aimTarget
			local okV, tVel = pcall(function() return targetRoot.AssemblyLinearVelocity end)
			if okV and typeof(tVel) == "Vector3" then
				local flatV = Vector3.new(tVel.X, 0, tVel.Z)
				if flatV.Magnitude > 3 then
					local leadVec = flatV * 0.06
					if leadVec.Magnitude > 3.5 then
						leadVec = leadVec.Unit * 3.5
					end
					leadAim = aimTarget + leadVec
				end
			end
			if isDuo then
				ctx.duoGunSide = (ctx.duoGunSide == "Left") and "Right" or "Left"
				local side = ctx.duoGunSide
				pcall(function()
					duoGunsShot:FireServer(side, leadAim)
				end)
			else
				local aimVec = leadAim - aimOrigin
				local aimDir = (aimVec.Magnitude > 0.01) and aimVec.Unit or myRoot.CFrame.LookVector
				local seedMax = tonumber(cfg.SeedMax) or 1073741824
				local seed = math.random(1, seedMax)
				pcall(function()
					gunFire:FireServer(tool, aimDir, seed)
				end)
			end
		end

		if setPranStatus then
			setPranStatus(
				string.format("%s: %s (%dm | %d/%d)%s", tool.Name, labelName, math.floor(dist), mag, reserve, losTag),
				isMonster and Color3.fromRGB(255, 145, 120) or Color3.fromRGB(130, 225, 165)
			)
		end

		return "ok", dist, canFireNow, aimPartUsed, clearLOS
	end
end

-- ==========================================
-- ระบบ Auto Skill (Z / X / C ผ่าน MobileActions)
-- ==========================================
local skillHelper = {}
do
	local function isAttrReady(holder, attrName, useServerTime)
		if not holder or not holder.GetAttribute then
			return true
		end
		local readyAt = tonumber(holder:GetAttribute(attrName))
		if not readyAt or readyAt <= 0 then
			return true
		end
		local nowRef = (useServerTime or readyAt > 1e8) and workspace:GetServerTimeNow() or os.clock()
		return readyAt <= nowRef
	end

	local function checkSkillCooldownReady(char, tool, attrName, useServerTime)
		return isAttrReady(localPlayer, attrName, useServerTime)
			and isAttrReady(char, attrName, useServerTime)
			and isAttrReady(tool, attrName, useServerTime)
	end

	local function isDuoExtraSkillUnlocked(keyName, lockedField)
		if not swordConfigTable then
			return false
		end
		if swordConfigTable[lockedField] == true then
			if type(swordConfigTable.DuoAllowed) == "function" then
				local ok, allowed = capGuard.call(swordConfigTable.DuoAllowed, localPlayer, keyName)
				return ok and allowed == true
			end
			return false
		end
		return true
	end

	local function isSwordSkillZUnlocked(tool)
		if tool:GetAttribute("NoSkill") == true then
			return false
		end
		if swordConfigTable and type(swordConfigTable.SkillUnlocked) == "function" then
			local ok, res = capGuard.call(swordConfigTable.SkillUnlocked, tool)
			if ok then
				return res == true
			end
		end
		return false
	end

	function skillHelper.tryUseGunSkills(ctx, char, myRoot, tool, targetModel, targetRoot, dist, clearLOS, forceAllow)
		if (not state.autoSkill and not forceAllow) or not mobileActions or type(mobileActions.Fire) ~= "function" then
			return false
		end
		if not char or not myRoot or not myRoot.Parent or not tool or not tool:IsA("Tool") or not gunCombat.isDuoGun(tool) then
			return false
		end
		if not targetModel or not targetModel.Parent or not targetRoot or not targetRoot.Parent then
			return false
		end
		-- เช็คว่าไม่ได้กำลังร่ายสกิลค้างอยู่
		if char:GetAttribute("SkillCasting") == true or localPlayer:GetAttribute("DuoGunsCasting") == true then
			return false
		end
		-- เช็คระยะ + เส้นสายตา (LOS) + ล็อกทิศทางให้โดนเป้าหมายจริงก่อนกดสกิล
		if not clearLOS then
			return false
		end
		local _, _, cfg = gunCombat.getAmmoStatus(tool)
		local maxShootRange = gunCombat.getShootRange(tool, cfg, false, false)
		local skillMaxRange = math.min(maxShootRange, (tool.Name == "Tiger DuoGun" or tool.Name == "TOP DuoGun" or tool.Name == "CC DuoGun") and 150 or 110)
		local curDist = tonumber(dist) or (targetRoot.Position - myRoot.Position).Magnitude
		if curDist > skillMaxRange then
			return false
		end

		local now = os.clock()
		if now - (ctx.lastGunSkillTime or 0) < 0.45 then
			return false
		end
		ctx.gunSkillLocalCD = ctx.gunSkillLocalCD or {}

		-- หันหน้าล็อกเข้าหาเป้าหมายก่อนยิงสกิล และตรวจมุมล็อก (Dot >= 0.90)
		local myPos = myRoot.Position
		local tPos = targetRoot.Position
		local flatTo = Vector3.new(tPos.X - myPos.X, 0, tPos.Z - myPos.Z)
		if flatTo.Magnitude > 0.25 then
			myRoot.CFrame = CFrame.lookAt(myPos, Vector3.new(tPos.X, myPos.Y, tPos.Z))
			local lookFlat = Vector3.new(myRoot.CFrame.LookVector.X, 0, myRoot.CFrame.LookVector.Z)
			if lookFlat.Magnitude > 0.1 and lookFlat.Unit:Dot(flatTo.Unit) < 0.90 then
				return false
			end
		end

		local isTiger = (tool.Name == "Tiger DuoGun")
		local canZ = (not isTiger) or (localPlayer:GetAttribute("TigerSkillZ") == true)
		local canX = (not isTiger) or (localPlayer:GetAttribute("TigerSkillX") == true)

		local fired = nil
		if canZ
			and now >= (ctx.gunSkillLocalCD.Z or 0)
			and checkSkillCooldownReady(char, tool, "DuoGunsSkillReadyAt", false)
		then
			capGuard.call(mobileActions.Fire, "Skill", "Begin")
			fired = "Z"
		elseif canX
			and now >= (ctx.gunSkillLocalCD.X or 0)
			and checkSkillCooldownReady(char, tool, "DuoGunsSkillXReadyAt", false)
		then
			capGuard.call(mobileActions.Fire, "SkillX", "Begin")
			fired = "X"
		end

		if fired then
			ctx.lastGunSkillTime = now
			ctx.gunSkillLocalCD[fired] = now + 1.5
			return true
		end
		return false
	end

	function skillHelper.tryUseSkills(ctx, char, tool, forceAllow)
		if (not state.autoSkill and not forceAllow) or not mobileActions or type(mobileActions.Fire) ~= "function" then
			return
		end
		if not char or not tool or not tool:IsA("Tool") or gunCombat.isGun(tool) then
			return
		end
		-- ถ้ากำลังร่ายสกิลอยู่ อย่ารันคำสั่งซ้ำทิ้ง
		if char:GetAttribute("SkillCasting") == true then
			return
		end

		local now = os.clock()
		if now - (ctx.lastSkillTime or 0) < 0.45 then
			return
		end
		ctx.skillLocalCD = ctx.skillLocalCD or {}

		local toolName = tool.Name
		local isDuo = (toolName == "DuoSwords" or toolName == "DuoSwordsOld" or tool:GetAttribute("DuoSwords") == true)
		local hasAkom = (tool:GetAttribute("AkomSkill") == true)

		local firedKey = nil
		if isDuo then
			-- DuoSwords: เช็กปลดล็อกและคูลดาวน์ทีละสกิล (Z / X / C) ก่อนยิงจริง
			if now >= (ctx.skillLocalCD.Z or 0)
				and isSwordSkillZUnlocked(tool)
				and checkSkillCooldownReady(char, tool, "DuoSwordSkillReadyAt", false)
			then
				capGuard.call(mobileActions.Fire, "Skill", "Begin")
				firedKey = "Z"
			elseif now >= (ctx.skillLocalCD.X or 0)
				and (swordConfigTable and swordConfigTable.DuoSpin ~= nil)
				and isDuoExtraSkillUnlocked("X", "DuoSpinLocked")
				and checkSkillCooldownReady(char, tool, "DuoSpinReadyAt", false)
			then
				capGuard.call(mobileActions.Fire, "SkillX", "Toggle")
				firedKey = "X"
			elseif now >= (ctx.skillLocalCD.C or 0)
				and (swordConfigTable and swordConfigTable.DuoV ~= nil)
				and isDuoExtraSkillUnlocked("C", "DuoVLocked")
				and checkSkillCooldownReady(char, tool, "DuoVReadyAt", false)
			then
				capGuard.call(mobileActions.Fire, "SkillC", "Begin")
				firedKey = "C"
			end
		elseif hasAkom then
			-- อาคม (มีเฉพาะ Z และ X): ใช้เวลาเซิร์ฟเวอร์ (GetServerTimeNow) และไม่กด X ซ้ำตอนเกราะยังไม่หมด
			local barrierUntil = tonumber(char:GetAttribute("AkomBarrierUntil")) or 0
			local barrierActive = (barrierUntil > 0 and workspace:GetServerTimeNow() < barrierUntil)
			if now >= (ctx.skillLocalCD.Z or 0)
				and checkSkillCooldownReady(char, tool, "AkomSkillReadyAt", true)
			then
				capGuard.call(mobileActions.Fire, "Skill", "Begin")
				firedKey = "Z"
			elseif now >= (ctx.skillLocalCD.X or 0)
				and not barrierActive
				and checkSkillCooldownReady(char, tool, "AkomSkill2ReadyAt", true)
			then
				capGuard.call(mobileActions.Fire, "SkillX", "Toggle")
				firedKey = "X"
			end
		else
			-- มีด/ดาบทั่วไป (มีเฉพาะสกิล Z ถ้าปลดล็อกแล้วเท่านั้น ไม่รัน X/C ทิ้ง)
			if now >= (ctx.skillLocalCD.Z or 0)
				and isSwordSkillZUnlocked(tool)
				and checkSkillCooldownReady(char, tool, "SwordSkillReadyAt", false)
			then
				capGuard.call(mobileActions.Fire, "Skill", "Begin")
				firedKey = "Z"
			end
		end

		if firedKey then
			ctx.lastSkillTime = now
			ctx.skillLocalCD[firedKey] = now + 1.5
		end
	end
end

isMeleeTool = function(tool)
	if not tool or not tool:IsA("Tool") then
		return false
	end
	if UTILITY_TOOL_NAMES[tool.Name] then
		return false
	end
	if tool:GetAttribute("NoAttack") == true or tool:GetAttribute("Mag") ~= nil or tool:FindFirstChild("GunClient") ~= nil or tool:FindFirstChild("DuoGunsClient") ~= nil then
		return false
	end
	if swordToolsMap[tool.Name] or tool:FindFirstChild("SwordClient") ~= nil then
		return true
	end
	return false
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

local function getOwnedGuns()
	local names = {}
	local seen = {}

	local function scan(container)
		if not container then return end
		for _, child in ipairs(container:GetChildren()) do
			if gunCombat.isGun(child) and not seen[child.Name] then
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

local weaponUIHooks = {
	refreshMelee = nil,
	refreshGun = nil,
}

local function ensureSelectedMeleeWeapon()
	local owned = getOwnedMeleeWeapons()
	if #owned == 0 then
		state.selectedMeleeWeapon = nil
		if weaponUIHooks.refreshMelee then weaponUIHooks.refreshMelee() end
		return nil
	end

	if state.selectedMeleeWeapon then
		for _, n in ipairs(owned) do
			if n == state.selectedMeleeWeapon then
				if weaponUIHooks.refreshMelee then weaponUIHooks.refreshMelee() end
				return state.selectedMeleeWeapon
			end
		end
	end

	state.selectedMeleeWeapon = owned[1]
	if weaponUIHooks.refreshMelee then weaponUIHooks.refreshMelee() end
	return state.selectedMeleeWeapon
end

local function ensureSelectedGunWeapon()
	local owned = getOwnedGuns()
	if #owned == 0 then
		state.selectedGunWeapon = nil
		if weaponUIHooks.refreshGun then weaponUIHooks.refreshGun() end
		return nil
	end

	if state.selectedGunWeapon then
		for _, n in ipairs(owned) do
			if n == state.selectedGunWeapon then
				if weaponUIHooks.refreshGun then weaponUIHooks.refreshGun() end
				return state.selectedGunWeapon
			end
		end
	end

	state.selectedGunWeapon = owned[1]
	if weaponUIHooks.refreshGun then weaponUIHooks.refreshGun() end
	return state.selectedGunWeapon
end

local function equipToolAndWait(humanoid, tool, activeFlagFn)
	if not humanoid or not tool then
		return nil
	end
	if tool.Parent ~= localPlayer.Character then
		pcall(function()
			humanoid:EquipTool(tool)
		end)
		local waited = 0
		while isRunning and activeFlagFn() and tool.Parent ~= localPlayer.Character and waited < 0.55 do
			task.wait(0.05)
			waited += 0.05
		end
	end
	if tool.Parent == localPlayer.Character then
		return tool
	end
	return nil
end

local function equipSelectedMeleeWeapon(humanoid, activeFlagFn)
	local weaponName = ensureSelectedMeleeWeapon()
	if not weaponName then
		return nil
	end
	local tool = findToolByName(weaponName, true)
	if not tool or not isMeleeTool(tool) then
		return nil
	end
	return equipToolAndWait(humanoid, tool, activeFlagFn)
end

local function equipSelectedGunWeapon(humanoid, activeFlagFn)
	local weaponName = ensureSelectedGunWeapon()
	if not weaponName then
		return nil
	end
	local tool = findToolByName(weaponName, false)
	if not tool or not gunCombat.isGun(tool) then
		return nil
	end
	return equipToolAndWait(humanoid, tool, activeFlagFn)
end

-- จำแนกเป้าหมายภาคพื้น (Ground -> Melee) vs เป้าหมายบิน (Flying -> Gun)
local function isFlyingTarget(model, root, hum)
	if not model then
		return false
	end
	local lowerName = string.lower(model.Name)
	if string.find(lowerName, "kahuk", 1, true) ~= nil
		or string.find(lowerName, "krasue", 1, true) ~= nil
	then
		return true
	end
	if model:GetAttribute("FlapAnchor") ~= nil
		or model:GetAttribute("FlapPeriod") ~= nil
		or (hum and (hum:GetAttribute("FlapAnchor") ~= nil or hum:GetAttribute("FlapPeriod") ~= nil))
		or (root and (root:GetAttribute("FlapAnchor") ~= nil or root:GetAttribute("FlapPeriod") ~= nil))
	then
		return true
	end
	local anim = model:GetAttribute("Anim")
		or (hum and hum:GetAttribute("Anim"))
		or (root and root:GetAttribute("Anim"))
	if type(anim) == "string" and string.find(string.lower(anim), "fly", 1, true) ~= nil then
		return true
	end
	if root then
		local groundRef = tonumber(model:GetAttribute("GroundRef"))
			or (hum and tonumber(hum:GetAttribute("GroundRef")))
			or (root and tonumber(root:GetAttribute("GroundRef")))
		if groundRef and (root.Position.Y - groundRef) > 6 then
			return true
		end
	end
	return false
end

-- เลือกและถืออาวุธอัตโนมัติตามประเภทเป้าหมาย: Flying -> Gun (fallback Melee), Ground -> Melee (fallback Gun)
-- หากระบุ forcedMode ("Melee" หรือ "Gun") จะบังคับใช้โหมดนั้นก่อน
local function equipWeaponForTarget(humanoid, targetModel, targetRoot, targetHum, activeFlagFn, forcedMode, preferredGunType)
	local flying = isFlyingTarget(targetModel, targetRoot, targetHum)
	local isPreta = (targetModel ~= nil and string.find(string.lower(targetModel.Name), "preta", 1, true) ~= nil)
	local wantGun = (forcedMode == "Gun") or isPreta or ((forcedMode ~= "Melee") and flying)
	local myRoot = localPlayer.Character and localPlayer.Character:FindFirstChild("HumanoidRootPart")
	local distToTarget = (myRoot and targetRoot and targetRoot.Parent) and (targetRoot.Position - myRoot.Position).Magnitude or 0
	if wantGun then
		local gunTool = gunCombat.selectGunForCombat(preferredGunType or "Selected", distToTarget, isPreta, flying)
		if gunTool and gunCombat.isGun(gunTool) and gunCombat.hasAmmo(gunTool) then
			local eqGun = equipToolAndWait(humanoid, gunTool, activeFlagFn)
			if eqGun then
				return eqGun, "gun", flying
			end
		end
		-- ผีเปรตใช้ปืนไรเฟิลยิงอย่างเดียว ห้ามถือมีดวิ่งเข้าไปบวก
		if isPreta then
			return nil, "no_gun", flying
		end
		-- Fallback: ไม่มีปืนหรือกระสุนหมด -> ลองถืออาวุธประชิด
		local meleeTool = equipSelectedMeleeWeapon(humanoid, activeFlagFn)
		if meleeTool then
			return meleeTool, "melee", flying
		end
		return nil, "out_of_ammo", flying
	else
		local meleeTool = equipSelectedMeleeWeapon(humanoid, activeFlagFn)
		if meleeTool then
			return meleeTool, "melee", flying
		end
		-- Fallback: ไม่มีอาวุธประชิด -> ใช้ปืนแทน
		local gunTool = gunCombat.selectGunForCombat(preferredGunType or "Selected", distToTarget, isPreta, flying)
		if gunTool and gunCombat.isGun(gunTool) and gunCombat.hasAmmo(gunTool) then
			local eqGun = equipToolAndWait(humanoid, gunTool, activeFlagFn)
			if eqGun then
				return eqGun, "gun", flying
			end
		end
		return nil, "no_weapon", flying
	end
end

function gunCombat.needsWeaponSwitch(tool)
	if not tool then
		return true
	end
	if gunCombat.isGun(tool) then
		local wantedGun = state.selectedGunWeapon
		if type(wantedGun) == "string" and wantedGun ~= "" and tool.Name ~= wantedGun then
			local targetTool = findToolByName(wantedGun, false)
			if targetTool and gunCombat.isGun(targetTool) and gunCombat.hasAmmo(targetTool) then
				return true
			end
		end
	else
		local wantedMelee = state.selectedMeleeWeapon
		if type(wantedMelee) == "string" and wantedMelee ~= "" and tool.Name ~= wantedMelee then
			local targetTool = findToolByName(wantedMelee, false)
			if targetTool and isMeleeTool and isMeleeTool(targetTool) then
				return true
			end
		end
	end
	return false
end

function gunCombat.needsModeSwitch(tool, mode, isPreta)
	if not tool then return true end
	if mode == "Gun" and not gunCombat.isGun(tool) then
		local gn = ensureSelectedGunWeapon()
		local gt = gn and findToolByName(gn, false) or nil
		return gt ~= nil and gunCombat.isGun(gt) and gunCombat.hasAmmo(gt)
	elseif mode == "Melee" and not isPreta and gunCombat.isGun(tool) then
		local mn = ensureSelectedMeleeWeapon()
		local mt = mn and findToolByName(mn, true) or nil
		return mt ~= nil
	end
	return false
end

local function getModelRoot(model)
	return model:FindFirstChild("HumanoidRootPart")
		or model.PrimaryPart
		or model:FindFirstChild("RootPart")
		or model:FindFirstChildWhichIsA("BasePart", true)
end

-- นับจำนวนมอนสเตอร์/กองโจรเดินพื้นรอบตัวในระยะที่กำหนด (ใช้เช็กเงื่อนไข > 2 ตัวก่อนกดสกิล)
function skillHelper.countNearbyGroundMonsters(myPos, radius)
	local rMax = tonumber(radius) or 22
	local count = 0
	forEachAliveMonster(function(model, hum)
		local root = getModelRoot(model)
		if root and not isFlyingTarget(model, root, hum) then
			if (root.Position - myPos).Magnitude <= rMax then
				count += 1
				if count > 2 then
					return false
				end
			end
		end
		return true
	end)
	if count <= 2 then
		local banditsFolder = workspace:FindFirstChild("Bandits")
		if banditsFolder then
			for _, desc in ipairs(banditsFolder:GetDescendants()) do
				if desc:IsA("Humanoid") and desc.Health > 0 then
					local bModel = desc.Parent
					if bModel and bModel:IsA("Model") then
						local bRoot = getModelRoot(bModel)
						if bRoot and (bRoot.Position - myPos).Magnitude <= rMax then
							count += 1
							if count > 2 then
								break
							end
						end
					end
				end
			end
		end
	end
	return count
end

-- ==========================================
-- หมวด Pran: Auto Farm Animals
-- ==========================================
local function getNearestAliveAnimal(myPos, skipUntilMap)
	local now = os.clock()
	local bestAnimal, bestHum, bestRoot = nil, nil, nil
	local bestDist = math.huge

	local function consider(animal)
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

	local animalsFolder = workspace:FindFirstChild("Animals")
	if animalsFolder then
		for _, animal in ipairs(animalsFolder:GetChildren()) do
			consider(animal)
		end
	end

	local beastsFolder = workspace:FindFirstChild("Beasts")
	if beastsFolder then
		for _, beast in ipairs(beastsFolder:GetChildren()) do
			if isTigerAnimalModel(beast) then
				consider(beast)
			end
		end
	end

	return bestAnimal, bestHum, bestRoot
end

local function startAutoFarmAnimalsLoop()
	local skipUntilMap = {}

	task.spawn(function()
		while isRunning do
			if currentZone ~= "Pran" or not state.autoFarmAnimals or soloGuard.paused then
				farmBusy.animal = false
				task.wait(currentZone ~= "Pran" and 1 or 0.2)
				continue
			end

			local char = localPlayer.Character
			local myHum = char and char:FindFirstChildOfClass("Humanoid")
			local myRoot = char and char:FindFirstChild("HumanoidRootPart")

			if not myHum or myHum.Health <= 0 or not myRoot then
				farmBusy.animal = false
				setGameSprinting(false)
				task.wait(0.3)
				continue
			end

			if isCharacterPossessed() then
				farmBusy.animal = false
				setGameSprinting(false)
				task.wait(0.15)
				continue
			end

			if killAuraEngaged or bossFarmEngaged or farmBusy.monster or farmBusy.bandit or sleepSystem.isBusy or forestNpcSystem.isBusy then
				farmBusy.animal = false
				task.wait(0.08)
				continue
			end

			if autoEatEngaged then
				task.wait(0.1)
				continue
			end

			local animal, aHum, aRoot = getNearestAliveAnimal(myRoot.Position, skipUntilMap)
			if not animal then
				farmBusy.animal = false
				local otherFarm = state.autoFarmMonsters or state.autoFarmBosses or state.autoDigChests or state.autoChopWood or state.autoMineOre or sleepSystem.isBusy
				if not otherFarm then
					if setPranStatus then setPranStatus("Searching animals...", Color3.fromRGB(215, 210, 140)) end
					stopAutoFarmMovement()
				end
				table.clear(skipUntilMap)
				task.wait(0.4)
				continue
			end
			farmBusy.animal = true

			local tool, equipMode, prevFlying = equipWeaponForTarget(myHum, animal, aRoot, aHum, function() return state.autoFarmAnimals end, state.animalWeaponMode)
			if not tool then
				if setPranStatus then
					local msg = (equipMode == "out_of_ammo") and "Out of ammo! (No melee)"
						or (equipMode == "no_gun") and "Flying target: Need Gun!"
						or "No combat weapon found!"
					setPranStatus(msg, Color3.fromRGB(255, 140, 120))
				end
				stopAutoFarmMovement()
				task.wait(0.5)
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
			local lastNearestCheck = lastSampleTime
			local ctx = { preferAimPart = "body" }
			local bodyMissCount = 0
			local headMissCount = 0
			local pendingShotAt = nil
			local pendingShotHp = nil
			local pendingShotPart = nil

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

				if killAuraEngaged or bossFarmEngaged or farmBusy.monster or farmBusy.bandit or sleepSystem.isBusy or forestNpcSystem.isBusy then
					farmBusy.animal = false
					lastProgressTime = os.clock()
					task.wait(0.08)
					continue
				end
				farmBusy.animal = true

				if autoEatEngaged then
					lastProgressTime = os.clock()
					task.wait(0.1)
					continue
				end

				local curFlying = isFlyingTarget(animal, aRoot, aHum)
				local needModeCheck = (state.animalWeaponMode == "Gun" and not gunCombat.isGun(tool))
					or (state.animalWeaponMode == "Melee" and gunCombat.isGun(tool))
				if tool.Parent ~= char or curFlying ~= prevFlying or needModeCheck or gunCombat.needsWeaponSwitch(tool) then
					local nextTool, nextMode
					nextTool, nextMode, prevFlying = equipWeaponForTarget(myHum, animal, aRoot, aHum, function() return state.autoFarmAnimals end, state.animalWeaponMode)
					if not nextTool then
						if setPranStatus and nextMode == "out_of_ammo" then
							setPranStatus("Out of ammo! (No melee)", Color3.fromRGB(255, 140, 120))
						end
						break
					end
					tool = nextTool
				end

				local now = os.clock()
				local aPos = aRoot.Position
				local dt = math.max(now - lastSampleTime, 0.05)
				local vel = (aPos - lastTargetPos) / dt
				lastTargetPos = aPos
				lastSampleTime = now

				if gunCombat.isGun(tool) then
					if now - lastNearestCheck >= 0.35 then
						lastNearestCheck = now
						local nearAnimal, _, nearRoot = getNearestAliveAnimal(myRoot.Position, skipUntilMap)
						if nearAnimal and nearAnimal ~= animal and nearRoot then
							local curDist = (aPos - myRoot.Position).Magnitude
							local newDist = (nearRoot.Position - myRoot.Position).Magnitude
							if newDist < curDist - 6 then
								break
							end
						end
					end

					-- ตรวจผลนัดก่อนหน้าก่อนยิงนัดใหม่: เล็งตัวก่อน -> ไม่โดนลองยิงหัว -> ยิงหัวไม่โดนให้ย้ายตัวเลย
					if aHum.Health < lastHp then
						lastHp = aHum.Health
						lastProgressTime = now
						bodyMissCount = 0
						headMissCount = 0
						pendingShotAt = nil
						pendingShotHp = nil
						pendingShotPart = nil
					elseif pendingShotAt ~= nil then
						local isDuoTool = gunCombat.isDuoGun(tool)
						local checkDelay = isDuoTool and 0.30 or 0.38
						local missLimit = isDuoTool and 2 or 1
						if (now - pendingShotAt) >= checkDelay then
							local missed = (aHum.Health >= (pendingShotHp or lastHp))
							local shotPart = pendingShotPart or ctx.preferAimPart or "body"
							pendingShotAt = nil
							pendingShotHp = nil
							pendingShotPart = nil
							if missed then
								if shotPart == "body" then
									bodyMissCount = bodyMissCount + 1
									if bodyMissCount >= missLimit then
										ctx.preferAimPart = "head"
									end
								else
									headMissCount = headMissCount + 1
									if headMissCount >= missLimit then
										skipUntilMap[animal] = now + 15
										break
									end
								end
							end
						end
					end

					local gunRes, gDist, firedNow, aimPartUsed = gunCombat.stepGunCombat(ctx, char, myHum, myRoot, tool, animal, aRoot, false, speciesName)
					if gunRes == "out_of_ammo" then
						local fallbackMelee = equipSelectedMeleeWeapon(myHum, function() return state.autoFarmAnimals end)
						if fallbackMelee then
							tool = fallbackMelee
						else
							if setPranStatus then setPranStatus("Out of ammo! (No melee)", Color3.fromRGB(255, 140, 120)) end
							break
						end
					else
						if firedNow then
							pendingShotAt = now
							pendingShotHp = aHum.Health
							pendingShotPart = aimPartUsed or ctx.preferAimPart or "body"
						end
						local dCheck = gDist or (aPos - myRoot.Position).Magnitude
						if aHum.Health < lastHp or dCheck < lastDist - 1.5 then
							if aHum.Health < lastHp then
								lastHp = aHum.Health
								bodyMissCount = 0
								headMissCount = 0
								pendingShotAt = nil
								pendingShotHp = nil
								pendingShotPart = nil
							end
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
						if state.animalUseSkill then
							skillHelper.tryUseSkills(ctx, char, tool, true)
						end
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
-- หมวด Pran: Auto Farm Monsters (Ghosts + Beasts + Preta/SueaSaming)
-- ==========================================
-- (bossFarmEngaged ประกาศไว้ด้านบนเพื่อให้ทุกลูปฟาร์มหยุดรอเมื่อบอสเกิด)

local function getNearestAliveMonster(myPos, skipUntilMap, excludeBosses)
	local now = os.clock()
	local ghostsFolder = workspace:FindFirstChild("Ghosts")
	local bestModel, bestHum, bestRoot = nil, nil, nil
	local bestDist = math.huge

	forEachAliveMonster(function(model, hum)
		if not (excludeBosses and isBossMonster(model, hum, ghostsFolder)) then
			local skipUntil = skipUntilMap and skipUntilMap[model]
			if not skipUntil or now >= skipUntil then
				local root = getModelRoot(model)
				if root then
					local dist = (root.Position - myPos).Magnitude
					if dist < bestDist then
						bestDist = dist
						bestModel = model
						bestHum = hum
						bestRoot = root
					end
				end
			end
		end
		return true
	end)

	return bestModel, bestHum, bestRoot
end

local function startAutoFarmMonstersLoop()
	local skipUntilMap = {}

	task.spawn(function()
		while isRunning do
			if currentZone ~= "Pran" or not state.autoFarmMonsters or soloGuard.paused then
				farmBusy.monster = false
				task.wait(currentZone ~= "Pran" and 1 or 0.2)
				continue
			end

			local char = localPlayer.Character
			local myHum = char and char:FindFirstChildOfClass("Humanoid")
			local myRoot = char and char:FindFirstChild("HumanoidRootPart")

			if not myHum or myHum.Health <= 0 or not myRoot then
				farmBusy.monster = false
				setGameSprinting(false)
				task.wait(0.3)
				continue
			end

			if isCharacterPossessed() then
				farmBusy.monster = false
				setGameSprinting(false)
				task.wait(0.15)
				continue
			end

			if killAuraEngaged or bossFarmEngaged or farmBusy.bandit or sleepSystem.isBusy or forestNpcSystem.isBusy then
				farmBusy.monster = false
				task.wait(0.08)
				continue
			end

			if autoEatEngaged then
				task.wait(0.1)
				continue
			end

			-- เมื่อเปิด Auto Farm Monsters อย่างเดียวจะตีเฉพาะมอนทั่วไป (ไม่ตีบอส) และถ้าเปิดคู่ Bosses จะปล่อยให้ Bosses ตีบอสก่อน
			local monster, mHum, mRoot = getNearestAliveMonster(myRoot.Position, skipUntilMap, true)
			if not monster then
				farmBusy.monster = false
				local otherFarm = state.autoFarmBosses or state.autoFarmAnimals or state.autoDigChests or state.autoChopWood or state.autoMineOre or sleepSystem.isBusy
				if not otherFarm then
					if setPranStatus then setPranStatus("Waiting for monsters...", Color3.fromRGB(215, 210, 140)) end
					stopAutoFarmMovement()
				end
				table.clear(skipUntilMap)
				task.wait(0.5)
				continue
			end
			farmBusy.monster = true

			local tool, equipMode, prevFlying = equipWeaponForTarget(myHum, monster, mRoot, mHum, function() return state.autoFarmMonsters end, state.monsterWeaponMode)
			if not tool then
				if setPranStatus then
					local msg = (equipMode == "out_of_ammo") and "Out of ammo! (No melee)"
						or (equipMode == "no_gun") and "Flying monster: Need Gun!"
						or "No combat weapon found!"
					setPranStatus(msg, Color3.fromRGB(255, 140, 120))
				end
				stopAutoFarmMovement()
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
			local lastNearestCheck = lastSampleTime
			local ctx = {}

			if not gunCombat.isGun(tool) then
				myHum:MoveTo(mRoot.Position)
			end

			while isRunning
				and state.autoFarmMonsters
				and not bossFarmEngaged
				and not farmBusy.bandit
				and not sleepSystem.isBusy
				and not forestNpcSystem.isBusy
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

				if autoEatEngaged then
					lastProgressTime = os.clock()
					task.wait(0.1)
					continue
				end

				local curFlying = isFlyingTarget(monster, mRoot, mHum)
				local needMonsterMode = gunCombat.needsModeSwitch(tool, state.monsterWeaponMode, false)
				local needRangeGun = false
				if gunCombat.isGun(tool) then
					local idealGun = gunCombat.selectGunForCombat("Selected", (mRoot.Position - myRoot.Position).Magnitude, false, curFlying)
					if idealGun and idealGun ~= tool then
						needRangeGun = true
					end
				end
				if tool.Parent ~= char or curFlying ~= prevFlying or needMonsterMode or needRangeGun or gunCombat.needsWeaponSwitch(tool) then
					local nextTool, nextMode
					nextTool, nextMode, prevFlying = equipWeaponForTarget(myHum, monster, mRoot, mHum, function() return state.autoFarmMonsters end, state.monsterWeaponMode)
					if not nextTool then
						if setPranStatus and nextMode == "out_of_ammo" then
							setPranStatus("Out of ammo! (No melee)", Color3.fromRGB(255, 140, 120))
						end
						break
					end
					tool = nextTool
				end

				local now = os.clock()
				local mPos = mRoot.Position
				local dt = math.max(now - lastSampleTime, 0.05)
				local vel = (mPos - lastTargetPos) / dt
				lastTargetPos = mPos
				lastSampleTime = now

				if gunCombat.isGun(tool) then
					-- กฎยิงตัวใกล้ก่อน: เช็กทุก 0.2 วิ ถ้ามีมอนตัวอื่นใกล้กว่า (>= 2.5m) หรือพุ่งเข้ามาใกล้ (<= 18m) ให้สลับมายิงตัวใกล้ทันที
					if now - lastNearestCheck >= 0.20 then
						lastNearestCheck = now
						local nearMonster, _, nearRoot = getNearestAliveMonster(myRoot.Position, skipUntilMap, true)
						if nearMonster and nearMonster ~= monster and nearRoot then
							local curDist = (mPos - myRoot.Position).Magnitude
							local newDist = (nearRoot.Position - myRoot.Position).Magnitude
							if newDist < (curDist - 2.5) or (newDist <= 18 and curDist > 22) then
								break
							end
						end
					end

					local gunRes, gDist, _, _, gunLOS = gunCombat.stepGunCombat(ctx, char, myHum, myRoot, tool, monster, mRoot, true, monster.Name, mHum)
					if gunRes == "missed_skip" then
						skipUntilMap[monster] = now + 12
						break
					elseif gunRes == "out_of_ammo" then
						local fallbackMelee = equipSelectedMeleeWeapon(myHum, function() return state.autoFarmMonsters end)
						if fallbackMelee then
							tool = fallbackMelee
						else
							if setPranStatus then setPranStatus("Out of ammo! (No melee)", Color3.fromRGB(255, 140, 120)) end
							break
						end
					else
						-- สกิลของปืน: ไม่ต้องรอโดนรุม คูลดาวน์เสร็จ + ล็อกโดนระยะ + LOS โล่ง -> กดใช้ทันที!
						if state.monsterUseSkill then
							skillHelper.tryUseGunSkills(ctx, char, myRoot, tool, monster, mRoot, gDist, gunLOS, true)
						end
						local dCheck = gDist or (mPos - myRoot.Position).Magnitude
						if mHum.Health < lastHp or dCheck < lastDist - 1.5 then
							lastHp = mHum.Health
							lastDist = dCheck
							lastProgressTime = now
						elseif now - lastProgressTime > 12 then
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
						if state.monsterUseSkill and skillHelper.countNearbyGroundMonsters(myRoot.Position, 22) > 2 then
							skillHelper.tryUseSkills(ctx, char, tool, true)
						end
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
-- หมวด Pran: Auto Farm Bosses (แยกตรรกะเฉพาะบอสแต่ละตัวและแต่ละเฟส) + Auto Bandits
-- ==========================================
function gunCombat.isKahukClone(model, hum)
	if not model then return false end
	local ln = string.lower(model.Name or "")
	if not string.find(ln, "kahuk", 1, true) then
		return false
	end
	if model:GetAttribute("IsClone") == true
		or model:GetAttribute("Clone") == true
		or model:GetAttribute("Fake") == true
		or model:GetAttribute("Illusion") == true
		or model:GetAttribute("Decoy") == true
		or string.find(ln, "clone", 1, true)
		or string.find(ln, "fake", 1, true)
		or string.find(ln, "illusion", 1, true)
		or string.find(ln, "decoy", 1, true)
	then
		return true
	end
	local root = getModelRoot(model)
	if root and root:IsA("BasePart") and root.Transparency >= 0.45 then
		return true
	end
	-- ถ้ามีกระหังหลายตัวพร้อมกันในแมพ ตัวที่มี MaxHealth ต่ำกว่าตัวสูงสุดอย่างชัดเจนคือร่างแยก
	local maxKahukHp = 0
	forEachAliveMonster(function(m, h)
		if m and h and string.find(string.lower(m.Name or ""), "kahuk", 1, true) then
			if h.MaxHealth > maxKahukHp then
				maxKahukHp = h.MaxHealth
			end
		end
		return true
	end)
	if hum and maxKahukHp > 0 and hum.MaxHealth < (maxKahukHp * 0.75) then
		return true
	end
	return false
end

function gunCombat.isSamingFake(model, hum)
	if not model then return false end
	local ln = string.lower(model.Name or "")
	if not (string.find(ln, "saming", 1, true) or string.find(ln, "sueasaming", 1, true) or string.find(ln, "disguise", 1, true)) then
		return false
	end
	if model:GetAttribute("IsClone") == true
		or model:GetAttribute("Clone") == true
		or model:GetAttribute("Fake") == true
		or model:GetAttribute("Disguise") == true
		or model:GetAttribute("IsDisguise") == true
		or model:GetAttribute("Decoy") == true
		or model:GetAttribute("Illusion") == true
		or string.find(ln, "fake", 1, true)
		or string.find(ln, "clone", 1, true)
		or string.find(ln, "disguise", 1, true)
		or string.find(ln, "decoy", 1, true)
	then
		return true
	end
	-- ถ้ามีเสือสมิงหลายตัวพร้อมกัน ตัวที่ MaxHealth ต่ำกว่าตัวหลักคือร่างปลอม
	local maxSamingHp = 0
	forEachAliveMonster(function(m, h)
		if m and h then
			local mn = string.lower(m.Name or "")
			if string.find(mn, "saming", 1, true) or string.find(mn, "sueasaming", 1, true) then
				if h.MaxHealth > maxSamingHp then
					maxSamingHp = h.MaxHealth
				end
			end
		end
		return true
	end)
	if hum and maxSamingHp > 0 and hum.MaxHealth < (maxSamingHp * 0.75) then
		return true
	end
	return false
end

local function getNearestAliveBoss(myPos, skipUntilMap)
	local now = os.clock()
	local ghostsFolder = workspace:FindFirstChild("Ghosts")
	local fakeModel, fakeHum, fakeRoot, fakeDist = nil, nil, nil, math.huge
	local bestModel, bestHum, bestRoot, bestDist = nil, nil, nil, math.huge

	forEachAliveMonster(function(model, hum)
		local skipUntil = skipUntilMap and skipUntilMap[model]
		if skipUntil and now < skipUntil then
			return true
		end
		local root = getModelRoot(model)
		if not root then
			return true
		end
		local dist = (root.Position - myPos).Magnitude

		-- 1) ร่างปลอม/แปลงร่างของเสือสมิง -> จัดการก่อนจากระยะปลอดภัย
		if gunCombat.isSamingFake(model, hum) then
			if dist < fakeDist then
				fakeDist = dist
				fakeModel, fakeHum, fakeRoot = model, hum, root
			end
			return true
		end

		if isBossMonster(model, hum, ghostsFolder) then
			-- 2) กระหังร่างแยก -> ข้าม ยิงเฉพาะตัวจริงเท่านั้น!
			if gunCombat.isKahukClone(model, hum) then
				return true
			end
			if dist < bestDist then
				bestDist = dist
				bestModel, bestHum, bestRoot = model, hum, root
			end
		end
		return true
	end)

	if fakeModel then
		return fakeModel, fakeHum, fakeRoot
	end
	return bestModel, bestHum, bestRoot
end

-- ลูป Auto ฆ่าโจรป่า (Auto Bandits): ใช้ปืนพกคู่เป็นหลัก (ไกลเกินระยะสลับไรเฟิล) + กดสกิล + รักษาระยะ & แดชหลบ
local function startAutoFarmBanditsLoop()
	local skipUntilMap = {}

	local function getNearestBandit(myPos)
		local now = os.clock()
		local folder = workspace:FindFirstChild("Bandits")
		if not folder then return nil, nil, nil end
		local bestM, bestH, bestR, bestD = nil, nil, nil, math.huge
		for _, desc in ipairs(folder:GetDescendants()) do
			if desc:IsA("Humanoid") and desc.Health > 0 then
				local m = desc.Parent
				if m and m:IsA("Model") then
					local su = skipUntilMap[m]
					if not su or now >= su then
						local r = getModelRoot(m)
						if r then
							local d = (r.Position - myPos).Magnitude
							if d < bestD then
								bestD = d
								bestM, bestH, bestR = m, desc, r
							end
						end
					end
				end
			end
		end
		return bestM, bestH, bestR
	end

	task.spawn(function()
		while isRunning do
			if currentZone ~= "Pran" or not state.autoFarmBandits or soloGuard.paused then
				farmBusy.bandit = false
				task.wait(currentZone ~= "Pran" and 1 or 0.2)
				continue
			end

			if killAuraEngaged or bossFarmEngaged or sleepSystem.isBusy or forestNpcSystem.isBusy or autoEatEngaged then
				farmBusy.bandit = false
				task.wait(0.08)
				continue
			end

			local char = localPlayer.Character
			local myHum = char and char:FindFirstChildOfClass("Humanoid")
			local myRoot = char and char:FindFirstChild("HumanoidRootPart")
			if not myHum or myHum.Health <= 0 or not myRoot or isCharacterPossessed() then
				farmBusy.bandit = false
				setGameSprinting(false)
				task.wait(0.25)
				continue
			end

			local bandit, bHum, bRoot = getNearestBandit(myRoot.Position)
			if not bandit then
				farmBusy.bandit = false
				table.clear(skipUntilMap)
				task.wait(0.45)
				continue
			end
			farmBusy.bandit = true

			local tool = equipWeaponForTarget(myHum, bandit, bRoot, bHum, function() return state.autoFarmBandits end, "Gun", "DuoGun")
			if not tool then
				if setPranStatus then setPranStatus("Bandits: Need Gun/Ammo!", Color3.fromRGB(255, 140, 120)) end
				stopAutoFarmMovement()
				task.wait(0.5)
				continue
			end

			suspendShiftLockForFarm()
			local ctx = {}
			local lastHp = bHum.Health
			local lastMyHp = myHum.Health
			local lastProgress = os.clock()

			while isRunning
				and state.autoFarmBandits
				and not killAuraEngaged
				and not bossFarmEngaged
				and not sleepSystem.isBusy
				and not forestNpcSystem.isBusy
				and bandit.Parent
				and bHum.Parent
				and bHum.Health > 0
				and bRoot.Parent
				and myHum.Parent
				and myHum.Health > 0
				and myRoot.Parent
			do
				if isCharacterPossessed() or autoEatEngaged then
					task.wait(0.1)
					continue
				end

				local now = os.clock()
				local distNow = (bRoot.Position - myRoot.Position).Magnitude
				local idealGun = gunCombat.selectGunForCombat("DuoGun", distNow, false, false)
				if tool.Parent ~= char or (idealGun and idealGun ~= tool) then
					local nextTool = equipWeaponForTarget(myHum, bandit, bRoot, bHum, function() return state.autoFarmBandits end, "Gun", "DuoGun")
					if not nextTool then break end
					tool = nextTool
				end

				-- แดชหลบเมื่อโดนโจรยิง/เลือดลด หรือโจรเข้าประชิด (< 18m)
				if myHum.Health < lastMyHp or distNow < 18 then
					local flatAway = Vector3.new(myRoot.Position.X - bRoot.Position.X, 0, myRoot.Position.Z - bRoot.Position.Z)
					local side = (flatAway.Magnitude > 0.1) and Vector3.new(-flatAway.Z, 0, flatAway.X).Unit or myRoot.CFrame.RightVector
					local dashDir = ((flatAway.Magnitude > 0.1 and flatAway.Unit or Vector3.zero) * 0.7 + side * (((math.floor(now) % 2) == 0) and 0.7 or -0.7))
					gunCombat.tryDash(ctx, char, myHum, myRoot, dashDir, 1.6)
				end
				lastMyHp = myHum.Health

				if gunCombat.isGun(tool) then
					local gunRes, gDist, _, _, gunLOS = gunCombat.stepGunCombat(ctx, char, myHum, myRoot, tool, bandit, bRoot, true, "Bandit", bHum)
					if gunRes == "missed_skip" then
						skipUntilMap[bandit] = now + 10
						break
					elseif gunRes == "out_of_ammo" then
						break
					end
					-- กดสกิลอาวุธปืนขณะสู้โจรป่า (เช็กระยะ + LOS + ล็อกเป้า)
					skillHelper.tryUseGunSkills(ctx, char, myRoot, tool, bandit, bRoot, gDist, gunLOS, true)
				end

				if bHum.Health < lastHp then
					lastHp = bHum.Health
					lastProgress = now
				elseif (now - lastProgress) > 12 then
					skipUntilMap[bandit] = now + 10
					break
				end
				task.wait(0.05)
			end

			task.wait(0.1)
		end
	end)
end

local function startAutoFarmBossesLoop()
	local skipUntilMap = {}

	task.spawn(function()
		while isRunning do
			if currentZone ~= "Pran" or not state.autoFarmBosses or soloGuard.paused then
				bossFarmEngaged = false
				task.wait(currentZone ~= "Pran" and 1 or 0.2)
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

			-- Auto Boss (ลำดับ #3): อยู่เหนือ Treehouse & Sleep (#4)
			if killAuraEngaged then
				bossFarmEngaged = false
				task.wait(0.08)
				continue
			end

			if autoEatEngaged then
				task.wait(0.1)
				continue
			end

			local boss, bHum, bRoot = getNearestAliveBoss(myRoot.Position, skipUntilMap)
			if not boss then
				bossFarmEngaged = false
				local otherFarmRunning = state.autoFarmMonsters
					or state.autoFarmBandits
					or state.autoFarmAnimals
					or state.autoDigChests
					or state.autoOpenChests
					or state.autoChopWood
					or state.autoMineOre
					or sleepSystem.isBusy
				if not otherFarmRunning then
					if setPranStatus then setPranStatus("Waiting for bosses...", Color3.fromRGB(245, 205, 110)) end
					stopAutoFarmMovement()
				end
				table.clear(skipUntilMap)
				task.wait(0.5)
				continue
			end
			bossFarmEngaged = true

			local function getBossStrategy(bossModel, bossHum, bossRoot)
				local ln = string.lower(bossModel.Name or "")
				local isPretaB = string.find(ln, "preta", 1, true) ~= nil
				local isFakeB = gunCombat.isSamingFake(bossModel, bossHum)
				local isFlyB = isFlyingTarget(bossModel, bossRoot, bossHum)
				local sPhase = gunCombat.getSamingPhase(bossModel)
				if isPretaB then
					return "Gun", "Rifle", "Preta"
				elseif isFakeB then
					return "Gun", "Rifle", "SamingFake"
				elseif isFlyB then
					return "Gun", "DuoGun", "FlyBoss"
				elseif sPhase == 1 then
					return "Melee", nil, "SamingP1"
				elseif sPhase == 2 then
					return "Gun", "DuoGun", "SamingP2"
				elseif sPhase >= 3 then
					return "Gun", "Pistol", "SamingP3"
				end
				return "Gun", "DuoGun", "Boss"
			end

			local initMode, initGunPref = getBossStrategy(boss, bHum, bRoot)
			local tool, equipMode, prevFlying = equipWeaponForTarget(myHum, boss, bRoot, bHum, function() return state.autoFarmBosses end, initMode, initGunPref)
			if not tool then
				if setPranStatus then
					local msg = (equipMode == "out_of_ammo") and "Boss: Out of ammo!"
						or (equipMode == "no_gun") and ("Boss: " .. boss.Name .. " (Need Rifle/Gun!)")
						or "Boss: No combat weapon!"
					setPranStatus(msg, Color3.fromRGB(255, 140, 120))
				end
				stopAutoFarmMovement()
				task.wait(0.5)
				continue
			end

			suspendShiftLockForFarm()

			local lastHp = bHum.Health
			local lastMyHp = myHum.Health
			local lastProgressTime = os.clock()
			local lastDist = (bRoot.Position - myRoot.Position).Magnitude
			local lastActivateTime = 0
			local lastTargetPos = bRoot.Position
			local lastSampleTime = os.clock()
			local ctx = {}

			if not gunCombat.isGun(tool) then
				myHum:MoveTo(bRoot.Position)
			end

			while isRunning
				and state.autoFarmBosses
				and boss.Parent
				and bHum.Parent
				and bHum.Health > 0
				and bRoot.Parent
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

				if autoEatEngaged then
					lastProgressTime = os.clock()
					task.wait(0.1)
					continue
				end

				-- ถ้าร่างปลอมของเสือสมิงโผล่ระหว่างสู้ตัวหลัก ให้เบรกไปยิงร่างปลอมก่อนทันที!
				if not gunCombat.isSamingFake(boss, bHum) and gunCombat.getSamingPhase(boss) >= 1 then
					local prioBoss, prioHum = getNearestAliveBoss(myRoot.Position, skipUntilMap)
					if prioBoss and prioBoss ~= boss and gunCombat.isSamingFake(prioBoss, prioHum) then
						break
					end
				end

				local curFlying = isFlyingTarget(boss, bRoot, bHum)
				local wantMode, wantGunPref, stratTag = getBossStrategy(boss, bHum, bRoot)
				local curDistToBoss = (bRoot.Position - myRoot.Position).Magnitude
				local needSwitch = false
				if wantMode == "Gun" then
					local idealGun = gunCombat.selectGunForCombat(wantGunPref or "Selected", curDistToBoss, stratTag == "Preta", curFlying)
					if not gunCombat.isGun(tool) or (idealGun and idealGun ~= tool) then
						needSwitch = true
					end
				elseif wantMode == "Melee" and gunCombat.isGun(tool) then
					needSwitch = true
				end

				if tool.Parent ~= char or curFlying ~= prevFlying or needSwitch then
					local nextTool, nextMode
					nextTool, nextMode, prevFlying = equipWeaponForTarget(myHum, boss, bRoot, bHum, function() return state.autoFarmBosses end, wantMode, wantGunPref)
					if not nextTool then
						if setPranStatus and nextMode == "out_of_ammo" then
							setPranStatus("Boss: Out of ammo!", Color3.fromRGB(255, 140, 120))
						end
						break
					end
					tool = nextTool
				end

				local now = os.clock()
				local bPos = bRoot.Position
				local dt = math.max(now - lastSampleTime, 0.05)
				local vel = (bPos - lastTargetPos) / dt
				lastTargetPos = bPos
				lastSampleTime = now
				local samingPhase = gunCombat.getSamingPhase(boss)
				local bossLabel = (stratTag == "SamingFake") and (boss.Name .. " [FAKE]")
					or ((samingPhase >= 1) and string.format("%s [P%d]", boss.Name, samingPhase) or boss.Name)

				-- แดชหลบอัตโนมัติ: ผีเปรตเข้าใกล้ (< 44m) หรือ เสือสมิงพุ่งเข้าหา (ความเร็ว > 26 หรือเลือดลด)
				local bossSpeed = Vector3.new(vel.X, 0, vel.Z).Magnitude
				local needDashDodge = (stratTag == "Preta" and curDistToBoss < 44)
					or (samingPhase >= 1 and ((bossSpeed > 26 and curDistToBoss < 26) or (samingPhase >= 2 and curDistToBoss < 20) or myHum.Health < lastMyHp))
				if needDashDodge then
					local away = Vector3.new(myRoot.Position.X - bPos.X, 0, myRoot.Position.Z - bPos.Z)
					local side = (away.Magnitude > 0.1) and Vector3.new(-away.Z, 0, away.X).Unit or myRoot.CFrame.RightVector
					local sign = ((math.floor(now) % 2) == 0) and 1 or -1
					local dodgeDir = (stratTag == "Preta" and away.Magnitude > 0.1) and (away.Unit + side * (0.35 * sign)) or (side * sign)
					gunCombat.tryDash(ctx, char, myHum, myRoot, dodgeDir, 1.5)
				end
				lastMyHp = myHum.Health

				if gunCombat.isGun(tool) then
					local gunRes, gDist, _, _, gunLOS = gunCombat.stepGunCombat(ctx, char, myHum, myRoot, tool, boss, bRoot, true, "Boss: " .. bossLabel, bHum)
					if gunRes == "missed_skip" then
						skipUntilMap[boss] = now + 8
						break
					elseif gunRes == "out_of_ammo" then
						local isPretaBoss = (stratTag == "Preta")
						local fallbackMelee = (not isPretaBoss and not curFlying) and equipSelectedMeleeWeapon(myHum, function() return state.autoFarmBosses end) or nil
						if fallbackMelee then
							tool = fallbackMelee
						else
							if setPranStatus then setPranStatus(isPretaBoss and "Preta: Out of ammo! (Rifle Only)" or "Boss: Out of ammo!", Color3.fromRGB(255, 140, 120)) end
							break
						end
					else
						-- บอสโหมดปืน (เช่น เสือสมิง เฟส 2-3 / กระหัง / กระสือ): กดสกิลปืนอัตโนมัติเมื่อคูลดาวน์เสร็จ + ล็อกโดนระยะ + LOS โล่ง
						skillHelper.tryUseGunSkills(ctx, char, myRoot, tool, boss, bRoot, gDist, gunLOS, true)
						local dCheck = gDist or (bPos - myRoot.Position).Magnitude
						if setPranStatus and gunRes == "ok" then
							setPranStatus(string.format("Boss: %s (%dm)", bossLabel, math.floor(dCheck)), Color3.fromRGB(255, 195, 75))
						end
						local skipLimit = (samingPhase >= 2) and 30 or 18
						if bHum.Health < lastHp or dCheck < lastDist - 1.5 then
							lastHp = bHum.Health
							lastDist = dCheck
							lastProgressTime = now
						elseif now - lastProgressTime > skipLimit then
							skipUntilMap[boss] = now + 8
							break
						end
					end
				else
					local dist, heightDiff, stepAhead = stepChaseMovement(ctx, char, myHum, myRoot, bPos, vel, 6.2)

					if setPranStatus then
						setPranStatus(string.format("Boss: %s (%dm)", bossLabel, math.floor(dist)), Color3.fromRGB(255, 195, 75))
					end

					local skipLimit = (samingPhase >= 2) and 30 or 18
					if bHum.Health < lastHp or dist < lastDist - 1.5 then
						lastHp = bHum.Health
						lastDist = dist
						lastProgressTime = now
					elseif now - lastProgressTime > skipLimit then
						skipUntilMap[boss] = now + 8
						break
					end

					local canSwing = (dist <= 6.8) and (heightDiff <= 3.0) and (not stepAhead or dist <= 3.8)
					if canSwing then
						-- เสือสมิง เฟส 1: ใช้มีด + กดสกิลอาวุธอัตโนมัติ
						skillHelper.tryUseSkills(ctx, char, tool, true)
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
-- หมวด Pran: Monster Kill Aura (Priority #1 เหนือทุก Auto Farm - Ghosts + Beasts + Preta/SueaSaming)
-- ==========================================
local function startMonsterKillAuraLoop()
	task.spawn(function()
		local lastActivateTime = 0
		local wasInCombat = false
		local kaCtx = {}
		local lockedFlying, lockedFlyingHum, lockedFlyingRoot = nil, nil, nil
		local lockedTarget, lockedTargetHum, lockedTargetRoot = nil, nil, nil
		local lastWeaponMode = nil -- "Gun" | "Melee"
		local lastWeaponSwitchAt = 0

		local function isPretaTarget(m)
			return m ~= nil and string.find(string.lower(m.Name), "preta", 1, true) ~= nil
		end

		local function isTargetAlive(m, h, r)
			return m ~= nil and m.Parent ~= nil and h ~= nil and h.Parent ~= nil and h.Health > 0 and r ~= nil and r.Parent ~= nil
		end

		while isRunning do
			if not state.killAura or soloGuard.paused then
				killAuraEngaged = false
				lockedFlying, lockedFlyingHum, lockedFlyingRoot = nil, nil, nil
				lockedTarget, lockedTargetHum, lockedTargetRoot = nil, nil, nil
				lastWeaponMode = nil
				if wasInCombat then
					wasInCombat = false
					if not anyAutoFarmActive() then
						stopAutoFarmMovement()
						if setPranStatus then
							setPranStatus("Idle", Color3.fromRGB(175, 185, 200))
						end
					end
				end
				task.wait(0.15)
				continue
			end

			local char = localPlayer.Character
			local myHum = char and char:FindFirstChildOfClass("Humanoid")
			local myRoot = char and char:FindFirstChild("HumanoidRootPart")

			if not myHum or myHum.Health <= 0 or not myRoot or isCharacterPossessed() then
				killAuraEngaged = false
				task.wait(0.18)
				continue
			end

			local now = os.clock()
			local detectRange = tonumber(state.killAuraRange) or 20
			local bestMonster, bestHum, bestRoot, bestDist = nil, nil, nil, detectRange
			local bestCloseMelee, bestCloseHum, bestCloseRoot, bestCloseDist = nil, nil, nil, math.min(10, detectRange)
			local bestFly, bestFlyHum, bestFlyRoot, bestFlyDist = nil, nil, nil, 140
			local myPos = myRoot.Position

			forEachAliveMonster(function(model, hum)
				if gunCombat.isKahukClone(model, hum) then
					return true
				end
				local root = getModelRoot(model)
				if root then
					local d = (root.Position - myPos).Magnitude
					local flatD = Vector3.new(root.Position.X - myPos.X, 0, root.Position.Z - myPos.Z).Magnitude
					if isFlyingTarget(model, root, hum) then
						-- ตัวบิน: ใช้ระยะแนวราบ (detectRange + 25m) และระยะ 3D <= 140m เพื่อจับตัวที่บินอยู่เหนือหัวได้
						if flatD <= (detectRange + 25) and d <= bestFlyDist then
							bestFlyDist = d
							bestFly = model
							bestFlyHum = hum
							bestFlyRoot = root
						end
					else
						if not isPretaTarget(model) and d <= bestCloseDist then
							bestCloseDist = d
							bestCloseMelee = model
							bestCloseHum = hum
							bestCloseRoot = root
						end
						if d <= bestDist then
							bestDist = d
							bestMonster = model
							bestHum = hum
							bestRoot = root
						end
					end
				end
				return true
			end)

			-- รวมกองโจร (workspace.Bandits) เข้าในลิสต์เป้าหมายของ Kill Aura ด้วย:
			-- ตัวใกล้ (<= detectRange) ใช้มีดตีปกติ, ตัวไกล (> detectRange สูงสุด 220m เช่น กองโจรปืน) ใช้ปืนยิง!
			local farBandit, farBanditHum, farBanditRoot, farBanditDist = nil, nil, nil, 220
			local banditsFolder = workspace:FindFirstChild("Bandits")
			if banditsFolder then
				for _, desc in ipairs(banditsFolder:GetDescendants()) do
					if desc:IsA("Humanoid") and desc.Health > 0 then
						local bModel = desc.Parent
						if bModel and bModel:IsA("Model") then
							local bRoot = getModelRoot(bModel)
							if bRoot then
								local d = (bRoot.Position - myPos).Magnitude
								if d <= bestCloseDist then
									bestCloseDist = d
									bestCloseMelee = bModel
									bestCloseHum = desc
									bestCloseRoot = bRoot
								end
								if d <= bestDist then
									bestDist = d
									bestMonster = bModel
									bestHum = desc
									bestRoot = bRoot
								elseif d > detectRange and d <= farBanditDist then
									farBanditDist = d
									farBandit = bModel
									farBanditHum = desc
									farBanditRoot = bRoot
								end
							end
						end
					end
				end
			end

			-- รักษาล็อกตัวบินเดิมไว้จนกว่าจะยิงตาย (ไม่ปล่อยหลุดตอนมันบินขึ้นสูงเกินระยะ Aura)
			if lockedFlying then
				if not isTargetAlive(lockedFlying, lockedFlyingHum, lockedFlyingRoot) then
					lockedFlying, lockedFlyingHum, lockedFlyingRoot = nil, nil, nil
				else
					local ld = (lockedFlyingRoot.Position - myPos).Magnitude
					if ld > 800 then
						lockedFlying, lockedFlyingHum, lockedFlyingRoot = nil, nil, nil
					end
				end
			end

			-- ตรวจสอบเป้าหมายที่ล็อกค้างไว้ (ป้องกันการสลับเป้าหมาย + สลับมีด/ปืนรัวๆ ระหว่างผีเปรต/เสือสมิง กับผีตัวเล็ก)
			if lockedTarget then
				if not isTargetAlive(lockedTarget, lockedTargetHum, lockedTargetRoot) then
					lockedTarget, lockedTargetHum, lockedTargetRoot = nil, nil, nil
				else
					local curLockedDist = (lockedTargetRoot.Position - myPos).Magnitude
					local maxLeash = isPretaTarget(lockedTarget) and 90
						or (isFlyingTarget(lockedTarget, lockedTargetRoot, lockedTargetHum) and 800)
						or (detectRange + 14)
					if curLockedDist > maxLeash then
						lockedTarget, lockedTargetHum, lockedTargetRoot = nil, nil, nil
					end
				end
			end

			local forceFarGun = false
			local chosenModel, chosenHum, chosenRoot, chosenDist = nil, nil, nil, math.huge

			-- ลำดับความสำคัญแบบมี Hysteresis (กันสลับมีด-ปืนรัวๆ):
			-- 1) ถ้ากำลังตีตัวประชิดด้วยมีดอยู่แล้ว ให้ล็อกตัวเดิมไว้จนกว่าจะตายหรือหนีไกล > 16m
			if lockedTarget and not isPretaTarget(lockedTarget) and not isFlyingTarget(lockedTarget, lockedTargetRoot, lockedTargetHum)
				and lastWeaponMode == "Melee"
				and (lockedTargetRoot.Position - myPos).Magnitude <= 16
			then
				chosenModel, chosenHum, chosenRoot = lockedTarget, lockedTargetHum, lockedTargetRoot
				chosenDist = (lockedTargetRoot.Position - myPos).Magnitude
			-- 2) ถ้ามีมอนสเตอร์พื้น (ไม่ใช่ผีเปรต) เข้ามาประชิดตัวมาก (<= 10m) ให้เคลียร์ตัวประชิดก่อน
			elseif bestCloseMelee and bestCloseRoot then
				chosenModel, chosenHum, chosenRoot, chosenDist = bestCloseMelee, bestCloseHum, bestCloseRoot, bestCloseDist
			-- 3) ถ้ามีเป้าหมายที่ล็อกไว้แล้ว (เช่น ผีเปรตตอนกำลังถอยยิงที่ 46-58m หรือเสือสมิง) ให้ล็อกต่อไปจนตาย ไม่โดนผีตัวเล็กที่อยู่ไกล 15-30m แย่งเป้าสลับมีด-ปืนรัวๆ
			elseif lockedTarget and lockedTargetRoot then
				chosenModel, chosenHum, chosenRoot = lockedTarget, lockedTargetHum, lockedTargetRoot
				chosenDist = (lockedTargetRoot.Position - myPos).Magnitude
				if isFlyingTarget(chosenModel, chosenRoot, chosenHum) then
					forceFarGun = true
				end
			-- 4) ล็อกตัวบินเดิม / ตัวบินใหม่
			elseif lockedFlying and lockedFlyingRoot then
				chosenModel, chosenHum, chosenRoot = lockedFlying, lockedFlyingHum, lockedFlyingRoot
				chosenDist = (lockedFlyingRoot.Position - myPos).Magnitude
				forceFarGun = true
			elseif bestFly and bestFlyRoot then
				lockedFlying, lockedFlyingHum, lockedFlyingRoot = bestFly, bestFlyHum, bestFlyRoot
				chosenModel, chosenHum, chosenRoot, chosenDist = bestFly, bestFlyHum, bestFlyRoot, bestFlyDist
				forceFarGun = true
			-- 5) มอนสเตอร์พื้นในระยะ detectRange
			elseif bestMonster and bestRoot then
				chosenModel, chosenHum, chosenRoot, chosenDist = bestMonster, bestHum, bestRoot, bestDist
			-- 6) กองโจรระยะไกล
			elseif farBandit and farBanditRoot then
				chosenModel, chosenHum, chosenRoot, chosenDist = farBandit, farBanditHum, farBanditRoot, farBanditDist
				forceFarGun = true
			end

			bestMonster, bestHum, bestRoot, bestDist = chosenModel, chosenHum, chosenRoot, chosenDist

			if bestMonster and bestRoot then
				lockedTarget, lockedTargetHum, lockedTargetRoot = bestMonster, bestHum, bestRoot
				killAuraEngaged = true
				wasInCombat = true

				local isPreta = isPretaTarget(bestMonster)
				local samingP = gunCombat.getSamingPhase(bestMonster)
				local isFakeSam = gunCombat.isSamingFake(bestMonster, bestHum)
				local kaForcedMode = nil
				local kaGunPref = "Selected"
				if forceFarGun or isPreta or isFakeSam then
					kaForcedMode = "Gun"
					kaGunPref = (isPreta or isFakeSam) and "Rifle" or "DuoGun"
				elseif samingP == 1 then
					kaForcedMode = "Melee"
				elseif samingP >= 2 then
					kaForcedMode = "Gun"
					kaGunPref = "DuoGun"
				elseif state.autoFarmMonsters and state.monsterWeaponMode == "Gun" then
					-- เปิด Auto Farm Monsters โหมดปืนคู่กับ Kill Aura -> ใช้อาวุธปืนสอดคล้องกัน ไม่สลับถือมีดไปมารัวๆ
					kaForcedMode = "Gun"
				elseif state.autoFarmBandits then
					kaForcedMode = "Gun"
					kaGunPref = "DuoGun"
				end

				local tool, equipMode = equipWeaponForTarget(
					myHum,
					bestMonster,
					bestRoot,
					bestHum,
					function() return state.killAura end,
					kaForcedMode,
					kaGunPref
				)

				if tool then
					local curMode = gunCombat.isGun(tool) and "Gun" or "Melee"
					if curMode ~= lastWeaponMode then
						lastWeaponMode = curMode
						lastWeaponSwitchAt = now
					end
				end

				if tool and gunCombat.isGun(tool) then
					if tool.Parent == char and bestMonster.Parent and bestRoot.Parent and myRoot.Parent then
						local kaGunRes, kaDist, _, _, kaLOS = gunCombat.stepGunCombat(kaCtx, char, myHum, myRoot, tool, bestMonster, bestRoot, true, bestMonster.Name, bestHum)
						if kaGunRes == "missed_skip" then
							lockedTarget, lockedTargetHum, lockedTargetRoot = nil, nil, nil
							if lockedFlying == bestMonster then
								lockedFlying, lockedFlyingHum, lockedFlyingRoot = nil, nil, nil
							end
						elseif state.autoSkill then
							skillHelper.tryUseGunSkills(kaCtx, char, myRoot, tool, bestMonster, bestRoot, kaDist, kaLOS, false)
						end
					end
					task.wait(0.05)
					continue
				end

				if tool and tool.Parent == char and isMeleeTool(tool) and bestRoot.Parent and myRoot.Parent then
					local mPos = bestRoot.Position
					-- มอนสเตอร์เดินพื้นเข้ามาในระยะ -> วิ่งเข้าไปหาทันที ไม่ยืนรอกับที่
					local curDist, heightDiff, stepAhead = stepChaseMovement(kaCtx, char, myHum, myRoot, mPos, nil, 5.2)

					-- หันหน้าเข้าหามอนสเตอร์เฉพาะตอนเข้าใกล้ระยะฟัน เพื่อไม่ให้ขวางการวิ่งไล่
					if curDist <= 7.2 then
						local curPos = myRoot.Position
						local flat = Vector3.new(mPos.X - curPos.X, 0, mPos.Z - curPos.Z)
						if flat.Magnitude > 0.2 then
							myRoot.CFrame = CFrame.lookAt(curPos, Vector3.new(mPos.X, curPos.Y, mPos.Z))
						end
					end

					local canSwing = (curDist <= 6.8) and (heightDiff <= 2.8) and (not stepAhead or curDist <= 3.8)
					if canSwing then
						if state.autoSkill and skillHelper.countNearbyGroundMonsters(myRoot.Position, math.max(20, detectRange)) > 2 then
							skillHelper.tryUseSkills(kaCtx, char, tool)
						end
						local swingNow = os.clock()
						if swingNow - lastActivateTime >= 0.16 then
							lastActivateTime = swingNow
							pcall(function()
								tool:Activate()
							end)
						end
					end

					if setPranStatus then
						setPranStatus(string.format("Kill Aura: %s (%dm)", bestMonster.Name, math.floor(curDist)), Color3.fromRGB(255, 120, 120))
					end
				elseif setPranStatus then
					local msg = (equipMode == "out_of_ammo") and "Kill Aura: Out of ammo!"
						or (equipMode == "no_gun") and "Kill Aura: Need Gun for flying!"
						or "Kill Aura: No combat weapon!"
					setPranStatus(msg, Color3.fromRGB(255, 140, 120))
				end

				task.wait(0.05)
			else
				lockedTarget, lockedTargetHum, lockedTargetRoot = nil, nil, nil
				lastWeaponMode = nil

				-- เก็บของดรอปจากกองโจร (workspace.BanditDrops) อัตโนมัติเมื่อเคลียร์มอนรอบตัวหมดแล้ว
				local banditDropsFolder = workspace:FindFirstChild("BanditDrops")
				local dropTarget, dropPart, dropPrompt, dropDist = nil, nil, nil, 85
				if banditDropsFolder and not sleepSystem.isBusy and not autoEatEngaged then
					for _, item in ipairs(banditDropsFolder:GetChildren()) do
						local skipUntil = kaCtx.dropSkip and kaCtx.dropSkip[item]
						if not skipUntil or now >= skipUntil then
							local p = item:IsA("BasePart") and item or (item:IsA("Model") and (item.PrimaryPart or item:FindFirstChildWhichIsA("BasePart", true)))
							if p and p.Parent then
								local dd = (p.Position - myPos).Magnitude
								if dd < dropDist then
									dropDist = dd
									dropTarget = item
									dropPart = p
									dropPrompt = item:FindFirstChildWhichIsA("ProximityPrompt", true)
								end
							end
						end
					end
				end

				if dropTarget and dropPart and dropPart.Parent then
					killAuraEngaged = true
					wasInCombat = true
					if kaCtx.curDrop ~= dropTarget then
						kaCtx.curDrop = dropTarget
						kaCtx.curDropStart = now
					elseif (now - (kaCtx.curDropStart or now)) >= 4.0 then
						kaCtx.dropSkip = kaCtx.dropSkip or {}
						kaCtx.dropSkip[dropTarget] = now + 20
						kaCtx.curDrop = nil
						task.wait(0.08)
						continue
					end

					if dropDist > 5.5 then
						stepChaseMovement(kaCtx, char, myHum, myRoot, dropPart.Position, nil, 4.0)
					else
						stopAutoFarmMovement()
						if dropPrompt and dropPrompt.Parent and dropPrompt.Enabled then
							if type(fireproximityprompt) == "function" then
								pcall(fireproximityprompt, dropPrompt)
							else
								pcall(function()
									dropPrompt:InputHoldBegin()
									task.wait(math.clamp(dropPrompt.HoldDuration or 0.15, 0.08, 0.6))
									dropPrompt:InputHoldEnd()
								end)
							end
						else
							myHum:MoveTo(dropPart.Position)
						end
					end
					if setPranStatus then
						setPranStatus(string.format("Loot Bandit Drop: %s (%dm)", dropTarget.Name, math.floor(dropDist)), Color3.fromRGB(251, 191, 36))
					end
					task.wait(0.08)
					continue
				end

				kaCtx.curDrop = nil
				killAuraEngaged = false
				if wasInCombat then
					wasInCombat = false
					if not anyAutoFarmActive() then
						stopAutoFarmMovement()
						if setPranStatus then
							setPranStatus("Idle", Color3.fromRGB(175, 185, 200))
						end
					end
				end
				task.wait(0.1)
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
	local isOpenChest = (string.find(text, "open chest", 1, true) ~= nil)
		or (string.find(text, "unlock", 1, true) ~= nil)
		or (string.find(text, "เปิดกล่อง", 1, true) ~= nil)
		or (string.find(text, "เปิดหีบ", 1, true) ~= nil)
	local isDig = (prompt.Name == "DigPrompt") or (string.find(text, "dig", 1, true) ~= nil) or (string.find(text, "ขุด", 1, true) ~= nil)
	local digFolder = workspace:FindFirstChild("DigSites")
	local localDigFolder = workspace:FindFirstChild("LocalDigSites")
	if (digFolder and prompt:IsDescendantOf(digFolder)) or (localDigFolder and prompt:IsDescendantOf(localDigFolder)) then
		isDig = true
	end
	return (isDig or isOpenChest), isOpenChest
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

		local function searchWorkspaceDirectDigSites()
			local bestPrompt, bestDist = nil, 16
			for _, child in ipairs(workspace:GetChildren()) do
				if child:IsA("Model") and string.find(string.lower(child.Name), "digsite", 1, true) then
					local foundP = searchIn(child)
					if foundP then
						local pPos = getPromptWorldPos(foundP)
						if pPos then
							local dist = (pPos - sitePos).Magnitude
							if dist < bestDist then
								bestDist = dist
								bestPrompt = foundP
							end
						end
					end
				end
			end
			return bestPrompt
		end

		local found = searchIn(workspace:FindFirstChild("LocalDigSites"))
			or searchIn(workspace:FindFirstChild("DigSites"))
			or searchWorkspaceDirectDigSites()
		if found then
			return found
		end
	end

	return nil
end

local function findNearestDigTarget(myPos, skipUntilMap, filterMode)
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
				if filterMode == "dig" and isOpenChest then
					continue
				end
				if filterMode == "chest" and not isOpenChest then
					continue
				end
				local targetKey = desc:FindFirstAncestorOfClass("Model") or desc
				local skipUntil = skipUntilMap[targetKey]
				if not skipUntil or now >= skipUntil then
					local tier = getPromptChestTier(desc, targetKey)
					if isOpenChest then
						-- กรอง Tier กล่องที่ผู้ใช้เลือก (T1 / T2 / T3) + เช็กกุญแจ
						if tier and state.chestTierFilter and state.chestTierFilter[tier] == false then
							continue
						end
						if tier and getKeyCountForTier(tier) <= 0 then
							continue
						end
					end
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

	-- สแกนเฉพาะโฟลเดอร์จุดขุดและโมเดล DigSite ระดับบนก่อน (เลี่ยงการสแกน workspace:GetDescendants() ทั้งแมพที่กิน CPU สูง)
	local digFolder = workspace:FindFirstChild("DigSites")
	local localDigFolder = workspace:FindFirstChild("LocalDigSites")
	if digFolder then scanContainer(digFolder) end
	if localDigFolder then scanContainer(localDigFolder) end
	for _, child in ipairs(workspace:GetChildren()) do
		if child:IsA("Model") and string.find(string.lower(child.Name), "digsite", 1, true) then
			scanContainer(child)
		end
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
		while isRunning and (state.autoDigChests or state.autoOpenChests) and not killAuraEngaged and not bossFarmEngaged and not farmBusy.monster and not farmBusy.bandit and not farmBusy.animal and not sleepSystem.isBusy and not forestNpcSystem.isBusy and not autoEatEngaged and not isCharacterPossessed() and prompt.Parent and prompt.Enabled and (os.clock() - t0) < waitDur do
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
	local goneSince = nil

	while isRunning and (state.autoDigChests or state.autoOpenChests) and (os.clock() - t0) < timeoutSec do
		if killAuraEngaged or bossFarmEngaged or farmBusy.monster or farmBusy.bandit or farmBusy.animal or sleepSystem.isBusy or forestNpcSystem.isBusy then
			return nil, "killaura"
		end
		if autoEatEngaged then
			return nil, "autoeat"
		end
		if isCharacterPossessed() then
			return nil, "possessed"
		end
		local p = findPromptInTarget(targetKey, sitePos, true)
		if not p or not p.Parent then
			-- เผื่อกรณีเปลี่ยน Model/Tier ระหว่างขุด: รอ grace period 0.9 วิ สแกน LocalDigSites / DigSites รอบ sitePos ก่อนถือว่าหายจริง
			if not goneSince then
				goneSince = os.clock()
			elseif (os.clock() - goneSince) >= 0.9 then
				return nil, "gone"
			end
			task.wait(0.1)
			continue
		end

		goneSince = nil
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

local function isCharacterRagdolled(char, hum)
	if not char then
		return false
	end
	if char:GetAttribute("Ragdolled") == true or char:GetAttribute("Ragdoll") == true then
		return true
	end
	if hum and hum:GetState() == Enum.HumanoidStateType.Ragdoll then
		return true
	end
	return false
end

local function startAutoDigChestsLoop()
	local skipUntilMap = {}
	local activeDigTarget, activeDigPos = nil, nil

	local function getTimeAllowedModes()
		local isDayNow = true
		if type(farmBusy.getIsDay) == "function" then
			local okD, resD = pcall(farmBusy.getIsDay)
			if okD and type(resD) == "boolean" then
				isDayNow = resD
			end
		else
			local LightingSvc = game:GetService("Lighting")
			local hour = tonumber(LightingSvc.ClockTime) or 12
			isDayNow = (hour >= 6 and hour < 18)
		end
		local canDig = (state.autoDigChests == true) and (state.digTimeMode ~= "Day" or isDayNow)
		local canChest = (state.autoOpenChests == true) and (state.chestTimeMode ~= "Night" or not isDayNow)
		return canDig, canChest, isDayNow
	end

	task.spawn(function()
		while isRunning do
			if currentZone ~= "Pran" or (not state.autoDigChests and not state.autoOpenChests) or soloGuard.paused then
				farmBusy.dig = false
				activeDigTarget = nil
				activeDigPos = nil
				task.wait(currentZone ~= "Pran" and 1 or 0.2)
				continue
			end

			local canDigNow, canChestNow = getTimeAllowedModes()
			if not canDigNow and not canChestNow then
				farmBusy.dig = false
				activeDigTarget = nil
				activeDigPos = nil
				if not killAuraEngaged and not bossFarmEngaged and not farmBusy.monster and not farmBusy.bandit and not farmBusy.animal and not sleepSystem.isBusy and not forestNpcSystem.isBusy then
					if setPranStatus then
						local waitMsg = (state.autoDigChests and state.digTimeMode == "Day") and "Dig: Waiting for Day..."
							or "Chest: Waiting for Night..."
						setPranStatus(waitMsg, Color3.fromRGB(175, 195, 225))
					end
					stopAutoFarmMovement()
				end
				task.wait(0.6)
				continue
			end

			if killAuraEngaged or bossFarmEngaged or farmBusy.monster or farmBusy.bandit or farmBusy.animal or sleepSystem.isBusy or forestNpcSystem.isBusy then
				farmBusy.dig = false
				task.wait(0.08)
				continue
			end

			if autoEatEngaged then
				task.wait(0.1)
				continue
			end

			local char = localPlayer.Character
			local myHum = char and char:FindFirstChildOfClass("Humanoid")
			local myRoot = char and char:FindFirstChild("HumanoidRootPart")

			if not myHum or myHum.Health <= 0 or not myRoot or isCharacterPossessed() or isCharacterRagdolled(char, myHum) then
				setGameSprinting(false)
				task.wait(0.2)
				continue
			end

			local targetKey, prompt, targetPos = nil, nil, nil
			local curTaskIsChest = false

			-- หากเคยเริ่มขุดหลุมค้างไว้แล้วโดนขัดจังหวะ (เฉพาะตอนที่โหมดขุดหลุมยังทำงานได้อยู่)
			if canDigNow and (activeDigTarget or activeDigPos) then
				local resumePrompt = findPromptInTarget(activeDigTarget, activeDigPos, false)
				if not resumePrompt then
					local pendingPrompt = findPromptInTarget(activeDigTarget, activeDigPos, true)
					if pendingPrompt and pendingPrompt.Parent then
						local waitEnd = os.clock() + 1.5
						while isRunning and state.autoDigChests and not killAuraEngaged and not sleepSystem.isBusy and not autoEatEngaged and os.clock() < waitEnd do
							resumePrompt = findPromptInTarget(activeDigTarget, activeDigPos, false)
							if resumePrompt then
								break
							end
							task.wait(0.1)
						end
					end
				end

				if resumePrompt and resumePrompt.Parent and resumePrompt.Enabled then
					local _, resumeIsOpen = isDigOrChestPrompt(resumePrompt)
					if not resumeIsOpen then
						targetKey = activeDigTarget
						prompt = resumePrompt
						targetPos = getPromptWorldPos(resumePrompt) or activeDigPos
						activeDigPos = targetPos
						curTaskIsChest = false
					else
						activeDigTarget = nil
						activeDigPos = nil
					end
				elseif not killAuraEngaged and not sleepSystem.isBusy and not autoEatEngaged then
					activeDigTarget = nil
					activeDigPos = nil
				else
					task.wait(0.08)
					continue
				end
			else
				activeDigTarget = nil
				activeDigPos = nil
			end

			if not prompt or not targetPos then
				-- ถ้าเปิด Auto เปิดกล่อง และถึงช่วงเวลา -> หากล่องตาม Tier ที่เลือกก่อน
				if canChestNow then
					local ck, cp, cpos = findNearestDigTarget(myRoot.Position, skipUntilMap, "chest")
					if cp and cpos then
						targetKey, prompt, targetPos = ck, cp, cpos
						curTaskIsChest = true
					end
				end
				-- ถ้าไม่เจอกล่อง (หรือไม่ได้เปิดโหมดเปิดกล่อง) และโหมดขุดหลุมทำงานอยู่ -> หาหลุมขุด
				if (not prompt or not targetPos) and canDigNow then
					local dk, dp, dpos = findNearestDigTarget(myRoot.Position, skipUntilMap, "dig")
					if dp and dpos then
						targetKey, prompt, targetPos = dk, dp, dpos
						curTaskIsChest = false
					end
				end
			end

			if not prompt or not targetPos then
				farmBusy.dig = false
				if not sleepSystem.isBusy then
					if setPranStatus then
						local emptyMsg = (canChestNow and not canDigNow) and "No matching Chests found"
							or "No DigSites found"
						setPranStatus(emptyMsg, Color3.fromRGB(215, 210, 140))
					end
					stopAutoFarmMovement()
				end
				table.clear(skipUntilMap)
				task.wait(0.6)
				continue
			end

			-- ทั้งโหมดขุดหลุมและโหมดเปิดกล่องต้องถือพลั่ว (Shovel) ตามเงื่อนไขของเกม
			local shovel = findToolByName("Shovel", false)
			if not shovel then
				if setPranStatus then
					setPranStatus("Need Shovel!", Color3.fromRGB(255, 130, 120))
				end
				stopAutoFarmMovement()
				task.wait(0.6)
				continue
			end

			suspendShiftLockForFarm()

			if shovel and shovel.Parent ~= char and not killAuraEngaged and not sleepSystem.isBusy and not autoEatEngaged then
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
				and ((curTaskIsChest and state.autoOpenChests) or (not curTaskIsChest and state.autoDigChests))
				and not isCharacterPossessed()
				and prompt.Parent
				and prompt.Enabled
				and myHum.Parent
				and myHum.Health > 0
				and myRoot.Parent
			do
				local okDigNow, okChestNow = getTimeAllowedModes()
				if (curTaskIsChest and not okChestNow) or (not curTaskIsChest and not okDigNow) then
					break
				end
				if killAuraEngaged or bossFarmEngaged or farmBusy.monster or farmBusy.bandit or farmBusy.animal or sleepSystem.isBusy or forestNpcSystem.isBusy then
					farmBusy.dig = false
					lastProgressTime = os.clock()
					task.wait(0.08)
					continue
				end
				farmBusy.dig = true

				if autoEatEngaged then
					lastProgressTime = os.clock()
					task.wait(0.1)
					continue
				end

				if isCharacterRagdolled(char, myHum) then
					lastProgressTime = os.clock()
					task.wait(0.1)
					continue
				end

				local livePos = getPromptWorldPos(prompt) or targetPos
				local dist = stepChaseMovement(ctx, char, myHum, myRoot, livePos, nil, maxActDist)

				if setPranStatus then
					local act = prompt.ActionText ~= "" and prompt.ActionText or (curTaskIsChest and "Open Chest" or "DigSite")
					setPranStatus(string.format("%s (%dm)", act, math.floor(dist)), curTaskIsChest and Color3.fromRGB(130, 225, 165) or Color3.fromRGB(240, 200, 95))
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
					if activeDigTarget == targetKey then
						activeDigTarget = nil
						activeDigPos = nil
					end
					break
				end

				task.wait(0.05)
			end

			-- หยุดเดินแล้วทำลำดับ: โหมดขุดหลุม -> ขุดครบ 3 ขั้นแล้วหยุด (ไม่เปิดกล่อง) | โหมดเปิดกล่อง -> เปิดเฉพาะกล่อง
			if reached and isRunning and ((curTaskIsChest and state.autoOpenChests) or (not curTaskIsChest and state.autoDigChests)) and not killAuraEngaged and not sleepSystem.isBusy and not autoEatEngaged and not isCharacterPossessed() then
				setGameSprinting(false)
				if myHum.Parent and myRoot.Parent then
					myHum:MoveTo(myRoot.Position)
				end
				task.wait(0.15)

				local sitePos = getPromptWorldPos(prompt) or targetPos
				if not curTaskIsChest then
					activeDigTarget = targetKey
					activeDigPos = sitePos
				end
				local activePrompt = findPromptInTarget(targetKey, sitePos, false) or prompt
				local stuckSameCount = 0

				for attempt = 1, 8 do
					if not isRunning or ((curTaskIsChest and not state.autoOpenChests) or (not curTaskIsChest and not state.autoDigChests)) or killAuraEngaged or farmBusy.bandit or sleepSystem.isBusy or autoEatEngaged or isCharacterPossessed() or isCharacterRagdolled(char, myHum) then
						break
					end
					if not activePrompt or not activePrompt.Parent or not activePrompt.Enabled then
						break
					end

					local actText = tostring(activePrompt.ActionText or "")
					local lowerAct = string.lower(actText)
					local isOpenStage = string.find(lowerAct, "open") ~= nil or string.find(lowerAct, "เปิด") ~= nil

					-- โหมดขุดหลุมอย่างเดียว: พอขุดจนกลายเป็นกล่องให้หยุดทันที ไม่เปิดกล่อง!
					if not curTaskIsChest and isOpenStage then
						activeDigTarget = nil
						activeDigPos = nil
						if setPranStatus then
							setPranStatus("Dig Done! (Skipped Chest)", Color3.fromRGB(130, 225, 165))
						end
						break
					end
					-- โหมดเปิดกล่องอย่างเดียว: ถ้าไม่ใช่ขั้นเปิดกล่องให้หยุดทันที
					if curTaskIsChest and not isOpenStage then
						break
					end

					if isOpenStage then
						local tier = getPromptChestTier(activePrompt, targetKey)
						if tier and state.chestTierFilter and state.chestTierFilter[tier] == false then
							skipUntilMap[targetKey] = os.clock() + 30
							break
						end
						if tier and getKeyCountForTier(tier) <= 0 then
							if setPranStatus then
								setPranStatus(string.format("Need Tier %d Key (skip)", tier), Color3.fromRGB(255, 145, 115))
							end
							skipUntilMap[targetKey] = os.clock() + 30
							break
						end
						-- ถือพลั่ว (Shovel) ก่อนเปิดกล่องเสมอ (ถ้ากดรอบแรกไม่ติดค่อยลองถือ Tool กุญแจ Tier นั้น)
						if stuckSameCount >= 1 and tier then
							local keyTool = findKeyToolByTier(tier)
							if keyTool and keyTool.Parent ~= char then
								pcall(function() myHum:EquipTool(keyTool) end)
								task.wait(0.2)
							end
						else
							local curShovel = findToolByName("Shovel", false)
							if curShovel and curShovel.Parent ~= char then
								pcall(function() myHum:EquipTool(curShovel) end)
								task.wait(0.2)
							end
						end
					else
						local curShovel = findToolByName("Shovel", false)
						if curShovel and curShovel.Parent ~= char then
							pcall(function() myHum:EquipTool(curShovel) end)
							task.wait(0.25)
						end
					end

					if killAuraEngaged or sleepSystem.isBusy or autoEatEngaged or isCharacterPossessed() or isCharacterRagdolled(char, myHum) then
						break
					end

					-- เช็คระยะ: หากโดนตี/กระเด็นเกินระยะกด ให้คง activeDigTarget ไว้แล้วเบรกเพื่อให้เดินกลับไปขุดต่อทันที
					local pPos = getPromptWorldPos(activePrompt)
					if pPos and myRoot.Parent then
						local dNow = (pPos - myRoot.Position).Magnitude
						if dNow > maxActDist + 3.0 then
							activeDigPos = pPos
							break
						elseif dNow > maxActDist + 1.5 then
							myHum:MoveTo(pPos)
							task.wait(0.3)
							if myHum.Parent and myRoot.Parent then
								myHum:MoveTo(myRoot.Position)
							end
						end
					end

					if setPranStatus then
						setPranStatus(actText ~= "" and (actText .. "...") or "Digging...", isOpenStage and Color3.fromRGB(115, 225, 150) or Color3.fromRGB(240, 205, 95))
					end

					triggerPromptSafely(activePrompt)

					if killAuraEngaged or sleepSystem.isBusy or autoEatEngaged or isCharacterPossessed() or isCharacterRagdolled(char, myHum) then
						break
					end

					if isOpenStage then
						-- หลังสั่งเปิดกล่อง รอให้ Prompt ปิดลง (เปิดสำเร็จ)
						local nextP, reason = waitUntilDigStageReady(targetKey, sitePos, actText, 3.0)
						if reason == "killaura" or reason == "autoeat" or reason == "possessed" then
							break
						elseif not nextP then
							-- เปิดกล่องเสร็จเรียบร้อย!
							activeDigTarget = nil
							activeDigPos = nil
							if setPranStatus then
								setPranStatus("Chest Opened!", Color3.fromRGB(115, 225, 150))
							end
							break
						elseif reason == "unchanged" then
							stuckSameCount += 1
							if stuckSameCount >= 2 then
								skipUntilMap[targetKey] = os.clock() + 20
								activeDigTarget = nil
								activeDigPos = nil
								break
							end
							activePrompt = nextP
						else
							activePrompt = nextP
						end
					else
						-- ขั้นขุดดิน: รอจนจบอนิเมชันขุด (สูงสุด 7 วิ) จน Prompt กลับมาเปิดเป็นสเตจถัดไป (1/3 -> 2/3 -> Open chest)
						local nextP, reason = waitUntilDigStageReady(targetKey, sitePos, actText, 7.0)
						if reason == "killaura" or reason == "autoeat" or reason == "possessed" then
							break
						elseif not nextP then
							if reason == "gone" then
								activeDigTarget = nil
								activeDigPos = nil
							end
							break
						end
						if reason == "unchanged" then
							stuckSameCount += 1
							if stuckSameCount >= 2 then
								skipUntilMap[targetKey] = os.clock() + 20
								activeDigTarget = nil
								activeDigPos = nil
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
		local okCat, cat = capGuard.req(catMod)
		if not okCat or type(cat) ~= "table" or type(cat.Definitions) ~= "table" then return end
		local ids = (type(cat.Order) == "table" and #cat.Order > 0) and cat.Order or nil
		if not ids then
			ids = {}
			for id in pairs(cat.Definitions) do
				table.insert(ids, id)
			end
		end
		for _, id in ipairs(ids) do
			local d = cat.Definitions[id]
			if type(d) == "table" and d.NoGacha ~= true then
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

-- ==========================================
-- หมวด Lobby: ระบบ Auto ขายเนื้อสัตว์ & Auto ซื้อกระสุน (ShopNPC / Mr.Game)
-- ==========================================
local lobbyShop = { isBusy = false, setStatusUI = nil }
do
	local MEAT_SPECIES_LIST = { "Boar", "Deer", "Eagle", "Owl", "Peacock", "Rabbit", "Rooster", "Songbird", "Tiger" }
	local AMMO_CATALOG = {
		["Rifle Ammo"] = { attr = "Ammo_Rifle", pack = 4, price = 30, short = "Rifle" },
		["Shotgun Shells"] = { attr = "Ammo_Shells", pack = 4, price = 10, short = "Shotgun" },
		["Pistol Ammo"] = { attr = "Ammo_Pistol", pack = 32, price = 40, short = "Pistol" },
	}
	local BANDAGE_INFO = { id = "Bandage", attr = "Bandage_Count", pack = 1, price = 75, max = 10 }
	local shopNpcTag = "ShopNPC"
	local shopMaxDist = 16

	pcall(function()
		local systems = ReplicatedStorage:FindFirstChild("Systems")
		local shopFolder = systems and systems:FindFirstChild("Shop")
		local cfgMod = shopFolder and shopFolder:FindFirstChild("ShopConfig")
		if cfgMod then
			local okCfg, cfg = capGuard.req(cfgMod)
			if okCfg and type(cfg) == "table" then
				if type(cfg.NpcTag) == "string" then shopNpcTag = cfg.NpcTag end
				if tonumber(cfg.MaxDistance) then shopMaxDist = tonumber(cfg.MaxDistance) end
				if type(cfg.Items) == "table" then
					for itemId, info in pairs(AMMO_CATALOG) do
						local itemCfg = cfg.Items[itemId]
						if type(itemCfg) == "table" then
							if tonumber(itemCfg.Amount) then info.pack = tonumber(itemCfg.Amount) end
							if type(itemCfg.Price) == "table" and tonumber(itemCfg.Price.GhoulCoins) then
								info.price = tonumber(itemCfg.Price.GhoulCoins)
							end
						end
					end
					local bandCfg = cfg.Items["Bandage"]
					if type(bandCfg) == "table" then
						if tonumber(bandCfg.Amount) then BANDAGE_INFO.pack = tonumber(bandCfg.Amount) end
						if type(bandCfg.Price) == "table" and tonumber(bandCfg.Price.GhoulCoins) then
							BANDAGE_INFO.price = tonumber(bandCfg.Price.GhoulCoins)
						end
					end
				end
			end
		end
	end)

	local function getShopRemote()
		local systems = ReplicatedStorage:FindFirstChild("Systems")
		local shopFolder = systems and systems:FindFirstChild("Shop")
		return shopFolder and shopFolder:FindFirstChild("Shop")
	end

	local function getShopNpcPos()
		for _, npc in ipairs(CollectionService:GetTagged(shopNpcTag)) do
			if npc:IsA("BasePart") then
				return npc.Position
			elseif npc:IsA("Model") then
				local p = npc:FindFirstChild("HumanoidRootPart") or npc.PrimaryPart or npc:FindFirstChildWhichIsA("BasePart")
				if p then return p.Position end
			end
		end
		local mrGame = workspace:FindFirstChild("Mr.Game")
		if mrGame then
			local p = mrGame:FindFirstChild("HumanoidRootPart") or mrGame.PrimaryPart or mrGame:FindFirstChildWhichIsA("BasePart")
			if p then return p.Position end
		end
		return nil
	end

	function lobbyShop.getTotalRawMeat()
		local total = 0
		for _, sp in ipairs(MEAT_SPECIES_LIST) do
			total += (tonumber(localPlayer:GetAttribute("Meat_" .. sp)) or 0)
		end
		return total
	end

	function lobbyShop.getCoins()
		return tonumber(localPlayer:GetAttribute("GhoulCoins")) or 0
	end

	function lobbyShop.getAmmoCount(itemId)
		local info = AMMO_CATALOG[itemId or state.buyAmmoType] or AMMO_CATALOG["Rifle Ammo"]
		return tonumber(localPlayer:GetAttribute(info.attr)) or 0
	end

	function lobbyShop.getBandageCount()
		return tonumber(localPlayer:GetAttribute(BANDAGE_INFO.attr)) or 0
	end

	function lobbyShop.hasPendingWork()
		if currentZone ~= "Lobby" then
			return false
		end
		if not state.autoSellMeat and not state.autoBuyAmmo and not state.autoBuyBandage then
			return false
		end
		local needSell = state.autoSellMeat and (lobbyShop.getTotalRawMeat() > 0)
		local coins = lobbyShop.getCoins()
		local curBandage = lobbyShop.getBandageCount()
		local targetBandage = math.clamp(math.floor(tonumber(state.buyBandageTarget) or 10), 1, BANDAGE_INFO.max)
		local needBuyBandage = state.autoBuyBandage and (curBandage < targetBandage) and (coins >= BANDAGE_INFO.price)
		local ammoInfo = AMMO_CATALOG[state.buyAmmoType] or AMMO_CATALOG["Rifle Ammo"]
		local curAmmo = lobbyShop.getAmmoCount(state.buyAmmoType)
		local targetAmmo = math.clamp(math.floor(tonumber(state.buyAmmoTarget) or 500), 1, 999999)
		local needBuyAmmo = state.autoBuyAmmo and (curAmmo < targetAmmo) and (coins >= ammoInfo.price)
		return needSell or needBuyBandage or needBuyAmmo
	end

	function lobbyShop.getSummaryText()
		local info = AMMO_CATALOG[state.buyAmmoType] or AMMO_CATALOG["Rifle Ammo"]
		return string.format("Coins: %d | Meat: %d | Med: %d | %s: %d", lobbyShop.getCoins(), lobbyShop.getTotalRawMeat(), lobbyShop.getBandageCount(), info.short, lobbyShop.getAmmoCount())
	end

	local function setStatus(msg, col)
		if lobbyShop.setStatusUI then
			lobbyShop.setStatusUI(msg, col)
		end
	end

	function lobbyShop.walkPathTo(destPos, stopDist, maxSec, continueCheckFn, onProgressFn)
		local char = localPlayer.Character
		local myHum = char and char:FindFirstChildOfClass("Humanoid")
		local myRoot = char and char:FindFirstChild("HumanoidRootPart")
		if not myHum or myHum.Health <= 0 or not myRoot or not destPos then
			return false
		end
		if (destPos - myRoot.Position).Magnitude <= stopDist then
			return true
		end

		local pfs = game:GetService("PathfindingService")
		local startT = os.clock()
		local sidestepSign = 1
		local repathCount = 0

		local function finishWalk(reached)
			stopAutoFarmMovement()
			return reached
		end

		local function updateLobbySprint(distToDest)
			if localPlayer:GetAttribute("SprintExhausted") == true or distToDest <= (stopDist + 2) then
				setGameSprinting(false)
			else
				setGameSprinting(true)
			end
		end

		local function computeLobbyPath(fromPos, toPos)
			for _, radius in ipairs({ 3.2, 2.4, 1.8 }) do
				local path = pfs:CreatePath({
					AgentRadius = radius,
					AgentHeight = 5,
					AgentCanJump = true,
					WaypointSpacing = 5,
				})
				local ok = pcall(function()
					path:ComputeAsync(fromPos, toPos)
				end)
				if ok and path.Status == Enum.PathStatus.Success then
					local wps = path:GetWaypoints()
					if #wps >= 2 then
						return wps
					end
				end
			end
			return nil
		end

		local function unstuckSidestep(targetPos)
			if not myHum.Parent or not myRoot.Parent then return end
			local cur = myRoot.Position
			local dir = Vector3.new(targetPos.X - cur.X, 0, targetPos.Z - cur.Z)
			if dir.Magnitude < 0.1 then
				dir = myRoot.CFrame.LookVector
				dir = Vector3.new(dir.X, 0, dir.Z)
			end
			if dir.Magnitude < 0.1 then
				dir = Vector3.new(1, 0, 0)
			else
				dir = dir.Unit
			end
			local perp = Vector3.new(-dir.Z, 0, dir.X) * sidestepSign
			sidestepSign = -sidestepSign
			local escapePos = cur + (perp * 7.5) - (dir * 3.5)
			triggerSafeJump(char, myHum)
			setChaseDriveTarget(escapePos, 0.5)
			local tEsc = os.clock()
			while isRunning and (not continueCheckFn or continueCheckFn()) and myHum.Parent and myRoot.Parent and (os.clock() - tEsc) < 0.45 do
				setChaseDriveTarget(escapePos, 0.35)
				task.wait(0.06)
			end
		end

		while isRunning and (not continueCheckFn or continueCheckFn()) and myHum.Parent and myRoot.Parent and (os.clock() - startT) < maxSec do
			local distNow = (destPos - myRoot.Position).Magnitude
			if distNow <= stopDist then
				return finishWalk(true)
			end
			updateLobbySprint(distNow)
			if onProgressFn then
				onProgressFn(distNow)
			end

			local waypoints = computeLobbyPath(myRoot.Position, destPos)
			if waypoints then
				local needRepath = false
				for i = 2, #waypoints do
					local wp = waypoints[i]
					if not isRunning or (continueCheckFn and not continueCheckFn()) then
						return finishWalk(false)
					end
					if not myHum.Parent or myHum.Health <= 0 or not myRoot.Parent then
						return finishWalk(false)
					end
					if wp.Action == Enum.PathWaypointAction.Jump then
						triggerSafeJump(char, myHum)
					end
					local wpStart = os.clock()
					local lastCheckT = wpStart
					local lastCheckPos = myRoot.Position
					setChaseDriveTarget(wp.Position, 0.35)

					while isRunning and (not continueCheckFn or continueCheckFn()) and myHum.Parent and myRoot.Parent do
						local dDest = (destPos - myRoot.Position).Magnitude
						if dDest <= stopDist then
							return finishWalk(true)
						end
						updateLobbySprint(dDest)
						if onProgressFn then
							onProgressFn(dDest)
						end
						local wpFlat = Vector3.new(wp.Position.X - myRoot.Position.X, 0, wp.Position.Z - myRoot.Position.Z).Magnitude
						if wpFlat <= 3.5 then
							break
						end
						local now = os.clock()
						if (now - startT) >= maxSec then
							break
						end
						if (now - lastCheckT) >= 0.5 then
							local moved = Vector3.new(myRoot.Position.X - lastCheckPos.X, 0, myRoot.Position.Z - lastCheckPos.Z).Magnitude
							lastCheckT = now
							lastCheckPos = myRoot.Position
							if moved < 1.0 then
								repathCount += 1
								unstuckSidestep(wp.Position)
								needRepath = true
								break
							end
						end
						if (now - wpStart) > 4.0 then
							needRepath = true
							break
						end
						setChaseDriveTarget(wp.Position, 0.35)
						task.wait(0.06)
					end
					if needRepath or (os.clock() - startT) >= maxSec then
						break
					end
				end
			else
				-- Fallback เมื่อ Pathfinding หาเส้นทางไม่ได้: วิ่งสั้นๆ + หลบสิ่งกีดขวางแล้วลองคำนวณเส้นทางใหม่
				local lastPos = myRoot.Position
				local tStep = os.clock()
				setChaseDriveTarget(destPos, 0.35)
				while isRunning and (not continueCheckFn or continueCheckFn()) and myHum.Parent and myRoot.Parent and (os.clock() - tStep) < 0.8 do
					local dDest = (destPos - myRoot.Position).Magnitude
					if dDest <= stopDist then
						return finishWalk(true)
					end
					updateLobbySprint(dDest)
					setChaseDriveTarget(destPos, 0.35)
					if onProgressFn then
						onProgressFn(dDest)
					end
					task.wait(0.08)
				end
				if myRoot.Parent and Vector3.new(myRoot.Position.X - lastPos.X, 0, myRoot.Position.Z - lastPos.Z).Magnitude < 1.0 then
					unstuckSidestep(destPos)
				end
			end
		end

		local okDist = myRoot.Parent ~= nil and (destPos - myRoot.Position).Magnitude <= (stopDist + 2)
		return finishWalk(okDist)
	end

	local function walkToShopNpc(npcPos)
		local char = localPlayer.Character
		local myHum = char and char:FindFirstChildOfClass("Humanoid")
		local myRoot = char and char:FindFirstChild("HumanoidRootPart")
		if not myHum or myHum.Health <= 0 or not myRoot or not npcPos then
			return false
		end
		local maxAllowed = math.max(8, shopMaxDist - 3)
		if (npcPos - myRoot.Position).Magnitude <= maxAllowed then
			return true
		end
		local reached = lobbyShop.walkPathTo(
			npcPos,
			maxAllowed,
			25,
			function()
				return state.autoSellMeat or state.autoBuyAmmo or state.autoBuyBandage
			end,
			function(dist)
				setStatus(string.format("Walking to Shop (%dm)...", math.floor(dist)), Color3.fromRGB(245, 205, 110))
			end
		)
		return reached or (myRoot.Parent ~= nil and (npcPos - myRoot.Position).Magnitude <= shopMaxDist)
	end

	function lobbyShop.startLoop()
		task.spawn(function()
			while isRunning do
				if currentZone ~= "Lobby" or (not state.autoSellMeat and not state.autoBuyAmmo and not state.autoBuyBandage) then
					lobbyShop.isBusy = false
					task.wait(0.35)
					continue
				end

				local shopRemote = getShopRemote()
				if not shopRemote then
					lobbyShop.isBusy = false
					task.wait(0.6)
					continue
				end

				if not lobbyShop.hasPendingWork() then
					lobbyShop.isBusy = false
					task.wait(0.5)
					continue
				end

				lobbyShop.isBusy = true
				local npcPos = getShopNpcPos()
				if npcPos and not walkToShopNpc(npcPos) then
					lobbyShop.isBusy = false
					setStatus("Move closer to Shop NPC!", Color3.fromRGB(245, 145, 130))
					task.wait(1.0)
					continue
				end

				-- 1. ขายเนื้อสัตว์ทั้งหมดก่อนเพื่อรับ GhoulCoins
				if isRunning and state.autoSellMeat and lobbyShop.getTotalRawMeat() > 0 then
					setStatus("Selling all meat...", Color3.fromRGB(245, 205, 110))
					local okSell, resSell = pcall(function()
						return shopRemote:InvokeServer("SellAll")
					end)
					if okSell and type(resSell) == "table" and resSell.ok then
						local sold = tonumber(resSell.sold) or 0
						local earned = tonumber(resSell.earned) or 0
						setStatus(string.format("Sold %d meat (+%d Coins)!", sold, earned), Color3.fromRGB(115, 225, 150))
					end
					task.wait(0.35)
				end

				-- 2. ซื้อยา (Bandage) จนถึงจำนวนเป้าหมาย (สูงสุด 10 ชิ้น)
				if isRunning and state.autoBuyBandage then
					local curMed = lobbyShop.getBandageCount()
					local tgtMed = math.clamp(math.floor(tonumber(state.buyBandageTarget) or 10), 1, BANDAGE_INFO.max)
					local coins = lobbyShop.getCoins()
					if curMed < tgtMed and coins >= BANDAGE_INFO.price then
						local deficit = tgtMed - curMed
						local packsNeeded = math.ceil(deficit / math.max(1, BANDAGE_INFO.pack))
						local maxAffordable = math.floor(coins / math.max(1, BANDAGE_INFO.price))
						local packsToBuy = math.min(packsNeeded, maxAffordable, BANDAGE_INFO.max)
						if packsToBuy > 0 then
							setStatus(string.format("Buying Bandage x%d...", packsToBuy * BANDAGE_INFO.pack), Color3.fromRGB(147, 197, 253))
							local okMed, resMed = pcall(function()
								return shopRemote:InvokeServer("Buy", BANDAGE_INFO.id, packsToBuy)
							end)
							if okMed and type(resMed) == "table" and resMed.ok then
								setStatus(string.format("Bought Bandage! Now: %d", lobbyShop.getBandageCount()), Color3.fromRGB(115, 225, 150))
							else
								local rsn = (okMed and type(resMed) == "table" and resMed.reason) and tostring(resMed.reason) or "Buy Bandage failed"
								setStatus(rsn, Color3.fromRGB(245, 145, 130))
							end
							task.wait(0.3)
						end
					end
				end

				-- 3. ซื้อกระสุนที่เลือกจนถึงจำนวนเป้าหมาย
				if isRunning and state.autoBuyAmmo then
					local info = AMMO_CATALOG[state.buyAmmoType] or AMMO_CATALOG["Rifle Ammo"]
					local cur = lobbyShop.getAmmoCount(state.buyAmmoType)
					local tgt = math.clamp(math.floor(tonumber(state.buyAmmoTarget) or 500), 1, 999999)
					local coins = lobbyShop.getCoins()
					if cur < tgt and coins >= info.price then
						local deficit = tgt - cur
						local packsNeeded = math.ceil(deficit / math.max(1, info.pack))
						local maxAffordable = math.floor(coins / math.max(1, info.price))
						local packsToBuy = math.min(packsNeeded, maxAffordable, 50)
						if packsToBuy > 0 then
							setStatus(string.format("Buying %s x%d...", info.short, packsToBuy * info.pack), Color3.fromRGB(147, 197, 253))
							local okBuy, resBuy = pcall(function()
								return shopRemote:InvokeServer("Buy", state.buyAmmoType, packsToBuy)
							end)
							if okBuy and type(resBuy) == "table" and resBuy.ok then
								setStatus(string.format("Bought %s! Now: %d", info.short, lobbyShop.getAmmoCount(state.buyAmmoType)), Color3.fromRGB(115, 225, 150))
							else
								local rsn = (okBuy and type(resBuy) == "table" and resBuy.reason) and tostring(resBuy.reason) or "Buy failed"
								setStatus(rsn, Color3.fromRGB(245, 145, 130))
							end
						end
					end
				end

				lobbyShop.isBusy = false
				task.wait(0.6)
			end
		end)
	end
end

local function startAutoRollPerkLoop()
	task.spawn(function()
		local totalRolled = 0

		while isRunning do
			if currentZone ~= "Lobby" or not state.autoRollPerk then
				totalRolled = 0
				task.wait(currentZone ~= "Lobby" and 1 or 0.2)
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
				local shamanModel = workspace:FindFirstChild("Shaman")
				local shamanRoot = shamanModel and (shamanModel:FindFirstChild("HumanoidRootPart") or shamanModel.PrimaryPart)
				local walkGoal = npcPos
				if shamanRoot and shamanRoot:IsA("BasePart") then
					local flatLook = Vector3.new(shamanRoot.CFrame.LookVector.X, 0, shamanRoot.CFrame.LookVector.Z)
					if flatLook.Magnitude > 0.1 then
						-- จุดยืนตรงบันไดหน้า Shaman (ห่างด้านหน้า NPC ~5 studs)
						walkGoal = shamanRoot.Position + flatLook.Unit * 5.0
					end
				end

				local distToStairs = (walkGoal - myRoot.Position).Magnitude
				if distToStairs > 3.8 then
					suspendShiftLockForFarm()
					lobbyShop.walkPathTo(
						walkGoal,
						3.5,
						35,
						function()
							return state.autoRollPerk
						end,
						function(d)
							if setPerkStatus then
								setPerkStatus(string.format("Running to Shaman (%dm)...", math.floor(d)), Color3.fromRGB(235, 210, 130))
							end
						end
					)
					restoreShiftLockAfterFarm()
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

	local function getResourceStandoffPos(part, myPos)
		local surfacePos = getClosestPointOnPart(part, myPos)
		local partPos = part.Position
		local outward = Vector3.new(myPos.X - surfacePos.X, 0, myPos.Z - surfacePos.Z)
		if outward.Magnitude < 0.05 then
			outward = Vector3.new(myPos.X - partPos.X, 0, myPos.Z - partPos.Z)
		end
		if outward.Magnitude < 0.05 then
			outward = Vector3.new(1, 0, 0)
		else
			outward = outward.Unit
		end
		local surfFlat = Vector3.new(surfacePos.X, myPos.Y, surfacePos.Z)
		return surfFlat + outward * 1.9, surfacePos
	end

	local resourceKeyModelCache = setmetatable({}, { __mode = "k" })

	local function getResourceKey(part)
		if not part or not part.Parent then
			return part
		end
		local model = part:FindFirstAncestorOfClass("Model")
		if model and model ~= workspace and model.Parent ~= nil then
			local cached = resourceKeyModelCache[model]
			if cached ~= nil then
				return cached and model or part
			end
			-- อย่าใช้ Model ใหญ่ระดับแมพ (เช่น MapBarrier หรือขนาดเกิน 120 studs)
			local useModel = true
			local okSize, ext = pcall(function()
				return model:GetExtentsSize()
			end)
			if okSize and ext and (ext.X > 120 or ext.Y > 120 or ext.Z > 120) then
				useModel = false
			else
				local pName = model.Parent.Name
				local lowerName = string.lower(model.Name)
				if pName == "Map_Forest"
					and not string.find(lowerName, "tree")
					and not string.find(lowerName, "boulder")
					and not string.find(lowerName, "rock")
				then
					useModel = false
				end
			end
			resourceKeyModelCache[model] = useModel
			return useModel and model or part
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
		NewTreeConcepts = true,
		HauntedProps = true,
	}

	local ROCK_FOLDERS = {
		RocksDesign = true,
		MossyBoulders = true,
		MossyRockClusters = true,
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

	local function isInRockFolder(inst)
		local mf = workspace:FindFirstChild("Map_Forest")
		if mf and inst:IsDescendantOf(mf) then
			local cur = inst
			while cur and cur.Parent and cur.Parent ~= mf do
				cur = cur.Parent
			end
			if cur and cur.Parent == mf and ROCK_FOLDERS[cur.Name] == true then
				return true
			end
		end
		local cur = inst.Parent
		while cur and cur ~= workspace do
			if ROCK_FOLDERS[cur.Name] == true then
				return true
			end
			cur = cur.Parent
		end
		return false
	end

	local function isMatchingResourcePart(inst, mode, myPos)
		if not inst or not inst:IsA("BasePart") then
			return false, nil
		end
		local matMatch = false
		if mode == "Ore" then
			local isStoneCfg = false
			if swordConfigTable and type(swordConfigTable.IsStone) == "function" then
				local okS, resS = capGuard.call(swordConfigTable.IsStone, inst)
				if okS and resS == true then
					isStoneCfg = true
				end
			end
			matMatch = isStoneCfg or (inst.Material == Enum.Material.Slate) or isInRockFolder(inst)
		elseif mode == "Wood" then
			local lname = string.lower(inst.Name)
			local pModel = inst:FindFirstAncestorOfClass("Model")
			local pName = pModel and string.lower(pModel.Name) or ""
			if not string.find(lname, "branch", 1, true)
				and not string.find(lname, "twig", 1, true)
				and not string.find(lname, "leaf", 1, true)
				and not string.find(lname, "leaves", 1, true)
				and not string.find(lname, "stump", 1, true)
				and not string.find(lname, "joint", 1, true)
				and not string.find(lname, "ตอ", 1, true)
				and not string.find(pName, "stump", 1, true)
			then
				local isWoodCfg = false
				if swordConfigTable and type(swordConfigTable.IsWood) == "function" then
					local okW, resW = capGuard.call(swordConfigTable.IsWood, inst)
					if okW and resW == true then
						isWoodCfg = true
					end
				end
				if isWoodCfg or isInStandingTreeFolder(inst) then
					-- ตรวจสอบว่ายังมีลำต้นยืนต้นอยู่จริง ไม่ใช่ตอไม้ที่ถูกตัดไปแล้ว
					local hasTallTrunk = (inst.Size.Y >= 5.0)
					if not hasTallTrunk and pModel and pModel.Parent then
						for _, sibling in ipairs(pModel:GetDescendants()) do
							if sibling:IsA("BasePart")
								and sibling.Anchored
								and sibling.Transparency < 0.5
								and CollectionService:HasTag(sibling, "Destructible")
								and sibling.Size.Y >= 5.0
							then
								local sn = string.lower(sibling.Name)
								if not string.find(sn, "leaf", 1, true)
									and not string.find(sn, "leaves", 1, true)
									and not string.find(sn, "stump", 1, true)
								then
									hasTallTrunk = true
									break
								end
							end
						end
					end
					if hasTallTrunk then
						matMatch = true
					end
				end
			end
		end
		if not matMatch then
			return false, nil
		end

		local surfacePos = getClosestPointOnPart(inst, myPos)
		local bottomY = inst.Position.Y - (inst.Size.Y * 0.5)
		local maxReachY = (mode == "Ore") and 5.5 or 8.0
		local reachable = (bottomY <= myPos.Y + maxReachY) and (surfacePos.Y <= myPos.Y + (maxReachY + 2.0))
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
					-- สำหรับหิน (Ore) ให้ขุดจากชิ้นส่วนด้านบนสุดลงมาล่างสุดก่อน
					local bonus = 0
					if mode == "Wood" then
						local ln = string.lower(desc.Name)
						if string.find(ln, "trunk") then
							bonus = -15
						elseif string.find(ln, "root") then
							bonus = 8
						end
					elseif mode == "Ore" then
						local topY = desc.Position.Y + (desc.Size.Y * 0.5)
						bonus = -(topY * 5)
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
				if currentZone ~= "Pran" or not isActive() then
					if not isOre then farmBusy.chop = false end
					task.wait(currentZone ~= "Pran" and 1 or 0.2)
					continue
				end

				local higherBusy = killAuraEngaged or bossFarmEngaged or farmBusy.monster or farmBusy.bandit or farmBusy.animal or farmBusy.dig or (isOre and farmBusy.chop) or sleepSystem.isBusy or forestNpcSystem.isBusy
				if higherBusy then
					if not isOre then farmBusy.chop = false end
					task.wait(0.08)
					continue
				end

				if autoEatEngaged then
					task.wait(0.1)
					continue
				end

				local char = localPlayer.Character
				local myHum = char and char:FindFirstChildOfClass("Humanoid")
				local myRoot = char and char:FindFirstChild("HumanoidRootPart")

				if not myHum or myHum.Health <= 0 or not myRoot or isCharacterPossessed() or soloGuard.paused then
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
					if not isOre then farmBusy.chop = false end
					local otherFarm = state.autoFarmBosses or state.autoFarmMonsters or state.autoFarmAnimals or state.autoDigChests or (isOre and state.autoChopWood or state.autoMineOre) or sleepSystem.isBusy
					if not otherFarm then
						if setPranStatus then
							setPranStatus(isOre and "Searching Ore..." or "Searching Trees...", Color3.fromRGB(215, 210, 140))
						end
						stopAutoFarmMovement()
					end
					table.clear(skipUntilMap)
					task.wait(0.5)
					continue
				end
				if not isOre then farmBusy.chop = true end

				-- สำหรับหิน: เริ่มจากชิ้นส่วนด้านบนสุดของก้อนหินนั้นก่อนเสมอ (ขุดจากบนลงล่าง)
				if isOre then
					local topPart, topSurf = findNextPartInSameModel(resourceKey, "Ore", myRoot.Position, {})
					if topPart and topSurf then
						part = topPart
						surfacePos = topSurf
					end
				end

				suspendShiftLockForFarm()

				-- บันทึกสถานะเริ่มต้นของต้นไม้/ก้อนหิน: ตีอยู่กับต้น/ก้อนนี้จนกว่าต้นจะล้มหรือหินจะขุดไม่ได้จริง ๆ แล้วค่อยย้าย
				local startTime = os.clock()
				local initPos = part.Position
				local initUp = part.CFrame.UpVector
				local lastGainCount = tonumber(localPlayer:GetAttribute(attrName)) or 0
				local lastValidHitTime = nil
				local lastModelRealHitTime = nil
				local swingStartedAt = nil
				local brokenSubParts = {}

				local lastDist = (surfacePos - myRoot.Position).Magnitude
				local lastProgressTime = startTime
				local lastActivateTime = 0
				local ctx = {}
				local modelFinished = false

				local initStandoff = getResourceStandoffPos(part, myRoot.Position)
				myHum:MoveTo(initStandoff)

				while isRunning
					and isActive()
					and myHum.Parent
					and myHum.Health > 0
					and myRoot.Parent
				do
					if killAuraEngaged or bossFarmEngaged or farmBusy.monster or farmBusy.bandit or farmBusy.animal or farmBusy.dig or (isOre and farmBusy.chop) or sleepSystem.isBusy or forestNpcSystem.isBusy then
						if not isOre then farmBusy.chop = false end
						lastProgressTime = os.clock()
						if lastValidHitTime then
							lastValidHitTime = os.clock()
						end
						task.wait(0.08)
						continue
					end
					if not isOre then farmBusy.chop = true end

					if autoEatEngaged then
						lastProgressTime = os.clock()
						if lastValidHitTime then
							lastValidHitTime = os.clock()
						end
						task.wait(0.1)
						continue
					end

					local now = os.clock()

					-- 1. เช็คสัญญาณ BreakSound จากเซิร์ฟเวอร์ (wood / stone) ใกล้เป้าหมาย -> ต้นไม้ล้มหรือหินแตกแล้ว ย้ายทันที!
					local brk = isOre and lastServerBreak.Ore or lastServerBreak.Wood
					if swingStartedAt and brk and brk.time >= swingStartedAt and brk.pos then
						if (brk.pos - myRoot.Position).Magnitude <= 35 or (part.Parent and (brk.pos - part.Position).Magnitude <= 45) then
							modelFinished = true
							break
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
							local nextStandoff = getResourceStandoffPos(part, myRoot.Position)
							myHum:MoveTo(nextStandoff)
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

					local standoffPos, liveSurface = getResourceStandoffPos(part, myRoot.Position)
					local curCount = tonumber(localPlayer:GetAttribute(attrName)) or 0
					if curCount > lastGainCount then
						lastGainCount = curCount
						lastValidHitTime = now
						lastModelRealHitTime = now
						lastProgressTime = now
					end
					if swingStartedAt and lastServerHitTime[mode] >= swingStartedAt then
						if not lastValidHitTime or lastServerHitTime[mode] > lastValidHitTime then
							lastValidHitTime = lastServerHitTime[mode]
							lastModelRealHitTime = lastServerHitTime[mode]
							lastProgressTime = now
						end
					end

					local distToSurface = (liveSurface - myRoot.Position).Magnitude
					local flatDistToSurface = Vector3.new(liveSurface.X - myRoot.Position.X, 0, liveSurface.Z - myRoot.Position.Z).Magnitude
					local dyToSurface = math.abs(liveSurface.Y - myRoot.Position.Y)
					local topY = part.Position.Y + (part.Size.Y * 0.5)
					local oreTopPos = Vector3.new(part.Position.X, topY, part.Position.Z)
					local useCenterMine = isOre and (state.mineOreMode == "Center")
					local centerGoal = part.Position
					if useCenterMine and resourceKey and resourceKey:IsA("Model") then
						local okPiv, piv = pcall(function() return resourceKey:GetPivot().Position end)
						if okPiv and typeof(piv) == "Vector3" then
							centerGoal = Vector3.new(piv.X, myRoot.Position.Y, piv.Z)
						end
					end
					local flatDistToCenter = Vector3.new(centerGoal.X - myRoot.Position.X, 0, centerGoal.Z - myRoot.Position.Z).Magnitude

					if setPranStatus then
						local label = isOre and (useCenterMine and "Mine Ore [Center]" or "Mine Ore") or "Chop Wood"
						local col = isOre and Color3.fromRGB(160, 210, 255) or Color3.fromRGB(145, 225, 150)
						setPranStatus(string.format("%s (%dm) | %s: %d", label, math.floor(distToSurface), attrName, curCount), col)
					end

					local inSwingRange
					if useCenterMine then
						inSwingRange = (flatDistToCenter <= 4.5) or (distToSurface <= 6.5) or (flatDistToSurface <= 4.2 and dyToSurface <= 8.5)
					else
						inSwingRange = (distToSurface <= 6.8) or (flatDistToSurface <= 4.5 and dyToSurface <= 8.5)
					end

					if not inSwingRange then
						local moveGoal = standoffPos
						if useCenterMine then
							moveGoal = centerGoal
						elseif isOre and topY <= myRoot.Position.Y + 5.0 and topY >= myRoot.Position.Y - 1.0 then
							moveGoal = oreTopPos
						end
						stepChaseMovement(ctx, char, myHum, myRoot, moveGoal, nil, useCenterMine and 1.2 or 1.8)
					else
						setGameSprinting(false)
						if not swingStartedAt then
							swingStartedAt = now
							lastValidHitTime = now
							lastModelRealHitTime = now
						end

						local timeWithoutRealHit = now - (lastModelRealHitTime or swingStartedAt)
						if useCenterMine then
							-- โหมดเดินเข้าไปตีตรงกลางข้างในหิน: เดินเข้าจุดกลางของก้อนหิน (หรือเข้าหาชิ้นส่วนโดยตรงถ้ายังตีไม่โดน)
							if timeWithoutRealHit >= 1.2 then
								myHum:MoveTo(part.Position)
							elseif flatDistToCenter > 2.2 then
								myHum:MoveTo(centerGoal)
							else
								myHum:MoveTo(myRoot.Position)
							end
						elseif isOre and timeWithoutRealHit >= 1.1 then
							-- ถ้าตีไม่โดนหิน ให้เดินชิด/เข้าไปหาหินให้มากที่สุด (ขยับเข้าหาพื้นผิว/จุดกลางหิน)
							local hugTarget = (distToSurface > 1.2) and liveSurface or part.Position
							myHum:MoveTo(hugTarget)
							if topY > myRoot.Position.Y + 1.2 and topY <= myRoot.Position.Y + 4.5 then
								triggerSafeJump(char, myHum)
							end
						elseif isOre and topY <= myRoot.Position.Y + 4.0 and topY >= myRoot.Position.Y - 0.5 and distToSurface > 2.2 then
							-- พยายามขึ้นไปขุดจากด้านบนก้อนหินก่อน
							myHum:MoveTo(oreTopPos)
						elseif distToSurface > 3.6 or distToSurface < 1.2 then
							myHum:MoveTo(standoffPos)
						else
							myHum:MoveTo(myRoot.Position)
						end

						if now - lastActivateTime >= 0.16 then
							lastActivateTime = now
							local aimPt = (flatDistToSurface > 0.4) and liveSurface or part.Position
							local lookFlat = Vector3.new(aimPt.X - myRoot.Position.X, 0, aimPt.Z - myRoot.Position.Z)
							if lookFlat.Magnitude > 0.1 then
								myRoot.CFrame = CFrame.lookAt(myRoot.Position, Vector3.new(aimPt.X, myRoot.Position.Y, aimPt.Z))
							end
							pcall(function()
								tool:Activate()
							end)
						end

						-- ถ้าทั้งก้อนหินตีไม่โดนเลยนานเกิน 5.5 วิ ให้ย้ายไปขุดก้อนอื่นทันที
						if isOre and timeWithoutRealHit > 5.5 then
							modelFinished = true
							break
						end

						-- ตีต่อไปเรื่อย ๆ ตราบใดที่ยังฟันโดน (WoodChopSound / MiningStoneSound / ของเพิ่ม)
						-- ถ้าชิ้นนี้ตีไม่เข้าเกินเกณฑ์ ลองหาชิ้นอื่นในต้น/ก้อนเดียวกันก่อน ถ้าไม่มีค่อยย้ายไปต้น/ก้อนถัดไป!
						local partTimeout = isOre and 2.6 or 4.0
						if (now - (lastValidHitTime or swingStartedAt)) > partTimeout then
							brokenSubParts[part] = true
							local nextPart, nextSurf = findNextPartInSameModel(resourceKey, mode, myRoot.Position, brokenSubParts)
							if nextPart and nextSurf then
								part = nextPart
								initPos = part.Position
								initUp = part.CFrame.UpVector
								lastValidHitTime = now
								local nextStandoff = getResourceStandoffPos(part, myRoot.Position)
								myHum:MoveTo(nextStandoff)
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

		-- ลูป Auto Heal (ใช้ BandageSelfHeal อัตโนมัติเมื่อเลือด <= 60% และรอให้ผล Bandage 10 วิจบก่อน ไม่สแปม)
		task.spawn(function()
			local healGuardUntil = 0
			local lastChar = nil
			local sawServerHealActive = false
			while isRunning do
				if currentZone == "Pran" and state.autoHeal then
					local char = localPlayer.Character
					if char ~= lastChar then
						lastChar = char
						healGuardUntil = 0
						sawServerHealActive = false
					end
					local hum = char and char:FindFirstChildOfClass("Humanoid")
					local bandages = tonumber(localPlayer:GetAttribute("Bandage_Count")) or 0
					if hum and hum.Health > 0 and hum.MaxHealth > 0 and (hum.Health / hum.MaxHealth) <= 0.60 and bandages > 0 then
						local healEnd = tonumber(localPlayer:GetAttribute("BandageHealEnd")) or 0
						local nowServer = workspace:GetServerTimeNow()
						local nowClock = os.clock()

						if healEnd > nowServer then
							sawServerHealActive = true
						elseif sawServerHealActive and nowServer >= healEnd + 0.2 then
							sawServerHealActive = false
						end

						local serverHealDone = (healEnd <= 0) or (nowServer >= healEnd + 0.2)
						local localGuardDone = (nowClock >= healGuardUntil)

						if serverHealDone and localGuardDone then
							local systems = ReplicatedStorage:FindFirstChild("Systems")
							local items = systems and systems:FindFirstChild("Items")
							local healRemote = items and items:FindFirstChild("BandageSelfHeal")
							if healRemote then
								local ok = pcall(function()
									healRemote:FireServer()
								end)
								if ok then
									healGuardUntil = os.clock() + 10.5
									sawServerHealActive = false
								end
							end
						end
					elseif not hum or hum.Health <= 0 then
						healGuardUntil = 0
						sawServerHealActive = false
					end
				end
				task.wait(0.25)
			end
		end)
	end
end

-- ==========================================
-- หมวด Pran: ระบบ Auto Eat (กินอาหารที่ปรุงสุกแล้วอัตโนมัติเมื่อหิว <= 60)
-- ==========================================
local autoEatTools = {}
do
	function autoEatTools.isCookedFoodTool(tool)
		if not tool or not tool:IsA("Tool") then
			return false
		end
		if tool:GetAttribute("Burnt") ~= nil then
			return false
		end
		local name = tostring(tool.Name or "")
		if string.find(string.lower(name), "burnt", 1, true) then
			return false
		end
		local cookedAttr = tool:GetAttribute("Cooked")
		if cookedAttr ~= nil and cookedAttr ~= false then
			return true
		end
		if string.sub(name, 1, 7) == "Cooked " then
			return true
		end
		return false
	end

	function autoEatTools.countCookedFood()
		local count = 0
		local function scan(container)
			if not container then return end
			for _, child in ipairs(container:GetChildren()) do
				if autoEatTools.isCookedFoodTool(child) then
					count += 1
				end
			end
		end
		scan(localPlayer.Character)
		scan(localPlayer:FindFirstChild("Backpack"))
		return count
	end

	function autoEatTools.findCookedFoodTool()
		local char = localPlayer.Character
		if char then
			for _, child in ipairs(char:GetChildren()) do
				if autoEatTools.isCookedFoodTool(child) then
					return child
				end
			end
		end
		local bp = localPlayer:FindFirstChild("Backpack")
		if bp then
			for _, child in ipairs(bp:GetChildren()) do
				if autoEatTools.isCookedFoodTool(child) then
					return child
				end
			end
		end
		return nil
	end

	function autoEatTools.startAutoEatLoop()
		task.spawn(function()
			while isRunning do
				if state.autoEatCooked and not killAuraEngaged and not isCharacterPossessed() then
					local hunger = tonumber(localPlayer:GetAttribute("Hunger")) or 100
					if hunger <= 60 then
						local char = localPlayer.Character
						local myHum = char and char:FindFirstChildOfClass("Humanoid")
						local foodTool = autoEatTools.findCookedFoodTool()
						if myHum and myHum.Health > 0 and foodTool then
							autoEatEngaged = true
							pcall(function()
								myHum:EquipTool(foodTool)
							end)
							task.wait(0.1)
							while isRunning
								and state.autoEatCooked
								and not killAuraEngaged
								and not isCharacterPossessed()
								and myHum.Parent
								and myHum.Health > 0
								and foodTool.Parent
								and (tonumber(localPlayer:GetAttribute("Hunger")) or 100) < 95
							do
								if foodTool.Parent ~= char then
									pcall(function()
										myHum:EquipTool(foodTool)
									end)
									task.wait(0.08)
								end
								pcall(function()
									foodTool:Activate()
								end)
								local waitEnd = os.clock() + 0.85
								while isRunning
									and state.autoEatCooked
									and not killAuraEngaged
									and not isCharacterPossessed()
									and foodTool.Parent
									and (tonumber(localPlayer:GetAttribute("Hunger")) or 100) < 95
									and os.clock() < waitEnd
								do
									task.wait(0.1)
								end
							end
							autoEatEngaged = false
						end
					end
				end
				task.wait(0.25)
			end
			autoEatEngaged = false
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
		local rootEv = ReplicatedStorage:FindFirstChild("FireLightingEvent")
		if rootEv and rootEv:IsA("RemoteEvent") then
			return rootEv
		end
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
		local antiKbBurstUntil = 0

		-- ดักจับ RagdollImpulse จากเซิร์ฟเวอร์ (RagdollClient จะยัด AssemblyLinearVelocity ใส่ทุกชิ้นส่วนนาน 0.5 วิ)
		pcall(function()
			local systems = ReplicatedStorage:FindFirstChild("Systems")
			local combat = systems and systems:FindFirstChild("Combat")
			local remotes = combat and combat:FindFirstChild("Remotes")
			local ragdollRem = remotes and remotes:FindFirstChild("RagdollImpulse")
			if ragdollRem and ragdollRem:IsA("RemoteEvent") then
				table.insert(connections, ragdollRem.OnClientEvent:Connect(function(targetModel)
					if isRunning and state.antiKnockback and targetModel == localPlayer.Character then
						antiKbBurstUntil = os.clock() + 0.72
					end
				end))
			end
		end)

		local function applyAntiKnockbackStep(char, myHum, myRoot)
			local isClimbing = (char:GetAttribute("Climbing") == true)
				or (char:GetAttribute("LadderSnap") == true)
				or (myHum:GetState() == Enum.HumanoidStateType.Climbing)
			local isDashing = (char:GetAttribute("Dashing") == true)
				or (char:GetAttribute("DashLock") == true)
				or (myRoot:FindFirstChild("DashVelocity") ~= nil)

			for _, child in ipairs(myRoot:GetChildren()) do
				if child:IsA("LinearVelocity") or child:IsA("BodyVelocity") or child:IsA("VectorForce") then
					if child.Name ~= "DashVelocity" and child.Name ~= "DashAttachment" then
						local att0 = (child:IsA("LinearVelocity") or child:IsA("VectorForce")) and child.Attachment0 or nil
						if not (att0 and att0.Name == "DashAttachment") then
							pcall(function()
								child:Destroy()
							end)
						end
					end
				end
			end

			if isDashing or isClimbing then
				return
			end

			local inBurst = (os.clock() < antiKbBurstUntil) or (char:GetAttribute("Ragdolled") == true)
			if inBurst then
				-- ล้างแรงกระเด็นทุกชิ้นส่วนของตัวละคร (กัน RagdollClient ยัดความเร็วใส่ Torso/Head/แขนขา)
				for _, part in ipairs(char:GetChildren()) do
					if part:IsA("BasePart") and not part.Anchored then
						local pVel = part.AssemblyLinearVelocity
						part.AssemblyLinearVelocity = Vector3.new(0, math.clamp(pVel.Y, -12, 0), 0)
						part.AssemblyAngularVelocity = Vector3.zero
					end
				end
			else
				local vel = myRoot.AssemblyLinearVelocity
				local horiz = Vector3.new(vel.X, 0, vel.Z)
				if horiz.Magnitude > 28 then
					local clamped = horiz.Unit * 22
					myRoot.AssemblyLinearVelocity = Vector3.new(clamped.X, vel.Y, clamped.Z)
				end
			end
		end

		-- รันบน Stepped (ก่อนคำนวณฟิสิกส์) และ Heartbeat (หลังคำนวณฟิสิกส์) สำหรับ Anti-Knockback
		table.insert(connections, RunService.Stepped:Connect(function()
			if not isRunning or not state.antiKnockback then return end
			local char = localPlayer.Character
			if not char then return end
			local myRoot = char:FindFirstChild("HumanoidRootPart")
			local myHum = char:FindFirstChildOfClass("Humanoid")
			if not myRoot or not myHum or myHum.Health <= 0 then
				return
			end
			if not isCharacterPossessed() then
				applyAntiKnockbackStep(char, myHum, myRoot)
			end
		end))

		-- รันซ้ำบน Heartbeat เพื่อหักล้าง RagdollClient ที่ยัดความเร็วหลัง Heartbeat
		table.insert(connections, RunService.Heartbeat:Connect(function()
			if not isRunning or not state.antiKnockback then return end
			local char = localPlayer.Character
			if not char then return end
			local myRoot = char:FindFirstChild("HumanoidRootPart")
			local myHum = char:FindFirstChildOfClass("Humanoid")
			if not myRoot or not myHum or myHum.Health <= 0 then
				return
			end
			if not isCharacterPossessed() then
				applyAntiKnockbackStep(char, myHum, myRoot)
			end
		end))
	end

	-- ระบบทำอาหารอัตโนมัติ (Auto Cook / Roast): พลิกด้านเมื่อสุก + หยิบเนื้อสุกทันทีไม่ให้ไหม้ + วางเนื้อดิบต่อเมื่ออยู่หน้าเตา
	local activeRoastSpot = nil
	local roastConfig = nil
	pcall(function()
		local systems = ReplicatedStorage:FindFirstChild("Systems")
		local crafting = systems and systems:FindFirstChild("Crafting")
		local rc = crafting and crafting:FindFirstChild("RoastConfig")
		if rc then
			local okRc, loaded = capGuard.req(rc)
			if okRc and type(loaded) == "table" then
				roastConfig = loaded
			end
		end
	end)

	local function getRoastActionRemote()
		local systems = ReplicatedStorage:FindFirstChild("Systems")
		local crafting = systems and systems:FindFirstChild("Crafting")
		local remotes = crafting and crafting:FindFirstChild("Remotes")
		local ra = remotes and remotes:FindFirstChild("RoastAction")
		if ra and ra:IsA("RemoteEvent") then
			return ra
		end
		return nil
	end

	local COOK_MEAT_SPECIES = { "Boar", "Deer", "Eagle", "Owl", "Peacock", "Rabbit", "Rooster", "Songbird" }
	local cookedBatches = 0
	local tookCurrentBatch = false
	survivalTools.setAutoCookSwitchUI = nil
	survivalTools.setAutoCookStatusUI = nil

	function survivalTools.resetAutoCookCounter()
		cookedBatches = 0
		tookCurrentBatch = false
	end

	function survivalTools.getRawMeatInventory()
		local counts = {}
		for _, sp in ipairs(COOK_MEAT_SPECIES) do
			counts[sp] = tonumber(localPlayer:GetAttribute("Meat_" .. sp)) or 0
		end
		local function scanTools(container)
			if not container then return end
			for _, c in ipairs(container:GetChildren()) do
				if c:IsA("Tool") and c:GetAttribute("Meat") ~= nil and c:GetAttribute("Cooked") == nil and c:GetAttribute("Burnt") == nil then
					local sp = tostring(c:GetAttribute("Meat"))
					if counts[sp] == nil then
						counts[sp] = tonumber(localPlayer:GetAttribute("Meat_" .. sp)) or 0
					end
					if counts[sp] <= 0 then
						counts[sp] = 1
					end
				end
			end
		end
		scanTools(localPlayer.Character)
		scanTools(localPlayer:FindFirstChild("Backpack"))

		local list = {}
		for sp, cnt in pairs(counts) do
			table.insert(list, { name = sp, count = cnt })
		end
		table.sort(list, function(a, b)
			return a.name < b.name
		end)
		return list
	end

	local function isMeatSpeciesSelected(species)
		if state.autoCookAllMeat then
			return true
		end
		return state.autoCookSpecies[tostring(species)] == true
	end

	local function updateCookSubtitle(customMsg, color)
		if survivalTools.setAutoCookStatusUI then
			survivalTools.setAutoCookStatusUI(customMsg, color)
		end
	end

	local function findSelectedRawMeatInfo()
		local inv = survivalTools.getRawMeatInventory()
		for _, item in ipairs(inv) do
			if item.count > 0 and isMeatSpeciesSelected(item.name) then
				return item.name, item.count
			end
		end
		return nil, 0
	end

	local function closeRoastPickerGui()
		for _, g in ipairs(playerGui:GetChildren()) do
			if g:IsA("ScreenGui") and g ~= screenGui and g ~= markerGui then
				for _, d in ipairs(g:GetDescendants()) do
					if d:IsA("TextLabel") and d.Text == "ROAST WHICH MEAT?" then
						pcall(function()
							g:Destroy()
						end)
						return
					end
				end
			end
		end
	end

	local function findNearbyRoastSpot(myPos)
		local bestSpot, bestDist = nil, 18
		for _, p in ipairs(CollectionService:GetTagged("RoastMeatPrompt")) do
			local spot = p.Parent
			if spot and spot:GetAttribute("Built") == true then
				local pPos = getPromptWorldPos(p)
				if pPos then
					local dist = (pPos - myPos).Magnitude
					if dist < bestDist then
						bestDist = dist
						bestSpot = spot
					end
				end
			end
		end
		return bestSpot
	end

	local currentBatchSize = 1

	local function bindRoastRemote()
		local ra = getRoastActionRemote()
		if not ra then return end
		table.insert(connections, ra.OnClientEvent:Connect(function(action, spot)
			if not isRunning then return end
			if action == "Start" and typeof(spot) == "Instance" then
				activeRoastSpot = spot
				tookCurrentBatch = false
				currentBatchSize = math.max(1, tonumber(spot:GetAttribute("RoastCount")) or 1)
				closeRoastPickerGui()
			elseif action == "End" then
				activeRoastSpot = nil
				if state.autoCook and tookCurrentBatch then
					tookCurrentBatch = false
					cookedBatches += currentBatchSize
					local targetTotal = tonumber(state.autoCookCount) or 1
					if not state.autoCookLoop and cookedBatches >= targetTotal then
						state.autoCook = false
						if survivalTools.setAutoCookSwitchUI then
							survivalTools.setAutoCookSwitchUI(false)
						end
						updateCookSubtitle(string.format("Done! Cooked %d/%d", cookedBatches, targetTotal), Color3.fromRGB(115, 225, 150))
					else
						local tag = state.autoCookLoop and string.format("Loop • Cooked %d", cookedBatches) or string.format("Cooked %d/%d", cookedBatches, targetTotal)
						updateCookSubtitle(tag, Color3.fromRGB(147, 197, 253))
					end
				end
			end
		end))
	end

	local function startAutoCookLoop()
		task.spawn(function()
			local lastFlipAt = 0
			local lastTakeAt = 0
			local lastPutAt = 0

			while isRunning do
				if not state.autoCook then
					task.wait(0.25)
					continue
				end

				local ra = getRoastActionRemote()
				if not ra or not roastConfig then
					task.wait(0.5)
					continue
				end

				local spot = activeRoastSpot
				if spot and spot.Parent then
					local now = os.clock()
					local sides = tonumber(roastConfig.Sides) or 2
					local facingSide = 1
					if type(roastConfig.FacingSide) == "function" then
						local okF, fs = capGuard.call(roastConfig.FacingSide, spot:GetAttribute("RoastAngle") or 0)
						if okF and tonumber(fs) then facingSide = tonumber(fs) end
					end
					local heats = {}
					for i = 1, sides do
						heats[i] = tonumber(spot:GetAttribute("RoastHeat" .. i)) or 0
					end
					local result = nil
					if type(roastConfig.Result) == "function" then
						local okR, r = capGuard.call(roastConfig.Result, heats)
						if okR then result = r end
					end
					local facingState = "Raw"
					if type(roastConfig.SideState) == "function" then
						local okSt, st = capGuard.call(roastConfig.SideState, heats[facingSide] or 0)
						if okSt and type(st) == "string" then facingState = st end
					end
					local spName = tostring(spot:GetAttribute("RoastSpecies") or "Meat")
					local bCnt = math.max(1, tonumber(spot:GetAttribute("RoastCount")) or currentBatchSize)

					if result == "Cooked" or result == "Burnt" then
						if now - lastTakeAt >= 0.4 then
							lastTakeAt = now
							tookCurrentBatch = true
							updateCookSubtitle(string.format("Taking %s x%d...", spName, bCnt), Color3.fromRGB(115, 225, 150))
							pcall(function()
								ra:FireServer("Take")
							end)
						end
					elseif facingState == "Cooked" or facingState == "Burnt" then
						local flipCd = (tonumber(roastConfig.FlipCooldown) or 0.5) + 0.15
						if now - lastFlipAt >= flipCd then
							lastFlipAt = now
							updateCookSubtitle(string.format("Flipping %s x%d...", spName, bCnt), Color3.fromRGB(245, 205, 110))
							pcall(function()
								ra:FireServer("Flip")
							end)
						end
					else
						local prog = state.autoCookLoop and string.format("Roasting %s x%d (Total: %d)", spName, bCnt, cookedBatches)
							or string.format("Roasting %s x%d (%d/%d)", spName, bCnt, cookedBatches, tonumber(state.autoCookCount) or 1)
						updateCookSubtitle(prog, Color3.fromRGB(245, 205, 110))
					end
					task.wait(0.1)
				else
					local targetTotal = tonumber(state.autoCookCount) or 1
					if not state.autoCookLoop and cookedBatches >= targetTotal then
						state.autoCook = false
						if survivalTools.setAutoCookSwitchUI then
							survivalTools.setAutoCookSwitchUI(false)
						end
						updateCookSubtitle(string.format("Done! Cooked %d/%d", cookedBatches, targetTotal), Color3.fromRGB(115, 225, 150))
						task.wait(0.25)
						continue
					end

					-- สั่งย่างตรงผ่าน RoastAction:FireServer("StartWith", { spot, species, count }) ไม่ต้องเปิดหน้าต่าง ROAST WHICH MEAT!
					local now = os.clock()
					if now - lastPutAt >= 1.1 and not isCharacterPossessed() and not killAuraEngaged then
						local fireBox = workspace:FindFirstChild("UpTreeFireBox")
						local char = localPlayer.Character
						local myHum = char and char:FindFirstChildOfClass("Humanoid")
						local myRoot = char and char:FindFirstChild("HumanoidRootPart")
						if fireBox and fireBox:GetAttribute("Lit") == true and myHum and myHum.Health > 0 and myRoot then
							local roastSpot = findNearbyRoastSpot(myRoot.Position)
							if roastSpot then
								local spName, owned = findSelectedRawMeatInfo()
								if spName and owned > 0 then
									local maxBatch = tonumber(roastConfig.MaxBatch) or 10
									local wantCount = state.autoCookLoop and math.min(maxBatch, owned)
										or math.min(maxBatch, owned, math.max(1, targetTotal - cookedBatches))
									lastPutAt = now
									closeRoastPickerGui()
									currentBatchSize = wantCount
									updateCookSubtitle(string.format("Starting %s x%d...", spName, wantCount), Color3.fromRGB(147, 197, 253))
									pcall(function()
										ra:FireServer("StartWith", {
											spot = roastSpot,
											species = spName,
											count = wantCount,
										})
									end)
								else
									updateCookSubtitle("No selected raw meat left", Color3.fromRGB(245, 145, 130))
								end
							end
						end
					end
					task.wait(0.25)
				end
			end
		end)
	end

	function survivalTools.startAll()
		bindFireLightingRemote()
		startFireLightingLoop()
		startPossessionLoop()
		bindPhysicsProtections()
		bindRoastRemote()
		startAutoCookLoop()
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
			local okWc, loaded = capGuard.req(wc)
			if okWc and type(loaded) == "table" then
				worldConfig = loaded
			end
		end
		local ghosts = systems and systems:FindFirstChild("Ghosts")
		local gsc = ghosts and ghosts:FindFirstChild("GhostSpawnConfig")
		if gsc then
			local okGsc, loaded = capGuard.req(gsc)
			if okGsc and type(loaded) == "table" then
				ghostSpawnConfig = loaded
			end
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
	local secondLifeTriggered = false
	local charSpawnedAt = os.clock()
	local stopAllFarmsForExtract

	local function hasSecondLifeAttr(inst)
		if not inst or not inst.GetAttributes then
			return false
		end
		for k, v in pairs(inst:GetAttributes()) do
			local lk = string.lower(tostring(k))
			if (string.find(lk, "secondlife", 1, true) or string.find(lk, "second_life", 1, true) or string.find(lk, "invuln", 1, true))
				and not string.find(lk, "owned", 1, true)
				and not string.find(lk, "equip", 1, true)
				and not string.find(lk, "drop", 1, true)
			then
				if v == true or (type(v) == "number" and v > 0) then
					return true
				end
			end
		end
		return false
	end

	local function fireImmediateExitVoteIfEnabled()
		if not isRunning or not state.autoExitOnSecondLife or currentZone ~= "Pran" then
			return
		end
		local ev = getExitVoteRemote()
		local now = os.clock()
		if ev and not exitVoteState.voted and not exitVoteState.leaving and (now - lastVoteSentAt >= 1.5) then
			lastVoteSentAt = now
			pcall(function()
				ev:FireServer("Vote")
			end)
		end
	end

	local function markSecondLifeTriggered()
		if currentZone ~= "Pran" or secondLifeTriggered then
			return
		end
		secondLifeTriggered = true
		if state.autoExitOnSecondLife then
			stopAllFarmsForExtract()
			fireImmediateExitVoteIfEnabled()
		end
	end

	local function watchCharacterForSecondLife(char)
		if not char then
			return
		end
		charSpawnedAt = os.clock()
		local hum = char:FindFirstChildOfClass("Humanoid") or char:WaitForChild("Humanoid", 5)
		if not hum or not isRunning then
			return
		end
		local prevHp = hum.Health
		local hitZeroAt = nil

		table.insert(connections, hum.HealthChanged:Connect(function(newHp)
			if not isRunning or currentZone ~= "Pran" then
				prevHp = newHp
				return
			end
			local maxHp = math.max(1, hum.MaxHealth)
			local now = os.clock()
			if newHp <= 1.0 then
				hitZeroAt = now
			else
				local ratio = newHp / maxHp
				local nearThirty = (ratio >= 0.24 and ratio <= 0.36)
				-- สัญญาณ 1: เลือดตกถึง <= 1 แล้วเด้งกลับมา ~30% ทันทีภายใน 1.2 วิ
				if hitZeroAt and (now - hitZeroAt) <= 1.2 and nearThirty then
					markSecondLifeTriggered()
				-- สัญญาณ 2: เลือดต่ำกว่า 22% แล้วเด้งขึ้นทีเดียว >= 12% มาที่ ~30% โดยไม่ได้กินอาหาร
				elseif not autoEatEngaged and prevHp > 0 and prevHp < (maxHp * 0.22) and (newHp - prevHp) >= (maxHp * 0.12) and nearThirty then
					markSecondLifeTriggered()
				end
			end
			prevHp = newHp
		end))

		-- สัญญาณ 3: ได้รับ ForceField อมตะ 3 วิหลังเกิดไปแล้ว > 6 วิ ในขณะที่เลือดต่ำ
		table.insert(connections, char.ChildAdded:Connect(function(child)
			if not isRunning or currentZone ~= "Pran" then
				return
			end
			if child:IsA("ForceField") and (os.clock() - charSpawnedAt) > 6 then
				local h = char:FindFirstChildOfClass("Humanoid")
				if h and h.MaxHealth > 0 and h.Health < (h.MaxHealth * 0.55) then
					markSecondLifeTriggered()
				end
			end
		end))
	end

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
			local ok, bossName = capGuard.call(ghostSpawnConfig.BossFor, dayNum)
			if ok and type(bossName) == "string" and bossName ~= "" then
				return bossName
			end
		end
		return nil
	end

	local function isPretaOrSamingName(name)
		if type(name) ~= "string" then
			return false
		end
		local lower = string.lower(name)
		return string.find(lower, "preta", 1, true) ~= nil
			or string.find(lower, "sueasaming", 1, true) ~= nil
			or string.find(lower, "suea saming", 1, true) ~= nil
			or string.find(lower, "saming", 1, true) ~= nil
	end

	local function hasActiveBoss()
		local foundBoss, bossName = false, nil
		forEachAliveMonster(function(model)
			if not isTigerAnimalModel(model) and isPretaOrSamingName(model.Name) then
				foundBoss = true
				bossName = model.Name
				return false
			end
			return true
		end)
		return foundBoss, bossName
	end

	local function hasActiveFlyingGhost()
		local foundFlying, flyName = false, nil
		forEachAliveMonster(function(model, hum)
			local lowerName = string.lower(model.Name)
			local isFlying = string.find(lowerName, "kahuk", 1, true) ~= nil
				or string.find(lowerName, "krasue", 1, true) ~= nil
				or model:GetAttribute("FlapAnchor") ~= nil
				or model:GetAttribute("FlapPeriod") ~= nil
				or hum:GetAttribute("FlapAnchor") ~= nil
				or hum:GetAttribute("FlapPeriod") ~= nil
			if isFlying then
				foundFlying = true
				flyName = model.Name
				return false
			end
			return true
		end)
		return foundFlying, flyName
	end

	function worldSystem.formatCountdown(sec)
		local s = math.max(0, math.floor(tonumber(sec) or 0))
		local m = math.floor(s / 60)
		local r = s % 60
		return string.format("%02d:%02d", m, r)
	end

	function worldSystem.getSnapshot()
		local wf = getWorldFolder()
		local day = ((wf and tonumber(wf:GetAttribute("WorldDay"))) or 0) + 1
		local dayMin = (wf and tonumber(wf:GetAttribute("DayMin"))) or 4
		local nightMin = (wf and tonumber(wf:GetAttribute("NightMin"))) or 3
		local dayVariant = (wf and wf:GetAttribute("DayVariant")) or "Clear"
		local rawNightVariant = (wf and wf:GetAttribute("NightVariant")) or "Normal"
		local isBloodMoon = (wf and wf:GetAttribute("BloodMoon") == true) or (tostring(rawNightVariant) == "BloodMoon")
		local nightVariant = isBloodMoon and "BloodMoon" or rawNightVariant

		local dawn = (worldConfig and tonumber(worldConfig.Dawn)) or 6
		local dusk = (worldConfig and tonumber(worldConfig.Dusk)) or 18
		local hour = dawn
		if wf and worldConfig and type(worldConfig.Now) == "function" then
			local ok, h = capGuard.call(worldConfig.Now, wf)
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
			bloodMoon = isBloodMoon == true,
			tonightBoss = tonightBoss,
			nextBossDay = nextBossDay,
			nextBossName = nextBossName,
			forecast = forecast,
			exitState = exitVoteState,
			lastTriggerReason = lastTriggerReason,
		}
	end

	farmBusy.getIsDay = function()
		local s = worldSystem.getSnapshot()
		return s and (s.isDay == true)
	end

	stopAllFarmsForExtract = function()
		state.autoFarmAnimals = false
		state.autoFarmMonsters = false
		state.autoFarmBandits = false
		state.autoFarmBosses = false
		state.autoOpenChests = false
		state.autoDigChests = false
		state.digTimeMode = "All"
		state.autoOpenChests = false
		state.chestTimeMode = "All"
		state.chestTierFilter = { [1] = true, [2] = true, [3] = true }
		state.autoFarmBandits = false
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
			if snap.tonightBoss and isPretaOrSamingName(snap.tonightBoss) and snap.isDay and snap.secondsToTransition <= 45 then
				return string.format("Pre-Boss (%s in %s)", snap.tonightBoss, worldSystem.formatCountdown(snap.secondsToTransition))
			end
		end

		if state.autoExitOnBloodMoon then
			if (snap.bloodMoon == true or snap.nightVariant == "BloodMoon") and (not snap.isDay or snap.secondsToTransition <= 30) then
				return "BloodMoon Detected"
			end
		end

		if state.autoExitOnSecondLife then
			if not secondLifeTriggered then
				local char = localPlayer.Character
				local hum = char and char:FindFirstChildOfClass("Humanoid")
				if hasSecondLifeAttr(localPlayer) or hasSecondLifeAttr(char) or hasSecondLifeAttr(hum) then
					secondLifeTriggered = true
				end
			end
			if secondLifeTriggered then
				return "Second Life Triggered!"
			end
		end

		if state.autoExitOnOutOfAmmo then
			local EXIT_AMMO_ATTR = {
				["Rifle Ammo"] = { attr = "Ammo_Rifle", short = "Rifle" },
				["Shotgun Shells"] = { attr = "Ammo_Shells", short = "Shotgun" },
				["Pistol Ammo"] = { attr = "Ammo_Pistol", short = "Pistol" },
			}
			local info = EXIT_AMMO_ATTR[state.autoExitAmmoType] or EXIT_AMMO_ATTR["Rifle Ammo"]
			local rawReserve = localPlayer:GetAttribute(info.attr)
			local ammoLoaded = (localPlayer:GetAttribute("DL_Ammo") == true) or (rawReserve ~= nil)
			if ammoLoaded then
				local reserve = tonumber(rawReserve) or 0
				if reserve <= 0 then
					local magLeft = 0
					local function scanMag(container)
						if not container then return end
						for _, t in ipairs(container:GetChildren()) do
							if t:IsA("Tool") and gunCombat.isGun(t) then
								local isDuo = gunCombat.isDuoGun(t)
								local cfg = gunCombat.getConfig(t.Name)
								local tAttr = isDuo and "Ammo_Pistol" or (cfg and cfg.AmmoAttr or "Ammo_Rifle")
								if tAttr == info.attr then
									local m = tonumber(t:GetAttribute("Mag"))
									if m == nil then
										m = (cfg and tonumber(cfg.MagSize)) or (isDuo and 32 or 2)
									end
									if m > magLeft then magLeft = m end
								end
							end
						end
					end
					scanMag(localPlayer.Character)
					scanMag(localPlayer:FindFirstChildOfClass("Backpack"))
					if magLeft <= 0 then
						return string.format("Out of %s Ammo!", info.short)
					end
				end
			end
		end

		return nil
	end

	function worldSystem.requestExitVoteNow()
		local ev = getExitVoteRemote()
		if not ev then
			return false, exitVoteState
		end
		pcall(function()
			ev:FireServer("Vote")
		end)
		return true, exitVoteState
	end

	function worldSystem.getExitVoteState()
		return exitVoteState
	end

	function worldSystem.startAll()
		if localPlayer.Character then
			task.spawn(watchCharacterForSecondLife, localPlayer.Character)
		end
		table.insert(connections, localPlayer.CharacterAdded:Connect(function(ch)
			if isRunning then
				task.spawn(watchCharacterForSecondLife, ch)
			end
		end))

		-- สัญญาณ 4: ข้อความแจ้งเตือน "Second Life" บน PlayerGui (ไม่นับ UI ของ PranHub เอง)
		local pGui = localPlayer:FindFirstChildOfClass("PlayerGui")
		if pGui then
			table.insert(connections, pGui.DescendantAdded:Connect(function(desc)
				if not isRunning or currentZone ~= "Pran" or secondLifeTriggered then
					return
				end
				if desc:IsA("TextLabel") then
					local sg = desc:FindFirstAncestorOfClass("ScreenGui")
					if sg and (sg == screenGui or sg == markerGui) then
						return
					end
					local txt = string.lower(tostring(desc.Text or ""))
					if string.find(txt, "second life", 1, true) then
						markSecondLifeTriggered()
					end
				end
			end))
		end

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
			local wasExtractTriggered = false
			worldSystem.isExtractActive = function()
				return wasExtractTriggered or exitVoteState.voted == true or exitVoteState.leaving == true
			end
			while isRunning do
				local reason = evaluateAutoExtract()
				if reason then
					lastTriggerReason = reason
					if not wasExtractTriggered then
						wasExtractTriggered = true
						stopAllFarmsForExtract()
					end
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
				else
					wasExtractTriggered = false
				end
				task.wait(0.5)
			end
		end)
	end
end

-- ==========================================
-- ระบบขึ้นห้างและนอนตอนกลางคืน (Treehouse & Auto Sleep)
-- ==========================================
do
	sleepSystem.isBusy = false
	sleepSystem.manualMode = nil -- nil | "up" | "down"
	sleepSystem.statusText = "Idle"
	sleepSystem.statusColor = nil
	sleepSystem.onAutoSleepChanged = nil

	local MAX_SLEEPS_PER_RUN = 4
	local sleepRun = { jobId = game.JobId, count = 0, limitReached = false, lastCountedAt = 0 }
	pcall(function()
		if type(runtimeEnv) == "table" then
			if type(runtimeEnv[ENV_SLEEPRUN_KEY]) == "table" and runtimeEnv[ENV_SLEEPRUN_KEY].jobId == game.JobId then
				sleepRun = runtimeEnv[ENV_SLEEPRUN_KEY]
			else
				runtimeEnv[ENV_SLEEPRUN_KEY] = sleepRun
			end
		end
	end)

	local function recordSleepUsed()
		local now = os.clock()
		if (now - (sleepRun.lastCountedAt or 0)) < 15 then
			return
		end
		sleepRun.lastCountedAt = now
		sleepRun.count = math.min(MAX_SLEEPS_PER_RUN, (sleepRun.count or 0) + 1)
		if sleepRun.count >= MAX_SLEEPS_PER_RUN then
			sleepRun.limitReached = true
		end
	end

	local function isSleepLimitReached()
		return sleepRun.limitReached == true or (sleepRun.count or 0) >= MAX_SLEEPS_PER_RUN
	end

	local function findRifleTool()
		local function isRifleCandidate(t)
			if not t or not t:IsA("Tool") then return false end
			if not gunCombat.isGun(t) or gunCombat.isDuoGun(t) then return false end
			local ln = string.lower(t.Name)
			if string.find(ln, "rifle", 1, true) ~= nil then
				return true
			end
			local cfg = gunCombat.getConfig(t.Name)
			return type(cfg) == "table" and cfg.AmmoAttr == "Ammo_Rifle"
		end
		local char = localPlayer.Character
		if char then
			for _, c in ipairs(char:GetChildren()) do
				if isRifleCandidate(c) then return c end
			end
		end
		local bp = localPlayer:FindFirstChildOfClass("Backpack")
		if bp then
			for _, c in ipairs(bp:GetChildren()) do
				if isRifleCandidate(c) then return c end
			end
		end
		return nil
	end

	local manualToken = 0
	local autoLoopBusy = false

	local function setBusy(busy)
		local nextVal = (busy == true)
		if sleepSystem.isBusy ~= nextVal then
			sleepSystem.isBusy = nextVal
		end
	end

	local function setSleepStatus(msg, color)
		sleepSystem.statusText = msg or "Idle"
		sleepSystem.statusColor = color
		if setPranStatus and sleepSystem.isBusy and msg and msg ~= "Idle" then
			setPranStatus("Sleep: " .. msg, color or Color3.fromRGB(134, 239, 172))
		end
	end

	local function getObjPos(inst)
		if not inst then return nil end
		if inst:IsA("BasePart") then
			return inst.Position
		end
		if inst:IsA("Model") then
			local ok, cf = pcall(function() return inst:GetPivot() end)
			if ok and typeof(cf) == "CFrame" then
				return cf.Position
			end
		end
		return nil
	end

	local function getSleepRemote()
		local systems = ReplicatedStorage:FindFirstChild("Systems")
		return systems and systems:FindFirstChild("Sleep")
	end

	local function getSleepSpot()
		return workspace:FindFirstChild("SleepSpot")
	end

	local function getSleepSpotY()
		local sp = getSleepSpot()
		local pos = getObjPos(sp)
		return (pos and pos.Y) or 167.6
	end

	local function isOnTreehouse(root)
		return root ~= nil and root.Parent ~= nil and root.Position.Y >= (getSleepSpotY() - 15)
	end

	local function isSleeping()
		return localPlayer:GetAttribute("Sleeping") == true
	end

	local function isCancelled(cancelCheckFn)
		return (not isRunning) or (type(cancelCheckFn) == "function" and cancelCheckFn() == true)
	end

	local function getAliveChar()
		local char = localPlayer.Character
		local myHum = char and char:FindFirstChildOfClass("Humanoid")
		local myRoot = char and char:FindFirstChild("HumanoidRootPart")
		if not myHum or myHum.Health <= 0 or not myRoot then
			return nil, nil, nil
		end
		return char, myHum, myRoot
	end

	local LADDER_STEP_NAME = RUN_TAG .. "_LadderClimb"

	local function setLadderClimbDrive(dir)
		pcall(function()
			RunService:UnbindFromRenderStep(LADDER_STEP_NAME)
		end)
		if not dir then
			local _, h = getAliveChar()
			if h then
				h.AutoRotate = true
				h:Move(Vector3.zero, false)
			end
			return
		end
		RunService:BindToRenderStep(LADDER_STEP_NAME, Enum.RenderPriority.Character.Value + 5, function()
			if not isRunning then
				pcall(function()
					RunService:UnbindFromRenderStep(LADDER_STEP_NAME)
				end)
				return
			end
			local _, h, r = getAliveChar()
			if not h or not r or r.Anchored then
				return
			end
			h.AutoRotate = false
			r.CFrame = CFrame.new(r.Position, r.Position + Vector3.new(0, 0, -1))
			h:Move(dir, false)
		end)
	end

	local function triggerSleepPrompt(prompt, cancelCheckFn)
		if not prompt or not prompt.Parent or not prompt:IsA("ProximityPrompt") then
			return false
		end
		-- ใช้ fireproximityprompt ก่อนเสมอ (ทำงานแน่นอนแม้กล้องไม่ได้หันตรงหน้าปุ่ม)
		if type(fireproximityprompt) == "function" then
			local ok = pcall(fireproximityprompt, prompt)
			if ok then
				return true
			end
		end
		local hold = tonumber(prompt.HoldDuration) or 0
		local started = pcall(function()
			prompt:InputHoldBegin()
		end)
		if started then
			local t0 = os.clock()
			local waitDur = hold + 0.15
			while not isCancelled(cancelCheckFn) and prompt.Parent and (os.clock() - t0) < waitDur do
				task.wait(0.05)
			end
			pcall(function()
				prompt:InputHoldEnd()
			end)
			return true
		end
		return false
	end

	local function walkToTargetPos(destPos, stopDist, timeoutSec, cancelCheckFn, statusPrefix)
		local char, myHum, myRoot = getAliveChar()
		if not char then
			return false
		end
		suspendShiftLockForFarm()

		local ctx = {}
		local deadline = os.clock() + (timeoutSec or 60)
		local reached = false

		myHum:MoveTo(destPos)

		while not isCancelled(cancelCheckFn) and os.clock() < deadline do
			char, myHum, myRoot = getAliveChar()
			if not char then
				break
			end

			if isCharacterPossessed() or isCharacterRagdolled(char, myHum) then
				setGameSprinting(false)
				task.wait(0.15)
				continue
			end

			local toTarget = destPos - myRoot.Position
			local dist = toTarget.Magnitude
			local flatDist = Vector3.new(toTarget.X, 0, toTarget.Z).Magnitude

			if dist <= stopDist or (flatDist <= stopDist and math.abs(toTarget.Y) <= 6) then
				reached = true
				break
			end

			if statusPrefix then
				setSleepStatus(string.format("%s (%dm)...", statusPrefix, math.floor(dist)), Color3.fromRGB(245, 205, 110))
			end

			stepChaseMovement(ctx, char, myHum, myRoot, destPos, nil, stopDist)
			task.wait(0.05)
		end

		setGameSprinting(false)
		char, myHum, myRoot = getAliveChar()
		if myHum and myRoot then
			myHum:MoveTo(myRoot.Position)
		end

		return reached
	end

	function sleepSystem.isOnTreehouse()
		local _, _, myRoot = getAliveChar()
		return isOnTreehouse(myRoot)
	end

	function sleepSystem.isSleeping()
		return isSleeping()
	end

	function sleepSystem.walkUpToTreehouse(cancelCheckFn)
		if currentZone ~= "Pran" then
			setSleepStatus("Forest Only", Color3.fromRGB(148, 163, 184))
			return false
		end

		local _, myHum, myRoot = getAliveChar()
		if not myRoot then
			setSleepStatus("Character not ready", Color3.fromRGB(245, 130, 125))
			return false
		end

		if isOnTreehouse(myRoot) then
			setSleepStatus("On Treehouse", Color3.fromRGB(16, 185, 129))
			return true
		end

		local FALLBACK_LADDER_BASE_POS = Vector3.new(3213.8, 61.0, 103.5)
		local ladderBase = workspace:FindFirstChild("LadderPromptBase")
		local basePos = getObjPos(ladderBase)
		local prompt = ladderBase and (ladderBase:FindFirstChild("LadderPrompt") or ladderBase:FindFirstChildOfClass("ProximityPrompt"))

		-- รองรับ StreamingEnabled: ถ้าอยู่ไกลห้างจน LadderPromptBase ถูกซ่อน ให้เดินมุ่งหน้าไปฝั่งหน้าบันได (+Z) ก่อนจนโหลดเข้ามา
		if not ladderBase or not basePos or not prompt then
			local approachPos = Vector3.new(FALLBACK_LADDER_BASE_POS.X, FALLBACK_LADDER_BASE_POS.Y, FALLBACK_LADDER_BASE_POS.Z + 14)
			local upTree = workspace:FindFirstChild("UpTree")
			local upPos = getObjPos(upTree)
			if upPos then
				approachPos = Vector3.new(upPos.X, 61.0, upPos.Z + 36)
			end
			walkToTargetPos(approachPos, 35, 180, function()
				if isCancelled(cancelCheckFn) then return true end
				local lb = workspace:FindFirstChild("LadderPromptBase")
				if lb and (lb:FindFirstChild("LadderPrompt") or lb:FindFirstChildOfClass("ProximityPrompt")) then
					return true
				end
				return false
			end, "Walking to Treehouse")
			if isCancelled(cancelCheckFn) then
				return false
			end
			ladderBase = workspace:FindFirstChild("LadderPromptBase")
			basePos = getObjPos(ladderBase)
			prompt = ladderBase and (ladderBase:FindFirstChild("LadderPrompt") or ladderBase:FindFirstChildOfClass("ProximityPrompt"))
			if not ladderBase or not basePos or not prompt then
				setSleepStatus("Ladder base not found", Color3.fromRGB(245, 130, 125))
				return false
			end
		end

		for _ = 1, 3 do
			if isCancelled(cancelCheckFn) then
				return false
			end
			_, myHum, myRoot = getAliveChar()
			if not myRoot then
				return false
			end
			if isOnTreehouse(myRoot) then
				setSleepStatus("On Treehouse", Color3.fromRGB(16, 185, 129))
				return true
			end

			basePos = getObjPos(ladderBase) or basePos

			-- อ้อมลำต้นห้างใหญ่ไปตั้งหลักด้านหน้าบันได (+Z) เสมอ (กันติดรากต้นไม้และกันปีนบันไดจากด้านหลัง)
			if myRoot.Position.Z < (basePos.Z + 3.5) then
				local sideX = (myRoot.Position.X < basePos.X) and (basePos.X - 36) or (basePos.X + 36)
				if myRoot.Position.Z < (basePos.Z - 4) and math.abs(myRoot.Position.X - basePos.X) < 30 then
					local outSide = Vector3.new(sideX, basePos.Y, math.clamp(myRoot.Position.Z, basePos.Z - 40, basePos.Z - 12))
					walkToTargetPos(outSide, 7.0, 25, cancelCheckFn, "Going around Treehouse")
					if isCancelled(cancelCheckFn) then return false end
				end
				local southClear = Vector3.new(sideX, basePos.Y, basePos.Z + 12)
				walkToTargetPos(southClear, 7.0, 30, cancelCheckFn, "Going to Ladder Front")
				if isCancelled(cancelCheckFn) then return false end
			end

			-- จุดตั้งหลักหน้าบันได (+Z) แล้วค่อยเดินตรงเข้าหาบันไดจากด้านหน้าเท่านั้น
			local frontStage = Vector3.new(basePos.X, basePos.Y, basePos.Z + 6.5)
			_, myHum, myRoot = getAliveChar()
			if myRoot and (myRoot.Position.Z < basePos.Z + 3.0 or math.abs(myRoot.Position.X - basePos.X) > 4.5) then
				walkToTargetPos(frontStage, 3.8, 35, cancelCheckFn, "Aligning Ladder Front")
				if isCancelled(cancelCheckFn) then return false end
			end

			local reached = walkToTargetPos(basePos, 4.2, 30, cancelCheckFn, "Walking to Ladder")
			if not reached or isCancelled(cancelCheckFn) then
				return false
			end

			-- หันหน้าเข้าหาบันได (-Z) ก่อนกดจับบันได
			_, myHum, myRoot = getAliveChar()
			if myRoot and myRoot.Parent then
				myRoot.CFrame = CFrame.lookAt(myRoot.Position, Vector3.new(basePos.X, myRoot.Position.Y, basePos.Z - 5))
			end
			task.wait(0.1)
			setSleepStatus("Grabbing ladder...", Color3.fromRGB(147, 197, 253))
			triggerSleepPrompt(prompt, cancelCheckFn)

			-- รอให้ LadderSnap ยึดและปลด Anchored ก่อนเริ่มปีนขึ้นตาม TrussPart (-Z)
			local ancWait = os.clock()
			while not isCancelled(cancelCheckFn) and (os.clock() - ancWait) < 1.5 do
				_, myHum, myRoot = getAliveChar()
				if myRoot and not myRoot.Anchored and (os.clock() - ancWait) >= 0.45 then
					break
				end
				task.wait(0.05)
			end

			local sleepSpotY = (getObjPos(getSleepSpot()) or Vector3.new(0, 167.6, 0)).Y
			local climbStart = os.clock()
			local lastY = myRoot and myRoot.Position.Y or 61
			local lastYTime = climbStart
			setGameSprinting(false)
			-- ขับการปีนทุกเฟรมหลัง ControlModule (RenderPriority 305) เพื่อไม่ให้ ControlModule รีเซ็ต MoveDirection เป็น 0
			setLadderClimbDrive(Vector3.new(0, 0, -1))

			while not isCancelled(cancelCheckFn) and (os.clock() - climbStart) < 20 do
				_, myHum, myRoot = getAliveChar()
				if not myHum or not myRoot then
					break
				end
				local curY = myRoot.Position.Y
				if curY >= sleepSpotY - 2.0 then
					-- ถึงขอบบนห้างแล้ว -> ปิดตัวขับบันไดแล้วเดินเข้าพื้นห้าง (-Z) ให้พ้นช่องบันได
					setLadderClimbDrive(nil)
					myHum:MoveTo(Vector3.new(3213.8, sleepSpotY + 1.0, 91.5))
					task.wait(0.8)
					if myHum.Parent and myRoot.Parent then
						myHum:MoveTo(myRoot.Position)
					end
					if isOnTreehouse(myRoot) then
						setSleepStatus("On Treehouse", Color3.fromRGB(16, 185, 129))
						return true
					end
					break
				end

				setSleepStatus(string.format("Climbing up (Y: %d / %d)...", math.floor(curY), math.floor(sleepSpotY)), Color3.fromRGB(147, 197, 253))

				if curY > lastY + 1.2 then
					lastY = curY
					lastYTime = os.clock()
				elseif (os.clock() - lastYTime) > 3.5 and curY < 70 then
					break
				end
				task.wait(0.08)
			end

			setLadderClimbDrive(nil)
			if myRoot and isOnTreehouse(myRoot) then
				setSleepStatus("On Treehouse", Color3.fromRGB(16, 185, 129))
				return true
			end
			task.wait(0.25)
		end

		_, _, myRoot = getAliveChar()
		if myRoot and isOnTreehouse(myRoot) then
			setSleepStatus("On Treehouse", Color3.fromRGB(16, 185, 129))
			return true
		end
		setSleepStatus("Climb up failed", Color3.fromRGB(245, 130, 125))
		return false
	end

	function sleepSystem.climbDownFromTreehouse(cancelCheckFn)
		if currentZone ~= "Pran" then
			setSleepStatus("Forest Only", Color3.fromRGB(148, 163, 184))
			return false
		end

		local _, myHum, myRoot = getAliveChar()
		if not myRoot then
			setSleepStatus("Character not ready", Color3.fromRGB(245, 130, 125))
			return false
		end

		if not isOnTreehouse(myRoot) then
			setSleepStatus("On Ground", Color3.fromRGB(16, 185, 129))
			return true
		end

		local ladderTop = workspace:FindFirstChild("LadderPromptTop")
		local topPos = getObjPos(ladderTop)
		local prompt = ladderTop and (ladderTop:FindFirstChild("LadderPrompt") or ladderTop:FindFirstChildOfClass("ProximityPrompt"))
		if not ladderTop or not topPos or not prompt then
			setSleepStatus("Ladder top not found", Color3.fromRGB(245, 130, 125))
			return false
		end

		for _ = 1, 3 do
			if isCancelled(cancelCheckFn) then
				return false
			end
			_, myHum, myRoot = getAliveChar()
			if not myRoot then
				return false
			end
			if not isOnTreehouse(myRoot) then
				setSleepStatus("On Ground", Color3.fromRGB(16, 185, 129))
				return true
			end

			topPos = getObjPos(ladderTop) or topPos
			local reached = walkToTargetPos(topPos, 5.0, 25, cancelCheckFn, "Walking to Ladder Top")
			if not reached or isCancelled(cancelCheckFn) then
				return false
			end

			task.wait(0.1)
			setSleepStatus("Grabbing ladder top...", Color3.fromRGB(147, 197, 253))
			triggerSleepPrompt(prompt, cancelCheckFn)

			-- รอให้ LadderSnap ปลด Anchored ก่อน (ห้ามส่ง Move +Z ตอนยัง Anchored ไม่งั้นเกมจะยึดค้างไว้ 2 วิ)
			local ancWait = os.clock()
			while not isCancelled(cancelCheckFn) and (os.clock() - ancWait) < 2.2 do
				_, myHum, myRoot = getAliveChar()
				if myHum then myHum:Move(Vector3.zero, false) end
				if myRoot and not myRoot.Anchored and (os.clock() - ancWait) >= 0.45 then
					break
				end
				task.wait(0.05)
			end

			local climbStart = os.clock()
			local lastY = myRoot and myRoot.Position.Y or 168
			local lastYTime = climbStart
			setGameSprinting(false)
			-- ขับการปีนลงทุกเฟรมหลัง ControlModule (ล็อกหันหน้า -Z แล้วกดถอยหลัง +Z)
			setLadderClimbDrive(Vector3.new(0, 0, 1))

			while not isCancelled(cancelCheckFn) and (os.clock() - climbStart) < 20 do
				_, myHum, myRoot = getAliveChar()
				if not myHum or not myRoot then
					break
				end
				local curY = myRoot.Position.Y
				if curY <= 66.0 then
					-- ถึงพื้นแล้ว -> ปิดตัวขับบันไดแล้วเดินถอยออกจากโคนบันได (+Z)
					setLadderClimbDrive(nil)
					myHum:MoveTo(Vector3.new(3213.8, 61.5, 108.5))
					task.wait(0.6)
					if myHum.Parent and myRoot.Parent then
						myHum:MoveTo(myRoot.Position)
					end
					setSleepStatus("On Ground", Color3.fromRGB(16, 185, 129))
					return true
				end

				setSleepStatus(string.format("Climbing down (Y: %d)...", math.floor(curY)), Color3.fromRGB(147, 197, 253))

				if curY < lastY - 1.2 then
					lastY = curY
					lastYTime = os.clock()
				elseif (os.clock() - lastYTime) > 3.5 and curY > 158 then
					break
				end
				task.wait(0.08)
			end

			setLadderClimbDrive(nil)
			if myRoot and not isOnTreehouse(myRoot) then
				setSleepStatus("On Ground", Color3.fromRGB(16, 185, 129))
				return true
			end
			task.wait(0.25)
		end

		_, _, myRoot = getAliveChar()
		if myRoot and not isOnTreehouse(myRoot) then
			setSleepStatus("On Ground", Color3.fromRGB(16, 185, 129))
			return true
		end
		setSleepStatus("Climb down failed", Color3.fromRGB(245, 130, 125))
		return false
	end

	function sleepSystem.goSleepNow(cancelCheckFn)
		if currentZone ~= "Pran" then
			return false
		end
		if isSleeping() then
			setSleepStatus("Sleeping...", Color3.fromRGB(134, 239, 172))
			return true
		end

		local onTop = sleepSystem.walkUpToTreehouse(cancelCheckFn)
		if not onTop or isCancelled(cancelCheckFn) then
			return false
		end

		local sleepSpot = getSleepSpot()
		local spotPos = getObjPos(sleepSpot)
		local prompt = sleepSpot and (sleepSpot:FindFirstChild("ProximityPrompt") or sleepSpot:FindFirstChildOfClass("ProximityPrompt"))
		if not sleepSpot or not spotPos or not prompt then
			setSleepStatus("SleepSpot not found", Color3.fromRGB(245, 130, 125))
			return false
		end

		local reached = walkToTargetPos(spotPos, 7.5, 25, cancelCheckFn, "Walking to Bed")
		if not reached or isCancelled(cancelCheckFn) then
			return false
		end

		task.wait(0.1)
		setSleepStatus("Going to sleep...", Color3.fromRGB(147, 197, 253))
		triggerSleepPrompt(prompt, cancelCheckFn)

		local t0 = os.clock()
		while not isCancelled(cancelCheckFn) and (os.clock() - t0) < 3.0 do
			if isSleeping() then
				setSleepStatus("Sleeping...", Color3.fromRGB(134, 239, 172))
				return true
			end
			task.wait(0.1)
		end

		return isSleeping()
	end

	function sleepSystem.stopManual()
		manualToken += 1
		sleepSystem.manualMode = nil
		if not autoLoopBusy then
			setBusy(false)
			stopAutoFarmMovement()
		end
		setSleepStatus("Idle", nil)
	end

	function sleepSystem.toggleManualWalkUp()
		if sleepSystem.manualMode == "up" then
			sleepSystem.stopManual()
			setSleepStatus("Cancelled", Color3.fromRGB(148, 163, 184))
			return false
		end
		if currentZone ~= "Pran" then
			setSleepStatus("Forest Only (In Lobby)", Color3.fromRGB(148, 163, 184))
			return false
		end
		manualToken += 1
		local myToken = manualToken
		sleepSystem.manualMode = "up"
		setBusy(true)

		task.spawn(function()
			sleepSystem.walkUpToTreehouse(function()
				return manualToken ~= myToken
			end)
			if manualToken == myToken then
				sleepSystem.manualMode = nil
				if not autoLoopBusy then
					setBusy(false)
					if setPranStatus and not anyAutoFarmActive() then
						setPranStatus("Idle", Color3.fromRGB(148, 163, 184))
					end
				end
			end
		end)
		return true
	end

	function sleepSystem.toggleManualClimbDown()
		if sleepSystem.manualMode == "down" then
			sleepSystem.stopManual()
			setSleepStatus("Cancelled", Color3.fromRGB(148, 163, 184))
			return false
		end
		if currentZone ~= "Pran" then
			setSleepStatus("Forest Only (In Lobby)", Color3.fromRGB(148, 163, 184))
			return false
		end
		manualToken += 1
		local myToken = manualToken
		sleepSystem.manualMode = "down"
		setBusy(true)

		task.spawn(function()
			sleepSystem.climbDownFromTreehouse(function()
				return manualToken ~= myToken
			end)
			if manualToken == myToken then
				sleepSystem.manualMode = nil
				if not autoLoopBusy then
					setBusy(false)
					if setPranStatus and not anyAutoFarmActive() then
						setPranStatus("Idle", Color3.fromRGB(148, 163, 184))
					end
				end
			end
		end)
		return true
	end

	function sleepSystem.getLiveStatus()
		if currentZone ~= "Pran" then
			return "Forest Only (In Lobby)", Color3.fromRGB(148, 163, 184)
		end
		if sleepSystem.isBusy and sleepSystem.statusText and sleepSystem.statusText ~= "Idle" then
			return sleepSystem.statusText, sleepSystem.statusColor or Color3.fromRGB(245, 205, 110)
		end
		if isSleeping() then
			return string.format("Sleeping (%d/%d)...", sleepRun.count or 0, MAX_SLEEPS_PER_RUN), Color3.fromRGB(134, 239, 172)
		end
		local _, _, myRoot = getAliveChar()
		if not myRoot then
			return "Character not ready", Color3.fromRGB(148, 163, 184)
		end
		if isSleepLimitReached() and not state.autoSnipeTreehouse then
			return string.format("Sleep Limit Reached (%d/%d)", sleepRun.count or MAX_SLEEPS_PER_RUN, MAX_SLEEPS_PER_RUN), Color3.fromRGB(251, 191, 36)
		end
		if isOnTreehouse(myRoot) then
			if (sleepRun.count or 0) > 0 then
				return string.format("On Treehouse (Slept %d/%d)", sleepRun.count, MAX_SLEEPS_PER_RUN), Color3.fromRGB(16, 185, 129)
			end
			return "On Treehouse", Color3.fromRGB(16, 185, 129)
		end
		local ladderBase = workspace:FindFirstChild("LadderPromptBase")
		local basePos = getObjPos(ladderBase) or Vector3.new(3213.8, 61.0, 103.5)
		if basePos then
			local dist = (basePos - myRoot.Position).Magnitude
			return string.format("On Ground • Ladder %dm away", math.floor(dist)), Color3.fromRGB(148, 163, 184)
		end
		return "Ready", Color3.fromRGB(148, 163, 184)
	end

	function sleepSystem.startLoop()
		-- ฟัง Sleep Remote เพื่อนับจำนวนวันที่นอนจริง ("fade") และตรวจข้อความแจ้งว่านอนครบ 4 วันแล้ว ("say")
		local sleepRem = getSleepRemote()
		if sleepRem and sleepRem:IsA("RemoteEvent") then
			table.insert(connections, sleepRem.OnClientEvent:Connect(function(action, msg)
				if not isRunning then return end
				if action == "fade" then
					recordSleepUsed()
				elseif action == "say" and type(msg) == "string" then
					local lm = string.lower(msg)
					local isDaytimeOnlyMsg = (string.find(lm, "night", 1, true) ~= nil or string.find(lm, "กลางคืน", 1, true) ~= nil)
						and string.find(lm, "limit", 1, true) == nil
						and string.find(lm, "4", 1, true) == nil
						and string.find(lm, "ครบ", 1, true) == nil
					if not isDaytimeOnlyMsg and (
						string.find(lm, "limit", 1, true) ~= nil
						or string.find(lm, "max", 1, true) ~= nil
						or string.find(lm, "no more", 1, true) ~= nil
						or string.find(lm, "cannot sleep", 1, true) ~= nil
						or string.find(lm, "can't sleep", 1, true) ~= nil
						or string.find(lm, "already slept", 1, true) ~= nil
						or string.find(lm, "4", 1, true) ~= nil
						or string.find(lm, "ครบ", 1, true) ~= nil
						or string.find(lm, "เต็ม", 1, true) ~= nil
						or string.find(lm, "ไม่ได้แล้ว", 1, true) ~= nil
					) then
						sleepRun.count = MAX_SLEEPS_PER_RUN
						sleepRun.limitReached = true
					end
				end
			end))
		end

		local function disableAutoSleepLimitReached()
			state.autoSleepAtNight = false
			autoLoopBusy = false
			if sleepSystem.manualMode == nil and not state.autoSnipeTreehouse then
				setBusy(false)
			end
			syncPassObstacles()
			configManager.save()
			if type(sleepSystem.onAutoSleepChanged) == "function" then
				pcall(sleepSystem.onAutoSleepChanged, false)
			end
			setSleepStatus(string.format("Sleep Done (%d/%d) • Auto Sleep OFF", sleepRun.count or MAX_SLEEPS_PER_RUN, MAX_SLEEPS_PER_RUN), Color3.fromRGB(251, 191, 36))
			if setPranStatus then
				setPranStatus(string.format("Auto Sleep OFF (%d/%d nights)", sleepRun.count or MAX_SLEEPS_PER_RUN, MAX_SLEEPS_PER_RUN), Color3.fromRGB(251, 191, 36))
			end
		end

		task.spawn(function()
			local nightFailStreak = 0
			local wasSleepingFlag = isSleeping()

			while isRunning do
				local nowSleeping = isSleeping()
				if wasSleepingFlag and not nowSleeping then
					local sCheck = worldSystem.getSnapshot()
					if sCheck.isDay then
						recordSleepUsed()
					end
				end
				wasSleepingFlag = nowSleeping

				if currentZone ~= "Pran" then
					autoLoopBusy = false
					nightFailStreak = 0
					if sleepSystem.manualMode == nil then
						setBusy(false)
					end
					task.wait(1)
					continue
				end

				-- ถ้านอนครบ 4 วันต่อรอบแล้ว -> ปิด Auto Sleep อัตโนมัติ ไม่ขึ้นไปนอนซ้ำอีก
				if state.autoSleepAtNight and isSleepLimitReached() then
					nightFailStreak = 0
					disableAutoSleepLimitReached()
					task.wait(0.5)
					continue
				end

				local extractActive = (type(worldSystem.isExtractActive) == "function" and worldSystem.isExtractActive())
				if not state.autoSleepAtNight or extractActive or bossFarmEngaged then
					autoLoopBusy = false
					nightFailStreak = 0
					if sleepSystem.manualMode == nil and (extractActive or bossFarmEngaged or not state.autoSnipeTreehouse) then
						if sleepSystem.isBusy then
							setBusy(false)
							setSleepStatus("Idle", nil)
							if setPranStatus and not anyAutoFarmActive() then
								setPranStatus("Idle", Color3.fromRGB(148, 163, 184))
							end
						end
					end
					task.wait(0.4)
					continue
				end

				local snap = worldSystem.getSnapshot()
				if not snap.inForest then
					task.wait(0.5)
					continue
				end

				if sleepSystem.manualMode ~= nil then
					autoLoopBusy = false
					task.wait(0.25)
					continue
				end

				if not snap.isDay then
					-- กลางคืน: ขึ้นห้างแล้วนอนก่อนเสมอ (หยุดยิงสัตว์บนห้างและฟาร์มพื้นล่างทันที)
					autoLoopBusy = true
					setBusy(true)

					if isSleeping() then
						nightFailStreak = 0
						setSleepStatus(string.format("Sleeping (%d/%d)...", sleepRun.count or 0, MAX_SLEEPS_PER_RUN), Color3.fromRGB(134, 239, 172))
						task.wait(0.5)
					else
						local slept = sleepSystem.goSleepNow(function()
							if not state.autoSleepAtNight or isSleepLimitReached() then
								return true
							end
							if sleepSystem.manualMode ~= nil then
								return true
							end
							if type(worldSystem.isExtractActive) == "function" and worldSystem.isExtractActive() then
								return true
							end
							local s = worldSystem.getSnapshot()
							return s.isDay == true
						end)
						if slept then
							nightFailStreak = 0
						else
							-- ถ้าอยู่บนห้างแล้วพยายามนอนตอนกลางคืนไม่สำเร็จติดต่อกัน 3 ครั้ง (เช่น นอนครบ 4 วันตั้งแต่ก่อนรันสคริปต์) -> ถือว่าครบแล้วและปิด Auto Sleep
							local _, _, chkRoot = getAliveChar()
							local sNow = worldSystem.getSnapshot()
							if chkRoot and isOnTreehouse(chkRoot) and not sNow.isDay and not isSleeping() then
								nightFailStreak += 1
								if nightFailStreak >= 3 then
									sleepRun.count = MAX_SLEEPS_PER_RUN
									sleepRun.limitReached = true
									disableAutoSleepLimitReached()
									task.wait(0.5)
									continue
								end
							end
							local retryEnd = os.clock() + 2.0
							while isRunning and state.autoSleepAtNight and not isSleepLimitReached() and os.clock() < retryEnd do
								if isSleeping() or sleepSystem.manualMode ~= nil then break end
								if type(worldSystem.isExtractActive) == "function" and worldSystem.isExtractActive() then break end
								local s = worldSystem.getSnapshot()
								if s.isDay then break end
								task.wait(0.25)
							end
						end
					end
				else
					-- กลางวัน (Day): ตื่นนอน -> ขึ้นไปรอบนห้าง (รอเวลากลางคืน หรือเปิดยิงสัตว์บนห้างต่อได้ทันที)
					nightFailStreak = 0
					if isSleeping() then
						autoLoopBusy = true
						setBusy(true)
						setSleepStatus("Waking up...", Color3.fromRGB(147, 197, 253))
						local rem = getSleepRemote()
						if rem then
							pcall(function()
								rem:FireServer("wake")
							end)
						end
						local wakeEnd = os.clock() + 2.0
						while isRunning and isSleeping() and os.clock() < wakeEnd do
							task.wait(0.1)
						end
					end

					if isSleepLimitReached() then
						disableAutoSleepLimitReached()
						task.wait(0.5)
						continue
					end

					local _, _, myRoot = getAliveChar()
					if not myRoot then
						task.wait(0.3)
						continue
					end

					if not isOnTreehouse(myRoot) then
						autoLoopBusy = true
						setBusy(true)
						sleepSystem.walkUpToTreehouse(function()
							if not state.autoSleepAtNight or isSleepLimitReached() then
								return true
							end
							if sleepSystem.manualMode ~= nil then
								return true
							end
							if type(worldSystem.isExtractActive) == "function" and worldSystem.isExtractActive() then
								return true
							end
							return false
						end)
						task.wait(0.2)
						continue
					end

					-- อยู่บนห้างแล้วในตอนกลางวัน:
					-- ถ้าเปิด Snipe Animals on Treehouse ปล่อยให้ autoLoopBusy = false เพื่อให้ Snipe ยิงได้อิสระจนถึงค่ำ
					-- ถ้าไม่ได้เปิด Snipe ให้คง setBusy(true) เพื่อกันฟาร์มพื้นล่างดึงลงจากห้าง แล้วรอจนถึงกลางคืน
					autoLoopBusy = false
					setBusy(true)
					if not state.autoSnipeTreehouse then
						setSleepStatus(string.format("Waiting on Treehouse (%d/%d)...", sleepRun.count or 0, MAX_SLEEPS_PER_RUN), Color3.fromRGB(16, 185, 129))
					end
					task.wait(0.5)
				end
			end
		end)

		-- ลูปยิงสัตว์บนห้าง: เดินวน 360° รอบระเบียงห้าง แล้วยิงสัตว์ที่เห็นในระยะปืน (Body -> Head -> Skip)
		task.spawn(function()
			-- พิกัดรอบระเบียงห้าง (พ้นลำต้นกลาง X=3200..3227, Z=67.7..94.5 และพ้นช่องบันได X=3209..3219, Z=98.5..105.0)
			local TREEHOUSE_PATROL_POINTS = {
				Vector3.new(3190.0, 167.8, 59.5),  -- 1: NW มุมซ้ายบน
				Vector3.new(3213.5, 167.8, 59.5),  -- 2: N กลางเหนือ
				Vector3.new(3236.5, 167.8, 59.5),  -- 3: NE มุมขวาบน
				Vector3.new(3236.5, 167.8, 81.0),  -- 4: E กลางขวา
				Vector3.new(3236.5, 167.8, 107.2), -- 5: SE มุมขวาล่าง
				Vector3.new(3213.5, 167.8, 107.2), -- 6: S กลางใต้ (ริมระเบียง พ้นช่องบันได)
				Vector3.new(3190.0, 167.8, 107.2), -- 7: SW มุมซ้ายล่าง
				Vector3.new(3190.0, 167.8, 81.0),  -- 8: W กลางซ้าย
			}
			local wpIndex = nil
			local wpLastDist = math.huge
			local wpProgressAt = 0
			local snipeSkipMap = {}
			local snipeBusy = false
			local snipeCtx = {}
			local curTarget, curHum, curRoot = nil, nil, nil
			local lastHp, bodyMiss, headMiss = 0, 0, 0
			local pendingShotAt, pendingShotHp, pendingShotPart = nil, nil, nil

			local function pickNearestWaypoint(pos)
				local bestIdx, bestD = 1, math.huge
				for i, p in ipairs(TREEHOUSE_PATROL_POINTS) do
					local d = Vector3.new(p.X - pos.X, 0, p.Z - pos.Z).Magnitude
					if d < bestD then
						bestD = d
						bestIdx = i
					end
				end
				return bestIdx
			end

			local function clearTarget()
				curTarget, curHum, curRoot = nil, nil, nil
				bodyMiss, headMiss = 0, 0
				pendingShotAt, pendingShotHp, pendingShotPart = nil, nil, nil
				snipeCtx.preferAimPart = "body"
			end

			local function findVisibleAnimalFromTreehouse(char, originPos, maxRange, canPierce)
				local now = os.clock()
				local bestA, bestH, bestR, bestPart = nil, nil, nil, "body"
				local bestDist = maxRange
				local function scanFolder(folder, onlyTiger)
					if not folder then return end
					for _, child in ipairs(folder:GetChildren()) do
						if child:IsA("Model") and (not onlyTiger or isTigerAnimalModel(child)) then
							local skipUntil = snipeSkipMap[child]
							if (not skipUntil or now >= skipUntil) and isAnimalSelected(child) then
								local h = child:FindFirstChildOfClass("Humanoid")
								local r = h and h.Health > 0 and getModelRoot(child)
								if r then
									local d = (r.Position - originPos).Magnitude
									if d <= bestDist then
										if gunCombat.hasClearLOS(char, originPos, child, r.Position, canPierce) then
											bestDist = d
											bestA, bestH, bestR, bestPart = child, h, r, "body"
										else
											local th = child:FindFirstChild("Head")
											local headPos = (th and th:IsA("BasePart")) and th.Position or (r.Position + Vector3.new(0, 1.1, 0))
											if gunCombat.hasClearLOS(char, originPos, child, headPos, canPierce) then
												bestDist = d
												bestA, bestH, bestR, bestPart = child, h, r, "head"
											end
										end
									end
								end
							end
						end
					end
				end
				scanFolder(workspace:FindFirstChild("Animals"), false)
				scanFolder(workspace:FindFirstChild("Beasts"), true)
				return bestA, bestH, bestR, bestPart
			end

			while isRunning do
				local extractActive = (type(worldSystem.isExtractActive) == "function" and worldSystem.isExtractActive())
				if currentZone ~= "Pran" or not state.autoSnipeTreehouse or extractActive then
					if snipeBusy then
						snipeBusy = false
						clearTarget()
						if not autoLoopBusy and sleepSystem.manualMode == nil and (not state.autoSleepAtNight or extractActive or currentZone ~= "Pran") then
							setBusy(false)
						end
						stopAutoFarmMovement()
					end
					task.wait(0.4)
					continue
				end

				-- ถ้าระบบนอน (Auto Sleep) เข้าสู่ช่วงกลางคืน หรือกำลังขึ้น/ลงห้าง ให้หลีกทางทันที
				if state.autoSleepAtNight then
					local snap = worldSystem.getSnapshot()
					if not snap.isDay then
						clearTarget()
						task.wait(0.2)
						continue
					end
				end

				if autoLoopBusy or sleepSystem.manualMode ~= nil or isSleeping() or killAuraEngaged or autoEatEngaged or isCharacterPossessed() then
					clearTarget()
					task.wait(0.2)
					continue
				end

				local char, myHum, myRoot = getAliveChar()
				if not char or not myHum or not myRoot then
					clearTarget()
					task.wait(0.3)
					continue
				end

				snipeBusy = true
				setBusy(true)

				-- 1. ถ้ายังอยู่พื้นล่าง ให้ปีนขึ้นห้างก่อน
				if not isOnTreehouse(myRoot) then
					clearTarget()
					sleepSystem.walkUpToTreehouse(function()
						if not state.autoSnipeTreehouse or autoLoopBusy or sleepSystem.manualMode ~= nil then
							return true
						end
						if state.autoSleepAtNight then
							local s = worldSystem.getSnapshot()
							if not s.isDay then
								return true
							end
						end
						return false
					end)
					task.wait(0.2)
					continue
				end

				-- 2. บังคับใช้ปืนไรเฟิล (Rifle) เท่านั้นสำหรับ Snipe บนห้าง
				local gunTool = findRifleTool()
				if not gunTool or not gunCombat.hasAmmo(gunTool) then
					clearTarget()
					setSleepStatus("Snipe: Need Rifle & Ammo!", Color3.fromRGB(245, 145, 130))
					if setPranStatus then setPranStatus("Treehouse Snipe: Need Rifle/Ammo!", Color3.fromRGB(245, 145, 130)) end
					task.wait(0.6)
					continue
				end
				if gunTool.Parent ~= char then
					equipToolAndWait(myHum, gunTool, function()
						if not state.autoSnipeTreehouse or autoLoopBusy or sleepSystem.manualMode ~= nil then
							return false
						end
						if state.autoSleepAtNight then
							local s = worldSystem.getSnapshot()
							if not s.isDay then
								return false
							end
						end
						return true
					end)
				end

				local now = os.clock()
				local headPart = char:FindFirstChild("Head")
				local originPos = (headPart or myRoot).Position
				local _, _, cfg = gunCombat.getAmmoStatus(gunTool)
				local shotCfg = type(cfg.Shot) == "table" and cfg.Shot or {}
				local maxShootRange = gunCombat.getShootRange(gunTool, cfg, false, false)
				local canPierce = (shotCfg.Pierce == true)

				-- ตรวจเป้าหมายเดิมว่ายังมีชีวิตและเช็กผลกระสุนนัดก่อนว่ายิงโดนจริงหรือไม่ (กันยิงทิ้งเปลืองกระสุน)
				if curTarget then
					if not curTarget.Parent or not curHum or not curHum.Parent or curHum.Health <= 0 or not curRoot or not curRoot.Parent then
						clearTarget()
					else
						if curHum.Health < lastHp then
							lastHp = curHum.Health
							bodyMiss, headMiss = 0, 0
							pendingShotAt, pendingShotHp, pendingShotPart = nil, nil, nil
						elseif pendingShotAt ~= nil then
							if (now - pendingShotAt) >= 0.42 then
								local missed = (curHum.Health >= (pendingShotHp or lastHp))
								local shotPart = pendingShotPart or snipeCtx.preferAimPart or "body"
								pendingShotAt, pendingShotHp, pendingShotPart = nil, nil, nil
								if missed then
									if shotPart == "body" and bodyMiss == 0 then
										bodyMiss = 1
										local th = curTarget:FindFirstChild("Head")
										local headPos = (th and th:IsA("BasePart")) and th.Position or (curRoot.Position + Vector3.new(0, 1.1, 0))
										if gunCombat.hasClearLOS(char, originPos, curTarget, headPos, canPierce) then
											snipeCtx.preferAimPart = "head"
										else
											snipeSkipMap[curTarget] = now + 18
											clearTarget()
										end
									else
										headMiss += 1
										snipeSkipMap[curTarget] = now + 18
										clearTarget()
									end
								end
							end
						end
					end
				end

				-- ถ้ายังไม่มีเป้าหมาย ให้หาสัตว์ที่มองเห็นชัดจากจุดปัจจุบันบนห้าง
				if not curTarget then
					local a, h, r, aimPart = findVisibleAnimalFromTreehouse(char, originPos, maxShootRange, canPierce)
					if a and h and r then
						curTarget, curHum, curRoot = a, h, r
						lastHp = h.Health
						bodyMiss, headMiss = 0, 0
						pendingShotAt, pendingShotHp, pendingShotPart = nil, nil, nil
						snipeCtx.preferAimPart = aimPart or "body"
					end
				end

				if curTarget and curRoot and curRoot.Parent then
					-- ยืนนิ่งบนห้างแล้วยิง (ไม่เดินตกจากห้างเด็ดขาด!)
					local aimPos = curRoot.Position
					if snipeCtx.preferAimPart == "head" then
						local th = curTarget:FindFirstChild("Head")
						aimPos = (th and th:IsA("BasePart")) and th.Position or (curRoot.Position + Vector3.new(0, 1.1, 0))
					end
					if gunCombat.hasClearLOS(char, originPos, curTarget, aimPos, canPierce) then
						setChaseDriveTarget(nil)
						setGameSprinting(false)
						myHum:Move(Vector3.zero, false)
						myHum:MoveTo(myRoot.Position)
						local species = getAnimalSpeciesName(curTarget)
						-- รอเช็กว่านัดก่อนหน้ายิงโดนก่อน ค่อยยิงนัดถัดไป (ไม่ยิงรัวทิ้งเวลาโดนบังหรือยิงไม่เข้า)
						if pendingShotAt ~= nil then
							setSleepStatus(string.format("Sniping %s (%dm) • Hit Check", species, math.floor((curRoot.Position - originPos).Magnitude)), Color3.fromRGB(134, 239, 172))
						else
							local res, _, firedNow, partUsed = gunCombat.stepGunCombat(snipeCtx, char, myHum, myRoot, gunTool, curTarget, curRoot, false, "Snipe " .. species)
							if res == "reloading" then
								setSleepStatus("Snipe: Reloading Rifle...", Color3.fromRGB(245, 205, 110))
							else
								setSleepStatus(string.format("Sniping %s (%dm) [Rifle]", species, math.floor((curRoot.Position - originPos).Magnitude)), Color3.fromRGB(134, 239, 172))
								if firedNow then
									pendingShotAt = now
									pendingShotHp = curHum.Health
									pendingShotPart = partUsed or snipeCtx.preferAimPart or "body"
								end
							end
						end
					else
						-- มุมนี้โดนบังแล้ว -> เคลียร์เป้าหมายแล้วเดินวนไปจุดถัดไปบนห้าง
						clearTarget()
					end
				else
					-- เดินวนรอบระเบียงห้าง 360° เพื่อหามุมยิงสัตว์รอบๆ ป่า (เริ่มจากจุดใกล้ตัวที่สุด จะได้ไม่เดินผ่าต้นไม้กลางห้าง)
					if not wpIndex then
						wpIndex = pickNearestWaypoint(myRoot.Position)
						wpLastDist = math.huge
						wpProgressAt = now
					end
					local wp = TREEHOUSE_PATROL_POINTS[wpIndex]
					local flatDist = Vector3.new(wp.X - myRoot.Position.X, 0, wp.Z - myRoot.Position.Z).Magnitude
					if flatDist <= 3.8 then
						wpIndex = (wpIndex % #TREEHOUSE_PATROL_POINTS) + 1
						wp = TREEHOUSE_PATROL_POINTS[wpIndex]
						wpLastDist = math.huge
						wpProgressAt = now
					elseif flatDist < wpLastDist - 1.0 then
						wpLastDist = flatDist
						wpProgressAt = now
					elseif (now - wpProgressAt) >= 3.5 then
						-- ติดขอบ/มุม -> ขยับไปจุดถัดไปทันที
						wpIndex = (wpIndex % #TREEHOUSE_PATROL_POINTS) + 1
						wp = TREEHOUSE_PATROL_POINTS[wpIndex]
						wpLastDist = math.huge
						wpProgressAt = now
					end
					setGameSprinting(false)
					setChaseDriveTarget(wp, 0.35)
					setSleepStatus(string.format("Patrolling Treehouse (%d/%d)...", wpIndex, #TREEHOUSE_PATROL_POINTS), Color3.fromRGB(147, 197, 253))
					if setPranStatus then
						setPranStatus(string.format("Treehouse Snipe: Patrol %d/%d", wpIndex, #TREEHOUSE_PATROL_POINTS), Color3.fromRGB(130, 225, 165))
					end
				end

				task.wait(0.08)
			end
		end)
	end
end

-- ==========================================
-- ระบบ NPC ในป่า: พ่อค้าพเนจร (WanderingMerchant) + พระเรียนวิชาอาคม (WanderingMonk)
-- ==========================================
do
	local StarterGui = game:GetService("StarterGui")
	local PathfindingService = game:GetService("PathfindingService")

	forestNpcSystem.isBusy = false
	forestNpcSystem.manualMode = nil -- nil | "merchant" | "monk"
	forestNpcSystem.merchantStatus = "Idle"
	forestNpcSystem.merchantStatusColor = nil
	forestNpcSystem.monkStatus = "Idle"
	forestNpcSystem.monkStatusColor = nil
	forestNpcSystem.merchantItems = {} -- ข้อมูลสินค้าล่าสุดจาก Merchant.Open
	forestNpcSystem.monkSkills = {
		Z = { price = 0, owned = false },
		X = { price = 0, owned = false },
	}
	forestNpcSystem.onMerchantItemsUpdated = nil
	forestNpcSystem.onMonkDataUpdated = nil

	local manualToken = 0
	local lastSeenMerchant = nil
	local lastSeenMonk = nil
	local merchantAutoCooldownUntil = 0
	local monkAutoCooldownUntil = 0

	local MERCHANT_ITEM_META = {
		["Bandage"] = { attr = "Bandage_Count", pack = 1, cap = 10 },
		["Rifle Ammo"] = { attr = "Ammo_Rifle", pack = 4, cap = 3000 },
		["Shotgun Shells"] = { attr = "Ammo_Shells", pack = 4, cap = 3000 },
		["Pistol Ammo"] = { attr = "Ammo_Pistol", pack = 4, cap = 3000 },
	}
	local MERCHANT_ITEM_ORDER = { "Bandage", "Rifle Ammo", "Shotgun Shells", "Pistol Ammo" }
	forestNpcSystem.ITEM_ORDER = MERCHANT_ITEM_ORDER
	forestNpcSystem.ITEM_META = MERCHANT_ITEM_META

	local function setMerchantStatus(msg, color)
		forestNpcSystem.merchantStatus = msg or "Idle"
		forestNpcSystem.merchantStatusColor = color
		if setPranStatus and forestNpcSystem.isBusy and msg and msg ~= "Idle" then
			setPranStatus("Merchant: " .. msg, color or Color3.fromRGB(56, 189, 248))
		end
	end

	local function setMonkStatus(msg, color)
		forestNpcSystem.monkStatus = msg or "Idle"
		forestNpcSystem.monkStatusColor = color
		if setPranStatus and forestNpcSystem.isBusy and msg and msg ~= "Idle" then
			setPranStatus("Monk: " .. msg, color or Color3.fromRGB(251, 191, 36))
		end
	end

	local function getNpcPos(model)
		if not model or not model.Parent then return nil end
		local root = model:FindFirstChild("HumanoidRootPart") or (model:IsA("Model") and model.PrimaryPart) or model:FindFirstChildWhichIsA("BasePart", true)
		if root then
			return root.Position
		end
		if model:IsA("Model") then
			local ok, cf = pcall(function() return model:GetPivot() end)
			if ok and typeof(cf) == "CFrame" then return cf.Position end
		end
		return nil
	end

	local function getMerchantRemotes()
		local sys = ReplicatedStorage:FindFirstChild("Systems")
		local m = sys and sys:FindFirstChild("Merchant")
		if not m then return nil, nil, nil end
		return m:FindFirstChild("Open"), m:FindFirstChild("Buy"), m:FindFirstChild("Talking")
	end

	local function getMonkRemotes()
		local sys = ReplicatedStorage:FindFirstChild("Systems")
		local m = sys and sys:FindFirstChild("Monk")
		if not m then return nil, nil, nil end
		return m:FindFirstChild("Open"), m:FindFirstChild("Learn"), m:FindFirstChild("Closed")
	end

	local npcScanCache = {
		merchant = nil,
		merchantAt = 0,
		monk = nil,
		monkAt = 0,
	}

	local function isPlayerCharacterModel(m)
		if not m then return false end
		for _, p in ipairs(Players:GetPlayers()) do
			if p.Character == m then
				return true
			end
		end
		return false
	end

	function forestNpcSystem.findWanderingMerchant()
		if currentZone ~= "Pran" then return nil, nil end
		for _, inst in ipairs(CollectionService:GetTagged("WanderingMerchant")) do
			if inst and inst.Parent then
				local p = getNpcPos(inst)
				if p and p.Y > -50 then
					return inst, p
				end
			end
		end
		local wm = workspace:FindFirstChild("WanderingMerchant")
		if wm and wm.Parent then
			local p = getNpcPos(wm)
			if p and p.Y > -50 then
				return wm, p
			end
		end
		if npcScanCache.merchant and npcScanCache.merchant.Parent then
			local p = getNpcPos(npcScanCache.merchant)
			if p and p.Y > -50 then
				return npcScanCache.merchant, p
			end
		end
		local now = os.clock()
		if (now - npcScanCache.merchantAt) >= 1.5 then
			npcScanCache.merchantAt = now
			npcScanCache.merchant = nil
			for _, desc in ipairs(workspace:GetDescendants()) do
				if desc:IsA("ProximityPrompt") and desc.Parent then
					local ln = string.lower(desc.Name .. " " .. tostring(desc.ActionText) .. " " .. tostring(desc.ObjectText))
					if string.find(ln, "merchant", 1, true) or string.find(ln, "พ่อค้า", 1, true) then
						local model = desc:FindFirstAncestorOfClass("Model") or desc.Parent
						if model and not isPlayerCharacterModel(model) then
							local p = getNpcPos(model)
							if p and p.Y > -50 then
								npcScanCache.merchant = model
								return model, p
							end
						end
					end
				elseif desc:IsA("Model") and not isPlayerCharacterModel(desc) then
					local mn = string.lower(desc.Name)
					if string.find(mn, "wanderingmerchant", 1, true) or desc:GetAttribute("MerchantName") ~= nil then
						local p = getNpcPos(desc)
						if p and p.Y > -50 then
							npcScanCache.merchant = desc
							return desc, p
						end
					end
				end
			end
		end
		return nil, nil
	end

	function forestNpcSystem.findWanderingMonk()
		if currentZone ~= "Pran" then return nil, nil end
		for _, inst in ipairs(CollectionService:GetTagged("WanderingMonk")) do
			if inst and inst.Parent and inst.Name ~= "MonkOutfit_R6" then
				local p = getNpcPos(inst)
				if p and p.Y > -50 then
					return inst, p
				end
			end
		end
		for _, child in ipairs(workspace:GetChildren()) do
			if child:IsA("Model") and child.Name ~= "MonkOutfit_R6" then
				local isMonk = (child:GetAttribute("MonkName") ~= nil)
					or (child:FindFirstChild("MonkPrompt", true) ~= nil)
					or (string.find(string.lower(child.Name), "wanderingmonk", 1, true) ~= nil)
				if isMonk then
					local p = getNpcPos(child)
					if p and p.Y > -50 then
						return child, p
					end
				end
			end
		end
		if npcScanCache.monk and npcScanCache.monk.Parent then
			local p = getNpcPos(npcScanCache.monk)
			if p and p.Y > -50 then
				return npcScanCache.monk, p
			end
		end
		local now = os.clock()
		if (now - npcScanCache.monkAt) >= 1.5 then
			npcScanCache.monkAt = now
			npcScanCache.monk = nil
			for _, desc in ipairs(workspace:GetDescendants()) do
				if desc:IsA("ProximityPrompt") and desc.Parent then
					local ln = string.lower(desc.Name .. " " .. tostring(desc.ActionText) .. " " .. tostring(desc.ObjectText))
					if desc.Name == "MonkPrompt" or string.find(ln, "monk", 1, true) or string.find(ln, "พระ", 1, true) or string.find(ln, "อาคม", 1, true) then
						local model = desc:FindFirstAncestorOfClass("Model") or desc.Parent
						if model and model.Name ~= "MonkOutfit_R6" and not isPlayerCharacterModel(model) then
							local p = getNpcPos(model)
							if p and p.Y > -50 then
								npcScanCache.monk = model
								return model, p
							end
						end
					end
				elseif desc:IsA("Model") and desc.Name ~= "MonkOutfit_R6" and not isPlayerCharacterModel(desc) then
					local mn = string.lower(desc.Name)
					if desc:GetAttribute("MonkName") ~= nil or string.find(mn, "wanderingmonk", 1, true) then
						local p = getNpcPos(desc)
						if p and p.Y > -50 then
							npcScanCache.monk = desc
							return desc, p
						end
					end
				end
			end
		end
		return nil, nil
	end

	function forestNpcSystem.getItemOwnedCount(itemId)
		local meta = MERCHANT_ITEM_META[itemId]
		if not meta then return 0 end
		return tonumber(localPlayer:GetAttribute(meta.attr)) or 0
	end

	function forestNpcSystem.getMerchantDeficits()
		local deficits = {}
		local targets = state.merchantTargets or {}
		for _, itemId in ipairs(MERCHANT_ITEM_ORDER) do
			local tgt = math.max(0, math.floor(tonumber(targets[itemId]) or 0))
			if tgt > 0 then
				local have = forestNpcSystem.getItemOwnedCount(itemId)
				if have < tgt then
					table.insert(deficits, {
						id = itemId,
						have = have,
						target = tgt,
						need = tgt - have,
					})
				end
			end
		end
		return deficits
	end

	function forestNpcSystem.getMonkState()
		local arkomOwned = (localPlayer:GetAttribute("ArkomOwned") == true)
		local ownZ = (localPlayer:GetAttribute("AkomZ") == true) or (forestNpcSystem.monkSkills.Z and forestNpcSystem.monkSkills.Z.owned == true)
		local ownX = (localPlayer:GetAttribute("AkomX") == true) or (forestNpcSystem.monkSkills.X and forestNpcSystem.monkSkills.X.owned == true)
		local souls = tonumber(localPlayer:GetAttribute("SoulOrbs")) or 0
		local needed = {}
		if not ownZ then table.insert(needed, "Z") end
		if not ownX then table.insert(needed, "X") end
		return {
			arkomOwned = arkomOwned,
			ownZ = ownZ,
			ownX = ownX,
			souls = souls,
			needed = needed,
			allOwned = (ownZ and ownX),
		}
	end

	local function triggerNpcPrompt(npcModel)
		if not npcModel or not npcModel.Parent then return false end
		local prompt = npcModel:FindFirstChild("MonkPrompt", true) or npcModel:FindFirstChildWhichIsA("ProximityPrompt", true)
		if not prompt or not prompt.Parent then return false end
		if type(fireproximityprompt) == "function" then
			pcall(fireproximityprompt, prompt)
			return true
		end
		pcall(function()
			prompt:InputHoldBegin()
			task.wait(math.clamp(prompt.HoldDuration or 0.15, 0.08, 0.6))
			prompt:InputHoldEnd()
		end)
		return true
	end

	local function walkNearNpc(targetModel, stopDist, maxSec, cancelFn, statusSetter, labelPrefix)
		local char = localPlayer.Character
		local myHum = char and char:FindFirstChildOfClass("Humanoid")
		local myRoot = char and char:FindFirstChild("HumanoidRootPart")
		if not myHum or myHum.Health <= 0 or not myRoot then
			return false
		end
		local dest = getNpcPos(targetModel)
		if not dest then return false end

		if (dest - myRoot.Position).Magnitude <= stopDist then
			stopAutoFarmMovement()
			return true
		end

		syncPassObstacles()
		suspendShiftLockForFarm()
		local startT = os.clock()
		local sidestepSign = 1

		local function computeNpcPath(fromPos, toPos)
			for _, radius in ipairs({ 2.8, 2.0 }) do
				local path = PathfindingService:CreatePath({
					AgentRadius = radius,
					AgentHeight = 5,
					AgentCanJump = true,
					WaypointSpacing = 7,
				})
				local okPath = pcall(function() path:ComputeAsync(fromPos, toPos) end)
				if okPath and path.Status == Enum.PathStatus.Success then
					local wps = path:GetWaypoints()
					if #wps >= 2 then
						return wps
					end
				end
			end
			return nil
		end

		local function sidestepNpc(towardPos)
			if not myHum.Parent or not myRoot.Parent then return end
			local cur = myRoot.Position
			local dir = Vector3.new(towardPos.X - cur.X, 0, towardPos.Z - cur.Z)
			dir = (dir.Magnitude > 0.1) and dir.Unit or Vector3.new(1, 0, 0)
			local perp = Vector3.new(-dir.Z, 0, dir.X) * sidestepSign
			sidestepSign = -sidestepSign
			local escapePos = cur + perp * 9 + dir * 3
			triggerSafeJump(char, myHum)
			local tEsc = os.clock()
			while isRunning and not (cancelFn and cancelFn()) and myHum.Parent and myRoot.Parent and (os.clock() - tEsc) < 0.55 do
				setChaseDriveTarget(escapePos, 0.35)
				task.wait(0.06)
			end
		end

		while isRunning and not (cancelFn and cancelFn()) and myHum.Parent and myHum.Health > 0 and myRoot.Parent and (os.clock() - startT) < maxSec do
			local liveDest = getNpcPos(targetModel)
			if not liveDest then
				stopAutoFarmMovement()
				syncPassObstacles()
				return false
			end
			local dTotal = (liveDest - myRoot.Position).Magnitude
			if dTotal <= stopDist then
				stopAutoFarmMovement()
				syncPassObstacles()
				return true
			end
			if statusSetter then
				statusSetter(string.format("%s (%dm)...", labelPrefix, math.floor(dTotal)), Color3.fromRGB(245, 205, 110))
			end

			local wps = computeNpcPath(myRoot.Position, liveDest)
			if wps then
				local needRepath = false
				local pathBornAt = os.clock()
				for i = 2, #wps do
					local wp = wps[i]
					if not isRunning or (cancelFn and cancelFn()) or not targetModel.Parent or not myHum.Parent or myHum.Health <= 0 or not myRoot.Parent then
						stopAutoFarmMovement()
						syncPassObstacles()
						return false
					end
					if wp.Action == Enum.PathWaypointAction.Jump then
						triggerSafeJump(char, myHum)
					end
					local wpStart = os.clock()
					local lastCheckT = wpStart
					local lastCheckPos = myRoot.Position
					while isRunning and not (cancelFn and cancelFn()) and myHum.Parent and myRoot.Parent do
						local livePos = getNpcPos(targetModel)
						if not livePos then
							stopAutoFarmMovement()
							syncPassObstacles()
							return false
						end
						local dNpc = (livePos - myRoot.Position).Magnitude
						if statusSetter then
							statusSetter(string.format("%s (%dm)...", labelPrefix, math.floor(dNpc)), Color3.fromRGB(245, 205, 110))
						end
						if dNpc <= stopDist then
							stopAutoFarmMovement()
							syncPassObstacles()
							return true
						end
						-- เปิดสปรินต์ปกติระหว่างวิ่งหา NPC
						if localPlayer:GetAttribute("SprintExhausted") == true or dNpc <= stopDist + 4 then
							setGameSprinting(false)
						else
							setGameSprinting(true)
						end
						local wpFlat = Vector3.new(wp.Position.X - myRoot.Position.X, 0, wp.Position.Z - myRoot.Position.Z).Magnitude
						if wpFlat <= 4.5 then
							break
						end
						local now = os.clock()
						if (now - startT) >= maxSec or (now - pathBornAt) >= 4.5 then
							needRepath = true
							break
						end
						if (now - lastCheckT) >= 0.6 then
							local moved = Vector3.new(myRoot.Position.X - lastCheckPos.X, 0, myRoot.Position.Z - lastCheckPos.Z).Magnitude
							lastCheckT = now
							lastCheckPos = myRoot.Position
							if moved < 1.2 then
								sidestepNpc(wp.Position)
								needRepath = true
								break
							end
						end
						if (now - wpStart) >= 3.5 then
							needRepath = true
							break
						end
						setChaseDriveTarget(wp.Position, 0.35)
						task.wait(0.06)
					end
					if needRepath or (os.clock() - startT) >= maxSec then
						break
					end
				end
			else
				-- Fallback เมื่อ Pathfinding ยังสร้างเส้นทางไม่ได้ (เช่น NPC อยู่ไกลมาก): วิ่งตรงเข้าหา 1.5 วิแล้วคำนวณเส้นทางใหม่
				local tStep = os.clock()
				local startPos = myRoot.Position
				while isRunning and not (cancelFn and cancelFn()) and myHum.Parent and myRoot.Parent and (os.clock() - tStep) < 1.5 do
					local livePos = getNpcPos(targetModel)
					if not livePos then stopAutoFarmMovement() syncPassObstacles() return false end
					local dNpc = (livePos - myRoot.Position).Magnitude
					if statusSetter then
						statusSetter(string.format("%s (%dm)...", labelPrefix, math.floor(dNpc)), Color3.fromRGB(245, 205, 110))
					end
					if dNpc <= stopDist then
						stopAutoFarmMovement()
						syncPassObstacles()
						return true
					end
					if localPlayer:GetAttribute("SprintExhausted") == true then
						setGameSprinting(false)
					else
						setGameSprinting(true)
					end
					setChaseDriveTarget(livePos, 0.35)
					task.wait(0.06)
				end
				if myRoot.Parent and Vector3.new(myRoot.Position.X - startPos.X, 0, myRoot.Position.Z - startPos.Z).Magnitude < 1.5 then
					sidestepNpc(liveDest)
				end
			end
		end

		stopAutoFarmMovement()
		syncPassObstacles()
		local finalPos = getNpcPos(targetModel)
		return (finalPos ~= nil and myRoot.Parent ~= nil and (finalPos - myRoot.Position).Magnitude <= (stopDist + 4))
	end

	function forestNpcSystem.stopManual()
		manualToken += 1
		forestNpcSystem.manualMode = nil
		forestNpcSystem.isBusy = false
		stopAutoFarmMovement()
		restoreShiftLockAfterFarm()
	end

	function forestNpcSystem.buyMerchantItemNow(itemId, qty)
		if currentZone ~= "Pran" then
			setMerchantStatus("Forest Only", Color3.fromRGB(148, 163, 184))
			return false
		end
		local _, buyRem = getMerchantRemotes()
		if not buyRem then
			setMerchantStatus("Merchant remote not found", Color3.fromRGB(245, 130, 125))
			return false
		end
		local npc, pos = forestNpcSystem.findWanderingMerchant()
		if not npc or not pos then
			setMerchantStatus("Merchant not spawned", Color3.fromRGB(148, 163, 184))
			return false
		end

		manualToken += 1
		local myToken = manualToken
		forestNpcSystem.manualMode = "merchant"
		forestNpcSystem.isBusy = true

		task.spawn(function()
			local reached = walkNearNpc(npc, 12, 90, function()
				return manualToken ~= myToken
			end, setMerchantStatus, "Walking to Merchant")
			if reached and manualToken == myToken then
				local buyQty = math.clamp(math.floor(tonumber(qty) or 1), 1, 10)
				setMerchantStatus(string.format("Buying %s x%d...", tostring(itemId), buyQty), Color3.fromRGB(56, 189, 248))
				local ok, res = pcall(function()
					return buyRem:InvokeServer(itemId, buyQty)
				end)
				if ok and type(res) == "table" and res.ok then
					setMerchantStatus(string.format("Bought %s x%d!", tostring(itemId), buyQty), Color3.fromRGB(134, 239, 172))
				else
					local reason = (ok and type(res) == "table") and (res.msg or res.kind or "Failed") or "Failed"
					setMerchantStatus("Buy failed: " .. tostring(reason), Color3.fromRGB(245, 140, 125))
				end
			end
			if manualToken == myToken then
				forestNpcSystem.manualMode = nil
				forestNpcSystem.isBusy = false
				restoreShiftLockAfterFarm()
			end
		end)
		return true
	end

	function forestNpcSystem.toggleWalkToMerchant()
		if forestNpcSystem.manualMode == "merchant" then
			forestNpcSystem.stopManual()
			setMerchantStatus("Cancelled", Color3.fromRGB(148, 163, 184))
			return false
		end
		local npc = forestNpcSystem.findWanderingMerchant()
		if not npc then
			setMerchantStatus("Merchant not spawned", Color3.fromRGB(148, 163, 184))
			return false
		end
		manualToken += 1
		local myToken = manualToken
		forestNpcSystem.manualMode = "merchant"
		forestNpcSystem.isBusy = true

		task.spawn(function()
			local reached = walkNearNpc(npc, 10, 120, function()
				return manualToken ~= myToken
			end, setMerchantStatus, "Walking to Merchant")
			if reached and manualToken == myToken then
				triggerNpcPrompt(npc)
				setMerchantStatus("Opened Merchant Shop!", Color3.fromRGB(134, 239, 172))
			elseif manualToken == myToken then
				setMerchantStatus("Could not reach Merchant", Color3.fromRGB(245, 140, 125))
			end
			if manualToken == myToken then
				forestNpcSystem.manualMode = nil
				forestNpcSystem.isBusy = false
				restoreShiftLockAfterFarm()
			end
		end)
		return true
	end

	function forestNpcSystem.learnMonkSkillNow(skillId)
		if currentZone ~= "Pran" then
			setMonkStatus("Forest Only", Color3.fromRGB(148, 163, 184))
			return false
		end
		local ms = forestNpcSystem.getMonkState()
		if (skillId == "Z" and ms.ownZ) or (skillId == "X" and ms.ownX) then
			setMonkStatus("Skill " .. tostring(skillId) .. " already learned!", Color3.fromRGB(134, 239, 172))
			return false
		end
		local _, learnRem, closedRem = getMonkRemotes()
		if not learnRem then
			setMonkStatus("Monk remote not found", Color3.fromRGB(245, 130, 125))
			return false
		end
		local npc = forestNpcSystem.findWanderingMonk()
		if not npc then
			setMonkStatus("Monk not spawned", Color3.fromRGB(148, 163, 184))
			return false
		end

		manualToken += 1
		local myToken = manualToken
		forestNpcSystem.manualMode = "monk"
		forestNpcSystem.isBusy = true

		task.spawn(function()
			local reached = walkNearNpc(npc, 10, 120, function()
				return manualToken ~= myToken
			end, setMonkStatus, "Walking to Monk")
			if reached and manualToken == myToken then
				triggerNpcPrompt(npc)
				task.wait(0.45)
				setMonkStatus("Learning Skill " .. tostring(skillId) .. "...", Color3.fromRGB(251, 191, 36))
				local ok, res = pcall(function()
					return learnRem:InvokeServer(skillId)
				end)
				if ok and type(res) == "table" and res.ok then
					if forestNpcSystem.monkSkills[skillId] then
						forestNpcSystem.monkSkills[skillId].owned = true
					end
					setMonkStatus("Learned Skill " .. tostring(skillId) .. "!", Color3.fromRGB(134, 239, 172))
				else
					local code = (ok and type(res) == "table" and res.code) or "fail"
					local msgMap = {
						broke = "Not enough SoulOrbs",
						far = "Too far from Monk",
						saving = "Saving busy, retry",
						fail = "Need Arkom item / cannot learn yet",
					}
					setMonkStatus("Monk: " .. (msgMap[code] or tostring(code)), Color3.fromRGB(245, 140, 125))
				end
				if closedRem then pcall(function() closedRem:FireServer() end) end
				if type(forestNpcSystem.onMonkDataUpdated) == "function" then
					pcall(forestNpcSystem.onMonkDataUpdated)
				end
			end
			if manualToken == myToken then
				forestNpcSystem.manualMode = nil
				forestNpcSystem.isBusy = false
				restoreShiftLockAfterFarm()
			end
		end)
		return true
	end

	function forestNpcSystem.toggleWalkToMonk()
		if forestNpcSystem.manualMode == "monk" then
			forestNpcSystem.stopManual()
			setMonkStatus("Cancelled", Color3.fromRGB(148, 163, 184))
			return false
		end
		local npc = forestNpcSystem.findWanderingMonk()
		if not npc then
			setMonkStatus("Monk not spawned", Color3.fromRGB(148, 163, 184))
			return false
		end
		manualToken += 1
		local myToken = manualToken
		forestNpcSystem.manualMode = "monk"
		forestNpcSystem.isBusy = true

		task.spawn(function()
			local reached = walkNearNpc(npc, 10, 120, function()
				return manualToken ~= myToken
			end, setMonkStatus, "Walking to Monk")
			if reached and manualToken == myToken then
				triggerNpcPrompt(npc)
				setMonkStatus("At Monk!", Color3.fromRGB(134, 239, 172))
			elseif manualToken == myToken then
				setMonkStatus("Could not reach Monk", Color3.fromRGB(245, 140, 125))
			end
			if manualToken == myToken then
				forestNpcSystem.manualMode = nil
				forestNpcSystem.isBusy = false
				restoreShiftLockAfterFarm()
			end
		end)
		return true
	end

	local function runAutoMerchantVisit(npc)
		local _, buyRem, talkingRem = getMerchantRemotes()
		if not buyRem then return end
		local deficits = forestNpcSystem.getMerchantDeficits()
		if #deficits == 0 then return end

		forestNpcSystem.isBusy = true
		local reached = walkNearNpc(npc, 11, 110, function()
			if not state.autoMerchantBuy or forestNpcSystem.manualMode ~= nil or killAuraEngaged then return true end
			if type(worldSystem.isExtractActive) == "function" and worldSystem.isExtractActive() then return true end
			local s = worldSystem.getSnapshot()
			return not s.isDay
		end, setMerchantStatus, "Auto Merchant")

		if reached and isRunning and state.autoMerchantBuy then
			triggerNpcPrompt(npc)
			task.wait(0.55)
			local boughtAny = false
			local stockedMap = nil
			if #forestNpcSystem.merchantItems > 0 then
				stockedMap = {}
				for _, it in ipairs(forestNpcSystem.merchantItems) do
					if type(it) == "table" and type(it.id) == "string" then
						stockedMap[it.id] = it
					end
				end
			end

			for _, d in ipairs(forestNpcSystem.getMerchantDeficits()) do
				if not isRunning or not state.autoMerchantBuy or killAuraEngaged then break end
				if stockedMap and not stockedMap[d.id] then
					continue
				end
				local meta = MERCHANT_ITEM_META[d.id]
				local packSize = (stockedMap and stockedMap[d.id] and tonumber(stockedMap[d.id].amount)) or (meta and meta.pack) or 1
				local tries = 0
				while isRunning and state.autoMerchantBuy and not killAuraEngaged and tries < 40 do
					tries += 1
					local cur = forestNpcSystem.getItemOwnedCount(d.id)
					local rem = d.target - cur
					if rem <= 0 then break end
					local packsNeeded = math.clamp(math.ceil(rem / math.max(1, packSize)), 1, 10)
					setMerchantStatus(string.format("Auto Buy %s (%d/%d)...", d.id, cur, d.target), Color3.fromRGB(56, 189, 248))
					local ok, res = pcall(function()
						return buyRem:InvokeServer(d.id, packsNeeded)
					end)
					if ok and type(res) == "table" and res.ok then
						boughtAny = true
						task.wait(0.22)
					else
						break
					end
				end
			end

			if talkingRem then pcall(function() talkingRem:FireServer() end) end
			if boughtAny then
				setMerchantStatus("Auto Buy Done!", Color3.fromRGB(134, 239, 172))
				merchantAutoCooldownUntil = os.clock() + 12
			else
				setMerchantStatus("Merchant: No matching stock / low coins", Color3.fromRGB(245, 190, 120))
				merchantAutoCooldownUntil = os.clock() + 30
			end
		else
			merchantAutoCooldownUntil = os.clock() + 15
		end

		forestNpcSystem.isBusy = false
		restoreShiftLockAfterFarm()
	end

	local function runAutoMonkVisit(npc)
		local _, learnRem, closedRem = getMonkRemotes()
		if not learnRem then return end
		local ms = forestNpcSystem.getMonkState()
		if not ms.arkomOwned or ms.allOwned or #ms.needed == 0 then return end

		forestNpcSystem.isBusy = true
		local reached = walkNearNpc(npc, 10, 110, function()
			if not state.autoMonkLearn or forestNpcSystem.manualMode ~= nil or killAuraEngaged then return true end
			if type(worldSystem.isExtractActive) == "function" and worldSystem.isExtractActive() then return true end
			local s = worldSystem.getSnapshot()
			return not s.isDay
		end, setMonkStatus, "Auto Monk")

		if reached and isRunning and state.autoMonkLearn then
			triggerNpcPrompt(npc)
			task.wait(0.55)
			local learnedAny = false
			local curState = forestNpcSystem.getMonkState()
			for _, skillId in ipairs(curState.needed) do
				if not isRunning or not state.autoMonkLearn or killAuraEngaged then break end
				setMonkStatus("Auto Learning " .. skillId .. "...", Color3.fromRGB(251, 191, 36))
				local ok, res = pcall(function()
					return learnRem:InvokeServer(skillId)
				end)
				if ok and type(res) == "table" and res.ok then
					learnedAny = true
					if forestNpcSystem.monkSkills[skillId] then
						forestNpcSystem.monkSkills[skillId].owned = true
					end
					task.wait(0.35)
				end
			end
			if closedRem then pcall(function() closedRem:FireServer() end) end
			if type(forestNpcSystem.onMonkDataUpdated) == "function" then
				pcall(forestNpcSystem.onMonkDataUpdated)
			end
			if learnedAny then
				setMonkStatus("Auto Learn Done!", Color3.fromRGB(134, 239, 172))
				monkAutoCooldownUntil = os.clock() + 15
			else
				setMonkStatus("Monk: Need more SoulOrbs / Arkom", Color3.fromRGB(245, 190, 120))
				monkAutoCooldownUntil = os.clock() + 35
			end
		else
			monkAutoCooldownUntil = os.clock() + 15
		end

		forestNpcSystem.isBusy = false
		restoreShiftLockAfterFarm()
	end

	function forestNpcSystem.startLoop()
		local mOpen = select(1, getMerchantRemotes())
		if mOpen and mOpen:IsA("RemoteEvent") then
			table.insert(connections, mOpen.OnClientEvent:Connect(function(payload)
				if not isRunning or type(payload) ~= "table" or type(payload.items) ~= "table" then return end
				forestNpcSystem.merchantItems = payload.items
				if type(forestNpcSystem.onMerchantItemsUpdated) == "function" then
					pcall(forestNpcSystem.onMerchantItemsUpdated)
				end
			end))
		end

		local kOpen = select(1, getMonkRemotes())
		if kOpen and kOpen:IsA("RemoteEvent") then
			table.insert(connections, kOpen.OnClientEvent:Connect(function(payload)
				if not isRunning or type(payload) ~= "table" or payload.stage ~= "skills" or type(payload.skills) ~= "table" then return end
				for _, sid in ipairs({ "Z", "X" }) do
					if type(payload.skills[sid]) == "table" then
						forestNpcSystem.monkSkills[sid] = {
							price = tonumber(payload.skills[sid].price) or 0,
							owned = payload.skills[sid].owned == true,
						}
					end
				end
				if type(forestNpcSystem.onMonkDataUpdated) == "function" then
					pcall(forestNpcSystem.onMonkDataUpdated)
				end
			end))
		end

		task.spawn(function()
			while isRunning do
				if currentZone ~= "Pran" then
					task.wait(2.0)
					continue
				end

				local ch = localPlayer.Character
				local myRoot = ch and ch:FindFirstChild("HumanoidRootPart")
				local merchant, mPos = forestNpcSystem.findWanderingMerchant()
				local monk, kPos = forestNpcSystem.findWanderingMonk()

				-- แจ้งเตือนเมื่อพ่อค้าพเนจรเกิดใหม่
				if merchant and merchant ~= lastSeenMerchant then
					lastSeenMerchant = merchant
					if state.notifyMerchantSpawn then
						local d = (myRoot and mPos) and math.floor((mPos - myRoot.Position).Magnitude) or 0
						pcall(function()
							StarterGui:SetCore("SendNotification", {
								Title = "Leon Hub: พ่อค้าพเนจรเกิดแล้ว!",
								Text = string.format("Wandering Merchant (%dm)", d),
								Duration = 6,
							})
						end)
					end
				elseif not merchant then
					lastSeenMerchant = nil
				end

				-- แจ้งเตือนเมื่อพระเกิดใหม่
				if monk and monk ~= lastSeenMonk then
					lastSeenMonk = monk
					if state.notifyMonkSpawn then
						local d = (myRoot and kPos) and math.floor((kPos - myRoot.Position).Magnitude) or 0
						pcall(function()
							StarterGui:SetCore("SendNotification", {
								Title = "Leon Hub: พระเกิดแล้ว!",
								Text = string.format("Wandering Monk (%dm)", d),
								Duration = 6,
							})
						end)
					end
				elseif not monk then
					lastSeenMonk = nil
				end

				-- ตอนเช้า (Day): ถ้าเปิดอัตโนมัติและเงื่อนไขครบ ให้เดินไปหาพระ/พ่อค้าเลย
				local extractActive = (type(worldSystem.isExtractActive) == "function" and worldSystem.isExtractActive())
				local snap = worldSystem.getSnapshot()
				local now = os.clock()
				if snap.isDay and not extractActive and not forestNpcSystem.isBusy and forestNpcSystem.manualMode == nil
					and not sleepSystem.isBusy and not killAuraEngaged and not autoEatEngaged and not isCharacterPossessed()
				then
					if state.autoMonkLearn and monk and now >= monkAutoCooldownUntil then
						local ms = forestNpcSystem.getMonkState()
						if ms.arkomOwned and not ms.allOwned and #ms.needed > 0 then
							runAutoMonkVisit(monk)
						end
					elseif state.autoMerchantBuy and merchant and now >= merchantAutoCooldownUntil then
						local coins = tonumber(localPlayer:GetAttribute("GhoulCoins")) or 0
						if coins > 0 and #forestNpcSystem.getMerchantDeficits() > 0 then
							runAutoMerchantVisit(merchant)
						end
					end
				end

				task.wait(1.5)
			end
		end)
	end
end

-- ==========================================
-- ระบบ Anti-AFK + Auto Rejoin / Rejoin Forest (via Lobby)
-- ==========================================
local antiAfkRejoin = {}
do
	local TeleportService = game:GetService("TeleportService")
	local GuiService = game:GetService("GuiService")
	local VirtualUser = nil
	local CoreGui = nil
	pcall(function()
		VirtualUser = game:GetService("VirtualUser")
	end)
	pcall(function()
		CoreGui = game:GetService("CoreGui")
	end)

	local isTeleporting = false
	local rejoinSuppressed = false

	function antiAfkRejoin.suppressAutoRejoin()
		rejoinSuppressed = true
		state.autoRejoin = false
	end

	function antiAfkRejoin.isSuppressed()
		return rejoinSuppressed == true
	end

	local function tryQueueReload()
		local queueFn = (type(queue_on_teleport) == "function" and queue_on_teleport)
			or (type(syn) == "table" and type(syn.queue_on_teleport) == "function" and syn.queue_on_teleport)
			or (type(queueonteleport) == "function" and queueonteleport)
			or nil
		if not queueFn then
			return
		end
		local code = nil
		if runtimeEnv and type(runtimeEnv[ENV_RELOAD_KEY]) == "string" and #runtimeEnv[ENV_RELOAD_KEY] > 0 then
			code = runtimeEnv[ENV_RELOAD_KEY]
		elseif runtimeEnv and type(runtimeEnv.LeonHub_ReloadCode) == "string" and #runtimeEnv.LeonHub_ReloadCode > 0 then
			code = runtimeEnv.LeonHub_ReloadCode
		elseif type(readfile) == "function" then
			local candidates = {
				"Leon_Hub_v3.luau",
				"LeonHub/Leon_Hub_v3.luau",
				"LeonHub/loader.lua",
				"LeonHub/loader.luau",
				"LeonHub/main.lua",
				"LeonHub/main.luau",
			}
			for _, path in ipairs(candidates) do
				local okExists, exists = true, true
				if type(isfile) == "function" then
					okExists, exists = pcall(isfile, path)
				end
				if okExists and exists then
					local okRead, content = pcall(readfile, path)
					if okRead and type(content) == "string" and #content > 0 then
						code = content
						break
					end
				end
			end
		end
		if type(code) == "string" and #code > 0 then
			pcall(queueFn, code)
		end
	end

	function antiAfkRejoin.rejoinToLobby(reason, statusCallback)
		if rejoinSuppressed and reason ~= "Manual" then
			return false
		end
		if isTeleporting then
			return false
		end
		isTeleporting = true
		pcall(configManager.save)
		pcall(tryQueueReload)

		if type(statusCallback) == "function" then
			pcall(statusCallback, "Teleporting to Lobby...", Color3.fromRGB(245, 205, 110))
		end

		local ok, err = pcall(function()
			TeleportService:Teleport(LOBBY_PLACE_ID, localPlayer)
		end)
		if not ok then
			isTeleporting = false
			if type(statusCallback) == "function" then
				pcall(statusCallback, "Rejoin failed: " .. tostring(err), Color3.fromRGB(245, 130, 125))
			end
			return false
		end

		task.delay(8, function()
			isTeleporting = false
		end)
		return true
	end

	function antiAfkRejoin.start()
		-- 1. Anti-AFK ทำงานอัตโนมัติเบื้องหลังตลอดเวลาที่รันสคริปต์ (กันโดนเตะ 20 นาที)
		pcall(function()
			local idledConn = localPlayer.Idled:Connect(function()
				if not isRunning then
					return
				end
				pcall(function()
					local vu = VirtualUser or game:GetService("VirtualUser")
					VirtualUser = vu
					vu:CaptureController()
					vu:ClickButton2(Vector2.new())
				end)
			end)
			table.insert(connections, idledConn)
		end)

		-- 2. Auto Rejoin เมื่อเกิด Error/Disconnect ผ่าน GuiService.ErrorMessageChanged
		pcall(function()
			local errConn = GuiService.ErrorMessageChanged:Connect(function()
				if not isRunning or not state.autoRejoin or rejoinSuppressed then
					return
				end
				local okMsg, msg = pcall(function()
					return GuiService:GetErrorMessage()
				end)
				if okMsg and type(msg) == "string" and msg ~= "" then
					task.delay(0.5, function()
						if isRunning and state.autoRejoin and not rejoinSuppressed then
							antiAfkRejoin.rejoinToLobby("GuiError")
						end
					end)
				end
			end)
			table.insert(connections, errConn)
		end)

		-- 3. Auto Rejoin เมื่อมีหน้าต่าง Kick/ErrorPrompt บน CoreGui.RobloxPromptGui.promptOverlay
		pcall(function()
			local promptGui = CoreGui and CoreGui:FindFirstChild("RobloxPromptGui")
			local overlay = promptGui and promptGui:FindFirstChild("promptOverlay")
			if overlay then
				local promptConn = overlay.ChildAdded:Connect(function(child)
					if not isRunning or not state.autoRejoin or rejoinSuppressed then
						return
					end
					if child and (child.Name == "ErrorPrompt" or string.find(string.lower(tostring(child.Name)), "error", 1, true)) then
						task.delay(0.5, function()
							if isRunning and state.autoRejoin and not rejoinSuppressed then
								antiAfkRejoin.rejoinToLobby("ErrorPrompt")
							end
						end)
					end
				end)
				table.insert(connections, promptConn)
			end
		end)

		-- 4. ลอง Teleport ใหม่หาก Teleport ล้มเหลวขณะเปิด Auto Rejoin
		pcall(function()
			local failConn = TeleportService.TeleportInitFailed:Connect(function(player)
				if player ~= localPlayer then
					return
				end
				isTeleporting = false
				if isRunning and state.autoRejoin and not rejoinSuppressed then
					task.delay(3, function()
						if isRunning and state.autoRejoin and not rejoinSuppressed then
							antiAfkRejoin.rejoinToLobby("RetryTeleport")
						end
					end)
				end
			end)
			table.insert(connections, failConn)
		end)
	end
end

-- ==========================================
-- ระบบกันคนเข้าห้องป่า (Solo Guard — ทำงานเบื้องหลังอัตโนมัติเฉพาะโซนป่า)
-- ==========================================
do
	soloGuard.enabled = true
	soloGuard.paused = false
	soloGuard.triggered = false
	soloGuard.statusText = (currentZone == "Pran") and "Armed (Forest • 1/1 Solo)" or "Standby (Lobby • Safe)"
	soloGuard.onDisableAutoJoinUI = nil
	soloGuard.onDisableAutoRejoinUI = nil
	soloGuard.onStatusUpdated = nil
	soloGuard.onSyncToggleUI = nil

	local function setSoloStatus(msg, mode)
		soloGuard.statusText = msg
		if type(soloGuard.onStatusUpdated) == "function" then
			pcall(soloGuard.onStatusUpdated, msg, mode or "alert")
		end
		if (mode == nil or mode == "alert") and setPranStatus then
			setPranStatus("Solo Guard: " .. tostring(msg), Color3.fromRGB(248, 113, 113))
		end
	end

	function soloGuard.setEnabled(enabled, skipSave)
		soloGuard.enabled = (enabled == true)
		state.soloGuardEnabled = soloGuard.enabled
		if type(soloGuard.onSyncToggleUI) == "function" then
			pcall(soloGuard.onSyncToggleUI, soloGuard.enabled)
		end
		if not skipSave then
			pcall(configManager.save)
		end
		if soloGuard.triggered then
			return
		end
		if not soloGuard.enabled then
			setSoloStatus("Disabled (OFF)", "off")
			return
		end
		if currentZone == "Pran" then
			setSoloStatus("Armed (Forest • 1/1 Solo)", "armed")
			local list = Players:GetPlayers()
			if #list > 1 then
				soloGuard.trigger("ReEnabled:Players=" .. tostring(#list), false)
			end
		else
			setSoloStatus("Standby (Lobby • Safe)", "standby")
		end
	end

	local function restoreAllObstacleCollisionsNow()
		pcall(syncPassObstacles)
		-- คืนค่าการชนทุกชิ้นทันทีแบบ synchronous เผื่อยังมีชิ้นส่วนที่ปิดค้างอยู่
		for part in pairs(disabledObstacleParts) do
			if part and part.Parent and part:IsA("BasePart") then
				part.CanCollide = true
			end
			disabledObstacleParts[part] = nil
		end
		obstaclesCurrentlyDisabled = false
	end

	function soloGuard.trigger(reason, isManualTest)
		if soloGuard.triggered then
			return false
		end
		if not isManualTest and (not soloGuard.enabled or currentZone ~= "Pran") then
			return false
		end

		soloGuard.triggered = true
		soloGuard.paused = true

		-- 1) พักบอตให้ตัวละครหยุดยืนนิ่ง + คืนค่าการชนต้นไม้/หินทันที โดยไม่ปิดสวิตช์ Auto Farm / Kill Aura
		killAuraEngaged = false
		bossFarmEngaged = false
		pcall(stopAutoFarmMovement)
		if type(sleepSystem.stopManual) == "function" then
			pcall(sleepSystem.stopManual)
		end
		if type(forestNpcSystem.stopManual) == "function" then
			pcall(forestNpcSystem.stopManual)
		end
		restoreAllObstacleCollisionsNow()
		pcall(restoreShiftLockAfterFarm)

		local ch = localPlayer.Character
		local myHum = ch and ch:FindFirstChildOfClass("Humanoid")
		local myRoot = ch and ch:FindFirstChild("HumanoidRootPart")
		if myHum and myHum.Parent then
			myHum:Move(Vector3.zero, false)
			if myRoot and myRoot.Parent then
				myHum:MoveTo(myRoot.Position)
			end
		end

		-- 2) ปิด Auto Join Forest และ Auto Rejoin + อัปเดต UI + บันทึก Config + ล็อกไม่ให้ Auto Rejoin ดึงกลับหลังเตะตัวเอง
		state.autoJoinForest = false
		state.autoRejoin = false
		antiAfkRejoin.suppressAutoRejoin()
		if type(soloGuard.onDisableAutoJoinUI) == "function" then
			pcall(soloGuard.onDisableAutoJoinUI)
		end
		if type(soloGuard.onDisableAutoRejoinUI) == "function" then
			pcall(soloGuard.onDisableAutoRejoinUI)
		end
		pcall(configManager.save)

		setSoloStatus(string.format("Triggered (%s) — Voting Exit...", tostring(reason or "PlayerDetected")))

		-- 3) โหวตออกประตูกลับล็อบบี้ก่อน ถ้าออกไม่ได้ (เช่น ต้องใช้โหวต > 1 คน หรือเกิน ~1.8 วิแล้วยังไม่เริ่มออก) -> Kick ตัวเองทันที
		task.spawn(function()
			local startedLeaving = false
			if currentZone == "Pran" then
				local fired, evState = worldSystem.requestExitVoteNow()
				if fired then
					local deadline = os.clock() + 1.85
					while isRunning and os.clock() < deadline do
						local cur = worldSystem.getExitVoteState()
						if type(cur) == "table" then
							if cur.leaving == true then
								startedLeaving = true
								break
							end
							-- ถ้าต้องใช้คนโหวตมากกว่า 1 คน หรือประตูปิดอยู่ และเรากดโหวตไปแล้วแต่ยังไม่ครบ -> ไม่ต้องรอจนหมดเวลา
							if cur.voted == true and (tonumber(cur.need) or 1) > 1 and (tonumber(cur.votes) or 0) < (tonumber(cur.need) or 1) then
								task.wait(0.35)
								local cur2 = worldSystem.getExitVoteState()
								if type(cur2) == "table" and cur2.leaving == true then
									startedLeaving = true
								end
								break
							end
						end
						task.wait(0.1)
					end
				end
			else
				-- กรณีกดปุ่ม Test ใน Lobby: หน่วงให้เห็นสถานะปิด Auto Join/Rejoin + เซฟ Config แล้ว Kick ทดสอบ
				task.wait(1.0)
			end

			if startedLeaving then
				setSoloStatus("Exit Vote Accepted — Returning to Lobby")
				return
			end

			setSoloStatus("Kicking self: Dev ลงหัว")
			pcall(function()
				localPlayer:Kick("Dev ลงหัว")
			end)
		end)

		return true
	end

	function soloGuard.start()
		if currentZone ~= "Pran" then
			soloGuard.enabled = (state.soloGuardEnabled ~= false)
			if type(soloGuard.onSyncToggleUI) == "function" then
				pcall(soloGuard.onSyncToggleUI, soloGuard.enabled)
			end
			if soloGuard.enabled then
				setSoloStatus("Standby (Lobby • Safe)", "standby")
			else
				setSoloStatus("Disabled (OFF)", "off")
			end
			return
		end

		-- เข้าป่าคนเดียว (1/1 Solo) -> เปิด Solo Guard อัตโนมัติเสมอ
		-- เข้าป่าหลายคน (> 1 คน) -> ใช้ค่าที่ผู้ใช้เซฟไว้ใน config (ไม่บังคับเปิด)
		local initPlayers = Players:GetPlayers()
		if #initPlayers <= 1 then
			soloGuard.enabled = true
			if type(soloGuard.onSyncToggleUI) == "function" then
				pcall(soloGuard.onSyncToggleUI, true)
			end
			setSoloStatus("Armed (Forest • 1/1 Solo)", "armed")
		else
			soloGuard.enabled = (state.soloGuardEnabled ~= false)
			if type(soloGuard.onSyncToggleUI) == "function" then
				pcall(soloGuard.onSyncToggleUI, soloGuard.enabled)
			end
			if soloGuard.enabled then
				setSoloStatus("Armed (Forest • Solo Guard)", "armed")
			else
				setSoloStatus("Disabled (OFF • Party)", "off")
			end
		end

		local function checkOtherPlayers(triggerSource)
			if not isRunning or not soloGuard.enabled or currentZone ~= "Pran" or soloGuard.triggered then
				return
			end
			local list = Players:GetPlayers()
			if #list > 1 then
				soloGuard.trigger(triggerSource or ("Players=" .. tostring(#list)), false)
			end
		end

		-- เช็กทันทีเมื่อเริ่มรันในโซนป่า
		checkOtherPlayers("InitialCheck")

		-- ดักจับทันทีเมื่อมีผู้เล่นอื่นเข้าห้องป่า
		table.insert(connections, Players.PlayerAdded:Connect(function(plr)
			if not isRunning or not soloGuard.enabled or currentZone ~= "Pran" or soloGuard.triggered then
				return
			end
			if plr ~= localPlayer then
				soloGuard.trigger("PlayerJoined:" .. tostring(plr.Name), false)
			end
		end))

		-- ลูปเช็กสำรองทุก 0.5 วินาที (เฉพาะโซนป่า)
		task.spawn(function()
			while isRunning and currentZone == "Pran" and not soloGuard.triggered do
				checkOtherPlayers("PollCheck")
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
	killAuraEngaged = false
	bossFarmEngaged = false
	farmBusy.monster = false
	farmBusy.animal = false
	farmBusy.dig = false
	farmBusy.chop = false
	autoEatEngaged = false
	sleepSystem.isBusy = false
	if type(sleepSystem.stopManual) == "function" then
		pcall(sleepSystem.stopManual)
	end
	forestNpcSystem.isBusy = false
	if type(forestNpcSystem.stopManual) == "function" then
		pcall(forestNpcSystem.stopManual)
	end
	state.autoHeal = false
	state.autoEatCooked = false
	state.killAura = false
	state.showKillAuraRange = false
	state.autoSkill = false
	state.autoFireLighting = false
	state.autoPossession = false
	state.antiKnockback = false
	state.infiniteStamina = false
	state.autoDodgeTiger = false
	state.autoRejoin = false
	state.autoCook = false
	state.autoExitByDay = false
	state.autoExitOnBoss = false
	state.autoExitOnFlyingGhost = false
	state.autoExitPreBoss = false
	state.autoExitOnBloodMoon = false
	state.autoExitOnSecondLife = false
	state.autoExitOnOutOfAmmo = false
	state.autoSleepAtNight = false
	state.autoClimbDownDawn = true
	state.autoSnipeTreehouse = false
	state.autoFarmAnimals = false
	state.autoFarmMonsters = false
	state.autoFarmBosses = false
	state.autoNightMonsters = false
	state.autoDigChests = false
	state.autoChopWood = false
	state.autoMineOre = false
	state.autoRollPerk = false
	state.autoSellMeat = false
	state.autoBuyAmmo = false
	state.autoBuyBandage = false
	state.autoJoinForest = false
	state.passObstaclesManual = false
	state.fullbright = false
	state.removeFog = false
	pcall(stopAutoFarmMovement)
	capGuard.restore()

	pcall(function()
		RunService:UnbindFromRenderStep(RUN_TAG .. "_Fullbright")
	end)
	pcall(function()
		RunService:UnbindFromRenderStep(RUN_TAG .. "_AuraRing")
	end)
	pcall(function()
		RunService:UnbindFromRenderStep(RUN_TAG .. "_LadderClimb")
	end)
	pcall(function()
		RunService:UnbindFromRenderStep(RUN_TAG .. "_ChaseMove")
	end)
	pcall(campfireMarkers.cleanup)
	pcall(npcEsp.cleanup)

	for _, conn in ipairs(connections) do
		if typeof(conn) == "RBXScriptConnection" and conn.Connected then
			pcall(function() conn:Disconnect() end)
		end
	end
	table.clear(connections)

	local modelsToRemove = {}
	for model in pairs(trackedMonsters) do
		table.insert(modelsToRemove, model)
	end
	for _, model in ipairs(modelsToRemove) do
		pcall(removeMonsterESP, model)
	end

	local campfiresToRemove = {}
	for target in pairs(trackedCampfires) do
		table.insert(campfiresToRemove, target)
	end
	for _, target in ipairs(campfiresToRemove) do
		pcall(removeCampfireESP, target)
	end

	pcall(restoreObstaclesImmediate)
	pcall(restoreLighting)
	capGuard.restore()

	if markerGui then
		pcall(function()
			if markerGui.Parent then
				markerGui:Destroy()
			end
		end)
	end
	markerGui = nil

	if auraRingAdorn then
		pcall(function()
			if auraRingAdorn.Parent then
				auraRingAdorn:Destroy()
			end
		end)
	end
	auraRingAdorn = nil

	if screenGui then
		pcall(function()
			if screenGui.Parent then
				screenGui:Destroy()
			end
		end)
	end
	screenGui = nil

	if cleanupRelay then
		pcall(function()
			if cleanupRelay.Parent then
				cleanupRelay:Destroy()
			end
		end)
	end
	cleanupRelay = nil

	if runtimeEnv and runtimeEnv[ENV_REGISTRY_KEY] == instanceToken then
		runtimeEnv[ENV_REGISTRY_KEY] = nil
	end
end

instanceToken.Cleanup = cleanup
if runtimeEnv then
	runtimeEnv[ENV_REGISTRY_KEY] = instanceToken
else
	pcall(function()
		local relay = Instance.new("BindableEvent")
		relay.Name = ENV_REGISTRY_KEY
		if attachToParentSafely(relay, false) then
			cleanupRelay = relay
			cleanupRelay.Event:Connect(cleanup)
		else
			relay:Destroy()
		end
	end)
end

RunService:BindToRenderStep(RUN_TAG .. "_Fullbright", Enum.RenderPriority.Last.Value + 1000, function()
	if isRunning and (state.fullbright or state.removeFog) then
		applyFullbright()
	end
end)

do
	RunService:BindToRenderStep(RUN_TAG .. "_AuraRing", Enum.RenderPriority.Camera.Value + 5, function()
		if not isRunning or not state.showKillAuraRange or not screenGui or not screenGui.Parent then
			if auraRingAdorn and auraRingAdorn.Parent then
				auraRingAdorn.Visible = false
			end
			return
		end

		local char = localPlayer.Character
		local root = char and char:FindFirstChild("HumanoidRootPart")
		if not root or not root.Parent then
			if auraRingAdorn and auraRingAdorn.Parent then
				auraRingAdorn.Visible = false
			end
			return
		end

		if not auraRingAdorn or not auraRingAdorn.Parent then
			local ring = Instance.new("CylinderHandleAdornment")
			ring.Name = genNodeName("RNG_")
			ring.Adornee = workspace.Terrain
			ring.AlwaysOnTop = false
			ring.Transparency = 0.35
			ring.Height = 0.12
			ring.ZIndex = 1
			if attachToParentSafely(ring, true) then
				auraRingAdorn = ring
			else
				ring:Destroy()
				return
			end
		end

		local r = tonumber(state.killAuraRange) or 20
		auraRingAdorn.Radius = r
		auraRingAdorn.InnerRadius = math.max(0.5, r - 0.35)
		auraRingAdorn.CFrame = CFrame.new(root.Position - Vector3.new(0, 2.8, 0)) * CFrame.Angles(math.rad(90), 0, 0)
		auraRingAdorn.Color3 = killAuraEngaged and Color3.fromRGB(239, 68, 68) or Color3.fromRGB(16, 185, 129)
		auraRingAdorn.Visible = true
	end)
end

local existingGhosts = workspace:FindFirstChild("Ghosts")
if existingGhosts then
	bindGhostsFolder(existingGhosts)
end
local existingBeasts = workspace:FindFirstChild("Beasts")
if existingBeasts then
	bindGhostsFolder(existingBeasts)
end
for _, child in ipairs(workspace:GetChildren()) do
	if isStandaloneBossModel(child) then
		bindStandaloneBossModel(child)
	end
end
table.insert(connections, workspace.ChildAdded:Connect(function(child)
	if not isRunning then return end
	if child.Name == "Ghosts" or child.Name == "Beasts" then
		bindGhostsFolder(child)
	elseif isStandaloneBossModel(child) then
		bindStandaloneBossModel(child)
	end
end))

-- ==========================================
-- สร้าง UI โฉมใหม่ (Leon Hub v1.5 - Dark Obsidian Dashboard, 2-Column Responsive, TH/EN, 6 Themes)
-- ==========================================
local function buildLeonHubUI()
	local TweenService = game:GetService("TweenService")
	local PathfindingService = game:GetService("PathfindingService")
	local StatsService = game:GetService("Stats")

	local BASE_W = 680
	local BASE_H = 420

	-- 6 ชุดธีมสี (เปลี่ยน Accent ได้ทันทีแบบเรียลไทม์)
	local THEME_PRESETS = {
		Midnight = {
			name = "Midnight",
			labelTH = "Midnight (น้ำเงินเข้ม)",
			labelEN = "Midnight Blue",
			accent = Color3.fromRGB(59, 130, 246),
			accentDark = Color3.fromRGB(37, 99, 235),
			accentBright = Color3.fromRGB(147, 197, 253),
		},
		Crimson = {
			name = "Crimson",
			labelTH = "Crimson (แดงเข้ม)",
			labelEN = "Crimson Red",
			accent = Color3.fromRGB(239, 68, 68),
			accentDark = Color3.fromRGB(185, 28, 28),
			accentBright = Color3.fromRGB(252, 165, 165),
		},
		Emerald = {
			name = "Emerald",
			labelTH = "Emerald (เขียวมรกต)",
			labelEN = "Emerald Green",
			accent = Color3.fromRGB(34, 197, 94),
			accentDark = Color3.fromRGB(21, 128, 61),
			accentBright = Color3.fromRGB(134, 239, 172),
		},
		NeonCyber = {
			name = "NeonCyber",
			labelTH = "NeonCyber (ม่วงไซเบอร์)",
			labelEN = "Neon Cyber",
			accent = Color3.fromRGB(168, 85, 247),
			accentDark = Color3.fromRGB(126, 34, 206),
			accentBright = Color3.fromRGB(216, 180, 254),
		},
		GoldRoyal = {
			name = "GoldRoyal",
			labelTH = "GoldRoyal (ทองหรู)",
			labelEN = "Gold Royal",
			accent = Color3.fromRGB(245, 158, 11),
			accentDark = Color3.fromRGB(180, 83, 9),
			accentBright = Color3.fromRGB(253, 224, 71),
		},
		Mono = {
			name = "Mono",
			labelTH = "Mono (ขาว-เงิน)",
			labelEN = "Monochrome",
			accent = Color3.fromRGB(226, 232, 240),
			accentDark = Color3.fromRGB(100, 116, 139),
			accentBright = Color3.fromRGB(248, 250, 252),
		},
	}
	local THEME_ORDER = { "Midnight", "Crimson", "Emerald", "NeonCyber", "GoldRoyal", "Mono" }

	local activePreset = THEME_PRESETS[state.themeName] or THEME_PRESETS.Midnight
	local THEME = {
		WindowBg = Color3.fromRGB(11, 13, 18),
		HeaderBg = Color3.fromRGB(15, 18, 25),
		NavBg = Color3.fromRGB(13, 16, 22),
		FooterBg = Color3.fromRGB(14, 17, 24),
		CardBg = Color3.fromRGB(18, 22, 31),
		ControlBg = Color3.fromRGB(25, 30, 42),
		ControlHover = Color3.fromRGB(33, 40, 56),
		InputBg = Color3.fromRGB(12, 15, 21),
		Border = Color3.fromRGB(40, 48, 66),
		BorderSoft = Color3.fromRGB(30, 37, 52),
		Accent = activePreset.accent,
		AccentDark = activePreset.accentDark,
		AccentBright = activePreset.accentBright,
		Blue = Color3.fromRGB(59, 130, 246),
		Amber = Color3.fromRGB(217, 145, 36),
		Danger = Color3.fromRGB(225, 68, 68),
		Emerald = Color3.fromRGB(34, 197, 94),
		TextPrimary = Color3.fromRGB(241, 245, 249),
		TextSecondary = Color3.fromRGB(148, 163, 184),
		TextMuted = Color3.fromRGB(100, 116, 139),
	}

	-- Registry สำหรับอัปเดตสีธีมแบบเรียลไทม์
	local accentRegistry = {} -- { obj, prop, role }
	local themeRefreshCallbacks = {}

	local function registerAccent(obj, prop, role)
		table.insert(accentRegistry, { obj = obj, prop = prop, role = role or "accent" })
		if role == "accentDark" then
			obj[prop] = THEME.AccentDark
		elseif role == "accentBright" then
			obj[prop] = THEME.AccentBright
		else
			obj[prop] = THEME.Accent
		end
	end

	local function applyTheme(themeKey, skipSave)
		local preset = THEME_PRESETS[themeKey] or THEME_PRESETS.Midnight
		state.themeName = preset.name
		THEME.Accent = preset.accent
		THEME.AccentDark = preset.accentDark
		THEME.AccentBright = preset.accentBright

		for i = #accentRegistry, 1, -1 do
			local item = accentRegistry[i]
			if item.obj and item.obj.Parent then
				if item.role == "accentDark" then
					item.obj[item.prop] = THEME.AccentDark
				elseif item.role == "accentBright" then
					item.obj[item.prop] = THEME.AccentBright
				else
					item.obj[item.prop] = THEME.Accent
				end
			else
				table.remove(accentRegistry, i)
			end
		end
		for _, cb in ipairs(themeRefreshCallbacks) do
			pcall(cb)
		end
		if not skipSave then
			configManager.save()
		end
	end

	-- พจนานุกรม 2 ภาษา (TH / EN) พร้อม live update
	local I18N = {
		TH = {
			tab_Home = "หน้าแรก",
			tab_Farm = "ฟาร์ม",
			tab_Combat = "ต่อสู้",
			tab_ESP = "ESP",
			tab_NPC = "NPC",
			tab_Lobby = "ล็อบบี้",
			tab_World = "โลก",
			tab_Settings = "ตั้งค่า",

			greet_morning = "สวัสดีตอนเช้า",
			greet_afternoon = "สวัสดีตอนบ่าย",
			greet_evening = "สวัสดีตอนเย็น",
			stat_playtime = "เวลาที่เล่น",
			stat_players = "ผู้เล่นในเซิร์ฟ",
			stat_fps = "เฟรมเรต (FPS)",
			stat_ping = "ปิง (Ping)",
			card_map = "แผนที่ (Map)",
			card_session = "รอบปัจจุบัน (Current Session)",
			btn_rejoin_lobby = "กลับไปล็อบบี้ (Rejoin Lobby)",

			card_gathering = "ฟาร์มทรัพยากร (Gathering)",
			card_cooking = "ทำอาหารและเสบียง (Cooking & Food)",
			card_treehouse = "ห้างและนอนหลับ (Treehouse & Sleep)",
			card_survival = "เอาชีวิตรอด (Survival & Player)",

			card_weapons = "อาวุธต่อสู้ (Combat Weapons)",
			card_killaura = "Kill Aura และสกิลอัตโนมัติ",
			card_combatfarm = "ฟาร์มต่อสู้ (Combat Auto Farm)",
			card_animalfarm = "ฟาร์มสัตว์ (Auto Animals)",
			card_monsterfarm = "ฟาร์มมอนสเตอร์ (Monsters)",
		card_bossfarm = "ฟาร์มบอสอัตโนมัติ (Auto Boss)",

			card_esp = "สิ่งมีชีวิต & ผู้เล่น (Entities ESP)",
		card_world_esp = "วัตถุ & จุดสำคัญ (World ESP)",
			card_graphics = "กราฟิกและวิสัยทัศน์ (Graphics & Vision)",

			card_merchant = "พ่อค้าพเนจร (Wandering Merchant)",
			card_monk = "พระ & เรียนวิชาอาคม (Monk Training)",
			lbl_auto_merchant = "ซื้อของอัตโนมัติตอนเช้า (Auto Buy)",
			lbl_notify_merchant = "แจ้งเตือนเมื่อพ่อค้าเกิด",
			lbl_auto_monk = "เรียนวิชาอัตโนมัติตอนเช้า (Auto Learn)",
			lbl_notify_monk = "แจ้งเตือนเมื่อพระเกิด",

			card_autojoin = "เข้าป่าอัตโนมัติ (Auto Join Forest)",
			card_shop = "ร้านค้าอัตโนมัติ (Shop Automation)",
			card_perk = "สุ่ม Perk (Perk Gacha)",
			card_codes = "กรอกโค้ด (Redeem Codes)",

			card_worldstatus = "สถานะโลก & พยากรณ์บอส 5 วัน",
			card_extract = "ถอนตัวอัตโนมัติ (Auto Extract)",

			card_theme = "ธีมสี (Theme)",
			card_language = "ภาษา (Language)",
			card_system = "ระบบพื้นหลัง (System & Auto Rejoin)",
			card_config = "ตั้งค่าและบันทึก (Config & Save)",

			lbl_dig = "ขุดหลุมอัตโนมัติ (Auto Dig)",
		lbl_openchest = "เปิดกล่องอัตโนมัติ (Auto Open Chests)",
			lbl_chop = "ตัดไม้อัตโนมัติ (Auto Chop)",
			lbl_mine = "ขุดแร่อัตโนมัติ (Auto Mine)",
			lbl_cook = "ย่างเนื้ออัตโนมัติ (Auto Cook)",
			lbl_cook_opt = "ตั้งค่าการย่าง",
			lbl_fire = "จุดไฟอัตโนมัติ (Auto Fire)",
			lbl_eat = "กินอาหารสุกอัตโนมัติ (Auto Eat)",
			lbl_autosleep = "นอนอัตโนมัติ (Auto Sleep)",
			lbl_snipe = "ยิงสัตว์บนห้าง (Snipe Treehouse)",
			lbl_heal = "ฮีลอัตโนมัติ <= 60%",
			lbl_possess = "แก้ผีเข้าอัตโนมัติ (Auto Possession)",
			lbl_antikb = "กันกระเด็น (Anti-Knockback)",
			lbl_pass = "เดินทะลุต้นไม้/หิน (Pass Obstacles)",
			lbl_inf_stamina = "สแตมิน่าไม่จำกัด (Infinite Stamina)",
			lbl_dodge_tiger = "หลบเสือ / เสือสมิงอัตโนมัติ (Auto Dodge)",

			lbl_melee = "อาวุธประชิด (Melee)",
			lbl_gun = "อาวุธปืน (Gun)",
			lbl_killaura = "Kill Aura (มอนสเตอร์ & โจร)",
			lbl_showrange = "แสดงวงระยะ Aura 3D",
			lbl_autoskill = "ใช้สกิลอัตโนมัติ (Z / X / C)",
			lbl_animalfilter = "กรองชนิดสัตว์ (Animal Filter)",
			lbl_farm_animals = "ฟาร์มสัตว์อัตโนมัติ (Auto Animals)",
			btn_animal_use_skill = "ใช้สกิล",
			btn_animal_no_skill = "ไม่ใช้สกิล",
			lbl_farm_monsters = "ฟาร์มมอนสเตอร์ (Auto Monsters)",
		lbl_farm_bandits = "ออโต้ฆ่าโจรป่า (Auto Bandits)",
			lbl_night_monsters = "สลับตีมอนตอนกลางคืนอัตโนมัติ",
			lbl_farm_bosses = "ฟาร์มบอสอัตโนมัติ (Auto Bosses)",

			lbl_monster_esp = "Monster ESP (มอน/บอส)",
			lbl_campfire_esp = "Campfire & Treehouse ESP",
			lbl_npc_esp = "NPC ESP (พระ/พ่อค้า)",
		lbl_animal_esp = "สัตว์ป่าตามฟิลเตอร์ (Animals ESP)",
		lbl_bandit_esp = "กองโจรป่า (Bandits ESP)",
		lbl_player_esp = "ผู้เล่นอื่น (Players ESP)",
		lbl_dig_esp = "จุดขุดหลุม (DigSites ESP)",
		lbl_chest_esp = "กล่องสมบัติ (Chests ESP)",
		lbl_drop_esp = "ของดรอปโจร (Bandit Drops ESP)",
			lbl_fullbright = "มองสว่างกลางคืน (Fullbright)",
			lbl_removefog = "ลบหมอก (Remove Fog)",

			lbl_autojoin = "เข้าป่าอัตโนมัติ (Auto Join)",
			lbl_rejoin_forest = "กลับล็อบบี้เพื่อเข้าป่าใหม่",
			lbl_sellmeat = "ขายเนื้ออัตโนมัติ (Auto Sell Meat)",
			lbl_buyammo = "ซื้อกระสุนอัตโนมัติ (Auto Buy Ammo)",
			lbl_buybandage = "ซื้อผ้าพันแผลอัตโนมัติ (Auto Bandage)",
			lbl_rollperk = "สุ่ม Perk อัตโนมัติ (Auto Roll)",
			lbl_targetperks = "เลือก Perk เป้าหมาย",
			lbl_redeem_all = "รับโค้ดทั้งหมด (Redeem All)",
			lbl_redeem_one = "รับโค้ด",

			lbl_exit_day = "ออกเมื่อถึงวันที่กำหนด",
			lbl_exit_boss = "ออกเมื่อบอสเกิด (Preta/Saming)",
			lbl_exit_fly = "ออกเมื่อผีบินเกิด (Kahuk/Krasue)",
			lbl_exit_preboss = "ออกล่วงหน้าก่อนบอสเกิด (~45 วิ)",
			lbl_exit_blood = "ออกเมื่อคืน BloodMoon",
			lbl_exit_second = "ออกทันทีเมื่อใช้ Second Life",
			lbl_exit_ammo = "ออกเมื่อกระสุนหมด",

			lbl_autorejoin = "เข้าล็อบบี้อัตโนมัติเมื่อหลุด (Auto Rejoin)",
		lbl_sologuard = "กันคนเข้าห้องป่า (Solo Guard)",
			lbl_antiafk = "Anti-AFK พื้นหลัง: ทำงานอัตโนมัติตลอดเวลา",
			btn_save = "บันทึกตอนนี้",
			btn_reset = "รีเซ็ตค่าเริ่มต้น",
		},
		EN = {
			tab_Home = "Home",
			tab_Farm = "Farm",
			tab_Combat = "Combat",
			tab_ESP = "ESP",
			tab_NPC = "NPC",
			tab_Lobby = "Lobby",
			tab_World = "World",
			tab_Settings = "Settings",

			greet_morning = "Good morning",
			greet_afternoon = "Good afternoon",
			greet_evening = "Good evening",
			stat_playtime = "Playtime",
			stat_players = "Players",
			stat_fps = "FPS",
			stat_ping = "Ping (ms)",
			card_map = "Map",
			card_session = "Current Session",
			btn_rejoin_lobby = "Rejoin Lobby",

			card_gathering = "Gathering Auto Farm",
			card_cooking = "Cooking & Food",
			card_treehouse = "Treehouse & Sleep",
			card_survival = "Survival & Player",

			card_weapons = "Combat Weapons",
			card_killaura = "Kill Aura & Auto Skill",
			card_combatfarm = "Combat Auto Farm",
			card_animalfarm = "Animal Auto Farm",
			card_monsterfarm = "Monsters Auto Farm",
		card_bossfarm = "Auto Boss",

			card_esp = "Entities ESP",
		card_world_esp = "World ESP",
			card_graphics = "Graphics & Vision",

			card_merchant = "Wandering Merchant",
			card_monk = "Monk & Arkom Training",
			lbl_auto_merchant = "Auto Buy at Dawn (Deficit)",
			lbl_notify_merchant = "Notify Merchant Spawn",
			lbl_auto_monk = "Auto Learn at Dawn",
			lbl_notify_monk = "Notify Monk Spawn",

			card_autojoin = "Auto Join Forest",
			card_shop = "Shop Automation",
			card_perk = "Perk Gacha",
			card_codes = "Redeem Codes",

			card_worldstatus = "World Status & 5-Day Forecast",
			card_extract = "Auto Extract (Normal)",

			card_theme = "Theme",
			card_language = "Language",
			card_system = "System & Background",
			card_config = "Config & Save",

			lbl_dig = "Auto Dig Holes",
		lbl_openchest = "Auto Open Chests",
			lbl_chop = "Auto Chop Wood",
			lbl_mine = "Auto Mine Ore",
			lbl_cook = "Auto Cook (Roast)",
			lbl_cook_opt = "Cook Options",
			lbl_fire = "Auto Fire Lighting",
			lbl_eat = "Auto Eat (Cooked)",
			lbl_autosleep = "Auto Sleep",
			lbl_snipe = "Snipe Animals on Treehouse",
			lbl_heal = "Auto Heal <= 60%",
			lbl_possess = "Auto Possession",
			lbl_antikb = "Anti-Knockback",
			lbl_pass = "Pass Trees / Rocks",
			lbl_inf_stamina = "Infinite Stamina",
			lbl_dodge_tiger = "Auto Dodge Tiger / Saming",

			lbl_melee = "Melee Weapon (Ground)",
			lbl_gun = "Gun Weapon (Flying)",
			lbl_killaura = "Kill Aura (Monsters & Bandits)",
			lbl_showrange = "Show Aura Range",
			lbl_autoskill = "Auto Skill (Z / X / C)",
			lbl_animalfilter = "Animal Filter",
			lbl_farm_animals = "Auto Farm Animals",
			btn_animal_use_skill = "Use Skill",
			btn_animal_no_skill = "No Skill",
			lbl_farm_monsters = "Auto Farm Monsters",
		lbl_farm_bandits = "Auto Farm Bandits",
			lbl_night_monsters = "Auto Monsters at Night",
			lbl_farm_bosses = "Auto Farm Bosses",

			lbl_monster_esp = "Monster ESP",
			lbl_campfire_esp = "Campfire ESP",
			lbl_npc_esp = "NPC ESP",
		lbl_animal_esp = "Animals ESP (Filtered)",
		lbl_bandit_esp = "Bandits ESP",
		lbl_player_esp = "Players ESP",
		lbl_dig_esp = "DigSites ESP",
		lbl_chest_esp = "Chests ESP (Tier 1-3)",
		lbl_drop_esp = "Bandit Drops ESP",
			lbl_fullbright = "Fullbright",
			lbl_removefog = "Remove Fog",

			lbl_autojoin = "Auto Join Forest",
			lbl_rejoin_forest = "Rejoin Forest (via Lobby)",
			lbl_sellmeat = "Auto Sell Meat",
			lbl_buyammo = "Auto Buy Ammo",
			lbl_buybandage = "Auto Buy Bandage",
			lbl_rollperk = "Auto Roll Perk",
			lbl_targetperks = "Target Perks",
			lbl_redeem_all = "Redeem All Codes",
			lbl_redeem_one = "Redeem",

			lbl_exit_day = "Exit at Target Day",
			lbl_exit_boss = "Exit on Boss Spawn",
			lbl_exit_fly = "Exit on Flying Ghost",
			lbl_exit_preboss = "Pre-Boss Extract",
			lbl_exit_blood = "Exit on BloodMoon",
			lbl_exit_second = "Exit on Second Life",
			lbl_exit_ammo = "Exit when Out of Ammo",

			lbl_autorejoin = "Auto Rejoin (Lobby -> Forest)",
		lbl_sologuard = "Solo Guard (Forest Anti-Player)",
			lbl_antiafk = "Background Anti-AFK: Active & Protected",
			btn_save = "Save Now",
			btn_reset = "Reset Default",
		},
	}

	local textRegistry = {} -- { obj, key }
	local langRefreshCallbacks = {}

	local function tr(key)
		local dict = I18N[state.language] or I18N.TH
		return dict[key] or I18N.EN[key] or key
	end

	local SUB_TH = {
		lbl_dig = "ขุดหลุมอย่างเดียว 3 ขั้น (ไม่เปิดกล่อง)",
		lbl_openchest = "เดินเปิดเฉพาะกล่องตาม Tier และช่วงเวลาที่เลือก",
		lbl_chop = "ถือมีดฟันต้นไม้จนล้มทีละต้น",
		lbl_mine = "ถืออีเต้อขุดหินจนแตกทั้งก้อน",
		lbl_cook = "วนย่างอัตโนมัติ • เนื้อทุกชนิด",
		lbl_fire = "เล่นมินิเกมจุดไฟกองไฟให้อัตโนมัติ",
		lbl_autosleep = "กลางวันขึ้นห้างรอ/ยิงสัตว์ • กลางคืนไปนอนก่อน",
		lbl_snipe = "เดินวน 360° บนห้าง ยิงสัตว์รอบป่า",
		lbl_possess = "กดแก้มินิเกมผีเข้าสิงให้อัตโนมัติ",
		lbl_antikb = "กันโดนมอนสเตอร์ตีกระเด็นอย่างปลอดภัย",
		lbl_pass = "เดินทะลุต้นไม้และก้อนหินได้",
		lbl_inf_stamina = "วิ่งได้ตลอดเวลา สแตมิน่าไม่ลด",
		lbl_dodge_tiger = "พุ่งหลบด้านข้างอัตโนมัติเมื่อเสือหรือเสือสมิงพุ่งงับ",
		lbl_killaura = "ตีผี บอส และกองโจรอัตโนมัติ (ใกล้มีด / ไกล-บินปืน)",
		lbl_showrange = "แสดงวงกลมระยะ Aura 3 มิติรอบตัว",
		lbl_autoskill = "กดสกิลอาวุธ Z / X / C อัตโนมัติเมื่อมีมอนเดินพื้น > 2 ตัว",
		lbl_farm_animals = "ล่าสัตว์ที่เลือกตามโหมดอาวุธ (มีด / ปืน / ออโต้)",
		lbl_farm_monsters = "ฟาร์มผีทั่วไป (เปิดพร้อมบอสและโหมดอื่นได้)",
		lbl_night_monsters = "มืดเปิดผี+บอสอัตโนมัติ • เช้ากลับไปฟาร์มเดิม",
		lbl_farm_bandits = "ใช้ปืนพกคู่ (ไกลสลับไรเฟิล) + กดสกิล + แดชหลบอัตโนมัติ",
		lbl_farm_bosses = "เปรต(ไรเฟิล) • กระหัง(ยิงตัวจริง) • เสือสมิง(แยกเฟส + ร่างปลอม)",
		lbl_monster_esp = "ผีทั่วไปสีแดง • บอสสีทอง ทะลุกำแพง",
		lbl_campfire_esp = "ปักหมุดเพชรแสดงกองไฟและห้างส่องสัตว์",
		lbl_npc_esp = "ไฮไลต์พระธุดงค์ พ่อค้าเร่ และ NPC ในแมพ",
		lbl_animal_esp = "ไฮไลต์เฉพาะสัตว์ที่เลือกใน Animal Filter + ระยะ (m)",
		lbl_bandit_esp = "ไฮไลต์กองโจรป่า (Bandits) + ระยะ (m)",
		lbl_player_esp = "ไฮไลต์ผู้เล่นอื่นพร้อมชื่อ เลือด (%) และระยะ (m)",
		lbl_dig_esp = "แสดงป้ายจุดขุดหลุมในป่า + ระยะ (m)",
		lbl_chest_esp = "ไฮไลต์กล่องตาม Tier ที่เลือกในหน้าฟาร์ม (T1 ฟ้า • T2 ม่วง • T3 ทอง)",
		lbl_drop_esp = "แสดงป้ายของดรอปจากกองโจร + ระยะ (m)",
		lbl_fullbright = "ปรับแสงสว่างชัดทั้งกลางวันและกลางคืน",
		lbl_removefog = "ลบหมอกและควันในป่าให้มองเห็นไกลสุด",
		lbl_autojoin = "เดินไป Pad_1 ตั้งโหมดความยากแล้วกดเข้าป่าเอง",
		lbl_sellmeat = "เดินไปร้าน NPC แล้วขายเนื้อดิบทั้งหมด",
		lbl_buyammo = "ซื้อกระสุนชนิดที่เลือกเติมให้ถึงเป้าหมาย",
		lbl_buybandage = "ซื้อผ้าพันแผล (75 เหรียญ) ให้ครบก่อนเข้าป่า",
		lbl_exit_day = "โหวตประตูกลับล็อบบี้อัตโนมัติเมื่อถึงวันที่ตั้งไว้",
		lbl_exit_boss = "กลับล็อบบี้เมื่อบอสผีเปรตหรือเสือสมิงเกิด",
		lbl_exit_fly = "กลับล็อบบี้เมื่อพบผีบิน (กระหัง / กระสือ)",
		lbl_exit_preboss = "กลับล็อบบี้ล่วงหน้า ~45 วิ ก่อนคืนบอส",
		lbl_exit_blood = "กลับล็อบบี้เมื่อเข้าคืนพระจันทร์สีเลือด",
		lbl_exit_second = "โหวตกลับล็อบบี้ทันทีเมื่อ Second Life ทำงาน",
		lbl_exit_ammo = "โหวตกลับล็อบบี้เมื่อกระสุนที่เลือกหมด (0 นัด)",
		lbl_autorejoin = "เข้าล็อบบี้อัตโนมัติเมื่อหลุดหรือโดนเตะ",
		lbl_sologuard = "ออกห้องอัตโนมัติเมื่อมีคนอื่นเข้าป่า (เปิดอัตโนมัติเมื่อเข้าป่าคนเดียว)",
		lbl_auto_merchant = "เช้าแล้วพ่อค้าเกิดจะเดินไปซื้อจนครบจำนวนที่ตั้ง (ถ้าครบแล้วไม่ไป)",
		lbl_notify_merchant = "เด้งแจ้งเตือนทันทีเมื่อพ่อค้าพเนจรเกิดในป่า",
		lbl_auto_monk = "เช้าแล้วพระเกิด+มีอาคมจะเดินไปเรียน Z/X ให้เลย (เรียนครบแล้วไม่ไป)",
		lbl_notify_monk = "เด้งแจ้งเตือนทันทีเมื่อพระเกิดในป่า",
	}

	local fontSizeRegistry = {} -- { { obj = GuiObject, base = number } }

	local function hasThaiChars(s)
		if type(s) ~= "string" or s == "" then
			return false
		end
		return string.find(s, "\224[\184\185]") ~= nil
	end

	local function applyThaiSizeFor(obj, baseSize)
		if not obj or not obj.Parent then
			return
		end
		local base = tonumber(baseSize) or 11
		local txt = tostring(obj.Text or "")
		if hasThaiChars(txt) then
			if base <= 12 then
				obj.TextSize = base + 3
			elseif base <= 14 then
				obj.TextSize = base + 2
			else
				obj.TextSize = base + 1
			end
		else
			obj.TextSize = base
		end
	end

	local function refreshAllThaiTextSizes()
		for i = #fontSizeRegistry, 1, -1 do
			local item = fontSizeRegistry[i]
			if item.obj and item.obj.Parent then
				applyThaiSizeFor(item.obj, item.base)
			else
				table.remove(fontSizeRegistry, i)
			end
		end
	end

	local function registerText(obj, key)
		table.insert(textRegistry, { obj = obj, key = key })
		obj.Text = tr(key)
		for i = #fontSizeRegistry, 1, -1 do
			if fontSizeRegistry[i].obj == obj then
				applyThaiSizeFor(obj, fontSizeRegistry[i].base)
				break
			end
		end
	end

	local function applyLanguage(langCode, skipSave)
		state.language = (langCode == "EN") and "EN" or "TH"
		for i = #textRegistry, 1, -1 do
			local item = textRegistry[i]
			if item.obj and item.obj.Parent then
				item.obj.Text = tr(item.key)
			else
				table.remove(textRegistry, i)
			end
		end
		for _, cb in ipairs(langRefreshCallbacks) do
			pcall(cb)
		end
		refreshAllThaiTextSizes()
		if not skipSave then
			configManager.save()
		end
	end

	-- Helpers UI พื้นฐาน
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

	local function applyFont(label, weightName)
		local ok = pcall(function()
			local weight = Enum.FontWeight[weightName] or Enum.FontWeight.Medium
			label.FontFace = Font.new("rbxasset://fonts/families/GothamSSm.json", weight, Enum.FontStyle.Normal)
		end)
		if not ok then
			label.Font = (weightName == "Bold" or weightName == "ExtraBold") and Enum.Font.GothamBold
				or (weightName == "SemiBold" and Enum.Font.GothamSemibold or Enum.Font.GothamMedium)
		end
		local baseSz = tonumber(label.TextSize) or 11
		table.insert(fontSizeRegistry, { obj = label, base = baseSz })
		applyThaiSizeFor(label, baseSz)
	end

	local function tweenObj(obj, duration, props)
		if not obj or not obj.Parent then return end
		local ok, tw = pcall(function()
			return TweenService:Create(obj, TweenInfo.new(duration, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), props)
		end)
		if ok and tw then
			tw:Play()
		else
			for k, v in pairs(props) do
				pcall(function() obj[k] = v end)
			end
		end
	end

	-- ScreenGui หลัก (ย้ายไป gethui/CoreGui และสุ่มชื่อ)
	screenGui = Instance.new("ScreenGui")
	screenGui.Name = genNodeName("SG_")
	screenGui.ResetOnSpawn = false
	screenGui.IgnoreGuiInset = true
	screenGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	screenGui.DisplayOrder = 105
	attachToParentSafely(screenGui, false)

	-- ==========================================
	-- ปุ่มลอย "LH" (รีเซ็ตตำแหน่งเริ่มต้นทุกครั้งที่รันใหม่ + รองรับลาก/แตะบนมือถือ)
	-- ==========================================
	local DEFAULT_PILL_POS = UDim2.new(0, 14, 0.5, -24)
	state.pillPos = nil
	local togglePill = Instance.new("TextButton")
	togglePill.Name = genNodeName("BTN_")
	togglePill.Size = UDim2.fromOffset(48, 48)
	togglePill.Position = DEFAULT_PILL_POS
	togglePill.BackgroundColor3 = THEME.HeaderBg
	togglePill.BorderSizePixel = 0
	togglePill.AutoButtonColor = false
	togglePill.Text = "LH"
	togglePill.TextColor3 = THEME.Accent
	togglePill.TextSize = 15
	togglePill.ZIndex = 40
	applyFont(togglePill, "ExtraBold")
	togglePill.Parent = screenGui
	addCorner(togglePill, 24)
	local pillStroke = addStroke(togglePill, THEME.Accent, 1.5, 0.25)
	registerAccent(togglePill, "TextColor3", "accent")
	registerAccent(pillStroke, "Color", "accent")

	local pillDot = Instance.new("Frame")
	pillDot.Name = "ActiveDot"
	pillDot.Size = UDim2.fromOffset(10, 10)
	pillDot.Position = UDim2.new(1, -11, 0, 2)
	pillDot.BackgroundColor3 = THEME.TextMuted
	pillDot.BorderSizePixel = 0
	pillDot.ZIndex = 41
	pillDot.Parent = togglePill
	addCorner(pillDot, 5)
	addStroke(pillDot, THEME.WindowBg, 1.5, 0)

	-- ==========================================
	-- หน้าต่างหลัก (680x420 + UIScale อัตโนมัติ)
	-- ==========================================
	local mainFrame = Instance.new("Frame")
	mainFrame.Name = genNodeName("FRM_")
	mainFrame.Size = UDim2.fromOffset(BASE_W, BASE_H)
	mainFrame.AnchorPoint = Vector2.new(0.5, 0.5)
	mainFrame.Position = UDim2.fromScale(0.5, 0.5)
	mainFrame.BackgroundColor3 = THEME.WindowBg
	mainFrame.BorderSizePixel = 0
	mainFrame.ClipsDescendants = true
	mainFrame.ZIndex = 5
	mainFrame.Parent = screenGui
	addCorner(mainFrame, 12)
	local mainStroke = addStroke(mainFrame, THEME.Border, 1, 0)

	local uiScale = Instance.new("UIScale")
	uiScale.Scale = 1
	uiScale.Parent = mainFrame

	local function updateResponsiveScale()
		local cam = workspace.CurrentCamera
		if not cam then return end
		local vp = cam.ViewportSize
		local s = math.min((vp.X - 20) / BASE_W, (vp.Y - 20) / BASE_H)
		uiScale.Scale = math.clamp(s, 0.52, 1.05)
	end
	updateResponsiveScale()
	if workspace.CurrentCamera then
		table.insert(connections, workspace.CurrentCamera:GetPropertyChangedSignal("ViewportSize"):Connect(updateResponsiveScale))
	end
	table.insert(connections, workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(function()
		updateResponsiveScale()
		if workspace.CurrentCamera then
			table.insert(connections, workspace.CurrentCamera:GetPropertyChangedSignal("ViewportSize"):Connect(updateResponsiveScale))
		end
	end))

	-- ==========================================
	-- Top Header Bar (42px)
	-- ==========================================
	local headerBar = Instance.new("Frame")
	headerBar.Name = "HeaderBar"
	headerBar.Size = UDim2.new(1, 0, 0, 42)
	headerBar.BackgroundColor3 = THEME.HeaderBg
	headerBar.BorderSizePixel = 0
	headerBar.ZIndex = 10
	headerBar.Parent = mainFrame

	local headerLine = Instance.new("Frame")
	headerLine.Size = UDim2.new(1, 0, 0, 1)
	headerLine.Position = UDim2.new(0, 0, 1, -1)
	headerLine.BackgroundColor3 = THEME.BorderSoft
	headerLine.BorderSizePixel = 0
	headerLine.ZIndex = 11
	headerLine.Parent = headerBar

	local headerLeft = Instance.new("Frame")
	headerLeft.Size = UDim2.new(1, -120, 1, 0)
	headerLeft.Position = UDim2.fromOffset(14, 0)
	headerLeft.BackgroundTransparency = 1
	headerLeft.ZIndex = 11
	headerLeft.Parent = headerBar

	local hlLayout = Instance.new("UIListLayout")
	hlLayout.FillDirection = Enum.FillDirection.Horizontal
	hlLayout.VerticalAlignment = Enum.VerticalAlignment.Center
	hlLayout.Padding = UDim.new(0, 7)
	hlLayout.SortOrder = Enum.SortOrder.LayoutOrder
	hlLayout.Parent = headerLeft

	local brandTitle = Instance.new("TextLabel")
	brandTitle.Name = "BrandTitle"
	brandTitle.LayoutOrder = 1
	brandTitle.Size = UDim2.fromOffset(0, 22)
	brandTitle.AutomaticSize = Enum.AutomaticSize.X
	brandTitle.BackgroundTransparency = 1
	brandTitle.Text = "LEON HUB"
	brandTitle.TextColor3 = THEME.Accent
	brandTitle.TextSize = 15
	brandTitle.ZIndex = 12
	applyFont(brandTitle, "ExtraBold")
	brandTitle.Parent = headerLeft
	registerAccent(brandTitle, "TextColor3", "accent")

	local verBadge = Instance.new("TextLabel")
	verBadge.LayoutOrder = 2
	verBadge.Size = UDim2.fromOffset(32, 18)
	verBadge.BackgroundColor3 = THEME.ControlBg
	verBadge.BorderSizePixel = 0
	verBadge.Text = SCRIPT_VERSION
	verBadge.TextColor3 = THEME.TextSecondary
	verBadge.TextSize = 10
	verBadge.ZIndex = 12
	applyFont(verBadge, "Bold")
	verBadge.Parent = headerLeft
	addCorner(verBadge, 5)

	local divSlash = Instance.new("TextLabel")
	divSlash.LayoutOrder = 3
	divSlash.Size = UDim2.fromOffset(14, 18)
	divSlash.BackgroundTransparency = 1
	divSlash.Text = "//"
	divSlash.TextColor3 = THEME.TextMuted
	divSlash.TextSize = 11
	divSlash.ZIndex = 12
	applyFont(divSlash, "Bold")
	divSlash.Parent = headerLeft

	local nowLbl = Instance.new("TextLabel")
	nowLbl.Name = "NowLabel"
	nowLbl.LayoutOrder = 4
	nowLbl.Size = UDim2.fromOffset(0, 18)
	nowLbl.AutomaticSize = Enum.AutomaticSize.X
	nowLbl.BackgroundTransparency = 1
	nowLbl.Text = "NOW"
	nowLbl.TextColor3 = THEME.TextMuted
	nowLbl.TextSize = 10
	nowLbl.ZIndex = 12
	applyFont(nowLbl, "Bold")
	nowLbl.Parent = headerLeft

	local zoneBadge = Instance.new("TextLabel")
	zoneBadge.Name = "ZoneBadge"
	zoneBadge.LayoutOrder = 5
	zoneBadge.Size = UDim2.fromOffset(64, 20)
	zoneBadge.BackgroundColor3 = (currentZone == "Lobby") and Color3.fromRGB(28, 52, 92) or Color3.fromRGB(20, 62, 42)
	zoneBadge.BorderSizePixel = 0
	zoneBadge.Text = (currentZone == "Lobby") and "LOBBY" or "FOREST"
	zoneBadge.TextColor3 = (currentZone == "Lobby") and Color3.fromRGB(147, 197, 253) or Color3.fromRGB(110, 231, 183)
	zoneBadge.TextSize = 10
	zoneBadge.ZIndex = 12
	applyFont(zoneBadge, "ExtraBold")
	zoneBadge.Parent = headerLeft
	addCorner(zoneBadge, 6)

	-- Header Right: Theme indicator dot + Minimize + Close
	local headerRight = Instance.new("Frame")
	headerRight.Size = UDim2.fromOffset(100, 42)
	headerRight.Position = UDim2.new(1, -110, 0, 0)
	headerRight.BackgroundTransparency = 1
	headerRight.ZIndex = 11
	headerRight.Parent = headerBar

	local hrLayout = Instance.new("UIListLayout")
	hrLayout.FillDirection = Enum.FillDirection.Horizontal
	hrLayout.HorizontalAlignment = Enum.HorizontalAlignment.Right
	hrLayout.VerticalAlignment = Enum.VerticalAlignment.Center
	hrLayout.Padding = UDim.new(0, 7)
	hrLayout.SortOrder = Enum.SortOrder.LayoutOrder
	hrLayout.Parent = headerRight

	local themeDot = Instance.new("Frame")
	themeDot.Name = "ThemeIndicatorDot"
	themeDot.LayoutOrder = 1
	themeDot.Size = UDim2.fromOffset(10, 10)
	themeDot.BackgroundColor3 = THEME.Accent
	themeDot.BorderSizePixel = 0
	themeDot.ZIndex = 12
	themeDot.Parent = headerRight
	addCorner(themeDot, 5)
	registerAccent(themeDot, "BackgroundColor3", "accent")

	local minBtn = Instance.new("TextButton")
	minBtn.Name = "MinimizeBtn"
	minBtn.LayoutOrder = 2
	minBtn.Size = UDim2.fromOffset(26, 24)
	minBtn.BackgroundColor3 = THEME.ControlBg
	minBtn.BorderSizePixel = 0
	minBtn.AutoButtonColor = false
	minBtn.Text = "–"
	minBtn.TextColor3 = THEME.TextPrimary
	minBtn.TextSize = 14
	minBtn.ZIndex = 12
	applyFont(minBtn, "Bold")
	minBtn.Parent = headerRight
	addCorner(minBtn, 6)

	local closeBtn = Instance.new("TextButton")
	closeBtn.Name = "CloseBtn"
	closeBtn.LayoutOrder = 3
	closeBtn.Size = UDim2.fromOffset(26, 24)
	closeBtn.BackgroundColor3 = Color3.fromRGB(68, 28, 34)
	closeBtn.BorderSizePixel = 0
	closeBtn.AutoButtonColor = false
	closeBtn.Text = "×"
	closeBtn.TextColor3 = Color3.fromRGB(252, 165, 165)
	closeBtn.TextSize = 15
	closeBtn.ZIndex = 12
	applyFont(closeBtn, "Bold")
	closeBtn.Parent = headerRight
	addCorner(closeBtn, 6)

	-- ==========================================
	-- Horizontal Top Navigation Bar (34px) - 7 Tabs
	-- ==========================================
	local navBar = Instance.new("Frame")
	navBar.Name = "TopNavBar"
	navBar.Size = UDim2.new(1, 0, 0, 34)
	navBar.Position = UDim2.fromOffset(0, 42)
	navBar.BackgroundColor3 = THEME.NavBg
	navBar.BorderSizePixel = 0
	navBar.ZIndex = 10
	navBar.Parent = mainFrame

	local navLine = Instance.new("Frame")
	navLine.Size = UDim2.new(1, 0, 0, 1)
	navLine.Position = UDim2.new(0, 0, 1, -1)
	navLine.BackgroundColor3 = THEME.BorderSoft
	navLine.BorderSizePixel = 0
	navLine.ZIndex = 11
	navLine.Parent = navBar

	local navHolder = Instance.new("Frame")
	navHolder.Size = UDim2.new(1, -20, 1, -8)
	navHolder.Position = UDim2.fromOffset(10, 4)
	navHolder.BackgroundTransparency = 1
	navHolder.ZIndex = 11
	navHolder.Parent = navBar

	local navLayout = Instance.new("UIListLayout")
	navLayout.FillDirection = Enum.FillDirection.Horizontal
	navLayout.VerticalAlignment = Enum.VerticalAlignment.Center
	navLayout.Padding = UDim.new(0, 5)
	navLayout.SortOrder = Enum.SortOrder.LayoutOrder
	navLayout.Parent = navHolder

	-- ==========================================
	-- Content Area (Between NavBar 76px and Footer 26px)
	-- ==========================================
	local contentArea = Instance.new("Frame")
	contentArea.Name = "ContentArea"
	contentArea.Size = UDim2.new(1, 0, 1, -102)
	contentArea.Position = UDim2.fromOffset(0, 76)
	contentArea.BackgroundTransparency = 1
	contentArea.ClipsDescendants = true
	contentArea.ZIndex = 6
	contentArea.Parent = mainFrame

	-- ==========================================
	-- Footer Bar (26px)
	-- ==========================================
	local footerBar = Instance.new("Frame")
	footerBar.Name = "FooterBar"
	footerBar.Size = UDim2.new(1, 0, 0, 26)
	footerBar.Position = UDim2.new(0, 0, 1, -26)
	footerBar.BackgroundColor3 = THEME.FooterBg
	footerBar.BorderSizePixel = 0
	footerBar.ZIndex = 10
	footerBar.Parent = mainFrame

	local footerLine = Instance.new("Frame")
	footerLine.Size = UDim2.new(1, 0, 0, 1)
	footerLine.BackgroundColor3 = THEME.BorderSoft
	footerLine.BorderSizePixel = 0
	footerLine.ZIndex = 11
	footerLine.Parent = footerBar

	local footerDot = Instance.new("Frame")
	footerDot.Size = UDim2.fromOffset(7, 7)
	footerDot.Position = UDim2.new(0, 12, 0.5, -3)
	footerDot.BackgroundColor3 = THEME.Emerald
	footerDot.BorderSizePixel = 0
	footerDot.ZIndex = 12
	footerDot.Parent = footerBar
	addCorner(footerDot, 4)

	local footerLeftLbl = Instance.new("TextLabel")
	footerLeftLbl.Name = "FooterStatusLabel"
	footerLeftLbl.Size = UDim2.new(1, -220, 1, 0)
	footerLeftLbl.Position = UDim2.fromOffset(25, 0)
	footerLeftLbl.BackgroundTransparency = 1
	footerLeftLbl.Text = localPlayer.Name .. "  •  Idle"
	footerLeftLbl.TextColor3 = THEME.TextSecondary
	footerLeftLbl.TextSize = 11
	footerLeftLbl.TextXAlignment = Enum.TextXAlignment.Left
	footerLeftLbl.TextTruncate = Enum.TextTruncate.AtEnd
	footerLeftLbl.ZIndex = 12
	applyFont(footerLeftLbl, "Medium")
	footerLeftLbl.Parent = footerBar

	local footerRightLbl = Instance.new("TextLabel")
	footerRightLbl.Size = UDim2.fromOffset(105, 26)
	footerRightLbl.Position = UDim2.new(1, -196, 0, 0)
	footerRightLbl.BackgroundTransparency = 1
	footerRightLbl.Text = "Leon Hub " .. SCRIPT_VERSION
	footerRightLbl.TextColor3 = THEME.TextMuted
	footerRightLbl.TextSize = 10
	footerRightLbl.TextXAlignment = Enum.TextXAlignment.Right
	footerRightLbl.ZIndex = 12
	applyFont(footerRightLbl, "SemiBold")
	footerRightLbl.Parent = footerBar

	local keybindChip = Instance.new("TextLabel")
	keybindChip.Size = UDim2.fromOffset(78, 17)
	keybindChip.Position = UDim2.new(1, -86, 0.5, -8)
	keybindChip.BackgroundColor3 = THEME.ControlBg
	keybindChip.BorderSizePixel = 0
	keybindChip.Text = "END"
	keybindChip.TextColor3 = THEME.TextSecondary
	keybindChip.TextSize = 9
	keybindChip.ZIndex = 12
	applyFont(keybindChip, "Bold")
	keybindChip.Parent = footerBar
	addCorner(keybindChip, 4)
	addStroke(keybindChip, THEME.BorderSoft, 1, 0)

	-- ผูก setPranStatus ให้แสดงใน Footer
	local lastStatusMsg = "Idle"
	setPranStatus = function(msg, color)
		lastStatusMsg = tostring(msg or "Idle")
		if not isRunning or not footerLeftLbl or not footerLeftLbl.Parent then
			return
		end
		footerLeftLbl.Text = localPlayer.Name .. "  •  " .. lastStatusMsg
		footerLeftLbl.TextColor3 = color or THEME.TextSecondary
		footerDot.BackgroundColor3 = color or THEME.Emerald
	end

	-- ฟังก์ชันอัปเดตจุดสถานะการทำงานบนปุ่มลอย LH
	local function refreshActivityIndicators()
		local active = anyAutoFarmActive()
			or state.killAura
			or state.autoRollPerk
			or state.autoJoinForest
			or state.autoSleepAtNight
			or state.autoSnipeTreehouse
			or sleepSystem.isBusy
		pillDot.BackgroundColor3 = active and THEME.Emerald or THEME.TextMuted
	end

	-- เปิด/ซ่อนหน้าต่าง + ลาก Header & ปุ่ม LH
	local isWindowOpen = true
	local function setWindowOpen(open)
		isWindowOpen = open == true
		mainFrame.Visible = isWindowOpen
	end

	table.insert(connections, minBtn.Activated:Connect(function()
		setWindowOpen(false)
	end))
	table.insert(connections, closeBtn.Activated:Connect(function()
		cleanup()
	end))

	-- ลากหน้าต่างจาก HeaderBar
	do
		local dragging = false
		local dragStart = nil
		local startPos = nil
		table.insert(connections, headerBar.InputBegan:Connect(function(input)
			if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
				dragging = true
				dragStart = input.Position
				startPos = mainFrame.Position
			end
		end))
		table.insert(connections, UserInputService.InputChanged:Connect(function(input)
			if not dragging then return end
			if input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch then
				local delta = input.Position - dragStart
				mainFrame.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + delta.X, startPos.Y.Scale, startPos.Y.Offset + delta.Y)
			end
		end))
		table.insert(connections, UserInputService.InputEnded:Connect(function(input)
			if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
				dragging = false
			end
		end))
	end

	-- ลากปุ่มลอย LH + กดสลับเปิด/ซ่อน (รองรับนิ้วสัมผัสหลายจุดบนมือถือ + กันหลุดขอบจอ)
	do
		local activeInput = nil
		local moved = false
		local dragStart = nil
		local startAbs = nil
		local lastToggleAt = 0

		local function triggerTogglePill()
			local now = os.clock()
			if now - lastToggleAt < 0.22 then return end
			lastToggleAt = now
			setWindowOpen(not isWindowOpen)
		end

		table.insert(connections, togglePill.InputBegan:Connect(function(input)
			if activeInput then return end
			if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
				activeInput = input
				moved = false
				dragStart = input.Position
				startAbs = togglePill.AbsolutePosition
			end
		end))
		table.insert(connections, UserInputService.InputChanged:Connect(function(input)
			if not activeInput then return end
			local isSameTouch = (activeInput.UserInputType == Enum.UserInputType.Touch and input == activeInput)
			local isMouseMove = (activeInput.UserInputType == Enum.UserInputType.MouseButton1 and input.UserInputType == Enum.UserInputType.MouseMovement)
			if isSameTouch or isMouseMove then
				local delta = input.Position - dragStart
				if delta.Magnitude > 10 then
					moved = true
				end
				if moved and startAbs then
					local cam = workspace.CurrentCamera
					local vp = cam and cam.ViewportSize or Vector2.new(1280, 720)
					local pillW = togglePill.AbsoluteSize.X > 0 and togglePill.AbsoluteSize.X or 48
					local pillH = togglePill.AbsoluteSize.Y > 0 and togglePill.AbsoluteSize.Y or 48
					local nx = math.clamp(math.floor(startAbs.X + delta.X), 4, math.max(4, math.floor(vp.X - pillW - 4)))
					local ny = math.clamp(math.floor(startAbs.Y + delta.Y), 4, math.max(4, math.floor(vp.Y - pillH - 4)))
					togglePill.Position = UDim2.fromOffset(nx, ny)
				end
			end
		end))
		table.insert(connections, UserInputService.InputEnded:Connect(function(input)
			if not activeInput then return end
			if input == activeInput then
				local wasMoved = moved
				activeInput = nil
				moved = false
				if not wasMoved then
					triggerTogglePill()
				end
			end
		end))
		table.insert(connections, togglePill.Activated:Connect(function()
			if not moved then
				triggerTogglePill()
			end
		end))
	end

	-- ==========================================
	-- ระบบแท็บแยกตามโซน:
	-- Lobby -> หน้าแรก (Home), ล็อบบี้ (Lobby), ตั้งค่า (Settings)
	-- ป่า (Pran) -> ฟาร์ม (Farm), ต่อสู้ (Combat), ESP, โลก (World), ตั้งค่า (Settings)
	-- ==========================================
	local TAB_DEFS = (currentZone == "Lobby") and {
		{ id = "Home", i18nKey = "tab_Home" },
		{ id = "Lobby", i18nKey = "tab_Lobby" },
		{ id = "Settings", i18nKey = "tab_Settings" },
	} or {
		{ id = "Farm", i18nKey = "tab_Farm" },
		{ id = "Combat", i18nKey = "tab_Combat" },
		{ id = "ESP", i18nKey = "tab_ESP" },
		{ id = "NPC", i18nKey = "tab_NPC" },
		{ id = "World", i18nKey = "tab_World" },
		{ id = "Settings", i18nKey = "tab_Settings" },
	}
	local defaultTabId = (currentZone == "Lobby") and "Home" or "Farm"
	local tabButtons = {}
	local tabStrokes = {}
	local tabPages = {}
	local currentTabId = defaultTabId

	local function refreshTabStyles()
		for _, def in ipairs(TAB_DEFS) do
			local btn = tabButtons[def.id]
			local stk = tabStrokes[def.id]
			local active = (currentTabId == def.id)
			if btn then
				btn.BackgroundColor3 = active and THEME.AccentDark or THEME.ControlBg
				btn.TextColor3 = active and THEME.TextPrimary or THEME.TextSecondary
			end
			if stk then
				stk.Color = active and THEME.Accent or THEME.BorderSoft
				stk.Transparency = active and 0.15 or 0
			end
		end
	end
	table.insert(themeRefreshCallbacks, refreshTabStyles)

	local function setActiveTab(tabId)
		if not tabPages[tabId] or not tabButtons[tabId] then
			tabId = defaultTabId
		end
		currentTabId = tabId
		state.activeTab = tabId
		for id, page in pairs(tabPages) do
			page.Visible = (id == tabId)
		end
		refreshTabStyles()
	end

	local function createTwoColumnPage(tabId, hasTopStrip)
		local page = Instance.new("ScrollingFrame")
		page.Name = genNodeName("PG_")
		page.Size = UDim2.new(1, 0, 1, 0)
		page.BackgroundTransparency = 1
		page.BorderSizePixel = 0
		page.ScrollBarThickness = 4
		page.ScrollBarImageColor3 = Color3.fromRGB(68, 82, 108)
		page.CanvasSize = UDim2.fromOffset(0, 0)
		page.AutomaticCanvasSize = Enum.AutomaticSize.Y
		page.Visible = false
		page.ZIndex = 7
		page.Parent = contentArea

		local pPad = Instance.new("UIPadding")
		pPad.PaddingTop = UDim.new(0, 10)
		pPad.PaddingBottom = UDim.new(0, 12)
		pPad.PaddingLeft = UDim.new(0, 12)
		pPad.PaddingRight = UDim.new(0, 14)
		pPad.Parent = page

		local pLayout = Instance.new("UIListLayout")
		pLayout.Padding = UDim.new(0, 8)
		pLayout.SortOrder = Enum.SortOrder.LayoutOrder
		pLayout.Parent = page

		local topStrip = nil
		if hasTopStrip then
			topStrip = Instance.new("Frame")
			topStrip.Name = "TopStrip"
			topStrip.LayoutOrder = 1
			topStrip.Size = UDim2.new(1, 0, 0, 0)
			topStrip.AutomaticSize = Enum.AutomaticSize.Y
			topStrip.BackgroundTransparency = 1
			topStrip.ZIndex = 8
			topStrip.Parent = page

			local tsLayout = Instance.new("UIListLayout")
			tsLayout.Padding = UDim.new(0, 8)
			tsLayout.SortOrder = Enum.SortOrder.LayoutOrder
			tsLayout.Parent = topStrip
		end

		local colsFrame = Instance.new("Frame")
		colsFrame.Name = "ColumnsFrame"
		colsFrame.LayoutOrder = 2
		colsFrame.Size = UDim2.new(1, 0, 0, 0)
		colsFrame.AutomaticSize = Enum.AutomaticSize.Y
		colsFrame.BackgroundTransparency = 1
		colsFrame.ZIndex = 8
		colsFrame.Parent = page

		local leftCol = Instance.new("Frame")
		leftCol.Name = "LeftCol"
		leftCol.Size = UDim2.new(0.5, -5, 0, 0)
		leftCol.AutomaticSize = Enum.AutomaticSize.Y
		leftCol.BackgroundTransparency = 1
		leftCol.ZIndex = 8
		leftCol.Parent = colsFrame

		local lLayout = Instance.new("UIListLayout")
		lLayout.Padding = UDim.new(0, 8)
		lLayout.SortOrder = Enum.SortOrder.LayoutOrder
		lLayout.Parent = leftCol

		local rightCol = Instance.new("Frame")
		rightCol.Name = "RightCol"
		rightCol.Size = UDim2.new(0.5, -5, 0, 0)
		rightCol.Position = UDim2.new(0.5, 5, 0, 0)
		rightCol.AutomaticSize = Enum.AutomaticSize.Y
		rightCol.BackgroundTransparency = 1
		rightCol.ZIndex = 8
		rightCol.Parent = colsFrame

		local rLayout = Instance.new("UIListLayout")
		rLayout.Padding = UDim.new(0, 8)
		rLayout.SortOrder = Enum.SortOrder.LayoutOrder
		rLayout.Parent = rightCol

		tabPages[tabId] = page
		return page, leftCol, rightCol, topStrip
	end

	for i, def in ipairs(TAB_DEFS) do
		local b = Instance.new("TextButton")
		b.Name = genNodeName("NV_")
		b.LayoutOrder = i
		b.Size = UDim2.new(1 / #TAB_DEFS, -4, 1, 0)
		b.BackgroundColor3 = THEME.ControlBg
		b.BorderSizePixel = 0
		b.AutoButtonColor = false
		b.TextColor3 = THEME.TextSecondary
		b.TextSize = 11
		b.ZIndex = 12
		applyFont(b, "Bold")
		b.Parent = navHolder
		addCorner(b, 7)
		local stk = addStroke(b, THEME.BorderSoft, 1, 0)
		registerText(b, def.i18nKey)

		tabButtons[def.id] = b
		tabStrokes[def.id] = stk
		table.insert(connections, b.Activated:Connect(function()
			setActiveTab(def.id)
		end))
	end

	-- ==========================================
	-- UI Component Builders (Card, SwitchRow, ActionRow)
	-- ==========================================
	local resetUICallbacks = {}

	local function createSectionCard(parent, titleKeyOrText, badgeText, order, isI18n)
		local card = Instance.new("Frame")
		card.Name = genNodeName("CD_")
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

		local lay = Instance.new("UIListLayout")
		lay.Padding = UDim.new(0, 6)
		lay.SortOrder = Enum.SortOrder.LayoutOrder
		lay.Parent = card

		local hdr = Instance.new("Frame")
		hdr.LayoutOrder = 0
		hdr.Size = UDim2.new(1, 0, 0, 18)
		hdr.BackgroundTransparency = 1
		hdr.ZIndex = 9
		hdr.Parent = card

		local titleLbl = Instance.new("TextLabel")
		titleLbl.Size = UDim2.new(1, badgeText and -88 or 0, 1, 0)
		titleLbl.BackgroundTransparency = 1
		titleLbl.TextColor3 = THEME.TextPrimary
		titleLbl.TextSize = 12
		titleLbl.TextXAlignment = Enum.TextXAlignment.Left
		titleLbl.TextTruncate = Enum.TextTruncate.AtEnd
		titleLbl.ZIndex = 10
		applyFont(titleLbl, "Bold")
		titleLbl.Parent = hdr
		if isI18n then
			registerText(titleLbl, titleKeyOrText)
		else
			titleLbl.Text = tostring(titleKeyOrText)
		end

		if badgeText then
			local bdg = Instance.new("TextLabel")
			bdg.Size = UDim2.fromOffset(82, 16)
			bdg.Position = UDim2.new(1, -82, 0.5, -8)
			bdg.BackgroundColor3 = THEME.InputBg
			bdg.BorderSizePixel = 0
			bdg.Text = badgeText
			bdg.TextColor3 = THEME.AccentBright
			bdg.TextSize = 9
			bdg.ZIndex = 10
			applyFont(bdg, "Bold")
			bdg.Parent = hdr
			addCorner(bdg, 5)
			registerAccent(bdg, "TextColor3", "accentBright")
		end

		return card, titleLbl
	end

	local function createSwitchRow(parent, titleKeyOrText, subtitleText, initialVal, order, onToggle, isI18n)
		local row = Instance.new("TextButton")
		row.Name = genNodeName("SW_")
		row.LayoutOrder = order or 1
		row.Size = UDim2.new(1, 0, 0, subtitleText and 44 or 36)
		row.BackgroundColor3 = THEME.ControlBg
		row.BorderSizePixel = 0
		row.AutoButtonColor = false
		row.Text = ""
		row.ZIndex = 9
		row.Parent = parent
		addCorner(row, 8)

		local titleLbl = Instance.new("TextLabel")
		titleLbl.Size = UDim2.new(1, -56, 0, 18)
		titleLbl.Position = UDim2.fromOffset(10, subtitleText and 5 or 9)
		titleLbl.BackgroundTransparency = 1
		titleLbl.TextColor3 = THEME.TextPrimary
		titleLbl.TextSize = 11
		titleLbl.TextXAlignment = Enum.TextXAlignment.Left
		titleLbl.TextTruncate = Enum.TextTruncate.AtEnd
		titleLbl.ZIndex = 10
		applyFont(titleLbl, "SemiBold")
		titleLbl.Parent = row
		if isI18n then
			registerText(titleLbl, titleKeyOrText)
		else
			titleLbl.Text = tostring(titleKeyOrText)
		end

		local subLbl = nil
		if subtitleText then
			subLbl = Instance.new("TextLabel")
			subLbl.Size = UDim2.new(1, -56, 0, 15)
			subLbl.Position = UDim2.fromOffset(10, 24)
			subLbl.BackgroundTransparency = 1
			local thSub = (isI18n and SUB_TH[titleKeyOrText]) or nil
			subLbl.Text = (thSub and state.language == "TH") and thSub or subtitleText
			subLbl.TextColor3 = THEME.TextSecondary
			subLbl.TextSize = 10
			subLbl.TextXAlignment = Enum.TextXAlignment.Left
			subLbl.TextTruncate = Enum.TextTruncate.AtEnd
			subLbl.ZIndex = 10
			applyFont(subLbl, "Medium")
			subLbl.Parent = row
			if thSub then
				local enSub = subtitleText
				table.insert(langRefreshCallbacks, function()
					if subLbl and subLbl.Parent then
						subLbl.Text = (state.language == "TH") and thSub or enSub
					end
				end)
			end
		end

		local track = Instance.new("Frame")
		track.Size = UDim2.fromOffset(36, 18)
		track.Position = UDim2.new(1, -44, 0.5, -9)
		track.BackgroundColor3 = THEME.InputBg
		track.BorderSizePixel = 0
		track.ZIndex = 10
		track.Parent = row
		addCorner(track, 9)

		local knob = Instance.new("Frame")
		knob.Size = UDim2.fromOffset(14, 14)
		knob.Position = UDim2.fromOffset(2, 2)
		knob.BackgroundColor3 = THEME.TextSecondary
		knob.BorderSizePixel = 0
		knob.ZIndex = 11
		knob.Parent = track
		addCorner(knob, 7)

		local value = initialVal == true

		local function applyVisual(instant)
			local targetBg = value and THEME.Accent or THEME.InputBg
			local targetKnobPos = value and UDim2.fromOffset(20, 2) or UDim2.fromOffset(2, 2)
			local targetKnobCol = value and Color3.fromRGB(255, 255, 255) or THEME.TextSecondary
			if instant then
				track.BackgroundColor3 = targetBg
				knob.Position = targetKnobPos
				knob.BackgroundColor3 = targetKnobCol
			else
				tweenObj(track, 0.14, { BackgroundColor3 = targetBg })
				tweenObj(knob, 0.14, { Position = targetKnobPos, BackgroundColor3 = targetKnobCol })
			end
		end
		applyVisual(true)
		table.insert(themeRefreshCallbacks, function()
			if track and track.Parent then
				applyVisual(true)
			end
		end)

		table.insert(connections, row.Activated:Connect(function()
			value = not value
			applyVisual(false)
			if onToggle then
				onToggle(value)
			end
		end))

		return {
			row = row,
			setValue = function(v)
				value = v == true
				applyVisual(false)
			end,
			setSubtitle = function(txt, col)
				if subLbl and subLbl.Parent then
					subLbl.Text = tostring(txt or "")
					if col then subLbl.TextColor3 = col end
				end
			end,
		}
	end

	local function createActionRow(parent, titleKeyOrText, pillText, pillColor, order, onClick, isI18n)
		local row = Instance.new("TextButton")
		row.Name = genNodeName("AC_")
		row.LayoutOrder = order or 1
		row.Size = UDim2.new(1, 0, 0, 32)
		row.BackgroundColor3 = THEME.ControlBg
		row.BorderSizePixel = 0
		row.AutoButtonColor = false
		row.Text = ""
		row.ZIndex = 9
		row.Parent = parent
		addCorner(row, 8)

		local titleLbl = Instance.new("TextLabel")
		titleLbl.Size = UDim2.new(0.54, -8, 1, 0)
		titleLbl.Position = UDim2.fromOffset(10, 0)
		titleLbl.BackgroundTransparency = 1
		titleLbl.TextColor3 = THEME.TextPrimary
		titleLbl.TextSize = 11
		titleLbl.TextXAlignment = Enum.TextXAlignment.Left
		titleLbl.TextTruncate = Enum.TextTruncate.AtEnd
		titleLbl.ZIndex = 10
		applyFont(titleLbl, "SemiBold")
		titleLbl.Parent = row
		if isI18n then
			registerText(titleLbl, titleKeyOrText)
		else
			titleLbl.Text = tostring(titleKeyOrText)
		end

		local pill = Instance.new("TextLabel")
		pill.Size = UDim2.new(0.46, -12, 0, 22)
		pill.Position = UDim2.new(0.54, 4, 0.5, -11)
		pill.BackgroundColor3 = pillColor or THEME.AccentDark
		pill.BorderSizePixel = 0
		pill.Text = tostring(pillText or "")
		pill.TextColor3 = THEME.TextPrimary
		pill.TextSize = 10
		pill.TextTruncate = Enum.TextTruncate.AtEnd
		pill.ZIndex = 10
		applyFont(pill, "Bold")
		pill.Parent = row
		addCorner(pill, 6)

		table.insert(connections, row.Activated:Connect(function()
			if onClick then onClick() end
		end))

		return row, pill
	end

	-- สร้างหน้าทั้ง 7 แท็บ
	local _, homeLeft, homeRight, homeTop = createTwoColumnPage("Home", true)
	local _, farmLeft, farmRight = createTwoColumnPage("Farm", false)
	local _, combatLeft, combatRight = createTwoColumnPage("Combat", false)
	local _, espLeft, espRight = createTwoColumnPage("ESP", false)
	local _, npcLeft, npcRight = createTwoColumnPage("NPC", false)
	local _, lobbyLeft, lobbyRight = createTwoColumnPage("Lobby", false)
	local _, worldLeft, worldRight = createTwoColumnPage("World", false)
	local _, settingsLeft, settingsRight = createTwoColumnPage("Settings", false)

	-- ตัวควบคุมโหมด Auto Farm ทั้ง 6 โหมดร่วมกัน
	local farmSwitches = {}
	local function setActiveFarmMode(modeName, enabled, skipSave)
		if modeName == "Animals" then
			state.autoFarmAnimals = enabled
			if not enabled then farmBusy.animal = false end
		elseif modeName == "Monsters" then
			state.autoFarmMonsters = enabled
			if not enabled then farmBusy.monster = false end
		elseif modeName == "Bosses" then
			state.autoFarmBosses = enabled
			if not enabled then bossFarmEngaged = false end
		elseif modeName == "Dig" then
			state.autoDigChests = enabled
			if enabled then
				state.autoChopWood = false
				state.autoMineOre = false
				farmBusy.chop = false
			elseif not state.autoOpenChests then
				farmBusy.dig = false
			end
		elseif modeName == "Chest" then
			state.autoOpenChests = enabled
			if enabled then
				state.autoChopWood = false
				state.autoMineOre = false
				farmBusy.chop = false
			elseif not state.autoDigChests then
				farmBusy.dig = false
			end
		elseif modeName == "Bandits" then
			state.autoFarmBandits = enabled
			if not enabled then farmBusy.bandit = false end
		elseif modeName == "Chop" then
			state.autoChopWood = enabled
			if enabled then
				state.autoDigChests = false
				state.autoOpenChests = false
				state.autoMineOre = false
				farmBusy.dig = false
			else
				farmBusy.chop = false
			end
		elseif modeName == "Mine" then
			state.autoMineOre = enabled
			if enabled then
				state.autoDigChests = false
				state.autoOpenChests = false
				state.autoChopWood = false
				farmBusy.dig = false
				farmBusy.chop = false
			end
		end

		if farmSwitches.Animals then farmSwitches.Animals.setValue(state.autoFarmAnimals) end
		if farmSwitches.Monsters then farmSwitches.Monsters.setValue(state.autoFarmMonsters) end
		if farmSwitches.Bandits then farmSwitches.Bandits.setValue(state.autoFarmBandits) end
		if farmSwitches.Bosses then farmSwitches.Bosses.setValue(state.autoFarmBosses) end
		if farmSwitches.Dig then farmSwitches.Dig.setValue(state.autoDigChests) end
		if farmSwitches.Chest then farmSwitches.Chest.setValue(state.autoOpenChests) end
		if farmSwitches.Chop then farmSwitches.Chop.setValue(state.autoChopWood) end
		if farmSwitches.Mine then farmSwitches.Mine.setValue(state.autoMineOre) end

		syncPassObstacles()
		refreshActivityIndicators()

		if not anyAutoFarmActive() then
			stopAutoFarmMovement()
			if setPranStatus then setPranStatus("Idle", THEME.TextSecondary) end
		end
		if not skipSave then
			configManager.save()
		end
	end

	table.insert(resetUICallbacks, function()
		if farmSwitches.Animals then farmSwitches.Animals.setValue(state.autoFarmAnimals) end
		if farmSwitches.Monsters then farmSwitches.Monsters.setValue(state.autoFarmMonsters) end
		if farmSwitches.Bandits then farmSwitches.Bandits.setValue(state.autoFarmBandits) end
		if farmSwitches.Bosses then farmSwitches.Bosses.setValue(state.autoFarmBosses) end
		if farmSwitches.Dig then farmSwitches.Dig.setValue(state.autoDigChests) end
		if farmSwitches.Chest then farmSwitches.Chest.setValue(state.autoOpenChests) end
		if farmSwitches.Chop then farmSwitches.Chop.setValue(state.autoChopWood) end
		if farmSwitches.Mine then farmSwitches.Mine.setValue(state.autoMineOre) end
		syncPassObstacles()
		refreshActivityIndicators()
	end)

	stopAllFarmModesUI = function()
		if farmSwitches.Animals then farmSwitches.Animals.setValue(false) end
		if farmSwitches.Monsters then farmSwitches.Monsters.setValue(false) end
		if farmSwitches.Bandits then farmSwitches.Bandits.setValue(false) end
		if farmSwitches.Bosses then farmSwitches.Bosses.setValue(false) end
		if farmSwitches.Dig then farmSwitches.Dig.setValue(false) end
		if farmSwitches.Chest then farmSwitches.Chest.setValue(false) end
		if farmSwitches.Chop then farmSwitches.Chop.setValue(false) end
		if farmSwitches.Mine then farmSwitches.Mine.setValue(false) end
		refreshActivityIndicators()
	end

	-- ==========================================
	-- TAB 1: HOME (Greeting + 4 Stat Cards + Map & Session)
	-- ==========================================
	local function buildHomeTab()
		local sessionStartClock = os.clock()

		local greetLbl = Instance.new("TextLabel")
		greetLbl.Name = "GreetingLabel"
		greetLbl.LayoutOrder = 1
		greetLbl.Size = UDim2.new(1, 0, 0, 22)
		greetLbl.BackgroundTransparency = 1
		greetLbl.TextColor3 = THEME.TextPrimary
		greetLbl.TextSize = 15
		greetLbl.TextXAlignment = Enum.TextXAlignment.Left
		greetLbl.ZIndex = 9
		applyFont(greetLbl, "ExtraBold")
		greetLbl.Parent = homeTop

		local function updateGreeting()
			local hr = tonumber(os.date("%H")) or 12
			local key = (hr < 12) and "greet_morning" or ((hr < 18) and "greet_afternoon" or "greet_evening")
			greetLbl.Text = tr(key) .. ", " .. localPlayer.DisplayName
		end
		updateGreeting()
		table.insert(langRefreshCallbacks, updateGreeting)

		-- 4 Stat Cards Row
		local statsRow = Instance.new("Frame")
		statsRow.Name = "StatsRow"
		statsRow.LayoutOrder = 2
		statsRow.Size = UDim2.new(1, 0, 0, 56)
		statsRow.BackgroundTransparency = 1
		statsRow.ZIndex = 9
		statsRow.Parent = homeTop

		local srLayout = Instance.new("UIListLayout")
		srLayout.FillDirection = Enum.FillDirection.Horizontal
		srLayout.Padding = UDim.new(0, 8)
		srLayout.SortOrder = Enum.SortOrder.LayoutOrder
		srLayout.Parent = statsRow

		local function makeStatCard(order, titleKey, initVal)
			local box = Instance.new("Frame")
			box.LayoutOrder = order
			box.Size = UDim2.new(0.25, -6, 1, 0)
			box.BackgroundColor3 = THEME.CardBg
			box.BorderSizePixel = 0
			box.ZIndex = 9
			box.Parent = statsRow
			addCorner(box, 10)
			addStroke(box, THEME.BorderSoft, 1, 0)

			local kLbl = Instance.new("TextLabel")
			kLbl.Size = UDim2.new(1, -16, 0, 14)
			kLbl.Position = UDim2.fromOffset(10, 8)
			kLbl.BackgroundTransparency = 1
			kLbl.TextColor3 = THEME.TextMuted
			kLbl.TextSize = 10
			kLbl.TextXAlignment = Enum.TextXAlignment.Left
			kLbl.ZIndex = 10
			applyFont(kLbl, "Bold")
			kLbl.Parent = box
			registerText(kLbl, titleKey)

			local vLbl = Instance.new("TextLabel")
			vLbl.Size = UDim2.new(1, -16, 0, 22)
			vLbl.Position = UDim2.fromOffset(10, 25)
			vLbl.BackgroundTransparency = 1
			vLbl.Text = initVal
			vLbl.TextColor3 = THEME.AccentBright
			vLbl.TextSize = 15
			vLbl.TextXAlignment = Enum.TextXAlignment.Left
			vLbl.ZIndex = 10
			applyFont(vLbl, "ExtraBold")
			vLbl.Parent = box
			registerAccent(vLbl, "TextColor3", "accentBright")
			return vLbl
		end

		local playtimeVal = makeStatCard(1, "stat_playtime", "00:00:00")
		local playersVal = makeStatCard(2, "stat_players", "1 / 1")
		local fpsVal = makeStatCard(3, "stat_fps", "60")
		local pingVal = makeStatCard(4, "stat_ping", "-- ms")

		-- Left Card: Map
		local mapCard = createSectionCard(homeLeft, "card_map", "The Pran", 1, true)
		local mapZoneLbl = Instance.new("TextLabel")
		mapZoneLbl.LayoutOrder = 1
		mapZoneLbl.Size = UDim2.new(1, 0, 0, 18)
		mapZoneLbl.BackgroundTransparency = 1
		mapZoneLbl.Text = "Zone: " .. (currentZone == "Lobby" and "Lobby" or "Forest")
		mapZoneLbl.TextColor3 = THEME.TextPrimary
		mapZoneLbl.TextSize = 12
		mapZoneLbl.TextXAlignment = Enum.TextXAlignment.Left
		mapZoneLbl.ZIndex = 10
		applyFont(mapZoneLbl, "SemiBold")
		mapZoneLbl.Parent = mapCard

		local mapTimeLbl = Instance.new("TextLabel")
		mapTimeLbl.LayoutOrder = 2
		mapTimeLbl.Size = UDim2.new(1, 0, 0, 16)
		mapTimeLbl.BackgroundTransparency = 1
		mapTimeLbl.Text = "Day -- • --"
		mapTimeLbl.TextColor3 = THEME.TextSecondary
		mapTimeLbl.TextSize = 11
		mapTimeLbl.TextXAlignment = Enum.TextXAlignment.Left
		mapTimeLbl.ZIndex = 10
		applyFont(mapTimeLbl, "Medium")
		mapTimeLbl.Parent = mapCard

		local quickRejoinBtn = Instance.new("TextButton")
		quickRejoinBtn.LayoutOrder = 3
		quickRejoinBtn.Size = UDim2.new(1, 0, 0, 30)
		quickRejoinBtn.BackgroundColor3 = THEME.AccentDark
		quickRejoinBtn.BorderSizePixel = 0
		quickRejoinBtn.AutoButtonColor = false
		quickRejoinBtn.TextColor3 = THEME.TextPrimary
		quickRejoinBtn.TextSize = 11
		quickRejoinBtn.ZIndex = 10
		applyFont(quickRejoinBtn, "Bold")
		quickRejoinBtn.Parent = mapCard
		addCorner(quickRejoinBtn, 7)
		registerText(quickRejoinBtn, "btn_rejoin_lobby")
		registerAccent(quickRejoinBtn, "BackgroundColor3", "accentDark")

		table.insert(connections, quickRejoinBtn.Activated:Connect(function()
			antiAfkRejoin.rejoinToLobby("Manual", setPranStatus)
		end))

		-- Right Card: Current Session
		local sessCard = createSectionCard(homeRight, "card_session", "Live", 1, true)
		local sessCurrencyLbl = Instance.new("TextLabel")
		sessCurrencyLbl.LayoutOrder = 1
		sessCurrencyLbl.Size = UDim2.new(1, 0, 0, 18)
		sessCurrencyLbl.BackgroundTransparency = 1
		sessCurrencyLbl.Text = "Coins: 0  •  Soul Orbs: 0"
		sessCurrencyLbl.TextColor3 = Color3.fromRGB(253, 224, 71)
		sessCurrencyLbl.TextSize = 12
		sessCurrencyLbl.TextXAlignment = Enum.TextXAlignment.Left
		sessCurrencyLbl.ZIndex = 10
		applyFont(sessCurrencyLbl, "Bold")
		sessCurrencyLbl.Parent = sessCard

		local sessVitLbl = Instance.new("TextLabel")
		sessVitLbl.LayoutOrder = 2
		sessVitLbl.Size = UDim2.new(1, 0, 0, 16)
		sessVitLbl.BackgroundTransparency = 1
		sessVitLbl.Text = "Bandages: 0  •  Hunger: 100/100"
		sessVitLbl.TextColor3 = THEME.TextSecondary
		sessVitLbl.TextSize = 11
		sessVitLbl.TextXAlignment = Enum.TextXAlignment.Left
		sessVitLbl.ZIndex = 10
		applyFont(sessVitLbl, "Medium")
		sessVitLbl.Parent = sessCard

		local sessFarmLbl = Instance.new("TextLabel")
		sessFarmLbl.LayoutOrder = 3
		sessFarmLbl.Size = UDim2.new(1, 0, 0, 16)
		sessFarmLbl.BackgroundTransparency = 1
		sessFarmLbl.Text = "Active: Idle"
		sessFarmLbl.TextColor3 = THEME.AccentBright
		sessFarmLbl.TextSize = 11
		sessFarmLbl.TextXAlignment = Enum.TextXAlignment.Left
		sessFarmLbl.TextTruncate = Enum.TextTruncate.AtEnd
		sessFarmLbl.ZIndex = 10
		applyFont(sessFarmLbl, "SemiBold")
		sessFarmLbl.Parent = sessCard
		registerAccent(sessFarmLbl, "TextColor3", "accentBright")

		-- Live FPS counter
		local fpsCount = 0
		local fpsAccum = 0
		local currentFps = 60
		table.insert(connections, RunService.RenderStepped:Connect(function(dt)
			fpsCount += 1
			fpsAccum += dt
			if fpsAccum >= 0.5 then
				currentFps = math.floor(fpsCount / fpsAccum + 0.5)
				fpsCount = 0
				fpsAccum = 0
			end
		end))

		-- Live Home stats updater
		task.spawn(function()
			while isRunning do
				local okHome, errHome = xpcall(function()
				if playtimeVal and playtimeVal.Parent then
					local el = math.floor(os.clock() - sessionStartClock)
					local hh = math.floor(el / 3600)
					local mm = math.floor((el % 3600) / 60)
					local ss = el % 60
					playtimeVal.Text = string.format("%02d:%02d:%02d", hh, mm, ss)

					playersVal.Text = string.format("%d / %d", #Players:GetPlayers(), Players.MaxPlayers)
					fpsVal.Text = tostring(currentFps)

					local pingMs = nil
					pcall(function()
						local net = StatsService and StatsService:FindFirstChild("Network")
						local ssi = net and net:FindFirstChild("ServerStatsItem")
						local dp = ssi and ssi:FindFirstChild("Data Ping")
						if dp then
							pingMs = math.floor(tonumber(dp:GetValue()) or 0)
						end
					end)
					pingVal.Text = pingMs and (tostring(pingMs) .. " ms") or "-- ms"

					local snap = worldSystem.getSnapshot()
					if snap and snap.inForest then
						local phaseStr = snap.isDay and "Day" or "Night"
						local nextStr = snap.isDay and "Dusk" or "Dawn"
						mapTimeLbl.Text = string.format("Day %d • %s (%s to %s)", snap.day, phaseStr, worldSystem.formatCountdown(snap.secondsToTransition), nextStr)
					else
						mapTimeLbl.Text = "In Lobby — Ready to Join Forest"
					end

					local coins = math.floor(tonumber(localPlayer:GetAttribute("GhoulCoins")) or 0)
					local souls = math.floor(tonumber(localPlayer:GetAttribute("SoulOrbs")) or 0)
					local bandages = math.floor(tonumber(localPlayer:GetAttribute("Bandage_Count")) or 0)
					local hunger = math.floor(tonumber(localPlayer:GetAttribute("Hunger")) or 100)
					local maxHunger = math.floor(tonumber(localPlayer:GetAttribute("MaxHunger")) or 100)
					sessCurrencyLbl.Text = string.format("Coins: %d  •  Soul Orbs: %d", coins, souls)
					sessVitLbl.Text = string.format("Bandages: %d  •  Hunger: %d/%d", bandages, hunger, maxHunger)

					local activeList = {}
					if state.killAura then table.insert(activeList, "Kill Aura") end
					if state.autoFarmBosses then table.insert(activeList, "Bosses") end
					if state.autoFarmMonsters then table.insert(activeList, "Monsters") end
					if state.autoFarmAnimals then table.insert(activeList, "Animals") end
					if state.autoDigChests then table.insert(activeList, "Dig") end
					if state.autoChopWood then table.insert(activeList, "Chop") end
					if state.autoMineOre then table.insert(activeList, "Mine") end
					if state.autoSleepAtNight then table.insert(activeList, "Sleep") end
					if state.autoSnipeTreehouse then table.insert(activeList, "Snipe") end
					sessFarmLbl.Text = "Active: " .. (#activeList > 0 and table.concat(activeList, ", ") or "Idle")
				end
				end, debug.traceback)
				if not okHome then
					capGuard.restore()
				end
				task.wait(0.5)
			end
		end)
	end
	buildHomeTab()

	-- ==========================================
	-- TAB 2: FARM (Left: Gathering + Cooking | Right: Treehouse & Sleep + Survival)
	-- ==========================================
	local function buildFarmTab()
		-- Left 1: Gathering Auto Farm
		local gatherCard = createSectionCard(farmLeft, "card_gathering", "Pass Auto-ON", 1, true)
		farmSwitches.Dig = createSwitchRow(gatherCard, "lbl_dig", "Digs holes only (3 stages, skips opening chests)", state.autoDigChests, 1, function(v)
			setActiveFarmMode("Dig", v)
		end, true)

		-- แถบเลือกช่วงเวลา Auto Dig (ทั้งวัน | เฉพาะกลางวัน)
		do
			local digTimeBar = Instance.new("Frame")
			digTimeBar.Name = "DigTimeModeBar"
			digTimeBar.LayoutOrder = 2
			digTimeBar.Size = UDim2.new(1, 0, 0, 26)
			digTimeBar.BackgroundColor3 = THEME.InputBg
			digTimeBar.BorderSizePixel = 0
			digTimeBar.ZIndex = 9
			digTimeBar.Parent = gatherCard
			addCorner(digTimeBar, 7)
			addStroke(digTimeBar, THEME.BorderSoft, 1, 0)
			local pad = Instance.new("UIPadding")
			pad.PaddingTop = UDim.new(0, 3); pad.PaddingBottom = UDim.new(0, 3)
			pad.PaddingLeft = UDim.new(0, 3); pad.PaddingRight = UDim.new(0, 3)
			pad.Parent = digTimeBar
			local lay = Instance.new("UIListLayout")
			lay.FillDirection = Enum.FillDirection.Horizontal
			lay.Padding = UDim.new(0, 4)
			lay.SortOrder = Enum.SortOrder.LayoutOrder
			lay.Parent = digTimeBar

			local DIG_TIMES = {
				{ key = "All", label = "ทั้งวัน (Day+Night)" },
				{ key = "Day", label = "เฉพาะกลางวัน (Day)" },
			}
			local dtBtns = {}
			local function refreshDigTimeBtns()
				for _, m in ipairs(DIG_TIMES) do
					local b = dtBtns[m.key]
					if b then
						local active = (state.digTimeMode == m.key)
						b.BackgroundColor3 = active and THEME.AccentDark or THEME.InputBg
						b.TextColor3 = active and THEME.TextPrimary or THEME.TextSecondary
					end
				end
			end
			for i, m in ipairs(DIG_TIMES) do
				local b = Instance.new("TextButton")
				b.LayoutOrder = i
				b.Size = UDim2.new(0.5, -2, 1, 0)
				b.BackgroundColor3 = THEME.InputBg
				b.BorderSizePixel = 0
				b.AutoButtonColor = false
				b.Text = m.label
				b.TextColor3 = THEME.TextSecondary
				b.TextSize = 10
				b.ZIndex = 10
				applyFont(b, "Bold")
				b.Parent = digTimeBar
				addCorner(b, 5)
				dtBtns[m.key] = b
				table.insert(connections, b.Activated:Connect(function()
					state.digTimeMode = m.key
					refreshDigTimeBtns()
					configManager.save()
				end))
			end
			refreshDigTimeBtns()
			table.insert(resetUICallbacks, refreshDigTimeBtns)
			table.insert(themeRefreshCallbacks, refreshDigTimeBtns)
		end

		farmSwitches.Chest = createSwitchRow(gatherCard, "lbl_openchest", "Opens chests only by selected Tier & schedule", state.autoOpenChests, 3, function(v)
			setActiveFarmMode("Chest", v)
		end, true)

		-- แถบเลือกช่วงเวลา Auto Open Chests (ทั้งวัน | เฉพาะกลางคืน) + แถบเลือก Tier กล่อง (T1 | T2 | T3)
		do
			local chestTimeBar = Instance.new("Frame")
			chestTimeBar.Name = "ChestTimeModeBar"
			chestTimeBar.LayoutOrder = 4
			chestTimeBar.Size = UDim2.new(1, 0, 0, 26)
			chestTimeBar.BackgroundColor3 = THEME.InputBg
			chestTimeBar.BorderSizePixel = 0
			chestTimeBar.ZIndex = 9
			chestTimeBar.Parent = gatherCard
			addCorner(chestTimeBar, 7)
			addStroke(chestTimeBar, THEME.BorderSoft, 1, 0)
			local pad = Instance.new("UIPadding")
			pad.PaddingTop = UDim.new(0, 3); pad.PaddingBottom = UDim.new(0, 3)
			pad.PaddingLeft = UDim.new(0, 3); pad.PaddingRight = UDim.new(0, 3)
			pad.Parent = chestTimeBar
			local lay = Instance.new("UIListLayout")
			lay.FillDirection = Enum.FillDirection.Horizontal
			lay.Padding = UDim.new(0, 4)
			lay.SortOrder = Enum.SortOrder.LayoutOrder
			lay.Parent = chestTimeBar

			local CHEST_TIMES = {
				{ key = "All", label = "ทั้งวัน (Day+Night)" },
				{ key = "Night", label = "เฉพาะกลางคืน (Night)" },
			}
			local ctBtns = {}
			local function refreshChestTimeBtns()
				for _, m in ipairs(CHEST_TIMES) do
					local b = ctBtns[m.key]
					if b then
						local active = (state.chestTimeMode == m.key)
						b.BackgroundColor3 = active and THEME.AccentDark or THEME.InputBg
						b.TextColor3 = active and THEME.TextPrimary or THEME.TextSecondary
					end
				end
			end
			for i, m in ipairs(CHEST_TIMES) do
				local b = Instance.new("TextButton")
				b.LayoutOrder = i
				b.Size = UDim2.new(0.5, -2, 1, 0)
				b.BackgroundColor3 = THEME.InputBg
				b.BorderSizePixel = 0
				b.AutoButtonColor = false
				b.Text = m.label
				b.TextColor3 = THEME.TextSecondary
				b.TextSize = 10
				b.ZIndex = 10
				applyFont(b, "Bold")
				b.Parent = chestTimeBar
				addCorner(b, 5)
				ctBtns[m.key] = b
				table.insert(connections, b.Activated:Connect(function()
					state.chestTimeMode = m.key
					refreshChestTimeBtns()
					configManager.save()
				end))
			end
			refreshChestTimeBtns()
			table.insert(resetUICallbacks, refreshChestTimeBtns)
			table.insert(themeRefreshCallbacks, refreshChestTimeBtns)

			local tierBar = Instance.new("Frame")
			tierBar.Name = "ChestTierFilterBar"
			tierBar.LayoutOrder = 5
			tierBar.Size = UDim2.new(1, 0, 0, 26)
			tierBar.BackgroundColor3 = THEME.InputBg
			tierBar.BorderSizePixel = 0
			tierBar.ZIndex = 9
			tierBar.Parent = gatherCard
			addCorner(tierBar, 7)
			addStroke(tierBar, THEME.BorderSoft, 1, 0)
			local tPad = Instance.new("UIPadding")
			tPad.PaddingTop = UDim.new(0, 3); tPad.PaddingBottom = UDim.new(0, 3)
			tPad.PaddingLeft = UDim.new(0, 3); tPad.PaddingRight = UDim.new(0, 3)
			tPad.Parent = tierBar
			local tLay = Instance.new("UIListLayout")
			tLay.FillDirection = Enum.FillDirection.Horizontal
			tLay.Padding = UDim.new(0, 4)
			tLay.SortOrder = Enum.SortOrder.LayoutOrder
			tLay.Parent = tierBar

			local tierBtns = {}
			local function refreshTierBtns()
				for t = 1, 3 do
					local b = tierBtns[t]
					if b then
						local active = (state.chestTierFilter[t] ~= false)
						b.BackgroundColor3 = active and THEME.AccentDark or THEME.InputBg
						b.TextColor3 = active and THEME.TextPrimary or THEME.TextSecondary
					end
				end
			end
			for t = 1, 3 do
				local b = Instance.new("TextButton")
				b.LayoutOrder = t
				b.Size = UDim2.new(1 / 3, -3, 1, 0)
				b.BackgroundColor3 = THEME.InputBg
				b.BorderSizePixel = 0
				b.AutoButtonColor = false
				b.Text = "Tier " .. tostring(t)
				b.TextColor3 = THEME.TextSecondary
				b.TextSize = 10
				b.ZIndex = 10
				applyFont(b, "Bold")
				b.Parent = tierBar
				addCorner(b, 5)
				tierBtns[t] = b
				table.insert(connections, b.Activated:Connect(function()
					state.chestTierFilter[t] = not (state.chestTierFilter[t] ~= false)
					refreshTierBtns()
					if type(npcEsp.extraRefresh) == "function" then npcEsp.extraRefresh() end
					configManager.save()
				end))
			end
			refreshTierBtns()
			table.insert(resetUICallbacks, refreshTierBtns)
			table.insert(themeRefreshCallbacks, refreshTierBtns)
		end

		farmSwitches.Chop = createSwitchRow(gatherCard, "lbl_chop", "Uses knife until each tree falls", state.autoChopWood, 6, function(v)
			setActiveFarmMode("Chop", v)
		end, true)
		farmSwitches.Mine = createSwitchRow(gatherCard, "lbl_mine", "Uses Pickaxe until rock breaks", state.autoMineOre, 7, function(v)
			setActiveFarmMode("Mine", v)
		end, true)

		do
			local mineModeBar = Instance.new("Frame")
			mineModeBar.Name = "MineOreModeBar"
			mineModeBar.LayoutOrder = 8
			mineModeBar.Size = UDim2.new(1, 0, 0, 28)
			mineModeBar.BackgroundColor3 = THEME.InputBg
			mineModeBar.BorderSizePixel = 0
			mineModeBar.ZIndex = 9
			mineModeBar.Parent = gatherCard
			addCorner(mineModeBar, 7)
			addStroke(mineModeBar, THEME.BorderSoft, 1, 0)

			local mmPad = Instance.new("UIPadding")
			mmPad.PaddingTop = UDim.new(0, 3)
			mmPad.PaddingBottom = UDim.new(0, 3)
			mmPad.PaddingLeft = UDim.new(0, 3)
			mmPad.PaddingRight = UDim.new(0, 3)
			mmPad.Parent = mineModeBar

			local mmLayout = Instance.new("UIListLayout")
			mmLayout.FillDirection = Enum.FillDirection.Horizontal
			mmLayout.Padding = UDim.new(0, 4)
			mmLayout.SortOrder = Enum.SortOrder.LayoutOrder
			mmLayout.Parent = mineModeBar

			local MINE_MODES = {
				{ key = "Normal", label = "Normal" },
				{ key = "Center", label = "Inside Center" },
			}
			local mmBtns = {}
			local function refreshMineModeBtns()
				for _, m in ipairs(MINE_MODES) do
					local b = mmBtns[m.key]
					if b then
						local active = (state.mineOreMode == m.key)
						b.BackgroundColor3 = active and THEME.AccentDark or THEME.InputBg
						b.TextColor3 = active and THEME.TextPrimary or THEME.TextSecondary
					end
				end
			end
			for i, m in ipairs(MINE_MODES) do
				local b = Instance.new("TextButton")
				b.LayoutOrder = i
				b.Size = UDim2.new(0.5, -2, 1, 0)
				b.BackgroundColor3 = THEME.InputBg
				b.BorderSizePixel = 0
				b.AutoButtonColor = false
				b.Text = m.label
				b.TextColor3 = THEME.TextSecondary
				b.TextSize = 10
				b.ZIndex = 10
				applyFont(b, "Bold")
				b.Parent = mineModeBar
				addCorner(b, 5)
				mmBtns[m.key] = b
				table.insert(connections, b.Activated:Connect(function()
					state.mineOreMode = m.key
					refreshMineModeBtns()
					syncPassObstacles()
					configManager.save()
				end))
			end
			refreshMineModeBtns()
			table.insert(resetUICallbacks, refreshMineModeBtns)
			table.insert(themeRefreshCallbacks, refreshMineModeBtns)
		end

		-- Left 2: Cooking & Food
		local cookCard = createSectionCard(farmLeft, "card_cooking", "Campfire", 2, true)
		local autoCookSwitch = createSwitchRow(cookCard, "lbl_cook", "Loop • All Meat", state.autoCook, 1, function(v)
			state.autoCook = v
			if v then survivalTools.resetAutoCookCounter() end
			configManager.save()
		end, true)
		survivalTools.setAutoCookSwitchUI = autoCookSwitch.setValue
		survivalTools.setAutoCookStatusUI = function(msg, col)
			if isRunning then
				autoCookSwitch.setSubtitle(msg, col or THEME.TextSecondary)
			end
		end

		do
			local cookDrawerOpen = false
			local cookDrawer = Instance.new("Frame")
			cookDrawer.Name = "AutoCookDrawer"
			cookDrawer.LayoutOrder = 3
			cookDrawer.Size = UDim2.new(1, 0, 0, 0)
			cookDrawer.AutomaticSize = Enum.AutomaticSize.Y
			cookDrawer.BackgroundColor3 = THEME.InputBg
			cookDrawer.BorderSizePixel = 0
			cookDrawer.Visible = false
			cookDrawer.ZIndex = 9
			cookDrawer.Parent = cookCard
			addCorner(cookDrawer, 8)
			addStroke(cookDrawer, THEME.BorderSoft, 1, 0)

			local cdPad = Instance.new("UIPadding")
			cdPad.PaddingTop = UDim.new(0, 7)
			cdPad.PaddingBottom = UDim.new(0, 7)
			cdPad.PaddingLeft = UDim.new(0, 7)
			cdPad.PaddingRight = UDim.new(0, 7)
			cdPad.Parent = cookDrawer

			local cdLayout = Instance.new("UIListLayout")
			cdLayout.Padding = UDim.new(0, 5)
			cdLayout.SortOrder = Enum.SortOrder.LayoutOrder
			cdLayout.Parent = cookDrawer

			local modeRow = Instance.new("Frame")
			modeRow.LayoutOrder = 1
			modeRow.Size = UDim2.new(1, 0, 0, 26)
			modeRow.BackgroundTransparency = 1
			modeRow.ZIndex = 10
			modeRow.Parent = cookDrawer

			local loopBtn = Instance.new("TextButton")
			loopBtn.Size = UDim2.new(0.46, -4, 1, 0)
			loopBtn.BackgroundColor3 = THEME.AccentDark
			loopBtn.BorderSizePixel = 0
			loopBtn.Text = "Loop: ON"
			loopBtn.TextColor3 = THEME.TextPrimary
			loopBtn.TextSize = 11
			loopBtn.ZIndex = 11
			applyFont(loopBtn, "Bold")
			loopBtn.Parent = modeRow
			addCorner(loopBtn, 6)

			local minusBtn = Instance.new("TextButton")
			minusBtn.Size = UDim2.fromOffset(26, 26)
			minusBtn.Position = UDim2.new(0.46, 4, 0, 0)
			minusBtn.BackgroundColor3 = THEME.ControlBg
			minusBtn.BorderSizePixel = 0
			minusBtn.Text = "-"
			minusBtn.TextColor3 = THEME.TextPrimary
			minusBtn.TextSize = 14
			minusBtn.ZIndex = 11
			applyFont(minusBtn, "Bold")
			minusBtn.Parent = modeRow
			addCorner(minusBtn, 6)

			local countLbl = Instance.new("TextLabel")
			countLbl.Size = UDim2.new(0.54, -64, 1, 0)
			countLbl.Position = UDim2.new(0.46, 34, 0, 0)
			countLbl.BackgroundColor3 = THEME.CardBg
			countLbl.BorderSizePixel = 0
			countLbl.Text = "x3"
			countLbl.TextColor3 = THEME.TextPrimary
			countLbl.TextSize = 11
			countLbl.ZIndex = 11
			applyFont(countLbl, "Bold")
			countLbl.Parent = modeRow
			addCorner(countLbl, 6)

			local plusBtn = Instance.new("TextButton")
			plusBtn.Size = UDim2.fromOffset(26, 26)
			plusBtn.Position = UDim2.new(1, -26, 0, 0)
			plusBtn.BackgroundColor3 = THEME.ControlBg
			plusBtn.BorderSizePixel = 0
			plusBtn.Text = "+"
			plusBtn.TextColor3 = THEME.TextPrimary
			plusBtn.TextSize = 14
			plusBtn.ZIndex = 11
			applyFont(plusBtn, "Bold")
			plusBtn.Parent = modeRow
			addCorner(plusBtn, 6)

			local meatTop = Instance.new("Frame")
			meatTop.LayoutOrder = 2
			meatTop.Size = UDim2.new(1, 0, 0, 26)
			meatTop.BackgroundTransparency = 1
			meatTop.ZIndex = 10
			meatTop.Parent = cookDrawer

			local allMeatBtn = Instance.new("TextButton")
			allMeatBtn.Size = UDim2.new(1, -68, 1, 0)
			allMeatBtn.BackgroundColor3 = THEME.AccentDark
			allMeatBtn.BorderSizePixel = 0
			allMeatBtn.Text = "All Meat: ON"
			allMeatBtn.TextColor3 = THEME.TextPrimary
			allMeatBtn.TextSize = 11
			allMeatBtn.ZIndex = 11
			applyFont(allMeatBtn, "Bold")
			allMeatBtn.Parent = meatTop
			addCorner(allMeatBtn, 6)

			local refreshMeatBtn = Instance.new("TextButton")
			refreshMeatBtn.Size = UDim2.fromOffset(62, 26)
			refreshMeatBtn.Position = UDim2.new(1, -62, 0, 0)
			refreshMeatBtn.BackgroundColor3 = THEME.ControlBg
			refreshMeatBtn.BorderSizePixel = 0
			refreshMeatBtn.Text = "Refresh"
			refreshMeatBtn.TextColor3 = THEME.TextSecondary
			refreshMeatBtn.TextSize = 10
			refreshMeatBtn.ZIndex = 11
			applyFont(refreshMeatBtn, "SemiBold")
			refreshMeatBtn.Parent = meatTop
			addCorner(refreshMeatBtn, 6)

			local meatGrid = Instance.new("Frame")
			meatGrid.LayoutOrder = 3
			meatGrid.Size = UDim2.new(1, 0, 0, 26)
			meatGrid.BackgroundTransparency = 1
			meatGrid.ZIndex = 10
			meatGrid.Parent = cookDrawer

			local meatGridLayout = Instance.new("UIGridLayout")
			meatGridLayout.CellPadding = UDim2.fromOffset(5, 5)
			meatGridLayout.CellSize = UDim2.new(0.5, -3, 0, 26)
			meatGridLayout.SortOrder = Enum.SortOrder.LayoutOrder
			meatGridLayout.Parent = meatGrid

			local meatChips = {}
			local cookOptPill

			local function refreshCookUI()
				loopBtn.Text = "Loop: " .. (state.autoCookLoop and "ON" or "OFF")
				loopBtn.BackgroundColor3 = state.autoCookLoop and THEME.AccentDark or THEME.ControlBg
				countLbl.Text = "x" .. tostring(state.autoCookCount)
				countLbl.TextColor3 = state.autoCookLoop and THEME.TextMuted or THEME.TextPrimary

				allMeatBtn.Text = "All Meat: " .. (state.autoCookAllMeat and "ON" or "OFF")
				allMeatBtn.BackgroundColor3 = state.autoCookAllMeat and THEME.AccentDark or THEME.ControlBg

				local chosen = {}
				for sp, chip in pairs(meatChips) do
					local sel = (not state.autoCookAllMeat) and (state.autoCookSpecies[sp] == true)
					if sel then table.insert(chosen, sp) end
					chip.BackgroundColor3 = sel and THEME.AccentDark or THEME.ControlBg
					chip.TextColor3 = sel and THEME.TextPrimary or THEME.TextSecondary
				end
				table.sort(chosen)

				local meatText = (state.autoCookAllMeat or #chosen == 0) and "All Meat"
					or (#chosen <= 2 and table.concat(chosen, ", ") or string.format("%d Meats", #chosen))
				local qtyText = state.autoCookLoop and "Loop" or ("x" .. tostring(state.autoCookCount))
				if cookOptPill and cookOptPill.Parent then
					local arrow = cookDrawerOpen and " ▴" or " ▾"
					cookOptPill.Text = meatText .. " • " .. qtyText .. arrow
				end
				if not state.autoCook then
					autoCookSwitch.setSubtitle(qtyText .. " • " .. meatText, THEME.TextSecondary)
				end
			end

			local function rebuildMeatList()
				for _, c in ipairs(meatGrid:GetChildren()) do
					if c:IsA("TextButton") then c:Destroy() end
				end
				table.clear(meatChips)
				local inv = survivalTools.getRawMeatInventory()
				local rows = math.max(1, math.ceil(#inv / 2))
				meatGrid.Size = UDim2.new(1, 0, 0, rows * 31 - 5)
				for i, item in ipairs(inv) do
					local sp = item.name
					local chip = Instance.new("TextButton")
					chip.LayoutOrder = i
					chip.BackgroundColor3 = THEME.ControlBg
					chip.BorderSizePixel = 0
					chip.Text = string.format("%s (%d)", sp, item.count)
					chip.TextColor3 = THEME.TextSecondary
					chip.TextSize = 10
					chip.TextTruncate = Enum.TextTruncate.AtEnd
					chip.ZIndex = 11
					applyFont(chip, "SemiBold")
					chip.Parent = meatGrid
					addCorner(chip, 5)
					meatChips[sp] = chip
					table.insert(connections, chip.Activated:Connect(function()
						if state.autoCookAllMeat then
							state.autoCookAllMeat = false
							table.clear(state.autoCookSpecies)
							state.autoCookSpecies[sp] = true
						else
							if state.autoCookSpecies[sp] then
								state.autoCookSpecies[sp] = nil
							else
								state.autoCookSpecies[sp] = true
							end
							local anyLeft = false
							for _ in pairs(state.autoCookSpecies) do anyLeft = true; break end
							if not anyLeft then state.autoCookAllMeat = true end
						end
						refreshCookUI()
						configManager.save()
					end))
				end
				refreshCookUI()
			end

			local _, optPill = createActionRow(cookCard, "lbl_cook_opt", "All Meat • Loop ▾", Color3.fromRGB(140, 82, 34), 2, function()
				cookDrawerOpen = not cookDrawerOpen
				cookDrawer.Visible = cookDrawerOpen
				if cookDrawerOpen then rebuildMeatList() else refreshCookUI() end
			end, true)
			cookOptPill = optPill

			table.insert(connections, loopBtn.Activated:Connect(function()
				state.autoCookLoop = not state.autoCookLoop
				refreshCookUI()
				configManager.save()
			end))
			table.insert(connections, minusBtn.Activated:Connect(function()
				state.autoCookLoop = false
				state.autoCookCount = math.max(1, (tonumber(state.autoCookCount) or 3) - 1)
				refreshCookUI()
				configManager.save()
			end))
			table.insert(connections, plusBtn.Activated:Connect(function()
				state.autoCookLoop = false
				state.autoCookCount = math.min(99, (tonumber(state.autoCookCount) or 3) + 1)
				refreshCookUI()
				configManager.save()
			end))
			table.insert(connections, allMeatBtn.Activated:Connect(function()
				state.autoCookAllMeat = true
				table.clear(state.autoCookSpecies)
				refreshCookUI()
				configManager.save()
			end))
			table.insert(connections, refreshMeatBtn.Activated:Connect(rebuildMeatList))

			rebuildMeatList()
			table.insert(resetUICallbacks, function()
				autoCookSwitch.setValue(state.autoCook)
				refreshCookUI()
			end)
			table.insert(themeRefreshCallbacks, refreshCookUI)
		end

		local fireLightSwitch = createSwitchRow(cookCard, "lbl_fire", "Completes campfire minigame automatically", state.autoFireLighting, 4, function(v)
			state.autoFireLighting = v
			configManager.save()
		end, true)

		do
			local function getAutoEatSubtitleText()
				local h = math.floor(tonumber(localPlayer:GetAttribute("Hunger")) or 100)
				local maxH = math.floor(tonumber(localPlayer:GetAttribute("MaxHunger")) or 100)
				local cooked = autoEatTools.countCookedFood()
				if state.language == "TH" then
					return string.format("ความหิว: %d/%d • อาหารสุก: %d", h, maxH, cooked), cooked
				end
				return string.format("Hunger: %d/%d • Cooked: %d", h, maxH, cooked), cooked
			end
			local initSub = getAutoEatSubtitleText()
			local autoEatSwitch = createSwitchRow(cookCard, "lbl_eat", initSub, state.autoEatCooked, 5, function(v)
				state.autoEatCooked = v
				configManager.save()
			end, true)
			local function updateAutoEatSubtitle()
				if not isRunning then return end
				local text, cooked = getAutoEatSubtitleText()
				autoEatSwitch.setSubtitle(text, cooked > 0 and THEME.TextSecondary or Color3.fromRGB(245, 145, 130))
			end
			autoEatTools.refreshSubtitle = updateAutoEatSubtitle
			table.insert(langRefreshCallbacks, updateAutoEatSubtitle)
			table.insert(connections, localPlayer:GetAttributeChangedSignal("Hunger"):Connect(updateAutoEatSubtitle))
			table.insert(connections, localPlayer:GetAttributeChangedSignal("MaxHunger"):Connect(updateAutoEatSubtitle))
			table.insert(resetUICallbacks, function()
				fireLightSwitch.setValue(state.autoFireLighting)
				autoEatSwitch.setValue(state.autoEatCooked)
				updateAutoEatSubtitle()
			end)
		end

		-- Right 1: Treehouse & Sleep
		local treeCard = createSectionCard(farmRight, "card_treehouse", "FOREST", 1, true)
		local treeBtnRow = Instance.new("Frame")
		treeBtnRow.LayoutOrder = 1
		treeBtnRow.Size = UDim2.new(1, 0, 0, 30)
		treeBtnRow.BackgroundTransparency = 1
		treeBtnRow.ZIndex = 9
		treeBtnRow.Parent = treeCard

		local walkUpBtn = Instance.new("TextButton")
		walkUpBtn.Size = UDim2.new(0.5, -3, 1, 0)
		walkUpBtn.BackgroundColor3 = THEME.AccentDark
		walkUpBtn.BorderSizePixel = 0
		walkUpBtn.AutoButtonColor = false
		walkUpBtn.Text = "Walk Up Treehouse"
		walkUpBtn.TextColor3 = THEME.TextPrimary
		walkUpBtn.TextSize = 10
		walkUpBtn.ZIndex = 10
		applyFont(walkUpBtn, "Bold")
		walkUpBtn.Parent = treeBtnRow
		addCorner(walkUpBtn, 7)

		local climbDownBtn = Instance.new("TextButton")
		climbDownBtn.Size = UDim2.new(0.5, -3, 1, 0)
		climbDownBtn.Position = UDim2.new(0.5, 3, 0, 0)
		climbDownBtn.BackgroundColor3 = THEME.ControlBg
		climbDownBtn.BorderSizePixel = 0
		climbDownBtn.AutoButtonColor = false
		climbDownBtn.Text = "Climb Down"
		climbDownBtn.TextColor3 = THEME.TextPrimary
		climbDownBtn.TextSize = 10
		climbDownBtn.ZIndex = 10
		applyFont(climbDownBtn, "SemiBold")
		climbDownBtn.Parent = treeBtnRow
		addCorner(climbDownBtn, 7)

		local sleepStatusLbl = Instance.new("TextLabel")
		sleepStatusLbl.LayoutOrder = 2
		sleepStatusLbl.Size = UDim2.new(1, 0, 0, 16)
		sleepStatusLbl.BackgroundTransparency = 1
		sleepStatusLbl.Text = "Status: Ready"
		sleepStatusLbl.TextColor3 = THEME.TextSecondary
		sleepStatusLbl.TextSize = 10
		sleepStatusLbl.TextXAlignment = Enum.TextXAlignment.Left
		sleepStatusLbl.TextTruncate = Enum.TextTruncate.AtEnd
		sleepStatusLbl.ZIndex = 10
		applyFont(sleepStatusLbl, "Medium")
		sleepStatusLbl.Parent = treeCard

		local function refreshTreeButtons()
			if not walkUpBtn.Parent or not climbDownBtn.Parent then return end
			if sleepSystem.manualMode == "up" then
				walkUpBtn.Text = "Stop Walking Up"
				walkUpBtn.BackgroundColor3 = Color3.fromRGB(165, 52, 52)
			else
				walkUpBtn.Text = (state.language == "TH") and "เดินขึ้นห้าง" or "Walk Up Treehouse"
				walkUpBtn.BackgroundColor3 = THEME.AccentDark
			end
			if sleepSystem.manualMode == "down" then
				climbDownBtn.Text = "Stop Climbing Down"
				climbDownBtn.BackgroundColor3 = Color3.fromRGB(165, 52, 52)
			else
				climbDownBtn.Text = (state.language == "TH") and "ลงจากห้าง" or "Climb Down"
				climbDownBtn.BackgroundColor3 = THEME.ControlBg
			end
		end
		table.insert(themeRefreshCallbacks, refreshTreeButtons)
		table.insert(langRefreshCallbacks, refreshTreeButtons)

		table.insert(connections, walkUpBtn.Activated:Connect(function()
			sleepSystem.toggleManualWalkUp()
			refreshTreeButtons()
			refreshActivityIndicators()
		end))
		table.insert(connections, climbDownBtn.Activated:Connect(function()
			sleepSystem.toggleManualClimbDown()
			refreshTreeButtons()
			refreshActivityIndicators()
		end))

		local autoSleepSwitch = createSwitchRow(treeCard, "lbl_autosleep", "Day: Up Treehouse • Night: Sleep first", state.autoSleepAtNight, 3, function(v)
			state.autoSleepAtNight = v
			syncPassObstacles()
			configManager.save()
			refreshActivityIndicators()
		end, true)
		sleepSystem.onAutoSleepChanged = function(v)
			autoSleepSwitch.setValue(v == true)
			refreshActivityIndicators()
		end

		local snipeTreeSwitch = createSwitchRow(treeCard, "lbl_snipe", "Patrols 360° on deck & snipes animals", state.autoSnipeTreehouse, 4, function(v)
			state.autoSnipeTreehouse = v
			syncPassObstacles()
			configManager.save()
			refreshActivityIndicators()
		end, true)

		table.insert(resetUICallbacks, function()
			autoSleepSwitch.setValue(state.autoSleepAtNight)
			snipeTreeSwitch.setValue(state.autoSnipeTreehouse)
			refreshTreeButtons()
		end)

		task.spawn(function()
			while isRunning do
				if sleepStatusLbl and sleepStatusLbl.Parent then
					local text, col = sleepSystem.getLiveStatus()
					sleepStatusLbl.Text = "Status: " .. tostring(text)
					sleepStatusLbl.TextColor3 = col or THEME.TextSecondary
					refreshTreeButtons()
				end
				task.wait(0.35)
			end
		end)

		-- Right 2: Survival & Player
		local survCard = createSectionCard(farmRight, "card_survival", "Auto-Save", 2, true)
		local initBandages = tonumber(localPlayer:GetAttribute("Bandage_Count")) or 0
		local function formatHealSub(cnt)
			if state.language == "TH" then
				return string.format("ผ้าพันแผล: %d • ใช้เมื่อเลือด <= 60%%", cnt)
			end
			return string.format("Bandage: %d • Auto-uses <= 60%% HP", cnt)
		end
		local healSwitch = createSwitchRow(survCard, "lbl_heal", formatHealSub(initBandages), state.autoHeal, 1, function(v)
			state.autoHeal = v
			configManager.save()
		end, true)
		local function refreshHealSub()
			if not isRunning then return end
			local cnt = tonumber(localPlayer:GetAttribute("Bandage_Count")) or 0
			healSwitch.setSubtitle(formatHealSub(cnt), cnt > 0 and THEME.TextSecondary or Color3.fromRGB(245, 145, 130))
		end
		table.insert(connections, localPlayer:GetAttributeChangedSignal("Bandage_Count"):Connect(refreshHealSub))
		table.insert(langRefreshCallbacks, refreshHealSub)

		local possessSwitch = createSwitchRow(survCard, "lbl_possess", "Clears possession minigame automatically", state.autoPossession, 2, function(v)
			state.autoPossession = v
			configManager.save()
		end, true)

		local antiKBSwitch = createSwitchRow(survCard, "lbl_antikb", "Blocks monster knockback safely", state.antiKnockback, 3, function(v)
			state.antiKnockback = v
			configManager.save()
		end, true)

		local passSwitch = createSwitchRow(survCard, "lbl_pass", "Walk through trees & boulders safely", shouldPassObstacles(), 4, function(v)
			state.passObstaclesManual = v
			syncPassObstacles()
			configManager.save()
		end, true)
		setPassObstaclesBtnVisual = passSwitch.setValue

		local infStaminaSwitch = createSwitchRow(survCard, "lbl_inf_stamina", "Never drains stamina while sprinting", state.infiniteStamina, 5, function(v)
			state.infiniteStamina = v
			configManager.save()
		end, true)

		table.insert(resetUICallbacks, function()
			healSwitch.setValue(state.autoHeal)
			possessSwitch.setValue(state.autoPossession)
			antiKBSwitch.setValue(state.antiKnockback)
			passSwitch.setValue(shouldPassObstacles())
			infStaminaSwitch.setValue(state.infiniteStamina)
		end)
	end
	buildFarmTab()

	-- ==========================================
	-- TAB 3: COMBAT (Left: Weapons + Kill Aura | Right: Combat Auto Farm)
	-- ==========================================
	local function buildCombatTab()
		local weaponCard = createSectionCard(combatLeft, "card_weapons", "Auto-Save", 1, true)

		local function buildWeaponPickerDrawer(cfg)
			local expanded = false
			local rowButtons = {}
			local pillRef = nil

			local drawer = Instance.new("Frame")
			drawer.Name = cfg.drawerName
			drawer.LayoutOrder = cfg.drawerOrder
			drawer.Size = UDim2.new(1, 0, 0, 0)
			drawer.AutomaticSize = Enum.AutomaticSize.Y
			drawer.BackgroundColor3 = THEME.InputBg
			drawer.BorderSizePixel = 0
			drawer.Visible = false
			drawer.ZIndex = 9
			drawer.Parent = weaponCard
			addCorner(drawer, 8)
			addStroke(drawer, THEME.BorderSoft, 1, 0)

			local wPad = Instance.new("UIPadding")
			wPad.PaddingTop = UDim.new(0, 7)
			wPad.PaddingBottom = UDim.new(0, 7)
			wPad.PaddingLeft = UDim.new(0, 7)
			wPad.PaddingRight = UDim.new(0, 7)
			wPad.Parent = drawer

			local wLayout = Instance.new("UIListLayout")
			wLayout.Padding = UDim.new(0, 5)
			wLayout.SortOrder = Enum.SortOrder.LayoutOrder
			wLayout.Parent = drawer

			local wTop = Instance.new("Frame")
			wTop.LayoutOrder = 1
			wTop.Size = UDim2.new(1, 0, 0, 24)
			wTop.BackgroundTransparency = 1
			wTop.ZIndex = 10
			wTop.Parent = drawer

			local wTitle = Instance.new("TextLabel")
			wTitle.Size = UDim2.new(1, -66, 1, 0)
			wTitle.Position = UDim2.fromOffset(4, 0)
			wTitle.BackgroundTransparency = 1
			wTitle.Text = cfg.headerText
			wTitle.TextColor3 = THEME.TextSecondary
			wTitle.TextSize = 11
			wTitle.TextXAlignment = Enum.TextXAlignment.Left
			wTitle.ZIndex = 11
			applyFont(wTitle, "Bold")
			wTitle.Parent = wTop

			local refreshBtn = Instance.new("TextButton")
			refreshBtn.Size = UDim2.fromOffset(60, 24)
			refreshBtn.Position = UDim2.new(1, -60, 0, 0)
			refreshBtn.BackgroundColor3 = THEME.ControlBg
			refreshBtn.BorderSizePixel = 0
			refreshBtn.Text = "Refresh"
			refreshBtn.TextColor3 = THEME.TextSecondary
			refreshBtn.TextSize = 10
			refreshBtn.ZIndex = 11
			applyFont(refreshBtn, "SemiBold")
			refreshBtn.Parent = wTop
			addCorner(refreshBtn, 5)

			local gridHolder = Instance.new("Frame")
			gridHolder.LayoutOrder = 2
			gridHolder.Size = UDim2.new(1, 0, 0, 26)
			gridHolder.BackgroundTransparency = 1
			gridHolder.ZIndex = 10
			gridHolder.Parent = drawer

			local gridLayout = Instance.new("UIGridLayout")
			gridLayout.CellPadding = UDim2.fromOffset(5, 5)
			gridLayout.CellSize = UDim2.new(0.5, -3, 0, 26)
			gridLayout.SortOrder = Enum.SortOrder.LayoutOrder
			gridLayout.Parent = gridHolder

			local function syncPillAndHighlights()
				local curSelected = cfg.getSelected()
				if pillRef and pillRef.Parent then
					local arrow = expanded and " ▴" or " ▾"
					pillRef.Text = (curSelected or "None") .. arrow
				end
				for wName, btn in pairs(rowButtons) do
					local selected = (curSelected == wName)
					btn.BackgroundColor3 = selected and THEME.AccentDark or THEME.ControlBg
					btn.TextColor3 = selected and THEME.TextPrimary or THEME.TextSecondary
				end
			end

			local function rebuildList()
				for _, child in ipairs(gridHolder:GetChildren()) do
					if child:IsA("TextButton") or child:IsA("TextLabel") then child:Destroy() end
				end
				table.clear(rowButtons)

				local owned = cfg.getOwned()
				if #owned == 0 then
					gridHolder.Size = UDim2.new(1, 0, 0, 24)
					local emptyLbl = Instance.new("TextLabel")
					emptyLbl.LayoutOrder = 1
					emptyLbl.BackgroundTransparency = 1
					emptyLbl.Text = cfg.emptyText
					emptyLbl.TextColor3 = THEME.TextMuted
					emptyLbl.TextSize = 10
					emptyLbl.ZIndex = 11
					applyFont(emptyLbl, "Medium")
					emptyLbl.Parent = gridHolder
				else
					local gridRows = math.max(1, math.ceil(#owned / 2))
					gridHolder.Size = UDim2.new(1, 0, 0, gridRows * 31 - 5)
					for i, wName in ipairs(owned) do
						local chip = Instance.new("TextButton")
						chip.LayoutOrder = i
						chip.BackgroundColor3 = THEME.ControlBg
						chip.BorderSizePixel = 0
						chip.Text = wName
						chip.TextColor3 = THEME.TextSecondary
						chip.TextSize = 10
						chip.TextTruncate = Enum.TextTruncate.AtEnd
						chip.ZIndex = 11
						applyFont(chip, "SemiBold")
						chip.Parent = gridHolder
						addCorner(chip, 5)
						rowButtons[wName] = chip
						table.insert(connections, chip.Activated:Connect(function()
							cfg.setSelected(wName)
							syncPillAndHighlights()
							configManager.save()
						end))
					end
				end
				syncPillAndHighlights()
			end

			local _, pill = createActionRow(weaponCard, cfg.rowTitleKey, "None ▾", cfg.pillColor, cfg.rowOrder, function()
				expanded = not expanded
				drawer.Visible = expanded
				if expanded then rebuildList() else syncPillAndHighlights() end
			end, true)
			pillRef = pill

			table.insert(connections, refreshBtn.Activated:Connect(function() cfg.ensureSelected() end))
			table.insert(resetUICallbacks, function()
				cfg.ensureSelected()
				syncPillAndHighlights()
			end)
			table.insert(themeRefreshCallbacks, syncPillAndHighlights)
			return rebuildList
		end

		weaponUIHooks.refreshMelee = buildWeaponPickerDrawer({
			rowTitleKey = "lbl_melee",
			rowOrder = 1,
			drawerName = "MeleeWeaponDrawer",
			drawerOrder = 2,
			headerText = "Select Melee Weapon",
			emptyText = "No melee weapons owned",
			pillColor = Color3.fromRGB(39, 68, 114),
			getOwned = getOwnedMeleeWeapons,
			getSelected = function() return state.selectedMeleeWeapon end,
			setSelected = function(w) state.selectedMeleeWeapon = w end,
			ensureSelected = ensureSelectedMeleeWeapon,
		})

		weaponUIHooks.refreshGun = buildWeaponPickerDrawer({
			rowTitleKey = "lbl_gun",
			rowOrder = 3,
			drawerName = "GunWeaponDrawer",
			drawerOrder = 4,
			headerText = "Select Gun Weapon",
			emptyText = "No guns owned",
			pillColor = Color3.fromRGB(114, 62, 39),
			getOwned = getOwnedGuns,
			getSelected = function() return state.selectedGunWeapon end,
			setSelected = function(w) state.selectedGunWeapon = w end,
			ensureSelected = ensureSelectedGunWeapon,
		})

		ensureSelectedMeleeWeapon()
		ensureSelectedGunWeapon()

		-- Left 2: Kill Aura & Auto Skill
		local auraCard = createSectionCard(combatLeft, "card_killaura", "Priority #1", 2, true)
		local auraSwitch = createSwitchRow(auraCard, "lbl_killaura", "Ghosts, Bosses & Bandits • Auto Ground/Fly", state.killAura, 1, function(v)
			state.killAura = v
			configManager.save()
			refreshActivityIndicators()
		end, true)

		local showRangeSwitch = createSwitchRow(auraCard, "lbl_showrange", "3D range ring around character", state.showKillAuraRange, 2, function(v)
			state.showKillAuraRange = v
			configManager.save()
		end, true)

		local auraRangeBar = Instance.new("Frame")
		auraRangeBar.LayoutOrder = 3
		auraRangeBar.Size = UDim2.new(1, 0, 0, 28)
		auraRangeBar.BackgroundColor3 = THEME.InputBg
		auraRangeBar.BorderSizePixel = 0
		auraRangeBar.ZIndex = 9
		auraRangeBar.Parent = auraCard
		addCorner(auraRangeBar, 7)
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

		local AURA_RANGES = { 10, 20, 30 }
		local auraRangeBtns = {}
		local function refreshAuraRangeBtns()
			for _, r in ipairs(AURA_RANGES) do
				local b = auraRangeBtns[r]
				if b then
					local active = (state.killAuraRange == r)
					b.BackgroundColor3 = active and THEME.Danger or THEME.InputBg
					b.TextColor3 = active and THEME.TextPrimary or THEME.TextSecondary
				end
			end
		end
		for i, r in ipairs(AURA_RANGES) do
			local b = Instance.new("TextButton")
			b.LayoutOrder = i
			b.Size = UDim2.new(1 / 3, -3, 1, 0)
			b.BackgroundColor3 = THEME.InputBg
			b.BorderSizePixel = 0
			b.AutoButtonColor = false
			b.Text = string.format("Range: %dm", r)
			b.TextColor3 = THEME.TextSecondary
			b.TextSize = 10
			b.ZIndex = 10
			applyFont(b, "Bold")
			b.Parent = auraRangeBar
			addCorner(b, 5)
			auraRangeBtns[r] = b
			table.insert(connections, b.Activated:Connect(function()
				state.killAuraRange = r
				refreshAuraRangeBtns()
				configManager.save()
			end))
		end
		refreshAuraRangeBtns()

		local autoSkillSwitch = createSwitchRow(auraCard, "lbl_autoskill", "Triggers weapon skills via MobileActions", state.autoSkill, 4, function(v)
			state.autoSkill = v
			configManager.save()
		end, true)

		local dodgeTigerSwitch = createSwitchRow(auraCard, "lbl_dodge_tiger", "Auto-dashes sideways when Tiger/Saming pounces", state.autoDodgeTiger, 5, function(v)
			state.autoDodgeTiger = v
			configManager.save()
		end, true)

		table.insert(resetUICallbacks, function()
			auraSwitch.setValue(state.killAura)
			showRangeSwitch.setValue(state.showKillAuraRange)
			autoSkillSwitch.setValue(state.autoSkill)
			dodgeTigerSwitch.setValue(state.autoDodgeTiger)
			refreshAuraRangeBtns()
		end)

		-- Right 1: Animal Auto Farm (แยกช่องจาก Monsters & Bosses)
		local combatFarmCard = createSectionCard(combatRight, "card_animalfarm", "Pass Auto-ON", 1, true)

		do
			local filterExpanded = false
			local animalDrawer = Instance.new("Frame")
			animalDrawer.Name = "AnimalFilterDrawer"
			animalDrawer.LayoutOrder = 2
			animalDrawer.Size = UDim2.new(1, 0, 0, 0)
			animalDrawer.AutomaticSize = Enum.AutomaticSize.Y
			animalDrawer.BackgroundColor3 = THEME.InputBg
			animalDrawer.BorderSizePixel = 0
			animalDrawer.Visible = false
			animalDrawer.ZIndex = 9
			animalDrawer.Parent = combatFarmCard
			addCorner(animalDrawer, 8)
			addStroke(animalDrawer, THEME.BorderSoft, 1, 0)

			local dPad = Instance.new("UIPadding")
			dPad.PaddingTop = UDim.new(0, 7)
			dPad.PaddingBottom = UDim.new(0, 7)
			dPad.PaddingLeft = UDim.new(0, 7)
			dPad.PaddingRight = UDim.new(0, 7)
			dPad.Parent = animalDrawer

			local dLayout = Instance.new("UIListLayout")
			dLayout.Padding = UDim.new(0, 5)
			dLayout.SortOrder = Enum.SortOrder.LayoutOrder
			dLayout.Parent = animalDrawer

			local dTop = Instance.new("Frame")
			dTop.LayoutOrder = 1
			dTop.Size = UDim2.new(1, 0, 0, 26)
			dTop.BackgroundTransparency = 1
			dTop.ZIndex = 10
			dTop.Parent = animalDrawer

			local allAnimalsBtn = Instance.new("TextButton")
			allAnimalsBtn.Size = UDim2.new(1, -66, 1, 0)
			allAnimalsBtn.BackgroundColor3 = THEME.AccentDark
			allAnimalsBtn.BorderSizePixel = 0
			allAnimalsBtn.Text = "All Animals: ON"
			allAnimalsBtn.TextColor3 = THEME.TextPrimary
			allAnimalsBtn.TextSize = 11
			allAnimalsBtn.ZIndex = 11
			applyFont(allAnimalsBtn, "Bold")
			allAnimalsBtn.Parent = dTop
			addCorner(allAnimalsBtn, 6)

			local refreshAnimalsBtn = Instance.new("TextButton")
			refreshAnimalsBtn.Size = UDim2.fromOffset(60, 26)
			refreshAnimalsBtn.Position = UDim2.new(1, -60, 0, 0)
			refreshAnimalsBtn.BackgroundColor3 = THEME.ControlBg
			refreshAnimalsBtn.BorderSizePixel = 0
			refreshAnimalsBtn.Text = "Refresh"
			refreshAnimalsBtn.TextColor3 = THEME.TextSecondary
			refreshAnimalsBtn.TextSize = 10
			refreshAnimalsBtn.ZIndex = 11
			applyFont(refreshAnimalsBtn, "SemiBold")
			refreshAnimalsBtn.Parent = dTop
			addCorner(refreshAnimalsBtn, 6)

			local gridHolder = Instance.new("Frame")
			gridHolder.LayoutOrder = 2
			gridHolder.Size = UDim2.new(1, 0, 0, 26)
			gridHolder.BackgroundTransparency = 1
			gridHolder.ZIndex = 10
			gridHolder.Parent = animalDrawer

			local gridLayout = Instance.new("UIGridLayout")
			gridLayout.CellPadding = UDim2.fromOffset(5, 5)
			gridLayout.CellSize = UDim2.new(0.5, -3, 0, 26)
			gridLayout.SortOrder = Enum.SortOrder.LayoutOrder
			gridLayout.Parent = gridHolder

			local animalRowButtons = {}
			local targetAnimalPill

			local function refreshAnimalFilterUI()
				if type(npcEsp.extraRefresh) == "function" then
					npcEsp.extraRefresh()
				end
				allAnimalsBtn.Text = "All Animals: " .. (state.selectAllAnimals and "ON" or "OFF")
				allAnimalsBtn.BackgroundColor3 = state.selectAllAnimals and THEME.AccentDark or THEME.ControlBg

				local chosenList = {}
				for sp, btn in pairs(animalRowButtons) do
					local selected = (not state.selectAllAnimals) and (state.selectedAnimals[sp] == true)
					if selected then table.insert(chosenList, sp) end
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
					if child:IsA("TextButton") then child:Destroy() end
				end
				table.clear(animalRowButtons)
				local speciesList = getAvailableAnimalSpecies()
				local gridRows = math.max(1, math.ceil(#speciesList / 2))
				gridHolder.Size = UDim2.new(1, 0, 0, gridRows * 31 - 5)
				for i, item in ipairs(speciesList) do
					local sp = item.name
					local chip = Instance.new("TextButton")
					chip.LayoutOrder = i
					chip.BackgroundColor3 = THEME.ControlBg
					chip.BorderSizePixel = 0
					chip.Text = string.format("%s (%d)", sp, item.count)
					chip.TextColor3 = THEME.TextSecondary
					chip.TextSize = 10
					chip.TextTruncate = Enum.TextTruncate.AtEnd
					chip.ZIndex = 11
					applyFont(chip, "SemiBold")
					chip.Parent = gridHolder
					addCorner(chip, 5)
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
							for _ in pairs(state.selectedAnimals) do anyLeft = true; break end
							if not anyLeft then state.selectAllAnimals = true end
						end
						refreshAnimalFilterUI()
						configManager.save()
					end))
				end
				refreshAnimalFilterUI()
			end

			local _, filterPill = createActionRow(combatFarmCard, "lbl_animalfilter", "All Animals ▾", Color3.fromRGB(76, 56, 126), 1, function()
				filterExpanded = not filterExpanded
				animalDrawer.Visible = filterExpanded
				if filterExpanded then rebuildAnimalFilterList() else refreshAnimalFilterUI() end
			end, true)
			targetAnimalPill = filterPill
			rebuildAnimalFilterList()

			table.insert(connections, allAnimalsBtn.Activated:Connect(function()
				state.selectAllAnimals = true
				table.clear(state.selectedAnimals)
				refreshAnimalFilterUI()
				configManager.save()
			end))
			table.insert(connections, refreshAnimalsBtn.Activated:Connect(rebuildAnimalFilterList))
			table.insert(resetUICallbacks, refreshAnimalFilterUI)
			table.insert(themeRefreshCallbacks, refreshAnimalFilterUI)
		end

		farmSwitches.Animals = createSwitchRow(combatFarmCard, "lbl_farm_animals", "Farms filtered animals with weapon mode", state.autoFarmAnimals, 3, function(v)
			setActiveFarmMode("Animals", v)
		end, true)

		do
			local awmBar = Instance.new("Frame")
			awmBar.LayoutOrder = 4
			awmBar.Size = UDim2.new(1, 0, 0, 28)
			awmBar.BackgroundColor3 = THEME.InputBg
			awmBar.BorderSizePixel = 0
			awmBar.ZIndex = 9
			awmBar.Parent = combatFarmCard
			addCorner(awmBar, 7)
			addStroke(awmBar, THEME.BorderSoft, 1, 0)

			local awmPad = Instance.new("UIPadding")
			awmPad.PaddingTop = UDim.new(0, 3)
			awmPad.PaddingBottom = UDim.new(0, 3)
			awmPad.PaddingLeft = UDim.new(0, 3)
			awmPad.PaddingRight = UDim.new(0, 3)
			awmPad.Parent = awmBar

			local awmLayout = Instance.new("UIListLayout")
			awmLayout.FillDirection = Enum.FillDirection.Horizontal
			awmLayout.Padding = UDim.new(0, 4)
			awmLayout.SortOrder = Enum.SortOrder.LayoutOrder
			awmLayout.Parent = awmBar

			local AWM_MODES = {
				{ key = "Melee", label = "Melee" },
				{ key = "Gun", label = "Gun" },
				{ key = "Auto", label = "Auto" },
			}
			local awmBtns = {}
			local function refreshAnimalWeaponModeBtns()
				for _, m in ipairs(AWM_MODES) do
					local b = awmBtns[m.key]
					if b then
						local active = (state.animalWeaponMode == m.key)
						b.BackgroundColor3 = active and THEME.AccentDark or THEME.InputBg
						b.TextColor3 = active and THEME.TextPrimary or THEME.TextSecondary
					end
				end
			end
			for i, m in ipairs(AWM_MODES) do
				local b = Instance.new("TextButton")
				b.LayoutOrder = i
				b.Size = UDim2.new(1 / 3, -3, 1, 0)
				b.BackgroundColor3 = THEME.InputBg
				b.BorderSizePixel = 0
				b.AutoButtonColor = false
				b.Text = m.label
				b.TextColor3 = THEME.TextSecondary
				b.TextSize = 10
				b.ZIndex = 10
				applyFont(b, "Bold")
				b.Parent = awmBar
				addCorner(b, 5)
				awmBtns[m.key] = b
				table.insert(connections, b.Activated:Connect(function()
					state.animalWeaponMode = m.key
					refreshAnimalWeaponModeBtns()
					configManager.save()
				end))
			end
			refreshAnimalWeaponModeBtns()
			table.insert(resetUICallbacks, refreshAnimalWeaponModeBtns)
			table.insert(themeRefreshCallbacks, refreshAnimalWeaponModeBtns)
		end

		do
			local askBar = Instance.new("Frame")
			askBar.LayoutOrder = 5
			askBar.Size = UDim2.new(1, 0, 0, 28)
			askBar.BackgroundColor3 = THEME.InputBg
			askBar.BorderSizePixel = 0
			askBar.ZIndex = 9
			askBar.Parent = combatFarmCard
			addCorner(askBar, 7)
			addStroke(askBar, THEME.BorderSoft, 1, 0)

			local askPad = Instance.new("UIPadding")
			askPad.PaddingTop = UDim.new(0, 3)
			askPad.PaddingBottom = UDim.new(0, 3)
			askPad.PaddingLeft = UDim.new(0, 3)
			askPad.PaddingRight = UDim.new(0, 3)
			askPad.Parent = askBar

			local askLayout = Instance.new("UIListLayout")
			askLayout.FillDirection = Enum.FillDirection.Horizontal
			askLayout.Padding = UDim.new(0, 4)
			askLayout.SortOrder = Enum.SortOrder.LayoutOrder
			askLayout.Parent = askBar

			local ASK_MODES = {
				{ val = true, i18nKey = "btn_animal_use_skill" },
				{ val = false, i18nKey = "btn_animal_no_skill" },
			}
			local askBtns = {}
			local function refreshAnimalSkillBtns()
				for _, m in ipairs(ASK_MODES) do
					local b = askBtns[m.val]
					if b then
						local active = (state.animalUseSkill == m.val)
						b.BackgroundColor3 = active and THEME.AccentDark or THEME.InputBg
						b.TextColor3 = active and THEME.TextPrimary or THEME.TextSecondary
					end
				end
			end
			for i, m in ipairs(ASK_MODES) do
				local b = Instance.new("TextButton")
				b.LayoutOrder = i
				b.Size = UDim2.new(0.5, -2, 1, 0)
				b.BackgroundColor3 = THEME.InputBg
				b.BorderSizePixel = 0
				b.AutoButtonColor = false
				b.TextColor3 = THEME.TextSecondary
				b.TextSize = 10
				b.ZIndex = 10
				applyFont(b, "Bold")
				b.Parent = askBar
				addCorner(b, 5)
				registerText(b, m.i18nKey)
				askBtns[m.val] = b
				table.insert(connections, b.Activated:Connect(function()
					state.animalUseSkill = m.val
					refreshAnimalSkillBtns()
					configManager.save()
				end))
			end
			refreshAnimalSkillBtns()
			table.insert(resetUICallbacks, refreshAnimalSkillBtns)
			table.insert(themeRefreshCallbacks, refreshAnimalSkillBtns)
		end

		-- Right 2: Monsters Auto Farm (แยกช่องจาก Auto Boss ชัดเจน)
		local monsterFarmCard = createSectionCard(combatRight, "card_monsterfarm", "Pass Auto-ON", 2, true)

		farmSwitches.Monsters = createSwitchRow(monsterFarmCard, "lbl_farm_monsters", "Normal ghosts (works with Bosses)", state.autoFarmMonsters, 2, function(v)
			setActiveFarmMode("Monsters", v)
		end, true)

		farmSwitches.Bandits = createSwitchRow(monsterFarmCard, "lbl_farm_bandits", "DuoGuns (Rifle at range) + Skills + Dash", state.autoFarmBandits, 3, function(v)
			setActiveFarmMode("Bandits", v)
		end, true)

		-- Auto Monsters at Night (Dusk -> ON Monsters+Boss, Dawn -> Resume previous)
		do
			local DEFAULT_NIGHT_SUB = "Dusk -> Monsters & Boss • Dawn -> Resume"
			local nightOverrideActive = false
			local savedPreNightFarm = nil
			local lastKnownIsDay = nil

			local function describeSavedFarm(saved)
				if not saved then return "Idle" end
				local names = {}
				if saved.Animals then table.insert(names, "Animals") end
				if saved.Monsters then table.insert(names, "Monsters") end
				if saved.Bosses then table.insert(names, "Bosses") end
				if saved.Dig then table.insert(names, "Dig") end
				if saved.Chop then table.insert(names, "Chop") end
				if saved.Mine then table.insert(names, "Mine") end
				return #names > 0 and table.concat(names, "+") or "Idle"
			end

			local function applyFarmSnapshot(saved)
				state.autoFarmAnimals = (saved and saved.Animals) == true
				state.autoFarmMonsters = (saved and saved.Monsters) == true
				state.autoFarmBosses = (saved and saved.Bosses) == true
				state.autoDigChests = (saved and saved.Dig) == true
				state.autoChopWood = (saved and saved.Chop) == true
				state.autoMineOre = (saved and saved.Mine) == true
				if state.autoDigChests then
					state.autoChopWood = false
					state.autoMineOre = false
				elseif state.autoChopWood then
					state.autoMineOre = false
				end
				if not state.autoFarmBosses then bossFarmEngaged = false end
				if not state.autoFarmMonsters then farmBusy.monster = false end
				if not state.autoFarmAnimals then farmBusy.animal = false end
				if not state.autoDigChests then farmBusy.dig = false end
				if not state.autoChopWood then farmBusy.chop = false end

				if farmSwitches.Animals then farmSwitches.Animals.setValue(state.autoFarmAnimals) end
				if farmSwitches.Monsters then farmSwitches.Monsters.setValue(state.autoFarmMonsters) end
				if farmSwitches.Bosses then farmSwitches.Bosses.setValue(state.autoFarmBosses) end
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

			local nightMonstersSwitch = createSwitchRow(monsterFarmCard, "lbl_night_monsters", DEFAULT_NIGHT_SUB, state.autoNightMonsters, 1, function(v)
				state.autoNightMonsters = v
				nightOverrideActive = false
				savedPreNightFarm = nil
				local snap = worldSystem.getSnapshot()
				lastKnownIsDay = (snap and snap.inForest) and snap.isDay or nil
				if v then
					nightMonstersSwitch.setSubtitle(lastKnownIsDay == false and "Armed • Toggles at Dawn/next Dusk" or "Armed • Waiting for Dusk", THEME.TextSecondary)
				else
					nightMonstersSwitch.setSubtitle(DEFAULT_NIGHT_SUB, THEME.TextSecondary)
				end
				configManager.save()
			end, true)

			table.insert(resetUICallbacks, function()
				nightOverrideActive = false
				savedPreNightFarm = nil
				lastKnownIsDay = nil
				nightMonstersSwitch.setValue(state.autoNightMonsters)
				nightMonstersSwitch.setSubtitle(DEFAULT_NIGHT_SUB, THEME.TextSecondary)
			end)

			task.spawn(function()
				while isRunning do
					local snap = worldSystem.getSnapshot()
					local extractBusy = (type(worldSystem.isExtractActive) == "function" and worldSystem.isExtractActive())
					if snap and snap.inForest then
						local curIsDay = snap.isDay == true
						if state.autoNightMonsters and not extractBusy then
							if lastKnownIsDay == nil then
								lastKnownIsDay = curIsDay
							elseif lastKnownIsDay == true and curIsDay == false then
								savedPreNightFarm = {
									Animals = state.autoFarmAnimals == true,
									Monsters = state.autoFarmMonsters == true,
									Bosses = state.autoFarmBosses == true,
									Dig = state.autoDigChests == true,
									Chop = state.autoChopWood == true,
									Mine = state.autoMineOre == true,
								}
								nightOverrideActive = true
								applyFarmSnapshot({ Animals = false, Monsters = true, Bosses = true, Dig = false, Chop = false, Mine = false })
								nightMonstersSwitch.setSubtitle("Night: Monsters+Boss • Dawn -> " .. describeSavedFarm(savedPreNightFarm), THEME.AccentBright)
								lastKnownIsDay = false
							elseif lastKnownIsDay == false and curIsDay == true then
								if nightOverrideActive then
									local toRestore = savedPreNightFarm
									nightOverrideActive = false
									savedPreNightFarm = nil
									applyFarmSnapshot(toRestore)
									nightMonstersSwitch.setSubtitle("Day resumed: " .. describeSavedFarm(toRestore), THEME.TextSecondary)
								elseif state.autoFarmMonsters or state.autoFarmBosses then
									setActiveFarmMode("Monsters", false, true)
									setActiveFarmMode("Bosses", false, true)
									nightMonstersSwitch.setSubtitle("Dawn • Stopped Monsters & Boss", THEME.TextSecondary)
								end
								lastKnownIsDay = true
							elseif nightOverrideActive and (not state.autoFarmMonsters and not state.autoFarmBosses) then
								nightOverrideActive = false
								savedPreNightFarm = nil
								nightMonstersSwitch.setSubtitle("Paused manually • Waiting for Dawn", THEME.TextMuted)
							end
						elseif extractBusy then
							if nightOverrideActive then
								nightOverrideActive = false
								savedPreNightFarm = nil
								nightMonstersSwitch.setSubtitle(DEFAULT_NIGHT_SUB, THEME.TextSecondary)
							end
							lastKnownIsDay = curIsDay
						else
							lastKnownIsDay = curIsDay
						end
					else
						lastKnownIsDay = nil
						nightOverrideActive = false
						savedPreNightFarm = nil
					end
					task.wait(0.5)
				end
			end)
		end

		-- Right 3: Auto Boss (แยกช่องอิสระ ทำงานตามลำดับบอสและเฟสอัตโนมัติ)
		local bossFarmCard = createSectionCard(combatRight, "card_bossfarm", "Auto Strategy", 3, true)
		farmSwitches.Bosses = createSwitchRow(bossFarmCard, "lbl_farm_bosses", "Preta (Rifle) • Kahuk (Real) • Saming (P1/P2/P3 + Fake)", state.autoFarmBosses, 1, function(v)
			setActiveFarmMode("Bosses", v)
		end, true)

		do
			local mwmBar = Instance.new("Frame")
			mwmBar.LayoutOrder = 4
			mwmBar.Size = UDim2.new(1, 0, 0, 28)
			mwmBar.BackgroundColor3 = THEME.InputBg
			mwmBar.BorderSizePixel = 0
			mwmBar.ZIndex = 9
			mwmBar.Parent = monsterFarmCard
			addCorner(mwmBar, 7)
			addStroke(mwmBar, THEME.BorderSoft, 1, 0)

			local mwmPad = Instance.new("UIPadding")
			mwmPad.PaddingTop = UDim.new(0, 3)
			mwmPad.PaddingBottom = UDim.new(0, 3)
			mwmPad.PaddingLeft = UDim.new(0, 3)
			mwmPad.PaddingRight = UDim.new(0, 3)
			mwmPad.Parent = mwmBar

			local mwmLayout = Instance.new("UIListLayout")
			mwmLayout.FillDirection = Enum.FillDirection.Horizontal
			mwmLayout.Padding = UDim.new(0, 4)
			mwmLayout.SortOrder = Enum.SortOrder.LayoutOrder
			mwmLayout.Parent = mwmBar

			local MWM_MODES = {
				{ key = "Melee", label = "Melee" },
				{ key = "Gun", label = "Gun" },
				{ key = "Auto", label = "Auto" },
			}
			local mwmBtns = {}
			local function refreshMonsterWeaponModeBtns()
				for _, m in ipairs(MWM_MODES) do
					local b = mwmBtns[m.key]
					if b then
						local active = (state.monsterWeaponMode == m.key)
						b.BackgroundColor3 = active and THEME.AccentDark or THEME.InputBg
						b.TextColor3 = active and THEME.TextPrimary or THEME.TextSecondary
					end
				end
			end
			for i, m in ipairs(MWM_MODES) do
				local b = Instance.new("TextButton")
				b.LayoutOrder = i
				b.Size = UDim2.new(1 / 3, -3, 1, 0)
				b.BackgroundColor3 = THEME.InputBg
				b.BorderSizePixel = 0
				b.AutoButtonColor = false
				b.Text = m.label
				b.TextColor3 = THEME.TextSecondary
				b.TextSize = 10
				b.ZIndex = 10
				applyFont(b, "Bold")
				b.Parent = mwmBar
				addCorner(b, 5)
				mwmBtns[m.key] = b
				table.insert(connections, b.Activated:Connect(function()
					state.monsterWeaponMode = m.key
					refreshMonsterWeaponModeBtns()
					configManager.save()
				end))
			end
			refreshMonsterWeaponModeBtns()
			table.insert(resetUICallbacks, refreshMonsterWeaponModeBtns)
			table.insert(themeRefreshCallbacks, refreshMonsterWeaponModeBtns)
		end

		do
			local mskBar = Instance.new("Frame")
			mskBar.LayoutOrder = 5
			mskBar.Size = UDim2.new(1, 0, 0, 28)
			mskBar.BackgroundColor3 = THEME.InputBg
			mskBar.BorderSizePixel = 0
			mskBar.ZIndex = 9
			mskBar.Parent = monsterFarmCard
			addCorner(mskBar, 7)
			addStroke(mskBar, THEME.BorderSoft, 1, 0)

			local mskPad = Instance.new("UIPadding")
			mskPad.PaddingTop = UDim.new(0, 3)
			mskPad.PaddingBottom = UDim.new(0, 3)
			mskPad.PaddingLeft = UDim.new(0, 3)
			mskPad.PaddingRight = UDim.new(0, 3)
			mskPad.Parent = mskBar

			local mskLayout = Instance.new("UIListLayout")
			mskLayout.FillDirection = Enum.FillDirection.Horizontal
			mskLayout.Padding = UDim.new(0, 4)
			mskLayout.SortOrder = Enum.SortOrder.LayoutOrder
			mskLayout.Parent = mskBar

			local MSK_MODES = {
				{ val = true, i18nKey = "btn_animal_use_skill" },
				{ val = false, i18nKey = "btn_animal_no_skill" },
			}
			local mskBtns = {}
			local function refreshMonsterSkillBtns()
				for _, m in ipairs(MSK_MODES) do
					local b = mskBtns[m.val]
					if b then
						local active = (state.monsterUseSkill == m.val)
						b.BackgroundColor3 = active and THEME.AccentDark or THEME.InputBg
						b.TextColor3 = active and THEME.TextPrimary or THEME.TextSecondary
					end
				end
			end
			for i, m in ipairs(MSK_MODES) do
				local b = Instance.new("TextButton")
				b.LayoutOrder = i
				b.Size = UDim2.new(0.5, -2, 1, 0)
				b.BackgroundColor3 = THEME.InputBg
				b.BorderSizePixel = 0
				b.AutoButtonColor = false
				b.TextColor3 = THEME.TextSecondary
				b.TextSize = 10
				b.ZIndex = 10
				applyFont(b, "Bold")
				b.Parent = mskBar
				addCorner(b, 5)
				registerText(b, m.i18nKey)
				mskBtns[m.val] = b
				table.insert(connections, b.Activated:Connect(function()
					state.monsterUseSkill = m.val
					refreshMonsterSkillBtns()
					configManager.save()
				end))
			end
			refreshMonsterSkillBtns()
			table.insert(resetUICallbacks, refreshMonsterSkillBtns)
			table.insert(themeRefreshCallbacks, refreshMonsterSkillBtns)
		end
	end
	buildCombatTab()

	-- ==========================================
	-- TAB 4: ESP (Left: ESP Overlays | Right: Graphics & Vision)
	-- ==========================================
	local function buildEspTab()
		-- Left: สิ่งมีชีวิต & ผู้เล่น (Entities ESP)
		local espCard = createSectionCard(espLeft, "card_esp", "Entities", 1, true)
		local monsterSwitch = createSwitchRow(espCard, "lbl_monster_esp", "Normal = Red • Boss = Gold highlight", state.enabled, 1, function(v)
			state.enabled = v
			updateAllMonsterESPVisibility()
			configManager.save()
		end, true)
		local animalEspSwitch = createSwitchRow(espCard, "lbl_animal_esp", "Follows Animal Filter in Combat tab + distance", state.animalESP, 2, function(v)
			state.animalESP = v
			npcEsp.extraRefresh()
			configManager.save()
		end, true)
		local banditEspSwitch = createSwitchRow(espCard, "lbl_bandit_esp", "Highlights Forest Bandits + distance", state.banditESP, 3, function(v)
			state.banditESP = v
			npcEsp.extraRefresh()
			configManager.save()
		end, true)
		local playerEspSwitch = createSwitchRow(espCard, "lbl_player_esp", "Highlights other players (Name, HP% & distance)", state.playerESP, 4, function(v)
			state.playerESP = v
			npcEsp.extraRefresh()
			configManager.save()
		end, true)
		local npcSwitch = createSwitchRow(espCard, "lbl_npc_esp", "Highlights Wandering Monk, Merchant & NPCs", state.npcESP, 5, function(v)
			state.npcESP = v
			npcEsp.refreshVisibility()
			configManager.save()
		end, true)

		-- Right: วัตถุ & จุดสำคัญ (World ESP)
		local worldEspCard = createSectionCard(espRight, "card_world_esp", "World", 1, true)
		local digEspSwitch = createSwitchRow(worldEspCard, "lbl_dig_esp", "Markers for un-dug DigSites + distance", state.digESP, 1, function(v)
			state.digESP = v
			npcEsp.extraRefresh()
			configManager.save()
		end, true)
		local chestEspSwitch = createSwitchRow(worldEspCard, "lbl_chest_esp", "Follows Tier 1-3 filter (T1 Blue • T2 Purple • T3 Gold)", state.chestESP, 2, function(v)
			state.chestESP = v
			npcEsp.extraRefresh()
			configManager.save()
		end, true)
		local dropEspSwitch = createSwitchRow(worldEspCard, "lbl_drop_esp", "Labels for Bandit Drops + distance", state.banditDropESP, 3, function(v)
			state.banditDropESP = v
			npcEsp.extraRefresh()
			configManager.save()
		end, true)
		local campfireSwitch = createSwitchRow(worldEspCard, "lbl_campfire_esp", "Diamond markers for Campfires & Treehouse", state.campfireESP, 4, function(v)
			state.campfireESP = v
			if v then scanCampfires() end
			updateAllCampfireESPVisibility()
			configManager.save()
		end, true)

		table.insert(resetUICallbacks, function()
			monsterSwitch.setValue(state.enabled)
			animalEspSwitch.setValue(state.animalESP)
			banditEspSwitch.setValue(state.banditESP)
			playerEspSwitch.setValue(state.playerESP)
			npcSwitch.setValue(state.npcESP)
			digEspSwitch.setValue(state.digESP)
			chestEspSwitch.setValue(state.chestESP)
			dropEspSwitch.setValue(state.banditDropESP)
			campfireSwitch.setValue(state.campfireESP)
			npcEsp.extraRefresh()
		end)
	end
	buildEspTab()

	-- ==========================================
	-- TAB NPC: FOREST NPCs (Left: Wandering Merchant | Right: Wandering Monk)
	-- ==========================================
	local function buildNpcTab()
		-- Left: พ่อค้าพเนจร (Wandering Merchant)
		local merchantCard = createSectionCard(npcLeft, "card_merchant", "FOREST", 1, true)

		local merchantInfoLbl = Instance.new("TextLabel")
		merchantInfoLbl.LayoutOrder = 1
		merchantInfoLbl.Size = UDim2.new(1, 0, 0, 18)
		merchantInfoLbl.BackgroundTransparency = 1
		merchantInfoLbl.Text = "Checking Wandering Merchant..."
		merchantInfoLbl.TextColor3 = Color3.fromRGB(148, 163, 184)
		merchantInfoLbl.TextSize = 11
		merchantInfoLbl.TextXAlignment = Enum.TextXAlignment.Left
		merchantInfoLbl.TextTruncate = Enum.TextTruncate.AtEnd
		merchantInfoLbl.ZIndex = 10
		applyFont(merchantInfoLbl, "SemiBold")
		merchantInfoLbl.Parent = merchantCard

		local autoMerchantSwitch = createSwitchRow(merchantCard, "lbl_auto_merchant", "Day: Auto-walk & buy missing items to target", state.autoMerchantBuy, 2, function(v)
			state.autoMerchantBuy = v
			configManager.save()
			refreshActivityIndicators()
		end, true)

		local notifyMerchantSwitch = createSwitchRow(merchantCard, "lbl_notify_merchant", "Popup notification when Merchant spawns", state.notifyMerchantSpawn, 3, function(v)
			state.notifyMerchantSpawn = v
			configManager.save()
		end, true)

		local walkMerchantBtn = Instance.new("TextButton")
		walkMerchantBtn.LayoutOrder = 4
		walkMerchantBtn.Size = UDim2.new(1, 0, 0, 30)
		walkMerchantBtn.BackgroundColor3 = THEME.AccentDark
		walkMerchantBtn.BorderSizePixel = 0
		walkMerchantBtn.AutoButtonColor = false
		walkMerchantBtn.Text = "เดินไปหาพ่อค้า & เปิดร้าน (Walk to Merchant)"
		walkMerchantBtn.TextColor3 = THEME.TextPrimary
		walkMerchantBtn.TextSize = 11
		walkMerchantBtn.ZIndex = 10
		applyFont(walkMerchantBtn, "Bold")
		walkMerchantBtn.Parent = merchantCard
		addCorner(walkMerchantBtn, 7)
		registerAccent(walkMerchantBtn, "BackgroundColor3", "accentDark")

		-- ตั้งจำนวนเป้าหมายสินค้าแต่ละรายการ (0 = ไม่ซื้อ)
		local targetBox = Instance.new("Frame")
		targetBox.LayoutOrder = 5
		targetBox.Size = UDim2.new(1, 0, 0, 0)
		targetBox.AutomaticSize = Enum.AutomaticSize.Y
		targetBox.BackgroundColor3 = THEME.InputBg
		targetBox.BorderSizePixel = 0
		targetBox.ZIndex = 9
		targetBox.Parent = merchantCard
		addCorner(targetBox, 7)
		addStroke(targetBox, THEME.BorderSoft, 1, 0)

		local tbPad = Instance.new("UIPadding")
		tbPad.PaddingTop = UDim.new(0, 6)
		tbPad.PaddingBottom = UDim.new(0, 6)
		tbPad.PaddingLeft = UDim.new(0, 8)
		tbPad.PaddingRight = UDim.new(0, 8)
		tbPad.Parent = targetBox

		local tbLay = Instance.new("UIListLayout")
		tbLay.Padding = UDim.new(0, 5)
		tbLay.SortOrder = Enum.SortOrder.LayoutOrder
		tbLay.Parent = targetBox

		local tbTitle = Instance.new("TextLabel")
		tbTitle.LayoutOrder = 1
		tbTitle.Size = UDim2.new(1, 0, 0, 15)
		tbTitle.BackgroundTransparency = 1
		tbTitle.Text = "เป้าหมายจำนวนซื้อ (ตั้ง 0 = ไม่ซื้อ)"
		tbTitle.TextColor3 = THEME.TextSecondary
		tbTitle.TextSize = 10
		tbTitle.TextXAlignment = Enum.TextXAlignment.Left
		tbTitle.ZIndex = 10
		applyFont(tbTitle, "SemiBold")
		tbTitle.Parent = targetBox

		local targetValueLabels = {}
		local function refreshMerchantTargetRows()
			for _, itemId in ipairs(forestNpcSystem.ITEM_ORDER) do
				local lbl = targetValueLabels[itemId]
				if lbl and lbl.Parent then
					local have = forestNpcSystem.getItemOwnedCount(itemId)
					local tgt = math.max(0, math.floor(tonumber(state.merchantTargets and state.merchantTargets[itemId]) or 0))
					lbl.Text = (tgt > 0) and string.format("%d / %d", have, tgt) or string.format("%d (OFF)", have)
					lbl.TextColor3 = (tgt > 0 and have < tgt) and Color3.fromRGB(251, 191, 36)
						or (tgt > 0 and Color3.fromRGB(134, 239, 172) or THEME.TextMuted)
				end
			end
		end

		for idx, itemId in ipairs(forestNpcSystem.ITEM_ORDER) do
			local meta = forestNpcSystem.ITEM_META[itemId]
			local step = (itemId == "Bandage") and 2 or 100
			local maxV = (meta and meta.cap) or 3000

			local row = Instance.new("Frame")
			row.LayoutOrder = idx + 1
			row.Size = UDim2.new(1, 0, 0, 24)
			row.BackgroundTransparency = 1
			row.ZIndex = 10
			row.Parent = targetBox

			local nameLbl = Instance.new("TextLabel")
			nameLbl.Size = UDim2.new(0.42, 0, 1, 0)
			nameLbl.BackgroundTransparency = 1
			nameLbl.Text = itemId
			nameLbl.TextColor3 = THEME.TextPrimary
			nameLbl.TextSize = 10
			nameLbl.TextXAlignment = Enum.TextXAlignment.Left
			nameLbl.TextTruncate = Enum.TextTruncate.AtEnd
			nameLbl.ZIndex = 11
			applyFont(nameLbl, "Medium")
			nameLbl.Parent = row

			local valLbl = Instance.new("TextLabel")
			valLbl.Size = UDim2.new(0.32, 0, 1, 0)
			valLbl.Position = UDim2.new(0.42, 0, 0, 0)
			valLbl.BackgroundTransparency = 1
			valLbl.Text = "0 / 0"
			valLbl.TextColor3 = THEME.TextSecondary
			valLbl.TextSize = 10
			valLbl.TextXAlignment = Enum.TextXAlignment.Right
			valLbl.ZIndex = 11
			applyFont(valLbl, "SemiBold")
			valLbl.Parent = row
			targetValueLabels[itemId] = valLbl

			local minusBtn = Instance.new("TextButton")
			minusBtn.Size = UDim2.fromOffset(22, 20)
			minusBtn.Position = UDim2.new(1, -48, 0.5, -10)
			minusBtn.BackgroundColor3 = THEME.ControlBg
			minusBtn.BorderSizePixel = 0
			minusBtn.Text = "-"
			minusBtn.TextColor3 = THEME.TextPrimary
			minusBtn.TextSize = 12
			minusBtn.ZIndex = 11
			applyFont(minusBtn, "Bold")
			minusBtn.Parent = row
			addCorner(minusBtn, 5)

			local plusBtn = Instance.new("TextButton")
			plusBtn.Size = UDim2.fromOffset(22, 20)
			plusBtn.Position = UDim2.new(1, -22, 0.5, -10)
			plusBtn.BackgroundColor3 = THEME.ControlBg
			plusBtn.BorderSizePixel = 0
			plusBtn.Text = "+"
			plusBtn.TextColor3 = THEME.TextPrimary
			plusBtn.TextSize = 12
			plusBtn.ZIndex = 11
			applyFont(plusBtn, "Bold")
			plusBtn.Parent = row
			addCorner(plusBtn, 5)

			table.insert(connections, minusBtn.Activated:Connect(function()
				state.merchantTargets = state.merchantTargets or {}
				local cur = tonumber(state.merchantTargets[itemId]) or 0
				state.merchantTargets[itemId] = math.max(0, cur - step)
				refreshMerchantTargetRows()
				configManager.save()
			end))
			table.insert(connections, plusBtn.Activated:Connect(function()
				state.merchantTargets = state.merchantTargets or {}
				local cur = tonumber(state.merchantTargets[itemId]) or 0
				state.merchantTargets[itemId] = math.min(maxV, cur + step)
				refreshMerchantTargetRows()
				configManager.save()
			end))
		end
		refreshMerchantTargetRows()

		-- ซื้อด่วนจากรายการสดของพ่อค้า (อัปเดตเมื่อเปิดร้านพ่อค้า)
		local quickBuyQty = 1
		local quickQtyBar = Instance.new("Frame")
		quickQtyBar.LayoutOrder = 6
		quickQtyBar.Size = UDim2.new(1, 0, 0, 24)
		quickQtyBar.BackgroundTransparency = 1
		quickQtyBar.ZIndex = 10
		quickQtyBar.Parent = merchantCard

		local qTitle = Instance.new("TextLabel")
		qTitle.Size = UDim2.new(0.45, 0, 1, 0)
		qTitle.BackgroundTransparency = 1
		qTitle.Text = "ซื้อด่วน (Quick Buy):"
		qTitle.TextColor3 = THEME.TextSecondary
		qTitle.TextSize = 10
		qTitle.TextXAlignment = Enum.TextXAlignment.Left
		qTitle.ZIndex = 11
		applyFont(qTitle, "SemiBold")
		qTitle.Parent = quickQtyBar

		local qtyBtns = {}
		local function refreshQtyBtns()
			for _, q in ipairs({ 1, 5, 10 }) do
				local b = qtyBtns[q]
				if b then
					local active = (quickBuyQty == q)
					b.BackgroundColor3 = active and THEME.AccentDark or THEME.ControlBg
					b.TextColor3 = active and THEME.TextPrimary or THEME.TextSecondary
				end
			end
		end
		for idx, q in ipairs({ 1, 5, 10 }) do
			local b = Instance.new("TextButton")
			b.Size = UDim2.fromOffset(36, 20)
			b.Position = UDim2.new(1, -((4 - idx) * 40) + 4, 0.5, -10)
			b.BackgroundColor3 = THEME.ControlBg
			b.BorderSizePixel = 0
			b.Text = "x" .. tostring(q)
			b.TextColor3 = THEME.TextSecondary
			b.TextSize = 10
			b.ZIndex = 11
			applyFont(b, "Bold")
			b.Parent = quickQtyBar
			addCorner(b, 5)
			qtyBtns[q] = b
			table.insert(connections, b.Activated:Connect(function()
				quickBuyQty = q
				refreshQtyBtns()
			end))
		end
		refreshQtyBtns()

		local liveItemsBox = Instance.new("Frame")
		liveItemsBox.LayoutOrder = 7
		liveItemsBox.Size = UDim2.new(1, 0, 0, 0)
		liveItemsBox.AutomaticSize = Enum.AutomaticSize.Y
		liveItemsBox.BackgroundTransparency = 1
		liveItemsBox.ZIndex = 10
		liveItemsBox.Parent = merchantCard

		local liLay = Instance.new("UIListLayout")
		liLay.Padding = UDim.new(0, 4)
		liLay.SortOrder = Enum.SortOrder.LayoutOrder
		liLay.Parent = liveItemsBox

		local function rebuildMerchantLiveItems()
			for _, c in ipairs(liveItemsBox:GetChildren()) do
				if not c:IsA("UIListLayout") then c:Destroy() end
			end
			local items = forestNpcSystem.merchantItems or {}
			if #items == 0 then
				local hint = Instance.new("TextLabel")
				hint.Size = UDim2.new(1, 0, 0, 18)
				hint.BackgroundTransparency = 1
				hint.Text = "กด 'เดินไปหาพ่อค้า & เปิดร้าน' เพื่อโหลดรายการสินค้า"
				hint.TextColor3 = THEME.TextMuted
				hint.TextSize = 10
				hint.TextXAlignment = Enum.TextXAlignment.Left
				hint.ZIndex = 11
				applyFont(hint, "Medium")
				hint.Parent = liveItemsBox
				return
			end
			for i, it in ipairs(items) do
				if type(it) == "table" and type(it.id) == "string" then
					local r = Instance.new("Frame")
					r.LayoutOrder = i
					r.Size = UDim2.new(1, 0, 0, 26)
					r.BackgroundColor3 = THEME.ControlBg
					r.BorderSizePixel = 0
					r.ZIndex = 11
					r.Parent = liveItemsBox
					addCorner(r, 6)

					local nl = Instance.new("TextLabel")
					nl.Size = UDim2.new(1, -72, 1, 0)
					nl.Position = UDim2.fromOffset(8, 0)
					nl.BackgroundTransparency = 1
					nl.Text = string.format("%s  (%d Coins)", it.id, tonumber(it.price) or 0)
					nl.TextColor3 = THEME.TextPrimary
					nl.TextSize = 10
					nl.TextXAlignment = Enum.TextXAlignment.Left
					nl.TextTruncate = Enum.TextTruncate.AtEnd
					nl.ZIndex = 12
					applyFont(nl, "Medium")
					nl.Parent = r

					local bb = Instance.new("TextButton")
					bb.Size = UDim2.fromOffset(56, 20)
					bb.Position = UDim2.new(1, -60, 0.5, -10)
					bb.BackgroundColor3 = THEME.Emerald
					bb.BorderSizePixel = 0
					bb.Text = "Buy"
					bb.TextColor3 = THEME.TextPrimary
					bb.TextSize = 10
					bb.ZIndex = 12
					applyFont(bb, "Bold")
					bb.Parent = r
					addCorner(bb, 5)

					local capturedId = it.id
					bb.Activated:Connect(function()
						forestNpcSystem.buyMerchantItemNow(capturedId, quickBuyQty)
					end)
				end
			end
		end
		rebuildMerchantLiveItems()
		forestNpcSystem.onMerchantItemsUpdated = rebuildMerchantLiveItems

		-- Right: พระ & เรียนวิชาอาคม (Wandering Monk)
		local monkCard = createSectionCard(npcRight, "card_monk", "FOREST", 1, true)

		local monkInfoLbl = Instance.new("TextLabel")
		monkInfoLbl.LayoutOrder = 1
		monkInfoLbl.Size = UDim2.new(1, 0, 0, 18)
		monkInfoLbl.BackgroundTransparency = 1
		monkInfoLbl.Text = "Checking Wandering Monk..."
		monkInfoLbl.TextColor3 = Color3.fromRGB(148, 163, 184)
		monkInfoLbl.TextSize = 11
		monkInfoLbl.TextXAlignment = Enum.TextXAlignment.Left
		monkInfoLbl.TextTruncate = Enum.TextTruncate.AtEnd
		monkInfoLbl.ZIndex = 10
		applyFont(monkInfoLbl, "SemiBold")
		monkInfoLbl.Parent = monkCard

		local monkReqLbl = Instance.new("TextLabel")
		monkReqLbl.LayoutOrder = 2
		monkReqLbl.Size = UDim2.new(1, 0, 0, 16)
		monkReqLbl.BackgroundTransparency = 1
		monkReqLbl.Text = "Arkom: -  •  SoulOrbs: 0"
		monkReqLbl.TextColor3 = THEME.TextSecondary
		monkReqLbl.TextSize = 10
		monkReqLbl.TextXAlignment = Enum.TextXAlignment.Left
		monkReqLbl.ZIndex = 10
		applyFont(monkReqLbl, "Medium")
		monkReqLbl.Parent = monkCard

		local autoMonkSwitch = createSwitchRow(monkCard, "lbl_auto_monk", "Day: Auto-walk & learn Z/X if eligible (skips if owned)", state.autoMonkLearn, 3, function(v)
			state.autoMonkLearn = v
			configManager.save()
			refreshActivityIndicators()
		end, true)

		local notifyMonkSwitch = createSwitchRow(monkCard, "lbl_notify_monk", "Popup notification when Monk spawns", state.notifyMonkSpawn, 4, function(v)
			state.notifyMonkSpawn = v
			configManager.save()
		end, true)

		local walkMonkBtn = Instance.new("TextButton")
		walkMonkBtn.LayoutOrder = 5
		walkMonkBtn.Size = UDim2.new(1, 0, 0, 30)
		walkMonkBtn.BackgroundColor3 = THEME.Amber
		walkMonkBtn.BorderSizePixel = 0
		walkMonkBtn.AutoButtonColor = false
		walkMonkBtn.Text = "เดินไปหาพระ (Walk to Monk)"
		walkMonkBtn.TextColor3 = THEME.TextPrimary
		walkMonkBtn.TextSize = 11
		walkMonkBtn.ZIndex = 10
		applyFont(walkMonkBtn, "Bold")
		walkMonkBtn.Parent = monkCard
		addCorner(walkMonkBtn, 7)

		local learnZBtn = Instance.new("TextButton")
		learnZBtn.LayoutOrder = 6
		learnZBtn.Size = UDim2.new(1, 0, 0, 30)
		learnZBtn.BackgroundColor3 = THEME.ControlBg
		learnZBtn.BorderSizePixel = 0
		learnZBtn.AutoButtonColor = false
		learnZBtn.Text = "เรียนสกิล Z — อาคม (Arkom)"
		learnZBtn.TextColor3 = THEME.TextPrimary
		learnZBtn.TextSize = 11
		learnZBtn.ZIndex = 10
		applyFont(learnZBtn, "Bold")
		learnZBtn.Parent = monkCard
		addCorner(learnZBtn, 7)

		local learnXBtn = Instance.new("TextButton")
		learnXBtn.LayoutOrder = 7
		learnXBtn.Size = UDim2.new(1, 0, 0, 30)
		learnXBtn.BackgroundColor3 = THEME.ControlBg
		learnXBtn.BorderSizePixel = 0
		learnXBtn.AutoButtonColor = false
		learnXBtn.Text = "เรียนสกิล X — บาเรีย (Barrier)"
		learnXBtn.TextColor3 = THEME.TextPrimary
		learnXBtn.TextSize = 11
		learnXBtn.ZIndex = 10
		applyFont(learnXBtn, "Bold")
		learnXBtn.Parent = monkCard
		addCorner(learnXBtn, 7)

		-- กล่องแสดงเงื่อนไขการเรียนวิชาจากพระแบบละเอียด + เช็กสถานะสด
		local monkCondBox = Instance.new("Frame")
		monkCondBox.LayoutOrder = 8
		monkCondBox.Size = UDim2.new(1, 0, 0, 0)
		monkCondBox.AutomaticSize = Enum.AutomaticSize.Y
		monkCondBox.BackgroundColor3 = THEME.InputBg
		monkCondBox.BorderSizePixel = 0
		monkCondBox.ZIndex = 9
		monkCondBox.Parent = monkCard
		addCorner(monkCondBox, 7)
		addStroke(monkCondBox, THEME.BorderSoft, 1, 0)

		local mcPad = Instance.new("UIPadding")
		mcPad.PaddingTop = UDim.new(0, 6)
		mcPad.PaddingBottom = UDim.new(0, 6)
		mcPad.PaddingLeft = UDim.new(0, 8)
		mcPad.PaddingRight = UDim.new(0, 8)
		mcPad.Parent = monkCondBox

		local mcLay = Instance.new("UIListLayout")
		mcLay.Padding = UDim.new(0, 3)
		mcLay.SortOrder = Enum.SortOrder.LayoutOrder
		mcLay.Parent = monkCondBox

		local mcTitle = Instance.new("TextLabel")
		mcTitle.LayoutOrder = 1
		mcTitle.Size = UDim2.new(1, 0, 0, 15)
		mcTitle.BackgroundTransparency = 1
		mcTitle.Text = "เงื่อนไขการเรียนวิชาอาคม (Requirements)"
		mcTitle.TextColor3 = Color3.fromRGB(251, 191, 36)
		mcTitle.TextSize = 10
		mcTitle.TextXAlignment = Enum.TextXAlignment.Left
		mcTitle.ZIndex = 10
		applyFont(mcTitle, "Bold")
		mcTitle.Parent = monkCondBox

		local monkCondLbl = Instance.new("TextLabel")
		monkCondLbl.LayoutOrder = 2
		monkCondLbl.Size = UDim2.new(1, 0, 0, 0)
		monkCondLbl.AutomaticSize = Enum.AutomaticSize.Y
		monkCondLbl.BackgroundTransparency = 1
		monkCondLbl.Text = ""
		monkCondLbl.TextColor3 = THEME.TextSecondary
		monkCondLbl.TextSize = 10
		monkCondLbl.TextWrapped = true
		monkCondLbl.TextXAlignment = Enum.TextXAlignment.Left
		monkCondLbl.TextYAlignment = Enum.TextYAlignment.Top
		monkCondLbl.ZIndex = 10
		applyFont(monkCondLbl, "Medium")
		monkCondLbl.Parent = monkCondBox

		local function refreshMonkButtons()
			local ms = forestNpcSystem.getMonkState()
			monkReqLbl.Text = string.format("อาคม (Arkom): %s  •  SoulOrbs: %d", ms.arkomOwned and "มีแล้ว ✓" or "ยังไม่มี", ms.souls)
			monkReqLbl.TextColor3 = ms.arkomOwned and Color3.fromRGB(134, 239, 172) or Color3.fromRGB(245, 190, 120)

			local priceZ = forestNpcSystem.monkSkills.Z and forestNpcSystem.monkSkills.Z.price or 0
			local priceX = forestNpcSystem.monkSkills.X and forestNpcSystem.monkSkills.X.price or 0
			if ms.ownZ then
				learnZBtn.Text = "สกิล Z — อาคม (เรียนแล้ว ✓)"
				learnZBtn.BackgroundColor3 = Color3.fromRGB(22, 101, 52)
			else
				learnZBtn.Text = (priceZ > 0) and string.format("เรียนสกิล Z — อาคม (%d Soul)", priceZ) or "เรียนสกิล Z — อาคม (Arkom)"
				learnZBtn.BackgroundColor3 = THEME.AccentDark
			end
			if ms.ownX then
				learnXBtn.Text = "สกิล X — บาเรีย (เรียนแล้ว ✓)"
				learnXBtn.BackgroundColor3 = Color3.fromRGB(22, 101, 52)
			else
				learnXBtn.Text = (priceX > 0) and string.format("เรียนสกิล X — บาเรีย (%d Soul)", priceX) or "เรียนสกิล X — บาเรีย (Barrier)"
				learnXBtn.BackgroundColor3 = THEME.AccentDark
			end

			local zPriceTxt = ms.ownZ and "เรียนแล้ว ✓"
				or ((priceZ > 0) and string.format("ใช้ %d Soul (%s)", priceZ, (ms.souls >= priceZ) and "พอ ✓" or ("ขาดอีก " .. tostring(priceZ - ms.souls))) or "รอคุยพระเพื่อดูราคา Soul")
			local xPriceTxt = ms.ownX and "เรียนแล้ว ✓"
				or ((priceX > 0) and string.format("ใช้ %d Soul (%s)", priceX, (ms.souls >= priceX) and "พอ ✓" or ("ขาดอีก " .. tostring(priceX - ms.souls))) or "รอคุยพระเพื่อดูราคา Soul")
			local arkomLine = ms.arkomOwned
				and "✓ 1. ไอเทมอาคม (Arkom): มีแล้ว"
				or "✗ 1. ไอเทมอาคม (Arkom): ดรอปจาก ผีเปรต / กระหัง / กระสือ"
			local zLine = "• 2. สกิล Z (อาคม): " .. zPriceTxt
			local xLine = "• 3. สกิล X (บาเรีย): " .. xPriceTxt
			local autoLine = ms.allOwned
				and "✓ 4. เรียนครบทั้ง 2 วิชาแล้ว (Auto จะไม่เดินไปหาพระอีก)"
				or "• 4. Auto Learn: ตอนเช้า + พระเกิด + มีอาคม + Soul พอ (≤ 22m)"
			monkCondLbl.Text = arkomLine .. "\n" .. zLine .. "\n" .. xLine .. "\n" .. autoLine
		end
		refreshMonkButtons()
		forestNpcSystem.onMonkDataUpdated = refreshMonkButtons

		table.insert(connections, walkMerchantBtn.Activated:Connect(function()
			forestNpcSystem.toggleWalkToMerchant()
		end))
		table.insert(connections, walkMonkBtn.Activated:Connect(function()
			forestNpcSystem.toggleWalkToMonk()
		end))
		table.insert(connections, learnZBtn.Activated:Connect(function()
			forestNpcSystem.learnMonkSkillNow("Z")
		end))
		table.insert(connections, learnXBtn.Activated:Connect(function()
			forestNpcSystem.learnMonkSkillNow("X")
		end))

		table.insert(resetUICallbacks, function()
			autoMerchantSwitch.setValue(state.autoMerchantBuy)
			notifyMerchantSwitch.setValue(state.notifyMerchantSpawn)
			autoMonkSwitch.setValue(state.autoMonkLearn)
			notifyMonkSwitch.setValue(state.notifyMonkSpawn)
			refreshMerchantTargetRows()
			refreshMonkButtons()
		end)

		task.spawn(function()
			while isRunning do
				if merchantInfoLbl and merchantInfoLbl.Parent then
					local ch = localPlayer.Character
					local myRoot = ch and ch:FindFirstChild("HumanoidRootPart")
					local coins = tonumber(localPlayer:GetAttribute("GhoulCoins")) or 0
					local mNpc, mPos = forestNpcSystem.findWanderingMerchant()
					if forestNpcSystem.isBusy and forestNpcSystem.merchantStatus ~= "Idle" then
						merchantInfoLbl.Text = forestNpcSystem.merchantStatus
						merchantInfoLbl.TextColor3 = forestNpcSystem.merchantStatusColor or Color3.fromRGB(56, 189, 248)
					elseif mNpc and mPos then
						local d = myRoot and math.floor((mPos - myRoot.Position).Magnitude) or 0
						merchantInfoLbl.Text = string.format("พบพ่อค้า (%dm) • Coins: %d", d, coins)
						merchantInfoLbl.TextColor3 = Color3.fromRGB(56, 189, 248)
					else
						merchantInfoLbl.Text = string.format("พ่อค้ายังไม่เกิด • Coins: %d", coins)
						merchantInfoLbl.TextColor3 = Color3.fromRGB(148, 163, 184)
					end
					walkMerchantBtn.Text = (forestNpcSystem.manualMode == "merchant")
						and "ยกเลิกเดินไปพ่อค้า (Cancel)"
						or "เดินไปหาพ่อค้า & เปิดร้าน (Walk to Merchant)"

					local kNpc, kPos = forestNpcSystem.findWanderingMonk()
					if forestNpcSystem.isBusy and forestNpcSystem.monkStatus ~= "Idle" then
						monkInfoLbl.Text = forestNpcSystem.monkStatus
						monkInfoLbl.TextColor3 = forestNpcSystem.monkStatusColor or Color3.fromRGB(251, 191, 36)
					elseif kNpc and kPos then
						local d = myRoot and math.floor((kPos - myRoot.Position).Magnitude) or 0
						monkInfoLbl.Text = string.format("พบพระ (%dm)", d)
						monkInfoLbl.TextColor3 = Color3.fromRGB(251, 191, 36)
					else
						monkInfoLbl.Text = "พระยังไม่เกิดในป่า"
						monkInfoLbl.TextColor3 = Color3.fromRGB(148, 163, 184)
					end
					walkMonkBtn.Text = (forestNpcSystem.manualMode == "monk")
						and "ยกเลิกเดินไปหาพระ (Cancel)"
						or "เดินไปหาพระ (Walk to Monk)"

					refreshMerchantTargetRows()
					refreshMonkButtons()
				end
				task.wait(0.8)
			end
		end)
	end
	buildNpcTab()

	-- ==========================================
	-- TAB 5: LOBBY (Left: Auto Join + Shop | Right: Perk Gacha + Redeem Codes)
	-- ==========================================
	local function buildLobbyTab()
		-- Left 1: Auto Join Forest
		local joinCard = createSectionCard(lobbyLeft, "card_autojoin", "LOBBY", 1, true)
		local DIFFICULTIES = { "EASY", "NORMAL", "HARD", "NIGHTMARE" }
		local DIFF_COLORS = {
			EASY = Color3.fromRGB(34, 156, 132),
			NORMAL = Color3.fromRGB(30, 148, 86),
			HARD = Color3.fromRGB(198, 122, 34),
			NIGHTMARE = Color3.fromRGB(190, 52, 58),
		}

		local diffBar = Instance.new("Frame")
		diffBar.LayoutOrder = 1
		diffBar.Size = UDim2.new(1, 0, 0, 28)
		diffBar.BackgroundColor3 = THEME.InputBg
		diffBar.BorderSizePixel = 0
		diffBar.ZIndex = 9
		diffBar.Parent = joinCard
		addCorner(diffBar, 7)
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
		forestStatusLabel.LayoutOrder = 3
		forestStatusLabel.Size = UDim2.new(1, 0, 0, 16)
		forestStatusLabel.BackgroundTransparency = 1
		forestStatusLabel.TextSize = 10
		forestStatusLabel.TextColor3 = Color3.fromRGB(147, 197, 253)
		forestStatusLabel.TextXAlignment = Enum.TextXAlignment.Left
		forestStatusLabel.TextTruncate = Enum.TextTruncate.AtEnd
		forestStatusLabel.Text = (currentZone == "Lobby") and ("Ready (" .. state.selectedDifficulty .. ")") or "Auto Join: Lobby Only"
		forestStatusLabel.ZIndex = 10
		applyFont(forestStatusLabel, "Medium")
		forestStatusLabel.Parent = joinCard

		local function setForestStatus(msg, color)
			if not isRunning or not forestStatusLabel or not forestStatusLabel.Parent then return end
			forestStatusLabel.Text = msg
			forestStatusLabel.TextColor3 = color or Color3.fromRGB(147, 197, 253)
		end

		local function refreshDiffButtons()
			for _, d in ipairs(DIFFICULTIES) do
				local b = diffButtons[d]
				if b then
					local active = (state.selectedDifficulty == d)
					b.BackgroundColor3 = active and (DIFF_COLORS[d] or THEME.Blue) or THEME.InputBg
					b.TextColor3 = active and THEME.TextPrimary or THEME.TextSecondary
				end
			end
		end

		for i, d in ipairs(DIFFICULTIES) do
			local b = Instance.new("TextButton")
			b.LayoutOrder = i
			b.Size = UDim2.new(1 / #DIFFICULTIES, -3, 1, 0)
			b.BackgroundColor3 = THEME.InputBg
			b.BorderSizePixel = 0
			b.AutoButtonColor = false
			b.Text = d
			b.TextColor3 = THEME.TextSecondary
			b.TextSize = 10
			b.ZIndex = 10
			applyFont(b, "Bold")
			b.Parent = diffBar
			addCorner(b, 5)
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

		local partyRoomState = {
			inRoom = false,
			stateReceived = false,
			phase = "idle",
			mode = nil,
			isHost = true,
			lockedModes = {},
			lastNotice = "",
			lastNoticeAt = 0,
			enteredAt = 0,
		}
		do
			local qr = getQueueRemote()
			if qr and qr:IsA("RemoteEvent") then
				table.insert(connections, qr.OnClientEvent:Connect(function(action, payload)
					if not isRunning then return end
					if action == "Notice" then
						partyRoomState.lastNotice = tostring(payload or "")
						partyRoomState.lastNoticeAt = os.clock()
					elseif action == "State" then
						if type(payload) == "table" and payload.phase ~= "idle" then
							if not partyRoomState.inRoom then
								partyRoomState.enteredAt = os.clock()
							end
							partyRoomState.inRoom = true
							partyRoomState.stateReceived = true
							partyRoomState.phase = tostring(payload.phase or "waiting")
							if type(payload.mode) == "string" then
								partyRoomState.mode = payload.mode
							end
							if payload.isHost ~= nil then
								partyRoomState.isHost = (payload.isHost == true)
							end
							partyRoomState.lockedModes = (type(payload.lockedModes) == "table") and payload.lockedModes or {}
						else
							partyRoomState.inRoom = false
							partyRoomState.stateReceived = false
							partyRoomState.phase = "idle"
							partyRoomState.mode = nil
							partyRoomState.isHost = true
							partyRoomState.lockedModes = {}
						end
					end
				end))
			end
		end

		local function readPartyUiCurrentMode()
			local pg = playerGui or localPlayer:FindFirstChildOfClass("PlayerGui")
			local pUi = pg and pg:FindFirstChild("PartyUi")
			if not (pUi and pUi:IsA("ScreenGui") and pUi.Enabled) then
				return nil
			end
			local modeBtn = pUi:FindFirstChild("ModeCurrent", true)
			local rec = modeBtn and modeBtn:FindFirstChild("Rec")
			if rec and rec:IsA("TextLabel") then
				local lvNum = tonumber(tostring(rec.Text):match("LV%s*(%d+)%+"))
				if lvNum == 0 then return "EASY"
				elseif lvNum == 20 then return "NORMAL"
				elseif lvNum == 75 then return "HARD"
				elseif lvNum == 150 then return "NIGHTMARE"
				end
			end
			return nil
		end

		local function isInPartyRoom()
			if partyRoomState.inRoom == true then
				return true
			end
			if localPlayer:GetAttribute("InPartyRoom") == true then
				return true
			end
			local pg = playerGui or localPlayer:FindFirstChildOfClass("PlayerGui")
			local pUi = pg and pg:FindFirstChild("PartyUi")
			if pUi and pUi:IsA("ScreenGui") and pUi.Enabled then
				return true
			end
			return false
		end

		local function walkToPad(char, myHum, myRoot, destPos)
			lobbyShop.walkPathTo(
				destPos,
				5.5,
				35,
				function()
					return state.autoJoinForest and not isInPartyRoom()
				end,
				function(dist)
					setForestStatus(string.format("Walking to Forest (%dm)...", math.floor(dist)), Color3.fromRGB(245, 205, 110))
				end
			)
			if isInPartyRoom() then
				return true
			end
			-- ก้าวเข้ากลาง Pad_1 ช่วงสุดท้าย
			local fallbackStart = os.clock()
			while isRunning and state.autoJoinForest and myHum.Parent and myRoot.Parent do
				if isInPartyRoom() then break end
				local distToPad = (destPos - myRoot.Position).Magnitude
				setForestStatus(string.format("Entering Forest Pad (%dm)...", math.floor(distToPad)), Color3.fromRGB(245, 205, 110))
				setChaseDriveTarget(destPos, 0.35)
				if distToPad <= 4 and (os.clock() - fallbackStart) > 2.5 then break end
				if os.clock() - fallbackStart > 6 then break end
				task.wait(0.1)
			end
			stopAutoFarmMovement()
			return isInPartyRoom()
		end

		local isJoiningForest = false
		local function runAutoJoinForest()
			if isJoiningForest then return end
			isJoiningForest = true
			task.spawn(function()
				while isRunning and state.autoJoinForest and currentZone == "Lobby" do
					local queueRemote = getQueueRemote()
					local padPos = getForestPadTarget()
					if not queueRemote or not padPos then
						setForestStatus("Waiting for Lobby Pad_1...", Color3.fromRGB(245, 205, 110))
						task.wait(1.0)
						continue
					end

					if not isInPartyRoom() and (state.autoSellMeat or state.autoBuyAmmo or state.autoBuyBandage) then
						local waitShopStart = os.clock()
						while isRunning and state.autoJoinForest and not isInPartyRoom() and (lobbyShop.isBusy or lobbyShop.hasPendingWork()) and (os.clock() - waitShopStart) < 35 do
							setForestStatus("Shop first: Selling/Buying...", Color3.fromRGB(245, 205, 110))
							task.wait(0.25)
						end
						if not isRunning or not state.autoJoinForest then
							break
						end
					end

					local char = localPlayer.Character
					local myHum = char and char:FindFirstChildOfClass("Humanoid")
					local myRoot = char and char:FindFirstChild("HumanoidRootPart")
					if not myHum or myHum.Health <= 0 or not myRoot then
						setForestStatus("Waiting for character...", Color3.fromRGB(245, 190, 120))
						task.wait(0.8)
						continue
					end

					if not isInPartyRoom() then
						suspendShiftLockForFarm()
						local entered = walkToPad(char, myHum, myRoot, padPos)
						stopAutoFarmMovement()
						if not isRunning or not state.autoJoinForest then
							restoreShiftLockAfterFarm()
							break
						end
						if not entered then
							local ws = os.clock()
							while isRunning and state.autoJoinForest and not isInPartyRoom() and (os.clock() - ws) < 3.0 do
								task.wait(0.1)
							end
						end
						if not isInPartyRoom() then
							restoreShiftLockAfterFarm()
							setForestStatus("Could not reach Pad_1, retrying...", Color3.fromRGB(245, 140, 125))
							task.wait(1.5)
							continue
						end
					end

					stopAutoFarmMovement()
					if partyRoomState.phase == "sending" then
						setForestStatus("Teleporting to Forest...", THEME.Emerald)
						task.wait(1.5)
						continue
					end

					-- รอห้องปาร์ตี้โหลดสถานะ Host/Mode จากเซิร์ฟเวอร์ให้เรียบร้อยก่อนยิง SetMode & Play
					local waitStateStart = os.clock()
					while isRunning and state.autoJoinForest and isInPartyRoom() and not partyRoomState.stateReceived and (os.clock() - waitStateStart) < 1.5 do
						task.wait(0.08)
					end
					local sinceEnter = os.clock() - (partyRoomState.enteredAt or 0)
					if sinceEnter < 0.7 then
						task.wait(0.7 - sinceEnter)
					end
					if not isRunning or not state.autoJoinForest or not isInPartyRoom() then
						continue
					end

					if partyRoomState.stateReceived and partyRoomState.isHost == false then
						setForestStatus("Waiting for party host...", Color3.fromRGB(245, 205, 110))
						task.wait(1.0)
						continue
					end

					local chosenMode = state.selectedDifficulty
					if partyRoomState.lockedModes and partyRoomState.lockedModes[chosenMode] == true then
						setForestStatus("Mode " .. chosenMode .. " is locked (SOON)!", Color3.fromRGB(248, 113, 113))
						task.wait(2.0)
						continue
					end

					local currentMode = partyRoomState.mode or readPartyUiCurrentMode()
					setForestStatus("Setting mode: " .. chosenMode .. "...", Color3.fromRGB(147, 197, 253))

					local noticeBefore = partyRoomState.lastNoticeAt
					for attempt = 1, 5 do
						if not isRunning or not state.autoJoinForest or not isInPartyRoom() or partyRoomState.phase == "sending" then
							break
						end
						if state.selectedDifficulty ~= chosenMode then
							break
						end
						currentMode = partyRoomState.mode or readPartyUiCurrentMode()
						if currentMode == chosenMode then
							break
						end
						pcall(function() queueRemote:FireServer("SetMode", chosenMode) end)
						local tWait = os.clock() + 0.75
						while isRunning and state.autoJoinForest and isInPartyRoom() and state.selectedDifficulty == chosenMode and os.clock() < tWait do
							currentMode = partyRoomState.mode or readPartyUiCurrentMode()
							if currentMode == chosenMode or partyRoomState.phase == "sending" then
								break
							end
							if partyRoomState.lastNoticeAt > noticeBefore then
								break
							end
							task.wait(0.08)
						end
						if partyRoomState.lastNoticeAt > noticeBefore then
							break
						end
					end

					if not isRunning or not state.autoJoinForest or not isInPartyRoom() then
						continue
					end
					if state.selectedDifficulty ~= chosenMode then
						continue
					end
					if partyRoomState.phase == "sending" then
						setForestStatus("Teleporting to Forest...", THEME.Emerald)
						task.wait(1.5)
						continue
					end

					currentMode = partyRoomState.mode or readPartyUiCurrentMode()
					if currentMode ~= chosenMode then
						if partyRoomState.lastNoticeAt > noticeBefore and partyRoomState.lastNotice ~= "" then
							setForestStatus("SetMode failed: " .. partyRoomState.lastNotice, Color3.fromRGB(248, 113, 113))
							task.wait(2.0)
						else
							setForestStatus("Mode mismatch (" .. tostring(currentMode or "?") .. " != " .. chosenMode .. "), retrying...", Color3.fromRGB(245, 140, 125))
							task.wait(1.0)
						end
						continue
					end

					setForestStatus("Starting " .. chosenMode .. "...", THEME.Emerald)
					pcall(function() queueRemote:FireServer("Play") end)
					local tPlay = os.clock()
					while isRunning and state.autoJoinForest and isInPartyRoom() and partyRoomState.phase ~= "sending" and (os.clock() - tPlay) < 2.5 do
						task.wait(0.15)
					end
					if isRunning and state.autoJoinForest and isInPartyRoom() and partyRoomState.phase ~= "sending" then
						pcall(function() queueRemote:FireServer("Play") end)
						setForestStatus("Retrying Play (" .. chosenMode .. ")...", THEME.Emerald)
						task.wait(2.0)
					else
						setForestStatus("Entering Forest (" .. chosenMode .. ")...", THEME.Emerald)
						task.wait(2.5)
					end
				end

				isJoiningForest = false
				if not state.autoJoinForest then
					stopAutoFarmMovement()
					restoreShiftLockAfterFarm()
					setForestStatus("Stopped (" .. state.selectedDifficulty .. ")", THEME.TextSecondary)
				end
			end)
		end

		local joinSwitch = createSwitchRow(joinCard, "lbl_autojoin", "Walks to Pad_1, sets mode & clicks Play", state.autoJoinForest, 2, function(v)
			state.autoJoinForest = v
			configManager.save()
			refreshActivityIndicators()
			if v then
				runAutoJoinForest()
			else
				stopAutoFarmMovement()
				restoreShiftLockAfterFarm()
				setForestStatus("Stopped (" .. state.selectedDifficulty .. ")", THEME.TextSecondary)
			end
		end, true)
		soloGuard.onDisableAutoJoinUI = function()
			joinSwitch.setValue(false)
			setForestStatus("Stopped by Solo Guard", Color3.fromRGB(248, 113, 113))
			refreshActivityIndicators()
		end

		if state.autoJoinForest then
			if currentZone == "Lobby" then
				setForestStatus("Auto-starting (" .. state.selectedDifficulty .. ")...", Color3.fromRGB(245, 205, 110))
				task.delay(1.2, function()
					if isRunning and state.autoJoinForest and not isJoiningForest then
						runAutoJoinForest()
					end
				end)
			else
				setForestStatus("Saved ON (Auto-runs in Lobby)", Color3.fromRGB(147, 197, 253))
			end
		end

		local rejoinForestBtn = Instance.new("TextButton")
		rejoinForestBtn.LayoutOrder = 4
		rejoinForestBtn.Size = UDim2.new(1, 0, 0, 28)
		rejoinForestBtn.BackgroundColor3 = THEME.AccentDark
		rejoinForestBtn.BorderSizePixel = 0
		rejoinForestBtn.AutoButtonColor = false
		rejoinForestBtn.TextColor3 = THEME.TextPrimary
		rejoinForestBtn.TextSize = 11
		rejoinForestBtn.ZIndex = 10
		applyFont(rejoinForestBtn, "Bold")
		rejoinForestBtn.Parent = joinCard
		addCorner(rejoinForestBtn, 7)
		registerText(rejoinForestBtn, "lbl_rejoin_forest")
		registerAccent(rejoinForestBtn, "BackgroundColor3", "accentDark")

		table.insert(connections, rejoinForestBtn.Activated:Connect(function()
			antiAfkRejoin.rejoinToLobby("Manual", setForestStatus)
		end))

		table.insert(resetUICallbacks, function()
			refreshDiffButtons()
			joinSwitch.setValue(state.autoJoinForest)
			if not state.autoJoinForest then
				setForestStatus((currentZone == "Lobby") and ("Ready (" .. state.selectedDifficulty .. ")") or "Auto Join: Lobby Only", Color3.fromRGB(147, 197, 253))
			end
		end)

		-- Left 2: Shop Automation
		do
			local shopCard = createSectionCard(lobbyLeft, "card_shop", "Lobby Only", 2, true)
			local sellMeatSwitch = createSwitchRow(shopCard, "lbl_sellmeat", "Walks to Shop NPC & sells all meat", state.autoSellMeat, 1, function(v)
				state.autoSellMeat = v
				configManager.save()
			end, true)

			local ammoTypeBar = Instance.new("Frame")
			ammoTypeBar.LayoutOrder = 2
			ammoTypeBar.Size = UDim2.new(1, 0, 0, 26)
			ammoTypeBar.BackgroundColor3 = THEME.InputBg
			ammoTypeBar.BorderSizePixel = 0
			ammoTypeBar.ZIndex = 9
			ammoTypeBar.Parent = shopCard
			addCorner(ammoTypeBar, 7)
			addStroke(ammoTypeBar, THEME.BorderSoft, 1, 0)

			local atPad = Instance.new("UIPadding")
			atPad.PaddingTop = UDim.new(0, 3)
			atPad.PaddingBottom = UDim.new(0, 3)
			atPad.PaddingLeft = UDim.new(0, 3)
			atPad.PaddingRight = UDim.new(0, 3)
			atPad.Parent = ammoTypeBar

			local atLayout = Instance.new("UIListLayout")
			atLayout.FillDirection = Enum.FillDirection.Horizontal
			atLayout.Padding = UDim.new(0, 4)
			atLayout.SortOrder = Enum.SortOrder.LayoutOrder
			atLayout.Parent = ammoTypeBar

			local AMMO_OPTS = {
				{ key = "Rifle Ammo", text = "Rifle" },
				{ key = "Shotgun Shells", text = "Shotgun" },
				{ key = "Pistol Ammo", text = "Pistol" },
			}
			local ammoBtns = {}

			local function makeStepperRow(parent, order, titleText, initVal)
				local row = Instance.new("Frame")
				row.LayoutOrder = order
				row.Size = UDim2.new(1, 0, 0, 30)
				row.BackgroundColor3 = THEME.ControlBg
				row.BorderSizePixel = 0
				row.ZIndex = 9
				row.Parent = parent
				addCorner(row, 7)

				local lbl = Instance.new("TextLabel")
				lbl.Size = UDim2.new(1, -116, 1, 0)
				lbl.Position = UDim2.fromOffset(10, 0)
				lbl.BackgroundTransparency = 1
				lbl.Text = titleText
				lbl.TextColor3 = THEME.TextPrimary
				lbl.TextSize = 11
				lbl.TextXAlignment = Enum.TextXAlignment.Left
				lbl.ZIndex = 10
				applyFont(lbl, "SemiBold")
				lbl.Parent = row

				local mBtn = Instance.new("TextButton")
				mBtn.Size = UDim2.fromOffset(24, 22)
				mBtn.Position = UDim2.new(1, -114, 0.5, -11)
				mBtn.BackgroundColor3 = THEME.InputBg
				mBtn.BorderSizePixel = 0
				mBtn.Text = "-"
				mBtn.TextColor3 = THEME.TextPrimary
				mBtn.TextSize = 13
				mBtn.ZIndex = 10
				applyFont(mBtn, "Bold")
				mBtn.Parent = row
				addCorner(mBtn, 5)

				local vLbl = Instance.new("TextBox")
				vLbl.Size = UDim2.fromOffset(58, 22)
				vLbl.Position = UDim2.new(1, -88, 0.5, -11)
				vLbl.BackgroundColor3 = THEME.InputBg
				vLbl.BackgroundTransparency = 0.2
				vLbl.BorderSizePixel = 0
				vLbl.ClearTextOnFocus = false
				vLbl.Text = tostring(initVal)
				vLbl.TextColor3 = THEME.AccentBright
				vLbl.PlaceholderColor3 = THEME.TextMuted
				vLbl.TextSize = 11
				vLbl.TextXAlignment = Enum.TextXAlignment.Center
				vLbl.ZIndex = 10
				applyFont(vLbl, "Bold")
				vLbl.Parent = row
				addCorner(vLbl, 5)
				addStroke(vLbl, THEME.BorderSoft, 1, 0)
				registerAccent(vLbl, "TextColor3", "accentBright")

				local pBtn = Instance.new("TextButton")
				pBtn.Size = UDim2.fromOffset(24, 22)
				pBtn.Position = UDim2.new(1, -28, 0.5, -11)
				pBtn.BackgroundColor3 = THEME.InputBg
				pBtn.BorderSizePixel = 0
				pBtn.Text = "+"
				pBtn.TextColor3 = THEME.TextPrimary
				pBtn.TextSize = 13
				pBtn.ZIndex = 10
				applyFont(pBtn, "Bold")
				pBtn.Parent = row
				addCorner(pBtn, 5)

				return mBtn, vLbl, pBtn
			end

			local ammoMinus, ammoValLbl, ammoPlus = makeStepperRow(shopCard, 3, "Target Ammo", state.buyAmmoTarget)
			local buyAmmoSwitch = createSwitchRow(shopCard, "lbl_buyammo", "Refills selected ammo up to target", state.autoBuyAmmo, 4, function(v)
				state.autoBuyAmmo = v
				configManager.save()
			end, true)

			local bandMinus, bandValLbl, bandPlus = makeStepperRow(shopCard, 5, "Target Bandage (Max 10)", state.buyBandageTarget)
			local buyBandageSwitch = createSwitchRow(shopCard, "lbl_buybandage", "Buys bandages (75 Coins) before Forest", state.autoBuyBandage, 6, function(v)
				state.autoBuyBandage = v
				configManager.save()
			end, true)

			local shopStatusLbl = Instance.new("TextLabel")
			shopStatusLbl.LayoutOrder = 7
			shopStatusLbl.Size = UDim2.new(1, 0, 0, 16)
			shopStatusLbl.BackgroundTransparency = 1
			shopStatusLbl.TextSize = 10
			shopStatusLbl.TextColor3 = Color3.fromRGB(147, 197, 253)
			shopStatusLbl.TextXAlignment = Enum.TextXAlignment.Left
			shopStatusLbl.TextTruncate = Enum.TextTruncate.AtEnd
			shopStatusLbl.Text = lobbyShop.getSummaryText()
			shopStatusLbl.ZIndex = 10
			applyFont(shopStatusLbl, "Medium")
			shopStatusLbl.Parent = shopCard

			lobbyShop.setStatusUI = function(msg, col)
				if isRunning and shopStatusLbl and shopStatusLbl.Parent then
					shopStatusLbl.Text = msg
					shopStatusLbl.TextColor3 = col or Color3.fromRGB(147, 197, 253)
				end
			end

			local function refreshShopUI()
				for _, opt in ipairs(AMMO_OPTS) do
					local b = ammoBtns[opt.key]
					if b then
						local active = (state.buyAmmoType == opt.key)
						b.BackgroundColor3 = active and THEME.AccentDark or THEME.InputBg
						b.TextColor3 = active and THEME.TextPrimary or THEME.TextSecondary
					end
				end
				if not ammoValLbl:IsFocused() then
					ammoValLbl.Text = tostring(state.buyAmmoTarget)
				end
				if not bandValLbl:IsFocused() then
					bandValLbl.Text = tostring(state.buyBandageTarget)
				end
				if not lobbyShop.isBusy then
					lobbyShop.setStatusUI(lobbyShop.getSummaryText(), Color3.fromRGB(147, 197, 253))
				end
			end

			for i, opt in ipairs(AMMO_OPTS) do
				local b = Instance.new("TextButton")
				b.LayoutOrder = i
				b.Size = UDim2.new(1 / 3, -3, 1, 0)
				b.BackgroundColor3 = THEME.InputBg
				b.BorderSizePixel = 0
				b.AutoButtonColor = false
				b.Text = opt.text
				b.TextColor3 = THEME.TextSecondary
				b.TextSize = 10
				b.ZIndex = 10
				applyFont(b, "Bold")
				b.Parent = ammoTypeBar
				addCorner(b, 5)
				ammoBtns[opt.key] = b
				table.insert(connections, b.Activated:Connect(function()
					state.buyAmmoType = opt.key
					refreshShopUI()
					configManager.save()
				end))
			end

			table.insert(connections, ammoMinus.Activated:Connect(function()
				state.buyAmmoTarget = math.max(100, (tonumber(state.buyAmmoTarget) or 500) - 100)
				refreshShopUI(); configManager.save()
			end))
			table.insert(connections, ammoPlus.Activated:Connect(function()
				state.buyAmmoTarget = math.min(999999, (tonumber(state.buyAmmoTarget) or 500) + 100)
				refreshShopUI(); configManager.save()
			end))
			table.insert(connections, ammoValLbl.FocusLost:Connect(function()
				local raw = tostring(ammoValLbl.Text or ""):gsub("%D", "")
				local parsed = tonumber(raw)
				if parsed then
					state.buyAmmoTarget = math.clamp(math.floor(parsed), 1, 999999)
					configManager.save()
				end
				refreshShopUI()
			end))
			table.insert(connections, bandMinus.Activated:Connect(function()
				state.buyBandageTarget = math.max(1, (tonumber(state.buyBandageTarget) or 10) - 1)
				refreshShopUI(); configManager.save()
			end))
			table.insert(connections, bandPlus.Activated:Connect(function()
				state.buyBandageTarget = math.min(10, (tonumber(state.buyBandageTarget) or 10) + 1)
				refreshShopUI(); configManager.save()
			end))
			table.insert(connections, bandValLbl.FocusLost:Connect(function()
				local raw = tostring(bandValLbl.Text or ""):gsub("%D", "")
				local parsed = tonumber(raw)
				if parsed then
					state.buyBandageTarget = math.clamp(math.floor(parsed), 1, 10)
					configManager.save()
				end
				refreshShopUI()
			end))

			table.insert(connections, localPlayer:GetAttributeChangedSignal("GhoulCoins"):Connect(refreshShopUI))
			table.insert(connections, localPlayer:GetAttributeChangedSignal("Bandage_Count"):Connect(refreshShopUI))
			table.insert(connections, localPlayer:GetAttributeChangedSignal("Ammo_Rifle"):Connect(refreshShopUI))
			table.insert(connections, localPlayer:GetAttributeChangedSignal("Ammo_Shells"):Connect(refreshShopUI))
			table.insert(connections, localPlayer:GetAttributeChangedSignal("Ammo_Pistol"):Connect(refreshShopUI))
			refreshShopUI()
			table.insert(resetUICallbacks, function()
				sellMeatSwitch.setValue(state.autoSellMeat)
				buyAmmoSwitch.setValue(state.autoBuyAmmo)
				buyBandageSwitch.setValue(state.autoBuyBandage)
				refreshShopUI()
			end)
			table.insert(themeRefreshCallbacks, refreshShopUI)
		end

		-- Right 1: Perk Gacha
		local perkCard = createSectionCard(lobbyRight, "card_perk", "Gacha", 1, true)
		local perkSwitch = createSwitchRow(perkCard, "lbl_rollperk", string.format("Soul: %d • %d/roll", getSoulOrbs(), getSingleRollCost()), state.autoRollPerk, 1, function(v)
			state.autoRollPerk = v
			configManager.save()
			refreshActivityIndicators()
			if not v and setPerkStatus then
				setPerkStatus("Stopped | Soul: " .. tostring(getSoulOrbs()), THEME.TextSecondary)
			end
		end, true)
		setAutoRollToggleState = perkSwitch.setValue

		local perkStatusLabel = Instance.new("TextLabel")
		perkStatusLabel.LayoutOrder = 2
		perkStatusLabel.Size = UDim2.new(1, 0, 0, 16)
		perkStatusLabel.BackgroundTransparency = 1
		perkStatusLabel.TextSize = 10
		perkStatusLabel.TextColor3 = Color3.fromRGB(147, 197, 253)
		perkStatusLabel.TextXAlignment = Enum.TextXAlignment.Left
		perkStatusLabel.TextTruncate = Enum.TextTruncate.AtEnd
		perkStatusLabel.Text = string.format("Soul: %d (%d/roll) | Ready", getSoulOrbs(), getSingleRollCost())
		perkStatusLabel.ZIndex = 10
		applyFont(perkStatusLabel, "Medium")
		perkStatusLabel.Parent = perkCard

		setPerkStatus = function(msg, color)
			if not isRunning or not perkStatusLabel or not perkStatusLabel.Parent then return end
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

		do
			local rarityBar = Instance.new("Frame")
			rarityBar.LayoutOrder = 3
			rarityBar.Size = UDim2.new(1, 0, 0, 26)
			rarityBar.BackgroundColor3 = THEME.InputBg
			rarityBar.BorderSizePixel = 0
			rarityBar.ZIndex = 9
			rarityBar.Parent = perkCard
			addCorner(rarityBar, 7)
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
				{ key = "Legendary", text = "Leg+" },
				{ key = "Mythical", text = "Mythic" },
			}
			local rarityButtons = {}
			local function refreshRarityButtons()
				for i, opt in ipairs(RARITY_OPTIONS) do
					local b = rarityButtons[i]
					if b then
						local active = (state.perkStopRarity == opt.key)
						local col = opt.key and perkTools.rarityColors[opt.key] or THEME.TextSecondary
						b.BackgroundColor3 = active and (opt.key and col or THEME.ControlBg) or THEME.InputBg
						b.TextColor3 = active and (opt.key and Color3.fromRGB(12, 14, 20) or THEME.TextPrimary) or col
					end
				end
			end
			for i, opt in ipairs(RARITY_OPTIONS) do
				local b = Instance.new("TextButton")
				b.LayoutOrder = i
				b.Size = UDim2.new(1 / #RARITY_OPTIONS, -3, 1, 0)
				b.BackgroundColor3 = THEME.InputBg
				b.BorderSizePixel = 0
				b.AutoButtonColor = false
				b.Text = opt.text
				b.TextColor3 = THEME.TextSecondary
				b.TextSize = 10
				b.ZIndex = 10
				applyFont(b, "Bold")
				b.Parent = rarityBar
				addCorner(b, 5)
				rarityButtons[i] = b
				table.insert(connections, b.Activated:Connect(function()
					state.perkStopRarity = opt.key
					refreshRarityButtons()
					configManager.save()
				end))
			end
			refreshRarityButtons()

			local perkDrawerOpen = false
			local perkPickPill
			local perkDrawer = Instance.new("Frame")
			perkDrawer.LayoutOrder = 5
			perkDrawer.Size = UDim2.new(1, 0, 0, 170)
			perkDrawer.BackgroundColor3 = THEME.InputBg
			perkDrawer.BorderSizePixel = 0
			perkDrawer.Visible = false
			perkDrawer.ZIndex = 9
			perkDrawer.Parent = perkCard
			addCorner(perkDrawer, 8)
			addStroke(perkDrawer, THEME.BorderSoft, 1, 0)

			local pdClear = Instance.new("TextButton")
			pdClear.Size = UDim2.fromOffset(64, 22)
			pdClear.Position = UDim2.new(1, -70, 0, 6)
			pdClear.BackgroundColor3 = THEME.ControlBg
			pdClear.BorderSizePixel = 0
			pdClear.Text = "Clear All"
			pdClear.TextColor3 = THEME.TextSecondary
			pdClear.TextSize = 10
			pdClear.ZIndex = 11
			applyFont(pdClear, "SemiBold")
			pdClear.Parent = perkDrawer
			addCorner(pdClear, 5)

			local pdScroll = Instance.new("ScrollingFrame")
			pdScroll.Size = UDim2.new(1, -12, 1, -38)
			pdScroll.Position = UDim2.fromOffset(6, 32)
			pdScroll.BackgroundTransparency = 1
			pdScroll.BorderSizePixel = 0
			pdScroll.ScrollBarThickness = 3
			pdScroll.ScrollBarImageColor3 = Color3.fromRGB(70, 82, 108)
			pdScroll.CanvasSize = UDim2.fromOffset(0, 0)
			pdScroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
			pdScroll.ZIndex = 10
			pdScroll.Parent = perkDrawer

			local pdGrid = Instance.new("UIGridLayout")
			pdGrid.CellPadding = UDim2.fromOffset(4, 4)
			pdGrid.CellSize = UDim2.new(0.5, -4, 0, 26)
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
				chip.LayoutOrder = i
				chip.BackgroundColor3 = THEME.ControlBg
				chip.BorderSizePixel = 0
				chip.AutoButtonColor = false
				chip.Text = entry.name
				chip.TextSize = 10
				chip.TextTruncate = Enum.TextTruncate.AtEnd
				chip.TextColor3 = perkTools.rarityColors[entry.rarity] or THEME.TextSecondary
				chip.ZIndex = 11
				applyFont(chip, "SemiBold")
				chip.Parent = pdScroll
				addCorner(chip, 5)
				perkChips[entry.id] = chip
				table.insert(connections, chip.Activated:Connect(function()
					state.perkTargets[entry.id] = not state.perkTargets[entry.id] or nil
					refreshPerkPickUI()
					configManager.save()
				end))
			end

			table.insert(connections, pdClear.Activated:Connect(function()
				table.clear(state.perkTargets)
				refreshPerkPickUI()
				configManager.save()
			end))

			local _, pickPill = createActionRow(perkCard, "lbl_targetperks", "None ▾", Color3.fromRGB(76, 56, 126), 4, function()
				perkDrawerOpen = not perkDrawerOpen
				perkDrawer.Visible = perkDrawerOpen
				refreshPerkPickUI()
			end, true)
			perkPickPill = pickPill
			refreshPerkPickUI()
			if #perkTools.list == 0 then pickPill.Text = "Not available" end

			table.insert(resetUICallbacks, function()
				perkSwitch.setValue(state.autoRollPerk)
				refreshRarityButtons()
				refreshPerkPickUI()
			end)
		end

		-- Right 2: Redeem Codes
		local codeCard = createSectionCard(lobbyRight, "card_codes", "Rewards", 2, true)
		local redeemAllBtn = Instance.new("TextButton")
		redeemAllBtn.LayoutOrder = 1
		redeemAllBtn.Size = UDim2.new(1, 0, 0, 30)
		redeemAllBtn.BackgroundColor3 = THEME.Amber
		redeemAllBtn.BorderSizePixel = 0
		redeemAllBtn.TextColor3 = THEME.TextPrimary
		redeemAllBtn.TextSize = 11
		redeemAllBtn.ZIndex = 10
		applyFont(redeemAllBtn, "Bold")
		redeemAllBtn.Parent = codeCard
		addCorner(redeemAllBtn, 7)
		registerText(redeemAllBtn, "lbl_redeem_all")

		local codeInputRow = Instance.new("Frame")
		codeInputRow.LayoutOrder = 2
		codeInputRow.Size = UDim2.new(1, 0, 0, 30)
		codeInputRow.BackgroundTransparency = 1
		codeInputRow.ZIndex = 9
		codeInputRow.Parent = codeCard

		local codeBox = Instance.new("TextBox")
		codeBox.Size = UDim2.new(1, -74, 1, 0)
		codeBox.BackgroundColor3 = THEME.InputBg
		codeBox.BorderSizePixel = 0
		codeBox.ClearTextOnFocus = false
		codeBox.TextSize = 11
		codeBox.TextColor3 = THEME.TextPrimary
		codeBox.PlaceholderColor3 = THEME.TextMuted
		codeBox.PlaceholderText = "Enter code..."
		codeBox.Text = ""
		codeBox.TextXAlignment = Enum.TextXAlignment.Left
		codeBox.ZIndex = 10
		applyFont(codeBox, "Regular")
		codeBox.Parent = codeInputRow
		addCorner(codeBox, 7)
		addStroke(codeBox, THEME.BorderSoft, 1, 0)

		local cbPad = Instance.new("UIPadding")
		cbPad.PaddingLeft = UDim.new(0, 8)
		cbPad.Parent = codeBox

		local redeemOneBtn = Instance.new("TextButton")
		redeemOneBtn.Size = UDim2.fromOffset(68, 30)
		redeemOneBtn.Position = UDim2.new(1, -68, 0, 0)
		redeemOneBtn.BackgroundColor3 = THEME.AccentDark
		redeemOneBtn.BorderSizePixel = 0
		redeemOneBtn.TextColor3 = THEME.TextPrimary
		redeemOneBtn.TextSize = 11
		redeemOneBtn.ZIndex = 10
		applyFont(redeemOneBtn, "Bold")
		redeemOneBtn.Parent = codeInputRow
		addCorner(redeemOneBtn, 7)
		registerText(redeemOneBtn, "lbl_redeem_one")
		registerAccent(redeemOneBtn, "BackgroundColor3", "accentDark")

		local codeStatusLabel = Instance.new("TextLabel")
		codeStatusLabel.LayoutOrder = 3
		codeStatusLabel.Size = UDim2.new(1, 0, 0, 16)
		codeStatusLabel.BackgroundTransparency = 1
		codeStatusLabel.TextSize = 10
		codeStatusLabel.TextColor3 = THEME.TextSecondary
		codeStatusLabel.TextXAlignment = Enum.TextXAlignment.Left
		codeStatusLabel.TextTruncate = Enum.TextTruncate.AtEnd
		codeStatusLabel.Text = "Checking codes..."
		codeStatusLabel.ZIndex = 10
		applyFont(codeStatusLabel, "Medium")
		codeStatusLabel.Parent = codeCard

		local function setCodeStatus(msg, color)
			if not isRunning or not codeStatusLabel or not codeStatusLabel.Parent then return end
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
			if code == "" then setCodeStatus("Enter a code first", Color3.fromRGB(245, 195, 95)); return end
			local redeemRemote = getCodesRemotes()
			if not redeemRemote then setCodeStatus("Codes: Lobby Only", Color3.fromRGB(245, 130, 125)); return end
			isRedeeming = true
			setCodeStatus("Redeeming " .. code .. "...", Color3.fromRGB(245, 205, 110))
			local ok, res = pcall(function() return redeemRemote:InvokeServer(code) end)
			isRedeeming = false
			if ok and type(res) == "table" then
				if res.ok then codeBox.Text = ""; setCodeStatus("OK: " .. code .. " redeemed!", THEME.Emerald)
				elseif res.needGroup then setCodeStatus("Join group first!", Color3.fromRGB(245, 130, 125))
				else setCodeStatus(tostring(res.reason or "Invalid / Claimed"), Color3.fromRGB(245, 130, 125)) end
			else
				setCodeStatus("Redeem failed", Color3.fromRGB(245, 130, 125))
			end
		end
		local function redeemAllCodes()
			if isRedeeming then return end
			local redeemRemote, boardRemote = getCodesRemotes()
			if not redeemRemote or not boardRemote then setCodeStatus("Codes: Lobby Only", Color3.fromRGB(245, 130, 125)); return end
			isRedeeming = true
			setCodeStatus("Fetching code board...", Color3.fromRGB(245, 205, 110))
			local okBoard, board = pcall(function() return boardRemote:InvokeServer() end)
			if not okBoard or type(board) ~= "table" or not board.ok or type(board.rows) ~= "table" then
				isRedeeming = false
				setCodeStatus("Failed to load code board", Color3.fromRGB(245, 130, 125))
				return
			end
			local toRedeem = {}
			for _, row in ipairs(board.rows) do
				if type(row) == "table" and row.code and not row.claimed then table.insert(toRedeem, tostring(row.code)) end
			end
			if #toRedeem == 0 then
				isRedeeming = false
				setCodeStatus("All board codes already claimed!", THEME.Emerald)
				return
			end
			local successCount, needGroupHit, lastReason = 0, false, nil
			for i, code in ipairs(toRedeem) do
				if not isRunning then break end
				setCodeStatus(string.format("Trying (%d/%d): %s", i, #toRedeem, code), Color3.fromRGB(245, 205, 110))
				local okCall, res = pcall(function() return redeemRemote:InvokeServer(code) end)
				if okCall and type(res) == "table" then
					if res.ok then successCount += 1
					elseif res.needGroup then needGroupHit = true; break
					else lastReason = res.reason end
				end
				if i < #toRedeem then task.wait(0.35) end
			end
			isRedeeming = false
			if needGroupHit then setCodeStatus("Join the game group first!", Color3.fromRGB(245, 130, 125))
			elseif successCount > 0 then setCodeStatus(string.format("Redeemed %d/%d codes!", successCount, #toRedeem), THEME.Emerald)
			else setCodeStatus(tostring(lastReason or "No codes redeemed"), Color3.fromRGB(245, 165, 120)) end
		end

		table.insert(connections, redeemAllBtn.Activated:Connect(function() task.spawn(redeemAllCodes) end))
		table.insert(connections, redeemOneBtn.Activated:Connect(function() task.spawn(redeemSingleCode, codeBox.Text) end))
		table.insert(connections, codeBox.FocusLost:Connect(function(enter) if enter then task.spawn(redeemSingleCode, codeBox.Text) end end))
		task.spawn(function()
			local _, boardRemote = getCodesRemotes()
			if not boardRemote then setCodeStatus("Codes: Lobby Only", THEME.TextMuted); return end
			local ok, board = pcall(function() return boardRemote:InvokeServer() end)
			if ok and type(board) == "table" and board.ok and type(board.rows) == "table" then
				local unclaimed = 0
				for _, row in ipairs(board.rows) do
					if type(row) == "table" and not row.claimed then unclaimed += 1 end
				end
				setCodeStatus(unclaimed > 0 and string.format("Found %d unclaimed codes", unclaimed) or "All codes already claimed", unclaimed > 0 and Color3.fromRGB(147, 197, 253) or THEME.Emerald)
			else
				setCodeStatus("Ready to redeem", THEME.TextSecondary)
			end
		end)
	end
	buildLobbyTab()

	-- ==========================================
	-- TAB 6: WORLD (Left: World Status & Forecast | Right: Auto Extract)
	-- ==========================================
	local function buildWorldTab()
		local statusCard = createSectionCard(worldLeft, "card_worldstatus", "Live", 1, true)
		local dayHeader = Instance.new("TextLabel")
		dayHeader.LayoutOrder = 1
		dayHeader.Size = UDim2.new(1, 0, 0, 18)
		dayHeader.BackgroundTransparency = 1
		dayHeader.Text = "Day 1 • Day (00:00 to Dusk)"
		dayHeader.TextColor3 = THEME.TextPrimary
		dayHeader.TextSize = 12
		dayHeader.TextXAlignment = Enum.TextXAlignment.Left
		dayHeader.ZIndex = 10
		applyFont(dayHeader, "Bold")
		dayHeader.Parent = statusCard

		local variantRow = Instance.new("TextLabel")
		variantRow.LayoutOrder = 2
		variantRow.Size = UDim2.new(1, 0, 0, 16)
		variantRow.BackgroundTransparency = 1
		variantRow.Text = "Day: Clear • Night: Normal"
		variantRow.TextColor3 = Color3.fromRGB(245, 205, 105)
		variantRow.TextSize = 11
		variantRow.TextXAlignment = Enum.TextXAlignment.Left
		variantRow.ZIndex = 10
		applyFont(variantRow, "SemiBold")
		variantRow.Parent = statusCard

		local bossRow = Instance.new("TextLabel")
		bossRow.LayoutOrder = 3
		bossRow.Size = UDim2.new(1, 0, 0, 16)
		bossRow.BackgroundTransparency = 1
		bossRow.Text = "Tonight: None • Next Boss: Day 5"
		bossRow.TextColor3 = Color3.fromRGB(255, 185, 95)
		bossRow.TextSize = 11
		bossRow.TextXAlignment = Enum.TextXAlignment.Left
		bossRow.ZIndex = 10
		applyFont(bossRow, "SemiBold")
		bossRow.Parent = statusCard

		local forecastBox = Instance.new("Frame")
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
		fPad.PaddingTop = UDim.new(0, 7)
		fPad.PaddingBottom = UDim.new(0, 7)
		fPad.PaddingLeft = UDim.new(0, 9)
		fPad.PaddingRight = UDim.new(0, 9)
		fPad.Parent = forecastBox

		local fLayout = Instance.new("UIListLayout")
		fLayout.Padding = UDim.new(0, 4)
		fLayout.SortOrder = Enum.SortOrder.LayoutOrder
		fLayout.Parent = forecastBox

		local forecastLabels = {}
		for i = 1, 5 do
			local fl = Instance.new("TextLabel")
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

		-- Right: Auto Extract (Normal)
		local extractCard = createSectionCard(worldRight, "card_extract", "100% Loot", 1, true)
		local exitDaySwitch = createSwitchRow(extractCard, "lbl_exit_day", "Auto-votes Extract at target day", state.autoExitByDay, 1, function(v)
			state.autoExitByDay = v
			configManager.save()
		end, true)

		local stepperRow = Instance.new("Frame")
		stepperRow.LayoutOrder = 2
		stepperRow.Size = UDim2.new(1, 0, 0, 30)
		stepperRow.BackgroundColor3 = THEME.InputBg
		stepperRow.BorderSizePixel = 0
		stepperRow.ZIndex = 9
		stepperRow.Parent = extractCard
		addCorner(stepperRow, 7)
		addStroke(stepperRow, THEME.BorderSoft, 1, 0)

		local stepTitle = Instance.new("TextLabel")
		stepTitle.Size = UDim2.new(1, -120, 1, 0)
		stepTitle.Position = UDim2.fromOffset(10, 0)
		stepTitle.BackgroundTransparency = 1
		stepTitle.Text = "Target Extract Day"
		stepTitle.TextColor3 = THEME.TextSecondary
		stepTitle.TextSize = 11
		stepTitle.TextXAlignment = Enum.TextXAlignment.Left
		stepTitle.ZIndex = 10
		applyFont(stepTitle, "SemiBold")
		stepTitle.Parent = stepperRow

		local minusBtn = Instance.new("TextButton")
		minusBtn.Size = UDim2.fromOffset(26, 22)
		minusBtn.Position = UDim2.new(1, -110, 0.5, -11)
		minusBtn.BackgroundColor3 = THEME.ControlBg
		minusBtn.BorderSizePixel = 0
		minusBtn.Text = "–"
		minusBtn.TextColor3 = THEME.TextPrimary
		minusBtn.TextSize = 13
		minusBtn.ZIndex = 10
		applyFont(minusBtn, "Bold")
		minusBtn.Parent = stepperRow
		addCorner(minusBtn, 5)

		local dayValLabel = Instance.new("TextLabel")
		dayValLabel.Size = UDim2.fromOffset(50, 22)
		dayValLabel.Position = UDim2.new(1, -80, 0.5, -11)
		dayValLabel.BackgroundTransparency = 1
		dayValLabel.Text = "Day " .. tostring(state.autoExitTargetDay)
		dayValLabel.TextColor3 = THEME.AccentBright
		dayValLabel.TextSize = 11
		dayValLabel.ZIndex = 10
		applyFont(dayValLabel, "Bold")
		dayValLabel.Parent = stepperRow
		registerAccent(dayValLabel, "TextColor3", "accentBright")

		local plusBtn = Instance.new("TextButton")
		plusBtn.Size = UDim2.fromOffset(26, 22)
		plusBtn.Position = UDim2.new(1, -28, 0.5, -11)
		plusBtn.BackgroundColor3 = THEME.ControlBg
		plusBtn.BorderSizePixel = 0
		plusBtn.Text = "+"
		plusBtn.TextColor3 = THEME.TextPrimary
		plusBtn.TextSize = 13
		plusBtn.ZIndex = 10
		applyFont(plusBtn, "Bold")
		plusBtn.Parent = stepperRow
		addCorner(plusBtn, 5)

		local function refreshTargetDayLabel()
			dayValLabel.Text = "Day " .. tostring(math.max(1, math.floor(tonumber(state.autoExitTargetDay) or 5)))
		end
		table.insert(connections, minusBtn.Activated:Connect(function()
			state.autoExitTargetDay = math.max(1, (tonumber(state.autoExitTargetDay) or 5) - 1)
			refreshTargetDayLabel(); configManager.save()
		end))
		table.insert(connections, plusBtn.Activated:Connect(function()
			state.autoExitTargetDay = math.min(999, (tonumber(state.autoExitTargetDay) or 5) + 1)
			refreshTargetDayLabel(); configManager.save()
		end))

		local exitBossSwitch = createSwitchRow(extractCard, "lbl_exit_boss", "Triggers ONLY on Preta & Suea Saming", state.autoExitOnBoss, 3, function(v)
			state.autoExitOnBoss = v; configManager.save()
		end, true)
		local exitFlySwitch = createSwitchRow(extractCard, "lbl_exit_fly", "Triggers on Kahuk / Krasue / FlapAnchor", state.autoExitOnFlyingGhost, 4, function(v)
			state.autoExitOnFlyingGhost = v; configManager.save()
		end, true)
		local exitPreBossSwitch = createSwitchRow(extractCard, "lbl_exit_preboss", "Extracts ~45s before Boss Dusk", state.autoExitPreBoss, 5, function(v)
			state.autoExitPreBoss = v; configManager.save()
		end, true)
		local exitBloodSwitch = createSwitchRow(extractCard, "lbl_exit_blood", "Extracts on BloodMoon night", state.autoExitOnBloodMoon, 6, function(v)
			state.autoExitOnBloodMoon = v; configManager.save()
		end, true)
		local exitSecondLifeSwitch = createSwitchRow(extractCard, "lbl_exit_second", "Votes Extract immediately on Second Life", state.autoExitOnSecondLife, 7, function(v)
			state.autoExitOnSecondLife = v; configManager.save()
		end, true)
		local exitAmmoSwitch = createSwitchRow(extractCard, "lbl_exit_ammo", "Votes Extract when selected ammo runs out", state.autoExitOnOutOfAmmo, 8, function(v)
			state.autoExitOnOutOfAmmo = v; configManager.save()
		end, true)

		local exitAmmoBar = Instance.new("Frame")
		exitAmmoBar.LayoutOrder = 9
		exitAmmoBar.Size = UDim2.new(1, 0, 0, 26)
		exitAmmoBar.BackgroundColor3 = THEME.InputBg
		exitAmmoBar.BorderSizePixel = 0
		exitAmmoBar.ZIndex = 9
		exitAmmoBar.Parent = extractCard
		addCorner(exitAmmoBar, 7)
		addStroke(exitAmmoBar, THEME.BorderSoft, 1, 0)

		local exitAmmoPad = Instance.new("UIPadding")
		exitAmmoPad.PaddingTop = UDim.new(0, 3)
		exitAmmoPad.PaddingBottom = UDim.new(0, 3)
		exitAmmoPad.PaddingLeft = UDim.new(0, 3)
		exitAmmoPad.PaddingRight = UDim.new(0, 3)
		exitAmmoPad.Parent = exitAmmoBar

		local exitAmmoLay = Instance.new("UIListLayout")
		exitAmmoLay.FillDirection = Enum.FillDirection.Horizontal
		exitAmmoLay.Padding = UDim.new(0, 4)
		exitAmmoLay.SortOrder = Enum.SortOrder.LayoutOrder
		exitAmmoLay.Parent = exitAmmoBar

		local EXIT_AMMO_OPTS = {
			{ key = "Rifle Ammo", text = "Rifle" },
			{ key = "Shotgun Shells", text = "Shotgun" },
			{ key = "Pistol Ammo", text = "Pistol" },
		}
		local exitAmmoBtns = {}
		local function refreshExitAmmoBtns()
			for _, opt in ipairs(EXIT_AMMO_OPTS) do
				local b = exitAmmoBtns[opt.key]
				if b then
					local active = (state.autoExitAmmoType == opt.key)
					b.BackgroundColor3 = active and THEME.AccentDark or THEME.InputBg
					b.TextColor3 = active and THEME.TextPrimary or THEME.TextSecondary
				end
			end
		end
		for i, opt in ipairs(EXIT_AMMO_OPTS) do
			local b = Instance.new("TextButton")
			b.LayoutOrder = i
			b.Size = UDim2.new(1 / 3, -3, 1, 0)
			b.BackgroundColor3 = THEME.InputBg
			b.BorderSizePixel = 0
			b.AutoButtonColor = false
			b.Text = opt.text
			b.TextColor3 = THEME.TextSecondary
			b.TextSize = 10
			b.ZIndex = 10
			applyFont(b, "Bold")
			b.Parent = exitAmmoBar
			addCorner(b, 5)
			exitAmmoBtns[opt.key] = b
			table.insert(connections, b.Activated:Connect(function()
				state.autoExitAmmoType = opt.key
				refreshExitAmmoBtns()
				configManager.save()
			end))
		end
		refreshExitAmmoBtns()
		table.insert(themeRefreshCallbacks, refreshExitAmmoBtns)

		local extractStatusLabel = Instance.new("TextLabel")
		extractStatusLabel.LayoutOrder = 10
		extractStatusLabel.Size = UDim2.new(1, 0, 0, 16)
		extractStatusLabel.BackgroundTransparency = 1
		extractStatusLabel.Text = (currentZone == "Pran") and "Status: Ready" or "Status: Forest Only"
		extractStatusLabel.TextColor3 = Color3.fromRGB(147, 197, 253)
		extractStatusLabel.TextSize = 10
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
			exitSecondLifeSwitch.setValue(state.autoExitOnSecondLife)
			exitAmmoSwitch.setValue(state.autoExitOnOutOfAmmo)
			refreshExitAmmoBtns()
		end)

		local function getVariantColor(variantName)
			if variantName == "BloodMoon" then return Color3.fromRGB(248, 113, 113)
			elseif variantName == "SafeNight" then return Color3.fromRGB(94, 224, 140)
			elseif variantName == "ThickFog" then return Color3.fromRGB(168, 178, 196)
			elseif variantName == "GoldenMist" or variantName == "Clear" then return Color3.fromRGB(251, 191, 36) end
			return THEME.TextSecondary
		end

		task.spawn(function()
			while isRunning do
				local okWorld, errWorld = xpcall(function()
				if dayHeader and dayHeader.Parent then
					local snap = worldSystem.getSnapshot()
					if snap.inForest then
						local phaseStr = snap.isDay and "Day" or "Night"
						local nextPhase = snap.isDay and "Dusk" or "Dawn"
						dayHeader.Text = string.format("Day %d • %s  (%s to %s)", snap.day, phaseStr, worldSystem.formatCountdown(snap.secondsToTransition), nextPhase)
						variantRow.Text = string.format("Day: %s  •  Night: %s", snap.dayVariant, snap.nightVariant)
						variantRow.TextColor3 = getVariantColor(snap.isDay and snap.dayVariant or snap.nightVariant)
						local tonightText = snap.tonightBoss or "None"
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
							extractStatusLabel.TextColor3 = THEME.Emerald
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
				end, debug.traceback)
				if not okWorld then
					capGuard.restore()
				end
				task.wait(0.5)
			end
		end)
	end
	buildWorldTab()

	-- ==========================================
	-- TAB 7: SETTINGS (Left: 6 Themes | Right: Language + Auto Rejoin/Anti-AFK + Config)
	-- ==========================================
	local function buildSettingsTab()
		-- Left 1: 6 Theme Cards
		local themeCard = createSectionCard(settingsLeft, "card_theme", "6 Themes", 1, true)
		-- Left 2: Graphics & Vision (ย้ายมาจากแท็บ ESP)
		local gfxCard = createSectionCard(settingsLeft, "card_graphics", "Lighting", 2, true)
		local fbSwitch = createSwitchRow(gfxCard, "lbl_fullbright", "Clear vision day & night (no flicker)", state.fullbright, 1, function(v)
			state.fullbright = v
			if v then
				applyFullbright()
			else
				restoreLighting()
			end
			configManager.save()
		end, true)
		local fogSwitch = createSwitchRow(gfxCard, "lbl_removefog", "Sets FogEnd = 100k & clears Atmosphere", state.removeFog, 2, function(v)
			state.removeFog = v
			if v then
				applyFullbright()
			else
				restoreLighting()
			end
			configManager.save()
		end, true)
		table.insert(resetUICallbacks, function()
			fbSwitch.setValue(state.fullbright)
			fogSwitch.setValue(state.removeFog)
		end)
		local themeGrid = Instance.new("Frame")
		themeGrid.LayoutOrder = 1
		themeGrid.Size = UDim2.new(1, 0, 0, 120)
		themeGrid.BackgroundTransparency = 1
		themeGrid.ZIndex = 9
		themeGrid.Parent = themeCard

		local tgLayout = Instance.new("UIGridLayout")
		tgLayout.CellPadding = UDim2.fromOffset(6, 6)
		tgLayout.CellSize = UDim2.new(0.5, -3, 0, 36)
		tgLayout.SortOrder = Enum.SortOrder.LayoutOrder
		tgLayout.Parent = themeGrid

		local themeBtns = {}
		local themeBtnStrokes = {}
		local themeBtnLabels = {}

		local function refreshThemeCards()
			for _, key in ipairs(THEME_ORDER) do
				local preset = THEME_PRESETS[key]
				local b = themeBtns[key]
				local stk = themeBtnStrokes[key]
				local lbl = themeBtnLabels[key]
				local active = (state.themeName == key)
				if b then
					b.BackgroundColor3 = active and THEME.ControlHover or THEME.ControlBg
				end
				if stk then
					stk.Color = active and preset.accent or THEME.BorderSoft
					stk.Thickness = active and 1.5 or 1
				end
				if lbl then
					lbl.Text = (state.language == "TH") and preset.labelTH or preset.labelEN
					lbl.TextColor3 = active and THEME.TextPrimary or THEME.TextSecondary
				end
			end
		end

		for i, key in ipairs(THEME_ORDER) do
			local preset = THEME_PRESETS[key]
			local b = Instance.new("TextButton")
			b.Name = "Theme_" .. key
			b.LayoutOrder = i
			b.BackgroundColor3 = THEME.ControlBg
			b.BorderSizePixel = 0
			b.AutoButtonColor = false
			b.Text = ""
			b.ZIndex = 10
			b.Parent = themeGrid
			addCorner(b, 8)
			local stk = addStroke(b, THEME.BorderSoft, 1, 0)

			local dot = Instance.new("Frame")
			dot.Size = UDim2.fromOffset(12, 12)
			dot.Position = UDim2.new(0, 9, 0.5, -6)
			dot.BackgroundColor3 = preset.accent
			dot.BorderSizePixel = 0
			dot.ZIndex = 11
			dot.Parent = b
			addCorner(dot, 6)

			local lbl = Instance.new("TextLabel")
			lbl.Size = UDim2.new(1, -30, 1, 0)
			lbl.Position = UDim2.fromOffset(26, 0)
			lbl.BackgroundTransparency = 1
			lbl.Text = preset.labelTH
			lbl.TextColor3 = THEME.TextSecondary
			lbl.TextSize = 10
			lbl.TextXAlignment = Enum.TextXAlignment.Left
			lbl.TextTruncate = Enum.TextTruncate.AtEnd
			lbl.ZIndex = 11
			applyFont(lbl, "Bold")
			lbl.Parent = b

			themeBtns[key] = b
			themeBtnStrokes[key] = stk
			themeBtnLabels[key] = lbl

			table.insert(connections, b.Activated:Connect(function()
				applyTheme(key)
			end))
		end
		refreshThemeCards()
		table.insert(themeRefreshCallbacks, refreshThemeCards)
		table.insert(langRefreshCallbacks, refreshThemeCards)

		-- Right 1: Language Switcher (TH / EN)
		local langCard = createSectionCard(settingsRight, "card_language", "TH / EN", 1, true)
		local langBar = Instance.new("Frame")
		langBar.LayoutOrder = 1
		langBar.Size = UDim2.new(1, 0, 0, 32)
		langBar.BackgroundColor3 = THEME.InputBg
		langBar.BorderSizePixel = 0
		langBar.ZIndex = 9
		langBar.Parent = langCard
		addCorner(langBar, 8)
		addStroke(langBar, THEME.BorderSoft, 1, 0)

		local lbPad = Instance.new("UIPadding")
		lbPad.PaddingTop = UDim.new(0, 3)
		lbPad.PaddingBottom = UDim.new(0, 3)
		lbPad.PaddingLeft = UDim.new(0, 3)
		lbPad.PaddingRight = UDim.new(0, 3)
		lbPad.Parent = langBar

		local lbLayout = Instance.new("UIListLayout")
		lbLayout.FillDirection = Enum.FillDirection.Horizontal
		lbLayout.Padding = UDim.new(0, 4)
		lbLayout.SortOrder = Enum.SortOrder.LayoutOrder
		lbLayout.Parent = langBar

		local LANG_OPTS = {
			{ key = "TH", text = "ภาษาไทย (TH)" },
			{ key = "EN", text = "English (EN)" },
		}
		local langBtns = {}
		local function refreshLangBtns()
			for _, opt in ipairs(LANG_OPTS) do
				local b = langBtns[opt.key]
				if b then
					local active = (state.language == opt.key)
					b.BackgroundColor3 = active and THEME.AccentDark or THEME.InputBg
					b.TextColor3 = active and THEME.TextPrimary or THEME.TextSecondary
				end
			end
		end
		for i, opt in ipairs(LANG_OPTS) do
			local b = Instance.new("TextButton")
			b.Name = "Lang_" .. opt.key
			b.LayoutOrder = i
			b.Size = UDim2.new(0.5, -2, 1, 0)
			b.BackgroundColor3 = THEME.InputBg
			b.BorderSizePixel = 0
			b.AutoButtonColor = false
			b.Text = opt.text
			b.TextColor3 = THEME.TextSecondary
			b.TextSize = 11
			b.ZIndex = 10
			applyFont(b, "Bold")
			b.Parent = langBar
			addCorner(b, 6)
			langBtns[opt.key] = b
			table.insert(connections, b.Activated:Connect(function()
				applyLanguage(opt.key)
			end))
		end
		refreshLangBtns()
		table.insert(langRefreshCallbacks, refreshLangBtns)
		table.insert(themeRefreshCallbacks, refreshLangBtns)

		-- Right 2: System & Background (Auto Rejoin + Anti-AFK + Solo Guard Test)
		local sysCard = createSectionCard(settingsRight, "card_system", "Active", 2, true)
		local autoRejoinSwitch = createSwitchRow(sysCard, "lbl_autorejoin", "Auto-teleports to Lobby on kick/error", state.autoRejoin, 1, function(v)
			state.autoRejoin = v
			configManager.save()
		end, true)
		soloGuard.onDisableAutoRejoinUI = function()
			autoRejoinSwitch.setValue(false)
			refreshActivityIndicators()
		end

		local soloGuardSwitch = createSwitchRow(sysCard, "lbl_sologuard", "Auto-exit Forest if another player joins (auto-ON when solo)", state.soloGuardEnabled ~= false, 2, function(v)
			soloGuard.setEnabled(v)
		end, true)
		soloGuard.onSyncToggleUI = function(v)
			soloGuardSwitch.setValue(v)
		end
		table.insert(resetUICallbacks, function()
			soloGuard.setEnabled(state.soloGuardEnabled ~= false, true)
		end)

		local afkRow = Instance.new("Frame")
		afkRow.LayoutOrder = 3
		afkRow.Size = UDim2.new(1, 0, 0, 28)
		afkRow.BackgroundColor3 = THEME.InputBg
		afkRow.BorderSizePixel = 0
		afkRow.ZIndex = 9
		afkRow.Parent = sysCard
		addCorner(afkRow, 7)
		addStroke(afkRow, THEME.BorderSoft, 1, 0)

		local afkDot = Instance.new("Frame")
		afkDot.Size = UDim2.fromOffset(8, 8)
		afkDot.Position = UDim2.new(0, 10, 0.5, -4)
		afkDot.BackgroundColor3 = THEME.Emerald
		afkDot.BorderSizePixel = 0
		afkDot.ZIndex = 10
		afkDot.Parent = afkRow
		addCorner(afkDot, 4)

		local afkLbl = Instance.new("TextLabel")
		afkLbl.Size = UDim2.new(1, -28, 1, 0)
		afkLbl.Position = UDim2.fromOffset(24, 0)
		afkLbl.BackgroundTransparency = 1
		afkLbl.TextColor3 = THEME.Emerald
		afkLbl.TextSize = 10
		afkLbl.TextXAlignment = Enum.TextXAlignment.Left
		afkLbl.ZIndex = 10
		applyFont(afkLbl, "SemiBold")
		afkLbl.Parent = afkRow
		registerText(afkLbl, "lbl_antiafk")

		-- สถานะ Solo Guard (เปิดอัตโนมัติทุกครั้งที่รัน แต่สามารถกดปิดชั่วคราวได้)
		local soloStatusRow = Instance.new("Frame")
		soloStatusRow.LayoutOrder = 4
		soloStatusRow.Size = UDim2.new(1, 0, 0, 26)
		soloStatusRow.BackgroundColor3 = THEME.InputBg
		soloStatusRow.BorderSizePixel = 0
		soloStatusRow.ZIndex = 9
		soloStatusRow.Parent = sysCard
		addCorner(soloStatusRow, 7)
		addStroke(soloStatusRow, THEME.BorderSoft, 1, 0)

		local soloDot = Instance.new("Frame")
		soloDot.Size = UDim2.fromOffset(8, 8)
		soloDot.Position = UDim2.new(0, 10, 0.5, -4)
		soloDot.BackgroundColor3 = (currentZone == "Pran") and THEME.Emerald or THEME.Amber
		soloDot.BorderSizePixel = 0
		soloDot.ZIndex = 10
		soloDot.Parent = soloStatusRow
		addCorner(soloDot, 4)

		local soloLbl = Instance.new("TextLabel")
		soloLbl.Size = UDim2.new(1, -28, 1, 0)
		soloLbl.Position = UDim2.fromOffset(24, 0)
		soloLbl.BackgroundTransparency = 1
		soloLbl.Text = "Solo Guard: " .. tostring(soloGuard.statusText)
		soloLbl.TextColor3 = (currentZone == "Pran") and Color3.fromRGB(134, 239, 172) or Color3.fromRGB(251, 191, 36)
		soloLbl.TextSize = 10
		soloLbl.TextXAlignment = Enum.TextXAlignment.Left
		soloLbl.TextTruncate = Enum.TextTruncate.AtEnd
		soloLbl.ZIndex = 10
		applyFont(soloLbl, "SemiBold")
		soloLbl.Parent = soloStatusRow

		soloGuard.onStatusUpdated = function(msg, mode)
			local dotCol = THEME.Danger
			local txtCol = Color3.fromRGB(248, 113, 113)
			if mode == "armed" then
				dotCol = THEME.Emerald
				txtCol = Color3.fromRGB(134, 239, 172)
			elseif mode == "standby" then
				dotCol = THEME.Amber
				txtCol = Color3.fromRGB(251, 191, 36)
			elseif mode == "off" then
				dotCol = THEME.TextMuted
				txtCol = THEME.TextMuted
			end
			if soloLbl and soloLbl.Parent then
				soloLbl.Text = "Solo Guard: " .. tostring(msg)
				soloLbl.TextColor3 = txtCol
			end
			if soloDot and soloDot.Parent then
				soloDot.BackgroundColor3 = dotCol
			end
		end

		-- Right 3: Config & Save
		local cfgCard = createSectionCard(settingsRight, "card_config", configManager.canSave and ("Auto-Save • " .. SCRIPT_VERSION) or "No Save", 3, true)
		local cfgStatus = Instance.new("TextLabel")
		cfgStatus.LayoutOrder = 1
		cfgStatus.Size = UDim2.new(1, 0, 0, 15)
		cfgStatus.BackgroundTransparency = 1
		cfgStatus.TextSize = 10
		cfgStatus.TextColor3 = THEME.TextSecondary
		cfgStatus.TextXAlignment = Enum.TextXAlignment.Left
		cfgStatus.TextTruncate = Enum.TextTruncate.AtEnd
		cfgStatus.Text = configManager.canSave and ("File: " .. configManager.filePath) or "Executor does not support writefile"
		cfgStatus.ZIndex = 10
		applyFont(cfgStatus, "Medium")
		cfgStatus.Parent = cfgCard

		local cfgBtnRow = Instance.new("Frame")
		cfgBtnRow.LayoutOrder = 2
		cfgBtnRow.Size = UDim2.new(1, 0, 0, 28)
		cfgBtnRow.BackgroundTransparency = 1
		cfgBtnRow.ZIndex = 9
		cfgBtnRow.Parent = cfgCard

		local saveBtn = Instance.new("TextButton")
		saveBtn.Size = UDim2.new(0.5, -3, 1, 0)
		saveBtn.BackgroundColor3 = THEME.AccentDark
		saveBtn.BorderSizePixel = 0
		saveBtn.TextColor3 = THEME.TextPrimary
		saveBtn.TextSize = 11
		saveBtn.ZIndex = 10
		applyFont(saveBtn, "Bold")
		saveBtn.Parent = cfgBtnRow
		addCorner(saveBtn, 7)
		registerText(saveBtn, "btn_save")
		registerAccent(saveBtn, "BackgroundColor3", "accentDark")

		local resetBtn = Instance.new("TextButton")
		resetBtn.Size = UDim2.new(0.5, -3, 1, 0)
		resetBtn.Position = UDim2.new(0.5, 3, 0, 0)
		resetBtn.BackgroundColor3 = Color3.fromRGB(95, 38, 42)
		resetBtn.BorderSizePixel = 0
		resetBtn.TextColor3 = Color3.fromRGB(254, 202, 202)
		resetBtn.TextSize = 11
		resetBtn.ZIndex = 10
		applyFont(resetBtn, "Bold")
		resetBtn.Parent = cfgBtnRow
		addCorner(resetBtn, 7)
		registerText(resetBtn, "btn_reset")

		table.insert(connections, saveBtn.Activated:Connect(function()
			local ok = configManager.save()
			cfgStatus.Text = ok and ("Saved! (" .. configManager.filePath .. ")") or "Save failed"
			cfgStatus.TextColor3 = ok and THEME.Emerald or Color3.fromRGB(245, 130, 125)
		end))
		table.insert(connections, resetBtn.Activated:Connect(function()
			configManager.reset()
			applyTheme(state.themeName, true)
			applyLanguage(state.language, true)
			updateAllMonsterESPVisibility()
			updateAllCampfireESPVisibility()
			npcEsp.refreshVisibility()
			restoreLighting()
			syncPassObstacles()
			for _, cb in ipairs(resetUICallbacks) do pcall(cb) end
			cfgStatus.Text = "Reset to defaults (" .. configManager.filePath .. ")"
			cfgStatus.TextColor3 = Color3.fromRGB(251, 191, 36)
		end))

		table.insert(resetUICallbacks, function()
			autoRejoinSwitch.setValue(state.autoRejoin)
		end)
	end
	buildSettingsTab()

	-- เปิดแท็บ Home เป็นหน้าแรก + sync ธีมและภาษาที่โหลดจาก Config
	applyTheme(state.themeName, true)
	applyLanguage(state.language, true)
	refreshAllThaiTextSizes()
	setActiveTab(defaultTabId)
	refreshActivityIndicators()

	-- อัปเดตรายชื่ออาวุธและจำนวนอาหารปรุงสุกอัตโนมัติเมื่อเก็บ/เปลี่ยนไอเทม
	local function onInventoryChanged()
		ensureSelectedMeleeWeapon()
		ensureSelectedGunWeapon()
		if autoEatTools.refreshSubtitle then
			autoEatTools.refreshSubtitle()
		end
	end
	local function bindContainerEvents(container)
		if not container then return end
		table.insert(connections, container.ChildAdded:Connect(onInventoryChanged))
		table.insert(connections, container.ChildRemoved:Connect(onInventoryChanged))
	end
	bindContainerEvents(localPlayer:FindFirstChild("Backpack"))
	bindContainerEvents(localPlayer.Character)
	table.insert(connections, localPlayer.ChildAdded:Connect(function(child)
		if child.Name == "Backpack" then
			bindContainerEvents(child)
			onInventoryChanged()
		end
	end))
	table.insert(connections, localPlayer.CharacterAdded:Connect(function(newChar)
		bindContainerEvents(newChar)
		task.wait(0.3)
		onInventoryChanged()
	end))

	-- กดปุ่ม End บนคีย์บอร์ดเพื่อเปิด/ซ่อน UI
	table.insert(connections, UserInputService.InputBegan:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.Keyboard and input.KeyCode == Enum.KeyCode.End then
			if UserInputService:GetFocusedTextBox() then return end
			setWindowOpen(not isWindowOpen)
		end
	end))
end
local okUI, errUI = xpcall(buildLeonHubUI, function(e)
	return tostring(e)
end)
if not okUI then
	warn("[Leon Hub] UI init error: " .. tostring(errUI))
	pcall(function()
		game:GetService("StarterGui"):SetCore("SendNotification", {
			Title = "Leon Hub Error",
			Text = tostring(errUI):sub(1, 140),
			Duration = 8,
		})
	end)
end

-- ใช้งานค่าที่โหลดจาก Config ทันที (Fullbright / Pass Trees & Rocks)
if state.fullbright or state.removeFog then
	applyFullbright()
end
if shouldPassObstacles() then
	syncPassObstacles()
end

-- เริ่มลูปการทำงานพื้นหลังทั้งหมด
antiAfkRejoin.start()
npcEsp.start()
startAutoFarmAnimalsLoop()
startAutoFarmMonstersLoop()
startAutoFarmBanditsLoop()
startAutoFarmBossesLoop()
startMonsterKillAuraLoop()
startAutoDigChestsLoop()
gatherAndHeal.startAll()
autoEatTools.startAutoEatLoop()
startAutoRollPerkLoop()
lobbyShop.startLoop()
survivalTools.startAll()
worldSystem.startAll()
sleepSystem.startLoop()
forestNpcSystem.startLoop()
soloGuard.start()

-- ลูปสแตมิน่าไม่จำกัด (Infinite Stamina) + หลบเสือ/เสือสมิงพุ่งงับอัตโนมัติ (Auto Dodge)
do
	local origStaminaDrainMult = tonumber(localPlayer:GetAttribute("PerkStaminaDrainMultiplier")) or 1
	local wasInfStamina = false

	-- ใช้ Stepped (ทำงานก่อน Heartbeat ของระบบลด Stamina ในเกม) เพื่อให้สแตมิน่าไม่ลดจริงทั้งตอนเดินเองและตอนสคริปต์วิ่ง
	table.insert(connections, RunService.Stepped:Connect(function()
		if not isRunning then return end
		if state.infiniteStamina then
			if not wasInfStamina then
				local curMult = tonumber(localPlayer:GetAttribute("PerkStaminaDrainMultiplier"))
				if curMult and curMult > 0 then
					origStaminaDrainMult = curMult
				end
				wasInfStamina = true
			end
			if localPlayer:GetAttribute("PerkStaminaDrainMultiplier") ~= 0 then
				pcall(function() localPlayer:SetAttribute("PerkStaminaDrainMultiplier", 0) end)
			end
			if localPlayer:GetAttribute("SprintExhausted") == true then
				pcall(function() localPlayer:SetAttribute("SprintExhausted", false) end)
			end
			local ch = localPlayer.Character
			local hrp = ch and ch:FindFirstChild("HumanoidRootPart")
			if hrp then
				if hrp:GetAttribute("CanSprint") == false then
					pcall(function() hrp:SetAttribute("CanSprint", true) end)
				end
				if hrp:GetAttribute("ForceStopSprint") == true then
					pcall(function() hrp:SetAttribute("ForceStopSprint", false) end)
				end
			end
		elseif wasInfStamina then
			wasInfStamina = false
			pcall(function()
				localPlayer:SetAttribute("PerkStaminaDrainMultiplier", origStaminaDrainMult)
			end)
		end
	end))

	task.spawn(function()
		local lastDodgeAt = 0
		local dodgeSign = 1
		local dodgedSerial = setmetatable({}, { __mode = "k" })

		local function isLaunchingPounce(model, root, myPos)
			local toMe = myPos - root.Position
			local dist = toMe.Magnitude
			if dist > 60 or dist < 0.5 then
				return false, nil
			end

			local flatToMe = Vector3.new(toMe.X, 0, toMe.Z)
			local anim = model:GetAttribute("Anim")
			local serial = model:GetAttribute("AnimSerial")
			local animStart = tonumber(model:GetAttribute("AnimStart"))
			local animSpeed = tonumber(model:GetAttribute("AnimSpeed")) or 1
			local animT = animStart and ((workspace:GetServerTimeNow() - animStart) * animSpeed) or nil

			if type(anim) == "string" then
				-- เสือธรรมดา (TigerFxClient):
				-- Pounce_Fierce: ง้าง 0..1.29s -> กระโดดใส่ 1.29..1.75s (หลบจังหวะเริ่มพุ่ง 1.10..1.78s ไม่หลบก่อนตอนง้าง!)
				if anim == "Pounce_Fierce" then
					if serial ~= nil and dodgedSerial[model] == serial then return false, nil end
					if animT and animT >= 1.10 and animT <= 1.78 then
						return true, serial
					end
					return false, nil
				-- Run_Pounce: วิ่งง้าง 0..0.50s -> กระโดดใส่ 0.50..0.96s (หลบจังหวะเริ่มพุ่ง 0.34..1.00s)
				elseif anim == "Run_Pounce" then
					if serial ~= nil and dodgedSerial[model] == serial then return false, nil end
					if animT and animT >= 0.34 and animT <= 1.00 then
						return true, serial
					end
					return false, nil
				end

				local la = string.lower(anim)
				if string.find(la, "pounce", 1, true)
					or string.find(la, "leap", 1, true)
					or string.find(la, "lunge", 1, true)
				then
					if string.find(la, "miss", 1, true) then
						return false, nil
					end
					if serial ~= nil and dodgedSerial[model] == serial then return false, nil end
					-- เสือสมิง (SaminConfig.Pounce.Windup = 0.8s, Flight = 0.46s): รอให้พ้นช่วงง้างก่อนค่อยพุ่งหลบ
					if not animT or animT >= 0.58 then
						return true, serial
					end
					return false, nil
				end
			end

			-- ตรวจจับจังหวะกระโดดลอยตัวพุ่งเข้ามาหาเราโดยตรง (รองรับทั้งเสือธรรมดาและเสือสมิงทุกเฟส)
			local vel = root.AssemblyLinearVelocity
			local flatVel = Vector3.new(vel.X, 0, vel.Z)
			if flatToMe.Magnitude > 0.5 and flatVel.Magnitude >= 36 then
				if flatVel.Unit:Dot(flatToMe.Unit) >= 0.72 then
					local airborne = (vel.Y > 4.0) or (root.Position.Y > myPos.Y + 2.2) or (dist <= 30)
					if airborne then
						return true, serial
					end
				end
			end

			return false, nil
		end

		local function findThreateningTigerOrSaming(myPos)
			local function checkModel(m)
				if not m or not m:IsA("Model") then return nil, nil, nil end
				if not isTigerAnimalModel(m) and gunCombat.getSamingPhase(m) == 0 then
					return nil, nil, nil
				end
				local h = m:FindFirstChildOfClass("Humanoid")
				local r = h and h.Health > 0 and getModelRoot(m)
				if r then
					local launching, serial = isLaunchingPounce(m, r, myPos)
					if launching then
						return m, r, serial
					end
				end
				return nil, nil, nil
			end
			local beasts = workspace:FindFirstChild("Beasts")
			if beasts then
				for _, c in ipairs(beasts:GetChildren()) do
					local m, r, s = checkModel(c)
					if m then return m, r, s end
				end
			end
			local ghosts = workspace:FindFirstChild("Ghosts")
			if ghosts then
				for _, c in ipairs(ghosts:GetDescendants()) do
					if c:IsA("Model") then
						local m, r, s = checkModel(c)
						if m then return m, r, s end
					end
				end
			end
			for _, c in ipairs(workspace:GetChildren()) do
				if c:IsA("Model") then
					local m, r, s = checkModel(c)
					if m then return m, r, s end
				end
			end
			return nil, nil, nil
		end

		while isRunning do
			if currentZone == "Pran" and state.autoDodgeTiger and not soloGuard.paused and mobileActions and type(mobileActions.Fire) == "function" then
				local now = os.clock()
				if (now - lastDodgeAt) >= 0.75 then
					local ch = localPlayer.Character
					local myHum = ch and ch:FindFirstChildOfClass("Humanoid")
					local myRoot = ch and ch:FindFirstChild("HumanoidRootPart")
					if myHum and myHum.Health > 0 and myRoot and not isCharacterPossessed() and not isCharacterRagdolled(ch, myHum) then
						local threat, tRoot, serial = findThreateningTigerOrSaming(myRoot.Position)
						if threat and tRoot then
							lastDodgeAt = now
							if serial ~= nil then
								dodgedSerial[threat] = serial
							end
							dodgeSign = -dodgeSign
							local toThreat = Vector3.new(tRoot.Position.X - myRoot.Position.X, 0, tRoot.Position.Z - myRoot.Position.Z)
							local dodgeDir
							if toThreat.Magnitude > 0.5 then
								local fwd = toThreat.Unit
								local side = Vector3.new(-fwd.Z, 0, fwd.X)
								-- พุ่งเฉียงออกด้านข้างตั้งฉากกับแนวกระโดดของเสือ (หลุดเส้นทางกระโดดทันที)
								dodgeDir = (side * (0.95 * dodgeSign) - fwd * 0.30).Unit
							else
								dodgeDir = myRoot.CFrame.RightVector * dodgeSign
							end
							-- แย่งการคุมทิศจาก _ChaseMove ชั่วคราว เพื่อให้ระบบ Dash พุ่งออกข้างจริง ไม่พุ่งสวนเข้าปากเสือ
							setChaseDriveTarget(myRoot.Position + dodgeDir * 28, 0.32)
							myRoot.CFrame = CFrame.lookAt(myRoot.Position, myRoot.Position + dodgeDir)
							myHum:Move(dodgeDir, false)
							capGuard.call(mobileActions.Fire, "Dash", "Begin")
							if setPranStatus then
								setPranStatus("Auto Dodge Pounce: " .. threat.Name .. "!", Color3.fromRGB(96, 165, 250))
							end
							task.wait(0.28)
							setChaseDriveTarget(nil)
							if myHum.Parent then
								myHum:Move(Vector3.zero, false)
							end
						end
					end
				end
				task.wait(0.03)
			else
				task.wait(0.3)
			end
		end
	end)
end
