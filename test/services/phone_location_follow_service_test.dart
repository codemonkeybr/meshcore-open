import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:meshcore_open/services/phone_location_follow_service.dart';

Position _at(double lat, double lon) => Position(
  latitude: lat,
  longitude: lon,
  timestamp: DateTime(2026),
  accuracy: 1,
  altitude: 0,
  altitudeAccuracy: 0,
  heading: 0,
  headingAccuracy: 0,
  speed: 0,
  speedAccuracy: 0,
);

void main() {
  late StreamController<Position> positions;
  late bool enabled;
  late bool connected;
  late bool permitted;
  late DateTime now;
  late List<(double, double)> sent;
  late PhoneLocationFollowService service;

  setUp(() {
    positions = StreamController<Position>(sync: true);
    enabled = true;
    connected = true;
    permitted = true;
    now = DateTime(2026);
    sent = [];
    service = PhoneLocationFollowService(
      enabled: () => enabled,
      connected: () => connected,
      send: (lat, lon) async => sent.add((lat, lon)),
      positions: () => positions.stream,
      hasPermission: () async => permitted,
      now: () => now,
      supported: true,
    );
  });

  tearDown(() async {
    service.dispose();
    unawaited(positions.close());
  });

  test('sends a fix, throttling fixes inside the minimum interval', () async {
    service.refresh();
    await pumpEventQueue();

    positions.add(_at(1, 2));
    now = now.add(const Duration(seconds: 10));
    positions.add(_at(3, 4));
    now = now.add(PhoneLocationFollowService.minSendInterval);
    positions.add(_at(5, 6));

    expect(sent, [(1.0, 2.0), (5.0, 6.0)]);
  });

  test('does nothing while backgrounded, and resumes on foreground', () async {
    service.setForeground(false);
    await pumpEventQueue();
    expect(positions.hasListener, isFalse);

    service.setForeground(true);
    await pumpEventQueue();
    expect(positions.hasListener, isTrue);
  });

  test('stops when disabled or disconnected', () async {
    service.refresh();
    await pumpEventQueue();
    expect(positions.hasListener, isTrue);

    enabled = false;
    service.refresh();
    expect(positions.hasListener, isFalse);

    enabled = true;
    connected = false;
    service.refresh();
    await pumpEventQueue();
    expect(positions.hasListener, isFalse);
  });

  test('does not follow without permission', () async {
    permitted = false;
    service.refresh();
    await pumpEventQueue();
    expect(positions.hasListener, isFalse);
  });

  testWidgets('a fix that came too soon is sent when the interval ends', (
    tester,
  ) async {
    service.refresh();
    await tester.pump();
    positions.add(_at(1, 2));
    now = now.add(const Duration(seconds: 10));
    positions.add(_at(3, 4));
    positions.add(_at(5, 6));
    expect(sent, [(1.0, 2.0)]);

    now = now.add(const Duration(seconds: 50));
    await tester.pump(const Duration(seconds: 50));
    expect(sent, [(1.0, 2.0), (5.0, 6.0)]);
  });

  test('missing permission is checked again only after a restart', () async {
    var checks = 0;
    service = PhoneLocationFollowService(
      enabled: () => true,
      connected: () => true,
      send: (_, _) async {},
      positions: () => positions.stream,
      hasPermission: () async => ++checks > 1,
      supported: true,
    );
    service.refresh();
    await pumpEventQueue();
    service.refresh();
    await pumpEventQueue();
    expect(checks, 1);

    service.setForeground(false);
    service.setForeground(true);
    await pumpEventQueue();
    expect(checks, 2);
    expect(positions.hasListener, isTrue);
  });
}
