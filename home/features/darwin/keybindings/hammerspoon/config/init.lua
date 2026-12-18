local SwipeGestures = require('SwipeGestures')
local ScreenshotShortcuts = require('ScreenshotShortcuts')
local TabSwitch = require('TabSwitch')

ipc = require("hs.ipc")
ipc.cliInstall()

ScreenshotShortcuts.start()
TabSwitch.start()

-- Window and workspace management belongs to AeroSpace
-- (modules/darwin/aerospace/default.nix).
