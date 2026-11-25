#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QPainter>
#include <QSignalSpy>
#include <QTemporaryDir>
#include <QtTest>
#include <utility>

#include "backend.h"
#include "theme.h"
#include "translator.h"
#include "wallpapers.h"

namespace {

// Two displays, deliberately not in arrangement order: a landscape 1440p at 1x
// and a portrait 1080p at 1x, plus a disabled output and a mirror that must be
// ignored while arranging.
const char *const fixture = R"([
  {
    "name": "HDMI-A-1", "description": "Canvas 24", "make": "Canvas",
    "model": "Canvas 24", "width": 1920, "height": 1080, "refreshRate": 60.0,
    "x": 2560, "y": -240, "scale": 1, "transform": 1, "focused": false,
    "disabled": false, "mirrorOf": "none", "brightness": 70,
    "availableModes": ["1920x1080@60.00Hz", "1280x720@60.00Hz"]
  },
  {
    "name": "DP-1", "description": "Lumen Studio 27", "make": "Lumen",
    "model": "Studio 27", "width": 2560, "height": 1440, "refreshRate": 60.0,
    "x": 0, "y": 0, "scale": 1, "transform": 0, "focused": true,
    "disabled": false, "mirrorOf": "none", "brightness": 45,
    "availableModes": ["2560x1440@60.00Hz", "1920x1080@120.00Hz", "1920x1080@60.00Hz", "1280x720@60.00Hz"]
  },
  {
    "name": "DP-9", "width": 1920, "height": 1080, "x": 0, "y": 0,
    "scale": 1, "transform": 0, "disabled": true, "mirrorOf": "none"
  },
  {
    "name": "HDMI-A-2", "width": 1920, "height": 1080, "x": 0, "y": 0,
    "scale": 1, "transform": 0, "disabled": false, "mirrorOf": "DP-1"
  }
])";

QByteArray readFile(const QString &path)
{
    QFile file(path);
    return file.open(QIODevice::ReadOnly) ? file.readAll() : QByteArray();
}

QString writeFile(const QString &path, const QByteArray &contents, bool executable = false)
{
    QFile file(path);
    if (!file.open(QIODevice::WriteOnly))
        return {};
    file.write(contents);
    file.close();
    if (executable)
        QFile::setPermissions(path, QFile::ReadOwner | QFile::WriteOwner | QFile::ExeOwner);
    return path;
}

QVariantMap display(const QVariantList &displays, const QString &name)
{
    for (const QVariant &entry : displays)
        if (entry.toMap().value("name").toString() == name)
            return entry.toMap();
    return {};
}

QVariantList layoutFor(const QVariantList &displays)
{
    QVariantList layout;
    for (const QVariant &entry : displays)
        layout.append(entry.toMap());
    return layout;
}

} // namespace

class ArrangeTests : public QObject {
    Q_OBJECT

private:
    QTemporaryDir directory;
    QVariantList fixtureDisplays;

    QString fixturePath()
    {
        const QString path = directory.filePath("monitors.json");
        writeFile(path, fixture);
        return path;
    }

    Backend::Options options(const QString &hyprctl = {}, bool dryRun = true)
    {
        Backend::Options result;
        result.hyprctl = hyprctl.isEmpty() ? directory.filePath("no-hyprctl") : hyprctl;
        result.ddcutil = directory.filePath("no-ddcutil");
        result.configDirectory = directory.path();
        result.profilesDirectory = directory.filePath("profiles");
        result.fixture = fixturePath();
        result.dryRun = dryRun;
        return result;
    }

    QString fakeHyprctl(const QByteArray &output = "ok\n", bool log = false)
    {
        const QString path = directory.filePath("fake-hyprctl");
        QString script = QStringLiteral("#!/bin/sh\n");
        if (log)
            script += QStringLiteral("printf '%s\\n' \"$*\" >> \"$HYPR_LOG\"\n");
        script += QStringLiteral("printf '%s' '") + QString::fromUtf8(output) + QStringLiteral("'\n");
        return writeFile(path, script.toUtf8(), true);
    }

    QString fakeDdcutil()
    {
        const QString path = directory.filePath("fake-ddcutil");
        const QByteArray script = R"(#!/bin/sh
printf '%s\n' "$*" >> "$DDC_LOG"
case "$*" in
  *detect*)
    printf 'Display 1\n   I2C bus:          /dev/i2c-5\n   DRM connector:    card1-HDMI-A-1\nDisplay 2\n   I2C bus:          /dev/i2c-8\n   DRM connector:    card1-DP-1\n'
    ;;
  *getvcp*) echo 'VCP 10 C 42 100' ;;
  *setvcp*) echo ok ;;
esac
)";
        return writeFile(path, script, true);
    }

    Wallpapers::Options wallpaperOptions(bool dryRun = true)
    {
        Wallpapers::Options result;
        result.mapPath = directory.filePath("monitor-backgrounds.json");
        result.foldersPath = directory.filePath("wallpaper-folders.json");
        result.recipesPath = directory.filePath("wallpapers.json");
        result.cacheDirectory = directory.filePath("cache/backgrounds");
        result.themeBackgrounds = directory.filePath("theme-backgrounds");
        result.backgroundLink = directory.filePath("current-background");
        result.userBackgrounds = directory.filePath("omarchy-backgrounds");
        result.themeNamePath = directory.filePath("theme.name");
        result.picturesDirectory = directory.filePath("Pictures/Wallpapers");
        result.dryRun = dryRun;
        return result;
    }

    // Red, green and blue thirds across a 200x100 picture, so a fill, a trim
    // and a zoom each land on a different color.
    QImage testSource()
    {
        QImage image(200, 100, QImage::Format_RGB32);
        QPainter painter(&image);
        painter.fillRect(0, 0, 67, 100, Qt::red);
        painter.fillRect(67, 0, 66, 100, Qt::green);
        painter.fillRect(133, 0, 67, 100, Qt::blue);
        painter.end();
        return image;
    }

    QString writeSource(const QImage &image)
    {
        const QString path = directory.filePath("source.png");
        image.save(path);
        return path;
    }

    QVariantMap wallpaperSpec(const QString &source)
    {
        return QVariantMap{{"name", "DP-1"}, {"source", source},
                           {"cropX", 0.0}, {"cropY", 0.0}, {"cropW", 1.0}, {"cropH", 1.0},
                           {"fit", "fill"}, {"zoom", 1.0}, {"rotation", -1},
                           {"transform", 0}, {"width", 100}, {"height", 50}};
    }

private slots:
    void init()
    {
        QVERIFY(directory.isValid());
        QDir(directory.path()).removeRecursively();
        QDir().mkpath(directory.path());

        Backend reader(options());
        QVERIFY(reader.refresh());
        fixtureDisplays = reader.displays();
    }

    void readsDisplaysInLayoutOrder()
    {
        QCOMPARE(fixtureDisplays.size(), 2);
        QCOMPARE(fixtureDisplays.at(0).toMap().value("name").toString(), QString("DP-1"));
        QCOMPARE(fixtureDisplays.at(1).toMap().value("name").toString(), QString("HDMI-A-1"));
    }

    void dividesByScaleAndSwapsWhenRotated()
    {
        const QVariantMap landscape = display(fixtureDisplays, "DP-1");
        QCOMPARE(landscape.value("logicalW").toInt(), 2560);
        QCOMPARE(landscape.value("logicalH").toInt(), 1440);

        const QVariantMap portrait = display(fixtureDisplays, "HDMI-A-1");
        QCOMPARE(portrait.value("logicalW").toInt(), 1080);
        QCOMPARE(portrait.value("logicalH").toInt(), 1920);
        QCOMPARE(portrait.value("logicalX").toInt(), 2560);
        QCOMPARE(portrait.value("logicalY").toInt(), -240);
    }

    void picksTheRunningMode()
    {
        QCOMPARE(display(fixtureDisplays, "DP-1").value("mode").toString(),
                 QString("2560x1440@60.00"));
        QCOMPARE(display(fixtureDisplays, "HDMI-A-1").value("mode").toString(),
                 QString("1920x1080@60.00"));
    }

    void listsModesBySizeThenRefresh()
    {
        const QVariantList modes = display(fixtureDisplays, "DP-1").value("modes").toList();
        QCOMPARE(modes.size(), 4);
        QCOMPARE(modes.at(0).toMap().value("mode").toString(), QString("2560x1440@60.00"));
        QCOMPARE(modes.at(1).toMap().value("mode").toString(), QString("1920x1080@120.00"));
        QCOMPARE(modes.at(2).toMap().value("mode").toString(), QString("1920x1080@60.00"));
        QCOMPARE(modes.at(3).toMap().value("mode").toString(), QString("1280x720@60.00"));
    }

    void skipsDisabledAndMirroredOutputs()
    {
        for (const QVariant &value : std::as_const(fixtureDisplays)) {
            const QString name = value.toMap().value("name").toString();
            QVERIFY(name != "DP-9");
            QVERIFY(name != "HDMI-A-2");
        }
    }

    void readsBrightnessFromTheFixture()
    {
        QCOMPARE(display(fixtureDisplays, "DP-1").value("brightness").toInt(), 45);
        QCOMPARE(display(fixtureDisplays, "HDMI-A-1").value("brightness").toInt(), 70);
    }

    void rendersManagedLuaBlock()
    {
        QVariantMap omen = display(fixtureDisplays, "DP-1");
        omen.insert("x", 0);
        omen.insert("y", 0);
        QVariantMap portrait = display(fixtureDisplays, "HDMI-A-1");
        portrait.insert("x", 2560);
        portrait.insert("y", -240);

        const QString block = Backend::renderBlock({omen, portrait}, true);
        QVERIFY(block.startsWith("-- >>> arrange"));
        QVERIFY(block.endsWith("-- <<< arrange <<<\n"));
        QVERIFY(block.contains(
            "hl.monitor({ output = \"DP-1\", mode = \"2560x1440@60.00\", position = \"0x0\", scale = 1, transform = 0 })"));
        QVERIFY(block.contains(
            "hl.monitor({ output = \"HDMI-A-1\", mode = \"1920x1080@60.00\", position = \"2560x-240\", scale = 1, transform = 1 })"));
    }

    void rendersManagedConfBlock()
    {
        QVariantMap omen = display(fixtureDisplays, "DP-1");
        omen.insert("x", 100);
        omen.insert("y", -50);
        const QString block = Backend::renderBlock({omen}, false);
        QVERIFY(block.startsWith("# >>> arrange"));
        QVERIFY(block.contains("monitor = DP-1, 2560x1440@60.00, 100x-50, 1, transform, 0"));
        QVERIFY(block.endsWith("# <<< arrange <<<\n"));
    }

    void replacesOnlyTheManagedBlock()
    {
        const QString original = QStringLiteral(
            "-- my own setup\n"
            "hl.monitor({ output = \"DP-1\", mode = \"preferred\", position = \"0x0\", scale = 1 })\n"
            "\n"
            "-- >>> arrange — written by Arrange. Move displays in the app, not here. >>>\n"
            "hl.monitor({ output = \"DP-1\", mode = \"2560x1440@60.00\", position = \"10x10\", scale = 1, transform = 0 })\n"
            "-- <<< arrange <<<\n"
            "\n"
            "-- keep this comment\n");

        const QString cleaned = Backend::withoutBlock(original);
        QVERIFY(cleaned.contains("my own setup"));
        QVERIFY(cleaned.contains("hl.monitor({ output = \"DP-1\", mode = \"preferred\""));
        QVERIFY(cleaned.contains("keep this comment"));
        QVERIFY(!cleaned.contains(">>> arrange"));
        QVERIFY(!cleaned.contains("10x10"));
    }

    void savingWritesModeScaleAndBrightness()
    {
        const QString hyprctl = fakeHyprctl("ok\n", true);
        qputenv("HYPR_LOG", directory.filePath("hypr.log").toUtf8());
        const QString config = directory.filePath("monitors.lua");
        writeFile(config, "-- keep me\n");

        const QByteArray savedSignature = qgetenv("HYPRLAND_INSTANCE_SIGNATURE");
        qunsetenv("HYPRLAND_INSTANCE_SIGNATURE");

        Backend backend(options(hyprctl, false));
        QVERIFY(backend.refresh());

        QVariantList layout;
        layout << QVariantMap{{"name", "DP-1"}, {"x", 0}, {"y", 0},
                              {"mode", "1920x1080@120.00"}, {"scale", 1.5},
                              {"transform", 0}, {"brightness", 55}}
               << QVariantMap{{"name", "HDMI-A-1"}, {"x", 2880}, {"y", -240},
                              {"mode", "1920x1080@60.00"}, {"scale", 1},
                              {"transform", 1}, {"brightness", 70}};
        QVERIFY(backend.apply(layout));

        const QByteArray log = readFile(directory.filePath("hypr.log"));
        QVERIFY(log.contains("scale = 1.5"));
        QVERIFY(log.contains("mode = \"1920x1080@120.00\""));
        QVERIFY(log.contains("position = \"2880x-240\""));

        const QByteArray written = readFile(config);
        QVERIFY(written.contains("-- keep me"));
        QVERIFY(written.contains("position = \"2880x-240\""));
        QVERIFY(written.contains("scale = 1.5"));
        QVERIFY(written.contains(">>> arrange"));
        QVERIFY(backend.status().contains("monitors.lua"));

        if (!savedSignature.isEmpty())
            qputenv("HYPRLAND_INSTANCE_SIGNATURE", savedSignature);
    }

    void cleansFractionalScaleForTheMode()
    {
        const QString hyprctl = fakeHyprctl("ok\n", true);
        qputenv("HYPR_LOG", directory.filePath("hypr-scale.log").toUtf8());
        writeFile(directory.filePath("monitors.lua"), "-- keep me\n");

        const QByteArray savedSignature = qgetenv("HYPRLAND_INSTANCE_SIGNATURE");
        qunsetenv("HYPRLAND_INSTANCE_SIGNATURE");

        Backend backend(options(hyprctl, false));
        QVERIFY(backend.refresh());

        // 2560x1440 cannot be divided by 1.5 into whole logical pixels; the
        // clean neighbour Hyprland would snap to is 1.6.
        QVariantList layout;
        layout << QVariantMap{{"name", "DP-1"}, {"x", 0}, {"y", 0},
                              {"mode", "2560x1440@60.00"}, {"scale", 1.5},
                              {"transform", 0}, {"brightness", 45}};
        QVERIFY(backend.apply(layout));

        const QByteArray log = readFile(directory.filePath("hypr-scale.log"));
        QVERIFY(log.contains("scale = 1.6"));
        QVERIFY(!log.contains("scale = 1.5"));
        QVERIFY(readFile(directory.filePath("monitors.lua")).contains("scale = 1.6"));

        if (!savedSignature.isEmpty())
            qputenv("HYPRLAND_INSTANCE_SIGNATURE", savedSignature);
    }

    void failedEvalIsReported()
    {
        const QString hyprctl = fakeHyprctl("nope\n");

        const QByteArray savedSignature = qgetenv("HYPRLAND_INSTANCE_SIGNATURE");
        qunsetenv("HYPRLAND_INSTANCE_SIGNATURE");

        Backend backend(options(hyprctl, false));
        QVERIFY(backend.refresh());
        QVERIFY(!backend.apply({QVariantMap{{"name", "DP-1"}, {"x", 0}, {"y", 0}}}));
        // refresh() runs on failure, but the reason must survive it.
        QVERIFY(backend.error().contains("DP-1"));

        if (!savedSignature.isEmpty())
            qputenv("HYPRLAND_INSTANCE_SIGNATURE", savedSignature);
    }

    void dryRunMovesTheRectangles()
    {
        Backend backend(options({}, true));
        QVERIFY(backend.refresh());
        QVERIFY(backend.apply({
            QVariantMap{{"name", "DP-1"}, {"x", 0}, {"y", 0}},
            QVariantMap{{"name", "HDMI-A-1"}, {"x", 2560}, {"y", -300}}
        }));
        QCOMPARE(display(backend.displays(), "HDMI-A-1").value("logicalY").toInt(), -300);
    }

    void savesAndReloadsProfiles()
    {
        const QByteArray savedSignature = qgetenv("HYPRLAND_INSTANCE_SIGNATURE");
        qunsetenv("HYPRLAND_INSTANCE_SIGNATURE");

        Backend backend(options({}, true));
        QVERIFY(backend.refresh());

        QVariantList work = layoutFor(fixtureDisplays);
        QVERIFY(backend.saveProfile("Work", work, 5600));
        QCOMPARE(backend.profiles().size(), 1);
        QCOMPARE(backend.profiles().at(0).toMap().value("name").toString(), QString("Work"));

        const QByteArray json = readFile(directory.filePath("profiles/profiles.json"));
        QVERIFY(json.contains("\"Work\""));
        QVERIFY(json.contains("\"temperature\": 5600"));
        QVERIFY(json.contains("\"brightness\": 45"));

        Backend reloaded(options({}, true));
        QVERIFY(reloaded.refresh());
        QCOMPARE(reloaded.profiles().size(), 1);
        QCOMPARE(reloaded.profiles().at(0).toMap().value("displays").toList().size(), 2);
        QCOMPARE(reloaded.profiles().at(0).toMap().value("temperature").toInt(), 5600);

        QVERIFY(!backend.saveProfile("   ", work, 5600));
        QVERIFY(!backend.error().isEmpty());

        if (!savedSignature.isEmpty())
            qputenv("HYPRLAND_INSTANCE_SIGNATURE", savedSignature);
    }

    void profileCanBeAppliedAndDeleted()
    {
        const QByteArray savedSignature = qgetenv("HYPRLAND_INSTANCE_SIGNATURE");
        qunsetenv("HYPRLAND_INSTANCE_SIGNATURE");

        Backend backend(options({}, true));
        QVERIFY(backend.refresh());

        QVariantList gaming;
        gaming << QVariantMap{{"name", "DP-1"}, {"x", 0}, {"y", 0},
                              {"mode", "1920x1080@120.00"}, {"scale", 1},
                              {"transform", 0}, {"brightness", 90}}
               << QVariantMap{{"name", "HDMI-A-1"}, {"x", 0}, {"y", -1920},
                              {"mode", "1920x1080@60.00"}, {"scale", 1},
                              {"transform", 1}, {"brightness", 80}};
        QVERIFY(backend.saveProfile("Gaming", gaming, 6500));
        QVERIFY(backend.applyProfile("Gaming"));
        QCOMPARE(backend.activeProfile(), QString("Gaming"));
        QCOMPARE(display(backend.displays(), "DP-1").value("mode").toString(),
                 QString("1920x1080@120.00"));
        QCOMPARE(display(backend.displays(), "HDMI-A-1").value("logicalY").toInt(), -1920);

        QVERIFY(backend.deleteProfile("Gaming"));
        QCOMPARE(backend.profiles().size(), 0);
        QVERIFY(backend.activeProfile().isEmpty());

        if (!savedSignature.isEmpty())
            qputenv("HYPRLAND_INSTANCE_SIGNATURE", savedSignature);
    }

    void warnsWhenAProfileDisplayIsMissing()
    {
        const QByteArray savedSignature = qgetenv("HYPRLAND_INSTANCE_SIGNATURE");
        qunsetenv("HYPRLAND_INSTANCE_SIGNATURE");

        Backend backend(options({}, true));
        QVERIFY(backend.refresh());
        QVariantList layout = layoutFor(fixtureDisplays);
        layout << QVariantMap{{"name", "DP-9"}, {"x", 0}, {"y", 0},
                              {"mode", "1920x1080@60.00"}, {"scale", 1},
                              {"transform", 0}, {"brightness", -1}};
        QVERIFY(backend.saveProfile("Docked", layout, 6500));
        QVERIFY(backend.applyProfile("Docked"));
        QVERIFY(backend.status().contains("DP-9"));

        if (!savedSignature.isEmpty())
            qputenv("HYPRLAND_INSTANCE_SIGNATURE", savedSignature);
    }

    void writesAndCoalescesBrightness()
    {
        const QString ddcutil = fakeDdcutil();
        qputenv("DDC_LOG", directory.filePath("ddc.log").toUtf8());

        const QByteArray savedSignature = qgetenv("HYPRLAND_INSTANCE_SIGNATURE");
        qunsetenv("HYPRLAND_INSTANCE_SIGNATURE");

        Backend::Options ddcOptions = options({}, false);
        ddcOptions.ddcutil = ddcutil;
        Backend backend(ddcOptions);
        QVERIFY(backend.refresh());
        QCOMPARE(display(backend.displays(), "DP-1").value("brightness").toInt(), 42);

        QSignalSpy spy(&backend, &Backend::brightnessChanged);
        backend.setBrightness("DP-1", 70);
        QTRY_COMPARE(spy.count(), 1);
        QCOMPARE(spy.at(0).at(0).toString(), QString("DP-1"));
        QCOMPARE(spy.at(0).at(1).toInt(), 70);
        QCOMPARE(display(backend.displays(), "DP-1").value("brightness").toInt(), 70);

        const QByteArray log = readFile(directory.filePath("ddc.log"));
        QVERIFY(log.contains("setvcp 10 70"));

        if (!savedSignature.isEmpty())
            qputenv("HYPRLAND_INSTANCE_SIGNATURE", savedSignature);
    }

    void storesWarmthInDryRun()
    {
        Backend backend(options({}, true));
        QVERIFY(backend.refresh());
        backend.setTemperature(5300);
        QCOMPARE(backend.temperature(), 5300);
        QVERIFY(readFile(directory.filePath("profiles/warmth")).contains("5300"));

        backend.setTemperature(2500);
        QCOMPARE(backend.temperature(), 2500);

        backend.setTemperature(6500);
        QCOMPARE(backend.temperature(), 6500);
        QVERIFY(readFile(directory.filePath("profiles/warmth")).contains("6500"));
    }

    void unreachableHyprlandIsReported()
    {
        Backend::Options broken = options({}, false);
        broken.fixture.clear();
        Backend backend(broken);
        QVERIFY(!backend.refresh());
        QVERIFY(!backend.error().isEmpty());
    }

    void themeFallsBack()
    {
        Theme theme(directory.path() + "/theme-state");
        QCOMPARE(theme.accent(), QString("#FFD60A"));
        QCOMPARE(theme.accentForeground(), QString("black"));
    }

    void themeReadsAccent()
    {
        QDir(directory.path()).mkpath("theme-state/theme");
        writeFile(directory.path() + "/theme-state/theme/colors.toml", "accent = \"#112233\"\n");
        Theme theme(directory.path() + "/theme-state");
        QCOMPARE(theme.accent(), QString("#112233"));
        QCOMPARE(theme.accentForeground(), QString("white"));
    }

    void themeFollowsHyprlandRounding()
    {
        const QString response = directory.filePath("rounding.json");
        const QString command = directory.filePath("fake-theme-hyprctl");
        writeFile(response, "{\"int\":0}");
        writeFile(command, "#!/bin/sh\ncat '" + response.toUtf8() + "'\n", true);

        Theme theme(directory.path() + "/theme-state", nullptr, command);
        QCOMPARE(theme.radius(), 0);
        writeFile(response, "{\"int\":6}");
        QTRY_COMPARE(theme.radius(), 6);
    }

    void translatorFallsBackToEnglish()
    {
        Translator translator(directory.filePath("language"), directory.path());
        QCOMPARE(translator.language(), QString("en"));
        QVERIFY(translator.translate("Main", "Save").isNull());
    }

    void translatorFollowsTheLanguageFile()
    {
        writeFile(directory.filePath("language"), "pt-BR\n");
        writeFile(directory.filePath("pt.json"), R"({"Save": "Guardar", "Open": "Abrir"})");
        writeFile(directory.filePath("pt-BR.json"), R"({"Save": "Salvar"})");

        Translator translator(directory.filePath("language"), directory.path());
        QCOMPARE(translator.language(), QString("pt-BR"));
        QCOMPARE(translator.translate("Main", "Save"), QString("Salvar"));
        QCOMPARE(translator.translate("Main", "Open"), QString("Abrir"));
        QVERIFY(translator.translate("Main", "Quit").isNull());
    }

    // ---- Wallpapers ----------------------------------------------------------

    void rendersTrimFitZoomAndRotation()
    {
        const QImage source = testSource();

        // Fill covers the square target with the middle of the picture.
        const QImage fill = Wallpapers::render(source, QRectF(0, 0, 1, 1), "fill", 1.0, 0, {100, 100});
        QCOMPARE(fill.size(), QSize(100, 100));
        QCOMPARE(fill.pixelColor(5, 50), QColor(Qt::red));
        QCOMPARE(fill.pixelColor(95, 50), QColor(Qt::blue));

        // A trim keeps only the left red third.
        const QImage trimmed = Wallpapers::render(source, QRectF(0, 0, 0.3, 1), "fill", 1.0, 0, {50, 50});
        QCOMPARE(trimmed.pixelColor(10, 25), QColor(Qt::red));
        QCOMPARE(trimmed.pixelColor(45, 25), QColor(Qt::red));

        // Fit keeps everything and pads the remainder black.
        const QImage fit = Wallpapers::render(source, QRectF(0, 0, 1, 1), "fit", 1.0, 0, {100, 100});
        QCOMPARE(fit.pixelColor(2, 2), QColor(Qt::black));
        QCOMPARE(fit.pixelColor(50, 50), QColor(Qt::green));

        // Stretch fills every pixel, distorting where the shapes disagree.
        const QImage stretched = Wallpapers::render(source, QRectF(0, 0, 1, 1), "stretch", 1.0, 0, {100, 100});
        QCOMPARE(stretched.pixelColor(5, 2), QColor(Qt::red));
        QCOMPARE(stretched.pixelColor(95, 98), QColor(Qt::blue));

        // Zoom crops deeper: the left edge moves off the red third.
        const QImage zoomed = Wallpapers::render(source, QRectF(0, 0, 1, 1), "fill", 2.0, 0, {100, 100});
        QCOMPARE(zoomed.pixelColor(5, 50), QColor(Qt::green));

        // A quarter turn swaps the long side.
        const QImage turned = Wallpapers::render(source, QRectF(0, 0, 1, 1), "fill", 1.0, 90, {60, 40});
        QCOMPARE(turned.size(), QSize(60, 40));
        QVERIFY(turned.pixelColor(30, 20) != QColor(Qt::black));
    }

    void rotationFollowsTheDisplayShape()
    {
        QCOMPARE(Wallpapers::resolveRotation(-1, QSize(200, 100), QSize(1920, 1080)), 0);
        QCOMPARE(Wallpapers::resolveRotation(-1, QSize(200, 100), QSize(1080, 1920)), 90);
        QCOMPARE(Wallpapers::resolveRotation(-1, QSize(100, 200), QSize(1080, 1920)), 0);
        QCOMPARE(Wallpapers::resolveRotation(-1, QSize(100, 200), QSize(1920, 1080)), 90);
        // A request wins over the shape.
        QCOMPARE(Wallpapers::resolveRotation(180, QSize(200, 100), QSize(1920, 1080)), 180);
    }

    void cacheNameFollowsTheRecipe()
    {
        QVariantMap spec{{"source", "/tmp/x.jpg"}, {"name", "DP-1"}, {"width", 1920}, {"height", 1080}};
        QCOMPARE(Wallpapers::cacheName(spec), Wallpapers::cacheName(spec));

        QVariantMap trimmed = spec;
        trimmed.insert("cropW", 0.5);
        QVERIFY(Wallpapers::cacheName(spec) != Wallpapers::cacheName(trimmed));

        QVERIFY(Wallpapers::cacheName(spec).startsWith("DP-1-"));

        QVariantMap ugly = spec;
        ugly.insert("name", "DP-1 bad/name");
        QVERIFY(!Wallpapers::cacheName(ugly).contains(' '));
        QVERIFY(!Wallpapers::cacheName(ugly).contains('/'));
    }

    void mapRoundTripKeepsOtherDisplays()
    {
        const QString path = wallpaperOptions(false).mapPath;
        QVariantMap map{{"DP-1", "/a.jpg"}, {"HDMI-A-1", "/b.jpg"}};
        QVERIFY(Wallpapers::writeMap(path, map));
        QCOMPARE(Wallpapers::readMap(path).value("DP-1").toString(), QString("/a.jpg"));

        Wallpapers wallpapers(wallpaperOptions());
        QSignalSpy applied(&wallpapers, &Wallpapers::applied);
        wallpapers.clear("DP-1");
        QCOMPARE(applied.size(), 1);
        QVERIFY(applied.at(0).at(1).toString().isEmpty());

        const QVariantMap after = Wallpapers::readMap(path);
        QVERIFY(!after.contains("DP-1"));
        QCOMPARE(after.value("HDMI-A-1").toString(), QString("/b.jpg"));
    }

    void scanListsPicturesOnly()
    {
        QDir folder(directory.filePath("pictures"));
        folder.mkpath("sub");
        writeFile(folder.filePath("b.png"), QByteArray());
        writeFile(folder.filePath("a.JPG"), QByteArray());
        writeFile(folder.filePath("note.txt"), QByteArray());
        writeFile(folder.filePath("sub/d.webp"), QByteArray());

        Wallpapers wallpapers(wallpaperOptions());
        const QVariantList found = wallpapers.scan(folder.path());
        QCOMPARE(found.size(), 3);
        QCOMPARE(found.at(0).toMap().value("name").toString(), QString("a"));
        QCOMPARE(found.at(1).toMap().value("name").toString(), QString("b"));
        QCOMPARE(found.at(2).toMap().value("name").toString(), QString("d"));
    }

    void foldersPersistBetweenRuns()
    {
        QDir().mkpath(directory.filePath("extra"));
        Wallpapers wallpapers(wallpaperOptions());
        QVERIFY(wallpapers.folders().isEmpty()); // no theme or pictures dir here
        wallpapers.addFolder(directory.filePath("extra"));
        QCOMPARE(wallpapers.folders().size(), 1);

        Wallpapers reopened(wallpaperOptions());
        QCOMPARE(reopened.folders().size(), 1);
        QCOMPARE(reopened.folders().at(0).toString(), directory.filePath("extra"));

        reopened.removeFolder(directory.filePath("extra"));
        QCOMPARE(reopened.folders().size(), 0);
    }

    void importingCopiesIntoTheWallpaperFolder()
    {
        const Wallpapers::Options options = wallpaperOptions(false);
        writeFile(options.themeNamePath, "Aether\n");
        const QString original = writeSource(testSource());
        Wallpapers wallpapers(options);

        // A pick is copied into the user's wallpaper folder for the current
        // theme, which Omarchy's own background switcher reads.
        QCOMPARE(wallpapers.importWallpaper(original),
                 options.userBackgrounds + "/Aether/source.png");
        QVERIFY(QFileInfo::exists(options.userBackgrounds + "/Aether/source.png"));

        // The same picture again is recognized, not duplicated.
        QCOMPARE(wallpapers.importWallpaper(original),
                 options.userBackgrounds + "/Aether/source.png");
        QCOMPARE(QDir(options.userBackgrounds + "/Aether")
                     .entryList(QDir::Files).size(), 1);

        // A different picture under the same name gets a numbered copy.
        QImage other(60, 40, QImage::Format_RGB32);
        other.fill(Qt::darkCyan);
        QDir().mkpath(directory.filePath("other"));
        const QString second = directory.filePath("other/source.png");
        other.save(second);
        QCOMPARE(wallpapers.importWallpaper(second),
                 options.userBackgrounds + "/Aether/source-2.png");
        QCOMPARE(QDir(options.userBackgrounds + "/Aether")
                     .entryList(QDir::Files).size(), 2);

        // The portal answer is a list of URIs; simulating one copies the
        // pictures, browses to the wallpaper folder, and reports the copies.
        QSignalSpy copied(&wallpapers, &Wallpapers::wallpapersCopied);
        QSignalSpy chosen(&wallpapers, &Wallpapers::folderChosen);
        QMetaObject::invokeMethod(&wallpapers, "portalResponse", Q_ARG(uint, 0u),
                                  Q_ARG(QVariantMap, (QVariantMap{
                                        {"uris", QVariantList{QUrl::fromLocalFile(original)}}})));
        QCOMPARE(copied.size(), 1);
        QCOMPARE(copied.at(0).at(0).toStringList().size(), 1);
        QCOMPARE(chosen.size(), 1);
        QCOMPARE(chosen.at(0).at(0).toString(), options.userBackgrounds + "/Aether");
        QVERIFY(wallpapers.folders().contains(options.userBackgrounds + "/Aether"));

        // Non-pictures are refused rather than copied blindly.
        const QString text = directory.filePath("not-a-picture.txt");
        writeFile(text, "hello");
        QCOMPARE(wallpapers.importWallpaper(text), QString());

        // A demo writes nothing.
        Wallpapers demo(wallpaperOptions(true));
        QCOMPARE(demo.importWallpaper(original), original);
        QCOMPARE(QDir(options.userBackgrounds + "/Aether")
                     .entryList(QDir::Files).size(), 2);
    }

    void importsFallBackWithoutAThemeName()
    {
        const Wallpapers::Options options = wallpaperOptions(false);
        const QString original = writeSource(testSource());
        Wallpapers wallpapers(options);
        // No theme.name on disk: the theme's own folder is the destination.
        QCOMPARE(wallpapers.importWallpaper(original),
                 options.themeBackgrounds + "/source.png");
        QVERIFY(QFileInfo::exists(options.themeBackgrounds + "/source.png"));
    }

    void themeBackgroundResolvesTheSymlink()
    {
        Wallpapers::Options options = wallpaperOptions();
        options.backgroundLink = directory.filePath("current-background");
        QFile::link("/some/theme/wall.jpg", options.backgroundLink);

        Wallpapers wallpapers(options);
        QCOMPARE(wallpapers.themeBackground(), QString("/some/theme/wall.jpg"));

        QFile::remove(options.backgroundLink);
        QCOMPARE(wallpapers.themeBackground(), QString());
    }

    void applyRendersWritesAndRecordsTheRecipe()    {
        const QString source = writeSource(testSource());
        const Wallpapers::Options options = wallpaperOptions(false);
        Wallpapers wallpapers(options);
        QSignalSpy applied(&wallpapers, &Wallpapers::applied);

        wallpapers.apply(wallpaperSpec(source));
        QTRY_COMPARE(applied.size(), 1);
        QVERIFY(applied.at(0).at(2).toString().isEmpty());

        const QString path = applied.at(0).at(1).toString();
        QVERIFY(QFileInfo::exists(path));
        QVERIFY(path.startsWith(options.cacheDirectory));
        const QImage rendered(path);
        QCOMPARE(rendered.size(), QSize(100, 50));

        QCOMPARE(Wallpapers::readMap(options.mapPath).value("DP-1").toString(), path);
        QCOMPARE(wallpapers.recipeFor("DP-1").value("source").toString(), source);

        // The same recipe names the same file and does not rerender.
        const qint64 before = QFileInfo(path).lastModified().toSecsSinceEpoch();
        wallpapers.apply(wallpaperSpec(source));
        QTRY_COMPARE(applied.size(), 2);
        QCOMPARE(applied.at(1).at(1).toString(), path);
        QCOMPARE(QFileInfo(path).lastModified().toSecsSinceEpoch(), before);
    }

    void dryRunLeavesTheDesktopAlone()
    {
        const QString source = writeSource(testSource());
        const Wallpapers::Options options = wallpaperOptions(true);
        Wallpapers wallpapers(options);
        QSignalSpy applied(&wallpapers, &Wallpapers::applied);

        wallpapers.apply(wallpaperSpec(source));
        QTRY_COMPARE(applied.size(), 1);
        QVERIFY(applied.at(0).at(2).toString().isEmpty());

        // The render exists, but the map the shell watches was not written.
        QVERIFY(QFileInfo::exists(applied.at(0).at(1).toString()));
        QVERIFY(!QFileInfo::exists(options.mapPath));
        QVERIFY(!QFileInfo::exists(options.recipesPath));
    }

    void aFailedSourceIsReported()
    {
        Wallpapers wallpapers(wallpaperOptions(false));
        QSignalSpy applied(&wallpapers, &Wallpapers::applied);

        QVariantMap spec = wallpaperSpec(directory.filePath("missing.png"));
        wallpapers.apply(spec);
        QTRY_COMPARE(applied.size(), 1);
        QVERIFY(!applied.at(0).at(2).toString().isEmpty());
        QVERIFY(applied.at(0).at(1).toString().isEmpty());
        QVERIFY(!QFileInfo::exists(wallpaperOptions().mapPath));
    }
};

QTEST_MAIN(ArrangeTests)
#include "arrange_tests.moc"
