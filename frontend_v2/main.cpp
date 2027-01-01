#include <QFile>
#include <QFont>
#include <QFontDatabase>
#include <QGuiApplication>
#include <QOpenGLContext>
#include <QOpenGLFunctions>
#include <QQmlApplicationEngine>
#include <QQuickStyle>
#include <QQuickWindow>
#include <QSGRendererInterface>
#include <QSurfaceFormat>
#include <QtQml>
#include <memory>

#include "core/appconfig.hh"
#include "core/appupdate.hh"
#include "core/carmodel.hh"
#include "core/charging/chargingdata.hh"
#include "core/recap/recapdata.hh"
#include "core/idlewatcher.hh"
#include "core/connectionprobe.hh"
#include "core/graphseries.hh"
#include "core/screensaverphotos.hh"
#include "core/screenpower.hh"
#include "core/logger.hh"
#include "core/map/basemapstatus.hh"
#include "core/map/geocoder.hh"
#include "core/map/placenames.hh"
#include "core/map/roadgeometry.hh"
#include "core/map/roadnetwork.hh"
#include "core/media/mediadata.hh"
#include "core/media/mediaimageprovider.hh"
#include "core/media/softlight.hh"
#include "core/media/spectrumlevels.hh"
#include "core/motiontimer.hh"
#include "core/notification/notificationhandler.hh"
#include "core/paireddisplays.hh"
#include "core/qmlnetworkfactory.hh"
#include "core/serverclient.hh"
#include "core/settings.hh"
#include "core/spotifyauth.hh"
#include "core/spotifydevice.hh"
#include "core/logcontrol.hh"
#include "core/systemhistory.hh"
#include "core/systemstatus.hh"
#include "core/usbimport.hh"
#include "core/tesla/carmotion.hh"
#include "core/tesla/tesladata.hh"
#include "core/tesla/teslafieldeditor.hh"
#include "core/tesla/teslahistory.hh"
#include "core/trip/currentdrive.hh"
#include "core/trip/routebands.hh"
#include "core/trip/tripsdata.hh"
#include "core/weather/lightninglayer.hh"
#include "core/weather/weatherdata.hh"

#ifdef FRONTEND_V2_PROTOBOARD
#include "core/reviewsources.hh"
#include <QtQml/QQmlExtensionPlugin>
#include <protoboard.hh>
Q_IMPORT_QML_PLUGIN(ProtoboardPlugin)
#endif

namespace {

QString graphicsApiName(QSGRendererInterface::GraphicsApi api) {
    switch (api) {
    case QSGRendererInterface::OpenGL: return QStringLiteral("OpenGL");
    case QSGRendererInterface::Vulkan: return QStringLiteral("Vulkan");
    case QSGRendererInterface::Direct3D11: return QStringLiteral("Direct3D 11");
    case QSGRendererInterface::Direct3D12: return QStringLiteral("Direct3D 12");
    case QSGRendererInterface::Metal: return QStringLiteral("Metal");
    case QSGRendererInterface::Software: return QStringLiteral("software");
    default: return QString::number(api);
    }
}

// Qt Quick 3D's own shaders come as GLSL 150 (desktop OpenGL 3.2 and up) and GLSL
// ES 300. Below desktop 3.2 it finds neither, its light probe fails, and the 3D car,
// lit by nothing else, draws black. The Pi 4's V3D offers desktop 3.1 and ES 3.1
// (Mesa 26), so ask for ES there; the dev box's desktop 4.x is kept. Runs once the
// application exists and before the window does, as the default format must.
void preferOpenGlEsBelowGl32(const Logger& logger) {
    if (QQuickWindow::graphicsApi() != QSGRendererInterface::OpenGL) {
        return;
    }
    QOpenGLContext desktop;
    if (!desktop.create() || desktop.isOpenGLES()
        || desktop.format().version() >= qMakePair(3, 2)) {
        return;
    }
    QSurfaceFormat es = QSurfaceFormat::defaultFormat();
    es.setRenderableType(QSurfaceFormat::OpenGLES);
    es.setVersion(3, 0);
    QOpenGLContext probe;
    probe.setFormat(es);
    if (!probe.create()) {
        logger.warning(QStringLiteral("Desktop OpenGL here is %1.%2, below Qt Quick 3D's 3.2, "
                                      "and no OpenGL ES either: the 3D car will draw black")
                           .arg(desktop.format().majorVersion())
                           .arg(desktop.format().minorVersion()));
        return;
    }
    logger.info(QStringLiteral("Asking for OpenGL ES: desktop OpenGL here is %1.%2, below "
                               "Qt Quick 3D's 3.2")
                    .arg(desktop.format().majorVersion())
                    .arg(desktop.format().minorVersion()));
    QSurfaceFormat::setDefaultFormat(es);
}

}  // namespace

int main(int argc, char* argv[]) {
    // WSL2 hands the GPU to Linux as /dev/dxg, which Mesa reaches only through its
    // d3d12 driver; asked for nothing, it draws on the CPU (llvmpipe), and the
    // dashboard's car turns at 27 frames a second. /dev/dxg exists only under WSL2,
    // so the Pi, whose GPU Mesa finds by itself, is untouched. Not tested by /dev/dri
    // being absent: WSL2's 6.18 kernel has one, a placeholder (faux_driver) and no
    // GPU. A GALLIUM_DRIVER or LIBGL_ALWAYS_SOFTWARE set by hand wins. Mesa reads it
    // when the window's GL display opens, after the application is constructed.
    if (QFile::exists(QStringLiteral("/dev/dxg")) && qEnvironmentVariableIsEmpty("GALLIUM_DRIVER")
        && qEnvironmentVariableIsEmpty("LIBGL_ALWAYS_SOFTWARE")) {
        qputenv("GALLIUM_DRIVER", QByteArrayLiteral("d3d12"));
    }

    // The in-app on-screen keyboard (the InputPanel in Main.qml). The panel has
    // no physical keyboard, and the host's own squeekboard cannot help: on labwc
    // it sits on the `top` layer and does not draw over a fullscreen surface
    // (labwc#2926). Forced rather than defaulted, because an inherited
    // QT_IM_MODULE would silently leave the text fields untypeable on the device.
    // Read when the application is constructed, so it must be set before that.
    // Not for a protoboard review: typed on the desktop's own keyboard, in a window
    // with no InputPanel, where the virtual keyboard would open a window of its own
    // and take the focus from every note field.
#ifdef FRONTEND_V2_PROTOBOARD
    QStringList arguments;
    for (int i = 0; i < argc; ++i) {
        arguments << QString::fromLocal8Bit(argv[i]);
    }
    const QString reviewRound = protoboard::roundDir(arguments);
#else
    const QString reviewRound;
#endif
    if (reviewRound.isEmpty()) {
        qputenv("QT_IM_MODULE", QByteArrayLiteral("qtvirtualkeyboard"));
    }

    // 8 bits per colour channel. Asked for nothing, the Pi's EGL picks an RGB565
    // config, and the fullscreen window is scanned out in it as is: the backdrop's
    // soft gradients and the frosted glass come out as dither grain. Alpha stays
    // unset, so the window keeps an opaque buffer the compositor can scan out.
    QSurfaceFormat surfaceFormat = QSurfaceFormat::defaultFormat();
    surfaceFormat.setRedBufferSize(8);
    surfaceFormat.setGreenBufferSize(8);
    surfaceFormat.setBlueBufferSize(8);
    // A review runs on a dev box, and protoboard's check of a round offscreen, where
    // Mesa's GLX gives an OpenGL 2.0 compatibility context unless asked for a core one:
    // too old for Qt Quick 3D, and the ES fallback below then brings the app down.
    if (!reviewRound.isEmpty()) {
        surfaceFormat.setVersion(4, 1);
        surfaceFormat.setProfile(QSurfaceFormat::CoreProfile);
    }
    QSurfaceFormat::setDefaultFormat(surfaceFormat);

    QGuiApplication app(argc, argv);

    // Install the logger at INFO first so the AppConfig constructor's own startup
    // warnings land, then re-install at the configured level once it is known.
    // This also routes Qt-internal (QML/Quick) messages through the shared
    // formatter under "qt".
    Logger::install(Logger::Level::Info);
    static const Logger logger = Logger::get("app");

    // Load Gotham Rounded Medium and make it the app-wide default so Qt Quick
    // Text picks it up.
    const int fontId = QFontDatabase::addApplicationFont(
        QStringLiteral(":/resources/fonts/gothamrnd_medium.otf"));
    if (fontId != -1) {
        const QStringList families = QFontDatabase::applicationFontFamilies(fontId);
        if (!families.isEmpty()) {
            app.setFont(QFont(families.at(0)));
        }
    }

    // Settings is constructed BEFORE AppConfig on purpose: it owns the user's
    // saved backend host/port and screensaver timeout, and AppConfig has to see
    // those overrides rather than the environment's values. The socket does not
    // exist yet, so the CONFIG_* wiring is attached further down.
    Settings settings;

    AppConfig config(&settings);
    Logger::install(config.logLevel());
    // The app's own log file, beside the backend's: what the Options view's DEBUG
    // log writes to, and what its Lokit card clears.
    if (!Logger::openFile(Logger::defaultDirectory())) {
        logger.warning(QStringLiteral("No log file in %1; logging to stdout only")
                           .arg(Logger::defaultDirectory()));
    }
    logger.info(QStringLiteral("Starting frontend_v2 | backend=%1:%2")
                    .arg(config.backendHost())
                    .arg(config.backendPort()));
    preferOpenGlEsBelowGl32(logger);

    // Data layer, constructed eagerly and registered before the engine loads so
    // each QML singleton is this exact instance, already subscribed to the
    // socket before the backend's on-connect snapshot burst. Declared before the
    // engine so they outlive it at shutdown.
    ServerClient serverClient(config.backendHost(), config.backendPort());
    // Now that the socket exists, let Settings serve the backend half of the
    // Options view (CONFIG_SCHEMA / CONFIG_SET / CONFIG_RESTART).
    settings.attachServer(&serverClient);
    // The log level (Ylläpito > Lokit) is ONE backend setting for both halves:
    // follow logging.level from the backend's schema — DEBUG included, which the
    // backend returns from by itself once its duration is up
    // (backend/src/system_service/log_level.py). The file takes the level as it
    // is; stdout (the journal) never goes below INFO unless the app was started
    // at DEBUG, the backend's rule. With no backend schema, the configured level.
    QObject::connect(&settings, &Settings::groupsChanged, &app,
                     [&settings, &config, applied = QString()]() mutable {
                         const QString wanted =
                             settings.valueOf(QStringLiteral("logging.level")).toString();
                         if (wanted == applied) {
                             return;
                         }
                         applied = wanted;
                         const Logger::Level startup = config.logLevel();
                         const Logger::Level file =
                             wanted.isEmpty() ? startup : Logger::parseLevel(wanted, startup);
                         const Logger::Level floor = qMin(startup, Logger::Level::Info);
                         Logger::setLevels(qMax(file, floor), file);
                         logger.info(QStringLiteral("Log level %1 (Options view)")
                                         .arg(wanted.isEmpty() ? QStringLiteral("as configured")
                                                               : wanted));
                     });
    TeslaData teslaData(&serverClient);
    // History reads live values off the Tesla singleton (by property id) for the
    // live-graph mode, so it takes a TeslaData pointer.
    TeslaHistory teslaHistory(&serverClient, &teslaData);
    // Trip viewer: request/response over the same socket (TRIP_* codes). No live
    // data, so it only needs the ServerClient.
    TripsData tripsData(&serverClient);
    // The Kartta view's route layer: the drive under way, grown by the live fixes.
    CurrentDrive currentDrive(&serverClient, &teslaData);
    // OSM place names over the map imagery, fetched once per tile and kept on disk.
    PlaceNames placeNames;
    // OSM roads round the car for the 3D car's driving view, fetched once per tile and kept on disk.
    RoadNetwork roadNetwork;
    // Address search and lookup for the Options view's Koti dialog (Nominatim, FMI).
    Geocoder geocoder;
    // Whether MML's tile service answers, so the maps can fall back to EOX's imagery.
    BasemapStatus basemapStatus(config.mapTilesUrl());
    // Charging view: live CHARGER_STREAM (myenergi) + charger-history / month
    // request-response over the same socket.
    ChargingData chargingData(&serverClient);
    // Kooste view: a month's driving and charging, worked out by the backend on request.
    RecapData recapData(&serverClient);
    auto mediaCache = std::make_shared<MediaImageCache>();
    MediaData mediaData(&serverClient, mediaCache);
    WeatherData weatherData(&serverClient);
    // Frontend-owned notifications: observes the data handlers + connection state
    // and renders config/notifications.json rules. Built before the engine so it
    // is subscribed before serverClient.start() fires the first connect.
    NotificationHandler notificationHandler(&teslaData, &serverClient);
    // Inactivity watcher driving the screensaver: installs an app-wide event
    // filter (needs qApp, already constructed above). Starts at AppConfig's
    // timeout; Main.qml pushes later changes.
    IdleWatcher idleWatcher(config.screensaverTimeoutMs());
    // Panel power-down, a longer step beyond the screensaver. Driven by the same
    // activity stream; its settings are pushed from Main.qml, so it stays
    // disarmed until the user enables it. It only DECIDES — backend/display_service
    // does the switching, because system calls belong to the backend.
    ScreenPower screenPower;
    screenPower.attachServer(&serverClient);
    // One-shot reachability check for the backend address settings. Independent of
    // serverClient, which owns the live session and must keep reconnecting.
    ConnectionProbe connectionProbe;
    // The screensaver's fixed photo folder: its path and a live photo count.
    // Touches no socket, so there is nothing to attach.
    ScreensaverPhotos screensaverPhotos;
    // The dashboard's 3D car: the folder its model is imported into, outside git.
    CarModel carModel;
    // The Options view's screensaver photo import from a USB stick. The backend
    // lists, mounts and copies; this side only runs the dialog.
    UsbImport usbImport;
    usbImport.attachServer(&serverClient);
    // The Options view's maintenance dashboard. Polls only while its panel is on
    // screen, so a settings screen nobody opened costs nothing.
    SystemStatus systemStatus;
    systemStatus.attachServer(&serverClient);
    // The Järjestelmän tila graphs. The backend samples all the time; this side
    // fetches only while the graphs are on screen.
    SystemHistory systemHistory;
    systemHistory.attachServer(&serverClient);
    // Ylläpito > Lokit: clears this half's log files itself and asks the
    // backend to clear its own.
    LogControl logControl;
    logControl.attachServer(&serverClient);
    // Spotify re-authorization. Entirely the backend's job — it opens the consent
    // page in the host browser and catches the redirect — so this side only tracks
    // progress for the dialog.
    SpotifyAuth spotifyAuth;
    spotifyAuth.attachServer(&serverClient);
    // Spotify device identification, the sibling of the above: the backend scans
    // for the device that is actually playing so spotifyDeviceId can be fixed
    // from the dashboard instead of over SSH.
    SpotifyDevice spotifyDevice;
    spotifyDevice.attachServer(&serverClient);
    // In-place app updates. The backend does the git work, the dependency sync
    // and the rebuild; this side picks a channel, shows progress, and restarts
    // itself when told so the binary that was just replaced is the one running.
    AppUpdate appUpdate;
    appUpdate.attachServer(&serverClient);
    // The Options view's telemetry-field table: which fields are saved to history
    // and how the History graph draws them, edited in the backend's config.json.
    TeslaFieldEditor teslaFields;
    teslaFields.attachServer(&serverClient);
    // Ylläpito > Näytöt: the displays logged in to the backend, and revoking one.
    PairedDisplays pairedDisplays;
    pairedDisplays.attachServer(&serverClient);
    QObject::connect(&idleWatcher, &IdleWatcher::activity, &screenPower,
                     &ScreenPower::onActivity);

    // Pin the Qt Quick Controls style to Basic — the style the custom control
    // styling (e.g. TripComboBox's themed field / popup / delegate) is written for.
    // Without this the platform default wins: on Windows that's the native style,
    // which refuses ComboBox background/contentItem customization (it warns and
    // renders native). Must be set before the engine loads any Controls.
    QQuickStyle::setStyle(QStringLiteral("Basic"));

    // Declared before the engine, which does not own it and must not outlive it.
    QmlNetworkFactory networkFactory;
    QQmlApplicationEngine engine;
    engine.setNetworkAccessManagerFactory(&networkFactory);
    // The engine takes ownership of the image provider; it shares the cache with
    // MediaData via shared_ptr, so neither dangles regardless of teardown order.
    engine.addImageProvider(QStringLiteral("media"), new MediaImageProvider(mediaCache));

    qmlRegisterType<GraphSeries>("frontend_v2", 1, 0, "GraphSeries");
    qmlRegisterType<SpectrumLevels>("frontend_v2", 1, 0, "SpectrumLevels");
    qmlRegisterType<SoftLight>("frontend_v2", 1, 0, "SoftLight");
    qmlRegisterType<LightningLayer>("frontend_v2", 1, 0, "LightningLayer");
    qmlRegisterType<CarMotion>("frontend_v2", 1, 0, "CarMotion");
    qmlRegisterType<MotionTimer>("frontend_v2", 1, 0, "MotionTimer");
    qmlRegisterType<RoadGeometry>("frontend_v2", 1, 0, "RoadGeometry");
    qmlRegisterUncreatableType<RouteBands>("frontend_v2", 1, 0, "RouteBands",
                                           QStringLiteral("Trips.route and CurrentDrive.route hold one"));
    qmlRegisterSingletonInstance("frontend_v2", 1, 0, "App", &config);
    qmlRegisterSingletonInstance("frontend_v2", 1, 0, "Server", &serverClient);
    qmlRegisterSingletonInstance("frontend_v2", 1, 0, "Tesla", &teslaData);
    qmlRegisterSingletonInstance("frontend_v2", 1, 0, "History", &teslaHistory);
    qmlRegisterSingletonInstance("frontend_v2", 1, 0, "Trips", &tripsData);
    qmlRegisterSingletonInstance("frontend_v2", 1, 0, "CurrentDrive", &currentDrive);
    qmlRegisterSingletonInstance("frontend_v2", 1, 0, "PlaceNames", &placeNames);
    qmlRegisterSingletonInstance("frontend_v2", 1, 0, "Roads", &roadNetwork);
    qmlRegisterSingletonInstance("frontend_v2", 1, 0, "Geocoder", &geocoder);
    qmlRegisterSingletonInstance("frontend_v2", 1, 0, "Basemap", &basemapStatus);
    qmlRegisterSingletonInstance("frontend_v2", 1, 0, "Charging", &chargingData);
    qmlRegisterSingletonInstance("frontend_v2", 1, 0, "Recap", &recapData);
    qmlRegisterSingletonInstance("frontend_v2", 1, 0, "Media", &mediaData);
    qmlRegisterSingletonInstance("frontend_v2", 1, 0, "Weather", &weatherData);
    qmlRegisterSingletonInstance("frontend_v2", 1, 0, "Notifications", &notificationHandler);
    qmlRegisterSingletonInstance("frontend_v2", 1, 0, "Idle", &idleWatcher);
    qmlRegisterSingletonInstance("frontend_v2", 1, 0, "Display", &screenPower);
    qmlRegisterSingletonInstance("frontend_v2", 1, 0, "Probe", &connectionProbe);
    qmlRegisterSingletonInstance("frontend_v2", 1, 0, "Photos", &screensaverPhotos);
    qmlRegisterSingletonInstance("frontend_v2", 1, 0, "CarModel", &carModel);
    qmlRegisterSingletonInstance("frontend_v2", 1, 0, "UsbImport", &usbImport);
    qmlRegisterSingletonInstance("frontend_v2", 1, 0, "System", &systemStatus);
    qmlRegisterSingletonInstance("frontend_v2", 1, 0, "SystemHistory", &systemHistory);
    qmlRegisterSingletonInstance("frontend_v2", 1, 0, "Logs", &logControl);
    qmlRegisterSingletonInstance("frontend_v2", 1, 0, "SpotifyAuth", &spotifyAuth);
    qmlRegisterSingletonInstance("frontend_v2", 1, 0, "SpotifyDevice", &spotifyDevice);
    qmlRegisterSingletonInstance("frontend_v2", 1, 0, "Updater", &appUpdate);
    qmlRegisterSingletonInstance("frontend_v2", 1, 0, "TeslaFields", &teslaFields);
    qmlRegisterSingletonInstance("frontend_v2", 1, 0, "PairedDisplays", &pairedDisplays);
    qmlRegisterSingletonInstance("frontend_v2", 1, 0, "Settings", &settings);

    QObject::connect(
        &engine, &QQmlApplicationEngine::objectCreationFailed, &app,
        []() { QCoreApplication::exit(-1); }, Qt::QueuedConnection);
#ifdef FRONTEND_V2_PROTOBOARD
    // A prototype review instead of the dashboard (tools/protoboard): the review window in
    // this engine, so prototypes use the app's own components and singletons, fed by the
    // round's scenarios. No backend: its packets would overwrite the scenarios' data.
    if (!reviewRound.isEmpty()) {
        const bool opened = protoboard::open(engine, reviewRound, {
            new CarSource(&serverClient, &engine),
            new ChargerSource(&serverClient, &engine),
            new GridPhasesSource(&serverClient, &chargingData, &engine),
        });
        return opened ? QCoreApplication::exec() : 1;
    }
#endif
    engine.loadFromModule("frontend_v2", "Main");

    if (auto* window = qobject_cast<QQuickWindow*>(engine.rootObjects().value(0))) {
        // The tap that wakes a dark panel presses nothing under it (#95).
        screenPower.guardInput(window);

        // What draws the window, logged once, with a warning when it is the CPU: Mesa
        // falls back to llvmpipe without a word, and every animation then stutters. On
        // the render thread, where the scene graph's GL context is current.
        QObject::connect(
            window, &QQuickWindow::sceneGraphInitialized, window,
            [window] {
                const auto api = window->rendererInterface()->graphicsApi();
                QString renderer = QStringLiteral("-");
                if (QOpenGLContext* gl = QOpenGLContext::currentContext()) {
                    QOpenGLFunctions* f = gl->functions();
                    renderer = QStringLiteral("%1, %2").arg(
                        QString::fromUtf8(reinterpret_cast<const char*>(f->glGetString(GL_RENDERER))),
                        QString::fromUtf8(reinterpret_cast<const char*>(f->glGetString(GL_VERSION))));
                }
                const QString details = QStringLiteral("api=%1 renderer=%2")
                                            .arg(graphicsApiName(api), renderer);
                if (api == QSGRendererInterface::Software
                    || renderer.contains(QLatin1String("llvmpipe"))
                    || renderer.contains(QLatin1String("softpipe"))) {
                    logger.warning(QStringLiteral("Drawing on the CPU, not the GPU: motion will "
                                                  "stutter | %1").arg(details));
                } else {
                    logger.info(QStringLiteral("Drawing on the GPU | %1").arg(details));
                }
            },
            static_cast<Qt::ConnectionType>(Qt::DirectConnection | Qt::SingleShotConnection));
    }

    serverClient.start();

    return QCoreApplication::exec();
}
