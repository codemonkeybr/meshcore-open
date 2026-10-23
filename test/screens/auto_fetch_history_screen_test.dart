import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meshcore_open/connector/meshcore_protocol.dart';
import 'package:meshcore_open/l10n/app_localizations.dart';
import 'package:meshcore_open/models/contact.dart';
import 'package:meshcore_open/screens/auto_fetch_history_screen.dart';
import 'package:meshcore_open/services/auto_fetch_history_service.dart';
import 'package:meshcore_open/services/repeater_history_fetcher.dart';
import 'package:meshcore_open/services/telemetry_history_service.dart';
import 'package:meshcore_open/storage/auto_fetch_store.dart';
import 'package:meshcore_open/storage/prefs_manager.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

Contact _repeater(int seed, String name) => Contact(
  publicKey: Uint8List.fromList(List<int>.generate(32, (i) => seed + i)),
  name: name,
  type: advTypeRepeater,
  pathLength: 0,
  path: Uint8List(0),
  lastSeen: DateTime.now(),
);

void main() {
  final auburn = _repeater(0x10, 'Auburn');
  final cranston = _repeater(0x50, 'Cranston');

  late StreamController<String> adverts;
  late AutoFetchHistoryService service;
  late Map<String, HistoryFetchResult> results;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    PrefsManager.reset();
    await PrefsManager.initialize();
    adverts = StreamController<String>.broadcast();
    results = {};
    service = AutoFetchHistoryService(
      store: AutoFetchStore(),
      fetch: (node) async => results[node.name]!,
      findContact: (hex) =>
          [auburn, cranston].where((c) => c.publicKeyHex == hex).firstOrNull,
    )..listenTo(adverts.stream);
  });

  tearDown(() => adverts.close());

  Widget app() => ChangeNotifierProvider<AutoFetchHistoryService>.value(
    value: service,
    child: const MaterialApp(
      locale: Locale('en'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: AutoFetchHistoryScreen(),
    ),
  );

  AppLocalizations l10n(WidgetTester tester) =>
      AppLocalizations.of(tester.element(find.byType(Scaffold)));

  testWidgets('says so when nothing was fetched yet', (tester) async {
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    expect(find.text(l10n(tester).autoFetch_emptyTitle), findsOneWidget);
    expect(find.text(l10n(tester).autoFetch_enabledNone), findsOneWidget);
  });

  testWidgets('lists passes and failures with the reason', (tester) async {
    results = {
      'Auburn': const HistoryFetchResult(
        steps: {
          HistoryFetchStep.login: HistoryStepState.done,
          HistoryFetchStep.radio: HistoryStepState.done,
        },
      ),
      'Cranston': const HistoryFetchResult(
        failure: HistoryFetchFailure.loginRejected,
        steps: {HistoryFetchStep.login: HistoryStepState.failed},
      ),
    };
    await service.setEnabled(
      TelemetryHistoryService.keyOf(auburn.publicKeyHex),
      true,
    );
    await service.setEnabled(
      TelemetryHistoryService.keyOf(cranston.publicKeyHex),
      true,
    );
    await tester.runAsync(() async {
      adverts.add(auburn.publicKeyHex);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      adverts.add(cranston.publicKeyHex);
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });

    await tester.pumpWidget(app());
    await tester.pumpAndSettle();

    final t = l10n(tester);
    expect(find.text('Auburn'), findsOneWidget);
    expect(find.text('Cranston'), findsOneWidget);
    expect(find.textContaining(t.autoFetch_outcomeSuccess), findsOneWidget);
    expect(find.text(t.autoFetch_outcomeLoginRejected), findsOneWidget);
    expect(find.text(t.autoFetch_totals(1, 1)), findsOneWidget);
    expect(find.text(t.autoFetch_enabledCount(2)), findsOneWidget);
  });

  testWidgets('clearing the log asks first', (tester) async {
    results = {
      'Auburn': const HistoryFetchResult(
        failure: HistoryFetchFailure.noAnswer,
        steps: {
          HistoryFetchStep.login: HistoryStepState.done,
          HistoryFetchStep.radio: HistoryStepState.failed,
        },
      ),
    };
    await service.setEnabled(
      TelemetryHistoryService.keyOf(auburn.publicKeyHex),
      true,
    );
    await tester.runAsync(() async {
      adverts.add(auburn.publicKeyHex);
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();

    final t = l10n(tester);
    expect(find.text(t.autoFetch_outcomeNoResponse), findsOneWidget);

    await tester.tap(find.byTooltip(t.autoFetch_clearLog));
    await tester.pumpAndSettle();
    expect(find.text(t.autoFetch_clearConfirmTitle), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, t.autoFetch_clearLog));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pumpAndSettle();
    expect(find.text(t.autoFetch_emptyTitle), findsOneWidget);
    expect(service.entries, isEmpty);
  });
}
