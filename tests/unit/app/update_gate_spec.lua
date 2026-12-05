local t = require("tests.support.runner")
local FakeEnv = require("tests.support.fake_env")
local ImRelease = require("src.infra.im_release")
local UpdateGate = require("src.app.update_gate")
local UpdateNotice = require("src.presentation.update_notice")

local function build(env, current, opts)
	opts = opts or {}
	local release = ImRelease.new({ http = env.api.http, config = env.api.config, time = env.api.time, current_version = current })
	local rml = env.api.rml
	if opts.no_rml then
		rml = nil
	end
	local notice = UpdateNotice.new({
		rml = rml,
		language = env.api.language,
		set_clipboard = env.api.ui.set_clipboard,
	})
	local gate = UpdateGate.new({ release = release, notice = notice, time = env.api.time, toast = env.api.toast, log = env.api.log })
	return release, notice, gate
end

local function answer(env, version)
	env:respond_next_http(200, env:set_json("REL_" .. version, { { tag_name = "v" .. version, html_url = "https://github.com/z/im/" .. version } }))
end

t.suite("app/update_gate", function()
	t.test("runs right away when the IM is up to date", function()
		local env = FakeEnv.new()
		local release, _, gate = build(env, "1.0.3")
		release:refresh()
		answer(env, "1.0.3")
		local ran = 0
		gate:run("create", function() ran = ran + 1 end)
		t.assert_eq(ran, 1)
		t.assert_nil(env.rml_docs[1])
	end)

	t.test("shows the screen first and runs only on continue", function()
		local env = FakeEnv.new({ language = "pt" })
		local release, notice, gate = build(env, "1.0.2")
		release:refresh()
		answer(env, "1.0.3")

		local ran = 0
		gate:run("create", function() ran = ran + 1 end)
		t.assert_eq(ran, 0)
		local doc = env.rml_docs[1]
		t.assert_eq(doc.path, "ui/update_notice.rml")
		t.assert_true(doc.visible)
		t.assert_true(doc.interactive)
		t.assert_eq(doc.texts["#rw-upd-current"], "v1.0.2")
		t.assert_eq(doc.texts["#rw-upd-latest"], "v1.0.3")
		t.assert_eq(doc.texts["#rw-upd-title"], "Atualize o Improvement Mod")

		env:rml_fire(1, "#rw-upd-copy")
		t.assert_eq(env.ui_clipboard, "https://github.com/z/im/1.0.3")
		t.assert_true(doc.classes["#rw-upd-copy"]["rw-copied"])

		env:rml_fire(1, "#rw-upd-continue")
		t.assert_eq(ran, 1)
		t.assert_false(doc.visible)
		t.assert_false(notice:is_visible())

		gate:run("join", function() ran = ran + 1 end)
		t.assert_eq(ran, 2)
		t.assert_false(doc.visible)

		env:advance(16 * 60 * 1000)
		gate:run("create", function() ran = ran + 1 end)
		t.assert_eq(ran, 2)
		t.assert_true(doc.visible)
	end)

	t.test("closing the screen drops the action", function()
		local env = FakeEnv.new()
		local release, _, gate = build(env, "1.0.2")
		release:refresh()
		answer(env, "1.0.3")
		local ran = 0
		gate:run("accept", function() ran = ran + 1 end)
		env:rml_fire(1, "#rw-upd-close")
		t.assert_eq(ran, 0)
		t.assert_false(env.rml_docs[1].visible)
	end)

	t.test("waits for the first answer, then decides", function()
		local env = FakeEnv.new()
		local release, _, gate = build(env, "1.0.2")
		release:refresh()
		local ran = 0
		gate:run("create", function() ran = ran + 1 end)
		gate:on_frame()
		t.assert_eq(ran, 0)
		answer(env, "1.0.3")
		gate:on_frame()
		t.assert_eq(ran, 0)
		t.assert_true(env.rml_docs[1].visible)
	end)

	t.test("gives up waiting after a few seconds without an answer", function()
		local env = FakeEnv.new()
		local release, _, gate = build(env, "1.0.2")
		release:refresh()
		local ran = 0
		gate:run("create", function() ran = ran + 1 end)
		env:advance(4000)
		gate:on_frame()
		t.assert_eq(ran, 1)
	end)

	t.test("falls back to a toast without RmlUi", function()
		local env = FakeEnv.new()
		local release, _, gate = build(env, "1.0.2", { no_rml = true })
		release:refresh()
		answer(env, "1.0.3")
		local ran = 0
		gate:run("create", function() ran = ran + 1 end)
		t.assert_eq(ran, 1)
		t.assert_eq(env.toasts[#env.toasts].kind, "warning")
		t.assert_contains(env.toasts[#env.toasts].text, "1.0.3")
	end)

	t.test("a newer action replaces the one waiting for the answer, with a log", function()
		-- Arrange
		local env = FakeEnv.new()
		local release, _, gate = build(env, "1.0.3")
		release:refresh()
		local first, second = 0, 0

		-- Act
		gate:run("create", function() first = first + 1 end)
		gate:run("accept", function() second = second + 1 end)
		answer(env, "1.0.3")
		gate:on_frame()

		-- Assert
		t.assert_eq(first, 0)
		t.assert_eq(second, 1)
		t.assert_contains(env.logs[#env.logs], "create")
	end)

	t.test("a newer action replaces the one on the open screen, with a log", function()
		-- Arrange
		local env = FakeEnv.new()
		local release, _, gate = build(env, "1.0.2")
		release:refresh()
		answer(env, "1.0.3")
		local first, second = 0, 0
		gate:run("create", function() first = first + 1 end)

		-- Act
		gate:run("accept", function() second = second + 1 end)
		env:rml_fire(1, "#rw-upd-continue")

		-- Assert
		t.assert_eq(first, 0)
		t.assert_eq(second, 1)
		local replaced = false
		for _, line in ipairs(env.logs) do
			replaced = replaced or (line:find("create", 1, true) ~= nil and line:find("replac", 1, true) ~= nil)
		end
		t.assert_true(replaced)
	end)
end)
