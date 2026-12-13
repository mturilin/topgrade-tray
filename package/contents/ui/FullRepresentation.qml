/*
 * What: The Update Tray popup: every category topgrade covers, each with a
 *       status pill, and a table of pending updates (Package · Installed ·
 *       Available) under the categories that have them; Check now and
 *       Update all.
 *
 * Why: Shows exactly what topgrade will act on before you click Update, and
 *      which categories are up to date, at a glance.
 *
 * Design notes:
 * - Plasma applet conventions: PlasmoidHeading header (title, "Checked N
 *   min ago", refresh ToolButton with view-refresh) and footer; Kirigami
 *   spacing and theme colours, so it follows light/dark themes.
 * - Every source is a section, in this order: with updates, failed, up to
 *   date, N/A. Its title is a Heading level 4; a grey note may follow it
 *   ("fisher not installed").
 * - The status is a small pill in the Available column: highlight colour
 *   "N updates", positive "Up to date", negative "Offline"/"Failed" (raw
 *   error on hover), neutral grey "N/A". Pills and the Update all button share
 *   the Available column's width, so they form one column on the right.
 * - Versions are plain text: Installed dimmed, Available in normal colour.
 *   The columns share widths measured with FontMetrics so they line up
 *   across categories; the column header uses the same widths.
 * - The package name comes first when space is short: if the names and both
 *   versions do not fit side by side (the usual tray popup), the Installed
 *   column is hidden and the installed version moves to the row's tooltip.
 *   Available never takes more than half the table; longer ones are elided.
 * - One ListView over a ListModel with `section.property: "category"`. A
 *   section without updates still needs one row to exist, so it gets a
 *   zero-height "none" row.
 * - A category's table is collapsed by default; clicking its title row (a
 *   monochrome arrow-right / arrow-down chevron) opens it. Rows of a closed
 *   category have zero height.
 * - Update all is a standard (not highlighted) button with the Breeze
 *   system-software-update icon.
 * - mise names are shown without their backend prefix
 *   ("aqua:anomalyco/opencode" → "opencode"); the full name is the tooltip.
 *
 * Gotchas: reads everything from `tray` (main.qml's root); runs no commands
 *   itself. Expects state.json version 2 (per-source "status" and "note");
 *   version 1 is read with the status inferred. plasmashell caches QML:
 *   restart it to see edits.
 */

import QtQuick
import QtQuick.Layouts
import org.kde.plasma.components as PlasmaComponents3
import org.kde.plasma.extras as PlasmaExtras
import org.kde.kirigami as Kirigami

PlasmaExtras.Representation {
    id: full

    required property var tray

    readonly property var st: tray.trayState
    readonly property bool hasSections: rowsModel.count > 0

    // Shared column geometry for the column header, every row, every pill
    // and the Update all button.
    readonly property int sidePad: Kirigami.Units.largeSpacing + Kirigami.Units.smallSpacing
    readonly property int colGap: Kirigami.Units.largeSpacing * 2
    // The list's scrollbar takes width from the rows only; the column header
    // and the footer add it so their right edges stay in line with the rows.
    readonly property int scrollbarWidth: Math.max(0, scroller.width - list.width)
    // Widest text of each column, measured in rebuild().
    property int nameTextWidth: 0
    property int installedTextWidth: 0
    property int availableTextWidth: 0

    // From the start of a row's text to its right edge.
    readonly property int tableWidth: Math.max(0, width - rowIndent - sidePad - scrollbarWidth)
    readonly property int colAvailableWidth: Math.min(availableTextWidth, Math.floor((tableWidth - colGap) / 2))
    readonly property int colInstalledWidth: installedTextWidth
    // An unusually long name does not hide the column on its own.
    readonly property bool showInstalled: tableWidth >= Math.min(nameTextWidth, Kirigami.Units.gridUnit * 14)
        + installedTextWidth + availableTextWidth + colGap * 2

    // Source metadata by section label (status, note, count, error).
    property var meta: ({})

    // Which categories' tables are open, by label. Collapsed by default; kept
    // while plasmashell runs, across re-checks.
    property var expanded: ({})
    readonly property int chevronWidth: Kirigami.Units.iconSizes.small
    // Rows and the column header start under the category title, past the
    // chevron.
    readonly property int rowIndent: sidePad + chevronWidth + Kirigami.Units.smallSpacing

    function toggle(label) {
        const e = Object.assign({}, expanded);
        e[label] = !e[label];
        expanded = e;
    }

    Layout.minimumWidth: Kirigami.Units.gridUnit * 22
    Layout.minimumHeight: Kirigami.Units.gridUnit * 16
    Layout.preferredWidth: Kirigami.Units.gridUnit * 28
    Layout.preferredHeight: Kirigami.Units.gridUnit * 26

    collapseMarginsHint: true

    function displayName(name) {
        return name.replace(/^[a-z0-9-]+:/, "").split("/").pop();
    }

    function relativeTime(iso) {
        const d = new Date(iso);
        if (isNaN(d)) return "";
        const mins = Math.round((Date.now() - d.getTime()) / 60000);
        if (mins < 1) return "just now";
        if (mins < 60) return mins + " min ago";
        const hours = Math.round(mins / 60);
        if (hours < 24) return hours + (hours === 1 ? " hour ago" : " hours ago");
        return Qt.formatDateTime(d, "ddd d MMM");
    }

    function isOffline(text) {
        return /network|connect|unreachable|resolve|could not fetch|cannot fetch|timed out|temporary failure/i.test(text || "");
    }

    function statusOf(s) {
        if (s.status) return s.status;
        // state.json version 1 had no per-source status.
        return s.error ? "error" : (s.items.length ? "updates" : "ok");
    }

    function rebuild() {
        rowsModel.clear();
        // Read the state directly: in onStChanged, bindings derived from it
        // have not been re-evaluated yet.
        const srcs = (tray.trayState ? tray.trayState.sources : []).map((s, i) => ({ s: s, i: i }));
        const rank = { updates: 0, error: 1, ok: 2, na: 3 };
        // Stable: within a status, keep the checker's order.
        srcs.sort((a, b) => (rank[statusOf(a.s)] - rank[statusOf(b.s)]) || (a.i - b.i));

        const m = {};
        let wName = fm.advanceWidth("Package");
        let wInst = fm.advanceWidth("Installed");
        let wAvail = Math.max(fm.advanceWidth("Available"), Kirigami.Units.gridUnit * 6);
        for (const { s } of srcs) {
            const status = statusOf(s);
            m[s.label] = { status: status, note: s.note || "", count: s.items.length, error: s.error || "" };
            if (status === "updates") {
                for (const it of s.items) {
                    rowsModel.append({ category: s.label, kind: "item", name: displayName(it.name), fullName: it.name, current: it.current || "", next: it.new || "" });
                    wName = Math.max(wName, fm.advanceWidth(displayName(it.name)));
                    wInst = Math.max(wInst, fm.advanceWidth(it.current || ""));
                    wAvail = Math.max(wAvail, fm.advanceWidth(it.new || ""));
                }
            } else {
                rowsModel.append({ category: s.label, kind: "none", name: "", fullName: "", current: "", next: "" });
            }
        }
        meta = m;
        nameTextWidth = Math.ceil(wName);
        installedTextWidth = Math.ceil(wInst);
        availableTextWidth = Math.ceil(wAvail);
    }

    onStChanged: rebuild()
    Component.onCompleted: rebuild()

    FontMetrics {
        id: fm
        font: Kirigami.Theme.defaultFont
    }

    ListModel {
        id: rowsModel
    }

    // Re-render "N min ago" while the popup is open.
    property int tick: 0
    Timer {
        interval: 30 * 1000
        running: full.visible
        repeat: true
        onTriggered: full.tick++
    }

    // A status pill: small, regular weight, the Available column's width.
    component StatusPill: Rectangle {
        id: pill
        property string status: "ok"
        property int count: 0
        property string error: ""

        readonly property color neutral: Qt.rgba(Kirigami.Theme.textColor.r, Kirigami.Theme.textColor.g, Kirigami.Theme.textColor.b, 0.18)

        implicitWidth: full.colAvailableWidth
        implicitHeight: pillText.implicitHeight + 2
        radius: height / 2
        color: status === "updates" ? Kirigami.Theme.highlightColor
            : status === "ok" ? Kirigami.Theme.positiveTextColor
            : status === "error" ? Kirigami.Theme.negativeTextColor
            : neutral

        HoverHandler { id: pillHover }

        PlasmaComponents3.Label {
            id: pillText
            anchors.centerIn: parent
            width: parent.width - Kirigami.Units.smallSpacing * 2
            horizontalAlignment: Text.AlignHCenter
            elide: Text.ElideRight
            font: Kirigami.Theme.smallFont
            color: pill.status === "na" ? Kirigami.Theme.textColor : "white"
            text: pill.status === "updates" ? pill.count + (pill.count === 1 ? " update" : " updates")
                : pill.status === "ok" ? "Up to date"
                : pill.status === "error" ? (full.isOffline(pill.error) ? "Offline" : "Failed")
                : "N/A"
        }

        PlasmaComponents3.ToolTip.text: pill.error
        PlasmaComponents3.ToolTip.visible: pillHover.hovered && pill.status === "error" && pill.error !== ""
        PlasmaComponents3.ToolTip.delay: Kirigami.Units.toolTipDelay
    }

    header: PlasmaExtras.PlasmoidHeading {
        ColumnLayout {
            anchors.fill: parent
            spacing: Kirigami.Units.smallSpacing

            RowLayout {
                Layout.fillWidth: true
                Layout.leftMargin: full.sidePad
                Layout.rightMargin: Kirigami.Units.smallSpacing
                Layout.topMargin: Kirigami.Units.smallSpacing
                spacing: Kirigami.Units.smallSpacing

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 0

                    Kirigami.Heading {
                        Layout.fillWidth: true
                        level: 2
                        elide: Text.ElideRight
                        text: !full.st ? "Updates"
                            : tray.count === 0 && full.st.status !== "ok" ? "Update check failed"
                            : tray.count === 0 ? "There are no updates"
                            : tray.count + (tray.count === 1 ? " update available" : " updates available")
                    }
                    PlasmaComponents3.Label {
                        Layout.fillWidth: true
                        text: {
                            full.tick;
                            if (tray.checking) return "Checking…";
                            if (!full.st) return "";
                            return "Checked " + full.relativeTime(full.st.checked_at);
                        }
                        opacity: 0.7
                        elide: Text.ElideRight
                        font: Kirigami.Theme.smallFont
                    }
                }

                PlasmaComponents3.BusyIndicator {
                    visible: tray.checking
                    Layout.preferredWidth: Kirigami.Units.iconSizes.medium
                    Layout.preferredHeight: Kirigami.Units.iconSizes.medium
                    running: visible
                }
                PlasmaComponents3.ToolButton {
                    visible: !tray.checking
                    icon.name: "view-refresh"
                    display: PlasmaComponents3.AbstractButton.IconOnly
                    text: "Check now"
                    onClicked: tray.checkNow()
                    PlasmaComponents3.ToolTip.text: text
                    PlasmaComponents3.ToolTip.visible: hovered
                    PlasmaComponents3.ToolTip.delay: Kirigami.Units.toolTipDelay
                }
            }

            // Column header, aligned with the table rows below.
            RowLayout {
                visible: full.hasSections
                Layout.fillWidth: true
                Layout.leftMargin: full.rowIndent
                Layout.rightMargin: full.sidePad + full.scrollbarWidth
                spacing: full.colGap

                Repeater {
                    model: [
                        { label: "Package", w: -1 },
                        { label: "Installed", w: full.colInstalledWidth },
                        { label: "Available", w: full.colAvailableWidth }
                    ].filter(c => c.label !== "Installed" || full.showInstalled)
                    delegate: PlasmaComponents3.Label {
                        required property var modelData
                        Layout.fillWidth: modelData.w < 0
                        Layout.preferredWidth: modelData.w < 0 ? -1 : modelData.w
                        text: modelData.label
                        font.weight: Font.DemiBold
                        font.pointSize: Kirigami.Theme.smallFont.pointSize
                        opacity: 0.6
                        elide: Text.ElideRight
                    }
                }
            }
        }
    }

    footer: PlasmaExtras.PlasmoidHeading {
        position: PlasmaComponents3.ToolBar.Footer

        RowLayout {
            anchors.fill: parent
            anchors.leftMargin: full.sidePad
            anchors.rightMargin: full.sidePad + full.scrollbarWidth
            spacing: full.colGap

            PlasmaComponents3.Label {
                Layout.fillWidth: true
                text: "Runs topgrade in a terminal"
                opacity: 0.6
                font: Kirigami.Theme.smallFont
                elide: Text.ElideRight
            }
            PlasmaComponents3.Button {
                Layout.preferredWidth: full.colAvailableWidth
                icon.name: "system-software-update"
                text: "Update all"
                enabled: !tray.updating
                onClicked: tray.runUpdate()
            }
        }
    }

    PlasmaComponents3.ScrollView {
        id: scroller
        anchors.fill: parent
        visible: full.hasSections

        contentItem: ListView {
            id: list
            model: rowsModel
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            topMargin: Kirigami.Units.smallSpacing
            bottomMargin: Kirigami.Units.largeSpacing

            section.property: "category"
            section.criteria: ViewSection.FullString
            section.delegate: Item {
                required property string section
                readonly property var m: full.meta[section] || ({ status: "na", note: "", count: 0, error: "" })

                // ListView.view is not attached to section delegates.
                width: list.width
                height: sectionRow.implicitHeight + Kirigami.Units.largeSpacing

                MouseArea {
                    anchors.fill: parent
                    enabled: m.status === "updates"
                    cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                    onClicked: full.toggle(section)
                }

                RowLayout {
                    id: sectionRow
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.bottom: parent.bottom
                    anchors.leftMargin: full.sidePad
                    anchors.rightMargin: full.sidePad
                    anchors.bottomMargin: Kirigami.Units.smallSpacing
                    spacing: full.colGap

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: Kirigami.Units.smallSpacing
                        Kirigami.Icon {
                            // Only categories with updates have a table to open;
                            // the others keep the space so all titles line up.
                            source: full.expanded[section] ? "arrow-down" : "arrow-right"
                            opacity: m.status === "updates" ? 0.7 : 0
                            Layout.preferredWidth: full.chevronWidth
                            Layout.preferredHeight: full.chevronWidth
                            Layout.alignment: Qt.AlignVCenter
                        }
                        Kirigami.Heading {
                            level: 4
                            text: section
                            font.weight: Font.DemiBold
                        }
                        PlasmaComponents3.Label {
                            Layout.fillWidth: true
                            visible: m.note !== ""
                            text: m.note
                            opacity: 0.6
                            elide: Text.ElideRight
                        }
                        Item {
                            visible: m.note === ""
                            Layout.fillWidth: true
                        }
                    }
                    StatusPill {
                        Layout.preferredWidth: full.colAvailableWidth
                        Layout.alignment: Qt.AlignVCenter
                        status: m.status
                        count: m.count
                        error: m.error
                    }
                }
            }

            delegate: Rectangle {
                id: row
                required property int index
                required property string category
                required property string kind
                required property string name
                required property string fullName
                required property string current
                required property string next

                width: ListView.view.width
                readonly property bool shown: kind === "item" && full.expanded[category] === true
                height: shown ? rowLayout.implicitHeight + Kirigami.Units.smallSpacing * 2 : 0
                visible: shown
                color: index % 2 === 1
                    ? Qt.rgba(Kirigami.Theme.textColor.r, Kirigami.Theme.textColor.g, Kirigami.Theme.textColor.b, 0.04)
                    : "transparent"

                HoverHandler { id: hover }

                RowLayout {
                    id: rowLayout
                    anchors.fill: parent
                    anchors.leftMargin: full.rowIndent
                    anchors.rightMargin: full.sidePad
                    spacing: full.colGap

                    PlasmaComponents3.Label {
                        Layout.fillWidth: true
                        text: row.name
                        elide: Text.ElideRight
                        PlasmaComponents3.ToolTip.text: row.fullName + "\n" + (row.current ? row.current + " → " : "") + row.next
                        PlasmaComponents3.ToolTip.visible: hover.hovered
                        PlasmaComponents3.ToolTip.delay: Kirigami.Units.toolTipDelay
                    }
                    PlasmaComponents3.Label {
                        visible: full.showInstalled
                        Layout.preferredWidth: full.colInstalledWidth
                        text: row.current || "—"
                        opacity: 0.6
                        elide: Text.ElideMiddle
                    }
                    PlasmaComponents3.Label {
                        Layout.preferredWidth: full.colAvailableWidth
                        text: row.next
                        elide: Text.ElideMiddle
                    }
                }
            }
        }
    }

    PlasmaExtras.PlaceholderMessage {
        anchors.centerIn: parent
        width: parent.width - Kirigami.Units.gridUnit * 4
        visible: !full.hasSections
        text: "No check result yet"
        explanation: tray.readError || "The first check is running or about to start."
        helpfulAction: Kirigami.Action {
            icon.name: "view-refresh"
            text: "Check now"
            onTriggered: tray.checkNow()
        }
    }
}
