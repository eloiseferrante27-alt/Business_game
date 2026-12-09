extends Control
## Contrôle de la couche pédagogique côté joueur sans API : le vrai HUD (et sa tablette) reçoit les vues publiques produites
## par le serveur (fixtures/learning_*.json, tirées de gmix.game.learning et engine.public_state) : Ma mission, formulaire
## de preuve, dossiers de crise annoncée / en cours / prise en charge / résolue, notification HUD, mode guidé (bilan et
## nouvelle tentative). Vérifie aussi l'import SurExel sans troncature. Échec (code 1) si un texte attendu manque, si une
## notification se répète au rafraîchissement ou si le corrigé MODULIA apparaît hors bilan.
##   Godot --path godot res://scenes/tools/learning_check/learning_check.tscn --resolution 1280x720 -- [--capture=/dossier]
## `--live=<live.json>` : contre la vraie API (comptes et lobbies préparés par un script Python, voir `_live`), en pressant
## les boutons de la tablette : preuve, erreur réseau puis renvoi (REC-17), feuille rechargée (REC-10), prise en charge,
## mode guidé jusqu'au bilan puis nouvelle tentative.

const FIXTURES := "res://scenes/tools/fixtures/"
const ME := {"user_id": "u1", "display_name": "Camille", "game_role": "responsable_production"}

var _args := {}
var _failed := false
var _hud: GmixHud


## Toute erreur de script pendant le contrôle le fait échouer (une erreur GDScript ne l'arrête pas d'elle-même).
class _Errors extends Logger:
	var count := 0

	func _log_error(_function: String, _file: String, _line: int, _code: String, _rationale: String, _editor_notify: bool, error_type: int, _backtrace: Array[ScriptBacktrace]) -> void:
		if error_type == ERROR_TYPE_SCRIPT:
			count += 1


var _errors := _Errors.new()


func _ready() -> void:
	OS.add_logger(_errors)
	for arg in OS.get_cmdline_user_args():
		var pair := arg.trim_prefix("--").split("=", true, 1)
		_args[pair[0]] = pair[1] if pair.size() > 1 else ""
	if _args.has("live"):
		await _live(JSON.parse_string(FileAccess.get_file_as_string(str(_args["live"]))))
		_check("aucune erreur de script (%d)" % _errors.count, _errors.count == 0)
		print("LEARNING_LIVE ", "KO" if _failed else "OK")
		get_tree().quit(1 if _failed else 0)
		return
	Api.user = {"id": "u1", "display_name": "Camille"}
	var spec := _json("learning_spec.json")
	var views := _json("learning_views.json")
	_use_state(spec, views["mission"])
	_hud = GmixHud.new()
	add_child(_hud)
	_hud._tablet.instant = true
	var tablet: GmixTablet = _hud._tablet
	await _frames()
	# Ma mission (TAB-01..03) : objectif, sources avec valeurs, rôle habilité, proposition du moteur à confirmer.
	_hud.open_tablet("learning")
	await _frames()
	for button: Node in tablet.find_children("*", "Button", true, false):
		if (button as Button).text == "Brief et données ▸":
			(button as Button).pressed.emit()
			break
	await _shot("ma_mission", ["Ma mission", "Sécuriser la matière", "Objectif : Anticiper", "point de commande", "rôle habilité", "Déposer une preuve"])
	# Formulaire de preuve (EVA-01/02) : brouillon tenu par la tablette, compteurs, décisions du journal.
	var mission: Dictionary = Session.learning()["missions"][0]
	tablet.drafts[mission["id"]] = GmixLearningView.new_draft(mission)
	tablet.drafts[mission["id"]]["diagnostic"] = "Stock sous le point de commande, une seule palette commandée."
	tablet.drafts[mission["id"]]["error"] = "Preuve non déposée : Le serveur ne répond pas. Vos saisies sont conservées ; renvoyez quand le serveur répond."
	tablet.refresh()
	await _frames()
	_scroll_to(tablet, "Déposer (définitif")
	await _shot("preuve", ["Déposer une preuve", "/ 500 caractères", "/ 1000 caractères", "Commande po1", "Partager avec l'équipe", "saisies sont conservées", "Brouillon personnel : visible par vous seul"])
	_hud.close_panels()
	# Crises : notification unique (REC-06) puis dossiers selon le statut.
	_use_state(spec, views["annoncee"])
	await _frames()
	var cards := _hud._crisis_cards.size()
	Session.lobby_changed.emit()  # rafraîchissement : aucune nouvelle notification
	await _frames()
	_check("notification unique", cards == 2 and _hud._crisis_cards.size() == 2 and _hud._crisis_log.size() == 2)
	await _shot("notification_hud", ["Perturbations routières", "Rupture de matière", "Ouvrir", "Fermer"])
	_hud.open_tablet("crisis:retard_transport@s2")
	await _frames()
	_press(tablet, "Mission et données de diagnostic")
	await _shot("crise_annoncee", ["Annoncée", "Événement survenu", "Fait mesuré : non mesuré", "semaine d'effet : S2", "Prendre en charge (visible par l'équipe)", "Visible par toute votre équipe", "Sécuriser la matière"])
	_hud.open_tablet("crisis:rupture@s1e")
	await _shot("crise_active", ["En cours", "Indicateur observé", "Critique", "jour(s)-ligne"])
	_use_state(spec, views["en_traitement"])
	await _frames()
	_press(tablet, "Historique des interventions")
	await _shot("crise_en_traitement", ["Prise en charge", "prise en charge par Camille", "Stock et commandes en route vérifiés"])
	_use_state(spec, views["resolue"])
	await _frames()
	_hud.open_tablet("crisis:retard_transport@s2")
	await _frames()
	_press(tablet, "Historique des interventions")
	await _shot("crise_resolue", ["Résolue", "close en S2", "Historique des traitements"])
	var shown := _texts(tablet)
	_check("résolue sans prise en charge", not "Prendre en charge" in shown)
	_hud.open_tablet("dashboard")
	await _frames()
	(tablet._stage.get_parent() as ScrollContainer).scroll_vertical = 100000  # la légende est en bas de page
	await _shot("kpi_definitions", ["Définition des indicateurs"])
	_check("KPI-01 : définitions (unité, période, formule)", "Définition des indicateurs" in _texts(tablet) and "période : semaine ; bilan : moyenne des semaines" in _texts(tablet) and "ce n'est pas un bénéfice comptable" in _texts(tablet))
	_hud.open_tablet("crises")
	await _shot("crises_historique", ["Historique des notifications", "Rupture de matière"])
	# Lecture seule pour un rôle non habilité (UX-04).
	Session.lobby["my_role"] = "chef_de_ligne"
	_use_state(spec, views["annoncee"], "chef_de_ligne")
	_hud.open_tablet("crisis:rupture@s1e")
	await _frames()
	_check("lecture seule", "Lecture seule : prise en charge réservée à" in _texts(tablet))
	_hud.close_panels()
	_sheet_check(tablet)
	# Mode guidé (MOD) : pas de semaines, « Demander à rejouer », tentatives archivées, corrigé au bilan seulement.
	var guided_spec := _json("learning_guided_spec.json")
	var guided := _json("learning_guided_views.json")
	_use_state(guided_spec, guided["bilan"])
	_hud.open_tablet("mission")
	await _shot("guide_bilan", ["Demander à rejouer", "BILAN DE LA PARTIE"])
	_check("pas de rejouer direct", not "Rejouer avec une autre stratégie" in _texts(tablet))
	_use_state(guided_spec, guided["relance"])
	await _frames()
	await _shot("guide_relance", ["Mode guidé : pas de semaines", "Tentative archivée n° 1 : note 100 / 100"])
	var relance := _texts(tablet)
	_check("corrigé absent hors bilan", not ("Corrigé" in relance or "points (référence" in relance))
	_check("pas de prêt en guidé", not "Prêt pour la semaine suivante" in relance)
	if _args.has("world"):
		await _world_check(spec, views["annoncee"])
	_check("aucune erreur de script (%d)" % _errors.count, _errors.count == 0)
	print("LEARNING_CHECK ", "KO" if _failed else "OK")
	get_tree().quit(1 if _failed else 0)


## Monde 3D (`--world`) : symbole des crises au-dessus du stock matière, survol et clic -> dossier dans la tablette. Le
## clic est appelé directement (le rayon de la caméra n'est pas simulé ici).
func _world_check(spec: Dictionary, state: Dictionary) -> void:
	_hud.queue_free()
	_use_state(spec, state)
	var world := (load("res://scenes/world/world.tscn") as PackedScene).instantiate() as GmixWorld
	Session.lobby["id"] = "fixture-learning"  # le monde rejoint la présence par cet id ; retiré ensuite : aucun appel d'API
	add_child(world)
	Session.lobby.erase("id")
	for connection in Presence.status_changed.get_connections():
		Presence.status_changed.disconnect(connection["callable"])
	await _frames()
	var mark: Dictionary = world._crisis_marks.get("stock_mp", {})
	_check("symbole 3D du stock matière", not mark.is_empty())
	if mark.is_empty():
		return
	var node := mark["node"] as Node3D
	var target: Dictionary = node.get_meta(GmixSimsView.META)
	_check("symbole : compteur et plus grave d'abord", target["crisis_ids"] == ["rupture@s1e", "retard_transport@s2"] and "■ ×2" in _texts_3d(node))
	_check("survol : libellé", "Rupture de matière" in world._target_title(target))
	# R2 : vrais événements souris à la position écran du symbole (caméra de la vue Sims), puis Échap.
	_hud = world._hud
	_hud._tablet.instant = true
	mouse_filter = Control.MOUSE_FILTER_IGNORE  # la racine du contrôle ne doit pas cacher le monde à la souris
	for card in _hud._crisis_cards.duplicate():
		_hud._close_card(card)  # rien entre le curseur et le symbole
	world._player.global_position = Vector3(node.position.x, 0.0, node.position.z - 3.0)  # symbole au centre de la vue suivie
	world._sims.snap()
	for i in 90:
		await get_tree().process_frame
	var camera := world._sims.camera
	var at := camera.unproject_position(node.global_position + Vector3(0, 0.3, 0))
	var area := get_viewport().get_visible_rect()
	_check("symbole à l'écran hors du bandeau (%s)" % at, area.grow(-120).has_point(at) and at.y > 260.0 and not camera.is_position_behind(node.global_position))
	var move := InputEventMouseMotion.new()
	move.position = at
	get_viewport().push_input(move, true)
	for i in 4:
		await get_tree().process_frame
	_check("survol réel : libellé « %s »" % _hud._hover_text.left(40), _hud._hover.visible and "Rupture de matière" in _hud._hover_text)
	await _shot("monde_symbole_survol", [])
	for pressed in [true, false]:
		var click := InputEventMouseButton.new()
		click.button_index = MOUSE_BUTTON_LEFT
		click.pressed = pressed
		click.position = at
		get_viewport().push_input(click, true)
		await get_tree().process_frame
	await _frames()
	_check("clic réel : dossier de la crise la plus grave", _hud.is_tablet_open() and _hud._tablet.crisis_id == "rupture@s1e")
	await _shot("monde_clic_dossier", ["Rupture de matière", "Indicateur observé"])
	var escape := InputEventKey.new()
	escape.keycode = KEY_ESCAPE
	escape.physical_keycode = KEY_ESCAPE
	escape.pressed = true
	get_viewport().push_input(escape, true)
	await _frames()
	_check("Échap : retour au monde", not _hud.is_tablet_open() and not _hud.is_modal())
	world._sims.overview()
	for i in 140:
		world._sims._process(0.05)
		world._process(0.05)
	var focus := world._sims.global_position
	_check("vue d'ensemble centrée sur le site", not world._sims.follow and Vector2(focus.x, focus.z).distance_to(world._sims.bounds.get_center()) < 0.1)
	_check("vue d'ensemble hors brouillard", world._environment.fog_depth_begin > world._sims.camera.position.z)
	await _shot("monde_vue_ensemble", ["Vue d'ensemble", "Suivre le joueur"])
	world._sims.follow_player()
	_check("retour au joueur", world._sims.follow and world._sims._distance_goal == GmixSimsView.DISTANCE_DEFAULT)


func _texts_3d(node: Node) -> String:
	return "\n".join(node.find_children("*", "Label3D", true, false).map(func(label: Label3D) -> String: return label.text))


## Import SurExel (TAB-07) : 30 x 8 gardé en entier (pages), 201 lignes refusé sans rien changer, feuille non vide.
func _sheet_check(tablet: GmixTablet) -> void:
	var rows: Array = []
	for r in 30:
		rows.append(range(8).map(func(c: int) -> String: return "%d" % (r * 10 + c)))
	tablet.copy_sheet(rows, "m_app")
	var cells := tablet.sheet_cells("m_app-1")
	_check("import 30x8 complet", GmixSurExel.extent(cells) == Vector2i(30, 8) and cells[29][7] == "297")
	var big: Array = []
	big.resize(201)
	big.fill(["x"])
	_check("import 201 lignes refusé", not GmixSurExel.fill(cells, big) and cells[29][7] == "297")
	_check("extrait borné", GmixSurExel.crop(cells, Vector2i(20, 6)).size() == 20)
	_check("feuille suivante", tablet._next_sheet("m_app-1") == "m_app-2")
	var coverage := GmixBasicTools.coverage_sheet({"name": "Acier", "pallets": 2, "pending": 3, "reorder_point": 8, "capacity_pallets": 12}, 2)
	_check("couverture sans hypothèse : pas de faux zéro", GmixSurExel.value_of(coverage, 6, 1) == "Saisir la consommation en B6")
	coverage[5][1] = "4"
	_check("couverture calculée et en route déduit", GmixSurExel.value_of(coverage, 6, 1) == 0.5 and GmixSurExel.value_of(coverage, 7, 1) == 3.0 and GmixSurExel.value_of(coverage, 8, 1) == 7.0)
	var column := {"target": "targets.cash_final", "format": "money"}
	var provisional: Array = GmixPanelView.verdict(column, 20, {"targets": {"cash_final": 100}, "status": "running"})
	var final_result: Array = GmixPanelView.verdict(column, 20, {"targets": {"cash_final": 100}, "status": "finished"})
	_check("trésorerie : cible finale neutre avant bilan", provisional[0] == Ui.MUTED and final_result[0] == Ui.ERROR)


func _use_state(spec: Dictionary, state: Dictionary, role := "responsable_production") -> void:
	var me := ME.duplicate()
	me["game_role"] = role
	Session.lobby = {"spec": spec, "state": state, "is_manager": false, "members": [me], "my_role": role, "kpi_meta": _json_array("learning_kpi_meta.json")}
	Session.lobby_changed.emit()


func _json_array(name: String) -> Array:
	return JSON.parse_string(FileAccess.get_file_as_string(FIXTURES + name))


func _json(name: String) -> Dictionary:
	return JSON.parse_string(FileAccess.get_file_as_string(FIXTURES + name))


func _frames() -> void:
	for i in 3:
		await get_tree().process_frame


func _shot(name: String, expected: Array) -> void:
	await _frames()
	var shown := _texts(_hud._root)
	var missing := expected.filter(func(text: String) -> bool: return not text in shown)
	_check("%s (manque : %s)" % [name, ", ".join(missing)], missing.is_empty())
	if _args.has("capture"):
		await RenderingServer.frame_post_draw
		var size := get_viewport().get_visible_rect().size
		get_viewport().get_texture().get_image().save_png(str(_args["capture"]).path_join("%s_%dx%d.png" % [name, size.x, size.y]))


func _check(what: String, ok: bool) -> void:
	print("LEARNING %s %s" % ["OK" if ok else "KO", what])
	_failed = _failed or not ok


## Fait défiler la page de la tablette jusqu'au bouton qui porte ce texte (après le libellé `after`, s'il est donné).
func _scroll_to(tablet: GmixTablet, text: String, after := "") -> void:
	var seen := after.is_empty()
	var scroll := tablet._stage.get_parent() as ScrollContainer
	await _frames()
	for node in tablet._stage.find_children("*", "", true, false):
		if not node is Control or not _alive(node):
			continue
		if node is Label and not after.is_empty() and (node as Label).text.begins_with(after):
			seen = true
			if text.is_empty():  # libellé visé : en haut de la page
				scroll.scroll_vertical = int((node as Control).global_position.y - tablet._stage.global_position.y)
				return
		if seen and node is Button and (node as Button).text.begins_with(text) and not text.is_empty():
			scroll.ensure_control_visible(node as Control)
			return


func _texts(node: Node) -> String:
	var out := ""
	for child in node.get_children():
		if child is CanvasItem and not (child as CanvasItem).visible:
			continue
		if child is Label:
			out += (child as Label).text + "\n"
		elif child is Button:
			out += (child as Button).text + "\n"
		elif child is RichTextLabel:
			out += (child as RichTextLabel).get_parsed_text() + "\n"
		out += _texts(child)
	return out


# --- contre la vraie API (--live) -------------------------------------------------------------------------------------


## `live` : {base, weekly, guided, tokens: {trainer, a, b}, users: {…}} ; a = responsable_flux (habilité sur la crise
## retard_transport et la mission m_app), b = responsable_atelier (non habilité). `--proxy=<url>` : proxy qui perd la
## réponse de POST /evidence (R3) ; `--r1=watch|act` : deux processus, temps réel (R1) ; `--r4` : IA injoignable.
func _live(live: Dictionary) -> void:
	var base := str(live["base"])
	AppConfig.api_base_url = base
	if _args.has("r1"):
		await _r1(live, str(_args["r1"]))
		return
	if _args.has("r4"):
		await _r4(live)
		return
	var weekly := "/api/v1/lobbies/%s" % live["weekly"]
	var tablet := await _fresh(live, "a", weekly)
	# EVA-02 : brouillon serveur, retrouvé par une séance neuve (reconnexion).
	_hud.open_tablet("learning")
	await _frames()
	_press(tablet, "Déposer une preuve")
	await _frames()
	var areas := tablet.find_children("*", "TextEdit", true, false).filter(_alive)
	_check("formulaire : deux zones de texte", areas.size() == 2)
	if areas.size() < 2:
		return
	_type(areas[0], "Stock matière sous le point de commande (direct).")
	_type(areas[1], "Commande de 4 palettes au fournisseur standard : couverture du délai annoncé, perturbation routière.")
	var decision: Array = tablet.find_children("*", "CheckBox", true, false).filter(func(c: CheckBox) -> bool: return _alive(c) and "Commande" in c.text)
	_check("décision réelle du journal proposée", not decision.is_empty())
	if not decision.is_empty():
		(decision[0] as CheckBox).button_pressed = true
	await _until(func() -> bool: return int(tablet.drafts["m_app"]["draft_revision"]) >= 1 and not tablet.drafts["m_app"]["dirty"], 15.0)
	_check("brouillon enregistré (révision %d)" % int(tablet.drafts["m_app"]["draft_revision"]), int(tablet.drafts["m_app"]["draft_revision"]) >= 1)
	tablet = await _fresh(live, "a", weekly)
	_hud.open_tablet("learning")
	await _until(func() -> bool: return tablet.drafts.has("m_app"), 15.0)
	await _frames()
	_scroll_to(tablet, "Déposer (définitif")
	await _shot("live_brouillon_retrouve", ["Brouillon personnel : visible par vous seul", "Brouillon retrouvé"])
	_check("brouillon : saisies et décision retrouvées", "Stock matière sous le point de commande (direct)." in _texts_edit(tablet) and (tablet.drafts["m_app"]["refs"] as Array).size() == 1)
	# R3 : la réponse du dépôt est perdue (proxy), saisies gardées ; renvoi par la vraie base avec la même clé.
	AppConfig.api_base_url = str(_args.get("proxy", "http://127.0.0.1:9"))
	_press(tablet, "Déposer (définitif")
	var draft: Dictionary = tablet.drafts["m_app"]
	await _until(func() -> bool: return not draft.get("sending", true) and not str(draft["error"]).is_empty(), 30.0)
	var key := str(draft["key"])
	_check("R3 erreur affichée", "Preuve non déposée" in _texts(tablet))
	_check("R3 saisies conservées", "Stock matière sous le point de commande (direct)." in _texts_edit(tablet) and (draft["refs"] as Array).size() == 1)
	_scroll_to(tablet, "Déposer (définitif")
	await _shot("live_preuve_erreur", ["Preuve non déposée"])
	AppConfig.api_base_url = base
	_press(tablet, "Déposer (définitif")
	var deposited := func() -> bool: return tablet.evidence.any(func(e: Dictionary) -> bool: return str(e.get("diagnostic")).begins_with("Stock matière sous"))
	await _until(func() -> bool: return not tablet.drafts.has("m_app") and deposited.call(), 30.0)
	_check("renvoi avec la clé %s : replayed=%s" % [key, tablet.last_deposit.get("replayed", false)], deposited.call() and (tablet.last_deposit.get("replayed", false) or not _args.has("proxy")))
	await _frames()
	_scroll_to(tablet, "Corriger")
	await _shot("live_mes_preuves", ["Mes preuves", "révision 1", "Décision liée", "Corriger (nouvelle révision)"])
	# REC-10 : formule enregistrée puis retrouvée par une tablette neuve.
	_hud.open_tablet("learning")
	await _frames()
	_press(tablet, "SurExel : feuille de la mission")
	await _frames()
	var excel := tablet.find_children("*", "GmixSurExel", true, false).filter(_alive)
	if not excel.is_empty():
		var grid := excel[0] as GmixSurExel
		grid._enter(0, 0)
		(grid._edits[0][0] as LineEdit).text = "=SOMME(2;3)*4"
		grid._leave(0, 0)
	await _until(func() -> bool: return int(tablet._sheets["m_app-1"]["revision"]) >= 1, 15.0)
	_check("feuille enregistrée", int(tablet._sheets["m_app-1"]["revision"]) >= 1)
	tablet = await _fresh(live, "a", weekly)
	_hud.open_tablet("basics")
	await _until(func() -> bool: return tablet._sheets.has("m_app-1") and str(tablet.sheet_cells("m_app-1")[0][0]) == "=SOMME(2;3)*4", 15.0)
	tablet.open_sheet("m_app-1")
	await _frames()
	var reloaded := tablet.find_children("*", "GmixSurExel", true, false).filter(_alive)
	_check("REC-10 formule rechargée et calculée (20)", not reloaded.is_empty() and ((reloaded[0] as GmixSurExel)._edits[0][0] as LineEdit).text == "20")
	await _shot("live_feuille_rechargee", ["Feuille :"])
	# Prise en charge : b non habilité ; a lit la crise, le formateur la prend en charge entre-temps (409), a renvoie.
	var crisis := "retard_transport@s2"
	tablet = await _fresh(live, "b", weekly)
	_hud.open_tablet("crisis:" + crisis)
	await _frames()
	_check("b : lecture seule et rôle habilité", "Lecture seule : prise en charge réservée à" in _texts(tablet))
	tablet = await _fresh(live, "a", weekly)
	_hud.open_tablet("crisis:" + crisis)
	await _frames()
	_scroll_to(tablet, "Prendre en charge")
	await _shot("live_crise_avant_envoi", ["Visible par toute votre équipe", "Prendre en charge (visible par l'équipe)"])
	var notes: Array = tablet.find_children("*", "LineEdit", true, false).filter(func(e: LineEdit) -> bool: return _alive(e) and e.max_length == GmixCrisisView.NOTE_MAX)
	if not notes.is_empty():
		(notes[0] as LineEdit).text = "Stock et commandes en route vérifiés avec l'acheteur."
		(notes[0] as LineEdit).text_changed.emit((notes[0] as LineEdit).text)
	var trainer := await _as(live, "trainer", "/api/v1/lobbies/%s/crises/%s/ack" % [live["weekly"], crisis.uri_encode()], {"note": "Suivi formateur.", "idempotency_key": "b1-ack-formateur-1"})
	_check("formateur : prise en charge HTTP %d" % trainer["status"], trainer["ok"])
	_press(tablet, "Prendre en charge")
	await _until(func() -> bool: return "Dossier rechargé" in str(tablet.ack_drafts.get(crisis, {}).get("error", "")), 15.0)
	await _frames()
	_check("409 : dossier rechargé et dit, note gardée", "Dossier rechargé" in _texts(tablet) and "vérifiés avec l'acheteur" in str(tablet.ack_drafts[crisis]["note"]))
	_scroll_to(tablet, "Prendre en charge")
	await _shot("live_crise_409", ["Dossier rechargé"])
	_press(tablet, "Prendre en charge")
	await _until(func() -> bool: return (GmixCrisisView.find(crisis).get("acks", []) as Array).size() == 2, 15.0)
	_check("a : prise en charge enregistrée après relecture", (GmixCrisisView.find(crisis).get("acks", []) as Array).size() == 2)
	# Intervention sur un équipement : réglage actuel -> SurExel -> décision -> semaine calculée -> mesure.
	await _equipment(live, weekly)
	# Guidé : A..D jusqu'au bilan, demande de rejouer, nouvelle tentative du formateur.
	var guided := "/api/v1/lobbies/%s" % live["guided"]
	tablet = await _fresh(live, "a", guided)
	_hud.open_tablet("mission")
	await _frames()
	_check("guidé : barre sans prêt", "Mode guidé : pas de semaines" in _texts(tablet) and not "Prêt pour la semaine" in _texts(tablet))
	_press(tablet, "Démarrer la mission A")
	await _until(func() -> bool: return str(Session.state()["scenario"].get("step")) == "A", 15.0)
	for pick: Array in [["A", "A1"], ["B", "B3"], ["C", "C2"], ["D", "D4"]]:
		await _frames()
		_press(tablet, "%s ·" % pick[1])
		await _until(func() -> bool: return (Session.state()["scenario"].get("pending", {}) as Dictionary).get(pick[0]) == pick[1], 15.0)
		await _frames()
		_check("guidé : corrigé absent avant la fin (%s)" % pick[0], not ("Corrigé" in _texts(tablet) or "points (référence" in _texts(tablet)))
		_press(tablet, "Valider la décision %s" % pick[0])
		await _until(func() -> bool: return (Session.state()["scenario"].get("choices", {}) as Dictionary).has(pick[0]), 15.0)
	await _until(func() -> bool: return Session.state()["scenario"].get("step") == "bilan", 15.0)
	await _frames()
	_press(tablet, "Demander à rejouer")
	await _until(func() -> bool: return Session.learning().get("replay_requested") != null, 15.0)
	_check("guidé : demande de rejouer enregistrée", Session.learning().get("replay_requested") != null)
	tablet = await _fresh(live, "trainer", guided)
	_hud.open_tablet("mission")
	await _frames()
	_press(tablet, "Nouvelle tentative")
	await _until(func() -> bool: return Session.state()["scenario"].get("step") == "accueil", 15.0)
	await _frames()
	_check("guidé : nouvelle tentative vierge, ancienne listée", "Tentative archivée n° 1 : note 100 / 100" in _texts(tablet))


## Parcours d'une intervention sur un équipement (protéger le goulot de la ligne 1), par le rôle qui la tient.
func _equipment(live: Dictionary, weekly: String) -> void:
	var tablet := await _fresh(live, "a", weekly)
	var owner := Session.action_owner("production", "proteger_goulot")
	var who := "a" if live["users"]["a"].get("game_role", "") == owner else "b"
	for name: String in ["a", "b"]:
		tablet = await _fresh(live, name, weekly)
		if Session.my_role() == owner:
			who = name
			break
	_check("rôle de proteger_goulot : %s (%s)" % [owner, who], Session.my_role() == owner)
	_hud.open_tablet("learning")
	tablet.open_action("production")
	await _frames()
	_scroll_to(tablet, "Valider", "Protéger le goulot")
	await _shot("parcours_1_reglage_actuel", ["Réglage actuel : Ligne 1 : aucune", "appliquée à la prochaine semaine calculée"])
	var mission: Dictionary = {}
	for m: Dictionary in Session.learning()["missions"]:
		if m["id"] == "m_goulot":
			mission = m
	tablet.copy_sheet(GmixLearningView.sheet_rows(mission, Session.spec(), Session.state()), "m_goulot")
	await _frames()
	await _shot("parcours_2_surexel", ["m_goulot-1"])
	_check("SurExel : données de la mission copiées", str(tablet.sheet_cells("m_goulot-1")[0][0]).begins_with("Lignes : goulot"))
	tablet.open_action("production")
	await _frames()
	_fill_action(tablet, "Protéger le goulot", {"Ligne": "Ligne 1", "Protection": "Tampon"})
	await _until(func() -> bool: return Session.state().get("settings", {}).get("protect", {}).get("l1") == "tampon_avant", 15.0)
	await _frames()
	_check("décision appliquée au réglage (tampon_avant)", Session.state()["settings"]["protect"]["l1"] == "tampon_avant")
	_check("décision au journal", (Session.state()["log"] as Array).any(func(e: Dictionary) -> bool: return e.get("action") == "proteger_goulot"))
	_scroll_to(tablet, "Valider", "Protéger le goulot")
	await _shot("parcours_3_decision", ["Réglage actuel : Ligne 1 : tampon avant", "Dernière décision (journal)"])
	var week := int(Session.state()["week"])
	var advanced := await _as(live, "trainer", "/api/v1/lobbies/%s/advance" % live["weekly"], {})
	_check("formateur : semaine calculée HTTP %d" % advanced["status"], advanced["ok"])
	if advanced["ok"]:
		Session.apply_state(advanced["data"]["state"])
	tablet.select_tab("learning")
	await _frames()
	await _scroll_to(tablet, "", "Historique des semaines calculées")  # m_goulot, mise en avant en S3, vient en premier
	var shown := _texts(tablet)
	_check("mesure après la semaine S%d : pannes et TRS du goulot" % week, ("S%d : OTIF" % week) in shown and "pannes au goulot" in shown)
	await _shot("parcours_4_mesure", ["pannes au goulot"])


## R1 : `watch` (joueur a) attend l'état poussé par le canal temps réel ; `act` (joueur b) passe une action. Les deux
## processus se synchronisent par des fichiers à côté de live.json ; le délai est mesuré de l'envoi à la réception.
func _r1(live: Dictionary, role: String) -> void:
	var weekly := "/api/v1/lobbies/%s" % live["weekly"]
	var dir := str(_args["live"]).get_base_dir()
	if role == "watch":
		AppConfig.ws_url = AppConfig.ws_url_for(AppConfig.api_base_url)
		var tablet := await _fresh(live, "a", weekly)
		Realtime.connect_to_server()
		await _until(func() -> bool: return Realtime.is_open(), 15.0)
		Session.open(Session.lobby)  # réabonnement une fois le canal ouvert
		for i in 30:
			await get_tree().process_frame
		_check("canal temps réel ouvert", Realtime.is_open())
		var before := (Session.state()["log"] as Array).size()
		FileAccess.open(dir.path_join("r1_ready"), FileAccess.WRITE).store_string("ok")
		await _until(func() -> bool: return (Session.state()["log"] as Array).size() > before, 30.0)
		var received := Time.get_unix_time_from_system()
		var sent := float(FileAccess.get_file_as_string(dir.path_join("r1_t0")))
		_check("R1 état reçu par WebSocket sans rechargement (délai %.0f ms)" % ((received - sent) * 1000.0), (Session.state()["log"] as Array).size() > before and sent > 0.0)
		await _frames()
		await _shot("r1_reception", [])
	else:
		await _until(func() -> bool: return FileAccess.file_exists(dir.path_join("r1_ready")), 60.0)
		await _fresh(live, "b", weekly)
		var action := "preventif" if Session.action_owner("maintenance", "preventif") == Session.my_role() else "proteger_goulot"
		var module := "maintenance" if action == "preventif" else "production"
		var values := {"line": "l2", "cible": "goulot"} if action == "preventif" else {"line": "l2", "mode": "releve_pauses"}
		FileAccess.open(dir.path_join("r1_t0"), FileAccess.WRITE).store_string(str(Time.get_unix_time_from_system()))
		var count := (Session.state()["log"] as Array).size()
		await _hud._send_action(module, action, values)
		_check("R1 action de b (%s) acceptée" % action, (Session.state()["log"] as Array).size() > count)


## R4 : IA injoignable (API lancée avec un Ollama sur un port mort) : le dialogue répond par les faits mesurés et le dit ;
## décision et preuve restent possibles.
func _r4(live: Dictionary) -> void:
	var weekly := "/api/v1/lobbies/%s" % live["weekly"]
	var tablet := await _fresh(live, "a", weekly)
	var agent: Dictionary = Session.spec()["agents"][0]
	_hud.open_dialogue(agent)
	await _frames()
	_hud._dialogue_input.text = "Où en est le stock de matière ?"
	_hud._send_message()
	await _until(func() -> bool: return _hud._dialogue_input.editable and not _hud._exchanges.is_empty(), 100.0)
	await _frames()
	var log := _hud._dialogue_log.get_parsed_text()
	_check("R4 réplique de repli signalée", "Réponse sans IA : faits mesurés par le moteur (IA indisponible)" in log)
	_check("R4 dialogue toujours utilisable", _hud._dialogue_input.editable)
	await _shot("r4_dialogue_sans_ia", ["Réponse sans IA"])
	_hud.close_panels()
	var count := (Session.state()["log"] as Array).size()
	await _hud._send_action("pilotage", "commander_mp", {"offer": Session.spec()["offers"][1]["id"], "pallets": 4})
	_check("R4 décision acceptée", (Session.state()["log"] as Array).size() > count)
	_hud.open_tablet("learning")
	await _frames()
	_press(tablet, "Déposer une preuve")
	await _frames()
	var areas := tablet.find_children("*", "TextEdit", true, false).filter(_alive)
	_type(areas[0], "Diagnostic déposé pendant la panne de l'IA.")
	_type(areas[1], "La preuve ne dépend pas du dialogue.")
	_press(tablet, "Déposer (définitif")
	await _until(func() -> bool: return not tablet.drafts.has("m_app"), 30.0)
	_check("R4 preuve déposée", not tablet.drafts.has("m_app") and not tablet.last_deposit.is_empty())


## Séance neuve d'un compte (HUD et tablette reconstruits : rien en mémoire).
func _fresh(live: Dictionary, who: String, lobby_url: String) -> GmixTablet:
	if is_instance_valid(_hud):
		_hud.queue_free()
	await _login(live, who, lobby_url)
	_hud = GmixHud.new()
	add_child(_hud)
	_hud._tablet.instant = true
	return _hud._tablet


## Appel d'un autre compte (formateur) pour préparer une situation ; le compte courant est rétabli.
func _as(live: Dictionary, who: String, path: String, body: Dictionary) -> Dictionary:
	var token := Api.token
	Api.token = str(live["tokens"][who])
	var res: Dictionary = await Api.post_json(path, body)
	Api.token = token
	return res


## Remplit le formulaire d'une action (HUD `_action_form`) : listes choisies par texte, puis « Valider ».
func _fill_action(root: Node, action_label: String, picks: Dictionary) -> void:
	for node in root.find_children("*", "Label", true, false):
		if not _alive(node) or not (node as Label).text.begins_with(action_label):
			continue
		var parent := node.get_parent()
		for i in range(node.get_index() + 1, parent.get_child_count()):
			var child := parent.get_child(i)
			if child is Button and (child as Button).text == "Valider":
				(child as Button).pressed.emit()
				return
			if child is VBoxContainer and child.get_child_count() >= 2 and child.get_child(1) is OptionButton:
				var caption := (child.get_child(0) as Label).text
				var select := child.get_child(1) as OptionButton
				for j in select.item_count:
					if picks.has(caption) and select.get_item_text(j).begins_with(str(picks[caption])):
						select.select(j)
	_check("formulaire « %s » introuvable" % action_label, false)


func _login(live: Dictionary, who: String, lobby_url: String) -> void:
	Api.token = str(live["tokens"][who])
	Api.user = live["users"][who]
	var res: Dictionary = await Api.get_json(lobby_url)
	_check("GET lobby (%s) HTTP %d" % [who, res["status"]], res["ok"])
	if res["ok"]:
		Session.open(res["data"])


func _press(root: Node, prefix: String) -> void:
	for node in root.find_children("*", "Button", true, false):
		var button := node as Button
		if _alive(button) and button.is_visible_in_tree() and button.text.begins_with(prefix) and not button.disabled:
			button.pressed.emit()
			return
	_check("bouton « %s » introuvable" % prefix, false)


func _alive(node: Node) -> bool:
	return not node.is_queued_for_deletion()


func _type(edit: TextEdit, text: String) -> void:
	edit.text = text
	edit.text_changed.emit()


func _texts_edit(root: Node) -> String:
	return "\n".join(root.find_children("*", "TextEdit", true, false).filter(_alive).map(func(e: TextEdit) -> String: return e.text))


func _until(condition: Callable, seconds: float) -> void:
	var limit := Time.get_ticks_msec() + int(seconds * 1000.0)
	while not condition.call() and Time.get_ticks_msec() < limit:
		await get_tree().process_frame
