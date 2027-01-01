pragma Singleton

import qs.modules.common
import qs.modules.common.functions
import QtQuick
import Quickshell
import Quickshell.Io

Singleton {
    id: root
    property string firstRunFilePath: `${Directories.state}/user/first_run.txt`
    property string firstRunFileContent: "This file is just here to confirm you've been greeted :>"
    property string firstRunNotifSummary: "Welcome!"
    property string firstRunNotifBody: "Hit Super+/ for a list of keybinds"
    property string defaultWallpaperPath: FileUtils.trimFileProtocol(`${Directories.assetsPath}/images/hyprzel_wallpaper.jpg`)
    property string welcomeQmlPath: FileUtils.trimFileProtocol(Quickshell.shellPath("welcome.qml"))

    function load() {
        firstRunFileView.reload()
    }

    function enableNextTime() {
        Quickshell.execDetached(["rm", "-f", root.firstRunFilePath])
    }
    function disableNextTime() {
        Quickshell.execDetached(["bash", "-c", `echo '${root.firstRunFileContent}' > '${root.firstRunFilePath}'`])
    }

    property bool firstRunPending: false

    function handleFirstRun() {
        if (!Config.ready) {
            root.firstRunPending = true
            return
        }
        root.firstRunPending = false
        root.arrangeDefaultWidgets()
        if (Config.options.background.wallpaperPath === "")
            Config.options.background.wallpaperPath = root.defaultWallpaperPath
        firstColorsTimer.start()
        Quickshell.execDetached(["bash", "-c", `qs -p '${root.welcomeQmlPath}'`])
    }

    // The default widget positions are made for this screen size. On any other
    // size they keep their distance to the bottom and to the nearest side.
    readonly property int layoutWidth: 1536
    readonly property int layoutHeight: 864

    function arrangeDefaultWidgets() {
        const screen = Quickshell.screens[0]
        const widgets = Config.options.background.widgets
        // Leave it alone if the positions are not the defaults
        if (!screen || widgets.clock.x !== 1176 || widgets.clock.y !== 252) return

        const right = screen.width - root.layoutWidth
        const down = screen.height - root.layoutHeight
        for (const widget of [widgets.clock, widgets.worldClock]) widget.x += right
        for (const widget of [widgets.clock, widgets.worldClock, widgets.media, widgets.timers, widgets.weather, widgets.visualizer])
            widget.y = Math.max(0, widget.y + down)

        const gap = 12
        const cardWidth = 420
        const leftEnd = widgets.media.x + cardWidth + gap
        const rightStart = widgets.worldClock.x - gap
        if (rightStart - leftEnd >= cardWidth) {
            widgets.weather.x = Math.max(leftEnd, Math.round(Math.min(widgets.weather.x + right / 2, rightStart - cardWidth)))
        } else {
            // No room between the left and right widgets, so stack it on the left
            widgets.weather.x = widgets.media.x
            widgets.weather.y = Math.max(0, widgets.media.y - (widgets.timers.y - widgets.media.y))
        }
    }

    Connections {
        target: Config
        function onReadyChanged() {
            if (Config.ready && root.firstRunPending) root.handleFirstRun()
        }
    }

    // The color script edits the config file too, so let the changes above be saved first
    Timer {
        id: firstColorsTimer
        interval: 1000
        onTriggered: Quickshell.execDetached([Directories.wallpaperSwitchScriptPath, Config.options.background.wallpaperPath])
    }

    FileView {
        id: firstRunFileView
        path: Qt.resolvedUrl(firstRunFilePath)
        onLoadFailed: (error) => {
            if (error == FileViewError.FileNotFound) {
                firstRunFileView.setText(root.firstRunFileContent)
                root.handleFirstRun()
            }
        }
    }
}
