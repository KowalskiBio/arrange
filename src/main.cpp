// arrange — place Hyprland displays where they sit on the desk.

#include <QGuiApplication>
#include <QIcon>
#include <QJsonArray>
#include <QJsonDocument>
#include <QQmlApplicationEngine>
#include <QQmlContext>
#include <QQuickStyle>
#include <QStandardPaths>
#include <QTextStream>
#include <QUrl>

#include "backend.h"
#include "theme.h"
#include "translator.h"
#include "wallpapers.h"

int main(int argc, char *argv[])
{
    bool print = false;
    for (int i = 1; i < argc; ++i) {
        const QString argument = QString::fromLocal8Bit(argv[i]);
        if (argument == "--print" || argument == "--json")
            print = true;
    }

    // The text command needs no display, and must not try to open one.
    if (print)
        qputenv("QT_QPA_PLATFORM", "offscreen");

    QGuiApplication app(argc, argv);
    app.setApplicationName("arrange");
    app.setApplicationVersion("0.3.0");

    // Matches the window to arrange.desktop, so the compositor (Wayland app_id)
    // and the launcher pick up the installed icon.
    app.setDesktopFileName("arrange");
    app.setWindowIcon(QIcon::fromTheme("arrange"));

    const QString fixture = qEnvironmentVariable("ARRANGE_MONITORS");
    const bool dryRun = qEnvironmentVariableIsSet("ARRANGE_DRY_RUN");
    Backend::Options options;
    options.hyprctl = QStandardPaths::findExecutable("hyprctl");
    options.ddcutil = QStandardPaths::findExecutable("ddcutil");
    options.configDirectory = QStandardPaths::writableLocation(QStandardPaths::ConfigLocation) + "/hypr";
    options.profilesDirectory = QStandardPaths::writableLocation(QStandardPaths::ConfigLocation) + "/arrange";
    options.fixture = fixture;
    options.dryRun = dryRun;
    Backend backend(options);
    backend.refresh();

    Wallpapers::Options wallpaperOptions;
    wallpaperOptions.mapPath = QStandardPaths::writableLocation(QStandardPaths::ConfigLocation)
                               + "/omarchy/monitor-backgrounds.json";
                                   + "/arrange/wallpaper-folders.json";
    wallpaperOptions.recipesPath = QStandardPaths::writableLocation(QStandardPaths::ConfigLocation)
                                   + "/arrange/wallpapers.json";
    wallpaperOptions.cacheDirectory = QStandardPaths::writableLocation(QStandardPaths::CacheLocation)
                                      + "/backgrounds";
    wallpaperOptions.themeBackgrounds = QStandardPaths::writableLocation(
                                            QStandardPaths::GenericStateLocation)
                                        + "/omarchy/current/theme/backgrounds";
    wallpaperOptions.backgroundLink = QStandardPaths::writableLocation(
                                          QStandardPaths::GenericStateLocation)
                                      + "/omarchy/current/background";
    wallpaperOptions.userBackgrounds = QStandardPaths::writableLocation(QStandardPaths::ConfigLocation)
                                       + "/omarchy/backgrounds";
    wallpaperOptions.themeNamePath = QStandardPaths::writableLocation(
                                         QStandardPaths::GenericStateLocation)
                                     + "/omarchy/current/theme.name";
    wallpaperOptions.picturesDirectory = QStandardPaths::writableLocation(
                                             QStandardPaths::PicturesLocation) + "/Wallpapers";
    wallpaperOptions.dryRun = dryRun;
    Wallpapers wallpapers(wallpaperOptions);

    if (print) {
        if (!backend.error().isEmpty()) {
            QTextStream(stderr) << backend.error() << '\n';
            return 1;
        }
        QTextStream(stdout)
            << QJsonDocument(QJsonArray::fromVariantList(backend.displays())).toJson(QJsonDocument::Compact)
            << '\n';
        return 0;
    }

    QQuickStyle::setStyle("Material");

    Translator translator;
    app.installTranslator(&translator);

    Theme theme;

    QQmlApplicationEngine engine;
    engine.addImageProvider(QStringLiteral("wallpaper-preview"), new WallpaperPreviewProvider);
    QObject::connect(&translator, &Translator::changed, &engine, &QQmlEngine::retranslate);
    engine.rootContext()->setContextProperty("translator", &translator);
    engine.rootContext()->setContextProperty("theme", &theme);
    engine.rootContext()->setContextProperty("backend", &backend);
    engine.rootContext()->setContextProperty("wallpapers", &wallpapers);
    engine.load(QUrl("qrc:/Main.qml"));
    if (engine.rootObjects().isEmpty())
        return 1;

    engine.addImageProvider(QStringLiteral("wallpaper-preview"), new WallpaperPreviewProvider);

    return app.exec();
}
