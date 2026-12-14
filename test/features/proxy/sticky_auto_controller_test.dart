import 'package:fixnum/fixnum.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hiddify/core/model/constants.dart';
import 'package:hiddify/features/proxy/auto/sticky_auto_controller.dart';
import 'package:hiddify/features/proxy/model/proxy_entity.dart';
import 'package:hiddify/hiddifycore/generated/google/protobuf/timestamp.pb.dart';
import 'package:hiddify/hiddifycore/generated/v2/hcore/hcore.pb.dart';

OutboundInfo _outbound(
  String tag, {
  int delay = 100,
  int testedAtSec = 0,
  bool isGroup = false,
  bool resting = false,
  int down = 0,
  int up = 0,
  bool downTesting = false,
  bool upTesting = false,
  bool downCached = false,
  bool upCached = false,
}) => OutboundInfo(
  tag: tag,
  tagDisplay: tag,
  urlTestDelay: delay,
  urlTestTime: testedAtSec > 0 ? Timestamp(seconds: Int64(testedAtSec)) : null,
  isGroup: isGroup,
  resting: resting,
  downloadSpeed: Int64(down),
  uploadSpeed: Int64(up),
  downloadTesting: downTesting,
  uploadTesting: upTesting,
  downloadSpeedCached: downCached,
  uploadSpeedCached: upCached,
);

void main() {
  group('adoptableAutoOutbound', () {
    test('adopts an already-selected concrete outbound with valid or pending delay', () {
      final group = OutboundGroup(
        tag: 'select',
        selected: 'ua-1',
        items: [_outbound(lowestGroupTag, delay: 50), _outbound('ua-1', delay: 120)],
      );
      expect(adoptableAutoOutbound(group)?.tag, 'ua-1');

      final pending = OutboundGroup(
        tag: 'select',
        selected: 'ua-1',
        items: [_outbound('ua-1', delay: 0)],
      );
      expect(adoptableAutoOutbound(pending)?.tag, 'ua-1');
    });

    test('returns null for lowest, balance, empty, group, or timed-out selection', () {
      for (final selected in ['', lowestGroupTag, balanceGroupTag, 'grp', 'dead']) {
        final group = OutboundGroup(
          tag: 'select',
          selected: selected,
          items: [
            _outbound(lowestGroupTag, delay: 40),
            _outbound(balanceGroupTag, delay: 40),
            _outbound('grp', delay: 40, isGroup: true),
            _outbound('dead', delay: ConnectionConst.maxDelay),
          ],
        );
        expect(adoptableAutoOutbound(group), isNull, reason: 'selected=$selected');
      }
    });
  });

  group('rankStickyAutoCandidates', () {
    test('excludes groups, lowest, balance, resting, and invalid delays and sorts by ping ascending', () {
      final items = [
        _outbound(lowestGroupTag, delay: 20),
        _outbound(balanceGroupTag, delay: 25),
        _outbound('custom-group', delay: 15, isGroup: true),
        _outbound('resting-node', delay: 30, resting: true),
        _outbound('untested', delay: 0),
        _outbound('timed-out', delay: ConnectionConst.maxDelay),
        _outbound('slow', delay: 320),
        _outbound('fast', delay: 80),
        _outbound('mid', delay: 140),
      ];

      final result = rankStickyAutoCandidates(items);
      expect(result.resetExcluded, isFalse);
      expect(result.candidates.map((e) => e.tag).toList(), ['fast', 'mid', 'slow']);
    });

    test('skips excluded tags while alternatives remain and limits count', () {
      final items = [
        _outbound('n1', delay: 50),
        _outbound('n2', delay: 60),
        _outbound('n3', delay: 70),
        _outbound('n4', delay: 80),
      ];

      final result = rankStickyAutoCandidates(items, excluded: {'n1'}, limit: 2);
      expect(result.resetExcluded, isFalse);
      expect(result.candidates.map((e) => e.tag).toList(), ['n2', 'n3']);
    });

    test('resets exclusions when every live candidate has already failed', () {
      final items = [
        _outbound('n1', delay: 90),
        _outbound('n2', delay: 45),
      ];

      final result = rankStickyAutoCandidates(items, excluded: {'n1', 'n2'});
      expect(result.resetExcluded, isTrue);
      expect(result.candidates.map((e) => e.tag).toList(), ['n2', 'n1']);
    });
  });

  group('evaluateSpeedProbe', () {
    test('rejects cached speeds from an earlier run as pending', () {
      final item = _outbound('n1', down: 500000, up: 300000, downCached: true, upCached: true);
      expect(evaluateSpeedProbe(item, awaitReset: false, sawTesting: false), SpeedProbeVerdict.pending);
    });

    test('waits for testing transition when node already had fresh speed before probe started', () {
      final staleFresh = _outbound('n1', down: 500000, up: 300000);
      expect(evaluateSpeedProbe(staleFresh, awaitReset: true, sawTesting: false), SpeedProbeVerdict.pending);
      expect(evaluateSpeedProbe(staleFresh, awaitReset: true, sawTesting: true), SpeedProbeVerdict.passed);
    });

    test('passes only when both fresh download and upload are positive and finished', () {
      expect(
        evaluateSpeedProbe(_outbound('n1', down: 400000, upTesting: true), awaitReset: false, sawTesting: true),
        SpeedProbeVerdict.pending,
      );
      expect(
        evaluateSpeedProbe(_outbound('n1', down: 400000, up: 200000), awaitReset: false, sawTesting: true),
        SpeedProbeVerdict.passed,
      );
    });

    test('fails fast when either fresh direction reports failure (-1) or node vanishes', () {
      expect(
        evaluateSpeedProbe(_outbound('n1', down: -1, upTesting: true), awaitReset: false, sawTesting: true),
        SpeedProbeVerdict.failed,
      );
      expect(
        evaluateSpeedProbe(_outbound('n1', down: 400000, up: -1), awaitReset: false, sawTesting: true),
        SpeedProbeVerdict.failed,
      );
      expect(evaluateSpeedProbe(null, awaitReset: false, sawTesting: true), SpeedProbeVerdict.failed);
    });
  });

  group('evaluateHealthSample', () {
    test('waits while urlTestTime matches the previous stamp', () {
      final same = _outbound('n1', delay: ConnectionConst.maxDelay, testedAtSec: 100);
      expect(evaluateHealthSample(same, previousStamp: (100, 0)), HealthProbeResult.pending);
    });

    test('returns inconclusive when node disappears or resets delay to 0', () {
      expect(evaluateHealthSample(null, previousStamp: (100, 0)), HealthProbeResult.inconclusive);
      final zero = _outbound('n1', delay: 0, testedAtSec: 105);
      expect(evaluateHealthSample(zero, previousStamp: (100, 0)), HealthProbeResult.inconclusive);
    });

    test('classifies updated samples as healthy or dead', () {
      final ok = _outbound('n1', delay: 240, testedAtSec: 105);
      final dead = _outbound('n1', delay: ConnectionConst.maxDelay, testedAtSec: 105);
      expect(evaluateHealthSample(ok, previousStamp: (100, 0)), HealthProbeResult.healthy);
      expect(evaluateHealthSample(dead, previousStamp: (100, 0)), HealthProbeResult.dead);
    });
  });

  group('shouldFailover', () {
    test('requires three consecutive confirmed dead checks before switching nodes', () {
      expect(shouldFailover(0), isFalse);
      expect(shouldFailover(1), isFalse);
      expect(shouldFailover(2), isFalse);
      expect(shouldFailover(3), isTrue);
      expect(shouldFailover(4), isTrue);
    });
  });
}
