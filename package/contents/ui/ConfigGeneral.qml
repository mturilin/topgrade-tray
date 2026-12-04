/*
 * What: topgrade tray's General settings page: the terminal for Update all,
 *       and the hours between checks.
 * Design notes: cfg_* properties are bound by Plasma to the entries in
 *       contents/config/main.xml.
 */
import QtQuick
import QtQuick.Controls as QQC2
import org.kde.kirigami as Kirigami
import QtQuick.Layouts
import org.kde.kcmutils as KCM

KCM.SimpleKCM {
    property alias cfg_terminalCommand: terminalField.text
    property alias cfg_checkIntervalHours: intervalBox.value

    Kirigami.FormLayout {
        QQC2.TextField {
            id: terminalField
            Kirigami.FormData.label: "Terminal command:"
            placeholderText: "xdg-terminal-exec, else konsole -e"
        }
        QQC2.Label {
            text: "A command that runs a program in a new window, e.g. \"ghostty -e\" or \"konsole -e\"."
            wrapMode: Text.Wrap
            opacity: 0.7
            Layout.maximumWidth: Kirigami.Units.gridUnit * 20
        }
        QQC2.SpinBox {
            id: intervalBox
            Kirigami.FormData.label: "Check every (hours):"
            from: 1
            to: 48
        }
    }
}
