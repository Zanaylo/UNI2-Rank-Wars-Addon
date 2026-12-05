local class = require("src.core.class")
local cooldown = require("src.core.cooldown")
local StateMachine = require("src.core.state_machine")
local LiveProtocol = require("src.domain.live_protocol")

local LiveLink = class()

local kDefaultApi = "https://rankwars.unibr.org"
local kRetryDelays = { 1000, 2000, 5000, 10000, 30000 }
local kPingMs = 25000
local kSilenceLimitMs = 70000

local kStates = {
	unsupported = {},
	stopped = {},
	idle = {
		on_update = function(self)
			self:step_idle()
		end,
	},
	connecting = {
		on_update = function(self)
			self:step_silence()
		end,
	},
	greeting = {
		on_update = function(self)
			self:step_silence()
		end,
	},
	pairing = {
		on_update = function(self)
			self:step_ready()
		end,
	},
	ready = {
		on_update = function(self)
			self:step_ready()
		end,
	},
}

local function has_steam_id(id)
	return id ~= nil and id ~= "" and id ~= "0"
end

local kToastTitle = "Rank Wars"

local function token_key(steam_id)
	return "LiveToken_" .. tostring(steam_id)
end

function LiveLink:init(deps)
	self.ws = deps.ws
	self.steam = deps.steam
	self.time = deps.time
	self.log = deps.log
	self.config = deps.config
	self.toast = deps.toast or function() end
	self.protocol = deps.protocol
	self.version = deps.version or ""
	self.listeners = {}
	self.retry = cooldown.Backoff.new(kRetryDelays, deps.time)
	self.ping_cooldown = cooldown.Cooldown.new(kPingMs, deps.time)
	self.api = nil
	self.socket = nil
	self.generation = 0
	self.last_heard = 0
	self.final = false
	self.welcomed_player = nil
	self.stop_code = nil
	self.fsm = StateMachine.new(deps.ws and "idle" or "unsupported", kStates)

	self.message_handlers = {
		welcome = function(msg)
			self:on_welcome(msg)
		end,
		error = function(msg)
			self:on_server_error(msg)
		end,
		["auth.pending"] = function(msg)
			self:on_auth_pending(msg)
		end,
		["auth.approved"] = function()
			self:on_auth_approved()
		end,
	}
end

function LiveLink:state()
	return self.fsm:state()
end

function LiveLink:player()
	return self.welcomed_player
end

local kAuthProblems = {
	PAIRING_DENIED = "denied",
	PAIRING_EXPIRED = "expired",
	PAIRING_LIMIT = "limit",
	UPDATE_REQUIRED = "update",
}

function LiveLink:auth_view()
	if self.fsm:is("pairing") then
		return { state = "pairing" }
	end
	if self.fsm:is("stopped") and kAuthProblems[self.stop_code or ""] then
		return { state = kAuthProblems[self.stop_code] }
	end
	return nil
end

function LiveLink:send(text)
	if not self.fsm:is("ready") then
		return false
	end
	return self.ws.send(self.socket, text) == true
end

function LiveLink:on(message_type, fn)
	local list = self.listeners[message_type]
	if not list then
		list = {}
		self.listeners[message_type] = list
	end
	list[#list + 1] = fn
end

function LiveLink:api_url()
	if not self.api then
		self.api = self.config.get_string("RankWars", "Api", kDefaultApi)
	end
	return self.api
end

function LiveLink:drop()
	if self.socket then
		self.ws.close(self.socket)
	end
	self.socket = nil
	self.generation = self.generation + 1
end

function LiveLink:schedule_retry()
	self.retry:schedule_next(true)
	self.fsm:transition("idle", self)
end

function LiveLink:restart()
	if self.fsm:is("unsupported") then
		return
	end
	self:drop()
	self.final = false
	self.stop_code = nil
	self.retry:reset()
	self.fsm:transition("idle", self)
end

function LiveLink:set_api(api)
	if not api or api == "" or api == self:api_url() then
		return
	end
	self.api = api
	self:restart()
end

function LiveLink:wake()
	if not self.fsm:is("stopped") then
		return
	end
	self:restart()
end

function LiveLink:connect(url)
	local generation = self.generation + 1
	self.generation = generation

	local id, err = self.ws.connect(url, function(event)
		if generation == self.generation then
			self:on_socket_event(event)
		end
	end)

	if not id then
		self.log("Rank Wars live: the WebSocket could not start, " .. tostring(err))
		self:schedule_retry()
		return
	end

	self.socket = id
	self.last_heard = self.time()
	self.fsm:transition("connecting", self)
end

function LiveLink:step_idle()
	if not self.retry:ready() then
		return
	end

	local steam_id = self.steam.own_id()
	if not has_steam_id(steam_id) then
		return
	end

	local url = LiveProtocol.socket_url(self:api_url())
	if not url then
		self.log("Rank Wars live: the API address is not http, " .. self:api_url())
		self.fsm:transition("stopped", self)
		return
	end

	self.steam_id = steam_id
	self:connect(url)
end

function LiveLink:step_silence()
	if self.time() - self.last_heard < kSilenceLimitMs then
		return false
	end
	self.log("Rank Wars live: nothing heard for 70 s, reconnecting")
	self:drop()
	self:schedule_retry()
	return true
end

function LiveLink:step_ready()
	if self:step_silence() then
		return
	end
	if not self.ping_cooldown:ready() then
		return
	end
	self.ping_cooldown:mark()
	self.ws.send(self.socket, self.protocol:ping())
end

function LiveLink:saved_token()
	if not self.config.get_string then
		return ""
	end
	return self.config.get_string("RankWars", token_key(self.steam_id), "") or ""
end

function LiveLink:save_token(token)
	if self.config.set_string then
		self.config.set_string("RankWars", token_key(self.steam_id), token or "")
	end
end

function LiveLink:on_open()
	self.last_heard = self.time()
	self.ws.send(self.socket, self.protocol:hello(self.steam_id, self.version, self:saved_token()))
	self.fsm:transition("greeting", self)
end

function LiveLink:on_auth_pending(msg)
	if type(msg.token) == "string" and msg.token ~= "" then
		self:save_token(msg.token)
	end
	self.ping_cooldown:mark()
	self.fsm:transition("pairing", self)
	self.log("Rank Wars live: waiting for the account owner to approve this game on Discord")
	self.toast("info", kToastTitle, "Approve this game in the Rank Wars bot DM on Discord")
end

function LiveLink:on_auth_approved()
	self.log("Rank Wars live: this game was approved on Discord")
	self.toast("success", kToastTitle, "Game authorized on Discord")
end

function LiveLink:on_welcome(msg)
	self.welcomed_player = self.protocol:parse_welcome(msg)
	self.retry:reset()
	self.ping_cooldown:mark()
	self.fsm:transition("ready", self)
	self.log("Rank Wars live: connected as " .. self.welcomed_player.name)
end

function LiveLink:on_server_error(msg)
	local code = tostring(msg.code or "")
	self.log("Rank Wars live: server error " .. code .. " " .. tostring(msg.message or ""))
	if code == "PAIRING_DENIED" then
		self:save_token("")
		self.toast("warning", kToastTitle, "Access was declined on Discord")
	elseif code == "PAIRING_EXPIRED" then
		self.toast("warning", kToastTitle, "Nobody approved this game in time. Reopen the Rank Wars window (F1) to ask again")
	elseif code == "UPDATE_REQUIRED" then
		self.toast("warning", kToastTitle, "Update the Rank Wars add-on to connect")
	end
	if self.protocol:is_final_error(code) then
		self.final = true
		self.stop_code = code
	end
end

function LiveLink:on_message(data)
	self.last_heard = self.time()

	local msg = self.protocol:decode(data)
	if not msg then
		return
	end

	local handler = self.message_handlers[msg.type]
	if handler then
		handler(msg)
	end

	local listeners = self.listeners[msg.type]
	if listeners then
		for _, listener in ipairs(listeners) do
			listener(msg)
		end
	end
end

function LiveLink:on_closed(code, reason)
	self.socket = nil
	self.generation = self.generation + 1
	self.log(string.format("Rank Wars live: closed %d %s", code or 0, reason or ""))

	if self.final or self.protocol:is_final_close(code) then
		self.fsm:transition("stopped", self)
		return
	end
	self:schedule_retry()
end

function LiveLink:on_socket_event(event)
	if event.type == "open" then
		self:on_open()
		return
	end
	if event.type == "message" then
		self:on_message(event.data)
		return
	end
	if event.type == "closed" then
		self:on_closed(event.code, event.reason)
	end
end

function LiveLink:on_frame()
	self.fsm:update(self)
end

return LiveLink
