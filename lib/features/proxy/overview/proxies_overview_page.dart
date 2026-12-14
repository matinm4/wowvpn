import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:gap/gap.dart';
import 'package:go_router/go_router.dart';
import 'package:hiddify/core/haptic/haptic_service.dart';
import 'package:hiddify/core/model/constants.dart';
import 'package:hiddify/core/theme/wow_theme.dart';
import 'package:hiddify/features/proxy/active/ip_widget.dart';
import 'package:hiddify/features/proxy/auto/sticky_auto_controller.dart';
import 'package:hiddify/features/proxy/data/proxy_data_providers.dart';
import 'package:hiddify/features/proxy/model/proxy_entity.dart';
import 'package:hiddify/features/proxy/overview/proxies_overview_notifier.dart';
import 'package:hiddify/features/proxy/widget/upload_speed.dart';
import 'package:hiddify/gen/fonts.gen.dart';
import 'package:hiddify/hiddifycore/generated/v2/hcore/hcore.pb.dart';
import 'package:hiddify/utils/platform_utils.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

class ProxiesOverviewPage extends HookConsumerWidget {
  const ProxiesOverviewPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final proxies = ref.watch(proxiesOverviewNotifierProvider);
    final autoState = ref.watch(stickyAutoControllerProvider);
    final isPreview = ref.watch(previewProxyModeProvider);
    final showResting = useState(false);
    final previewLoading = useState(false);
    final previewFailed = useState(false);

    Future<void> ensurePreview() async {
      previewFailed.value = false;
      previewLoading.value = true;
      final ok = await ref.read(previewProxyControllerProvider).start();
      if (!context.mounted) return;
      previewLoading.value = false;
      previewFailed.value = !ok;
    }

    useEffect(() {
      final container = ProviderScope.containerOf(context, listen: false);
      Future.microtask(ensurePreview);
      return () {
        unawaited(container.read(previewProxyControllerProvider).stop());
      };
    }, const []);

    Future<void> runNodeSpeedTest(String tag) async {
      await ref.read(hapticServiceProvider.notifier).lightImpact();
      final repo = ref.read(proxyRepositoryProvider);
      await repo.downloadTest(tag, manualSpeedTestBytes).run();
      await repo.uploadTest(tag, manualSpeedTestBytes).run();
    }

    return Scaffold(
      backgroundColor: WowColors.obsidian,
      appBar: AppBar(
        backgroundColor: WowColors.obsidian,
        surfaceTintColor: Colors.transparent,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Servers',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600, color: WowColors.ink),
            ),
            if (isPreview)
              const Text(
                'Preview · VPN off',
                style: TextStyle(fontSize: 11, fontWeight: FontWeight.w500, color: WowColors.cyanAccent),
              ),
          ],
        ),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_rounded, color: WowColors.ink),
          onPressed: () => context.pop(),
        ),
        actions: [
          if (proxies.valueOrNull != null)
            IconButton(
              tooltip: 'Test all pings',
              icon: const Icon(Icons.bolt_rounded, color: WowColors.mint),
              onPressed: () => ref.read(proxiesOverviewNotifierProvider.notifier).urlTest('select'),
            ),
          const Gap(8),
        ],
      ),
      body: proxies.when(
        loading: () => const _LoadingServersState(),
        error: (_, _) => _EmptyServersState(
          message: 'Could not load servers right now.',
          actionLabel: 'Retry',
          onAction: ensurePreview,
        ),
        data: (group) {
          if (group == null) {
            if (previewFailed.value) {
              return _EmptyServersState(
                message: 'Could not load server list. Check your internet connection and try again.',
                actionLabel: 'Retry',
                onAction: ensurePreview,
              );
            }
            if (previewLoading.value || isPreview) {
              return const _LoadingServersState();
            }
            return _EmptyServersState(
              message: 'No servers loaded yet.',
              actionLabel: 'Load Servers',
              onAction: ensurePreview,
            );
          }

          final nodes = group.items.where(isConcreteProxy).toList();
          final inUse = nodes.where((e) => !e.resting).toList();
          final resting = nodes.where((e) => e.resting).toList();
          final groupTag = group.tag.isEmpty ? 'select' : group.tag;

          final autoSubtitle = autoState.enabled && !isPreview
              ? (autoState.searching
                  ? 'Finding best server...'
                  : autoState.switching
                  ? 'Switching to backup server...'
                  : autoState.lockedDisplayName != null
                  ? 'Locked · ${autoState.lockedDisplayName}'
                  : 'Pick best & stay connected')
              : 'Pick best & stay connected';

          bool isRowSelected(OutboundInfo proxy) {
            if (autoState.enabled) return false;
            return isPreview ? autoState.manualTag == proxy.tag : group.selected == proxy.tag;
          }

          Future<void> pickNode(OutboundInfo proxy) async {
            await ref.read(hapticServiceProvider.notifier).lightImpact();
            final ok = await ref
                .read(stickyAutoControllerProvider.notifier)
                .selectManual(groupTag, proxy.tag, displayName: proxy.nameWithDetour);
            if (!context.mounted) return;
            if (ok) {
              context.pop();
            } else {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('Could not switch server. Try again.')),
              );
            }
          }

          return Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: CustomScrollView(
                slivers: [
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
                    sliver: SliverList(
                      delegate: SliverChildListDelegate([
                        _AutoCard(
                          selected: autoState.enabled,
                          searching: !isPreview && autoState.enabled && (autoState.searching || autoState.switching),
                          subtitle: autoSubtitle,
                          onTap: () async {
                            await ref.read(hapticServiceProvider.notifier).lightImpact();
                            await ref.read(stickyAutoControllerProvider.notifier).enableAuto(triggerSearch: !isPreview);
                            if (isPreview && context.mounted) context.pop();
                          },
                        ),
                        const Gap(20),
                        Text(
                          'SERVERS (${inUse.length})',
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            letterSpacing: 0.9,
                            color: WowColors.inkMuted,
                          ),
                        ),
                        const Gap(10),
                        for (final proxy in inUse)
                          _ServerRow(
                            key: ValueKey(proxy.tag),
                            proxy: proxy,
                            selected: isRowSelected(proxy),
                            activeInAuto: !isPreview && autoState.enabled && autoState.lockedTag == proxy.tag,
                            onTap: () => pickNode(proxy),
                            onPingTap: () => ref.read(proxiesOverviewNotifierProvider.notifier).urlTest(proxy.tag),
                            onSpeedTap: () => runNodeSpeedTest(proxy.tag),
                          ),
                        if (resting.isNotEmpty) ...[
                          const Gap(12),
                          InkWell(
                            borderRadius: BorderRadius.circular(12),
                            onTap: () => showResting.value = !showResting.value,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
                              child: Row(
                                children: [
                                  Text(
                                    'MORE SERVERS (${resting.length})',
                                    style: const TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w600,
                                      letterSpacing: 0.9,
                                      color: WowColors.inkMuted,
                                    ),
                                  ),
                                  const Spacer(),
                                  Icon(
                                    showResting.value ? Icons.expand_less_rounded : Icons.expand_more_rounded,
                                    size: 18,
                                    color: WowColors.inkMuted,
                                  ),
                                ],
                              ),
                            ),
                          ),
                          if (showResting.value)
                            for (final proxy in resting)
                              _ServerRow(
                                key: ValueKey(proxy.tag),
                                proxy: proxy,
                                selected: isRowSelected(proxy),
                                activeInAuto: false,
                                faded: true,
                                onTap: () => pickNode(proxy),
                                onPingTap: () => ref.read(proxiesOverviewNotifierProvider.notifier).urlTest(proxy.tag),
                                onSpeedTap: () => runNodeSpeedTest(proxy.tag),
                              ),
                        ],
                      ]),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class _AutoCard extends StatelessWidget {
  const _AutoCard({
    required this.selected,
    required this.searching,
    required this.subtitle,
    required this.onTap,
  });

  final bool selected;
  final bool searching;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected ? WowColors.mintDim : WowColors.obsidianCard,
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(18),
        child: Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: selected ? WowColors.mint : WowColors.obsidianBorder),
          ),
          child: Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: selected ? WowColors.mint.withValues(alpha: 0.16) : WowColors.obsidianElevated,
                  borderRadius: BorderRadius.circular(12),
                ),
                alignment: Alignment.center,
                child: searching
                    ? const SizedBox.square(
                        dimension: 18,
                        child: CircularProgressIndicator(strokeWidth: 2, color: WowColors.mint),
                      )
                    : const Icon(Icons.auto_awesome_rounded, size: 19, color: WowColors.mint),
              ),
              const Gap(12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Auto',
                      style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: WowColors.ink),
                    ),
                    const Gap(2),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        color: selected ? WowColors.mint : WowColors.inkMuted,
                      ),
                    ),
                  ],
                ),
              ),
              if (selected) const Icon(Icons.check_circle_rounded, size: 20, color: WowColors.mint),
            ],
          ),
        ),
      ),
    );
  }
}

class _ServerRow extends StatelessWidget {
  const _ServerRow({
    super.key,
    required this.proxy,
    required this.selected,
    required this.activeInAuto,
    required this.onTap,
    required this.onPingTap,
    required this.onSpeedTap,
    this.faded = false,
  });

  final OutboundInfo proxy;
  final bool selected;
  final bool activeInAuto;
  final VoidCallback onTap;
  final VoidCallback onPingTap;
  final VoidCallback onSpeedTap;
  final bool faded;

  @override
  Widget build(BuildContext context) {
    final delay = proxy.urlTestDelay;
    final (delayText, delayColor) = switch (delay) {
      final d when ConnectionConst.isValidDelay(d) => (
          '$d ms',
          d < 400
              ? WowColors.mint
              : d < 1000
              ? WowColors.cyanAccent
              : const Color(0xFFFBBF24),
        ),
      >= ConnectionConst.maxDelay => ('Timeout', WowColors.danger),
      _ => ('Ping', WowColors.inkMuted),
    };
    final countryCode = proxy.ipinfo.countryCode;
    final down = proxy.downloadSpeed.toInt();
    final up = proxy.uploadSpeed.toInt();
    final speedBusy = proxy.downloadTesting || proxy.uploadTesting;
    final hasSpeed = !speedBusy && (down != 0 || up != 0);
    final speedFailed = hasSpeed && down < 0 && up < 0;
    final speedCached = hasSpeed && (proxy.downloadSpeedCached && proxy.uploadSpeedCached);

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Opacity(
        opacity: faded ? 0.65 : 1,
        child: Material(
          color: selected ? WowColors.mintDim.withValues(alpha: 0.7) : WowColors.obsidianCard,
          borderRadius: BorderRadius.circular(16),
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(16),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: selected
                      ? WowColors.mint
                      : activeInAuto
                      ? WowColors.mint.withValues(alpha: 0.45)
                      : WowColors.obsidianBorder,
                ),
              ),
              child: Row(
                children: [
                  if (countryCode.isNotEmpty)
                    IPCountryFlag(countryCode: countryCode, size: 28, radius: 14)
                  else
                    Container(
                      width: 28,
                      height: 28,
                      decoration: const BoxDecoration(
                        shape: BoxShape.circle,
                        color: WowColors.obsidianElevated,
                      ),
                      alignment: Alignment.center,
                      child: const Icon(Icons.public_rounded, size: 15, color: WowColors.inkMuted),
                    ),
                  const Gap(12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          proxy.nameWithDetour,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w500,
                            color: WowColors.ink,
                            fontFamily: PlatformUtils.isWindows ? FontFamily.emoji : null,
                          ),
                        ),
                        const Gap(2),
                        Text(
                          activeInAuto ? '${proxy.typeWithoutStatus} · Active in Auto' : proxy.typeWithoutStatus,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11,
                            color: activeInAuto ? WowColors.mint : WowColors.inkMuted,
                          ),
                        ),
                        if (hasSpeed && !speedFailed) ...[
                          const Gap(3),
                          Opacity(
                            opacity: speedCached ? 0.55 : 1,
                            child: Text(
                              '↓ ${down > 0 ? formatMbps(down) : '--'}  ↑ ${up > 0 ? formatMbps(up) : '--'} Mbps',
                              textDirection: TextDirection.ltr,
                              style: const TextStyle(
                                fontFamily: 'monospace',
                                fontSize: 10.5,
                                color: WowColors.cyanAccent,
                                fontFeatures: [FontFeature.tabularFigures()],
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const Gap(6),
                  InkWell(
                    onTap: speedBusy ? null : onSpeedTap,
                    borderRadius: BorderRadius.circular(10),
                    child: Tooltip(
                      message: 'Speed test',
                      child: Container(
                        width: 30,
                        height: 30,
                        decoration: BoxDecoration(
                          color: WowColors.obsidianElevated,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: WowColors.obsidianBorder),
                        ),
                        alignment: Alignment.center,
                        child: speedBusy
                            ? const SizedBox.square(
                                dimension: 14,
                                child: CircularProgressIndicator(strokeWidth: 1.8, color: WowColors.cyanAccent),
                              )
                            : Icon(
                                Icons.speed_rounded,
                                size: 15,
                                color: speedFailed ? WowColors.danger : WowColors.cyanAccent,
                              ),
                      ),
                    ),
                  ),
                  const Gap(6),
                  InkWell(
                    onTap: onPingTap,
                    borderRadius: BorderRadius.circular(8),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                      child: Text(
                        delayText,
                        style: TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                          color: delayColor,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  ),
                  if (selected) ...[
                    const Gap(4),
                    const Icon(Icons.check_circle_rounded, size: 18, color: WowColors.mint),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _LoadingServersState extends StatelessWidget {
  const _LoadingServersState();

  @override
  Widget build(BuildContext context) {
    return const Center(
      child: Padding(
        padding: EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(color: WowColors.mint),
            Gap(16),
            Text(
              'Loading servers...',
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: WowColors.ink),
            ),
            Gap(4),
            Text(
              'VPN stays off until you tap Connect',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12, color: WowColors.inkMuted),
            ),
          ],
        ),
      ),
    );
  }
}

class _EmptyServersState extends StatelessWidget {
  const _EmptyServersState({
    required this.message,
    required this.actionLabel,
    required this.onAction,
  });

  final String message;
  final String actionLabel;
  final VoidCallback onAction;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 56,
              height: 56,
              decoration: BoxDecoration(
                color: WowColors.obsidianCard,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: WowColors.obsidianBorder),
              ),
              alignment: Alignment.center,
              child: const Icon(Icons.public_rounded, size: 26, color: WowColors.inkMuted),
            ),
            const Gap(16),
            Text(
              message,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 14, height: 20 / 14, color: WowColors.inkMuted),
            ),
            const Gap(20),
            FilledButton(
              onPressed: onAction,
              style: FilledButton.styleFrom(
                backgroundColor: WowColors.mintDim,
                foregroundColor: WowColors.mint,
                side: BorderSide(color: WowColors.mint.withValues(alpha: 0.4)),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
              ),
              child: Text(actionLabel),
            ),
          ],
        ),
      ),
    );
  }
}
