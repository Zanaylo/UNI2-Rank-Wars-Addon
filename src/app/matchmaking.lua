local class = require("src.core.class")
local cooldown = require("src.core.cooldown")

local Matchmaking = class()

local kToastTitle = "RANK WARS"
local kStatePollMs = 5000
local kReopenPollMs = 1500
local kReopenGapMs = 500

local kCancelReasons = {
	timeout = "Someone did not accept in time",
	declined = "The match was declined",
}

local kResumableTypes = {
	["queue.searching"] = true,
	["match.found"] = true,
	["match.ready"] = true,
	["room.ready"] = true,
}

local kOpponentVisibleStatuses = {
	accepted = true,
	waiting_host = true,
	ready_create = true,
	ready_join = true,
}

local function message_match_id(msg)
	if type(msg) ~= "table" then
		return ""
	end
	local id = tostring(msg.matchId or "")
	if id ~= "" then
		return id
	end
	if type(msg.room) == "table" then
		return tostring(msg.room.matchId or "")
	end
	return ""
end

function Matchmaking:init(deps)
	self.live_link = deps.live_link
	self.protocol = deps.protocol
	self.toast = deps.toast
	self.ui = deps.ui
	self.log = deps.log
	self.time = deps.time
	self.match_alert = deps.match_alert
	self.take_link = deps.take_link
	self.update_gate = deps.update_gate
	self.has_match = deps.has_match
	self.has_live_match = deps.has_live_match
	self.queue = nil
	self.offer = nil
	self.pending_link = nil
	self.status = ""
	self.last_draw_at = nil
	self.state_cooldown = deps.time and cooldown.Cooldown.new(kStatePollMs, deps.time) or nil
	self.reopen_cooldown = deps.time and cooldown.Cooldown.new(kReopenPollMs, deps.time) or nil
	self.view_cache = {}
	self.queue_view_cache = {}

	self.handlers = {
		["queue.searching"] = function(msg)
			self:on_queue_searching(msg)
		end,
		["queue.expired"] = function(msg)
			self:on_queue_expired(msg)
		end,
		["queue.closed"] = function()
			self:on_queue_closed()
		end,
		["match.found"] = function(msg)
			self:on_found(msg)
		end,
		["accept.result"] = function(msg)
			self:on_accept_result(msg)
		end,
		["match.accepted"] = function(msg)
			self:on_match_accepted(msg)
		end,
		["decline.result"] = function(msg)
			self:on_declined(msg)
		end,
		["match.cancelled"] = function(msg)
			self:on_cancelled(msg)
		end,
		["match.ready"] = function(msg)
			self:on_room_message(msg)
		end,
		["room.ready"] = function(msg)
			self:on_room_message(msg)
		end,
		["match.completed"] = function(msg)
			self:on_match_ended(msg)
		end,
		["match.review"] = function(msg)
			self:on_match_ended(msg)
		end,
	}
end

function Matchmaking:attach()
	for message_type, handler in pairs(self.handlers) do
		self.live_link:on(message_type, handler)
	end

	local function resume(msg)
		self:on_state(msg)
	end
	self.live_link:on("welcome", resume)
	self.live_link:on("state", resume)
end

function Matchmaking:mark_state_fresh()
	if self.state_cooldown then
		self.state_cooldown:mark()
	end
	if self.reopen_cooldown then
		self.reopen_cooldown:mark()
	end
end

function Matchmaking:is_current(msg)
	return self.offer ~= nil and self.offer.match == message_match_id(msg)
end

function Matchmaking:session_owns(match_id)
	return match_id ~= "" and self.has_match ~= nil and self.has_match(match_id) == true
end

function Matchmaking:clear()
	self.offer = nil
	self.pending_link = nil
	self.status = ""
end

function Matchmaking:on_queue_searching(msg)
	self:mark_state_fresh()
	self:clear()
	self.queue = self.protocol:parse_queue(msg)
end

function Matchmaking:on_queue_expired(msg)
	self:mark_state_fresh()
	self.queue = nil
	local minutes = tonumber(msg and msg.minutes)
	local text = minutes and string.format("You left the queue after %d min", minutes) or "You left the queue"
	self.toast("info", kToastTitle, text)
end

function Matchmaking:on_queue_closed()
	self:mark_state_fresh()
	self.queue = nil
	self.toast("warning", kToastTitle, "The queue was closed")
end

function Matchmaking:on_found(msg)
	local offer = self.protocol:parse_offer(msg)
	if not offer then
		return
	end

	self:mark_state_fresh()
	self.queue = nil
	local same_match = self.offer ~= nil and self.offer.match == offer.match
	self.offer = offer
	self.pending_link = nil

	if not same_match then
		self.status = offer.you_accepted and "accepted" or "found"
		self.ui.set_open("rank_wars", true)
		if not offer.you_accepted and self.match_alert then
			self.match_alert:play()
		end
		local notice
		if offer.you_accepted then
			notice = offer.opponent ~= ""
				and string.format("Match accepted against %s, first to %d. Waiting for the opponent", offer.opponent, offer.first_to)
				or string.format("Match accepted, first to %d. Waiting for the opponent", offer.first_to)
		else
			notice = string.format("Match found, first to %d. Accept it in the Rank Wars window", offer.first_to)
		end
		self.toast("info", kToastTitle, notice)
		return
	end

	if offer.you_accepted and (self.status == "found" or self.status == "accepting") then
		self.status = "accepted"
	end
end

function Matchmaking:apply_opponent(msg)
	if not self.offer then
		return
	end
	local parsed = self.protocol:parse_offer(msg)
	if not parsed then
		return
	end
	if parsed.opponent ~= "" then
		self.offer.opponent = parsed.opponent
	end
	if parsed.opponent_rank ~= "" then
		self.offer.opponent_rank = parsed.opponent_rank
	end
	if parsed.first_to > 0 then
		self.offer.first_to = parsed.first_to
	end
end

function Matchmaking:on_accept_result(msg)
	if not self:is_current(msg) then
		return
	end
	self:apply_opponent(msg)
	self.status = "accepted"
end

function Matchmaking:on_match_accepted(msg)
	if not self:is_current(msg) or msg.by ~= "you" then
		return
	end
	self:apply_opponent(msg)
	self.status = "accepted"
end

function Matchmaking:on_declined(msg)
	if not self:is_current(msg) then
		return
	end
	self:clear()
	self.queue = nil
	self.toast("info", kToastTitle, "You declined the match and left the queue")
end

function Matchmaking:on_cancelled(msg)
	if not self:is_current(msg) then
		return
	end

	local character = self.offer and self.offer.you_character or ""
	self:clear()
	if msg.requeued == true then
		self.queue = { since = "", character = character }
	else
		self.queue = nil
	end

	local reason = kCancelReasons[msg.reason] or "The match was cancelled"
	local queue = msg.requeued == true and "You are back in the queue" or "You are out of the queue"
	self.toast("warning", kToastTitle, reason .. ". " .. queue)
end

function Matchmaking:on_match_ended(msg)
	if self:is_current(msg) then
		self:clear()
	end
end

function Matchmaking:merge_offer(msg, match_id, role)
	if self.offer and self.offer.match == match_id then
		self:apply_opponent(msg)
		return self.offer
	end
	local parsed = self.protocol:parse_offer(msg)
	if parsed then
		return parsed
	end
	return {
		match = match_id,
		role = role,
		first_to = tonumber(msg.firstTo) or 0,
		you_accepted = true,
		you_character = "",
		opponent = "",
		opponent_rank = "",
	}
end

function Matchmaking:on_room_message(msg)
	self:mark_state_fresh()
	self.queue = nil

	local match_id = message_match_id(msg)
	if self:session_owns(match_id) then
		self:clear()
		return
	end

	local link = self.protocol:room_link(msg)
	if link then
		local is_create = link.action == "create"
		local next_status = is_create and "ready_create" or "ready_join"
		local already_ready = self.status == next_status
			and self.pending_link ~= nil
			and self.pending_link.match == link.match
			and self.pending_link.lobby == link.lobby

		self.offer = self:merge_offer(msg, link.match, is_create and "host" or "guest")
		self.pending_link = link
		self.status = next_status

		if not already_ready then
			self.log("Rank Wars live: " .. msg.type .. " awaiting player click for match " .. link.match)
			self.ui.set_open("rank_wars", true)
			local notice = is_create
				and "Both accepted. Click Create lobby in the Rank Wars window"
				or "The host's lobby is ready. Click Join lobby in the Rank Wars window"
			self.toast("info", kToastTitle, notice)
		end
		return
	end

	if msg.type ~= "match.ready" then
		if self:is_current(msg) then
			self:clear()
		end
		return
	end

	local already_waiting = self.status == "waiting_host" and self.offer ~= nil and self.offer.match == match_id
	self.offer = self:merge_offer(msg, match_id, "guest")
	self.pending_link = nil
	self.status = "waiting_host"
	if not already_waiting then
		self.toast("info", kToastTitle, "Both accepted. Waiting for the host's lobby")
	end
end

function Matchmaking:on_state(msg)
	self:mark_state_fresh()

	if msg.state == "idle" then
		self.queue = nil
		self:clear()
		return
	end

	if msg.state == "searching" then
		self:clear()
		self.queue = self.protocol:parse_queue(msg.message)
		return
	end

	local current = msg.message
	if type(current) ~= "table" or not kResumableTypes[current.type] then
		return
	end
	self.handlers[current.type](current)
end

function Matchmaking:on_window_draw()
	if not self.time or not self.state_cooldown or not self.reopen_cooldown then
		return
	end
	if self.has_live_match and self.has_live_match() then
		return
	end

	local now = self.time()
	local reopened = self.last_draw_at == nil or (now - self.last_draw_at) > kReopenGapMs
	self.last_draw_at = now

	if reopened then
		if not self.reopen_cooldown:ready() then
			return
		end
		if self.live_link:send(self.protocol:state()) then
			self:mark_state_fresh()
		end
		return
	end

	if self.state_cooldown:ready() and self.live_link:send(self.protocol:state()) then
		self:mark_state_fresh()
	end
end

function Matchmaking:send(encoded, next_status)
	if not self.live_link:send(encoded) then
		self.toast("error", kToastTitle, "Not connected to Rank Wars. Use the Discord buttons")
		return
	end
	self.status = next_status
end

function Matchmaking:accept()
	if not self.offer then
		return
	end
	local function send()
		if self.offer then
			self:send(self.protocol:accept(self.offer.match), "accepting")
		end
	end
	if self.update_gate then
		self.update_gate:run("accept", send)
		return
	end
	send()
end

function Matchmaking:decline()
	if not self.offer then
		return
	end
	self:send(self.protocol:decline(self.offer.match), "declining")
end

function Matchmaking:confirm_room()
	local link = self.pending_link
	if not link then
		return false
	end

	self:clear()
	self.queue = nil
	self.log("Rank Wars live: player confirmed " .. link.action .. " for match " .. link.match)
	self.take_link(link)
	return true
end

function Matchmaking:queue_view()
	if not self.queue or self.offer ~= nil then
		return nil
	end
	if self.has_live_match and self.has_live_match() then
		return nil
	end

	local v = self.queue_view_cache
	v.since = self.queue.since
	v.character = self.queue.character
	return v
end

function Matchmaking:view()
	if not self.offer then
		return nil
	end
	if self.has_live_match and self.has_live_match() then
		return nil
	end
	if self:session_owns(self.offer.match) then
		return nil
	end

	local reveal = kOpponentVisibleStatuses[self.status] == true
	local v = self.view_cache
	v.status = self.status
	v.opponent = reveal and self.offer.opponent or ""
	v.opponent_rank = reveal and self.offer.opponent_rank or ""
	v.first_to = self.offer.first_to
	v.role = self.offer.role
	return v
end

return Matchmaking
