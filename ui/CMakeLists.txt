cmake_minimum_required(VERSION 3.21)

project(NoNameOS VERSION 0.1.2 LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

find_package(Qt6 6.8 REQUIRED COMPONENTS Quick Network Multimedia LinguistTools)
# Qt's platform interface (qpa/qplatformnativeinterface.h): the box's graphics connector hides our
# layer during a handover (BridgeBackend::updateLayer)
find_package(Qt6 REQUIRED COMPONENTS GuiPrivate)

qt_standard_project_setup(REQUIRES 6.8)

qt_add_executable(nonameos
    src/main.cpp
    src/logging/Log.h
    src/logging/Log.cpp
    src/dev/TestScreens.h
    src/dev/TestScreens.cpp
)

set_source_files_properties(qml/design/Tokens.qml qml/components/Session.qml qml/components/Notifications.qml qml/components/IconCache.qml qml/components/TimerBook.qml qml/components/DishBook.qml PROPERTIES
    QT_QML_SINGLETON_TYPE TRUE
)

qt_add_qml_module(nonameos
    URI NoNameOS
    VERSION 1.0
    QML_FILES
        qml/Main.qml
        qml/design/Tokens.qml
        qml/design/Focusable.qml
        qml/design/FocusRow.qml
        qml/design/ScreenFrame.qml
        qml/design/HintBar.qml
        qml/design/Panel.qml
        qml/design/PillButton.qml
        qml/design/ButtonRow.qml
        qml/design/StatusLabel.qml
        qml/design/StatusIcon.qml
        qml/design/DividedList.qml
        qml/design/ListRow.qml
        qml/components/HandoverLayer.qml
        qml/components/HandoverStuck.qml
        qml/components/StandbyLayer.qml
        qml/components/PerfRun.qml
        qml/components/PerfOverlay.qml
        qml/components/ScreenTour.qml
        qml/components/ProgressLine.qml
        qml/components/Logo.qml
        qml/components/Clock.qml
        qml/components/Backdrop.qml
        qml/components/LiveVideo.qml
        qml/components/PlayerNotice.qml
        qml/components/Session.qml
        qml/components/Notifications.qml
        qml/components/IconCache.qml
        qml/components/TimerBook.qml
        qml/components/DishBook.qml
        qml/components/DishRow.qml
        qml/components/DishWindow.qml
        qml/components/TimerMark.qml
        qml/components/TimerToast.qml
        qml/components/TuneText.qml
        qml/components/NetworkWindow.qml
        qml/components/TimerWindow.qml
        qml/components/RecordingWindow.qml
        qml/components/RecordingAsk.qml
        qml/components/NotificationBell.qml
        qml/components/UpdateNotice.qml
        qml/components/NotificationsPanel.qml
        qml/components/LineGlyph.qml
        qml/components/Infobar.qml
        qml/components/UnifiedInfobar.qml
        qml/components/BroadcastInfobar.qml
        qml/components/BroadcastTop.qml
        qml/components/TrackPanel.qml
        qml/components/PlayerPanel.qml
        qml/components/VolumeBar.qml
        qml/components/ChannelLogo.qml
        qml/components/NameLogo.qml
        qml/components/BacklitPlate.qml
        qml/components/TileRimShape.qml
        qml/components/ChannelCard.qml
        qml/components/HomeRow.qml
        qml/components/Zellige.qml
        qml/components/PasswordKeyboard.qml
        qml/components/SetupPassword.qml
        qml/components/SetupDish.qml
        qml/components/SetupPicture.qml
        qml/components/VideoModeKeep.qml
        qml/components/TickMark.qml
        qml/components/SetupNetwork.qml
        qml/components/SetupWatch.qml
        qml/components/SetupProfile.qml
        qml/components/ProfileIcon.qml
        qml/components/SetupIptv.qml
        qml/components/SetupSignal.qml
        qml/components/SetupScan.qml
        qml/components/SetupLists.qml
        qml/components/SharpnessKeep.qml
        qml/components/PictureSafety.qml
        qml/components/AppIcon.qml
        qml/components/LineChart.qml
        qml/components/RingGauge.qml
        qml/components/AppArt.qml
        qml/components/AppFace.qml
        qml/components/StoreTileArt.qml
        qml/components/SlateTileArt.qml
        qml/components/InfobarBanner.qml
        qml/components/StoreDetails.qml
        qml/components/PluginInstallDialog.qml
        qml/components/FocusShine.qml
        qml/components/HomeAppCard.qml
        qml/components/SettingsIcon.qml
        qml/components/IptvText.qml
        qml/components/IptvAccountForm.qml
        qml/components/IptvGuidePanel.qml
        qml/screens/ChannelList.qml
        qml/screens/Home.qml
        qml/screens/Watch.qml
        qml/screens/Guide.qml
        qml/screens/Search.qml
        qml/screens/Licenses.qml
        qml/screens/SoftwareUpdate.qml
        qml/screens/Feeds.qml
        qml/screens/SettingsScreen.qml
        qml/screens/DesignCheck.qml
        qml/screens/Setup.qml
        qml/screens/ProfileScreen.qml
        qml/screens/AccessScreen.qml
        qml/screens/ListsScreen.qml
        qml/screens/Apps.qml
        qml/screens/IptvApp.qml
        qml/screens/BoxHealth.qml
        qml/screens/Timers.qml
        qml/screens/NetworkScreen.qml
        qml/screens/DishScreen.qml
        qml/screens/FinderScreen.qml
        qml/screens/ScanScreen.qml
        qml/screens/Recordings.qml
    SOURCES
        src/design/JsonFile.h
        src/design/JsonFile.cpp
        src/design/Skin.h
        src/design/Skin.cpp
        src/design/ThemeCheck.h
        src/design/ThemeCheck.cpp
        src/design/ThemeStyle.h
        src/design/ThemeStyle.cpp
        src/design/Styles.h
        src/design/Styles.cpp
        src/design/SafeFile.h
        src/design/Branding.h
        src/design/Branding.cpp
        src/i18n/Language.h
        src/i18n/Language.cpp
        src/settings/Settings.h
        src/settings/Settings.cpp
        src/input/Remote.h
        src/input/Remote.cpp
        src/input/BoxRemote.h
        src/input/BoxRemote.cpp
        src/backend/Backend.h
        src/backend/Backend.cpp
        src/backend/BackendIptv.cpp
        src/backend/FakeBackend.h
        src/backend/FakeBackend.cpp
        src/backend/FakePlugins.cpp
        src/backend/FakeTimers.cpp
        src/backend/FakeNetwork.cpp
        src/backend/FakeDish.cpp
        src/backend/FakeRecordings.cpp
        src/backend/FakeIptv.h
        src/backend/FakeIptv.cpp
        src/backend/OpenWebifBackend.h
        src/backend/OpenWebifBackend.cpp
        src/backend/BridgeClient.h
        src/backend/BridgeClient.cpp
        src/backend/BridgeBackend.h
        src/backend/BridgeBackend.cpp
        src/backend/StepAside.h
        src/backend/StepAside.cpp
        src/backend/PiconImages.cpp
        src/backend/AppIconImages.h
        src/backend/AppIconImages.cpp
        src/backend/StoreImages.h
        src/backend/StoreImages.cpp
        src/backend/AppsModel.h
        src/backend/AppsModel.cpp
        src/backend/ChannelModel.h
        src/backend/ChannelModel.cpp
        src/backend/IptvChannelModel.h
        src/backend/IptvChannelModel.cpp
        src/modules/Modules.h
        src/modules/Modules.cpp
        src/logging/LogExport.h
        src/logging/LogExport.cpp
        src/logging/PerfMeter.h
        src/logging/PerfMeter.cpp
)

# Branding lives at the repository root so it can be changed in one place.
set(BRANDING_FILE ${CMAKE_CURRENT_SOURCE_DIR}/../branding/branding.json)
set_source_files_properties(${BRANDING_FILE} PROPERTIES QT_RESOURCE_ALIAS branding/branding.json)
# The logo pictures (owner's own, 13 Dec) sit next to the name in the branding folder
set(BRANDING_LOGO_MAIN ${CMAKE_CURRENT_SOURCE_DIR}/../branding/galiton-logo-main.png)
set(BRANDING_LOGO_ACCENT ${CMAKE_CURRENT_SOURCE_DIR}/../branding/galiton-logo-accent.png)
set_source_files_properties(${BRANDING_LOGO_MAIN} PROPERTIES QT_RESOURCE_ALIAS branding/galiton-logo-main.png)
set_source_files_properties(${BRANDING_LOGO_ACCENT} PROPERTIES QT_RESOURCE_ALIAS branding/galiton-logo-accent.png)

# About -> Licenses: one list per box (build/tools/licenses.py <box>), all built in; the program
# picks the box's own list at run time (Branding::licences, audit F07)
file(GLOB LICENCE_LISTS RELATIVE ${CMAKE_CURRENT_SOURCE_DIR} CONFIGURE_DEPENDS licenses/*.json)

qt_add_resources(nonameos "assets"
    PREFIX "/"
    FILES
        skins/default/theme.json
        skins/sand/theme.json
        skins/obsidian/theme.json
        keymaps/pc.json
        keymaps/remote.json
        modules/teletext/manifest.json
        modules/cimenu/manifest.json
        modules/plugins/manifest.json
        assets/fonts/ReadexPro-Variable.ttf
        assets/apps/iptv.png
        assets/apps/health.png
        assets/apps/iptv-full.jpg
        assets/apps/health-full.jpg
        assets/test/logo-wide.png
        assets/test/logo-tall.png
        ${LICENCE_LISTS}
        ${BRANDING_FILE}
        ${BRANDING_LOGO_MAIN}
        ${BRANDING_LOGO_ACCENT}
)

target_include_directories(nonameos PRIVATE src src/dev src/design src/i18n src/settings src/input src/backend src/modules src/logging)

# Translations: English is the source language; French and Arabic from day one.
qt_add_translations(nonameos
    TS_FILES
        i18n/nonameos_en.ts
        i18n/nonameos_fr.ts
        i18n/nonameos_ar.ts
    SOURCE_TARGETS nonameos
    # Our own style packages (ui/styles) use the app's translations
    SOURCES
        styles/infobar/slate/SlateInfobar.qml
        styles/infobar/slate/SlateTopStrip.qml
        styles/infobar/cinematic/CinematicInfobar.qml
    RESOURCE_PREFIX /i18n
)
# The image recipe passes its package revision (PR, e.g. r48) so About and the log show the same
# version as the box's package list ("0.1.2-r48"). PC builds leave it empty and show "0.1.2".
set(NONAMEOS_REVISION "" CACHE STRING "Package revision from the image recipe (e.g. r48)")
if(NONAMEOS_REVISION)
    set(NONAMEOS_VERSION_STRING "${PROJECT_VERSION}-${NONAMEOS_REVISION}")
else()
    set(NONAMEOS_VERSION_STRING "${PROJECT_VERSION}")
endif()
target_compile_definitions(nonameos PRIVATE PROJECT_VERSION_STRING="${NONAMEOS_VERSION_STRING}")
# PC fake store (FakeBackend): our style packages in ui/styles act as the feed
target_compile_definitions(nonameos PRIVATE NONAMEOS_SOURCE_STYLES="${CMAKE_CURRENT_SOURCE_DIR}/styles")
# PC only: the plugin tile pack of the repository (on a box the bridge names the files)
if(NOT CMAKE_CROSSCOMPILING)
    target_compile_definitions(nonameos PRIVATE NONAMEOS_SOURCE_TILES="${CMAKE_CURRENT_SOURCE_DIR}/../branding/plugin-logos/tiles")
endif()

# Software update (bug 4): the forum beta image has no public feed yet, so its recipe turns this OFF
# and Settings shows no Software update row. PC builds and the owner's test images keep it ON.
# SECURITY-CRITICAL (update path): needs human review.
option(NONAMEOS_SOFTWARE_UPDATE "Show Settings > Box > Software update" ON)
target_compile_definitions(nonameos PRIVATE NONAMEOS_SOFTWARE_UPDATE=$<BOOL:${NONAMEOS_SOFTWARE_UPDATE}>)

# Test screens (docs/DECISIONS.md "Test screens from a folder"): screen files from a folder on the box
# replace the built-in ones, so a look change shows on the TV after a UI restart, without a build.
# PC builds and the owner's test packages (TEST_IMAGE=1) keep it ON; public images turn it OFF.
# SECURITY-CRITICAL (runs QML from a folder): needs human review.
option(NONAMEOS_TEST_SCREENS "Allow screen files from the test-screens folder" ON)
target_compile_definitions(nonameos PRIVATE NONAMEOS_TEST_SCREENS=$<BOOL:${NONAMEOS_TEST_SCREENS}>)

# Test builds only: lets Qt's QML profiler connect (QML_DEBUG_ARGS=port:3768 at start). It opens a
# network port, so it is OFF by default and never in images or feed packages.
# SECURITY-CRITICAL (debug port): needs human review if this default ever changes.
option(NONAMEOS_QML_DEBUG "Allow the QML profiler to connect (test builds only)" OFF)
if(NONAMEOS_QML_DEBUG)
    target_compile_definitions(nonameos PRIVATE QT_QML_DEBUG)
    message(WARNING "NONAMEOS_QML_DEBUG is on: test build only, never publish it")
endif()

target_link_libraries(nonameos PRIVATE Qt6::Quick Qt6::Network Qt6::Multimedia Qt6::GuiPrivate)

set_target_properties(nonameos PROPERTIES
    WIN32_EXECUTABLE TRUE
)

# Used by the box image build (meta-nonameos); everything else is inside the program as resources.
include(GNUInstallDirs)
install(TARGETS nonameos RUNTIME DESTINATION ${CMAKE_INSTALL_BINDIR})

# PC unit tests for C++ helpers (log export). OFF by default, so the box build never needs Qt Test.
# Build and run: cmake -DNONAMEOS_TESTS=ON ..., then run tst_logexport, tst_settings and tst_appsmodel.
option(NONAMEOS_TESTS "Build the PC unit tests" OFF)
if(NONAMEOS_TESTS)
    find_package(Qt6 REQUIRED COMPONENTS Test Qml)
    qt_add_executable(tst_logexport
        tests/tst_logexport.cpp
        src/logging/Log.cpp
        src/logging/LogExport.cpp
    )
    set_target_properties(tst_logexport PROPERTIES AUTOMOC ON)
    target_include_directories(tst_logexport PRIVATE src)
    target_compile_definitions(tst_logexport PRIVATE
        MASK_CASES="${CMAKE_CURRENT_SOURCE_DIR}/../bridge/tests/mask_cases.json")
    target_link_libraries(tst_logexport PRIVATE Qt6::Test Qt6::Gui Qt6::Qml)

    # Settings store: profiles, old files, hard cases
    qt_add_executable(tst_settings
        tests/tst_settings.cpp
        src/settings/Settings.cpp
        src/design/JsonFile.cpp
        src/logging/Log.cpp
    )
    set_target_properties(tst_settings PROPERTIES AUTOMOC ON)
    target_include_directories(tst_settings PRIVATE src)
    target_link_libraries(tst_settings PRIVATE Qt6::Test Qt6::Gui Qt6::Qml)

    # My apps lines: default pins, new plugins, moves, saving
    qt_add_executable(tst_appsmodel
        tests/tst_appsmodel.cpp
        src/backend/AppsModel.cpp
        src/settings/Settings.cpp
        src/design/JsonFile.cpp
        src/logging/Log.cpp
    )
    set_target_properties(tst_appsmodel PROPERTIES AUTOMOC ON)
    target_include_directories(tst_appsmodel PRIVATE src)
    target_link_libraries(tst_appsmodel PRIVATE Qt6::Test Qt6::Gui Qt6::Qml)

    # Style packages: manifest checks (docs/DECISIONS.md "Styles shipped separately in the store")
    qt_add_executable(tst_styles
        tests/tst_styles.cpp
        src/design/Styles.cpp
        src/logging/Log.cpp
    )
    set_target_properties(tst_styles PROPERTIES AUTOMOC ON)
    target_include_directories(tst_styles PRIVATE src)
    target_link_libraries(tst_styles PRIVATE Qt6::Test Qt6::Gui Qt6::Qml)

    # Themes: format 1 and the checker (docs/DECISIONS.md "Custom themes", step B)
    qt_add_executable(tst_themes
        tests/tst_themes.cpp
        src/design/ThemeCheck.cpp
        src/design/ThemeStyle.cpp
        src/design/JsonFile.cpp
        src/logging/Log.cpp
    )
    set_target_properties(tst_themes PROPERTIES AUTOMOC ON)
    target_include_directories(tst_themes PRIVATE src)
    target_compile_definitions(tst_themes PRIVATE NONAMEOS_SKINS_DIR="${CMAKE_CURRENT_SOURCE_DIR}/skins")
    target_link_libraries(tst_themes PRIVATE Qt6::Test Qt6::Gui Qt6::Qml)

    # Box remote: which input devices count as remotes (every box, docs/DECISIONS.md "More box models")
    qt_add_executable(tst_boxremote
        tests/tst_boxremote.cpp
        src/input/BoxRemote.cpp
        src/logging/Log.cpp
    )
    set_target_properties(tst_boxremote PROPERTIES AUTOMOC ON)
    target_include_directories(tst_boxremote PRIVATE src)
    target_link_libraries(tst_boxremote PRIVATE Qt6::Test Qt6::Gui Qt6::Qml)

    # Reading the box's channel lists again, and the guide after an EPG Import run (fake bridge)
    find_package(Qt6 REQUIRED COMPONENTS Test Qml Quick Network GuiPrivate)
    qt_add_executable(tst_bridgereload
        tests/tst_bridgereload.cpp
        src/backend/Backend.cpp
        src/backend/BackendIptv.cpp
        src/backend/BridgeBackend.cpp
        src/backend/BridgeClient.cpp
        src/backend/PiconImages.cpp
        src/backend/AppIconImages.cpp
        src/backend/StoreImages.cpp
        src/backend/StepAside.cpp
        src/input/BoxRemote.cpp
        src/logging/Log.cpp
    )
    set_target_properties(tst_bridgereload PROPERTIES AUTOMOC ON)
    target_include_directories(tst_bridgereload PRIVATE src)
    target_link_libraries(tst_bridgereload PRIVATE Qt6::Test Qt6::Quick Qt6::Qml Qt6::Network Qt6::GuiPrivate)

    # Stepping aside for Enigma2 on boxes without the layer switch (Trio 4K): order, failures, clearing
    qt_add_executable(tst_stepaside
        tests/tst_stepaside.cpp
        src/backend/StepAside.cpp
        src/logging/Log.cpp
    )
    set_target_properties(tst_stepaside PROPERTIES AUTOMOC ON)
    target_include_directories(tst_stepaside PRIVATE src)
    target_link_libraries(tst_stepaside PRIVATE Qt6::Test Qt6::Gui Qt6::Qml)

    # About -> Licenses: the name that picks the box's list
    qt_add_executable(tst_branding
        tests/tst_branding.cpp
        src/design/Branding.cpp
        src/design/JsonFile.cpp
        src/logging/Log.cpp
    )
    set_target_properties(tst_branding PROPERTIES AUTOMOC ON)
    target_include_directories(tst_branding PRIVATE src)
    target_link_libraries(tst_branding PRIVATE Qt6::Test Qt6::Gui Qt6::Qml)

    # Store pictures (catalog tiles and previews): PNG only, size limits, checked before decoding
    qt_add_executable(tst_storeimages
        tests/tst_storeimages.cpp
        src/backend/StoreImages.cpp
        src/logging/Log.cpp
    )
    set_target_properties(tst_storeimages PROPERTIES AUTOMOC ON)
    target_include_directories(tst_storeimages PRIVATE src)
    target_link_libraries(tst_storeimages PRIVATE Qt6::Test Qt6::Quick Qt6::Qml)

    # Plugin tiles' glass colour from each logo (colourful, grey, see-through), and the checked way in
    qt_add_executable(tst_appiconimages
        tests/tst_appiconimages.cpp
        src/backend/AppIconImages.cpp
        src/logging/Log.cpp
    )
    set_target_properties(tst_appiconimages PROPERTIES AUTOMOC ON)
    target_include_directories(tst_appiconimages PRIVATE src)
    target_link_libraries(tst_appiconimages PRIVATE Qt6::Test Qt6::Quick Qt6::Qml)
endif()
