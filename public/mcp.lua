pcall(function()
	if not game:IsLoaded() then
		game.Loaded:Wait()
	end
end)
local G = {}
pcall(function()
	G = getgenv and getgenv() or _G
end)
-- genv can be a proxy userdata on some executors; rawget/rawset below require a real table.
if type(G) ~= "table" then
	G = {}
end
-- Safe genv accessors. rawget/rawset never invoke __index/__newindex, so they cannot
-- throw and allocate no closure -- important because G_GET is called on hot paths
-- (e.g. every FireServer while the remote spy is installed).
local function G_GET(k)
	return rawget(G, k)
end
local function G_SET(k, v)
	rawset(G, k, v)
	return v
end
-- loadstring is nil on some executors. Hoisted so the typed `pcall` generic stays
-- happy and the nil guard lives in one place.
local function safeLoad(code)
	local ls = loadstring
	if type(ls) ~= "function" then
		return nil, "loadstring unavailable"
	end
	return ls(code)
end

local SCRIPT_INSTANCE_ID = tostring(tick()) .. "_" .. tostring(math.random(1, 10000000))
local IS_ALIVE = true
local WS = nil
local WS_CONNECTED = false
local WS_BUFFER = {}
local WS_GOT_PONG = true

-- Terminate and clean up any previously running instance completely
pcall(function()
	local prevCleanup = G_GET("MCP_CLEANUP")
	if type(prevCleanup) == "function" then
		prevCleanup()
	end
end)
G_SET("MCP_INSTANCE_ID", SCRIPT_INSTANCE_ID)

local function cleanupInstance()
	IS_ALIVE = false
	WS_CONNECTED = false
	pcall(function()
		local wsToClose = WS or G_GET("MCP_WS")
		if wsToClose then
			wsToClose:Close()
		end
	end)
	WS = nil
	G_SET("MCP_WS", nil)
end
G_SET("MCP_CLEANUP", cleanupInstance)

if G_GET("MCP_RUNNING") then
	pcall(function()
		local prevWS = G_GET("MCP_WS")
		if prevWS then
			prevWS:Close()
		end
	end)
	G_SET("MCP_WS", nil)
	if G_GET("MCP_SPY_ACTIVE") then
		local hooks = G_GET("MCP_SPY_HOOKS")
		if hooks then
			pcall(function()
				if hooks.Namecall then
					if type(hookmetamethod) == "function" then
						hookmetamethod(game, "__namecall", hooks.Namecall)
					elseif type(hookfunction) == "function" then
						local gmt = getrawmetatable(game)
						if gmt and gmt.__namecall then
							hookfunction(gmt.__namecall, hooks.Namecall)
						end
					end
				end
			end)
			pcall(function()
				if hooks.FireServer and type(hookfunction) == "function" then
					hookfunction(Instance.new("RemoteEvent").FireServer, hooks.FireServer)
				end
			end)
			pcall(function()
				if hooks.InvokeServer and type(hookfunction) == "function" then
					hookfunction(Instance.new("RemoteFunction").InvokeServer, hooks.InvokeServer)
				end
			end)
			pcall(function()
				if hooks.UnreliableFireServer and type(hookfunction) == "function" then
					hookfunction(Instance.new("UnreliableRemoteEvent").FireServer, hooks.UnreliableFireServer)
				end
			end)
		end
		G_SET("MCP_SPY_ACTIVE", false)
		G_SET("MCP_SPY_HOOKS", nil)
		G_SET("MCP_SPY_LOGS", nil)
	end
end
local cloneref = cloneref or function(x)
	return x
end
local HttpService = cloneref(game:GetService("HttpService"))

local DISCOVERY_PORT = 58295
local HOST = G_GET("MCP_HOST") or "127.0.0.1"
local PORT = G_GET("MCP_PORT") or 28429
local SKIP_DISCOVERY = G_GET("MCP_SKIP_DISCOVERY") or false

local WS_URL = "ws://" .. HOST .. ":" .. PORT .. "/ws"
local STREAM_BASE = "http://" .. HOST .. ":" .. PORT

local function discoverPort()
	if SKIP_DISCOVERY then
		return false
	end
	local discovered = false
	pcall(function()
		local body = nil
		local reqFn = (syn and syn.request) or (http and http.request) or http_request or request
		if reqFn then
			local res = reqFn({
				Url = "http://" .. HOST .. ":" .. DISCOVERY_PORT .. "/port",
				Method = "GET"
			})
			if res and (res.StatusCode == 200 or res.Status == 200) then
				body = res.Body
			end
		end
		if not body and game and game.HttpGet then
			local ok, res = pcall(function()
				return game:HttpGet("http://" .. HOST .. ":" .. DISCOVERY_PORT .. "/port")
			end)
			if ok and res then
				body = res
			end
		end
		if body and #body > 0 then
			local ok, data = pcall(function() return HttpService:JSONDecode(body) end)
			if ok and data and data.port then
				local newPort = tonumber(data.port)
				if newPort and newPort > 0 and newPort <= 65535 then
					PORT = newPort
					WS_URL = "ws://" .. HOST .. ":" .. PORT .. "/ws"
					STREAM_BASE = "http://" .. HOST .. ":" .. PORT
					discovered = true
				end
			else
				local num = tonumber(body:match("%d+"))
				if num and num > 0 and num <= 65535 then
					PORT = num
					WS_URL = "ws://" .. HOST .. ":" .. PORT .. "/ws"
					STREAM_BASE = "http://" .. HOST .. ":" .. PORT
					discovered = true
				end
			end
		end
	end)
	return discovered
end

discoverPort()

local function stopMcpHost()
	local reqFn = (syn and syn.request) or (http and http.request) or http_request or request
	pcall(function()
		if reqFn then
			reqFn({
				Url = "http://" .. HOST .. ":" .. DISCOVERY_PORT .. "/stop",
				Method = "POST"
			})
		elseif game and game.HttpGet then
			game:HttpGet("http://" .. HOST .. ":" .. DISCOVERY_PORT .. "/stop")
		end
	end)
end
G_SET("stopMcpHost", stopMcpHost)

local Players = cloneref(game:GetService("Players"))
local LogService = cloneref(game:GetService("LogService"))
local CoreGui = cloneref(game:GetService("CoreGui"))
local CollectionService = cloneref(game:GetService("CollectionService"))
local MarketplaceService = cloneref(game:GetService("MarketplaceService"))
local RunService = cloneref(game:GetService("RunService"))
local VirtualInputManager = nil
pcall(function()
	VirtualInputManager = cloneref(Instance.new("VirtualInputManager"))
end)
local LocalPlayer = nil
pcall(function()
	LocalPlayer = Players.LocalPlayer
end)
local getnilinstances = getnilinstances
local fireclickdetector = fireclickdetector
local fireproximityprompt = fireproximityprompt
local firesignal = firesignal
local getconnections = getconnections
local sethiddenproperty = sethiddenproperty
local gethiddenproperty = gethiddenproperty
local setscriptable = setscriptable
local hookfunction = hookfunction
local clonefunction = clonefunction
local newcclosure = newcclosure
local getrawmetatable = getrawmetatable
local setrawmetatable = setrawmetatable
local setreadonly = setreadonly
local isreadonly = isreadonly
local getnamecallmethod = getnamecallmethod
local setnamecallmethod = setnamecallmethod or (syn and syn.set_namecall_method) or set_namecall_method
local queue_on_teleport = queue_on_teleport or (syn and syn.queue_on_teleport) or queueonteleport or (fluxus and fluxus.queue_on_teleport)
local hookmetamethod = hookmetamethod
local unpack = table.unpack or unpack
local restorefunction = restorefunction
local gethui = gethui or function()
	if LocalPlayer and LocalPlayer:FindFirstChild("PlayerGui") then
		return LocalPlayer.PlayerGui
	end
	return CoreGui
end
local writefile = writefile
local readfile = readfile
local isfile = isfile
local delfile = delfile
local WORKER_ID = nil
local savedWorkerId = G_GET("MCP_WORKER_ID")
if savedWorkerId and type(savedWorkerId) == "string" and savedWorkerId ~= "" then
	WORKER_ID = savedWorkerId
else
	local ok, guid = pcall(function()
		return HttpService:GenerateGuid(false)
	end)
	WORKER_ID = ok and guid or (tostring(tick()) .. tostring(math.random(1, 999999)))
	G_SET("MCP_WORKER_ID", WORKER_ID)
end
local PROCESS_PID = nil
local function getPid()
	if not PROCESS_PID then
		PROCESS_PID = tostring(game.PlaceId) .. "_" .. tostring(game.JobId)
	end
	return PROCESS_PID
end
local function jsonDecode(str)
	if type(str) ~= "string" or str == "" then
		return nil
	end
	local ok, v = pcall(function()
		return HttpService:JSONDecode(str)
	end)
	return ok and v or nil
end
local function getFullPath(inst)
	if not inst then
		return "nil"
	end
	if typeof(inst) ~= "Instance" then
		return "null"
	end
	if inst == game then
		return "game"
	end
	if inst == workspace then
		return "game.Workspace"
	end
	local p = {}
	local o = inst
	while o and o ~= game do
		table.insert(p, 1, o.Name)
		o = o.Parent
	end
	return "game." .. table.concat(p, ".")
end
local function resolvePath(str)
	if type(str) ~= "string" then
		return nil, "path must be a string"
	end
	local clean = str:match("^%s*(.-)%s*$")
	if clean == "" then
		return nil, "empty path"
	end
	clean = clean:gsub('%["([^"]+)"%]', ".%1"):gsub("%['([^']+)'%]", ".%1")
	local srv, rest = clean:match("^game%s*:%s*GetService%s*%(%s*[\"'](.-)[\"']%s*%)(.*)$")
	local obj = nil
	local parts = {}
	if srv then
		local o, e = pcall(function()
			return cloneref(game:GetService(srv))
		end)
		if not o or not e then
			return nil, "Service not found: " .. tostring(srv)
		end
		obj = e
		if rest and rest ~= "" then
			for p in rest:gmatch("[^.\\/]+") do
				table.insert(parts, p)
			end
		end
	else
		if clean == "game" then
			return game
		elseif clean:lower() == "workspace" then
			return workspace
		elseif clean:lower() == "localplayer" then
			return LocalPlayer
		end
		if clean:sub(1, 5) == "game." then
			clean = clean:sub(6)
		elseif clean:sub(1, 10):lower() == "workspace." then
			clean = "Workspace." .. clean:sub(11)
		elseif clean:sub(1, 8):lower() == "players." then
			clean = "Players." .. clean:sub(9)
		end
		for p in clean:gmatch("[^.\\/]+") do
			table.insert(parts, p)
		end
		if #parts == 0 then
			return game
		end
		if parts[1] == "game" then
			obj = game
			table.remove(parts, 1)
		elseif parts[1] == "Workspace" then
			obj = workspace
			table.remove(parts, 1)
		elseif parts[1] == "Players" then
			obj = Players
			table.remove(parts, 1)
		elseif parts[1] == "LocalPlayer" then
			obj = LocalPlayer
			table.remove(parts, 1)
		else
			obj = game
		end
	end
	if not obj or #parts == 0 then
		return obj
	end
	for _, name in ipairs(parts) do
		local c = nil
		if obj == Players and name == "LocalPlayer" and LocalPlayer then
			c = LocalPlayer
		else
			c = obj:FindFirstChild(name)
		end
		if not c then
			return nil, "Child not found: " .. tostring(name)
		end
		obj = c
	end
	return obj
end
local function serialize(v, d, seen)
	d = d or 0
	seen = seen or {}
	if d > 8 then
		return "<<max>>"
	end
	local t = typeof(v)
	if t == "string" or t == "number" or t == "boolean" then
		return v
	end
	if t == "nil" then
		return nil
	end
	if t == "Vector3" then
		return { x = v.X, y = v.Y, z = v.Z }
	end
	if t == "Vector2" then
		return { x = v.X, y = v.Y }
	end
	if t == "CFrame" then
		local x, y, z, qx, qy, qz, qw = v:GetComponents()
		return { x = x, y = y, z = z, qx = qx, qy = qy, qz = qz, qw = qw }
	end
	if t == "Color3" then
		return { r = v.R, g = v.G, b = v.B }
	end
	if t == "BrickColor" then
		return v.Name
	end
	if t == "EnumItem" then
		return tostring(v)
	end
	if t == "table" then
		if seen[v] then
			return "<<cyclic>>"
		end
		seen[v] = true
		local r = {}
		for k, val in pairs(v) do
			local ks = serialize(k, d + 1, seen)
			if ks ~= nil then
				r[ks] = serialize(val, d + 1, seen)
			end
		end
		seen[v] = nil
		return r
	end
	if t == "Instance" then
		return { Name = v.Name, ClassName = v.ClassName, Path = getFullPath(v) }
	end
	return tostring(v)
end

WS_BUFFER = {}

local RECONNECT_DELAY = 3

local MCP_CAPABILITIES = {}
pcall(function()
	local function testUncCapabilities()
		local cap = { total = 0, supported = 0, missing = {} }
		local uncs = {
			"cloneref",
			"getnilinstances",
			"fireclickdetector",
			"fireproximityprompt",
			"firesignal",
			"getconnections",
			"sethiddenproperty",
			"gethiddenproperty",
			"setscriptable",
			"hookfunction",
			"newcclosure",
			"getrawmetatable",
			"setrawmetatable",
			"setreadonly",
			"isreadonly",
			"getnamecallmethod",
			"gethui",
			"writefile",
			"readfile",
			"isfile",
			"delfile",
			"makefolder",
			"listfiles",
			"getcustomasset",
			"getloadedmodules",
			"getrunningscripts",
			"getscriptbytecode",
			"decompile",
			"request",
			"http_request",
			"queue_on_teleport",
			"getscriptclosure",
			"getscripthash",
			"getcallingscript",
			"getsenv",
			"getrenv",
			"hookmetamethod",
			"iscclosure",
			"islclosure",
			"isexecutorclosure",
			"getgc",
			"getreg",
			"compareinstances",
			"identifyexecutor",
			"getgenv",
			"loadstring",
		}
		for _, name in ipairs(uncs) do
			cap.total = cap.total + 1
			local ok, found = pcall(function()
				local v = _G[name]
				if type(v) ~= "function" then
					local lsOk, lsFn = pcall(safeLoad, "return " .. name)
					if lsOk then
						v = lsFn()
					end
				end
				return v ~= nil
			end)
			if ok and found then
				cap.supported = cap.supported + 1
			else
				table.insert(cap.missing, name)
			end
		end
		pcall(function()
			local r = { _G.identifyexecutor() }
			if type(r[1]) == "string" then
				cap.executorName = r[1]
			end
		end)
		pcall(function()
			cap.hasGenv = (_G.getgenv() ~= nil)
		end)
		cap.hasVirtualInput = (VirtualInputManager ~= nil)
		cap.missingCount = #cap.missing
		return cap
	end
	MCP_CAPABILITIES = testUncCapabilities()
end)

local isConnecting = false
local function wsReconnect()
	if not IS_ALIVE or G_GET("MCP_INSTANCE_ID") ~= SCRIPT_INSTANCE_ID then
		return false, "Instance superseded by newer script execution"
	end
	if isConnecting then
		return false, "Connection in progress"
	end
	isConnecting = true

	local function _doConnect()
		WS_BUFFER = {}
		if WS then
			pcall(function()
				WS:Close()
			end)
		end
		WS = nil
		WS_CONNECTED = false
		local connectFn = (typeof(WebSocket) == "table" and WebSocket.connect) or nil
		if not connectFn then
			return false, "No WebSocket support"
		end
		local ok, s = pcall(connectFn, WS_URL)
		if not ok or not s then
			return false, tostring(s)
		end
		if type(s) == "string" then
			return false, s
		end
		if type(s) == "boolean" then
			return false, "WebSocket.connect returned false"
		end
		if type(s) == "table" and s.error then
			return false, tostring(s.error)
		end

		if not IS_ALIVE or G_GET("MCP_INSTANCE_ID") ~= SCRIPT_INSTANCE_ID then
			pcall(function() s:Close() end)
			return false, "Instance superseded"
		end

		local function resolveSignal(container, names, instanceFields)
			if container == nil then
				return nil
			end
			local found = nil
			for _, n in ipairs(names) do
				local ok, v = pcall(function()
					return container[n]
				end)
				if ok and v ~= nil then
					if type(v) == "table" and v.Connect then
						return v
					end
					if type(v) == "userdata" then
						return v
					end
					if typeof(v) == "Instance" then
						local ev = nil
						pcall(function()
							ev = v.Event
						end)
						if ev ~= nil then
							return ev
						end
					end
					if not found then
						found = v
					end
				end
			end
			for _, f in ipairs(instanceFields) do
				local ok, inst = pcall(function()
					return container[f]
				end)
				if ok and inst ~= nil and typeof(inst) == "Instance" then
					local ev = nil
					pcall(function()
						ev = inst.Event
					end)
					if ev ~= nil then
						return ev
					end
				end
			end
			return nil
		end

		local MSG_NAMES = {
			"OnMessage", "onMessage", "onmessage", "Message", "message",
			"On_Message", "on_message", "Receive", "receive", "OnText", "onText",
		}
		local CLOSE_NAMES = { "OnClose", "onClose", "onclose", "Close", "Closed", "OnClosed", "on_closed" }

		local onMsg = resolveSignal(s, MSG_NAMES, { "__on_message_bind", "__onMessageBind", "__message_bind" })

		if not onMsg and type(s) == "table" then
			pcall(function()
				for _, key in ipairs({ "ws", "socket", "connection", "client", "inner", "_ws", "Socket", "Ws" }) do
					local inner = s[key]
					if inner then
						local innerOnMsg = resolveSignal(inner, MSG_NAMES, { "__on_message_bind", "__onMessageBind", "__message_bind" })
						if innerOnMsg then
							s = inner
							onMsg = innerOnMsg
							break
						end
					end
				end
			end)
		end
		if not onMsg then
			local keys = {}
			pcall(function()
				for k, v in pairs(s) do
					table.insert(keys, tostring(k) .. ":" .. typeof(v))
				end
			end)
			local mt = getmetatable(s)
			local mtInfo = ""
			if type(mt) == "table" then
				local mtList = {}
				for k, v in pairs(mt) do
					table.insert(mtList, tostring(k) .. ":" .. typeof(v))
				end
				if type(mt.__index) == "table" then
					for k, v in pairs(mt.__index) do
						table.insert(mtList, "__index." .. tostring(k) .. ":" .. typeof(v))
					end
				end
				mtInfo = " mt=[" .. table.concat(mtList, ", ") .. "]"
			elseif mt ~= nil then
				mtInfo = " mt=" .. typeof(mt)
			end
			pcall(function()
				s:Close()
			end)
			return false, "WebSocket has no OnMessage (type=" .. typeof(s) .. " keys=[" .. table.concat(keys, ", ") .. "]" .. mtInfo .. ")"
		end

		local savedWS = s
		WS = s
		G_SET("MCP_WS", s)
		local placeName = ""
		pcall(function()
			local pi = MarketplaceService:GetProductInfo(game.PlaceId)
			if pi and pi.Name then
				placeName = pi.Name
			end
		end)
		local regData = {
			type = "register",
			worker_id = WORKER_ID,
			username = LocalPlayer and LocalPlayer.Name or "Unknown",
			userId = LocalPlayer and LocalPlayer.UserId or 0,
			placeId = game.PlaceId,
			jobId = game.JobId,
			placeName = placeName,
			capabilities = MCP_CAPABILITIES,
			pid = getPid(),
		}
		local ok, sent = pcall(function()
			savedWS:Send(HttpService:JSONEncode(regData))
		end)
		if not ok then
			pcall(function()
				savedWS:Close()
			end)
			WS = nil
			WS_CONNECTED = false
			G_SET("MCP_WS", nil)
			return false, "Register send failed"
		end
		local hookOk, hookErr = pcall(function()
			if onMsg and type(onMsg.Connect) == "function" then
				onMsg:Connect(function(msg)
					if not IS_ALIVE or G_GET("MCP_INSTANCE_ID") ~= SCRIPT_INSTANCE_ID then
						return
					end
					if WS ~= savedWS then
						return
					end
					local okDecode, d = pcall(function()
						return HttpService:JSONDecode(msg)
					end)
					if okDecode and d then
						if d.type == "pong" then
							WS_GOT_PONG = true
						end
						if d.type == "task" then
							if d.workerId and d.workerId ~= WORKER_ID then
								return
							end
							table.insert(WS_BUFFER, d)
						end
					end
				end)
			end

			local onClose = resolveSignal(s, CLOSE_NAMES, { "__on_close_bind", "__onCloseBind", "__close_bind" })
			if onClose and type(onClose.Connect) == "function" then
				onClose:Connect(function()
					if not IS_ALIVE or G_GET("MCP_INSTANCE_ID") ~= SCRIPT_INSTANCE_ID then
						return
					end
					if WS == savedWS then
						WS_CONNECTED = false
						WS = nil
						G_SET("MCP_WS", nil)
					end
				end)
			end
		end)
		if not hookOk then
			pcall(function()
				savedWS:Close()
			end)
			WS = nil
			WS_CONNECTED = false
			G_SET("MCP_WS", nil)
			return false, "Failed to attach socket handlers: " .. tostring(hookErr)
		end
		WS_CONNECTED = true
		return true
	end

	local pok, res1, res2 = pcall(_doConnect)
	isConnecting = false
	if not pok then
		return false, tostring(res1)
	end
	return res1, res2
end

local function wsPoll()
	if not WS_CONNECTED or not WS then
		return nil
	end
	if #WS_BUFFER > 0 then
		local m = table.remove(WS_BUFFER, 1)
		return { type = m.tool, id = m.id, args = m.args or {}, pid = m.pid }
	end
	return nil
end

local function wsSend(id, data, err, taskPid)
	if not WS_CONNECTED or not WS then
		return false
	end
	local pid = taskPid or getPid()
	local ok, encoded = pcall(function()
		return HttpService:JSONEncode({ type = "result", id = id, data = data, error = err, pid = pid })
	end)
	if ok then
		return pcall(function()
			WS:Send(encoded)
		end)
	else
		local errResponse = HttpService:JSONEncode({
			type = "result",
			id = id,
			data = { success = false },
			error = "Failed to serialize result: " .. tostring(encoded),
			pid = pid,
		})
		return pcall(function()
			WS:Send(errResponse)
		end)
	end
end

-- ── HTTP helper (executor request → HttpGet/HttpPost fallback) ──────────────

local function httpFetch(opts)
	local url = opts.Url or opts.url
	local method = (opts.Method or opts.method or "GET"):upper()
	local body = opts.Body or opts.body
	local headers = opts.Headers or opts.headers or {}

	local reqFn = request or http_request or (syn and syn.request) or (http and http.request)
	if type(reqFn) ~= "function" then
		local ok, v = pcall(function()
			return _G.request or _G.http_request
		end)
		if ok and type(v) == "function" then
			reqFn = v
		end
	end

	if type(reqFn) == "function" then
		local ok, res = pcall(reqFn, {
			Url = url,
			Method = method,
			Body = body,
			Headers = headers,
		})
		if ok and type(res) == "table" then
			return {
				ok = res.Success ~= false and (res.StatusCode or 0) >= 200 and (res.StatusCode or 0) < 300,
				status = res.StatusCode or 0,
				body = res.Body or "",
			}
		end
		return { ok = false, status = 0, body = tostring(res) }
	end

	-- Fallback: Roblox's own HTTP APIs (subject to HttpService.HttpEnabled).
	if method == "GET" and type(game.HttpGet) == "function" then
		local ok, res = pcall(function()
			return game:HttpGet(url, true)
		end)
		return { ok = ok, status = ok and 200 or 0, body = ok and res or tostring(res) }
	end
	if method == "POST" and HttpService and type(HttpService.PostAsync) == "function" then
		local ok, res = pcall(function()
			return HttpService:PostAsync(
				url,
				body or "",
				Enum.HttpContentType.ApplicationJson,
				false,
				headers
			)
		end)
		return { ok = ok, status = ok and 200 or 0, body = ok and res or tostring(res) }
	end

	return { ok = false, status = 0, body = "No HTTP request function available" }
end

-- ── Stream transport (HTTP long-polling) ────────────────────────────────────
--
-- Used when WebSocket is unavailable, blocked, or broken on the executor. The
-- executor registers over HTTP, then long-polls /stream/poll for tasks and
-- POSTs results to /stream/result. Both sides speak the same task/result JSON
-- shape as the WebSocket transport, so HANDLERS need no changes.

local STREAM_ACTIVE = false
local STREAM_LAST_PONG = 0

local function streamRegister()
	local regData = {
		worker_id = WORKER_ID,
		username = LocalPlayer and LocalPlayer.Name or "Unknown",
		userId = LocalPlayer and LocalPlayer.UserId or 0,
		pid = getPid(),
		placeId = game.PlaceId,
		jobId = game.JobId,
		placeName = game.Name,
		capabilities = MCP_CAPABILITIES,
	}
	local res = httpFetch({
		Url = STREAM_BASE .. "/stream/register",
		Method = "POST",
		Body = HttpService:JSONEncode(regData),
		Headers = { ["Content-Type"] = "application/json" },
	})
	if not res.ok then
		return false, "Register failed (status " .. tostring(res.status) .. ")"
	end
	local ok, data = pcall(function()
		return HttpService:JSONDecode(res.body)
	end)
	if not ok or not data or not data.success then
		return false, "Register rejected"
	end
	return true
end

local function streamPoll(timeoutMs)
	local res = httpFetch({
		Url = STREAM_BASE .. "/stream/poll?worker_id=" .. WORKER_ID .. "&timeout=" .. tostring(timeoutMs or 20000),
		Method = "GET",
	})
	if not res.ok then
		return nil, "poll failed (status " .. tostring(res.status) .. ")"
	end
	local ok, data = pcall(function()
		return HttpService:JSONDecode(res.body)
	end)
	if not ok or not data then
		return nil, "poll decode failed"
	end
	if data.status == "unregistered" then
		return nil, "unregistered"
	end
	if data.task then
		local t = data.task
		return {
			type = t.tool or t.type,
			id = t.id,
			args = t.args or {},
			pid = t.pid or t.targetPid,
		}
	end
	return nil
end

local function streamSend(id, data, err, taskPid)
	local payload = {
		id = id,
		data = data,
		error = err,
		worker_id = WORKER_ID,
		pid = taskPid or getPid(),
	}
	local okEnc, encoded = pcall(function()
		return HttpService:JSONEncode(payload)
	end)
	if not okEnc then
		encoded = HttpService:JSONEncode({
			id = id,
			data = { success = false },
			error = "Failed to serialize result",
			worker_id = WORKER_ID,
		})
	end
	local res = httpFetch({
		Url = STREAM_BASE .. "/stream/result",
		Method = "POST",
		Body = encoded,
		Headers = { ["Content-Type"] = "application/json" },
	})
	return res.ok
end

local function streamPing()
	pcall(function()
		httpFetch({
			Url = STREAM_BASE .. "/stream/ping",
			Method = "POST",
			Body = HttpService:JSONEncode({ worker_id = WORKER_ID }),
			Headers = { ["Content-Type"] = "application/json" },
		})
	end)
	STREAM_LAST_PONG = tick()
end

local function handleGetMetadata(args)
	local data = {
		PlaceId = game.PlaceId,
		GameId = game.GameId,
		JobId = game.JobId,
		CreatorId = game.CreatorId,
		CreatorType = tostring(game.CreatorType),
		Name = game.Name,
		PlayerCount = #Players:GetPlayers(),
		MaxPlayers = Players.MaxPlayers,
		ServerTime = tick(),
	}
	local success, productInfo = pcall(function()
		return MarketplaceService:GetProductInfo(game.PlaceId)
	end)
	if success and productInfo and productInfo.Name then
		data.Name = productInfo.Name
	end
	if args.include_performance then
		data.FPS = 60
		data.Memory = collectgarbage("count")
	end
	return { success = true, metadata = data }
end
local function handleDumpPlayers(args)
	local results = {}
	for _, p in ipairs(Players:GetPlayers()) do
		local entry = { Name = p.Name, DisplayName = p.DisplayName, UserId = p.UserId }
		if p.Character then
			entry.Character = { Name = p.Character.Name, Path = getFullPath(p.Character) }
			local hum = p.Character:FindFirstChildOfClass("Humanoid")
			if hum and args.include_character_humanoid then
				entry.Health = hum.Health
				entry.MaxHealth = hum.MaxHealth
				entry.WalkSpeed = hum.WalkSpeed
			end
			if args.include_backpack then
				local bp = p:FindFirstChild("Backpack")
				if bp then
					local items = {}
					for _, c in ipairs(bp:GetChildren()) do
						table.insert(items, { Name = c.Name, ClassName = c.ClassName })
					end
					entry.Backpack = items
				end
			end
			if args.include_proximity_prompts then
				local prompts = {}
				for _, c in ipairs(p.Character:GetDescendants()) do
					if c:IsA("ProximityPrompt") then
						table.insert(prompts, { Name = c.Name, Path = getFullPath(c) })
					end
				end
				entry.ProximityPrompts = prompts
			end
		end
		table.insert(results, entry)
	end
	return { success = true, count = #results, players = results }
end
local function handleDumpRemotes(args)
	local sp = args.search_paths or { 'game:GetService("ReplicatedStorage")', 'game:GetService("Workspace")' }
	local remotes = {}
	for _, path in ipairs(sp) do
		local root = resolvePath(path)
		if root then
			local function find(inst)
				if inst:IsA("RemoteEvent") or inst:IsA("RemoteFunction") or inst:IsA("UnreliableRemoteEvent") then
					table.insert(remotes, { Name = inst.Name, ClassName = inst.ClassName, Path = getFullPath(inst) })
				end
				for _, c in ipairs(inst:GetChildren()) do
					find(c)
				end
			end
			find(root)
		end
	end
	return { success = true, count = #remotes, remotes = remotes }
end
local function handleConsoleLog(args)
	local lt = tostring(args.log_type or "all"):lower()
	local ml = args.max_lines or 100
	local logs = LogService:GetLogHistory()
	local entries = {}
	local count = 0
	for i = #logs, 1, -1 do
		if count >= ml then
			break
		end
		local e = logs[i]
		local mt = tostring(e.messageType):lower()
		local match = lt == "all"
			or (lt == "message" and mt:find("output"))
			or (lt ~= "message" and mt:find(lt))
		if match then
			table.insert(entries, 1, { message = e.message, type = mt, timestamp = e.timestamp or tick() })
			count = count + 1
		end
	end
	return { success = true, count = #entries, entries = entries }
end
local function handleNetworkOwnership(args)
	local scope, err = resolvePath(args.container_filter or args.scope or 'game:GetService("Workspace")')
	if not scope then
		return { success = false, error = err }
	end
	local results = {}
	for _, part in ipairs(scope:GetDescendants()) do
		if part:IsA("BasePart") then
			local ok, owner = pcall(function()
				return part:GetNetworkOwner()
			end)
			table.insert(results, {
				Name = part.Name,
				Path = getFullPath(part),
				clientOwned = ok and owner ~= nil,
				owner = ok and tostring(owner) or "server",
			})
		end
	end
	return { success = true, count = #results, parts = results }
end
local function handleCodeExec(args)
	local code = args.code or ""
	local url = args.url or ""

	if code == "" and url == "" then
		return { success = false, error = "code or url required" }
	end

	if url ~= "" then
		local okHttp, response = pcall(function()
			return game:HttpGet(url)
		end)
		if not okHttp then
			return { success = false, error = "Failed to fetch URL: " .. tostring(response) }
		end
		code = response
	end

	if args.identity_level then
		pcall(setthreadidentity, args.identity_level)
	else
		pcall(setthreadidentity, 8)
	end

	local envOverrides = type(args.environment_overrides) == "table" and args.environment_overrides or jsonDecode(args.environment_overrides)
	local ok, fn, compileErr = pcall(safeLoad, code)
	if not ok then
		return { success = false, error = "Compile error: " .. tostring(fn) }
	end
	if type(fn) ~= "function" then
		return { success = false, error = "Compile error: " .. tostring(compileErr or fn) }
	end
	if envOverrides then
		for k, v in pairs(envOverrides) do
			_G[k] = v
		end
	end

	if args.async then
		task.spawn(function()
			pcall(fn)
			if envOverrides then
				for k, _ in pairs(envOverrides) do
					_G[k] = nil
				end
			end
		end)
		return { success = true, async = true, message = "Code scheduled asynchronously" }
	end

	local ok2, r = pcall(fn)
	if envOverrides then
		for k, _ in pairs(envOverrides) do
			_G[k] = nil
		end
	end
	if not ok2 then
		return { success = false, error = "Runtime error: " .. tostring(r) }
	end
	return { success = true, result = serialize(r) }
end

local function handleCodeExecFile(args)
	local path = args.path or ""
	if path == "" then
		return { success = false, error = "path required" }
	end

	local okRead, content = pcall(readfile, path)
	if not okRead then
		return { success = false, error = "Failed to read file: " .. tostring(content) }
	end

	local code = content

	if args.identity_level then
		pcall(setthreadidentity, args.identity_level)
	else
		pcall(setthreadidentity, 8)
	end

	local envOverrides = type(args.environment_overrides) == "table" and args.environment_overrides or jsonDecode(args.environment_overrides)
	local ok, fn, compileErr = pcall(safeLoad, code)
	if not ok then
		return { success = false, error = "Compile error: " .. tostring(fn) }
	end
	if type(fn) ~= "function" then
		return { success = false, error = "Compile error: " .. tostring(compileErr or fn) }
	end
	if envOverrides then
		for k, v in pairs(envOverrides) do
			_G[k] = v
		end
	end

	if args.async then
		task.spawn(function()
			pcall(fn)
			if envOverrides then
				for k, _ in pairs(envOverrides) do
					_G[k] = nil
				end
			end
		end)
		return { success = true, async = true, message = "Code scheduled asynchronously" }
	end

	local ok2, r = pcall(fn)
	if envOverrides then
		for k, _ in pairs(envOverrides) do
			_G[k] = nil
		end
	end
	if not ok2 then
		return { success = false, error = "Runtime error: " .. tostring(r) }
	end
	return { success = true, result = serialize(r) }
end

local function handleWorkspaceObjects(args)
	local md = args.max_depth or 20
	local mr = args.max_results or 500
	local fc = args.class_filter or ""
	local results = {}
	local function walk(inst, d)
		if mr > 0 and #results >= mr then
			return
		end
		if d > md then
			return
		end
		if d > 0 then
			if fc == "" or inst.ClassName == fc then
				table.insert(results, { Name = inst.Name, ClassName = inst.ClassName, Path = getFullPath(inst) })
			end
		end
		for _, c in ipairs(inst:GetChildren()) do
			walk(c, d + 1)
		end
	end
	walk(workspace, 0)
	return { success = true, count = #results, objects = results }
end
local function handlePlayerState(args)
	args = args or {}
	if not LocalPlayer then
		return { success = false, error = "No LocalPlayer" }
	end
	local data = { DisplayName = LocalPlayer.DisplayName, UserId = LocalPlayer.UserId, Name = LocalPlayer.Name }
	if args.include_character ~= false and LocalPlayer.Character then
		data.CharacterPath = getFullPath(LocalPlayer.Character)
		local hum = LocalPlayer.Character:FindFirstChildOfClass("Humanoid")
		if hum then
			data.Health = hum.Health
			data.MaxHealth = hum.MaxHealth
			data.WalkSpeed = hum.WalkSpeed
			data.JumpPower = hum.JumpPower
			data.HipHeight = hum.HipHeight
		end
		local hrp = LocalPlayer.Character:FindFirstChild("HumanoidRootPart")
		if hrp then
			data.Position = serialize(hrp.Position)
		end
	end
	if args.include_leaderstats then
		local ls = LocalPlayer:FindFirstChild("leaderstats")
		if ls then
			local stats = {}
			for _, v in ipairs(ls:GetChildren()) do
				pcall(function() stats[v.Name] = v.Value end)
			end
			data.Leaderstats = stats
		end
	end
	if args.include_backpack then
		local bp = LocalPlayer:FindFirstChild("Backpack")
		if bp then
			local items = {}
			for _, c in ipairs(bp:GetChildren()) do
				table.insert(items, { Name = c.Name, ClassName = c.ClassName })
			end
			data.Backpack = items
		end
	end
	return { success = true, player = data }
end
local function handleRemoteFire(args)
	local rp = args.remote_path or ""
	if rp == "" then
		return { success = false, error = "remote_path required" }
	end
	local inst, err = resolvePath(rp)
	if not inst then
		return { success = false, error = err }
	end
	local fa = type(args.arguments) == "table" and args.arguments or jsonDecode(args.arguments) or (type(args.args) == "table" and args.args) or {}
	local method = args.method
	if not method then
		method = inst:IsA("RemoteFunction") and "InvokeServer" or "FireServer"
	end
	local ok, r = pcall(function()
		if method == "InvokeServer" or inst:IsA("RemoteFunction") then
			return inst:InvokeServer(table.unpack(fa))
		else
			inst:FireServer(table.unpack(fa))
			return { fired = true }
		end
	end)
	if not ok then
		return { success = false, error = "Failed: " .. tostring(r) }
	end
	return { success = true, result = serialize(r) }
end
local function handleRemoteConns(args)
	local rp = args.remote_path or ""
	if rp == "" then
		return { success = false, error = "remote_path required" }
	end
	local inst, err = resolvePath(rp)
	if not inst then
		return { success = false, error = err }
	end
	if type(getconnections) ~= "function" then
		return { success = false, error = "getconnections not supported" }
	end
	local sig = inst
	if typeof(inst) == "Instance" then
		if inst:IsA("RemoteEvent") or inst:IsA("UnreliableRemoteEvent") then
			sig = inst.OnClientEvent
		elseif inst:IsA("GuiButton") then
			sig = inst.Activated
		end
	end
	local ok, conns = pcall(getconnections, sig)
	if not ok or type(conns) ~= "table" then
		return { success = false, error = "Failed to inspect connections: " .. tostring(conns) }
	end
	local results = {}
	for _, c in ipairs(conns) do
		table.insert(results, { connected = c.Connected, enabled = c.Enabled, functionInfo = tostring(c.Function) })
	end
	return { success = true, count = #results, connections = results }
end
local function handleTreeExplore(args)
	local action = args.action or "walk"
	if action == "walk" then
		local root, err = resolvePath(args.start_path or "game")
		if not root then
			return { success = false, error = err }
		end
		local md = args.max_depth or 10
		local mr = args.max_results or 100
		local fc = args.class_filter or ""
		local np = args.name_pattern or ""
		local results = {}
		local function walk(inst, d)
			if mr > 0 and #results >= mr then
				return
			end
			if md >= 0 and d > md then
				return
			end
			if d > 0 then
				local match = true
				if fc ~= "" then
					local cls = {}
					for c in fc:gmatch("[^,]+") do
						cls[c:match("^%s*(.-)%s*$") or ""] = true
					end
					if next(cls) and not cls[inst.ClassName] then
						match = false
					end
				end
				if match and np ~= "" then
					if np:find("[*?]") and not np:find("[%^%$%(%)%[%]%+%-]") then
						local pat = "^" .. np:gsub("([%^%$%(%)%%%.%[%]%+%-])", "%%%1"):gsub("%*", ".*"):gsub("%?", ".") .. "$"
						match = inst.Name:lower():match(pat:lower()) ~= nil
					else
						local okPat, found = pcall(string.find, inst.Name:lower(), np:lower())
						match = okPat and found ~= nil or inst.Name:lower():find(np:lower(), 1, true) ~= nil
					end
				end
				if match then
					table.insert(results, { Name = inst.Name, ClassName = inst.ClassName, Path = getFullPath(inst) })
				end
			end
			for _, c in ipairs(inst:GetChildren()) do
				walk(c, d + 1)
			end
		end
		walk(root, 0)
		return { success = true, count = #results, instances = results }
	end
	if action == "class_collect" then
		local cn = args.class_name or ""
		if cn == "" then
			return { success = false, error = "class_name required" }
		end
		local root, err = resolvePath(args.scope or args.start_path or "game")
		if not root then
			return { success = false, error = err }
		end
		local mr = args.max_results or 200
		local nf = (args.name_filter or args.name_pattern or ""):lower()
		local incSub = args.include_subclasses == true
		local results = {}
		local function walk(inst)
			if mr > 0 and #results >= mr then
				return
			end
			local okCls = inst ~= game and (inst.ClassName == cn or (incSub and inst:IsA(cn)))
			if okCls and (nf == "" or inst.Name:lower():find(nf, 1, true)) then
				table.insert(results, { Name = inst.Name, ClassName = inst.ClassName, Path = getFullPath(inst) })
			end
			for _, c in ipairs(inst:GetChildren()) do
				walk(c)
			end
		end
		walk(root)
		return { success = true, count = #results, instances = results }
	end
	if action == "services" then
		local results = {}
		for _, c in ipairs(game:GetChildren()) do
			if c.ClassName:find("Service") or c.ClassName:find("Provider") or c.Name == "Workspace" then
				local entry = { Name = c.Name, ClassName = c.ClassName, Path = getFullPath(c) }
				if args.include_children then
					local kids = {}
					for _, k in ipairs(c:GetChildren()) do
						table.insert(kids, { Name = k.Name, ClassName = k.ClassName })
					end
					entry.children = kids
				end
				table.insert(results, entry)
			end
		end
		return { success = true, count = #results, services = results }
	end
	if action == "children" then
		local inst, err = resolvePath(args.instance_path or args.target_path or args.path or "game")
		if not inst then
			return { success = false, error = err }
		end
		local children = {}
		for _, c in ipairs(inst:GetChildren()) do
			table.insert(children, { Name = c.Name, ClassName = c.ClassName, Path = getFullPath(c) })
		end
		local durationMs = tonumber(args.duration_ms) or 0
		if durationMs > 0 then
			local events = {}
			local c1 = inst.ChildAdded:Connect(function(ch)
				table.insert(events, { event = "added", Name = ch.Name, ClassName = ch.ClassName, Path = getFullPath(ch) })
			end)
			local c2 = inst.ChildRemoved:Connect(function(ch)
				table.insert(events, { event = "removed", Name = ch.Name, ClassName = ch.ClassName })
			end)
			task.wait(math.min(durationMs / 1000, 30))
			pcall(function() c1:Disconnect() end)
			pcall(function() c2:Disconnect() end)
			return { success = true, count = #children, children = children, changes = events }
		end
		return { success = true, count = #children, children = children }
	end
	if action == "path_resolve" then
		local inst = resolvePath(args.path or "")
		if not inst then
			return { success = false, error = "Path not found" }
		end
		return { success = true, instance = { Name = inst.Name, ClassName = inst.ClassName, Path = getFullPath(inst) } }
	end
	if action == "subtree" then
		local root, err = resolvePath(args.start_path or "game")
		if not root then
			return { success = false, error = err }
		end
		local md = args.max_depth or 10
		local results = {}
		local function walk(inst, d)
			if md >= 0 and d > md then
				return nil
			end
			local e = { Name = inst.Name, ClassName = inst.ClassName, children = {} }
			for _, c in ipairs(inst:GetChildren()) do
				local s = walk(c, d + 1)
				if s then
					table.insert(e.children, s)
				end
			end
			if d > 0 or e.Name ~= "game" then
				return e
			end
			results = e.children
			return nil
		end
		walk(root, 0)
		return { success = true, tree = results }
	end
	if action == "proximity" then
		local pos = args.position or { x = 0, y = 0, z = 0 }
		local radius = args.radius or 50
		local root, err = resolvePath(args.scope or "game.Workspace")
		if not root then
			return { success = false, error = err }
		end
		local mr = args.max_results or 200
		local cfFilter = args.class_filter or ""
		local allowedCls = {}
		if cfFilter ~= "" then
			for cls in cfFilter:gmatch("[^,]+") do
				allowedCls[cls:match("^%s*(.-)%s*$") or ""] = true
			end
		end
		local results = {}
		local function walk(inst)
			if mr > 0 and #results >= mr then
				return
			end
			if next(allowedCls) == nil or allowedCls[inst.ClassName] then
				local ok, cf = pcall(function()
					return inst:GetPivot()
				end)
				if ok then
					local dx = cf.Position.X - (pos.x or 0)
					local dy = cf.Position.Y - (pos.y or 0)
					local dz = cf.Position.Z - (pos.z or 0)
					local dist = math.sqrt(dx * dx + dy * dy + dz * dz)
					if dist <= radius then
						table.insert(
							results,
							{ Name = inst.Name, ClassName = inst.ClassName, Path = getFullPath(inst), distance = dist }
						)
					end
				end
			end
			for _, c in ipairs(inst:GetChildren()) do
				walk(c)
			end
		end
		walk(root)
		return { success = true, count = #results, instances = results }
	end
	if action == "tag_collect" then
		local tagList = {}
		if type(args.tags) == "table" then
			tagList = args.tags
		elseif type(args.tags) == "string" then
			tagList = jsonDecode(args.tags) or { args.tags }
		elseif args.tag_name and args.tag_name ~= "" then
			tagList = { args.tag_name }
		end
		if #tagList == 0 then
			return { success = false, error = "tags or tag_name required" }
		end
		local mr = args.max_results or 200
		local results = {}
		local seen = {}
		for _, tn in ipairs(tagList) do
			local ok, instances = pcall(function()
				return CollectionService:GetTagged(tn)
			end)
			if ok and type(instances) == "table" then
				for _, inst in ipairs(instances) do
					if mr > 0 and #results >= mr then
						break
					end
					if not seen[inst] then
						seen[inst] = true
						table.insert(results, { Name = inst.Name, ClassName = inst.ClassName, Path = getFullPath(inst), tag = tn })
					end
				end
			end
		end
		return { success = true, count = #results, instances = results }
	end
	if action == "attribute_seek" then
		local an = args.attribute_name or ""
		local av = args.attribute_value
		local root, err = resolvePath(args.scope or "game")
		if not root then
			return { success = false, error = err }
		end
		local mr = args.max_results or 200
		local results = {}
		local function walk(inst)
			if mr > 0 and #results >= mr then
				return
			end
			local ha, val = pcall(function()
				return inst:GetAttribute(an)
			end)
			if ha and val ~= nil and (av == nil or val == av) then
				table.insert(results, { Name = inst.Name, ClassName = inst.ClassName, Path = getFullPath(inst) })
			end
			for _, c in ipairs(inst:GetChildren()) do
				walk(c)
			end
		end
		walk(root)
		return { success = true, count = #results, instances = results }
	end
	if action == "clickdetector" then
		local target = args.target_path or ""
		if target == "" then
			return { success = false, error = "target_path required" }
		end
		local inst, err = resolvePath(target)
		if not inst then
			return { success = false, error = err }
		end
		local cd = inst:FindFirstChildOfClass("ClickDetector")
		if not cd then
			return { success = false, error = "No ClickDetector" }
		end
		fireclickdetector(cd)
		return { success = true, message = "Fired ClickDetector" }
	end
	if action == "proximity_prompt" then
		local target = args.target_path or ""
		if target == "" then
			return { success = false, error = "target_path required" }
		end
		local inst, err = resolvePath(target)
		if not inst then
			return { success = false, error = err }
		end
		local pp = inst:FindFirstChildOfClass("ProximityPrompt")
		if not pp then
			return { success = false, error = "No ProximityPrompt" }
		end
		fireproximityprompt(pp)
		return { success = true, message = "Fired ProximityPrompt" }
	end
	if action == "nil_realm" then
		local fc = args.class_filter or args.filter_by_class or ""
		local mi = args.max_results or args.max_instances or 200
		if type(getnilinstances) ~= "function" then
			return { success = false, error = "getnilinstances not supported" }
		end
		local results = {}
		for _, c in ipairs(getnilinstances()) do
			if mi > 0 and #results >= mi then
				break
			end
			if fc == "" or c.ClassName == fc then
				table.insert(results, { Name = c.Name, ClassName = c.ClassName, Path = getFullPath(c) })
			end
		end
		return { success = true, count = #results, instances = results }
	end
	return { success = false, error = "Unknown action: " .. tostring(action) }
end
local function coercePropValue(v)
	if type(v) == "table" then
		if v.x ~= nil and v.y ~= nil and v.z ~= nil then
			if v.qw ~= nil then
				return CFrame.new(v.x, v.y, v.z, v.qx or 0, v.qy or 0, v.qz or 0, v.qw)
			end
			return Vector3.new(v.x, v.y, v.z)
		elseif v.x ~= nil and v.y ~= nil then
			return Vector2.new(v.x, v.y)
		elseif v.r ~= nil and v.g ~= nil and v.b ~= nil then
			return Color3.new(v.r, v.g, v.b)
		end
	elseif type(v) == "string" and v:sub(1, 5) == "Enum." then
		local parts = {}
		for part in v:gmatch("[^.]+") do
			table.insert(parts, part)
		end
		if #parts == 3 then
			local okE, enumVal = pcall(function()
				return Enum[parts[2]][parts[3]]
			end)
			if okE and enumVal ~= nil then
				return enumVal
			end
		end
	end
	return v
end

local function handlePropertyRead(args)
	local inst, err = resolvePath(args.instance_path or args.target_path or args.path or "game")
	if not inst then
		return { success = false, error = err }
	end
	local pn = args.property_list or args.properties or args.property_map
	if type(pn) == "string" then
		pn = jsonDecode(pn)
	end
	if type(pn) ~= "table" then
		pn = { "Name", "ClassName" }
	end
	local result = { _path = getFullPath(inst), _className = inst.ClassName }
	for _, p in ipairs(pn) do
		local ok, v = pcall(function()
			return inst[p]
		end)
		if ok then
			result[p] = serialize(v)
		end
	end
	return { success = true, data = result }
end
local function handleGuiInject(args)
	local gt = args.gui_type or "ScreenGui"
	local gn = args.name or args.gui_name or "McpOverlay"
	local pp = args.parent_path or 'game:GetService("CoreGui")'
	local parent, err = resolvePath(pp)
	if not parent then
		parent = gethui()
	end
	local rawProps = args.property_map or args.property_list or args.properties
	local props = type(rawProps) == "table" and rawProps or jsonDecode(rawProps) or {}
	local childrenDef = type(args.children) == "table" and args.children or jsonDecode(args.children)
	local function buildGui(def, parentInst)
		local cls = def.class_name or def.ClassName or def.type or "Frame"
		local el = Instance.new(cls)
		if def.name or def.Name then el.Name = def.name or def.Name end
		for k, v in pairs(def) do
			if k ~= "class_name" and k ~= "ClassName" and k ~= "type" and k ~= "children" and k ~= "name" and k ~= "Name" then
				pcall(function() el[k] = coercePropValue(v) end)
			end
		end
		if type(def.properties) == "table" then
			for k, v in pairs(def.properties) do
				pcall(function() el[k] = coercePropValue(v) end)
			end
		end
		el.Parent = parentInst
		if type(def.children) == "table" then
			for _, childDef in ipairs(def.children) do
				pcall(buildGui, childDef, el)
			end
		end
	end
	local ok, ng = pcall(function()
		local inst = Instance.new(gt)
		inst.Name = gn
		for k, v in pairs(props) do
			pcall(function() inst[k] = coercePropValue(v) end)
		end
		inst.Parent = parent
		if type(childrenDef) == "table" then
			for _, childDef in ipairs(childrenDef) do
				pcall(buildGui, childDef, inst)
			end
		end
		return inst
	end)
	if not ok then
		return { success = false, error = "GUI create failed: " .. tostring(ng) }
	end
	return { success = true, name = gn, instance_path = getFullPath(ng) }
end
local function handleGuiDump(args)
	local root = gethui()
	if args.root_container == "CoreGui" then
		root = CoreGui
	elseif args.root_container == "PlayerGui" and LocalPlayer then
		root = LocalPlayer:FindFirstChild("PlayerGui") or root
	elseif args.root_container == "StarterGui" then
		pcall(function() root = cloneref(game:GetService("StarterGui")) end)
	end
	local md = args.max_depth or 10
	local results = {}
	local function walk(inst, d)
		if d > md then
			return
		end
		local e = { Name = inst.Name, ClassName = inst.ClassName }
		if
			inst.ClassName:find("Gui")
			or inst.ClassName:find("Button")
			or inst.ClassName:find("Label")
			or inst.ClassName:find("Box")
		then
			for _, p in ipairs({ "Position", "Size", "Text", "TextColor3", "BackgroundColor3", "Visible" }) do
				local ok, v = pcall(function()
					return inst[p]
				end)
				if ok then
					e[p] = serialize(v)
				end
			end
		end
		e.children = {}
		for _, c in ipairs(inst:GetChildren()) do
			table.insert(e.children, walk(c, d + 1))
		end
		return e
	end
	for _, c in ipairs(root:GetChildren()) do
		table.insert(results, walk(c, 0))
	end
	return { success = true, guiTree = results }
end
local function handleFileOp(args)
	local a = args.action or "read"
	local p = args.path or ""
	if a == "read" then
		if p == "" then
			return { success = false, error = "path required" }
		end
		local ok, c = pcall(readfile, p)
		if not ok then
			return { success = false, error = "readfile failed" }
		end
		return { success = true, path = p, content = c, size = #c }
	end
	if a == "write" then
		local c = args.content or ""
		if p == "" then
			return { success = false, error = "path required" }
		end
		pcall(writefile, p, c)
		return { success = true, path = p, bytes = #c }
	end
	if a == "delete" then
		if p == "" then
			return { success = false, error = "path required" }
		end
		if type(isfolder) == "function" and isfolder(p) and type(delfolder) == "function" then
			pcall(delfolder, p)
		else
			pcall(delfile, p)
		end
		return { success = true, deleted = p }
	end
	if a == "list" then
		local ok, files = pcall(listfiles, p)
		if not ok then
			return { success = false, error = "listfiles failed" }
		end
		local r = {}
		for _, f in ipairs(files) do
			table.insert(r, { name = f, isFile = pcall(isfile, f) and isfile(f) or false })
		end
		return { success = true, count = #r, files = r }
	end
	return { success = false, error = "Unknown action" }
end
local function handleHiddenProp(args)
	local a = args.action or "get"
	local prop = args.property or ""
	local path = args.instance_path or ""
	if prop == "" then
		return { success = false, error = "property required" }
	end
	local inst, err = resolvePath(path)
	if not inst then
		return { success = false, error = err }
	end
	if a == "get" then
		local ok, val = pcall(gethiddenproperty, inst, prop)
		if not ok then
			return { success = false, error = "Cannot read hidden property" }
		end
		return { success = true, property = prop, value = serialize(val) }
	end
	if a == "set" then
		local val = args.value
		local ok = pcall(sethiddenproperty, inst, prop, val)
		if not ok then
			return { success = false, error = "Cannot set hidden property" }
		end
		return { success = true, property = prop }
	end
	if a == "make_scriptable" then
		pcall(setscriptable, inst, prop, true)
		return { success = true, message = prop .. " is now scriptable" }
	end
	return { success = false, error = "Unknown action" }
end
local function handleTeleport(args)
	if not LocalPlayer or not LocalPlayer.Character then
		return { success = false, error = "No character" }
	end
	local hrp = LocalPlayer.Character:FindFirstChild("HumanoidRootPart")
	if not hrp then
		return { success = false, error = "No HumanoidRootPart" }
	end
	local tType = args.target_type
	local targetName = args.target_name or args.player or args.player_name or args.target_part or args.target_path
	if not tType then
		if args.coordinates or (args.x ~= nil and args.y ~= nil and args.z ~= nil) then
			tType = "coordinates"
		elseif args.player or args.player_name then
			tType = "player"
		elseif args.target_part or args.target_path or args.target_name then
			tType = "instance"
		end
	end
	if tType == "coordinates" then
		local c = args.coordinates or { x = args.x or 0, y = args.y or 0, z = args.z or 0 }
		hrp.CFrame = CFrame.new(Vector3.new(tonumber(c.x) or 0, tonumber(c.y) or 0, tonumber(c.z) or 0))
		return { success = true, targetType = "coordinates", position = serialize(hrp.Position) }
	elseif tType == "player" then
		local q = tostring(targetName or ""):lower()
		local targetPlayer = nil
		for _, p in ipairs(Players:GetPlayers()) do
			if p ~= LocalPlayer and (p.Name:lower() == q or p.DisplayName:lower() == q or p.Name:lower():find(q, 1, true)) then
				targetPlayer = p
				break
			end
		end
		if not targetPlayer or not targetPlayer.Character then
			return { success = false, error = "Target player or character not found: " .. tostring(targetName) }
		end
		local tHrp = targetPlayer.Character:FindFirstChild("HumanoidRootPart")
		if not tHrp then
			return { success = false, error = "Target player has no HumanoidRootPart" }
		end
		hrp.CFrame = tHrp.CFrame * CFrame.new(0, 0, 3)
		return { success = true, targetType = "player", player = targetPlayer.Name, position = serialize(hrp.Position) }
	elseif tType == "instance" then
		local inst = resolvePath(tostring(targetName or ""))
		if not inst then
			return { success = false, error = "Instance not found: " .. tostring(targetName) }
		end
		local okPivot, cf = pcall(function() return inst:GetPivot() end)
		if okPivot and cf then
			hrp.CFrame = cf + Vector3.new(0, 3, 0)
			return { success = true, targetType = "instance", path = getFullPath(inst), position = serialize(hrp.Position) }
		elseif inst:IsA("BasePart") then
			hrp.CFrame = inst.CFrame + Vector3.new(0, 3, 0)
			return { success = true, targetType = "instance", path = getFullPath(inst), position = serialize(hrp.Position) }
		end
		return { success = false, error = "Instance has no 3D position: " .. getFullPath(inst) }
	elseif tType == "mouse" then
		local m = LocalPlayer:GetMouse()
		if m and m.Hit then
			hrp.CFrame = m.Hit + Vector3.new(0, 3, 0)
			return { success = true, targetType = "mouse", position = serialize(hrp.Position) }
		end
		return { success = false, error = "Mouse hit unavailable" }
	end
	return { success = false, error = "Teleport target required (coordinates, player, target_part, or mouse)" }
end

local function handleStateBypass(args)
	if not LocalPlayer or not LocalPlayer.Character then
		return { success = false, error = "No character" }
	end
	local hum = LocalPlayer.Character:FindFirstChildOfClass("Humanoid")
	if not hum then
		return { success = false, error = "No Humanoid" }
	end
	local rawMap = args.property_map or args.properties
	if rawMap ~= nil then
		local pmap = type(rawMap) == "table" and rawMap or jsonDecode(rawMap)
		if type(pmap) == "table" then
			local applied = {}
			local prev = {}
			local prevNoclip = {}
			for k, v in pairs(pmap) do
				if k == "Noclip" or k == "noclip" then
					local nc = (v == true)
					for _, part in ipairs(LocalPlayer.Character:GetDescendants()) do
						if part:IsA("BasePart") then
							prevNoclip[part] = part.CanCollide
							part.CanCollide = not nc
						end
					end
					if nc then
						if G_GET("MCP_NOCLIP_CONN") then
							pcall(function() G_GET("MCP_NOCLIP_CONN"):Disconnect() end)
						end
						G_SET("MCP_NOCLIP_CONN", RunService.Stepped:Connect(function()
							if LocalPlayer and LocalPlayer.Character then
								for _, part in ipairs(LocalPlayer.Character:GetDescendants()) do
									if part:IsA("BasePart") then part.CanCollide = false end
								end
							end
						end))
					else
						if G_GET("MCP_NOCLIP_CONN") then
							pcall(function() G_GET("MCP_NOCLIP_CONN"):Disconnect() end)
							G_SET("MCP_NOCLIP_CONN", nil)
						end
					end
					applied[k] = nc
				elseif k == "InfiniteJump" or k == "infinite_jump" then
					local ij = (v == true)
					if G_GET("MCP_INFJUMP_CONN") then
						pcall(function() G_GET("MCP_INFJUMP_CONN"):Disconnect() end)
						G_SET("MCP_INFJUMP_CONN", nil)
					end
					if ij then
						local uis = game:GetService("UserInputService")
						G_SET("MCP_INFJUMP_CONN", uis.JumpRequest:Connect(function()
							if LocalPlayer and LocalPlayer.Character then
								local h = LocalPlayer.Character:FindFirstChildOfClass("Humanoid")
								if h then h:ChangeState(Enum.HumanoidStateType.Jumping) end
							end
						end))
					end
					applied[k] = ij
				else
					pcall(function()
						prev[k] = hum[k]
						hum[k] = v
						applied[k] = hum[k]
					end)
				end
			end
			local dur = tonumber(args.duration) or 0
			if dur > 0 then
				task.delay(dur, function()
					for k, pv in pairs(prev) do
						pcall(function() hum[k] = pv end)
					end
					if applied.Noclip then
						if G_GET("MCP_NOCLIP_CONN") then
							pcall(function() G_GET("MCP_NOCLIP_CONN"):Disconnect() end)
							G_SET("MCP_NOCLIP_CONN", nil)
						end
						for part, canCol in pairs(prevNoclip) do
							pcall(function() part.CanCollide = canCol end)
						end
					end
					if applied.InfiniteJump and G_GET("MCP_INFJUMP_CONN") then
						pcall(function() G_GET("MCP_INFJUMP_CONN"):Disconnect() end)
						G_SET("MCP_INFJUMP_CONN", nil)
					end
				end)
			end
			return { success = true, applied = applied, duration = dur }
		end
	end

	local a = args.action or "speed"
	if a == "noclip" then
		local state = args.state ~= false
		for _, part in ipairs(LocalPlayer.Character:GetDescendants()) do
			if part:IsA("BasePart") then
				part.CanCollide = not state
			end
		end
		return { success = true }
	end
	if a == "speed" then
		hum.WalkSpeed = args.walk_speed or 50
		return { success = true }
	end
	if a == "jump" then
		hum.JumpPower = args.jump_power or 100
		return { success = true }
	end
	if a == "health" then
		if args.mode == "heal_to_full" then
			hum.Health = hum.MaxHealth
		else
			hum.Health = args.health_value or hum.MaxHealth
		end
		return { success = true }
	end
	if a == "teleport" then
		return handleTeleport(args)
	end
	return { success = false, error = "Unknown action" }
end
local function handleInputSim(args)
	local a = args.action or "mouse_click"
	if a == "key_press" then
		local key = args.key_code or args.key or ""
		if key == "" then
			return { success = false, error = "key_code required" }
		end
		local vk = Enum.KeyCode[key]
		if not vk then
			return { success = false, error = "Unknown key: " .. tostring(key) }
		end
		if VirtualInputManager then
			pcall(function()
				VirtualInputManager:SendKeyEvent(true, vk, false, game)
				task.wait(0.03)
				VirtualInputManager:SendKeyEvent(false, vk, false, game)
			end)
			return { success = true, key = key }
		end
		return { success = false, error = "VirtualInputManager not available" }
	end
	if a == "mouse_click" then
		if VirtualInputManager then
			pcall(function()
				VirtualInputManager:SendMouseButtonEvent(0, 0, 0, true, game, 0)
				task.wait(0.03)
				VirtualInputManager:SendMouseButtonEvent(0, 0, 0, false, game, 0)
			end)
			return { success = true }
		end
		return { success = false, error = "VirtualInputManager not available" }
	end
	if a == "char_move" or a == "character_motion_controller" then
		if not LocalPlayer or not LocalPlayer.Character then
			return { success = false, error = "No character" }
		end
		local hum = LocalPlayer.Character:FindFirstChildOfClass("Humanoid")
		if not hum then
			return { success = false, error = "No Humanoid" }
		end
		local hrp = LocalPlayer.Character:FindFirstChild("HumanoidRootPart")
		if not hrp then
			return { success = false, error = "No HRP" }
		end
		local x = args.target_x or (args.target_position and args.target_position.x) or hrp.Position.X
		local y = args.target_y or (args.target_position and args.target_position.y) or hrp.Position.Y
		local z = args.target_z or (args.target_position and args.target_position.z) or hrp.Position.Z

		if args.sprint and VirtualInputManager then
			pcall(function() VirtualInputManager:SendKeyEvent(true, Enum.KeyCode.LeftShift, false, game) end)
		end

		hum:MoveTo(Vector3.new(x, y, z))

		if args.sprint or args.jump_at_end or args.jump then
			local conn
			conn = hum.MoveToFinished:Connect(function(reached)
				if args.sprint and VirtualInputManager then
					pcall(function() VirtualInputManager:SendKeyEvent(false, Enum.KeyCode.LeftShift, false, game) end)
				end
				if reached and (args.jump_at_end or args.jump) then
					hum.Jump = true
				end
				if conn then
					conn:Disconnect()
				end
			end)
		end

		return { success = true, action = "moving", target = { x = x, y = y, z = z } }
	end
	return { success = false, error = "Unknown input action" }
end
local function handleSandboxExec(args)
	pcall(setthreadidentity, 8)
	local code = args.code or ""
	if code == "" then
		return { success = false, error = "code required" }
	end
	local ok, fn, compileErr = pcall(safeLoad, code)
	if not ok then
		return { success = false, error = "Compile: " .. tostring(fn) }
	end
	if type(fn) ~= "function" then
		return { success = false, error = "Compile: " .. tostring(compileErr or fn) }
	end
	local ok2, r = pcall(fn)
	if not ok2 then
		return { success = false, error = "Runtime: " .. tostring(r) }
	end
	return { success = true, result = serialize(r) }
end

local function handleGetLoadedModules(args)
	local filter = (args.filter_by_name or ""):lower()
	local max = args.max_results or 100
	local results = {}
	local count = 0
	local ok, modules = pcall(getloadedmodules)
	if not ok then
		return { success = false, error = "getloadedmodules not supported" }
	end
	for _, m in ipairs(modules) do
		if count >= max then
			break
		end
		if filter == "" or m.Name:lower():find(filter, 1, true) then
			local entry = { Name = m.Name, ClassName = m.ClassName, Path = getFullPath(m) }
			if args.include_source then
				local ok2, bc = pcall(getscriptbytecode, m)
				if ok2 then
					entry.BytecodeSize = #(bc or "")
				end
			end
			table.insert(results, entry)
			count = count + 1
		end
	end
	return { success = true, count = #results, modules = results }
end

local function handleRunningScripts(args)
	local filter = args.filter_by_class or ""
	local max = args.max_scripts or 100
	local incSrc = args.include_source or false
	local results = {}
	local count = 0
	local ok, scripts = pcall(getrunningscripts)
	if not ok then
		return { success = false, error = "getrunningscripts not supported" }
	end
	for _, s in ipairs(scripts) do
		if count >= max then
			break
		end
		if filter == "" or s.ClassName == filter then
			local entry = { Name = s.Name, ClassName = s.ClassName, Path = getFullPath(s) }
			if incSrc then
				local ok2, bc = pcall(getscriptbytecode, s)
				if ok2 then
					entry.BytecodeSize = #(bc or "")
				end
			end
			table.insert(results, entry)
			count = count + 1
		end
	end
	return { success = true, count = #results, scripts = results }
end

local function handleScriptSource(args)
	local path = args.script_path or args.target_path or args.path or args.target_part or args.instance_path or args.target or args.instance or ""
	if path == "" then
		return { success = false, error = "script_path or target_path required" }
	end
	local inst, err = resolvePath(path)
	if not inst then
		return { success = false, error = err }
	end

	-- Decompile by default if decompile is available and not explicitly disabled
	if args.decompile ~= false then
		local decompilerFn = decompile or (_G and _G.decompile)
		if type(decompilerFn) == "function" then
			local okDec, decSrc = pcall(decompilerFn, inst)
			if okDec and type(decSrc) == "string" and decSrc ~= "" then
				return {
					success = true,
					name = inst.Name,
					className = inst.ClassName,
					path = getFullPath(inst),
					decompiled = true,
					source = decSrc,
					engine = "unc_decompile",
				}
			end
		end
	end

	local ok, bc = pcall(getscriptbytecode, inst)
	if not ok then
		return { success = false, error = "getscriptbytecode not supported or script has no bytecode" }
	end
	return {
		success = true,
		name = inst.Name,
		className = inst.ClassName,
		path = getFullPath(inst),
		bytecode = bc,
		bytecodeSize = #(bc or ""),
	}
end

local function handleScriptClosure(args)
	local path = args.script_path or ""
	if path == "" then
		return { success = false, error = "script_path required" }
	end
	local inst, err = resolvePath(path)
	if not inst then
		return { success = false, error = err }
	end
	local ok, fn = pcall(getscriptclosure, inst)
	if not ok then
		return { success = false, error = "getscriptclosure not supported" }
	end
	return { success = true, name = inst.Name, hasClosure = fn ~= nil, closureType = typeof(fn) }
end

local function handleScriptHash(args)
	local path = args.script_path or ""
	if path == "" then
		return { success = false, error = "script_path required" }
	end
	local inst, err = resolvePath(path)
	if not inst then
		return { success = false, error = err }
	end
	local ok, hash = pcall(getscripthash, inst)
	if not ok then
		return { success = false, error = "getscripthash not supported" }
	end
	return { success = true, name = inst.Name, hash = hash }
end

local function handleCallingScript()
	local ok, s = pcall(getcallingscript)
	if not ok then
		return { success = false, error = "getcallingscript not supported" }
	end
	if not s then
		return { success = true, script = nil }
	end
	return { success = true, script = { Name = s.Name, ClassName = s.ClassName, Path = getFullPath(s) } }
end

local function handleScriptEnv(args)
	local path = args.script_path or ""
	if path == "" then
		return { success = false, error = "script_path required" }
	end
	local inst, err = resolvePath(path)
	if not inst then
		return { success = false, error = err }
	end
	local ok, env = pcall(getsenv, inst)
	if not ok then
		return { success = false, error = "getsenv not supported or script not running" }
	end
	local keys = {}
	local maxK = args.max_keys or 50
	local count = 0
	for k, v in pairs(env) do
		if count >= maxK then
			break
		end
		table.insert(keys, { key = tostring(k), valueType = typeof(v) })
		count = count + 1
	end
	return { success = true, name = inst.Name, environment = keys, totalKeys = count }
end

local function handleRobloxEnv()
	local ok, env = pcall(getrenv)
	if not ok then
		return { success = false, error = "getrenv not supported" }
	end
	local keys = {}
	local count = 0
	for k, v in pairs(env) do
		if count >= 100 then
			break
		end
		table.insert(keys, { key = tostring(k), valueType = typeof(v) })
		count = count + 1
	end
	return { success = true, environment = keys, totalKeys = count }
end

local function handleScriptDecompiler(args)
	local path = args.script_path or args.target_path or args.path or args.target_part or args.instance_path or args.target or args.instance or ""
	if path == "" then
		return { success = false, error = "script_path or target_path required" }
	end
	local inst, err = resolvePath(path)
	if not inst then
		return { success = false, error = err }
	end
	local decompilerFn = decompile or (_G and _G.decompile)
	if type(decompilerFn) == "function" then
		local okDec, decSrc = pcall(decompilerFn, inst)
		if okDec and type(decSrc) == "string" and decSrc ~= "" then
			return {
				success = true,
				name = inst.Name,
				className = inst.ClassName,
				path = getFullPath(inst),
				decompiled = true,
				source = decSrc,
				engine = "unc_decompile",
			}
		end
	end
	if type(getscriptbytecode) == "function" then
		local ok, bc = pcall(getscriptbytecode, inst)
		if ok and type(bc) == "string" then
			return {
				success = true,
				name = inst.Name,
				className = inst.ClassName,
				path = getFullPath(inst),
				decompiled = false,
				bytecodeSize = #bc,
				message = "Bytecode retrieved. UNC decompile() not supported on this executor.",
			}
		end
	end
	return { success = false, error = "Decompilation not supported on this executor" }
end

local function handleSandboxAnalysis(args)
	local identity = 0
	pcall(function()
		identity = getthreadidentity()
	end)
	local isExecutor = false
	pcall(function()
		isExecutor = isexecutorclosure(function() end)
	end)
	local caps = {
		has_getgc = pcall(getgc) or false,
		has_getreg = pcall(getreg) or false,
		has_hookfunction = pcall(hookfunction, function() end, function() end) or false,
		has_getscriptbytecode = pcall(getscriptbytecode, Instance.new("LocalScript")) or false,
	}
	return { success = true, threadIdentity = identity, isExecutorContext = isExecutor, capabilities = caps }
end

local function handleMetatableSeer(args)
	local target = args.target_path or ""
	if target == "" then
		return { success = false, error = "target_path required" }
	end
	local inst, err = resolvePath(target)
	if not inst then
		return { success = false, error = err }
	end
	local mt = getrawmetatable(inst)
	if not mt then
		return { success = true, hasMetatable = false }
	end
	local methods = args.metamethods
		or {
			"__index",
			"__newindex",
			"__call",
			"__namecall",
			"__tostring",
			"__gc",
			"__eq",
			"__add",
			"__sub",
			"__mul",
			"__div",
			"__unm",
			"__len",
			"__lt",
			"__le",
			"__concat",
			"__mode",
		}
	local result = {}
	for _, m in ipairs(methods) do
		result[m] = mt[m] ~= nil
	end
	return { success = true, hasMetatable = true, metamethods = result, isReadonly = (type(isreadonly) == "function" and isreadonly(mt)) or false }
end

local function handleMetatableModifier(args)
	local target = args.target_path or ""
	if target == "" then
		return { success = false, error = "target_path required" }
	end
	local inst, err = resolvePath(target)
	if not inst then
		return { success = false, error = err }
	end
	local action = args.action or "read"
	if action == "set_readonly" then
		local state = args.state
		if state == nil then
			state = false
		end
		local ok2 = pcall(setreadonly, getrawmetatable(inst), state)
		if not ok2 then
			return { success = false, error = "setreadonly failed" }
		end
		return { success = true, action = "set_readonly", state = state }
	end
	if action == "set_raw" then
		if not args.new_metatable then
			return { success = false, error = "new_metatable required" }
		end
		pcall(setrawmetatable, inst, args.new_metatable)
		return { success = true, action = "set_raw" }
	end
	return { success = false, error = "Unknown action: " .. tostring(action) }
end

local function handleFuncInterceptor(args)
	local action = args.action or "install"
	local funcPath = args.function_path or args.target or ""
	if funcPath == "" then
		return { success = false, error = "target or function_path required" }
	end
	local target
	local isInstance = false
	local inst = resolvePath(funcPath)
	if inst then
		target = inst
		isInstance = true
	else
		local ok, fn = pcall(safeLoad, "return " .. funcPath)
		if ok and type(fn) == "function" then
			local ok2, resolved = pcall(fn)
			if ok2 then
				target = resolved
			end
		end
	end
	if not target then
		return { success = false, error = "Cannot resolve: " .. funcPath }
	end
	local hookCode = args.hook_code or args.callback_source or ""
	local hookFn = nil
	if hookCode ~= "" then
		local ok3, compiled, cErr = pcall(safeLoad, hookCode)
		if not ok3 or type(compiled) ~= "function" then
			return { success = false, error = "Failed to compile hook: " .. tostring(cErr or compiled) }
		end
		hookFn = compiled
	end
	if action == "install" and hookFn then
		if type(hookfunction) ~= "function" then
			return { success = false, error = "hookfunction not supported" }
		end
		local hookType = args.hook_type or "replace"
		local origRef
		local wrapper = hookFn
		if hookType == "pre" then
			wrapper = function(...)
				pcall(hookFn, ...)
				return origRef(...)
			end
		elseif hookType == "post" then
			wrapper = function(...)
				local rets = { origRef(...) }
				pcall(hookFn, rets, ...)
				return table.unpack(rets)
			end
		end
		local ok4, orig = pcall(hookfunction, target, type(newcclosure) == "function" and newcclosure(wrapper) or wrapper)
		if not ok4 then
			return { success = false, error = "hookfunction failed: " .. tostring(orig) }
		end
		origRef = orig
		return { success = true, action = "installed", hookType = hookType, hasOriginal = orig ~= nil }
	end
	if action == "remove" then
		return { success = true, action = "removed", note = "Hook removal requires original reference, use with care" }
	end
	return { success = true, action = "inspected", type = typeof(target), isInstance = isInstance }
end

local function handleClosureType(args)
	local path = args.closure_path or ""
	if path == "" then
		return { success = false, error = "closure_path required" }
	end
	local ok, fn = pcall(safeLoad, "return " .. path)
	if not ok or type(fn) ~= "function" then
		local inst = resolvePath(path)
		if inst then
			local ok2, sc = pcall(getscriptclosure, inst)
			if not ok2 then
				return { success = false, error = "Cannot resolve to a closure" }
			end
			fn = sc
		else
			return { success = false, error = "Cannot resolve: " .. path }
		end
	end
	local ok3, resolved = pcall(fn)
	if not ok3 then
		return { success = false, error = "Cannot evaluate: " .. path }
	end
	local result = { type = typeof(resolved) }
	pcall(function()
		result.isCClosure = iscclosure(resolved)
	end)
	pcall(function()
		result.isLClosure = islclosure(resolved)
	end)
	pcall(function()
		result.isExecutorClosure = isexecutorclosure(resolved)
	end)
	return { success = true, closure = result }
end

local function handleRegistryScan(args)
	local filter = (args.filter_key or ""):lower()
	local filterType = (args.filter_type or "all"):lower()
	local max = args.max_results or 200
	local ok, reg = pcall(getreg)
	if not ok then
		return { success = false, error = "getreg not supported" }
	end
	local results = {}
	local count = 0
	for k, v in pairs(reg) do
		if count >= max then
			break
		end
		local ks = tostring(k)
		local vt = typeof(v):lower()
		local typeOk = (filterType == "" or filterType == "all" or vt:find(filterType, 1, true))
		if typeOk and (filter == "" or ks:lower():find(filter, 1, true)) then
			table.insert(results, { key = ks, valueType = typeof(v) })
			count = count + 1
		end
	end
	return { success = true, count = #results, entries = results }
end

local function handleGCScan(args)
	local filterType = (args.filter_type or "all"):lower()
	local includeTables = args.include_tables or (filterType == "table" or filterType == "all")
	local max = args.max_results or 200
	local ok, objects = pcall(function()
		return getgc(includeTables)
	end)
	if not ok then
		return { success = false, error = "getgc not supported" }
	end
	local results = {}
	local count = 0
	for _, v in pairs(objects) do
		if count >= max then
			break
		end
		local vt = typeof(v)
		if filterType == "" or filterType == "all" or vt:lower():find(filterType, 1, true) then
			table.insert(results, { type = vt, ref = tostring(v):sub(1, 80) })
			count = count + 1
		end
	end
	return { success = true, count = #results, objects = results }
end

local function handleClosureInspect(args)
	local path = args.closure_path or args.function_ref or args.function_path or ""
	if path == "" then
		return { success = false, error = "function_ref or closure_path required" }
	end
	local ok, fn = pcall(safeLoad, "return " .. path)
	if not ok or type(fn) ~= "function" then
		return { success = false, error = "Cannot resolve closure" }
	end
	local ok2, resolved = pcall(fn)
	if not ok2 or type(resolved) ~= "function" then
		return { success = false, error = "Not a function" }
	end
	local upvalues = {}
	pcall(function()
		local getupvs = (debug and rawget(debug, "getupvalues")) or getupvalues
		if type(getupvs) == "function" then
			for i, v in pairs(getupvs(resolved)) do
				table.insert(upvalues, { index = i, valueType = typeof(v), preview = tostring(v):sub(1, 60) })
			end
		elseif debug and rawget(debug, "getupvalue") then
			for i = 1, 100 do
				local n, v = debug.getupvalue(resolved, i)
				if not n then break end
				table.insert(upvalues, { name = n, valueType = typeof(v) })
			end
		end
	end)
	local constants = {}
	pcall(function()
		local getconsts = (debug and rawget(debug, "getconstants")) or getconstants
		if type(getconsts) == "function" then
			for i, v in pairs(getconsts(resolved)) do
				table.insert(constants, { index = i, valueType = typeof(v), value = tostring(v):sub(1, 60) })
			end
		elseif debug and rawget(debug, "getconstant") then
			for i = 1, 100 do
				local n, v = debug.getconstant(resolved, i)
				if not n then break end
				table.insert(constants, { index = n, valueType = typeof(v) })
			end
		end
	end)
	return {
		success = true,
		upvalues = upvalues,
		constants = constants,
		upvalueCount = #upvalues,
		constantCount = #constants,
	}
end

local function handleDumpConstants(args)
	local path = args.function_path or ""
	if path == "" then
		return { success = false, error = "function_path required" }
	end
	local ok, fn = pcall(safeLoad, "return " .. path)
	if not ok or type(fn) ~= "function" then
		return { success = false, error = "Cannot resolve function" }
	end
	local ok2, resolved = pcall(fn)
	if not ok2 or type(resolved) ~= "function" then
		return { success = false, error = "Not a function" }
	end
	local constants = {}
	local upvalues = {}
	pcall(function()
		for i = 1, 100 do
			local n, v = debug.getconstant(resolved, i)
			if not n then
				break
			end
			table.insert(constants, { index = n, value = tostring(v), type = typeof(v) })
		end
	end)
	pcall(function()
		for i = 1, 100 do
			local n, v = debug.getupvalue(resolved, i)
			if not n then
				break
			end
			table.insert(upvalues, { name = n, value = tostring(v), type = typeof(v) })
		end
	end)
	return {
		success = true,
		constants = constants,
		upvalues = upvalues,
		constantCount = #constants,
		upvalueCount = #upvalues,
	}
end

local function handleDebugInfo(args)
	local path = args.function_path or args.function_ref or args.closure_path or ""
	if path == "" then
		return { success = false, error = "function_ref or function_path required" }
	end
	local ok, fn = pcall(safeLoad, "return " .. path)
	if not ok or type(fn) ~= "function" then
		return { success = false, error = "Cannot resolve function" }
	end
	local ok2, resolved = pcall(fn)
	if not ok2 or type(resolved) ~= "function" then
		return { success = false, error = "Not a function" }
	end
	local info = {}
	local stack = {}
	pcall(function()
		if type(debug) == "table" and type(debug.info) == "function" then
			local src, line, name = debug.info(resolved, "sln")
			local nparams, isvar = debug.info(resolved, "a")
			info = {
				name = name or "?",
				source = src or "?",
				currentline = line,
				numParams = nparams,
				isVararg = isvar,
				func = true,
			}
		elseif type(debug) == "table" and type(rawget(debug, "getinfo")) == "function" then
			local okGi, di = pcall(function()
				local gi = rawget(debug, "getinfo")
				if type(gi) == "function" then
					return gi(resolved)
				end
				return nil
			end)
			if okGi and type(di) == "table" then
				info = {
					name = di.name,
					source = di.source,
					currentline = di.currentline,
					linedefined = di.linedefined,
					func = di.func ~= nil,
					isVararg = di.isvararg,
				}
			end
		end
	end)
	pcall(function()
		if type(debug) == "table" and type(debug.info) == "function" then
			for i = 1, 20 do
				local src, line, name = debug.info(i, "sln")
				if not src and not line then
					break
				end
				table.insert(stack, { name = name or "?", source = src or "?", line = line or 0 })
			end
		elseif type(debug) == "table" and type(debug.traceback) == "function" then
			table.insert(stack, { traceback = debug.traceback("", 2) })
		end
	end)
	return { success = true, info = info, stackTrace = stack }
end

local function handleRemoteSpy(args)
	local action = args.action or args.operation or "install"
	if not action then
		return { success = false, error = "No action specified" }
	end

	local filter = args.filter_remote_path or ""
	local maxLog = args.max_log_entries or args.max_logs or 500

	-- Initialize global state
	if not G_GET("MCP_SPY_INIT") then
		G_SET("MCP_SPY_INIT", true)
		G_SET("MCP_SPY_LOGS", {}) -- only outgoing for remotespy.lua
		G_SET("MCP_SPY_BLACKLIST", {}) -- by instance Name or full path
		G_SET("MCP_SPY_BLOCKLIST", {}) -- by instance Name or full path
		G_SET("MCP_SPY_ACTIVE", false)
		G_SET("MCP_SPY_LOGCHECKCALLER", false)
		G_SET("MCP_SPY_BLOCK_ALL", false)
		G_SET("MCP_SPY_FILTER_INCLUDE", {})
		G_SET("MCP_SPY_FILTER_EXCLUDE", {})
		G_SET("MCP_SPY_SPOOF", {})
	end

	-- Hot-path caches. ProcessOutgoing runs on EVERY FireServer/InvokeServer, so it
	-- must not pay for G_GET lookups. These locals close over the same tables that
	-- live in genv, and the action branches below write through them -- so
	-- block/unblock/ignore/clear stay in sync without re-reading genv.
	local spyLogs = G_GET("MCP_SPY_LOGS")
	local spyBlocklist = G_GET("MCP_SPY_BLOCKLIST")
	local spyBlacklist = G_GET("MCP_SPY_BLACKLIST")
	local spySpoof = G_GET("MCP_SPY_SPOOF")
	local spyFilterInclude = G_GET("MCP_SPY_FILTER_INCLUDE")
	local spyFilterExclude = G_GET("MCP_SPY_FILTER_EXCLUDE")
	local spyLogCheckCaller = G_GET("MCP_SPY_LOGCHECKCALLER")
	local spyBlockAll = G_GET("MCP_SPY_BLOCK_ALL")

	-- Returns the value that was written, and also refreshes the local caches so the
	-- hot path never reads a stale reference after a table is replaced wholesale.
	local function spyReplaceLogs()
		spyLogs = {}
		G_SET("MCP_SPY_LOGS", spyLogs)
		return spyLogs
	end

	local function globMatch(pattern, text)
		if type(pattern) ~= "string" or pattern == "" then
			return false
		end
		if pattern == "*" then
			return true
		end
		-- Translate a glob (* and ?) into a Lua pattern.
		local escaped = pattern:gsub("([%^%$%(%)%%%.%[%]%+%-])", "%%%1")
		escaped = escaped:gsub("%*", ".*"):gsub("%?", ".")
		return text:find("^" .. escaped .. "$") ~= nil
	end

	local function matchesAny(patterns, name, path)
		for _, pat in ipairs(patterns) do
			if globMatch(pat, name) or globMatch(pat, path) then
				return true
			end
		end
		return false
	end

	local function GetDebugId(inst)
		if not G_GET("MCP_SPY_DEBUG_HANDLER") then
			local b = Instance.new("BindableFunction")
			b.OnInvoke = function(obj)
				local ok, id = pcall(game.GetDebugId, game, obj)
				if ok then
					return id
				end
				return "unknown"
			end
			G_SET("MCP_SPY_DEBUG_HANDLER", b)
		end
		return G_GET("MCP_SPY_DEBUG_HANDLER"):Invoke(inst)
	end

	local function IsCyclicTable(tbl)
		local checked = {}
		local function search(t)
			table.insert(checked, t)
			for i, v in next, t do
				if type(v) == "table" then
					local found = false
					for _, c in ipairs(checked) do
						if c == v then
							found = true
							break
						end
					end
					if found then
						return true
					end
					if search(v) then
						return true
					end
				end
			end
			return false
		end
		return search(tbl)
	end

	if action == "install" or action == "ensure-remote-spy" then
		if G_GET("MCP_SPY_ACTIVE") then
			return { success = true, status = "already_loaded" }
		end

		local synTbl = rawget(G, "syn") or rawget(_G, "syn")
		local oth = synTbl and synTbl.oth
		local hook = oth and oth.hook
		local unhook = oth and oth.unhook

		local function GetHookMethod()
			if hookmetamethod then
				return hookmetamethod
			end
			if getrawmetatable and hookfunction then
				return function(obj, meta, fn)
					return hookfunction(getrawmetatable(obj)[meta], fn)
				end
			end
			return nil
		end
		local hook_meta = GetHookMethod()

		if not hook_meta then
			return { success = false, error = "hookmetamethod / hookfunction not supported" }
		end

		local function ProcessOutgoing(method, inst, callArgs)
			if not spyLogCheckCaller and checkcaller and checkcaller() then
				return false, nil
			end

			local rName = "Unknown"
			pcall(function()
				rName = inst.Name
			end)

			local rPath = nil
			local function getPath()
				if not rPath then
					pcall(function()
						rPath = getFullPath(inst)
					end)
					rPath = rPath or rName
				end
				return rPath
			end

			-- Fast check: by Name first
			local blockcheck = spyBlockAll or (spyBlocklist[rName] == true)
			if not blockcheck and next(spyBlocklist) ~= nil then
				blockcheck = (spyBlocklist[getPath()] == true)
			end

			local ignorecheck = (spyBlacklist[rName] == true)
			if not ignorecheck and next(spyBlacklist) ~= nil then
				ignorecheck = (spyBlacklist[getPath()] == true)
			end

			-- Include/exclude glob filters (set-remote-filter)
			if not ignorecheck and (#spyFilterExclude > 0 or #spyFilterInclude > 0) then
				local p = getPath()
				if matchesAny(spyFilterExclude, rName, p) then
					ignorecheck = true
				elseif #spyFilterInclude > 0 and not matchesAny(spyFilterInclude, rName, p) then
					ignorecheck = true
				end
			end

			-- Argument spoofing (spoof-remote-args)
			local isSpoofed = false
			local spoofRules = spySpoof[rName] or (next(spySpoof) ~= nil and spySpoof[getPath()])
			if spoofRules and type(callArgs) == "table" then
				for _, rule in ipairs(spoofRules) do
					local i = tonumber(rule.index)
					if i and i >= 1 and i <= #callArgs then
						if rule.mode == "replace" then
							callArgs[i] = rule.value
							isSpoofed = true
						elseif rule.mode == "delete" then
							table.remove(callArgs, i)
							isSpoofed = true
						end
					end
				end
			end

			-- Asynchronous logging via task.defer with shallow-copied args to prevent game lag
			if not ignorecheck and not blockcheck then
				if #spyLogs < maxLog then
					local loggedArgs = {}
					if type(callArgs) == "table" then
						for k, v in pairs(callArgs) do
							loggedArgs[k] = v
						end
					end
					task.defer(function()
						pcall(function()
							local p = getPath()
							local s, l = "unknown", 0
							pcall(function()
								local s1, l1 = debug.info(4, "sl")
								if s1 then s, l = tostring(s1), tonumber(l1) or 0 end
							end)
							local logEntry = {
								remote = rName,
								remotePath = p,
								method = method,
								direction = "outgoing",
								args = serialize(loggedArgs),
								timestamp = tick(),
								blocked = false,
								source = s,
								line = l,
							}
							table.insert(spyLogs, 1, logEntry)
							if #spyLogs > maxLog then
								table.remove(spyLogs)
							end
						end)
					end)
				end
			end

			return (blockcheck and true or false), (isSpoofed and callArgs or nil)
		end

		-- Direct method hooks (fallback if __namecall is not hookable)
		local origFireServer, origInvokeServer, origUnreliableFireServer

		local function newFireServer(self, ...)
			if typeof(self) == "Instance" and self.ClassName == "RemoteEvent" then
				local callArgs = { ... }
				local blocked, spoofedArgs = ProcessOutgoing("FireServer", self, callArgs)
				if blocked then return end
				if spoofedArgs then
					return origFireServer(self, unpack(spoofedArgs))
				end
			end
			return origFireServer(self, ...)
		end

		local function newUnreliableFireServer(self, ...)
			if typeof(self) == "Instance" and self.ClassName == "UnreliableRemoteEvent" then
				local callArgs = { ... }
				local blocked, spoofedArgs = ProcessOutgoing("FireServer", self, callArgs)
				if blocked then return end
				if spoofedArgs then
					return origUnreliableFireServer(self, unpack(spoofedArgs))
				end
			end
			return origUnreliableFireServer(self, ...)
		end

		local function newInvokeServer(self, ...)
			if typeof(self) == "Instance" and self.ClassName == "RemoteFunction" then
				local callArgs = { ... }
				local blocked, spoofedArgs = ProcessOutgoing("InvokeServer", self, callArgs)
				if blocked then return nil end
				if spoofedArgs then
					return origInvokeServer(self, unpack(spoofedArgs))
				end
			end
			return origInvokeServer(self, ...)
		end

		-- Namecall hook
		local origNamecall
		local function newNamecall(self, ...)
			local method = getnamecallmethod()
			if
				method == "FireServer"
				or method == "fireServer"
				or method == "InvokeServer"
				or method == "invokeServer"
			then
				if
					typeof(self) == "Instance"
					and (self:IsA("RemoteEvent") or self:IsA("RemoteFunction") or self:IsA("UnreliableRemoteEvent"))
				then
					local callArgs = { ... }
					local blocked, spoofedArgs = ProcessOutgoing(method, self, callArgs)
					if blocked then
						if self:IsA("RemoteFunction") then
							return nil
						end
						return
					end

					-- ALWAYS restore namecall method before forwarding to origNamecall
					if setnamecallmethod then
						setnamecallmethod(method)
					end

					if spoofedArgs then
						return origNamecall(self, unpack(spoofedArgs))
					end
					return origNamecall(self, ...)
				end
			end

			if setnamecallmethod then
				setnamecallmethod(method)
			end
			return origNamecall(self, ...)
		end

		local hookedViaNamecall = false
		if oth and hook then
			local gmt = getrawmetatable(game)
			if gmt and gmt.__namecall then
				origNamecall = hook(gmt.__namecall, newcclosure(newNamecall))
				hookedViaNamecall = true
			end
		elseif hookmetamethod then
			local ok, res = pcall(hookmetamethod, game, "__namecall", newcclosure(newNamecall))
			if ok and res then
				origNamecall = res
				hookedViaNamecall = true
			end
		elseif getrawmetatable and hookfunction then
			local gmt = getrawmetatable(game)
			if gmt and gmt.__namecall then
				origNamecall = hookfunction(gmt.__namecall, newcclosure(newNamecall))
				hookedViaNamecall = true
			end
		end

		-- If namecall was NOT hooked, fallback to hooking individual methods
		if not hookedViaNamecall and type(hookfunction) == "function" then
			pcall(function()
				origFireServer = hookfunction(Instance.new("RemoteEvent").FireServer, newcclosure(newFireServer))
			end)
			pcall(function()
				origInvokeServer = hookfunction(Instance.new("RemoteFunction").InvokeServer, newcclosure(newInvokeServer))
			end)
			pcall(function()
				origUnreliableFireServer = hookfunction(Instance.new("UnreliableRemoteEvent").FireServer, newcclosure(newUnreliableFireServer))
			end)
		end

		G_SET("MCP_SPY_HOOKS", {
			Namecall = origNamecall,
			FireServer = origFireServer,
			InvokeServer = origInvokeServer,
			UnreliableFireServer = origUnreliableFireServer,
			HookedViaNamecall = hookedViaNamecall,
		})

		G_SET("MCP_SPY_ACTIVE", true)

		return { success = true, status = "loaded", message = "RemoteSpy loaded successfully." }
	end

	if action == "get_log" or action == "list" then
		if not G_GET("MCP_SPY_ACTIVE") then
			return { success = false, error = "Spy not loaded" }
		end
		local max = args.max_results or 500
		local results = {}
		local count = 0
		for _, entry in ipairs(spyLogs) do
			if filter == "" or entry.remote:lower():find(filter:lower(), 1, true) then
				table.insert(results, entry)
				count = count + 1
				if count >= max then
					break
				end
			end
		end
		return { success = true, count = #results, results = results }
	end

	if action == "clear" then
		spyReplaceLogs()
		return { success = true }
	end

	if action == "block" then
		local p = args.remoteName or args.remote_paths or args.remote_path
		if not p then return { success = false, error = "remote_paths or remote_path required" } end
		if type(p) == "table" then
			for _, path in ipairs(p) do
				if path then spyBlocklist[path] = true end
			end
			return { success = true, blocked = p }
		end
		spyBlocklist[p] = true
		return { success = true, blocked = p }
	end

	if action == "unblock" then
		local p = args.remoteName or args.remote_paths or args.remote_path
		if not p then return { success = false, error = "remote_paths or remote_path required" } end
		if type(p) == "table" then
			for _, path in ipairs(p) do
				if path then spyBlocklist[path] = nil end
			end
			return { success = true, unblocked = p }
		end
		spyBlocklist[p] = nil
		return { success = true, unblocked = p }
	end

	if action == "block_all" then
		spyBlockAll = true
		G_SET("MCP_SPY_BLOCK_ALL", true)
		return { success = true, blockAll = true }
	end

	if action == "unblock_all" then
		spyBlockAll = false
		G_SET("MCP_SPY_BLOCK_ALL", false)
		-- A killswitch release should not leave per-remote blocks behind.
		for k in pairs(spyBlocklist) do
			spyBlocklist[k] = nil
		end
		return { success = true, blockAll = false }
	end

	if action == "ignore" then
		local p = args.remoteName or args.remote_paths or args.remote_path
		if not p then return { success = false, error = "remote_paths or remote_path required" } end
		if type(p) == "table" then
			for _, path in ipairs(p) do
				if path then spyBlacklist[path] = true end
			end
			return { success = true, ignored = p }
		end
		spyBlacklist[p] = true
		return { success = true, ignored = p }
	end

	if action == "unignore" then
		local p = args.remoteName or args.remote_paths or args.remote_path
		if not p then return { success = false, error = "remote_paths or remote_path required" } end
		if type(p) == "table" then
			for _, path in ipairs(p) do
				if path then spyBlacklist[path] = nil end
			end
			return { success = true, unignored = p }
		end
		spyBlacklist[p] = nil
		return { success = true, unignored = p }
	end

	if action == "set_filter" then
		local inc = args.include_patterns or {}
		local exc = args.exclude_patterns or {}
		for k in pairs(spyFilterInclude) do
			spyFilterInclude[k] = nil
		end
		for k in pairs(spyFilterExclude) do
			spyFilterExclude[k] = nil
		end
		if type(inc) == "table" then
			for _, pat in ipairs(inc) do
				table.insert(spyFilterInclude, pat)
			end
		end
		if type(exc) == "table" then
			for _, pat in ipairs(exc) do
				table.insert(spyFilterExclude, pat)
			end
		end
		return { success = true, include = inc, exclude = exc }
	end

	if action == "spoof" then
		local targets = args.remote_paths
		if type(targets) ~= "table" then
			targets = { args.spoof_remote or args.remoteName }
		end
		local rules = {}
		local transforms = args.transformations or {}
		if type(transforms) == "table" then
			for _, t in ipairs(transforms) do
				local idx = tonumber(t.argument_index)
				if idx and idx >= 1 and t.mode and t.mode ~= "inject" and t.mode ~= "mutate" then
					table.insert(rules, { index = idx, mode = t.mode, value = t.fixed_value })
				end
			end
		end
		-- Keep rules ordered by argument index so deletes do not shift later targets.
		table.sort(rules, function(a, b)
			return a.index < b.index
		end)
		for _, target in ipairs(targets) do
			if target then
				spySpoof[target] = rules
			end
		end
		return { success = true, spoofed = targets, rules = #rules }
	end

	if action == "logcheckcaller" then
		spyLogCheckCaller = args.state == nil and true or args.state
		G_SET("MCP_SPY_LOGCHECKCALLER", spyLogCheckCaller)
		return { success = true, state = spyLogCheckCaller }
	end

	if action == "uninstall" or action == "remove" then
		if not G_GET("MCP_SPY_ACTIVE") then
			return { success = true }
		end

		-- `syn` is a global that may not exist, and reading it off G would trip the
		-- analyzer's sealed-table check -- go through rawget on both tables.
		local synTbl = rawget(G, "syn") or rawget(_G, "syn")
		local oth = synTbl and synTbl.oth
		local unhook = oth and oth.unhook
		local hooks = G_GET("MCP_SPY_HOOKS") or {}

		local gmt = getrawmetatable(game)
		if unhook then
			if gmt and gmt.__namecall and hooks.Namecall then
				pcall(unhook, gmt.__namecall, hooks.Namecall)
			end
			if hooks.FireServer then pcall(unhook, Instance.new("RemoteEvent").FireServer, hooks.FireServer) end
			if hooks.InvokeServer then pcall(unhook, Instance.new("RemoteFunction").InvokeServer, hooks.InvokeServer) end
			if hooks.UnreliableFireServer then pcall(unhook, Instance.new("UnreliableRemoteEvent").FireServer, hooks.UnreliableFireServer) end
		else
			if hookmetamethod and hooks.Namecall then
				pcall(hookmetamethod, game, "__namecall", hooks.Namecall)
			elseif gmt and gmt.__namecall and hooks.Namecall then
				pcall(hookfunction, gmt.__namecall, hooks.Namecall)
			end
			if hooks.FireServer then pcall(hookfunction, Instance.new("RemoteEvent").FireServer, hooks.FireServer) end
			if hooks.InvokeServer then pcall(hookfunction, Instance.new("RemoteFunction").InvokeServer, hooks.InvokeServer) end
			if hooks.UnreliableFireServer then pcall(hookfunction, Instance.new("UnreliableRemoteEvent").FireServer, hooks.UnreliableFireServer) end
		end

		G_SET("MCP_SPY_ACTIVE", false)
		spyReplaceLogs()
		G_SET("MCP_SPY_HOOKS", {})
		spyBlockAll = false
		G_SET("MCP_SPY_BLOCK_ALL", false)
		spySpoof = {}
		G_SET("MCP_SPY_SPOOF", {})
		return { success = true, action = "RemoteSpy unloaded successfully" }
	end

	return { success = false, error = "Unknown action" }
end

local function handleInstanceComparer(args)
	local a = args.path_a or args.instance_a or ""
	local b = args.path_b or args.instance_b or ""
	if a == "" or b == "" then
		return { success = false, error = "path_a and path_b required" }
	end
	local instA = resolvePath(a)
	local instB = resolvePath(b)
	if not instA then
		return { success = false, error = "Cannot resolve: " .. a }
	end
	if not instB then
		return { success = false, error = "Cannot resolve: " .. b }
	end
	local same = false
	pcall(function()
		same = compareinstances(instA, instB)
	end)
	if same == nil then
		same = (instA == instB)
	end
	return {
		success = true,
		instanceA = { Name = instA.Name, Path = getFullPath(instA) },
		instanceB = { Name = instB.Name, Path = getFullPath(instB) },
		sameReference = same,
		sameClass = instA.ClassName == instB.ClassName,
	}
end

local function handleSiblingEnum(args)
	local path = args.instance_path or "game"
	local inst, err = resolvePath(path)
	if not inst then
		return { success = false, error = err }
	end
	local parent = inst.Parent
	if not parent then
		return { success = true, siblings = {}, count = 0, message = "Root object, no parent" }
	end
	local results = {}
	for _, c in ipairs(parent:GetChildren()) do
		table.insert(results, { Name = c.Name, ClassName = c.ClassName, Path = getFullPath(c), isSelf = c == inst })
	end
	return { success = true, count = #results, siblings = results }
end

local function handlePropertySeeker(args)
	local propName = args.property_name or ""
	if propName == "" then
		return { success = false, error = "property_name required" }
	end
	local propValue = args.property_value
	local scope = args.scope or "game"
	local maxResults = args.max_results or 100
	local root, err = resolvePath(scope)
	if not root then
		return { success = false, error = err }
	end
	local results = {}
	local count = 0
	local function walk(inst)
		if count >= maxResults then
			return
		end
		local ok, val = pcall(function()
			return inst[propName]
		end)
		local matched = false
		if ok then
			if propValue == nil then
				matched = true
			elseif val == propValue or tostring(val) == tostring(propValue) then
				matched = true
			elseif typeof(val) == "EnumItem" and val.Name == tostring(propValue) then
				matched = true
			end
		end
		if matched then
			table.insert(
				results,
				{ Name = inst.Name, ClassName = inst.ClassName, Path = getFullPath(inst), value = tostring(val) }
			)
			count = count + 1
		end
		for _, c in ipairs(inst:GetChildren()) do
			walk(c)
		end
	end
	walk(root)
	return { success = true, count = #results, instances = results }
end

local function handleDataModelExplore(args)
	local root, err = resolvePath(args.start_path or "game")
	if not root then
		return { success = false, error = err }
	end
	local maxDepth = args.max_depth or 3
	local maxResults = args.max_results or 100
	local results = {}
	local function walk(inst, depth)
		if #results >= maxResults then
			return
		end
		if depth <= maxDepth then
			if depth > 0 then
				table.insert(results, { Name = inst.Name, ClassName = inst.ClassName, Path = getFullPath(inst) })
			end
			if depth < maxDepth then
				for _, c in ipairs(inst:GetChildren()) do
					walk(c, depth + 1)
				end
			end
		end
	end
	walk(root, 0)
	return { success = true, count = #results, instances = results }
end

local function handleHumanoidState(args)
	local path = args.humanoid_path or args.character_path or ""
	local hum
	if path ~= "" then
		local inst, err = resolvePath(path)
		if not inst then
			return { success = false, error = err }
		end
		hum = inst:IsA("Humanoid") and inst or inst:FindFirstChildOfClass("Humanoid")
	elseif LocalPlayer and LocalPlayer.Character then
		hum = LocalPlayer.Character:FindFirstChildOfClass("Humanoid")
	end
	if not hum then
		return { success = false, error = "No Humanoid found" }
	end
	return {
		success = true,
		health = hum.Health,
		maxHealth = hum.MaxHealth,
		walkSpeed = hum.WalkSpeed,
		jumpPower = hum.JumpPower,
		autoRotate = hum.AutoRotate,
		useJumpPower = hum.UseJumpPower,
		sit = hum.Sit,
		floorMaterial = tostring(hum.FloorMaterial),
	}
end

local function handleInteractAllPrompts(args)
	local maxPrompts = args.max_prompts or 50
	local range = tonumber(args.range)
	local hrpPos = nil
	if range and LocalPlayer and LocalPlayer.Character then
		local hrp = LocalPlayer.Character:FindFirstChild("HumanoidRootPart")
		if hrp then hrpPos = hrp.Position end
	end
	local scope, err = resolvePath(args.scope or 'game:GetService("Workspace")')
	if not scope then
		return { success = false, error = err }
	end
	local count = 0
	local function inRange(inst)
		if not range or not hrpPos then return true end
		local ok, cf = pcall(function() return inst.Parent:GetPivot() end)
		if ok and cf then
			return (cf.Position - hrpPos).Magnitude <= range
		end
		return true
	end
	local function walk(inst)
		if count >= maxPrompts then
			return
		end
		if inst:IsA("ProximityPrompt") and type(fireproximityprompt) == "function" and inRange(inst) then
			pcall(fireproximityprompt, inst)
			count = count + 1
		elseif inst:IsA("ClickDetector") and type(fireclickdetector) == "function" and inRange(inst) then
			pcall(fireclickdetector, inst)
			count = count + 1
		end
		for _, c in ipairs(inst:GetChildren()) do
			walk(c)
		end
	end
	walk(scope)
	return { success = true, count = count }
end

local function handleGuiButtonClick(args)
	local path = args.button_path or args.target_path or args.path or ""
	if path ~= "" then
		local inst, err = resolvePath(path)
		if not inst then
			return { success = false, error = err }
		end
		local activated = false
		if type(firesignal) == "function" then
			if inst:IsA("GuiButton") and inst.Activated then
				local okA = pcall(firesignal, inst.Activated)
				if okA then activated = true end
			end
			if not activated and inst.MouseButton1Click then
				local okM = pcall(firesignal, inst.MouseButton1Click)
				if okM then activated = true end
			end
		end
		return { success = true, buttonPath = path, activated = activated }
	end
	local root = gethui()
	local function findBtn(inst)
		if inst:IsA("TextButton") or inst:IsA("ImageButton") then
			if type(firesignal) == "function" then
				pcall(firesignal, inst.Activated)
			end
			return { Name = inst.Name, Path = getFullPath(inst) }
		end
		for _, c in ipairs(inst:GetChildren()) do
			local r = findBtn(c)
			if r then
				return r
			end
		end
		return nil
	end
	local btn = findBtn(root)
	if not btn then
		return { success = false, error = "No clickable button found" }
	end
	return { success = true, button = btn, activated = true }
end

local function handleMouseMove(args)
	local x = args.x or 0
	local y = args.y or 0
	if VirtualInputManager then
		pcall(function()
			VirtualInputManager:SendMouseMoveEvent(x, y, game)
		end)
		return { success = true, x = x, y = y }
	end
	return { success = false, error = "VirtualInputManager not available" }
end

local function handleMouseButton(args)
	local action = tostring(args.action or "click"):lower()
	local btnRaw = tostring(args.button or "LeftButton"):lower()
	local btnCode = 0
	if btnRaw:find("right") or btnRaw == "2" then
		btnCode = 1
	elseif btnRaw:find("middle") or btnRaw == "3" then
		btnCode = 2
	end
	local x = tonumber(args.x) or 0
	local y = tonumber(args.y) or 0
	if not VirtualInputManager then
		return { success = false, error = "VirtualInputManager not available" }
	end
	if args.x ~= nil and args.y ~= nil then
		pcall(function() VirtualInputManager:SendMouseMoveEvent(x, y, game) end)
	end
	if action == "click" then
		pcall(function()
			VirtualInputManager:SendMouseButtonEvent(x, y, btnCode, true, game, 0)
			task.wait(0.03)
			VirtualInputManager:SendMouseButtonEvent(x, y, btnCode, false, game, 0)
		end)
		return { success = true, action = "click", button = btnCode, x = x, y = y }
	end
	if action == "hold" or action == "down" then
		pcall(function()
			VirtualInputManager:SendMouseButtonEvent(x, y, btnCode, true, game, 0)
		end)
		return { success = true, holding = true, button = btnCode }
	end
	if action == "release" or action == "up" then
		pcall(function()
			VirtualInputManager:SendMouseButtonEvent(x, y, btnCode, false, game, 0)
		end)
		return { success = true, holding = false, button = btnCode }
	end
	return { success = false, error = "Unknown action: " .. action }
end

local function handleScrollWheel(args)
	local scrollX = tonumber(args.scroll_x) or 0
	local scrollY = tonumber(args.scroll_y) or tonumber(args.delta) or 0
	if VirtualInputManager then
		pcall(function()
			VirtualInputManager:SendScrollWheelEvent(0, 0, scrollX, scrollY, game)
		end)
		return { success = true, delta = scrollY }
	end
	return { success = false, error = "VirtualInputManager not available" }
end

local function handleKeyHold(args)
	local key = args.key_code or args.key or ""
	if key == "" then
		return { success = false, error = "key_code required" }
	end
	local vk = Enum.KeyCode[key]
	if not vk then
		return { success = false, error = "Unknown key: " .. tostring(key) }
	end
	if not VirtualInputManager then
		return { success = false, error = "VirtualInputManager not available" }
	end
	local durMs = tonumber(args.duration_ms)
	if durMs and durMs > 0 then
		pcall(function()
			VirtualInputManager:SendKeyEvent(true, vk, false, game)
			task.wait(math.min(durMs / 1000, 30))
			VirtualInputManager:SendKeyEvent(false, vk, false, game)
		end)
		return { success = true, action = "held", key = key, duration_ms = durMs }
	end
	local action = args.action or "press"
	if action == "press" then
		pcall(function()
			VirtualInputManager:SendKeyEvent(true, vk, false, game)
			task.wait(0.03)
			VirtualInputManager:SendKeyEvent(false, vk, false, game)
		end)
	elseif action == "hold" then
		pcall(function()
			VirtualInputManager:SendKeyEvent(true, vk, false, game)
		end)
	elseif action == "release" then
		pcall(function()
			VirtualInputManager:SendKeyEvent(false, vk, false, game)
		end)
	end
	return { success = true, action = action, key = key }
end

local function handleTextType(args)
	local text = args.text or ""
	if text == "" then
		return { success = false, error = "text required" }
	end
	if not VirtualInputManager then
		return { success = false, error = "VirtualInputManager not available" }
	end
	local digitMap = {
		["0"] = "Zero", ["1"] = "One", ["2"] = "Two", ["3"] = "Three", ["4"] = "Four",
		["5"] = "Five", ["6"] = "Six", ["7"] = "Seven", ["8"] = "Eight", ["9"] = "Nine",
		[" "] = "Space", ["."] = "Period", [","] = "Comma", ["-"] = "Minus", ["="] = "Equals",
		["/"] = "Slash", [";"] = "Semicolon", ["'"] = "Quote", ["\n"] = "Return",
	}
	for i = 1, #text do
		local char = text:sub(i, i)
		local keyName = digitMap[char] or char:upper()
		local vk = Enum.KeyCode[keyName]
		if vk then
			local needShift = char:match("%u") ~= nil
			pcall(function()
				if needShift then VirtualInputManager:SendKeyEvent(true, Enum.KeyCode.LeftShift, false, game) end
				VirtualInputManager:SendKeyEvent(true, vk, false, game)
				task.wait(0.02)
				VirtualInputManager:SendKeyEvent(false, vk, false, game)
				if needShift then VirtualInputManager:SendKeyEvent(false, Enum.KeyCode.LeftShift, false, game) end
			end)
		end
		task.wait(0.01)
	end
	if args.press_enter_after then
		pcall(function()
			VirtualInputManager:SendKeyEvent(true, Enum.KeyCode.Return, false, game)
			task.wait(0.02)
			VirtualInputManager:SendKeyEvent(false, Enum.KeyCode.Return, false, game)
		end)
	end
	return { success = true, typed = #text, enter = args.press_enter_after == true }
end

local function handleCameraControl(args)
	local action = args.action or "get"
	local workspaceCam = workspace.CurrentCamera
	if not workspaceCam then
		return { success = false, error = "No camera" }
	end
	if action == "get" then
		return {
			success = true,
			cframe = serialize(workspaceCam.CFrame),
			focus = serialize(workspaceCam.Focus),
			fieldOfView = workspaceCam.FieldOfView,
			cameraType = tostring(workspaceCam.CameraType),
		}
	end
	if action == "set_cframe" then
		local c = args.cframe or {}
		local cf = c.x and CFrame.new(c.x, c.y or 0, c.z or 0, c.qx or 0, c.qy or 0, c.qz or 0, c.qw or 1) or nil
		if cf then
			workspaceCam.CFrame = cf
		end
		return { success = true }
	end
	if action == "set_fov" then
		local fov = tonumber(args.target_fov) or 70
		workspaceCam.FieldOfView = math.clamp(fov, 1, 120)
		return { success = true, fieldOfView = workspaceCam.FieldOfView }
	end
	if action == "first_person" then
		if LocalPlayer then
			LocalPlayer.CameraMode = Enum.CameraMode.LockFirstPerson
		end
		return { success = true, mode = "first_person" }
	end
	if action == "third_person" or action == "unlock" then
		if LocalPlayer then
			LocalPlayer.CameraMode = Enum.CameraMode.Classic
		end
		workspaceCam.CameraType = Enum.CameraType.Custom
		return { success = true, mode = action }
	end
	if action == "lock" then
		workspaceCam.CameraType = Enum.CameraType.Scriptable
		return { success = true, mode = "lock" }
	end
	return { success = false, error = "Unknown action: " .. tostring(action) }
end

local function handleScreenText(args)
	local maxText = args.max_results or 50
	local onlyVisible = args.only_visible == true
	local patternFilter = args.pattern_filter or ""
	local results = {}
	local function scan(inst)
		if #results >= maxText then
			return
		end
		if inst:IsA("TextLabel") or inst:IsA("TextButton") or inst:IsA("TextBox") then
			local txt = inst.Text or ""
			local visOk = (not onlyVisible) or inst.Visible
			local patOk = patternFilter == "" or pcall(string.find, txt, patternFilter) and txt:find(patternFilter) ~= nil
			if visOk and patOk then
				table.insert(results, {
					Name = inst.Name,
					Path = getFullPath(inst),
					text = txt,
					textColor = tostring(inst.TextColor3),
					visible = inst.Visible,
					position = tostring(inst.Position),
				})
			end
		end
		for _, c in ipairs(inst:GetChildren()) do
			scan(c)
		end
	end
	scan(gethui())
	if workspace then
		scan(workspace)
	end
	return { success = true, count = #results, texts = results }
end

local function handleNotificationHide(args)
	local action = (args and args.action) or "destroy"
	local found = {}
	local roots = { gethui(), CoreGui }
	if LocalPlayer and LocalPlayer:FindFirstChild("PlayerGui") then
		table.insert(roots, LocalPlayer.PlayerGui)
	end
	for _, root in ipairs(roots) do
		pcall(function()
			for _, c in ipairs(root:GetDescendants()) do
				if c:IsA("Notification") or c.Name:find("Notification") or c.Name:find("Toast") then
					table.insert(found, { Name = c.Name, Path = getFullPath(c) })
					if action == "destroy" then
						pcall(function() c:Destroy() end)
					elseif action == "hide" and c:IsA("GuiObject") then
						c.Visible = false
					elseif action == "show" and c:IsA("GuiObject") then
						c.Visible = true
					end
				end
			end
		end)
	end
	return { success = true, action = action, count = #found, items = found }
end

local function handleESP(args)
	local action = args.action or "create"
	local espFolder = gethui():FindFirstChild("MCP_ESP_Labels")
	if not espFolder then
		espFolder = Instance.new("Folder")
		espFolder.Name = "MCP_ESP_Labels"
		espFolder.Parent = gethui()
	end
	if action == "remove_all" then
		espFolder:ClearAllChildren()
		return { success = true, action = "remove_all" }
	end
	local id = tostring(args.target_identifier or "")
	if id == "" then
		return { success = false, error = "target_identifier required" }
	end
	if action == "remove" then
		local existing = espFolder:FindFirstChild("ESP_" .. id)
		if existing then existing:Destroy() end
		return { success = true, action = "remove", target = id }
	end
	local adornee = resolvePath(id)
	if not adornee then
		local p = Players:FindFirstChild(id)
		if p and p.Character then
			adornee = p.Character:FindFirstChild("Head") or p.Character:FindFirstChild("HumanoidRootPart") or p.Character
		end
	end
	if not adornee then
		return { success = false, error = "ESP target not found: " .. id }
	end
	local labelText = args.label_text or adornee.Name
	local bb = espFolder:FindFirstChild("ESP_" .. id)
	if not bb then
		bb = Instance.new("BillboardGui")
		bb.Name = "ESP_" .. id
		bb.AlwaysOnTop = true
		bb.Size = UDim2.new(0, 140, 0, 32)
		bb.StudsOffset = Vector3.new(0, 3, 0)
		local lbl = Instance.new("TextLabel")
		lbl.Name = "Label"
		lbl.Size = UDim2.new(1, 0, 1, 0)
		lbl.BackgroundTransparency = 1
		lbl.TextColor3 = Color3.fromRGB(0, 240, 255)
		lbl.TextStrokeTransparency = 0.3
		lbl.TextScaled = true
		lbl.Parent = bb
		bb.Parent = espFolder
	end
	bb.Adornee = adornee
	local lbl = bb:FindFirstChild("Label")
	if lbl then lbl.Text = labelText end
	return { success = true, action = action, target = getFullPath(adornee), label = labelText }
end

local function handleChatSystem(args)
	local action = args.action or "say"
	local msg = args.message_text or args.message or args.text or ""
	if action == "disable_chat" or action == "enable_chat" then
		local ok = pcall(function()
			game:GetService("StarterGui"):SetCoreGuiEnabled(Enum.CoreGuiType.Chat, action == "enable_chat")
		end)
		return { success = ok, action = action }
	end
	if action == "set_bubble_chat" then
		local ok = pcall(function()
			local tcs = game:GetService("TextChatService")
			if tcs and tcs:FindFirstChild("BubbleChatConfiguration") then
				tcs.BubbleChatConfiguration.Enabled = args.enabled ~= false
			end
		end)
		return { success = ok, action = action }
	end
	if action == "send_system_message" then
		if msg == "" then return { success = false, error = "message_text required" } end
		local ok = pcall(function()
			local tcs = game:GetService("TextChatService")
			local channels = tcs and tcs:FindFirstChild("TextChannels")
			local sysCh = channels and (channels:FindFirstChild("RBXSystem") or channels:FindFirstChild("RBXGeneral"))
			if sysCh and sysCh.DisplaySystemMessage then
				sysCh:DisplaySystemMessage(msg)
			else
				game:GetService("StarterGui"):SetCore("ChatMakeSystemMessage", { Text = msg })
			end
		end)
		return { success = ok, action = action, message = msg }
	end
	if msg == "" then
		return { success = false, error = "message_text required" }
	end
	local sent = false
	pcall(function()
		local tcs = game:GetService("TextChatService")
		if tcs and tcs.ChatVersion == Enum.ChatVersion.TextChatService then
			local channels = tcs:FindFirstChild("TextChannels")
			local ch = channels and (channels:FindFirstChild("RBXGeneral") or channels:GetChildren()[1])
			if ch and ch.SendAsync then
				ch:SendAsync(msg)
				sent = true
			end
		end
	end)
	if not sent then
		pcall(function()
			local rs = game:GetService("ReplicatedStorage")
			local legacy = rs:FindFirstChild("DefaultChatSystemChatEvents")
			local sayReq = legacy and legacy:FindFirstChild("SayMessageRequest")
			if sayReq then
				sayReq:FireServer(msg, "All")
				sent = true
			elseif LocalPlayer then
				LocalPlayer:Chat(msg)
				sent = true
			end
		end)
	end
	if sent then
		return { success = true, action = action, message = msg }
	end
	return { success = false, error = "Cannot send chat message" }
end

local function handleUiChangeWatcher(args)
	local timeout = args.watch_time or args.duration or 5
	local maxChanges = args.max_events or args.max_changes or 100
	local filterClass = args.filter_class or ""
	local filterName = (args.filter_name or ""):lower()
	local changeTypes = args.change_types or {}
	local propFilters = args.property_filters or {}
	local command = args.command or "start"
	if command ~= "start" then
		return { success = true, message = "Only 'start' command supported", changes = {} }
	end
	local root = gethui()
	local changes = {}
	local watching = true
	local conns = {}
	local function matchFilter(inst)
		if filterClass ~= "" and inst.ClassName ~= filterClass then
			return false
		end
		if filterName ~= "" and not inst.Name:lower():find(filterName, 1, true) then
			return false
		end
		return true
	end
	local function shouldTrack(ct)
		if #changeTypes == 0 then
			return true
		end
		for _, t in ipairs(changeTypes) do
			if t == ct then
				return true
			end
		end
		return false
	end
	if shouldTrack("child_added") then
		table.insert(
			conns,
			root.DescendantAdded:Connect(function(inst)
				if not watching or #changes >= maxChanges then
					return
				end
				if not matchFilter(inst) then
					return
				end
				table.insert(changes, {
					type = "child_added",
					name = inst.Name,
					className = inst.ClassName,
					path = getFullPath(inst),
					timestamp = tick(),
				})
			end)
		)
	end
	if shouldTrack("child_removed") then
		table.insert(
			conns,
			root.DescendantRemoving:Connect(function(inst)
				if not watching or #changes >= maxChanges then
					return
				end
				if not matchFilter(inst) then
					return
				end
				table.insert(changes, {
					type = "child_removed",
					name = inst.Name,
					className = inst.ClassName,
					path = getFullPath(inst),
					timestamp = tick(),
				})
			end)
		)
	end
	if
		shouldTrack("property_changed")
		or shouldTrack("visibility_changed")
		or shouldTrack("position_changed")
		or shouldTrack("size_changed")
	then
		local props = {}
		if shouldTrack("visibility_changed") then
			table.insert(props, "Visible")
		end
		if shouldTrack("position_changed") then
			table.insert(props, "Position")
		end
		if shouldTrack("size_changed") then
			table.insert(props, "Size")
		end
		if shouldTrack("property_changed") then
			for _, p in ipairs(propFilters) do
				table.insert(props, p)
			end
			if #props == 0 then
				props = {
					"Text",
					"Visible",
					"Position",
					"Size",
					"BackgroundColor3",
					"TextColor3",
					"Image",
					"Transparency",
					"Rotation",
					"ZIndex",
				}
			end
		end
		local propConns = {}
		local function scanProps(inst)
			if inst:IsA("GuiObject") then
				for _, pn in ipairs(props) do
					local ok, sig = pcall(function()
						return inst:GetPropertyChangedSignal(pn)
					end)
					if ok then
						table.insert(
							propConns,
							sig:Connect(function()
								if not watching or #changes >= maxChanges then
									return
								end
								if not matchFilter(inst) then
									return
								end
								local ok2, val = pcall(function()
									return inst[pn]
								end)
								table.insert(changes, {
									type = "property_changed",
									name = inst.Name,
									className = inst.ClassName,
									path = getFullPath(inst),
									property = pn,
									newValue = tostring(ok2 and val or "?"),
									timestamp = tick(),
								})
							end)
						)
					end
				end
			end
		end
		scanProps(root)
		local function scanNew(inst)
			if #changes >= maxChanges then
				return
			end
			pcall(function()
				scanProps(inst)
			end)
		end
		if not shouldTrack("child_added") then
			table.insert(conns, root.DescendantAdded:Connect(scanNew))
		end
		for _, c in ipairs(propConns) do
			table.insert(conns, c)
		end
	end
	local startTime = tick()
	while watching do
		if #changes >= maxChanges then
			break
		end
		if tick() - startTime >= timeout then
			break
		end
		task.wait(0.01)
	end
	watching = false
	for _, c in ipairs(conns) do
		pcall(function()
			c:Disconnect()
		end)
	end
	return {
		success = true,
		changes = changes,
		changeCount = #changes,
		watchedSeconds = tick() - startTime,
		reachedMax = (#changes >= maxChanges),
		timedOut = (#changes < maxChanges),
	}
end

local function handleDisableAntiCheat(args)
	local hookKick = args.hook_kick
	if hookKick == nil then
		hookKick = true
	end
	local disableScripts = args.disable_ac_scripts
	if disableScripts == nil then
		disableScripts = false
	end
	local blockTeleport = args.block_teleport
	if blockTeleport == nil then
		blockTeleport = true
	end
	local antiAFK = args.anti_afk
	if antiAFK == nil then
		antiAFK = false
	end
	local afkInterval = args.afk_interval
	if afkInterval == nil or afkInterval < 5 then
		afkInterval = 30
	end

	local results = {
		kicks_hooked = false,
		scripts_disabled = 0,
		scripts_restored = 0,
		teleport_blocked = false,
		anti_afk_active = false,
		detection_attempts = 0,
	}

	if hookKick and LocalPlayer and type(hookfunction) == "function" and type(newcclosure) == "function" then
		pcall(function()
			local originalKick = LocalPlayer.Kick
			hookfunction(
				LocalPlayer.Kick,
				newcclosure(function(self, ...)
					return nil
				end)
			)
			results.kicks_hooked = true
		end)
		pcall(function()
			if LocalPlayer.Character then
				local humanoid = LocalPlayer.Character:FindFirstChild("Humanoid")
				if humanoid then
					hookfunction(
						humanoid.Die,
						newcclosure(function(self, ...)
							return nil
						end)
					)
				end
			end
		end)
	end

	if hookKick and type(hookmetamethod) == "function" and type(newcclosure) == "function" then
		local oldNamecall
		pcall(function()
			oldNamecall = hookmetamethod(
				game,
				"__namecall",
				newcclosure(function(self, ...)
					local method = getnamecallmethod()
					if method == "Kick" or method == "kick" then
						return nil
					end
					if (method == "Destroy" or method == "destroy") and self ~= nil then
						if self == LocalPlayer or (LocalPlayer and self:IsDescendantOf(LocalPlayer)) then
							return nil
						end
					end
					if setnamecallmethod then
						setnamecallmethod(method)
					end
					return oldNamecall(self, ...)
				end)
			)
			results.kicks_hooked = true
		end)
	end

	if blockTeleport and type(hookfunction) == "function" and type(newcclosure) == "function" then
		pcall(function()
			local TeleportService = cloneref(game:GetService("TeleportService"))
			if TeleportService then
				local teleportMethods =
					{ "Teleport", "TeleportToPlaceInstance", "TeleportToPlaceEndpointAsync", "TeleportAsync" }
				for _, methodName in ipairs(teleportMethods) do
					local method = TeleportService[methodName]
					if type(method) == "function" then
						pcall(function()
							hookfunction(
								method,
								newcclosure(function(...)
									return nil
								end)
							)
						end)
					end
				end
				results.teleport_blocked = true
			end
		end)
		pcall(function()
			local Players = cloneref(game:GetService("Players"))
			if Players and type(Players.LocalPlayer.LoadCharacter) == "function" then
				hookfunction(
					Players.LocalPlayer.LoadCharacter,
					newcclosure(function(...)
						return nil
					end)
				)
			end
		end)
	end

	if not disableScripts and G_GET("MCP_DISABLED_SCRIPTS") and #G_GET("MCP_DISABLED_SCRIPTS") > 0 then
		for _, scriptRef in ipairs(G_GET("MCP_DISABLED_SCRIPTS")) do
			pcall(function()
				if type(setscriptable) == "function" then
					setscriptable(scriptRef, "Disabled", true)
				end
				scriptRef.Disabled = false
			end)
			results.scripts_restored = results.scripts_restored + 1
		end
		G_SET("MCP_DISABLED_SCRIPTS", {})
		results.scripts_disabled = 0
	end

	if disableScripts then
		if not G_GET("MCP_DISABLED_SCRIPTS") then
			G_SET("MCP_DISABLED_SCRIPTS", {})
		end

		local acPatterns = {
			"anticheat",
			
			"adonis",
			"anti-cheat",
			"cheat",
			"checker",
			"guardian",
			"watchdog",
			"sentinel",
			"monitor",
			"validator",
		}
		local function scan(inst, depth)
			depth = depth or 0
			if depth > 15 then
				return
			end

			if inst:IsA("LocalScript") or inst:IsA("ModuleScript") then
				local ln = inst.Name:lower()
				for _, pattern in ipairs(acPatterns) do
					if ln:find(pattern, 1, true) then
						pcall(function()
							if type(setscriptable) == "function" then
								setscriptable(inst, "Disabled", true)
							end
							inst.Enabled = false
							inst.Disabled = true
							table.insert(G_GET("MCP_DISABLED_SCRIPTS"), inst)
							results.detection_attempts = results.detection_attempts + 1
						end)
						results.scripts_disabled = results.scripts_disabled + 1
						break
					end
				end
			end
			for _, c in ipairs(inst:GetChildren()) do
				scan(c, depth + 1)
			end
		end

		if LocalPlayer then
			pcall(function()
				scan(LocalPlayer)
			end)
			if LocalPlayer.Character then
				scan(LocalPlayer.Character)
			end
			if LocalPlayer:FindFirstChild("PlayerScripts") then
				scan(LocalPlayer.PlayerScripts)
			end
			if LocalPlayer:FindFirstChild("PlayerGui") then
				scan(LocalPlayer.PlayerGui)
			end
		end
		pcall(function()
			scan(CoreGui)
		end)
		pcall(function()
			local ServerScriptService = cloneref(game:GetService("ServerScriptService"))
			if ServerScriptService then
				scan(ServerScriptService)
			end
		end)
		pcall(function()
			local ReplicatedStorage = cloneref(game:GetService("ReplicatedStorage"))
			if ReplicatedStorage then
				scan(ReplicatedStorage)
			end
		end)
		pcall(function()
			local StarterPlayer = cloneref(game:GetService("StarterPlayer"))
			if StarterPlayer then
				scan(StarterPlayer)
			end
		end)
	end

	if antiAFK then
		if G_GET("MCP_AFK_ACTIVE") then
			G_SET("MCP_AFK_INTERVAL", afkInterval)
		else
			G_SET("MCP_AFK_ACTIVE", true)
			G_SET("MCP_AFK_INTERVAL", afkInterval)
			task.spawn(function()
				while G_GET("MCP_AFK_ACTIVE") do
					local interval = G_GET("MCP_AFK_INTERVAL") or 30
					task.wait(interval)
					if not G_GET("MCP_AFK_ACTIVE") then
						break
					end
					pcall(function()
						if VirtualInputManager then
							VirtualInputManager:SendKeyEvent(true, Enum.KeyCode.W, false, game)
							task.wait(0.1)
							VirtualInputManager:SendKeyEvent(false, Enum.KeyCode.W, false, game)
						end
					end)
					pcall(function()
						if LocalPlayer and LocalPlayer.Character then
							local hrp = LocalPlayer.Character:FindFirstChild("HumanoidRootPart")
							if hrp then
								hrp.CFrame = hrp.CFrame * CFrame.Angles(0, math.rad(1.5), 0)
								task.wait(0.05)
								hrp.CFrame = hrp.CFrame * CFrame.Angles(0, math.rad(-1.5), 0)
							end
						end
					end)
				end
				G_SET("MCP_AFK_ACTIVE", false)
			end)
		end
		results.anti_afk_active = true
	else
		G_SET("MCP_AFK_ACTIVE", false)
		results.anti_afk_active = false
	end

	return { success = true, results = results }
end

local MCP_AUTOEXEC_CONN = nil

local function getAutoexecScript()
	return string.format('loadstring(game:HttpGet("http://%s:%d/mcp.lua"))()', HOST, PORT)
end

local function handleSetAutoexecute(args)
	local enable = args.enabled
	if enable == nil then
		enable = true
	end
	G_SET("MCP_AUTOEXECUTE", enable)

	local hasQot = type(queue_on_teleport) == "function"
	if enable then
		if hasQot then
			pcall(queue_on_teleport, getAutoexecScript())
		end
		if not MCP_AUTOEXEC_CONN and LocalPlayer then
			pcall(function()
				MCP_AUTOEXEC_CONN = LocalPlayer.OnTeleport:Connect(function(state)
					if G_GET("MCP_AUTOEXECUTE") and type(queue_on_teleport) == "function" then
						pcall(queue_on_teleport, getAutoexecScript())
					end
				end)
			end)
		end
		return {
			success = true,
			enabled = true,
			supported = hasQot,
			message = hasQot and "Autoexecute armed via queue_on_teleport across all teleports." or "Autoexecute enabled in genv, but queue_on_teleport is not available on this executor.",
		}
	else
		if MCP_AUTOEXEC_CONN then
			pcall(function()
				MCP_AUTOEXEC_CONN:Disconnect()
			end)
			MCP_AUTOEXEC_CONN = nil
		end
		return {
			success = true,
			enabled = false,
			message = "Autoexecute disabled.",
		}
	end
end

local HANDLERS = {
	["stop-server"] = function()
		task.spawn(function()
			task.wait(0.1)
			stopMcpHost()
		end)
		return { success = true, message = "Stop signal sent to MCP host" }
	end,
	["get-player"] = handlePlayerState,
	["get-players"] = handleDumpPlayers,
	["list-remotes"] = handleDumpRemotes,
	["get-gui-tree"] = handleGuiDump,
	["get-screen-text"] = handleScreenText,
	["get-script"] = handleScriptSource,
	["get-remote-handlers"] = handleRemoteConns,
	["set-player"] = handleStateBypass,
	["teleport"] = handleTeleport,
	["bypass-anticheat"] = handleDisableAntiCheat,
	["find-instances"] = function(a)
		a.action = "class_collect"
		return handleTreeExplore(a)
	end,
	["disable-anticheat"] = handleDisableAntiCheat,	["set-autoexecute"] = handleSetAutoexecute,
	["get-metadata"] = handleGetMetadata,
	["get_metadata"] = handleGetMetadata,
	["get_game_metadata"] = handleGetMetadata,
	["dump-workspace-players"] = handleDumpPlayers,
	["get-local-player"] = handlePlayerState,
	["dump-remote-events"] = handleDumpRemotes,
	["get-console-logs"] = handleConsoleLog,
	["get-network-ownership"] = handleNetworkOwnership,
	["execute-script"] = handleCodeExec,
	["execute-file"] = handleCodeExecFile,
	get_workspace_objects = handleWorkspaceObjects,
	["fire-remote"] = handleRemoteFire,
	invoke_remote_function = handleRemoteFire,
	["inspect-remote-connections"] = handleRemoteConns,
	["walk-tree"] = function(a)
		a.action = "walk"
		return handleTreeExplore(a)
	end,
	["get-services"] = function(a)
		a.action = "services"
		return handleTreeExplore(a)
	end,
	["get-children"] = function(a)
		a.action = "children"
		return handleTreeExplore(a)
	end,
	["resolve-path"] = function(a)
		a.action = "path_resolve"
		return handleTreeExplore(a)
	end,
	["get-instances-by-subclass"] = function(a)
		a.action = "subtree"
		return handleTreeExplore(a)
	end,
	["scan-proximity"] = function(a)
		a.action = "proximity"
		return handleTreeExplore(a)
	end,
	["fire-click-detector"] = function(a)
		a.action = "clickdetector"
		return handleTreeExplore(a)
	end,
	["fire-proximity-prompt"] = function(a)
		a.action = "proximity_prompt"
		return handleTreeExplore(a)
	end,
	["find-by-tag"] = function(a)
		a.action = "tag_collect"
		return handleTreeExplore(a)
	end,
	["find-by-attribute"] = function(a)
		a.action = "attribute_seek"
		return handleTreeExplore(a)
	end,
	["scan-nil-instances"] = function(a)
		a.action = "nil_realm"
		return handleTreeExplore(a)
	end,
	["get-instances-by-class"] = function(a)
		a.action = "class_collect"
		return handleTreeExplore(a)
	end,
	["read-properties"] = handlePropertyRead,
	["inspect-property"] = handlePropertyRead,
	["get-class-blueprint"] = handlePropertyRead,
	["inject-gui"] = handleGuiInject,
	screen_overlay_renderer = handleGuiInject,
	["dump-gui"] = handleGuiDump,
	["dump-gui-hierarchy"] = handleGuiDump,
	["read-file"] = function(a)
		a.action = "read"
		return handleFileOp(a)
	end,
	["write-file"] = function(a)
		a.action = "write"
		return handleFileOp(a)
	end,
	["delete-file"] = function(a)
		a.action = "delete"
		return handleFileOp(a)
	end,
	["list-files"] = function(a)
		a.action = "list"
		return handleFileOp(a)
	end,
	["get-hidden-property"] = function(a)
		a.action = "get"
		return handleHiddenProp(a)
	end,
	["set-hidden-property"] = function(a)
		a.action = "set"
		return handleHiddenProp(a)
	end,
	["set-scriptable"] = function(a)
		a.action = "make_scriptable"
		return handleHiddenProp(a)
	end,
	["modify-local-player"] = handleStateBypass,
	["teleport-player"] = handleTeleport,
	["press-key"] = function(a)
		a.action = "key_press"
		return handleInputSim(a)
	end,
	["click-mouse"] = function(a)
		a.action = "click"
		return handleMouseButton(a)
	end,
	["hold-mouse"] = handleMouseButton,
	["move-character"] = function(a)
		a.action = "char_move"
		return handleInputSim(a)
	end,
	["get-loaded-modules"] = handleGetLoadedModules,
	["get-running-scripts"] = handleRunningScripts,
	["get-script-source"] = handleScriptSource,
	["decompile-script"] = handleScriptDecompiler,
	["get-script-closure"] = handleScriptClosure,
	["get-script-hash"] = handleScriptHash,
	["get-calling-script"] = handleCallingScript,
	["get-script-env"] = handleScriptEnv,
	["get-roblox-env"] = handleRobloxEnv,
	["analyze-sandbox"] = handleSandboxAnalysis,
	["inspect-metatable"] = handleMetatableSeer,
	["modify-metatable"] = handleMetatableModifier,
	["set-raw-metatable"] = function(a)
		a.action = "set_raw"
		a.new_metatable = a.metatable
		return handleMetatableModifier(a)
	end,
	["toggle-readonly"] = function(a)
		a.action = "set_readonly"
		a.state = a.state
		return handleMetatableModifier(a)
	end,
	["hook-function"] = handleFuncInterceptor,
	["check-closure-type"] = handleClosureType,
	["scan-registry"] = handleRegistryScan,
	["scan-gc"] = handleGCScan,
	["inspect-closure"] = handleClosureInspect,
	["get-constants-upvalues"] = handleDumpConstants,
	["get-debug-info"] = handleDebugInfo,
	["spy-remotes"] = handleRemoteSpy,
	["install-remote-spy"] = handleRemoteSpy,
	["block-remote"] = function(a)
		a.action = "block"
		return handleRemoteSpy(a)
	end,
	["toggle-remote-killswitch"] = function(a)
		return handleRemoteSpy({ action = (a.enabled and "block_all" or "unblock_all") })
	end,
	["spoof-remote-args"] = function(x)
		x.action = "spoof"
		return handleRemoteSpy(x)
	end,
	["set-remote-filter"] = function(x)
		x.action = "set_filter"
		return handleRemoteSpy(x)
	end,
	["check-replication"] = handleNetworkOwnership,
	["compare-instances"] = handleInstanceComparer,
	["get-siblings"] = handleSiblingEnum,
	["find-by-property"] = handlePropertySeeker,
	data_model_explorer = handleDataModelExplore,
	["get-humanoid-state"] = handleHumanoidState,
	["interact-prompts"] = handleInteractAllPrompts,
	["click-button"] = handleGuiButtonClick,
	["fire-signal"] = function(a)
		local sp = a.signal_path or a.path or ""
		if sp == "" then
			return { success = false, error = "signal_path required" }
		end
		if type(firesignal) ~= "function" then
			return { success = false, error = "firesignal not supported" }
		end
		local sig = resolvePath(sp)
		if sig and typeof(sig) == "Instance" and sig:IsA("GuiButton") then
			pcall(firesignal, sig.Activated)
			pcall(firesignal, sig.MouseButton1Click)
			return { success = true, target = getFullPath(sig) }
		end
		if not sig then
			local parentPath, member = sp:match("^(.+)%.([^.]+)$")
			if parentPath and member then
				local parentInst = resolvePath(parentPath)
				if parentInst then
					local okS, s = pcall(function() return parentInst[member] end)
					if okS and s ~= nil then sig = s end
				end
			end
		end
		if not sig then
			return { success = false, error = "Signal or instance not found: " .. sp }
		end
		local okF, errF = pcall(firesignal, sig)
		return { success = okF, error = (not okF) and tostring(errF) or nil }
	end,
	["move-mouse"] = handleMouseMove,
	["hold-mouse-button"] = handleMouseButton,
	["scroll-mouse"] = handleScrollWheel,
	["hold-key"] = handleKeyHold,
	["type-text"] = handleTextType,
	["simulate-touch"] = handleMouseMove,
	["click-ui-element"] = handleGuiButtonClick,
	["control-camera"] = handleCameraControl,
	["extract-screen-text"] = handleScreenText,
	["hide-notifications"] = handleNotificationHide,
	["track-cursor"] = function()
		local m = LocalPlayer:GetMouse()
		return { success = true, x = m.X, y = m.Y }
	end,
	["world-to-screen"] = function(a)
		local cam = workspace.CurrentCamera
		if not cam then
			return { success = false, error = "No camera" }
		end
		if type(a.world_positions) == "table" then
			local out = {}
			for _, pos in ipairs(a.world_positions) do
				local p = Vector3.new(pos.x or 0, pos.y or 0, pos.z or 0)
				local ok, sp, onScr = pcall(function()
					return cam:WorldToScreenPoint(p)
				end)
				if ok then
					table.insert(out, { x = pos.x or 0, y = pos.y or 0, z = pos.z or 0, screenX = sp.X, screenY = sp.Y, onScreen = onScr ~= nil and onScr or (sp.Z > 0) })
				end
			end
			return { success = true, count = #out, positions = out }
		end
		local p = Vector3.new(a.world_x or 0, a.world_y or 0, a.world_z or 0)
		local ok, sp, onScr = pcall(function()
			return cam:WorldToScreenPoint(p)
		end)
		if ok then
			return { success = true, screenX = sp.X, screenY = sp.Y, onScreen = onScr ~= nil and onScr or (sp.Z > 0) }
		end
		return { success = false, error = "WorldToScreenPoint failed" }
	end,
	["get-geometry"] = function(a)
		local inst = resolvePath(a.instance_path or "")
		if not inst then
			return { success = false, error = "instance_path required" }
		end
		local ok, cf = pcall(function()
			return inst:GetBoundingBox()
		end)
		if ok then
			return { success = true, cframe = serialize(cf), size = serialize(inst:GetExtentsSize()) }
		end
		return { success = true, path = getFullPath(inst) }
	end,
	["manage-esp"] = handleESP,
	["send-chat"] = handleChatSystem,
	["set-properties"] = function(a)
		local inst, err = resolvePath(a.target_path or a.instance_path or a.path or "")
		if not inst then
			return { success = false, error = err or "instance_path required" }
		end
		local rawProps = a.property_map or a.properties or a.props
		local props = type(rawProps) == "table" and rawProps or jsonDecode(rawProps) or {}
		local applied = {}
		local errors = {}
		for k, v in pairs(props) do
			local ok, pErr = pcall(function()
				inst[k] = coercePropValue(v)
			end)
			if ok then
				applied[k] = serialize(inst[k])
			else
				errors[k] = tostring(pErr)
			end
		end
		return { success = next(errors) == nil or next(applied) ~= nil, applied = applied, errors = next(errors) and errors or nil }
	end,
	["create-instance"] = function(a)
		local cn = a.class_name or "Part"
		local parent, pErr = resolvePath(a.parent_path or 'game:GetService("Workspace")')
		if not parent then
			return { success = false, error = pErr or "Parent not found" }
		end
		local rawProps = a.property_map or a.properties or a.props
		local props = type(rawProps) == "table" and rawProps or jsonDecode(rawProps) or {}
		local ok, ni = pcall(function()
			local i = Instance.new(cn)
			if a.instance_name and a.instance_name ~= "" then
				i.Name = a.instance_name
			end
			for k, v in pairs(props) do
				pcall(function() i[k] = coercePropValue(v) end)
			end
			i.Parent = parent
			return i
		end)
		if not ok then
			return { success = false, error = "Create failed: " .. tostring(ni) }
		end
		return { success = true, name = ni.Name, path = getFullPath(ni) }
	end,
	["destroy-instance"] = function(a)
		local paths = {}
		if type(a.target_paths) == "table" then
			paths = a.target_paths
		elseif type(a.target_paths) == "string" then
			paths = jsonDecode(a.target_paths) or { a.target_paths }
		elseif a.instance_path or a.target_path or a.path then
			paths = { a.instance_path or a.target_path or a.path }
		end
		if #paths == 0 then
			return { success = false, error = "target_paths or instance_path required" }
		end
		local destroyed = {}
		local missing = {}
		for _, p in ipairs(paths) do
			local inst = resolvePath(p)
			if inst then
				pcall(function() inst:Destroy() end)
				table.insert(destroyed, p)
			else
				table.insert(missing, p)
			end
		end
		return { success = #destroyed > 0, destroyed = destroyed, notFound = #missing > 0 and missing or nil }
	end,
	["clone-instance"] = function(a)
		local inst, err = resolvePath(a.source_path or a.instance_path or a.target_path or "")
		if not inst then
			return { success = false, error = err or "source_path required" }
		end
		local ok, clone = pcall(function()
			return inst:Clone()
		end)
		if not ok or not clone then
			return { success = false, error = "Clone failed (Archivable may be false)" }
		end
		local parent = resolvePath(a.parent_path or "")
		if parent then
			clone.Parent = parent
		elseif inst.Parent then
			clone.Parent = inst.Parent
		end
		return {
			success = true,
			clonedName = clone.Name,
			clonedPath = clone.Parent and getFullPath(clone) or "unparented",
		}
	end,
	["create-folder"] = function(a)
		local p = a.path or ""
		if p == "" then
			return { success = false, error = "path required" }
		end
		pcall(makefolder, p)
		return { success = true, path = p }
	end,
	["load-custom-asset"] = function(a)
		local p = a.file_path or a.path or ""
		if p == "" then
			return { success = false, error = "file_path required" }
		end
		if type(getcustomasset) ~= "function" then
			return { success = false, error = "getcustomasset not supported" }
		end
		local ok, asset = pcall(getcustomasset, p)
		if ok then
			return { success = true, assetPath = asset }
		end
		return { success = false, error = "getcustomasset failed: " .. tostring(asset) }
	end,
	["check-unc"] = function()
		return { success = true, capabilities = MCP_CAPABILITIES }
	end,
	["record-macro"] = function()
		return { success = false, message = "Macro recorder not implemented in executor" }
	end,
	["replay-macro"] = function()
		return { success = false, message = "Macro replayer not implemented in executor" }
	end,
	["get-instance"] = function(a)
		a.action = "path_resolve"
		return handleTreeExplore(a)
	end,
	["watch-ui-changes"] = handleUiChangeWatcher,
}

proxyToServer = function(toolName, args)
	return {
		success = false,
		error = "Feature '"
			.. tostring(toolName)
			.. "' is not handled by this executor. The executor's HttpService:PostAsync is blocked and no local handler was registered.",
		tool = toolName,
	}
end

G_SET("MCP_RUNNING", true)

-- Re-arm autoexecute on teleport if active in genv
if G_GET("MCP_AUTOEXECUTE") then
	pcall(function()
		handleSetAutoexecute({ enabled = true })
	end)
end

-- Universally normalizes task arguments for all AI models (cross-aliasing paths, codes, keys, etc.)
local function normalizeTaskArgs(args)
	if type(args) ~= "table" then
		return args or {}
	end

	-- 1. Automatic camelCase <-> snake_case translation
	for k, v in pairs(args) do
		if type(k) == "string" then
			local snakeKey = k:gsub("(%u)", "_%1"):lower():gsub("^_", "")
			if snakeKey ~= k and args[snakeKey] == nil then
				args[snakeKey] = v
			end
			local camelKey = k:gsub("_(%l)", function(c) return c:upper() end)
			if camelKey ~= k and args[camelKey] == nil then
				args[camelKey] = v
			end
		end
	end

	-- 2. Universal Path & Target Aliasing (supports script_path, target_path, target_part, path, etc.)
	local anyPath = args.target_path or args.script_path or args.instance_path
		or args.target_part or args.part_path or args.path
		or args.target or args.instance or args.part or args.object_path
		or (type(args.script) == "string" and not args.script:find("%(") and not args.script:find("\n") and (args.script:find("%.") or args.script:find("/"))) and args.script

	if anyPath and type(anyPath) == "string" then
		local cleanPath = anyPath:match("^%s*(.-)%s*$")
		if not args.target_path or args.target_path == "" then args.target_path = cleanPath end
		if not args.script_path or args.script_path == "" then args.script_path = cleanPath end
		if not args.instance_path or args.instance_path == "" then args.instance_path = cleanPath end
		if not args.target_part or args.target_part == "" then args.target_part = cleanPath end
		if not args.path or args.path == "" then args.path = cleanPath end
		if not args.target or args.target == "" then args.target = cleanPath end
		if not args.instance or args.instance == "" then args.instance = cleanPath end
		if not args.part_path or args.part_path == "" then args.part_path = cleanPath end
	end

	-- 3. Code / Script content
	local anyCode = args.code or args.script_code or args.source or args.content or args.lua or args.luau
	if anyCode and type(anyCode) == "string" then
		if not args.code or args.code == "" then args.code = anyCode end
		if not args.script or args.script == "" then args.script = anyCode end
		if not args.source or args.source == "" then args.source = anyCode end
		if not args.content or args.content == "" then args.content = anyCode end
	end

	-- 4. Remote path & arguments
	local anyRemote = args.remote_path or args.remote
	if anyRemote and type(anyRemote) == "string" then
		if not args.remote_path or args.remote_path == "" then args.remote_path = anyRemote end
		if not args.path or args.path == "" then args.path = anyRemote end
	end
	if args.arguments ~= nil and args.args == nil then
		args.args = args.arguments
	elseif args.args ~= nil and args.arguments == nil then
		args.arguments = args.args
	end

	-- 5. Properties & Property maps
	local anyPropName = args.property_name or args.property or args.prop or args.name
	if anyPropName and type(anyPropName) == "string" then
		if not args.property_name or args.property_name == "" then args.property_name = anyPropName end
		if not args.property or args.property == "" then args.property = anyPropName end
	end
	local anyProps = args.property_map or args.properties or args.props
	if anyProps ~= nil then
		if not args.property_map then args.property_map = anyProps end
		if not args.properties then args.properties = anyProps end
	end

	-- 6. Player Name
	local anyPlayer = args.player_name or args.player or args.target_player or args.username or args.user
	if anyPlayer and type(anyPlayer) == "string" then
		if not args.player_name or args.player_name == "" then args.player_name = anyPlayer end
		if not args.player or args.player == "" then args.player = anyPlayer end
		if not args.target_name or args.target_name == "" then args.target_name = anyPlayer end
	end

	-- 7. Teleport Smart Targets
	if not args.target_type then
		if args.coordinates or (args.x ~= nil and args.y ~= nil and args.z ~= nil) then
			args.target_type = "coordinates"
		elseif args.player or args.player_name then
			args.target_type = "player"
			args.target_name = args.player or args.player_name
		elseif args.target_part or args.target_path or args.part then
			args.target_type = "instance"
			args.target_name = args.target_part or args.target_path or args.part
		end
	end
	if not args.coordinates and args.x ~= nil and args.y ~= nil and args.z ~= nil then
		args.coordinates = { x = tonumber(args.x) or 0, y = tonumber(args.y) or 0, z = tonumber(args.z) or 0 }
	end

	-- 8. Key / Text inputs
	local anyKey = args.key_code or args.key
	if anyKey and type(anyKey) == "string" then
		if not args.key_code or args.key_code == "" then args.key_code = anyKey end
		if not args.key or args.key == "" then args.key = anyKey end
	end
	local anyText = args.text or args.message_text or args.message or args.msg
	if anyText and type(anyText) == "string" then
		if not args.text or args.text == "" then args.text = anyText end
		if not args.message or args.message == "" then args.message = anyText end
		if not args.message_text or args.message_text == "" then args.message_text = anyText end
	end

	return args
end

-- Runs one task through HANDLERS and returns the serializable result.
local function dispatchTask(tsk)
	local handler = HANDLERS[tsk.type]
	if not handler then
		return proxyToServer(tsk.type, tsk.args or {})
	end
	local normalizedArgs = normalizeTaskArgs(tsk.args or {})
	local ok2, res = pcall(handler, normalizedArgs)
	if ok2 then
		return res
	end
	return { success = false, error = "Handler: " .. tostring(res) }
end

-- Ask the server which transport it wants us to use.
local function resolveTransport()
	local res = httpFetch({ Url = STREAM_BASE .. "/api/transport", Method = "GET" })
	if not res.ok then
		return nil
	end
	local ok, data = pcall(function()
		return HttpService:JSONDecode(res.body)
	end)
	if ok and type(data) == "table" and type(data.mode) == "string" then
		return data.mode, data
	end
	return nil
end

print("[MCP] Starting: " .. WS_URL)
local PING_INTERVAL = 15
local PONG_TIMEOUT = 30
local lastSentPing = tick()
local currentBackoff = RECONNECT_DELAY
local MAX_BACKOFF = 30
WS_GOT_PONG = true

local transportMode = "auto"
do
	local mode, info = resolveTransport()
	if mode then
		transportMode = mode
		local active = info and info.active_transport or "?"
		print("[MCP] Transport mode: " .. mode .. " (active: " .. tostring(active) .. ")")
	else
		print("[MCP] Transport discovery failed, defaulting to auto")
	end
end

-- ── Stream worker loop ──────────────────────────────────────────────────────
local function runStreamWorker()
	print("[MCP] Stream transport starting (long-poll)")
	STREAM_ACTIVE = true

	local registered, regErr = streamRegister()
	local regBackoff = RECONNECT_DELAY
	while not registered and IS_ALIVE and G_GET("MCP_INSTANCE_ID") == SCRIPT_INSTANCE_ID do
		print("[MCP] Stream register failed: " .. tostring(regErr) .. " (retry in " .. regBackoff .. "s)")
		task.wait(regBackoff)
		regBackoff = math.min(MAX_BACKOFF, regBackoff * 2)
		registered, regErr = streamRegister()
	end
	if not IS_ALIVE or G_GET("MCP_INSTANCE_ID") ~= SCRIPT_INSTANCE_ID then
		return
	end
	print("[MCP] Stream registered | Worker: " .. WORKER_ID)
	STREAM_LAST_PONG = tick()

	local lastPing = tick()
	local pollFailCount = 0
	while STREAM_ACTIVE and IS_ALIVE and G_GET("MCP_INSTANCE_ID") == SCRIPT_INSTANCE_ID do
		local tsk, pollErr = streamPoll(20000)
		if not IS_ALIVE or G_GET("MCP_INSTANCE_ID") ~= SCRIPT_INSTANCE_ID then
			break
		end
		if pollErr == "unregistered" then
			print("[MCP] Server restarted -- re-registering Stream worker")
			discoverPort()
			streamRegister()
			pollFailCount = 0
		elseif pollErr then
			pollFailCount = pollFailCount + 1
			discoverPort()
			if pollFailCount >= 3 then
				streamRegister()
				pollFailCount = 0
			end
			task.wait(RECONNECT_DELAY)
		else
			pollFailCount = 0
		end
		if tsk then
			local resultData = dispatchTask(tsk)
			local sentOk = streamSend(tsk.id, resultData, nil, tsk.pid)
			if not sentOk then
				print("[MCP] Stream result send failed for " .. tostring(tsk.id))
			end
		end

		if tick() - lastPing >= PING_INTERVAL then
			lastPing = tick()
			streamPing()
		end
	end
end

if transportMode == "stream" then
	runStreamWorker()
	return
end

while IS_ALIVE and G_GET("MCP_INSTANCE_ID") == SCRIPT_INSTANCE_ID do
	if not WS_CONNECTED or not WS then
		if not IS_ALIVE or G_GET("MCP_INSTANCE_ID") ~= SCRIPT_INSTANCE_ID then
			break
		end
		print("[MCP] Connecting...")
		local pok, connOk, connErr = pcall(wsReconnect)
		if not IS_ALIVE or G_GET("MCP_INSTANCE_ID") ~= SCRIPT_INSTANCE_ID then
			break
		end
		if pok and connOk then
			print("[MCP] Connected | Worker: " .. WORKER_ID)
			WS_GOT_PONG = true
			lastSentPing = tick()
			currentBackoff = RECONNECT_DELAY -- reset on successful connect
		else
			local reason = (not pok) and tostring(connOk) or tostring(connErr)
			print("[MCP] Connect failed: " .. reason .. " (retry in " .. currentBackoff .. "s)")

			local wsUnsupported = reason:find("No WebSocket support", 1, true) or reason:find("WebSocket has no OnMessage", 1, true)
			if transportMode == "auto" and (wsUnsupported or currentBackoff >= MAX_BACKOFF) then
				print("[MCP] WebSocket unavailable -- switching to Stream transport")
				runStreamWorker()
				return
			end

			task.wait(currentBackoff)
			discoverPort()
			currentBackoff = math.min(MAX_BACKOFF, currentBackoff * 2)
		end
	end
	if not IS_ALIVE or G_GET("MCP_INSTANCE_ID") ~= SCRIPT_INSTANCE_ID then
		break
	end
	if WS_CONNECTED and WS and tick() - lastSentPing >= PING_INTERVAL then
		lastSentPing = tick()
		WS_GOT_PONG = false
		pcall(function()
			WS:Send(HttpService:JSONEncode({ type = "ping" }))
		end)
	end
	if WS_CONNECTED and WS and not WS_GOT_PONG and tick() - lastSentPing >= PONG_TIMEOUT then
		print("[MCP] No pong for " .. PONG_TIMEOUT .. "s, WebSocket dead")
		WS = nil
		WS_CONNECTED = false
	end
	local tsk = wsPoll()
	if not tsk then
		task.wait(0.1)
	else
		local resultData = dispatchTask(tsk)
		pcall(wsSend, tsk.id, resultData, nil, tsk.pid)
	end
end
