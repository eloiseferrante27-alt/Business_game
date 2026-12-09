class_name GmixBasicTools
extends VBoxContainer
## Outils de base de la tablette, inspirés de ceux de la contribution Amine (SurExel, carte du trafic) : SurExel, Carte
## du monde, Recherche internet. Toujours disponibles, sans règle de jeu ; les feuilles SurExel sont gardées (et
## enregistrées sur le serveur) par la tablette : choix de la feuille, import et édition lui sont renvoyés.

signal visit_requested(department_id: String)
signal picked(id: String)
signal sheet_picked(sheet_id: String)  # "" : nouvelle feuille libre
signal sheet_edited
signal import_rows(rows: Array)

const TOOLS :=[["surexel", "SurExel"], ["carte", "Carte du monde"], ["recherche", "Recherche internet"]]
const SEARCH_URL := "https://duckduckgo.com/?q=%s"

var tool := "surexel"
var sheet: Array = []  # cellules SurExel (tableau de la tablette : survit à la reconstruction)
var sheet_id := ""
var sheet_ids: Array = []  # feuilles connues (mission et tentative en cours)
var sheet_note := ""  # état de l'enregistrement, dit par la tablette
var _stage: VBoxContainer


func _ready() -> void:
	add_theme_constant_override("separation", 10)
	var row := Ui.flow(self, 8)
	for entry: Array in TOOLS:
		row.add_child(Ui.button(entry[1], _pick.bind(entry[0]), entry[0] == tool))
	_stage = Ui.vbox(self, 8)
	_render()


func _pick(id: String) -> void:
	picked.emit(id)  # la tablette garde l'outil choisi et se reconstruit


func _render() -> void:
	var spec := Session.spec()
	var state := Session.state()
	match tool:
		"carte":
			var map := GmixWorldMap.new()
			map.world = spec.get("world", {})
			var controls := Ui.flow(_stage, 6)
			controls.add_child(Ui.button("−", map.change_zoom.bind(1.0 / 1.3)))
			controls.add_child(Ui.button("+", map.change_zoom.bind(1.3)))
			controls.add_child(Ui.button("Ma position", map.focus_player, false, "map"))
			controls.add_child(Ui.button("Tout voir", map.reset_view))
			var network_button := Ui.button("Réseau logistique", func() -> void: pass)
			network_button.pressed.connect(func() -> void:
				map.network = not map.network
				network_button.text = "Plan de l'usine" if map.network else "Réseau logistique"
				map.reset_view())
			controls.add_child(network_button)
			_stage.add_child(map)
			var legend := Ui.flow(_stage, 8)
			legend.add_child(Ui.badge("▲ Vous", GmixGameSkin.ACCENT))
			legend.add_child(Ui.badge("● Services", GmixGameSkin.TEXT))
			legend.add_child(Ui.badge("! Crise ouverte", GmixGameSkin.RED))
			legend.add_child(Ui.badge("━ Trajet actif", GmixWorldMap.GPS))
			var selection := Ui.hbox(_stage, 8)
			var caption := Ui.label("Clique sur un service pour choisir ta destination.", Ui.MIN_FONT, Ui.MUTED, true)
			selection.add_child(caption)
			var visit := Ui.button("S'y rendre", func() -> void: visit_requested.emit(map.selected_id), true)
			visit.disabled = true
			selection.add_child(visit)
			map.selected.connect(func(dept: Dictionary) -> void:
				caption.text = str(dept.get("label", "Service"))
				visit.disabled = dept.get("external", false)
				visit.tooltip_text = "Site externe : consulter le réseau logistique." if visit.disabled else "Rejoindre ce service dans le monde")

		"recherche":
			_stage.add_child(Ui.label("Cherchez une notion (OTIF, TRS, point de commande…) : les résultats s'ouvrent dans votre navigateur.", 15, Ui.MUTED, true))
			var row := Ui.hbox(_stage)
			var query := Ui.field("Votre recherche", false, 360)
			query.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			row.add_child(query)
			var go := func(_t: String = "") -> void: _search(query.text)
			query.text_submitted.connect(go)
			row.add_child(Ui.button("Rechercher", go, true))
		_:
			var excel := GmixSurExel.new()
			excel.cells = sheet
			excel.edited.connect(func() -> void: sheet_edited.emit())
			var sheets := Ui.flow(_stage, 8)
			sheets.add_child(Ui.label("Feuille :", 0, Ui.MUTED))
			var pick := Ui.select(sheet_ids)
			pick.selected = sheet_ids.find(sheet_id)
			pick.item_selected.connect(func(i: int) -> void: sheet_picked.emit(str(sheet_ids[i])))
			pick.custom_minimum_size.x = 180
			sheets.add_child(pick)
			sheets.add_child(Ui.button("Nouvelle feuille", func() -> void: sheet_picked.emit(""), false, "plus"))
			sheets.add_child(Ui.label(sheet_note, 15, Ui.MUTED, true))
			var row := Ui.flow(_stage, 8)
			row.add_child(Ui.button("Importer les KPI par bloc", func() -> void: import_rows.emit(GmixBlockKpis.sheet(spec, state))))
			row.add_child(Ui.button("Vider la feuille", func() -> void:
				GmixSurExel.fill(sheet, [])
				sheet_edited.emit()
				excel.refresh()))
			var prep := Ui.flow(_stage, 8)
			for component: Dictionary in state.get("factory", {}).get("stocks", {}).get("mp", []):
				prep.add_child(Ui.button("Calcul de couverture · %s" % component.get("name", "matière"), func() -> void: import_rows.emit(coverage_sheet(component, int(state.get("week", 0))))))
			_stage.add_child(Ui.label("Les calculs préparent vos décisions. Une feuille ne passe aucune commande : confirmez ensuite votre choix au poste du service concerné.", Ui.MIN_FONT, Ui.MUTED, true))
			_stage.add_child(excel)


func _search(text: String) -> void:
	if not text.strip_edges().is_empty():
		OS.shell_open(SEARCH_URL % text.strip_edges().uri_encode())


## Hypothèse de consommation laissée au joueur ; données observées datées, formules modifiables.
static func coverage_sheet(component: Dictionary, week: int) -> Array:
	return [
		["Couverture matière (palettes)", "S%d · %s" % [week, component.get("name", "")]],
		["Stock actuel (palettes)", component.get("pallets", "")],
		["Commandes en route (palettes)", component.get("pending", "")],
		["Point de commande (palettes)", component.get("reorder_point", "")],
		["Capacité du magasin (palettes)", component.get("capacity_pallets", "")],
		["Consommation prévue par semaine (à saisir)", ""],
		["Couverture actuelle (semaines)", '=SI(B6>0;B2/SI(B6>0;B6;1);"Saisir la consommation en B6")'],
		["Écart au point de commande (palettes)", "=MAX(0;B4-B2-B3)"],
		["Place disponible (palettes)", "=MAX(0;B5-B2-B3)"],
		["À vérifier avant de commander", "Délai fournisseur, minimum, coût et trésorerie"],
	]
