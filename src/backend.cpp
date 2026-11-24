#include "backend.h"

#include <QDateTime>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QLocalSocket>
#include <QRegularExpression>
#include <QSaveFile>
#include <QSet>
#include <QStandardPaths>
#include <algorithm>
#include <cmath>

namespace {

// Hyprland lists modes as "2560x1440@74.97Hz". The config wants the same text
// without the unit, and the current refresh rate is the safest pick: it is the
// mode the display is running right now.
QString modeFor(const QJsonArray &modes, int width, int height, double refreshRate)
{
    static const QRegularExpression pattern(QStringLiteral(R"(^(\d+)x(\d+)@([\d.]+)Hz$)"));
    QString best;
    double bestDistance = 1e9;
    for (const QJsonValue &value : modes) {
        const QString mode = value.toString();
        const auto match = pattern.match(mode);
        if (!match.hasMatch())
            continue;
        if (match.captured(1).toInt() != width || match.captured(2).toInt() != height)
            continue;
        const double distance = std::abs(match.captured(3).toDouble() - refreshRate);
        if (distance < bestDistance) {
            bestDistance = distance;
            best = mode;
        }
    }
    if (!best.isEmpty())
        return best.chopped(2);

    QString rate = QString::number(refreshRate, 'f', 2);
    while (rate.contains('.') && rate.endsWith('0'))
        rate.chop(1);
    if (rate.endsWith('.'))
        rate.chop(1);
    return QStringLiteral("%1x%2@%3").arg(width).arg(height).arg(rate);
}

QString rateText(double rate)
{
    QString text = QString::number(rate, 'f', 2);
    while (text.contains('.') && text.endsWith('0'))
        text.chop(1);
    if (text.endsWith('.'))
        text.chop(1);
    return text;
}

QVariantList modeList(const QJsonArray &modes, int currentWidth, int currentHeight,
                      double currentRate, const QString &currentMode)
{
    static const QRegularExpression pattern(QStringLiteral(R"(^(\d+)x(\d+)@([\d.]+)Hz$)"));
    QVariantList result;
    QSet<QString> seen;

    auto add = [&](int width, int height, double refresh, const QString &mode) {
        const QString key = QStringLiteral("%1x%2@%3").arg(width).arg(height).arg(rateText(refresh));
        if (seen.contains(key))
            return;
        seen.insert(key);
        QVariantMap entry;
        entry.insert("mode", mode);
        entry.insert("width", width);
        entry.insert("height", height);
        entry.insert("refresh", refresh);
        result.append(entry);
    };

    for (const QJsonValue &value : modes) {
        const QString mode = value.toString();
        const auto match = pattern.match(mode);
        if (!match.hasMatch())
            continue;
        add(match.captured(1).toInt(), match.captured(2).toInt(),
            match.captured(3).toDouble(), mode.chopped(2));
    }
    if (!seen.contains(QStringLiteral("%1x%2@%3")
                           .arg(currentWidth).arg(currentHeight).arg(rateText(currentRate))))
        add(currentWidth, currentHeight, currentRate,
            currentMode.isEmpty() ? modeFor({}, currentWidth, currentHeight, currentRate) : currentMode);

    std::sort(result.begin(), result.end(), [](const QVariant &left, const QVariant &right) {
        const QVariantMap a = left.toMap(), b = right.toMap();
        const int areaA = a.value("width").toInt() * a.value("height").toInt();
        const int areaB = b.value("width").toInt() * b.value("height").toInt();
        if (areaA != areaB)
            return areaA > areaB;
        const double rateA = a.value("refresh").toDouble();
        const double rateB = b.value("refresh").toDouble();
        if (!qFuzzyCompare(rateA, rateB))
            return rateA > rateB;
        return a.value("width").toInt() > b.value("width").toInt();
    });
    return result;
}

bool closeEnough(double a, double b)
{
    return std::abs(a - b) < 0.01;
}

int gcdInt(int a, int b)
{
    while (b) {
        const int remainder = a % b;
        a = b;
        b = remainder;
    }
    return a;
}

// Hyprland only accepts scales that divide the mode into whole logical pixels,
// in 1/120 steps. Round up to the next clean value, exactly like Omarchy's
// monitor panel and scaling script, so 1.5x on a 1440p screen is sent as 1.6x
// instead of being snapped by the compositor after the fact.
double cleanScale(double requested, int width, int height)
{
    if (requested <= 0 || width <= 0 || height <= 0)
        return requested;
    const int divisor = gcdInt(qRound(width * 120.0), qRound(height * 120.0));
    int units = qRound(requested * 120.0);
    if (units > divisor)
        units = divisor;
    while (divisor % units != 0)
        ++units;
    return qRound((units / 120.0) * 100.0) / 100.0;
}

} // namespace

Backend::Backend(const Options &options, QObject *parent)
    : QObject(parent), m_options(options)
{
    if (m_options.hyprctl.isEmpty())
        m_options.hyprctl = QStandardPaths::findExecutable("hyprctl");
    if (m_options.ddcutil.isEmpty())
        m_options.ddcutil = QStandardPaths::findExecutable("ddcutil");
    m_configDirectory = m_options.configDirectory.isEmpty()
                            ? QStandardPaths::writableLocation(QStandardPaths::ConfigLocation) + "/hypr"
                            : m_options.configDirectory;
    m_profilesDirectory = m_options.profilesDirectory.isEmpty()
                              ? QStandardPaths::writableLocation(QStandardPaths::ConfigLocation) + "/arrange"
                              : m_options.profilesDirectory;
    if (!m_profilesDirectory.isEmpty())
        QDir().mkpath(m_profilesDirectory);

    m_refreshDebounce.setSingleShot(true);
    m_refreshDebounce.setInterval(250);
    connect(&m_refreshDebounce, &QTimer::timeout, this, &Backend::refresh);

    m_sunsetDebounce.setSingleShot(true);
    m_sunsetDebounce.setInterval(140);
    connect(&m_sunsetDebounce, &QTimer::timeout, this, &Backend::applyTemperature);

    m_sunsetPoll.setInterval(250);
    connect(&m_sunsetPoll, &QTimer::timeout, this, &Backend::pollForSunset);

    connect(&m_ddcProcess, QOverload<int, QProcess::ExitStatus>::of(&QProcess::finished),
            this, [this] { finishBrightnessWrite(); });
    connect(&m_ddcProcess, &QProcess::errorOccurred, this, [this](QProcess::ProcessError error) {
        if (error != QProcess::FailedToStart || m_ddcCurrentName.isEmpty())
            return;
        m_status = tr("Could not set the brightness of %1.").arg(m_ddcCurrentName);
        m_warning = true;
        m_ddcCurrentName.clear();
        m_ddcCurrentPercent = -1;
        emit statusChanged();
        processBrightnessQueue();
    });

    loadProfiles();
    readWarmth();
    watchWarmth();
    watchHyprland();
}

QString Backend::configPath() const
{
    return configFile();
}

QString Backend::configFile() const
{
    const QString lua = m_configDirectory + "/monitors.lua";
    if (QFileInfo::exists(lua))
        return lua;
    const QString conf = m_configDirectory + "/monitors.conf";
    if (QFileInfo::exists(conf))
        return conf;
    return {};
}

QByteArray Backend::runTool(const QString &program, const QStringList &arguments, bool *ok,
                            int timeout) const
{
    *ok = false;
    if (program.isEmpty())
        return {};

    QProcess process;
    process.start(program, arguments);
    if (!process.waitForStarted(3000))
        return {};
    if (!process.waitForFinished(timeout)) {
        process.kill();
        process.waitForFinished(1000);
        return {};
    }
    *ok = process.exitStatus() == QProcess::NormalExit && process.exitCode() == 0;
    QByteArray output = process.readAllStandardOutput();
    if (!*ok) {
        const QByteArray error = process.readAllStandardError().trimmed();
        if (!error.isEmpty())
            output = error;
    }
    return output;
}

QByteArray Backend::runHyprctl(const QStringList &arguments, bool *ok) const
{
    return runTool(m_options.hyprctl, arguments, ok);
}

bool Backend::refresh()
{
    if (m_options.fixture.isEmpty() && m_options.hyprctl.isEmpty()) {
        m_error = tr("hyprctl is not installed, so there are no displays to arrange.");
        emit changed();
        return false;
    }

    QByteArray json;
    if (!m_options.fixture.isEmpty()) {
        QFile file(m_options.fixture);
        if (!file.open(QIODevice::ReadOnly)) {
            m_error = tr("Could not read the monitor fixture %1.").arg(m_options.fixture);
            emit changed();
            return false;
        }
        json = file.readAll();
    } else {
        bool ok = false;
        json = runHyprctl({"monitors", "all", "-j"}, &ok);
        if (!ok) {
            m_error = tr("Hyprland did not answer. Is this session running Hyprland?");
            emit changed();
            return false;
        }
    }

    if (!parse(json)) {
        emit changed();
        return false;
    }
    if (!m_error.isEmpty()) {
        m_error.clear();
        emit changed();
    }
    return true;
}

bool Backend::parse(const QByteArray &json)
{
    QJsonParseError parseError;
    const QJsonDocument document = QJsonDocument::fromJson(json, &parseError);
    if (!document.isArray()) {
        m_error = tr("Could not read the display list from Hyprland.");
        return false;
    }

    QVariantList displays;
    for (const QJsonValue &value : document.array()) {
        const QJsonObject object = value.toObject();
        if (object.value("disabled").toBool())
            continue;
        const QString mirrorOf = object.value("mirrorOf").toString();
        if (!mirrorOf.isEmpty() && mirrorOf != QLatin1String("none"))
            continue;

        const QString name = object.value("name").toString();
        const int pixelWidth = object.value("width").toInt();
        const int pixelHeight = object.value("height").toInt();
        if (name.isEmpty() || pixelWidth <= 0 || pixelHeight <= 0)
            continue;

        const double screenScale = qMax(0.1, object.value("scale").toDouble(1.0));
        const int transform = object.value("transform").toInt();
        const bool rotated = transform % 2 == 1;
        const double rawWidth = rotated ? pixelHeight : pixelWidth;
        const double rawHeight = rotated ? pixelWidth : pixelHeight;
        const double refreshRate = object.value("refreshRate").toDouble();
        const QString mode = modeFor(object.value("availableModes").toArray(),
                                     pixelWidth, pixelHeight, refreshRate);

        QVariantMap display;
        display.insert("name", name);
        display.insert("description", object.value("description").toString());
        display.insert("make", object.value("make").toString());
        display.insert("modelName", object.value("model").toString());
        display.insert("logicalX", object.value("x").toInt());
        display.insert("logicalY", object.value("y").toInt());
        display.insert("logicalW", qRound(rawWidth / screenScale));
        display.insert("logicalH", qRound(rawHeight / screenScale));
        display.insert("pixelW", pixelWidth);
        display.insert("pixelH", pixelHeight);
        display.insert("scale", screenScale);
        display.insert("transform", transform);
        display.insert("refresh", refreshRate);
        display.insert("focused", object.value("focused").toBool());
        display.insert("mode", mode);
        display.insert("modes", modeList(object.value("availableModes").toArray(),
                                         pixelWidth, pixelHeight, refreshRate, mode));
        const auto cached = m_ddc.constFind(name);
        const int fixtureBrightness = object.value("brightness").toInt(-1);
        display.insert("brightness", fixtureBrightness >= 0
                                         ? fixtureBrightness
                                         : cached != m_ddc.constEnd() && cached->percent >= 0
                                               ? cached->percent
                                               : -1);
        displays.append(display);
    }

    std::sort(displays.begin(), displays.end(), [](const QVariant &left, const QVariant &right) {
        const QVariantMap a = left.toMap(), b = right.toMap();
        if (a.value("logicalX").toInt() != b.value("logicalX").toInt())
            return a.value("logicalX").toInt() < b.value("logicalX").toInt();
        if (a.value("logicalY").toInt() != b.value("logicalY").toInt())
            return a.value("logicalY").toInt() < b.value("logicalY").toInt();
        return a.value("name").toString() < b.value("name").toString();
    });

    m_displays = displays;

    if (!m_options.dryRun && !m_options.ddcutil.isEmpty()) {
        bool probe = false;
        for (const QVariant &entry : std::as_const(m_displays)) {
            const QString name = entry.toMap().value("name").toString();
            if (!m_ddc.contains(name) || !m_ddc.value(name).tried)
                probe = true;
        }
        if (probe) {
            probeBrightness();
            for (int i = 0; i < m_displays.size(); ++i) {
                QVariantMap display = m_displays.at(i).toMap();
                const auto cached = m_ddc.constFind(display.value("name").toString());
                display.insert("brightness",
                               cached != m_ddc.constEnd() && cached->percent >= 0
                                   ? cached->percent
                                   : -1);
                m_displays[i] = display;
            }
        }
    }

    detectActiveProfile();
    emit displaysChanged();
    return true;
}

QVariantMap Backend::displayByName(const QString &name) const
{
    for (const QVariant &entry : m_displays) {
        const QVariantMap display = entry.toMap();
        if (display.value("name").toString() == name)
            return display;
    }
    return {};
}

QVariantList Backend::normaliseLayout(const QVariantList &layout) const
{
    QVariantList result;
    for (const QVariant &entry : layout) {
        const QVariantMap input = entry.toMap();
        const QString name = input.value("name").toString();
        if (name.isEmpty())
            continue;

        const QVariantMap live = displayByName(name);
        QVariantMap display;
        display.insert("name", name);
        display.insert("x", qRound(input.value("x", live.value("logicalX")).toDouble()));
        display.insert("y", qRound(input.value("y", live.value("logicalY")).toDouble()));

        QString mode = input.value("mode").toString();
        if (mode.isEmpty())
            mode = live.value("mode").toString();
        if (mode.isEmpty())
            mode = QStringLiteral("preferred");
        display.insert("mode", mode);

        double scale = input.contains("scale") ? input.value("scale").toDouble()
                                               : live.value("scale", 1.0).toDouble();
        scale = qBound(0.5, scale, 4.0);

        int modeWidth = live.value("pixelW").toInt();
        int modeHeight = live.value("pixelH").toInt();
        static const QRegularExpression modeSize(QStringLiteral(R"(^\s*(\d+)x(\d+)@)"));
        const auto sizeMatch = modeSize.match(mode);
        if (sizeMatch.hasMatch()) {
            modeWidth = sizeMatch.captured(1).toInt();
            modeHeight = sizeMatch.captured(2).toInt();
        }
        if (modeWidth > 0 && modeHeight > 0)
            scale = cleanScale(scale, modeWidth, modeHeight);
        display.insert("scale", scale);
        display.insert("transform", qBound(0, input.value("transform", live.value("transform", 0)).toInt(), 7));

        int brightness = input.value("brightness", -1).toInt();
        if (brightness < 0 && live.value("brightness", -1).toInt() >= 0)
            brightness = live.value("brightness").toInt();
        display.insert("brightness", qBound(-1, brightness, 100));
        // A wallpaper recipe rides along unchanged; the Wallpapers class owns
        // rendering and applying it.
        if (input.contains("wallpaper"))
            display.insert("wallpaper", input.value("wallpaper"));
        result.append(display);
    }
    return result;
}

QString Backend::renderBlock(const QVariantList &displays, bool lua)
{
    QStringList lines;
    lines << (lua ? QStringLiteral("-- >>> arrange — written by Arrange. Move displays in the app, not here. >>>")
                  : QStringLiteral("# >>> arrange — written by Arrange. Move displays in the app, not here. >>>"));

    for (const QVariant &entry : displays) {
        const QVariantMap display = entry.toMap();
        const QString name = display.value("name").toString();
        if (name.isEmpty())
            continue;

        const QString mode = display.value("mode").toString();
        const int x = qRound(display.value("x", display.value("logicalX")).toDouble());
        const int y = qRound(display.value("y", display.value("logicalY")).toDouble());
        const QString scale = QString::number(display.value("scale", 1.0).toDouble(), 'g', 6);
        const int transform = display.value("transform").toInt();
        QString escaped = name;
        escaped.replace('\\', QStringLiteral("\\\\"));
        escaped.replace('"', QStringLiteral("\\\""));

        if (lua) {
            lines << QStringLiteral("hl.monitor({ output = \"%1\", mode = \"%2\", position = \"%3x%4\", scale = %5, transform = %6 })")
                         .arg(escaped, mode)
                         .arg(x)
                         .arg(y)
                         .arg(scale)
                         .arg(transform);
        } else {
            lines << QStringLiteral("monitor = %1, %2, %3x%4, %5, transform, %6")
                         .arg(name, mode)
                         .arg(x)
                         .arg(y)
                         .arg(scale)
                         .arg(transform);
        }
    }

    lines << (lua ? QStringLiteral("-- <<< arrange <<<") : QStringLiteral("# <<< arrange <<<"));
    return lines.join('\n') + '\n';
}

QString Backend::withoutBlock(const QString &content)
{
    static const QRegularExpression block(
        QStringLiteral(R"((?:^|\n)[ \t]*(?:--|#)[ \t]*>>>[ \t]*arrange\b.*?(?:--|#)[ \t]*<<<[ \t]*arrange[ \t]*<<<[ \t]*\n?)"),
        QRegularExpression::DotMatchesEverythingOption);
    QString cleaned = content;
    cleaned.remove(block);
    while (cleaned.endsWith("\n\n"))
        cleaned.chop(1);
    return cleaned;
}

bool Backend::apply(const QVariantList &layout)
{
    m_status.clear();
    m_warning = false;
    m_error.clear();
    emit statusChanged();
    emit changed();

    const bool ok = applyLayout(layout);
    emit statusChanged();
    return ok;
}

bool Backend::applyProfile(const QString &name)
{
    const QVariantMap profile = profileByName(name);
    if (profile.isEmpty()) {
        m_error = tr("There is no profile called %1.").arg(name);
        emit changed();
        return false;
    }

    m_status.clear();
    m_warning = false;
    m_error.clear();
    emit statusChanged();
    emit changed();

    const QVariantList layout = profile.value("displays").toList();
    if (!applyLayout(layout)) {
        emit statusChanged();
        return false;
    }

    for (const QVariant &entry : layout) {
        const QVariantMap display = entry.toMap();
        const int brightness = display.value("brightness", -1).toInt();
        if (brightness >= 0)
            setBrightness(display.value("name").toString(), brightness);
    }
    setTemperature(profile.value("temperature", 6500).toInt());

    QStringList missing;
    for (const QVariant &entry : layout) {
        const QString displayName = entry.toMap().value("name").toString();
        if (displayByName(displayName).isEmpty())
            missing.append(displayName);
    }

    QString message = tr("Applied %1.").arg(name);
    const QString path = configFile();
    if (!path.isEmpty() && !m_warning)
        message += QLatin1Char(' ') + tr("Saved to %1.").arg(QFileInfo(path).fileName());
    else if (!m_status.isEmpty())
        message += QLatin1Char(' ') + m_status;
    if (!missing.isEmpty()) {
        message += QLatin1Char(' ') + tr("Not connected: %1.").arg(missing.join(", "));
        m_warning = true;
    }
    m_status = message;
    emit statusChanged();
    return true;
}

bool Backend::applyLayout(const QVariantList &layout)
{
    QVariantList cleaned = normaliseLayout(layout);
    if (cleaned.isEmpty()) {
        m_error = tr("There are no displays to apply.");
        emit changed();
        return false;
    }

    if (m_options.dryRun) {
        for (const QVariant &entry : std::as_const(cleaned)) {
            const QVariantMap move = entry.toMap();
            for (int i = 0; i < m_displays.size(); ++i) {
                QVariantMap display = m_displays.at(i).toMap();
                if (display.value("name").toString() != move.value("name").toString())
                    continue;
                display.insert("logicalX", move.value("x").toInt());
                display.insert("logicalY", move.value("y").toInt());
                display.insert("mode", move.value("mode").toString());
                display.insert("scale", move.value("scale").toDouble());
                display.insert("transform", move.value("transform").toInt());
                m_displays[i] = display;
            }
        }
        detectActiveProfile();
        emit displaysChanged();
        m_status = tr("Demo layout applied. The real desktop was left alone.");
        emit statusChanged();
        return true;
    }

    for (const QVariant &entry : cleaned) {
        const QVariantMap move = entry.toMap();
        const QString name = move.value("name").toString();
        if (displayByName(name).isEmpty())
            continue;

        const QString expression = QStringLiteral(
                                       "hl.monitor({ output = \"%1\", mode = \"%2\", position = \"%3x%4\", scale = %5, transform = %6 })")
                                       .arg([&] {
                                           QString escaped = name;
                                           escaped.replace('\\', QStringLiteral("\\\\"));
                                           escaped.replace('"', QStringLiteral("\\\""));
                                           return escaped;
                                       }(),
                                           move.value("mode").toString())
                                       .arg(move.value("x").toInt())
                                       .arg(move.value("y").toInt())
                                       .arg(QString::number(move.value("scale").toDouble(), 'g', 6))
                                       .arg(move.value("transform").toInt());

        bool ok = false;
        const QByteArray output = runHyprctl({"eval", expression}, &ok);
        if (!ok || output.trimmed() != QByteArrayLiteral("ok")) {
            const QString failure = tr("Hyprland rejected the layout for %1: %2")
                                        .arg(name, QString::fromUtf8(output).trimmed());
            refresh();
            m_error = failure;
            emit changed();
            return false;
        }
    }

    refresh();

    if (!writeConfig(cleaned))
        return true;

    m_status = tr("Applied and saved to %1.").arg(QFileInfo(configFile()).fileName());
    m_warning = false;
    return true;
}

bool Backend::writeConfig(const QVariantList &layout)
{
    const QString path = configFile();
    if (path.isEmpty()) {
        m_status = tr("Applied for this session. No monitors.lua was found to save it in.");
        m_warning = true;
        return false;
    }

    QString content;
    QFile existing(path);
    if (existing.open(QIODevice::ReadOnly)) {
        content = QString::fromUtf8(existing.readAll());
        existing.close();
    }

    // Omarchy keeps .bak.<epoch> copies beside an edited config, so do the same
    // once per run, before the first write.
    if (!m_backedUp && QFileInfo::exists(path)) {
        const QString backup = path + ".bak." + QString::number(QDateTime::currentSecsSinceEpoch());
        QFile::copy(path, backup);
        m_backedUp = true;
    }

    QString cleaned = withoutBlock(content);
    if (!cleaned.isEmpty() && !cleaned.endsWith('\n'))
        cleaned += '\n';
    if (!cleaned.isEmpty())
        cleaned += '\n';
    cleaned += renderBlock(layout, path.endsWith(QLatin1String(".lua")));

    QSaveFile file(path);
    if (!file.open(QIODevice::WriteOnly) || file.write(cleaned.toUtf8()) < 0 || !file.commit()) {
        m_status = tr("Applied, but could not save %1: %2")
                       .arg(QFileInfo(path).fileName(), file.errorString());
        m_warning = true;
        return false;
    }
    return true;
}

// ---- Brightness (DDC/CI) -------------------------------------------------

void Backend::detectBrightnessBuses()
{
    if (m_busesDetected)
        return;

    bool ok = false;
    const QByteArray output = runTool(m_options.ddcutil,
                                      {"--skip-ddc-checks", "detect", "--brief"}, &ok, 8000);
    if (!ok)
        return;

    static const QRegularExpression busPattern(QStringLiteral(R"(/i2c-(\d+))"));
    static const QRegularExpression connectorPattern(QStringLiteral(R"(DRM[ _]connector:\s+card\d+-(.+))"));
    int bus = -1;
    for (const QByteArray &rawLine : output.split('\n')) {
        const QString line = QString::fromUtf8(rawLine);
        const auto busMatch = busPattern.match(line);
        if (busMatch.hasMatch()) {
            bus = busMatch.captured(1).toInt();
            continue;
        }
        const auto connectorMatch = connectorPattern.match(line);
        if (connectorMatch.hasMatch() && bus > 0) {
            Ddc &info = m_ddc[connectorMatch.captured(1).trimmed()];
            info.bus = bus;
        }
    }
    m_busesDetected = true;
}

bool Backend::readBrightness(const QString &name)
{
    m_ddc[name].tried = true;
    if (m_options.ddcutil.isEmpty())
        return false;

    if (!m_busesDetected || m_ddc.value(name).bus < 0) {
        // A monitor that arrived after the first probe is not in the cached
        // map yet, so look at the buses again.
        m_busesDetected = false;
        detectBrightnessBuses();
    }

    const int bus = m_ddc.value(name).bus;
    if (bus < 0) {
        m_ddc[name].percent = -2;
        return false;
    }

    bool ok = false;
    const QByteArray output =
        runTool(m_options.ddcutil,
                {"--bus", QString::number(bus), "--skip-ddc-checks", "getvcp", "10", "--brief"},
                &ok, 8000);
    if (!ok) {
        m_ddc[name].percent = -2;
        return false;
    }

    static const QRegularExpression valuePattern(QStringLiteral(R"(VCP\s+10\s+C\s+(\d+)\s+(\d+))"));
    const auto match = valuePattern.match(QString::fromUtf8(output));
    const int current = match.hasMatch() ? match.captured(1).toInt() : -1;
    const int maximum = match.hasMatch() ? match.captured(2).toInt() : 0;
    if (current < 0 || maximum <= 0) {
        m_ddc[name].percent = -2;
        return false;
    }

    m_ddc[name].maximum = maximum;
    m_ddc[name].percent = qRound(current * 100.0 / maximum);
    return true;
}

void Backend::probeBrightness()
{
    for (const QVariant &entry : std::as_const(m_displays)) {
        const QString name = entry.toMap().value("name").toString();
        if (name.isEmpty() || (m_ddc.contains(name) && m_ddc.value(name).tried))
            continue;
        readBrightness(name);
    }
}

void Backend::setBrightness(const QString &name, int percent)
{
    if (name.isEmpty())
        return;
    percent = qBound(0, percent, 100);

    if (m_options.dryRun) {
        noteBrightness(name, percent);
        return;
    }

    m_pendingBrightness.insert(name, percent);
    processBrightnessQueue();
}

void Backend::processBrightnessQueue()
{
    if (m_ddcProcess.state() != QProcess::NotRunning || m_pendingBrightness.isEmpty())
        return;

    auto it = m_pendingBrightness.begin();
    const QString name = it.key();
    const int percent = it.value();
    m_pendingBrightness.erase(it);

    if (m_options.ddcutil.isEmpty()) {
        processBrightnessQueue();
        return;
    }

    if (!m_ddc.contains(name) || m_ddc[name].maximum <= 0) {
        if (!readBrightness(name))
            m_ddc[name].maximum = 0;
    }

    Ddc &info = m_ddc[name];
    if (info.bus < 0 || info.maximum <= 0) {
        m_status = tr("Brightness is not available on %1.").arg(name);
        m_warning = true;
        emit statusChanged();
        processBrightnessQueue();
        return;
    }

    const int raw = qBound(0, qRound(percent * info.maximum / 100.0), info.maximum);
    m_ddcCurrentName = name;
    m_ddcCurrentPercent = percent;
    m_ddcProcess.start(m_options.ddcutil,
                       {"--bus", QString::number(info.bus), "--skip-ddc-checks", "setvcp", "10",
                        QString::number(raw)});
}

void Backend::finishBrightnessWrite()
{
    const QString name = m_ddcCurrentName;
    const int percent = m_ddcCurrentPercent;
    m_ddcCurrentName.clear();
    m_ddcCurrentPercent = -1;

    if (!name.isEmpty()) {
        const bool ok = m_ddcProcess.exitStatus() == QProcess::NormalExit
                        && m_ddcProcess.exitCode() == 0;
        if (ok) {
            m_ddc[name].percent = percent;
            noteBrightness(name, percent);
        } else {
            m_status = tr("Could not set the brightness of %1.").arg(name);
            m_warning = true;
            emit statusChanged();
        }
    }
    processBrightnessQueue();
}

void Backend::noteBrightness(const QString &name, int percent)
{
    for (int i = 0; i < m_displays.size(); ++i) {
        QVariantMap display = m_displays.at(i).toMap();
        if (display.value("name").toString() != name)
            continue;
        display.insert("brightness", percent);
        m_displays[i] = display;
        break;
    }
    if (m_ddc.contains(name))
        m_ddc[name].percent = percent;
    emit brightnessChanged(name, percent);
}

// ---- Profiles ------------------------------------------------------------

void Backend::loadProfiles()
{
    m_profiles.clear();
    QFile file(m_profilesDirectory + "/profiles.json");
    if (!file.open(QIODevice::ReadOnly))
        return;

    const QJsonDocument document = QJsonDocument::fromJson(file.readAll());
    if (!document.isObject())
        return;

    for (const QJsonValue &value : document.object().value("profiles").toArray()) {
        const QJsonObject object = value.toObject();
        const QString name = object.value("name").toString().trimmed();
        if (name.isEmpty())
            continue;

        QVariantList displays;
        for (const QJsonValue &displayValue : object.value("displays").toArray()) {
            const QJsonObject display = displayValue.toObject();
            const QString displayName = display.value("name").toString();
            if (displayName.isEmpty())
                continue;
            QVariantMap entry;
            entry.insert("name", displayName);
            entry.insert("x", display.value("x").toInt());
            entry.insert("y", display.value("y").toInt());
            entry.insert("mode", display.value("mode").toString());
            entry.insert("scale", display.value("scale").toDouble(1.0));
            entry.insert("transform", display.value("transform").toInt());
            entry.insert("brightness", display.value("brightness").toInt(-1));
            if (display.contains("wallpaper"))
                entry.insert("wallpaper", display.value("wallpaper").toObject().toVariantMap());
            displays.append(entry);
        }

        QVariantMap profile;
        profile.insert("name", name);
        profile.insert("displays", displays);
        profile.insert("temperature", qBound(2500, object.value("temperature").toInt(6500), 6500));
        m_profiles.append(profile);
    }
}

bool Backend::writeProfiles()
{
    if (m_profilesDirectory.isEmpty()) {
        m_status = tr("There is nowhere to save profiles.");
        m_warning = true;
        return false;
    }
    QDir().mkpath(m_profilesDirectory);

    const QString path = m_profilesDirectory + "/profiles.json";
    if (!m_profilesBackedUp && QFileInfo::exists(path)) {
        // One backup per run, before the first change, like the monitor config.
        QFile::copy(path, path + ".bak." + QString::number(QDateTime::currentSecsSinceEpoch()));
        m_profilesBackedUp = true;
    }

    QJsonArray profiles;
    for (const QVariant &entry : std::as_const(m_profiles))
        profiles.append(QJsonObject::fromVariantMap(entry.toMap()));

    QJsonObject root;
    root.insert("version", 1);
    root.insert("profiles", profiles);

    QSaveFile file(path);
    if (!file.open(QIODevice::WriteOnly)
        || file.write(QJsonDocument(root).toJson(QJsonDocument::Indented)) < 0 || !file.commit()) {
        m_status = tr("Could not save profiles: %1").arg(file.errorString());
        m_warning = true;
        return false;
    }
    return true;
}

QVariantMap Backend::profileByName(const QString &name) const
{
    for (const QVariant &entry : m_profiles) {
        const QVariantMap profile = entry.toMap();
        if (profile.value("name").toString() == name)
            return profile;
    }
    return {};
}

bool Backend::saveProfile(const QString &name, const QVariantList &layout, int temperature)
{
    const QString clean = name.trimmed();
    if (clean.isEmpty()) {
        m_error = tr("A profile needs a name.");
        emit changed();
        return false;
    }
    if (clean.size() > 48) {
        m_error = tr("A profile name can be at most 48 characters.");
        emit changed();
        return false;
    }

    const QVariantList displays = normaliseLayout(layout);
    if (displays.isEmpty()) {
        m_error = tr("There are no displays to save.");
        emit changed();
        return false;
    }

    QVariantMap profile;
    profile.insert("name", clean);
    profile.insert("displays", displays);
    profile.insert("temperature", qBound(2500, temperature, 6500));

    bool replaced = false;
    for (int i = 0; i < m_profiles.size(); ++i) {
        if (m_profiles.at(i).toMap().value("name").toString() != clean)
            continue;
        m_profiles[i] = profile;
        replaced = true;
        break;
    }
    if (!replaced)
        m_profiles.append(profile);

    if (!writeProfiles()) {
        emit statusChanged();
        return false;
    }

    m_error.clear();
    m_warning = false;
    detectActiveProfile();
    m_status = replaced ? tr("Updated profile %1.").arg(clean)
                        : tr("Saved profile %1.").arg(clean);
    emit profilesChanged();
    emit statusChanged();
    emit changed();
    return true;
}

bool Backend::deleteProfile(const QString &name)
{
    for (int i = 0; i < m_profiles.size(); ++i) {
        if (m_profiles.at(i).toMap().value("name").toString() != name)
            continue;
        m_profiles.removeAt(i);
        if (!writeProfiles()) {
            emit statusChanged();
            return false;
        }
        if (m_activeProfile == name)
            setActiveProfile(QString());
        m_status = tr("Deleted profile %1.").arg(name);
        m_warning = false;
        emit profilesChanged();
        emit statusChanged();
        return true;
    }

    m_error = tr("There is no profile called %1.").arg(name);
    emit changed();
    return false;
}

void Backend::detectActiveProfile()
{
    QString match;
    for (const QVariant &entry : std::as_const(m_profiles)) {
        const QVariantMap profile = entry.toMap();
        const QVariantList displays = profile.value("displays").toList();
        if (displays.size() != m_displays.size())
            continue;

        bool same = true;
        for (const QVariant &displayEntry : displays) {
            const QVariantMap saved = displayEntry.toMap();
            const QVariantMap live = displayByName(saved.value("name").toString());
            if (live.isEmpty() || saved.value("x").toInt() != live.value("logicalX").toInt()
                || saved.value("y").toInt() != live.value("logicalY").toInt()
                || saved.value("mode").toString() != live.value("mode").toString()
                || !closeEnough(saved.value("scale").toDouble(),
                                live.value("scale").toDouble())
                || saved.value("transform").toInt() != live.value("transform").toInt()) {
                same = false;
                break;
            }
        }
        if (same) {
            match = profile.value("name").toString();
            break;
        }
    }
    setActiveProfile(match);
}

void Backend::setActiveProfile(const QString &name)
{
    if (m_activeProfile == name)
        return;
    m_activeProfile = name;
    emit activeProfileChanged();
}

// ---- Warmth (hyprsunset) -------------------------------------------------

void Backend::readWarmth()
{
    int kelvin = 6500;
    QFile file(m_profilesDirectory + "/warmth");
    if (file.open(QIODevice::ReadOnly)) {
        const int stored = file.readAll().trimmed().toInt();
        if (stored >= 2500 && stored <= 6500)
            kelvin = stored >= 6400 ? 6500 : stored;
    }

    // Without a running hyprsunset no tint is applied, whatever the last state
    // file says, so report neutral instead of a warmth that is not on screen.
    if (!m_options.dryRun) {
        bool ok = false;
        runHyprctl({"hyprsunset", "temperature"}, &ok);
        if (!ok)
            kelvin = 6500;
    }

    if (kelvin != m_temperature) {
        m_temperature = kelvin;
        emit temperatureChanged();
    }
}

void Backend::watchWarmth()
{
    // The bar widget changes the same state file. Follow it so a profile saved
    // from this window records the warmth that is actually on screen.
    auto arm = [this] {
        const QString path = m_profilesDirectory + "/warmth";
        const auto files = m_warmthWatcher.files();
        if (files.contains(path))
            m_warmthWatcher.removePath(path);
        if (QFileInfo::exists(path))
            m_warmthWatcher.addPath(path);
        const auto directories = m_warmthWatcher.directories();
        if (!directories.contains(m_profilesDirectory)
            && QFileInfo::exists(m_profilesDirectory))
            m_warmthWatcher.addPath(m_profilesDirectory);
    };

    connect(&m_warmthWatcher, &QFileSystemWatcher::fileChanged, this, [this, arm] {
        arm();
        readWarmth();
    });
    connect(&m_warmthWatcher, &QFileSystemWatcher::directoryChanged, this, [this, arm] {
        arm();
        readWarmth();
    });
    arm();
}

void Backend::writeWarmth(int kelvin)
{
    if (m_profilesDirectory.isEmpty())
        return;
    QDir().mkpath(m_profilesDirectory);
    QSaveFile file(m_profilesDirectory + "/warmth");
    if (!file.open(QIODevice::WriteOnly))
        return;
    file.write(QString::number(kelvin).toUtf8());
    file.commit();
}

void Backend::setTemperature(int kelvin)
{
    kelvin = qBound(2500, (kelvin / 100) * 100, 6500);
    if (kelvin > 6400)
        kelvin = 6500;
    m_temperatureTarget = kelvin;
    if (kelvin != m_temperature) {
        m_temperature = kelvin;
        emit temperatureChanged();
    }
    if (m_options.dryRun) {
        writeWarmth(kelvin);
        return;
    }
    m_sunsetDebounce.start();
}

bool Backend::prepareWindow()
{
    if (m_options.dryRun || m_options.hyprctl.isEmpty())
        return false;

    bool ok = false;
    const QByteArray json = runHyprctl({"clients", "-j"}, &ok);
    if (!ok)
        return false;
    const QJsonDocument document = QJsonDocument::fromJson(json);
    if (!document.isArray())
        return false;

    bool found = false;
    bool floating = false;
    int width = 0;
    for (const QJsonValue &value : document.array()) {
        const QJsonObject client = value.toObject();
        if (client.value("class").toString() != QLatin1String("arrange"))
            continue;
        found = true;
        floating = client.value("floating").toBool();
        const QJsonArray size = client.value("size").toArray();
        if (!size.isEmpty())
            width = size.at(0).toInt();
        break;
    }

    if (!found)
        return false;

    // Omarchy fades every window a little; a busy page behind this one makes
    // the labels hard to read, so keep Arrange itself opaque for this run.
    bool opaque = false;
    runHyprctl({"dispatch",
                "hl.dsp.window.set_prop({ window = \"class:arrange\", prop = \"opacity\", "
                "value = \"1\" })"},
               &opaque);

    // A tiled column narrower than this cannot hold the canvas and inspector.
    if (floating || width >= 860)
        return true;

    bool toggled = false;
    runHyprctl({"dispatch", "hl.dsp.window.float({ window = \"class:arrange\" })"}, &toggled);
    if (!toggled)
        return true;

    // A floating window can be sized through the compositor; Wayland ignores a
    // client's own resize request here, so ask Hyprland for the room the
    // interface was designed for, then put it in the middle of the screen.
    bool resized = false;
    runHyprctl({"dispatch",
                "hl.dsp.window.resize({ x = 1080, y = 720, relative = false, "
                "window = \"class:arrange\" })"},
               &resized);
    bool centered = false;
    runHyprctl({"dispatch", "hl.dsp.window.center({ window = \"class:arrange\" })"}, &centered);
    return true;
}

void Backend::applyTemperature()
{
    const int target = m_temperatureTarget;
    if (target >= 6500) {
        bool ok = false;
        runHyprctl({"hyprsunset", "identity"}, &ok);
        writeWarmth(6500);
        return;
    }

    bool ok = false;
    runHyprctl({"hyprsunset", "temperature", QString::number(target)}, &ok);
    if (ok) {
        writeWarmth(target);
        m_sunsetAttempts = 0;
        // A hyprsunset that has only just started applies its own profile at
        // the end of startup, which can land after this call. Resend once.
        QTimer::singleShot(600, this, [this, target] {
            if (m_temperatureTarget != target || m_options.dryRun)
                return;
            bool again = false;
            runHyprctl({"hyprsunset", "temperature", QString::number(target)}, &again);
        });
        return;
    }

    if (m_sunsetAttempts == 0) {
        const QString uwsm = QStandardPaths::findExecutable("uwsm-app");
        if (!uwsm.isEmpty())
            QProcess::startDetached(uwsm, {"--", "hyprsunset"});
        else
            QProcess::startDetached(QStringLiteral("hyprsunset"), {});
    }
    ++m_sunsetAttempts;
    if (!m_sunsetPoll.isActive())
        m_sunsetPoll.start();
}

void Backend::pollForSunset()
{
    const int target = m_temperatureTarget;
    if (target >= 6500) {
        m_sunsetPoll.stop();
        m_sunsetAttempts = 0;
        return;
    }

    bool ok = false;
    runHyprctl({"hyprsunset", "temperature", QString::number(target)}, &ok);
    if (ok) {
        m_sunsetPoll.stop();
        m_sunsetAttempts = 0;
        writeWarmth(target);
        return;
    }

    if (++m_sunsetAttempts > 16) {
        m_sunsetPoll.stop();
        m_sunsetAttempts = 0;
        m_temperature = 6500;
        m_temperatureTarget = 6500;
        writeWarmth(6500);
        m_status = tr("Could not start hyprsunset, so the warmth was not applied.");
        m_warning = true;
        emit temperatureChanged();
        emit statusChanged();
    }
}

// ---- Hyprland events -----------------------------------------------------

void Backend::watchHyprland()
{
    if (m_options.dryRun)
        return;

    const QString signature = qEnvironmentVariable("HYPRLAND_INSTANCE_SIGNATURE");
    const QString runtime = qEnvironmentVariable("XDG_RUNTIME_DIR");
    if (signature.isEmpty() || runtime.isEmpty())
        return;

    m_socket = new QLocalSocket(this);
    connect(m_socket, &QLocalSocket::readyRead, this, [this] {
        while (m_socket->canReadLine()) {
            const QByteArray line = m_socket->readLine();
            if (line.startsWith("monitoradded") || line.startsWith("monitorremoved")
                || line.startsWith("monitorlayout") || line.startsWith("configreloaded"))
                m_refreshDebounce.start();
        }
    });
    m_socket->connectToServer(runtime + "/hypr/" + signature + "/.socket2.sock");
}
