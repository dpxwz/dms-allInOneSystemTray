import QtQuick
import QtQuick.Effects
import Quickshell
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

    readonly property real itemSize: Theme.barIconSize(root.barThickness, undefined, root.barConfig?.maximizeWidgetIcons, root.barConfig?.iconScale) + 6
    readonly property var hiddenTrayIds: {
        const envValue = Quickshell.env("DMS_HIDE_TRAYIDS") || "";
        return envValue ? envValue.split(",").map(id => id.trim().toLowerCase()) : [];
    }
    readonly property var allTrayItems: {
        if (!hiddenTrayIds.length)
            return SystemTray.items.values;
        return SystemTray.items.values.filter(item => {
            const itemId = item?.id || "";
            return !hiddenTrayIds.includes(itemId.toLowerCase());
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
                acceptedButtons: Qt.LeftButton
                cursorShape: Qt.PointingHandCursor

                onPressed: mouse => {
                    itemRipple.trigger(mouse.x, mouse.y);
                }

                onClicked: {
                    root.activateUnifiedItem(entry);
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
