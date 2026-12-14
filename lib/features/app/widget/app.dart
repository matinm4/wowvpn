import 'dart:async';

import 'package:accessibility_tools/accessibility_tools.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hiddify/core/localization/fallback_localizations.dart';
import 'package:hiddify/core/localization/translations.dart';
import 'package:hiddify/core/model/constants.dart';
import 'package:hiddify/core/notification/in_app_notification_controller.dart';
import 'package:hiddify/core/router/go_router/go_router_notifier.dart';
import 'package:hiddify/core/router/go_router/helper/active_breakpoint_notifier.dart';
import 'package:hiddify/core/theme/wow_theme.dart';
import 'package:hiddify/core/utils/low_battery.dart';
import 'package:hiddify/core/widget/ambient_motion.dart';
import 'package:hiddify/features/app_based_routing/overview/app_based_routing_notifier.dart';
import 'package:hiddify/features/connection/model/connection_status.dart';
import 'package:hiddify/features/connection/notifier/connection_notifier.dart';
import 'package:hiddify/features/connection/widget/connection_wrapper.dart';
import 'package:hiddify/features/crash_report/notifier/crash_report_notifier.dart';
import 'package:hiddify/features/crash_report/notifier/trace_session_notifier.dart';
import 'package:hiddify/features/profile/notifier/default_anonymous_profile.dart';
import 'package:hiddify/features/profile/notifier/profiles_update_notifier.dart';
import 'package:hiddify/features/proxy/auto/sticky_auto_controller.dart';
import 'package:hiddify/features/shortcut/shortcut_wrapper.dart';
import 'package:hiddify/features/system_tray/notifier/system_tray_notifier.dart';
import 'package:hiddify/features/window/widget/window_wrapper.dart';
import 'package:hiddify/hiddifycore/hiddify_core_service_provider.dart';
import 'package:hiddify/utils/utils.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

bool _debugAccessibility = false;
bool isOnPauseCalled = false;

class App extends HookConsumerWidget with WidgetsBindingObserver, PresLogger {
  const App({super.key});

  void onPause(WidgetRef ref) {
    // Android keeps the core in this process; tearing down the front gRPC channel forces resume to
    // recycle bgChannel and disrupt live streams while VPNService is running.
    if (PlatformUtils.isDesktop || PlatformUtils.isAndroid) return;
    isOnPauseCalled = true;
    ref.read(hiddifyCoreServiceProvider).closeFront();
  }

  void onResume(WidgetRef ref) {
    if (PlatformUtils.isAndroid) {
      unawaited(() async {
        final service = ref.read(hiddifyCoreServiceProvider);
        if (!service.core.isInitialized() || !await service.core.isActiveFg()) {
          await service.init();
        }
      }());
      WidgetsBinding.instance.addPostFrameCallback((_) {
        ref.invalidate(appBasedRoutingProvider);
      });
      return;
    }
    ref.read(hiddifyCoreServiceProvider).init();

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (isOnPauseCalled && PlatformUtils.isAndroid) ref.invalidate(appBasedRoutingProvider);
      isOnPauseCalled = false;
    });
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    setupStateListener(ref);
    final router = ref.watch(goRouterNotiferProvider);
    final wowTheme = useMemoized(buildWowDarkTheme);
    final activeBreakpoint = Breakpoint(context).activeBreakpoint;

    ref.listen(stickyAutoControllerProvider, (_, _) {});
    ref.listen(foregroundProfilesUpdateNotifierProvider, (_, _) {});
    ref.listen(traceSessionProvider, (_, _) {});
    if (PlatformUtils.isAndroid) ref.listen(appBasedRoutingProvider, (_, _) {});
    if (PlatformUtils.isDesktop) ref.listen(systemTrayNotifierProvider, (_, _) {});

    useEffect(() {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        ref.read(crashReportNotifierProvider.notifier).checkOnStart();
        if (!ref.read(serviceRunningProvider) && !ref.read(previewProxyModeProvider)) {
          setPersistedSessionStartedAt(ref, null);
        }
        unawaited(ref.read(previewProxyControllerProvider).ensureVpnMode());
        unawaited(ref.read(defaultAnonymousProfileProvider.notifier).ensureReady());
      });
      return null;
    }, const []);

    // updating ActiveBreakpointNotifier value
    useEffect(() {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        ref.read(activeBreakpointNotifierProvider.notifier).update(activeBreakpoint);
      });
      return null;
    }, [activeBreakpoint]);
    // Animations stop while the app cannot be seen: they kept a CPU core busy
    // and drained laptop batteries with the window in the background. Hidden
    // and paused already stop the frames. A window without focus, or a minimized
    // one on Wayland (GTK is not told it was minimized, so it is only inactive),
    // keeps updating as usual: connection state, proxies and logs still change.
    // Only the endless decoration (the light around the connect button, the
    // chain icons) stops there, through [ambientMotion]. Reduce animations
    // does not stop it: it only stills the connect button's flowing light
    // (see ConnectionButton). On a phone inactive is a moment under the
    // notification shade or a system dialog, still on screen. Where it may run,
    // it runs for a while after it starts and after each change of the
    // connection, then stands still (see [allowAmbientMotion]); the connect
    // button's light keeps moving.
    final lifecycle = useAppLifecycleState();
    // as soon as it changes: a hidden app draws no frame, so a build would come only once it is back
    useEffect(() {
      seeLifecycle(WidgetsBinding.instance.lifecycleState);
      final listener = AppLifecycleListener(onStateChange: seeLifecycle);
      return listener.dispose;
    }, const []);
    final animate = useValueListenable(appSeen);
    final focused = useValueListenable(windowFocused);
    // a battery under 5% stops it too
    final lowBattery = useLowBattery();
    final decorate =
        animate && !lowBattery && !(PlatformUtils.isDesktop && (lifecycle == AppLifecycleState.inactive || !focused));
    useEffect(() {
      allowAmbientMotion(decorate);
      return null;
    }, [decorate]);
    ref.listen(connectionNotifierProvider, (previous, next) {
      final status = next.valueOrNull;
      if (previous?.valueOrNull != status) wakeAmbientMotion();
      if (ref.read(previewProxyModeProvider)) return;
      final started = ref.read(sessionStartedAtProvider);
      if (status is Connected && started == null) {
        setPersistedSessionStartedAt(ref, DateTime.now());
      } else if (status is Disconnected) {
        if (started != null) setPersistedSessionStartedAt(ref, null);
      }
    });
    return TickerMode(
      enabled: animate,
      child: WindowWrapper(
        ShortcutWrapper(
          ConnectionWrapper(
            MaterialApp.router(
              routerConfig: router,
              scaffoldMessengerKey: appScaffoldMessengerKey,
              locale: const Locale('en'),
              supportedLocales: AppLocaleUtils.supportedLocales,
              localizationsDelegates: appLocalizationsDelegates,
              debugShowCheckedModeBanner: false,
              themeMode: ThemeMode.dark,
              theme: wowTheme,
              darkTheme: wowTheme,
              title: Constants.appName,
              builder: (context, child) {
                final content = SnackBarHost(child: child ?? const SizedBox());
                if (kDebugMode && _debugAccessibility) {
                  return AccessibilityTools(checkFontOverflows: true, child: content);
                }
                return AnnotatedRegion<SystemUiOverlayStyle>(
                  value: const SystemUiOverlayStyle(
                    statusBarColor: Colors.transparent,
                    systemNavigationBarColor: WowColors.obsidian,
                    statusBarIconBrightness: Brightness.light,
                    systemNavigationBarIconBrightness: Brightness.light,
                  ),
                  child: content,
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  // @override
  // Widget build1(BuildContext context, WidgetRef ref) {
  //   setupStateListener(ref);
  //   // setupQuickSettings(ref);
  //   final router = ref.watch(routerProvider);
  //   final locale = ref.watch(localePreferencesProvider);
  //   final themeMode = ref.watch(themePreferencesProvider);
  //   final theme = AppTheme(themeMode, locale.preferredFontFamily);
  //   final upgrader = ref.watch(upgraderProvider);

  //   ref.listen(foregroundProfilesUpdateNotifierProvider, (_, __) {});

  //   return WindowWrapper(
  //     TrayWrapper(
  //       ShortcutWrapper(
  //         ConnectionWrapper(
  //           PlatformProvider(
  //               settings: PlatformSettingsData(
  //                 iosUsesMaterialWidgets: true,
  //               ),
  //               builder: (context) => DynamicColorBuilder(
  //                     builder: (ColorScheme? lightColorScheme, ColorScheme? darkColorScheme) {
  //                       return PlatformApp.router(
  //                         routerConfig: router,
  //                         locale: locale.flutterLocale,
  //                         supportedLocales: AppLocaleUtils.supportedLocales,
  //                         localizationsDelegates: appLocalizationsDelegates,
  //                         debugShowCheckedModeBanner: false,
  //                         material: (context, platform) => MaterialAppRouterData(
  //                           theme: theme.lightTheme(lightColorScheme),
  //                           darkTheme: theme.darkTheme(darkColorScheme),
  //                           themeMode: themeMode.flutterThemeMode,
  //                         ),
  //                         cupertino: (context, platform) {
  //                           final sysDark = MediaQuery.of(context).platformBrightness == Brightness.dark;

  //                           return CupertinoAppRouterData(theme: theme.cupertinoThemeData(sysDark, lightColorScheme, darkColorScheme));
  //                         },
  //                         title: Constants.appName,
  //                         builder: (context, child) {
  //                           child = UpgradeAlert(
  //                             upgrader: upgrader,
  //                             navigatorKey: router.routerDelegate.navigatorKey,
  //                             child: child ?? const SizedBox(),
  //                           );
  //                           if (kDebugMode && _debugAccessibility) {
  //                             return AccessibilityTools(
  //                               checkFontOverflows: true,
  //                               child: child,
  //                             );
  //                           }
  //                           return child;
  //                         },
  //                       );
  //                     },
  //                   )),
  //         ),
  //       ),
  //     ),
  //   );
  // }

  void setupStateListener(WidgetRef ref) {
    useEffect(() {
      // The engine calls the listener directly, so a pause is seen even when no frame is drawn in the
      // background. Inactive (a dialog, the notification shade) is not a pause and closes nothing.
      // On desktop a window losing focus is inactive too, so coming back from inactive alone sets
      // nothing up again: doing it on every focus change reconnected to the core, reloaded what
      // watches it, and made the home page blink.
      var away = true;
      void handle(AppLifecycleState state) {
        loggy.info("app state: $state");
        if (state == AppLifecycleState.hidden || state == AppLifecycleState.paused) away = true;
        if (state == AppLifecycleState.paused) onPause(ref);
        if (state == AppLifecycleState.resumed && away) {
          away = false;
          onResume(ref);
        }
      }

      final initial = WidgetsBinding.instance.lifecycleState;
      if (initial != null) handle(initial);
      final listener = AppLifecycleListener(onStateChange: handle);
      return listener.dispose;
    }, const []);
  }
}
