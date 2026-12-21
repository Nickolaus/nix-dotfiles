-- Physical Ctrl+Tab arrives as Cmd+Tab after the modifier remap
-- (home/features/darwin/keybindings/default.nix). macOS's Cmd+Tab app
-- switcher is disabled there (symbolic hotkeys 1 and 2), so this tap turns
-- Cmd(+Shift)+Tab into Ctrl(+Shift)+Tab for in-app tab switching, as on
-- Windows and Linux. Window switching (Alt+Tab) belongs to AltTab.
--
-- Apps listed in `passthrough` bind Cmd+Tab themselves to keep their
-- hold-to-cycle switcher. During secure input (password fields) macOS
-- delivers no events to the tap, so Ctrl+Tab does nothing there.

local TabSwitch = {}

local passthrough = {
    ["com.jetbrains.PhpStorm"] = true,          -- Switcher on meta TAB (phpstorm keymap patch)
    -- VS Code-family editors bind cmd+tab in their keybindings.json
    -- (home/features/editors/vscode-family): keep this list in step with it.
    ["com.todesktop.230313mzl4w4u92"] = true,   -- Grok Build (Cursor)
    ["com.microsoft.VSCode"] = true,            -- Visual Studio Code
    -- Terminals turn the physical Ctrl key (Cmd) back into Ctrl themselves
    -- (home/features/terminals/terminal-keys.nix).
    ["com.github.wez.wezterm"] = true,          -- WezTerm
    ["com.mitchellh.ghostty"] = true,           -- Ghostty
}

local tabKeyCode = hs.keycodes.map.tab
local types = hs.eventtap.event.types

function TabSwitch.start()
    if TabSwitch.tap then
        TabSwitch.tap:stop()
    end

    -- Kept on the module table so the tap is not garbage collected.
    TabSwitch.tap = hs.eventtap.new({ types.keyDown, types.keyUp }, function(event)
        if event:getKeyCode() ~= tabKeyCode then
            return false
        end

        local flags = event:getFlags()
        if not flags.cmd or flags.ctrl or flags.alt then
            return false
        end

        local app = hs.application.frontmostApplication()
        if app and passthrough[app:bundleID()] then
            return false
        end

        local newFlags = { ctrl = true }
        if flags.shift then
            newFlags.shift = true
        end
        event:setFlags(newFlags)
        return false
    end)
    TabSwitch.tap:start()
end

return TabSwitch
