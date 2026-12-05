local t = require("tests.support.runner")
local FakeEnv = require("tests.support.fake_env")
local LiveProtocol = require("src.domain.live_protocol")
local LiveLink = require("src.infra.live_link")

local function create_link(env, ws)
	return LiveLink.new({
		ws = ws,
		steam = env.api.steam,
		time = env.api.time,
		log = env.api.log,
		config = env.api.config,
		toast = env.api.toast,
		protocol = LiveProtocol.new(env.api.http),
		version = "Rank Wars 1.0.3",
	})
end

local function welcome(env, id)
	env:ws_message(id, "WELCOME", { type = "welcome", player = { displayName = "Yuko", rank = "CP" }, state = "idle" })
end

t.suite("infra/live_link", function()
	local env
	local link

	t.before_each(function()
		env = FakeEnv.new()
		link = create_link(env, env.api.ws)
	end)

	t.test("does nothing when the core has no WebSocket", function()
		local bare = create_link(env, nil)

		bare:on_frame()

		t.assert_eq(bare:state(), "unsupported")
		t.assert_nil(env:last_socket())
	end)

	t.test("waits for Steam before connecting", function()
		env.steam_id = "0"

		link:on_frame()

		t.assert_eq(link:state(), "idle")
		t.assert_nil(env:last_socket())
	end)

	t.test("connects to the default API and says hello when the socket opens", function()
		link:on_frame()
		local socket, id = env:last_socket()

		t.assert_eq(socket.url, "wss://rankwars.unibr.org/api/im/v1/ws")
		t.assert_eq(link:state(), "connecting")

		env:ws_emit(id, { type = "open" })

		t.assert_eq(link:state(), "greeting")
		t.assert_contains(socket.sent[1], '"type":"hello"')
		t.assert_contains(socket.sent[1], '"steamId":"76561198000000001"')
		t.assert_contains(socket.sent[1], '"version":"Rank Wars 1.0.3"')
	end)

	t.test("the configured API wins over the default", function()
		env.config_store["RankWars.Api"] = "http://localhost:3000"

		link:on_frame()

		t.assert_eq(env:last_socket().url, "ws://localhost:3000/api/im/v1/ws")
	end)

	t.test("welcome makes the link ready and names the player", function()
		link:on_frame()
		local _, id = env:last_socket()
		env:ws_emit(id, { type = "open" })

		welcome(env, id)

		t.assert_eq(link:state(), "ready")
		t.assert_eq(link:player().name, "Yuko")
		t.assert_eq(link:player().rank, "C+")
	end)

	t.test("hands server messages to the listener of their type", function()
		local received = nil
		link:on("match.completed", function(msg)
			received = msg
		end)
		link:on_frame()
		local _, id = env:last_socket()
		env:ws_emit(id, { type = "open" })
		welcome(env, id)

		env:ws_message(id, "DONE", { type = "match.completed", matchId = "M1" })

		t.assert_eq(received.matchId, "M1")
	end)

	t.test("pings every 25 seconds while ready", function()
		link:on_frame()
		local socket, id = env:last_socket()
		env:ws_emit(id, { type = "open" })
		welcome(env, id)

		env.now_ms = env.now_ms + 24000
		link:on_frame()
		t.assert_eq(#socket.sent, 1)

		env.now_ms = env.now_ms + 1000
		link:on_frame()
		t.assert_eq(socket.sent[2], '{"type":"ping"}')
	end)

	t.test("drops a silent connection after 70 seconds and reconnects", function()
		link:on_frame()
		local first, id = env:last_socket()
		env:ws_emit(id, { type = "open" })
		welcome(env, id)
		env:ws_message(id, "PONG", { type = "pong" })

		env.now_ms = env.now_ms + 70000
		link:on_frame()

		t.assert_true(first.closed)
		t.assert_eq(link:state(), "idle")

		env.now_ms = env.now_ms + 1000
		link:on_frame()
		local _, second = env:last_socket()
		t.assert_eq(second, id + 1)
	end)

	t.test("reconnects after a dropped connection with growing waits", function()
		link:on_frame()
		local _, id = env:last_socket()
		env:ws_emit(id, { type = "closed", code = 0, reason = "receiving failed" })

		t.assert_eq(link:state(), "idle")
		env.now_ms = env.now_ms + 999
		link:on_frame()
		t.assert_eq(env.ws_next_id, id + 1)

		env.now_ms = env.now_ms + 1
		link:on_frame()
		local _, second = env:last_socket()
		env:ws_emit(second, { type = "closed", code = 1006, reason = "" })

		env.now_ms = env.now_ms + 1000
		link:on_frame()
		t.assert_eq(env.ws_next_id, second + 1)

		env.now_ms = env.now_ms + 1000
		link:on_frame()
		t.assert_eq(env.ws_next_id, second + 2)
	end)

	t.test("a player who is not on Rank Wars is not retried until woken", function()
		link:on_frame()
		local _, id = env:last_socket()
		env:ws_emit(id, { type = "open" })
		env:ws_message(id, "NL", { type = "error", code = "NOT_LINKED", message = "not linked" })
		env:ws_emit(id, { type = "closed", code = 4404, reason = "" })

		env.now_ms = env.now_ms + 60000
		link:on_frame()
		t.assert_eq(link:state(), "stopped")
		t.assert_eq(env.ws_next_id, id + 1)

		link:wake()
		link:on_frame()
		t.assert_eq(env.ws_next_id, id + 2)
	end)

	t.test("another connection taking over stops this one", function()
		link:on_frame()
		local _, id = env:last_socket()
		env:ws_emit(id, { type = "closed", code = 4409, reason = "" })

		t.assert_eq(link:state(), "stopped")
	end)

	t.test("a new API address reconnects there", function()
		link:on_frame()
		local first, id = env:last_socket()
		env:ws_emit(id, { type = "open" })

		link:set_api("https://other.example")
		link:on_frame()

		t.assert_true(first.closed)
		t.assert_eq(env:last_socket().url, "wss://other.example/api/im/v1/ws")

		link:set_api("https://other.example")
		t.assert_eq(env.ws_next_id, id + 2)
	end)

	t.test("a socket that cannot start is retried later", function()
		env.ws_connect_error = "bad address"

		link:on_frame()

		t.assert_eq(link:state(), "idle")
		t.assert_contains(env.logs[#env.logs], "bad address")

		env.ws_connect_error = nil
		env.now_ms = env.now_ms + 1000
		link:on_frame()
		t.assert_eq(link:state(), "connecting")
	end)

	t.test("send goes out only once the server said welcome", function()
		link:on_frame()
		local socket, id = env:last_socket()
		env:ws_emit(id, { type = "open" })

		t.assert_false(link:send("EARLY"))

		welcome(env, id)
		t.assert_true(link:send("LATE"))
		t.assert_eq(socket.sent[#socket.sent], "LATE")
	end)

	t.test("hello carries the saved token of this Steam account", function()
		env.config_store["RankWars.LiveToken_76561198000000001"] = "SAVED"
		link:on_frame()
		local socket, id = env:last_socket()

		env:ws_emit(id, { type = "open" })

		t.assert_contains(socket.sent[1], '"token":"SAVED"')
	end)

	t.test("a game without a token waits for the approval and keeps the new token", function()
		link:on_frame()
		local socket, id = env:last_socket()
		env:ws_emit(id, { type = "open" })
		t.assert_contains(socket.sent[1], '"token":""')

		env:ws_message(id, "PENDING", { type = "auth.pending", token = "NEW", expiresAt = "x" })

		t.assert_eq(link:state(), "pairing")
		t.assert_eq(env.config_store["RankWars.LiveToken_76561198000000001"], "NEW")
		t.assert_eq(link:auth_view().state, "pairing")
		t.assert_eq(#env.toasts, 1)
	end)

	t.test("keeps pinging while it waits for the approval, then welcome makes it ready", function()
		link:on_frame()
		local socket, id = env:last_socket()
		env:ws_emit(id, { type = "open" })
		env:ws_message(id, "PENDING", { type = "auth.pending", token = "NEW" })

		env.now_ms = env.now_ms + 25000
		link:on_frame()
		t.assert_eq(socket.sent[#socket.sent], '{"type":"ping"}')
		t.assert_eq(link:state(), "pairing")

		env:ws_message(id, "OK", { type = "auth.approved" })
		welcome(env, id)

		t.assert_eq(link:state(), "ready")
		t.assert_nil(link:auth_view())
	end)

	t.test("a declined game forgets its token and stops until asked again", function()
		env.config_store["RankWars.LiveToken_76561198000000001"] = "OLD"
		link:on_frame()
		local _, id = env:last_socket()
		env:ws_emit(id, { type = "open" })

		env:ws_message(id, "DENIED", { type = "error", code = "PAIRING_DENIED", message = "no" })
		env:ws_emit(id, { type = "closed", code = 4403, reason = "pairing denied" })

		t.assert_eq(link:state(), "stopped")
		t.assert_eq(env.config_store["RankWars.LiveToken_76561198000000001"], "")
		t.assert_eq(link:auth_view().state, "denied")

		env.now_ms = env.now_ms + 60000
		link:on_frame()
		t.assert_eq(env.ws_next_id, id + 1)

		link:restart()
		link:on_frame()
		t.assert_eq(env.ws_next_id, id + 2)
		t.assert_nil(link:auth_view())
	end)

	t.test("an expired request stops without asking again on its own", function()
		link:on_frame()
		local _, id = env:last_socket()
		env:ws_emit(id, { type = "open" })
		env:ws_message(id, "PENDING", { type = "auth.pending", token = "NEW" })

		env:ws_message(id, "EXP", { type = "error", code = "PAIRING_EXPIRED", message = "late" })
		env:ws_emit(id, { type = "closed", code = 4410, reason = "pairing expired" })

		t.assert_eq(link:state(), "stopped")
		t.assert_eq(link:auth_view().state, "expired")
		t.assert_eq(env.config_store["RankWars.LiveToken_76561198000000001"], "NEW")
	end)
end)
