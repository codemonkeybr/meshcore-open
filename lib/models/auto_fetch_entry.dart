import '../services/repeater_history_fetcher.dart';

/// How one automatic history fetch ended.
///
/// Logging in is not a success on its own: a fetch passes only when at least
/// one reading (radio, neighbors or sensors) was saved after the login.
enum AutoFetchOutcome {
  /// At least one reading was saved.
  success,

  /// The repeater refused the login.
  loginRejected,

  /// The repeater never answered the login.
  loginNoAnswer,

  /// Logged in, but none of the radio, neighbors or sensors requests were
  /// answered.
  noResponse,

  /// The companion radio dropped before the fetch could run.
  notConnected;

  bool get isSuccess => this == success;

  static AutoFetchOutcome? fromName(Object? name) {
    for (final o in values) {
      if (o.name == name) return o;
    }
    return null;
  }

  /// The outcome of a finished fetch.
  static AutoFetchOutcome fromResult(HistoryFetchResult result) {
    switch (result.failure) {
      case null:
        return success;
      case HistoryFetchFailure.notConnected:
        return notConnected;
      case HistoryFetchFailure.loginRejected:
        return loginRejected;
      case HistoryFetchFailure.noAnswer:
        return result.steps[HistoryFetchStep.login] == HistoryStepState.failed
            ? loginNoAnswer
            : noResponse;
    }
  }
}

/// One line of the automatic fetch log.
class AutoFetchEntry {
  final DateTime time;

  /// The repeater's storage key (first 10 hex characters of its public key).
  final String nodeKey;

  /// The repeater's name when the fetch ran, so the log still reads well if
  /// the contact is later removed.
  final String name;

  final AutoFetchOutcome outcome;

  /// How each part ended, for a fetch that got as far as logging in.
  final Map<HistoryFetchStep, HistoryStepState> steps;

  const AutoFetchEntry({
    required this.time,
    required this.nodeKey,
    required this.name,
    required this.outcome,
    this.steps = const {},
  });

  /// A fetch that saved something but did not get every part.
  bool get isPartial =>
      outcome.isSuccess &&
      steps.entries.any(
        (e) => e.key != HistoryFetchStep.login && e.value.isFailed,
      );

  Map<String, dynamic> toJson() => {
    't': time.millisecondsSinceEpoch,
    'n': nodeKey,
    'name': name,
    'o': outcome.name,
    'st': {for (final e in steps.entries) e.key.name: e.value.name},
  };

  static AutoFetchEntry? fromJson(Object? json) {
    if (json is! Map) return null;
    final t = json['t'];
    final nodeKey = json['n'];
    final outcome = AutoFetchOutcome.fromName(json['o']);
    if (t is! int || nodeKey is! String || outcome == null) return null;
    final steps = <HistoryFetchStep, HistoryStepState>{};
    final raw = json['st'];
    if (raw is Map) {
      for (final e in raw.entries) {
        final step = HistoryFetchStep.values
            .where((s) => s.name == e.key)
            .firstOrNull;
        final state = HistoryStepState.values
            .where((s) => s.name == e.value)
            .firstOrNull;
        if (step != null && state != null) steps[step] = state;
      }
    }
    return AutoFetchEntry(
      time: DateTime.fromMillisecondsSinceEpoch(t),
      nodeKey: nodeKey,
      name: json['name'] is String ? json['name'] as String : nodeKey,
      outcome: outcome,
      steps: steps,
    );
  }
}

extension on HistoryStepState {
  bool get isFailed => this == HistoryStepState.failed;
}
