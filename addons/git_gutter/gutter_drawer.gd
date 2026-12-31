@tool
extends RefCounted

const GitDiffParser := preload("res://addons/git_gutter/git_diff_parser.gd")

signal hunk_hovered(code_edit: CodeEdit, line: int, hunk: GitDiffParser.DiffHunk)
signal hunk_hover_ended()
signal editor_scrolled()

const GUTTER_NAME: String = "git_gutter"
const GUTTER_WIDTH_BASE: float = 8.0
const BAR_WIDTH_BASE: float = 3.0
const TRIANGLE_WIDTH_BASE: float = 5.0
const TRIANGLE_HEIGHT_BASE: float = 6.0
const HOVER_PADDING_BASE: float = 4.0

const COLOR_ADDED: Color = Color(0.35, 0.72, 0.38, 0.95)
const COLOR_MODIFIED: Color = Color(0.24, 0.62, 0.95, 0.95)
const COLOR_DELETED: Color = Color(0.90, 0.30, 0.30, 0.95)

## Maps CodeEdit instance_id -> latest GitDiffParser.DiffResult.
var _diffs_by_editor_id: Dictionary[int, GitDiffParser.DiffResult] = {}
## Maps CodeEdit instance_id -> Vector2(left_x, right_x) of our custom gutter in local coords.
var _gutter_x_bounds_by_editor_id: Dictionary[int, Vector2] = {}
## Tracks which CodeEdit instance_ids have hover signals connected.
var _connected_editor_ids: Dictionary[int, bool] = {}


## Attaches the custom gutter (if not already present), stores the latest diff,
## and triggers a redraw on the given CodeEdit.
func update_code_edit(code_edit: CodeEdit, diff: GitDiffParser.DiffResult) -> void:
	if not is_instance_valid(code_edit):
		return

	_prune_invalid_editors()
	_ensure_gutter(code_edit)
	_connect_editor_signals(code_edit)
	_diffs_by_editor_id[code_edit.get_instance_id()] = diff
	code_edit.queue_redraw()


## Removes the custom gutter, signals, and cached diff data from a single CodeEdit.
func clear_code_edit(code_edit: CodeEdit) -> void:
	if not is_instance_valid(code_edit):
		return

	var editor_id: int = code_edit.get_instance_id()
	_disconnect_editor_signals(code_edit)
	_diffs_by_editor_id.erase(editor_id)
	_gutter_x_bounds_by_editor_id.erase(editor_id)
	_remove_gutter(code_edit)
	code_edit.queue_redraw()


## Removes the custom gutter and signals from every CodeEdit we touched (called on plugin disable).
func clear_all() -> void:
	for editor_id: int in _diffs_by_editor_id:
		var obj: Object = instance_from_id(editor_id)
		if is_instance_valid(obj) and obj is CodeEdit:
			var code_edit: CodeEdit = obj as CodeEdit
			_disconnect_editor_signals(code_edit)
			_remove_gutter(code_edit)
			code_edit.queue_redraw()
	_diffs_by_editor_id.clear()
	_gutter_x_bounds_by_editor_id.clear()
	_connected_editor_ids.clear()


func _ensure_gutter(code_edit: CodeEdit) -> void:
	var gutter_idx: int = _find_gutter_index(code_edit)
	if gutter_idx == -1:
		# Append at the end (-1) so we never shift Godot's built-in gutter indices
		# (breakpoints, line numbers, code folding).
		code_edit.add_gutter(-1)
		gutter_idx = code_edit.get_gutter_count() - 1
		code_edit.set_gutter_name(gutter_idx, GUTTER_NAME)
		code_edit.set_gutter_type(gutter_idx, TextEdit.GUTTER_TYPE_CUSTOM)
		code_edit.set_gutter_draw(gutter_idx, true)
		code_edit.set_gutter_clickable(gutter_idx, false)
		code_edit.set_gutter_overwritable(gutter_idx, false)

	var scale: float = _get_editor_scale()
	code_edit.set_gutter_width(gutter_idx, int(round(GUTTER_WIDTH_BASE * scale)))
	code_edit.set_gutter_custom_draw(gutter_idx, _on_draw_gutter.bind(code_edit))


func _connect_editor_signals(code_edit: CodeEdit) -> void:
	var editor_id: int = code_edit.get_instance_id()
	if _connected_editor_ids.has(editor_id):
		return

	var gui_cb: Callable = _on_editor_gui_input.bind(code_edit)
	if not code_edit.gui_input.is_connected(gui_cb):
		code_edit.gui_input.connect(gui_cb)

	var exit_cb: Callable = _on_editor_mouse_exited
	if not code_edit.mouse_exited.is_connected(exit_cb):
		code_edit.mouse_exited.connect(exit_cb)

	_connected_editor_ids[editor_id] = true


func _disconnect_editor_signals(code_edit: CodeEdit) -> void:
	var editor_id: int = code_edit.get_instance_id()
	_connected_editor_ids.erase(editor_id)

	var gui_cb: Callable = _on_editor_gui_input.bind(code_edit)
	if code_edit.gui_input.is_connected(gui_cb):
		code_edit.gui_input.disconnect(gui_cb)

	var exit_cb: Callable = _on_editor_mouse_exited
	if code_edit.mouse_exited.is_connected(exit_cb):
		code_edit.mouse_exited.disconnect(exit_cb)


func _remove_gutter(code_edit: CodeEdit) -> void:
	var gutter_idx: int = _find_gutter_index(code_edit)
	if gutter_idx != -1:
		code_edit.remove_gutter(gutter_idx)


func _find_gutter_index(code_edit: CodeEdit) -> int:
	for idx: int in range(code_edit.get_gutter_count()):
		if code_edit.get_gutter_name(idx) == GUTTER_NAME:
			return idx
	return -1


func _on_draw_gutter(line: int, _gutter: int, area: Rect2, code_edit: CodeEdit) -> void:
	if not is_instance_valid(code_edit):
		return

	var editor_id: int = code_edit.get_instance_id()
	_gutter_x_bounds_by_editor_id[editor_id] = Vector2(area.position.x, area.end.x)

	var diff: GitDiffParser.DiffResult = _diffs_by_editor_id.get(editor_id, null)
	if diff == null:
		return

	var scale: float = _get_editor_scale()

	if diff.all_lines_added:
		_draw_bar(code_edit, area, COLOR_ADDED, scale)
		return

	var line_status: int = diff.line_states.get(line, GitDiffParser.LineStatus.NONE)
	if line_status == GitDiffParser.LineStatus.ADDED:
		_draw_bar(code_edit, area, COLOR_ADDED, scale)
	elif line_status == GitDiffParser.LineStatus.MODIFIED:
		_draw_bar(code_edit, area, COLOR_MODIFIED, scale)

	if line == 0 and diff.deleted_at_top:
		_draw_delete_triangle(code_edit, area, true, scale)

	if diff.deleted_after_lines.has(line):
		_draw_delete_triangle(code_edit, area, false, scale)


func _on_editor_gui_input(event: InputEvent, code_edit: CodeEdit) -> void:
	if not is_instance_valid(code_edit):
		return

	if event is InputEventMouseButton:
		var mb: InputEventMouseButton = event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_WHEEL_UP or mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			editor_scrolled.emit()
		return

	if not (event is InputEventMouseMotion):
		return

	var motion: InputEventMouseMotion = event as InputEventMouseMotion
	var editor_id: int = code_edit.get_instance_id()
	if not _gutter_x_bounds_by_editor_id.has(editor_id):
		return

	var bounds: Vector2 = _gutter_x_bounds_by_editor_id[editor_id]
	var pad: float = HOVER_PADDING_BASE * _get_editor_scale()
	if motion.position.x < bounds.x - pad or motion.position.x > bounds.y + pad:
		hunk_hover_ended.emit()
		return

	var line_col: Vector2i = code_edit.get_line_column_at_pos(Vector2i(motion.position), false, true)
	var line: int = line_col.y
	if line < 0:
		hunk_hover_ended.emit()
		return

	_emit_hunk_for_line(code_edit, line)


func _on_editor_mouse_exited() -> void:
	hunk_hover_ended.emit()


func _emit_hunk_for_line(code_edit: CodeEdit, line: int) -> void:
	var diff: GitDiffParser.DiffResult = _diffs_by_editor_id.get(code_edit.get_instance_id(), null)
	if diff == null:
		hunk_hover_ended.emit()
		return

	var hunk: GitDiffParser.DiffHunk = diff.get_hunk_for_line(line)
	if hunk == null or hunk.old_lines.is_empty():
		hunk_hover_ended.emit()
		return

	hunk_hovered.emit(code_edit, line, hunk)


func _draw_bar(code_edit: CodeEdit, area: Rect2, color: Color, scale: float) -> void:
	var bar_width: float = minf(BAR_WIDTH_BASE * scale, area.size.x)
	var bar_x: float = area.position.x + (area.size.x - bar_width) * 0.5
	var bar_rect: Rect2 = Rect2(bar_x, area.position.y, bar_width, area.size.y)
	code_edit.draw_rect(bar_rect, color)


func _draw_delete_triangle(code_edit: CodeEdit, area: Rect2, at_top: bool, scale: float) -> void:
	var tri_w: float = minf(TRIANGLE_WIDTH_BASE * scale, area.size.x)
	var tri_h: float = minf(TRIANGLE_HEIGHT_BASE * scale, area.size.y * 0.5)
	var left_x: float = area.position.x + (area.size.x - tri_w) * 0.5
	var right_x: float = left_x + tri_w

	var top_y: float = area.position.y if at_top else area.end.y - tri_h
	var mid_y: float = top_y + tri_h * 0.5
	var bottom_y: float = top_y + tri_h

	var points: PackedVector2Array = PackedVector2Array([
		Vector2(left_x, top_y),
		Vector2(right_x, mid_y),
		Vector2(left_x, bottom_y),
	])
	code_edit.draw_colored_polygon(points, COLOR_DELETED)


func _prune_invalid_editors() -> void:
	var stale_ids: Array[int] = []
	for editor_id: int in _diffs_by_editor_id:
		if not is_instance_valid(instance_from_id(editor_id)):
			stale_ids.append(editor_id)
	for stale_id: int in stale_ids:
		_diffs_by_editor_id.erase(stale_id)
		_gutter_x_bounds_by_editor_id.erase(stale_id)
		_connected_editor_ids.erase(stale_id)


func _get_editor_scale() -> float:
	return maxf(EditorInterface.get_editor_scale(), 0.5)
