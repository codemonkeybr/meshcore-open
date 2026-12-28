import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';

import '../utils/app_logger.dart';

/// Keeps the radio's advertised position in step with the phone's GPS.
///
/// Runs only while the app is in the foreground, a radio is connected and the
/// user has turned the setting on; otherwise no location updates are
/// requested. A new fix is sent to the radio after the phone has moved
/// [distanceFilterMeters], and never more often than [minSendInterval].
class PhoneLocationFollowService {
  static const int distanceFilterMeters = 50;
  static const Duration minSendInterval = Duration(seconds: 60);

  final bool Function() _enabled;
  final bool Function() _connected;
  final Future<void> Function(double lat, double lon) _send;
  final Stream<Position> Function() _positions;
  final Future<bool> Function() _hasPermission;
  final DateTime Function() _now;
  final bool _supported;

  StreamSubscription<Position>? _subscription;
  bool _foreground = true;
  int _generation = 0;
  DateTime? _lastSent;

  /// Newest fix that arrived too soon after the last send, and its timer.
  Position? _pending;
  Timer? _pendingTimer;

  /// Permission was missing. Not asked again until following is switched off
  /// and on or the app returns to the foreground.
  bool _denied = false;

  PhoneLocationFollowService({
    required bool Function() enabled,
    required bool Function() connected,
    required Future<void> Function(double lat, double lon) send,
    Stream<Position> Function()? positions,
    Future<bool> Function()? hasPermission,
    DateTime Function()? now,
    bool? supported,
  }) : _enabled = enabled,
       _connected = connected,
       _send = send,
       _positions = positions ?? _devicePositions,
       _hasPermission = hasPermission ?? _devicePermission,
       _now = now ?? DateTime.now,
       _supported = supported ?? isPhonePlatform;

  /// Android and iOS are the only platforms with a phone GPS to follow.
  static bool get isPhonePlatform =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  static Stream<Position> _devicePositions() => Geolocator.getPositionStream(
    locationSettings: const LocationSettings(
      accuracy: LocationAccuracy.high,
      distanceFilter: distanceFilterMeters,
    ),
  );

  static Future<bool> _devicePermission() async {
    final permission = await Geolocator.checkPermission();
    return permission == LocationPermission.whileInUse ||
        permission == LocationPermission.always;
  }

  /// Asks for location permission, for the settings toggle. Returns whether
  /// location can now be read.
  static Future<bool> requestPermission() async {
    if (!await Geolocator.isLocationServiceEnabled()) return false;
    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
    }
    return permission == LocationPermission.whileInUse ||
        permission == LocationPermission.always;
  }

  /// Call when the app moves to or from the foreground.
  void setForeground(bool foreground) {
    _foreground = foreground;
    refresh();
  }

  /// Re-evaluates whether updates should be running. Call when the setting or
  /// the connection changes.
  void refresh() {
    final shouldRun = _supported && _foreground && _enabled() && _connected();
    if (shouldRun) {
      if (_subscription == null && !_denied) unawaited(_start());
    } else {
      _denied = false;
      _stop();
    }
  }

  Future<void> _start() async {
    final generation = ++_generation;
    // A placeholder keeps a second refresh() from starting another stream
    // while the permission check is pending.
    _subscription = const Stream<Position>.empty().listen(null);
    final allowed = await _hasPermission();
    if (generation != _generation) return;
    if (!allowed) {
      appLogger.warn(
        'Phone location permission missing; not following',
        tag: 'PhoneLocation',
      );
      _stop();
      _denied = true;
      return;
    }
    unawaited(_subscription?.cancel());
    _subscription = _positions().listen(
      _onPosition,
      onError: (Object e) =>
          appLogger.warn('Phone location error: $e', tag: 'PhoneLocation'),
    );
  }

  void _stop() {
    _generation++;
    _subscription?.cancel();
    _subscription = null;
    _pendingTimer?.cancel();
    _pendingTimer = null;
    _pending = null;
  }

  void _onPosition(Position position) {
    final now = _now();
    final last = _lastSent;
    final wait = last == null
        ? Duration.zero
        : minSendInterval - now.difference(last);
    if (wait > Duration.zero) {
      // Sent once the interval is over, so the last fix before the phone
      // stops moving is not lost.
      _pending = position;
      _pendingTimer ??= Timer(wait, () {
        _pendingTimer = null;
        final pending = _pending;
        if (pending != null) _onPosition(pending);
      });
      return;
    }
    _pendingTimer?.cancel();
    _pendingTimer = null;
    _pending = null;
    if (!_connected()) return;
    _lastSent = now;
    unawaited(
      _send(position.latitude, position.longitude).catchError(
        (Object e) => appLogger.warn(
          'Sending phone location failed: $e',
          tag: 'PhoneLocation',
        ),
      ),
    );
  }

  void dispose() => _stop();
}
