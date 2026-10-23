import 'dart:convert';

import '../models/auto_fetch_entry.dart';
import '../utils/app_logger.dart';
import 'prefs_manager.dart';

/// Persists which repeaters are fetched automatically and the log of those
/// fetches.
///
/// Both are global, not per radio: the telemetry history they feed is shared
/// by every companion, keyed by the repeater's public key alone.
class AutoFetchStore {
  static const String _enabledKey = 'auto_fetch_history_enabled';
  static const String _logKey = 'auto_fetch_history_log';

  Set<String> loadEnabled() {
    final raw = PrefsManager.instance.getString(_enabledKey);
    if (raw == null || raw.isEmpty) return {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return {};
      return {
        for (final item in decoded)
          if (item is String) item,
      };
    } catch (e) {
      appLogger.warn('Could not read auto fetch repeaters: $e');
      return {};
    }
  }

  Future<void> saveEnabled(Set<String> nodeKeys) async {
    final prefs = PrefsManager.instance;
    if (nodeKeys.isEmpty) {
      await prefs.remove(_enabledKey);
      return;
    }
    await prefs.setString(_enabledKey, jsonEncode(nodeKeys.toList()..sort()));
  }

  /// The log, oldest first.
  List<AutoFetchEntry> loadLog() {
    final raw = PrefsManager.instance.getString(_logKey);
    if (raw == null || raw.isEmpty) return [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return [];
      return [for (final item in decoded) ?AutoFetchEntry.fromJson(item)];
    } catch (e) {
      appLogger.warn('Could not read auto fetch log: $e');
      return [];
    }
  }

  Future<void> saveLog(List<AutoFetchEntry> entries) async {
    final prefs = PrefsManager.instance;
    if (entries.isEmpty) {
      await prefs.remove(_logKey);
      return;
    }
    await prefs.setString(
      _logKey,
      jsonEncode([for (final e in entries) e.toJson()]),
    );
  }
}
