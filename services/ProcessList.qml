pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io
import qs
import qs.services
import qs.modules.common
import qs.modules.common.functions

/**
 * What is running on this computer, and ways to end it. Only polls while the panel is open.
 * Actions are tracked by key: a row's id, or "process/" plus the process id inside a row.
 */
Singleton {
    id: root

    readonly property string script: FileUtils.trimFileProtocol(`${Directories.scriptPath}/processes/process_list.py`)
    readonly property bool active: GlobalStates.processesOpen

    property bool loaded: false
    property bool failed: false
    property real memoryTotal: 1
    property real memoryUsed: 0
    property var rows: []
    property var rowsById: ({})

    property string confirmKey: ""
    property var busy: ({})
    property var forceable: ({})
    property int adminActions: 0
    property string error: ""

    function refresh() {
        // Rows must not move while the user is about to confirm one.
        if (!listProcess.running && root.confirmKey === "") listProcess.running = true;
    }

    function withKey(map, key, value) {
        const next = Object.assign({}, map);
        if (value) next[key] = true;
        else delete next[key];
        return next;
    }

    function endRow(row) {
        let args;
        if (row.kind === "docker") args = ["stop-container", row.id.slice("docker:".length)];
        else if (row.unit !== "") args = ["stop-unit", row.admin ? "system" : "user", row.unit];
        else args = ["kill", ...row.processes.map(p => p.id)];
        root.request(row.id, args, row.admin);
    }

    function endProcess(row, process) {
        root.request(`process/${process.id}`, ["kill", process.id], row.admin);
    }

    function request(key, args, admin) {
        if (root.busy[key]) return;
        if (root.forceable[key]) {
            args = ["kill", "--force", ...args.slice(1)];
        } else if (root.confirmKey !== key) {
            root.confirmKey = key;
            confirmTimer.restart();
            return;
        }
        root.confirmKey = "";
        root.error = "";
        root.busy = root.withKey(root.busy, key, true);
        if (admin) root.adminActions++;
        actionComponent.createObject(root, { key: key, admin: admin, command: ["python3", root.script, ...args] }).running = true;
    }

    function finish(key, admin, output) {
        let result = { ok: false, canForce: false, error: "" };
        try {
            result = JSON.parse(output);
        } catch (e) {
            result.error = Translation.tr("Something went wrong");
        }
        root.busy = root.withKey(root.busy, key, false);
        root.forceable = root.withKey(root.forceable, key, result.canForce);
        if (admin) root.adminActions--;
        if (!result.ok) root.error = result.error || Translation.tr("It is still running. You can force it to close.");
        root.refresh();
    }

    onActiveChanged: {
        root.confirmKey = "";
        root.error = "";
        root.forceable = {};
        if (root.active) root.refresh();
    }
    onConfirmKeyChanged: if (root.confirmKey === "" && root.active) root.refresh()

    Timer {
        interval: 3000
        repeat: true
        running: root.active
        onTriggered: root.refresh()
    }

    Timer {
        id: confirmTimer
        interval: 4000
        onTriggered: root.confirmKey = ""
    }

    Process {
        id: listProcess
        command: ["python3", root.script, "list"]
        stdout: StdioCollector {
            onStreamFinished: {
                let data;
                try {
                    data = JSON.parse(text);
                } catch (e) {
                    root.failed = true;
                    return;
                }
                if (root.confirmKey !== "") return;
                const byId = {};
                for (const row of data.rows) byId[row.id] = row;
                root.rowsById = byId;
                root.rows = data.rows;
                root.memoryTotal = data.total;
                root.memoryUsed = data.used;
                root.failed = false;
                root.loaded = true;
            }
        }
    }

    Component {
        id: actionComponent
        Process {
            id: action
            required property string key
            required property bool admin
            stdout: StdioCollector { id: output }
            onExited: {
                root.finish(action.key, action.admin, output.text);
                action.destroy();
            }
        }
    }
}
