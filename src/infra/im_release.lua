local class = require("src.core.class")
local ImVersion = require("src.domain.im_version")

local ImRelease = class()

local kLatestUrl = "https://api.github.com/repos/Zanaylo/UNI2-Improvement-Mod/releases/latest"
local kReleasesPage = "https://github.com/Zanaylo/UNI2-Improvement-Mod/releases/latest"
local kRefreshMs = 6 * 60 * 60 * 1000
local kRetryMs = 10 * 60 * 1000
local kCorePollMs = 1000
local kSection = "RankWars"
local kVersionKey = "ImLatestVersion"
local kPageKey = "ImLatestPage"

function ImRelease:init(deps)
	self.http = deps.http
	self.config = deps.config
	self.time = deps.time
	self.log = deps.log
	self.current = deps.current_version
	self.core_update = deps.core_update
	self.core = nil
	self.next_core_poll = 0
	self.latest = nil
	self.page = kReleasesPage
	self.pending = false
	self.next_check = 0
	self:read_cache()
end

function ImRelease:read_cache()
	if not self.config or not self.config.get_string then
		return
	end
	local version = ImVersion.clean(self.config.get_string(kSection, kVersionKey, "") or "")
	if not version then
		return
	end
	self.latest = version
	local page = self.config.get_string(kSection, kPageKey, "") or ""
	if page:sub(1, 8) == "https://" then
		self.page = page
	end
end

function ImRelease:save_cache()
	if not self.config or not self.config.set_string then
		return
	end
	self.config.set_string(kSection, kVersionKey, self.latest or "")
	self.config.set_string(kSection, kPageKey, self.page or "")
end

function ImRelease:current_version()
	return ImVersion.clean(self.current) or tostring(self.current or "?")
end

function ImRelease:core_state()
	if not self.core_update then
		return nil
	end
	local state = self.core_update()
	if type(state) ~= "table" or state.enabled ~= true then
		return nil
	end
	return state
end

function ImRelease:poll_core()
	if self.time() < self.next_core_poll then
		return self.core
	end
	self.next_core_poll = self.time() + kCorePollMs
	self.core = self:core_state()
	if self.core then
		self:take_core(self.core)
	end
	return self.core
end

function ImRelease:take_core(state)
	local version = ImVersion.clean(state.latest)
	if not version or version == self.latest then
		return
	end
	self.latest = version
	self.page = type(state.url) == "string" and state.url:sub(1, 8) == "https://" and state.url or kReleasesPage
	self:save_cache()
	if self.log then
		self.log(string.format("IM update check (core): latest %s, running %s", self.latest, self:current_version()))
	end
end

function ImRelease:is_pending()
	local state = self:poll_core()
	if state then
		return state.answered ~= true
	end
	return self.pending
end

function ImRelease:is_known()
	return self.latest ~= nil
end

function ImRelease:is_outdated()
	local cmp = ImVersion.compare(self.current, self.latest)
	return cmp ~= nil and cmp < 0
end

function ImRelease:info()
	return { current = self:current_version(), latest = self.latest, page = self.page }
end

function ImRelease:refresh()
	if self.pending or not self.http or not self.http.request or self:poll_core() then
		return false
	end
	self.pending = true
	self.http.request({
		method = "GET",
		url = kLatestUrl,
		headers = {
			["Accept"] = "application/vnd.github+json",
			["User-Agent"] = "UNI2-Rank-Wars-Addon",
		},
	}, function(res)
		self:on_answer(res)
	end)
	return true
end

function ImRelease:on_answer(res)
	self.pending = false
	local now = self.time()
	local release = nil
	if res and res.sent and res.status == 200 and self.http.json_decode then
		release = self.http.json_decode(res.body or "")
	end
	local best = ImVersion.latest_stable(type(release) == "table" and release.tag_name and { release } or release)
	if not best then
		self.next_check = now + kRetryMs
		if self.log then
			local reason = res and ((res.error ~= nil and res.error ~= "") and res.error or ("HTTP " .. tostring(res.status))) or "no answer"
			self.log("IM update check failed: " .. tostring(reason))
		end
		return
	end

	self.latest = best.version
	self.page = best.page or kReleasesPage
	self.next_check = now + kRefreshMs
	self:save_cache()
	if self.log then
		self.log(string.format("IM update check: latest %s, running %s", self.latest, self:current_version()))
	end
end

function ImRelease:on_frame()
	if self:poll_core() then
		return
	end
	if not self.pending and self.time() >= self.next_check then
		self:refresh()
	end
end

return ImRelease
