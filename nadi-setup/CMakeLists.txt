cmake_minimum_required(VERSION 3.21)

project(nadi-setup VERSION 0.1.0 LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_AUTOMOC ON)

find_package(Qt6 REQUIRED COMPONENTS Core Gui Qml Quick QuickControls2)

qt_standard_project_setup(REQUIRES 6.5)
qt_policy(SET QTP0004 NEW)

add_library(nadi-setup-common STATIC
    common/setup_common.hpp
    common/setup_common.cpp
)
target_include_directories(nadi-setup-common PUBLIC
    ${CMAKE_CURRENT_SOURCE_DIR}/common
)
target_link_libraries(nadi-setup-common PUBLIC
    Qt6::Core
    Qt6::Gui
    Qt6::Qml
    Qt6::Quick
    Qt6::QuickControls2
)

qt_add_executable(nadi-installer
    installer/main.cpp
    installer/installer_controller.hpp
    installer/installer_controller.cpp
)
qt_add_qml_module(nadi-installer
    URI Nadi.Installer
    VERSION 1.0
    QML_FILES
        installer/qml/Main.qml
)
target_include_directories(nadi-installer PRIVATE installer)
target_link_libraries(nadi-installer PRIVATE nadi-setup-common)
install(TARGETS nadi-installer RUNTIME DESTINATION bin)

qt_add_executable(nadi-oobe
    oobe/main.cpp
    oobe/oobe_controller.hpp
    oobe/oobe_controller.cpp
)
qt_add_qml_module(nadi-oobe
    URI Nadi.Oobe
    VERSION 1.0
    QML_FILES
        oobe/qml/Main.qml
)
target_include_directories(nadi-oobe PRIVATE oobe)
target_link_libraries(nadi-oobe PRIVATE nadi-setup-common)
install(TARGETS nadi-oobe RUNTIME DESTINATION bin)

install(PROGRAMS scripts/nadi-install-backend.sh DESTINATION bin RENAME nadi-install-backend)
install(PROGRAMS scripts/nadi-oobe-apply.py DESTINATION bin RENAME nadi-oobe-apply)
install(FILES data/org.nadios.Installer.desktop DESTINATION share/applications)
