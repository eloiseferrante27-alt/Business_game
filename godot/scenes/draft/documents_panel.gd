class_name GmixDocumentsPanel
extends VBoxContainer
## Documents du formateur (ADR 0013 §5 bis, T8) : dépôt (PDF, Markdown, texte), état d'indexation relu toutes les 2 s,
## passages avec une case « validé » chacun. Un passage n'est cité par un jeu que s'il est validé ; il reste une
## source du formateur, non vérifiée par G-mix.

const POLL_S := 2.0
const MAX_BYTES := 5242880
const TYPES := {"pdf": "application/pdf", "md": "text/markdown", "markdown": "text/markdown", "txt": "text/plain"}
const STATUS := {"pending": "indexation en cours", "ingested": "indexé", "failed": "échec"}

## Si renseigné, seuls ces documents sont listés (documents liés à un jeu).
var only_ids: Array = []
## Ids de passages cités par la spec du jeu (« <document_id>#<n> ») : marque « cité ».
var cited: Array = []

var _list: VBoxContainer
var _status: Label
var _docs: Array = []
var _open: Dictionary = {}  # document_id -> passages ([] tant que non chargés)
var _timer: Timer
var _dialog: FileDialog


func _ready() -> void:
	add_theme_constant_override("separation", 8)
	add_child(Ui.label("Documents du formateur", 22, Ui.ACCENT, true))
	add_child(Ui.label("PDF, Markdown ou texte, 5 Mo au plus. Seuls les passages que vous validez peuvent être cités ; ils restent affichés comme « source du formateur, non vérifiée par G-mix ».", 0, Ui.MUTED, true))
	var row := Ui.flow(self)
	if only_ids.is_empty():
		var add := Ui.button("Déposer un document", _pick_file, false, "add")
		add.name = "DocumentUploadButton"
		row.add_child(add)
	_status = Ui.label("", 0, Ui.ACCENT, true)
	_status.name = "DocumentsStatus"
	add_child(_status)
	_list = Ui.vbox(self, 6)
	_timer = Timer.new()
	_timer.wait_time = POLL_S
	_timer.timeout.connect(refresh)
	add_child(_timer)
	refresh()


## Identifiants des documents indexés (5 au plus : limite d'un jeu).
func ingested_ids() -> Array:
	var ids: Array = []
	for doc: Dictionary in _docs:
		if doc["status"] == "ingested" and ids.size() < 5:
			ids.append(doc["document_id"])
	return ids


func refresh() -> void:
	var res: Dictionary = await Api.get_json("/api/v1/documents")
	if not is_inside_tree():
		return
	if not res["ok"]:
		_status.text = res["error"]
		return
	_docs = (res["data"] as Array).filter(func(d: Dictionary) -> bool: return only_ids.is_empty() or only_ids.has(d["document_id"]))
	for doc_id: String in _open.keys():
		var detail: Dictionary = await Api.get_json("/api/v1/documents/%s" % doc_id)
		if detail["ok"]:
			_open[doc_id] = detail["data"].get("excerpts", [])
	if not is_inside_tree():
		return
	_render()
	var waiting := _docs.any(func(d: Dictionary) -> bool: return d["status"] == "pending")
	if waiting and _timer.is_stopped():
		_timer.start()
	elif not waiting:
		_timer.stop()


func _render() -> void:
	Ui.clear(_list)
	if _docs.is_empty():
		_list.add_child(Ui.label("Aucun document déposé.", 0, Ui.MUTED, true))
	for doc: Dictionary in _docs:
		var card := Ui.panel(_list)
		var box := Ui.vbox(card, 6)
		var status := str(doc["status"])
		var color: Color = Ui.WARN if status != "ingested" else Color.WHITE
		var line := "%s · %s · %d passage(s)" % [doc["title"], STATUS.get(status, status), int(doc.get("excerpts_count", 0))]
		if status == "failed" and doc.get("error") != null:
			line += " : %s" % doc["error"]
		box.add_child(Ui.label(line, 0, color, true))
		var actions := Ui.flow(box)
		var doc_id := str(doc["document_id"])
		if status == "ingested":
			var label := "Masquer les passages" if _open.has(doc_id) else "Passages"
			actions.add_child(Ui.button(label, func() -> void: _toggle(doc_id)))
		if only_ids.is_empty():
			actions.add_child(Ui.button("Supprimer", func() -> void: _ask_delete(doc_id, str(doc["title"])), false, "delete"))
		if _open.has(doc_id):
			for excerpt: Dictionary in _open[doc_id]:
				_excerpt_row(box, doc_id, excerpt)


func _excerpt_row(box: Control, doc_id: String, excerpt: Dictionary) -> void:
	var row := Ui.hbox(box, 8)
	var check := CheckBox.new()
	check.name = "Excerpt_%s_%d" % [doc_id, int(excerpt["n"])]
	check.button_pressed = bool(excerpt["validated"])
	check.tooltip_text = "Valider ce passage : vous engagez votre responsabilité sur ce texte."
	check.toggled.connect(func(on: bool) -> void: _validate(doc_id, int(excerpt["n"]), on))
	row.add_child(check)
	var page := " (page %d)" % int(excerpt["page"]) if excerpt.get("page") != null else ""
	var mark := " · cité par ce jeu" if cited.has(str(excerpt["id"])) else ""
	var text := Ui.label("Passage %d%s%s : « %s »" % [int(excerpt["n"]), page, mark, excerpt["text"]], 0, Ui.TEXT, true)
	text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(text)


func _toggle(doc_id: String) -> void:
	if _open.has(doc_id):
		_open.erase(doc_id)
		_render()
		return
	_open[doc_id] = []
	await refresh()


func _validate(doc_id: String, n: int, on: bool) -> void:
	var res: Dictionary = await Api.put_json("/api/v1/documents/%s/excerpts/%d" % [doc_id, n], {"validated": on})
	_status.text = "" if res["ok"] else res["error"]  # 409 : passage cité par un jeu publié
	if not res["ok"]:
		await refresh()  # rétablit la case


func _ask_delete(doc_id: String, title: String) -> void:
	Ui.confirm(self, "Supprimer le document", "Supprimer « %s » et ses passages ?" % title, "Supprimer", func() -> void: _delete(doc_id))


func _delete(doc_id: String) -> void:
	var res: Dictionary = await Api.delete_json("/api/v1/documents/%s" % doc_id)
	_status.text = "" if res["ok"] else res["error"]  # 409 : cité par un jeu publié
	_open.erase(doc_id)
	await refresh()


func _pick_file() -> void:
	if _dialog == null:
		_dialog = FileDialog.new()
		_dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
		_dialog.access = FileDialog.ACCESS_FILESYSTEM
		_dialog.title = "Choisir un document"
		_dialog.ok_button_text = "Ouvrir"
		_dialog.cancel_button_text = "Annuler"
		_dialog.add_filter("*.pdf, *.md, *.markdown, *.txt", "PDF, Markdown ou texte")
		_dialog.file_selected.connect(_picked)
		add_child(_dialog)
	_dialog.popup_centered_clamped(Vector2i(900, 560), 0.9)


func _picked(path: String) -> void:
	var content_type: String = TYPES.get(path.get_extension().to_lower(), "")
	if content_type.is_empty():
		_status.text = "Format accepté : PDF, Markdown ou texte."
		return
	var bytes := FileAccess.get_file_as_bytes(path)
	if bytes.size() > MAX_BYTES:
		_status.text = "Document trop lourd : 5 Mo au plus."
		return
	var title := path.get_file().get_basename().left(120)
	Ui.ask_text(self, "Titre du document", title, func(value: String) -> void: _upload(bytes, content_type, value.left(120)))


func _upload(bytes: PackedByteArray, content_type: String, title: String) -> void:
	if title.is_empty():
		_status.text = "Le titre est obligatoire."
		return
	_status.text = "Envoi en cours…"
	var res: Dictionary = await Api.post_bytes("/api/v1/documents?title=%s" % title.uri_encode(), bytes, content_type, 60.0)
	_status.text = "" if res["ok"] else res["error"]  # 409 : 20 documents au plus ; 413, 415, 422 : fichier refusé
	await refresh()
