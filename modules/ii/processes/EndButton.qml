import QtQuick
import qs.services
import qs.modules.common
import qs.modules.common.widgets

RippleButton {
    id: root

    required property string actionKey
    property bool locked: false
    property bool stops: false

    readonly property bool busy: ProcessList.busy[root.actionKey] ?? false
    readonly property bool confirming: ProcessList.confirmKey === root.actionKey
    readonly property bool canForce: ProcessList.forceable[root.actionKey] ?? false
    readonly property bool prominent: root.confirming || root.canForce
    readonly property string label: {
        if (root.busy) return Translation.tr("Closing…");
        if (root.canForce) return Translation.tr("Force kill");
        if (root.confirming) return root.stops ? Translation.tr("Stop?") : Translation.tr("Kill?");
        return "";
    }

    implicitHeight: 32
    implicitWidth: root.label === "" ? 32 : labelText.implicitWidth + 24
    buttonRadius: Appearance.rounding.full
    enabled: !root.locked && !root.busy
    pointingHandCursor: root.enabled
    opacity: root.locked ? 0.5 : 1
    colBackground: root.prominent ? Appearance.colors.colErrorContainer : "transparent"
    colBackgroundHover: root.prominent ? Appearance.colors.colErrorContainerHover : Appearance.colors.colErrorContainer
    colRipple: Appearance.colors.colErrorContainerActive

    Behavior on implicitWidth {
        animation: Appearance.animation.elementMoveFast.numberAnimation.createObject(this)
    }

    contentItem: Item {
        MaterialSymbol {
            anchors.centerIn: parent
            visible: root.label === ""
            text: root.locked ? "lock" : "close"
            iconSize: Appearance.font.pixelSize.larger
            color: root.hovered && root.enabled ? Appearance.colors.colOnErrorContainer : Appearance.colors.colSubtext
        }
        StyledText {
            id: labelText
            anchors.centerIn: parent
            visible: root.label !== ""
            text: root.label
            font.pixelSize: Appearance.font.pixelSize.smaller
            font.weight: Font.Medium
            color: root.prominent ? Appearance.colors.colOnErrorContainer : Appearance.colors.colSubtext
        }
    }

    HoverHandler { id: lockHover }
    StyledToolTip {
        extraVisibleCondition: false
        alternativeVisibleCondition: root.locked && lockHover.hovered
        text: Translation.tr("Your desktop needs this to keep running")
    }
}
