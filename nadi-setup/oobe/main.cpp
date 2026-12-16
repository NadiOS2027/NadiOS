#include "oobe_controller.hpp"
#include "setup_common.hpp"

#include <QCommandLineOption>
#include <QCommandLineParser>
#include <QGuiApplication>
#include <QProcess>
#include <QQmlApplicationEngine>
#include <QQmlContext>

int main(int argc, char* argv[]) {
    QGuiApplication app(argc, argv);
    QCoreApplication::setApplicationName(QStringLiteral("nadi-oobe"));
    QCoreApplication::setOrganizationName(QStringLiteral("Nadi OS"));
    QCoreApplication::setApplicationVersion(QStringLiteral("0.1.0"));

    QCommandLineParser parser;
    parser.setApplicationDescription(QStringLiteral("Nadi OS First-Boot OOBE Wizard"));
    parser.addHelpOption();
    parser.addVersionOption();

    const QCommandLineOption uiPathOpt(QStringLiteral("ui-path"), QStringLiteral("Veyra.UI import path"), QStringLiteral("dir"));
    const QCommandLineOption greetdSockOpt(QStringLiteral("greetd-sock"), QStringLiteral("GREETD_SOCK path"), QStringLiteral("path"));
    const QCommandLineOption ipcSockOpt(QStringLiteral("ipc-socket"), QStringLiteral("Compositor IPC socket"), QStringLiteral("path"));
    const QCommandLineOption handoffSockOpt(QStringLiteral("handoff-socket"), QStringLiteral("DRM handoff socket"), QStringLiteral("path"));
    const QCommandLineOption sessionCmdOpt(QStringLiteral("session-cmd"), QStringLiteral("Session command line"), QStringLiteral("command"));
    const QCommandLineOption wallpaperOpt(QStringLiteral("wallpaper"), QStringLiteral("Backdrop image path"), QStringLiteral("path"));

    parser.addOption(uiPathOpt);
    parser.addOption(greetdSockOpt);
    parser.addOption(ipcSockOpt);
    parser.addOption(handoffSockOpt);
    parser.addOption(sessionCmdOpt);
    parser.addOption(wallpaperOpt);
    parser.process(app);

    nadi::setup::OobeController controller;
    if (parser.isSet(greetdSockOpt))
        controller.setGreetdSocketPath(parser.value(greetdSockOpt));
    if (parser.isSet(ipcSockOpt))
        controller.setCompositorIpcSocketPath(parser.value(ipcSockOpt));
    if (parser.isSet(handoffSockOpt))
        controller.setHandoffSocketPath(parser.value(handoffSockOpt));
    if (parser.isSet(sessionCmdOpt)) {
        const QStringList parts = QProcess::splitCommand(parser.value(sessionCmdOpt));
        if (!parts.isEmpty())
            controller.setSessionCommand(parts);
    }
    if (parser.isSet(wallpaperOpt))
        controller.setWallpaperPath(parser.value(wallpaperOpt));

    QQmlApplicationEngine engine;
    nadi::setup::addVeyraUiImportPath(engine, parser.value(uiPathOpt));
    engine.rootContext()->setContextProperty(QStringLiteral("Oobe"), &controller);
    engine.loadFromModule(QStringLiteral("Nadi.Oobe"), QStringLiteral("Main"));
    if (engine.rootObjects().isEmpty())
        return 1;

    return app.exec();
}
