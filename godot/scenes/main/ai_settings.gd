class_name GmixAISettings
extends VBoxContainer
## Réglages globaux du serveur, accessibles uniquement à l'administrateur.

const CUSTOM_MODEL := "__custom__"

const API_SERVICES := [
	["Endpoint personnalisé", ""],
	["OpenAI", "https://api.openai.com/v1"],
	["OpenRouter", "https://openrouter.ai/api/v1"],
	["Mistral", "https://api.mistral.ai/v1"],
	["Groq", "https://api.groq.com/openai/v1"],
	["DeepSeek", "https://api.deepseek.com"],
]

var _provider: OptionButton
var _api_service: OptionButton
var _ollama: VBoxContainer
var _remote: VBoxContainer
var _ollama_url: LineEdit
var _api_url: LineEdit
var _ollama_key: LineEdit
var _api_key: LineEdit
var _ollama_key_hint: Label
var _api_key_hint: Label
var _clear_ollama: CheckBox
var _clear_api: CheckBox
var _ollama_model: LineEdit
var _api_model: LineEdit
var _ollama_models: OptionButton
var _api_models: OptionButton
var _status: Label
var _summary: Label
var _controls: Array[Control] = []
var _loaded := false
var _busy := false
var _library: GmixAIModelLibrary


func _ready() -> void:
	add_theme_constant_override("separation", 8)
	add_child(Ui.label("Gestion des IA", 26))
	_summary = Ui.label("Chargement des réglages…", 0, Ui.ACCENT, true)
	add_child(_summary)
	var content := Ui.scroll_list(self)
	content.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var provider_row := Ui.hbox(content)
	var provider_label := Ui.label("Fournisseur", 16, Ui.MUTED)
	provider_label.custom_minimum_size.x = 190
	provider_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	provider_row.add_child(provider_label)
	_provider = Ui.select(["Ollama", "API compatible OpenAI"])
	_provider.name = "AIProvider"
	_provider.item_selected.connect(func(_index: int) -> void: _show_provider())
	_provider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var provider_margin := MarginContainer.new()
	provider_margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	provider_margin.add_theme_constant_override("margin_left", 8)
	provider_margin.add_theme_constant_override("margin_right", 8)
	provider_row.add_child(provider_margin)
	provider_margin.add_child(_provider)
	_controls.append(_provider)

	_ollama = Ui.vbox(Ui.panel(content), 10)
	_ollama_models = _model_select(_ollama, "Modèle de texte")
	_ollama_model = _field(_ollama, "Nom du modèle", "Automatique si vide")
	_ollama_models.item_selected.connect(func(index: int) -> void: _choose_model(_ollama_models, _ollama_model, index))
	var connection := Ui.vbox(_ollama, 8)
	_ollama_url = _field(connection, "Adresse du serveur", "http://localhost:11434")
	_ollama_key = _field(connection, "Clé API (facultative)", "Laisser vide pour conserver la clé", true)
	_ollama_key_hint = Ui.label("", 0, Ui.MUTED, true)
	connection.add_child(_ollama_key_hint)
	_clear_ollama = _clear_key(connection, _ollama_key)
	_library = GmixAIModelLibrary.new()
	_library.configuration = _payload
	_library.model_selected.connect(_use_model)
	_ollama.add_child(_library)

	_remote = Ui.vbox(Ui.panel(content), 10)
	var service_row := _setting_row(_remote, "Service")
	_api_service = Ui.select(API_SERVICES.map(func(service: Array) -> String: return service[0]))
	_api_service.item_selected.connect(_choose_api_service)
	_api_service.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	service_row.add_child(_api_service)
	_controls.append(_api_service)
	_api_url = _field(_remote, "Endpoint de l'API", "https://votre-fournisseur.example/v1")
	_api_url.text_changed.connect(func(_text: String) -> void: _match_api_service())
	_api_key = _field(_remote, "Clé API", "Laisser vide pour conserver la clé", true)
	_api_key_hint = Ui.label("", 0, Ui.MUTED, true)
	_remote.add_child(_api_key_hint)
	_clear_api = _clear_key(_remote, _api_key)
	_api_models = _model_select(_remote, "Modèle")
	_api_model = _field(_remote, "Nom du modèle", "Nom exact fourni par le service")
	_api_models.item_selected.connect(func(index: int) -> void: _choose_model(_api_models, _api_model, index))
	var actions := Ui.flow(self)
	for entry: Array in [["Actualiser les modèles", _load_models], ["Tester l'IA", _test], ["Enregistrer", _save]]:
		var button := Ui.button(entry[0], entry[1], entry[0] == "Enregistrer")
		if entry[0] == "Tester l'IA":
			button.tooltip_text = "Envoie une vraie demande au modèle avec les réglages saisis, sans les enregistrer."
		actions.add_child(button)
		_controls.append(button)
	_status = Ui.label("", 0, Ui.ACCENT, true)
	add_child(_status)
	_show_provider()
	_set_busy(true)
	_load()


func _field(parent: Node, caption: String, placeholder: String, secret := false) -> LineEdit:
	var row := _setting_row(parent, caption)
	var field := Ui.field(placeholder, secret)
	field.max_length = 4096 if secret else 1024
	field.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(field)
	_controls.append(field)
	return field


func _setting_row(parent: Node, caption: String) -> HBoxContainer:
	var row := Ui.hbox(parent)
	var title := Ui.label(caption, 16, Ui.MUTED, true)
	title.custom_minimum_size.x = 190
	title.size_flags_horizontal = Control.SIZE_FILL
	title.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(title)
	return row


func _clear_key(parent: Node, field: LineEdit) -> CheckBox:
	var check := CheckBox.new()
	check.text = "Supprimer la clé enregistrée"
	check.toggled.connect(func(enabled: bool) -> void:
		field.editable = not enabled
		if enabled:
			field.clear()
	)
	parent.add_child(check)
	_controls.append(check)
	return check


func _model_select(parent: Node, caption: String) -> OptionButton:
	var row := _setting_row(parent, caption)
	var select := Ui.select(["Choisir un modèle"])
	select.set_item_metadata(0, "")
	select.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(select)
	_controls.append(select)
	return select


func _show_provider() -> void:
	_ollama.get_parent().visible = _provider.selected == 0
	_remote.get_parent().visible = _provider.selected == 1


func _choose_api_service(index: int) -> void:
	if index == 0:
		return
	var endpoint: String = API_SERVICES[index][1]
	if _api_url.text.trim_suffix("/") != endpoint:
		_api_url.text = endpoint
		_api_key.clear()
		_api_model.clear()
		_set_models(_api_models, [], "")
		_message("Saisissez la clé de ce service, puis actualisez les modèles.")


func _match_api_service() -> void:
	_api_service.selected = 0
	for index: int in range(1, API_SERVICES.size()):
		if _api_url.text.trim_suffix("/") == API_SERVICES[index][1]:
			_api_service.selected = index
			return


func _set_busy(value: bool) -> void:
	_busy = value
	for control: Control in _controls:
		if control is BaseButton:
			(control as BaseButton).disabled = value or not _loaded
		elif control is LineEdit:
			(control as LineEdit).editable = not value and _loaded
	if _loaded and not value:
		_ollama_key.editable = not _clear_ollama.button_pressed
		_api_key.editable = not _clear_api.button_pressed


func _payload() -> Dictionary:
	return {
		"provider": "ollama" if _provider.selected == 0 else "openai",
		"ollama_url": _ollama_url.text.strip_edges(), "ollama_model": _ollama_model.text.strip_edges(),
		"api_url": _api_url.text.strip_edges(), "api_model": _api_model.text.strip_edges(),
		"ollama_key": "" if _clear_ollama.button_pressed else (null if _ollama_key.text.is_empty() else _ollama_key.text),
		"api_key": "" if _clear_api.button_pressed else (null if _api_key.text.is_empty() else _api_key.text),
	}


func _apply(data: Dictionary) -> void:
	_provider.selected = 0 if data["provider"] == "ollama" else 1
	_ollama_url.text = str(data["ollama_url"])
	_api_url.text = str(data["api_url"])
	_match_api_service()
	_ollama_model.text = str(data["ollama_model"])
	_api_model.text = str(data["api_model"])
	_ollama_key.clear()
	_api_key.clear()
	_clear_ollama.button_pressed = false
	_clear_api.button_pressed = false
	_ollama_key_hint.text = "Clé enregistrée" if data["has_ollama_key"] else "Aucune clé enregistrée"
	_api_key_hint.text = "Clé enregistrée" if data["has_api_key"] else "Aucune clé enregistrée"
	_summary.text = "IA active : %s · %s" % ["Ollama" if _provider.selected == 0 else "API compatible OpenAI", (_ollama_model.text if not _ollama_model.text.is_empty() else "catalogue automatique") if _provider.selected == 0 else _api_model.text]
	_set_models(_ollama_models, [], _ollama_model.text)
	_set_models(_api_models, [], _api_model.text)
	_show_provider()


func _set_models(select: OptionButton, models: Array, current: String) -> void:
	select.clear()
	if select == _ollama_models:
		select.add_item("Automatique (catalogue)")
		select.set_item_metadata(0, "")
	var names := models.duplicate()
	if not current.is_empty() and current not in names:
		names.push_front(current)
	for model: String in names:
		select.add_item(model)
		select.set_item_metadata(select.item_count - 1, model)
		if model == current:
			select.selected = select.item_count - 1
	select.add_item("Nom personnalisé…")
	select.set_item_metadata(select.item_count - 1, CUSTOM_MODEL)
	if current.is_empty():
		select.selected = 0 if select == _ollama_models else select.item_count - 1
	_choose_model(select, _ollama_model if select == _ollama_models else _api_model, select.selected)


func _choose_model(select: OptionButton, edit: LineEdit, index: int) -> void:
	var chosen := str(select.get_item_metadata(index))
	var custom := chosen == CUSTOM_MODEL
	edit.get_parent().visible = custom
	if not custom:
		edit.text = chosen


func _load() -> void:
	var result: Dictionary = await Api.get_json("/api/v1/ai/settings")
	if result["ok"]:
		_loaded = true
		_apply(result["data"])
	else:
		_message(result["error"], true)
	_set_busy(false)
	if _loaded:
		await _load_models()
		if _provider.selected == 0:
			_library.refresh()


func _message(text: String, error := false) -> void:
	_status.text = text
	_status.add_theme_color_override("font_color", Ui.ERROR if error else Ui.OK)


func _load_models() -> void:
	if _busy:
		return
	_set_busy(true)
	_message("Recherche des modèles…")
	var result: Dictionary = await Api.post_json("/api/v1/ai/models", _payload())
	if result["ok"]:
		var models: Array = result["data"]["models"]
		_set_models(_ollama_models if _provider.selected == 0 else _api_models, models, _ollama_model.text if _provider.selected == 0 else _api_model.text)
		_message("%d modèle(s) disponible(s). Choisissez un modèle de texte." % models.size() if not models.is_empty() else "Aucun modèle trouvé. Vous pouvez saisir son nom manuellement.")
	else:
		_message(result["error"] + " Vous pouvez aussi saisir le nom du modèle manuellement.", true)
	_set_busy(false)


func _test() -> void:
	if _busy:
		return
	_set_busy(true)
	_message("Test de l'IA en cours…")
	var result: Dictionary = await Api.post_json("/api/v1/ai/test", _payload(), 45.0)
	if result["ok"]:
		var data: Dictionary = result["data"]
		_message("%s Modèle : %s\nRéponse : %s" % [data["message"], data["model"], data.get("reply", "")])
	else:
		_message("Échec du test : " + result["error"], true)
	_set_busy(false)


func _save() -> void:
	if _busy:
		return
	_set_busy(true)
	var result: Dictionary = await Api.put_json("/api/v1/ai/settings", _payload())
	if result["ok"]:
		_apply(result["data"])
		_message("Réglages enregistrés")
	else:
		_message(result["error"], true)
	_set_busy(false)


func _use_model(model: String) -> void:
	if _busy:
		return
	_ollama_model.text = model
	_set_models(_ollama_models, [model], model)
	await _save()
