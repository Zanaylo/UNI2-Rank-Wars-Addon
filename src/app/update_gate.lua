local class = require("src.core.class")

local UpdateGate = class()

local kWaitMs = 4000
local kGraceMs = 15 * 60 * 1000
local kToastTitle = "Rank Wars"

function UpdateGate:init(deps)
	self.release = deps.release
	self.notice = deps.notice
	self.time = deps.time
	self.toast = deps.toast
	self.log = deps.log
	self.queued = nil
	self.asking = nil
	self.grace_until = -1
end

function UpdateGate:note_replaced(label, replaced)
	if self.log then
		self.log(string.format("IM update check: %s replaced %s", tostring(label), tostring(replaced)))
	end
end

function UpdateGate:waiting_answer()
	return self.release:is_pending() and not self.release:is_known()
end

function UpdateGate:run(label, fn)
	if not self.release then
		fn()
		return
	end
	if self:waiting_answer() then
		if self.queued then
			self:note_replaced(label, self.queued.label)
		end
		self.queued = { label = label, fn = fn, deadline = self.time() + kWaitMs }
		return
	end
	self:decide(label, fn)
end

function UpdateGate:decide(label, fn)
	if not self.release:is_outdated() or self.time() < self.grace_until then
		fn()
		return
	end

	local info = self.release:info()
	if self.log then
		self.log(string.format("IM %s is out (running %s): asking before %s", tostring(info.latest), tostring(info.current), label))
	end

	if self.asking and self.notice and self.notice:is_visible() then
		self:note_replaced(label, self.asking)
	end
	self.asking = label
	local shown = self.notice and self.notice:show(info, {
		on_continue = function()
			self.grace_until = self.time() + kGraceMs
			fn()
		end,
	})
	if shown then
		return
	end

	if self.toast then
		self.toast("warning", kToastTitle, string.format("UNI2 Improvement Mod %s is out (you have %s). Update it in UNI2ModLoader.", tostring(info.latest), tostring(info.current)))
	end
	fn()
end

function UpdateGate:on_frame()
	local queued = self.queued
	if not queued then
		return
	end
	if self:waiting_answer() and self.time() < queued.deadline then
		return
	end
	self.queued = nil
	self:decide(queued.label, queued.fn)
end

return UpdateGate
