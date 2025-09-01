extends Node3D

# =========================
# Costanti / Config
# =========================
const SIZE: int = 8
const TILE: float = 1.0

const MODEL_TARGET_FRACTION: float = 0.9
const PAWN_TARGET_HEIGHT: float = 0.9
const PIECE_TARGET_HEIGHT: float = 1.3

const MAT_WHITE: StandardMaterial3D = preload("res://white_material.tres")
const MAT_BLACK: StandardMaterial3D = preload("res://black_material.tres")

const COL_MOVE := Color(0.2, 0.8, 0.2)
const COL_CAPTURE := Color(0.9, 0.2, 0.2)

const AI_DELAY: float = 0.5

# simboli catture
const UNI_WHITE := {"pawn":"♙","rook":"♖","knight":"♘","bishop":"♗","queen":"♕","king":"♔"}
const UNI_BLACK := {"pawn":"♟","rook":"♜","knight":"♞","bishop":"♝","queen":"♛","king":"♚"}

# valore pezzi per IA
const PIECE_VALUE := {
	"king": 1_000_000,  # così se può, lo prende SEMPRE
	"queen": 9,
	"rook": 5,
	"bishop": 3,
	"knight": 3,
	"pawn": 1
}

# =========================
# Stato
# =========================
@onready var camera: Camera3D = $"../Camera3D"

var board: Array = []                      # 8x8 Node3D o null
var white_to_move: bool = true

var selected_piece: Node3D = null
var selected_moves: Array[Vector2i] = []
var selected_rc: Vector2i = Vector2i(-1, -1)

# catture (cronologia simboli)
var captured_white: Array[String] = []     # pezzi bianchi catturati (cioè presi dai neri)
var captured_black: Array[String] = []     # pezzi neri catturati (cioè presi dai bianchi)

# UI cronologia
var label_white: Label                     # top-left
var label_black: Label                     # top-right

# modalità
var ai_white: bool = false
var ai_black: bool = false
var game_over: bool = false
var human_color: String = "white"          # usato in CPU vs HUMAN

# struttura per IA
class Move:
	var from: Vector2i
	var to: Vector2i
	var capture_kind: String = ""           # "" se mossa non di cattura
	var capture_value: int = 0

# =========================
# Ready
# =========================
func _ready() -> void:
	_build_tiles()
	_init_board_array()
	_spawn_initial_position()
	_build_capture_ui()

	# leggi parametri dal MainMenu generato via codice
	var mode: String = String(get_tree().get_meta("mode")) if get_tree().has_meta("mode") else ""
	human_color = String(get_tree().get_meta("human_color")) if get_tree().has_meta("human_color") else "white"

	

	ai_white = false
	ai_black = false
	if mode == "CPU_VS_CPU":
		ai_white = true
		ai_black = true
	elif mode == "CPU_VS_HUMAN":
		if human_color == "white":
			ai_black = true
		else:
			ai_white = true

	_maybe_schedule_ai()

# =========================
# Scacchiera (mesh + pick)
# =========================
func _build_tiles() -> void:
	for r in range(SIZE):
		for c in range(SIZE):
			var tile := MeshInstance3D.new()
			var mesh := BoxMesh.new()
			mesh.size = Vector3(TILE, 0.08, TILE)
			tile.mesh = mesh
			tile.position = Vector3(c * TILE, -0.04, r * TILE)

			var mat := StandardMaterial3D.new()
			var dark: bool = ((r + c) % 2) == 1
			mat.albedo_color = Color(0.23, 0.23, 0.27) if dark else Color(0.86, 0.86, 0.88)
			mat.roughness = 0.6
			tile.material_override = mat

			var body := StaticBody3D.new()
			var shape := CollisionShape3D.new()
			var box := BoxShape3D.new()
			box.size = Vector3(TILE, 0.1, TILE)
			shape.shape = box
			body.add_child(shape)
			tile.add_child(body)

			tile.set_meta("rc", Vector2i(r, c))
			add_child(tile)

func _unhandled_input(event: InputEvent) -> void:
	if game_over:
		return
	# se è turno IA, blocchiamo input utente
	var who := _turn_color()
	if (who == "white" and ai_white) or (who == "black" and ai_black):
		return

	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
		var rc := _ray_pick_rc()
		if rc != Vector2i(-1, -1):
			_on_click_rc(rc)

func _ray_pick_rc() -> Vector2i:
	var mpos: Vector2 = get_viewport().get_mouse_position()
	var from: Vector3 = camera.project_ray_origin(mpos)
	var to: Vector3 = from + camera.project_ray_normal(mpos) * 1000.0

	var space := get_world_3d().direct_space_state
	var params := PhysicsRayQueryParameters3D.create(from, to)
	var hit: Dictionary = space.intersect_ray(params)

	if hit.size() > 0 and hit.has("collider"):
		var collider := hit["collider"] as Object
		var parent_node := (collider as Node).get_parent()
		if parent_node and parent_node.has_meta("rc"):
			return parent_node.get_meta("rc") as Vector2i
	return Vector2i(-1, -1)

# =========================
# Highlight UI (verde/rosso)
# =========================
func _clear_highlights() -> void:
	_highlight_cell(selected_rc, false)
	for m in selected_moves:
		_highlight_cell(m, false)

func _highlight_cell(rc: Vector2i, on: bool, col: Color = COL_MOVE) -> void:
	if rc.x < 0:
		return
	for child in get_children():
		if child is MeshInstance3D and child.has_meta("rc") and (child.get_meta("rc") as Vector2i) == rc:
			var sm := ((child as MeshInstance3D).get_active_material(0)) as StandardMaterial3D
			if sm:
				if on:
					sm.emission_enabled = true
					sm.emission = col
					sm.emission_energy = 0.9
				else:
					sm.emission_enabled = false
					sm.emission = Color(0, 0, 0)
					sm.emission_energy = 0.0
			return

func _is_capture_square(rc: Vector2i, mover_color: String) -> bool:
	var occ: Node3D = board[rc.x][rc.y]
	return occ != null and (occ.get_meta("color") as String) != mover_color

func _on_click_rc(rc: Vector2i) -> void:
	var p: Node3D = board[rc.x][rc.y]
	var turn_col := _turn_color()

	if selected_piece == null:
		if p and (p.get_meta("color") as String) == turn_col:
			selected_piece = p
			selected_rc = rc
			selected_moves = _legal_moves_for(p)
			_highlight_cell(selected_rc, true, COL_MOVE)
			for m in selected_moves:
				var is_cap := _is_capture_square(m, turn_col)
				_highlight_cell(m, true, COL_CAPTURE if is_cap else COL_MOVE)
		return

	# cambio selezione
	if p and (p.get_meta("color") as String) == turn_col:
		_clear_highlights()
		selected_piece = p
		selected_rc = rc
		selected_moves = _legal_moves_for(p)
		_highlight_cell(selected_rc, true, COL_MOVE)
		for m in selected_moves:
			var is_cap2 := _is_capture_square(m, turn_col)
			_highlight_cell(m, true, COL_CAPTURE if is_cap2 else COL_MOVE)
		return

	# muovo se valido
	if rc in selected_moves:
		_move_piece(selected_piece, rc)
		white_to_move = !white_to_move

	_clear_highlights()
	selected_piece = null
	selected_moves.clear()
	selected_rc = Vector2i(-1, -1)

	_maybe_schedule_ai()

# =========================
# Board / pezzi
# =========================
func _init_board_array() -> void:
	board.resize(SIZE)
	for r in range(SIZE):
		board[r] = []
		for _c in range(SIZE):
			board[r].append(null)

func _rc_to_world(rc: Vector2i) -> Vector3:
	return Vector3(rc.y * TILE, 0.0, rc.x * TILE)

func _kind_title(kind: String) -> String:
	var map := {"pawn":"Pawn","rook":"Rook","knight":"Knight","bishop":"Bishop","queen":"Queen","king":"King"}
	return map.get(kind, kind.capitalize())

func _model_path(kind: String, color: String) -> String:
	return "res://models/%s/%s_%s.glb" % [color, color.capitalize(), _kind_title(kind)]

func _make_piece_model(kind: String, color: String) -> Node3D:
	var path := _model_path(kind, color)
	if ResourceLoader.exists(path):
		var scene := load(path) as PackedScene
		if scene:
			return scene.instantiate() as Node3D

	# fallback
	var fb := Node3D.new()
	var mi := MeshInstance3D.new()
	if kind == "pawn":
		var s := SphereMesh.new()
		s.radius = 0.28
		mi.mesh = s
		mi.position.y = 0.28
	else:
		var cap := CapsuleMesh.new()
		cap.radius = 0.22
		cap.height = 1.2
		mi.mesh = cap
		mi.position.y = 0.6
	mi.material_override = (MAT_WHITE if color == "white" else MAT_BLACK)
	fb.add_child(mi)
	return fb

# ----- AABB combinato locale (niente global_transform) -----
func _combined_aabb_local(root: Node3D) -> AABB:
	var list: Array[AABB] = []
	_collect_aabb(root, Transform3D.IDENTITY, list)
	if list.is_empty():
		return AABB(Vector3.ZERO, Vector3.ZERO)
	var acc: AABB = list[0]
	for i in range(1, list.size()):
		acc = acc.merge(list[i])
	return acc

func _collect_aabb(n: Node, xf: Transform3D, out: Array[AABB]) -> void:
	var next_xf: Transform3D = xf
	if n is Node3D:
		next_xf = xf * (n as Node3D).transform

	if n is MeshInstance3D:
		var mi := n as MeshInstance3D
		var a := mi.get_aabb()
		var corners: Array[Vector3] = [
			Vector3(a.position.x, a.position.y, a.position.z),
			Vector3(a.position.x + a.size.x, a.position.y, a.position.z),
			Vector3(a.position.x, a.position.y + a.size.y, a.position.z),
			Vector3(a.position.x, a.position.y, a.position.z + a.size.z),
			Vector3(a.position.x + a.size.x, a.position.y + a.size.y, a.position.z),
			Vector3(a.position.x + a.size.x, a.position.y, a.position.z + a.size.z),
			Vector3(a.position.x, a.position.y + a.size.y, a.position.z + a.size.z),
			Vector3(a.position.x + a.size.x, a.position.y + a.size.y, a.position.z + a.size.z),
		]
		var p0: Vector3 = next_xf * corners[0]
		var minv: Vector3 = p0
		var maxv: Vector3 = p0
		for i in range(1, corners.size()):
			var p: Vector3 = next_xf * corners[i]
			minv = Vector3(min(minv.x, p.x), min(minv.y, p.y), min(minv.z, p.z))
			maxv = Vector3(max(maxv.x, p.x), max(maxv.y, p.y), max(maxv.z, p.z))
		out.append(AABB(minv, maxv - minv))

	for c in n.get_children():
		_collect_aabb(c, next_xf, out)

func _fit_model_to_tile(model_root: Node3D, kind: String) -> void:
	var aabb: AABB = _combined_aabb_local(model_root)
	if aabb.size == Vector3.ZERO:
		return

	var target_xy: float = TILE * MODEL_TARGET_FRACTION
	var target_h: float = PAWN_TARGET_HEIGHT if kind == "pawn" else PIECE_TARGET_HEIGHT

	var sx: float = target_xy / max(aabb.size.x, 0.0001)
	var sz: float = target_xy / max(aabb.size.z, 0.0001)
	var sy: float = target_h  / max(aabb.size.y, 0.0001)
	var s: float = min(sx, min(sz, sy))

	model_root.scale = Vector3(s, s, s)

	# ricalcolo per appoggiare a terra
	aabb = _combined_aabb_local(model_root)
	model_root.position.y -= aabb.position.y

func _spawn_piece(kind: String, color: String, rc: Vector2i) -> void:
	var piece := Node3D.new()
	piece.set_meta("kind", kind)
	piece.set_meta("color", color)
	piece.set_meta("rc", rc)

	var model := _make_piece_model(kind, color)
	piece.add_child(model)
	add_child(piece)

	_fit_model_to_tile(model, kind)
	piece.position = _rc_to_world(rc)
	board[rc.x][rc.y] = piece

func _spawn_initial_position() -> void:
	var back_black := ["rook","knight","bishop","queen","king","bishop","knight","rook"]
	for c in range(SIZE):
		_spawn_piece("pawn","black",Vector2i(1,c))
		_spawn_piece(back_black[c],"black",Vector2i(0,c))
	var back_white := ["rook","knight","bishop","queen","king","bishop","knight","rook"]
	for c in range(SIZE):
		_spawn_piece("pawn","white",Vector2i(6,c))
		_spawn_piece(back_white[c],"white",Vector2i(7,c))

# =========================
# Mosse / catture
# =========================
func _move_piece(p: Node3D, to_rc: Vector2i) -> void:
	var from: Vector2i = p.get_meta("rc") as Vector2i
	var target: Node3D = board[to_rc.x][to_rc.y]

	if target:
		var t_color := target.get_meta("color") as String
		var t_kind := target.get_meta("kind") as String
		board[to_rc.x][to_rc.y] = null
		_capture_piece(target, t_color, t_kind, to_rc)

	board[from.x][from.y] = null
	board[to_rc.x][to_rc.y] = p
	p.set_meta("rc", to_rc)
	p.position = _rc_to_world(to_rc)

func _capture_piece(target: Node3D, color: String, kind: String, at: Vector2i) -> void:
	var sym: String = String(UNI_WHITE[kind]) if color == "white" else String(UNI_BLACK[kind])
	if color == "white":
		captured_white.append(sym)
	else:
		captured_black.append(sym)
	_refresh_capture_labels()

	var tw = create_tween()
	tw.tween_property(target, "scale", target.scale * 0.0, 0.15)
	tw.tween_callback(Callable(target, "queue_free"))

	if kind == "king":
		_announce_winner("black" if color == "white" else "white")

# =========================
# Generazione mosse (base)
# =========================
func _legal_moves_for(p: Node3D) -> Array[Vector2i]:
	var rc: Vector2i = p.get_meta("rc") as Vector2i
	var color: String = p.get_meta("color")
	var kind: String = p.get_meta("kind")
	match kind:
		"knight":
			return _knight_moves(rc, color)
		"rook":
			return _slide_moves(rc, color, [Vector2i(1,0), Vector2i(-1,0), Vector2i(0,1), Vector2i(0,-1)])
		"bishop":
			return _slide_moves(rc, color, [Vector2i(1,1), Vector2i(1,-1), Vector2i(-1,1), Vector2i(-1,-1)])
		"queen":
			return _slide_moves(rc, color, [
				Vector2i(1,0), Vector2i(-1,0), Vector2i(0,1), Vector2i(0,-1),
				Vector2i(1,1), Vector2i(1,-1), Vector2i(-1,1), Vector2i(-1,-1)
			])
		"king":
			return _king_moves(rc, color)
		"pawn":
			return _pawn_moves(rc, color)
		_:
			return []

func _inside(n: Vector2i) -> bool:
	return n.x >= 0 and n.x < SIZE and n.y >= 0 and n.y < SIZE

func _knight_moves(rc: Vector2i, color: String) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	var d: Array[Vector2i] = [
		Vector2i(2,1), Vector2i(2,-1), Vector2i(-2,1), Vector2i(-2,-1),
		Vector2i(1,2), Vector2i(1,-2), Vector2i(-1,2), Vector2i(-1,-2)
	]
	for v in d:
		var n: Vector2i = rc + v
		if _inside(n):
			var occ: Node3D = board[n.x][n.y]
			if occ == null or (occ.get_meta("color") as String) != color:
				out.append(n)
	return out

func _slide_moves(rc: Vector2i, color: String, dirs: Array[Vector2i]) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	for dvec in dirs:
		var n: Vector2i = rc + dvec
		while _inside(n):
			var occ: Node3D = board[n.x][n.y]
			if occ == null:
				out.append(n)
			else:
				if (occ.get_meta("color") as String) != color:
					out.append(n)
				break
			n += dvec
	return out

func _king_moves(rc: Vector2i, color: String) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	for dr in range(-1, 2):
		for dc in range(-1, 2):
			if dr == 0 and dc == 0:
				continue
			var n: Vector2i = rc + Vector2i(dr, dc)
			if _inside(n):
				var occ: Node3D = board[n.x][n.y]
				if occ == null or (occ.get_meta("color") as String) != color:
					out.append(n)
	return out

func _pawn_moves(rc: Vector2i, color: String) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	var dir: int = -1 if color == "white" else 1
	var start_row: int = 6 if color == "white" else 1


	var f1: Vector2i = rc + Vector2i(dir, 0)
	if _inside(f1) and board[f1.x][f1.y] == null:
		out.append(f1)
		var f2: Vector2i = rc + Vector2i(dir * 2, 0)
		if rc.x == start_row and board[f2.x][f2.y] == null:
			out.append(f2)

	for dc in [-1, 1]:
		var cap: Vector2i = rc + Vector2i(dir, dc)
		if _inside(cap):
			var occ: Node3D = board[cap.x][cap.y]
			if occ and (occ.get_meta("color") as String) != color:
				out.append(cap)
	return out

# =========================
# Cronologia catture UI
# =========================
func _build_capture_ui() -> void:
	var layer := CanvasLayer.new()
	add_child(layer)

	# Root 2D che occupa tutta la larghezza in alto
	var root := Control.new()
	root.anchors_preset = Control.PRESET_TOP_WIDE
	root.offset_left = 0
	root.offset_right = 0
	root.offset_top = 6
	root.offset_bottom = 0
	layer.add_child(root)

	# (Opzionale) Barra di sfondo per leggere meglio il testo
	var bg := PanelContainer.new()
	bg.anchors_preset = Control.PRESET_TOP_WIDE
	bg.offset_left = 6
	bg.offset_right = -6
	bg.offset_top = 6
	bg.offset_bottom = 0
	# colore/blend leggeri
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0, 0, 0, 0.25)
	style.corner_radius_top_left = 8
	style.corner_radius_top_right = 8
	style.corner_radius_bottom_left = 8
	style.corner_radius_bottom_right = 8
	bg.add_theme_stylebox_override("panel", style)
	root.add_child(bg)

	# Contenitore orizzontale con padding
	var pad := MarginContainer.new()
	pad.add_theme_constant_override("margin_left", 10)
	pad.add_theme_constant_override("margin_right", 10)
	pad.add_theme_constant_override("margin_top", 6)
	pad.add_theme_constant_override("margin_bottom", 6)
	bg.add_child(pad)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	pad.add_child(row)

	# Label a SINISTRA: pezzi bianchi catturati (catturati dai Neri)
	label_white = Label.new()
	label_white.text = ""
	label_white.add_theme_font_size_override("font_size", 18)
	label_white.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	row.add_child(label_white)

	# Spacer elastico: spinge la label nera a destra
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(spacer)

	# Label a DESTRA: pezzi neri catturati (catturati dai Bianchi)
	label_black = Label.new()
	label_black.text = ""
	label_black.add_theme_font_size_override("font_size", 18)
	label_black.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	label_black.size_flags_horizontal = Control.SIZE_SHRINK_END
	row.add_child(label_black)

	_refresh_capture_labels()


func _refresh_capture_labels() -> void:
	label_white.text = "Catturati dai Neri: " + "".join(captured_white)
	label_black.text = "".join(captured_black) + " :Catturati dai Bianchi"

# =========================
# IA: prima la miglior cattura, altrimenti random
# =========================
func _maybe_schedule_ai() -> void:
	if game_over:
		return
	var who: String = _turn_color()
	if (who == "white" and ai_white) or (who == "black" and ai_black):
		await get_tree().create_timer(AI_DELAY).timeout
		_do_ai_move()

func _do_ai_move() -> void:
	if game_over:
		return

	var col: String = _turn_color()
	var all: Array = _all_moves_for_color(col)


	if all.is_empty():
		# nessuna mossa → vittoria avversario
		_announce_winner("black" if col == "white" else "white")
		return

	# scegli cattura migliore se presente
	var best_idx: int = -1
	var best_val: int = -999999
	for i in range(all.size()):
		var mv: Move = all[i]
		if mv.capture_value > best_val:
			best_val = mv.capture_value
			best_idx = i

	var chosen: Move
	if best_idx >= 0 and best_val > 0:
		chosen = all[best_idx]
	else:
		chosen = all[randi() % all.size()]

	var p: Node3D = board[chosen.from.x][chosen.from.y]
	if p == null:
		return

	_move_piece(p, chosen.to)
	white_to_move = !white_to_move
	_maybe_schedule_ai()

func _all_moves_for_color(col: String) -> Array:
	var out: Array = []
	for r in range(SIZE):
		for c in range(SIZE):
			var p: Node3D = board[r][c]
			if p and (p.get_meta("color") as String) == col:
				var ms: Array[Vector2i] = _legal_moves_for(p)
				for m in ms:
					var mv := Move.new()
					mv.from = Vector2i(r, c)
					mv.to = m
					var occ: Node3D = board[m.x][m.y]
					if occ:
						var k: String = occ.get_meta("kind")
						mv.capture_kind = k
						mv.capture_value = int(PIECE_VALUE.get(k, 0))
					out.append(mv)
	return out

# =========================
# Utils
# =========================
func _turn_color() -> String:
	return "white" if white_to_move else "black"

func _announce_winner(color: String) -> void:
	if game_over:
		return
	game_over = true

	# popup di fine
	var layer := CanvasLayer.new()
	add_child(layer)

	var lab := Label.new()
	lab.text = "%s wins!" % color.capitalize()
	lab.add_theme_font_size_override("font_size", 36)
	lab.add_theme_color_override("font_color", Color(1, 0.85, 0.2))
	# centratura
	lab.anchor_left = 0.5
	lab.anchor_top = 0.5
	lab.offset_left = -110
	lab.offset_top = -22
	layer.add_child(lab)

	var tw := create_tween()
	tw.tween_property(lab, "scale", Vector2(1.4, 1.4), 0.9).set_trans(Tween.TRANS_BOUNCE).set_ease(Tween.EASE_OUT)
