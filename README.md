# Git Gutter for Godot 4

A lightweight Godot 4 EditorPlugin that adds VS Code–style Git diff indicators and inline hover previews directly inside Godot's built-in Script Editor.

![Git Gutter in Godot Script Editor](screenshots/preview.png)

## Features
- **Diff gutter indicators (against `HEAD`):**
  - **Green bar** for added lines (and untracked files)
  - **Blue bar** for modified lines (splitting newly added lines below a modified line into green)
  - **Red triangle (`▸`)** where lines were deleted
- **In-place hover preview:** Hover over a blue or red gutter indicator to view the original `HEAD` line(s) right in place. Move your cursor onto the red preview area to highlight and copy (`Ctrl+C` or right-click → **Copy**).
- **Automatic updates:** Refreshes when switching script tabs, saving scripts, reloading externally modified files on disk, or returning focus to the Godot window after a `git commit`.
- **Non-destructive & clean teardown:** Never modifies your script buffers, and removes all custom gutters and signals cleanly when disabled.

## Requirements
- **Godot 4.4+** (tested on Godot 4.7)
- **`git`** installed and available on your system `PATH`
- Project initialized as a Git repository

## Installation
1. Download from the **Godot Asset Library** (or clone this repository) and place `addons/git_gutter/` into your project's `addons/` folder.
2. In Godot, open **Project → Project Settings → Plugins**.
3. Enable **Git Gutter**.

## License
MIT License — see [LICENSE](LICENSE) for details.
