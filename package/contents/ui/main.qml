/*
 * What: Plasma 6 system tray widget showing what topgrade would update, with
 *       Update all (runs topgrade in a terminal) and Check now.
 *
 * Why: topgrade upgrades everything in one run but cannot report what is
 *      pending; this widget runs the bundled checker (contents/code/
 *      topgrade-tray-check), which reads the same topgrade.toml, and shows
 *      its result.
 *
 * Design notes:
 * - The widget reads $XDG_STATE_HOME/topgrade-tray/state.json. The network
 *   checks run in the checker, a separate process, so a slow check never
 *   blocks plasmashell. It runs when the last result is older than
 *   checkIntervalHours (setting; looked at on load and every minute), on
 *   Check now, and at the end of Update all.
 * - Commands go through Plasma5Support's "executable" engine (shell command
 *   lines); newData fires when the command exits, and the state file is
 *   re-read then. Update all waits for the terminal window to close.
 * - The checker is run as `python3 <path>`: a .plasmoid is a zip, which does
 *   not keep the exec bit.
 * - Update all's terminal: the terminalCommand setting (e.g. "ghostty -e"),
 *   else xdg-terminal-exec, else `konsole -e`.
 * - A missing or unreadable state file, or status "error", shows as an
 *   error, never as "up to date". Always ActiveStatus, so the icon stays
 *   visible when up to date.
 *
 * Gotchas:
 * - Plasma5Support is KDE's compatibility layer and may go in a later Plasma;
 *   it is used only by `exec` below.
 * - plasmashell caches QML: after changing these files, restart plasmashell
 *   (`systemctl --user restart plasma-plasmashell`) to see the change.
 * - Upgrading with `kpackagetool6 -u` uninstalls first, and the system tray
 *   drops a widget whose package disappears; reinstall it from the tray's
 *   Entries page if that happens, or copy the new files in place.
 */

import QtQuick
import QtQuick.Layouts
import org.kde.plasma.plasmoid
import org.kde.plasma.core as PlasmaCore
import org.kde.plasma.components as PlasmaComponents3
import org.kde.plasma.plasma5support as P5Support
import org.kde.kirigami as Kirigami

PlasmoidItem {
    id: root

    // Single-quote a string for sh.
    function shq(t) { return "'" + String(t).replace(/'/g, "'\\''") + "'"; }

    readonly property string checkerPath: decodeURIComponent(Qt.resolvedUrl("../code/topgrade-tray-check").toString().replace(/^file:\/\//, ""))
    readonly property string stateCmd: 'cat "${XDG_STATE_HOME:-$HOME/.local/state}/topgrade-tray/state.json"'
    readonly property string checkCmd: "python3 " + shq(checkerPath)
    readonly property string updateCmd: {
        const inner = "topgrade --keep; " + checkCmd;
        const term = (Plasmoid.configuration.terminalCommand || "").trim();
        if (term) return term + " sh -c " + shq(inner);
        return "sh -c " + shq("if command -v xdg-terminal-exec >/dev/null 2>&1; then exec xdg-terminal-exec sh -c " + shq(inner)
            + "; else exec konsole -e sh -c " + shq(inner) + "; fi");
    }

    property var trayState: null
    property bool loaded: false
    property string readError: ""
    property bool checking: false
    property bool updating: false
    property double lastAttempt: 0

    readonly property int count: trayState ? trayState.count : 0
    readonly property bool failed: loaded && (readError !== "" || !trayState || trayState.status !== "ok")

    Plasmoid.icon: !loaded ? "system-software-update" : failed ? "data-warning" : (count > 0 ? "update-low" : "update-none")
    Plasmoid.status: PlasmaCore.Types.ActiveStatus
    toolTipMainText: !loaded ? "Updates" : failed ? "Update check failed" : (count > 0 ? count + (count === 1 ? " update waiting" : " updates waiting") : "Up to date")
    toolTipSubText: {
        if (checking) return "Checking…";
        if (readError) return readError;
        if (!trayState) return "";
        let s = "Checked " + formatTime(trayState.checked_at);
        if (trayState.status !== "ok" && trayState.error) s += "\n" + trayState.error;
        return s;
    }

    function formatTime(iso) {
        const d = new Date(iso);
        return isNaN(d) ? iso : Qt.formatDateTime(d, "ddd hh:mm");
    }

    function readState() {
        exec.run(stateCmd);
    }

    function checkNow() {
        if (checking) return;
        checking = true;
        lastAttempt = Date.now();
        exec.run(checkCmd);
    }

    // Check when the last result is older than the interval, by the clock: a
    // long Timer would not count time asleep, and starts over at every login.
    // After a failed check (often no network yet after login or waking), try
    // again sooner.
    function checkIfDue() {
        if (checking || updating) return;
        const interval = Math.max(1, Plasmoid.configuration.checkIntervalHours) * 3600 * 1000;
        const wait = failed ? Math.min(interval, 10 * 60 * 1000) : interval;
        const checkedAt = trayState ? new Date(trayState.checked_at).getTime() || 0 : 0;
        if (Date.now() - Math.max(checkedAt, lastAttempt) >= wait) checkNow();
    }

    function runUpdate() {
        if (updating) return;
        updating = true;
        exec.run(updateCmd);
        root.expanded = false;
    }

    P5Support.DataSource {
        id: exec
        engine: "executable"
        connectedSources: []

        function run(cmd) {
            // The engine keys sources by command line; disconnect first so a
            // repeated command runs again.
            disconnectSource(cmd);
            connectSource(cmd);
        }

        onNewData: (source, data) => {
            disconnectSource(source);
            if (source === root.stateCmd) {
                root.loaded = true;
                if (data["exit code"] !== 0) {
                    root.readError = "No check result yet";
                    root.trayState = null;
                    root.checkIfDue();
                    return;
                }
                try {
                    root.trayState = JSON.parse(data.stdout);
                    root.readError = "";
                } catch (e) {
                    root.readError = "Cannot read the check result: " + e;
                    root.trayState = null;
                }
                root.checkIfDue();
                return;
            }
            if (source === root.checkCmd) root.checking = false;
            if (source === root.updateCmd) root.updating = false;
            root.readState();
        }
    }

    // Re-read the state file every minute (another instance, or a run from a
    // terminal, may have written it); each read ends in checkIfDue().
    Timer {
        interval: 60 * 1000
        running: true
        repeat: true
        triggeredOnStart: true
        onTriggered: root.readState()
    }

    compactRepresentation: MouseArea {
        hoverEnabled: true
        onClicked: root.expanded = !root.expanded

        Kirigami.Icon {
            anchors.fill: parent
            source: Plasmoid.icon
            active: parent.containsMouse
        }

        Rectangle {
            visible: root.count > 0 && !root.failed
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            height: Math.round(parent.height * 0.5)
            width: Math.max(height, badgeText.implicitWidth + Kirigami.Units.smallSpacing)
            radius: height / 2
            color: Kirigami.Theme.highlightColor

            PlasmaComponents3.Label {
                id: badgeText
                anchors.centerIn: parent
                text: root.count > 99 ? "99+" : root.count
                font.pixelSize: Math.round(parent.height * 0.75)
                color: Kirigami.Theme.highlightedTextColor
            }
        }
    }

    fullRepresentation: FullRepresentation {
        tray: root
    }
}
