#include <QDir>
#include <QFile>
#include <QTemporaryDir>
#include <QtTest>
#include <utility>

#include "backend.h"
#include "theme.h"
#include "translator.h"

namespace {

// Two displays, deliberately not in arrangement order: a landscape 4K at 2x
// and a portrait 1440p at 1x, plus a disabled output and a mirror that must be
// ignored while arranging.
const char *const fixture = R"([
  {
    "name": "HDMI-A-1", "description": "iiyama PL2796Q", "make": "iiyama Corporation",
    "model": "PL2796Q", "width": 2560, "height": 1440, "refreshRate": 74.971,
    "x": 1920, "y": -740, "scale": 1, "transform": 1, "focused": false,
    "disabled": false, "mirrorOf": "none",
    "availableModes": ["2560x1440@60.00Hz", "2560x1440@74.97Hz", "1920x1080@60.00Hz"]
  },
  {
    "name": "DP-3", "description": "HP Inc. OMEN 27k CNC420236X", "make": "HP Inc.",
    "model": "OMEN 27k", "width": 3840, "height": 2160, "refreshRate": 120.0,
    "x": 0, "y": 0, "scale": 2, "transform": 0, "focused": true,
    "disabled": false, "mirrorOf": "none",
    "availableModes": ["3840x2160@60.00Hz", "3840x2160@120.00Hz", "1920x1080@60.00Hz"]
  },
  {
    "name": "DP-9", "width": 1920, "height": 1080, "x": 0, "y": 0,
    "scale": 1, "transform": 0, "disabled": true, "mirrorOf": "none"
  },
  {
    "name": "HDMI-A-2", "width": 1920, "height": 1080, "x": 0, "y": 0,
    "scale": 1, "transform": 0, "disabled": false, "mirrorOf": "DP-3"
  }
])";

QByteArray readFile(const QString &path)
{
    QFile file(path);
    return file.open(QIODevice::ReadOnly) ? file.readAll() : QByteArray();
}

QString writeFile(const QString &path, const QByteArray &contents)
{
    QFile file(path);
    if (!file.open(QIODevice::WriteOnly))
        return {};
    file.write(contents);
    return path;
}

} // namespace

class ArrangeTests : public QObject {
    Q_OBJECT

private:
    QVariantList fixtureDisplays;
    QTemporaryDir directory;

    QString fixturePath()
    {
        const QString path = directory.filePath("monitors.json");
        writeFile(path, fixture);
        return path;
    }

private slots:
    void init()
    {
        QVERIFY(directory.isValid());
        Backend reader(directory.filePath("no-hyprctl"), directory.path(), fixturePath(), true);
        QVERIFY(reader.refresh());
        fixtureDisplays = reader.displays();
    }

    void readsDisplaysInLayoutOrder()
    {
        QCOMPARE(fixtureDisplays.size(), 2);
        QCOMPARE(fixtureDisplays.at(0).toMap().value("name").toString(), QString("DP-3"));
        QCOMPARE(fixtureDisplays.at(1).toMap().value("name").toString(), QString("HDMI-A-1"));
    }

    void dividesByScaleAndSwapsWhenRotated()
    {
        const QVariantMap landscape = fixtureDisplays.at(0).toMap();
        QCOMPARE(landscape.value("logicalW").toInt(), 1920);
        QCOMPARE(landscape.value("logicalH").toInt(), 1080);
        QCOMPARE(landscape.value("logicalX").toInt(), 0);

        const QVariantMap portrait = fixtureDisplays.at(1).toMap();
        QCOMPARE(portrait.value("logicalW").toInt(), 1440);
        QCOMPARE(portrait.value("logicalH").toInt(), 2560);
        QCOMPARE(portrait.value("logicalX").toInt(), 1920);
        QCOMPARE(portrait.value("logicalY").toInt(), -740);
    }

    void picksTheRunningMode()
    {
        QCOMPARE(fixtureDisplays.at(0).toMap().value("mode").toString(), QString("3840x2160@120.00"));
        QCOMPARE(fixtureDisplays.at(1).toMap().value("mode").toString(), QString("2560x1440@74.97"));
    }

    void skipsDisabledAndMirroredOutputs()
    {
        for (const QVariant &value : std::as_const(fixtureDisplays)) {
            const QString name = value.toMap().value("name").toString();
            QVERIFY(name != "DP-9");
            QVERIFY(name != "HDMI-A-2");
        }
    }

    void rendersManagedLuaBlock()
    {
        QVariantMap omen = fixtureDisplays.at(0).toMap();
        omen.insert("logicalX", 0);
        omen.insert("logicalY", 0);
        QVariantMap portrait = fixtureDisplays.at(1).toMap();
        portrait.insert("logicalX", 1920);
        portrait.insert("logicalY", -740);

        const QString block = Backend::renderBlock({omen, portrait}, true);
        QVERIFY(block.startsWith("-- >>> arrange"));
        QVERIFY(block.endsWith("-- <<< arrange <<<\n"));
        QVERIFY(block.contains(
            "hl.monitor({ output = \"DP-3\", mode = \"3840x2160@120.00\", position = \"0x0\", scale = 2, transform = 0 })"));
        QVERIFY(block.contains(
            "hl.monitor({ output = \"HDMI-A-1\", mode = \"2560x1440@74.97\", position = \"1920x-740\", scale = 1, transform = 1 })"));
    }

    void rendersManagedConfBlock()
    {
        QVariantMap omen = fixtureDisplays.at(0).toMap();
        omen.insert("logicalX", 100);
        omen.insert("logicalY", -50);
        const QString block = Backend::renderBlock({omen}, false);
        QVERIFY(block.startsWith("# >>> arrange"));
        QVERIFY(block.contains("monitor = DP-3, 3840x2160@120.00, 100x-50, 2, transform, 0"));
        QVERIFY(block.endsWith("# <<< arrange <<<\n"));
    }

    void replacesOnlyTheManagedBlock()
    {
        const QString original = QStringLiteral(
            "-- my own setup\n"
            "hl.monitor({ output = \"DP-3\", mode = \"preferred\", position = \"0x0\", scale = 2 })\n"
            "\n"
            "-- >>> arrange — written by Arrange. Move displays in the app, not here. >>>\n"
            "hl.monitor({ output = \"DP-3\", mode = \"3840x2160@120.00\", position = \"10x10\", scale = 2, transform = 0 })\n"
            "-- <<< arrange <<<\n"
            "\n"
            "-- keep this comment\n");

        const QString cleaned = Backend::withoutBlock(original);
        QVERIFY(cleaned.contains("my own setup"));
        QVERIFY(cleaned.contains("hl.monitor({ output = \"DP-3\", mode = \"preferred\""));
        QVERIFY(cleaned.contains("keep this comment"));
        QVERIFY(!cleaned.contains(">>> arrange"));
        QVERIFY(!cleaned.contains("10x10"));
    }

    void savingRewritesTheConfigAndKeepsTheRest()
    {
        const QString hyprctl = directory.filePath("hyprctl");
        writeFile(hyprctl, "#!/bin/sh\necho ok\n");
        QVERIFY(QFile::setPermissions(hyprctl, QFile::ReadOwner | QFile::WriteOwner | QFile::ExeOwner));

        const QString config = directory.filePath("monitors.lua");
        writeFile(config, "-- keep me\nhl.monitor({ output = \"OLD\", mode = \"preferred\", position = \"0x0\", scale = 1 })\n");

        const QByteArray savedSignature = qgetenv("HYPRLAND_INSTANCE_SIGNATURE");
        qunsetenv("HYPRLAND_INSTANCE_SIGNATURE");

        Backend backend(hyprctl, directory.path(), fixturePath(), false);
        QVERIFY(backend.refresh());
        QVERIFY(backend.apply({
            QVariantMap{{"name", "DP-3"}, {"x", 0}, {"y", 0}},
            QVariantMap{{"name", "HDMI-A-1"}, {"x", 1920}, {"y", -740}}
        }));

        const QByteArray written = readFile(config);
        QVERIFY(written.contains("-- keep me"));
        QVERIFY(written.contains("position = \"1920x-740\""));
        QVERIFY(written.contains(">>> arrange"));
        QVERIFY(backend.status().contains("monitors.lua"));
        QVERIFY(!backend.warning());

        if (!savedSignature.isEmpty())
            qputenv("HYPRLAND_INSTANCE_SIGNATURE", savedSignature);
    }

    void failedEvalIsReported()
    {
        const QString hyprctl = directory.filePath("hyprctl-rejects");
        writeFile(hyprctl, "#!/bin/sh\necho nope\n");
        QVERIFY(QFile::setPermissions(hyprctl, QFile::ReadOwner | QFile::WriteOwner | QFile::ExeOwner));

        const QByteArray savedSignature = qgetenv("HYPRLAND_INSTANCE_SIGNATURE");
        qunsetenv("HYPRLAND_INSTANCE_SIGNATURE");

        Backend backend(hyprctl, directory.path(), fixturePath(), false);
        QVERIFY(backend.refresh());
        QVERIFY(!backend.apply({
            QVariantMap{{"name", "DP-3"}, {"x", 0}, {"y", 0}}
        }));
        // refresh() runs on failure, but the reason must survive it.
        QVERIFY(backend.error().contains("DP-3"));

        if (!savedSignature.isEmpty())
            qputenv("HYPRLAND_INSTANCE_SIGNATURE", savedSignature);
    }

    void dryRunMovesTheRectangles()
    {
        Backend backend(directory.filePath("no-hyprctl"), directory.path(), fixturePath(), true);
        QVERIFY(backend.refresh());
        QVERIFY(backend.apply({
            QVariantMap{{"name", "DP-3"}, {"x", 0}, {"y", 0}},
            QVariantMap{{"name", "HDMI-A-1"}, {"x", 1920}, {"y", -300}}
        }));
        QCOMPARE(backend.displays().at(1).toMap().value("logicalY").toInt(), -300);
    }

    void unreachableHyprlandIsReported()
    {
        Backend backend(directory.filePath("missing"), directory.path(), {}, false);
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
        const QString command = directory.filePath("fake-hyprctl");
        writeFile(response, "{\"int\":0}");
        writeFile(command, "#!/bin/sh\ncat '" + response.toUtf8() + "'\n");
        QVERIFY(QFile::setPermissions(command, QFile::ReadOwner | QFile::WriteOwner | QFile::ExeOwner));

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
};

QTEST_MAIN(ArrangeTests)
#include "arrange_tests.moc"
