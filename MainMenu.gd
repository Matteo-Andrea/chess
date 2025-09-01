extends Control

# Percorso della scena di gioco
const GAME_SCENE := "res://Main.tscn"

# Riferimenti UI
var center: CenterContainer
var vbox: VBoxContainer
var btn_options: Button
var btn_cpu_cpu: Button
var btn_cpu_g1: Button
var color_row: HBoxContainer
var btn_white: Button
var btn_black: Button
var title_lbl: Label

func _ready() -> void:
	_build_ui()
	_wire_events()

# ------------------------------------------------------
# UI BUILD (tutto in codice)
# ------------------------------------------------------
func _build_ui() -> void:
	# Riempie lo schermo
	anchor_left = 0.0
	anchor_top = 0.0
	anchor_right = 1.0
	anchor_bottom = 1.0
	offset_left = 0
	offset_top = 0
	offset_right = 0
	offset_bottom = 0

	# Sfondo
	var bg := ColorRect.new()
	bg.color = Color(0.10, 0.11, 0.13)
	bg.anchor_left = 0.0
	bg.anchor_top = 0.0
	bg.anchor_right = 1.0
	bg.anchor_bottom = 1.0
	add_child(bg)

	# Contenitore centrale
	center = CenterContainer.new()
	center.anchor_left = 0.0
	center.anchor_top = 0.0
	center.anchor_right = 1.0
	center.anchor_bottom = 1.0
	add_child(center)

	# Colonna comandi
	vbox = VBoxContainer.new()
	vbox.alignment = BoxContainer.ALIGNMENT_CENTER
	vbox.add_theme_constant_override("separation", 14)
	center.add_child(vbox)

	# Titolo
	title_lbl = Label.new()
	title_lbl.text = "CHESS"
	title_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title_lbl.add_theme_font_size_override("font_size", 42)
	title_lbl.add_theme_color_override("font_color", Color(0.90, 0.92, 1.0))
	vbox.add_child(title_lbl)

	vbox.add_child(_spacer(8))

	# Bottoni principali
	btn_options = _make_button("Options")
	btn_cpu_cpu = _make_button("Play: CPU vs CPU")
	btn_cpu_g1  = _make_button("Play: CPU vs G1")

	vbox.add_child(btn_options)
	vbox.add_child(btn_cpu_cpu)
	vbox.add_child(btn_cpu_g1)

	# Riga scelta colore (nascosta finché non si preme CPU vs G1)
	color_row = HBoxContainer.new()
	color_row.alignment = BoxContainer.ALIGNMENT_CENTER
	color_row.visible = false
	color_row.add_theme_constant_override("separation", 12)

	var lbl := Label.new()
	lbl.text = "Choose side:"
	lbl.add_theme_font_size_override("font_size", 20)
	color_row.add_child(lbl)

	btn_white = _make_button("White")
	btn_black = _make_button("Black")
	color_row.add_child(btn_white)
	color_row.add_child(btn_black)

	vbox.add_child(color_row)

func _spacer(px: int) -> Control:
	var c := Control.new()
	c.custom_minimum_size = Vector2(0, px)
	return c

func _make_button(text: String) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(340, 56)
	b.add_theme_font_size_override("font_size", 22)
	b.add_theme_color_override("font_color", Color(0.95, 0.96, 1.0))
	b.add_theme_color_override("font_hover_color", Color(1.0, 1.0, 1.0))
	return b

# ------------------------------------------------------
# EVENTI
# ------------------------------------------------------
func _wire_events() -> void:
	btn_options.pressed.connect(_on_options_pressed)
	btn_cpu_cpu.pressed.connect(_on_cpu_vs_cpu_pressed)
	btn_cpu_g1.pressed.connect(_on_cpu_vs_g1_pressed)
	btn_white.pressed.connect(_on_pick_white_pressed)
	btn_black.pressed.connect(_on_pick_black_pressed)

func _on_options_pressed() -> void:
	# Qui puoi aprire un popup con impostazioni, audio, ecc.
	print("[MainMenu] Options pressed")

func _on_cpu_vs_cpu_pressed() -> void:
	get_tree().set_meta("mode", "CPU_VS_CPU")
	# human_color non serve, ma lo azzero per chiarezza
	get_tree().set_meta("human_color", "")
	_start_game()

func _on_cpu_vs_g1_pressed() -> void:
	# Mostra scelta colore per l'umano
	color_row.visible = true

func _on_pick_white_pressed() -> void:
	_start_cpu_vs_human("white")

func _on_pick_black_pressed() -> void:
	_start_cpu_vs_human("black")

func _start_cpu_vs_human(human_color: String) -> void:
	get_tree().set_meta("mode", "CPU_VS_HUMAN")
	get_tree().set_meta("human_color", human_color)
	_start_game()

func _start_game() -> void:
	var err := get_tree().change_scene_to_file(GAME_SCENE)
	if err != OK:
		push_error("Failed to change scene to %s (error %d)" % [GAME_SCENE, err])
