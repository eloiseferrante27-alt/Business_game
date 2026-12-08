class_name GmixAIModelLibrary
extends VBoxContainer
## Inventaire, catalogue public et suivi des téléchargements sur le serveur Ollama choisi.

signal model_selected(model: String)
var configuration: Callable
var _source: OptionButton
var _query: LineEdit
var _search: Button
var _rows: VBoxContainer
var _downloads: VBoxContainer
var _status: Label
var _busy := false
var _polling := false
var _last_jobs: Array = []
var _last_endpoint := ""


func _ready() -> void:
	add_theme_constant_override("separation", 10)
	add_child(Ui.label("Bibliothèque de modèles", 22))
	var bar := Ui.hbox(self)
	_source = Ui.select(["Mes modèles", "Ollama · sélection", "Hugging Face"])
	_source.custom_minimum_size.x = 220
	bar.add_child(_source)
	_query = Ui.field("Rechercher un modèle")
	_query.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_query.max_length = 100
	bar.add_child(_query)
	_search = Ui.button("Rechercher", refresh)
	bar.add_child(_search)
	_source.item_selected.connect(func(_index: int) -> void:
		_query.clear()
		refresh()
	)
	_query.text_submitted.connect(func(_text: String) -> void: refresh())
	_status = Ui.label("", 15, Ui.MUTED, true)
	add_child(_status)
	_downloads = Ui.vbox(self, 8)
	_rows = Ui.vbox(self, 8)
	var timer := Timer.new()
	timer.wait_time = 2.0
	timer.timeout.connect(_poll_downloads)
	add_child(timer)
	timer.start()


func _set_busy(value: bool) -> void:
	_busy = value
	_source.disabled = value
	_search.disabled = value
	_query.editable = not value


func _clear_rows() -> void:
	for child in _rows.get_children():
		_rows.remove_child(child)
		child.queue_free()


static func _size_text(bytes: float) -> String:
	return "%.1f Go" % (bytes / 1000000000.0) if bytes > 0 else "Taille non renseignée"


func refresh() -> void:
	if _busy or not configuration.is_valid():
		return
	_set_busy(true)
	_status.text = "Recherche…"
	var result: Dictionary
	if _source.selected == 0:
		result = await Api.post_json("/api/v1/ai/models", configuration.call())
	else:
		var provider := "ollama" if _source.selected == 1 else "huggingface"
		result = await Api.get_json("/api/v1/ai/model-catalog?source=%s&query=%s" % [provider, _query.text.uri_encode()])
	_clear_rows()
	if result["ok"]:
		var rows: Array = result["data"].get("details", []) if _source.selected == 0 else result["data"]["models"]
		var count := 0
		for entry: Dictionary in rows:
			if _source.selected == 0 and not _query.text.to_lower() in str(entry["id"]).to_lower():
				continue
			_card(entry, "installed" if _source.selected == 0 else ("repo" if _source.selected == 2 else "download"))
			count += 1
		_status.text = "%d modèle(s)" % count if count else "Aucun modèle trouvé."
		if _source.selected == 1:
			_status.text += " · Repères de départ, à tester avec votre scénario. Mémoire indicative selon le contexte."
		elif _source.selected == 2:
			_status.text += " · Dépôts publics GGUF · compatibilité selon la version d’Ollama."
	else:
		_status.text = result["error"]
	_set_busy(false)
	_poll_downloads()


func _card(entry: Dictionary, kind: String) -> void:
	var box := Ui.vbox(Ui.panel(_rows), 4)
	box.add_child(Ui.label(str(entry.get("label", entry["id"])), 18, UiTokens.HEADING, true))
	var info := str(entry.get("note", ""))
	if kind != "repo":
		info = _size_text(float(entry.get("size", 0))) + (" · " + info if not info.is_empty() else "")
	box.add_child(Ui.label(info, 15, Ui.MUTED, true))
	var actions := Ui.flow(box)
	var callback := func() -> void: model_selected.emit(str(entry["id"]))
	var caption := "Utiliser"
	if kind == "repo":
		caption = "Voir les fichiers"
		callback = func() -> void: _files(str(entry["id"]))
	elif kind == "download":
		caption = "Télécharger"
		callback = func() -> void: _confirm_download(entry)
	actions.add_child(Ui.button(caption, callback, true))
	if kind == "repo":
		actions.add_child(Ui.button("Fiche du modèle", func() -> void: OS.shell_open(str(entry["url"]))))


func _files(repo: String) -> void:
	if _busy:
		return
	_set_busy(true)
	_status.text = "Lecture des fichiers…"
	var result: Dictionary = await Api.get_json("/api/v1/ai/model-files?repo=" + repo.uri_encode())
	_clear_rows()
	_rows.add_child(Ui.button("Retour aux résultats", refresh))
	if result["ok"]:
		var files: Array = result["data"]["models"]
		_status.text = repo + " · Choisissez une version du modèle."
		if files.is_empty():
			_status.text = "Aucun GGUF autonome disponible. Les fichiers découpés et projecteurs ne sont pas proposés."
		for entry: Dictionary in files:
			_card(entry, "download")
	else:
		_status.text = result["error"]
	_set_busy(false)


func _confirm_download(entry: Dictionary) -> void:
	if _busy:
		return
	var config: Dictionary = configuration.call().duplicate(true)
	var dialog := ConfirmationDialog.new()
	dialog.title = "Télécharger ce modèle"
	dialog.dialog_text = "%s\n%s\n\nServeur : %s\nLe modèle sera stocké sur ce serveur Ollama." % [entry["id"], _size_text(float(entry.get("size", 0))), config["ollama_url"]]
	dialog.ok_button_text = "Télécharger"
	dialog.cancel_button_text = "Annuler"
	add_child(dialog)
	dialog.confirmed.connect(func() -> void:
		dialog.queue_free()
		_start_download(str(entry["id"]), config)
	)
	dialog.canceled.connect(dialog.queue_free)
	dialog.popup_centered(Vector2i(620, 240))


func _start_download(model: String, config: Dictionary) -> void:
	_set_busy(true)
	var result: Dictionary = await Api.post_json("/api/v1/ai/downloads", {"model": model, "configuration": config}, 30.0)
	_status.text = "Téléchargement lancé." if result["ok"] else result["error"]
	_set_busy(false)
	_poll_downloads()


func _poll_downloads() -> void:
	if _polling or not is_visible_in_tree() or not configuration.is_valid():
		return
	_polling = true
	var result: Dictionary = await Api.get_json("/api/v1/ai/downloads")
	_polling = false
	if not result["ok"]:
		return
	var endpoint: String = configuration.call()["ollama_url"]
	var jobs: Array = result["data"]["downloads"].filter(func(job: Dictionary) -> bool: return job["endpoint"] == endpoint)
	if jobs == _last_jobs and endpoint == _last_endpoint:
		return
	_last_jobs = jobs.duplicate(true)
	_last_endpoint = endpoint
	_render_downloads(jobs)


func _render_downloads(jobs: Array) -> void:
	for child in _downloads.get_children():
		_downloads.remove_child(child)
		child.queue_free()
	for job: Dictionary in jobs.slice(0, 3):
		var box := Ui.vbox(Ui.panel(_downloads), 4)
		box.add_child(Ui.label(str(job["model"]), 16, UiTokens.HEADING, true))
		box.add_child(Ui.label(str(job["message"]), 15, Ui.ERROR if job["status"] == "failed" else Ui.MUTED, true))
		if job["status"] == "running":
			var progress := ProgressBar.new()
			progress.custom_minimum_size.y = 20
			progress.indeterminate = float(job["total"]) <= 0
			progress.value = 100.0 * float(job["completed"]) / maxf(1.0, float(job["total"]))
			box.add_child(progress)
			box.add_child(Ui.label("Couche en cours : %s / %s" % [_size_text(float(job["completed"])), _size_text(float(job["total"]))], 15, Ui.MUTED))
			box.add_child(Ui.button("Annuler le téléchargement", func() -> void: _cancel(str(job["id"]))))
		elif job["status"] == "succeeded":
			box.add_child(Ui.button("Utiliser", func() -> void: model_selected.emit(str(job["model"])), true))
		else:
			box.add_child(Ui.button("Réessayer", func() -> void: _confirm_download({"id": job["model"]})))


func _cancel(id: String) -> void:
	var result: Dictionary = await Api.post_json("/api/v1/ai/downloads/%s/cancel" % id, {})
	if not result["ok"]:
		_status.text = result["error"]
	_poll_downloads()
