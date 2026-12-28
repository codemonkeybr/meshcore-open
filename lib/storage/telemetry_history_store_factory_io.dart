/// File-backed [TelemetryHistoryStore] for every platform that has `dart:io`.
///
/// ## Layout
///
/// ```
/// <application support>/telemetry_history/<nodeKey>.jsonl
/// ```
///
/// Application *support*, not documents: this is derived data that must not
/// show up in the iOS Files app or be swept into an iCloud backup.
///
/// Appends add one line. A full rewrite (pruning old readings) goes through a
/// temporary file and a rename, so a crash cannot leave a half-written
/// history. Every method is total: I/O errors are swallowed, because losing a
/// history point must never break the screen that recorded it.
///
/// ## Older layout
///
/// Histories used to be kept per companion radio, in
/// `telemetry_history/<deviceKey>/<nodeKey>.jsonl`. On first use those
/// folders are merged into the single shared history (readings sorted by time,
/// exact duplicates dropped) and then removed.
library;

import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import '../utils/app_logger.dart';
import 'telemetry_history_store.dart';

TelemetryHistoryStore createTelemetryHistoryStore() =>
    FileTelemetryHistoryStore();

class FileTelemetryHistoryStore implements TelemetryHistoryStore {
  /// Overrides the storage root, for tests.
  final Directory? rootOverride;

  FileTelemetryHistoryStore({this.rootOverride});

  Future<Directory>? _ready;

  /// The history folder, after any per-companion histories were merged in.
  Future<Directory> _root() => _ready ??= _prepare();

  Future<Directory> _prepare() async {
    final base = rootOverride ?? await getApplicationSupportDirectory();
    final dir = Directory(
      '${base.path}${Platform.pathSeparator}telemetry_history',
    );
    await dir.create(recursive: true);
    try {
      await _mergeLegacy(dir);
    } catch (e) {
      // Left in place; the merge is idempotent and runs again next launch.
      appLogger.warn('Could not merge telemetry histories: $e');
    }
    return dir;
  }

  Future<void> _mergeLegacy(Directory dir) async {
    final legacy = <Directory>[
      await for (final e in dir.list())
        if (e is Directory &&
            isValidHistoryKey(
              e.uri.pathSegments.where((p) => p.isNotEmpty).last,
            ))
          e,
    ];
    if (legacy.isEmpty) return;

    final sep = Platform.pathSeparator;
    final byNode = <String, List<String>>{};
    for (final folder in legacy) {
      await for (final e in folder.list()) {
        if (e is! File || !e.path.endsWith('.jsonl')) continue;
        final name = e.uri.pathSegments.last;
        final nodeKey = name.substring(0, name.length - '.jsonl'.length);
        if (!isValidHistoryKey(nodeKey)) continue;
        final text = await e.readAsString(encoding: utf8);
        byNode
            .putIfAbsent(nodeKey, () => [])
            .addAll(const LineSplitter().convert(text));
      }
    }

    for (final entry in byNode.entries) {
      final target = File('${dir.path}$sep${entry.key}.jsonl');
      final lines = <String>[
        if (await target.exists())
          ...const LineSplitter().convert(
            await target.readAsString(encoding: utf8),
          ),
        ...entry.value,
      ];
      final merged = _mergeLines(lines);
      final tmp = File('${target.path}.tmp');
      await tmp.writeAsString(
        merged.isEmpty ? '' : '${merged.join('\n')}\n',
        flush: true,
      );
      await tmp.rename(target.path);
    }

    // Only reached when every node merged, so nothing is lost on a failure.
    for (final folder in legacy) {
      await folder.delete(recursive: true);
    }
  }

  /// Sorts readings by their time (`t`, in seconds) and drops exact repeats.
  /// Lines without a readable time keep their place at the start.
  static List<String> _mergeLines(List<String> lines) {
    final seen = <String>{};
    final timed = <({int time, int order, String line})>[];
    for (final line in lines) {
      if (line.trim().isEmpty || !seen.add(line)) continue;
      var time = 0;
      try {
        final t = (jsonDecode(line) as Map<String, dynamic>)['t'];
        if (t is num) time = t.toInt();
      } catch (_) {}
      timed.add((time: time, order: timed.length, line: line));
    }
    timed.sort((a, b) {
      final c = a.time.compareTo(b.time);
      return c != 0 ? c : a.order.compareTo(b.order);
    });
    return [for (final t in timed) t.line];
  }

  Future<File?> _file(String nodeKey) async {
    if (!isValidHistoryKey(nodeKey)) return null;
    final dir = await _root();
    return File('${dir.path}${Platform.pathSeparator}$nodeKey.jsonl');
  }

  @override
  Future<List<String>> readLines(String nodeKey) async {
    try {
      final file = await _file(nodeKey);
      if (file == null || !await file.exists()) return const [];
      final text = await file.readAsString(encoding: utf8);
      return const LineSplitter().convert(text);
    } catch (e) {
      appLogger.warn('Could not read telemetry history: $e');
      return const [];
    }
  }

  @override
  Future<void> appendLine(String nodeKey, String line) async {
    try {
      final file = await _file(nodeKey);
      if (file == null) return;
      await file.writeAsString('$line\n', mode: FileMode.append, flush: true);
    } catch (e) {
      appLogger.warn('Could not append telemetry history: $e');
    }
  }

  @override
  Future<void> replaceLines(String nodeKey, List<String> lines) async {
    try {
      final file = await _file(nodeKey);
      if (file == null) return;
      final tmp = File('${file.path}.tmp');
      await tmp.writeAsString(
        lines.isEmpty ? '' : '${lines.join('\n')}\n',
        flush: true,
      );
      await tmp.rename(file.path);
    } catch (e) {
      appLogger.warn('Could not rewrite telemetry history: $e');
    }
  }

  @override
  Future<void> delete(String nodeKey) async {
    try {
      final file = await _file(nodeKey);
      if (file != null && await file.exists()) await file.delete();
    } catch (e) {
      appLogger.warn('Could not delete telemetry history: $e');
    }
  }
}
