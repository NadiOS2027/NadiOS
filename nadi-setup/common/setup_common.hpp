#pragma once

#include <QQmlApplicationEngine>
#include <QString>

namespace nadi::setup {

void addVeyraUiImportPath(QQmlApplicationEngine& engine, const QString& explicitUiPath = {});
QString readOsName();
QString resolveBackdropWallpaper(const QString& explicitPath = {});
bool detectSystemChineseLocale();
QString trBi(bool chinese, const QString& en, const QString& zh);

} // namespace nadi::setup
