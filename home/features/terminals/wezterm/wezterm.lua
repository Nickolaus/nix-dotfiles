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

-- Key semantics come from home/features/terminals/terminal-keys.nix, rendered
-- into terminal-keys.lua next to this file: the physical Ctrl key is the
-- shell's Ctrl (on macOS it arrives as CMD through the modifier remap), except
-- Ctrl+C (copy when text is selected, else interrupt) and Ctrl+V (paste).
-- Left Option stays Alt, right Option types characters (WezTerm defaults).

-- Physical Ctrl+C: copy and clear the selection when there is one, else ^C.
local copy_or_interrupt = wezterm.action_callback(function(window, pane)
    if window:get_selection_text_for_pane(pane) ~= '' then
        window:perform_action(action.CopyTo 'Clipboard', pane)
        window:perform_action(action.ClearSelection, pane)
    else
        window:perform_action(action.SendKey { key = 'c', mods = 'CTRL' }, pane)
    end
end)

local named_actions = {
    copy_or_interrupt = copy_or_interrupt,
    copy = action.CopyTo 'Clipboard',
    paste = action.PasteFrom 'Clipboard',
    new_tab = action.SpawnTab 'CurrentPaneDomain',
    new_window = action.SpawnWindow,
    close_tab = action.CloseCurrentTab { confirm = true },
    next_tab = action.ActivateTabRelative(1),
    previous_tab = action.ActivateTabRelative(-1),
    find = action.Search 'CurrentSelectionOrEmptyString',
    command_palette = action.ActivateCommandPalette,
    clear_scrollback = action.ClearScrollback 'ScrollbackAndViewport',
    font_increase = action.IncreaseFontSize,
    font_decrease = action.DecreaseFontSize,
    font_reset = action.ResetFontSize,
}

local function resolve(entry)
    if entry.send_key then
        return action.SendKey { key = entry.send_key, mods = entry.send_mods }
    end
    local tab = entry.action:match '^goto_tab:(%d+)$'
    if tab then
        return action.ActivateTab(tonumber(tab) - 1)
    end
    return named_actions[entry.action]
        or error('terminal-keys.lua: unknown action ' .. tostring(entry.action))
end

-- One binding per chord: the key without its `mapped:`/`phys:` prefix, an
-- upper-case letter as Shift plus the letter, modifiers in a fixed order. So
-- the default `CTRL mapped:R` and our `CMD|SHIFT r` compare as the same chord.
local function chord_id(key, mods)
    local name = key:gsub('^mapped:', ''):gsub('^phys:', '')
    local set = {}
    for mod in (mods or 'NONE'):gmatch '[^|]+' do
        set[mod] = true
    end
    if name:match '^%u$' then
        set.SHIFT = true
        name = name:lower()
    end
    set.NONE = nil
    local parts = {}
    for mod in pairs(set) do
        table.insert(parts, mod)
    end
    table.sort(parts)
    return table.concat(parts, '|') .. ' ' .. name
end

local keys, index = {}, {}
local function put(binding, fill_only)
    local id = chord_id(binding.key, binding.mods)
    if index[id] then
        if not fill_only then
            keys[index[id]] = binding
        end
    else
        table.insert(keys, binding)
        index[id] = #keys
    end
end

-- On macOS the physical Ctrl key arrives as CMD, so WezTerm's Linux defaults
-- (CTRL / CTRL|SHIFT: copy mode, quick select, splits, ...) move onto CMD and
-- the macOS CMD defaults go; elsewhere the defaults already sit on Ctrl.
if wezterm.target_triple:find 'darwin' then
    config.disable_default_key_bindings = true
    for _, binding in ipairs(wezterm.gui.default_keys()) do
        local mods = binding.mods or 'NONE'
        if mods:find 'CTRL' and not mods:find 'SUPER' then
            put({ key = binding.key, mods = mods:gsub('CTRL', 'CMD'), action = binding.action })
        end
    end
end

for _, entry in ipairs(dofile(wezterm.config_dir .. '/terminal-keys.lua')) do
    put({ key = entry.key, mods = entry.mods, action = resolve(entry) }, entry.fill)
end
config.keys = keys

return config
