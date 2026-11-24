#pragma once

#include <QFileSystemWatcher>
#include <QMap>
#include <QObject>
#include <QProcess>
#include <QString>
#include <QTimer>
#include <QVariantList>
#include <QVariantMap>

class QLocalSocket;

// The displays Hyprland has, the profiles the user saved, and the settings a
// profile carries: position, mode, scale, rotation, DDC brightness and the
// night-light warmth that hyprsunset applies to every output.
//
// Positions are in Hyprland's layout coordinates (logical pixels), because
// those decide whether the pointer can travel from one display to the next.
// Pixel sizes are divided by the scale, and swapped when rotated, to get the
// rectangle the user drags.
class Backend : public QObject {
    Q_OBJECT
    Q_PROPERTY(QVariantList displays READ displays NOTIFY displaysChanged)
    Q_PROPERTY(QVariantList profiles READ profiles NOTIFY profilesChanged)
    Q_PROPERTY(QString activeProfile READ activeProfile NOTIFY activeProfileChanged)
    Q_PROPERTY(int temperature READ temperature NOTIFY temperatureChanged)
    Q_PROPERTY(QString error READ error NOTIFY changed)
    Q_PROPERTY(QString status READ status NOTIFY statusChanged)
    Q_PROPERTY(bool warning READ warning NOTIFY statusChanged)
    Q_PROPERTY(QString configPath READ configPath NOTIFY changed)
    Q_PROPERTY(bool dryRun READ dryRun CONSTANT)

public:
    struct Options {
        QString hyprctl;
        QString configDirectory;
        QString ddcutil;
        QString profilesDirectory;
        QString fixture; // read a monitors JSON file instead of asking Hyprland
        bool dryRun = false;
    };

    explicit Backend(const Options &options, QObject *parent = nullptr);

    QVariantList displays() const { return m_displays; }
    QVariantList profiles() const { return m_profiles; }
    QString activeProfile() const { return m_activeProfile; }
    int temperature() const { return m_temperature; }
    QString error() const { return m_error; }
    QString status() const { return m_status; }
    bool warning() const { return m_warning; }
    QString configPath() const;
    bool dryRun() const { return m_options.dryRun; }

    Q_INVOKABLE bool refresh();

    // layout entries: { name, x, y, mode, scale, transform, brightness }.
    // Missing mode/scale/transform fall back to the display's live values.
    Q_INVOKABLE bool apply(const QVariantList &layout);

    Q_INVOKABLE bool applyProfile(const QString &name);
    Q_INVOKABLE bool saveProfile(const QString &name, const QVariantList &layout, int temperature);
    Q_INVOKABLE bool deleteProfile(const QString &name);

    // Brightness is written to the monitor through DDC/CI, and coalesced so a
    // dragged slider cannot queue a hundred i2c writes.
    Q_INVOKABLE void setBrightness(const QString &name, int percent);
    Q_INVOKABLE void setTemperature(int kelvin);

    // Make this window readable and roomy: opaque despite the session's global
    // window opacity, and floating at a useful size if tiled too narrowly.
    Q_INVOKABLE bool prepareWindow();

    // The managed block the app appends to monitors.lua (or monitors.conf).
    static QString renderBlock(const QVariantList &displays, bool lua);
    static QString withoutBlock(const QString &content);

signals:
    void displaysChanged();
    void profilesChanged();
    void activeProfileChanged();
    void temperatureChanged();
    void brightnessChanged(const QString &name, int percent);
    void changed();
    void statusChanged();

private:
    struct Ddc {
        int bus = -1;
        int maximum = 0;
        int percent = -1;
        bool tried = false;
    };

    QByteArray runTool(const QString &program, const QStringList &arguments, bool *ok,
                       int timeout = 6000) const;
    QByteArray runHyprctl(const QStringList &arguments, bool *ok) const;
    bool parse(const QByteArray &json);
    QVariantList normaliseLayout(const QVariantList &layout) const;
    QVariantMap displayByName(const QString &name) const;
    bool applyLayout(const QVariantList &layout);
    bool writeConfig(const QVariantList &layout);
    QString configFile() const;

    void probeBrightness();
    void detectBrightnessBuses();
    bool readBrightness(const QString &name);
    void processBrightnessQueue();
    void finishBrightnessWrite();
    void noteBrightness(const QString &name, int percent);

    void loadProfiles();
    bool writeProfiles();
    void detectActiveProfile();
    void setActiveProfile(const QString &name);
    QVariantMap profileByName(const QString &name) const;

    void readWarmth();
    void watchWarmth();
    void writeWarmth(int kelvin);
    void applyTemperature();
    void pollForSunset();
    void watchHyprland();

    Options m_options;
    QString m_configDirectory;
    QString m_profilesDirectory;
    QVariantList m_displays;
    QVariantList m_profiles;
    QString m_activeProfile;
    QString m_error;
    QString m_status;
    bool m_warning = false;
    bool m_backedUp = false;
    bool m_profilesBackedUp = false;

    QMap<QString, Ddc> m_ddc;
    bool m_busesDetected = false;
    QProcess m_ddcProcess;
    QMap<QString, int> m_pendingBrightness;
    QString m_ddcCurrentName;
    int m_ddcCurrentPercent = -1;

    int m_temperature = 6500;
    int m_temperatureTarget = 6500;
    int m_sunsetAttempts = 0;
    QTimer m_sunsetDebounce;
    QTimer m_sunsetPoll;

    QLocalSocket *m_socket = nullptr;
    QTimer m_refreshDebounce;
    QFileSystemWatcher m_warmthWatcher;
};
