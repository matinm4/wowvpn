import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:gap/gap.dart';
import 'package:go_router/go_router.dart';
import 'package:hiddify/core/haptic/haptic_service.dart';
import 'package:hiddify/core/model/constants.dart';
import 'package:hiddify/core/theme/wow_theme.dart';
import 'package:hiddify/features/connection/model/connection_status.dart';
import 'package:hiddify/features/connection/notifier/connection_notifier.dart';
import 'package:hiddify/features/profile/notifier/default_anonymous_profile.dart';
import 'package:hiddify/features/proxy/active/active_proxy_notifier.dart';
import 'package:hiddify/features/proxy/auto/sticky_auto_controller.dart';
import 'package:hiddify/features/proxy/model/proxy_entity.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

const _monoFeatures = [FontFeature.tabularFigures()];
const _monoStyle = TextStyle(fontFamily: 'monospace', fontFeatures: _monoFeatures);

class HomePage extends HookConsumerWidget {
  const HomePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(connectionNotifierProvider).valueOrNull;
    final previewMode = ref.watch(previewProxyModeProvider);
    final activeProxy = ref.watch(activeProxyNotifierProvider).valueOrNull;
    final autoState = ref.watch(stickyAutoControllerProvider);
    final profileState = ref.watch(defaultAnonymousProfileProvider);
    final sessionStartedAt = ref.watch(sessionStartedAtProvider);

    final effectiveStatus = previewMode ? const ConnectionStatus.disconnected() : status;
    final isRunning = effectiveStatus?.isRunning ?? false;
    final isDisconnecting = effectiveStatus is Disconnecting;
    final isSearchingAuto = isRunning && autoState.enabled && autoState.searching;
    final isCheckingManual = !autoState.enabled && effectiveStatus is Waiting && sessionStartedAt != null;
    final isConnected = (effectiveStatus is Connected || isCheckingManual) && !isSearchingAuto;
    final isBusy =
        profileState.loading ||
        effectiveStatus is Connecting ||
        (effectiveStatus is Waiting && !isCheckingManual) ||
        effectiveStatus is HotReloading ||
        isDisconnecting ||
        isSearchingAuto;

    final delay = activeProxy?.urlTestDelay ?? 0;
    final hasLatency = isConnected && ConnectionConst.isValidDelay(delay);

    final spinController = useAnimationController(duration: const Duration(milliseconds: 650));
    useEffect(() {
      if (profileState.loading) {
        unawaited(spinController.repeat());
      } else {
        spinController.stop();
        spinController.reset();
      }
      return null;
    }, [profileState.loading]);

    Future<void> toggle() async {
      if (profileState.loading || isDisconnecting) return;
      if (effectiveStatus == null || effectiveStatus is Disconnected) {
        await ref.read(previewProxyControllerProvider).ensureVpnMode();
        final ready = await ref.read(defaultAnonymousProfileProvider.notifier).ensureReady();
        if (!ready) return;
      }
      await ref.read(connectionNotifierProvider.notifier).toggleConnection();
    }

    Future<void> refreshProfile() async {
      if (profileState.loading) return;
      await ref.read(hapticServiceProvider.notifier).lightImpact();
      unawaited(spinController.forward(from: 0));
      await ref.read(defaultAnonymousProfileProvider.notifier).ensureReady(forceRefresh: true);
    }

    final statusTitle = switch ((profileState.loading && !isRunning, effectiveStatus)) {
      (true, _) => 'Loading Servers',
      (_, Disconnecting()) => 'Disconnecting',
      _ when isConnected => 'Connected',
      _ when isBusy => 'Connecting...',
      (_, NoAvailableProxies()) => 'No Working Node',
      _ => 'Tap to Connect',
    };

    final hasErrorSubtitle = profileState.error != null && !isRunning;
    final statusSubtitle = hasErrorSubtitle
        ? profileState.error!
        : switch (effectiveStatus) {
            Disconnecting() => 'Closing tunnel',
            _ when isConnected && autoState.switching => 'Switching to backup server...',
            _ when isCheckingManual => 'Checking selected server...',
            _ when isConnected => 'wowVPN Shield Active',
            _ when isSearchingAuto => 'Finding best server',
            _ when isBusy => 'Establishing tunnel',
            NoAvailableProxies() => 'Tap sync to update servers',
            _ => 'Protection paused',
          };

    final nodeSubtitle = autoState.enabled
        ? switch ((isConnected, isSearchingAuto, autoState.lockedDisplayName)) {
            (true, _, final name?) when name.isNotEmpty => 'Auto · $name',
            (_, true, _) => 'Auto · Finding fastest node',
            _ => 'Auto · Fastest Node',
          }
        : (isRunning && activeProxy != null && activeProxy.tagDisplay.isNotEmpty && isConcreteProxy(activeProxy)
            ? activeProxy.nameWithDetour
            : autoState.manualDisplayName != null && autoState.manualDisplayName!.isNotEmpty
            ? 'Manual · ${autoState.manualDisplayName}'
            : 'Manual · Tap to select server');

    return Scaffold(
      backgroundColor: WowColors.obsidian,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const _BrandHeader(),
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        _CapsuleSwitch(
                          connected: isConnected,
                          busy: isBusy,
                          bottomCue: isConnected ? (hasLatency ? '$delay ms' : 'ON') : 'OFF',
                          semanticLabel: statusTitle,
                          onTap: toggle,
                          onSwipe: (up) {
                            if (up && !isConnected && !isBusy) unawaited(toggle());
                            if (!up && (isConnected || isRunning || isBusy)) unawaited(toggle());
                          },
                        ),
                        const Gap(20),
                        Text(
                          statusTitle,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            fontSize: 28,
                            height: 34 / 28,
                            letterSpacing: -0.5,
                            fontWeight: FontWeight.w700,
                            color: WowColors.ink,
                          ),
                        ),
                        const Gap(4),
                        Text(
                          statusSubtitle,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 12,
                            height: 16 / 12,
                            color: hasErrorSubtitle ? WowColors.danger : WowColors.inkMuted,
                            fontFeatures: _monoFeatures,
                          ),
                        ),
                        const Gap(24),
                        Row(
                          children: [
                            Expanded(
                              child: _TelemetryCard(
                                label: 'Latency',
                                icon: Icons.speed_rounded,
                                iconColor: WowColors.cyanAccent,
                                onTap: isConnected
                                    ? () => ref.read(activeProxyNotifierProvider.notifier).urlTest('')
                                    : null,
                                child: Text(
                                  hasLatency ? '$delay ms' : '-- ms',
                                  style: _monoStyle.copyWith(
                                    fontSize: 18,
                                    height: 24 / 18,
                                    letterSpacing: -0.2,
                                    fontWeight: FontWeight.w600,
                                    color: WowColors.ink,
                                  ),
                                ),
                              ),
                            ),
                            const Gap(12),
                            Expanded(
                              child: _TelemetryCard(
                                label: 'Session',
                                icon: Icons.timer_outlined,
                                iconColor: WowColors.mint,
                                child: _SessionTimerText(startedAt: isConnected ? sessionStartedAt : null),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  _BottomNodeBar(
                    subtitle: nodeSubtitle,
                    spinAnimation: spinController,
                    onRefresh: refreshProfile,
                    onOpenServers: () => context.goNamed('proxies'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _BrandHeader extends StatelessWidget {
  const _BrandHeader();

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(
            color: WowColors.mintDim,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: WowColors.mint.withValues(alpha: 0.4)),
          ),
          alignment: Alignment.center,
          child: const WowLogo(size: 22, color: WowColors.mint),
        ),
        const Gap(12),
        const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              Constants.appName,
              style: TextStyle(
                fontSize: 18,
                height: 24 / 18,
                letterSpacing: -0.2,
                fontWeight: FontWeight.w600,
                color: WowColors.ink,
              ),
            ),
            Text(
              'Encrypted Tunnel',
              style: TextStyle(
                fontSize: 12,
                height: 16 / 12,
                fontWeight: FontWeight.w400,
                color: WowColors.inkMuted,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _CapsuleSwitch extends StatelessWidget {
  const _CapsuleSwitch({
    required this.connected,
    required this.busy,
    required this.bottomCue,
    required this.semanticLabel,
    required this.onTap,
    required this.onSwipe,
  });

  final bool connected;
  final bool busy;
  final String bottomCue;
  final String semanticLabel;
  final VoidCallback onTap;
  final ValueChanged<bool> onSwipe;

  @override
  Widget build(BuildContext context) {
    final trackColor = connected ? WowColors.mintDim : WowColors.obsidianCard;
    final trackBorder = connected
        ? WowColors.mint
        : busy
        ? WowColors.mint.withValues(alpha: 0.55)
        : WowColors.obsidianBorder;

    return Semantics(
      button: true,
      toggled: connected,
      label: semanticLabel,
      child: GestureDetector(
        onTap: onTap,
        onVerticalDragEnd: (details) {
          final v = details.primaryVelocity ?? 0;
          if (v.abs() < 120) return;
          onSwipe(v < 0);
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 260),
          curve: Curves.easeOutCubic,
          width: 144,
          height: 224,
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            color: trackColor,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: trackBorder),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.35),
                blurRadius: 16,
                offset: const Offset(0, 6),
              ),
            ],
          ),
          child: Stack(
            alignment: Alignment.center,
            children: [
              Align(
                alignment: Alignment.topCenter,
                child: Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.verified_user_outlined, size: 16, color: WowColors.inkMuted),
                      const Gap(4),
                      Text(
                        'ON',
                        style: _monoStyle.copyWith(
                          fontSize: 12,
                          height: 16 / 12,
                          letterSpacing: 0.9,
                          fontWeight: FontWeight.w500,
                          color: WowColors.inkMuted,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              Align(
                alignment: Alignment.bottomCenter,
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Text(
                    bottomCue,
                    style: _monoStyle.copyWith(
                      fontSize: 12,
                      height: 16 / 12,
                      fontWeight: FontWeight.w500,
                      color: connected ? WowColors.mint : WowColors.inkMuted,
                    ),
                  ),
                ),
              ),
              AnimatedAlign(
                duration: const Duration(milliseconds: 260),
                curve: Curves.easeOutCubic,
                alignment: connected
                    ? Alignment.topCenter
                    : busy
                    ? Alignment.center
                    : Alignment.bottomCenter,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 260),
                  curve: Curves.easeOutCubic,
                  width: 112,
                  height: 112,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: connected ? WowColors.mint : WowColors.obsidianElevated,
                    border: Border.all(
                      color: connected
                          ? WowColors.mint
                          : busy
                          ? WowColors.mint.withValues(alpha: 0.65)
                          : WowColors.obsidianBorder,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: (connected ? WowColors.mint : Colors.black).withValues(alpha: connected ? 0.28 : 0.45),
                        blurRadius: 22,
                        offset: const Offset(0, 10),
                      ),
                    ],
                  ),
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      if (busy)
                        const SizedBox.square(
                          dimension: 110,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: WowColors.mint,
                            backgroundColor: Colors.transparent,
                          ),
                        ),
                      Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          WowLogo(size: 36, color: connected ? WowColors.onMint : WowColors.mint),
                          const Gap(4),
                          Text(
                            connected
                                ? 'ON'
                                : busy
                                ? '...'
                                : 'OFF',
                            style: _monoStyle.copyWith(
                              fontSize: 12,
                              height: 16 / 12,
                              fontWeight: FontWeight.w500,
                              color: connected ? WowColors.onMint : WowColors.inkMuted,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TelemetryCard extends StatelessWidget {
  const _TelemetryCard({
    required this.label,
    required this.icon,
    required this.iconColor,
    required this.child,
    this.onTap,
  });

  final String label;
  final IconData icon;
  final Color iconColor;
  final Widget child;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: WowColors.obsidianCard,
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(20),
        child: Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: WowColors.obsidianBorder),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    label,
                    style: const TextStyle(
                      fontSize: 12,
                      height: 16 / 12,
                      color: WowColors.inkMuted,
                    ),
                  ),
                  Icon(icon, size: 16, color: iconColor),
                ],
              ),
              const Gap(8),
              child,
            ],
          ),
        ),
      ),
    );
  }
}

class _SessionTimerText extends HookWidget {
  const _SessionTimerText({required this.startedAt});

  final DateTime? startedAt;

  @override
  Widget build(BuildContext context) {
    final tick = useState(0);
    useEffect(() {
      if (startedAt == null) return null;
      final timer = Timer.periodic(const Duration(seconds: 1), (_) => tick.value++);
      return timer.cancel;
    }, [startedAt]);

    final text = _formatDuration(startedAt == null ? Duration.zero : DateTime.now().difference(startedAt!));
    return Text(
      text,
      style: _monoStyle.copyWith(
        fontSize: 18,
        height: 24 / 18,
        letterSpacing: -0.2,
        fontWeight: FontWeight.w600,
        color: WowColors.ink,
      ),
    );
  }

  static String _formatDuration(Duration raw) {
    final d = raw.isNegative ? Duration.zero : raw;
    final hours = d.inHours;
    final mins = (d.inMinutes % 60).toString().padLeft(2, '0');
    final secs = (d.inSeconds % 60).toString().padLeft(2, '0');
    return hours > 0 ? '${hours.toString().padLeft(2, '0')}:$mins:$secs' : '$mins:$secs';
  }
}

class _BottomNodeBar extends StatelessWidget {
  const _BottomNodeBar({
    required this.subtitle,
    required this.spinAnimation,
    required this.onRefresh,
    required this.onOpenServers,
  });

  final String subtitle;
  final Animation<double> spinAnimation;
  final VoidCallback onRefresh;
  final VoidCallback onOpenServers;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: WowColors.obsidianCard,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: WowColors.obsidianBorder),
      ),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(20),
        child: InkWell(
          onTap: onOpenServers,
          borderRadius: BorderRadius.circular(20),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                Semantics(
                  button: true,
                  label: 'Refresh profile',
                  child: Material(
                    color: WowColors.obsidianElevated,
                    borderRadius: BorderRadius.circular(14),
                    child: InkWell(
                      onTap: onRefresh,
                      borderRadius: BorderRadius.circular(14),
                      child: Container(
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: WowColors.obsidianBorder),
                        ),
                        alignment: Alignment.center,
                        child: RotationTransition(
                          turns: spinAnimation,
                          child: const Icon(Icons.sync_rounded, size: 18, color: WowColors.cyanAccent),
                        ),
                      ),
                    ),
                  ),
                ),
                const Gap(12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            anonymousProfileName,
                            style: TextStyle(
                              fontSize: 15,
                              height: 20 / 15,
                              fontWeight: FontWeight.w600,
                              color: WowColors.ink,
                            ),
                          ),
                          Gap(4),
                          Icon(Icons.expand_more_rounded, size: 18, color: WowColors.inkMuted),
                        ],
                      ),
                      Text(
                        subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12,
                          height: 16 / 12,
                          color: WowColors.inkMuted,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
