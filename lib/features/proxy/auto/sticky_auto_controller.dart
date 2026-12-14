import 'dart:async';

import 'package:hiddify/core/model/constants.dart';
import 'package:hiddify/core/preferences/preferences_provider.dart';
import 'package:hiddify/features/connection/notifier/connection_notifier.dart';
import 'package:hiddify/features/profile/notifier/default_anonymous_profile.dart';
import 'package:hiddify/features/proxy/data/proxy_data_providers.dart';
import 'package:hiddify/features/proxy/model/proxy_entity.dart';
import 'package:hiddify/features/settings/data/config_option_repository.dart';
import 'package:hiddify/hiddifycore/generated/v2/hcore/hcore.pb.dart';
import 'package:hiddify/hiddifycore/init_signal.dart';
import 'package:hiddify/singbox/model/singbox_config_enum.dart';
import 'package:hiddify/utils/custom_loggers.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

const stickyAutoPrefKey = 'wowvpn_auto_mode';
const manualTagPrefKey = 'wowvpn_manual_tag';
const manualNamePrefKey = 'wowvpn_manual_name';
const sessionStartedAtPrefKey = 'wowvpn_session_started_at';

const stickyAutoProbeBytes = 32 * 1024;
const manualSpeedTestBytes = 512 * 1024;
const stickyAutoSettleDelay = Duration(milliseconds: 3500);
const stickyAutoKickDelay = Duration(seconds: 1);
const stickyAutoAdoptWait = Duration(seconds: 4);
const stickyAutoMaxCandidates = 5;
const stickyAutoSpeedTimeout = Duration(seconds: 10);
const stickyAutoHealthInterval = Duration(seconds: 45);
const stickyAutoHealthTimeout = Duration(seconds: 18);
const stickyAutoPostLockCooldown = Duration(seconds: 15);
const stickyAutoFailureRetryDelay = Duration(seconds: 5);
const stickyAutoFailureThreshold = 3;

typedef UrlTestStamp = (int seconds, int nanos);

UrlTestStamp outboundTestStamp(OutboundInfo? item) =>
    item != null && item.hasUrlTestTime() ? (item.urlTestTime.seconds.toInt(), item.urlTestTime.nanos) : (0, 0);

bool isConcreteProxy(OutboundInfo item) =>
    !item.isGroup && item.tag != lowestGroupTag && item.tag != balanceGroupTag;

bool isSelectableProxy(OutboundInfo item) => isConcreteProxy(item) && !item.resting;

/// Returns the already-selected concrete outbound when returning to a live VPN session so reopening
/// the UI adopts the active server instead of re-searching and disrupting traffic.
OutboundInfo? adoptableAutoOutbound(OutboundGroup? group) {
  if (group == null) return null;
  final selected = group.selected;
  if (selected.isEmpty || selected == lowestGroupTag || selected == balanceGroupTag) return null;
  for (final item in group.items) {
    if (item.tag == selected) {
      if (!isConcreteProxy(item)) return null;
      if (item.urlTestDelay >= ConnectionConst.maxDelay) return null;
      return item;
    }
  }
  return null;
}

/// Ranks live concrete proxies by ascending url-test delay, resetting [excluded] once all live
/// candidates have already been ruled out in the current failover cycle.
({List<OutboundInfo> candidates, bool resetExcluded}) rankStickyAutoCandidates(
  Iterable<OutboundInfo> items, {
  Set<String> excluded = const {},
  int limit = stickyAutoMaxCandidates,
}) {
  final valid = items
      .where((item) => isSelectableProxy(item) && ConnectionConst.isValidDelay(item.urlTestDelay))
      .toList();
  var resetExcluded = false;
  var pool = valid.where((item) => !excluded.contains(item.tag)).toList();
  if (pool.isEmpty && valid.isNotEmpty && excluded.isNotEmpty) {
    pool = valid;
    resetExcluded = true;
  }
  pool.sort((a, b) {
    final cmp = a.urlTestDelay.compareTo(b.urlTestDelay);
    return cmp != 0 ? cmp : a.tag.compareTo(b.tag);
  });
  return (candidates: pool.take(limit).toList(), resetExcluded: resetExcluded);
}

enum SpeedProbeVerdict { pending, passed, failed }

/// Evaluates whether [item] has finished a fresh non-cached download and upload verification.
SpeedProbeVerdict evaluateSpeedProbe(
  OutboundInfo? item, {
  required bool awaitReset,
  required bool sawTesting,
}) {
  if (item == null) return SpeedProbeVerdict.failed;
  if (awaitReset && !sawTesting) return SpeedProbeVerdict.pending;
  final down = item.downloadSpeed.toInt();
  final up = item.uploadSpeed.toInt();
  final downDone = !item.downloadTesting && !item.downloadSpeedCached && down != 0;
  final upDone = !item.uploadTesting && !item.uploadSpeedCached && up != 0;
  if ((downDone && down < 0) || (upDone && up < 0)) return SpeedProbeVerdict.failed;
  if (downDone && upDone && down > 0 && up > 0) return SpeedProbeVerdict.passed;
  return SpeedProbeVerdict.pending;
}

enum HealthProbeResult { pending, healthy, dead, inconclusive }

/// Interprets one stream snapshot after sending `urlTest(lockedTag)`. Missing nodes, unadvanced
/// timestamps, or reset `0` delays never count as a dead proxy.
HealthProbeResult evaluateHealthSample(OutboundInfo? current, {required UrlTestStamp previousStamp}) {
  if (current == null) return HealthProbeResult.inconclusive;
  if (outboundTestStamp(current) == previousStamp) return HealthProbeResult.pending;
  if (ConnectionConst.isValidDelay(current.urlTestDelay)) return HealthProbeResult.healthy;
  if (current.urlTestDelay == 0) return HealthProbeResult.inconclusive;
  return HealthProbeResult.dead;
}

bool shouldFailover(int consecutiveFailures) => consecutiveFailures >= stickyAutoFailureThreshold;

class StickyAutoState {
  const StickyAutoState({
    required this.enabled,
    this.lockedTag,
    this.lockedDisplayName,
    this.manualTag,
    this.manualDisplayName,
    this.searching = false,
    this.switching = false,
  });

  final bool enabled;
  final String? lockedTag;
  final String? lockedDisplayName;
  final String? manualTag;
  final String? manualDisplayName;

  /// True only before the first concrete node is locked in Auto mode.
  final bool searching;

  /// True during background failover after the locked node failed 3 confirmed health checks.
  final bool switching;

  StickyAutoState copyWith({
    bool? enabled,
    String? lockedTag,
    String? lockedDisplayName,
    bool clearLocked = false,
    String? manualTag,
    String? manualDisplayName,
    bool? searching,
    bool? switching,
  }) => StickyAutoState(
    enabled: enabled ?? this.enabled,
    lockedTag: clearLocked ? null : (lockedTag ?? this.lockedTag),
    lockedDisplayName: clearLocked ? null : (lockedDisplayName ?? this.lockedDisplayName),
    manualTag: manualTag ?? this.manualTag,
    manualDisplayName: manualDisplayName ?? this.manualDisplayName,
    searching: searching ?? this.searching,
    switching: switching ?? this.switching,
  );
}

/// True while `Servers` runs `ServiceMode.proxy` strictly for pre-connect browsing/ping/speed tests
/// without turning on Android's system VPN tunnel.
final previewProxyModeProvider = StateProvider<bool>((ref) => false);

final previewProxyControllerProvider = Provider<PreviewProxyController>(PreviewProxyController.new);

class PreviewProxyController with AppLogger {
  PreviewProxyController(this.ref);

  final Ref ref;
  Future<void> _queue = Future.value();
  int _token = 0;

  Future<T> _serialized<T>(Future<T> Function() action) {
    final completer = Completer<T>();
    _queue = _queue.then((_) async {
      try {
        completer.complete(await action());
      } catch (e, st) {
        completer.completeError(e, st);
      }
    });
    return completer.future;
  }

  /// Starts local proxy-only core mode if VPN is currently off so servers can be listed and tested.
  Future<bool> start() {
    final token = ++_token;
    return _serialized(() async {
      if (_token != token) return false;
      final status = ref.read(connectionNotifierProvider).valueOrNull;
      if (ref.read(previewProxyModeProvider)) return true;
      if (status != null && (status.isRunning || status.isSwitching)) return true;

      final ready = await ref.read(defaultAnonymousProfileProvider.notifier).ensureReady();
      if (!ready || _token != token) return false;

      ref.read(previewProxyModeProvider.notifier).state = true;
      await ref.read(ConfigOptions.serviceMode.notifier).update(ServiceMode.proxy);
      await ref.read(connectionNotifierProvider.notifier).mayConnect();

      final after = ref.read(connectionNotifierProvider).valueOrNull;
      if (after == null || after.isDisconnected || _token != token) {
        await ref.read(connectionNotifierProvider.notifier).abortConnection();
        await ref.read(ConfigOptions.serviceMode.notifier).update(ServiceMode.tun);
        ref.read(previewProxyModeProvider.notifier).state = false;
        return false;
      }
      return true;
    });
  }

  /// Tears down the proxy-only preview session and restores `ServiceMode.tun` for the next VPN tap.
  Future<void> stop() {
    _token++;
    return _serialized(() async {
      if (!ref.read(previewProxyModeProvider)) return;
      await ref.read(connectionNotifierProvider.notifier).abortConnection();
      await ref.read(ConfigOptions.serviceMode.notifier).update(ServiceMode.tun);
      ref.read(previewProxyModeProvider.notifier).state = false;
    });
  }

  /// Guarantees no leftover proxy-only preview mode intercepts an explicit VPN connection.
  Future<void> ensureVpnMode() {
    _token++;
    return _serialized(() async {
      if (ref.read(previewProxyModeProvider)) {
        await ref.read(connectionNotifierProvider.notifier).abortConnection();
        ref.read(previewProxyModeProvider.notifier).state = false;
      }
      if (!ref.read(serviceRunningProvider) && ref.read(ConfigOptions.serviceMode) != ServiceMode.tun) {
        await ref.read(ConfigOptions.serviceMode.notifier).update(ServiceMode.tun);
      }
    });
  }
}

/// Timestamp when the active VPN tunnel connected; persisted so reopening the UI preserves duration.
final sessionStartedAtProvider = StateProvider<DateTime?>((ref) {
  final prefs = ref.read(sharedPreferencesProvider).requireValue;
  final saved = prefs.getInt(sessionStartedAtPrefKey);
  return saved == null ? null : DateTime.fromMillisecondsSinceEpoch(saved);
});

void setPersistedSessionStartedAt(WidgetRef ref, DateTime? value) {
  ref.read(sessionStartedAtProvider.notifier).state = value;
  final prefs = ref.read(sharedPreferencesProvider).requireValue;
  if (value == null) {
    unawaited(prefs.remove(sessionStartedAtPrefKey));
  } else {
    unawaited(prefs.setInt(sessionStartedAtPrefKey, value.millisecondsSinceEpoch));
  }
}

final stickyAutoControllerProvider = NotifierProvider<StickyAutoController, StickyAutoState>(StickyAutoController.new);

/// Keeps `select` pinned to one concrete proxy verified with ping + 32 KB download/upload checks,
/// switching only after [stickyAutoFailureThreshold] consecutive confirmed dead checks.
// shortcut: failover monitoring lives in Flutter so prebuilt hiddify-core.aar stays untouched;
// if Android kills the UI process, the tunnel stays locked on the active proxy until reopened.
class StickyAutoController extends Notifier<StickyAutoState> with AppLogger {
  final _excluded = <String>{};
  final _groupUpdates = StreamController<OutboundGroup>.broadcast();
  StreamSubscription<Object?>? _watchSub;
  Timer? _healthTimer;
  Timer? _resubscribeTimer;
  OutboundGroup? _latestGroup;
  DateTime? _lockedAt;
  int _epoch = 0;
  int _consecutiveFailures = 0;
  bool _checkingHealth = false;
  bool _disposed = false;
  bool _wasVpnRunning = false;

  bool get _isVpnRunning =>
      ref.read(serviceRunningProvider) &&
      !ref.read(previewProxyModeProvider) &&
      ref.read(ConfigOptions.serviceMode) == ServiceMode.tun;

  @override
  StickyAutoState build() {
    final prefs = ref.read(sharedPreferencesProvider).requireValue;
    final enabled = prefs.getBool(stickyAutoPrefKey) ?? true;
    final manualTag = prefs.getString(manualTagPrefKey);
    final manualName = prefs.getString(manualNamePrefKey);
    _disposed = false;

    ref.onDispose(() {
      _disposed = true;
      _epoch++;
      _stopTracking();
      unawaited(_groupUpdates.close());
    });

    void syncRunning() {
      final vpnRunning = _isVpnRunning;
      if (vpnRunning == _wasVpnRunning) return;
      _wasVpnRunning = vpnRunning;
      if (!vpnRunning) {
        _epoch++;
        _stopTracking();
        _excluded.clear();
        state = state.copyWith(clearLocked: true, searching: false, switching: false);
        return;
      }
      _onVpnStarted();
    }

    ref.listen<bool>(serviceRunningProvider, (_, _) => syncRunning());
    ref.listen<bool>(previewProxyModeProvider, (_, _) => syncRunning());

    ref.listen<int>(coreRestartSignalProvider, (_, _) {
      if (_wasVpnRunning && state.enabled) {
        _openProxyStream();
      }
    });

    final initial = StickyAutoState(
      enabled: enabled,
      manualTag: manualTag,
      manualDisplayName: manualName,
    );
    _wasVpnRunning = _isVpnRunning;
    if (_wasVpnRunning) {
      Future.microtask(_onVpnStarted);
    }
    return initial;
  }

  bool _isAutoActive(int epoch) => !_disposed && _epoch == epoch && state.enabled && _isVpnRunning;

  void _onVpnStarted() {
    if (_disposed || !_isVpnRunning) return;
    final epoch = ++_epoch;
    _healthTimer?.cancel();
    _healthTimer = null;
    _consecutiveFailures = 0;
    _checkingHealth = false;
    _openProxyStream();
    if (state.enabled) {
      unawaited(_adoptOrSearch(epoch));
    } else if (state.manualTag case final tag? when tag.isNotEmpty) {
      unawaited(_applySavedManual(epoch, tag));
    }
  }

  void _stopTracking() {
    _healthTimer?.cancel();
    _healthTimer = null;
    _resubscribeTimer?.cancel();
    _resubscribeTimer = null;
    unawaited(_watchSub?.cancel());
    _watchSub = null;
    _latestGroup = null;
    _lockedAt = null;
    _consecutiveFailures = 0;
    _checkingHealth = false;
  }

  Future<void> enableAuto({bool triggerSearch = true}) async {
    final prefs = ref.read(sharedPreferencesProvider).requireValue;
    await prefs.setBool(stickyAutoPrefKey, true);
    _excluded.clear();
    if (triggerSearch && _isVpnRunning) {
      final epoch = ++_epoch;
      _healthTimer?.cancel();
      _healthTimer = null;
      _consecutiveFailures = 0;
      _checkingHealth = false;
      state = state.copyWith(enabled: true, clearLocked: true, searching: true, switching: false);
      if (_watchSub == null) _openProxyStream();
      unawaited(_pickAndLock(epoch, isFailover: false));
    } else {
      _epoch++;
      _stopTracking();
      state = state.copyWith(enabled: true, clearLocked: true, searching: false, switching: false);
    }
  }

  Future<bool> selectManual(String groupTag, String outboundTag, {required String displayName}) async {
    _epoch++;
    _stopTracking();
    _excluded.clear();
    final prefs = ref.read(sharedPreferencesProvider).requireValue;
    await prefs.setBool(stickyAutoPrefKey, false);
    await prefs.setString(manualTagPrefKey, outboundTag);
    await prefs.setString(manualNamePrefKey, displayName);
    state = state.copyWith(
      enabled: false,
      clearLocked: true,
      manualTag: outboundTag,
      manualDisplayName: displayName,
      searching: false,
      switching: false,
    );
    final repo = ref.read(proxyRepositoryProvider);
    final ok = await repo.selectProxy(groupTag, outboundTag).map((_) => true).getOrElse((err) {
      loggy.warning('manual proxy selection failed', err);
      return false;
    }).run();
    if (ok) {
      unawaited(repo.urlTest(outboundTag).run());
    }
    return ok;
  }

  void _openProxyStream() {
    _resubscribeTimer?.cancel();
    unawaited(_watchSub?.cancel());
    _watchSub = ref
        .read(proxyRepositoryProvider)
        .watchProxies()
        .listen(
          (event) {
            if (_disposed || !_isVpnRunning) return;
            event.fold(
              (err) => loggy.debug('sticky auto proxy stream error', err),
              (group) {
                if (group == null) return;
                _latestGroup = group;
                if (!_groupUpdates.isClosed) _groupUpdates.add(group);
                final locked = state.lockedTag;
                final cooledDown = _lockedAt == null || DateTime.now().difference(_lockedAt!) >= stickyAutoPostLockCooldown;
                if (state.enabled && locked != null && !state.searching && !state.switching && cooledDown) {
                  final item = _findOutbound(locked);
                  if (item != null && item.urlTestDelay >= ConnectionConst.maxDelay) {
                    unawaited(_checkLockedHealth(_epoch));
                  }
                }
              },
            );
          },
          onDone: () {
            if (_disposed || !_isVpnRunning) return;
            _resubscribeTimer = Timer(const Duration(seconds: 2), () {
              if (!_disposed && _isVpnRunning) _openProxyStream();
            });
          },
        );
  }

  OutboundInfo? _findOutbound(String tag) {
    final items = _latestGroup?.items;
    if (items == null) return null;
    for (final item in items) {
      if (item.tag == tag) return item;
    }
    return null;
  }

  Future<OutboundGroup?> _waitForGroup(int epoch, Duration timeout) async {
    if (_latestGroup != null) return _latestGroup;
    final completer = Completer<OutboundGroup?>();
    final timer = Timer(timeout, () {
      if (!completer.isCompleted) completer.complete(_latestGroup);
    });
    final sub = _groupUpdates.stream.listen((group) {
      if (!completer.isCompleted) completer.complete(group);
    });
    try {
      final group = await completer.future;
      return !_disposed && _epoch == epoch ? group : null;
    } finally {
      timer.cancel();
      await sub.cancel();
    }
  }

  Future<void> _applySavedManual(int epoch, String tag) async {
    final group = await _waitForGroup(epoch, const Duration(seconds: 5));
    if (_disposed || _epoch != epoch || state.enabled || !_isVpnRunning || group == null) {
      _stopTracking();
      return;
    }
    final exists = group.items.any((item) => item.tag == tag && isConcreteProxy(item));
    if (exists && group.selected != tag) {
      final groupTag = group.tag.isEmpty ? 'select' : group.tag;
      final ok = await ref
          .read(proxyRepositoryProvider)
          .selectProxy(groupTag, tag)
          .map((_) => true)
          .getOrElse((_) => false)
          .run();
      if (ok && !_disposed && _epoch == epoch) {
        final item = _findOutbound(tag);
        if (item != null && item.urlTestDelay == 0) {
          unawaited(ref.read(proxyRepositoryProvider).urlTest(tag).run());
        }
      }
    }
    _stopTracking();
  }

  Future<void> _adoptOrSearch(int epoch) async {
    final group = await _waitForGroup(epoch, stickyAutoAdoptWait);
    if (!_isAutoActive(epoch)) return;
    final adopted = adoptableAutoOutbound(group);
    if (adopted != null) {
      loggy.info('sticky auto adopted active proxy [${adopted.tag}] (${adopted.urlTestDelay} ms)');
      _lockOn(epoch, adopted);
      return;
    }
    state = state.copyWith(enabled: true, clearLocked: true, searching: true, switching: false);
    await _pickAndLock(epoch, isFailover: false);
  }

  void _lockOn(int epoch, OutboundInfo winner) {
    _lockedAt = DateTime.now();
    _consecutiveFailures = 0;
    state = state.copyWith(
      enabled: true,
      lockedTag: winner.tag,
      lockedDisplayName: winner.nameWithDetour,
      searching: false,
      switching: false,
    );
    _healthTimer?.cancel();
    _healthTimer = Timer.periodic(stickyAutoHealthInterval, (_) => unawaited(_checkLockedHealth(epoch)));
  }

  Future<void> _waitForAnyValidCandidate(int epoch) async {
    bool hasValid() {
      final group = _latestGroup;
      return group != null &&
          group.items.any((item) => isSelectableProxy(item) && ConnectionConst.isValidDelay(item.urlTestDelay));
    }

    if (hasValid()) return;

    final completer = Completer<void>();
    final kick = Timer(stickyAutoKickDelay, () {
      if (!_isAutoActive(epoch) || completer.isCompleted) return;
      final groupTag = _latestGroup?.tag;
      unawaited(
        ref.read(proxyRepositoryProvider).urlTest(groupTag == null || groupTag.isEmpty ? 'select' : groupTag).run(),
      );
    });
    final sub = _groupUpdates.stream.listen((_) {
      if (!completer.isCompleted && (hasValid() || !_isAutoActive(epoch))) {
        completer.complete();
      }
    });
    final guard = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!completer.isCompleted && !_isAutoActive(epoch)) completer.complete();
    });
    try {
      await completer.future;
    } finally {
      kick.cancel();
      guard.cancel();
      await sub.cancel();
    }
  }

  Future<bool> _verifyTraffic(int epoch, String tag) async {
    final prev = _findOutbound(tag);
    final awaitReset =
        prev != null &&
        ((!prev.downloadSpeedCached && prev.downloadSpeed.toInt() != 0) ||
            (!prev.uploadSpeedCached && prev.uploadSpeed.toInt() != 0));
    final repo = ref.read(proxyRepositoryProvider);
    final downStarted = await repo.downloadTest(tag, stickyAutoProbeBytes).map((_) => true).getOrElse((_) => false).run();
    if (!_isAutoActive(epoch) || !downStarted) return false;
    final upStarted = await repo.uploadTest(tag, stickyAutoProbeBytes).map((_) => true).getOrElse((_) => false).run();
    if (!_isAutoActive(epoch) || !upStarted) return false;

    var sawTesting = false;
    final completer = Completer<bool>();
    void inspect() {
      if (completer.isCompleted) return;
      if (!_isAutoActive(epoch)) {
        completer.complete(false);
        return;
      }
      final item = _findOutbound(tag);
      if (item != null &&
          (item.downloadTesting ||
              item.uploadTesting ||
              (!item.downloadSpeedCached && item.downloadSpeed.toInt() == 0))) {
        sawTesting = true;
      }
      switch (evaluateSpeedProbe(item, awaitReset: awaitReset, sawTesting: sawTesting)) {
        case SpeedProbeVerdict.passed:
          completer.complete(true);
        case SpeedProbeVerdict.failed:
          completer.complete(false);
        case SpeedProbeVerdict.pending:
      }
    }

    final timeout = Timer(stickyAutoSpeedTimeout, () {
      if (!completer.isCompleted) completer.complete(false);
    });
    final sub = _groupUpdates.stream.listen((_) => inspect());
    inspect();
    try {
      return await completer.future;
    } finally {
      timeout.cancel();
      await sub.cancel();
    }
  }

  Future<void> _pickAndLock(int epoch, {required bool isFailover}) async {
    await _waitForAnyValidCandidate(epoch);
    if (!_isAutoActive(epoch)) return;

    await Future<void>.delayed(stickyAutoSettleDelay);
    if (!_isAutoActive(epoch)) return;

    final group = _latestGroup;
    if (group == null) return;
    final ranked = rankStickyAutoCandidates(group.items, excluded: _excluded);
    if (ranked.resetExcluded) _excluded.clear();
    if (ranked.candidates.isEmpty) {
      unawaited(_pickAndLock(epoch, isFailover: isFailover));
      return;
    }

    OutboundInfo? winner;
    for (final candidate in ranked.candidates) {
      if (!_isAutoActive(epoch)) return;
      loggy.debug('sticky auto verifying traffic on [${candidate.tag}] (${candidate.urlTestDelay} ms)');
      if (await _verifyTraffic(epoch, candidate.tag)) {
        winner = candidate;
        break;
      }
    }
    if (!_isAutoActive(epoch)) return;
    // Fall back to the lowest-ping candidate if speed.cloudflare.com is blocked across top picks.
    winner ??= ranked.candidates.first;

    final groupTag = group.tag.isEmpty ? 'select' : group.tag;
    final selected = await ref
        .read(proxyRepositoryProvider)
        .selectProxy(groupTag, winner.tag)
        .map((_) => true)
        .getOrElse((err) {
          loggy.warning('sticky auto selectProxy failed for [${winner!.tag}]', err);
          return false;
        })
        .run();
    if (!_isAutoActive(epoch)) return;
    if (!selected) {
      _excluded.add(winner.tag);
      unawaited(_pickAndLock(epoch, isFailover: isFailover));
      return;
    }

    loggy.info('sticky auto locked on [${winner.tag}] (${winner.urlTestDelay} ms)');
    _lockOn(epoch, winner);
  }

  Future<HealthProbeResult> _probeLockedNode(int epoch, String locked) async {
    final before = _findOutbound(locked);
    if (before == null) return HealthProbeResult.inconclusive;
    final previousStamp = outboundTestStamp(before);
    final wasAlreadyTimedOut = before.urlTestDelay >= ConnectionConst.maxDelay;

    final sent = await ref.read(proxyRepositoryProvider).urlTest(locked).map((_) => true).getOrElse((_) => false).run();
    if (!_isAutoActive(epoch) || !sent) return HealthProbeResult.inconclusive;

    final completer = Completer<HealthProbeResult>();
    void inspect() {
      if (completer.isCompleted) return;
      if (!_isAutoActive(epoch)) {
        completer.complete(HealthProbeResult.inconclusive);
        return;
      }
      final verdict = evaluateHealthSample(_findOutbound(locked), previousStamp: previousStamp);
      if (verdict != HealthProbeResult.pending) completer.complete(verdict);
    }

    final timeout = Timer(stickyAutoHealthTimeout, () {
      if (!completer.isCompleted) {
        final current = _findOutbound(locked);
        completer.complete(
          wasAlreadyTimedOut && current != null && current.urlTestDelay >= ConnectionConst.maxDelay
              ? HealthProbeResult.dead
              : HealthProbeResult.inconclusive,
        );
      }
    });
    final sub = _groupUpdates.stream.listen((_) => inspect());
    inspect();
    try {
      return await completer.future;
    } finally {
      timeout.cancel();
      await sub.cancel();
    }
  }

  Future<void> _checkLockedHealth(int epoch) async {
    final locked = state.lockedTag;
    if (_checkingHealth || locked == null || state.searching || state.switching || !_isAutoActive(epoch)) return;
    if (_lockedAt != null && DateTime.now().difference(_lockedAt!) < stickyAutoPostLockCooldown) return;
    _checkingHealth = true;
    try {
      while (_isAutoActive(epoch) && state.lockedTag == locked) {
        final result = await _probeLockedNode(epoch, locked);
        if (!_isAutoActive(epoch) || state.lockedTag != locked) return;
        if (result == HealthProbeResult.healthy) {
          _consecutiveFailures = 0;
          return;
        }
        if (result == HealthProbeResult.inconclusive || result == HealthProbeResult.pending) {
          return;
        }
        _consecutiveFailures++;
        loggy.warning(
          'sticky auto health check failed for [$locked] ($_consecutiveFailures/$stickyAutoFailureThreshold)',
        );
        if (shouldFailover(_consecutiveFailures)) {
          _excluded.add(locked);
          _healthTimer?.cancel();
          _healthTimer = null;
          // Keep current lockedTag displayed until a verified replacement is selected.
          state = state.copyWith(switching: true);
          final groupTag = _latestGroup?.tag;
          unawaited(
            ref.read(proxyRepositoryProvider).urlTest(groupTag == null || groupTag.isEmpty ? 'select' : groupTag).run(),
          );
          unawaited(_pickAndLock(epoch, isFailover: true));
          return;
        }
        await Future<void>.delayed(stickyAutoFailureRetryDelay);
      }
    } finally {
      _checkingHealth = false;
    }
  }
}
