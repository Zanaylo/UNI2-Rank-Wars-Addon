local t = require("tests.support.runner")
local FakeEnv = require("tests.support.fake_env")
local ImRelease = require("src.infra.im_release")

local function new_release(env, current)
	return ImRelease.new({
		http = env.api.http,
		config = env.api.config,
		time = env.api.time,
		log = env.api.log,
		current_version = current,
	})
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
			{ tag_name = "v1.0.3", html_url = "https://github.com/Zanaylo/UNI2-Improvement-Mod/releases/tag/v1.0.3" },
		}))
		t.assert_eq(req.method, "GET")
		t.assert_contains(req.url, "api.github.com/repos/Zanaylo/UNI2-Improvement-Mod/releases")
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
		env:respond_next_http(200, env:set_json("REL2", { { tag_name = "v1.0.3" } }))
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
end)
