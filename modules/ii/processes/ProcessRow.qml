pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Quickshell
import qs.services
import qs.modules.common
import qs.modules.common.widgets

Rectangle {
    id: root

    required property var row
    property bool expanded: false
    signal toggleExpanded()

    readonly property bool expandable: (root.row?.processes.length ?? 0) > 1
    readonly property var entry: root.row?.kind === "app"
        ? DesktopEntries.heuristicLookup(root.row.program)
            ?? DesktopEntries.heuristicLookup(root.row.program.replace(/-bin$/, "")) : null
    readonly property bool isShell: root.row?.processes.some(p => p.id.startsWith(`${Quickshell.processId}:`)) ?? false
    readonly property string title: root.isShell ? Translation.tr("Hyprzel shell") : root.entry?.name ?? root.row?.name ?? ""

    function memoryText(kib) {
        if (kib >= 1024 * 1024) return `${(kib / 1024 / 1024).toFixed(1)} GB`;
        return kib >= 1024 ? `${Math.round(kib / 1024)} MB` : "< 1 MB";
    }

    function ageText(seconds) {
        if (seconds < 60) return Translation.tr("just started");
        const d = Math.floor(seconds / 86400), h = Math.floor(seconds / 3600) % 24, m = Math.floor(seconds / 60) % 60;
        return d > 0 ? `${d}d ${h}h` : h > 0 ? `${h}h ${m}m` : `${m}m`;
    }

    implicitHeight: column.implicitHeight
    radius: Appearance.rounding.normal
    color: root.expanded ? Appearance.colors.colLayer2
        : hover.hovered ? Appearance.colors.colLayer1Hover : "transparent"
    clip: true

    Behavior on implicitHeight {
        animation: Appearance.animation.elementMoveFast.numberAnimation.createObject(this)
    }
    Behavior on color {
        animation: Appearance.animation.elementMoveFast.colorAnimation.createObject(this)
    }

    HoverHandler { id: hover }

    ColumnLayout {
        id: column
        anchors { left: parent.left; right: parent.right; top: parent.top }
        spacing: 0

        MouseArea {
            Layout.fillWidth: true
            implicitHeight: 54
            enabled: root.expandable
            cursorShape: root.expandable ? Qt.PointingHandCursor : Qt.ArrowCursor
            onClicked: root.toggleExpanded()

            RowLayout {
                anchors { fill: parent; leftMargin: 10; rightMargin: 10 }
                spacing: 12

                Item {
                    implicitWidth: 32
                    implicitHeight: 32

                    AppIcon {
                        anchors.fill: parent
                        visible: !!root.entry
                        source: root.entry?.icon ?? ""
                    }
                    Rectangle {
                        anchors.fill: parent
                        visible: !root.entry
                        radius: Appearance.rounding.full
                        color: Appearance.colors.colSecondaryContainer
                        MaterialSymbol {
                            anchors.centerIn: parent
                            iconSize: Appearance.font.pixelSize.larger
                            color: Appearance.colors.colOnSecondaryContainer
                            text: ({ docker: "deployed_code", service: "settings", system: "shield" })[root.row?.kind] ?? "terminal"
                        }
                    }
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 0
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 2
                        StyledText {
                            Layout.maximumWidth: 300
                            text: root.title
                            elide: Text.ElideRight
                            font.weight: Font.Medium
                            color: Appearance.colors.colOnLayer1
                        }
                        MaterialSymbol {
                            visible: root.expandable
                            text: "keyboard_arrow_down"
                            rotation: root.expanded ? 180 : 0
                            iconSize: Appearance.font.pixelSize.larger
                            color: Appearance.colors.colSubtext
                            Behavior on rotation {
                                animation: Appearance.animation.elementMoveFast.numberAnimation.createObject(this)
                            }
                        }
                        Item { Layout.fillWidth: true }
                    }
                    StyledText {
                        Layout.fillWidth: true
                        elide: Text.ElideRight
                        font.pixelSize: Appearance.font.pixelSize.smaller
                        color: Appearance.colors.colSubtext
                        text: {
                            if (!root.row) return "";
                            const age = root.ageText(root.row.seconds);
                            return root.expandable
                                ? `${age}  ·  ${Translation.tr("%1 processes").arg(root.row.processes.length)}`
                                : `${age}  ·  ${root.row.detail}`;
                        }
                    }
                }

                StyledText {
                    text: root.memoryText(root.row?.mem ?? 0)
                    font.weight: Font.Medium
                    font.features: { "tnum": 1 }
                    color: Appearance.colors.colOnLayer1
                }
                EndButton {
                    actionKey: root.row?.id ?? ""
                    locked: root.row?.locked ?? true
                    stops: root.row?.kind === "docker" || (root.row?.unit ?? "") !== ""
                    onClicked: ProcessList.endRow(root.row)
                }
            }
        }

        Loader {
            Layout.fillWidth: true
            Layout.bottomMargin: active ? 6 : 0
            active: root.expanded && root.expandable
            visible: active
            sourceComponent: Column {
                Repeater {
                    model: ScriptModel {
                        values: root.row?.processes.map(p => p.id) ?? []
                    }
                    RowLayout {
                        id: child
                        required property string modelData
                        readonly property var process: root.row?.processes.find(p => p.id === child.modelData)
                        x: 54
                        width: parent.width - 64
                        height: 34
                        spacing: 12

                        StyledText {
                            Layout.fillWidth: true
                            elide: Text.ElideRight
                            font.pixelSize: Appearance.font.pixelSize.small
                            text: child.process?.name ?? ""
                            color: Appearance.colors.colOnLayer2
                        }
                        StyledText {
                            text: `PID ${child.modelData.split(":")[0]}`
                            font.pixelSize: Appearance.font.pixelSize.smaller
                            font.features: { "tnum": 1 }
                            color: Appearance.colors.colSubtext
                        }
                        StyledText {
                            Layout.preferredWidth: 60
                            horizontalAlignment: Text.AlignRight
                            text: root.memoryText(child.process?.mem ?? 0)
                            font.pixelSize: Appearance.font.pixelSize.small
                            font.features: { "tnum": 1 }
                            color: Appearance.colors.colOnLayer2
                        }
                        EndButton {
                            actionKey: `process/${child.modelData}`
                            locked: root.row?.locked ?? true
                            onClicked: ProcessList.endProcess(root.row, child.process)
                        }
                    }
                }
            }
        }
    }
}
