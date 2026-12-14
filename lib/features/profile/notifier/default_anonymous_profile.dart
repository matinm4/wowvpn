import 'package:hiddify/features/connection/notifier/connection_notifier.dart';
import 'package:hiddify/features/profile/data/profile_data_providers.dart';
import 'package:hiddify/features/profile/model/profile_entity.dart';
import 'package:hiddify/features/profile/notifier/active_profile_notifier.dart';
import 'package:hiddify/utils/custom_loggers.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

const anonymousProfileName = 'Anonymous';
const anonymousProfileUrl =
    'https://raw.githubusercontent.com/4n0nymou3/multi-proxy-config-fetcher/refs/heads/main/configs/proxy_configs.txt';
const anonymousProfileUpdateHours = 12;

class DefaultAnonymousProfileState {
  const DefaultAnonymousProfileState({this.loading = false, this.error});

  final bool loading;
  final String? error;
}

final defaultAnonymousProfileProvider =
    NotifierProvider<DefaultAnonymousProfileController, DefaultAnonymousProfileState>(
      DefaultAnonymousProfileController.new,
    );

/// Keeps the built-in `Anonymous` subscription seeded and active without exposing profile import UI.
class DefaultAnonymousProfileController extends Notifier<DefaultAnonymousProfileState> with AppLogger {
  Future<bool>? _inFlight;

  @override
  DefaultAnonymousProfileState build() => const DefaultAnonymousProfileState();

  Future<bool> ensureReady({bool forceRefresh = false}) {
    return _inFlight ??= _run(forceRefresh: forceRefresh).whenComplete(() => _inFlight = null);
  }

  Future<bool> _run({required bool forceRefresh}) async {
    final repo = await ref.read(profileRepositoryProvider.future);
    final active = await ref.read(activeProfileProvider.future);
    if (!forceRefresh && active is RemoteProfileEntity && active.url == anonymousProfileUrl) {
      if (state.error != null || state.loading) state = const DefaultAnonymousProfileState();
      return true;
    }

    if (!forceRefresh) {
      final all = await repo.watchAll().first;
      final existing = all.getOrElse((_) => const []).whereType<RemoteProfileEntity>().where((p) => p.url == anonymousProfileUrl).firstOrNull;
      if (existing != null) {
        final activated = await repo.setAsActive(existing.id).map((_) => true).getOrElse((_) => false).run();
        if (activated) {
          state = const DefaultAnonymousProfileState();
          return true;
        }
      }
    }

    state = const DefaultAnonymousProfileState(loading: true);
    final ok = await repo
        .upsertRemote(
          anonymousProfileUrl,
          userOverride: const UserOverride(
            name: anonymousProfileName,
            updateInterval: anonymousProfileUpdateHours,
          ),
          activate: true,
        )
        .map((_) => true)
        .getOrElse((err) {
          loggy.warning('failed to fetch default Anonymous profile', err);
          return false;
        })
        .run();

    if (!ok) {
      state = const DefaultAnonymousProfileState(error: 'Failed to load servers · Tap sync');
      return false;
    }

    state = const DefaultAnonymousProfileState();
    if (forceRefresh && ref.read(serviceRunningProvider)) {
      final updated = await ref.read(activeProfileProvider.future);
      if (updated != null) {
        await ref.read(connectionNotifierProvider.notifier).reconnect(updated);
      }
    }
    return true;
  }
}
