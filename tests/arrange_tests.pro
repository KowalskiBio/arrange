QT += core gui quick quickcontrols2 network testlib concurrent dbus
CONFIG += c++17 testcase
TARGET = arrange_tests
TEMPLATE = app

INCLUDEPATH += ../src

HEADERS += ../src/backend.h ../src/theme.h ../src/translator.h ../src/wallpapers.h
SOURCES += arrange_tests.cpp ../src/backend.cpp ../src/theme.cpp ../src/translator.cpp ../src/wallpapers.cpp
