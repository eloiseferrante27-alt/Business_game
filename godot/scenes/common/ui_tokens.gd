class_name UiTokens
extends RefCounted
## Jetons de direction artistique : seul endroit où l'on règle couleurs, rayons, espacements, polices et ambiance 3D.
## Charte G-MIX v1.0 (décembre 2026) : couleurs exactes, Inter et Inter Display.
## LIME reste l'alias historique de l'accent Feuille ; le primaire est Forêt.
## Pousse est réservé au contexte Forêt de `gmix_dark`, jamais au texte sur fond clair.
## Les palettes historiques restent disponibles sur demande explicite.
const FORET := Color("#0B3B2C")
const FEUILLE := Color("#2E7D52")
const POUSSE := Color("#7BD89E")
const MENTHE := Color("#DDF1E4")
const PAPIER := Color("#F4F7F2")
const ENCRE := Color("#10201A")
const CAPTION := Color("#3B4A43")
const DEFAULT_PALETTE := "gmix"
const PALETTES := {
	"gmix": {
		"INK": "#10201A",
		"MUTED": "#3B4A43",
		"LIME": "#2E7D52",
		"LIME_HOVER": "#0B3B2C",
		"LIME_PRESSED": "#0B3B2C",
		"ON_LIME": "#F4F7F2",
		"HEADING": "#0B3B2C",
		"PRIMARY": "#0B3B2C",
		"PRIMARY_HOVER": "#2E7D52",
		"PRIMARY_PRESSED": "#0B3B2C",
		"PRIMARY_TEXT": "#F4F7F2",
		"OK": "#0B3B2C",
		"WARN": "#855600",
		"ERROR": "#A3392B",
		"INFO": "#0B3B2C",
		"BACKDROP": "#F4F7F2",
		"PANEL": "#F4F7F2",
		"FIELD": "#F4F7F2",
		"EDGE": "#DDF1E4",
		"BUTTON": "#F4F7F2",
		"BUTTON_HOVER": "#DDF1E4",
		"BUTTON_PRESSED": "#DDF1E4",
		"BUTTON_OFF": "#F4F7F2",
		"TEXT_OFF": "#3B4A43",
		"PLACEHOLDER": "#3B4A43",
		"TAB_OFF": "#F4F7F2",
		"MENU_HOVER": "#DDF1E4",
		"BEZEL": "#F4F7F2",
	},
	"gmix_dark": {
		"INK": "#F4F7F2",
		"MUTED": "#DDF1E4",
		"LIME": "#7BD89E",
		"LIME_HOVER": "#DDF1E4",
		"LIME_PRESSED": "#7BD89E",
		"ON_LIME": "#0B3B2C",
		"HEADING": "#F4F7F2",
		"PRIMARY": "#7BD89E",
		"PRIMARY_HOVER": "#DDF1E4",
		"PRIMARY_PRESSED": "#7BD89E",
		"PRIMARY_TEXT": "#0B3B2C",
		"OK": "#7BD89E",
		"WARN": "#F2C45E",
		"ERROR": "#FFC4BA",
		"INFO": "#DDF1E4",
		"BACKDROP": "#0B3B2C",
		"PANEL": "#0B3B2C",
		"FIELD": "#0B3B2C",
		"EDGE": "#2E7D52",
		"BUTTON": "#0B3B2C",
		"BUTTON_HOVER": "#0B3B2C",
		"BUTTON_PRESSED": "#0B3B2C",
		"BUTTON_OFF": "#0B3B2C",
		"TEXT_OFF": "#DDF1E4",
		"PLACEHOLDER": "#DDF1E4",
		"TAB_OFF": "#0B3B2C",
		"MENU_HOVER": "#0B3B2C",
		"BEZEL": "#0B3B2C",
	},
	"cacao": {  # cacao sombre
		"INK": "#fbf3e6",
		"MUTED": "#d3c4b2",
		"LIME": "#f4b066",
		"LIME_HOVER": "#f8c58b",
		"LIME_PRESSED": "#e49d4e",
		"ON_LIME": "#33200f",
		"OK": "#a9d28f",
		"WARN": "#f2c45e",
		"ERROR": "#f9a99a",
		"INFO": "#9fc7e0",
		"BACKDROP": "#1d1411",
		"PANEL": "#2a1e18",
		"FIELD": "#21170f",
		"EDGE": "#6b5240",
		"BUTTON": "#4a372b",
		"BUTTON_HOVER": "#5c4636",
		"BUTTON_PRESSED": "#38281e",
		"BUTTON_OFF": "#2e221b",
		"TEXT_OFF": "#ac9a8a",
		"PLACEHOLDER": "#b3a393",
		"TAB_OFF": "#241913",
		"MENU_HOVER": "#5c4636",
		"BEZEL": "#150e0b",
	},
	"chaud": {  # beige, bois clair, terracotta
		"INK": "#3a2e25",
		"MUTED": "#645444",
		"LIME": "#9a4929",
		"LIME_HOVER": "#ab5633",
		"LIME_PRESSED": "#8f4223",
		"ON_LIME": "#fffaf2",
		"OK": "#2f6f2f",
		"WARN": "#8a5a00",
		"ERROR": "#a3392b",
		"INFO": "#2a6590",
		"BACKDROP": "#e9e0d2",
		"PANEL": "#f7f1e7",
		"FIELD": "#fffbf4",
		"EDGE": "#c9baa6",
		"BUTTON": "#e8dccb",
		"BUTTON_HOVER": "#ddceb9",
		"BUTTON_PRESSED": "#d2c0a8",
		"BUTTON_OFF": "#eee6da",
		"TEXT_OFF": "#6e6050",
		"PLACEHOLDER": "#76685a",
		"TAB_OFF": "#ece3d6",
		"MENU_HOVER": "#ddceb9",
		"BEZEL": "#e9e0d2",
	},
	"sauge": {  # crème et sauge
		"INK": "#2b3329",
		"MUTED": "#515c4d",
		"LIME": "#55672f",
		"LIME_HOVER": "#657a38",
		"LIME_PRESSED": "#47562a",
		"ON_LIME": "#fbfaf0",
		"OK": "#2a7048",
		"WARN": "#85580a",
		"ERROR": "#9c3b30",
		"INFO": "#2d6788",
		"BACKDROP": "#e6e8d8",
		"PANEL": "#f5f4e8",
		"FIELD": "#fdfcf5",
		"EDGE": "#bfc6ab",
		"BUTTON": "#e3e7d2",
		"BUTTON_HOVER": "#d7ddc1",
		"BUTTON_PRESSED": "#cbd3b0",
		"BUTTON_OFF": "#ebeddf",
		"TEXT_OFF": "#5f6a5a",
		"PLACEHOLDER": "#6c7767",
		"TAB_OFF": "#e9ebdb",
		"MENU_HOVER": "#d7ddc1",
		"BEZEL": "#e6e8d8",
	},
	"ardoise": {  # gris-bleu clair, ardoise
		"INK": "#25303b",
		"MUTED": "#4d5b69",
		"LIME": "#3d5a80",
		"LIME_HOVER": "#4b6a94",
		"LIME_PRESSED": "#314a69",
		"ON_LIME": "#f8fafc",
		"OK": "#2b6e4b",
		"WARN": "#8a5a00",
		"ERROR": "#a13d3d",
		"INFO": "#1f6a8a",
		"BACKDROP": "#e8edf3",
		"PANEL": "#ffffff",
		"FIELD": "#f6f8fb",
		"EDGE": "#c6d0dc",
		"BUTTON": "#f6f8fb",
		"BUTTON_HOVER": "#e5ebf3",
		"BUTTON_PRESSED": "#d8e2ef",
		"BUTTON_OFF": "#e6ebf1",
		"TEXT_OFF": "#5a6672",
		"PLACEHOLDER": "#667380",
		"TAB_OFF": "#e8edf3",
		"MENU_HOVER": "#d0d9e4",
		"BEZEL": "#dfe5ec",
	},
}

static var palette_id := DEFAULT_PALETTE

# --- Texte et accents, fonds et traits : valeurs de la palette choisie (`use`) ---
static var INK: Color = _c("INK")
static var MUTED: Color = _c("MUTED")
static var LIME: Color = _c("LIME")
static var LIME_HOVER: Color = _c("LIME_HOVER")
static var LIME_PRESSED: Color = _c("LIME_PRESSED")
static var ON_LIME: Color = _c("ON_LIME")
static var HEADING: Color = _c("HEADING")
static var PRIMARY: Color = _c("PRIMARY")
static var PRIMARY_HOVER: Color = _c("PRIMARY_HOVER")
static var PRIMARY_PRESSED: Color = _c("PRIMARY_PRESSED")
static var PRIMARY_TEXT: Color = _c("PRIMARY_TEXT")
static var OK: Color = _c("OK")
static var WARN: Color = _c("WARN")
static var ERROR: Color = _c("ERROR")
static var INFO: Color = _c("INFO")
## Signal « information » des crises (cahier G-MIX UX-01 : bleu + symbole « i ») ; fixe, quelle que soit la palette, car
## INFO varie avec elle (vert dans la palette par défaut). Attention et critique : WARN et ERROR.
const SIGNAL_INFO := Color("#1F5FA8")
static var BACKDROP: Color = _c("BACKDROP")
static var PANEL: Color = _c("PANEL")
static var FIELD: Color = _c("FIELD")
static var EDGE: Color = _c("EDGE")
static var CONTROL_EDGE: Color = PANEL.lerp(HEADING, 0.58) if palette_id.begins_with("gmix") else EDGE
static var BUTTON: Color = _c("BUTTON")
static var BUTTON_HOVER: Color = _c("BUTTON_HOVER")
static var BUTTON_PRESSED: Color = _c("BUTTON_PRESSED")
static var BUTTON_OFF: Color = _c("BUTTON_OFF")
static var TEXT_OFF: Color = _c("TEXT_OFF")
static var PLACEHOLDER: Color = _c("PLACEHOLDER")
static var TAB_OFF: Color = _c("TAB_OFF")
static var MENU_HOVER: Color = _c("MENU_HOVER")
static var BEZEL: Color = _c("BEZEL")
static var MUTED_HEX: String = "#" + MUTED.to_html(false)  # hex aussi pour le BBCode
static var OK_HEX: String = "#" + OK.to_html(false)
static var WARN_HEX: String = "#" + WARN.to_html(false)
const GLASS_ALPHA := 0.86


# --- Rayons, espacements ---
const RADIUS_CONTROL := 6
const RADIUS_PANEL := 10
const RADIUS_MODAL := 12
const PANEL_PAD := Vector2i(16, 16)
const CONTROL_PAD := Vector2i(14, 8)
const FIELD_PAD := Vector2i(10, 8)
const TAB_PAD := Vector2i(20, 10)
const GAP := 8

# --- Polices officielles Inter 4.1, redistribuées sans modification sous SIL OFL 1.1 ---
const FONT_DISPLAY := "res://assets/fonts/InterDisplay-Bold.ttf"  # titres
const FONT_BODY := "res://assets/fonts/Inter-Regular.ttf"  # corps
const FONT_BODY_BOLD := "res://assets/fonts/Inter-SemiBold.ttf"  # gras du corps
const FONT_MONO := "res://assets/fonts/Inter-SemiBold.ttf"  # étiquettes et chiffres
const FONT_DISPLAY_BLACK := "res://assets/fonts/InterDisplay-Black.ttf"
const BODY_SIZE := 18
const MIN_SIZE := 15
const HEADING_FROM := 20  # `Ui.label` pose la police des titres à partir de cette taille
const TAB_SIZE := 18
const TIP_SIZE := 16
const WINDOW_TITLE_SIZE := 18

# --- Ambiance 3D (atelier et usine) ---
# Couleurs : palette 3D de assets/procedural/palette.gd (assets-3d), qui reste la seule source.
const SKY_TOP := Palette.SKY  # hémisphère : ciel
const SKY_HORIZON := Palette.BACKGROUND  # fond et brouillard
const GROUND := Palette.GROUND_BOUNCE  # hémisphère : sol
const SUN := Palette.SUN  # soleil chaud
const FOG := Palette.BACKGROUND
const LAWN := Palette.GRASS  # herbe autour du hall
const TONE_EXPOSURE := 0.6  # l'ACES de Godot éclaircit (gain 1/0,6 en entrée) : exposition réduite pour garder le sauge de la palette
const AMBIENT_ENERGY := 0.45
const SUN_ENERGY := 0.8


static func _c(key: String) -> Color:
	var palette: Dictionary = PALETTES[palette_id]
	var fallback := {"HEADING": "INK", "PRIMARY": "LIME", "PRIMARY_HOVER": "LIME_HOVER", "PRIMARY_PRESSED": "LIME_PRESSED", "PRIMARY_TEXT": "ON_LIME"}
	return Color(str(palette.get(key, palette.get(fallback.get(key, key)))))


## Applique une palette (id inconnu : palette par défaut) puis recopie les alias de `Ui`, de `GameText` et des courbes.
## À appeler avant `Ui.make_theme()`.
static func use(id: String) -> void:
	palette_id = id if PALETTES.has(id) else DEFAULT_PALETTE
	INK = _c("INK")
	MUTED = _c("MUTED")
	LIME = _c("LIME")
	LIME_HOVER = _c("LIME_HOVER")
	LIME_PRESSED = _c("LIME_PRESSED")
	ON_LIME = _c("ON_LIME")
	HEADING = _c("HEADING")
	PRIMARY = _c("PRIMARY")
	PRIMARY_HOVER = _c("PRIMARY_HOVER")
	PRIMARY_PRESSED = _c("PRIMARY_PRESSED")
	PRIMARY_TEXT = _c("PRIMARY_TEXT")
	OK = _c("OK")
	WARN = _c("WARN")
	ERROR = _c("ERROR")
	INFO = _c("INFO")
	BACKDROP = _c("BACKDROP")
	PANEL = _c("PANEL")
	FIELD = _c("FIELD")
	EDGE = _c("EDGE")
	CONTROL_EDGE = PANEL.lerp(HEADING, 0.58) if palette_id.begins_with("gmix") else EDGE
	BUTTON = _c("BUTTON")
	BUTTON_HOVER = _c("BUTTON_HOVER")
	BUTTON_PRESSED = _c("BUTTON_PRESSED")
	BUTTON_OFF = _c("BUTTON_OFF")
	TEXT_OFF = _c("TEXT_OFF")
	PLACEHOLDER = _c("PLACEHOLDER")
	TAB_OFF = _c("TAB_OFF")
	MENU_HOVER = _c("MENU_HOVER")
	BEZEL = _c("BEZEL")
	MUTED_HEX = "#" + MUTED.to_html(false)
	OK_HEX = "#" + OK.to_html(false)
	WARN_HEX = "#" + WARN.to_html(false)
	Ui.OK = OK
	Ui.WARN = WARN
	Ui.ERROR = ERROR
	Ui.MUTED = MUTED
	Ui.ACCENT = LIME
	Ui.TEXT = INK
	Ui.BACKDROP = BACKDROP
	Ui.PANEL = PANEL
	Ui.FIELD = FIELD
	Ui.EDGE = EDGE
	GameText.GREEN = OK_HEX
	GameText.ORANGE = WARN_HEX
	GameText.GREY = MUTED_HEX
	GmixPanelView.CHART_COLORS = [LIME, INFO, WARN, OK]
	GmixDebrief.VERDICT_COLORS = {"atteint": OK, "partiel": WARN, "non_atteint": ERROR, "sans_objet": MUTED}


## Rapport de contraste WCAG entre deux couleurs opaques (1 à 21).
static func contrast(a: Color, b: Color) -> float:
	var la := a.srgb_to_linear().get_luminance()
	var lb := b.srgb_to_linear().get_luminance()
	return (maxf(la, lb) + 0.05) / (minf(la, lb) + 0.05)


## Textes de l'interface avec leur fond : [légende, texte, fond]. Le verre sur le monde est pris sur du blanc (pire cas).
static func text_pairs() -> Array:
	var glass := PANEL.lerp(Color.WHITE, 1.0 - GLASS_ALPHA)
	var pairs: Array = [
		["texte sur panneau", INK, PANEL],
		["titre sur panneau", HEADING, PANEL],
		["légende sur panneau", MUTED, PANEL],
		["accent sur panneau", LIME, PANEL],
		["texte sur champ", INK, FIELD],
		["indice de champ", PLACEHOLDER, FIELD],
		["texte sur bouton", INK, BUTTON],
		["texte sur bouton survolé", INK, BUTTON_HOVER],
		["texte sur bouton enfoncé", INK, BUTTON_PRESSED],
		["texte de contrôle inactif", TEXT_OFF, BUTTON_OFF],
		["bouton principal", PRIMARY_TEXT, PRIMARY],
		["bouton principal survolé", PRIMARY_TEXT, PRIMARY_HOVER],
		["bouton principal enfoncé", PRIMARY_TEXT, PRIMARY_PRESSED],
		["onglet choisi", INK, PANEL],
		["onglet", MUTED, TAB_OFF],
		["menu survolé", INK, MENU_HOVER],
	]
	for pair: Array in [["texte", INK], ["légende", MUTED], ["accent", LIME], ["ok", OK], ["alerte", WARN]]:
		pairs.append(["%s sur la coque de la tablette" % pair[0], pair[1], BEZEL])
	for pair: Array in [["texte", INK], ["légende", MUTED], ["accent", LIME], ["ok", OK], ["alerte", WARN], ["erreur", ERROR], ["info", INFO]]:
		pairs.append(["%s sur verre (monde clair derrière)" % pair[0], pair[1], glass])
		pairs.append(["%s sur panneau" % pair[0], pair[1], PANEL])
		pairs.append(["%s sur badge" % pair[0], pair[1], PANEL if palette_id == "gmix" else PANEL.lerp(pair[1], 0.08)])
	return pairs


## Légendes des couples qui n'atteignent pas 4,5:1, pour chaque palette (liste vide : tout est lisible).
static func contrast_failures() -> Array[String]:
	var failures: Array[String] = []
	var current := palette_id
	for id: String in PALETTES:
		use(id)
		if id.begins_with("gmix"):
			for background: Color in [FIELD, BUTTON, BUTTON_HOVER]:
				var control_ratio := contrast(CONTROL_EDGE, background)
				if control_ratio < 3.0:
					failures.append("contour interactif (%s) : %.2f:1" % [id, control_ratio])
		for pair: Array in text_pairs():
			var ratio := contrast(pair[1], pair[2])
			if ratio < 4.5:
				failures.append("%s (%s) : %.2f:1" % [pair[0], id, ratio])
	use(current)
	return failures
