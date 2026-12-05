package.path = "./?.lua;./?/init.lua;" .. package.path

local runner = require("tests.support.runner")

local specs = {
	"tests.unit.core.class_spec",
	"tests.unit.core.cooldown_spec",
	"tests.unit.core.state_machine_spec",
	"tests.unit.domain.launch_link_spec",
	"tests.unit.domain.im_version_spec",
	"tests.unit.domain.live_protocol_spec",
	"tests.unit.domain.manifest_spec",
	"tests.unit.domain.protocol_spec",
	"tests.unit.domain.score_tracker_spec",
	"tests.unit.infra.http_client_spec",
	"tests.unit.infra.im_release_spec",
	"tests.unit.infra.launch_watcher_spec",
	"tests.unit.infra.live_link_spec",
	"tests.unit.infra.match_sound_spec",
	"tests.unit.infra.match_sound_settings_spec",
	"tests.unit.infra.presence_spec",
	"tests.unit.infra.rank_catalog_spec",
	"tests.unit.infra.room_creator_spec",
	"tests.unit.infra.room_flow_spec",
	"tests.unit.app.replay_viewer_spec",
	"tests.unit.app.match_alert_spec",
	"tests.unit.app.matchmaking_spec",
	"tests.unit.app.session_spec",
	"tests.unit.app.session_points_spec",
	"tests.unit.app.update_gate_spec",
	"tests.unit.presentation.hud_spec",
	"tests.unit.presentation.rank_slide_spec",
	"tests.unit.presentation.sound_picker_spec",
	"tests.unit.presentation.window_spec",
	"tests.integration.bootstrap_spec",
}

for _, spec in ipairs(specs) do
	require(spec)
end

local code = runner.run()
if code ~= 0 then
	os.exit(code)
end
