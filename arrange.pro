QT += core gui qml quick quickcontrols2 network concurrent dbus

CONFIG += c++17 release
TARGET = arrange
TEMPLATE = app

HEADERS += \
    src/backend.h \
    src/theme.h \
    src/translator.h \
    src/wallpapers.h

SOURCES += \
    src/main.cpp \
    src/backend.cpp \
    src/theme.cpp \
    src/translator.cpp \
    src/wallpapers.cpp

RESOURCES += src/resources.qrc
