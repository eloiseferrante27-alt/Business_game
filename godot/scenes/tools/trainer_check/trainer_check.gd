extends Control
## Contrôle des écrans du formateur sans serveur : vue de séance (FOR-01, FOR-05, KPI-01, KPI-04/05), détail d'usine
## (FOR-02), vue pédagogique, grille configurable et appréciation (FOR-03, EVA-03), débrief par objectif et score
## MODULIA (EVA-06, MOD-06). Les données sont des réponses réelles de
## l'API (fixtures/trainer_views.json). Les appels réseau visent un port fermé : le chemin « échec, réessai » est contrôlé.
## `--live=creds.json` ({api, token, group, lobby, evidence}) : dashboard, détail d'usine, export JSON/CSV et 409
## (appréciation, grille) contre un vrai serveur.
## Échec (code 1) si une vérification manque.
##   Godot --path godot res://scenes/tools/trainer_check/trainer_check.tscn -- [--capture=/dossier] [--live=creds.json]

var _fails := PackedStringArray()
var _capture := ""
var _suffix := ""


func _ready() -> void:
	var args := {}
	for arg in OS.get_cmdline_user_args():
		var pair := arg.trim_prefix("--").split("=", true, 1)
		args[pair[0]] = pair[1] if pair.size() > 1 else ""
	_capture = str(args.get("capture", ""))
	RenderingServer.set_default_clear_color(Ui.BACKDROP)  # comme scenes/main/main.gd
	var size := get_viewport().get_visible_rect().size
	_suffix = "%dx%d" % [DisplayServer.window_get_size().x, DisplayServer.window_get_size().y]
	print("TRAINER_CHECK viewport=%s fenêtre=%s" % [size, _suffix])
	if args.has("live"):
		await _live(JSON.parse_string(FileAccess.get_file_as_string(str(args["live"]))))
	else:
		var fx: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://scenes/tools/fixtures/trainer_views.json"))
		AppConfig.api_base_url = "http://127.0.0.1:9"  # aucun serveur : chaque appel échoue vite
		await _offline(fx)
	for fail in _fails:
		print("ÉCHEC : ", fail)
	print("TRAINER_CHECK ", "KO" if not _fails.is_empty() else "OK")
	get_tree().quit(1 if not _fails.is_empty() else 0)


func _offline(fx: Dictionary) -> void:
	# 1. Vue de séance : équipes du groupe réel, plus l'équipe guidée d'un second groupe réel (les deux modes à l'écran).
	var group: Dictionary = fx["group"].duplicate(true)
	var board: Dictionary = fx["dashboard"].duplicate(true)
	var guided: Dictionary = fx["dashboard_guided"]["teams"][0].duplicate(true)
	guided["name"] = "Équipe MODULIA"
	board["teams"].append(guided)
	group["teams"].append({"lobby_id": guided["lobby_id"], "name": guided["name"], "status": guided["status"], "players": [{"display_name": "Léa Martin", "game_role": "responsable_usine"}], "max_players": 6, "week": 1})
	GmixGroupScreen.current_id = str(group["id"])
	GmixGroupScreen.join_code = ""
	var screen := GmixGroupScreen.new()
	add_child(screen)
	screen.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	await get_tree().create_timer(0.5).timeout  # premier _load : échec réseau attendu
	screen._group = group
	await screen.apply_board(board)
	var seance := _texts(screen)
	_expect(seance, "Dernière actualisation : ", "heure de la dernière actualisation")
	_expect(seance, "automatique toutes les 5 s", "fréquence reçue du serveur")
	_check(screen._performance(null, false) == "Non mesuré (aucune semaine calculée)" and "Production non mesuré" in screen._performance({"production": null, "otif": 97}, true), "KPI null : « Non mesuré », jamais 0")
	print("CONDITIONS ", seance.substr(seance.find("graine"), 260))
	_expect(seance, "Dernière semaine calculée : OTIF 0 % · TRS 0 % · Ruptures cumulées 0 jours-ligne", "KPI de l'équipe 1 (unités de kpi_meta)")
	_expect(seance, "Comparaison par écarts à la référence (spécifications ou aléas imposés différents", "mode de comparaison")
	_expect(seance, "Aucun classement entre équipes", "aucun classement")
	_expect(seance, "graine 7 · difficulté decouverte · 6 semaines · aléas rares (plan : S2 retard transport, S4 commande exceptionnelle) · politique : plan seul · aléas imposés : S2 hausse matieres", "conditions de l'équipe 1")
	_expect(seance, "pilote automatique sur la même spécification : OTIF moyen 100 % · TRS moyen 90,7 %", "référence du pilote")
	_expect(seance, "OTIF -83,4 pts · TRS -90,7 pts", "écarts de l'équipe 1")
	_expect(seance, "OTIF 0 pts · TRS +3,3 pts", "écarts de l'équipe 2")
	_expect(seance, "Définitions des indicateurs", "légende KPI-01")
	_expect(seance, "OTIF moyen (%) · plus haut = mieux · période : semaine ; bilan : moyenne des semaines · cible 95 %, partiel 90 % · commandes échues", "définition OTIF")
	_expect(seance, "sans objet en mode guidé", "référence en mode guidé")
	var perf: Array = screen.find_children("*", "Label", true, false).filter(func(l: Label) -> bool: return l.text.begins_with("Dernière semaine calculée"))
	_check(not perf.is_empty() and "jours où une ligne est arrêtée" in (perf[0] as Label).tooltip_text, "info-bulle des indicateurs")
	_expect(seance, "Ruptures cumulées 0 jours-ligne", "ruptures cumulées (stockouts_total)")
	_expect(seance, "· modifiée à ", "date de mise à jour de l'équipe")
	_expect(seance, "Mode guidé", "mode guidé")
	_expect(seance, "mission 4/4", "progression guidée")
	_expect(seance, "Bilan MODULIA : Production 17\u00a0072", "indicateurs MODULIA")
	_expect(seance, "semaine 3/6", "progression hebdomadaire")
	_expect(seance, "0 crise active (dont 0 critique) · 3 preuves déposées · 0 à évaluer", "à examiner")
	var guided_card := screen.find_child("Team_%s" % "Équipe MODULIA".validate_node_name(), true, false)
	_check(guided_card != null and not "prêts" in _texts(guided_card) and guided_card.find_child("FactoryButton", true, false) == null, "mode guidé : ni « prêts » ni détail d'usine")
	await screen.load_dashboard()
	var line: String = screen._refresh_line.text
	_check("(échec, réessai…)" in line and "Équipe 2" in _texts(screen), "échec réseau : affichage conservé, « %s »" % line)
	await _shot("seance")
	_scroll_to(screen._scroll, guided_card)
	await _shot("seance_guide")
	_scroll_to(screen._scroll, screen.find_child("KpiLegend", true, false))
	await _shot("seance_legende")

	# 1 bis. Détail d'usine de l'équipe 1 (FOR-02).
	var team1_card := screen.find_child("Team_%s" % "Équipe 1".validate_node_name(), true, false)
	(team1_card.find_child("FactoryButton", true, false) as Button).pressed.emit()
	var factory: GmixFactoryView = screen.find_child("FactoryView", false, false)
	_check(factory != null and not screen._main.visible, "détail d'usine ouvert, séance masquée")
	await get_tree().create_timer(0.5).timeout  # relecture : échec réseau attendu
	factory._status.text = ""
	factory.show_data(fx["factory"])
	await get_tree().process_frame
	var fac := _texts(factory)
	_expect(fac, "État courant", "bloc état courant")
	_expect(fac, "Dernière semaine calculée (S2)", "bloc dernière semaine")
	_expect(fac, "14 palettes (1\u00a0636 u.) + 4 en route · point de commande 12 · capacité 24 palettes", "stock matière, en route, seuil, capacité")
	_expect(fac, "capacité 20 palettes · minimum 222 u. · sous le minimum", "produits finis")
	_expect(fac, "commandes dont", "commandes clients")
	_expect(fac, "Réglage · Protection du goulot", "réglages actuels")
	_expect(fac, "17,4 /h attendu · non mesuré réel", "débit attendu contre réel")
	_expect(fac, "M3 · Soudage des équerres (goulot)", "machines et goulot")
	_expect(fac, "Flux par service", "flux par service")
	await _shot("usine")
	_scroll_to(factory._list.get_parent() as ScrollContainer, factory.find_child("LastWeekBlock", true, false))
	await _shot("usine_semaine")
	var unmeasured: Dictionary = fx["factory"].duplicate(true)
	unmeasured["last_week"]["measured"] = false
	factory.show_data(unmeasured)
	await get_tree().process_frame
	_expect(_texts(factory), "Non mesuré : aucune semaine n'a encore été calculée.", "measured == false")
	factory.find_child("FactoryBackButton", true, false).pressed.emit()
	await get_tree().process_frame
	_check(screen._main.visible, "retour du détail d'usine")

	# 2. Vue pédagogique de l'équipe 1, filtres, formulaire d'appréciation.
	var team1 := str(fx["lobby"]["id"])
	screen._pedagogy(team1, "Équipe 1")
	var view: GmixPedagogyView = screen.find_child("PedagogyView", false, false)
	_check(view != null and not screen._main.visible, "vue pédagogique ouverte, vue de séance masquée")
	await get_tree().create_timer(0.5).timeout  # relecture : échec réseau attendu
	view.show_data(fx["lobby"], fx["evidence"]["items"], fx["grid"])
	view._status.text = ""
	await get_tree().process_frame
	var peda := _texts(view)
	_expect(peda, "Courbes d'apprentissage", "courbes des appréciations")
	_expect(peda, "Appréciation (publiée, grille révision 1) : Diagnostic 1 · Chiffrage 3 · Communication non évalué", "scores de la grille configurée")
	_expect(peda, "révision 2 (corrige la révision 1)", "révisions liées")
	_expect(peda, "Action liée · S1 · Léa Martin : Commande po1", "action liée")
	_expect(peda, "Rôles concernés : Responsable de production", "rôles concernés")
	_expect(peda, "Aucune preuve déposée pour l'instant.", "objectif sans preuve")
	_expect(peda, "Révision remplacée par la correction suivante", "révision remplacée signalée")
	_check(not "/ 100" in peda and not "sur 100" in peda, "aucune note sur 100")
	await _shot("pedagogie_objectifs")
	var counts := []
	for i in GmixPedagogyView.FILTERS.size():
		view._filter.select(i)
		view.render()
		await get_tree().process_frame
		counts.append(view._list.get_children().filter(func(n: Node) -> bool: return not n.is_queued_for_deletion() and n is PanelContainer and n.find_child("Objective_*", true, false) != null).size())
	print("FILTRES tous/absente/à évaluer/critique = ", counts)
	_check(counts[1] >= 1 and counts[2] == 0 and counts[3] == 0, "filtres (preuve absente, à évaluer, crise critique) : %s" % str(counts))
	view._filter.select(0)
	view.render()
	await get_tree().process_frame
	var o_app := view.find_child("Objective_o_app", true, false)
	var buttons := o_app.find_children("EvaluateButton", "Button", true, false)
	_check(buttons.size() == 2, "un bouton d'appréciation par révision")
	(buttons[1] as Button).pressed.emit()
	await get_tree().process_frame
	var evaluated := str(fx["evidence"]["items"][1]["id"])
	var body := view.body_for(evaluated)
	print("CORPS PUT (appréciation de la grille 0, grille courante 1) ", body)
	_check(body["scores"] == {"diagnostic": 2, "chiffrage": null, "communication": null}, "scores repris de l'ancienne grille pour les axes communs, « Non évalué » en null")
	_check(body["expected_revision"] == 1 and body["published"] == false, "révision attendue et publication")
	_expect(_texts(view), "Appréciation faite avec la grille révision 0", "changement de grille signalé")
	view.after_save({"ok": false, "status": 409, "error": "Révision périmée"}, false)
	_check("modifiée entre-temps" in view._status.text, "409 : rechargement annoncé")
	await get_tree().create_timer(0.5).timeout
	# Formulaire dynamique : preuve du goulot, appréciée avec la grille à 3 axes (3, 4 et 2 niveaux).
	view.show_data(fx["lobby"], fx["evidence"]["items"], fx["grid"])
	view._status.text = ""
	await get_tree().process_frame
	(view.find_child("Objective_o_goulot", true, false).find_children("EvaluateButton", "Button", true, false)[0] as Button).pressed.emit()
	await get_tree().process_frame
	var form := view.find_child("EvaluationForm", true, false) as Control
	var sizes := ["diagnostic", "chiffrage", "communication"].map(func(a: String) -> int: return (form.find_child("Axis_" + a, true, false) as OptionButton).item_count)
	var picked := ["diagnostic", "chiffrage", "communication"].map(func(a: String) -> int: return (form.find_child("Axis_" + a, true, false) as OptionButton).selected)
	print("FORMULAIRE choix par axe=%s sélection=%s" % [sizes, picked])
	_check(sizes == [4, 5, 3] and picked == [2, 4, 0] and form.find_child("Axis_analyse", true, false) == null, "formulaire construit depuis la grille, scores existants repris")
	var goulot := view.body_for(str(fx["evidence"]["items"][2]["id"]))
	_check(goulot["scores"] == {"diagnostic": 1, "chiffrage": 3, "communication": null} and goulot["expected_revision"] == 1 and goulot["published"] == true, "corps PUT `scores` : %s" % str(goulot))
	_scroll_to(view._list.get_parent() as ScrollContainer, form)
	await _shot("formulaire_grille")

	# Éditeur de grille.
	view.find_child("GridEditorButton", true, false).pressed.emit()
	var editor: GmixGridEditor = view.find_child("GridEditor", false, false)
	await get_tree().create_timer(0.5).timeout
	editor._status.text = ""
	editor.show_data(fx["grid"])
	await get_tree().process_frame
	_check(editor._list.find_children("AxisEdit_*", "", true, false).size() == 3, "3 axes chargés")
	editor.find_child("AddAxisButton", true, false).pressed.emit()
	await get_tree().process_frame
	var gbody := editor.body()
	_check(gbody["axes"].size() == 4 and gbody["expected_revision"] == 1 and gbody["axes"][3]["levels"].size() == 2, "ajout d'un axe, révision attendue : %s" % str(gbody["expected_revision"]))
	editor._axes[3]["id"] = "Chiffrage"
	editor._axes[1]["levels"].append("")
	_check(editor.errors().size() == 2, "identifiant invalide et niveau vide refusés avant envoi : %s" % str(editor.errors()))
	editor._axes[3]["id"] = "chiffrage"
	editor._axes[1]["levels"].pop_back()
	_check(editor.errors().size() == 1 and "déjà utilisé" in editor.errors()[0], "identifiant en double refusé")
	editor._axes.pop_back()
	editor.render()
	editor.after_save({"ok": false, "status": 409, "error": "Grille modifiée ailleurs"})
	_check("modifiée ailleurs" in editor._status.text, "409 grille : rechargement annoncé")
	await get_tree().create_timer(0.5).timeout
	editor.show_data(fx["grid"])
	editor._status.text = ""
	await _shot("grille")
	editor.find_child("GridBackButton", true, false).pressed.emit()
	await get_tree().create_timer(0.5).timeout
	view.show_data(fx["lobby"], fx["evidence"]["items"], fx["grid_default"])
	view._status.text = ""
	await get_tree().process_frame
	buttons = (view.find_child("Objective_o_app", true, false) as Node).find_children("EvaluateButton", "Button", true, false)
	(buttons[1] as Button).pressed.emit()
	await get_tree().process_frame
	form = view.find_child("EvaluationForm", true, false) as Control
	var select := form.find_child("Axis_decision", true, false) as OptionButton
	_check(select.item_count == 4 and select.get_item_text(select.selected) == "Non évalué", "grille par défaut : 4 valeurs par axe, « Non évalué »")
	await get_tree().process_frame
	_scroll_to(view._list.get_parent() as ScrollContainer, view.find_child("EvaluationForm", true, false))
	await _shot("pedagogie")
	view.find_child("PedagogyBackButton", true, false).pressed.emit()
	await get_tree().process_frame
	_check(screen._main.visible, "retour à la vue de séance")
	screen.queue_free()

	# 3. Débrief : par objectif (formateur, export), ancien jeu, score MODULIA.
	Session.lobby = {"id": team1, "is_manager": true, "spec": fx["lobby"]["spec"], "state": {}}
	var page := PanelContainer.new()
	page.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(page)
	var column := Ui.scroll_list(Ui.screen_margin(page), 160)
	GmixDebrief.fill(column, [{"name": "", "report": fx["debrief"]}], str(group["id"]))
	await get_tree().process_frame
	var deb := _texts(page)
	_expect(deb, "BILAN DE LA PARTIE", "bilan visuel")
	_expect(deb, "① Résultats", "navigation du bilan")
	var visual := column.get_child(0) as GmixVisualDebrief
	_check(visual != null, "composant interactif du débrief")
	visual.page = "moments"
	visual.render()
	await get_tree().process_frame
	_expect(_texts(page), "Vos décisions", "frise de décisions")
	visual.page = "learning"
	visual.render()
	await get_tree().process_frame
	_expect(_texts(page), "À toi d'expliquer", "question pédagogique")
	_expect(_texts(page), "Ouvrir la preuve et le retour", "preuves accessibles à la demande")
	_check(page.find_child("ExportJSONButton", true, false) != null and page.find_child("ExportCSVButton", true, false) != null, "boutons d'export (formateur)")
	await get_tree().process_frame
	(column.get_parent() as ScrollContainer).scroll_vertical = 0
	await _shot("debrief_objectifs")
	var old: Dictionary = fx["debrief"].duplicate(true)
	old.erase("objectives")
	Session.lobby = {}
	GmixDebrief.fill(column, [{"name": "", "report": old}])
	await get_tree().process_frame
	_check(page.find_child("ObjectivesHeading", true, false) == null and page.find_child("ExportRow", true, false) == null, "ancien jeu : écran inchangé")
	GmixDebrief.fill(column, [{"name": "", "report": fx["debrief_guided"]}])
	await get_tree().process_frame
	var mod := _texts(page)
	_expect(mod, "78 / 100", "score MODULIA")
	_expect(mod, "Barème fixe MODULIA", "score séparé de l'appréciation")
	_expect(mod, "Pourquoi ce résultat ?", "retours par décision à explorer")
	(column.get_parent() as ScrollContainer).scroll_vertical = 0
	await _shot("debrief_modulia")


## Contre le vrai serveur : dashboard relu, export enregistré, 409 sur une révision périmée.
func _live(creds: Dictionary) -> void:
	AppConfig.api_base_url = str(creds["api"])
	Api.token = str(creds["token"])
	GmixGroupScreen.current_id = str(creds["group"])
	GmixGroupScreen.join_code = ""
	var screen := GmixGroupScreen.new()
	add_child(screen)
	for i in 50:
		if not screen._board.is_empty():
			break
		await get_tree().create_timer(0.1).timeout
	_check(screen._board.size() == 2 and "automatique toutes les 5 s" in screen._refresh_line.text, "dashboard réel : %s" % screen._refresh_line.text)
	# Valeurs attendues lues sur la réponse du serveur (le contrôle sert sur toute séance réelle, pas une seule partie).
	var direct: bool = screen._board.get("comparison", {}).get("ranking_allowed", false)
	var expected_line := "Comparaison directe" if direct else "Comparaison par écarts"
	_check(expected_line in screen._compare_line.text and screen.find_child("KpiLegend", true, false) != null, "comparaison (%s) et légende réelles" % expected_line)
	await _shot("live_seance")
	var factory := GmixFactoryView.open(self, str(creds["lobby"]), "Équipe 1")
	for i in 50:
		if factory.find_child("CurrentBlock", true, false) != null:
			break
		await get_tree().create_timer(0.1).timeout
	_check(factory.find_child("LastWeekBlock", true, false) != null, "détail d'usine réel : %s" % factory._status.text)
	await _shot("live_usine")
	factory.queue_free()
	var editor := GmixGridEditor.open(self, str(creds["lobby"]), "Équipe 1")
	for i in 50:
		if not editor._axes.is_empty():
			break
		await get_tree().create_timer(0.1).timeout
	var axes_count := editor._axes.size()
	await _shot("live_grille")
	var stale_grid: Dictionary = await Api.put_json("/api/v1/lobbies/%s/evaluation-grid" % creds["lobby"], editor.body().merged({"expected_revision": 0}, true))
	editor.after_save(stale_grid)
	_check(axes_count >= 1 and editor._axes.size() == axes_count and stale_grid["status"] == 409 and "modifiée ailleurs" in editor._status.text, "grille réelle (révision %d) et 409 : %s" % [editor._revision, editor._status.text])
	editor.queue_free()
	for fmt: String in ["json", "csv"]:
		var res := await GmixDebrief.export_report(self, str(creds["lobby"]), fmt)
		var text := FileAccess.get_file_as_string(str(res["path"])) if res["ok"] else ""
		print("EXPORT %s : %s (%d octets)" % [fmt, res["text"], text.length()])
		_check(res["ok"] and (text.begins_with("objectif;") if fmt == "csv" else JSON.parse_string(text) is Dictionary), "export %s" % fmt)
	var view := GmixPedagogyView.open(self, str(creds["lobby"]), "Équipe 1")
	for i in 50:
		if not view._items.is_empty():
			break
		await get_tree().create_timer(0.1).timeout
	var listed: Dictionary = await Api.get_json("/api/v1/lobbies/%s/evidence?limit=100" % creds["lobby"])
	var served: int = (listed["data"]["items"] as Array).size() if listed["ok"] else -1
	_check(served >= 1 and view._items.size() == served, "preuves réelles lues : %d (serveur : %d)" % [view._items.size(), served])
	await _shot("live_pedagogie")
	var stale: Dictionary = await Api.put_json("/api/v1/lobbies/%s/evaluations/%s" % [creds["lobby"], creds["evidence"]], {"comment": "x", "expected_revision": 0})
	view.after_save(stale, false)
	_check(stale["status"] == 409 and "modifiée entre-temps" in view._status.text, "409 réel : %s" % view._status.text)


## Place `node` en haut de la zone défilante (ensure_control_visible le laisserait en bas).
func _scroll_to(scroll: ScrollContainer, node: Control) -> void:
	await get_tree().process_frame
	scroll.scroll_vertical = int(node.global_position.y - scroll.get_child(0).global_position.y)


func _shot(name: String) -> void:
	await get_tree().process_frame
	await get_tree().process_frame
	if _capture.is_empty():
		return
	await RenderingServer.frame_post_draw
	var path := _capture.path_join("%s_%s.png" % [name, _suffix])
	get_viewport().get_texture().get_image().save_png(path)
	print("CAPTURE ", path)


func _expect(text: String, part: String, what: String) -> void:
	_check(part in text, "%s (attendu : « %s »)" % [what, part])


func _check(ok: bool, what: String) -> void:
	if not ok:
		_fails.append(what)


func _texts(node: Node) -> String:
	var out := ""
	for child in node.get_children():
		if child.is_queued_for_deletion():
			continue
		if child is Label:
			out += (child as Label).text + "\n"
		elif child is Button:
			out += (child as Button).text + "\n"
		elif child is RichTextLabel:
			out += (child as RichTextLabel).get_parsed_text() + "\n"
		out += _texts(child)
	return out
