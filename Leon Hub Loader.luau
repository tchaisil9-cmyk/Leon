-- ==========================================
-- Leon Hub Safe Mobile Loader (รองรับ Delta Android/iOS และทุกตัวรัน)
-- เปลี่ยนลิงก์ SCRIPT_URL ด้านล่างเป็นลิงก์ Raw ของไฟล์ Leon Hub.luau
-- ==========================================
local SCRIPT_URL = "https://raw.githubusercontent.com/tchaisil9-cmyk/Leon/refs/heads/main/Leon%20Hub.luau"

local Players = game:GetService("Players")
local StarterGui = game:GetService("StarterGui")

if not game:IsLoaded() then
	pcall(function() game.Loaded:Wait() end)
end

local localPlayer = Players.LocalPlayer
while not localPlayer do
	task.wait(0.1)
	localPlayer = Players.LocalPlayer
end

local function getGuiParent()
	if type(gethui) == "function" then
		local ok, hui = pcall(gethui)
		if ok and typeof(hui) == "Instance" then
			return hui
		end
	end
	local okCg, cg = pcall(function() return game:GetService("CoreGui") end)
	if okCg and typeof(cg) == "Instance" then
		return cg
	end
	return localPlayer:FindFirstChildOfClass("PlayerGui") or localPlayer:WaitForChild("PlayerGui", 10)
end

local function notify(title, text)
	pcall(function()
		StarterGui:SetCore("SendNotification", {
			Title = title,
			Text = tostring(text):sub(1, 160),
			Duration = 6,
		})
	end)
end

local function showErrorPopup(step, detail)
	local fullMsg = string.format("[Leon Hub Loader]\nStep: %s\nDetail: %s", tostring(step), tostring(detail))
	warn(fullMsg)
	notify("Leon Hub โหลดไม่ผ่าน", tostring(step) .. ": " .. tostring(detail))

	local parent = getGuiParent()
	if not parent then return end
	local old = parent:FindFirstChild("LeonHub_LoaderError")
	if old then pcall(function() old:Destroy() end) end

	local sg = Instance.new("ScreenGui")
	sg.Name = "LeonHub_LoaderError"
	sg.ResetOnSpawn = false
	sg.DisplayOrder = 999
	pcall(function() sg.Parent = parent end)

	local frame = Instance.new("Frame")
	frame.Size = UDim2.fromOffset(320, 175)
	frame.Position = UDim2.new(0.5, -160, 0.5, -88)
	frame.BackgroundColor3 = Color3.fromRGB(18, 22, 31)
	frame.BorderSizePixel = 0
	frame.Parent = sg
	Instance.new("UICorner", frame).CornerRadius = UDim.new(0, 10)

	local stroke = Instance.new("UIStroke")
	stroke.Color = Color3.fromRGB(239, 68, 68)
	stroke.Thickness = 1.5
	stroke.Parent = frame

	local titleLbl = Instance.new("TextLabel")
	titleLbl.Size = UDim2.new(1, -20, 0, 26)
	titleLbl.Position = UDim2.fromOffset(10, 8)
	titleLbl.BackgroundTransparency = 1
	titleLbl.Text = "Leon Hub โหลดไม่สำเร็จ (" .. tostring(step) .. ")"
	titleLbl.TextColor3 = Color3.fromRGB(252, 165, 165)
	titleLbl.Font = Enum.Font.GothamBold
	titleLbl.TextSize = 14
	titleLbl.TextXAlignment = Enum.TextXAlignment.Left
	titleLbl.Parent = frame

	local bodyLbl = Instance.new("TextLabel")
	bodyLbl.Size = UDim2.new(1, -20, 0, 92)
	bodyLbl.Position = UDim2.fromOffset(10, 36)
	bodyLbl.BackgroundColor3 = Color3.fromRGB(11, 13, 18)
	bodyLbl.Text = tostring(detail):sub(1, 320)
	bodyLbl.TextColor3 = Color3.fromRGB(226, 232, 240)
	bodyLbl.Font = Enum.Font.Code
	bodyLbl.TextSize = 11
	bodyLbl.TextWrapped = true
	bodyLbl.TextXAlignment = Enum.TextXAlignment.Left
	bodyLbl.TextYAlignment = Enum.TextYAlignment.Top
	bodyLbl.Parent = frame
	Instance.new("UICorner", bodyLbl).CornerRadius = UDim.new(0, 6)

	local copyBtn = Instance.new("TextButton")
	copyBtn.Size = UDim2.new(0.5, -14, 0, 30)
	copyBtn.Position = UDim2.new(0, 10, 1, -38)
	copyBtn.BackgroundColor3 = Color3.fromRGB(37, 99, 235)
	copyBtn.Text = "Copy Error"
	copyBtn.TextColor3 = Color3.new(1, 1, 1)
	copyBtn.Font = Enum.Font.GothamBold
	copyBtn.TextSize = 12
	copyBtn.Parent = frame
	Instance.new("UICorner", copyBtn).CornerRadius = UDim.new(0, 6)
	copyBtn.Activated:Connect(function()
		if type(setclipboard) == "function" then
			pcall(setclipboard, fullMsg)
			copyBtn.Text = "Copied!"
		else
			copyBtn.Text = "No clipboard"
		end
	end)

	local closeBtn = Instance.new("TextButton")
	closeBtn.Size = UDim2.new(0.5, -14, 0, 30)
	closeBtn.Position = UDim2.new(0.5, 4, 1, -38)
	closeBtn.BackgroundColor3 = Color3.fromRGB(51, 65, 85)
	closeBtn.Text = "ปิด (Close)"
	closeBtn.TextColor3 = Color3.new(1, 1, 1)
	closeBtn.Font = Enum.Font.GothamBold
	closeBtn.TextSize = 12
	closeBtn.Parent = frame
	Instance.new("UICorner", closeBtn).CornerRadius = UDim.new(0, 6)
	closeBtn.Activated:Connect(function()
		sg:Destroy()
	end)
end

local function fetchUrl(url)
	local sep = string.find(url, "?", 1, true) and "&" or "?"
	local reqFn = (type(request) == "function" and request)
		or (type(http_request) == "function" and http_request)
		or (type(syn) == "table" and type(syn.request) == "function" and syn.request)
		or (type(fluxus) == "table" and type(fluxus.request) == "function" and fluxus.request)

	local lastErr = "unknown"
	for attempt = 1, 3 do
		local targetUrl = url .. sep .. "t=" .. tostring(math.floor(os.time())) .. "_" .. tostring(attempt)

		-- วิธีที่ 1: game:HttpGet
		local okHttp, body = pcall(function()
			return game:HttpGet(targetUrl, true)
		end)
		if okHttp and type(body) == "string" and #body >= 5000 and body:sub(1, 1) ~= "<" then
			return body, nil
		elseif not okHttp then
			lastErr = "HttpGet: " .. tostring(body)
		else
			lastErr = string.format("HttpGet invalid (%d bytes): %s", type(body) == "string" and #body or 0, tostring(body):sub(1, 80))
		end

		-- วิธีที่ 2: request / http_request (แก้ปัญหา Delta บางเครื่องที่ HttpGet ตัดไฟล์ใหญ่หรือติด cache)
		if reqFn then
			local okReq, res = pcall(reqFn, { Url = targetUrl, Method = "GET" })
			local reqBody = (okReq and type(res) == "table") and (res.Body or res.body) or nil
			if type(reqBody) == "string" and #reqBody >= 5000 and reqBody:sub(1, 1) ~= "<" then
				return reqBody, nil
			elseif not okReq then
				lastErr = "request: " .. tostring(res)
			else
				lastErr = string.format("request invalid (%d bytes, status=%s)", type(reqBody) == "string" and #reqBody or 0, tostring(type(res) == "table" and (res.StatusCode or res.status_code) or "?"))
			end
		end

		task.wait(0.8)
	end
	return nil, lastErr
end

if string.find(SCRIPT_URL, "YOUR_USER", 1, true) then
	showErrorPopup("Config", "กรุณาแก้ SCRIPT_URL ใน Leon Hub Loader.luau เป็นลิงก์ Raw ของคุณก่อนใช้งาน")
	return
end

local source, fetchErr = fetchUrl(SCRIPT_URL)
if not source then
	showErrorPopup("Download", fetchErr)
	return
end

local loader = loadstring or load
if type(loader) ~= "function" then
	showErrorPopup("Executor", "ตัวรันนี้ไม่รองรับ loadstring")
	return
end

local fn, compileErr = loader(source, "@LeonHub")
if type(fn) ~= "function" then
	showErrorPopup("Compile", tostring(compileErr))
	return
end

local okRun, runErr = xpcall(fn, function(e)
	return tostring(e)
end)
if not okRun then
	showErrorPopup("Runtime", runErr)
end
