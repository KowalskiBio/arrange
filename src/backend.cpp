#include "backend.h"

#include <QDateTime>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QLocalSocket>
#include <QProcess>
#include <QRegularExpression>
#include <QSaveFile>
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

} // namespace

Backend::Backend(const QString &hyprctl, const QString &configDirectory, const QString &fixture,
                 bool dryRun, QObject *parent)
    : QObject(parent),
      m_hyprctl(hyprctl.isEmpty() ? QStandardPaths::findExecutable("hyprctl") : hyprctl),
      m_configDirectory(configDirectory.isEmpty()
                            ? QStandardPaths::writableLocation(QStandardPaths::ConfigLocation) + "/hypr"
                            : configDirectory),
      m_fixture(fixture),
      m_dryRun(dryRun)
{
    m_refreshDebounce.setSingleShot(true);
    m_refreshDebounce.setInterval(250);
    connect(&m_refreshDebounce, &QTimer::timeout, this, &Backend::refresh);
    watchHyprland();
}

QString Backend::configPath() const
{
    const QString lua = m_configDirectory + "/monitors.lua";
    if (QFileInfo::exists(lua))
        return lua;
    const QString conf = m_configDirectory + "/monitors.conf";
    if (QFileInfo::exists(conf))
        return conf;
    return {};
}

QByteArray Backend::run(const QStringList &arguments, bool *ok) const
{
    *ok = false;
    if (m_hyprctl.isEmpty()) {
        return {};
    }

    QProcess process;
    process.start(m_hyprctl, arguments);
    if (!process.waitForStarted(3000)) {
        return {};
    }
    if (!process.waitForFinished(5000)) {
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

bool Backend::refresh()
{
    if (m_fixture.isEmpty() && m_hyprctl.isEmpty()) {
        m_error = tr("hyprctl is not installed, so there are no displays to arrange.");
        emit changed();
        return false;
    }

    QByteArray json;
    if (!m_fixture.isEmpty()) {
        QFile file(m_fixture);
        if (!file.open(QIODevice::ReadOnly)) {
            m_error = tr("Could not read the monitor fixture %1.").arg(m_fixture);
            emit changed();
            return false;
        }
        json = file.readAll();
    } else {
        bool ok = false;
        json = run({"monitors", "all", "-j"}, &ok);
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
        const double pixelW = rotated ? pixelHeight : pixelWidth;
        const double pixelH = rotated ? pixelWidth : pixelHeight;
        const double refreshRate = object.value("refreshRate").toDouble();

        QVariantMap display;
        display.insert("name", name);
        display.insert("description", object.value("description").toString());
        display.insert("make", object.value("make").toString());
        display.insert("modelName", object.value("model").toString());
        display.insert("logicalX", object.value("x").toInt());
        display.insert("logicalY", object.value("y").toInt());
        display.insert("logicalW", qRound(pixelW / screenScale));
        display.insert("logicalH", qRound(pixelH / screenScale));
        display.insert("pixelW", pixelWidth);
        display.insert("pixelH", pixelHeight);
        display.insert("scale", screenScale);
        display.insert("transform", transform);
        display.insert("refresh", refreshRate);
        display.insert("focused", object.value("focused").toBool());
        display.insert("mode", modeFor(object.value("availableModes").toArray(), pixelWidth,
                                       pixelHeight, refreshRate));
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

    // Nothing came back from a session that should have at least one output.
    if (displays.isEmpty()) {
        m_displays = displays;
        emit displaysChanged();
        return true;
    }

    m_displays = displays;
    emit displaysChanged();
    return true;
}

QString Backend::luaString(const QString &value) const
{
    QString escaped = value;
    escaped.replace('\\', QStringLiteral("\\\\"));
    escaped.replace('"', QStringLiteral("\\\""));
    escaped.replace('\n', QStringLiteral("\\n"));
    return escaped;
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
        const int x = qRound(display.value("logicalX").toDouble());
        const int y = qRound(display.value("logicalY").toDouble());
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
    if (layout.isEmpty()) {
        m_status = tr("Nothing to apply.");
        m_warning = false;
        emit statusChanged();
        return false;
    }

    m_status.clear();
    m_warning = false;
    m_error.clear();
    emit statusChanged();
    emit changed();

    if (!m_dryRun) {
        // One eval per display, in the order the user arranged them. A rejected
        // rule leaves the display where it was, so report it and stop instead of
        // saving a layout the compositor does not run.
        for (const QVariant &entry : layout) {
            const QVariantMap move = entry.toMap();
            const QString name = move.value("name").toString();
            QVariantMap found;
            for (const QVariant &candidate : m_displays) {
                const QVariantMap display = candidate.toMap();
                if (display.value("name").toString() == name) {
                    found = display;
                    break;
                }
            }
            if (found.isEmpty())
                continue;

            const QString expression = QStringLiteral(
                                           "hl.monitor({ output = \"%1\", mode = \"%2\", position = \"%3x%4\", scale = %5, transform = %6 })")
                                           .arg(luaString(name), found.value("mode").toString())
                                           .arg(qRound(move.value("x").toDouble()))
                                           .arg(qRound(move.value("y").toDouble()))
                                           .arg(QString::number(found.value("scale").toDouble(), 'g', 6))
                                           .arg(found.value("transform").toInt());

            bool ok = false;
            const QByteArray output = run({"eval", expression}, &ok);
            if (!ok || output.trimmed() != QByteArrayLiteral("ok")) {
                const QString failure = tr("Hyprland rejected the layout for %1: %2")
                                            .arg(name, QString::fromUtf8(output).trimmed());
                // Re-read what Hyprland actually has, then report: refresh()
                // clears stale errors, including one set just before it.
                refresh();
                m_error = failure;
                emit changed();
                return false;
            }
        }
    } else {
        // Demo/test mode: move the rectangles without touching the desktop.
        for (const QVariant &entry : layout) {
            const QVariantMap move = entry.toMap();
            for (int i = 0; i < m_displays.size(); ++i) {
                QVariantMap display = m_displays.at(i).toMap();
                if (display.value("name").toString() != move.value("name").toString())
                    continue;
                display.insert("logicalX", qRound(move.value("x").toDouble()));
                display.insert("logicalY", qRound(move.value("y").toDouble()));
                m_displays[i] = display;
            }
        }
        emit displaysChanged();
        m_status = tr("Demo layout applied. The real desktop was left alone.");
        emit statusChanged();
        return true;
    }

    refresh();

    if (!writeConfig(layout)) {
        // writeConfig left the reason in m_status.
        emit statusChanged();
        return true;
    }

    m_status = tr("Applied and saved to %1.").arg(QFileInfo(configPath()).fileName());
    m_warning = false;
    emit statusChanged();
    return true;
}

bool Backend::writeConfig(const QVariantList &layout)
{
    const QString path = configPath();
    if (path.isEmpty()) {
        m_status = tr("Applied for this session. No monitors.lua was found to save it in.");
        m_warning = true;
        return false;
    }

    QVariantList saved = m_displays;
    for (const QVariant &entry : layout) {
        const QVariantMap move = entry.toMap();
        for (int i = 0; i < saved.size(); ++i) {
            QVariantMap display = saved.at(i).toMap();
            if (display.value("name").toString() != move.value("name").toString())
                continue;
            // Hyprland may have rounded a position; the requested one is what
            // the user saw, and the two agree once rounded.
            display.insert("logicalX", qRound(move.value("x").toDouble()));
            display.insert("logicalY", qRound(move.value("y").toDouble()));
            saved[i] = display;
        }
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
    cleaned += renderBlock(saved, path.endsWith(QLatin1String(".lua")));

    QSaveFile file(path);
    if (!file.open(QIODevice::WriteOnly) || file.write(cleaned.toUtf8()) < 0 || !file.commit()) {
        m_status = tr("Applied, but could not save %1: %2")
                       .arg(QFileInfo(path).fileName(), file.errorString());
        m_warning = true;
        return false;
    }
    return true;
}

void Backend::watchHyprland()
{
    if (m_dryRun)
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
