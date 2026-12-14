import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:hiddify/core/router/adaptive_layout/my_adaptive_layout.dart';
import 'package:hiddify/core/router/go_router/helper/active_breakpoint_notifier.dart';
import 'package:hiddify/core/router/go_router/helper/custom_transition.dart';
import 'package:hiddify/features/home/widget/home_page.dart';
import 'package:hiddify/features/proxy/overview/proxies_overview_page.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

part 'routing_config_notifier.g.dart';

final branchesScope = <String, FocusScopeNode>{'home': FocusScopeNode()};

final loadingConfig = RoutingConfig(
  routes: <RouteBase>[GoRoute(path: '/home', builder: (context, state) => const Material(color: Color(0xFF0B0F17)))],
);

String getNameOfBranch(bool isMobileBreakpoint, bool showProfilesAction, int index) => 'home';

int getIndexOfBranch(bool isMobileBreakpoint, bool showProfilesAction, String name) => name == 'home' ? 0 : -1;

@Riverpod(keepAlive: true)
class RoutingConfigNotifier extends _$RoutingConfigNotifier {
  @override
  RoutingConfig build() {
    final isMobileBreakpoint = ref.watch(isMobileBreakpointProvider);
    if (isMobileBreakpoint == null) return loadingConfig;
    return RoutingConfig(
      redirect: (context, state) {
        final loc = state.matchedLocation;
        if (loc == '/home' || loc == '/home/proxies') return null;
        return '/home';
      },
      routes: <RouteBase>[
        StatefulShellRoute.indexedStack(
          builder: (_, _, navigationShell) => MyAdaptiveLayout(
            navigationShell: navigationShell,
            isMobileBreakpoint: isMobileBreakpoint,
            showProfilesAction: false,
          ),
          branches: <StatefulShellBranch>[
            StatefulShellBranch(
              routes: <GoRoute>[
                GoRoute(
                  name: 'home',
                  path: '/home',
                  builder: (_, _) => FocusScope(node: branchesScope['home'], child: const HomePage()),
                  routes: <GoRoute>[
                    GoRoute(
                      name: 'proxies',
                      path: 'proxies',
                      pageBuilder: (_, state) =>
                          customTransition(TransitionType.slide, state.pageKey, const ProxiesOverviewPage()),
                    ),
                  ],
                ),
              ],
            ),
          ],
        ),
      ],
    );
  }
}
