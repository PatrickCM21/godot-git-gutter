@tool
extends CodeEdit

const GitDiffParser := preload("res://addons/git_gutter/git_diff_parser.gd")

const MAX_VISIBLE_LINES: int = 16
const HIDE_DELAY_SEC: float = 0.15

const COLOR_INLINE_BG: Color = Color(0.24, 0.11, 0.12, 1.0)
const COLOR_INLINE_BORDER: Color = Color(0.75, 0.30, 0.32, 0.85)
const COLOR_INLINE_TEXT: Color = Color(0.96, 0.88, 0.88, 1.0)

var _hide_timer: Timer = null
var _active_code_edit: CodeEdit = null
var _active_hunk: GitDiffParser.DiffHunk = null


func _init() -> void:
	name = "GitGutterInlinePreview"
	visible = false
	top_level = true
	z_index = 4096
	mouse_filter = Control.MOUSE_FILTER_STOP
	focus_mode = Control.FOCUS_CLICK

	editable = false
	selecting_enabled = true
	context_menu_enabled = true
	shortcut_keys_enabled = true
	highlight_current_line = false
	minimap_draw = false
	caret_draw_when_editable_disabled = false
	wrap_mode = TextEdit.LINE_WRAPPING_NONE


func _ready() -> void:
	_apply_style()
	get_v_scroll_bar().modulate.a = 0.0
	get_h_scroll_bar().modulate.a = 0.0

	_hide_timer = Timer.new()
	_hide_timer.one_shot = true
	_hide_timer.wait_time = HIDE_DELAY_SEC
	_hide_timer.timeout.connect(_on_hide_timer_timeout)
	add_child(_hide_timer)

	mouse_entered.connect(_on_mouse_entered)
	mouse_exited.connect(_on_mouse_exited)


func _unhandled_input(event: InputEvent) -> void:
	if not visible:
		return
	if event is InputEventKey:
		var key_event: InputEventKey = event as InputEventKey
		if key_event.pressed and key_event.keycode == KEY_ESCAPE:
			hide_immediately()


## Overlays the original HEAD line(s) directly in place over the modified block
## (or at the deletion seam for deleted lines) without modifying the real script buffer.
func show_hunk(code_edit: CodeEdit, line: int, hunk: GitDiffParser.DiffHunk) -> void:
	if not is_instance_valid(code_edit) or hunk == null or hunk.old_lines.is_empty():
		return

	if is_instance_valid(_hide_timer):
		_hide_timer.stop()

	if visible and _active_code_edit == code_edit and _active_hunk == hunk:
		return

	_active_code_edit = code_edit
	_active_hunk = hunk

	_match_editor_appearance(code_edit)
	text = "\n".join(hunk.old_lines)
	deselect()
	scroll_vertical = 0.0
	scroll_horizontal = code_edit.scroll_horizontal

	var target_line: int = hunk.anchor_line
	if code_edit.get_rect_at_line_column(target_line, 0).position.y < 0:
		target_line = line

	if _position_inline(code_edit, target_line, hunk):
		visible = true
	else:
		hide_immediately()


## Starts a short grace timer before hiding so the user can move from the gutter onto the red area.
func request_hide() -> void:
	if not visible:
		return
	if is_instance_valid(_hide_timer) and _hide_timer.is_stopped():
		_hide_timer.start()


## Hides the inline overlay immediately and returns focus to the script editor if we held it.
func hide_immediately() -> void:
	if is_instance_valid(_hide_timer):
		_hide_timer.stop()

	var return_focus_to: CodeEdit = _active_code_edit if has_focus() else null
	visible = false
	deselect()
	_active_code_edit = null
	_active_hunk = null

	if is_instance_valid(return_focus_to):
		return_focus_to.grab_focus()


func _apply_style() -> void:
	var style: StyleBoxFlat = StyleBoxFlat.new()
	style.bg_color = COLOR_INLINE_BG
	style.border_color = COLOR_INLINE_BORDER
	style.border_width_top = 1
	style.border_width_bottom = 1
	style.border_width_left = 0
	style.border_width_right = 0
	# Expand borders outward so text stays aligned to the exact pixel of the real line.
	style.expand_margin_top = 1.0
	style.expand_margin_bottom = 1.0
	style.content_margin_left = 0.0
	style.content_margin_right = 0.0
	style.content_margin_top = 0.0
	style.content_margin_bottom = 0.0

	add_theme_stylebox_override("normal", style)
	add_theme_stylebox_override("read_only", style)
	add_theme_stylebox_override("focus", style)
	add_theme_color_override("font_color", COLOR_INLINE_TEXT)
	add_theme_color_override("font_readonly_color", COLOR_INLINE_TEXT)


func _match_editor_appearance(source: CodeEdit) -> void:
	var editor_font: Font = source.get_theme_font("font")
	if editor_font != null:
		add_theme_font_override("font", editor_font)
	var editor_font_size: int = source.get_theme_font_size("font_size")
	if editor_font_size > 0:
		add_theme_font_size_override("font_size", editor_font_size)
	add_theme_constant_override("line_spacing", source.get_theme_constant("line_spacing"))

	indent_size = source.indent_size
	draw_tabs = source.draw_tabs
	draw_spaces = source.draw_spaces


func _position_inline(code_edit: CodeEdit, target_line: int, hunk: GitDiffParser.DiffHunk) -> bool:
	var line_rect: Rect2i = code_edit.get_rect_at_line_column(target_line, 0)
	var line_height: int = maxi(line_rect.size.y, code_edit.get_line_height())
	if line_height <= 0:
		return false

	var editor_global_rect: Rect2 = code_edit.get_global_rect()
	# Undo horizontal scroll offset so the overlay always starts cleanly at the text viewport edge.
	var text_left_local: float = float(line_rect.position.x + code_edit.scroll_horizontal)
	var global_x: float = editor_global_rect.position.x + text_left_local

	var v_scroll: VScrollBar = code_edit.get_v_scroll_bar()
	var scrollbar_width: float = v_scroll.size.x if (v_scroll != null and v_scroll.visible) else 0.0
	var overlay_width: float = maxf(editor_global_rect.end.x - scrollbar_width - global_x, 40.0)

	var visible_lines: int = mini(hunk.old_lines.size(), MAX_VISIBLE_LINES)
	var overlay_height: float = float(visible_lines * line_height)

	var global_y: float = editor_global_rect.position.y + float(line_rect.position.y)
	if hunk.new_count == 0 and not hunk.is_deletion_at_top:
		# Pure deletion below target_line: sit right at the seam where lines were removed.
		global_y += float(line_height)

	var max_y: float = editor_global_rect.end.y - overlay_height
	if max_y > editor_global_rect.position.y:
		global_y = clampf(global_y, editor_global_rect.position.y, max_y)

	global_position = Vector2(global_x, global_y)
	size = Vector2(overlay_width, overlay_height)
	return true


func _on_mouse_entered() -> void:
	if is_instance_valid(_hide_timer):
		_hide_timer.stop()


func _on_mouse_exited() -> void:
	request_hide()


func _on_hide_timer_timeout() -> void:
	if not visible:
		return
	if _is_pointer_over_overlay() or _is_context_menu_open():
		_hide_timer.start()
		return
	hide_immediately()


func _is_pointer_over_overlay() -> bool:
	return get_global_rect().has_point(get_global_mouse_position())


func _is_context_menu_open() -> bool:
	var menu: PopupMenu = get_menu()
	return menu != null and menu.visible
