class_name GmixCommandDeck
extends RefCounted
## Poste de commandes : une carte par vraie action, un seul réglage ouvert à la fois.
const COPY := {
	"commander_mp": ["ACHATS", "Commander la matière", "Fournisseur · quantité de palettes", "approvisionnement"],
	"lancer_of": ["PRODUCTION", "Lancer un ordre", "Ligne · nombre de lots", "production"],
	"proteger_goulot": ["FLUX", "Protéger le goulot", "Tampon · relève des pauses", "production"],
	"preventif": ["MAINTENANCE", "Planifier l'entretien", "Ligne · machines concernées", "maintenance"],
	"pieces_rechange": ["PIÈCES", "Préparer les rechanges", "Machines · niveau de stock", "maintenance"],
	"priorite_reparation": ["DÉPANNAGE", "Prioriser les réparations", "Ordre d'arrivée · goulot", "maintenance"],
}

static func actions() -> Array:
	var result: Array = []
	for module: Dictionary in Session.spec().get("modules", []):
		for action: Dictionary in module.get("actions", []):
			result.append({"module": module, "action": action, "reason": Session.action_block(str(module["id"]), str(action["id"]))})
	result.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return str(a["reason"]).is_empty() and not str(b["reason"]).is_empty())
	return result

static func build(parent: Control, tablet: GmixTablet) -> void:
	var all := actions()
	var heading := Ui.hbox(parent)
	heading.add_child(Ui.label("Commandes", 22, GmixGameSkin.TEXT, true))
	heading.add_child(Ui.badge("1–9 : choisir une commande", GmixGameSkin.ACCENT))
	var layout := Ui.hbox(parent, 16)
	var list := Ui.vbox(layout, 6)
	list.custom_minimum_size.x = 260
	list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	list.size_flags_stretch_ratio = 0.9
	if all.is_empty():
		Ui.empty_state(list, "Aucune commande manuelle dans ce scénario.")
		return
	if not all.any(func(row: Dictionary) -> bool: return row["action"]["id"] == tablet.command_id):
		tablet.command_id = str(all[0]["action"]["id"])
	var chosen: Dictionary = all[0]
	for i in all.size():
		var row: Dictionary = all[i]
		var action: Dictionary = row["action"]
		var copy: Array = COPY.get(str(action["id"]), [str(row["module"]["title"]).to_upper(), str(action["label"]), "Régler et confirmer", str(row["module"]["id"])])
		var selected: bool = action["id"] == tablet.command_id
		if selected:
			chosen = row
		var button := Ui.button(str(copy[1]), tablet.choose_command.bind(str(action["id"])), false, str(copy[3]))
		GmixGameSkin.navigation(button, selected)
		button.alignment = HORIZONTAL_ALIGNMENT_LEFT
		button.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		button.custom_minimum_size.y = 44
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		list.add_child(button)
		button.tooltip_text = "%d · %s%s" % [i + 1, copy[2], "\n" + str(row["reason"]) if not str(row["reason"]).is_empty() else ""]
	var detail := Ui.vbox(Ui.panel(layout), 12)
	detail.get_parent().size_flags_horizontal = Control.SIZE_EXPAND_FILL
	detail.get_parent().size_flags_stretch_ratio = 1.35
	detail.get_parent().size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	detail.set_meta("command_deck", true)
	var action: Dictionary = chosen["action"]
	var module: Dictionary = chosen["module"]
	detail.add_child(Ui.label(str(action["label"]), 24, GmixGameSkin.TEXT, true))
	var owner := Session.action_owner(str(module["id"]), str(action["id"]))
	detail.add_child(Ui.badge(GameText.role_title(Session.spec(), owner), GmixGameSkin.BLUE))
	if not str(chosen["reason"]).is_empty():
		detail.add_child(Ui.label(str(chosen["reason"]), Ui.MIN_FONT, GmixGameSkin.AMBER, true))
	else:
		detail.add_child(Ui.badge("Disponible", GmixGameSkin.ACCENT))
	var shortcuts := Ui.flow(detail, 8)
	shortcuts.add_child(Ui.button("Aller au poste", tablet.visit_action.bind(str(module["id"])), false, "map"))
	shortcuts.add_child(Ui.button("Calculer", tablet.open_basic.bind("surexel"), false, "tools"))
	if tablet.action_builder.is_valid():
		tablet.action_builder.call(detail, module, action)
	detail.add_child(Ui.label("Effet mesuré après simulation de la semaine", Ui.MIN_FONT, GmixGameSkin.MUTED, true))
