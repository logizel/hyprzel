pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Hyprland
import qs.services

/**
 * Provides access to some Hyprland data not available in Quickshell.Hyprland.
 */
Singleton {
    id: root
    property var windowList: []
    property var addresses: []
    property var windowByAddress: ({})
    property var workspaces: []
    property var workspaceIds: []
    property var workspaceById: ({})
    property var activeWorkspace: null
    property var monitors: []
    property var layers: ({})

    // Convenient stuff

    function toplevelsForWorkspace(workspace) {
        return ToplevelManager.toplevels.values.filter(toplevel => {
            const address = `0x${toplevel.HyprlandToplevel?.address}`;
            var win = HyprlandData.windowByAddress[address];
            return win?.workspace?.id === workspace;
        })
    }

    function hyprlandClientsForWorkspace(workspace) {
        return root.windowList.filter(win => win.workspace.id === workspace);
    }

    function clientForToplevel(toplevel) {
        if (!toplevel || !toplevel.HyprlandToplevel) {
            return null;
        }
        const address = `0x${toplevel?.HyprlandToplevel?.address}`;
        return root.windowByAddress[address];
    }

    // Internals

    property bool _pendingClients: false
    property bool _pendingMonitors: false
    property bool _pendingLayers: false
    property bool _pendingWorkspaces: false

    Timer {
        id: eventDebounceTimer
        interval: 60
        repeat: false
        onTriggered: {
            if (WM.compositor !== "hyprland") return;
            const kinds = [];
            if (root._pendingClients) kinds.push("clients");
            if (root._pendingMonitors) kinds.push("monitors");
            if (root._pendingLayers) kinds.push("layers");
            if (root._pendingWorkspaces) kinds.push("workspaces", "activeworkspace");
            root._pendingClients = false;
            root._pendingMonitors = false;
            root._pendingLayers = false;
            root._pendingWorkspaces = false;
            root.fetch(kinds);
        }
    }

    function queueUpdate(clients = false, workspaces = false, monitors = false, layers = false) {
        if (WM.compositor !== "hyprland") return;
        if (clients) root._pendingClients = true;
        if (workspaces) root._pendingWorkspaces = true;
        if (monitors) root._pendingMonitors = true;
        if (layers) root._pendingLayers = true;
        eventDebounceTimer.restart();
    }

    function updateWindowList() {
        queueUpdate(true, false, false, false);
    }

    function updateLayers() {
        queueUpdate(false, false, false, true);
    }

    function updateMonitors() {
        queueUpdate(false, false, true, false);
    }

    function updateWorkspaces() {
        queueUpdate(false, true, false, false);
    }

    function updateAll() {
        queueUpdate(true, true, true, true);
    }

    function biggestWindowForWorkspace(workspaceId) {
        const windowsInThisWorkspace = HyprlandData.windowList.filter(w => w.workspace.id == workspaceId);
        return windowsInThisWorkspace.reduce((maxWin, win) => {
            const maxArea = (maxWin?.size?.[0] ?? 0) * (maxWin?.size?.[1] ?? 0);
            const winArea = (win?.size?.[0] ?? 0) * (win?.size?.[1] ?? 0);
            return winArea > maxArea ? win : maxWin;
        }, null);
    }

    Component.onCompleted: {
        if (WM.compositor === "hyprland") {
            root.fetch(["clients", "monitors", "layers", "workspaces", "activeworkspace"]);
        }
    }

    Connections {
        target: Hyprland
        enabled: WM.compositor === "hyprland"

        function onRawEvent(event) {
            const name = event.name;
            if (["openlayer", "closelayer", "screencast", "submap", "activelayout"].includes(name)) return;

            if (name.startsWith("workspace") || name.startsWith("createworkspace") || name.startsWith("destroyworkspace") || name.startsWith("moveworkspace") || name === "renameworkspace") {
                root.queueUpdate(false, true, false, false);
            } else if (name.startsWith("activespecial")) {
                root.queueUpdate(false, true, true, false);
            } else if (name.startsWith("openwindow") || name.startsWith("closewindow") || name.startsWith("movewindow")) {
                root.queueUpdate(true, true, false, false);
            } else if (name.startsWith("window") || name.startsWith("activewindow") || name === "fullscreen" || name === "changefloatingmode" || name === "pin" || name === "urgent" || name === "minimize") {
                root.queueUpdate(true, false, false, false);
            } else if (name.startsWith("monitor") || name === "focusedmon") {
                root.queueUpdate(false, true, true, false);
            } else {
                root.queueUpdate(true, true, false, false);
            }
        }
    }

    // Asks Hyprland directly over its request socket. Starting hyprctl for this
    // would cost several processes on every window event.
    property list<string> _wanted: []    // kinds to ask for next
    property list<string> _asked: []     // kinds the open request still has to answer
    property var _lastReply: ({})

    function fetch(kinds) {
        root._wanted = [...new Set([...root._wanted, ...kinds])];
        if (root._wanted.length > 0 && !requestSocket.connected && !retryTimer.running)
            requestSocket.connected = true;
    }

    function handleReply(kind, text) {
        if (root._lastReply[kind] === text) return;
        try {
            const data = JSON.parse(text);
            switch (kind) {
            case "clients": {
                const byAddress = {};
                for (const win of data) byAddress[win.address] = win;
                root.windowList = data;
                root.windowByAddress = byAddress;
                root.addresses = data.map(win => win.address);
                break;
            }
            case "monitors": root.monitors = data; break;
            case "layers": root.layers = data; break;
            case "workspaces": {
                const shown = data.filter(ws => ws.id >= 1 && ws.id <= 100);
                const byId = {};
                for (const ws of shown) byId[ws.id] = ws;
                root.workspaces = shown;
                root.workspaceById = byId;
                root.workspaceIds = shown.map(ws => ws.id);
                break;
            }
            case "activeworkspace": root.activeWorkspace = data; break;
            }
            root._lastReply[kind] = text;
        } catch (e) {
            console.error(`[HyprlandData] Failed to parse ${kind}:`, e);
        }
    }

    Socket {
        id: requestSocket
        path: WM.compositor === "hyprland" ? Hyprland.requestSocketPath : ""

        parser: SplitParser {
            splitMarker: "\n\n\n"
            onRead: data => {
                if (root._asked.length === 0) return;
                const kind = root._asked[0];
                root._asked = root._asked.slice(1);
                if (root._asked.length === 0) requestSocket.connected = false;
                root.handleReply(kind, data);
            }
        }

        onConnectionStateChanged: {
            if (requestSocket.connected) {
                root._asked = root._wanted;
                root._wanted = [];
                // The last reply of a batch has no end marker, so ask for one more that is not needed
                requestSocket.write(`[[BATCH]]${root._asked.map(kind => "j/" + kind).join(";")};splash`);
                requestSocket.flush();
                return;
            }
            if (root._asked.length > 0) {
                root._wanted = [...new Set([...root._asked, ...root._wanted])];
                root._asked = [];
                retryTimer.restart();
            } else if (root._wanted.length > 0) {
                Qt.callLater(() => root.fetch([]));
            }
        }
        onError: retryTimer.restart()
    }

    Timer {
        id: retryTimer
        interval: 250
        onTriggered: {
            requestSocket.connected = false;
            root.fetch([]);
        }
    }
}
