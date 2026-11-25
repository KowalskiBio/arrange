// arrange — per-display wallpapers, applied through the Omarchy shell's
// monitor-backgrounds.json.
#include "wallpapers.h"

#include <QCryptographicHash>
#include <QDBusConnection>
#include <QDBusInterface>
#include <QDBusMessage>
#include <QDBusObjectPath>
#include <QDBusPendingCall>
#include <QDBusPendingCallWatcher>
#include <QDBusPendingReply>
#include <QDateTime>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QImageReader>
#include <QImageWriter>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QPainter>
#include <QSaveFile>
#include <QThreadPool>
#include <QTransform>
#include <algorithm>

namespace {

// The shell reads these formats as stills; owe owns moving wallpapers, and a
// per-display override is a still by definition.
QStringList imageSuffixes()
{
    return {QStringLiteral("jpg"), QStringLiteral("jpeg"), QStringLiteral("png"),
            QStringLiteral("webp"), QStringLiteral("bmp")};
}

QRectF clampedCrop(const QVariantMap &spec)
{
    return QRectF(qBound(0.0, spec.value("cropX", 0.0).toDouble(), 1.0),
                  qBound(0.0, spec.value("cropY", 0.0).toDouble(), 1.0),
                  qBound(0.02, spec.value("cropW", 1.0).toDouble(), 1.0),
                  qBound(0.02, spec.value("cropH", 1.0).toDouble(), 1.0));
}

QString sanitized(const QString &name)
{
    QString clean = name;
    for (const QChar &character : name)
        if (!character.isLetterOrNumber() && character != QLatin1Char('-')
            && character != QLatin1Char('_'))
            clean.replace(character, QLatin1Char('_'));
    if (clean.isEmpty())
        clean = QStringLiteral("display");
    return clean.left(32);
}

} // namespace

QImage WallpaperPreviewProvider::requestImage(const QString &id, QSize *size,
                                              const QSize &requestedSize)
{
    const QVariantMap spec = QJsonDocument::fromJson(
                                 QByteArray::fromBase64(id.toUtf8())).object().toVariantMap();
    const QSize target = requestedSize.width() > 0 && requestedSize.height() > 0
                             ? requestedSize : QSize(480, 480);

    QImageReader reader(spec.value("source").toString());
    reader.setAutoTransform(true); // phone photos carry an EXIF turn
    // Decode small: the preview never benefits from more than a couple of
    // times its own pixels, and a 24-megapixel original would stall the
    // interface otherwise.
    const QSize native = reader.size();
    if (native.width() > 0 && native.height() > 0) {
        const int cap = qMax(target.width(), target.height()) * 4;
        const double shrink = qMin(1.0, cap / double(qMax(native.width(), native.height())));
        if (shrink < 1.0)
            reader.setScaledSize(QSize(qRound(native.width() * shrink),
                                       qRound(native.height() * shrink)));
    }
    QImage source = reader.read();
    QImage result;
    if (source.isNull()) {
        result = QImage(target, QImage::Format_RGB32);
        result.fill(QColor(20, 22, 26));
    } else {
        const QRectF crop(qBound(0.0, spec.value("cropX", 0.0).toDouble(), 1.0),
                          qBound(0.0, spec.value("cropY", 0.0).toDouble(), 1.0),
                          qBound(0.02, spec.value("cropW", 1.0).toDouble(), 1.0),
                          qBound(0.02, spec.value("cropH", 1.0).toDouble(), 1.0));
        const int rotation = Wallpapers::resolveRotation(
            spec.value("rotation", -1).toInt(), crop.size().toSize(), target);
        result = Wallpapers::render(source, crop, spec.value("fit", "fill").toString(),
                                    spec.value("zoom", 1.0).toDouble(), rotation, target);
    }
    *size = result.size();
    return result;
}

Wallpapers::Wallpapers(const Options &options, QObject *parent)
    : QObject(parent), m_options(options)
{
    m_options.cacheDirectory = QDir(m_options.cacheDirectory).absolutePath();
    loadRecipes();
}

QVariantMap Wallpapers::currentMap() const
{
    return readMap(m_options.mapPath);
}

QVariantMap Wallpapers::recipeFor(const QString &display) const
{
    return m_recipes.value(display).toMap();
}

// Recipes live beside the profiles: a wallpaper choice is settings, not
// cache, and a saved profile should be able to name it verbatim.
void Wallpapers::loadRecipes()
{
    m_recipes.clear();
    QFile file(m_options.recipesPath);
    if (!file.open(QIODevice::ReadOnly))
        return;
    const QJsonDocument document = QJsonDocument::fromJson(file.readAll());
    if (!document.isObject())
        return;
    const QJsonObject object = document.object();
    for (auto it = object.begin(); it != object.end(); ++it)
        m_recipes.insert(it.key(), it.value().toObject().toVariantMap());
}

void Wallpapers::storeRecipes()
{
    QDir().mkpath(QFileInfo(m_options.recipesPath).absolutePath());
    QJsonObject object;
    for (auto it = m_recipes.begin(); it != m_recipes.end(); ++it)
        object.insert(it.key(), QJsonObject::fromVariantMap(it.value().toMap()));
    QSaveFile file(m_options.recipesPath);
    if (!file.open(QIODevice::WriteOnly)
        || file.write(QJsonDocument(object).toJson(QJsonDocument::Indented)) < 0 || !file.commit()) {
        emit note(tr("Could not save the wallpaper settings."), true);
        return;
    }
}

QString Wallpapers::currentFor(const QString &display) const
{
    return currentMap().value(display).toString();
}

QString Wallpapers::themeBackground() const
{
    return QFile::symLinkTarget(m_options.backgroundLink);
}

QVariantMap Wallpapers::readMap(const QString &path)
{
    QFile file(path);
    if (!file.open(QIODevice::ReadOnly))
        return {};
    const QJsonDocument document = QJsonDocument::fromJson(file.readAll());
    if (!document.isObject())
        return {};
    QVariantMap map;
    const QJsonObject object = document.object();
    for (auto it = object.begin(); it != object.end(); ++it)
        map.insert(it.key(), it.value().toVariant());
    return map;
}

bool Wallpapers::writeMap(const QString &path, const QVariantMap &map)
{
    QDir().mkpath(QFileInfo(path).absolutePath());
    QJsonObject object;
    for (auto it = map.begin(); it != map.end(); ++it)
        object.insert(it.key(), QJsonValue::fromVariant(it.value()));

    // The shell watches this file, and its watch dies when a writer swaps the
    // file out by rename — so write in place. A torn write only degrades to
    // the theme background, and one backup per run covers the rest.
    if (!m_mapBackedUp && QFileInfo::exists(path)) {
        QFile::copy(path, path + ".bak." + QString::number(QDateTime::currentSecsSinceEpoch()));
        m_mapBackedUp = true;
    }
    QFile file(path);
    if (!file.open(QIODevice::WriteOnly | QIODevice::Truncate)
        || file.write(QJsonDocument(object).toJson(QJsonDocument::Indented)) < 0)
        return false;
    return true;
}

int Wallpapers::resolveRotation(int requested, const QSize &cropSize, const QSize &target)
{
    if (requested >= 0)
        return requested;
    // Follow the display: a quarter-turn monitor wants the picture's long side
    // turned with it, so a landscape trim fills a portrait screen.
    const bool sourceLandscape = cropSize.width() >= cropSize.height();
    const bool targetLandscape = target.width() >= target.height();
    return sourceLandscape != targetLandscape ? 90 : 0;
}

QImage Wallpapers::render(const QImage &source, const QRectF &crop, const QString &fit,
                          double zoom, int rotation, const QSize &target)
{
    if (source.isNull() || target.isEmpty())
        return {};

    // The trim is given in fractions of the source, so a recipe keeps its
    // meaning when a file with the same shape replaces the original.
    const qreal x = qBound(0.0, crop.x(), 1.0);
    const qreal y = qBound(0.0, crop.y(), 1.0);
    const qreal w = qBound(0.02, crop.width(), 1.0 - x);
    const qreal h = qBound(0.02, crop.height(), 1.0 - y);
    QRect region(qRound(x * source.width()), qRound(y * source.height()),
                 qMax(2, qRound(w * source.width())), qMax(2, qRound(h * source.height())));
    region = region.intersected(source.rect());
    QImage piece = source.copy(region);

    if (rotation % 360 != 0) {
        QTransform turn;
        turn.rotate(rotation % 360);
        piece = piece.transformed(turn, Qt::SmoothTransformation);
    }
    if (piece.isNull())
        return {};

    const double fraction = qBound(1.0, zoom, 4.0);
    QImage result(target, QImage::Format_RGB32);

    if (fit == QLatin1String("stretch")) {
        result.fill(Qt::black);
        QImage stretched = piece.scaled(target, Qt::IgnoreAspectRatio, Qt::SmoothTransformation);
        QPainter painter(&result);
        painter.drawImage(0, 0, stretched);
        painter.end();
        return result;
    }

    if (fit == QLatin1String("fit")) {
        result.fill(Qt::black);
        QImage inside = piece.scaled(target, Qt::KeepAspectRatio, Qt::SmoothTransformation);
        QPainter painter(&result);
        painter.drawImage((target.width() - inside.width()) / 2,
                          (target.height() - inside.height()) / 2, inside);
        painter.end();
        return result;
    }

    // Fill: cover the display and keep the middle, with the zoom deciding how
    // much of the surroundings is cropped away. The grown size rounds up so it
    // always covers the target even after rounding.
    const double cover = qMax(double(target.width()) / piece.width(),
                              double(target.height()) / piece.height());
    const double factor = cover * fraction;
    const QSize grown(int(std::ceil(piece.width() * factor)),
                      int(std::ceil(piece.height() * factor)));
    QImage covering = piece.scaled(grown, Qt::IgnoreAspectRatio, Qt::SmoothTransformation);
    const int left = (covering.width() - target.width()) / 2;
    const int top = (covering.height() - target.height()) / 2;
    return covering.copy(qBound(0, left, qMax(0, covering.width() - target.width())),
                         qBound(0, top, qMax(0, covering.height() - target.height())),
                         target.width(), target.height());
}

QString Wallpapers::cacheName(const QVariantMap &spec)
{
    const QFileInfo source(spec.value("source").toString());
    QStringList parts{source.absoluteFilePath(),
                      QString::number(source.lastModified().toSecsSinceEpoch()),
                      QString::number(spec.value("cropX", 0.0).toDouble(), 'g', 6),
                      QString::number(spec.value("cropY", 0.0).toDouble(), 'g', 6),
                      QString::number(spec.value("cropW", 1.0).toDouble(), 'g', 6),
                      QString::number(spec.value("cropH", 1.0).toDouble(), 'g', 6),
                      spec.value("fit", "fill").toString(),
                      QString::number(spec.value("zoom", 1.0).toDouble(), 'g', 4),
                      QString::number(spec.value("rotation", -1).toInt()),
                      QString::number(spec.value("width", 0).toInt()),
                      QString::number(spec.value("height", 0).toInt())};
    const QString seed = parts.join('|');
    const QString digest = QString::fromLatin1(
        QCryptographicHash::hash(seed.toUtf8(), QCryptographicHash::Sha1).toHex().left(12));
    return sanitized(spec.value("name").toString()) + "-" + digest + ".jpg";
}

// ---- Rendering and applying ----------------------------------------------

void Wallpapers::apply(const QVariantMap &spec)
{
    if (m_busy) {
        // One edit runs at a time; a newer request replaces the waiting one,
        // so dragging a trim rect does not queue a dozen renders.
        m_pending = spec;
        return;
    }

    const QString display = spec.value("name").toString();
    const QString source = spec.value("source").toString();
    const QSize target(qMax(1, spec.value("width", 0).toInt()),
                       qMax(1, spec.value("height", 0).toInt()));
    QString problem;
    if (display.isEmpty())
        problem = tr("No display was picked.");
    else if (source.isEmpty() || !QFileInfo::exists(source))
        problem = tr("The wallpaper file could not be read.");
    else if (target.isEmpty())
        problem = tr("The display size is unknown.");
    if (!problem.isEmpty()) {
        emit applied(display, QString(), problem);
        return;
    }

    const QString cache = m_options.cacheDirectory + "/" + cacheName(spec);
    QDir().mkpath(m_options.cacheDirectory);

    // The same recipe always names the same file, so reapplying a profile or
    // reopening the app costs nothing.
    if (QFileInfo::exists(cache)) {
        finishJob(display, spec, cache, {});
        return;
    }

    m_busy = true;
    emit busyChanged();

    const qint64 generation = ++m_generation;
    const QString fit = spec.value("fit", "fill").toString();
    const double zoom = spec.value("zoom", 1.0).toDouble();
    const int requested = spec.value("rotation", -1).toInt();

    // Decoding a 6K photo and resampling it costs a second or two, which the
    // interface should not pay. A stale answer is dropped when a newer edit
    // has taken its place.
    QThreadPool::globalInstance()->start([this, generation, spec, display, source, fit, zoom,
                                          requested, target, cache]() {
        QImageReader reader(source);
        reader.setAutoTransform(true); // phone photos carry an EXIF turn
        const QImage sourceImage = reader.read();
        QString error;
        QImage rendered;
        if (sourceImage.isNull()) {
            error = tr("The wallpaper file could not be read.");
        } else {
            const QRectF crop = clampedCrop(spec);
            const int rotation = resolveRotation(requested, crop.size().toSize(), target);
            rendered = render(sourceImage, crop, fit, zoom, rotation, target);
            if (rendered.isNull()) {
                error = tr("The wallpaper could not be rendered.");
            } else {
                QDir().mkpath(QFileInfo(cache).absolutePath());
                QImageWriter writer(cache, "jpg");
                writer.setQuality(92);
                if (!writer.write(rendered))
                    error = tr("Could not save the wallpaper: %1").arg(writer.errorString());
            }
        }

        QMetaObject::invokeMethod(this, [this, generation, display, spec, cache, error] {
            if (generation != m_generation)
                return; // superseded while running
            m_busy = false;
            emit busyChanged();
            finishJob(display, spec, cache, error);
            if (!m_pending.isEmpty() && !m_busy) {
                const QVariantMap next = m_pending;
                m_pending.clear();
                apply(next);
            }
        }, Qt::QueuedConnection);
    });
}

void Wallpapers::finishJob(const QString &display, const QVariantMap &spec,
                           const QString &cache, const QString &error)
{
    Q_UNUSED(spec);
    if (!error.isEmpty()) {
        emit applied(display, QString(), error);
        return;
    }

    QVariantMap map = currentMap();
    map.insert(display, cache);
    if (!m_options.dryRun && !writeMap(m_options.mapPath, map)) {
        emit applied(display, QString(), tr("Could not write %1.").arg(m_options.mapPath));
        return;
    }
    m_recipes.insert(display, spec);
    if (!m_options.dryRun)
        storeRecipes();
    emit applied(display, cache, QString());
}

void Wallpapers::clear(const QString &display)
{
    if (display.isEmpty())
        return;
    QVariantMap map = currentMap();
    if (!map.contains(display)) {
        m_recipes.remove(display);
        if (!m_options.dryRun)
            storeRecipes();
        emit applied(display, QString(), QString());
        return;
    }
    map.remove(display);
    const bool written = writeMap(m_options.mapPath, map);
    if (!m_options.dryRun && !written) {
        emit applied(display, QString(), tr("Could not write %1.").arg(m_options.mapPath));
        return;
    }
    m_recipes.remove(display);
    if (!m_options.dryRun)
        storeRecipes();
    emit applied(display, QString(), QString());
}

// ---- Importing picked wallpapers into Omarchy's wallpaper folder ----------

// The theme name file carries one line; anything odd falls back to the
// theme's own backgrounds folder as the destination.
QString Wallpapers::userWallpaperFolder() const
{
    if (m_options.userBackgrounds.isEmpty())
        return m_options.themeBackgrounds;
    QString name;
    QFile file(m_options.themeNamePath);
    if (file.open(QIODevice::ReadOnly))
        name = QString::fromUtf8(file.readLine()).trimmed();
    static const QRegularExpression safe(QStringLiteral("^[A-Za-z0-9][A-Za-z0-9 _-]{0,63}$"));
    if (!safe.match(name).hasMatch())
        return m_options.themeBackgrounds;
    return QDir(m_options.userBackgrounds).filePath(name);
}

QString Wallpapers::importWallpaper(const QString &path)
{
    const QFileInfo source(path);
    if (!source.isFile())
        return QString();
    if (!imageSuffixes().contains(source.suffix().toLower())) {
        emit note(tr("Only jpg, png, webp and bmp pictures can be added."), true);
        return QString();
    }
    if (m_options.dryRun)
        return source.absoluteFilePath(); // nothing written in a demo

    QDir folder(userWallpaperFolder());
    folder.mkpath(".");
    QString name = source.fileName();
    QString destination = folder.filePath(name);
    if (QFileInfo::exists(destination)) {
        if (QFileInfo(destination).size() == source.size())
            return destination; // the same picture is already in the folder
        // A different picture under the same name gets a numbered copy.
        const QString base = source.completeBaseName();
        const QString suffix = source.suffix();
        for (int i = 2;; ++i) {
            destination = folder.filePath(base + "-" + QString::number(i)
                                          + (suffix.isEmpty() ? QString() : "." + suffix));
            if (!QFileInfo::exists(destination))
                break;
        }
    }
    if (!QFile::copy(source.absoluteFilePath(), destination)) {
        emit note(tr("Could not copy %1 into the wallpaper folder.").arg(source.fileName()), true);
        return QString();
    }
    return destination;
}

void Wallpapers::chooseWallpapers()
{
    // Picking files goes through xdg-desktop-portal, so the dialog comes from
    // the desktop instead of a foreign toolkit window.
    QDBusMessage message = QDBusMessage::createMethodCall(
        QStringLiteral("org.freedesktop.portal.Desktop"),
        QStringLiteral("/org/freedesktop/portal/desktop"),
        QStringLiteral("org.freedesktop.portal.FileChooser"), QStringLiteral("OpenFile"));
    QVariantMap options;
    options.insert(QStringLiteral("multiple"), true);
    options.insert(QStringLiteral("accept_label"), tr("Add wallpapers"));
    message << QString() << tr("Choose wallpapers") << options;

    QDBusPendingCall call = QDBusConnection::sessionBus().asyncCall(message);
    auto *watcher = new QDBusPendingCallWatcher(call, this);
    connect(watcher, &QDBusPendingCallWatcher::finished, this, [this](QDBusPendingCallWatcher *sent) {
        QDBusPendingReply<QDBusObjectPath> reply = *sent;
        sent->deleteLater();
        if (!reply.isValid() || reply.value().path().isEmpty()) {
            const QString detail = reply.isValid()
                                       ? tr("the picker answered without a handle")
                                       : reply.error().name() + ": " + reply.error().message();
            emit note(tr("The file dialog could not be opened (%1).").arg(detail), true);
            return;
        }
        emit requestOpened(reply.value().path());
        const QString requestPath = reply.value().path();
        QDBusConnection::sessionBus().connect(
            QStringLiteral("org.freedesktop.portal.Desktop"), requestPath,
            QStringLiteral("org.freedesktop.portal.Request"), QStringLiteral("Response"),
            this, SLOT(portalResponse(uint, QVariantMap)));
    });
}

void Wallpapers::portalResponse(uint response, const QVariantMap &results)
{
    const QVariantList uris = results.value("uris").toList();
    if (response != 0 || uris.isEmpty()) {
        emit note(tr("No wallpaper was chosen."), false);
        return;
    }
    QStringList copied;
    for (const QVariant &uri : uris) {
        const QString path = QUrl(uri.toString()).toLocalFile();
        if (path.isEmpty())
            continue;
        const QString imported = importWallpaper(path);
        if (!imported.isEmpty())
            copied.append(imported);
    }
    if (copied.isEmpty())
        return;
    emit wallpapersCopied(copied);
}
