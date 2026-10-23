import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:meshcore_open/connector/meshcore_protocol.dart';
import 'package:meshcore_open/models/auto_fetch_entry.dart';
import 'package:meshcore_open/models/contact.dart';
import 'package:meshcore_open/services/auto_fetch_history_service.dart';
import 'package:meshcore_open/services/repeater_history_fetcher.dart';
import 'package:meshcore_open/services/telemetry_history_service.dart';
import 'package:meshcore_open/storage/auto_fetch_store.dart';
import 'package:meshcore_open/storage/prefs_manager.dart';
import 'package:shared_preferences/shared_preferences.dart';

Contact _repeater(int seed, {String name = 'Auburn'}) => Contact(
  publicKey: Uint8List.fromList(List<int>.generate(32, (i) => seed + i)),
  name: name,
  type: advTypeRepeater,
  pathLength: 0,
  path: Uint8List(0),
  lastSeen: DateTime.now(),
);

const _allDone = {
  HistoryFetchStep.login: HistoryStepState.done,
  HistoryFetchStep.radio: HistoryStepState.done,
  HistoryFetchStep.neighbors: HistoryStepState.done,
  HistoryFetchStep.sensors: HistoryStepState.done,
};

HistoryFetchResult _ok([Map<HistoryFetchStep, HistoryStepState>? steps]) =>
    HistoryFetchResult(steps: steps ?? _allDone);

void main() {
  late DateTime clock;
  late List<Contact> contacts;
  late List<String> fetched;
  late Future<HistoryFetchResult> Function(Contact) fetchBehavior;
  late StreamController<String> adverts;

  AutoFetchHistoryService build() {
    final service = AutoFetchHistoryService(
      store: AutoFetchStore(),
      now: () => clock,
      fetch: (node) {
        fetched.add(node.name);
        return fetchBehavior(node);
      },
      findContact: (hex) =>
          contacts.where((c) => c.publicKeyHex == hex).firstOrNull,
    );
    service.listenTo(adverts.stream);
    return service;
  }

  /// Lets queued fetches and the events that start them run.
  Future<void> settle() => Future<void>.delayed(Duration.zero);

  Future<void> advert(Contact c) async {
    adverts.add(c.publicKeyHex);
    await settle();
  }

  late Contact auburn;
  late Contact cranston;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    PrefsManager.reset();
    await PrefsManager.initialize();
    clock = DateTime(2026, 10, 20, 12);
    auburn = _repeater(0x10, name: 'Auburn');
    cranston = _repeater(0x50, name: 'Cranston');
    contacts = [auburn, cranston];
    fetched = [];
    fetchBehavior = (_) async => _ok();
    adverts = StreamController<String>.broadcast();
  });

  tearDown(() => adverts.close());

  String key(Contact c) => TelemetryHistoryService.keyOf(c.publicKeyHex);

  test('an advert from a repeater that is not chosen does nothing', () async {
    final service = build();
    await advert(auburn);
    expect(fetched, isEmpty);
    expect(service.entries, isEmpty);
  });

  test('an advert from a chosen repeater fetches and logs a pass', () async {
    final service = build();
    await service.setEnabled(key(auburn), true);
    await advert(auburn);

    expect(fetched, ['Auburn']);
    final entry = service.entries.single;
    expect(entry.name, 'Auburn');
    expect(entry.outcome, AutoFetchOutcome.success);
    expect(entry.isPartial, isFalse);
    expect(entry.time, clock);
  });

  test('a refused login is a failure', () async {
    fetchBehavior = (_) async => const HistoryFetchResult(
      failure: HistoryFetchFailure.loginRejected,
      steps: {HistoryFetchStep.login: HistoryStepState.failed},
    );
    final service = build();
    await service.setEnabled(key(auburn), true);
    await advert(auburn);
    expect(service.entries.single.outcome, AutoFetchOutcome.loginRejected);
    expect(service.entries.single.outcome.isSuccess, isFalse);
  });

  test('an unanswered login is a failure', () async {
    fetchBehavior = (_) async => const HistoryFetchResult(
      failure: HistoryFetchFailure.noAnswer,
      steps: {HistoryFetchStep.login: HistoryStepState.failed},
    );
    final service = build();
    await service.setEnabled(key(auburn), true);
    await advert(auburn);
    expect(service.entries.single.outcome, AutoFetchOutcome.loginNoAnswer);
  });

  test(
    'logging in alone is not a pass: no answer to any request fails',
    () async {
      fetchBehavior = (_) async => const HistoryFetchResult(
        failure: HistoryFetchFailure.noAnswer,
        steps: {
          HistoryFetchStep.login: HistoryStepState.done,
          HistoryFetchStep.radio: HistoryStepState.failed,
          HistoryFetchStep.neighbors: HistoryStepState.failed,
          HistoryFetchStep.sensors: HistoryStepState.failed,
        },
      );
      final service = build();
      await service.setEnabled(key(auburn), true);
      await advert(auburn);
      expect(service.entries.single.outcome, AutoFetchOutcome.noResponse);
      expect(service.entries.single.outcome.isSuccess, isFalse);
    },
  );

  test(
    'a fetch that saved some readings passes and is marked partial',
    () async {
      fetchBehavior = (_) async => _ok({
        HistoryFetchStep.login: HistoryStepState.done,
        HistoryFetchStep.radio: HistoryStepState.done,
        HistoryFetchStep.neighbors: HistoryStepState.failed,
        HistoryFetchStep.sensors: HistoryStepState.done,
      });
      final service = build();
      await service.setEnabled(key(auburn), true);
      await advert(auburn);
      expect(service.entries.single.outcome, AutoFetchOutcome.success);
      expect(service.entries.single.isPartial, isTrue);
    },
  );

  test('a fetch that throws is logged as a failure', () async {
    fetchBehavior = (_) async => throw StateError('boom');
    final service = build();
    await service.setEnabled(key(auburn), true);
    await advert(auburn);
    expect(service.entries.single.outcome.isSuccess, isFalse);
  });

  test('the same repeater is not fetched again within 30 minutes', () async {
    final service = build();
    await service.setEnabled(key(auburn), true);
    await advert(auburn);
    clock = clock.add(const Duration(minutes: 29));
    await advert(auburn);
    expect(fetched, ['Auburn']);

    clock = clock.add(const Duration(minutes: 2));
    await advert(auburn);
    expect(fetched, ['Auburn', 'Auburn']);
    expect(service.entries, hasLength(2));
  });

  test('a failed attempt also waits out the interval', () async {
    fetchBehavior = (_) async => const HistoryFetchResult(
      failure: HistoryFetchFailure.noAnswer,
      steps: {HistoryFetchStep.login: HistoryStepState.failed},
    );
    final service = build();
    await service.setEnabled(key(auburn), true);
    await advert(auburn);
    clock = clock.add(const Duration(minutes: 5));
    await advert(auburn);
    expect(fetched, ['Auburn']);
  });

  test('fetches run one at a time, in the order the adverts came', () async {
    final gate = Completer<void>();
    fetchBehavior = (node) async {
      if (node.name == 'Auburn') await gate.future;
      return _ok();
    };
    final service = build();
    await service.setEnabled(key(auburn), true);
    await service.setEnabled(key(cranston), true);

    await advert(auburn);
    await advert(cranston);
    expect(fetched, ['Auburn'], reason: 'Cranston waits for Auburn');

    gate.complete();
    await settle();
    await settle();
    expect(fetched, ['Auburn', 'Cranston']);
    expect(service.entries.map((e) => e.name), ['Cranston', 'Auburn']);
  });

  test('an advert while the repeater is already waiting is ignored', () async {
    final gate = Completer<void>();
    fetchBehavior = (node) async {
      if (node.name == 'Auburn') await gate.future;
      return _ok();
    };
    final service = build();
    await service.setEnabled(key(auburn), true);
    await advert(auburn);
    await advert(auburn);
    gate.complete();
    await settle();
    expect(fetched, ['Auburn']);
  });

  test('a repeater switched off while waiting is skipped', () async {
    final gate = Completer<void>();
    fetchBehavior = (node) async {
      if (node.name == 'Auburn') await gate.future;
      return _ok();
    };
    final service = build();
    await service.setEnabled(key(auburn), true);
    await service.setEnabled(key(cranston), true);
    await advert(auburn);
    await advert(cranston);
    await service.setEnabled(key(cranston), false);

    gate.complete();
    await settle();
    await settle();
    expect(fetched, ['Auburn']);
  });

  test('an advert from a repeater that is not a contact is skipped', () async {
    final service = build();
    await service.setEnabled(key(auburn), true);
    contacts = [];
    await advert(auburn);
    expect(fetched, isEmpty);
  });

  test('what is chosen and the log survive a restart', () async {
    final service = build();
    await service.setEnabled(key(auburn), true);
    await advert(auburn);

    final restarted = build();
    expect(restarted.isEnabled(key(auburn)), isTrue);
    expect(restarted.isEnabled(key(cranston)), isFalse);
    expect(restarted.entries.single.name, 'Auburn');
    expect(restarted.entries.single.outcome, AutoFetchOutcome.success);
  });

  test('switching off stops fetching and keeps the log', () async {
    final service = build();
    await service.setEnabled(key(auburn), true);
    await advert(auburn);
    await service.setEnabled(key(auburn), false);
    clock = clock.add(const Duration(hours: 2));
    await advert(auburn);
    expect(fetched, ['Auburn']);
    expect(service.entries, hasLength(1));
  });

  test('the log keeps only the newest entries', () async {
    final service = build();
    await service.setEnabled(key(auburn), true);
    for (var i = 0; i < AutoFetchHistoryService.maxLogEntries + 5; i++) {
      clock = clock.add(const Duration(hours: 1));
      await advert(auburn);
    }
    expect(service.entries, hasLength(AutoFetchHistoryService.maxLogEntries));
    expect(service.entries.first.time, clock);
  });

  test('clearing the log empties it and keeps the chosen repeaters', () async {
    final service = build();
    await service.setEnabled(key(auburn), true);
    await advert(auburn);
    await service.clearLog();
    expect(service.entries, isEmpty);
    expect(build().entries, isEmpty);
    expect(build().isEnabled(key(auburn)), isTrue);
  });

  group('AutoFetchEntry', () {
    test('survives a round trip through JSON', () {
      final entry = AutoFetchEntry(
        time: DateTime.fromMillisecondsSinceEpoch(1760000000000),
        nodeKey: 'aabbccddee',
        name: 'Auburn',
        outcome: AutoFetchOutcome.noResponse,
        steps: const {
          HistoryFetchStep.login: HistoryStepState.done,
          HistoryFetchStep.radio: HistoryStepState.failed,
        },
      );
      final back = AutoFetchEntry.fromJson(entry.toJson())!;
      expect(back.time, entry.time);
      expect(back.nodeKey, 'aabbccddee');
      expect(back.name, 'Auburn');
      expect(back.outcome, AutoFetchOutcome.noResponse);
      expect(back.steps, entry.steps);
    });

    test('damaged entries are dropped', () {
      expect(AutoFetchEntry.fromJson('nope'), isNull);
      expect(AutoFetchEntry.fromJson({'t': 1, 'n': 'a', 'o': 'zzz'}), isNull);
      expect(AutoFetchEntry.fromJson({'n': 'a', 'o': 'success'}), isNull);
    });

    test('a not connected radio is a failure', () {
      final outcome = AutoFetchOutcome.fromResult(
        const HistoryFetchResult(failure: HistoryFetchFailure.notConnected),
      );
      expect(outcome, AutoFetchOutcome.notConnected);
      expect(outcome.isSuccess, isFalse);
    });
  });
}
