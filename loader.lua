-- Max v2 loader | EDIT THIS: RAW_URL + VERSION
local RAW_URL = "https://raw.githubusercontent.com/mrbestscriptseller/maxv2/refs/heads/main/Maxv2.lua" -- EDIT THIS
local VERSION = "2.0.0" -- EDIT THIS: bump on every edit (cache buster)

local okHttp, httpGet = pcall(function() return httpGet end)
if not okHttp or type(httpGet) ~= "function" then
	error("Max v2 loader: this executor has no httpGet. Use Delta, Fluxus, Hydrogen, Codex, Wave, AWP or Arceus X.", 0)
end

local url = RAW_URL .. "?v=" .. tostring(VERSION)
local okFetch, body = pcall(httpGet, url)
if not okFetch then error("Max v2 loader: fetch failed -> " .. tostring(body), 0) end
if type(body) ~= "string" or #body < 500 then error("Max v2 loader: empty or truncated body", 0) end

local chunk, loadErr = loadstring(body)
if not chunk then error("Max v2 loader: compile failed -> " .. tostring(loadErr), 0) end

local okRun, runErr = pcall(chunk)
if not okRun then error("Max v2 loader: runtime failed -> " .. tostring(runErr), 0) end
print("Max v2 " .. VERSION .. " loaded")
