class_name GmixVisualCards
extends RefCounted
## Composants visuels partagés : chiffres, étapes, barres et détails à la demande.

static func metric(parent: Node, label: String, value: String, caption := "", color := GmixGameSkin.ACCENT) -> VBoxContainer:
	var panel := Ui.panel(parent)
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var body := Ui.vbox(panel, 5)
	body.add_child(Ui.label(label, Ui.MIN_FONT, GmixGameSkin.MUTED, true))
	body.add_child(Ui.label(value, 28, color))
	if not caption.is_empty():
		body.add_child(Ui.label(caption, Ui.MIN_FONT, GmixGameSkin.MUTED, true))
	return body

static func bar(parent: Node, label: String, value: Variant, maximum: float, color := GmixGameSkin.ACCENT) -> void:
	var row := Ui.hbox(parent, 8)
	row.add_child(Ui.label(label, 0, GmixGameSkin.TEXT, true))
	row.add_child(Ui.label("Non évalué" if value == null else "%s / %s" % [GameText.number(value), GameText.number(maximum)], Ui.MIN_FONT, GmixGameSkin.MUTED))
	var meter := ProgressBar.new()
	meter.custom_minimum_size.y = 12
	meter.min_value = 0
	meter.max_value = maxf(maximum, 1.0)
	meter.value = 0 if value == null else float(value)
	meter.show_percentage = false
	meter.add_theme_stylebox_override("background", GmixGameSkin.box(GmixGameSkin.FIELD, GmixGameSkin.EDGE, 0))
	meter.add_theme_stylebox_override("fill", GmixGameSkin.box(color if value != null else GmixGameSkin.EDGE, color, 0))
	parent.add_child(meter)

static func disclosure(parent: Node, caption: String, build: Callable) -> VBoxContainer:
	var button := Ui.button(caption + "  ▸", func() -> void: pass)
	parent.add_child(button)
	var content := Ui.vbox(parent, 8)
	content.visible = false
	button.pressed.connect(func() -> void:
		if content.get_child_count() == 0:
			build.call(content)
		content.visible = not content.visible
		button.text = caption + ("  ▾" if content.visible else "  ▸")
		GmixGameSkin.apply(content)
	)
	return content

static func steps(parent: Node, entries: Array, current: int) -> void:
	var row := Ui.flow(parent, 8)
	for i in entries.size():
		row.add_child(Ui.badge(("✓ " if i < current else "%d " % (i + 1)) + str(entries[i]), GmixGameSkin.ACCENT if i <= current else GmixGameSkin.MUTED))
