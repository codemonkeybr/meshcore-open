import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meshcore_open/connector/meshcore_connector.dart';
import 'package:meshcore_open/connector/meshcore_protocol.dart';
import 'package:meshcore_open/l10n/app_localizations.dart';
import 'package:meshcore_open/models/contact.dart';
import 'package:meshcore_open/models/path_selection.dart';
import 'package:meshcore_open/models/telemetry_history.dart';
import 'package:meshcore_open/screens/neighbors_screen.dart';
import 'package:meshcore_open/screens/repeater_status_screen.dart';
import 'package:meshcore_open/screens/telemetry_screen.dart';
import 'package:meshcore_open/services/app_settings_service.dart';
import 'package:meshcore_open/services/telemetry_history_service.dart';
import 'package:meshcore_open/storage/prefs_manager.dart';
import 'package:meshcore_open/storage/telemetry_history_store.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

final _node = Contact(
  publicKey: Uint8List.fromList(List<int>.generate(32, (i) => 0x40 + i)),
  name: 'Hill',
  type: advTypeRepeater,
  pathLength: 0,
  path: Uint8List(0),
  lastSeen: DateTime(2026),
);

class _Connector extends MeshCoreConnector {
  final _frames = StreamController<Uint8List>.broadcast(sync: true);

  @override
  Stream<Uint8List> get receivedFrames => _frames.stream;

  @override
  Future<PathSelection> preparePathForContactSend(Contact contact) async =>
      const PathSelection(pathBytes: [], hopCount: 0, useFlood: false);

  @override
  void recordRepeaterPathResult(
    Contact contact,
    PathSelection selection,
    bool success,
    int? tripTimeMs,
  ) {}

  @override
  Future<void> sendFrame(
    Uint8List data, {
    String? channelSendQueueId,
    bool expectsGenericAck = false,
    bool waitForGenericAck = false,
  }) async {
    if (data[0] == cmdSendStatusReq) {
      final stats = ByteData(56)..setUint16(0, 4150, Endian.little);
      _emit([
        pushCodeStatusResponse,
        0,
        ..._node.publicKey.sublist(0, 6),
        ...stats.buffer.asUint8List(),
      ]);
      return;
    }
    if (data[0] != cmdSendBinaryReq) return;
    _emit([respCodeSent, 0, 1, 0, 0, 0, 0x10, 0x27, 0, 0]);
    _emit([
      pushCodeBinaryResponse,
      0,
      1,
      0,
      0,
      0,
      if (data[33] == reqTypeGetNeighbors) ...[
        1, 0, 1, 0, // total, in this page
        0xAB, 0xCD, 0xEF, 0x12, 46, 0, 0, 0, 24, // 6.0 dB
      ] else ...[
        1, 103, 0x00, 0xD7, // channel 1 temperature 21.5
      ],
    ]);
  }

  void _emit(List<int> frame) => _frames.add(Uint8List.fromList(frame));
}

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    PrefsManager.reset();
    await PrefsManager.initialize();
  });

  Future<NodeHistory> open(WidgetTester tester, Widget screen) async {
    final connector = _Connector();
    addTearDown(connector.dispose);
    final history = TelemetryHistoryService(InMemoryTelemetryHistoryStore());
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<MeshCoreConnector>.value(value: connector),
          ChangeNotifierProvider(create: (_) => AppSettingsService()),
          ChangeNotifierProvider.value(value: history),
        ],
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: screen,
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    return history.cached(TelemetryHistoryService.keyOf(_node.publicKeyHex));
  }

  testWidgets('Status saves the radio statistics', (tester) async {
    final saved = await open(
      tester,
      RepeaterStatusScreen(repeater: _node, password: ''),
    );
    expect(saved.radio, hasLength(1));
  });

  testWidgets('Neighbors saves the SNR of each neighbor', (tester) async {
    final saved = await open(
      tester,
      NeighborsScreen(repeater: _node, password: ''),
    );
    final reading = saved.neighbors.single.readings.single;
    expect(reading.prefixHex.toLowerCase(), 'abcdef12');
    expect(reading.snr, 6.0);
  });

  testWidgets('Telemetry saves the sensor values', (tester) async {
    final saved = await open(tester, TelemetryScreen(contact: _node));
    expect(saved.sensors.single.values.values, [21.5]);
  });

  test('an advert from a stored contact is announced by its key', () async {
    final connector = MeshCoreConnector();
    addTearDown(connector.dispose);
    final advert = connector.contactAdverts.first;
    connector.handleFrameForTest([pushCodeAdvert, ..._node.publicKey]);
    expect(await advert, _node.publicKeyHex);
  });
}
