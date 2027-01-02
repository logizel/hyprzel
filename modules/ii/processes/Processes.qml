pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Wayland
import qs
import qs.services
import qs.modules.common
import qs.modules.common.functions
import qs.modules.common.widgets

Scope {
    id: root

    readonly property string focusedScreenName: WM.compositor === "niri"
        ? (NiriBackend.focusedMonitor?.name ?? "")
        : (Hyprland.focusedMonitor?.name ?? "")

    function gb(kib) {
        return (kib / 1024 / 1024).toFixed(1);
    }

    Connections {
        target: GlobalStates
        function onScreenLockedChanged() {
            if (GlobalStates.screenLocked) GlobalStates.processesOpen = false;
        }
    }

    LazyLoader {
        active: GlobalStates.processesOpen

        PanelWindow {
            id: panel

            property string search: ""
            property string kind: "all"
            property bool ascending: false
            property var expanded: ({})

            readonly property var visibleIds: {
                const query = panel.search.trim().toLowerCase();
                const direction = panel.ascending ? 1 : -1;
                return ProcessList.rows.filter(row => {
                    if (panel.kind !== "all" && row.kind !== panel.kind) return false;
                    return query === "" || `${row.name} ${row.program} ${row.detail}`.toLowerCase().includes(query);
                }).sort((a, b) => direction * (a.mem - b.mem) || a.name.localeCompare(b.name) || a.id.localeCompare(b.id))
                    .map(row => row.id);
            }

            function close() {
                GlobalStates.processesOpen = false;
            }

            screen: Quickshell.screens.find(s => s.name === root.focusedScreenName) ?? Quickshell.screens[0]
            anchors { top: true; bottom: true; left: true; right: true }
            color: ColorUtils.transparentize(Appearance.colors.colScrim, 0.6)
            exclusionMode: ExclusionMode.Ignore
            WlrLayershell.namespace: "quickshell:processes"
            WlrLayershell.layer: WlrLayer.Overlay
            // The password prompt needs the keyboard while an admin action waits.
            WlrLayershell.keyboardFocus: ProcessList.adminActions > 0 ? WlrKeyboardFocus.None : WlrKeyboardFocus.Exclusive

            // On the window, so it also works after a click moved the focus off the search
            Shortcut {
                sequence: "Escape"
                onActivated: {
                    if (ProcessList.confirmKey !== "") ProcessList.confirmKey = "";
                    else if (searchField.text !== "") searchField.text = "";
                    else panel.close();
                }
            }

            MouseArea {
                anchors.fill: parent
                onClicked: panel.close()
            }

            StyledRectangularShadow { target: card }

            Rectangle {
                id: card
                anchors.centerIn: parent
                width: Math.min(640, panel.width - 40)
                height: Math.min(720, panel.height - 80)
                radius: Appearance.rounding.large
                color: Appearance.colors.colUiPopupBackground
                border.width: 1
                border.color: Appearance.colors.colLayer0Border

                WindowGlass {
                    anchors.fill: parent
                    cardRadius: card.radius
                    tint: card.color
                }

                MouseArea { anchors.fill: parent }

                ColumnLayout {
                    anchors { fill: parent; margins: 16 }
                    spacing: 12

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 12

                        StyledText {
                            Layout.fillWidth: true
                            Layout.leftMargin: 4
                            text: Translation.tr("Running now")
                            font {
                                family: Appearance.font.family.title
                                pixelSize: Appearance.font.pixelSize.huge
                                variableAxes: Appearance.font.variableAxes.title
                            }
                            color: Appearance.colors.colOnLayer1
                        }
                        StyledText {
                            visible: ProcessList.loaded
                            text: Translation.tr("%1 of %2 GB used").arg(root.gb(ProcessList.memoryUsed)).arg(root.gb(ProcessList.memoryTotal))
                            font.features: { "tnum": 1 }
                            color: Appearance.colors.colSubtext
                        }
                        RippleButton {
                            implicitWidth: 32
                            implicitHeight: 32
                            buttonRadius: Appearance.rounding.full
                            onClicked: panel.close()
                            contentItem: MaterialSymbol {
                                horizontalAlignment: Text.AlignHCenter
                                text: "close"
                                iconSize: Appearance.font.pixelSize.larger
                                color: Appearance.colors.colOnLayer1
                            }
                        }
                    }

                    ToolbarTextField {
                        id: searchField
                        Layout.fillWidth: true
                        Layout.fillHeight: false
                        implicitHeight: 42
                        leftPadding: 16
                        colBackground: Appearance.colors.colLayer2
                        placeholderText: Translation.tr("Search")
                        focus: true
                        onTextChanged: panel.search = text
                        Component.onCompleted: forceActiveFocus()
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 2

                        Repeater {
                            id: filters
                            model: [
                                { value: "all", name: Translation.tr("All") },
                                { value: "app", name: Translation.tr("Apps") },
                                { value: "service", name: Translation.tr("Services") },
                                { value: "docker", name: Translation.tr("Docker") },
                                { value: "system", name: Translation.tr("System") }
                            ]
                            SelectionGroupButton {
                                required property var modelData
                                required property int index
                                Layout.fillWidth: false
                                Layout.fillHeight: false
                                leftmost: index === 0
                                rightmost: index === filters.count - 1
                                buttonText: modelData.name
                                toggled: panel.kind === modelData.value
                                onClicked: panel.kind = modelData.value
                            }
                        }
                        Item { Layout.fillWidth: true }
                        RippleButton {
                            implicitHeight: 34
                            implicitWidth: sortRow.implicitWidth + 24
                            buttonRadius: Appearance.rounding.full
                            onClicked: panel.ascending = !panel.ascending
                            contentItem: Item {
                                RowLayout {
                                    id: sortRow
                                    anchors.centerIn: parent
                                    spacing: 4
                                    MaterialSymbol {
                                        text: panel.ascending ? "arrow_upward" : "arrow_downward"
                                        iconSize: Appearance.font.pixelSize.normal
                                        color: Appearance.colors.colOnLayer1
                                    }
                                    StyledText {
                                        text: panel.ascending ? Translation.tr("Least RAM first") : Translation.tr("Most RAM first")
                                        font.pixelSize: Appearance.font.pixelSize.small
                                        color: Appearance.colors.colOnLayer1
                                    }
                                }
                            }
                        }
                    }

                    Item {
                        Layout.fillWidth: true
                        Layout.fillHeight: true

                        // Not StyledListView: its transitions leave removed rows on screen, under live kill buttons.
                        ListView {
                            id: list
                            anchors.fill: parent
                            clip: true
                            spacing: 2
                            boundsBehavior: Flickable.StopAtBounds
                            ScrollBar.vertical: StyledScrollBar {}
                            TouchpadScrollArea { flickable: list }
                            model: ScriptModel { values: panel.visibleIds }
                            delegate: ProcessRow {
                                required property string modelData
                                width: ListView.view.width
                                row: ProcessList.rowsById[modelData] ?? null
                                expanded: panel.expanded[modelData] ?? false
                                onToggleExpanded: panel.expanded = Object.assign({}, panel.expanded, { [modelData]: !expanded })
                            }
                        }

                        PagePlaceholder {
                            shown: panel.visibleIds.length === 0 && (ProcessList.loaded || ProcessList.failed)
                            icon: ProcessList.failed ? "error" : "search_off"
                            title: ProcessList.failed ? Translation.tr("Couldn't read the process list")
                                : panel.search !== "" ? Translation.tr("No matches") : Translation.tr("Nothing running here")
                        }
                    }

                    StyledText {
                        Layout.fillWidth: true
                        visible: ProcessList.error !== ""
                        text: ProcessList.error
                        wrapMode: Text.Wrap
                        font.pixelSize: Appearance.font.pixelSize.small
                        color: Appearance.colors.colError
                    }
                }
            }
        }
    }

    IpcHandler {
        target: "processes"

        function toggle(): void {
            GlobalStates.processesOpen = !GlobalStates.processesOpen;
        }

        function open(): void {
            GlobalStates.processesOpen = true;
        }

        function close(): void {
            GlobalStates.processesOpen = false;
        }
    }

    CompositorGlobalShortcut {
        name: "processesToggle"
        description: "Toggles the list of running processes on press"
        onPressed: GlobalStates.processesOpen = !GlobalStates.processesOpen
    }
}
