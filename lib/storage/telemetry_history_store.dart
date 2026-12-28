/// Persistence for saved telemetry readings, one append-only list of JSON
/// lines per node.
///
/// The key is the first 10 hex characters of the node's public key
/// ([nodeKey]). The history is shared by every companion radio: a reading of a
/// repeater is the same whichever radio asked for it.
abstract class TelemetryHistoryStore {
  /// Every stored line, oldest first. A missing history reads as empty.
  Future<List<String>> readLines(String nodeKey);

  /// Adds one line to the end of the history.
  Future<void> appendLine(String nodeKey, String line);

  /// Replaces the whole history, for pruning old readings.
  Future<void> replaceLines(String nodeKey, List<String> lines);

  /// Deletes the history. Deleting a missing history is not an error.
  Future<void> delete(String nodeKey);
}

/// Keys become file names, so only short hex strings are accepted.
bool isValidHistoryKey(String key) =>
    RegExp(r'^[0-9a-fA-F]{1,32}$').hasMatch(key);

/// History kept for the life of the process: web, and tests.
class InMemoryTelemetryHistoryStore implements TelemetryHistoryStore {
  final Map<String, List<String>> _data = {};

  @override
  Future<List<String>> readLines(String nodeKey) async =>
      List<String>.of(_data[nodeKey] ?? const []);

  @override
  Future<void> appendLine(String nodeKey, String line) async {
    _data.putIfAbsent(nodeKey, () => []).add(line);
  }

  @override
  Future<void> replaceLines(String nodeKey, List<String> lines) async {
    _data[nodeKey] = List<String>.of(lines);
  }

  @override
  Future<void> delete(String nodeKey) async {
    _data.remove(nodeKey);
  }
}
