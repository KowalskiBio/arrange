import QtQuick
import QtQuick.Controls

// A thin slider that matches the app's panels instead of the control style.
Slider {
    id: slider

    implicitHeight: 26

    background: Rectangle {
        x: 0
        y: (slider.height - 4) / 2
        width: slider.width
        height: 5
        radius: 2.5
        color: "#272c32"

        Rectangle {
            width: slider.visualPosition * parent.width
            height: parent.height
            radius: 2
            color: slider.enabled ? theme.accent : "#3b4148"
            Behavior on color { ColorAnimation { duration: 90 } }
        }
    }

    handle: Rectangle {
        x: slider.visualPosition * (slider.width - width)
        y: (slider.height - height) / 2
        width: 17
        height: 17
        radius: 8.5
        color: slider.enabled ? theme.accent : "#4b5158"
        border.width: 2
        border.color: "#0c0d0f"
        scale: slider.pressed ? 1.15 : 1
        Behavior on scale { NumberAnimation { duration: 80 } }
    }
}
