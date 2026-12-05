local class = require("src.core.class")
local launch_link = require("src.domain.launch_link")

local LiveProtocol = class()

local kSocketPath = "/api/im/v1/ws"

local kSchemes = {
	["https://"] = "wss://",
	["http://"] = "ws://",
}

local kRankLabels = {
	CP = "C+",
	BP = "B+",
	AP = "A+",
}

local kFinalErrors = {
	NOT_LINKED = true,
	REPLACED = true,
	UPDATE_REQUIRED = true,
	PAIRING_DENIED = true,
	PAIRING_EXPIRED = true,
	PAIRING_LIMIT = true,
}

local kFinalCloseCodes = {
	[4403] = true,
	[4404] = true,
	[4409] = true,
	[4410] = true,
}

local function as_table(value)
	return type(value) == "table" and value or {}
end

local function rank_label(code)
	if type(code) ~= "string" then
		return ""
	end
	return kRankLabels[code] or code
end

local function round(value)
	if value >= 0 then
		return math.floor(value + 0.5)
	end
	return -math.floor(-value + 0.5)
end

local function points_delta(points)
	local before = tonumber(points.before)
	local after = tonumber(points.after)
	if not before or not after then
		return before, after, nil
	end
	return before, after, round(after - before)
end

function LiveProtocol.socket_url(api)
	local base = (api or ""):gsub("/+$", "")
	for http, ws in pairs(kSchemes) do
		if base:sub(1, #http) == http and #base > #http then
			return ws .. base:sub(#http + 1) .. kSocketPath
		end
	end
	return nil
end

function LiveProtocol.format_points(delta)
	return string.format("%+d", round(delta))
end

function LiveProtocol:init(json)
	self.json = json
end

function LiveProtocol:hello(steam_id, version, token)
	return self.json.json_encode({
		type = "hello",
		steamId = tostring(steam_id),
		version = version,
		token = token or "",
	})
end

function LiveProtocol:ping()
	return self.json.json_encode({ type = "ping" })
end

function LiveProtocol:state()
	return self.json.json_encode({ type = "state" })
end

function LiveProtocol:accept(match_id)
	return self.json.json_encode({ type = "accept", matchId = match_id })
end

function LiveProtocol:decline(match_id)
	return self.json.json_encode({ type = "decline", matchId = match_id })
end

function LiveProtocol:decode(body)
	local root = self.json.json_decode(body or "")
	if type(root) ~= "table" or type(root.type) ~= "string" then
		return nil
	end
	return root
end

function LiveProtocol:parse_welcome(msg)
	local player = as_table(msg.player)
	return {
		name = tostring(player.displayName or ""),
		rank = rank_label(player.rank),
	}
end

local function parse_player_slide(player)
	if type(player) ~= "table" then
		return nil
	end
	local before, after, delta = points_delta(as_table(player.points))
	if not delta then
		return nil
	end
	local rank = as_table(player.rank)
	return {
		name = tostring(player.displayName or ""),
		points_before = round(before),
		points_after = round(after),
		delta = delta,
		rank_before = tostring(rank.before or ""),
		rank_after = tostring(rank.after or ""),
		change = tostring(rank.change or ""),
	}
end

function LiveProtocol:parse_ranks(msg)
	local catalog = type(msg) == "table" and msg.ranks or nil
	if type(catalog) ~= "table" or type(catalog.ranks) ~= "table" then
		return nil
	end

	local list = {}
	for _, item in ipairs(catalog.ranks) do
		if type(item) == "table" and type(item.id) == "string" and item.id ~= "" then
			list[#list + 1] = {
				id = item.id,
				label = tostring(item.label or ""),
				order = tonumber(item.order) or -1,
				icon = tostring(item.icon or ""),
				hash = tostring(item.hash or ""),
			}
		end
	end

	return {
		version = tostring(catalog.version or ""),
		ranks = list,
	}
end

function LiveProtocol:parse_players(msg)
	local players = type(msg) == "table" and msg.players or nil
	if type(players) ~= "table" then
		return nil
	end

	local host = parse_player_slide(players.host)
	local guest = parse_player_slide(players.guest)
	if not host and not guest then
		return nil
	end
	return { host = host, guest = guest }
end

function LiveProtocol:parse_completed(msg)
	local match = tostring(msg.matchId or "")
	if match == "" then
		return nil
	end

	local score = as_table(msg.score)
	local rank = as_table(msg.rank)
	local before, after, delta = points_delta(as_table(msg.points))
	local players = self:parse_players(msg)
	local own = players and (msg.role == "host" and players.host or msg.role == "guest" and players.guest) or nil

	if not delta and own then
		before, after, delta = own.points_before, own.points_after, own.delta
	end

	local rank_before = rank.before or (own and own.rank_before)
	local rank_after = rank.after or (own and own.rank_after)

	return {
		match = match,
		role = msg.role == "host" and "host" or msg.role == "guest" and "guest" or nil,
		won = msg.won == true,
		score = {
			host = tonumber(score[1]) or 0,
			guest = tonumber(score[2]) or 0,
		},
		before = before,
		after = after,
		delta = delta,
		rank_before = rank_label(rank_before),
		rank_after = rank_label(rank_after),
		players = players,
	}
end

function LiveProtocol:parse_queue(msg)
	if type(msg) ~= "table" then
		return { since = "", character = "" }
	end
	return {
		since = tostring(msg.since or ""),
		character = tostring(msg.character or ""),
	}
end

function LiveProtocol:parse_offer(msg)
	local match = tostring(msg.matchId or "")
	if match == "" then
		return nil
	end

	local you = as_table(msg.you)
	local opponent = as_table(msg.opponent)
	return {
		match = match,
		role = msg.role == "host" and "host" or "guest",
		first_to = tonumber(msg.firstTo) or 0,
		you_accepted = you.accepted == true,
		you_character = tostring(you.character or ""),
		opponent = tostring(opponent.displayName or ""),
		opponent_rank = rank_label(opponent.rank),
	}
end

local kRoomLinks = {
	create = function(room)
		return launch_link.host_link(tostring(room.matchId or ""), tostring(room.token or ""), tostring(room.api or ""))
	end,
	join = function(room)
		return launch_link.guest_link(tostring(room.matchId or ""), tostring(room.token or ""), tostring(room.api or ""),
			tostring(room.lobbyId or ""), tostring(room.ownerSteamId or ""))
	end,
}

function LiveProtocol:room_link(msg)
	local build = kRoomLinks[msg.action]
	if not build then
		return nil
	end
	return (build(as_table(msg.room)))
end

function LiveProtocol:parse_game_points(msg)
	local match = tostring(msg.matchId or "")
	if match == "" then
		return nil
	end

	local before, after, delta = points_delta(as_table(msg.points))
	local players = self:parse_players(msg)
	local own = players and (msg.role == "host" and players.host or msg.role == "guest" and players.guest) or nil

	if not delta and own then
		before, after, delta = own.points_before, own.points_after, own.delta
	end

	if not delta and not players then
		return nil
	end

	local rank = as_table(msg.rank)
	local rank_before = rank.before or (own and own.rank_before)
	local rank_after = rank.after or (own and own.rank_after)

	return {
		match = match,
		role = msg.role == "host" and "host" or msg.role == "guest" and "guest" or nil,
		game = tonumber(msg.gameNumber) or 0,
		before = before,
		after = after,
		delta = delta,
		rank_before = rank_label(rank_before),
		rank_after = rank_label(rank_after),
		players = players,
	}
end

function LiveProtocol:is_final_error(code)
	return kFinalErrors[code] == true
end

function LiveProtocol:is_final_close(code)
	return kFinalCloseCodes[code] == true
end

return LiveProtocol
