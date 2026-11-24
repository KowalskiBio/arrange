#pragma once

#include <QObject>
#include <QString>
#include <QVariantList>
#include <QTimer>

class QLocalSocket;

// The displays Hyprland has, and the one thing this app does with them: put
// them where the user drops them and make that survive a restart.
//
// Positions are in Hyprland's layout coordinates (logical pixels), because
// those are what decide whether the pointer can travel from one display to the
// next. The pixel size of a display is divided by its scale, and swapped when
// it is rotated, to get the rectangle the user drags.
class Backend : public QObject {
    Q_OBJECT
    Q_PROPERTY(QVariantList displays READ displays NOTIFY displaysChanged)
    Q_PROPERTY(QString error READ error NOTIFY changed)
    Q_PROPERTY(QString status READ status NOTIFY statusChanged)
    Q_PROPERTY(bool warning READ warning NOTIFY statusChanged)
    Q_PROPERTY(QString configPath READ configPath NOTIFY changed)
    Q_PROPERTY(bool dryRun READ dryRun CONSTANT)

public:
    // hyprctl: path to the hyprctl binary. configDirectory: the user's
    // ~/.config/hypr. fixture: a monitors JSON file to read instead of asking
    // Hyprland, for screenshots and tests. dryRun: accept layouts without
    // touching the desktop or the config.
    explicit Backend(const QString &hyprctl = {}, const QString &configDirectory = {},
                     const QString &fixture = {}, bool dryRun = false, QObject *parent = nullptr);

    QVariantList displays() const { return m_displays; }
    QString error() const { return m_error; }
    QString status() const { return m_status; }
    bool warning() const { return m_warning; }
    QString configPath() const;
    bool dryRun() const { return m_dryRun; }

    Q_INVOKABLE bool refresh();
    // layout is a list of { name, x, y }. Modes, scales and rotations stay as
    // they are; only the position moves.
    Q_INVOKABLE bool apply(const QVariantList &layout);

    // The managed block the app appends to monitors.lua (or monitors.conf).
    // Kept public so the test suite can check the text without a compositor.
    static QString renderBlock(const QVariantList &displays, bool lua);
    static QString withoutBlock(const QString &content);

signals:
    void displaysChanged();
    void changed();
    void statusChanged();

private:
    QByteArray run(const QStringList &arguments, bool *ok) const;
    bool parse(const QByteArray &json);
    bool writeConfig(const QVariantList &layout);
    QString luaString(const QString &value) const;
    void watchHyprland();
    void setWarning(bool warning);

    QString m_hyprctl;
    QString m_configDirectory;
    QString m_fixture;
    bool m_dryRun = false;
    QVariantList m_displays;
    QString m_error;
    QString m_status;
    bool m_warning = false;
    bool m_backedUp = false;
    QLocalSocket *m_socket = nullptr;
    QTimer m_refreshDebounce;
};
