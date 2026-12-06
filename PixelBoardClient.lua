-- PixelBoardClient.lua
-- Safe Roblox Studio ModuleScript: fetches converted pixel data from Pixel Board API.
-- Place this ModuleScript in ServerScriptService in an experience you own.
-- Enable Game Settings > Security > Allow HTTP Requests.

local HttpService = game:GetService("HttpService")

local PixelBoardClient = {}

local API_BASE = "https://pixel-board-api.onrender.com"

-- mode: 1 = original, 2 = remove white background, 3 = black background
function PixelBoardClient.Convert(imageUrl, mode)
    assert(type(imageUrl) == "string" and imageUrl ~= "", "imageUrl must be a non-empty URL")

    mode = tostring(mode or 1)
    assert(mode == "1" or mode == "2" or mode == "3", "mode must be 1, 2, or 3")

    local encodedUrl = HttpService:UrlEncode(imageUrl)
    local requestUrl = API_BASE .. "/convert?url=" .. encodedUrl .. "&mode=" .. mode

    local success, response = pcall(function()
        return HttpService:GetAsync(requestUrl, false)
    end)

    if not success then
        return nil, "Pixel Board API request failed: " .. tostring(response)
    end

    local decodedSuccess, payload = pcall(function()
        return HttpService:JSONDecode(response)
    end)

    if not decodedSuccess then
        return nil, "Pixel Board API returned invalid JSON."
    end

    if type(payload) ~= "table" or payload.ok ~= true then
        local message = type(payload) == "table" and payload.error or "Unknown API error."
        return nil, tostring(message)
    end

    if payload.width ~= 66 or payload.height ~= 42
        or type(payload.matrix) ~= "table"
        or type(payload.alpha_matrix) ~= "table"
        or type(payload.hsv_matrix) ~= "table" then
        return nil, "API response does not contain the expected 66x42 matrices."
    end

    return payload, nil
end

return PixelBoardClient
