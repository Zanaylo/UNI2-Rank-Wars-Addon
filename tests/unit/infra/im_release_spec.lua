local t = require("tests.support.runner")
local FakeEnv = require("tests.support.fake_env")
local ImRelease = require("src.infra.im_release")

local function new_release(env, current, core_update)
	return ImRelease.new({
		http = env.api.http,
		config = env.api.config,
		time = env.api.time,
		log = env.api.log,
		current_version = current,
		core_update = core_update,
	})
end

local function core_state(fields)
	local state = { current = "1.0.2", enabled = true, checking = false, answered = false, newer = false, latest = "", url = "" }
	for key, value in pairs(fields or {}) do
		state[key] = value
	end
	return state
end

t.suite("infra/im_release", function()
	t.test("asks GitHub and flags an outdated IM", function()
		local env = FakeEnv.new()
		local release = new_release(env, "1.0.2")
		t.assert_true(release:refresh())
		t.assert_false(release:refresh())
		t.assert_true(release:is_pending())
		t.assert_false(release:is_known())

		local req = env:respond_next_http(200, env:set_json("REL", {
			tag_name = "v1.0.3", html_url = "https://github.com/Zanaylo/UNI2-Improvement-Mod/releases/tag/v1.0.3",
		}))
		t.assert_eq(req.method, "GET")
		t.assert_contains(req.url, "api.github.com/repos/Zanaylo/UNI2-Improvement-Mod/releases/latest")
		t.assert_false(release:is_pending())
		t.assert_true(release:is_outdated())
		local info = release:info()
		t.assert_eq(info.current, "1.0.2")
		t.assert_eq(info.latest, "1.0.3")
		t.assert_eq(info.page, "https://github.com/Zanaylo/UNI2-Improvement-Mod/releases/tag/v1.0.3")
		t.assert_eq(env.config_store["RankWars.ImLatestVersion"], "1.0.3")
	end)

	t.test("is not outdated on the latest or a newer dev build", function()
		local env = FakeEnv.new()
		local release = new_release(env, "1.0.3")
		release:refresh()
		env:respond_next_http(200, env:set_json("REL2", { tag_name = "v1.0.3" }))
		t.assert_false(release:is_outdated())

		local dev = new_release(env, "1.1.0")
		t.assert_true(dev:is_known())
		t.assert_false(dev:is_outdated())
	end)

	t.test("uses the cached answer at start and retries later after a failure", function()
		local env = FakeEnv.new()
		env.config_store["RankWars.ImLatestVersion"] = "1.0.5"
		local release = new_release(env, "1.0.2")
		t.assert_true(release:is_known())
		t.assert_true(release:is_outdated())

		release:on_frame()
		env:respond_next_http(500, "", "server error")
		t.assert_true(release:is_outdated())
		release:on_frame()
		t.assert_eq(#env.http_queue, 0)
		env:advance(10 * 60 * 1000)
		release:on_frame()
		t.assert_eq(#env.http_queue, 1)
	end)

	t.test("takes the core's answer instead of asking GitHub", function()
		-- Arrange
		local env = FakeEnv.new()
		local state = core_state({ checking = true })
		local release = new_release(env, "1.0.2", function() return state end)

		-- Act
		local asked = release:refresh()
		release:on_frame()

		-- Assert
		t.assert_false(asked)
		t.assert_eq(#env.http_queue, 0)
		t.assert_true(release:is_pending())
		t.assert_false(release:is_known())

		state = core_state({ answered = true, newer = true, latest = "v1.0.5", url = "https://github.com/Zanaylo/UNI2-Improvement-Mod/releases/tag/v1.0.5" })
		env:advance(1000)
		release:on_frame()
		t.assert_false(release:is_pending())
		t.assert_true(release:is_outdated())
		t.assert_eq(release:info().latest, "1.0.5")
		t.assert_eq(release:info().page, "https://github.com/Zanaylo/UNI2-Improvement-Mod/releases/tag/v1.0.5")
		t.assert_eq(env.config_store["RankWars.ImLatestVersion"], "1.0.5")
	end)

	t.test("stops waiting when the core check fails", function()
		-- Arrange
		local env = FakeEnv.new()
		local release = new_release(env, "1.0.2", function() return core_state({ answered = true }) end)

		-- Act
		release:on_frame()

		-- Assert
		t.assert_false(release:is_pending())
		t.assert_false(release:is_known())
		t.assert_false(release:is_outdated())
		t.assert_eq(#env.http_queue, 0)
	end)

	t.test("asks GitHub itself when the player turned the core check off", function()
		-- Arrange
		local env = FakeEnv.new()
		local release = new_release(env, "1.0.2", function() return core_state({ enabled = false }) end)

		-- Act
		local asked = release:refresh()

		-- Assert
		t.assert_true(asked)
		t.assert_eq(#env.http_queue, 1)
	end)

	t.test("reads the core at most once a second", function()
		-- Arrange
		local env = FakeEnv.new()
		local calls = 0
		local release = new_release(env, "1.0.2", function()
			calls = calls + 1
			return core_state({ answered = true, latest = "1.0.2" })
		end)

		-- Act
		release:on_frame()
		release:on_frame()
		release:on_frame()

		-- Assert
		t.assert_eq(calls, 1)
		env:advance(1000)
		release:on_frame()
		t.assert_eq(calls, 2)
	end)
end)
