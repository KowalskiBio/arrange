#pragma once

#include <QImage>
#include <QObject>
#include <QQuickImageProvider>
#include <QSize>
#include <QVariantList>
#include <QVariantMap>
#include <functional>

// Turns the editor's live settings into the picture the display would show,
// at preview size, so Fill, Fit, Stretch, zoom, trim and rotation are all
// visible before anything is applied. The spec travels as base64 JSON in the
// provider id; the render is the very same code the real wallpaper uses.
class WallpaperPreviewProvider : public QQuickImageProvider {
public:
    explicit WallpaperPreviewProvider(QObject *parent = nullptr)
        : QQuickImageProvider(QQuickImageProvider::Image) {}

    QImage requestImage(const QString &id, QSize *size, const QSize &requestedSize) override;
};

// Per-display wallpapers. The Omarchy shell draws each monitor's background
// from ~/.config/omarchy/monitor-backgrounds.json (a monitor name to image
// path map, watched live), so this class only has to put a good file there.
//
// A wallpaper choice is a recipe: a source image, a trim rectangle inside it,
// a fit mode with an optional zoom, and a rotation. The recipe is rendered
// once into a cache file sized for the display, and the map names that file,
// so the shell's center-crop shows exactly what the editor approved.
class Wallpapers : public QObject {
    Q_OBJECT
    Q_PROPERTY(bool busy READ busy NOTIFY busyChanged)

public:
    struct Options {
        QString mapPath;           // monitor-backgrounds.json
        QString cacheDirectory;    // rendered files
        QString themeBackgrounds;  // the current Omarchy theme's backgrounds
        QString backgroundLink;    // the Omarchy background symlink
        QString userBackgrounds;   // where the user's own wallpapers live
        QString themeNamePath;     // the current theme's name file
        QString picturesDirectory; // ~/Pictures/Wallpapers
        QString recipesPath;       // the app's saved wallpaper recipes
        bool dryRun = false;
    };

    explicit Wallpapers(const Options &options, QObject *parent = nullptr);

    bool busy() const { return m_busy; }
    // Asks xdg-desktop-portal for wallpaper files; each one is copied into
    // Omarchy's wallpaper folder for the current theme, so it also shows up
    // in Omarchy's own wallpaper switcher. Copied paths arrive on
    // wallpapersCopied.
    Q_INVOKABLE void chooseWallpapers();
    // Copies one picture into the wallpaper folder and returns the new path,
    // empty on failure.
    Q_INVOKABLE QString importWallpaper(const QString &path);
    // The folder the user's wallpapers are kept in, for the current theme.
    Q_INVOKABLE QString userWallpaperFolder() const;
    Q_INVOKABLE QVariantMap currentMap() const;
    Q_INVOKABLE QString currentFor(const QString &display) const;
    // What the theme puts on a display with no override: the background the
    // Omarchy symlink names, resolved.
    Q_INVOKABLE QString themeBackground() const;
    // The recipe (source, trim, fit, rotation) a display's wallpaper came
    // from, kept across restarts so profiles can capture it verbatim.
    Q_INVOKABLE QVariantMap recipeFor(const QString &display) const;

    // spec: { name, source, cropX, cropY, cropW, cropH, fit, zoom, rotation,
    //         transform, width, height }. rotation -1 follows the display's
    // shape; the recipe is rendered off the interface thread.
    Q_INVOKABLE void apply(const QVariantMap &spec);
    Q_INVOKABLE void clear(const QString &display);

    // Crop and fit are given in fractions of the source, so a wallpaper
    // recipe survives a replaced file with the same shape.
    static QImage render(const QImage &source, const QRectF &crop, const QString &fit,
                         double zoom, int rotation, const QSize &target);
    static int resolveRotation(int requested, const QSize &cropSize, const QSize &target);
    static QString cacheName(const QVariantMap &spec);
    static QVariantMap readMap(const QString &path);
    bool writeMap(const QString &path, const QVariantMap &map);

signals:
    void busyChanged();
    void applied(const QString &display, const QString &path, const QString &error);
    void wallpapersCopied(const QStringList &paths);
    void requestOpened(const QString &requestPath);
    void note(const QString &message, bool warning);

private slots:
    void portalResponse(uint response, const QVariantMap &results);

private:
    void loadRecipes();
    void storeRecipes();
    void finishJob(const QString &display, const QVariantMap &spec, const QString &cache,
                   const QString &error);

    Options m_options;
    QVariantMap m_recipes;
    bool m_busy = false;
    bool m_mapBackedUp = false;
    QVariantMap m_pending;
    qint64 m_generation = 0;
};
