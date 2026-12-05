local t = require("tests.support.runner")
local FakeEnv = require("tests.support.fake_env")
local LiveProtocol = require("src.domain.live_protocol")

t.suite("domain/live_protocol", function()
	local env
	local protocol

	t.before_each(function()
		env = FakeEnv.new()
		protocol = LiveProtocol.new(env.api.http)
	end)

	t.test("socket_url turns the API address into the WebSocket address", function()
		t.assert_eq(LiveProtocol.socket_url("https://rankwars.unibr.org"), "wss://rankwars.unibr.org/api/im/v1/ws")
		t.assert_eq(LiveProtocol.socket_url("http://localhost:3000/"), "ws://localhost:3000/api/im/v1/ws")
		t.assert_nil(LiveProtocol.socket_url("ftp://rw.gg"))
		t.assert_nil(LiveProtocol.socket_url(""))
	end)

	t.test("hello, ping, and state carry the documented fields", function()
		t.assert_eq(protocol:hello("76561198000000001", "RankWars 1.0.3"), '{"steamId":"76561198000000001","token":"","type":"hello","version":"RankWars 1.0.3"}')
		t.assert_eq(protocol:hello("76561198000000001", "RankWars 1.0.3", "TKN"), '{"steamId":"76561198000000001","token":"TKN","type":"hello","version":"RankWars 1.0.3"}')
		t.assert_eq(protocol:ping(), '{"type":"ping"}')
		t.assert_eq(protocol:state(), '{"type":"state"}')
	end)

	t.test("parse_queue reads the queue searching fields", function()
		local q = protocol:parse_queue({ type = "queue.searching", since = "2026-11-28T20:14:03.000Z", character = "hyde" })
		t.assert_eq(q.since, "2026-11-28T20:14:03.000Z")
		t.assert_eq(q.character, "hyde")

		local empty = protocol:parse_queue(nil)
		t.assert_eq(empty.since, "")
		t.assert_eq(empty.character, "")
	end)

	t.test("decode returns only objects with a type", function()
		env:set_json("W", { type = "welcome", state = "idle" })
		env:set_json("NO_TYPE", { state = "idle" })

		t.assert_eq(protocol:decode("W").type, "welcome")
		t.assert_nil(protocol:decode("NO_TYPE"))
		t.assert_nil(protocol:decode("garbage"))
	end)

	t.test("parse_completed reads the set result and the points delta", function()
		local msg = {
			type = "match.completed",
			matchId = "M1",
			won = true,
			score = { 3, 1 },
			points = { before = 1428, after = 1451 },
			rank = { before = "BP", after = "AP" },
		}

		local result = protocol:parse_completed(msg)

		t.assert_eq(result.match, "M1")
		t.assert_true(result.won)
		t.assert_eq(result.score.host, 3)
		t.assert_eq(result.score.guest, 1)
		t.assert_eq(result.before, 1428)
		t.assert_eq(result.after, 1451)
		t.assert_eq(result.delta, 23)
		t.assert_eq(result.rank_before, "B+")
		t.assert_eq(result.rank_after, "A+")
	end)

	t.test("parse_completed leaves the delta out when the points are null", function()
		local result = protocol:parse_completed({ type = "match.completed", matchId = "M2", won = false })

		t.assert_eq(result.match, "M2")
		t.assert_false(result.won)
		t.assert_nil(result.delta)
		t.assert_eq(result.rank_before, "")
		t.assert_eq(result.score.host, 0)
	end)

	t.test("parse_completed refuses a message without a match", function()
		t.assert_nil(protocol:parse_completed({ type = "match.completed" }))
	end)

	t.test("parse_welcome reads the player name and rank", function()
		local player = protocol:parse_welcome({ type = "welcome", player = { displayName = "Yuko", rank = "CP" } })

		t.assert_eq(player.name, "Yuko")
		t.assert_eq(player.rank, "C+")
		t.assert_eq(protocol:parse_welcome({ type = "welcome" }).name, "")
	end)

	t.test("format_points signs the delta and rounds it", function()
		t.assert_eq(LiveProtocol.format_points(23), "+23")
		t.assert_eq(LiveProtocol.format_points(-18.4), "-18")
		t.assert_eq(LiveProtocol.format_points(0), "+0")
		t.assert_eq(LiveProtocol.format_points(2.5), "+3")
	end)

	t.test("is_final tells the errors and close codes that must not reconnect", function()
		t.assert_true(protocol:is_final_error("NOT_LINKED"))
		t.assert_true(protocol:is_final_error("REPLACED"))
		t.assert_false(protocol:is_final_error("RATE_LIMITED"))
		t.assert_true(protocol:is_final_close(4404))
		t.assert_true(protocol:is_final_close(4409))
		t.assert_false(protocol:is_final_close(4429))
		t.assert_false(protocol:is_final_close(0))
	end)

	t.test("accept and decline name the match", function()
		t.assert_eq(protocol:accept("M1"), '{"matchId":"M1","type":"accept"}')
		t.assert_eq(protocol:decline("M1"), '{"matchId":"M1","type":"decline"}')
	end)

	t.test("parse_offer reads the found match and the opponent", function()
		local offer = protocol:parse_offer({
			type = "match.found",
			matchId = "M1",
			role = "guest",
			firstTo = 2,
			you = { character = "hyde", accepted = true },
			opponent = { displayName = "KozuP", rank = "BP", character = "seth" },
		})

		t.assert_eq(offer.match, "M1")
		t.assert_eq(offer.role, "guest")
		t.assert_eq(offer.first_to, 2)
		t.assert_true(offer.you_accepted)
		t.assert_eq(offer.opponent, "KozuP")
		t.assert_eq(offer.opponent_rank, "B+")
		t.assert_nil(protocol:parse_offer({ type = "match.found" }))
	end)

	t.test("room_link turns match.ready and room.ready into match links", function()
		local host = protocol:room_link({
			type = "match.ready",
			action = "create",
			room = { api = "https://rw.gg", matchId = "M1", token = "rwh_1" },
		})
		local guest = protocol:room_link({
			type = "room.ready",
			action = "join",
			room = { api = "https://rw.gg", matchId = "M1", token = "rwg_1", lobbyId = "109775243743759045", ownerSteamId = "76561198051957497" },
		})

		t.assert_eq(host.action, "create")
		t.assert_eq(host.token, "rwh_1")
		t.assert_eq(guest.action, "join")
		t.assert_eq(guest.lobby, "109775243743759045")
		t.assert_eq(guest.owner, "76561198051957497")
		t.assert_nil(protocol:room_link({ type = "match.ready", action = "wait" }))
		t.assert_nil(protocol:room_link({ type = "room.ready", action = "none" }))
		t.assert_nil(protocol:room_link({ type = "room.ready", action = "join", room = { api = "https://rw.gg", matchId = "M1", token = "T" } }))
	end)

	t.test("parse_game_points reads the points of one game when the server sends them", function()
		local result = protocol:parse_game_points({
			type = "game.reported",
			matchId = "M1",
			gameNumber = 2,
			points = { before = 1440, after = 1428 },
			rank = { before = "BP", after = "BP" },
		})

		t.assert_eq(result.match, "M1")
		t.assert_eq(result.game, 2)
		t.assert_eq(result.delta, -12)
		t.assert_eq(result.rank_after, "B+")
		t.assert_nil(protocol:parse_game_points({ type = "game.reported", matchId = "M1", gameNumber = 2 }))
	end)

	t.test("parse_ranks reads the catalog sent on welcome", function()
		local catalog = protocol:parse_ranks({
			type = "welcome",
			ranks = {
				version = "82bca3a2e023",
				ranks = {
					{ id = "CP", label = "C+", order = 1, icon = "https://rw.gg/cp.png", hash = "h1" },
				},
			},
		})

		t.assert_eq(catalog.version, "82bca3a2e023")
		t.assert_eq(#catalog.ranks, 1)
		t.assert_eq(catalog.ranks[1].id, "CP")
		t.assert_eq(catalog.ranks[1].label, "C+")
		t.assert_eq(catalog.ranks[1].order, 1)
		t.assert_eq(catalog.ranks[1].hash, "h1")
		t.assert_nil(protocol:parse_ranks({ type = "welcome" }))
	end)

	t.test("parse_game_points reads both players for the post-game slide", function()
		local result = protocol:parse_game_points({
			type = "game.reported",
			matchId = "M1",
			role = "guest",
			gameNumber = 2,
			players = {
				host = {
					displayName = "MILDAS",
					points = { before = 1611, after = 1618 },
					rank = { before = "A", after = "A", change = "none" },
				},
				guest = {
					displayName = "Primo Zanaylo",
					points = { before = 1229, after = 1224 },
					rank = { before = "CP", after = "C", change = "demote" },
				},
			},
		})

		t.assert_eq(result.delta, -5)
		t.assert_eq(result.rank_before, "C+")
		t.assert_eq(result.rank_after, "C")
		t.assert_eq(result.players.host.name, "MILDAS")
		t.assert_eq(result.players.host.points_after, 1618)
		t.assert_eq(result.players.guest.name, "Primo Zanaylo")
		t.assert_eq(result.players.guest.change, "demote")
	end)
end)
