@tool
extends RefCounted

enum LineStatus {
	NONE,
	ADDED,
	MODIFIED,
}


class DiffHunk extends RefCounted:
	## 1-based starting line number in HEAD.
	var old_start: int = 0
	## Exact original lines from HEAD (without the leading "-" diff prefix).
	var old_lines: PackedStringArray = PackedStringArray()
	## 0-based anchor line in the current file (first modified line, or line next to a deletion).
	var anchor_line: int = 0
	## Number of lines in the current file covered by this hunk (0 for pure deletions).
	var new_count: int = 0
	## True when lines were deleted above line 0.
	var is_deletion_at_top: bool = false


class DiffResult extends RefCounted:
	## Maps 0-based line index -> LineStatus (ADDED or MODIFIED).
	var line_states: Dictionary[int, int] = {}
	## Maps 0-based line index -> true when one or more lines were deleted immediately below it.
	var deleted_after_lines: Dictionary[int, bool] = {}
	## True when one or more lines were deleted above line 0 (top of file).
	var deleted_at_top: bool = false
	## True for untracked or newly staged files (before first commit) so all lines show as added.
	var all_lines_added: bool = false
	## Maps 0-based line index -> DiffHunk for modified and deleted hunks (used by peek diff).
	var hunks_by_line: Dictionary[int, DiffHunk] = {}

	func get_hunk_for_line(line: int) -> DiffHunk:
		return hunks_by_line.get(line, null)


var _hunk_regex: RegEx = RegEx.new()


func _init() -> void:
	_hunk_regex.compile(r"^@@ -(\d+)(?:,(\d+))? \+(\d+)(?:,(\d+))? @@")


## Runs Git against HEAD for the given Godot resource path (e.g. "res://main.gd")
## and returns a DiffResult describing added, modified, and deleted line markers.
func get_diff_for_file(resource_path: String) -> DiffResult:
	var result: DiffResult = DiffResult.new()
	if resource_path.is_empty():
		return result

	var abs_path: String = ProjectSettings.globalize_path(resource_path)
	if not FileAccess.file_exists(abs_path):
		return result

	var file_dir: String = abs_path.get_base_dir()
	var file_name: String = abs_path.get_file()

	# First check git status for this single file:
	# - Non-zero exit: not inside a Git repo (or git unavailable).
	# - Empty output: file is either unmodified against HEAD or ignored by .gitignore.
	# - "??": untracked file -> mark all lines as added.
	var status_output: Array = []
	var status_args: PackedStringArray = PackedStringArray([
		"-C", file_dir,
		"status", "--porcelain", "-uall",
		"--", file_name,
	])
	var status_exit: int = OS.execute("git", status_args, status_output, false)
	if status_exit != 0:
		return result

	var status_text: String = _extract_stdout(status_output)
	if status_text.strip_edges().is_empty():
		return result

	var first_status_line: String = status_text.replace("\r\n", "\n").split("\n")[0]
	if first_status_line.begins_with("??"):
		result.all_lines_added = true
		return result

	# File is tracked and has changes (staged or unstaged); diff against HEAD with 0 context lines.
	var diff_output: Array = []
	var diff_args: PackedStringArray = PackedStringArray([
		"-C", file_dir,
		"diff", "--no-color", "--no-ext-diff", "-U0", "HEAD",
		"--", file_name,
	])
	var diff_exit: int = OS.execute("git", diff_args, diff_output, false)
	if diff_exit != 0:
		# Happens in a brand-new repo with no commits yet (HEAD does not exist)
		# when the file is staged ("A ").
		if first_status_line.begins_with("A"):
			result.all_lines_added = true
		return result

	var diff_text: String = _extract_stdout(diff_output)
	return parse_diff_output(diff_text)


## Pure parser for `git diff -U0` unified diff text.
func parse_diff_output(diff_text: String) -> DiffResult:
	var result: DiffResult = DiffResult.new()
	if diff_text.is_empty():
		return result

	var lines: PackedStringArray = diff_text.replace("\r\n", "\n").split("\n")
	var current_hunk: DiffHunk = null

	for line: String in lines:
		if line.begins_with("diff --git "):
			current_hunk = null
			continue

		if line.begins_with("@@"):
			current_hunk = null
			var match_result: RegExMatch = _hunk_regex.search(line)
			if match_result == null:
				continue

			var old_start: int = match_result.get_string(1).to_int()
			var old_count: int = _parse_hunk_count(match_result.get_string(2))
			var new_start: int = match_result.get_string(3).to_int()
			var new_count: int = _parse_hunk_count(match_result.get_string(4))

			if old_count == 0 and new_count > 0:
				# Pure addition (no original lines in HEAD).
				for offset: int in range(new_count):
					var line_idx: int = new_start - 1 + offset
					if line_idx >= 0:
						result.line_states[line_idx] = LineStatus.ADDED
			elif old_count > 0 and new_count == 0:
				# Pure deletion.
				var hunk: DiffHunk = DiffHunk.new()
				hunk.old_start = old_start
				hunk.new_count = 0
				if new_start == 0:
					result.deleted_at_top = true
					hunk.anchor_line = 0
					hunk.is_deletion_at_top = true
				else:
					var anchor_idx: int = new_start - 1
					result.deleted_after_lines[anchor_idx] = true
					hunk.anchor_line = anchor_idx
				result.hunks_by_line[hunk.anchor_line] = hunk
				current_hunk = hunk
			elif old_count > 0 and new_count > 0:
				# First mini(old_count, new_count) lines are modified (blue);
				# any extra lines beyond old_count are newly added (green).
				var modified_count: int = mini(old_count, new_count)
				var hunk: DiffHunk = DiffHunk.new()
				hunk.old_start = old_start
				hunk.anchor_line = maxi(new_start - 1, 0)
				hunk.new_count = modified_count
				for offset: int in range(new_count):
					var line_idx: int = new_start - 1 + offset
					if line_idx < 0:
						continue
					if offset < modified_count:
						result.line_states[line_idx] = LineStatus.MODIFIED
						result.hunks_by_line[line_idx] = hunk
					else:
						result.line_states[line_idx] = LineStatus.ADDED
				current_hunk = hunk
		elif current_hunk != null and line.begins_with("-"):
			current_hunk.old_lines.append(line.substr(1))

	return result


func _parse_hunk_count(count_text: String) -> int:
	# In unified diff format, an omitted count (e.g. "+5" instead of "+5,1") means 1 line.
	if count_text.is_empty():
		return 1
	return count_text.to_int()


func _extract_stdout(output: Array) -> String:
	if output.is_empty():
		return ""
	return str(output[0])
