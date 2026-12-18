local wezterm = require 'wezterm'
local config = wezterm.config_builder()
local action = wezterm.action

config.font = wezterm.font 'JetBrains Mono'
config.font_size = 13.0
config.color_scheme = 'Kanagawa (Gogh)'
config.pane_focus_follows_mouse = true
config.window_decorations = "RESIZE"
config.hide_tab_bar_if_only_one_tab = true
config.use_dead_keys = true
config.adjust_window_size_when_changing_font_size = false
config.front_end = "WebGpu"
config.webgpu_power_preference = 'HighPerformance'


-- WezTerm follows the global modifier remap like every other macOS app
-- (home/features/darwin/keybindings): physical Ctrl is CMD, so CMD+c/v copy
-- and paste through WezTerm's defaults. Terminal control keys (Ctrl-C
-- interrupt, Ctrl-R history, Ctrl-L clear) are the real CTRL key, i.e.
-- physical Win (Cherry) or Option (Mac keyboards).
--
-- The bindings below mirror DefaultKeyBinding.dict, which Cocoa text fields
-- use but a terminal does not, as readline/fish key sequences.
local function send(key, mods)
    return action.SendKey { key = key, mods = mods }
end

config.keys = {
    -- CMD+Left/Right: the Ctrl+Left/Right a Linux terminal receives, so the
    -- shell behaves the same on both (fish: backward/forward-token).
    { key = 'LeftArrow', mods = 'CMD', action = send('LeftArrow', 'CTRL') },
    { key = 'RightArrow', mods = 'CMD', action = send('RightArrow', 'CTRL') },
    -- OPT+Left/Right: word left/right (macOS default).
    { key = 'LeftArrow', mods = 'OPT', action = send('b', 'ALT') },
    { key = 'RightArrow', mods = 'OPT', action = send('f', 'ALT') },
    -- CMD+CTRL / CMD+OPT + Left/Right: line start/end (built-in / external).
    -- Home/End, not Ctrl-A/Ctrl-E: Ctrl-A is the tmux prefix.
    { key = 'LeftArrow', mods = 'CMD|CTRL', action = send('Home', 'NONE') },
    { key = 'RightArrow', mods = 'CMD|CTRL', action = send('End', 'NONE') },
    { key = 'LeftArrow', mods = 'CMD|OPT', action = send('Home', 'NONE') },
    { key = 'RightArrow', mods = 'CMD|OPT', action = send('End', 'NONE') },
    -- CMD+Backspace / CMD+Delete: delete word backward/forward.
    { key = 'Backspace', mods = 'CMD', action = send('Backspace', 'ALT') },
    { key = 'phys:Delete', mods = 'CMD', action = send('d', 'ALT') },
}

return config
