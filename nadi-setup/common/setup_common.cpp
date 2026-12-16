#include "setup_common.hpp"

#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QTextStream>

namespace nadi::setup {

void addVeyraUiImportPath(QQmlApplicationEngine& engine, const QString& explicitUiPath) {
    if (!explicitUiPath.isEmpty()) {
        engine.addImportPath(explicitUiPath);
        return;
    }
    const QString envUiPath = qEnvironmentVariable("VEYRA_UI_IMPORT_PATH");
    if (!envUiPath.isEmpty()) {
        engine.addImportPath(envUiPath);
        return;
    }
    const QString workspaceRoot = qEnvironmentVariable("VEYRA_WORKSPACE_DIR");
    if (!workspaceRoot.isEmpty()) {
        const QString workspaceUi = QDir(workspaceRoot).filePath(QStringLiteral("veyra-ui"));
        if (QDir(workspaceUi).exists())
            engine.addImportPath(workspaceUi);
    }
}

QString readOsName() {
    QFile f(QStringLiteral("/etc/os-release"));
    if (f.open(QIODevice::ReadOnly | QIODevice::Text)) {
        QTextStream in(&f);
        while (!in.atEnd()) {
            const QString line = in.readLine().trimmed();
            if (line.startsWith(QStringLiteral("NAME="))) {
                QString val = line.mid(5).trimmed();
                if (val.startsWith(QLatin1Char('"')) && val.endsWith(QLatin1Char('"')) && val.size() >= 2)
                    val = val.mid(1, val.size() - 2);
                if (!val.isEmpty())
                    return val;
            }
        }
    }
    return QStringLiteral("Nadi OS");
}

QString resolveBackdropWallpaper(const QString& explicitPath) {
    const QString envWp = qEnvironmentVariable("VEYRA_GREETER_WALLPAPER").trimmed();
    const QStringList candidates = {
        explicitPath.trimmed(),
        envWp,
        QStringLiteral("/run/current-system/sw/share/backgrounds/nadi/nadi-os-wallpaper-dark-8k.png"),
        QStringLiteral("/run/current-system/sw/share/backgrounds/veyra/veyra-prism-dark.png"),
    };
    for (const QString& path : candidates) {
        if (!path.isEmpty() && QFileInfo::exists(path))
            return path;
    }
    return {};
}

bool detectSystemChineseLocale() {
    QString lang = qEnvironmentVariable("LC_ALL");
    if (lang.isEmpty())
        lang = qEnvironmentVariable("LANG");
    if (lang.isEmpty()) {
        QFile localeConf(QStringLiteral("/etc/locale.conf"));
        if (localeConf.open(QIODevice::ReadOnly | QIODevice::Text)) {
            QTextStream in(&localeConf);
            while (!in.atEnd()) {
                const QString line = in.readLine().trimmed();
                if (line.startsWith(QStringLiteral("LANG="))) {
                    lang = line.mid(5).trimmed().remove(QLatin1Char('"'));
                    break;
                }
            }
        }
    }
    if (lang.isEmpty())
        return true;
    return lang.toLower().startsWith(QStringLiteral("zh"));
}

QString trBi(bool chinese, const QString& en, const QString& zh) {
    return chinese ? zh : en;
}

} // namespace nadi::setup
