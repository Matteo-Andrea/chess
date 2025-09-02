extends Node3D

# =========================
# Costanti / Config
# =========================
const SIZE: int = 8
const TILE: float = 1.0

const MODEL_TARGET_FRACTION: float = 0.9
const PAWN_TARGET_HEIGHT: float = 0.9
const PIECE_TARGET_HEIGHT: float = 1.3

# Materiali di base (immutabili)
const MAT_WHITE: StandardMaterial3D = preload("res://white_material.tres")
const MAT_BLACK: StandardMaterial3D = preload("res://black_material.tres")

# Materiali runtime (mutabili) — li inizializziamo in _ready()
var mat_white: StandardMaterial3D
var mat_black: StandardMaterial3D

const COL_MOVE    := Color(0.2, 0.8, 0.2)
const COL_CAPTURE := Color(0.9, 0.2, 0.2)
const COL_CHECK   := Color(1.0, 0.55, 0.0)

const AI_DELAY: float = 0.5

# simboli catture
const UNI_WHITE := {"pawn":"♙","rook":"♖","knight":"♘","bishop":"♗","queen":"♕","king":"♔"}
const UNI_BLACK := {"pawn":"♟","rook":"♜","knight":"♞","bishop":"♝","queen":"♛","king":"♚"}

# valore pezzi per IA
const PIECE_VALUE := {
	"king": 1_000_000,
	"queen": 9,
	"rook": 5,
	"bishop": 3,
	"knight": 3,
	"pawn": 1
}

# promozione
const PROMO_KINDS := ["queen","rook","bishop","knight"]

# === UI SCACCO / HOME ===
const RETURN_TO_MENU_SCENE := "res://MainMenu.tscn"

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
var captured_white: Array[String] = []
var captured_black: Array[String] = []

# UI catture
var label_white: Label
var label_black: Label

# UI scacco
var check_layer: CanvasLayer
var check_label: Label
var last_check_rc: Vector2i = Vector2i(-1, -1)

# UI promozione
var promotion_layer: CanvasLayer
var promotion_panel: PanelContainer
var promotion_box: HBoxContainer
var promotion_waiting: bool = false
var pending_promo_piece: Node3D = null
var pending_promo_rc: Vector2i = Vector2i(-1,-1)
var pending_promo_color: String = ""

# modalità
var ai_white: bool = false
var ai_black: bool = false
var game_over: bool = false
var human_color: String = "white"

# struttura per IA
class Move:
	var from: Vector2i
	var to: Vector2i
	var capture_kind: String = ""
	var capture_value: int = 0

# =========================
# Ready
# =========================
func _ready() -> void:
	# --- Materiali runtime (si possono modificare) ---
	mat_white = MAT_WHITE.duplicate()
	mat_white.albedo_color = Color(0.82, 0.82, 0.85)
	mat_white.metallic = 0.0
	mat_white.roughness = 0.9
	mat_white.specular = 0.3

	mat_black = MAT_BLACK.duplicate()
	# (opzionale) leggera diffusione anche per i neri
	mat_black.roughness = 0.7

	# --- Luce/Ambient più morbidi, se presenti ---
	if has_node("../DirectionalLight3D"):
		var n := $"../DirectionalLight3D"
		if n is DirectionalLight3D:
			var dl := n as DirectionalLight3D
			dl.light_energy = 0.8
			dl.shadow_enabled = true
			dl.light_indirect_energy = 0.6

	if has_node("../WorldEnvironment"):
		var we := $"../WorldEnvironment"
		if we and we.environment:
			we.environment.ambient_light_energy = 0.7
			we.environment.tone_mapper = Environment.TONE_MAPPER_ACES
			we.environment.adjustment_enabled = true
			we.environment.adjustment_exposure = 0.9


	_build_tiles()
	_init_board_array()
	_spawn_initial_position()
	_build_capture_ui()
	_build_promotion_ui()

	# leggi parametri dal MainMenu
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

	# Overlay SCACCO
	check_layer = CanvasLayer.new()
	add_child(check_layer)
	check_label = Label.new()
	check_label.visible = false
	check_label.text = ""
	check_label.add_theme_font_size_override("font_size", 28)
	check_label.add_theme_color_override("font_color", Color(1, 0.6, 0.2))
	check_label.anchor_left = 0.5
	check_label.anchor_top = 0.0
	check_label.offset_left = -120
	check_label.offset_top = 10
	check_layer.add_child(check_label)

	_update_check_ui()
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
			# chiare meno brillanti per ridurre glare
			mat.albedo_color = Color(0.23, 0.23, 0.27) if dark else Color(0.75, 0.75, 0.78)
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
	if game_over or promotion_waiting:
		return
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
# Highlight UI
# =========================
func _clear_highlights() -> void:
	_highlight_cell(selected_rc, false)
	for m in selected_moves:
		_highlight_cell(m, false)
	if last_check_rc.x >= 0:
		_highlight_cell(last_check_rc, false, COL_CHECK)
		last_check_rc = Vector2i(-1, -1)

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

	if rc in selected_moves:
		var moved_piece := selected_piece
		_move_piece(moved_piece, rc)
		white_to_move = !white_to_move
		_update_check_ui()
		_after_move_handle_promotion(moved_piece, rc, false)

	_clear_highlights()
	selected_piece = null
	selected_moves.clear()
	selected_rc = Vector2i(-1, -1)

	if !promotion_waiting:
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

# applica materiale (ricorsivo) a tutti i MeshInstance3D nel modello
func _apply_piece_material(root: Node, color: String) -> void:
	var m := (mat_white if color == "white" else mat_black)
	if root is MeshInstance3D:
		(root as MeshInstance3D).material_override = m
	for c in root.get_children():
		_apply_piece_material(c, color)

func _make_piece_model(kind: String, color: String) -> Node3D:
	var path := _model_path(kind, color)
	if ResourceLoader.exists(path):
		var scene := load(path) as PackedScene
		if scene:
			var inst := scene.instantiate() as Node3D
			_apply_piece_material(inst, color)
			return inst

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
	mi.material_override = (mat_white if color == "white" else mat_black)
	fb.add_child(mi)
	return fb

# ----- AABB combinato locale -----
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

	if _only_kings_left() and !game_over:
		_announce_draw()
		return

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
		var winner := "black" if color == "white" else "white"
		_announce_winner(winner)

# =========================
# Promozione pedone
# =========================
func _build_promotion_ui() -> void:
	promotion_layer = CanvasLayer.new()
	add_child(promotion_layer)

	promotion_panel = PanelContainer.new()
	promotion_panel.visible = false
	promotion_panel.anchor_left = 0.5
	promotion_panel.anchor_top = 0.5
	promotion_panel.offset_left = -180
	promotion_panel.offset_top = -70
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.08,0.09,0.12,0.95)
	sb.corner_radius_top_left = 10
	sb.corner_radius_top_right = 10
	sb.corner_radius_bottom_left = 10
	sb.corner_radius_bottom_right = 10
	promotion_panel.add_theme_stylebox_override("panel", sb)
	promotion_layer.add_child(promotion_panel)

	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 10)
	promotion_panel.add_child(vb)

	var title := Label.new()
	title.text = "Promuovi il pedone in:"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", 20)
	vb.add_child(title)

	promotion_box = HBoxContainer.new()
	promotion_box.add_theme_constant_override("separation", 8)
	vb.add_child(promotion_box)

	for k in PROMO_KINDS:
		var b := Button.new()
		b.text = k.capitalize()
		b.custom_minimum_size = Vector2(120, 44)
		b.pressed.connect(func(): _on_promotion_pick(k))
		promotion_box.add_child(b)

func _promote_pawn(pawn: Node3D, new_kind: String) -> void:
	for c in pawn.get_children():
		pawn.remove_child(c)
		c.queue_free()
	pawn.set_meta("kind", new_kind)
	var model := _make_piece_model(new_kind, String(pawn.get_meta("color")))
	pawn.add_child(model)
	_fit_model_to_tile(model, new_kind)

func _evaluate_promotion_score(kind: String, pawn: Node3D, at_rc: Vector2i) -> int:
	var old_kind: String = String(pawn.get_meta("kind"))
	var old_rc: Vector2i = pawn.get_meta("rc") as Vector2i

	pawn.set_meta("kind", kind)
	pawn.set_meta("rc", at_rc)
	var moves: Array[Vector2i] = _legal_moves_for(pawn)

	pawn.set_meta("kind", old_kind)
	pawn.set_meta("rc", old_rc)

	var mobility := moves.size()
	var base := int(PIECE_VALUE.get(kind, 0))
	return base * 10 + mobility

func _choose_promotion_for_ai(pawn: Node3D, at_rc: Vector2i) -> String:
	var best_kind := "queen"
	var best_score := -999999
	for k in PROMO_KINDS:
		var s := _evaluate_promotion_score(k, pawn, at_rc)
		if s > best_score:
			best_score = s
			best_kind = k
	return best_kind

func _after_move_handle_promotion(moved_piece: Node3D, to_rc: Vector2i, moved_by_ai: bool) -> void:
	if moved_piece.get_meta("kind") != "pawn":
		return
	var color := String(moved_piece.get_meta("color"))
	var last_row := 0 if color == "white" else 7
	if to_rc.x != last_row:
		return

	if moved_by_ai:
		var kind := _choose_promotion_for_ai(moved_piece, to_rc)
		_promote_pawn(moved_piece, kind)
	else:
		promotion_waiting = true
		pending_promo_piece = moved_piece
		pending_promo_rc = to_rc
		pending_promo_color = color
		promotion_panel.visible = true

func _on_promotion_pick(kind: String) -> void:
	if pending_promo_piece != null:
		_promote_pawn(pending_promo_piece, kind)
	pending_promo_piece = null
	pending_promo_rc = Vector2i(-1,-1)
	pending_promo_color = ""
	promotion_panel.visible = false
	promotion_waiting = false
	_update_check_ui()
	_maybe_schedule_ai()

# =========================
# Generazione mosse
# =========================
func _move_keeps_king_safe(p: Node3D, to_rc: Vector2i) -> bool:
	var color: String = p.get_meta("color")
	var from: Vector2i = p.get_meta("rc")
	var captured: Node3D = board[to_rc.x][to_rc.y]

	board[from.x][from.y] = null
	board[to_rc.x][to_rc.y] = p
	p.set_meta("rc", to_rc)

	var safe := !_is_in_check(color)

	p.set_meta("rc", from)
	board[from.x][from.y] = p
	board[to_rc.x][to_rc.y] = captured

	return safe

func _legal_moves_for(p: Node3D) -> Array[Vector2i]:
	var rc: Vector2i = p.get_meta("rc") as Vector2i
	var color: String = p.get_meta("color")
	var kind: String = p.get_meta("kind")

	var base: Array[Vector2i] = []
	match kind:
		"knight":
			base = _knight_moves(rc, color)
		"rook":
			base = _slide_moves(rc, color, [Vector2i(1,0), Vector2i(-1,0), Vector2i(0,1), Vector2i(0,-1)])
		"bishop":
			base = _slide_moves(rc, color, [Vector2i(1,1), Vector2i(1,-1), Vector2i(-1,1), Vector2i(-1,-1)])
		"queen":
			base = _slide_moves(rc, color, [
				Vector2i(1,0), Vector2i(-1,0), Vector2i(0,1), Vector2i(0,-1),
				Vector2i(1,1), Vector2i(1,-1), Vector2i(-1,1), Vector2i(-1,-1)
			])
		"king":
			base = _king_moves(rc, color)
		"pawn":
			base = _pawn_moves(rc, color)
		_:
			base = []

	var filtered: Array[Vector2i] = []
	for m in base:
		if _move_keeps_king_safe(p, m):
			filtered.append(m)
	return filtered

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
		if rc.x == start_row and _inside(f2) and board[f2.x][f2.y] == null:
			out.append(f2)

	for dc in [-1, 1]:
		var cap: Vector2i = rc + Vector2i(dir, dc)
		if _inside(cap):
			var occ: Node3D = board[cap.x][cap.y]
			if occ and (occ.get_meta("color") as String) != color:
				out.append(cap)
	return out

# =========================
# Rilevazione SCACCO / MOSSE GLOBALI
# =========================
func _king_pos(color: String) -> Vector2i:
	for r in range(SIZE):
		for c in range(SIZE):
			var p: Node3D = board[r][c]
			if p and p.get_meta("kind") == "king" and p.get_meta("color") == color:
				return Vector2i(r, c)
	return Vector2i(-1, -1)

func _king_node(color: String) -> Node3D:
	var rc := _king_pos(color)
	if rc.x < 0:
		return null
	return board[rc.x][rc.y]

func _try_add_square(list: Array[Vector2i], v: Vector2i) -> void:
	if _inside(v) and !(v in list):
		list.append(v)

func _squares_attacked_by(color: String) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	var occ := {}
	for r in range(SIZE):
		for c in range(SIZE):
			occ[Vector2i(r,c)] = board[r][c] != null

	for r in range(SIZE):
		for c in range(SIZE):
			var p: Node3D = board[r][c]
			if p == null or p.get_meta("color") != color:
				continue
			var kind := String(p.get_meta("kind"))
			var rc := Vector2i(r,c)
			match kind:
				"knight":
					for d in [
						Vector2i(2,1),Vector2i(2,-1),Vector2i(-2,1),Vector2i(-2,-1),
						Vector2i(1,2),Vector2i(1,-2),Vector2i(-1,2),Vector2i(-1,-2)
					]:
						_try_add_square(out, rc + d)
				"bishop", "rook", "queen":
					var dirs: Array[Vector2i] = []
					if kind == "bishop":
						dirs = [Vector2i(1,1),Vector2i(1,-1),Vector2i(-1,1),Vector2i(-1,-1)]
					elif kind == "rook":
						dirs = [Vector2i(1,0),Vector2i(-1,0),Vector2i(0,1),Vector2i(0,-1)]
					else:
						dirs = [
							Vector2i(1,0),Vector2i(-1,0),Vector2i(0,1),Vector2i(0,-1),
							Vector2i(1,1),Vector2i(1,-1),Vector2i(-1,1),Vector2i(-1,-1)
						]
					for d in dirs:
						var n := rc + d
						while _inside(n):
							_try_add_square(out, n)
							if occ.get(n, false):
								break
							n += d
				"king":
					for dr in range(-1,2):
						for dc in range(-1,2):
							if dr == 0 and dc == 0:
								continue
							_try_add_square(out, rc + Vector2i(dr,dc))
				"pawn":
					var dir := -1 if color == "white" else 1
					_try_add_square(out, rc + Vector2i(dir, -1))
					_try_add_square(out, rc + Vector2i(dir, 1))
	return out

func _is_in_check(color: String) -> bool:
	var kpos := _king_pos(color)
	if kpos.x < 0:
		return false
	var enemy := "white" if color == "black" else "black"
	var atk := _squares_attacked_by(enemy)
	return kpos in atk

func _has_any_legal_move(color: String) -> bool:
	for r in range(SIZE):
		for c in range(SIZE):
			var p: Node3D = board[r][c]
			if p and p.get_meta("color") == color:
				var ms: Array[Vector2i] = _legal_moves_for(p)
				if !ms.is_empty():
					return true
	return false

func _only_kings_left() -> bool:
	var kings := 0
	var others := 0
	for r in range(SIZE):
		for c in range(SIZE):
			var p: Node3D = board[r][c]
			if p == null: continue
			if p.get_meta("kind") == "king":
				kings += 1
			else:
				others += 1
	return kings == 2 and others == 0

func _update_check_ui() -> void:
	if last_check_rc.x >= 0:
		_highlight_cell(last_check_rc, false, COL_CHECK)
		last_check_rc = Vector2i(-1, -1)

	var col := _turn_color()

	if _only_kings_left() and !game_over:
		_announce_draw()
		return

	var in_check := _is_in_check(col)
	var has_move := _has_any_legal_move(col)

	if in_check:
		check_label.text = col.capitalize() + " in SCACCO!"
		check_label.visible = true
		var krc := _king_pos(col)
		if krc.x >= 0:
			_highlight_cell(krc, true, COL_CHECK)
			last_check_rc = krc

		if !has_move and !game_over:
			var winner := "black" if col == "white" else "white"
			_announce_winner(winner)
	else:
		check_label.visible = false
		if !has_move and !game_over:
			_announce_draw()

# =========================
# Cronologia catture UI
# =========================
func _build_capture_ui() -> void:
	var layer := CanvasLayer.new()
	add_child(layer)

	var root := Control.new()
	root.anchors_preset = Control.PRESET_TOP_WIDE
	root.offset_left = 0
	root.offset_right = 0
	root.offset_top = 6
	root.offset_bottom = 0
	layer.add_child(root)

	var bg := PanelContainer.new()
	bg.anchors_preset = Control.PRESET_TOP_WIDE
	bg.offset_left = 6
	bg.offset_right = -6
	bg.offset_top = 6
	bg.offset_bottom = 0
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0, 0, 0, 0.25)
	style.corner_radius_top_left = 8
	style.corner_radius_top_right = 8
	style.corner_radius_bottom_left = 8
	style.corner_radius_bottom_right = 8
	bg.add_theme_stylebox_override("panel", style)
	root.add_child(bg)

	var pad := MarginContainer.new()
	pad.add_theme_constant_override("margin_left", 10)
	pad.add_theme_constant_override("margin_right", 10)
	pad.add_theme_constant_override("margin_top", 6)
	pad.add_theme_constant_override("margin_bottom", 6)
	bg.add_child(pad)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	pad.add_child(row)

	label_white = Label.new()
	label_white.text = ""
	label_white.add_theme_font_size_override("font_size", 18)
	label_white.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	row.add_child(label_white)

	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(spacer)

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
# IA (semplice)
# =========================
func _maybe_schedule_ai() -> void:
	if game_over or promotion_waiting:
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
		if _is_in_check(col):
			var winner := "black" if col == "white" else "white"
			_announce_winner(winner)
		else:
			_announce_draw()
		return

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
	_after_move_handle_promotion(p, chosen.to, true)
	_update_check_ui()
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
# Utils / Fine partita
# =========================
func _turn_color() -> String:
	return "white" if white_to_move else "black"

func _announce_winner(color: String) -> void:
	if game_over:
		return
	game_over = true

	var layer := CanvasLayer.new()
	add_child(layer)

	var root := VBoxContainer.new()
	root.anchor_left = 0.5
	root.anchor_top = 0.5
	root.offset_left = -160
	root.offset_top = -70
	root.add_theme_constant_override("separation", 12)
	layer.add_child(root)

	var lab := Label.new()
	lab.text = "%s wins!" % color.capitalize()
	lab.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	lab.add_theme_font_size_override("font_size", 36)
	lab.add_theme_color_override("font_color", Color(1, 0.85, 0.2))
	root.add_child(lab)

	var btn := Button.new()
	btn.text = "Home"
	btn.custom_minimum_size = Vector2(220, 48)
	root.add_child(btn)

	var tw := create_tween()
	tw.tween_property(lab, "scale", Vector2(1.3, 1.3), 0.6).set_trans(Tween.TRANS_BOUNCE).set_ease(Tween.EASE_OUT)

	btn.pressed.connect(_on_home_pressed)

func _announce_draw() -> void:
	if game_over:
		return
	game_over = true

	var layer := CanvasLayer.new()
	add_child(layer)

	var root := VBoxContainer.new()
	root.anchor_left = 0.5
	root.anchor_top = 0.5
	root.offset_left = -140
	root.offset_top = -70
	root.add_theme_constant_override("separation", 12)
	layer.add_child(root)

	var lab := Label.new()
	lab.text = "Draw!"
	lab.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	lab.add_theme_font_size_override("font_size", 36)
	lab.add_theme_color_override("font_color", Color(0.9, 0.9, 1.0))
	root.add_child(lab)

	var btn := Button.new()
	btn.text = "Home"
	btn.custom_minimum_size = Vector2(220, 48)
	root.add_child(btn)

	var tw := create_tween()
	tw.tween_property(lab, "scale", Vector2(1.2, 1.2), 0.5)

	btn.pressed.connect(_on_home_pressed)

func _on_home_pressed() -> void:
	var err := get_tree().change_scene_to_file(RETURN_TO_MENU_SCENE)
	if err != OK:
		push_error("Failed to change scene to %s (error %d)" % [RETURN_TO_MENU_SCENE, err])
