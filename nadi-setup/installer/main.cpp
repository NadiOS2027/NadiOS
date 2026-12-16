#include "installer_controller.hpp"
#include "setup_common.hpp"

#include <QCommandLineOption>
#include <QCommandLineParser>
#include <QGuiApplication>
#include <QMetaObject>
#include <QQmlApplicationEngine>
#include <QQmlContext>
#include <QQuickWindow>

int main(int argc, char* argv[]) {
    QGuiApplication app(argc, argv);
    QCoreApplication::setApplicationName(QStringLiteral("nadi-installer"));
    QCoreApplication::setOrganizationName(QStringLiteral("Nadi OS"));
    QCoreApplication::setApplicationVersion(QStringLiteral("0.1.0"));
    QGuiApplication::setDesktopFileName(QStringLiteral("org.nadios.Installer"));

    QCommandLineParser parser;
    parser.setApplicationDescription(QStringLiteral("Nadi OS Guided UEFI System Installer"));
    parser.addHelpOption();
    parser.addVersionOption();

    const QCommandLineOption uiPathOpt(
        QStringLiteral("ui-path"),
        QStringLiteral("Override QML import path containing Veyra/UI"),
        QStringLiteral("dir"));
    parser.addOption(uiPathOpt);
    parser.process(app);

    nadi::setup::InstallerController controller;
    QQmlApplicationEngine engine;
    nadi::setup::addVeyraUiImportPath(engine, parser.value(uiPathOpt));
    engine.rootContext()->setContextProperty(QStringLiteral("Installer"), &controller);
    engine.loadFromModule(QStringLiteral("Nadi.Installer"), QStringLiteral("Main"));
    if (engine.rootObjects().isEmpty())
        return 1;

    if (auto* window = qobject_cast<QQuickWindow*>(engine.rootObjects().first())) {
        const auto scheduleUpdate = [window]() {
            QMetaObject::invokeMethod(window, &QQuickWindow::requestUpdate, Qt::QueuedConnection);
        };
        QObject::connect(window, &QWindow::widthChanged, window, scheduleUpdate);
        QObject::connect(window, &QWindow::heightChanged, window, scheduleUpdate);
        QObject::connect(window, &QWindow::visibleChanged, window, scheduleUpdate);
    }

    return app.exec();
}
