# Editor keybindings for VS Code-based editors on macOS, where the physical Ctrl
# key arrives as `cmd` (modifier remap): Windows-style navigation and editing.
let
  inEditor = "editorTextFocus";
  bind = key: command: when: { inherit key command when; };
in
[
  # Double Shift opens the command palette (Search Everywhere equivalent).
  { key = "shift shift"; command = "workbench.action.showCommands"; }

  # Word jump/select on Ctrl+Left/Right.
  (bind "cmd+left" "cursorWordLeft" inEditor)
  (bind "cmd+right" "cursorWordRight" inEditor)
  (bind "cmd+shift+left" "cursorWordLeftSelect" inEditor)
  (bind "cmd+shift+right" "cursorWordRightSelect" inEditor)

  # Paragraph jump/select on Ctrl+Up/Down.
  { key = "cmd+up"; command = "cursorMove"; args = { to = "up"; by = "paragraph"; value = 1; }; when = inEditor; }
  { key = "cmd+down"; command = "cursorMove"; args = { to = "down"; by = "paragraph"; value = 1; }; when = inEditor; }
  { key = "cmd+shift+up"; command = "cursorMove"; args = { to = "up"; by = "paragraph"; value = 1; select = true; }; when = inEditor; }
  { key = "cmd+shift+down"; command = "cursorMove"; args = { to = "down"; by = "paragraph"; value = 1; select = true; }; when = inEditor; }

  # Line start/end on Ctrl+Alt+Left/Right.
  (bind "cmd+alt+left" "-workbench.action.navigateBack" inEditor)
  (bind "cmd+alt+right" "-workbench.action.navigateForward" inEditor)
  (bind "cmd+alt+left" "cursorHome" inEditor)
  (bind "cmd+alt+right" "cursorEnd" inEditor)
  (bind "cmd+alt+shift+left" "cursorHomeSelect" inEditor)
  (bind "cmd+alt+shift+right" "cursorEndSelect" inEditor)

  # Document start/end on Ctrl+Alt+Up/Down.
  (bind "cmd+alt+up" "cursorTop" inEditor)
  (bind "cmd+alt+down" "cursorBottom" inEditor)
  (bind "cmd+alt+shift+up" "cursorTopSelect" inEditor)
  (bind "cmd+alt+shift+down" "cursorBottomSelect" inEditor)

  # Expand/shrink selection on Ctrl+W / Ctrl+Shift+W.
  (bind "cmd+w" "-workbench.action.closeActiveEditor" inEditor)
  (bind "cmd+w" "editor.action.smartSelect.expand" inEditor)
  (bind "cmd+shift+w" "editor.action.smartSelect.shrink" inEditor)

  # Line/block comment on German QWERTZ Ctrl+7 / Ctrl+Shift+7.
  (bind "cmd+7" "editor.action.commentLine" "${inEditor} && !editorReadonly")
  (bind "cmd+shift+7" "editor.action.blockComment" "${inEditor} && !editorReadonly")

  # Recent-editor switcher on Ctrl+Tab: hold Ctrl and press Tab again to cycle,
  # release to open. macOS's Cmd+Tab app switcher is disabled
  # (home/features/darwin/keybindings), and TabSwitch.lua leaves Cmd+Tab alone
  # in these editors.
  (bind "cmd+tab" "workbench.action.quickOpenPreviousRecentlyUsedEditorInGroup" "!activeEditorGroupEmpty && !inEditorsPicker")
  (bind "cmd+shift+tab" "workbench.action.quickOpenLeastRecentlyUsedEditorInGroup" "!activeEditorGroupEmpty && !inEditorsPicker")
  (bind "cmd+tab" "workbench.action.quickOpenNavigateNextInEditorPicker" "inEditorsPicker && inQuickOpen")
  (bind "cmd+shift+tab" "workbench.action.quickOpenNavigatePreviousInEditorPicker" "inEditorsPicker && inQuickOpen")

  # Completion on Ctrl+Space.
  (bind "cmd+space" "editor.action.triggerSuggest" "textInputFocus && !editorReadonly")

  # Delete word on Ctrl+Backspace/Delete.
  (bind "cmd+backspace" "deleteWordLeft" inEditor)
  (bind "cmd+delete" "deleteWordRight" inEditor)
]
