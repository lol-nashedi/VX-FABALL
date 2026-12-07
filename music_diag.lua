-- Music diagnostic for Brookhaven. Not the music player itself: it finds out
-- why custom IDs fail and collects everything needed to fix the real script.
-- Provenance: game pass id 9066988 and the MainAudio GUI path come from the
-- user's original script; everything else is discovered at runtime.

repeat task.wait() until game:IsLoaded()

local Players = game:GetService("Players")
local RS = game:GetService("ReplicatedStorage")
local MarketplaceService = game:GetService("MarketplaceService")
local lp = Players.LocalPlayer

local LOG, MAX_LINES = {}, 1500
local function log(...)
    local parts = {}
    for i = 1, select("#", ...) do parts[i] = tostring((select(i, ...))) end
    local line = table.concat(parts, " ")
    LOG[#LOG + 1] = line
    if #LOG > MAX_LINES then table.remove(LOG, 1) end
    print("[DIAG]", line)
end

log("PlaceId:", game.PlaceId, "JobId:", game.JobId)

-- 1. Which music pass do we own (id taken from the original script)
pcall(function()
    local owns = MarketplaceService:UserOwnsGamePassAsync(lp.UserId, 9066988)
    log("Owns pass 9066988:", owns)
end)

-- 2. Remote inventory
local function dumpRemotes(root, label)
    if not root then log(label, "NOT FOUND") return end
    local n = 0
    for _, d in ipairs(root:GetDescendants()) do
        if d:IsA("RemoteEvent") or d:IsA("RemoteFunction") then
            n += 1
            log("REMOTE", d.ClassName, d:GetFullName())
        end
    end
    log(label, "remote count:", n)
end

dumpRemotes(RS:FindFirstChild("RE"), "ReplicatedStorage.RE")
dumpRemotes(RS:FindFirstChild("Remotes"), "ReplicatedStorage.Remotes")
task.spawn(function()
    local pg = lp:WaitForChild("PlayerGui", 10)
    local mg = pg and pg:FindFirstChild("MainGUIHandler")
    dumpRemotes(mg and mg:FindFirstChild("MainAudio"), "PlayerGui.MainGUIHandler.MainAudio")
end)

-- 3. Remote spy (only calls made by the game, not by this script)
local lastMusic
local lastSeen = {}

local function describe(v)
    if typeof(v) == "Instance" then return v:GetFullName() end
    return tostring(v)
end

local function looksMusic(pack)
    for i = 1, pack.n do
        local v = pack[i]
        if type(v) == "string" and (v:lower():find("music", 1, true) or v:match("^%d%d%d%d%d%d+$")) then
            return true
        end
    end
    return false
end

local function onCall(self, method, pack)
    if typeof(self) ~= "Instance" then return end
    local parts = {}
    for i = 1, pack.n do parts[i] = describe(pack[i]) end
    local key = self:GetFullName() .. "|" .. table.concat(parts, "|")
    local now = os.clock()
    if lastSeen[key] and now - lastSeen[key] < 1 then return end
    lastSeen[key] = now
    log("CALL", method, self:GetFullName(), table.concat(parts, " | "))
    if looksMusic(pack) then lastMusic = { self, method, pack } end
end

local cc = checkcaller or function() return false end
local hooked = pcall(function()
    local old
    old = hookmetamethod(game, "__namecall", newcclosure(function(self, ...)
        local m = getnamecallmethod()
        if (m == "FireServer" or m == "InvokeServer") and not cc() then
            pcall(onCall, self, m, table.pack(...))
        end
        return old(self, ...)
    end))
end)
if not hooked then
    log("SPY FAILED: executor lacks hookmetamethod / newcclosure / getnamecallmethod")
end

-- 4. Sound watcher: shows whether a requested ID actually loaded
local function watch(s)
    if not s:IsA("Sound") then return end
    s:GetPropertyChangedSignal("SoundId"):Connect(function()
        task.wait(1.5)
        log("SOUND", s:GetFullName(), s.SoundId, "loaded:", s.IsLoaded, "len:", s.TimeLength, "vol:", s.Volume)
    end)
end
for _, d in ipairs(workspace:GetDescendants()) do watch(d) end
workspace.DescendantAdded:Connect(watch)

-- 5. Replay the game's own last music call with a custom ID
local function replayWith(id)
    if not id:match("^%d+$") then log("REPLAY: ID must be digits only") return end
    if not lastMusic then
        log("REPLAY: nothing captured yet - play a song in the official music player first")
        return
    end
    local remote, method, pack = lastMusic[1], lastMusic[2], lastMusic[3]
    local args, replaced = {}, false
    for i = 1, pack.n do
        local v = pack[i]
        if type(v) == "string" and v:match("^%d%d%d%d%d%d+$") then
            args[i] = id
            replaced = true
        elseif type(v) == "number" and v >= 100000 then
            args[i] = tonumber(id)
            replaced = true
        else
            args[i] = v
        end
    end
    if not replaced then
        log("REPLAY: captured call has no ID-like argument, cannot substitute")
        return
    end
    local ok, err = pcall(function()
        if method == "FireServer" then
            remote:FireServer(table.unpack(args, 1, pack.n))
        else
            remote:InvokeServer(table.unpack(args, 1, pack.n))
        end
    end)
    log("REPLAY", remote:GetFullName(), "id", id, "ok", ok, ok and "" or tostring(err))
end

-- 6. Small panel: ID box, replay button, copy-log button
local parent
pcall(function() parent = (gethui and gethui()) or game:GetService("CoreGui") end)
parent = parent or lp:WaitForChild("PlayerGui")

local gui = Instance.new("ScreenGui")
gui.Name = "MusicDiag"
gui.ResetOnSpawn = false
gui.Parent = parent

local frame = Instance.new("Frame")
frame.Size = UDim2.new(0, 230, 0, 150)
frame.Position = UDim2.new(0, 10, 0.25, 0)
frame.BackgroundColor3 = Color3.fromRGB(20, 20, 20)
frame.Active = true
frame.Draggable = true
frame.Parent = gui

local function mk(class, y, text)
    local o = Instance.new(class)
    o.Size = UDim2.new(1, -16, 0, 30)
    o.Position = UDim2.new(0, 8, 0, y)
    o.Text = text
    o.TextColor3 = Color3.new(1, 1, 1)
    o.BackgroundColor3 = Color3.fromRGB(50, 50, 50)
    o.TextScaled = true
    o.Parent = frame
    return o
end

local title = mk("TextLabel", 6, "Music Diag")
title.BackgroundTransparency = 1
local box = mk("TextBox", 40, "")
box.PlaceholderText = "your audio ID"
local replayBtn = mk("TextButton", 76, "Test my ID (replay)")
local copyBtn = mk("TextButton", 112, "Copy log")

replayBtn.MouseButton1Click:Connect(function() replayWith(box.Text) end)
copyBtn.MouseButton1Click:Connect(function()
    local text = table.concat(LOG, "\n")
    if setclipboard then
        setclipboard(text)
        copyBtn.Text = "Copied " .. #LOG .. " lines"
    else
        copyBtn.Text = "No clipboard - use console"
    end
    task.wait(2)
    copyBtn.Text = "Copy log"
end)

log("Ready. Play ONE song in the official player, then paste your ID and press Test.")
