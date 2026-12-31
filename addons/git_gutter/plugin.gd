@tool
extends EditorPlugin

const GitDiffParser := preload("res://addons/git_gutter/git_diff_parser.gd")
const GutterDrawer := preload("res://addons/git_gutter/gutter_drawer.gd")
const DiffPeekPopup := preload("res://addons/git_gutter/diff_peek_popup.gd")

const REFRESH_DEBOUNCE_SEC: float = 0.08

var _script_editor: ScriptEditor = null
var _filesystem: EditorFileSystem = null
var _refresh_timer: Timer = null
var _diff_parser: GitDiffParser = null
var _gutter_drawer: GutterDrawer = null
var _peek_popup: DiffPeekPopup = null


func _enter_tree() -> void:
	_diff_parser = GitDiffParser.new()
	_gutter_drawer = GutterDrawer.new()
	_gutter_drawer.hunk_hovered.connect(_on_hunk_hovered)
	_gutter_drawer.hunk_hover_ended.connect(_on_hunk_hover_ended)
	_gutter_drawer.editor_scrolled.connect(_on_editor_scrolled)

	_peek_popup = DiffPeekPopup.new()
	var base_control: Control = EditorInterface.get_base_control()
	if base_control != null:
		base_control.add_child(_peek_popup)

	_refresh_timer = Timer.new()
	_refresh_timer.one_shot = true
	_refresh_timer.wait_time = REFRESH_DEBOUNCE_SEC
	_refresh_timer.timeout.connect(_refresh_current_script)
	add_child(_refresh_timer)

	_script_editor = EditorInterface.get_script_editor()
	if _script_editor != null and not _script_editor.editor_script_changed.is_connected(_on_editor_script_changed):
		_script_editor.editor_script_changed.connect(_on_editor_script_changed)

	if not resource_saved.is_connected(_on_resource_saved):
		resource_saved.connect(_on_resource_saved)

	_filesystem = EditorInterface.get_resource_filesystem()
	if _filesystem != null:
		if not _filesystem.filesystem_changed.is_connected(_on_filesystem_changed):
			_filesystem.filesystem_changed.connect(_on_filesystem_changed)
		if not _filesystem.resources_reload.is_connected(_on_resources_reload):
			_filesystem.resources_reload.connect(_on_resources_reload)

	_schedule_refresh()


func _exit_tree() -> void:
	if is_instance_valid(_peek_popup):
		_peek_popup.hide_immediately()
		_peek_popup.queue_free()
	_peek_popup = null

	if is_instance_valid(_refresh_timer):
		_refresh_timer.stop()
		if _refresh_timer.timeout.is_connected(_refresh_current_script):
			_refresh_timer.timeout.disconnect(_refresh_current_script)
		_refresh_timer.queue_free()
	_refresh_timer = null

	if is_instance_valid(_script_editor):
		if _script_editor.editor_script_changed.is_connected(_on_editor_script_changed):
			_script_editor.editor_script_changed.disconnect(_on_editor_script_changed)

	if resource_saved.is_connected(_on_resource_saved):
		resource_saved.disconnect(_on_resource_saved)

	if is_instance_valid(_filesystem):
		if _filesystem.filesystem_changed.is_connected(_on_filesystem_changed):
			_filesystem.filesystem_changed.disconnect(_on_filesystem_changed)
		if _filesystem.resources_reload.is_connected(_on_resources_reload):
			_filesystem.resources_reload.disconnect(_on_resources_reload)

	if _gutter_drawer != null:
		if _gutter_drawer.hunk_hovered.is_connected(_on_hunk_hovered):
			_gutter_drawer.hunk_hovered.disconnect(_on_hunk_hovered)
		if _gutter_drawer.hunk_hover_ended.is_connected(_on_hunk_hover_ended):
			_gutter_drawer.hunk_hover_ended.disconnect(_on_hunk_hover_ended)
		if _gutter_drawer.editor_scrolled.is_connected(_on_editor_scrolled):
			_gutter_drawer.editor_scrolled.disconnect(_on_editor_scrolled)

		_gutter_drawer.clear_all()
		if is_instance_valid(_script_editor):
			for editor_base: ScriptEditorBase in _script_editor.get_open_script_editors():
				if is_instance_valid(editor_base):
					var base_editor: Control = editor_base.get_base_editor()
					if base_editor is CodeEdit:
						_gutter_drawer.clear_code_edit(base_editor as CodeEdit)

	_script_editor = null
	_filesystem = null
	_diff_parser = null
	_gutter_drawer = null


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_IN:
		_schedule_refresh()


func _on_editor_script_changed(_script: Script) -> void:
	if is_instance_valid(_peek_popup):
		_peek_popup.hide_immediately()
	_schedule_refresh()


func _on_resource_saved(resource: Resource) -> void:
	if resource is Script:
		if is_instance_valid(_peek_popup):
			_peek_popup.hide_immediately()
		_schedule_refresh()


func _on_filesystem_changed() -> void:
	_schedule_refresh()


func _on_resources_reload(_resources: PackedStringArray) -> void:
	_schedule_refresh()


func _on_hunk_hovered(code_edit: CodeEdit, line: int, hunk: GitDiffParser.DiffHunk) -> void:
	if is_instance_valid(_peek_popup):
		_peek_popup.show_hunk(code_edit, line, hunk)


func _on_hunk_hover_ended() -> void:
	if is_instance_valid(_peek_popup):
		_peek_popup.request_hide()


func _on_editor_scrolled() -> void:
	if is_instance_valid(_peek_popup):
		_peek_popup.hide_immediately()


func _schedule_refresh() -> void:
	if is_instance_valid(_refresh_timer):
		_refresh_timer.start()


func _refresh_current_script() -> void:
	if not is_instance_valid(_script_editor) or _diff_parser == null or _gutter_drawer == null:
		return

	var current_editor: ScriptEditorBase = _script_editor.get_current_editor()
	if not is_instance_valid(current_editor):
		return

	var base_editor: Control = current_editor.get_base_editor()
	if not (base_editor is CodeEdit):
		return

	var code_edit: CodeEdit = base_editor as CodeEdit
	var current_script: Script = _script_editor.get_current_script()
	if current_script == null:
		_gutter_drawer.clear_code_edit(code_edit)
		return

	var script_path: String = current_script.resource_path
	if script_path.is_empty() or script_path.contains("::"):
		_gutter_drawer.clear_code_edit(code_edit)
		return

	var diff: GitDiffParser.DiffResult = _diff_parser.get_diff_for_file(script_path)
	_gutter_drawer.update_code_edit(code_edit, diff)
