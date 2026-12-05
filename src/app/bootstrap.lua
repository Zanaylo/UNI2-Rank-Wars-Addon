local launch_link = require("src.domain.launch_link")
local LiveProtocol = require("src.domain.live_protocol")
local manifest = require("src.domain.manifest")
local Protocol = require("src.domain.protocol")
local ScoreTracker = require("src.domain.score_tracker")
local HttpClient = require("src.infra.http_client")
local ImRelease = require("src.infra.im_release")
local LaunchWatcher = require("src.infra.launch_watcher")
local LiveLink = require("src.infra.live_link")
local MatchSound = require("src.infra.match_sound")
local MatchSoundSettings = require("src.infra.match_sound_settings")
local Presence = require("src.infra.presence")
local RankCatalog = require("src.infra.rank_catalog")
local RoomCreator = require("src.infra.room_creator")
local RoomFlow = require("src.infra.room_flow")
local MatchAlert = require("src.app.match_alert")
local Matchmaking = require("src.app.matchmaking")
local ReplayViewer = require("src.app.replay_viewer")
local Session = require("src.app.session")
local UpdateGate = require("src.app.update_gate")
local Hud = require("src.presentation.hud")
local RankSlide = require("src.presentation.rank_slide")
local UpdateNotice = require("src.presentation.update_notice")
local SoundPicker = require("src.presentation.sound_picker")
local Window = require("src.presentation.window")

local M = {}

local kWindowOptions = {
	summary = "Automated ranked matches, live score pips HUD and replay uploads.",
	width = 440,
	height = 400,
	min_width = 380,
	min_height = 280,
	max_width = 560,
	max_height = 680,
	open = false,
}

function M.build(env)
	local protocol = Protocol.new(env.http)
	local client_deps = {
		http = env.http,
		time = env.time,
		log = env.log,
		protocol = protocol,
	}

	local function client_factory(api_url, token, steam_id)
		return HttpClient.new(api_url, token, steam_id, client_deps)
	end

	local room_creator = RoomCreator.new({
		game = env.game,
		mem = env.mem,
		offsets = env.offsets,
		time = env.time,
		log = env.log,
		warn = env.warn,
	})

	local room_flow = RoomFlow.new({
		game = env.game,
		steam = env.steam,
		mem = env.mem,
		offsets = env.offsets,
		time = env.time,
		log = env.log,
		warn = env.warn,
		room_creator = room_creator,
	})

	local replay_viewer = ReplayViewer.new({
		game = env.game,
		replay = env.replay,
		fs = env.fs,
		offsets = env.offsets,
		toast = env.toast,
		log = env.log,
		ui = env.ui,
		protocol = protocol,
		client_factory = client_factory,
		room_flow = room_flow,
	})

	local launch_watcher = LaunchWatcher.new({
		steam = env.steam,
		config = env.config,
		time = env.time,
		launch_link = launch_link,
	})

	local addon_version = manifest.read_version(env.fs)
	local live_protocol = LiveProtocol.new(env.http)
	local live_link = LiveLink.new({
		ws = env.ws,
		steam = env.steam,
		time = env.time,
		log = env.log,
		config = env.config,
		toast = env.toast,
		protocol = live_protocol,
		version = string.format("IM %s / Rank Wars %s", env.version(), addon_version),
	})

	local rank_catalog = RankCatalog.new({
		http = env.http,
		fs = env.fs,
	})
	live_link:on("welcome", function(msg)
		local ranks = live_protocol:parse_ranks(msg)
		if ranks then
			rank_catalog:set(ranks)
		end
	end)

	local rank_slide = RankSlide.new({
		rml = env.rml,
		clock = env.clock,
		language = env.language,
		catalog = rank_catalog,
		warn = env.warn,
	})

	local im_release = ImRelease.new({
		http = env.http,
		config = env.config,
		time = env.time,
		log = env.log,
		current_version = env.version(),
		core_update = env.im_update,
	})
	local update_notice = UpdateNotice.new({
		rml = env.rml,
		language = env.language,
		set_clipboard = env.ui and env.ui.set_clipboard,
		warn = env.warn,
	})
	local update_gate = UpdateGate.new({
		release = im_release,
		notice = update_notice,
		time = env.time,
		toast = env.toast,
		log = env.log,
	})

	local presence = Presence.new(env.steam)
	local tracker = ScoreTracker.new(env.time)

	local session = Session.new({
		game = env.game,
		steam = env.steam,
		mem = env.mem,
		offsets = env.offsets,
		replay = env.replay,
		fs = env.fs,
		config = env.config,
		ui = env.ui,
		time = env.time,
		log = env.log,
		warn = env.warn,
		toast = env.toast,
		launch_link = launch_link,
		protocol = protocol,
		client_factory = client_factory,
		replay_viewer = replay_viewer,
		room_flow = room_flow,
		presence = presence,
		score_tracker = tracker,
		launch_watcher = launch_watcher,
		live_link = live_link,
		live_protocol = live_protocol,
		rank_slide = rank_slide,
		update_gate = update_gate,
	})

	local sound_settings = MatchSoundSettings.new(env.config)
	local match_sound = MatchSound.new({ fs = env.fs, sound = env.sound })
	local match_alert = MatchAlert.new({
		settings = sound_settings,
		player = match_sound,
		warn = env.warn,
	})
	local sound_picker = SoundPicker.new({
		fs = env.fs,
		extensions = match_sound:supported_extensions(),
		on_chosen = function(path)
			match_alert:choose(path)
		end,
	})

	local matchmaking = Matchmaking.new({
		live_link = live_link,
		protocol = live_protocol,
		toast = env.toast,
		ui = env.ui,
		log = env.log,
		time = env.time,
		match_alert = match_alert,
		has_match = function(match_id)
			return session:is_current_match(match_id)
		end,
		has_live_match = function()
			return session:is_live()
		end,
		take_link = function(link)
			session:take_link(link, nil)
		end,
		update_gate = update_gate,
	})
	matchmaking:attach()

	local hud = Hud.new({
		game = env.game,
		draw = env.draw,
		config = env.config,
		has_slide = function()
			return rank_slide:is_supported()
		end,
	})

	local window = Window.new(session, hud, {
		replay_viewer = replay_viewer,
		matchmaking = matchmaking,
		match_alert = match_alert,
		sound_settings = sound_settings,
		sound_picker = sound_picker,
		rank_slide = rank_slide,
		live_link = live_link,
		ui = env.ui,
		image = env.image,
		fs = env.fs,
		config = env.config,
		clock = env.clock,
		version = addon_version,
	})

	return {
		protocol = protocol,
		client_factory = client_factory,
		room_creator = room_creator,
		room_flow = room_flow,
		replay_viewer = replay_viewer,
		launch_watcher = launch_watcher,
		live_link = live_link,
		rank_catalog = rank_catalog,
		rank_slide = rank_slide,
		im_release = im_release,
		update_notice = update_notice,
		update_gate = update_gate,
		match_alert = match_alert,
		sound_settings = sound_settings,
		sound_picker = sound_picker,
		matchmaking = matchmaking,
		presence = presence,
		tracker = tracker,
		session = session,
		hud = hud,
		window = window,
	}
end

function M.start(env)
	local app = M.build(env)

	local function scoreboard()
		return app.session:scoreboard()
	end

	env.ui.register_window("rank_wars", "Rank Wars", kWindowOptions, function()
		app.window:draw()
	end)

	app.im_release:refresh()
	app.session:initialize()

	env.on("frame", function()
		app.im_release:on_frame()
		app.update_gate:on_frame()
		app.session:on_frame()
		app.live_link:on_frame()
		app.sound_picker:on_frame()
		app.rank_slide:on_frame()
	end)

	env.on("shutdown", function()
		app.rank_slide:shutdown()
		app.update_notice:shutdown()
	end)

	env.on("hud", function()
		app.hud:draw(scoreboard)
	end)

	env.on("game_started", function()
		app.session:on_game_started()
	end)

	env.on("game_ended", function(report)
		app.session:on_game_ended(report)
	end)

	env.on("network_menu_opened", function(mode)
		app.room_creator:on_network_menu_opened(mode)
	end)

	env.on("player_match_result", function(root_addr, result)
		app.room_creator:on_player_match_result(root_addr, result)
	end)

	env.log("Rank Wars Lua add-on initialized")
	return app
end

return M
