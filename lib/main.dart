import 'package:anx_reader/utils/toast/common.dart';
import 'package:anx_reader/service/receive_file/external_book_inbox.dart';
import 'package:anx_reader/service/receive_file/receive_share.dart';

import 'dart:io';

import 'package:anx_reader/service/feedback/runtime_diagnostics.dart';
import 'package:anx_reader/service/linked_books.dart';
import 'package:anx_reader/widgets/common/app_scroll_behavior.dart';

import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:anx_reader/utils/app_motion.dart';
import 'package:anx_reader/widgets/app_route_surface.dart';
import 'package:anx_reader/utils/app_version.dart';
import 'package:anx_reader/service/app_brightness.dart';
import 'package:anx_reader/service/app_icons.dart';
import 'package:anx_reader/utils/reader_route_observer.dart';
import 'package:anx_reader/service/feedback/crash_journal.dart';
import 'package:anx_reader/service/knowledge/bundled_model_defaults.dart';
import 'package:anx_reader/service/knowledge/book_knowledge_index_queue.dart';
import 'package:anx_reader/utils/webView/anx_headless_webview.dart';

import 'package:anx_reader/config/app_identity.dart';
import 'package:anx_reader/utils/platform_utils.dart';

import 'package:anx_reader/config/shared_preference_provider.dart';
import 'package:anx_reader/dao/database.dart';
import 'package:anx_reader/enums/sync_direction.dart';
import 'package:anx_reader/enums/sync_trigger.dart';
import 'package:anx_reader/l10n/generated/L10n.dart';
import 'package:anx_reader/l10n/app_language.dart';
import 'package:anx_reader/models/window_info.dart';
import 'package:anx_reader/page/home_page.dart';
import 'package:anx_reader/page/reading_page.dart';
import 'package:anx_reader/page/android_storage_startup.dart';
import 'package:anx_reader/page/migration_page.dart';
import 'package:anx_reader/service/book_player/book_player_server.dart';
import 'package:anx_reader/service/network/http_proxy_overrides.dart';
import 'package:anx_reader/service/plugins/plugin_host.dart';
import 'package:anx_reader/service/tts/tts_handler.dart';
import 'package:anx_reader/service/tts/media_diagnostics.dart';
import 'package:anx_reader/utils/get_path/macos_migration.dart';
import 'package:anx_reader/utils/import_book.dart';
import 'package:anx_reader/utils/color_scheme.dart';
import 'package:anx_reader/utils/error/common.dart';
import 'package:anx_reader/utils/get_path/get_base_path.dart';
import 'package:anx_reader/utils/get_path/android_storage.dart';
import 'package:anx_reader/utils/get_path/storage_migration.dart';
import 'package:anx_reader/utils/log/common.dart';
import 'package:anx_reader/utils/window_position_validator.dart';
import 'package:anx_reader/providers/sync.dart';
import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:heroine/heroine.dart';
import 'package:provider/provider.dart' as provider;
import 'package:window_manager/window_manager.dart';
import 'package:app_links/app_links.dart';
import 'package:anx_reader/service/bangumi/bangumi_oauth_inbox.dart';
import 'package:anx_reader/service/notes/reading_link.dart';

final navigatorKey = GlobalKey<NavigatorState>();
late AudioHandler audioHandler;
final heroineController = HeroineController();

/// Whether macOS data migration is needed (checked at startup)
bool _needsMigration = false;
MigrationCheckResult? _migrationCheckResult;

Future<void> main(List<String> arguments) async {
  ModuWidgetsBinding();
  // Start the cold-start clock on the first statement: every later stage is
  // reported relative to this point, so a slow launch can be attributed.
  RuntimeDiagnostics.start('unknown');
  // Shelf covers are decoded at a handful of quantized widths (96..600), so a
  // modestly larger cache keeps a long scrolling session from constantly
  // evicting and re-decoding the same covers. Defaults are 100MB / 1000 images.
  PaintingBinding.instance.imageCache.maximumSizeBytes = 180 * 1024 * 1024;
  PaintingBinding.instance.imageCache.maximumSize = 1200;
  listenForExternalBooks();
  externalBookInbox.add(arguments);
  // Listen before storage prompts/migration. The inbox waits for a usable home
  // navigator, and keeps only the latest request rather than dropping cold links.
  if (!AnxPlatform.isOhos && !Platform.isLinux) {
    AppLinks().stringLinkStream.listen((raw) {
      readingLinkInbox.add(raw);
      // The Bangumi OAuth callback uses the app's own custom scheme.
      bangumiOAuthInbox.add(raw);
      // Apple native callbacks stage security-scoped documents; Android/Harmony
      // use share_handler to resolve content providers before reaching Dart.
      if (Platform.isWindows) externalBookInbox.add([raw]);
    }, onError: (_) {});
  }
  if (Platform.isLinux) {
    const MethodChannel('gtk/application').setMethodCallHandler((call) async {
      final List<String> paths;
      if (call.method == 'command-line') {
        paths = (call.arguments as List).cast<String>();
      } else if (call.method == 'open') {
        paths = ((call.arguments as Map)['files'] as List).cast<String>();
      } else {
        return;
      }
      for (final value in paths) {
        readingLinkInbox.add(value);
      }
      externalBookInbox.add(paths);
    });
  }
  for (final value in arguments) {
    readingLinkInbox.add(value);
    // A cold start can carry the Bangumi OAuth callback on the command line.
    bangumiOAuthInbox.add(value);
  }
  // Record startup failures too; AnxError later installs the normal handlers
  // with the same journal calls once ordinary logging is initialized.
  FlutterError.onError = (details) {
    CrashJournal.recordError(details.exception, details.stack, framework: true);
    FlutterError.presentError(details);
  };
  PlatformDispatcher.instance.onError = (error, stack) {
    CrashJournal.recordError(error, stack);
    return false;
  };
  LicenseRegistry.addLicense(() async* {
    for (final entry in {
      'Modu': 'LICENSE',
      'Anx Reader': 'LICENSES/Anx-Reader-MIT.txt',
      'ReadAny': 'LICENSES/ReadAny-GPL-3.0-or-later.txt',
      'edge-tts (v2 token adaptation)': 'LICENSES/edge-tts-LGPL-3.0.txt',
      'MiniLM embedding model': 'LICENSES/MiniLM-Embedding-Apache-2.0.txt',
      'BGE embedding models': 'LICENSES/BGE-Embedding-MIT.txt',
      'E5 embedding model': 'LICENSES/E5-Embedding-MIT.txt',
      'PP-OCRv4 / RapidOCR models': 'LICENSES/PaddleOCR-Apache-2.0.txt',
      'Atkinson Hyperlegible Next': 'LICENSES/AtkinsonHyperlegibleNext-OFL.txt',
    }.entries) {
      yield LicenseEntryWithLineBreaks([
        entry.key,
      ], await rootBundle.loadString(entry.value));
    }
  });
  await Prefs().initPrefs();
  unawaited(bangumiOAuthInbox.processPending());
  // A Bangumi OAuth callback can start the app cold. The link carries the
  // code and state, and the state was stored before the browser opened, so the
  // exchange can run without any page being open.
  if (!AnxPlatform.isOhos && !Platform.isLinux) {
    try {
      final cold = await AppLinks().getInitialLinkString();
      if (cold != null && cold.isNotEmpty) bangumiOAuthInbox.add(cold);
    } catch (_) {
      // A missing platform implementation must not block the app start.
    }
  }
  if (AnxPlatform.isWindows) {
    final prefs = Prefs().prefs;
    final target = prefs.getString('pendingStorageMigration');
    if (target != null) {
      var committed = false;
      try {
        // Do not silently fall back to another library if the old drive is absent.
        final source =
            prefs.getString('customStoragePath') ??
            await getDefaultStoragePath();
        final copied = await performStorageMigration(
          sourcePath: source,
          destinationPath: target,
        );
        committed =
            copied && await prefs.setString('customStoragePath', target);
      } catch (_) {
        debugPrint('Storage migration failed; original library retained');
      }
      // SharedPreferences updates its cache even when persistence fails.
      if (!committed) await prefs.reload();
      await prefs.remove('pendingStorageMigration');
      await prefs.setBool('storageMigrationSucceeded', committed);
    }
  }
  // On Android this runs behind the first frame, inside _prepareCore(); the
  // shelf only needs linked books once it actually paints.
  if (LinkedBooks.supported && !AnxPlatform.isAndroid) {
    try {
      await LinkedBooks.restore();
    } catch (_) {
      // Unavailable providers must not prevent opening the local library.
      debugPrint('Unable to restore linked-book access');
    }
  }
  AppMotion.platformDisabled = Prefs().eInkMotionDisabled;
  Prefs().addListener(() {
    AppMotion.platformDisabled = Prefs().eInkMotionDisabled;
  });
  HttpOverrides.global = AnxHttpProxyOverrides();

  // Initialize desktop window with validated position
  if (AnxPlatform.isDesktop) {
    await initializeDesktopWindow();
  }

  // Check if migration is needed before initializing paths
  if (AnxPlatform.isMacOS) {
    _migrationCheckResult = await checkMigrationNeeded();
    _needsMigration = _migrationCheckResult?.needsMigration ?? false;
  }

  if (AnxPlatform.isAndroid) {
    // Draw the first frame as soon as preferences are readable, then finish
    // storage, database, plugins and audio behind a branded startup screen.
    // Previously this path ran every one of those before its second runApp,
    // which is what made the window sit on a blank surface for seconds.
    runApp(const ProviderScope(child: MyApp(bootOnStart: true)));
    return;
  }
  await _startConfiguredApp();
}

bool _diagnosticsReady = false;

/// Version and crash journal both come from platform channels; run them once,
/// as early as the current boot path allows, and never twice.
Future<void> _initDiagnostics() async {
  if (_diagnosticsReady) return;
  _diagnosticsReady = true;
  String version = 'unknown';
  try {
    version = await getAppVersion();
  } catch (_) {}
  RuntimeDiagnostics.setVersion(version);
  await CrashJournal.initialize(version: version);
}

/// Everything the first frame or the very next tap needs: path helpers, the
/// log, error handling and the database. Kept short on purpose — each awaited
/// call here delays the shelf.
Future<void> _prepareCore() async {
  await _initDiagnostics();
  RuntimeDiagnostics.record(RuntimeEvent.lifecycle, state: 'boot_links');
  if (LinkedBooks.supported) {
    try {
      await LinkedBooks.restore();
    } catch (_) {
      // Unavailable providers must not prevent opening the local library.
      debugPrint('Unable to restore linked-book access');
    }
  }
  RuntimeDiagnostics.record(RuntimeEvent.lifecycle, state: 'boot_paths');
  await initBasePath();
  await AnxLog.init();
  AnxError.init();
  RuntimeDiagnostics.record(RuntimeEvent.lifecycle, state: 'boot_database');
  await DBHelper().initDB();
  // The reader URL needs the local server, and it is cheap (a loopback bind).
  RuntimeDiagnostics.record(RuntimeEvent.lifecycle, state: 'boot_server');
  Server().start();
}

/// Work that no first-frame widget is waiting for: brightness, bundled-model
/// defaults, plugins and the TTS audio service.
Future<void> _prepareOptional() async {
  RuntimeDiagnostics.record(RuntimeEvent.lifecycle, state: 'boot_settings');
  await AppBrightness.instance.initialize(Prefs().prefs);
  await applyBundledModelDefaults(Prefs().prefs);
  Prefs().addListener(applyVectorizationQueueSettings);
  applyVectorizationQueueSettings();
  RuntimeDiagnostics.record(RuntimeEvent.lifecycle, state: 'boot_plugins');
  try {
    await PluginHost.instance.initialize();
  } catch (error) {
    // A broken plugin must never prevent the app from opening.
    AnxLog.severe('Plugin host initialization failed: $error');
  }
  RuntimeDiagnostics.record(RuntimeEvent.lifecycle, state: 'boot_audio');
  try {
    audioHandler = await AudioService.init(
      builder: () => TtsHandler(),
      config: const AudioServiceConfig(
        androidNotificationChannelId: 'com.modu.reader.tts.channel.audio',
        androidNotificationChannelName: 'Modu TTS',
        androidNotificationOngoing: false,
        androidNotificationIcon: 'drawable/ic_stat_read_aloud',
        // Keep the media service resumable from the lock screen after a pause.
        // Explicit stop/end-of-book still changes processingState to idle.
        androidStopForegroundOnPause: false,
      ),
    );
  } catch (error) {
    // Keep the shelf usable; TTS falls back to a silent handler.
    AnxLog.severe('Audio service initialization failed: $error');
    audioHandler = _SilentAudioHandler();
  }
  if (MediaDiagnostics.enabled && AnxPlatform.isAndroid) {
    unawaited(MediaDiagnostics.start(audioHandler));
  }
}

/// Placeholder used when the media service cannot start, so the 39 TTS call
/// sites keep working instead of throwing LateInitializationError.
class _SilentAudioHandler extends BaseAudioHandler {}

Future<void> _startConfiguredApp() async {
  // Diagnostics are not tied to storage, so the migration branch needs them too.
  await _initDiagnostics();
  // If no migration needed, initialize paths normally. The migration path has
  // no data root yet, but the reader server can still bind its loopback port.
  if (!_needsMigration) {
    await _prepareCore();
  } else {
    Server().start();
  }
  await _prepareOptional();

  SmartDialog.config.custom = SmartConfigCustom(
    maskColor: Colors.black.withAlpha(35),
    useAnimation: true,
    animationType: SmartAnimationType.centerFade_otherSlide,
  );

  RuntimeDiagnostics.record(RuntimeEvent.lifecycle, state: 'boot_ui');
  runApp(const ProviderScope(child: MyApp()));
  if (!_needsMigration) unawaited(DBHelper().repairLegacyBookCovers());
  if (!_needsMigration) unawaited(CoverOptimizer.runOnce());
}

class MyApp extends ConsumerStatefulWidget {
  const MyApp({super.key, this.bootOnStart = false});

  /// Android starts with only preferences loaded and finishes storage, the
  /// database and the media service after the first frame.
  final bool bootOnStart;

  @override
  ConsumerState<ConsumerStatefulWidget> createState() => _MyAppState();
}

class _MyAppState extends ConsumerState<MyApp>
    with WidgetsBindingObserver, WindowListener {
  bool _closingWindow = false;
  Timer? _themeScheduleTimer;
  ThemeMode? _lastScheduledTheme;

  late bool _bootReady = !widget.bootOnStart;
  bool _booting = false;
  Object? _bootError;

  /// Runs behind the startup screen. The first frame is already on screen, so
  /// this sequence only delays the shelf, not the window.
  Future<void> _boot() async {
    if (_booting || _bootReady) return;
    setState(() {
      _booting = true;
      _bootError = null;
    });
    try {
      RuntimeDiagnostics.record(RuntimeEvent.lifecycle, state: 'boot_storage');
      await prepareAndroidStorage();
      await _prepareCore();
      if (!mounted) return;
      // The shelf can paint now; audio, plugins and model defaults keep going
      // without holding the window on the startup screen.
      setState(() {
        _bootReady = true;
        _booting = false;
      });
      unawaited(_prepareOptional().catchError(
        (Object error, StackTrace stack) =>
            CrashJournal.recordError(error, stack),
      ));
      unawaited(DBHelper().repairLegacyBookCovers());
      unawaited(CoverOptimizer.runOnce());
    } catch (error, stack) {
      CrashJournal.recordError(error, stack);
      if (!mounted) return;
      setState(() {
        _booting = false;
        _bootError = error;
      });
    }
  }

  void _checkThemeSchedule() {
    final prefs = Prefs();
    final mode = prefs.themeMode;
    final changed = _lastScheduledTheme != mode;
    _lastScheduledTheme = mode;
    _themeScheduleTimer?.cancel();
    if (prefs.scheduledTheme &&
        !prefs.eInkMode &&
        (WidgetsBinding.instance.lifecycleState == null ||
            WidgetsBinding.instance.lifecycleState ==
                AppLifecycleState.resumed)) {
      final now = DateTime.now();
      _themeScheduleTimer = Timer(
        Duration(milliseconds: 60000 - now.second * 1000 - now.millisecond),
        _checkThemeSchedule,
      );
    }
    if (changed) {
      prefs.refreshLinkedReadTheme();
      prefs.notifyExternalChange();
    }
  }

  StreamSubscription<List<ConnectivityResult>>? _syncConnectivity;

  void _resumeAutomaticSync() {
    if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed ||
        !Prefs().webdavStatus ||
        !Prefs().autoSync) {
      return;
    }
    final reader = readingPageKey.currentState;
    if (reader != null) {
      unawaited(reader.syncAndRefreshReading());
      return;
    }
    unawaited(
      ref
          .read(syncProvider.notifier)
          .syncData(
            SyncDirection.both,
            null,
            trigger: SyncTrigger.auto,
            immediate: true,
          ),
    );
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    windowManager.addListener(this);
    unawaited(AppIcons.instance.initialize());
    Prefs().addListener(_checkThemeSchedule);
    _checkThemeSchedule();
    _syncConnectivity = Connectivity().onConnectivityChanged.listen(
      (connections) {
        if (connections.any((value) => value != ConnectivityResult.none) &&
            (!Prefs().onlySyncWhenWifi ||
                connections.contains(ConnectivityResult.wifi))) {
          _resumeAutomaticSync();
        }
      },
      onError: (Object error) {
        AnxLog.warning(
          'Sync connectivity monitor failed: ${error.runtimeType}',
        );
      },
    );
    if (widget.bootOnStart) {
      // Paint the startup screen first; storage and the database follow on the
      // next frame instead of keeping the window blank.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_boot());
      });
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    windowManager.removeListener(this);
    AppIcons.instance.dispose();
    Prefs().removeListener(_checkThemeSchedule);
    _themeScheduleTimer?.cancel();
    _syncConnectivity?.cancel();
    super.dispose();
  }

  @override
  Future<void> onWindowClose() async {
    if (_closingWindow) return;
    _closingWindow = true;
    try {
      CrashJournal.readerStage('closing_jobs');
      await bookKnowledgeIndexQueue.pauseAndCancelAll().timeout(
        const Duration(seconds: 20),
      );
      CrashJournal.readerStage('closing_readers');
      await AnxHeadlessWebView.disposeAll().timeout(
        const Duration(seconds: 20),
      );
    } catch (error, stack) {
      // Do not tear down the engine underneath a still-running native job.
      CrashJournal.readerStage('close_failed');
      CrashJournal.recordError(error, stack);
      _closingWindow = false;
      bookKnowledgeIndexQueue.resumeAccepting();
      AnxHeadlessWebView.resumeAccepting();
      SmartDialog.showToast('后台任务尚未安全停止，请稍后重试关闭窗口。');
      return;
    }
    try {
      await Server().stop();
      // Visible Windows WebViews are still mounted here. Their environment
      // must outlive them; let the native plugin own its teardown with the
      // Flutter engine instead of freeing it ahead of those controllers.
      if (!Platform.isWindows) {
        await webViewEnvironment?.dispose();
        webViewEnvironment = null;
      }
      PluginHost.instance.dispose();
      await DBHelper.close();
      CrashJournal.readerStage('closing_window');
      CrashJournal.closeSession();
      await windowManager.destroy();
    } catch (error, stack) {
      CrashJournal.recordError(error, stack);
      _closingWindow = false;
      SmartDialog.showToast('窗口关闭失败，请重试。');
    }
  }

  @override
  Future<void> onWindowMoved() async {
    await _updateWindowInfo();
  }

  @override
  Future<void> onWindowMaximize() async {
    await _updateWindowInfo();
  }

  @override
  Future<void> onWindowUnmaximize() async {
    await _updateWindowInfo();
  }

  @override
  Future<void> onWindowResized() async {
    await _updateWindowInfo();
  }

  Future<void> _updateWindowInfo() async {
    if (!AnxPlatform.isDesktop) {
      return;
    }
    final windowOffset = await windowManager.getPosition();
    final windowSize = await windowManager.getSize();
    final isMaximized = await windowManager.isMaximized();

    Prefs().windowInfo = WindowInfo(
      x: windowOffset.dx,
      y: windowOffset.dy,
      width: windowSize.width,
      height: windowSize.height,
      isMaximized: isMaximized,
    );
    AnxLog.info('onWindowClose: Offset: $windowOffset, Size: $windowSize');
  }

  @override
  void didChangePlatformBrightness() {
    Prefs().refreshLinkedReadTheme();
  }

  @override
  Future<void> didChangeAppLifecycleState(AppLifecycleState state) async {
    RuntimeDiagnostics.record(RuntimeEvent.lifecycle, state: state.name);
    if (state == AppLifecycleState.detached) CrashJournal.closeSession();
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.inactive ||
        state == AppLifecycleState.detached) {
      _themeScheduleTimer?.cancel();
      Sync().pauseAutomaticSync();
    } else if (state == AppLifecycleState.resumed) {
      _checkThemeSchedule();
      unawaited(AppIcons.instance.refresh());
      Prefs().refreshLinkedReadTheme();
      if (AnxPlatform.isIOS) {
        Server().start();
      }
      _resumeAutomaticSync();
    }
  }

  @override
  Widget build(BuildContext context) {
    return provider.MultiProvider(
      providers: [provider.ChangeNotifierProvider(create: (_) => Prefs())],
      child: provider.Consumer<Prefs>(
        builder: (context, prefsNotifier, child) {
          final motion = !prefsNotifier.eInkMotionDisabled;
          SmartDialog.config.custom = SmartConfigCustom(
            maskColor: Colors.black.withAlpha(35),
            useAnimation: motion,
            animationType: SmartAnimationType.centerFade_otherSlide,
          );
          SmartDialog.config.attach = SmartConfigAttach(useAnimation: motion);
          SmartDialog.config.loading = SmartConfigLoading(useAnimation: motion);
          SmartDialog.config.toast = SmartConfigToast(useAnimation: motion);
          SmartDialog.config.notify = SmartConfigNotify(useAnimation: motion);
          return MaterialApp(
            themeAnimationDuration: AppMotion.duration(kThemeAnimationDuration),
            debugShowCheckedModeBanner: false,
            scrollBehavior: const AppScrollBehavior().copyWith(
              physics: prefsNotifier.eInkMotionDisabled
                  ? const EinkScrollPhysics()
                  : const BouncingScrollPhysics(),
              // dragDevices: {
              //   PointerDeviceKind.touch,
              //   PointerDeviceKind.mouse,
              // },
            ),
            navigatorObservers: [
              readerRouteObserver,
              FlutterSmartDialog.observer,
              heroineController,
            ],
            builder: (context, child) => AppRouteSurface(
              child: EinkMotionScope(
                enabled: prefsNotifier.eInkMotionDisabled,
                child: FlutterSmartDialog.init(
                  toastBuilder: (message) => Builder(
                    builder: (context) => AnxToast.content(context, message),
                  ),
                  loadingBuilder: prefsNotifier.eInkMotionDisabled
                      ? (message) => Material(
                          color: Colors.white,
                          shape: RoundedRectangleBorder(
                            side: const BorderSide(color: Colors.black),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.all(24),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(
                                  Icons.hourglass_empty,
                                  color: Colors.black,
                                ),
                                if (message.isNotEmpty) ...[
                                  const SizedBox(height: 12),
                                  Text(
                                    message,
                                    style: const TextStyle(color: Colors.black),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        )
                      : null,
                )(context, child),
              ),
            ),
            navigatorKey: navigatorKey,
            locale: prefsNotifier.locale,
            localeListResolutionCallback: _resolveLocale,
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            title: AppIdentity.globalDisplayName,
            themeMode: prefsNotifier.themeMode,
            theme: colorSchema(prefsNotifier, context, Brightness.light),
            darkTheme: colorSchema(prefsNotifier, context, Brightness.dark),
            home: !_bootReady
                ? StartupSplash(
                    running: _booting,
                    error: _bootError,
                    onRetry: _boot,
                  )
                : _needsMigration
                    ? _MigrationWrapper(
                        migrationCheckResult: _migrationCheckResult!,
                      )
                    : const HomePage(),
          );
        },
      ),
    );
  }

  Locale _resolveLocale(
    List<Locale>? preferredLocales,
    Iterable<Locale> supportedLocales,
  ) {
    return resolveAppLocale(preferredLocales, supportedLocales);
  }
}

/// Widget that wraps the migration flow on macOS.
/// Shows MigrationPage during migration, then navigates to HomePage.
class _MigrationWrapper extends StatefulWidget {
  final MigrationCheckResult migrationCheckResult;

  const _MigrationWrapper({required this.migrationCheckResult});

  @override
  State<_MigrationWrapper> createState() => _MigrationWrapperState();
}

class _MigrationWrapperState extends State<_MigrationWrapper> {
  bool _migrationComplete = false;

  Future<void> _onMigrationComplete() async {
    // Initialize paths and DB after migration
    await initBasePath();
    await AnxLog.init();
    AnxError.init();
    await DBHelper().initDB();
    try {
      await PluginHost.instance.initialize();
    } catch (error) {
      AnxLog.severe(
        'Plugin host initialization failed after migration: $error',
      );
    }
    if (mounted) {
      setState(() {
        _migrationComplete = true;
      });
    }
    unawaited(DBHelper().repairLegacyBookCovers());
  }

  @override
  Widget build(BuildContext context) {
    if (_migrationComplete) {
      return const HomePage();
    }
    return MigrationPage(onMigrationComplete: _onMigrationComplete);
  }
}
