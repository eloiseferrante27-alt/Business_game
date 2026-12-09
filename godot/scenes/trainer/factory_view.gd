class_name GmixFactoryView
extends PanelContainer
## Détail d'une usine pour le formateur (cahier FOR-02), ouvert depuis une équipe de la vue de séance.
## GET /lobbies/{id}/factory. Deux blocs toujours séparés : « État courant » (stocks, en route, seuils, ordres, réglages)
## et « Dernière semaine calculée » (indicateurs, flux par service, débit attendu et réel par ligne, machines).
## `last_week.measured == false` ou valeur null : « Non mesuré », jamais 0. Rien n'est recalculé ici.

signal closed

const CUSTOMER_SHOWN := 8  # shortcut: les 8 premières commandes clients seulement, ajouter un défilement dédié si besoin
const ORDER_STATUS := {"en_retard": "en retard", "en_cours": "en cours", "attente": "en attente", "livree": "livrée", "expediee": "expédiée"}
const MACHINE_STATE := {"arret": "à l'arrêt", "marche": "en marche", "panne": "en panne", "reglage": "en réglage", "attente": "en attente"}
const WEEK_KPI := {"otif": "OTIF", "trs": "TRS", "stockouts": "Ruptures de la semaine", "cash": "Trésorerie", "good_share": "Part de bons"}
const SETTINGS := {"priority": "Priorité des commandes", "protect": "Protection du goulot", "preventive": "Entretien préventif", "spares": "Pièces de rechange"}

var lobby_id := ""
var team_name := ""
var _list: VBoxContainer
var _status: Label


static func open(parent: Control, lobby: String, team: String) -> GmixFactoryView:
	var view := GmixFactoryView.new()
	view.lobby_id = lobby
	view.team_name = team
	view.name = "FactoryView"
	parent.add_child(view)
	return view


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var bg := StyleBoxFlat.new()
	bg.bg_color = Ui.BACKDROP
	add_theme_stylebox_override("panel", bg)
	var column := Ui.vbox(Ui.screen_margin(self), 10)
	var header := Ui.hbox(column)
	header.add_child(Ui.label("Détail d'usine · %s" % team_name, 26, Color.WHITE, true))
	var refresh := Ui.button("Actualiser", reload)
	refresh.name = "FactoryRefreshButton"
	header.add_child(refresh)
	var back := Ui.button("Retour à la séance", func() -> void:
		closed.emit()
		queue_free()
	)
	back.name = "FactoryBackButton"
	header.add_child(back)
	_status = Ui.label("", 0, Ui.ACCENT, true)
	_status.name = "FactoryStatus"
	column.add_child(_status)
	_list = Ui.scroll_list(column, 120)
	if not lobby_id.is_empty():
		reload()


func reload() -> void:
	var res: Dictionary = await Api.get_json("/api/v1/lobbies/%s/factory" % lobby_id)
	if not is_inside_tree():
		return
	if not res["ok"]:
		_status.text = "Lecture impossible : %s" % res["error"]  # l'affichage précédent reste
		return
	_status.text = ""
	show_data(res["data"])


func show_data(data: Dictionary) -> void:
	Ui.clear(_list)
	var head := "Semaine %s/%s" % [GameText.number(data.get("week")), GameText.number(data.get("weeks"))]
	if data.get("day") != null:
		head += " · jour %d" % int(data["day"])
	if data.get("status") == "finished":
		head += " · partie terminée"
	_list.add_child(Ui.label(head, 0, Ui.MUTED))
	_current(data.get("current", {}))
	_last_week(data.get("last_week", {}), data.get("kpi_meta", []))


static func _nm(value: Variant, unit := "") -> String:
	return "non mesuré" if value == null else GameText.kpi_value(unit, value)


func _block(title: String, node_name: String) -> VBoxContainer:
	var box := Ui.vbox(Ui.panel(_list), 6)
	box.name = node_name
	box.add_child(Ui.label(title, 22, Ui.ACCENT, true))
	return box


func _row(box: Control, key: String, value: String, color := Ui.TEXT) -> void:
	var row := Ui.hbox(box, 12)
	var name_label := Ui.label(key, 0, Ui.MUTED, true)
	name_label.size_flags_horizontal = Control.SIZE_FILL
	name_label.custom_minimum_size.x = 190
	row.add_child(name_label)
	row.add_child(Ui.label(value, 0, color, true))


func _current(cur: Dictionary) -> void:
	var box := _block("État courant", "CurrentBlock")
	var in_transit := 0
	for c: Dictionary in cur.get("mp", []):
		var pending := int(c.get("pending", 0))
		in_transit += pending
		var low: bool = int(c.get("pallets", 0)) + pending <= int(c.get("reorder_point", 0))
		var text := "%s palettes (%s u.) + %s en route · point de commande %s · capacité %s palettes" % [GameText.number(c.get("pallets")), GameText.number(c.get("quantity")), GameText.number(pending), GameText.number(c.get("reorder_point")), GameText.number(c.get("capacity_pallets"))]
		_row(box, "Matière · %s" % c.get("name", c.get("component_id", "")), text + (" · sous le point de commande" if low else ""), Ui.WARN if low else Ui.TEXT)
	var pf: Variant = cur.get("pf")
	if pf is Dictionary:
		var short: bool = pf.get("min") != null and int(pf.get("quantity", 0)) < int(pf["min"])
		var text := "%s u. (%s palettes) · capacité %s palettes · minimum %s u." % [GameText.number(pf.get("quantity")), GameText.number(pf.get("pallets")), GameText.number(pf.get("capacity_pallets")), GameText.number(pf.get("min"))]
		_row(box, "Produits finis", text + (" · sous le minimum" if short else ""), Ui.WARN if short else Ui.TEXT)
	_row(box, "Quarantaine", "%s u." % GameText.number(cur.get("quarantine")) if cur.get("quarantine") != null else "non suivie")
	var spares: Array = cur.get("spares", []) if cur.get("spares") is Array else []
	if not spares.is_empty():
		_row(box, "Pièces de rechange", " · ".join(spares.map(func(s: Dictionary) -> String:
			return "%s : %s/%s (+%s commandées, %s pannes en attente)" % [s.get("name", s.get("type", "")), GameText.number(s.get("quantity")), GameText.number(s.get("target")), GameText.number(s.get("pending")), GameText.number(s.get("waiting"))])))
	var orders: Array = cur.get("pending_orders", [])
	if orders.is_empty():
		_row(box, "Commandes matière en route", "aucune listée" + (" (détail non transmis : %d palettes en route ci-dessus)" % in_transit if in_transit > 0 else ""), Ui.MUTED)
	else:
		_row(box, "Commandes matière en route", " · ".join(orders.map(_pending_text)))
	var ofs: Array = cur.get("production_orders", [])
	_row(box, "OF ouverts", "aucun" if ofs.is_empty() else " · ".join(ofs.map(func(o: Dictionary) -> String:
		return "%s · %s · %s u. (%s lots), %s bons · %s" % [o.get("id", ""), o.get("line_id", ""), GameText.number(o.get("quantity")), GameText.number(o.get("lots")), GameText.number(o.get("good")), ORDER_STATUS.get(str(o.get("status")), str(o.get("status")))])))
	var customers: Array = cur.get("customer_orders", [])
	var late := customers.filter(func(o: Dictionary) -> bool: return o.get("status") == "en_retard").size()
	var shown := customers.slice(0, CUSTOMER_SHOWN).map(func(o: Dictionary) -> String:
		return "%s : %s u. pour J%s, %s expédiés, %s" % [o.get("id", ""), GameText.number(o.get("quantity")), GameText.number(o.get("due_day")), GameText.number(o.get("shipped")), ORDER_STATUS.get(str(o.get("status")), str(o.get("status")))])
	var text := "%d commandes dont %d en retard" % [customers.size(), late]
	if not shown.is_empty():
		text += " · " + " · ".join(shown) + (" · …" if customers.size() > CUSTOMER_SHOWN else "")
	_row(box, "Commandes clients", text, Ui.WARN if late > 0 else Ui.TEXT)
	var settings: Variant = cur.get("settings")
	if settings is Dictionary:
		for key: String in settings:
			_row(box, "Réglage · %s" % SETTINGS.get(key, key), _setting_text(settings[key]))


static func _pending_text(o: Dictionary) -> String:
	var what := str(o.get("component", o.get("component_id", "")))
	var qty := "%s palettes" % GameText.number(o["pallets"]) if o.get("pallets") != null else "%s u." % GameText.number(o.get("quantity"))
	var when := "arrivée S%s" % GameText.number(o["arrival_week"]) if o.get("arrival_week") != null else ("échéance J%s" % GameText.number(o["due_day"]) if o.get("due_day") != null else "")
	return "%s %s : %s, %s" % [o.get("id", ""), what, qty, when]


static func _setting_text(value: Variant) -> String:
	if value == null:
		return "par défaut"
	if value is Dictionary:
		var parts := PackedStringArray()
		for k: String in value:
			parts.append("%s : %s" % [k, str(value[k]).replace("_", " ")])
		return ", ".join(parts)
	return str(value).replace("_", " ")


func _last_week(last: Dictionary, meta: Array) -> void:
	var report: Variant = last.get("report")
	var week := " (S%d)" % int(report["week"]) if report is Dictionary and report.get("week") != null else ""
	var box := _block("Dernière semaine calculée%s" % week, "LastWeekBlock")
	if not last.get("measured", false):
		box.add_child(Ui.label("Non mesuré : aucune semaine n'a encore été calculée.", 0, Ui.MUTED, true))
		return
	var kpis: Dictionary = last.get("kpis", {}) if last.get("kpis") is Dictionary else {}
	var parts := PackedStringArray()
	for m: Dictionary in meta:
		if kpis.has(m["id"]):
			parts.append("%s %s" % [WEEK_KPI.get(m["id"], m["label"]), _nm(kpis[m["id"]], str(m.get("unit", "")))])  # `stockouts` : la semaine, pas la partie
	if not parts.is_empty():
		_row(box, "Indicateurs de la semaine", " · ".join(parts))
	var services: Array = last.get("services", [])
	if not services.is_empty():
		var moving := services.filter(func(s: Dictionary) -> bool: return int(s.get("inputs", 0)) + int(s.get("outputs", 0)) > 0)
		var text := " · ".join(moving.map(func(s: Dictionary) -> String:
			var id := str(s.get("id", ""))
			var line := "%s " % id.get_slice("-", 0).to_upper() if "-" in id else ""  # « l1-m1 » : machine de la ligne 1
			return "%s%s : %s entrés, %s sortis" % [line, s.get("label", id), GameText.number(s.get("inputs")), GameText.number(s.get("outputs"))]))
		var idle := services.size() - moving.size()
		if idle > 0:
			text += ("%s%d services sans mouvement (0 entré, 0 sorti)" % [" · " if not moving.is_empty() else "", idle])
		_row(box, "Flux par service", text)
	for line: Dictionary in last.get("lines", []):
		var b: Variant = line.get("bottleneck")
		var lbox := Ui.vbox(box, 4)
		lbox.name = "Line_%s" % str(line.get("id", "")).validate_node_name()
		lbox.add_child(HSeparator.new())
		lbox.add_child(Ui.label(str(line.get("name", line.get("id", ""))), 0, Ui.ACCENT, true))
		_row(lbox, "Goulot", str(b.get("name", "")) if b is Dictionary else "non identifié")
		_row(lbox, "Débit attendu / réel", "%s /h attendu · %s réel (théorique %s /h)" % [_nm(line.get("expected_h")), "%s /h" % GameText.number(line["real_h"]) if line.get("real_h") != null else "non mesuré", _nm(line.get("theoretical_h"))])
		_row(lbox, "TRS · encours", "TRS %s · encours %s · capacité %s" % [_nm(line.get("trs"), "%"), _nm(line.get("wip")), _nm(line.get("capacity"))])
		for m: Dictionary in line.get("machines", []):
			var broken: bool = int(m.get("failures", 0)) > 0 or m.get("state") == "panne"
			var text := "%s · %s panne(s), arrêt %s min · disponibilité %s · produits %s · tampon %s/%s" % [MACHINE_STATE.get(str(m.get("state")), str(m.get("state"))), GameText.number(m.get("failures")), GameText.number(m.get("downtime_min")), _nm(m.get("availability"), "%"), GameText.number(m.get("produced")), GameText.number(m.get("buffer")), GameText.number(m.get("buffer_max"))]
			_row(lbox, "%s%s" % [m.get("name", m.get("id", "")), " (goulot)" if m.get("bottleneck") else ""], text, Ui.WARN if broken else Ui.TEXT)
