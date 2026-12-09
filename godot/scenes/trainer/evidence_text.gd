class_name GmixEvidence
extends RefCounted
## Preuves et appréciations (cahier EVA-03), partagées par la vue pédagogique du formateur et le débrief par objectif.
## La grille vient du serveur (GET /lobbies/{id}/evaluation-grid : 1 à 8 axes, 2 à 5 niveaux) ; AXES n'en est que la
## valeur par défaut hors ligne. « Non évalué » (null) n'est pas 0. Aucune pondération, aucune note globale : chaque axe
## reste affiché seul.

## [clé API, libellé, libellés des niveaux 0, 1, 2] (grille par défaut, page 11 du cahier).
const AXES := [
	["diagnostic", "Diagnostic", ["Absent / incohérent", "Partiellement étayé", "Faits pertinents et problème identifié"]],
	["analyse", "Analyse", ["Aucun calcul exploitable", "Calcul incomplet ou limite ignorée", "Calcul cohérent et hypothèses explicites"]],
	["decision", "Décision", ["Sans lien avec le problème", "Réponse plausible peu justifiée", "Arbitrage compatible avec contraintes et rôle"]],
	["reflexion", "Réflexion", ["Aucune explication", "Conséquence décrite", "Conséquences et alternative discutées"]],
]
const NOT_RATED := "Non évalué"
const MISSION_STATUS := {"a_decouvrir": "à découvrir", "en_travail": "en travail", "preuve_deposee": "preuve déposée", "evaluee": "évaluée"}


## Titre du rôle dans la spec ; sans spec, l'identifiant lisible (« responsable_flux » -> « Responsable flux »).
static func role(spec: Dictionary, role_id: Variant) -> String:
	if role_id == null:
		return "sans rôle"
	var title := GameText.role_title(spec, role_id)
	if title != str(role_id):
		return title
	title = title.replace("_", " ")
	return title.left(1).to_upper() + title.substr(1)


static func missions_line(missions: Array) -> String:
	if missions.is_empty():
		return "aucune mission liée"
	return ", ".join(missions.map(func(m: Dictionary) -> String:
		return "%s (%s)" % [m.get("title", m.get("id", "")), MISSION_STATUS.get(str(m.get("status")), str(m.get("status")))]))


## « Léa Martin · Gestionnaire de flux · semaine 2 · révision 2 (corrige la révision 1) · partagée avec l'équipe »
static func header(spec: Dictionary, e: Dictionary) -> String:
	var when := "étape %s" % e["step"] if e.get("step") != null else ("semaine %d" % int(e["week"]) if e.get("week") != null else "")
	var revision := int(e.get("revision", 1))
	var text := "%s · %s · %s · révision %d" % [e.get("author", "?"), role(spec, e.get("role_id")), when, revision]
	if e.get("parent_id") != null:
		text += " (corrige la révision %d)" % (revision - 1)
	return text + (" · partagée avec l'équipe" if e.get("shared") else " · privée")


## Grille par défaut au format du serveur ({revision, axes:[{id, label, levels}]}).
static func default_grid() -> Dictionary:
	return {"revision": 0, "axes": AXES.map(func(a: Array) -> Dictionary: return {"id": a[0], "label": a[1], "levels": a[2]})}


## « Diagnostic 2 · Chiffrage 3 · Communication non évalué » : les axes de `scores` (sinon les quatre colonnes
## historiques) côte à côte, sans total. Libellés et ordre de `grid` quand l'axe y figure.
static func evaluation_line(ev: Dictionary, grid := {}) -> String:
	var scores: Dictionary = (ev["scores"] as Dictionary).duplicate() if ev.get("scores") is Dictionary else {}
	if scores.is_empty():
		for axis: Array in AXES:
			scores[axis[0]] = ev.get(axis[0])
	var labels := {}
	for axis: Array in AXES:
		labels[axis[0]] = axis[1]
	var order: Array = []
	for axis: Dictionary in grid.get("axes", []):
		labels[axis["id"]] = axis["label"]
		if scores.has(axis["id"]):
			order.append(axis["id"])
	for axis: Array in AXES:  # axes hors grille : ordre historique, puis les autres par ordre alphabétique
		if scores.has(axis[0]) and not axis[0] in order:
			order.append(axis[0])
	var rest: Array = scores.keys().filter(func(k: String) -> bool: return not k in order)
	rest.sort()
	var parts := PackedStringArray()
	for id: String in order + rest:
		var value: Variant = scores[id]
		var name: String = labels.get(id, id.replace("_", " ").capitalize())
		parts.append("%s %s" % [name, NOT_RATED.to_lower() if value == null else str(int(value))])
	return " · ".join(parts)


## Une preuve en lignes de texte (les Label n'interprètent pas le BBCode : pas d'échappement) ; l'appréciation si l'API
## l'a fournie (formateur, ou auteur d'une appréciation publiée).
static func add(box: Control, spec: Dictionary, e: Dictionary, grid := {}) -> VBoxContainer:
	var card := Ui.vbox(box, 4)
	card.name = "Evidence_%s" % str(e.get("id", "")).left(8)
	card.add_child(Ui.label(header(spec, e), 0, Ui.MUTED, true))
	card.add_child(Ui.label("Diagnostic : %s" % e.get("diagnostic", ""), 0, Ui.TEXT, true))
	card.add_child(Ui.label("Justification : %s" % e.get("justification", ""), 0, Ui.TEXT, true))
	for ref: Dictionary in e.get("action_refs", []):
		card.add_child(Ui.label("Action liée · S%d · %s : %s" % [int(ref.get("week", 0)), ref.get("by", ""), ref.get("summary", "")], 0, Ui.MUTED, true))
	var extract: Variant = e.get("sheet_extract")
	if extract is Array and not (extract as Array).is_empty():
		card.add_child(Ui.label("Extrait de feuille : %d lignes" % (extract as Array).size(), 0, Ui.MUTED, true))
	var ev: Variant = e.get("evaluation")
	if ev is Dictionary:
		var state := "publiée" if ev.get("published") else "non publiée"
		if ev.get("grid_revision") != null:
			state += ", grille révision %d" % int(ev["grid_revision"])
		var line := "Appréciation (%s) : %s" % [state, evaluation_line(ev, grid)]
		card.add_child(Ui.label(line, 0, Ui.ACCENT, true))
		if not str(ev.get("comment", "")).is_empty():
			card.add_child(Ui.label("Commentaire : %s" % ev["comment"], 0, Ui.TEXT, true))
	return card
