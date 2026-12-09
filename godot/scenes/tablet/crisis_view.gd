class_name GmixCrisisView
extends RefCounted
## Onglet « Crises » de la tablette et dossier d'une crise (`state.learning.crises[]`, docs/pedagogie/contrats.md,
## UX-01..06) : contexte, état, fait mesuré, semaine d'effet, missions liées, données, rôles responsables, actions
## accessibles, historique et prise en charge (POST /crises/{id}/ack). Le vocabulaire reste factuel : « événement
## survenu », « indicateur observé », « décision liée », sans causalité affirmée. Même symbole (forme + couleur + texte)
## que la notification du HUD et le marqueur 3D du monde (`severity`).

const STATUS := {
	"annoncee": "Annoncée",
	"active": "En cours",
	"en_traitement": "Prise en charge",
	"resolue": "Résolue",
	"remplacee": "Remplacée",
}
const OPEN := ["annoncee", "active", "en_traitement"]
const NOTE_MAX := 300
## shortcut: ui_tokens.gd n'a pas de jeton bleu (INFO y est vert) et n'est pas dans ce lot ; un jeton INFO bleu le remplacera.
const INFO_BLUE := UiTokens.SIGNAL_INFO


## {color, symbol, text} d'une sévérité : info bleu « i », attention orange « ⚠ », critique rouge « ■ » (UX-01/02).
static func severity(level: Variant) -> Dictionary:
	match str(level):
		"critical":
			return {"color": UiTokens.ERROR, "symbol": "■", "text": "Critique"}
		"warning":
			return {"color": UiTokens.WARN, "symbol": "⚠", "text": "Attention"}
	return {"color": INFO_BLUE, "symbol": "i", "text": "Information"}


static func is_open(crisis: Dictionary) -> bool:
	return str(crisis.get("status")) in OPEN


static func crises() -> Array:
	var learning: Variant = Session.state().get("learning")
	return learning.get("crises", []) if learning is Dictionary else []


static func find(crisis_id: String) -> Dictionary:
	for crisis: Dictionary in crises():
		if crisis["id"] == crisis_id:
			return crisis
	return {}


static func department_label(department_id: Variant) -> String:
	for department: Dictionary in Session.spec().get("departments", []):
		if department["id"] == department_id:
			return str(department["label"])
	return str(department_id)


## Libellé court commun à la notification et au survol : « ⚠ Attention · Perturbations routières (Stock…) · Annoncée ».
static func headline(crisis: Dictionary) -> String:
	var level := severity(crisis.get("severity"))
	var services: Array = (crisis.get("department_ids", []) as Array).map(department_label)
	return "%s %s · %s (%s) · %s" % [level["symbol"], level["text"], crisis.get("title", ""), ", ".join(services), STATUS.get(str(crisis.get("status")), str(crisis.get("status")))]


static func build(parent: Control, tablet: GmixTablet) -> void:
	var crisis := find(tablet.crisis_id)
	if not crisis.is_empty():
		_dossier(parent, tablet, crisis)
		return
	var box := Ui.vbox(Ui.panel(parent), 6)
	box.add_child(Ui.label("Crises de la partie", 22, Ui.ACCENT))
	var all := crises().duplicate()
	all.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return is_open(a) and not is_open(b))
	if all.is_empty():
		box.add_child(Ui.label("Aucune crise pour l'instant.", 0, Ui.MUTED, true))
	for crisis_row: Dictionary in all:
		var row := Ui.flow(box, 8)
		var text := Ui.label(headline(crisis_row), 0, severity(crisis_row.get("severity"))["color"] if is_open(crisis_row) else Ui.MUTED, true)
		text.custom_minimum_size.x = 360
		row.add_child(text)
		row.add_child(Ui.button("Ouvrir le dossier", tablet.open_crisis.bind(str(crisis_row["id"]))))
	var log := Ui.vbox(Ui.panel(parent), 4)
	log.add_child(Ui.label("Historique des notifications", 20, Ui.ACCENT))
	if tablet.notifications.is_empty():
		log.add_child(Ui.label("Aucune notification reçue pendant cette session.", 0, Ui.MUTED, true))
	for i in range(tablet.notifications.size() - 1, -1, -1):  # la plus récente d'abord
		var note: Dictionary = tablet.notifications[i]
		var row := Ui.flow(log, 8)
		var text := Ui.label("S%s · %s" % [GameText.number(note.get("week")), note.get("text", "")], Ui.MIN_FONT, Color.WHITE, true)
		text.custom_minimum_size.x = 360
		row.add_child(text)
		row.add_child(Ui.button("Ouvrir", tablet.open_crisis.bind(str(note.get("crisis_id")))))


static func _dossier(parent: Control, tablet: GmixTablet, crisis: Dictionary) -> void:
	var spec := Session.spec()
	var state := Session.state()
	var level := severity(crisis.get("severity"))
	var box := Ui.vbox(Ui.panel(parent), 6)
	box.add_child(Ui.button("← Toutes les crises", tablet.open_crisis.bind("")))
	var head := Ui.flow(box, 8)
	head.add_child(Ui.badge("%s %s" % [level["symbol"], level["text"]], level["color"]))
	head.add_child(Ui.badge(STATUS.get(str(crisis.get("status")), str(crisis.get("status")))))
	head.add_child(Ui.badge("Événement survenu" if crisis.get("kind") == "event" else "Indicateur observé"))
	box.add_child(Ui.label(str(crisis.get("title", "")), 22, Ui.ACCENT, true))
	var services: Array = (crisis.get("department_ids", []) as Array).map(department_label)
	box.add_child(Ui.label("Service : %s" % ", ".join(services), 0, Ui.MUTED, true))
	var visits := Ui.flow(box, 8)
	for department_id: String in crisis.get("department_ids", []):
		visits.add_child(Ui.button("Se rendre sur place · %s" % department_label(department_id), tablet.visit.bind(department_id), true))
	visits.add_child(Ui.button("Calculer dans SurExel", tablet.open_basic.bind("surexel")))
	var stage := ["annoncee", "active", "en_traitement", "resolue"].find(str(crisis.get("status")))
	GmixVisualCards.steps(box, ["Annoncée", "Active", "Prise en charge", "Résolue"], stage)
	GmixVisualCards.disclosure(box, "Comprendre le contexte", func(host: VBoxContainer) -> void:
		host.add_child(Ui.label(str(crisis.get("description", "")), 0, Ui.TEXT, true)))
	var fact: Variant = crisis.get("fact")
	box.add_child(Ui.label("Fait mesuré : %s" % (fact if fact != null else "non mesuré pour l'instant."), 0, Color.WHITE, true))
	var weeks := PackedStringArray(["semaine d'effet : S%s" % GameText.number(crisis.get("effective_week"))])
	if crisis.get("activated_week") != null:
		weeks.append("observée en S%s" % GameText.number(crisis["activated_week"]))
	if crisis.get("resolved_week") != null:
		weeks.append("close en S%s" % GameText.number(crisis["resolved_week"]))
	box.add_child(Ui.label("Calendrier : %s." % ", ".join(weeks), 0, Ui.MUTED, true))
	if crisis.get("closed_reason") != null:
		box.add_child(Ui.label("Motif de clôture : %s" % crisis["closed_reason"], 0, Ui.MUTED, true))
	if crisis.get("durable", false):
		box.add_child(Ui.label("Effet durable sur les coûts après la semaine d'effet.", 0, Ui.WARN, true))
	# Missions et objectifs liés : ceux qui travaillent une des actions de la crise.
	var actions: Array = crisis.get("action_ids", [])
	var linked: Array = (state.get("learning", {}).get("missions", []) as Array).filter(
		func(mission: Dictionary) -> bool: return (mission.get("action_ids", []) as Array).any(func(a: String) -> bool: return actions.has(a)))
	var data := GmixVisualCards.disclosure(parent, "Mission et données de diagnostic", func(_host: VBoxContainer) -> void: pass)
	data.add_child(Ui.label("Mission et données à consulter", 20, Ui.ACCENT))
	var paths: Array = []
	for mission: Dictionary in linked:
		var row := Ui.flow(data, 8)
		var objectives: Array = (mission.get("objectives", []) as Array).map(func(o: Dictionary) -> String: return str(o["title"]))
		var text := Ui.label("Mission « %s » · objectif : %s" % [mission["title"], ", ".join(objectives)], 0, Color.WHITE, true)
		text.custom_minimum_size.x = 360
		row.add_child(text)
		row.add_child(Ui.button("Ouvrir la mission", tablet.select_tab.bind("learning")))
		for source: Dictionary in mission.get("sources", []):
			if not paths.has(source["path"]):
				paths.append(source["path"])
				data.add_child(Ui.label(str(source["label"]), 0, Color.WHITE, true))
				for line: String in GmixLearningView.source_lines(str(source["path"]), spec, state):
					data.add_child(Ui.label("    %s" % line, Ui.MIN_FONT, Ui.MUTED, true))
	if linked.is_empty():
		data.add_child(Ui.label("Aucune mission liée.", 0, Ui.MUTED, true))
	var roles := Ui.vbox(Ui.panel(parent), 4)
	roles.add_child(Ui.label("Rôles responsables et actions accessibles", 20, Ui.ACCENT))
	var titles: Array = (crisis.get("role_ids", []) as Array).map(func(role_id: String) -> String:
		var holders := Session.role_holders(role_id)
		return "%s%s" % [GameText.role_title(spec, role_id), " (%s)" % ", ".join(holders) if not holders.is_empty() else ""])
	GmixVisualCards.disclosure(roles, "Qui intervient ?", func(host: VBoxContainer) -> void:
		for title: String in titles:
			host.add_child(Ui.label(title, 0, Ui.MUTED, true)))
	for action_id: String in actions:
		GmixLearningView.action_row(roles, tablet, spec, state, action_id, true)
	for ref: Variant in crisis.get("action_refs", []):  # {week, action, summary} recopiés du journal
		if ref is Dictionary:
			roles.add_child(Ui.label("Décision liée : S%s · %s" % [GameText.number(ref.get("week")), ref.get("summary", ref.get("action", ""))], Ui.MIN_FONT, Ui.MUTED, true))
	_ack(parent, tablet, crisis)
	parent.move_child(parent.get_child(data.get_index() - 1), parent.get_child_count() - 1)
	parent.move_child(data, parent.get_child_count() - 1)
	GmixVisualCards.disclosure(parent, "Historique des interventions", func(host: VBoxContainer) -> void: _history(host, crisis))


static func _history(parent: Control, crisis: Dictionary) -> void:
	var box := Ui.vbox(Ui.panel(parent), 4)
	box.add_child(Ui.label("Historique des traitements", 20, Ui.ACCENT))
	for step: Dictionary in crisis.get("history", []):
		var note: Variant = step.get("note")
		box.add_child(Ui.label("S%s · %s · par %s%s" % [GameText.number(step.get("week")), STATUS.get(str(step.get("status")), str(step.get("status"))), step.get("by", "?"), " · %s" % note if note != null else ""], Ui.MIN_FONT, Color.WHITE, true))
	for ack: Dictionary in crisis.get("acks", []):
		var role := GameText.role_title(Session.spec(), ack.get("role")) if ack.get("role") != null else "formateur"
		var note := str(ack.get("note", ""))
		box.add_child(Ui.label("S%s · prise en charge par %s (%s)%s" % [GameText.number(ack.get("week")), ack.get("name", "?"), role, " : « %s »" % note if not note.is_empty() else ""], Ui.MIN_FONT, Ui.MUTED, true))


## Prise en charge : réservée aux rôles de `role_ids` (et au formateur) ; sinon lecture seule et rôle habilité nommé.
static func _ack(parent: Control, tablet: GmixTablet, crisis: Dictionary) -> void:
	if not is_open(crisis):
		return
	var box := Ui.vbox(Ui.panel(parent), 6)
	box.add_child(Ui.label("Prise en charge", 20, Ui.ACCENT))
	var role_ids: Array = crisis.get("role_ids", [])
	if not Session.is_manager() and not role_ids.has(Session.my_role()):
		var titles: Array = role_ids.map(func(role_id: String) -> String: return GameText.role_title(Session.spec(), role_id))
		box.add_child(Ui.label("Lecture seule : prise en charge réservée à %s." % (", ".join(titles) if not titles.is_empty() else "le formateur"), 0, Ui.MUTED, true))
		return
	var crisis_id := str(crisis["id"])
	var draft: Dictionary = tablet.ack_drafts.get(crisis_id, {"note": "", "key": "", "error": "", "sending": false})
	tablet.ack_drafts[crisis_id] = draft
	box.add_child(Ui.label("Une prise en charge signale que vous suivez la crise ; elle ne la résout pas (seule la donnée mesurée la clôt).", Ui.MIN_FONT, Ui.MUTED, true))
	box.add_child(Ui.label("Visible par toute votre équipe : la note et votre nom figurent dans l'historique de la crise.", 0, Ui.WARN, true))
	var note := Ui.field("Note pour l'équipe (facultative, %d caractères au plus)" % NOTE_MAX, false, 280)
	note.max_length = NOTE_MAX
	note.text = str(draft["note"])
	note.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	note.text_changed.connect(func(text: String) -> void:
		draft["note"] = text
		draft["key"] = "")
	box.add_child(note)
	if not str(draft["error"]).is_empty():
		box.add_child(Ui.label(str(draft["error"]), 0, Ui.ERROR, true))
	var go := Ui.button("Envoi…" if draft["sending"] else "Prendre en charge (visible par l'équipe)", func() -> void: acknowledge(tablet, crisis_id), true)
	go.disabled = draft["sending"]
	box.add_child(go)


static func acknowledge(tablet: GmixTablet, crisis_id: String) -> void:
	var draft: Dictionary = tablet.ack_drafts[crisis_id]
	if str(draft["key"]).is_empty():
		draft["key"] = GmixTablet.idempotency_key("ack")
	draft["sending"] = true
	draft["error"] = ""
	tablet.refresh()
	var body := {"note": str(draft["note"]).strip_edges(), "idempotency_key": draft["key"]}
	var revision: Variant = find(crisis_id).get("revision")
	if revision != null:
		body["expected_revision"] = int(revision)  # la crise lue : 409 si elle a changé depuis
	var res: Dictionary = await Api.post_json(Session.url("/crises/%s/ack" % crisis_id.uri_encode()), body)
	draft["sending"] = false
	if res["status"] == 409 and GmixCrisisView.is_open(find(crisis_id)):
		draft["key"] = ""
		await Session.reload()
		draft["error"] = "%s Dossier rechargé : relisez-le ; votre note est conservée, renvoyez-la si elle reste juste." % res["error"]
		tablet.refresh()
		return
	if not res["ok"]:
		draft["error"] = "Prise en charge non enregistrée : %s Votre note est conservée." % res["error"]
		tablet.refresh()
		return
	tablet.ack_drafts.erase(crisis_id)
	tablet.info.emit("Prise en charge enregistrée.")
	Session.apply_state(res["data"]["state"])
