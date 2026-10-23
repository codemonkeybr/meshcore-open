import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart';

import '../models/auto_fetch_entry.dart';
import '../models/contact.dart';
import '../storage/auto_fetch_store.dart';
import '../utils/app_logger.dart';
import 'repeater_history_fetcher.dart';
import 'telemetry_history_service.dart';

/// Gets new telemetry readings from chosen repeaters whenever they advertise.
///
/// A repeater is chosen from its history screen. When the companion radio
/// reports an advert from a chosen repeater, a fetch is queued: one at a time,
/// since each needs the radio for a login and several requests. A repeater is
/// not fetched again within [minInterval] of its last attempt, whatever the
/// outcome, so a repeater that advertises often (or keeps failing) does not
/// keep the radio busy.
///
/// Every attempt is logged. A fetch passes only when readings were saved
/// after the login; a refused or unanswered login, or a repeater that answers
/// none of the requests after it, is a failure.
class AutoFetchHistoryService extends ChangeNotifier {
  static const Duration minInterval = Duration(minutes: 30);
  static const int maxLogEntries = 300;

  final AutoFetchStore _store;
  final Future<HistoryFetchResult> Function(Contact node) _fetch;
  final Contact? Function(String publicKeyHex) _findContact;
  final DateTime Function() _now;

  final Set<String> _enabled;
  final List<AutoFetchEntry> _log;
  final Queue<Contact> _queue = Queue();
  final Set<String> _queuedKeys = {};
  StreamSubscription<String>? _adverts;
  bool _running = false;

  AutoFetchHistoryService({
    required AutoFetchStore store,
    required Future<HistoryFetchResult> Function(Contact node) fetch,
    required Contact? Function(String publicKeyHex) findContact,
    DateTime Function()? now,
  }) : _store = store,
       _fetch = fetch,
       _findContact = findContact,
       _now = now ?? DateTime.now,
       _enabled = store.loadEnabled(),
       _log = store.loadLog();

  /// Starts reacting to adverts, given as the advertiser's full public key hex.
  void listenTo(Stream<String> adverts) {
    _adverts?.cancel();
    _adverts = adverts.listen(onAdvert);
  }

  @override
  void dispose() {
    _adverts?.cancel();
    super.dispose();
  }

  bool isEnabled(String nodeKey) => _enabled.contains(nodeKey);

  int get enabledCount => _enabled.length;

  /// Newest first.
  List<AutoFetchEntry> get entries => _log.reversed.toList(growable: false);

  Future<void> setEnabled(String nodeKey, bool enabled) async {
    final changed = enabled ? _enabled.add(nodeKey) : _enabled.remove(nodeKey);
    if (!changed) return;
    notifyListeners();
    await _store.saveEnabled(_enabled);
  }

  Future<void> clearLog() async {
    if (_log.isEmpty) return;
    _log.clear();
    notifyListeners();
    await _store.saveLog(_log);
  }

  /// An advert from [publicKeyHex] arrived. Queues a fetch when the repeater
  /// is chosen and was not fetched recently.
  void onAdvert(String publicKeyHex) {
    final nodeKey = TelemetryHistoryService.keyOf(publicKeyHex);
    if (!_enabled.contains(nodeKey) || _queuedKeys.contains(nodeKey)) return;
    if (_recentlyAttempted(nodeKey)) return;
    final contact = _findContact(publicKeyHex);
    if (contact == null) return;
    _queuedKeys.add(nodeKey);
    _queue.add(contact);
    unawaited(_drain());
  }

  bool _recentlyAttempted(String nodeKey) {
    for (final e in _log.reversed) {
      if (e.nodeKey != nodeKey) continue;
      return _now().difference(e.time) < minInterval;
    }
    return false;
  }

  Future<void> _drain() async {
    if (_running) return;
    _running = true;
    try {
      while (_queue.isNotEmpty) {
        final contact = _queue.removeFirst();
        final nodeKey = TelemetryHistoryService.keyOf(contact.publicKeyHex);
        // Still wanted? It may have been switched off while waiting.
        if (_enabled.contains(nodeKey)) await _fetchOne(contact, nodeKey);
        _queuedKeys.remove(nodeKey);
      }
    } finally {
      _running = false;
    }
  }

  Future<void> _fetchOne(Contact contact, String nodeKey) async {
    AutoFetchEntry entry;
    try {
      final result = await _fetch(contact);
      entry = AutoFetchEntry(
        time: _now(),
        nodeKey: nodeKey,
        name: contact.name,
        outcome: AutoFetchOutcome.fromResult(result),
        steps: result.steps,
      );
    } catch (e) {
      appLogger.warn('Auto fetch failed: $e', tag: 'TelemetryHistory');
      entry = AutoFetchEntry(
        time: _now(),
        nodeKey: nodeKey,
        name: contact.name,
        outcome: AutoFetchOutcome.noResponse,
      );
    }
    _log.add(entry);
    if (_log.length > maxLogEntries) {
      _log.removeRange(0, _log.length - maxLogEntries);
    }
    notifyListeners();
    await _store.saveLog(_log);
  }
}
