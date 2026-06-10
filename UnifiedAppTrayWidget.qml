import QtQuick
import QtQuick.Effects
import Quickshell
import Quickshell.Hyprland
import Quickshell.Wayland
import Quickshell.Io
import Quickshell.Services.SystemTray
import Quickshell.Widgets
import qs.Common
import qs.Modules.Plugins
import qs.Services
import qs.Widgets

PluginComponent {
    id: root

    layerNamespacePlugin: "unified-app-tray"

    property int _desktopEntriesUpdateTrigger: 0
    property int _toplevelsUpdateTrigger: 0
    property int _appIdSubstitutionsTrigger: 0
    property var trayPidMap: ({})
    property var trayNameMap: ({})
    property var hoveredItem: null
    property bool isAutoHideBar: false
    readonly property bool isAtBottom: root.axis?.edge === "bottom"
    readonly property real minTooltipY: {
        if (!parentScreen || !root.isVertical) {
            return 0;
        }

        if (root.isAutoHideBar) {
            return 0;
        }

        if (parentScreen.y > 0) {
            const estimatedTopBarHeight = barThickness + barSpacing;
            return estimatedTopBarHeight;
        }

        return 0;
    }
    property bool menuOpen: false
    property var currentTrayMenu: null

    readonly property real itemSize: Theme.barIconSize(root.barThickness, undefined, root.barConfig?.maximizeWidgetIcons, root.barConfig?.iconScale) + 6
    readonly property var hiddenTrayIds: {
        const envValue = Quickshell.env("DMS_HIDE_TRAYIDS") || "";
        return envValue ? envValue.split(",").map(id => id.trim().toLowerCase()) : [];
    }
    readonly property var allTrayItems: {
        SessionData.hiddenTrayIds;
        const items = SystemTray.items.values || [];
        if (!hiddenTrayIds.length) {
            return items.filter(item => !SessionData.isHiddenTrayId(root.getTrayItemKey(item)));
        }
        return items.filter(item => {
            const itemId = item?.id || "";
            if (hiddenTrayIds.includes(itemId.toLowerCase()))
                return false;
            return !SessionData.isHiddenTrayId(root.getTrayItemKey(item));
        });
    }
    readonly property var sortedToplevels: {
        _toplevelsUpdateTrigger;
        return CompositorService.sortedToplevels || [];
    }
    readonly property var windowGroups: buildWindowGroups(sortedToplevels)
    readonly property var unifiedItems: buildUnifiedItems()

    readonly property string trayIconTintMode: {
        const configuredMode = SettingsData.systemTrayIconTintMode || "none";
        switch (configuredMode) {
        case "monochrome":
        case "primary":
        case "secondary":
            return configuredMode;
        default:
            return "none";
        }
    }
    readonly property bool trayIconTintEnabled: trayIconTintMode !== "none"
    readonly property real trayIconTintSaturationAmount: {
        const raw = SettingsData.systemTrayIconTintSaturation;
        const value = (raw === undefined || raw === null) ? 50 : raw;
        return Math.max(0, Math.min(100, value)) / 100;
    }
    readonly property real trayIconTintStrengthAmount: {
        const raw = SettingsData.systemTrayIconTintStrength;
        const value = (raw === undefined || raw === null) ? 135 : raw;
        return Math.max(0, Math.min(200, value)) / 100;
    }
    readonly property real trayIconSaturation: {
        switch (trayIconTintMode) {
        case "monochrome":
            return -1;
        case "primary":
        case "secondary":
            return -root.trayIconTintSaturationAmount;
        default:
            return 0;
        }
    }
    readonly property real trayIconColorization: {
        switch (trayIconTintMode) {
        case "primary":
        case "secondary":
            return root.trayIconTintStrengthAmount;
        default:
            return 0;
        }
    }
    readonly property color trayIconTintColor: {
        switch (trayIconTintMode) {
        case "primary":
            return Theme.primary;
        case "secondary":
            return Theme.secondary;
        default:
            return Theme.surfaceText;
        }
    }

    Connections {
        target: CompositorService

        function onToplevelsChanged() {
            root._toplevelsUpdateTrigger++;
        }
    }

    Connections {
        target: DesktopEntries

        function onApplicationsChanged() {
            root._desktopEntriesUpdateTrigger++;
        }
    }

    Connections {
        target: SettingsData

        function onAppIdSubstitutionsChanged() {
            root._appIdSubstitutionsTrigger++;
        }
    }

    onAllTrayItemsChanged: root.rescanTrayPids()

    Timer {
        running: CompositorService.isNiri
        interval: 30000
        repeat: true
        triggeredOnStart: true
        onTriggered: root.rescanTrayPids()
    }

    Process {
        id: trayPidScanner
        running: false
        command: ["python3", "-c", root.trayPidScanScript]

        stdout: StdioCollector {
            onStreamFinished: root.parseTrayScan(text)
        }
    }

    horizontalBarPill: Component {
        Item {
            implicitWidth: row.implicitWidth
            implicitHeight: root.itemSize

            Row {
                id: row
                anchors.centerIn: parent
                spacing: Theme.spacingXS

                Repeater {
                    model: ScriptModel {
                        values: root.unifiedItems
                        objectProp: "key"
                    }
                    delegate: unifiedDelegate
                }
            }
        }
    }

    verticalBarPill: Component {
        Item {
            implicitWidth: root.itemSize
            implicitHeight: column.implicitHeight

            Column {
                id: column
                anchors.centerIn: parent
                spacing: Theme.spacingXS

                Repeater {
                    model: ScriptModel {
                        values: root.unifiedItems
                        objectProp: "key"
                    }
                    delegate: unifiedDelegate
                }
            }
        }
    }

    Component {
        id: unifiedDelegate

        Item {
            id: delegateRoot

            property var entry: modelData

            width: root.itemSize
            height: root.itemSize

            Rectangle {
                id: visualContent
                anchors.fill: parent
                radius: Theme.cornerRadius
                color: {
                    if (entry.isFocused)
                        return mouseArea.containsMouse ? Theme.primarySelected : Theme.withAlpha(Theme.primary, 0.45);
                    return mouseArea.containsMouse ? BlurService.hoverColor(Theme.widgetBaseHoverColor) : "transparent";
                }

                IconImage {
                    id: iconImg
                    anchors.centerIn: parent
                    width: Theme.barIconSize(root.barThickness, undefined, root.barConfig?.maximizeWidgetIcons, root.barConfig?.iconScale)
                    height: Theme.barIconSize(root.barThickness, undefined, root.barConfig?.maximizeWidgetIcons, root.barConfig?.iconScale)
                    source: entry.iconSource || ""
                    asynchronous: true
                    smooth: true
                    mipmap: true
                    visible: status === Image.Ready
                    layer.enabled: entry.kind !== "window" && root.trayIconTintEnabled
                    layer.effect: MultiEffect {
                        saturation: root.trayIconSaturation
                        colorization: root.trayIconColorization
                        colorizationColor: root.trayIconTintColor
                    }
                }

                DankIcon {
                    anchors.centerIn: parent
                    name: "keyboard"
                    size: Theme.barIconSize(root.barThickness, undefined, root.barConfig?.maximizeWidgetIcons, root.barConfig?.iconScale)
                    color: Theme.widgetTextColor
                    visible: !iconImg.visible && entry.kind === "input"
                }

                DankIcon {
                    anchors.centerIn: parent
                    name: "sports_esports"
                    size: Theme.barIconSize(root.barThickness, undefined, root.barConfig?.maximizeWidgetIcons, root.barConfig?.iconScale)
                    color: Theme.widgetTextColor
                    visible: !iconImg.visible && entry.kind !== "input" && Paths.isSteamApp(entry.appId || "")
                }

                Text {
                    anchors.centerIn: parent
                    visible: !iconImg.visible && entry.kind !== "input" && !Paths.isSteamApp(entry.appId || "")
                    text: entry.fallbackText || "?"
                    font.pixelSize: 10
                    color: Theme.widgetTextColor
                }

                Rectangle {
                    anchors.right: parent.right
                    anchors.bottom: parent.bottom
                    anchors.rightMargin: -2
                    anchors.bottomMargin: -2
                    width: 14
                    height: 14
                    radius: 7
                    color: Theme.primary
                    visible: entry.windowCount > 1
                    z: 10

                    StyledText {
                        anchors.centerIn: parent
                        text: entry.windowCount > 9 ? "9+" : entry.windowCount
                        font.pixelSize: 9
                        color: Theme.surface
                    }
                }

                DankRipple {
                    id: itemRipple
                    cornerRadius: Theme.cornerRadius
                }
            }

            MouseArea {
                id: mouseArea
                anchors.fill: parent
                hoverEnabled: true
                acceptedButtons: Qt.LeftButton | Qt.RightButton
                cursorShape: Qt.PointingHandCursor

                onPressed: mouse => {
                    itemRipple.trigger(mouse.x, mouse.y);
                }

                onClicked: mouse => {
                    if (mouse.button === Qt.LeftButton) {
                        root.activateUnifiedItem(entry);
                    } else if (mouse.button === Qt.RightButton) {
                        root.openContextMenu(entry, mouseArea, mouse, visualContent);
                    }
                }

                onEntered: {
                    root.hoveredItem = delegateRoot;
                    root.showTooltip(delegateRoot, entry.tooltipText || "");
                }

                onExited: {
                    if (root.hoveredItem === delegateRoot) {
                        root.hoveredItem = null;
                        root.hideTooltip();
                    }
                }
            }
        }
    }

    Loader {
        id: tooltipLoader
        active: false
        sourceComponent: DankTooltip {}
    }

    Loader {
        id: windowContextMenuLoader
        active: false
        sourceComponent: PanelWindow {
            id: contextMenuWindow

            WindowBlur {
                targetWindow: contextMenuWindow
                blurX: contextMenuRect.x
                blurY: contextMenuRect.y
                blurWidth: contextMenuWindow.isVisible ? contextMenuRect.width : 0
                blurHeight: contextMenuWindow.isVisible ? contextMenuRect.height : 0
                blurRadius: Theme.cornerRadius
            }

            property var currentWindow: null
            property bool isVisible: false
            property point anchorPos: Qt.point(0, 0)
            property bool isVertical: false
            property string edge: "top"

            // New properties for bar context
            property int triggerBarPosition: (SettingsData.barConfigs[0]?.position ?? SettingsData.Position.Top)
            property real triggerBarThickness: 0
            property real triggerBarSpacing: 0
            property var triggerBarConfig: null

            readonly property real effectiveBarThickness: {
                if (triggerBarThickness > 0 && triggerBarSpacing > 0) {
                    return triggerBarThickness + triggerBarSpacing;
                }
                return Math.max(26 + (barConfig?.innerPadding ?? 4) * 0.6, Theme.barHeight - 4 - (8 - (barConfig?.innerPadding ?? 4))) + (barConfig?.spacing ?? 4);
            }

            property var barBounds: {
                if (!contextMenuWindow.screen || !triggerBarConfig) {
                    return {
                        "x": 0,
                        "y": 0,
                        "width": 0,
                        "height": 0,
                        "wingSize": 0
                    };
                }
                return SettingsData.getBarBounds(contextMenuWindow.screen, effectiveBarThickness, triggerBarPosition, triggerBarConfig);
            }

            property real barY: barBounds.y

            function showAt(x, y, vertical, barEdge) {
                screen = root.parentScreen;
                anchorPos = Qt.point(x, y);
                isVertical = vertical ?? false;
                edge = barEdge ?? "top";
                isVisible = true;
                visible = true;

                if (screen) {
                    TrayMenuManager.registerMenu(screen.name, contextMenuWindow);
                }
            }

            function close() {
                isVisible = false;
                visible = false;
                windowContextMenuLoader.active = false;

                if (screen) {
                    TrayMenuManager.unregisterMenu(screen.name);
                }
            }

            implicitWidth: 100
            implicitHeight: 40
            visible: false
            color: "transparent"

            WlrLayershell.layer: WlrLayershell.Overlay
            WlrLayershell.exclusiveZone: -1
            WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

            anchors {
                top: true
                left: true
                right: true
                bottom: true
            }

            Component.onDestruction: {
                if (screen) {
                    TrayMenuManager.unregisterMenu(screen.name);
                }
            }

            Connections {
                target: PopoutManager
                function onPopoutOpening() {
                    contextMenuWindow.close();
                }
            }

            MouseArea {
                anchors.fill: parent
                onClicked: contextMenuWindow.close()
            }

            Rectangle {
                id: contextMenuRect
                x: {
                    if (contextMenuWindow.isVertical) {
                        if (contextMenuWindow.edge === "left") {
                            return Math.min(contextMenuWindow.width - width - 10, contextMenuWindow.anchorPos.x);
                        } else {
                            return Math.max(10, contextMenuWindow.anchorPos.x - width);
                        }
                    } else {
                        const left = 10;
                        const right = contextMenuWindow.width - width - 10;
                        const want = contextMenuWindow.anchorPos.x - width / 2;
                        return Math.max(left, Math.min(right, want));
                    }
                }
                y: {
                    if (contextMenuWindow.isVertical) {
                        const top = Math.max(barY, 10);
                        const bottom = contextMenuWindow.height - height - 10;
                        const want = contextMenuWindow.anchorPos.y - height / 2;
                        return Math.max(top, Math.min(bottom, want));
                    } else {
                        return contextMenuWindow.anchorPos.y;
                    }
                }
                width: 100
                height: 32
                color: Theme.withAlpha(Theme.surfaceContainer, Theme.popupTransparency)
                radius: Theme.cornerRadius
                border.width: BlurService.enabled ? BlurService.borderWidth : 1
                border.color: BlurService.enabled ? BlurService.borderColor : Qt.rgba(Theme.outline.r, Theme.outline.g, Theme.outline.b, 0.12)

                Rectangle {
                    anchors.fill: parent
                    radius: parent.radius
                    color: closeMouseArea.containsMouse ? BlurService.hoverColor(Theme.widgetBaseHoverColor) : "transparent"
                }

                StyledText {
                    anchors.centerIn: parent
                    text: I18n.tr("Close")
                    font.pixelSize: Theme.fontSizeSmall
                    color: Theme.widgetTextColor
                }

                MouseArea {
                    id: closeMouseArea
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        if (contextMenuWindow.currentWindow) {
                            contextMenuWindow.currentWindow.close();
                        }
                        contextMenuWindow.close();
                    }
                }
            }
        }
    }

    Component {
        id: trayMenuComponent

        Rectangle {
            id: menuRoot

            property var trayItem: null
            property var anchorItem: null
            property var parentScreen: null
            property bool isAtBottom: false
            property bool isVertical: false
            property var axis: null
            property bool showMenu: false
            property var menuHandle: null

            ListModel {
                id: entryStack
            }
            function topEntry() {
                return entryStack.count ? entryStack.get(entryStack.count - 1).handle : null;
            }

            function showForTrayItem(item, anchor, screen, atBottom, vertical, axisObj) {
                trayItem = item;
                anchorItem = anchor;
                parentScreen = screen;
                isAtBottom = atBottom;
                isVertical = vertical;
                axis = axisObj;
                menuHandle = item?.menu;

                if (parentScreen) {
                    for (var i = 0; i < Quickshell.screens.length; i++) {
                        const s = Quickshell.screens[i];
                        if (s === parentScreen) {
                            menuWindow.screen = s;
                            break;
                        }
                    }
                }

                showMenu = true;
            }

            function close() {
                showMenu = false;
            }

            Connections {
                target: menuWindow
                function onVisibleChanged() {
                    if (menuWindow.visible && parentScreen) {
                        TrayMenuManager.registerMenu(parentScreen.name, menuRoot);
                    } else if (!menuWindow.visible && parentScreen) {
                        TrayMenuManager.unregisterMenu(parentScreen.name);
                    }
                }
            }

            Component.onDestruction: {
                if (parentScreen) {
                    TrayMenuManager.unregisterMenu(parentScreen.name);
                }
            }

            Connections {
                target: PopoutManager
                function onPopoutOpening() {
                    menuRoot.close();
                }
            }

            function closeWithAction() {
                close();
            }

            function showSubMenu(entry) {
                if (!entry || !entry.hasChildren)
                    return;

                entryStack.append({
                    handle: entry
                });

                const h = entry.menu || entry;
                if (h && typeof h.updateLayout === "function")
                    h.updateLayout();

                submenuHydrator.menu = h;
                submenuHydrator.open();
                Qt.callLater(() => submenuHydrator.close());
            }

            function goBack() {
                if (!entryStack.count)
                    return;
                entryStack.remove(entryStack.count - 1);
            }

            width: 0
            height: 0
            color: "transparent"

            PanelWindow {
                id: menuWindow

                WindowBlur {
                    targetWindow: menuWindow
                    blurX: trayMenuContainer.x
                    blurY: trayMenuContainer.y
                    blurWidth: menuRoot.showMenu ? trayMenuContainer.width : 0
                    blurHeight: menuRoot.showMenu ? trayMenuContainer.height : 0
                    blurRadius: Theme.cornerRadius
                }

                WlrLayershell.namespace: "dms:tray-menu-window"
                visible: menuRoot.showMenu && (menuRoot.trayItem?.hasMenu ?? false)
                WlrLayershell.layer: WlrLayershell.Top
                WlrLayershell.exclusiveZone: -1
                WlrLayershell.keyboardFocus: {
                    if (!menuRoot.showMenu)
                        return WlrKeyboardFocus.None;
                    if (CompositorService.useHyprlandFocusGrab)
                        return WlrKeyboardFocus.OnDemand;
                    return WlrKeyboardFocus.Exclusive;
                }
                color: "transparent"

                HyprlandFocusGrab {
                    windows: [menuWindow]
                    active: CompositorService.useHyprlandFocusGrab && menuRoot.showMenu
                }

                anchors {
                    top: true
                    left: true
                    right: true
                    bottom: true
                }

                readonly property real dpr: (typeof CompositorService !== "undefined" && CompositorService.getScreenScale) ? CompositorService.getScreenScale(menuWindow.screen) : (screen?.devicePixelRatio || 1)
                property point anchorPos: Qt.point(screen.width / 2, screen.height / 2)

                property var barBounds: {
                    if (!menuWindow.screen || !root.barConfig) {
                        return {
                            "x": 0,
                            "y": 0,
                            "width": 0,
                            "height": 0,
                            "wingSize": 0
                        };
                    }
                    const barPosition = root.axis?.edge === "left" ? 2 : (root.axis?.edge === "right" ? 3 : (root.axis?.edge === "top" ? 0 : 1));
                    return SettingsData.getBarBounds(menuWindow.screen, root.barThickness + root.barSpacing, barPosition, root.barConfig);
                }

                property real barX: barBounds.x
                property real barY: barBounds.y
                property real barWidth: barBounds.width
                property real barHeight: barBounds.height

                readonly property int barPosition: root.axis?.edge === "left" ? 2 : (root.axis?.edge === "right" ? 3 : (root.axis?.edge === "top" ? 0 : 1))
                readonly property var adjacentBarInfo: menuRoot.parentScreen ? SettingsData.getAdjacentBarInfo(menuRoot.parentScreen, barPosition, root.barConfig) : ({
                        "topBar": 0,
                        "bottomBar": 0,
                        "leftBar": 0,
                        "rightBar": 0
                    })
                readonly property real effectiveBarSize: root.barThickness + root.barSpacing

                readonly property real maskX: {
                    const triggeringBarX = (barPosition === 2) ? effectiveBarSize : 0;
                    const adjacentLeftBar = adjacentBarInfo?.leftBar ?? 0;
                    return Math.max(triggeringBarX, adjacentLeftBar);
                }

                readonly property real maskY: {
                    const triggeringBarY = (barPosition === 0) ? effectiveBarSize : 0;
                    const adjacentTopBar = adjacentBarInfo?.topBar ?? 0;
                    return Math.max(triggeringBarY, adjacentTopBar);
                }

                readonly property real maskWidth: {
                    const triggeringBarRight = (barPosition === 3) ? effectiveBarSize : 0;
                    const adjacentRightBar = adjacentBarInfo?.rightBar ?? 0;
                    const rightExclusion = Math.max(triggeringBarRight, adjacentRightBar);
                    return Math.max(100, width - maskX - rightExclusion);
                }

                readonly property real maskHeight: {
                    const triggeringBarBottom = (barPosition === 1) ? effectiveBarSize : 0;
                    const adjacentBottomBar = adjacentBarInfo?.bottomBar ?? 0;
                    const bottomExclusion = Math.max(triggeringBarBottom, adjacentBottomBar);
                    return Math.max(100, height - maskY - bottomExclusion);
                }

                mask: Region {
                    item: Rectangle {
                        x: menuWindow.maskX
                        y: menuWindow.maskY
                        width: menuWindow.maskWidth
                        height: menuWindow.maskHeight
                    }
                }

                onVisibleChanged: {
                    if (visible) {
                        updatePosition();
                        root.menuOpen = false;
                        PopoutManager.closeAllPopouts();
                        ModalManager.closeAllModalsExcept(null);
                    }
                }

                MouseArea {
                    x: menuWindow.maskX
                    y: menuWindow.maskY
                    width: menuWindow.maskWidth
                    height: menuWindow.maskHeight
                    z: -1
                    enabled: menuRoot.showMenu
                    acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
                    onClicked: mouse => {
                        const clickX = mouse.x + menuWindow.maskX;
                        const clickY = mouse.y + menuWindow.maskY;
                        const outsideContent = clickX < trayMenuContainer.x || clickX > trayMenuContainer.x + trayMenuContainer.width || clickY < trayMenuContainer.y || clickY > trayMenuContainer.y + trayMenuContainer.height;

                        if (!outsideContent)
                            return;
                        menuRoot.close();
                    }
                }

                FocusScope {
                    id: menuFocusScope
                    anchors.fill: parent
                    focus: true

                    Keys.onEscapePressed: {
                        if (entryStack.count > 0) {
                            menuRoot.goBack();
                        } else {
                            menuRoot.close();
                        }
                    }
                }

                function updatePosition() {
                    const targetItem = (typeof menuRoot !== "undefined" && menuRoot.anchorItem) ? menuRoot.anchorItem : root;

                    const isFromOverflowMenu = targetItem.objectName === "overflowMenuContainer";

                    if (isFromOverflowMenu) {
                        if (menuRoot.isVertical) {
                            const edge = menuRoot.axis?.edge;
                            let targetX = edge === "left" ? root.barThickness + root.barSpacing + Theme.popupDistance : screen.width - (root.barThickness + root.barSpacing + Theme.popupDistance);
                            const targetY = targetItem.y + targetItem.height / 2;
                            anchorPos = Qt.point(targetX, targetY);
                        } else {
                            const targetX = targetItem.x + targetItem.width / 2;
                            let targetY = menuRoot.isAtBottom ? screen.height - (root.barThickness + root.barSpacing + (barConfig?.bottomGap ?? 0) + Theme.popupDistance) : root.barThickness + root.barSpacing + (barConfig?.bottomGap ?? 0) + Theme.popupDistance;
                            anchorPos = Qt.point(targetX, targetY);
                        }
                    } else {
                        const globalPos = targetItem.mapToGlobal(0, 0);
                        const screenX = screen.x || 0;
                        const screenY = screen.y || 0;
                        const relativeX = globalPos.x - screenX;
                        const relativeY = globalPos.y - screenY;

                        if (menuRoot.isVertical) {
                            const edge = menuRoot.axis?.edge;
                            let targetX = edge === "left" ? root.barThickness + root.barSpacing + Theme.popupDistance : screen.width - (root.barThickness + root.barSpacing + Theme.popupDistance);
                            const adjustedY = relativeY + targetItem.height / 2 + root.minTooltipY;
                            anchorPos = Qt.point(targetX, adjustedY);
                        } else {
                            let targetY = menuRoot.isAtBottom ? screen.height - (root.barThickness + root.barSpacing + (barConfig?.bottomGap ?? 0) + Theme.popupDistance) : root.barThickness + root.barSpacing + (barConfig?.bottomGap ?? 0) + Theme.popupDistance;
                            anchorPos = Qt.point(relativeX + targetItem.width / 2, targetY);
                        }
                    }
                }

                Item {
                    id: trayMenuContainer

                    readonly property real rawWidth: Math.min(500, Math.max(250, menuColumn.implicitWidth + Theme.spacingS * 2))
                    readonly property real rawHeight: Math.max(40, menuColumn.implicitHeight + Theme.spacingS * 2)

                    readonly property real alignedWidth: Theme.px(rawWidth, menuWindow.dpr)
                    readonly property real alignedHeight: Theme.px(rawHeight, menuWindow.dpr)

                    width: alignedWidth
                    height: alignedHeight

                    x: Theme.snap((() => {
                            if (menuRoot.isVertical) {
                                const edge = menuRoot.axis?.edge;
                                if (edge === "left") {
                                    const targetX = menuWindow.anchorPos.x;
                                    return Math.min(menuWindow.screen.width - alignedWidth - 10, targetX);
                                } else {
                                    const targetX = menuWindow.anchorPos.x - alignedWidth;
                                    return Math.max(10, targetX);
                                }
                            } else {
                                const left = 10;
                                const right = menuWindow.width - alignedWidth - 10;
                                const want = menuWindow.anchorPos.x - alignedWidth / 2;
                                return Math.max(left, Math.min(right, want));
                            }
                        })(), menuWindow.dpr)

                    y: Theme.snap((() => {
                            if (menuRoot.isVertical) {
                                const top = Math.max(menuWindow.barY, 10);
                                const bottom = menuWindow.height - alignedHeight - 10;
                                const want = menuWindow.anchorPos.y - alignedHeight / 2;
                                return Math.max(top, Math.min(bottom, want));
                            } else {
                                if (menuRoot.isAtBottom) {
                                    const targetY = menuWindow.anchorPos.y - alignedHeight;
                                    return Math.max(10, targetY);
                                } else {
                                    const targetY = menuWindow.anchorPos.y;
                                    return Math.min(menuWindow.screen.height - alignedHeight - 10, targetY);
                                }
                            }
                        })(), menuWindow.dpr)

                    property real shadowBlurPx: 10
                    property real shadowSpreadPx: 0
                    property real shadowBaseAlpha: 0.60
                    readonly property real popupSurfaceAlpha: Theme.popupTransparency
                    readonly property real effectiveShadowAlpha: Math.max(0, Math.min(1, shadowBaseAlpha * popupSurfaceAlpha))

                    opacity: menuRoot.showMenu ? 1 : 0
                    scale: menuRoot.showMenu ? 1 : 0.85

                    Behavior on opacity {
                        NumberAnimation {
                            duration: Theme.mediumDuration
                            easing.type: Theme.emphasizedEasing
                        }
                    }

                    Behavior on scale {
                        NumberAnimation {
                            duration: Theme.mediumDuration
                            easing.type: Theme.emphasizedEasing
                        }
                    }

                    Item {
                        id: menuBgShadowLayer
                        anchors.fill: parent
                        layer.enabled: !BlurService.enabled
                        layer.smooth: true
                        layer.textureSize: Qt.size(Math.round(width * menuWindow.dpr), Math.round(height * menuWindow.dpr))
                        layer.textureMirroring: ShaderEffectSource.MirrorVertically

                        readonly property int blurMax: 64

                        layer.effect: MultiEffect {
                            autoPaddingEnabled: true
                            shadowEnabled: true
                            blurEnabled: false
                            maskEnabled: false
                            shadowBlur: Math.max(0, Math.min(1, menuContainer.shadowBlurPx / menuBgShadowLayer.blurMax))
                            shadowScale: 1 + (2 * menuContainer.shadowSpreadPx) / Math.max(1, Math.min(menuBgShadowLayer.width, menuBgShadowLayer.height))
                            shadowColor: {
                                const baseColor = Theme.isLightMode ? Qt.rgba(0, 0, 0, 1) : Theme.surfaceContainerHighest;
                                return Theme.withAlpha(baseColor, menuContainer.effectiveShadowAlpha);
                            }
                        }

                        Rectangle {
                            anchors.fill: parent
                            color: Theme.withAlpha(Theme.surfaceContainer, Theme.popupTransparency)
                            radius: Theme.cornerRadius
                            antialiasing: true
                        }
                    }

                    Rectangle {
                        anchors.fill: parent
                        color: "transparent"
                        radius: Theme.cornerRadius
                        border.color: BlurService.borderColor
                        border.width: BlurService.borderWidth
                        z: 100
                    }

                    QsMenuAnchor {
                        id: submenuHydrator
                        anchor.window: menuWindow
                    }

                    QsMenuOpener {
                        id: rootOpener
                        menu: menuRoot.menuHandle
                    }

                    QsMenuOpener {
                        id: subOpener
                        menu: {
                            const e = menuRoot.topEntry();
                            return e ? (e.menu || e) : null;
                        }
                    }

                    Column {
                        id: menuColumn

                        width: parent.width - Theme.spacingS * 2
                        anchors.horizontalCenter: parent.horizontalCenter
                        anchors.top: parent.top
                        anchors.topMargin: Theme.spacingS
                        spacing: 1

                        Rectangle {
                            visible: entryStack.count === 0
                            width: parent.width
                            height: 28
                            radius: Theme.cornerRadius
                            color: visibilityToggleArea.containsMouse ? BlurService.hoverColor(Theme.widgetBaseHoverColor) : Theme.withAlpha(Theme.surfaceContainer, 0)

                            StyledText {
                                anchors.left: parent.left
                                anchors.leftMargin: Theme.spacingS
                                anchors.verticalCenter: parent.verticalCenter
                                text: menuRoot.trayItem?.id || "Unknown"
                                font.pixelSize: Theme.fontSizeSmall
                                color: Theme.surfaceTextMedium
                                elide: Text.ElideMiddle
                                width: parent.width - Theme.spacingS * 2 - 24
                            }

                            DankIcon {
                                anchors.right: parent.right
                                anchors.rightMargin: Theme.spacingS
                                anchors.verticalCenter: parent.verticalCenter
                                name: SessionData.isHiddenTrayId(root.getTrayItemKey(menuRoot.trayItem)) ? "visibility" : "visibility_off"
                                size: 16
                                color: Theme.widgetTextColor
                            }

                            MouseArea {
                                id: visibilityToggleArea
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    const itemKey = root.getTrayItemKey(menuRoot.trayItem);
                                    if (!itemKey)
                                        return;
                                    if (SessionData.isHiddenTrayId(itemKey)) {
                                        SessionData.showTrayId(itemKey);
                                    } else {
                                        SessionData.hideTrayId(itemKey);
                                    }
                                    menuRoot.closeWithAction();
                                }
                            }
                        }

                        Rectangle {
                            visible: entryStack.count === 0
                            width: parent.width
                            height: 1
                            color: Qt.rgba(Theme.outline.r, Theme.outline.g, Theme.outline.b, 0.2)
                        }

                        Rectangle {
                            visible: entryStack.count > 0
                            width: parent.width
                            height: 28
                            radius: Theme.cornerRadius
                            color: backArea.containsMouse ? BlurService.hoverColor(Theme.widgetBaseHoverColor) : Theme.withAlpha(Theme.surfaceContainer, 0)

                            Row {
                                anchors.left: parent.left
                                anchors.leftMargin: Theme.spacingS
                                anchors.verticalCenter: parent.verticalCenter
                                spacing: Theme.spacingXS

                                DankIcon {
                                    name: "arrow_back"
                                    size: 16
                                    color: Theme.widgetTextColor
                                    anchors.verticalCenter: parent.verticalCenter
                                }

                                StyledText {
                                    text: I18n.tr("Back")
                                    font.pixelSize: Theme.fontSizeSmall
                                    color: Theme.widgetTextColor
                                    anchors.verticalCenter: parent.verticalCenter
                                }
                            }

                            MouseArea {
                                id: backArea
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: menuRoot.goBack()
                            }
                        }

                        Rectangle {
                            visible: entryStack.count > 0
                            width: parent.width
                            height: 1
                            color: Qt.rgba(Theme.outline.r, Theme.outline.g, Theme.outline.b, 0.2)
                        }

                        Repeater {
                            model: entryStack.count ? (subOpener.children ? subOpener.children : (menuRoot.topEntry()?.children || [])) : rootOpener.children

                            Rectangle {
                                property var menuEntry: modelData

                                width: menuColumn.width
                                height: menuEntry?.isSeparator ? 1 : 28
                                radius: menuEntry?.isSeparator ? 0 : Theme.cornerRadius
                                color: {
                                    if (menuEntry?.isSeparator)
                                        return Qt.rgba(Theme.outline.r, Theme.outline.g, Theme.outline.b, 0.2);
                                    return itemArea.containsMouse ? BlurService.hoverColor(Theme.widgetBaseHoverColor) : Theme.withAlpha(Theme.surfaceContainer, 0);
                                }

                                MouseArea {
                                    id: itemArea
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    enabled: !menuEntry?.isSeparator && (menuEntry?.enabled !== false)
                                    cursorShape: Qt.PointingHandCursor

                                    onClicked: {
                                        if (!menuEntry || menuEntry.isSeparator)
                                            return;
                                        if (menuEntry.hasChildren) {
                                            menuRoot.showSubMenu(menuEntry);
                                            return;
                                        }

                                        if (typeof menuEntry.activate === "function") {
                                            menuEntry.activate();
                                        } else if (typeof menuEntry.triggered === "function") {
                                            menuEntry.triggered();
                                        }
                                        Qt.createQmlObject('import QtQuick; Timer { interval: 80; running: true; repeat: false; onTriggered: menuRoot.closeWithAction() }', menuRoot);
                                    }
                                }

                                Row {
                                    anchors.left: parent.left
                                    anchors.leftMargin: Theme.spacingS
                                    anchors.right: parent.right
                                    anchors.rightMargin: Theme.spacingS
                                    anchors.verticalCenter: parent.verticalCenter
                                    spacing: Theme.spacingXS
                                    visible: !menuEntry?.isSeparator

                                    Rectangle {
                                        width: 16
                                        height: 16
                                        anchors.verticalCenter: parent.verticalCenter
                                        visible: menuEntry?.buttonType !== undefined && menuEntry.buttonType !== 0
                                        radius: menuEntry?.buttonType === 2 ? 8 : 2
                                        border.width: 1
                                        border.color: Theme.outline
                                        color: "transparent"

                                        Rectangle {
                                            anchors.centerIn: parent
                                            width: parent.width - 6
                                            height: parent.height - 6
                                            radius: parent.radius - 3
                                            color: Theme.primary
                                            visible: menuEntry?.checkState === 2
                                        }

                                        DankIcon {
                                            anchors.centerIn: parent
                                            name: "check"
                                            size: 10
                                            color: Theme.primaryText
                                            visible: menuEntry?.buttonType === 1 && menuEntry?.checkState === 2
                                        }
                                    }

                                    Item {
                                        width: 16
                                        height: 16
                                        anchors.verticalCenter: parent.verticalCenter
                                        visible: (menuEntry?.icon ?? "") !== ""

                                        Image {
                                            anchors.fill: parent
                                            source: menuEntry?.icon || ""
                                            sourceSize.width: 16
                                            sourceSize.height: 16
                                            fillMode: Image.PreserveAspectFit
                                            smooth: true
                                        }
                                    }

                                    StyledText {
                                        text: menuEntry?.text || ""
                                        font.pixelSize: Theme.fontSizeSmall
                                        color: (menuEntry?.enabled !== false) ? Theme.surfaceText : Theme.surfaceTextMedium
                                        elide: Text.ElideRight
                                        anchors.verticalCenter: parent.verticalCenter
                                        width: Math.max(150, parent.width - 64)
                                        wrapMode: Text.NoWrap
                                    }

                                    Item {
                                        width: 16
                                        height: 16
                                        anchors.verticalCenter: parent.verticalCenter

                                        DankIcon {
                                            anchors.centerIn: parent
                                            name: "chevron_right"
                                            size: 14
                                            color: Theme.widgetTextColor
                                            visible: menuEntry?.hasChildren ?? false
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    function openContextMenu(entry, areaItem, mouse, anchorItem) {
        if (!entry) return;

        if (tooltipLoader.item) {
            tooltipLoader.item.hide();
        }
        tooltipLoader.active = false;

        if (entry.kind === "window") {
            windowContextMenuLoader.active = true;
            if (windowContextMenuLoader.item) {
                windowContextMenuLoader.item.currentWindow = entry.windows.length > 0 ? entry.windows[0] : null;
                windowContextMenuLoader.item.triggerBarConfig = root.barConfig;
                windowContextMenuLoader.item.triggerBarPosition = root.axis?.edge === "left" ? 2 : (root.axis?.edge === "right" ? 3 : (root.axis?.edge === "top" ? 0 : 1));
                windowContextMenuLoader.item.triggerBarThickness = root.barThickness;
                windowContextMenuLoader.item.triggerBarSpacing = root.barSpacing;

                if (root.isVertical) {
                    const globalPos = areaItem.mapToGlobal(areaItem.width / 2, areaItem.height / 2);
                    const screenX = root.parentScreen ? root.parentScreen.x : 0;
                    const screenY = root.parentScreen ? root.parentScreen.y : 0;
                    const relativeY = globalPos.y - screenY;
                    const adjustedY = relativeY + root.minTooltipY;
                    const xPos = root.axis?.edge === "left" ? (root.barThickness + root.barSpacing + Theme.spacingXS) : ((root.parentScreen?.width ?? Screen.width) - root.barThickness - root.barSpacing - Theme.spacingXS);
                    windowContextMenuLoader.item.showAt(xPos, adjustedY, true, root.axis?.edge);
                } else {
                    const globalPos = areaItem.mapToGlobal(areaItem.width / 2, 0);
                    const screenX = root.parentScreen ? root.parentScreen.x : 0;
                    const relativeX = globalPos.x - screenX;
                    const screenHeight = root.parentScreen ? root.parentScreen.height : Screen.height;
                    const isBottom = root.axis?.edge === "bottom";
                    const yPos = isBottom ? (screenHeight - root.barThickness - root.barSpacing - 32 - Theme.spacingXS) : (root.barThickness + root.barSpacing + Theme.spacingXS);
                    windowContextMenuLoader.item.showAt(relativeX, yPos, false, root.axis?.edge);
                }
            }
        } else if (entry.kind === "tray" || entry.kind === "input") {
            const trayItem = entry.trayItem;
            if (!trayItem) return;

            if (!trayItem.hasMenu) {
                const gp = areaItem.mapToGlobal(mouse.x, mouse.y);
                root.callContextMenuFallback(trayItem.id, Math.round(gp.x), Math.round(gp.y));
                return;
            }

            root.menuOpen = false;
            root.showForTrayItem(trayItem, anchorItem, root.parentScreen, root.isAtBottom, root.isVertical, root.axis);
        }
    }

    function showForTrayItem(item, anchor, screen, atBottom, vertical, axisObj) {
        if (!screen)
            return;
        if (root.currentTrayMenu) {
            root.currentTrayMenu.showMenu = false;
            root.currentTrayMenu.destroy();
            root.currentTrayMenu = null;
        }

        PopoutManager.closeAllPopouts();
        ModalManager.closeAllModalsExcept(null);

        root.currentTrayMenu = trayMenuComponent.createObject(null);
        if (!root.currentTrayMenu)
            return;
        root.currentTrayMenu.showForTrayItem(item, anchor, screen, atBottom, vertical ?? false, axisObj);
    }

    function callContextMenuFallback(trayItemId, globalX, globalY) {
        const script = ['ITEMS=$(dbus-send --session --print-reply --dest=org.kde.StatusNotifierWatcher /StatusNotifierWatcher org.freedesktop.DBus.Properties.Get string:org.kde.StatusNotifierWatcher string:RegisteredStatusNotifierItems 2>/dev/null)', 'while IFS= read -r line; do', '  line="${line#*\\\"}"', '  line="${line%\\\"*}"', '  [ -z "$line" ] && continue', '  BUS="${line%%/*}"', '  OBJ="/${line#*/}"', '  ID=$(dbus-send --session --print-reply --dest="$BUS" "$OBJ" org.freedesktop.DBus.Properties.Get string:org.kde.StatusNotifierItem string:Id 2>/dev/null | grep -oP "(?<=\\\")(.*?)(?=\\\")" | tail -1)', '  if [ "$ID" = "$1" ]; then', '    dbus-send --session --type=method_call --dest="$BUS" "$OBJ" org.kde.StatusNotifierItem.ContextMenu int32:"$2" int32:"$3"', '    exit 0', '  fi', 'done <<< "$ITEMS"',].join("\n");
        Quickshell.execDetached(["bash", "-c", script, "_", trayItemId, String(globalX), String(globalY)]);
    }

    function cleanText(value) {
        return (value === undefined || value === null ? "" : value.toString()).replace(/[\u0009\u000a\u000d\u001f]/g, " ");
    }

    function norm(value) {
        return (value || "").toString().toLowerCase().replace(/[^a-z0-9]+/g, "");
    }

    function uniq(values) {
        const seen = new Set();
        const out = [];
        for (let i = 0; i < values.length; i++) {
            const value = values[i];
            if (!value || seen.has(value))
                continue;
            seen.add(value);
            out.push(value);
        }
        return out;
    }

    function getTrayItemKey(item) {
        const id = item?.id || "";
        const tooltipTitle = item?.tooltipTitle || "";
        if (!tooltipTitle || tooltipTitle === id)
            return id;
        return `${id}::${tooltipTitle}`;
    }

    function trayItemKey(item) {
        return cleanText(item?.id) + "\u001f" + cleanText(item?.title) + "\u001f" + cleanText(item?.tooltipTitle);
    }

    function trayTitle(item) {
        return item?.tooltipTitle || item?.title || item?.id || "Tray item";
    }

    function trayFallbackText(item) {
        const title = trayTitle(item);
        return title ? title.charAt(0).toUpperCase() : "?";
    }

    function trayIconSourceFor(trayItem) {
        let icon = trayItem && trayItem.icon;
        if (typeof icon === "string" || icon instanceof String) {
            if (icon === "")
                return "";
            if (icon.includes("?path=")) {
                const split = icon.split("?path=");
                if (split.length !== 2)
                    return icon;
                const name = split[0];
                const path = split[1];
                let fileName = name.substring(name.lastIndexOf("/") + 1);
                if (fileName.startsWith("dropboxstatus"))
                    fileName = `hicolor/16x16/status/${fileName}`;
                return `file://${path}/${fileName}`;
            }
            if (icon.startsWith("/") && !icon.startsWith("file://"))
                return `file://${icon}`;
            return icon;
        }
        return "";
    }

    function effectiveAppId(appId) {
        root._appIdSubstitutionsTrigger;
        return Paths.moddedAppId(appId || "");
    }

    function appIconSourceFor(appId) {
        root._desktopEntriesUpdateTrigger;
        const effective = effectiveAppId(appId);
        if (!effective)
            return "";
        const desktopEntry = DesktopEntries.heuristicLookup(effective);
        return Paths.getAppIcon(effective, desktopEntry);
    }

    function appNameFor(appId) {
        root._desktopEntriesUpdateTrigger;
        const effective = effectiveAppId(appId);
        if (!effective)
            return "Unknown";
        const desktopEntry = DesktopEntries.heuristicLookup(effective);
        return Paths.getAppName(effective, desktopEntry);
    }

    function groupKeyForAppId(appId) {
        return norm(effectiveAppId(appId) || appId);
    }

    function buildWindowGroups(toplevels) {
        const groups = {};
        const order = [];
        for (let i = 0; i < (toplevels || []).length; i++) {
            const toplevel = toplevels[i];
            const appId = toplevel?.appId || "";
            if (!appId)
                continue;
            const key = groupKeyForAppId(appId);
            if (!key)
                continue;
            if (!groups[key]) {
                groups[key] = {
                    "key": key,
                    "appId": appId,
                    "windows": [],
                    "isFocused": false
                };
                order.push(key);
            }
            groups[key].windows.push(toplevel);
            groups[key].isFocused = groups[key].isFocused || !!toplevel.activated;
        }
        return order.map(key => groups[key]);
    }

    function trayNamesFor(trayItem) {
        const names = [
            norm(trayItem?.id),
            norm(trayItem?.title),
            norm(trayItem?.tooltipTitle)
        ];
        const iconBase = norm(((trayItem?.icon || "").toString().split("/").pop() || "").replace(/\.(png|svg|xpm|ico)$/i, ""));
        if (iconBase)
            names.push(iconBase);
        return uniq(names).filter(s => s && s.length >= 2);
    }

    function procHintsForTrayItem(trayItem) {
        const entry = root.trayNameMap[root.trayItemKey(trayItem)];
        if (!entry || !entry.length)
            return [];
        return entry.filter(s => s && s.length >= 2);
    }

    function isInputMethodTray(trayItem) {
        const text = [
            trayItem?.id || "",
            trayItem?.title || "",
            trayItem?.tooltipTitle || ""
        ].join(" ").toLowerCase();
        return text.indexOf("fcitx") !== -1
            || text.indexOf("ibus") !== -1
            || text.indexOf("input method") !== -1
            || text.indexOf("inputmethod") !== -1;
    }

    function scoreNamesAgainstAppId(names, procHints, appIdValue) {
        const appId = norm(appIdValue);
        if (!appId)
            return 0;
        const lastSeg = norm((appIdValue || "").toString().split(".").pop());
        let score = 0;
        for (let i = 0; i < names.length; i++) {
            const candidate = names[i];
            if (appId === candidate)
                score = Math.max(score, 100);
            else if (lastSeg && lastSeg === candidate)
                score = Math.max(score, 95);
            else if (candidate.length >= 4 && appId.length >= 4 && (appId.includes(candidate) || candidate.includes(appId)))
                score = Math.max(score, 70);
        }
        for (let i = 0; i < procHints.length; i++) {
            const candidate = procHints[i];
            if (appId === candidate)
                score = Math.max(score, 90);
            else if (lastSeg && lastSeg === candidate)
                score = Math.max(score, 85);
        }
        return score;
    }

    function findWindowGroupsForTrayItem(trayItem, groups) {
        const names = trayNamesFor(trayItem);
        const procHints = procHintsForTrayItem(trayItem);
        if (!names.length && !procHints.length)
            return [];

        const matches = [];
        for (let i = 0; i < groups.length; i++) {
            const group = groups[i];
            const score = Math.max(
                scoreNamesAgainstAppId(names, procHints, group.appId),
                scoreNamesAgainstAppId(names, procHints, effectiveAppId(group.appId))
            );
            if (score > 0)
                matches.push({
                    "group": group,
                    "score": score
                });
        }

        if (!matches.length)
            return [];
        matches.sort((a, b) => b.score - a.score);
        const topScore = matches[0].score;
        return matches.filter(m => m.score === topScore).map(m => m.group);
    }

    function niriCandidatesByPid(trayItem) {
        const pids = root.trayPidMap[root.trayItemKey(trayItem)];
        if (!pids || !pids.length)
            return [];
        const wins = NiriService.windows || [];
        return wins.filter(w => w.pid !== undefined && w.pid !== null && pids.indexOf(w.pid) !== -1);
    }

    function niriCandidatesByName(trayItem) {
        const names = trayNamesFor(trayItem);
        const procHints = procHintsForTrayItem(trayItem);
        if (!names.length && !procHints.length)
            return [];

        const wins = NiriService.windows || [];
        const matches = [];
        for (let i = 0; i < wins.length; i++) {
            const win = wins[i];
            const score = scoreNamesAgainstAppId(names, procHints, win.app_id);
            if (score > 0)
                matches.push({
                    "window": win,
                    "score": score
                });
        }
        if (!matches.length)
            return [];
        matches.sort((a, b) => b.score - a.score);
        const topScore = matches[0].score;
        return matches.filter(m => m.score === topScore).map(m => m.window);
    }

    function findNiriCandidatesForTrayItem(trayItem) {
        if (!CompositorService.isNiri)
            return [];
        const byPid = niriCandidatesByPid(trayItem);
        if (byPid.length)
            return byPid;
        return niriCandidatesByName(trayItem);
    }

    function buildUnifiedItems() {
        root._desktopEntriesUpdateTrigger;
        root._toplevelsUpdateTrigger;
        root._appIdSubstitutionsTrigger;
        root.trayPidMap;
        root.trayNameMap;
        NiriService.windows;

        const groups = root.windowGroups || [];
        const groupByKey = {};
        for (let i = 0; i < groups.length; i++)
            groupByKey[groups[i].key] = groups[i];

        const matchedWindowGroupKeys = new Set();
        const items = [];

        for (let i = 0; i < root.allTrayItems.length; i++) {
            const trayItem = root.allTrayItems[i];
            const inputMethod = isInputMethodTray(trayItem);
            const niriWindows = inputMethod ? [] : findNiriCandidatesForTrayItem(trayItem);
            const matchedGroups = inputMethod ? [] : findWindowGroupsForTrayItem(trayItem, groups);

            for (let j = 0; j < niriWindows.length; j++) {
                const key = groupKeyForAppId(niriWindows[j].app_id);
                if (groupByKey[key] && matchedGroups.indexOf(groupByKey[key]) === -1)
                    matchedGroups.push(groupByKey[key]);
            }

            let windowCount = 0;
            let focused = false;
            let windows = [];
            let appId = "";
            for (let j = 0; j < matchedGroups.length; j++) {
                const group = matchedGroups[j];
                matchedWindowGroupKeys.add(group.key);
                windows = windows.concat(group.windows);
                windowCount += group.windows.length;
                focused = focused || group.isFocused;
                if (!appId)
                    appId = group.appId;
            }
            if (!windowCount && niriWindows.length) {
                windowCount = niriWindows.length;
                focused = niriWindows.some(w => w.is_focused);
                appId = niriWindows[0]?.app_id || "";
            }

            const title = trayTitle(trayItem);
            items.push({
                "key": "tray:" + root.trayItemKey(trayItem),
                "kind": inputMethod ? "input" : "tray",
                "trayItem": trayItem,
                "windows": windows,
                "niriWindows": niriWindows,
                "appId": appId,
                "iconSource": trayIconSourceFor(trayItem),
                "fallbackText": trayFallbackText(trayItem),
                "tooltipText": inputMethod ? ("Input Method: " + title) : (windowCount > 0 ? (title + " (" + windowCount + " windows)") : title),
                "windowCount": windowCount,
                "isFocused": focused
            });
        }

        for (let i = 0; i < groups.length; i++) {
            const group = groups[i];
            if (matchedWindowGroupKeys.has(group.key))
                continue;
            const name = appNameFor(group.appId);
            const title = group.windows.length === 1 ? (group.windows[0]?.title || "") : "";
            items.push({
                "key": "window:" + group.key,
                "kind": "window",
                "trayItem": null,
                "windows": group.windows,
                "niriWindows": [],
                "appId": group.appId,
                "iconSource": appIconSourceFor(group.appId),
                "fallbackText": name ? name.charAt(0).toUpperCase() : "?",
                "tooltipText": name + (group.windows.length > 1 ? (" (" + group.windows.length + " windows)") : (title ? " - " + title : "")),
                "windowCount": group.windows.length,
                "isFocused": group.isFocused
            });
        }

        return items;
    }

    function activateWindowGroup(windows) {
        if (!windows || !windows.length)
            return false;

        let target = windows[0];
        if (windows.length > 1) {
            const focusedIndex = windows.findIndex(w => w.activated);
            target = windows[(focusedIndex + 1) % windows.length];
        }

        if (target && typeof target.activate === "function") {
            target.activate();
            return true;
        }
        return false;
    }

    function focusNiriWindowGroup(windows) {
        if (!windows || !windows.length)
            return false;

        let target = windows[0];
        if (windows.length > 1) {
            const focusedIndex = windows.findIndex(w => w.is_focused);
            if (focusedIndex >= 0)
                target = windows[(focusedIndex + 1) % windows.length];
        }

        if (!target || target.id === undefined || target.id === null)
            return false;
        NiriService.focusWindow(target.id);
        return true;
    }

    function focusExistingWindowForTrayItem(trayItem) {
        if (!trayItem || isInputMethodTray(trayItem))
            return false;
        if (Quickshell.env("DMS_TRAY_NO_FOCUS") === "1")
            return false;
        if (!CompositorService.isNiri)
            return false;
        return focusNiriWindowGroup(findNiriCandidatesForTrayItem(trayItem));
    }

    function activateTrayItem(trayItem) {
        if (!trayItem)
            return;
        if (focusExistingWindowForTrayItem(trayItem))
            return;
        trayItem.activate();
    }

    function activateUnifiedItem(entry) {
        if (!entry)
            return;
        if (entry.kind === "input") {
            if (entry.trayItem)
                entry.trayItem.activate();
            return;
        }
        if (activateWindowGroup(entry.windows))
            return;
        if (focusNiriWindowGroup(entry.niriWindows))
            return;
        if (entry.trayItem)
            activateTrayItem(entry.trayItem);
    }

    function showTooltip(anchorItem, text) {
        if (!text)
            return;
        tooltipLoader.active = true;
        if (!tooltipLoader.item)
            return;

        if (root.isVertical) {
            const globalPos = anchorItem.mapToGlobal(anchorItem.width / 2, anchorItem.height / 2);
            const screenX = root.parentScreen ? root.parentScreen.x : 0;
            const screenY = root.parentScreen ? root.parentScreen.y : 0;
            const relativeY = globalPos.y - screenY;
            const isLeft = root.axis?.edge === "left";
            const tooltipX = isLeft ? (root.barThickness + root.barSpacing + Theme.spacingXS) : ((root.parentScreen?.width ?? Screen.width) - root.barThickness - root.barSpacing - Theme.spacingXS);
            tooltipLoader.item.show(text, screenX + tooltipX, relativeY, root.parentScreen, isLeft, !isLeft);
            return;
        }

        const globalPos = anchorItem.mapToGlobal(anchorItem.width / 2, anchorItem.height);
        const screenHeight = root.parentScreen ? root.parentScreen.height : Screen.height;
        const isBottom = root.axis?.edge === "bottom";
        const tooltipY = isBottom ? (screenHeight - root.barThickness - root.barSpacing - Theme.spacingXS - 35) : (root.barThickness + root.barSpacing + Theme.spacingXS);
        tooltipLoader.item.show(text, globalPos.x, tooltipY, root.parentScreen, false, false);
    }

    function hideTooltip() {
        if (tooltipLoader.item)
            tooltipLoader.item.hide();
        tooltipLoader.active = false;
    }

    function rescanTrayPids() {
        if (!CompositorService.isNiri)
            return;
        if (!trayPidScanner.running)
            trayPidScanner.running = true;
    }

    function parseTrayScan(text) {
        const pidMap = ({});
        const nameMap = ({});
        const dup = ({});
        const lines = (text || "").split("\n");
        for (let i = 0; i < lines.length; i++) {
            const line = lines[i];
            if (!line)
                continue;
            const parts = line.split("\t");
            if (parts.length < 2)
                continue;
            const key = parts[0];
            const pids = parts[1].split(",").map(s => parseInt(s, 10)).filter(n => !isNaN(n));
            const hints = (parts.length >= 3 && parts[2]) ? parts[2].split(",").filter(s => s) : [];
            if (pidMap[key] !== undefined) {
                dup[key] = true;
                continue;
            }
            pidMap[key] = pids;
            nameMap[key] = hints;
        }
        for (let key in dup) {
            pidMap[key] = null;
            nameMap[key] = null;
        }
        root.trayPidMap = pidMap;
        root.trayNameMap = nameMap;
    }

    readonly property string trayPidScanScript: `
import json, subprocess, os, sys, re
SNI = "org.kde.StatusNotifierItem"
SEP = chr(31)
GENERIC = set(["electron", "node", "nodejs", "python", "python3", "sh", "bash", "zsh", "dash", "env", "wrapper", "sleep", "cat", "app", "main", "exe"])
def norm(s):
    return re.sub("[^a-z0-9]+", "", (s or "").lower())
def bus(args):
    try:
        r = subprocess.run(["busctl", "--user", "--json=short"] + args, capture_output=True, text=True, timeout=2)
        if r.returncode != 0:
            return None
        return json.loads(r.stdout)
    except Exception:
        return None
def conn_pid(svc):
    j = bus(["call", "org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus", "GetConnectionUnixProcessID", "s", svc])
    try:
        d = j["data"]
        return int(d[0] if isinstance(d, list) else d)
    except Exception:
        return None
def get_all(svc, path):
    j = bus(["call", svc, path, "org.freedesktop.DBus.Properties", "GetAll", "s", SNI])
    try:
        return j["data"][0]
    except Exception:
        return {}
def val(d, k):
    v = d.get(k)
    return v.get("data") if isinstance(v, dict) else None
def clean(s):
    if s is None:
        return ""
    s = str(s)
    for c in (chr(31), chr(9), chr(10), chr(13)):
        s = s.replace(c, " ")
    return s
def child_map():
    cm = {}
    for pid in os.listdir("/proc"):
        if not pid.isdigit():
            continue
        try:
            fh = open("/proc/" + pid + "/stat")
            data = fh.read()
            fh.close()
            ppid = int(data.rsplit(")", 1)[1].split()[1])
            cm.setdefault(ppid, []).append(int(pid))
        except Exception:
            pass
    return cm
def subtree(root_pid, cm):
    seen = set()
    stack = [root_pid]
    while stack:
        p = stack.pop()
        if p in seen:
            continue
        seen.add(p)
        stack.extend(cm.get(p, []))
    return sorted(seen)
def proc_names(pid):
    names = []
    try:
        fh = open("/proc/" + str(pid) + "/comm")
        names.append(fh.read().strip())
        fh.close()
    except Exception:
        pass
    try:
        names.append(os.path.basename(os.readlink("/proc/" + str(pid) + "/exe")))
    except Exception:
        pass
    return names
j = bus(["get-property", "org.kde.StatusNotifierWatcher", "/StatusNotifierWatcher", "org.kde.StatusNotifierWatcher", "RegisteredStatusNotifierItems"])
try:
    entries = j["data"]
except Exception:
    entries = []
cm = child_map()
out = []
for e in entries:
    try:
        if "/" in e:
            svc, path = e.split("/", 1)
            path = "/" + path
        else:
            svc = e
            path = "/StatusNotifierItem"
        pid = conn_pid(svc)
        if pid is None:
            continue
        d = get_all(svc, path)
        iid = clean(val(d, "Id"))
        title = clean(val(d, "Title"))
        tt = val(d, "ToolTip")
        tttitle = clean(tt[2]) if isinstance(tt, list) and len(tt) > 2 else ""
        pids = subtree(pid, cm)
        hints = set()
        for p in pids:
            for nm in proc_names(p):
                n = norm(nm)
                if len(n) >= 2 and n not in GENERIC:
                    hints.add(n)
        key = iid + SEP + title + SEP + tttitle
        out.append(key + chr(9) + ",".join(str(x) for x in pids) + chr(9) + ",".join(sorted(hints)))
    except Exception:
        pass
sys.stdout.write(chr(10).join(out))
`
}
