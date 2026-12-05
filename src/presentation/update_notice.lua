local class = require("src.core.class")

local UpdateNotice = class()

local kDocumentPath = "ui/update_notice.rml"

local kTexts = {
	pt = {
		kicker = "ATUALIZAÇÃO DISPONÍVEL",
		title = "Atualize o Improvement Mod",
		current = "SEU IM",
		latest = "NOVA VERSÃO",
		body = "O Rank Wars é feito para a versão mais nova do UNI2 Improvement Mod. Com o IM desatualizado, a partida pode falhar ao criar a sala, enviar o placar ou subir os replays.",
		steps = "Feche o jogo, abra o UNI2ModLoader.exe e atualize o Improvement Mod. Depois é só abrir pelo link do Discord de novo.",
		close = "Entendi",
		copy = "Copiar link",
		copied = "Link copiado!",
		continue = "Continuar mesmo assim",
	},
	es = {
		kicker = "ACTUALIZACIÓN DISPONIBLE",
		title = "Actualiza el Improvement Mod",
		current = "TU IM",
		latest = "NUEVA VERSIÓN",
		body = "Rank Wars está hecho para la versión más nueva del UNI2 Improvement Mod. Con el IM desactualizado, la partida puede fallar al crear la sala, enviar el marcador o subir los replays.",
		steps = "Cierra el juego, abre UNI2ModLoader.exe y actualiza el Improvement Mod. Después vuelve a abrir desde el enlace de Discord.",
		close = "Entendido",
		copy = "Copiar enlace",
		copied = "¡Enlace copiado!",
		continue = "Continuar de todos modos",
	},
	en = {
		kicker = "UPDATE AVAILABLE",
		title = "Update the Improvement Mod",
		current = "YOUR IM",
		latest = "NEW VERSION",
		body = "Rank Wars is built for the newest UNI2 Improvement Mod. With an outdated IM the match may fail to create the room, report the score or upload the replays.",
		steps = "Close the game, open UNI2ModLoader.exe and update the Improvement Mod. Then open the match from the Discord link again.",
		close = "Got it",
		copy = "Copy link",
		copied = "Link copied!",
		continue = "Continue anyway",
	},
}

local kTextIds = {
	kicker = "#rw-upd-kicker",
	title = "#rw-upd-title",
	current = "#rw-upd-current-label",
	latest = "#rw-upd-latest-label",
	body = "#rw-upd-body",
	steps = "#rw-upd-steps",
	close = "#rw-upd-close",
	copy = "#rw-upd-copy",
	continue = "#rw-upd-continue",
}

function UpdateNotice:init(deps)
	self.rml = deps.rml
	self.language = deps.language
	self.set_clipboard = deps.set_clipboard
	self.warn = deps.warn
	self.doc = nil
	self.load_failed = false
	self.handlers = nil
	self.info = nil
end

function UpdateNotice:is_supported()
	return self.rml ~= nil and self.rml.load ~= nil and self.rml.on ~= nil
end

function UpdateNotice:texts()
	local lang = self.language and self.language() or "en"
	return kTexts[lang] or kTexts.en
end

function UpdateNotice:ensure_loaded()
	if not self:is_supported() or self.load_failed then
		return false
	end
	if self.doc then
		return true
	end

	local id, err = self.rml.load(kDocumentPath)
	if not id then
		self.load_failed = true
		if self.warn then
			self.warn("rank wars update notice: " .. tostring(err or "failed to load"))
		end
		return false
	end

	self.doc = id
	self.rml.on(id, "#rw-upd-close", "click", function()
		self:choose(false)
	end)
	self.rml.on(id, "#rw-upd-continue", "click", function()
		self:choose(true)
	end)
	self.rml.on(id, "#rw-upd-copy", "click", function()
		self:copy_link()
	end)
	return true
end

function UpdateNotice:show(info, handlers)
	if not self:ensure_loaded() then
		return false
	end

	self.info = info
	self.handlers = handlers or {}
	local rml, doc = self.rml, self.doc
	for key, selector in pairs(kTextIds) do
		rml.set_text(doc, selector, self:texts()[key])
	end
	rml.set_text(doc, "#rw-upd-current", "v" .. tostring(info.current or "?"))
	rml.set_text(doc, "#rw-upd-latest", "v" .. tostring(info.latest or "?"))
	rml.set_class(doc, "#rw-upd-copy", "rw-copied", false)
	rml.set_class(doc, "#rw-upd", "rw-in", false)
	rml.show(doc, true)
	rml.set_class(doc, "#rw-upd", "rw-in", true)
	return true
end

function UpdateNotice:is_visible()
	return self.doc ~= nil and self.rml.is_visible ~= nil and self.rml.is_visible(self.doc) == true
end

function UpdateNotice:hide()
	if self.doc and self.rml and self.rml.hide then
		self.rml.hide(self.doc)
	end
end

function UpdateNotice:choose(go_on)
	local handlers = self.handlers
	self.handlers = nil
	self:hide()
	if go_on and handlers and handlers.on_continue then
		handlers.on_continue()
	end
end

function UpdateNotice:copy_link()
	if not self.info or not self.set_clipboard then
		return
	end
	self.set_clipboard(self.info.page or "")
	self.rml.set_text(self.doc, "#rw-upd-copy", self:texts().copied)
	self.rml.set_class(self.doc, "#rw-upd-copy", "rw-copied", true)
end

function UpdateNotice:shutdown()
	if self.doc and self.rml and self.rml.close then
		self.rml.close(self.doc)
	end
	self.doc = nil
	self.handlers = nil
end

return UpdateNotice
