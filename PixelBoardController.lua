local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local HttpService = game:GetService("HttpService")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")

local ROWS = 42
local COLS = 66
local DEFAULT_API_BASE = "https://pixel-board-api.onrender.com"

local existingGui = playerGui:FindFirstChild("PixelBoardControllerGui")
if existingGui then
	existingGui:Destroy()
end

-- ==========================================
-- 1. نظام ربط المقعد باللوحة والتحقق من الجلوس وترتيب البكسلات (42 × 66)
-- ==========================================
local currentBoundSeat = nil
local currentBoundBoardKey = nil

local function getHumanoid()
	local char = player.Character
	if not char then return nil end
	return char:FindFirstChildOfClass("Humanoid")
end

local function getSeatedSeat()
	local hum = getHumanoid()
	if not hum then return nil end
	local seatPart = hum.SeatPart
	if seatPart and (seatPart:IsA("Seat") or seatPart:IsA("VehicleSeat")) then
		return seatPart
	end
	return nil
end

local function collectParts(container, out)
	for _, child in ipairs(container:GetChildren()) do
		if child:IsA("BasePart") then
			table.insert(out, child)
		elseif child:IsA("Folder") or child:IsA("Model") then
			collectParts(child, out)
		end
	end
end

local function getBoardCenter(parts)
	local sum = Vector3.new()
	for _, p in ipairs(parts) do
		sum = sum + p.Position
	end
	return sum / math.max(#parts, 1)
end

local function isPartBelongingToAnotherPlayerBoard(container, seat)
	local lowerName = string.lower(container.Name)
	local ownerAttr = container:GetAttribute("Owner") or container:GetAttribute("Player") or container:GetAttribute("UserId")
	if ownerAttr ~= nil then
		if tostring(ownerAttr) ~= tostring(player.UserId) and tostring(ownerAttr) ~= tostring(player.Name) then
			return true
		end
	end
	if string.find(lowerName, "other") then
		return true
	end
	return false
end

local function orderPartsIntoBoardGrid(parts, referencePos)
	local working = {}
	for i = 1, #parts do
		working[i] = parts[i]
	end

	if #working > (ROWS * COLS) then
		table.sort(working, function(a, b)
			return (a.Position - referencePos).Magnitude < (b.Position - referencePos).Magnitude
		end)
		local trimmed = {}
		for i = 1, (ROWS * COLS) do
			trimmed[i] = working[i]
		end
		working = trimmed
	end

	local minX, maxX = math.huge, -math.huge
	local minY, maxY = math.huge, -math.huge
	local minZ, maxZ = math.huge, -math.huge

	for _, p in ipairs(working) do
		local pos = p.Position
		if pos.X < minX then minX = pos.X end
		if pos.X > maxX then maxX = pos.X end
		if pos.Y < minY then minY = pos.Y end
		if pos.Y > maxY then maxY = pos.Y end
		if pos.Z < minZ then minZ = pos.Z end
		if pos.Z > maxZ then maxZ = pos.Z end
	end

	local spanX = maxX - minX
	local spanY = maxY - minY
	local spanZ = maxZ - minZ

	local useZForCol = spanZ > spanX
	local rowTolerance = math.max(0.08, (spanY / math.max(ROWS - 1, 1)) * 0.45)

	table.sort(working, function(a, b)
		local pa, pb = a.Position, b.Position
		if math.abs(pa.Y - pb.Y) > rowTolerance then
			return pa.Y > pb.Y
		end
		if useZForCol then
			if math.abs(pa.Z - pb.Z) > 0.01 then
				return pa.Z < pb.Z
			end
			return pa.X < pb.X
		else
			if math.abs(pa.X - pb.X) > 0.01 then
				return pa.X < pb.X
			end
			return pa.Z < pb.Z
		end
	end)

	local grid = {}
	local idx = 0
	for r = 1, ROWS do
		grid[r] = {}
		local rowSlice = {}
		for c = 1, COLS do
			idx = idx + 1
			table.insert(rowSlice, working[idx])
		end

		table.sort(rowSlice, function(a, b)
			if useZForCol then
				return a.Position.Z < b.Position.Z
			else
				return a.Position.X < b.Position.X
			end
		end)

		for c = 1, COLS do
			grid[r][c] = rowSlice[c]
		end
	end

	return grid
end

local function resolveBoardFromSeat(seat)
	if not seat or not seat.Parent then
		return nil, nil, "أنت غير جالس على أي مقعد. اجلس على مقعد مرتبط بلوحة رسم أولاً."
	end

	local linkedRefs = {}
	for _, attrName in ipairs({ "Board", "DrawingBoard", "LinkedBoard", "TargetBoard", "Canvas" }) do
		local val = seat:GetAttribute(attrName)
		if typeof(val) == "Instance" then
			table.insert(linkedRefs, val)
		end
	end
	for _, child in ipairs(seat:GetChildren()) do
		if child:IsA("ObjectValue") and child.Value then
			table.insert(linkedRefs, child.Value)
		end
	end

	local seatParent = seat.Parent
	local seatGrandParent = seatParent and seatParent.Parent

	local candidates = {}
	local seenContainers = {}

	local function tryAddContainer(container, priorityBonus)
		if not container or not container.Parent or seenContainers[container] then
			return
		end
		if isPartBelongingToAnotherPlayerBoard(container, seat) then
			return
		end
		seenContainers[container] = true

		local parts = {}
		collectParts(container, parts)
		if #parts >= (ROWS * COLS) then
			local center = getBoardCenter(parts)
			local distToSeat = (center - seat.Position).Magnitude
			if distToSeat <= 45 then
				table.insert(candidates, {
					container = container,
					parts = parts,
					dist = distToSeat,
					score = distToSeat - (priorityBonus or 0)
				})
			end
		end
	end

	for _, refObj in ipairs(linkedRefs) do
		tryAddContainer(refObj, 40)
	end

	if seatParent and seatParent ~= workspace then
		for _, desc in ipairs(seatParent:GetDescendants()) do
			if desc:IsA("Folder") or desc:IsA("Model") then
				local lower = string.lower(desc.Name)
				if string.find(lower, "board") or string.find(lower, "draw") or string.find(lower, "pixel") or string.find(lower, "canvas") then
					tryAddContainer(desc, 25)
				end
			end
		end
		tryAddContainer(seatParent, 20)
	end

	local searchRoot = seatGrandParent or workspace
	for _, desc in ipairs(searchRoot:GetDescendants()) do
		if desc:IsA("Folder") or desc:IsA("Model") then
			local lower = string.lower(desc.Name)
			if string.find(lower, "drawingboard") or string.find(lower, "board") or string.find(lower, "pixel") then
				tryAddContainer(desc, 10)
			end
		end
	end

	if #candidates == 0 then
		local ds = workspace:FindFirstChild("DrawingSystem")
		if ds then
			for _, desc in ipairs(ds:GetDescendants()) do
				if desc:IsA("Folder") or desc:IsA("Model") then
					local lower = string.lower(desc.Name)
					if string.find(lower, "board") or string.find(lower, "draw") or string.find(lower, "pixel") then
						tryAddContainer(desc, 5)
					end
				end
			end
		end
	end

	table.sort(candidates, function(a, b)
		return a.score < b.score
	end)

	local chosen = candidates[1]
	if not chosen or #chosen.parts < (ROWS * COLS) then
		return nil, nil, "المقعد الحالي غير مرتبط بلوحة رسم صالحة (42×66)."
	end

	local grid = orderPartsIntoBoardGrid(chosen.parts, seat.Position)
	local boardKey = tostring(seat:GetDebugId()) .. "::" .. tostring(chosen.container:GetDebugId())
	return grid, boardKey, nil
end

local function collectSeatedPixelParts()
	local seat = getSeatedSeat()
	if not seat then
		return nil, nil, "لا يمكنك الرسم لأنك لست جالساً على مقعد مرتبط بلوحة."
	end
	return resolveBoardFromSeat(seat)
end

-- ==========================================
-- 2. تلوين البكسل وإرسال RemoteEvent مع تحقق الجلسة والمقعد
-- ==========================================
local function getDrawingEvent()
	local remEvents = ReplicatedStorage:FindFirstChild("RemoteEvents")
	local drawEvents = remEvents and remEvents:FindFirstChild("DrawingEvents")
	return drawEvents and drawEvents:FindFirstChild("DrawingEvent")
end

local drawingEvent = getDrawingEvent()

local function paintPixel(part, color3, expectedSeat, expectedBoardKey)
	local activeSeat = getSeatedSeat()
	if not activeSeat or activeSeat ~= expectedSeat then
		return false, "SEAT_LEFT"
	end
	if not part or not part:IsA("BasePart") or not part.Parent then
		return false, "INVALID_PART"
	end

	pcall(function()
		part.Color = color3
	end)

	if drawingEvent and drawingEvent:IsA("RemoteEvent") then
		pcall(function()
			drawingEvent:FireServer(part, color3, activeSeat)
		end)
	end

	return true, nil
end

-- ==========================================
-- 3. طلبات HTTP + معالجة الألوان والشفافية بدقة (42 × 66)
-- ==========================================
local function getRequestFunc()
	if typeof(request) == "function" then
		return request
	end
	if typeof(http) == "table" and typeof(http.request) == "function" then
		return http.request
	end
	if typeof(syn) == "table" and typeof(syn.request) == "function" then
		return syn.request
	end
	if typeof(http_request) == "function" then
		return http_request
	end
	return nil
end

local function httpGetText(fullUrl)
	local errorsList = {}
	local reqFn = getRequestFunc()

	if reqFn then
		local ok, res = pcall(reqFn, {
			Url = fullUrl,
			Method = "GET"
		})
		if ok and type(res) == "table" then
			local code = tonumber(res.StatusCode or res.Status or 200) or 200
			if code >= 200 and code < 300 and type(res.Body) == "string" and #res.Body > 0 then
				return res.Body, nil
			end
			table.insert(errorsList, "request status " .. tostring(code))
		else
			table.insert(errorsList, "request failed: " .. tostring(res))
		end
	end

	local okHttp, body = pcall(function()
		return game:HttpGet(fullUrl)
	end)
	if okHttp and type(body) == "string" and #body > 0 then
		return body, nil
	else
		table.insert(errorsList, "HttpGet failed: " .. tostring(body))
	end

	return nil, "تعذر جلب البيانات (" .. table.concat(errorsList, " | ") .. ")"
end

local function urlEncode(str)
	return string.gsub(str, "([^%w%-_%.~])", function(c)
		return string.format("%%%02X", string.byte(c))
	end)
end

local function clampByte(v)
	return math.clamp(math.floor((tonumber(v) or 0) + 0.5), 0, 255)
end

local function colorDist(r1, g1, b1, r2, g2, b2)
	local dr = r1 - r2
	local dg = g1 - g2
	local db = b1 - b2
	return math.sqrt(dr * dr * 0.35 + dg * dg * 0.45 + db * db * 0.20)
end

local function resampleRgbBilinear(srcGrid, srcRows, srcCols, outRows, outCols)
	local out = {}
	if srcRows <= 0 or srcCols <= 0 or outRows <= 0 or outCols <= 0 then
		return out
	end

	for dr = 1, outRows do
		out[dr] = {}
		local gy = (outRows == 1) and 1 or (((dr - 1) / (outRows - 1)) * (srcRows - 1) + 1)
		local r0 = math.clamp(math.floor(gy), 1, srcRows)
		local r1 = math.clamp(r0 + 1, 1, srcRows)
		local fy = gy - r0

		for dc = 1, outCols do
			local gx = (outCols == 1) and 1 or (((dc - 1) / (outCols - 1)) * (srcCols - 1) + 1)
			local c0 = math.clamp(math.floor(gx), 1, srcCols)
			local c1 = math.clamp(c0 + 1, 1, srcCols)
			local fx = gx - c0

			local p00 = srcGrid[r0][c0]
			local p01 = srcGrid[r0][c1]
			local p10 = srcGrid[r1][c0]
			local p11 = srcGrid[r1][c1]

			local w00 = (1 - fy) * (1 - fx)
			local w01 = (1 - fy) * fx
			local w10 = fy * (1 - fx)
			local w11 = fy * fx

			out[dr][dc] = {
				p00[1] * w00 + p01[1] * w01 + p10[1] * w10 + p11[1] * w11,
				p00[2] * w00 + p01[2] * w01 + p10[2] * w10 + p11[2] * w11,
				p00[3] * w00 + p01[3] * w01 + p10[3] * w10 + p11[3] * w11
			}
		end
	end

	return out
end

local function enhanceColorGrid(grid, rows, cols, boostSat)
	local out = {}
	local satBoost = boostSat or 1.15

	for r = 1, rows do
		out[r] = {}
		for c = 1, cols do
			local px = grid[r][c]
			local pr, pg, pb = px[1], px[2], px[3]
			local lum = pr * 0.299 + pg * 0.587 + pb * 0.114
			local maxCh = math.max(pr, pg, pb)
			local minCh = math.min(pr, pg, pb)
			local sat = maxCh - minCh

			if sat >= 14 then
				local nr = lum + (pr - lum) * satBoost
				local ng = lum + (pg - lum) * satBoost
				local nb = lum + (pb - lum) * satBoost
				out[r][c] = {
					math.clamp(nr, 0, 255),
					math.clamp(ng, 0, 255),
					math.clamp(nb, 0, 255)
				}
			else
				out[r][c] = {
					math.clamp(pr, 0, 255),
					math.clamp(pg, 0, 255),
					math.clamp(pb, 0, 255)
				}
			end
		end
	end

	return out
end

local function estimateBackgroundColor(rawRgb, rows, cols)
	local bins = {}
	local function addSample(px, weight)
		local qr = math.floor(px[1] / 24) * 24
		local qg = math.floor(px[2] / 24) * 24
		local qb = math.floor(px[3] / 24) * 24
		local key = string.format("%d_%d_%d", qr, qg, qb)
		if not bins[key] then
			bins[key] = { w = 0, sumR = 0, sumG = 0, sumB = 0 }
		end
		bins[key].w = bins[key].w + (weight or 1)
		bins[key].sumR = bins[key].sumR + px[1] * (weight or 1)
		bins[key].sumG = bins[key].sumG + px[2] * (weight or 1)
		bins[key].sumB = bins[key].sumB + px[3] * (weight or 1)
	end

	for c = 1, cols do
		addSample(rawRgb[1][c], 1.0)
		addSample(rawRgb[rows][c], 1.0)
	end
	for r = 2, rows - 1 do
		addSample(rawRgb[r][1], 1.0)
		addSample(rawRgb[r][cols], 1.0)
	end

	local best = nil
	for _, b in pairs(bins) do
		if not best or b.w > best.w then
			best = b
		end
	end

	if best and best.w > 0 then
		return best.sumR / best.w, best.sumG / best.w, best.sumB / best.w
	end
	return 210, 210, 210
end

local function extractForegroundMask(rawRgb, rows, cols)
	local bgR, bgG, bgB = estimateBackgroundColor(rawRgb, rows, cols)

	local mask = {}
	for r = 1, rows do
		mask[r] = {}
		for c = 1, cols do
			local px = rawRgb[r][c]
			local pr, pg, pb = px[1], px[2], px[3]
			local sat = math.max(pr, pg, pb) - math.min(pr, pg, pb)
			local distBg = colorDist(pr, pg, pb, bgR, bgG, bgB)
			mask[r][c] = (distBg >= 34) or (sat >= 30)
		end
	end

	local visited = {}
	for r = 1, rows do
		visited[r] = {}
	end

	local cleanMask = {}
	for r = 1, rows do
		cleanMask[r] = {}
	end

	local dirs = {
		{ -1, 0 }, { 1, 0 }, { 0, -1 }, { 0, 1 }
	}

	for r = 1, rows do
		for c = 1, cols do
			if mask[r][c] and not visited[r][c] then
				local queue = { { r, c } }
				local qIdx = 1
				visited[r][c] = true

				while qIdx <= #queue do
					local curr = queue[qIdx]
					qIdx = qIdx + 1
					local cr, cc = curr[1], curr[2]
					for _, d in ipairs(dirs) do
						local nr, nc = cr + d[1], cc + d[2]
						if nr >= 1 and nr <= rows and nc >= 1 and nc <= cols then
							if mask[nr][nc] and not visited[nr][nc] then
								visited[nr][nc] = true
								table.insert(queue, { nr, nc })
							end
						end
					end
				end

				if #queue >= 3 then
					for _, pt in ipairs(queue) do
						cleanMask[pt[1]][pt[2]] = true
					end
				end
			end
		end
	end

	return cleanMask
end

local function fitAspectRatioBounds(srcW, srcH, maxRows, maxCols, scaleFactor)
	local ratio = math.clamp(srcW / math.max(srcH, 1), 0.3, 3.0)
	local maxH = math.max(4, math.floor(maxRows * scaleFactor + 0.5))
	local maxW = math.max(4, math.floor(maxCols * scaleFactor + 0.5))

	local targetH = maxH
	local targetW = math.floor(targetH * ratio + 0.5)

	if targetW > maxW then
		targetW = maxW
		targetH = math.max(4, math.floor(targetW / math.max(ratio, 0.01) + 0.5))
	end

	return math.min(targetH, maxRows), math.min(targetW, maxCols)
end

local function buildStyledColorGrid(rawRgb, styleMode, srcW, srcH, alphaGrid)
	local vividRgb = enhanceColorGrid(rawRgb, ROWS, COLS, 1.10)
	local grid = {}
	local useAlpha = type(alphaGrid) == "table"

	for r = 1, ROWS do
		grid[r] = {}
		for c = 1, COLS do
			local px = vividRgb[r][c]
			local color = Color3.fromRGB(clampByte(px[1]), clampByte(px[2]), clampByte(px[3]))
			local alpha = useAlpha and tonumber(alphaGrid[r] and alphaGrid[r][c]) or 255
			local visible = (not useAlpha) or (alpha and alpha >= 128)

			if styleMode == 3 then
				-- Transparent foreground: nil pixels are deliberately skipped by the drawing loop.
				grid[r][c] = visible and color or nil
			elseif styleMode == 5 then
				-- Server mode 3 already turns the detected background black.
				grid[r][c] = color
			elseif styleMode == 4 then
				grid[r][c] = color
			else
				local background = (styleMode == 2)
					and Color3.fromRGB(255, 255, 255)
					or Color3.fromRGB(0, 0, 0)
				grid[r][c] = visible and color or background
			end
		end
	end

	return grid
end

local function fetchImageMatrixFromApi(apiBase, imageUrl, styleMode)
	local cleanBase = string.gsub(apiBase or "", "%s+$", "")
	cleanBase = string.gsub(cleanBase, "/+$", "")

	local cleanImgUrl = string.gsub(imageUrl or "", "^%s+", "")
	cleanImgUrl = string.gsub(cleanImgUrl, "%s+$", "")

	if cleanBase == "" then
		return nil, "رابط سيرفر Render فارغ."
	end
	if cleanImgUrl == "" then
		return nil, "ضع رابط الصورة المباشر أولاً."
	end
	if not (string.sub(cleanImgUrl, 1, 8) == "https://" or string.sub(cleanImgUrl, 1, 7) == "http://") then
		return nil, "يجب أن يبدأ رابط الصورة بـ http:// أو https://"
	end

	local apiMode = "1"
	if styleMode == 1 or styleMode == 2 or styleMode == 3 then
		apiMode = "2"
	elseif styleMode == 5 then
		apiMode = "3"
	end
	local endpoint = cleanBase .. "/convert?url=" .. urlEncode(cleanImgUrl) .. "&mode=" .. apiMode

	local bodyText, err = httpGetText(endpoint)
	if not bodyText then
		return nil, err
	end

	local decodeOk, decoded = pcall(function()
		return HttpService:JSONDecode(bodyText)
	end)
	if not decodeOk or type(decoded) ~= "table" then
		return nil, "تعذر قراءة رد السيرفر كـ JSON."
	end

	if not decoded.ok then
		return nil, "السيرفر: " .. tostring(decoded.error or "رفض معالجة الصورة.")
	end

	if type(decoded.matrix) ~= "table" or #decoded.matrix < ROWS then
		return nil, "مصفوفة الألوان غير مكتملة."
	end

	local rawRgb = {}
	for r = 1, ROWS do
		local srcRow = decoded.matrix[r]
		if type(srcRow) ~= "table" or #srcRow < COLS then
			return nil, "صف ناقص عند الصف " .. tostring(r)
		end
		rawRgb[r] = {}
		for c = 1, COLS do
			local rgb = srcRow[c]
			if type(rgb) == "table" and #rgb >= 3 then
				rawRgb[r][c] = {
					math.clamp(tonumber(rgb[1]) or 0, 0, 255),
					math.clamp(tonumber(rgb[2]) or 0, 0, 255),
					math.clamp(tonumber(rgb[3]) or 0, 0, 255)
				}
			else
				rawRgb[r][c] = { 255, 255, 255 }
			end
		end
	end

	local alphaGrid = nil
	if type(decoded.alpha_matrix) == "table" and #decoded.alpha_matrix >= ROWS then
		alphaGrid = {}
		for r = 1, ROWS do
			local aRow = decoded.alpha_matrix[r]
			if type(aRow) == "table" and #aRow >= COLS then
				alphaGrid[r] = {}
				for c = 1, COLS do
					alphaGrid[r][c] = math.clamp(tonumber(aRow[c]) or 255, 0, 255)
				end
			end
		end
	end

	local imgW = tonumber(decoded.width or decoded.origWidth) or COLS
	local imgH = tonumber(decoded.height or decoded.origHeight) or ROWS

	return buildStyledColorGrid(rawRgb, styleMode, imgW, imgH, alphaGrid), nil
end

-- ==========================================
-- 4. مكتبة الرسومات المصنفة (42 × 66)
-- ==========================================
local DRAWING_CATALOG = {
	{
		category = "القلوب",
		name = "القلب الأحمر الكلاسيكي",
		scale = 2,
		palette = {
			["#"] = Color3.fromRGB(25, 25, 30),
			["R"] = Color3.fromRGB(235, 45, 70),
			["L"] = Color3.fromRGB(255, 130, 150)
		},
		art = {
			"  ###   ###  ",
			" #RR#  #RR#  ",
			"#LRRR##RRRR# ",
			"#RRRRRRRRRRR#",
			"#RRRRRRRRRRR#",
			" #RRRRRRRRR# ",
			"  #RRRRRRR#  ",
			"   #RRRRR#   ",
			"    #RRR#    ",
			"     #R#     ",
			"      #      "
		}
	},
	{
		category = "الرموز",
		name = "تاج ملكي فخم",
		scale = 2,
		palette = {
			["#"] = Color3.fromRGB(45, 30, 8),
			["G"] = Color3.fromRGB(250, 195, 45),
			["L"] = Color3.fromRGB(255, 238, 130),
			["R"] = Color3.fromRGB(220, 45, 75),
			["C"] = Color3.fromRGB(65, 210, 255),
			["E"] = Color3.fromRGB(55, 200, 110)
		},
		art = {
			"  #       #       #  ",
			" #L#     #L#     #L# ",
			" #G#  #  #G#  #  #G# ",
			" #GG##G##GGG##G##GG# ",
			" #GGGGGGGGGGGGGGGGGG#",
			" #GGGLGGGGGRGGGGGLGG#",
			" #GG#C#GGG#R#GGG#E#G#",
			" #GGGGGGGGGGGGGGGGGG#",
			" #LLLLLLLLLLLLLLLLLL#",
			"  ################## "
		}
	},
	{
		category = "الطبيعة",
		name = "غروب وشاطئ بحر",
		scale = 2,
		palette = {
			["#"] = Color3.fromRGB(22, 24, 38),
			["M"] = Color3.fromRGB(255, 110, 75),
			["Y"] = Color3.fromRGB(255, 210, 85),
			["P"] = Color3.fromRGB(145, 70, 155),
			["B"] = Color3.fromRGB(38, 125, 205),
			["C"] = Color3.fromRGB(85, 195, 245),
			["S"] = Color3.fromRGB(238, 205, 145)
		},
		art = {
			"PPPPPPPPPPPPPPPPPPPPPP",
			"MMMMMMMMMMMMMMMMMMMMMM",
			"MMMMMMMYYYYYYYMMMMMMMM",
			"MMMMMMYYYYYYYYYMMMMMMM",
			"MMMMMMYYYYYYYYYMMMMMMM",
			"BBBBBBBYYYYYYYBBBBBBBB",
			"BBBBBBBBBBBBBBBBBBBBBB",
			"BBCCCCBBBBBBBBCCCCBBBB",
			"BBBBBBBBBBBBBBBBBBBBBB",
			"SSSSSSSSSSSSSSSSSSSSSS",
			"SSSSS#SSSSSSSSSS#SSSSS"
		}
	},
	{
		category = "الرسومات الخيالية",
		name = "سيف مضيء",
		scale = 2,
		palette = {
			["#"] = Color3.fromRGB(24, 28, 38),
			["B"] = Color3.fromRGB(85, 195, 255),
			["W"] = Color3.fromRGB(225, 248, 255),
			["G"] = Color3.fromRGB(245, 190, 50),
			["D"] = Color3.fromRGB(120, 72, 40)
		},
		art = {
			"     #     ",
			"    #W#    ",
			"    #WB#   ",
			"    #WB#   ",
			"    #WB#   ",
			"    #WB#   ",
			"    #WB#   ",
			"  #########",
			"  #GGGGGGG#",
			"    #DDD#  ",
			"    #DDD#  ",
			"     ###   "
		}
	}
}

local CATEGORY_ORDER = {
	"القلوب",
	"الرموز",
	"الطبيعة",
	"الرسومات الخيالية"
}

local function buildSpriteColorGrid(sprite, styleMode)
	local scale = sprite.scale or 2
	local artRows = sprite.art
	local artH = #artRows
	local artW = #artRows[1]

	local scaledH = math.min(artH * scale, ROWS)
	local scaledW = math.min(artW * scale, COLS)
	local startR = math.floor((ROWS - scaledH) * 0.5) + 1
	local startC = math.floor((COLS - scaledW) * 0.5) + 1

	if styleMode == 3 then
		local grid = {}
		for r = 1, ROWS do
			grid[r] = {}
		end

		for ar = 1, artH do
			local line = artRows[ar]
			for ac = 1, #line do
				local ch = string.sub(line, ac, ac)
				local col = sprite.palette[ch]
				if col then
					for sr = 0, scale - 1 do
						for sc = 0, scale - 1 do
							local outR = startR + (ar - 1) * scale + sr
							local outC = startC + (ac - 1) * scale + sc
							if outR >= 1 and outR <= ROWS and outC >= 1 and outC <= COLS then
								grid[outR][outC] = col
							end
						end
					end
				end
			end
		end
		return grid
	end

	local bgColor = (styleMode == 2)
		and Color3.fromRGB(255, 255, 255)
		or Color3.fromRGB(0, 0, 0)

	local grid = {}
	for r = 1, ROWS do
		grid[r] = {}
		for c = 1, COLS do
			grid[r][c] = bgColor
		end
	end

	for ar = 1, artH do
		local line = artRows[ar]
		for ac = 1, #line do
			local ch = string.sub(line, ac, ac)
			local col = sprite.palette[ch]
			if col then
				for sr = 0, scale - 1 do
					for sc = 0, scale - 1 do
						local outR = startR + (ar - 1) * scale + sr
						local outC = startC + (ac - 1) * scale + sc
						if outR >= 1 and outR <= ROWS and outC >= 1 and outC <= COLS then
							grid[outR][outC] = col
						end
					end
				end
			end
		end
	end

	return grid
end

-- ==========================================
-- 5. محرك الرسم + مراقبة الجلوس والاستئناف من نفس النقطة
-- ==========================================
local drawThread = nil
local isPaused = false
local isStopped = false
local drawGeneration = 0

local activeColorGrid = nil
local activeSourceName = ""
local nextRow = 1
local nextCol = 1
local totalPaintedSoFar = 0
local currentStepDelay = 0
local MAX_DELAY = 0.05
local currentStyleMode = 1
local statusLabel = nil

local function cancelWorkerOnly()
	drawGeneration = drawGeneration + 1
	if drawThread then
		task.cancel(drawThread)
		drawThread = nil
	end
end

local function clearSavedSession()
	activeColorGrid = nil
	activeSourceName = ""
	nextRow = 1
	nextCol = 1
	totalPaintedSoFar = 0
	isPaused = false
	isStopped = false
	currentBoundSeat = nil
	currentBoundBoardKey = nil
end

local function setStatus(text, isError)
	if statusLabel then
		statusLabel.Text = "الحالة: " .. tostring(text)
		statusLabel.TextColor3 = isError and Color3.fromRGB(255, 110, 110) or Color3.fromRGB(120, 220, 160)
	end
end

local function handleSeatChange()
	local newSeat = getSeatedSeat()
	if not newSeat then
		if drawThread or activeColorGrid then
			isStopped = true
			isPaused = false
			cancelWorkerOnly()
			clearSavedSession()
			setStatus("تم إيقاف الرسم فوراً لأنك غادرت المقعد.", true)
		end
		return
	end

	local _, newBoardKey, err = resolveBoardFromSeat(newSeat)
	if currentBoundSeat and (newSeat ~= currentBoundSeat or (newBoardKey and currentBoundBoardKey and newBoardKey ~= currentBoundBoardKey)) then
		isStopped = true
		isPaused = false
		cancelWorkerOnly()
		clearSavedSession()
		setStatus("تم تغيير المقعد؛ تم إلغاء الجلسة السابقة لحماية اللوحة. اختر الرسمة على اللوحة الجديدة.", false)
	elseif not currentBoundSeat and not err then
		currentBoundSeat = newSeat
		currentBoundBoardKey = newBoardKey
		setStatus("تم التعرف على المقعد واللوحة المرتبطة به.", false)
	end
end

local function hookHumanoidSeatEvents(char)
	if not char then return end
	local hum = char:FindFirstChildOfClass("Humanoid") or char:WaitForChild("Humanoid", 5)
	if not hum then return end

	hum:GetPropertyChangedSignal("SeatPart"):Connect(handleSeatChange)
	hum.Seated:Connect(function()
		task.defer(handleSeatChange)
	end)
end

player.CharacterAdded:Connect(function(char)
	clearSavedSession()
	hookHumanoidSeatEvents(char)
end)

if player.Character then
	hookHumanoidSeatEvents(player.Character)
end

-- ==========================================
-- 6. الواجهة الرسومية + قائمة اختيار الرسومات
-- ==========================================
local FULL_SIZE = UDim2.new(0, 390, 0, 360)
local MIN_SIZE = UDim2.new(0, 230, 0, 36)
local isMinimized = false

local screenGui = Instance.new("ScreenGui")
screenGui.Name = "PixelBoardControllerGui"
screenGui.ResetOnSpawn = false
screenGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
screenGui.Parent = playerGui

local mainFrame = Instance.new("Frame")
mainFrame.Name = "MainFrame"
mainFrame.Size = FULL_SIZE
mainFrame.Position = UDim2.new(0.5, -195, 0.5, -180)
mainFrame.BackgroundColor3 = Color3.fromRGB(22, 24, 30)
mainFrame.BorderSizePixel = 0
mainFrame.Active = true
mainFrame.Draggable = true
mainFrame.Parent = screenGui

local corner = Instance.new("UICorner")
corner.CornerRadius = UDim.new(0, 10)
corner.Parent = mainFrame

local titleBar = Instance.new("TextLabel")
titleBar.Size = UDim2.new(1, -72, 0, 34)
titleBar.Position = UDim2.new(0, 12, 0, 0)
titleBar.BackgroundTransparency = 1
titleBar.Text = "رسم اللوحة (42×66) - Delta"
titleBar.TextColor3 = Color3.fromRGB(245, 247, 250)
titleBar.TextXAlignment = Enum.TextXAlignment.Left
titleBar.Font = Enum.Font.GothamBold
titleBar.TextSize = 13
titleBar.Parent = mainFrame

local minimizeButton = Instance.new("TextButton")
minimizeButton.Size = UDim2.new(0, 28, 0, 28)
minimizeButton.Position = UDim2.new(1, -64, 0, 3)
minimizeButton.BackgroundColor3 = Color3.fromRGB(70, 78, 94)
minimizeButton.Text = "-"
minimizeButton.TextColor3 = Color3.new(1, 1, 1)
minimizeButton.Font = Enum.Font.GothamBold
minimizeButton.TextSize = 16
minimizeButton.Parent = mainFrame
Instance.new("UICorner", minimizeButton).CornerRadius = UDim.new(0, 6)

local closeButton = Instance.new("TextButton")
closeButton.Size = UDim2.new(0, 28, 0, 28)
closeButton.Position = UDim2.new(1, -32, 0, 3)
closeButton.BackgroundColor3 = Color3.fromRGB(185, 52, 52)
closeButton.Text = "X"
closeButton.TextColor3 = Color3.new(1, 1, 1)
closeButton.Font = Enum.Font.GothamBold
closeButton.TextSize = 13
closeButton.Parent = mainFrame
Instance.new("UICorner", closeButton).CornerRadius = UDim.new(0, 6)

local bodyContainer = Instance.new("Frame")
bodyContainer.Name = "BodyContainer"
bodyContainer.Size = UDim2.new(1, 0, 1, -36)
bodyContainer.Position = UDim2.new(0, 0, 0, 36)
bodyContainer.BackgroundTransparency = 1
bodyContainer.Parent = mainFrame

local apiBox = Instance.new("TextBox")
apiBox.Size = UDim2.new(1, -24, 0, 26)
apiBox.Position = UDim2.new(0, 12, 0, 2)
apiBox.BackgroundColor3 = Color3.fromRGB(30, 33, 42)
apiBox.TextColor3 = Color3.fromRGB(180, 220, 255)
apiBox.PlaceholderText = "رابط سيرفر Render (مثال: https://xxx.onrender.com)"
apiBox.PlaceholderColor3 = Color3.fromRGB(130, 138, 155)
apiBox.Text = DEFAULT_API_BASE
apiBox.ClearTextOnFocus = false
apiBox.TextXAlignment = Enum.TextXAlignment.Left
apiBox.Font = Enum.Font.Code
apiBox.TextSize = 11
apiBox.Parent = bodyContainer
Instance.new("UICorner", apiBox).CornerRadius = UDim.new(0, 6)

local urlBox = Instance.new("TextBox")
urlBox.Size = UDim2.new(1, -24, 0, 28)
urlBox.Position = UDim2.new(0, 12, 0, 33)
urlBox.BackgroundColor3 = Color3.fromRGB(34, 37, 46)
urlBox.TextColor3 = Color3.fromRGB(255, 255, 255)
urlBox.PlaceholderText = "ضع رابط الصورة المباشر هنا (https://...)"
urlBox.PlaceholderColor3 = Color3.fromRGB(145, 152, 168)
urlBox.Text = ""
urlBox.ClearTextOnFocus = false
urlBox.TextXAlignment = Enum.TextXAlignment.Left
urlBox.Font = Enum.Font.Code
urlBox.TextSize = 12
urlBox.Parent = bodyContainer
Instance.new("UICorner", urlBox).CornerRadius = UDim.new(0, 6)

local drawUrlButton = Instance.new("TextButton")
drawUrlButton.Size = UDim2.new(0.48, -14, 0, 30)
drawUrlButton.Position = UDim2.new(0, 12, 0, 67)
drawUrlButton.BackgroundColor3 = Color3.fromRGB(46, 125, 215)
drawUrlButton.Text = "ارسم الصورة"
drawUrlButton.TextColor3 = Color3.new(1, 1, 1)
drawUrlButton.Font = Enum.Font.GothamBold
drawUrlButton.TextSize = 13
drawUrlButton.Parent = bodyContainer
Instance.new("UICorner", drawUrlButton).CornerRadius = UDim.new(0, 6)

local catalogButton = Instance.new("TextButton")
catalogButton.Size = UDim2.new(0.48, -14, 0, 30)
catalogButton.Position = UDim2.new(0.52, 2, 0, 67)
catalogButton.BackgroundColor3 = Color3.fromRGB(38, 155, 105)
catalogButton.Text = "قائمة الرسومات"
catalogButton.TextColor3 = Color3.new(1, 1, 1)
catalogButton.Font = Enum.Font.GothamBold
catalogButton.TextSize = 13
catalogButton.Parent = bodyContainer
Instance.new("UICorner", catalogButton).CornerRadius = UDim.new(0, 6)

local pauseButton = Instance.new("TextButton")
pauseButton.Size = UDim2.new(0.48, -14, 0, 28)
pauseButton.Position = UDim2.new(0, 12, 0, 103)
pauseButton.BackgroundColor3 = Color3.fromRGB(95, 102, 118)
pauseButton.Text = "إيقاف مؤقت / استئناف"
pauseButton.TextColor3 = Color3.new(1, 1, 1)
pauseButton.Font = Enum.Font.GothamSemibold
pauseButton.TextSize = 12
pauseButton.Parent = bodyContainer
Instance.new("UICorner", pauseButton).CornerRadius = UDim.new(0, 6)

local stopButton = Instance.new("TextButton")
stopButton.Size = UDim2.new(0.48, -14, 0, 28)
stopButton.Position = UDim2.new(0.52, 2, 0, 103)
stopButton.BackgroundColor3 = Color3.fromRGB(155, 65, 65)
stopButton.Text = "إيقاف الرسم"
stopButton.TextColor3 = Color3.new(1, 1, 1)
stopButton.Font = Enum.Font.GothamSemibold
stopButton.TextSize = 12
stopButton.Parent = bodyContainer
Instance.new("UICorner", stopButton).CornerRadius = UDim.new(0, 6)

local styleModeBtn = Instance.new("TextButton")
styleModeBtn.Size = UDim2.new(1, -24, 0, 26)
styleModeBtn.Position = UDim2.new(0, 12, 0, 137)
styleModeBtn.BackgroundColor3 = Color3.fromRGB(48, 52, 68)
styleModeBtn.Text = "وضع الرسم: خلفية سوداء والرسمة في المنتصف"
styleModeBtn.TextColor3 = Color3.new(1, 1, 1)
styleModeBtn.Font = Enum.Font.GothamBold
styleModeBtn.TextSize = 11
styleModeBtn.Parent = bodyContainer
Instance.new("UICorner", styleModeBtn).CornerRadius = UDim.new(0, 6)

local speedLabel = Instance.new("TextLabel")
speedLabel.Size = UDim2.new(1, -24, 0, 18)
speedLabel.Position = UDim2.new(0, 12, 0, 169)
speedLabel.BackgroundTransparency = 1
speedLabel.Text = "السرعة / التأخير: 0.000s"
speedLabel.TextColor3 = Color3.fromRGB(195, 202, 215)
speedLabel.TextXAlignment = Enum.TextXAlignment.Left
speedLabel.Font = Enum.Font.GothamBold
speedLabel.TextSize = 12
speedLabel.Parent = bodyContainer

local sliderTrack = Instance.new("Frame")
sliderTrack.Size = UDim2.new(1, -24, 0, 16)
sliderTrack.Position = UDim2.new(0, 12, 0, 191)
sliderTrack.BackgroundColor3 = Color3.fromRGB(36, 40, 52)
sliderTrack.BorderSizePixel = 0
sliderTrack.Active = true
sliderTrack.Parent = bodyContainer
Instance.new("UICorner", sliderTrack).CornerRadius = UDim.new(1, 0)

local sliderFill = Instance.new("Frame")
sliderFill.Size = UDim2.new(0, 0, 1, 0)
sliderFill.BackgroundColor3 = Color3.fromRGB(56, 142, 232)
sliderFill.BorderSizePixel = 0
sliderFill.Parent = sliderTrack
Instance.new("UICorner", sliderFill).CornerRadius = UDim.new(1, 0)

local sliderKnob = Instance.new("Frame")
sliderKnob.Size = UDim2.new(0, 20, 0, 22)
sliderKnob.Position = UDim2.new(0, -10, 0.5, -11)
sliderKnob.BackgroundColor3 = Color3.fromRGB(245, 248, 255)
sliderKnob.BorderSizePixel = 0
sliderKnob.Parent = sliderTrack
Instance.new("UICorner", sliderKnob).CornerRadius = UDim.new(1, 0)

local isDraggingSlider = false

local function updateSliderFromX(inputX)
	local absPos = sliderTrack.AbsolutePosition.X
	local absSize = sliderTrack.AbsoluteSize.X
	if absSize <= 0 then return end
	local ratio = math.clamp((inputX - absPos) / absSize, 0, 1)
	local snapped = math.floor((ratio * MAX_DELAY) * 1000 + 0.5) / 1000
	snapped = math.clamp(snapped, 0, MAX_DELAY)
	local finalRatio = snapped / MAX_DELAY
	currentStepDelay = snapped
	sliderFill.Size = UDim2.new(finalRatio, 0, 1, 0)
	sliderKnob.Position = UDim2.new(finalRatio, -10, 0.5, -11)
	speedLabel.Text = string.format("السرعة / التأخير: %.3fs", snapped)
end

sliderTrack.InputBegan:Connect(function(input)
	if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
		isDraggingSlider = true
		mainFrame.Draggable = false
		updateSliderFromX(input.Position.X)
	end
end)

sliderKnob.InputBegan:Connect(function(input)
	if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
		isDraggingSlider = true
		mainFrame.Draggable = false
		updateSliderFromX(input.Position.X)
	end
end)

UserInputService.InputChanged:Connect(function(input)
	if isDraggingSlider and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then
		updateSliderFromX(input.Position.X)
	end
end)

UserInputService.InputEnded:Connect(function(input)
	if isDraggingSlider and (input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch) then
		isDraggingSlider = false
		mainFrame.Draggable = true
	end
end)

statusLabel = Instance.new("TextLabel")
statusLabel.Size = UDim2.new(1, -24, 0, 62)
statusLabel.Position = UDim2.new(0, 12, 0, 215)
statusLabel.BackgroundTransparency = 1
statusLabel.Text = "الحالة: اجلس على مقعد مرتبط بلوحة رسم للبدء"
statusLabel.TextColor3 = Color3.fromRGB(120, 220, 160)
statusLabel.TextXAlignment = Enum.TextXAlignment.Left
statusLabel.TextWrapped = true
statusLabel.Font = Enum.Font.GothamSemibold
statusLabel.TextSize = 12
statusLabel.Parent = bodyContainer

local pickerFrame = Instance.new("Frame")
pickerFrame.Name = "DrawingPickerFrame"
pickerFrame.Size = UDim2.new(0, 320, 0, 380)
pickerFrame.Position = UDim2.new(0.5, 210, 0.5, -190)
pickerFrame.BackgroundColor3 = Color3.fromRGB(20, 22, 28)
pickerFrame.BorderSizePixel = 0
pickerFrame.Visible = false
pickerFrame.Active = true
pickerFrame.Draggable = true
pickerFrame.Parent = screenGui
Instance.new("UICorner", pickerFrame).CornerRadius = UDim.new(0, 10)

local pickerHeader = Instance.new("TextLabel")
pickerHeader.Size = UDim2.new(1, -46, 0, 34)
pickerHeader.Position = UDim2.new(0, 12, 0, 0)
pickerHeader.BackgroundTransparency = 1
pickerHeader.Text = "قائمة الرسومات (اختر رسمة)"
pickerHeader.TextColor3 = Color3.fromRGB(245, 247, 250)
pickerHeader.TextXAlignment = Enum.TextXAlignment.Left
pickerHeader.Font = Enum.Font.GothamBold
pickerHeader.TextSize = 13
pickerHeader.Parent = pickerFrame

local closePickerBtn = Instance.new("TextButton")
closePickerBtn.Size = UDim2.new(0, 28, 0, 28)
closePickerBtn.Position = UDim2.new(1, -34, 0, 3)
closePickerBtn.BackgroundColor3 = Color3.fromRGB(185, 52, 52)
closePickerBtn.Text = "X"
closePickerBtn.TextColor3 = Color3.new(1, 1, 1)
closePickerBtn.Font = Enum.Font.GothamBold
closePickerBtn.TextSize = 12
closePickerBtn.Parent = pickerFrame
Instance.new("UICorner", closePickerBtn).CornerRadius = UDim.new(0, 6)

local catalogSearchBox = Instance.new("TextBox")
catalogSearchBox.Size = UDim2.new(0.58, -10, 0, 28)
catalogSearchBox.Position = UDim2.new(0, 8, 0, 38)
catalogSearchBox.BackgroundColor3 = Color3.fromRGB(34, 38, 48)
catalogSearchBox.TextColor3 = Color3.new(1, 1, 1)
catalogSearchBox.PlaceholderText = "بحث (بالإنجليزية)"
catalogSearchBox.Text = ""
catalogSearchBox.ClearTextOnFocus = false
catalogSearchBox.Font = Enum.Font.Gotham
catalogSearchBox.TextSize = 11
catalogSearchBox.Parent = pickerFrame
Instance.new("UICorner", catalogSearchBox).CornerRadius = UDim.new(0, 6)

local catalogCategoryBox = Instance.new("TextBox")
catalogCategoryBox.Size = UDim2.new(0.42, -10, 0, 28)
catalogCategoryBox.Position = UDim2.new(0.58, 2, 0, 38)
catalogCategoryBox.BackgroundColor3 = Color3.fromRGB(34, 38, 48)
catalogCategoryBox.TextColor3 = Color3.new(1, 1, 1)
catalogCategoryBox.PlaceholderText = "الفئة مثل neko"
catalogCategoryBox.Text = "neko"
catalogCategoryBox.ClearTextOnFocus = false
catalogCategoryBox.Font = Enum.Font.Gotham
catalogCategoryBox.TextSize = 11
catalogCategoryBox.Parent = pickerFrame
Instance.new("UICorner", catalogCategoryBox).CornerRadius = UDim.new(0, 6)

local catalogSearchButton = Instance.new("TextButton")
catalogSearchButton.Size = UDim2.new(0.48, -10, 0, 26)
catalogSearchButton.Position = UDim2.new(0, 8, 0, 69)
catalogSearchButton.BackgroundColor3 = Color3.fromRGB(46, 125, 215)
catalogSearchButton.Text = "بحث"
catalogSearchButton.TextColor3 = Color3.new(1, 1, 1)
catalogSearchButton.Font = Enum.Font.GothamBold
catalogSearchButton.TextSize = 11
catalogSearchButton.Parent = pickerFrame
Instance.new("UICorner", catalogSearchButton).CornerRadius = UDim.new(0, 6)

local catalogLoadButton = Instance.new("TextButton")
catalogLoadButton.Size = UDim2.new(0.48, -10, 0, 26)
catalogLoadButton.Position = UDim2.new(0.52, 2, 0, 69)
catalogLoadButton.BackgroundColor3 = Color3.fromRGB(38, 145, 100)
catalogLoadButton.Text = "تحميل الفئة"
catalogLoadButton.TextColor3 = Color3.new(1, 1, 1)
catalogLoadButton.Font = Enum.Font.GothamBold
catalogLoadButton.TextSize = 11
catalogLoadButton.Parent = pickerFrame
Instance.new("UICorner", catalogLoadButton).CornerRadius = UDim.new(0, 6)

local scrollList = Instance.new("ScrollingFrame")
scrollList.Size = UDim2.new(1, -16, 1, -132)
scrollList.Position = UDim2.new(0, 8, 0, 100)
scrollList.BackgroundColor3 = Color3.fromRGB(27, 30, 38)
scrollList.BorderSizePixel = 0
scrollList.ScrollBarThickness = 5
scrollList.AutomaticCanvasSize = Enum.AutomaticSize.Y
scrollList.CanvasSize = UDim2.new(0, 0, 0, 0)
scrollList.Parent = pickerFrame
Instance.new("UICorner", scrollList).CornerRadius = UDim.new(0, 8)

local catalogMoreButton = Instance.new("TextButton")
catalogMoreButton.Size = UDim2.new(1, -16, 0, 25)
catalogMoreButton.Position = UDim2.new(0, 8, 1, -28)
catalogMoreButton.BackgroundColor3 = Color3.fromRGB(65, 75, 95)
catalogMoreButton.Text = "تحميل 20 نتيجة إضافية"
catalogMoreButton.TextColor3 = Color3.new(1, 1, 1)
catalogMoreButton.Font = Enum.Font.GothamBold
catalogMoreButton.TextSize = 11
catalogMoreButton.Parent = pickerFrame
Instance.new("UICorner", catalogMoreButton).CornerRadius = UDim.new(0, 6)

local listLayout = Instance.new("UIListLayout")
listLayout.Padding = UDim.new(0, 6)
listLayout.SortOrder = Enum.SortOrder.LayoutOrder
listLayout.Parent = scrollList

local listPad = Instance.new("UIPadding")
listPad.PaddingTop = UDim.new(0, 6)
listPad.PaddingBottom = UDim.new(0, 8)
listPad.PaddingLeft = UDim.new(0, 6)
listPad.PaddingRight = UDim.new(0, 6)
listPad.Parent = scrollList

local function buildMiniPreview(parent, sprite)
	local art = sprite.art
	local h = #art
	local w = #art[1]

	local previewBox = Instance.new("Frame")
	previewBox.Size = UDim2.new(0, 44, 0, 36)
	previewBox.BackgroundColor3 = Color3.fromRGB(16, 18, 24)
	previewBox.BorderSizePixel = 0
	previewBox.Parent = parent
	Instance.new("UICorner", previewBox).CornerRadius = UDim.new(0, 5)

	local cellW = math.max(1, math.floor(38 / w))
	local cellH = math.max(1, math.floor(30 / h))
	local cellSize = math.max(1, math.min(cellW, cellH))
	local gridW = cellSize * w
	local gridH = cellSize * h
	local offsetX = math.floor((44 - gridW) * 0.5)
	local offsetY = math.floor((36 - gridH) * 0.5)

	for r = 1, h do
		local line = art[r]
		for c = 1, #line do
			local ch = string.sub(line, c, c)
			local col = sprite.palette[ch]
			if col then
				local pxFrame = Instance.new("Frame")
				pxFrame.Size = UDim2.new(0, cellSize, 0, cellSize)
				pxFrame.Position = UDim2.new(0, offsetX + (c - 1) * cellSize, 0, offsetY + (r - 1) * cellSize)
				pxFrame.BackgroundColor3 = col
				pxFrame.BorderSizePixel = 0
				pxFrame.Parent = previewBox
			end
		end
	end
end

local function runDrawingLoop(startR, startC)
	cancelWorkerOnly()

	local seatedSeat = getSeatedSeat()
	if not seatedSeat then
		return false, "لا يمكنك بدء الرسم لأنك لست جالساً على مقعد."
	end

	local grid, boardKey, err = collectSeatedPixelParts()
	if not grid then
		return false, err
	end

	if not activeColorGrid then
		return false, "لا توجد رسمة محفوظة للاستئناف."
	end

	currentBoundSeat = seatedSeat
	currentBoundBoardKey = boardKey

	drawGeneration = drawGeneration + 1
	local myGen = drawGeneration
	isPaused = false
	isStopped = false

	drawThread = task.spawn(function()
		local rStart = math.clamp(startR or 1, 1, ROWS)
		local cStart = math.clamp(startC or 1, 1, COLS)

		for r = rStart, ROWS do
			local cInit = (r == rStart) and cStart or 1
			for c = cInit, COLS do
				if myGen ~= drawGeneration then
					return
				end

				local liveSeat = getSeatedSeat()
				if not liveSeat or liveSeat ~= currentBoundSeat then
					isStopped = true
					isPaused = false
					drawThread = nil
					clearSavedSession()
					setStatus("تم إيقاف الرسم فوراً لأنك غادرت المقعد المرتبط باللوحة.", true)
					return
				end

				nextRow = r
				nextCol = c

				while isPaused do
					if myGen ~= drawGeneration then
						return
					end
					if getSeatedSeat() ~= currentBoundSeat then
						isStopped = true
						isPaused = false
						drawThread = nil
						clearSavedSession()
						setStatus("تم إلغاء الجلسة لأنك غادرت المقعد.", true)
						return
					end
					task.wait(0.1)
				end

				if isStopped then
					return
				end

				local targetPart = grid[r] and grid[r][c]
				local targetColor = activeColorGrid[r] and activeColorGrid[r][c]
				if targetPart and targetColor then
					local okPaint, reason = paintPixel(targetPart, targetColor, currentBoundSeat, currentBoundBoardKey)
					if okPaint then
						totalPaintedSoFar = totalPaintedSoFar + 1
					elseif reason == "SEAT_LEFT" then
						isStopped = true
						isPaused = false
						drawThread = nil
						clearSavedSession()
						setStatus("تم إيقاف الرسم فوراً لأنك غادرت المقعد.", true)
						return
					end
				end

				if c < COLS then
					nextRow = r
					nextCol = c + 1
				elseif r < ROWS then
					nextRow = r + 1
					nextCol = 1
				else
					nextRow = ROWS + 1
					nextCol = 1
				end

				if currentStepDelay > 0 then
					task.wait(currentStepDelay)
				elseif totalPaintedSoFar % 60 == 0 then
					RunService.Heartbeat:Wait()
				end
			end
		end

		if myGen == drawGeneration then
			drawThread = nil
			local finishedCount = totalPaintedSoFar
			clearSavedSession()
			setStatus("اكتمل الرسم (" .. tostring(finishedCount) .. " بكسل).", false)
		end
	end)

	return true, nil
end

local function startNewDrawing(colorGrid, sourceName)
	local seatedSeat = getSeatedSeat()
	if not seatedSeat then
		setStatus("لا يمكنك بدء الرسم لأنك لست جالساً على مقعد مرتبط بلوحة.", true)
		return
	end

	local _, boardKey, err = resolveBoardFromSeat(seatedSeat)
	if not boardKey then
		setStatus(err or "المقعد الحالي غير مرتبط بلوحة رسم.", true)
		return
	end

	clearSavedSession()
	currentBoundSeat = seatedSeat
	currentBoundBoardKey = boardKey
	activeColorGrid = colorGrid
	activeSourceName = sourceName
	nextRow = 1
	nextCol = 1
	totalPaintedSoFar = 0

	setStatus("جاري الرسم على اللوحة المرتبطة بالمقعد (" .. sourceName .. ")...", false)
	local ok, runErr = runDrawingLoop(1, 1)
	if not ok then
		setStatus(runErr, true)
	end
end

local orderCounter = 0
local function nextOrder()
	orderCounter = orderCounter + 1
	return orderCounter
end

for _, catName in ipairs(CATEGORY_ORDER) do
	local catHeader = Instance.new("TextLabel")
	catHeader.Size = UDim2.new(1, 0, 0, 22)
	catHeader.BackgroundColor3 = Color3.fromRGB(38, 43, 56)
	catHeader.Text = "  " .. catName
	catHeader.TextColor3 = Color3.fromRGB(155, 205, 255)
	catHeader.TextXAlignment = Enum.TextXAlignment.Left
	catHeader.Font = Enum.Font.GothamBold
	catHeader.TextSize = 12
	catHeader.LayoutOrder = nextOrder()
	catHeader.Parent = scrollList
	Instance.new("UICorner", catHeader).CornerRadius = UDim.new(0, 6)

	for _, sprite in ipairs(DRAWING_CATALOG) do
		if sprite.category == catName then
			local itemBtn = Instance.new("TextButton")
			itemBtn.Size = UDim2.new(1, 0, 0, 44)
			itemBtn.BackgroundColor3 = Color3.fromRGB(34, 38, 49)
			itemBtn.Text = ""
			itemBtn.AutoButtonColor = true
			itemBtn.LayoutOrder = nextOrder()
			itemBtn.Parent = scrollList
			Instance.new("UICorner", itemBtn).CornerRadius = UDim.new(0, 7)

			buildMiniPreview(itemBtn, sprite)

			local nameLbl = Instance.new("TextLabel")
			nameLbl.Size = UDim2.new(1, -60, 1, 0)
			nameLbl.Position = UDim2.new(0, 52, 0, 0)
			nameLbl.BackgroundTransparency = 1
			nameLbl.Text = sprite.name
			nameLbl.TextColor3 = Color3.fromRGB(240, 244, 250)
			nameLbl.TextXAlignment = Enum.TextXAlignment.Left
			nameLbl.Font = Enum.Font.GothamSemibold
			nameLbl.TextSize = 12
			nameLbl.Parent = itemBtn

			itemBtn.MouseButton1Click:Connect(function()
				local seatedSeat = getSeatedSeat()
				if not seatedSeat then
					setStatus("اجلس على مقعد مرتبط بلوحة رسم أولاً قبل اختيار الرسمة.", true)
					return
				end
				pickerFrame.Visible = false
				local spriteMode = (currentStyleMode == 5) and 1 or currentStyleMode
				local grid = buildSpriteColorGrid(sprite, spriteMode)
				if currentStyleMode == 5 then
					for r = 1, ROWS do
						for c = 1, COLS do
							if grid[r][c] == Color3.fromRGB(0, 0, 0) then
								grid[r][c] = Color3.fromRGB(0, 0, 0)
							end
						end
					end
				end
				startNewDrawing(grid, sprite.name)
			end)
		end
	end
end

-- Remote catalog: categories, search and on-demand batches from PixelBoard API.
local catalogLastMode = "category"
local catalogLastCategory = "neko"
local catalogLastQuery = ""
local catalogBusy = false
local remoteCatalogSeenUrls = {}
local remotePreviewWorkers = 0
local MAX_REMOTE_PREVIEW_WORKERS = 3

local function clearRemoteCatalogItems()
	remoteCatalogSeenUrls = {} 
	for _, child in ipairs(scrollList:GetChildren()) do
		if child:GetAttribute("RemoteCatalogItem") then
			child:Destroy()
		end
	end
end

local function buildRemoteMiniPreview(parent, grid)
	local previewBox = Instance.new("Frame")
	previewBox.Name = "Thumbnail"
	previewBox.Size = UDim2.new(0, 66, 0, 54)
	previewBox.Position = UDim2.new(1, -74, 0.5, -27)
	previewBox.BackgroundColor3 = Color3.fromRGB(17, 19, 25)
	previewBox.BorderSizePixel = 0
	previewBox.Parent = parent
	Instance.new("UICorner", previewBox).CornerRadius = UDim.new(0, 5)

	local sampleRows, sampleCols = 9, 14
	local cellW, cellH = 4, 4
	local startX = math.floor((66 - sampleCols * cellW) / 2)
	local startY = math.floor((54 - sampleRows * cellH) / 2)
	for pr = 1, sampleRows do
		for pc = 1, sampleCols do
			local sourceR = math.clamp(math.floor((pr - 0.5) * ROWS / sampleRows) + 1, 1, ROWS)
			local sourceC = math.clamp(math.floor((pc - 0.5) * COLS / sampleCols) + 1, 1, COLS)
			local color = grid[sourceR] and grid[sourceR][sourceC]
			if color then
				local pixel = Instance.new("Frame")
				pixel.Size = UDim2.new(0, cellW, 0, cellH)
				pixel.Position = UDim2.new(0, startX + (pc - 1) * cellW, 0, startY + (pr - 1) * cellH)
				pixel.BackgroundColor3 = color
				pixel.BorderSizePixel = 0
				pixel.Parent = previewBox
			end
		end
	end
end

local function addRemoteCatalogItem(item, index)
	if type(item) ~= "table" or type(item.url) ~= "string" then return false end
	if remoteCatalogSeenUrls[item.url] then return false end
	remoteCatalogSeenUrls[item.url] = true

	local itemButton = Instance.new("TextButton")
	itemButton.Name = "RemoteCatalog_" .. tostring(index)
	itemButton.Size = UDim2.new(1, 0, 0, 64)
	itemButton.BackgroundColor3 = Color3.fromRGB(34, 38, 49)
	itemButton.Text = ""
	itemButton.LayoutOrder = 10000 + index
	itemButton:SetAttribute("RemoteCatalogItem", true)
	itemButton.Parent = scrollList
	Instance.new("UICorner", itemButton).CornerRadius = UDim.new(0, 7)

	local credit = item.artist_name and (" | " .. tostring(item.artist_name)) or ""
	local label = Instance.new("TextLabel")
	label.Size = UDim2.new(1, -94, 1, 0)
	label.Position = UDim2.new(0, 8, 0, 0)
	label.BackgroundTransparency = 1
	label.TextXAlignment = Enum.TextXAlignment.Left
	label.TextYAlignment = Enum.TextYAlignment.Center
	label.TextWrapped = true
	label.TextColor3 = Color3.fromRGB(235, 240, 248)
	label.Font = Enum.Font.GothamSemibold
	label.TextSize = 10
	label.Text = "رسمة " .. tostring(index) .. credit .. "\nجاري تجهيز المعاينة..."
	label.Parent = itemButton

	local previewState = "loading"
	local previewGrid = nil
	task.spawn(function()
		while remotePreviewWorkers >= MAX_REMOTE_PREVIEW_WORKERS do
			task.wait(0.1)
		end
		remotePreviewWorkers += 1
		local grid, previewErr = fetchImageMatrixFromApi(apiBox.Text, item.url, 4)
		remotePreviewWorkers -= 1
		if not itemButton.Parent then return end
		if grid then
			previewGrid = grid
			previewState = "ready"
			label.Text = "رسمة " .. tostring(index) .. credit
			buildRemoteMiniPreview(itemButton, grid)
		else
			previewState = "failed"
			label.Text = "رسمة " .. tostring(index) .. credit .. "\nتعذرت المعاينة؛ اضغط للمحاولة"
		end
	end)

	itemButton.MouseButton1Click:Connect(function()
		if catalogBusy then return end
		if not getSeatedSeat() then
			setStatus("اجلس على مقعد مرتبط بلوحة أولاً.", true)
			return
		end
		pickerFrame.Visible = false
		setStatus("جاري تجهيز الرسمة من المكتبة...", false)
		task.spawn(function()
			local grid, err
			if previewState == "ready" and currentStyleMode == 4 then
				grid = previewGrid
			else
				grid, err = fetchImageMatrixFromApi(apiBox.Text, item.url, currentStyleMode)
			end
			if not grid then
				setStatus(err or "تعذر تحميل الرسمة.", true)
				return
			end
			local source = "المكتبة" .. credit
			startNewDrawing(grid, source)
		end)
	end)
	return true
end

local function requestCatalog(path, append)
	if catalogBusy then return end
	catalogBusy = true
	catalogSearchButton.Text = "..."
	catalogLoadButton.Text = "..."
	local base = string.gsub(apiBox.Text or "", "/+$", "")
	local body, err = httpGetText(base .. path)
	if not body then
		catalogBusy = false
		catalogSearchButton.Text = "بحث"
		catalogLoadButton.Text = "تحميل الفئة"
		setStatus("تعذر تحميل المكتبة: " .. tostring(err), true)
		return
	end
	local ok, payload = pcall(function() return HttpService:JSONDecode(body) end)
	if not ok or type(payload) ~= "table" or payload.ok ~= true then
		catalogBusy = false
		catalogSearchButton.Text = "بحث"
		catalogLoadButton.Text = "تحميل الفئة"
		setStatus("رد المكتبة غير صالح: " .. tostring(payload and payload.error), true)
		return
	end
	if not append then clearRemoteCatalogItems() end
	local results = payload.results or {}
	local currentCount = 0
	for _, child in ipairs(scrollList:GetChildren()) do
		if child:GetAttribute("RemoteCatalogItem") then currentCount += 1 end
	end
	local addedCount = 0
	for _, item in ipairs(results) do
		if addRemoteCatalogItem(item, currentCount + addedCount + 1) then
			addedCount += 1
		end
	end
	catalogBusy = false
	catalogSearchButton.Text = "بحث"
	catalogLoadButton.Text = "تحميل الفئة"
	if append and addedCount == 0 then
		setStatus("ما فيه نتائج جديدة في الدفعة الحالية؛ تم تجاهل الرسومات المكررة.", false)
	else
		setStatus("أضيفت " .. tostring(addedCount) .. " رسمة جديدة من أصل " .. tostring(#results) .. " نتيجة.", false)
	end
end

local function loadCatalogCategories()
	local base = string.gsub(apiBox.Text or "", "/+$", "")
	local body, err = httpGetText(base .. "/catalog/categories")
	if not body then
		setStatus("تعذر جلب الفئات: " .. tostring(err), true)
		return
	end
	local ok, payload = pcall(function() return HttpService:JSONDecode(body) end)
	if not ok or type(payload) ~= "table" or type(payload.categories) ~= "table" then
		setStatus("تعذر قراءة فئات المكتبة.", true)
		return
	end
	local names = {}
	for _, category in ipairs(payload.categories) do
		if type(category.name) == "string" then table.insert(names, category.name) end
	end
	setStatus("فئات الصور المتاحة: " .. table.concat(names, "، "), false)
end

catalogSearchButton.MouseButton1Click:Connect(function()
	local query = string.gsub(catalogSearchBox.Text or "", "^%s*(.-)%s*$", "%1")
	if #query < 2 then
		setStatus("اكتب حرفين على الأقل للبحث (بالإنجليزية).", true)
		return
	end
	catalogLastMode = "search"
	catalogLastQuery = query
	catalogLastCategory = string.lower(catalogCategoryBox.Text or "")
	local path = "/catalog/search?query=" .. urlEncode(query) .. "&amount=20"
	if catalogLastCategory ~= "" then path = path .. "&category=" .. urlEncode(catalogLastCategory) end
	requestCatalog(path, false)
end)

catalogLoadButton.MouseButton1Click:Connect(function()
	local category = string.lower(string.gsub(catalogCategoryBox.Text or "", "^%s*(.-)%s*$", "%1"))
	if category == "" then
		setStatus("اكتب اسم الفئة أولاً؛ الفئات المتاحة تظهر عند فتح المكتبة.", true)
		return
	end
	catalogLastMode = "category"
	catalogLastCategory = category
	requestCatalog("/catalog/" .. urlEncode(category) .. "?amount=20", false)
end)

catalogMoreButton.MouseButton1Click:Connect(function()
	if catalogLastMode == "search" then
		local path = "/catalog/search?query=" .. urlEncode(catalogLastQuery) .. "&amount=20"
		if catalogLastCategory ~= "" then path = path .. "&category=" .. urlEncode(catalogLastCategory) end
		requestCatalog(path, true)
	else
		requestCatalog("/catalog/" .. urlEncode(catalogLastCategory) .. "?amount=20", true)
	end
end)

local styleLabels = {
	[1] = {
		"وضع الرسم: خلفية سوداء والرسمة في المنتصف",
		"خلفية سوداء مع الحفاظ على ألوان العنصر ونسبه."
	},
	[2] = {
		"وضع الرسم: خلفية بيضاء والرسمة في المنتصف",
		"خلفية بيضاء مع الحفاظ على ألوان العنصر ونسبه."
	},
	[3] = {
		"وضع الرسم: رسم بدون تعبئة الخلفية",
		"تلوين بكسلات العنصر بألوانها الحقيقية وتنظيف حواف الخلفية."
	},
	[4] = {
		"وضع الرسم: صورة كاملة",
		"رسم الصورة بألوانها الطبيعية الواضحة على اللوحة."
	},
	[5] = {
		"وضع الرسم: الشخصية فقط وخلفية سوداء",
		"تحويل الخلفية المكتشفة إلى أسود مع إبقاء الشخصية."
	}
}

styleModeBtn.MouseButton1Click:Connect(function()
	currentStyleMode = currentStyleMode + 1
	if currentStyleMode > 5 then
		currentStyleMode = 1
	end
	local info = styleLabels[currentStyleMode]
	styleModeBtn.Text = info[1]
	setStatus(info[2], false)
end)

catalogButton.MouseButton1Click:Connect(function()
	pickerFrame.Visible = not pickerFrame.Visible
	if pickerFrame.Visible then
		local hasRemoteItems = false
		for _, child in ipairs(scrollList:GetChildren()) do
			if child:GetAttribute("RemoteCatalogItem") then
				hasRemoteItems = true
				break
			end
		end
		if not hasRemoteItems then
			catalogLastMode = "category"
			catalogLastCategory = "neko"
			requestCatalog("/catalog/neko?amount=20", false)
		end
	end
end)

closePickerBtn.MouseButton1Click:Connect(function()
	pickerFrame.Visible = false
end)

minimizeButton.MouseButton1Click:Connect(function()
	isMinimized = not isMinimized
	bodyContainer.Visible = not isMinimized
	if isMinimized then
		minimizeButton.Text = "+"
		mainFrame.Size = MIN_SIZE
	else
		minimizeButton.Text = "-"
		mainFrame.Size = FULL_SIZE
	end
end)

drawUrlButton.MouseButton1Click:Connect(function()
	local seatedSeat = getSeatedSeat()
	if not seatedSeat then
		setStatus("لا يمكنك بدء الرسم لأنك لست جالساً على مقعد مرتبط بلوحة.", true)
		return
	end

	local apiUrl = apiBox.Text
	local imgUrl = urlBox.Text
	setStatus("جاري جلب وتحسين الصورة...", false)

	task.spawn(function()
		local grid, err = fetchImageMatrixFromApi(apiUrl, imgUrl, currentStyleMode)
		if not grid then
			setStatus(err, true)
			return
		end
		startNewDrawing(grid, styleLabels[currentStyleMode][1])
	end)
end)

pauseButton.MouseButton1Click:Connect(function()
	local seatedSeat = getSeatedSeat()
	if not seatedSeat or (currentBoundSeat and seatedSeat ~= currentBoundSeat) then
		setStatus("يجب أن تكون جالساً على نفس المقعد المرتبط باللوحة للاستئناف.", true)
		return
	end

	if activeColorGrid and drawThread then
		isPaused = not isPaused
		if isPaused then
			setStatus("متوقف مؤقتاً عند الصف " .. tostring(nextRow) .. " العمود " .. tostring(nextCol) .. ".", false)
		else
			setStatus("تم الاستئناف من نفس النقطة (" .. activeSourceName .. ")...", false)
		end
		return
	end

	if activeColorGrid and (not drawThread) then
		if nextRow <= ROWS then
			setStatus("جاري الإكمال من نفس النقطة (صف " .. tostring(nextRow) .. "، عمود " .. tostring(nextCol) .. ")...", false)
			local ok, err = runDrawingLoop(nextRow, nextCol)
			if not ok then
				setStatus(err, true)
			end
		else
			clearSavedSession()
			setStatus("الرسمة مكتملة مسبقاً.", false)
		end
		return
	end

	setStatus("لا يوجد رسم محفوظ أو نشط حالياً.", true)
end)

stopButton.MouseButton1Click:Connect(function()
	if not activeColorGrid and not drawThread then
		setStatus("لا يوجد رسم نشط حالياً.", true)
		return
	end
	isStopped = true
	isPaused = false
	cancelWorkerOnly()
	setStatus("تم إيقاف الرسم عند الصف " .. tostring(nextRow) .. " العمود " .. tostring(nextCol) .. " (اضغط إيقاف مؤقت / استئناف للإكمال من هنا).", false)
end)

closeButton.MouseButton1Click:Connect(function()
	clearSavedSession()
	cancelWorkerOnly()
	screenGui:Destroy()
end)
