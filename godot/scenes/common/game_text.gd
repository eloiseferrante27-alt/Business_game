class_name GameText
extends RefCounted
## Mise en forme des données de jeu renvoyées par l'API (semaine, indicateurs, postes, tableau de bord, débrief,
## spec) en BBCode pour RichTextLabel. Tout texte venant de l'API ou de l'IA passe par esc() : un « [ » ne doit
## jamais être lu comme une balise.

static var GREEN := UiTokens.OK_HEX
static var ORANGE := UiTokens.WARN_HEX
static var GREY := UiTokens.MUTED_HEX
## Indicateurs de l'état public : [id, nom, unité, clé de l'objectif dans targets ("" : aucun), plus haut = mieux].
const KPIS := [
	["otif", "OTIF", "%", "otif", true],
	["service", "Taux de service", "%", "", true],
	["trs", "TRS moyen", "%", "trs", true],
	["stockouts", "Références en rupture", "", "stockouts", false],
	["coverage_days", "Couverture du stock", "j", "", true],
	["stock_value", "Stock immobilisé", "€", "", false],
	["cash", "Trésorerie", "€", "cash_final", true],
	["margin", "Résultat de la semaine", "€", "", true],
]
const HEADLINE_KPIS := ["otif", "trs", "stockouts", "cash"]
const SCREEN_KPIS := ["otif", "trs", "stockouts", "coverage_days", "cash"]
const LEVELS := {"aucune": "aucun entretien", "preventive": "entretien préventif", "renforcee": "entretien renforcé"}
const MODES := {"economique": "groupage", "standard": "messagerie", "express": "express"}
const PRICES := {"0.9": "promotion (-10 %)", "1.0": "prix catalogue", "1.1": "prix +10 %"}
const LINE_STATES := {"ok": "en marche", "alerte": "sous l'objectif de TRS", "arret": "en panne"}
## États d'une machine d'usine (MachineState, ADR 0007 annexe §1).
const MACHINE_STATES := {
	"arret": "à l'arrêt", "marche": "en marche", "pause": "en pause", "reglage": "en réglage", "panne": "en panne",
	"attente_matiere": "attend de la matière", "sortie_pleine": "sortie pleine",
}
const COSTS := {
	"achats": "achats", "production": "production", "maintenance": "maintenance", "controle": "contrôle",
	"transport": "transport", "possession": "possession du stock", "interets": "intérêts",
}


static func esc(text: Variant) -> String:
	return str(text).replace("[", "[lb]")


static func number(value: Variant) -> String:
	if value == null:
		return "-"
	var f := float(value)
	if absf(f) >= 1000.0 or is_equal_approx(f, roundf(f)):
		return grouped(roundi(f))
	return ("%.1f" % f).replace(".", ",")


## 12345 -> « 12 345 » (espaces insécables : un nombre ne se coupe pas en fin de ligne).
static func grouped(value: int) -> String:
	var digits := str(absi(value))
	var out := ""
	while digits.length() > 3:
		out = "\u00a0" + digits.right(3) + out
		digits = digits.left(digits.length() - 3)
	return ("-" if value < 0 else "") + digits + out


static func money(value: Variant) -> String:
	return "-" if value == null else "%s\u00a0€" % grouped(roundi(float(value)))


static func price(value: Variant) -> String:
	return ("%.2f €" % float(value)).replace(".", ",")


static func kpi_value(unit: String, value: Variant) -> String:
	if value == null:
		return "Non mesuré"  # avant la 1re semaine calculée ou sans donnée : jamais un faux 0 (KPI-02)
	if unit == "€":
		return money(value)
	return ("%s %s" % [number(value), unit]).strip_edges()


## true / false selon l'objectif, null s'il n'y en a pas (ou pas encore de valeur).
static func kpi_met(kpi: Array, value: Variant, targets: Dictionary) -> Variant:
	if kpi[3] == "" or value == null or not targets.has(kpi[3]):
		return null
	var target := float(targets[kpi[3]])
	return float(value) >= target if kpi[4] else float(value) <= target


static func kpis_bbcode(state: Dictionary) -> String:
	var values: Dictionary = state.get("kpis", {})
	var targets: Dictionary = state.get("targets", {})
	var lines := PackedStringArray()
	for kpi: Array in KPIS:
		var value: Variant = values.get(kpi[0])
		var met: Variant = kpi_met(kpi, value, targets)
		var dot := "" if met == null else "[color=%s]●[/color] " % (GREEN if met else ORANGE)
		var goal := ""
		if kpi[3] != "" and targets.has(kpi[3]):
			var when := " en fin de partie" if kpi[3] == "cash_final" else ""
			goal = "  [color=%s]objectif%s %s %s[/color]" % [GREY, when, "≥" if kpi[4] else "≤", kpi_value(kpi[2], targets[kpi[3]])]
		lines.append("%s%s : [b]%s[/b]%s" % [dot, kpi[1], kpi_value(kpi[2], value), goal])
	return "\n".join(lines)


## Une ligne d'indicateurs clés pour la barre du HUD et de la tablette : « OTIF 96 % · TRS 91 % · Trésorerie 19 367 € ».
static func kpis_line(state: Dictionary) -> String:
	var values: Dictionary = state.get("kpis", {})
	var parts := PackedStringArray()
	for kpi: Array in KPIS:
		if kpi[0] in HEADLINE_KPIS:
			parts.append("%s [b]%s[/b]" % [kpi[1], kpi_value(kpi[2], values.get(kpi[0]))])
	if state.get("finance") is Dictionary:  # spec finance : trésorerie nette et DSO en plus
		for kpi: Array in FINANCE_KPIS.slice(0, 2):
			parts.append("%s [b]%s[/b]" % [kpi[1], kpi_value(kpi[2], values.get(kpi[0]))])
	return "  ·  ".join(parts)


## Indicateurs financiers de l'état public (`kpis`, cible dans `finance.targets`) : [id, nom, unité, plus haut = mieux].
const FINANCE_KPIS := [
	["net_cash", "Trésorerie nette", "€", true],
	["dso", "DSO", "j", false],
	["finance_cost", "Coût net du financement", "€", false],
]


## Bloc finance du tableau de bord et des postes : indicateurs et cibles, échéanciers, prêts, dossiers (`state.finance`).
static func finance_bbcode(state: Dictionary) -> PackedStringArray:
	var out := PackedStringArray()
	var fin: Dictionary = state.get("finance", {})
	var values: Dictionary = state.get("kpis", {})
	var targets: Dictionary = fin.get("targets", {})
	out.append("[b]Finance[/b]")
	for kpi: Array in FINANCE_KPIS:
		var value: Variant = values.get(kpi[0])
		var goal: Variant = targets.get(kpi[0])
		var dot := ""
		var text := ""
		if goal != null:
			text = "  [color=%s]objectif %s %s[/color]" % [GREY, "≥" if kpi[3] else "≤", kpi_value(kpi[2], goal)]
			if value != null:
				dot = "[color=%s]●[/color] " % (GREEN if (float(value) >= float(goal) if kpi[3] else float(value) <= float(goal)) else ORANGE)
		out.append("%s%s : [b]%s[/b]%s" % [dot, kpi[1], kpi_value(kpi[2], value), text])
	out.append("Découvert autorisé : %s · agios cumulés : %s" % [money(fin.get("overdraft_limit")), money(fin.get("agios"))])
	out.append_array(dues_bbcode("Factures clients", fin.get("receivables", [])))
	out.append_array(dues_bbcode("Factures fournisseurs", fin.get("payables", [])))
	out.append_array(loans_bbcode(fin))
	out.append_array(dossiers_bbcode(fin))
	return out


## « • Client : 12 000 € · échéance S5 » ; une facture en retard le dit en couleur, avec ses jours de retard.
static func dues_bbcode(title: String, dues: Array) -> PackedStringArray:
	var out := PackedStringArray(["\n[b]%s[/b]" % title])
	if dues.is_empty():
		out.append("Aucune facture en cours.")
	for due: Dictionary in dues:
		var late := ""
		if due.get("status") == "en_retard":
			late = " · [color=%s]en retard de %s j[/color]" % [ORANGE, number(due.get("days_late"))]
		out.append("• %s : %s · échéance S%d%s" % [esc(due.get("counterparty", "?")), money(due.get("amount")), int(due.get("due_week", 0)), late])
	return out


static func loans_bbcode(fin: Dictionary) -> PackedStringArray:
	var out := PackedStringArray(["\n[b]Prêts en cours[/b]"])
	if (fin.get("loans", []) as Array).is_empty():
		out.append("Aucun prêt en cours.")
	for loan: Dictionary in fin.get("loans", []):
		out.append("• %s : %s restants à %s %% par an, encore %d semaine(s)" % [esc(loan.get("label", "?")), money(loan.get("principal")), ("%.2f" % float(loan.get("rate_year", 0))).replace(".", ","), int(loan.get("weeks_left", 0))])
	return out


static func dossiers_bbcode(fin: Dictionary) -> PackedStringArray:
	var out := PackedStringArray(["\n[b]Dossiers d'investissement[/b]"])
	for dossier: Dictionary in fin.get("dossiers", []):
		var done := "[color=%s]réalisé en S%d[/color]" % [GREEN, int(dossier["week"])] if dossier.get("done") else "à étudier"
		out.append("• %s : investissement %s, flux annuel %s, VAN %s (%s)" % [esc(dossier.get("label", "?")), money(dossier.get("capex")), money(dossier.get("annual_cash_flow")), money(dossier.get("npv")), done])
	return out


## Lignes {name, value, unit} de l'écran des indicateurs de l'atelier.
static func kpi_rows(state: Dictionary) -> Array:
	var values: Dictionary = state.get("kpis", {})
	var rows := []
	for kpi: Array in KPIS:
		if kpi[0] in SCREEN_KPIS:
			rows.append({"name": kpi[1], "value": kpi_value(kpi[2], values.get(kpi[0])), "unit": ""})
	return rows


static func week_bbcode(spec: Dictionary, state: Dictionary) -> String:
	var meta: Dictionary = spec.get("meta", {})
	var status: String = state.get("status", "waiting")
	var head := "En attente du lancement par le formateur"
	if status == "running":
		head = "Semaine %d / %d" % [int(state.get("week", 1)), int(state.get("weeks", meta.get("weeks", 1)))]
	elif status == "finished":
		head = "Partie terminée : place au débrief"
	var lines := PackedStringArray(["[b]%s[/b]  ·  %s" % [head, esc(meta.get("company", ""))]])
	var event: Variant = state.get("event")
	if status == "running" and event is Dictionary:
		lines.append("[color=%s]Annoncé cette semaine : %s. %s[/color]" % [ORANGE, esc(event["title"]), esc(event["description"])])
	return "\n".join(lines)


static func role_title(spec: Dictionary, role_id: Variant) -> String:
	for role: Dictionary in spec.get("roles", []):
		if role["id"] == role_id:
			return role["title"]
	return str(role_id) if role_id != null else "aucun rôle"


static func module_title(spec: Dictionary, module_id: Variant) -> String:
	for module: Dictionary in spec.get("modules", []):
		if module["id"] == module_id:
			return module["title"]
	return str(module_id)


# --- postes de l'atelier --------------------------------------------------------------------------------------


## Informations d'un poste (spec.stations) : ce qu'on voit en s'en approchant, avant d'agir.
static func station_bbcode(spec: Dictionary, state: Dictionary, station: Dictionary) -> String:
	var ref: Variant = station.get("ref")
	var last: Dictionary = state["last"] if state.get("last") is Dictionary else {}
	var settings: Dictionary = state.get("settings", {})
	var out := PackedStringArray()
	match station["kind"]:
		"rack_produit":
			var stock := _by_id(state.get("stocks", []), ref)
			out.append("En stock : [b]%s[/b] · stock de sécurité %s" % [number(stock.get("quantity")), number(stock.get("safety_stock"))])
			out.append("Demande attendue cette semaine : %s · couverture %s semaine(s)" % [number(stock.get("forecast")), number(stock.get("coverage_weeks"))])
			out.append("Prix de vente : %s (%s)" % [price(stock.get("price", 0)), PRICES.get(settings.get("price", {}).get(ref), "")])
			var sales: Dictionary = last.get("sales", {}).get(ref, {})
			if not sales.is_empty():
				out.append("Semaine dernière : %s vendus sur %s demandés, %s perdus, %s retours" % [number(sales["served"]), number(sales["demand"]), number(sales["lost"]), number(sales["returns"])])
		"rack_composant":
			var part := _by_id(state.get("components", []), ref)
			out.append("En stock : [b]%s[/b] · en commande : %s · consommation : %s par semaine" % [number(part.get("quantity")), number(part.get("pending")), number(part.get("usage"))])
			out.append("Point de commande : %s (consommation pendant le délai standard + stock de sécurité)" % number(part.get("reorder_point")))
			if int(part.get("quantity", 0)) + int(part.get("pending", 0)) < int(part.get("reorder_point", 0)):
				out.append("[color=%s]Sous le point de commande : il faut commander.[/color]" % ORANGE)
			out.append_array(_orders(state, part.get("name", "")))
		"ligne":
			var line := _by_id(state.get("lines", []), ref)
			var color := GREEN if line.get("status") == "ok" else ORANGE
			out.append("TRS : [b]%s %%[/b] · [color=%s]%s[/color]" % [number(line.get("trs")), color, LINE_STATES.get(line.get("status"), "")])
			out.append("Capacité : %s par semaine à 100 %%, %s au TRS actuel" % [number(line.get("capacity")), number(line.get("real_capacity"))])
			out.append("Plan de la semaine : %s · %s" % [number(line.get("plan")), LEVELS.get(line.get("maintenance"), "")])
			var report: Dictionary = last.get("lines", {}).get(ref, {})
			if not report.is_empty():
				var starved := " : composants manquants" if report["starved"] else ""
				out.append("Semaine dernière : %s produits pour %s prévus%s" % [number(report["produced"]), number(report["planned"]), starved])
		"poste_qualite":
			out.append("Contrôle avant expédition : [b]%s %% des lots[/b]" % settings.get("control", "-"))
			out.append("Taux de défaut des lignes : %s %%" % number(float(spec.get("economy", {}).get("defect_rate", 0)) * 100))
			if not last.is_empty():
				var scrapped := 0
				for report: Dictionary in last.get("lines", {}).values():
					scrapped += int(report["scrapped"])
				out.append("Semaine dernière : %s défauts arrêtés au contrôle, %s retours des magasins" % [number(scrapped), number(last["totals"]["returns"])])
		"bureau":
			var overdraft: Variant = settings.get("overdraft")
			var limit := "aucune limite (module finance non retenu)" if overdraft == null else money(int(overdraft))
			out.append("Trésorerie : [b]%s[/b] · découvert autorisé : %s" % [money(state.get("cash")), limit])
			for stock: Dictionary in state.get("stocks", []):
				out.append("%s : %s (%s)" % [esc(stock["name"]), price(stock["price"]), PRICES.get(settings.get("price", {}).get(stock["id"]), "")])
			if not last.is_empty():
				out.append("Semaine dernière : ventes %s, résultat %s" % [money(last["revenue"]), money(last["kpis"]["margin"])])
				var costs := PackedStringArray()
				for key: String in last["costs"]:
					costs.append("%s %s" % [COSTS.get(key, key), money(last["costs"][key])])
				out.append("[color=%s]Coûts : %s[/color]" % [GREY, ", ".join(costs)])
		"poste_clients":  # finance : échéancier des factures clients
			out.append_array(dues_bbcode("Factures clients", (state.get("finance", {}) as Dictionary).get("receivables", [])))
		"poste_fournisseurs":
			out.append_array(dues_bbcode("Factures fournisseurs", (state.get("finance", {}) as Dictionary).get("payables", [])))
		"poste_tresorerie":
			var treasury: Dictionary = state.get("finance", {})
			out.append("Trésorerie : [b]%s[/b] · découvert autorisé : %s · agios cumulés : %s" % [money(state.get("cash")), money(treasury.get("overdraft_limit")), money(treasury.get("agios"))])
			out.append_array(loans_bbcode(treasury))
		"bureau_daf":
			out.append_array(dossiers_bbcode(state.get("finance", {})))
		"quai_reception":
			out.append_array(_orders(state, ""))
			if not last.is_empty():
				out.append("Semaine dernière : %d livraison(s) reçue(s), %d en retard" % [last["deliveries"].size(), last["delayed"].size()])
		"quai_expedition":
			var mode: String = settings.get("transport", "standard")
			var rate := float(spec.get("economy", {}).get("transport", {}).get(mode, {}).get("on_time", 0)) * 100
			out.append("Livraisons en [b]%s[/b] : %s %% à l'heure" % [MODES.get(mode, mode), number(rate)])
			if not last.is_empty():
				var totals: Dictionary = last["totals"]
				out.append("Semaine dernière : %s livrés sur %s demandés, %s perdus, OTIF %s %%" % [number(totals["served"]), number(totals["demand"]), number(totals["lost"]), number(last["kpis"]["otif"])])
		"ecran_kpi":
			out.append(kpis_bbcode(state))
			out.append(history_bbcode(state.get("history", [])))
		"machine":  # usine : la machine, d'après state.factory.machines (le panneau du pack viendra le compléter)
			var machine := GmixFactoryState.machine(state, str(ref))
			if not machine.is_empty():
				var code := str(machine.get("state", ""))
				out.append("%s : [b]%s[/b]%s" % [esc(machine.get("name", "?")), MACHINE_STATES.get(code, esc(code)), "  (goulot de la ligne)" if machine.get("bottleneck", false) else ""])
				out.append("Table d'attente en sortie : %s / %s · disponibilité mesurée %s %% · %s panne(s) au dernier tour" % [number(machine.get("buffer")), number(machine.get("buffer_max")), number(machine.get("availability")), number(machine.get("failures"))])
	return "\n".join(out)


static func _orders(state: Dictionary, component_name: String) -> PackedStringArray:
	var out := PackedStringArray()
	for order: Dictionary in state.get("pending", []):
		if component_name.is_empty() or order["component"] == component_name:
			var late := "  [color=%s]%d semaine(s) de retard[/color]" % [ORANGE, int(order["delays"])] if int(order["delays"]) > 0 else ""
			out.append("• %s %s de %s, arrivée semaine %d%s" % [number(order["quantity"]), esc(order["component"]), esc(order["supplier"]), int(order["arrival_week"]), late])
	if out.is_empty():
		out.append("[color=%s]Aucune commande en cours.[/color]" % GREY)
	return out


static func _by_id(items: Array, id: Variant) -> Dictionary:
	for item: Dictionary in items:
		if item.get("id") == id:
			return item
	return {}


# --- tableau de bord, débrief ---------------------------------------------------------------------------------


static func history_bbcode(history: Array) -> String:
	if history.is_empty():
		return "[color=%s]Aucune semaine jouée.[/color]" % GREY
	var out := PackedStringArray(["[b]Semaines jouées[/b]"])
	for row: Dictionary in history:
		var event := "  [color=%s]%s[/color]" % [ORANGE, esc(row["event"])] if row.get("event") else ""
		var result := " · résultat %s" % money(row["margin"]) if row.has("margin") else ""  # absent du pack usine
		out.append(
			"S%d : OTIF %s %% · TRS %s %% · ruptures %s · trésorerie %s%s%s"
			% [int(row["week"]), number(row["otif"]), number(row["trs"]), number(row["stockouts"]), money(row["cash"]), result, event]
		)
	return "\n".join(out)


## Tableau de bord d'une usine (`state.factory`, ADR 0007 annexe §2) : lignes, machines, stocks. Provisoire : les panneaux
## déclarés par le pack (`spec.panels`) le remplaceront ; toutes les lectures sont tolérantes aux clés absentes.
static func factory_dashboard_bbcode(spec: Dictionary, state: Dictionary) -> String:
	var factory: Dictionary = state.get("factory", {})
	var out := PackedStringArray([week_bbcode(spec, state), "", kpis_bbcode(state), "", "[b]Lignes[/b]"])
	for line: Dictionary in factory.get("lines", []):
		out.append("• %s : goulot %s, %s bons / h attendus pour %s mesurés, encours %s" % [esc(line.get("name", "?")), esc(line.get("bottleneck_id", "-")), number(line.get("expected_h")), number(line.get("real_h")), number(line.get("wip"))])
	out.append("\n[b]Machines[/b]")
	for machine: Dictionary in factory.get("machines", []):
		var state_code := str(machine.get("state", ""))
		var color := GREEN if state_code == "marche" else (ORANGE if state_code in ["panne", "sortie_pleine", "attente_matiere"] else GREY)
		out.append("• %s : [color=%s]%s[/color], table %s / %s, %s pannes" % [esc(machine.get("name", "?")), color, MACHINE_STATES.get(state_code, esc(state_code)), number(machine.get("buffer")), number(machine.get("buffer_max")), number(machine.get("failures"))])
	var stocks: Dictionary = factory.get("stocks", {})
	out.append("\n[b]Stocks[/b]")
	for entry: Dictionary in stocks.get("mp", []):
		out.append("• %s : %s palettes sur %s places, %s en commande" % [esc(entry.get("name", "?")), number(entry.get("pallets")), number(entry.get("capacity_pallets")), number(entry.get("pending"))])
	var finished: Variant = stocks.get("pf")
	if finished is Dictionary:
		out.append("• Produits finis : %s palettes sur %s places" % [number(finished.get("pallets")), number(finished.get("capacity_pallets"))])
	var spares: Array = stocks.get("spares", [])
	if not spares.is_empty():  # absent des specs sans pièces de rechange
		out.append("\n[b]Pièces de rechange[/b]")
		for s: Dictionary in spares:
			var waiting := int(s.get("waiting", 0))
			var wait_txt := ", [color=%s]%s machine(s) attendent leur pièce[/color]" % [ORANGE, number(waiting)] if waiting > 0 else ""
			out.append("• %s : %s en stock (cible %s), %s en commande%s" % [esc(s.get("name", "?")), number(s.get("quantity")), number(s.get("target")), number(s.get("pending")), wait_txt])
		var week: Variant = factory.get("spares_week")
		if week is Dictionary:
			out.append("Cette semaine : %s pièce(s) utilisée(s), %s manquante(s), %s min d'attente au total" % [number(week.get("used")), number(week.get("missing")), number(week.get("wait_min"))])
	var by_product: Array = factory.get("by_product", [])
	if by_product.size() > 1:  # à un seul produit, le bloc doublerait les stocks
		out.append("\n[b]Par produit[/b]")
		var warn := 90.0  # repli si le panneau par_produit est absent
		for panel: Dictionary in spec.get("panels", []):
			if panel.get("id") == "par_produit":
				for column: Dictionary in panel.get("columns", []):
					if column.get("key") == "otif" and column.has("warn"):
						warn = float(column["warn"])
		for p: Dictionary in by_product:
			var otif := "n.d." if p.get("otif") == null else kpi_value("%", p["otif"])
			var late := p.get("otif") != null and float(p["otif"]) < warn
			out.append("• %s : %s produits (%s palettes), %s expédiés, OTIF %s" % [esc(p.get("name", "?")), number(p.get("quantity")), number(p.get("pallets")), number(p.get("shipped")), "[color=%s]%s[/color]" % [ORANGE, otif] if late else otif])
	if state.get("finance") is Dictionary:
		out.append("")
		out.append_array(finance_bbcode(state))
	out.append("\n" + history_bbcode(state.get("history", [])))
	return "\n".join(out)


## Nom de l'endroit où se joue la partie, pour les libellés (« Observer l'atelier 3D », « Entrer dans l'usine 3D »).
static func world_noun(spec: Dictionary) -> String:
	return "l'usine" if spec.get("world", {}).get("template", "atelier") in ["usine", "campus"] else "l'atelier"


static func dashboard_bbcode(spec: Dictionary, state: Dictionary) -> String:
	if spec.get("factory") is Dictionary:
		return factory_dashboard_bbcode(spec, state)
	var out := PackedStringArray([week_bbcode(spec, state), "", kpis_bbcode(state), "", "[b]Produits finis[/b]"])
	for stock: Dictionary in state.get("stocks", []):
		out.append("• %s : %s en stock, %s attendus, couverture %s semaine(s)" % [esc(stock["name"]), number(stock["quantity"]), number(stock["forecast"]), number(stock["coverage_weeks"])])
	out.append("\n[b]Composants[/b]")
	for part: Dictionary in state.get("components", []):
		var alert := "  [color=%s]sous le point de commande[/color]" % ORANGE if int(part["quantity"]) + int(part["pending"]) < int(part["reorder_point"]) else ""
		out.append("• %s : %s en stock, %s en commande, point de commande %s%s" % [esc(part["name"]), number(part["quantity"]), number(part["pending"]), number(part["reorder_point"]), alert])
	out.append("\n[b]Lignes[/b]")
	for line: Dictionary in state.get("lines", []):
		out.append("• %s : TRS %s %%, %s, plan %s / capacité réelle %s" % [esc(line["name"]), number(line["trs"]), LINE_STATES.get(line["status"], ""), number(line["plan"]), number(line["real_capacity"])])
	out.append("\n[b]Commandes en cours[/b]")
	out.append_array(_orders(state, ""))
	out.append("\n" + history_bbcode(state.get("history", [])))
	var log: Array = state.get("log", [])
	if not log.is_empty():
		out.append("\n[b]Dernières actions[/b]")
		for entry: Dictionary in log.slice(-8):
			out.append("[color=%s]S%d · %s :[/color] %s" % [GREY, int(entry["week"]), esc(entry.get("name", "?")), esc(entry["summary"])])
	return "\n".join(out)


## `with_log` faux : le journal est déjà affiché en colonnes de causes (GmixDebrief).
static func debrief_bbcode(report: Dictionary, with_log := true) -> String:
	var out := PackedStringArray(["[font_size=24][b]Objectifs[/b][/font_size]"])
	for kpi: Dictionary in report.get("kpis", []):
		var met: Variant = kpi.get("met")
		var mark := "[color=%s]atteint[/color]" % GREEN if met == true else "[color=%s]non atteint[/color]" % ORANGE
		var unit: String = kpi.get("unit", "")
		out.append("• %s : [b]%s[/b] (objectif %s) %s" % [esc(kpi["name"]), kpi_value(unit, kpi.get("final")), kpi_value(unit, kpi["target"]), mark])
	out.append("\n[font_size=24][b]À retenir[/b][/font_size]")
	for lesson in report.get("lessons", []):
		out.append("• %s" % esc(lesson))
	var events: Array = report.get("events", [])
	if not events.is_empty():
		out.append("\n[font_size=24][b]Aléas survenus[/b][/font_size]")
		for event: Dictionary in events:
			out.append("• Semaine %d : %s" % [int(event["week"]), esc(event["title"])])
	out.append("\n" + history_bbcode(report.get("history", [])))
	var notions: Array = report.get("notions", [])
	if not notions.is_empty():
		out.append("\n[font_size=24][b]Notions et sources[/b][/font_size]")
		for notion: Dictionary in notions:
			out.append("[b]%s[/b] : %s\n    [color=%s]%s[/color]" % [esc(notion["title"]), esc(notion["text"]), GREY, esc(notion["citation"])])
	var trainer: Array = report.get("trainer_sources", [])
	if not trainer.is_empty():
		out.append("\n[font_size=24][b]Sources du formateur[/b][/font_size]")
		for source: Dictionary in trainer:
			out.append("« %s »\n    [color=%s]%s, passage %d · source du formateur, non vérifiée par G-mix[/color]" % [esc(source["text"]), GREY, esc(source["title"]), int(source["n"])])
	var unsourced: Array = report.get("unsourced", [])
	if not unsourced.is_empty():
		out.append("\n[color=%s]Valeurs non sourcées : %d[/color]" % [ORANGE, unsourced.size()])
	var log: Array = report.get("log", []) if with_log else []
	if not log.is_empty():
		out.append("\n[font_size=24][b]Décisions de l'équipe[/b][/font_size]")
		for entry: Dictionary in log:
			out.append("[color=%s]S%d · %s :[/color] %s" % [GREY, int(entry["week"]), esc(entry.get("name", "?")), esc(entry["summary"])])
	return "\n".join(out)


## Relecture d'une usine : lignes, journée, départements, et d'où vient chaque valeur (`spec.provenance` : sourcée, calibrée
## pour la jouabilité, ou exemple non sourcé) : le formateur voit ce qui n'est pas vérifié (exigence n° 1).
static func _factory_review(spec: Dictionary) -> PackedStringArray:
	var factory: Dictionary = spec["factory"]
	var per_line := {}
	for machine: Dictionary in factory["machines"]:
		per_line[machine["line_id"]] = int(per_line.get(machine["line_id"], 0)) + 1
	var clock: Dictionary = factory.get("clock", {})
	var out := PackedStringArray(["\n[b]Usine[/b]"])
	out.append("• %d ligne(s) de machines en série (%s machines au total), un tour = %d jour(s) de %d minutes, lot de %d" % [per_line.size(), number(factory["machines"].size()), int(clock.get("days_per_turn", 5)), int(clock.get("minutes_per_day", 480)), int(factory["lot_size"])])
	var places := PackedStringArray()
	for department: Dictionary in spec.get("departments", []):
		places.append("%s%s" % [esc(department["label"]), " (extérieur)" if department.get("external", false) else ""])
	if not places.is_empty():
		out.append("• Lieux : %s" % ", ".join(places))
	var counts := {"source": 0, "calibre": 0, "exemple": 0}
	var unverified := PackedStringArray()
	for key: String in spec.get("provenance", {}):
		var status := str(spec["provenance"][key].get("status"))
		counts[status] = int(counts.get(status, 0)) + 1
		if status == "exemple":
			unverified.append(key)
	out.append("• Valeurs : %d sourcée(s), %d calibrée(s) pour la jouabilité, %d d'exemple sans source" % [counts["source"], counts["calibre"], counts["exemple"]])
	if not unverified.is_empty():
		out.append("    [color=%s]D'exemple, à ne pas présenter comme des faits : %s.[/color]" % [GREY, esc(", ".join(unverified))])
	return out


const VERDICTS := {"atteint": "atteint", "partiel": "partiel", "non_atteint": "non atteint"}


## Revue F3 : conception de repli, critères et verdict du pilote automatique, règles du jeu, valeurs non sourcées.
static func _design_review(spec: Dictionary, review: Dictionary) -> PackedStringArray:
	var out := PackedStringArray()
	var notes := PackedStringArray()
	if review.get("fallback", false):
		notes.append("Le scénario a été complété par des règles de base, l'IA n'ayant pas tenu tout le brief.")
	var unmet: Array = review["unmet"] if review.get("unmet") is Array else []
	if not unmet.is_empty():
		notes.append("Attentes du brief non satisfaites : %s." % ", ".join(unmet.map(func(item: Variant) -> String: return esc(item))))
	if not notes.is_empty():
		out.append("\n[color=%s]%s[/color]" % [ORANGE, " ".join(notes)])
	var autopilot: Dictionary = review["autopilot"] if review.get("autopilot") is Dictionary else {}
	for warning: Variant in autopilot["warnings"] if autopilot.get("warnings") is Array else []:
		out.append("\n[color=%s]%s[/color]" % [ORANGE, esc(warning)])
	var criteria: Array = spec.get("criteria", [])
	if not criteria.is_empty():
		out.append("\n[b]Critères de réussite[/b]")
		var verdicts := {}
		for entry: Dictionary in autopilot.get("criteria", []):
			verdicts[entry["id"]] = entry
		for criterion: Dictionary in criteria:
			var mark := ""
			var entry: Dictionary = verdicts.get(criterion["id"], {})
			if not entry.is_empty():
				var verdict := str(entry.get("verdict"))
				var color := GREEN if verdict == "atteint" else ORANGE
				mark = " : pilote automatique [color=%s]%s[/color] (%s)" % [color, VERDICTS.get(verdict, esc(verdict)), number(entry.get("final"))]
			var partial := " (partiel dès %s)" % number(criterion["partial"]) if criterion.get("partial") != null else ""
			out.append("• %s : %s %s%s%s" % [esc(criterion["label"]), criterion["op"].replace(">=", "≥").replace("<=", "≤"), number(criterion["target"]), partial, mark])
		if autopilot.has("playable"):
			if autopilot["playable"]:
				out.append("[color=%s]Jouable : une gestion sensée atteint ou approche chaque critère.[/color]" % GREEN)
			else:
				out.append("[color=%s]À revoir : le pilote automatique manque au moins un critère, le jeu risque d'être injouable.[/color]" % ORANGE)
	var rules: Array = spec.get("game_rules", [])
	if not rules.is_empty():
		out.append("\n[b]Règles du jeu[/b]")
		for rule: Dictionary in rules:
			var source := "\n    [color=%s]%s[/color]" % [GREY, esc(rule["citation"])] if rule.get("citation") else ""
			out.append("• %s%s" % [esc(rule["text"]), source])
	var unsourced: Array = review["unsourced"] if review.get("unsourced") is Array else []
	if not unsourced.is_empty():
		out.append("\n[b]Chiffres non sourcés[/b] : à ne pas présenter comme des faits")
		for item: Dictionary in unsourced:
			var kind := "calibrage" if item.get("status") == "calibre" else "exemple non sourcé"
			var note := " : %s" % esc(item["note"]) if item.get("note") else ""
			out.append("• %s [color=%s](%s)%s[/color]" % [esc(item["key"]), ORANGE, kind, note])
	return out


## Relecture d'un business game par le formateur : contexte, modules et rôles, agents, chaîne logistique,
## partie de référence jouée par le pilote automatique, notions sourcées.
static func game_bbcode(game: Dictionary) -> String:
	var spec: Variant = game.get("spec")
	if not spec is Dictionary:
		return "Spec pas encore disponible."
	var meta: Dictionary = spec["meta"]
	var out := PackedStringArray(["[font_size=26][b]%s[/b][/font_size]\n%s" % [esc(meta["title"]), esc(meta["pitch"])]])
	out.append("[color=%s]%s · %d semaines · %d à %d joueurs · graine %d[/color]" % [GREY, esc(meta["difficulty_label"]), int(meta["weeks"]), int(meta["players"]["min"]), int(meta["players"]["max"]), int(spec["seed"])])
	var autopilot: Dictionary = game.get("review", {}).get("autopilot", {})
	if not autopilot.is_empty():
		if autopilot.has("otif_mean"):  # un brouillon conçu par l'IA peut n'avoir que les critères
			out.append(
				"\n[b]Partie de référence (pilote automatique)[/b] : OTIF moyen %s %%, TRS moyen %s %%, %d semaine(s) de rupture, trésorerie finale %s"
				% [number(autopilot["otif_mean"]), number(autopilot["trs_mean"]), int(autopilot["stockout_weeks"]), money(autopilot["final_cash"])]
			)
	out.append_array(_design_review(spec, game.get("review", {})))
	var targets: Dictionary = spec["targets"]
	out.append("[b]Objectifs[/b] : OTIF ≥ %s %%, TRS ≥ %s %%, aucune rupture en fin de partie, trésorerie finale ≥ %s (départ %s)" % [number(targets["otif"]), number(targets["trs"]), money(targets["cash_final"]), money(spec["economy"]["initial_cash"])])
	out.append("\n[b]Modules et rôles[/b]")
	for module: Dictionary in spec["modules"]:
		var actions := PackedStringArray()
		for action: Dictionary in module["actions"]:
			actions.append(action["label"])
		out.append("• [b]%s[/b] (%s) : %s\n    [color=%s]Actions : %s. Sans joueur : %s.[/color]" % [esc(module["title"]), esc(role_title(spec, module["role_id"])), esc(module["description"]), GREY, esc(", ".join(actions)), esc(module["autopilot"])])
	out.append("\n[b]Agents[/b]")
	for agent: Dictionary in spec["agents"]:
		out.append("• [b]%s[/b], %s · %s (%s)\n    [color=%s]%s[/color]" % [esc(agent["name"]), esc(agent["job"]), esc(agent["personality"]["label"]), esc(agent["personality"]["traits"]), GREY, esc(", ".join(agent["tasks"]))])
	out.append("\n[b]Produits, lignes et fournisseurs[/b]")
	for product: Dictionary in spec["products"]:
		var line := _by_id(spec["lines"], product["line_id"])
		out.append("• [b]%s[/b] : %s, demande %s / semaine, %s (capacité %s)" % [esc(product["name"]), price(product["price"]), number(product["demand"]), esc(line.get("name", "")), number(line.get("capacity"))])
		for offer: Dictionary in spec["offers"]:
			if offer["component_id"] == product["component_id"]:
				out.append("    [color=%s]%s[/color]" % [GREY, esc(offer["label"])])
	if spec.get("factory") is Dictionary:
		out.append_array(_factory_review(spec))
	out.append("\n[b]Aléas possibles[/b] (probabilité %s %% par semaine)" % number(float(spec["economy"]["events_probability"]) * 100))
	for event: Dictionary in spec["events"]:
		out.append("• %s : %s" % [esc(event["title"]), esc(event["description"])])
	out.append("\n[b]Notions et sources[/b]")
	for notion: Dictionary in spec["notions"]:
		out.append("• %s [color=%s](%s)[/color]" % [esc(notion["title"]), GREY, esc(notion["citation"])])
	var excerpts: Array = spec.get("trainer_excerpts", [])
	if not excerpts.is_empty():
		out.append("\n[b]Passages du formateur cités[/b]")
		for excerpt: Dictionary in excerpts:
			var mark := "[color=%s]validé[/color]" % GREEN if excerpt.get("validated", false) else "[color=%s]à valider avant publication[/color]" % ORANGE
			out.append("« %s »\n    [color=%s]%s, passage %s · source du formateur, non vérifiée par G-mix[/color] · %s" % [esc(excerpt["text"]), GREY, esc(excerpt["title"]), str(excerpt["id"]).get_slice("#", 1), mark])
	return "\n".join(out)
