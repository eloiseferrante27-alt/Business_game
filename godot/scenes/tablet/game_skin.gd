class_name GmixGameSkin
extends RefCounted
## Habillage local des interfaces en partie ; ne modifie pas les écrans de création.
const BACK := Color("#101B24")
const SURFACE := Color("#192C38")
const FIELD := Color("#10212C")
const EDGE := Color("#365260")
const TEXT := Color("#F0F6FA")
const MUTED := Color("#AEC2CF")
const ACCENT := Color("#76E4C0")
const AMBER := Color("#FFD17A")
const RED := Color("#FFA296")
const BLUE := Color("#8AC6FF")

static func box(background: Color, border := EDGE, padding := 12) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = background
	style.border_color = border
	style.set_border_width_all(0 if border == EDGE or border.a == 0 else 1)
	style.set_corner_radius_all(16)
	style.set_content_margin_all(padding)
	return style

static func theme() -> Theme:
	var result := Ui.make_theme()
	var regular := preload("res://assets/fonts/Inter-Regular.ttf")
	var semibold := preload("res://assets/fonts/Inter-SemiBold.ttf")
	result.default_font = regular
	for kind: String in ["Label", "Button", "OptionButton", "LineEdit", "TextEdit"]:
		result.set_font("font", kind, regular)
	for kind: String in ["HeadingLabel", "DisplayLabel"]:
		result.set_font("font", kind, semibold)
	result.set_constant("separation", "VBoxContainer", 12)
	result.set_constant("separation", "HBoxContainer", 12)
	var scroll := box(Color.TRANSPARENT, Color.TRANSPARENT, 0)
	result.set_stylebox("scroll", "VScrollBar", scroll)
	var grabber := box(Color(0.68, 0.76, 0.81, 0.35), Color.TRANSPARENT, 2)
	grabber.set_corner_radius_all(3)
	for state: String in ["grabber", "grabber_highlight", "grabber_pressed"]:
		result.set_stylebox(state, "VScrollBar", grabber)

	for kind: String in ["Label", "HeadingLabel", "DisplayLabel", "MonoLabel", "Button", "OptionButton", "LineEdit", "TextEdit", "PopupMenu"]:
		result.set_color("font_color", kind, TEXT)
		result.set_color("font_hover_color", kind, TEXT)
		result.set_color("font_focus_color", kind, ACCENT)
		result.set_color("font_disabled_color", kind, MUTED)
	result.set_color("default_color", "RichTextLabel", TEXT)
	result.set_stylebox("panel", "PanelContainer", box(SURFACE, EDGE, 16))
	for kind: String in ["Button", "OptionButton"]:
		for state: String in ["normal", "hover", "pressed", "disabled"]:
			result.set_stylebox(state, kind, box(Color(0.46, 0.89, 0.75, 0.12) if state == "pressed" else (Color(0.94, 0.97, 0.98, 0.09) if state == "hover" else FIELD), EDGE, 12))
		result.set_stylebox("focus", kind, box(Color.TRANSPARENT, ACCENT, 0))
	for state: String in ["normal", "hover", "pressed", "disabled"]:
		result.set_stylebox(state, "PrimaryButton", box(ACCENT if state != "disabled" else EDGE, ACCENT, 10))
		result.set_color("font_%s_color" % state if state != "normal" else "font_color", "PrimaryButton", BACK)
	result.set_color("font_hover_color", "PrimaryButton", BACK)
	result.set_color("font_pressed_color", "PrimaryButton", BACK)
	for kind: String in ["LineEdit", "TextEdit"]:
		result.set_stylebox("normal", kind, box(FIELD))
		result.set_stylebox("focus", kind, box(FIELD, ACCENT))
		result.set_color("font_placeholder_color", kind, MUTED)
	for kind: String in ["Button", "OptionButton"]:
		for state: String in ["normal", "hover", "pressed", "focus", "disabled"]:
			result.set_color("icon_%s_color" % state, kind, TEXT if state != "disabled" else MUTED)
	for state: String in ["normal", "hover", "pressed", "focus"]:
		result.set_color("icon_%s_color" % state, "PrimaryButton", BACK)
	result.set_stylebox("panel", "PopupMenu", box(SURFACE))
	return result

static func ink(color: Color) -> Color:
	if color == Ui.MUTED:
		return MUTED
	if color == Ui.ERROR:
		return RED
	if color == Ui.WARN:
		return AMBER
	if color == UiTokens.SIGNAL_INFO:
		return BLUE
	if color == Ui.ACCENT or color == Ui.OK or color == UiTokens.HEADING or color == UiTokens.FORET:
		return ACCENT
	if color == Ui.TEXT:
		return TEXT
	return color

static func chart_color(index: int) -> Color:
	return [ACCENT, BLUE, AMBER, RED][index % 4]

static func apply(root: Node) -> void:
	if root is Control:
		var control := root as Control
		control.set_meta("game_skin", true)
		if control.has_theme_color_override("font_color"):
			control.add_theme_color_override("font_color", ink(control.get_theme_color("font_color")))
		if control.has_meta("series_color"):
			control.add_theme_color_override("font_color", chart_color(int(control.get_meta("series_color"))))
		if control is RichTextLabel:
			var rich := control as RichTextLabel
			for source: Color in [Ui.MUTED, Ui.ERROR, Ui.WARN, Ui.ACCENT, Ui.OK]:
				rich.text = rich.text.replace("[color=#%s]" % source.to_html(false), "[color=#%s]" % ink(source).to_html(false))
		if control is PanelContainer and control.has_theme_stylebox_override("panel"):
			var old := control.get_theme_stylebox("panel") as StyleBoxFlat
			if old != null and old.bg_color in [Ui.PANEL, Ui.FIELD, UiTokens.BEZEL]:
				var style := old.duplicate() as StyleBoxFlat
				style.bg_color = SURFACE
				style.border_color = EDGE
				style.set_border_width_all(0)
				style.set_corner_radius_all(16)
				if control.get_child_count() == 1 and control.get_child(0) is Label:
					var label := control.get_child(0) as Label
					style.bg_color = Color(ink(label.get_theme_color("font_color")), 0.10)
					style.set_corner_radius_all(8)
					control.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
				control.add_theme_stylebox_override("panel", style)
	for child: Node in root.get_children():
		apply(child)
	if root is Control:
		(root as Control).queue_redraw()


## Sélections discrètes : la couleur pleine est réservée à l'action principale.
static func navigation(button: Button, selected: bool) -> void:
	button.theme_type_variation = ""
	button.add_theme_font_size_override("font_size", 17)
	button.add_theme_color_override("font_color", ACCENT if selected else TEXT)
	button.add_theme_color_override("font_hover_color", ACCENT)
	button.add_theme_color_override("icon_normal_color", ACCENT if selected else MUTED)
	button.add_theme_constant_override("h_separation", 12)
	button.add_theme_stylebox_override("normal", box(Color(0.46, 0.89, 0.75, 0.13) if selected else Color.TRANSPARENT, EDGE, 12))
	button.add_theme_stylebox_override("hover", box(Color(0.46, 0.89, 0.75, 0.19), EDGE, 12))
	button.add_theme_stylebox_override("pressed", box(Color(0.46, 0.89, 0.75, 0.24), EDGE, 12))
