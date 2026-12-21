local ScreenshotShortcuts = {}

local function shottr(path)
    return function()
        hs.urlevent.openURL("shottr://" .. path)
    end
end

-- Win+Shift+<key>, as on Windows (Win+Shift+S Snipping Tool, Win+Shift+T
-- PowerToys Text Extractor). macOS Control is the physical Win key after the
-- modifier remap (home/features/darwin/keybindings/default.nix): option on Mac
-- keyboards. Physical Ctrl+Shift+<key> stays with the apps (VS Code's
-- Ctrl+Shift+X Extensions, terminal copy mode). Scrolling and repeat capture
-- live in Shottr's menu.
local bindings = {
    { { "ctrl", "shift" }, "s", "grab/area", "Shottr area capture" },
    { { "ctrl", "shift" }, "t", "ocr", "Shottr OCR" },
    { { "ctrl", "shift" }, "w", "grab/window", "Shottr window capture" },
    { { "ctrl", "shift" }, "f", "grab/fullscreen", "Shottr fullscreen capture" },
}

function ScreenshotShortcuts.start()
    for _, binding in ipairs(bindings) do
        hs.hotkey.bind(binding[1], binding[2], binding[4], shottr(binding[3]))
    end
end

return ScreenshotShortcuts
