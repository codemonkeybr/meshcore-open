import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../l10n/app_localizations.dart';
import '../l10n/l10n.dart';
import '../models/auto_fetch_entry.dart';
import '../services/auto_fetch_history_service.dart';
import '../services/repeater_history_fetcher.dart';
import '../theme/mesh_theme.dart';
import '../widgets/empty_state.dart';

/// The log of automatic history fetches: which repeaters were fetched when
/// they advertised, and which attempts failed and why.
class AutoFetchHistoryScreen extends StatelessWidget {
  const AutoFetchHistoryScreen({super.key});

  Future<void> _confirmClear(BuildContext context) async {
    final l10n = context.l10n;
    final service = context.read<AutoFetchHistoryService>();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.autoFetch_clearConfirmTitle),
        content: Text(l10n.autoFetch_clearConfirmBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(l10n.common_cancel),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(l10n.autoFetch_clearLog),
          ),
        ],
      ),
    );
    if (confirmed == true) await service.clearLog();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final service = context.watch<AutoFetchHistoryService>();
    final entries = service.entries;
    final passed = entries.where((e) => e.outcome.isSuccess).length;

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.autoFetch_title),
        actions: [
          IconButton(
            icon: const Icon(Icons.delete_outline),
            tooltip: l10n.autoFetch_clearLog,
            onPressed: entries.isEmpty ? null : () => _confirmClear(context),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: entries.isEmpty
            ? EmptyState(
                icon: Icons.history,
                title: l10n.autoFetch_emptyTitle,
                subtitle: service.enabledCount == 0
                    ? l10n.autoFetch_enabledNone
                    : l10n.autoFetch_emptyBody,
              )
            : ListView(
                padding: const EdgeInsets.only(bottom: 16),
                children: [
                  _Summary(
                    enabledCount: service.enabledCount,
                    passed: passed,
                    failed: entries.length - passed,
                  ),
                  for (final entry in entries) _EntryTile(entry: entry),
                ],
              ),
      ),
    );
  }
}

class _Summary extends StatelessWidget {
  final int enabledCount;
  final int passed;
  final int failed;

  const _Summary({
    required this.enabledCount,
    required this.passed,
    required this.failed,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final textTheme = Theme.of(context).textTheme;
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            enabledCount == 0
                ? l10n.autoFetch_enabledNone
                : l10n.autoFetch_enabledCount(enabledCount),
            style: textTheme.bodyMedium?.copyWith(color: muted),
          ),
          const SizedBox(height: 4),
          Text(
            l10n.autoFetch_totals(passed, failed),
            style: textTheme.titleSmall,
          ),
        ],
      ),
    );
  }
}

class _EntryTile extends StatelessWidget {
  final AutoFetchEntry entry;

  const _EntryTile({required this.entry});

  static String _outcomeText(AppLocalizations l10n, AutoFetchEntry entry) {
    if (entry.isPartial) return l10n.autoFetch_outcomePartial;
    switch (entry.outcome) {
      case AutoFetchOutcome.success:
        return l10n.autoFetch_outcomeSuccess;
      case AutoFetchOutcome.loginRejected:
        return l10n.autoFetch_outcomeLoginRejected;
      case AutoFetchOutcome.loginNoAnswer:
        return l10n.autoFetch_outcomeLoginNoAnswer;
      case AutoFetchOutcome.noResponse:
        return l10n.autoFetch_outcomeNoResponse;
      case AutoFetchOutcome.notConnected:
        return l10n.autoFetch_outcomeNotConnected;
    }
  }

  static String _stepLabel(AppLocalizations l10n, HistoryFetchStep step) {
    switch (step) {
      case HistoryFetchStep.login:
        return l10n.history_stepLogin;
      case HistoryFetchStep.radio:
        return l10n.history_stepRadio;
      case HistoryFetchStep.neighbors:
        return l10n.history_stepNeighbors;
      case HistoryFetchStep.sensors:
        return l10n.history_stepSensors;
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final locale = Localizations.localeOf(context).toString();
    final when = DateFormat.MMMd(locale).add_Hm().format(entry.time.toLocal());

    final Color color;
    final IconData icon;
    if (!entry.outcome.isSuccess) {
      color = scheme.error;
      icon = Icons.cancel_outlined;
    } else if (entry.isPartial) {
      color = MeshPalette.warn;
      icon = Icons.warning_amber_outlined;
    } else {
      color = MeshPalette.signal;
      icon = Icons.check_circle_outline;
    }

    // The parts after the login, so a partial result shows which one missed.
    final parts = [
      for (final e in entry.steps.entries)
        if (e.key != HistoryFetchStep.login &&
            (e.value == HistoryStepState.done ||
                e.value == HistoryStepState.failed))
          '${_stepLabel(l10n, e.key)} ${e.value == HistoryStepState.done ? '✓' : '✗'}',
    ];

    return ListTile(
      leading: Icon(icon, color: color),
      title: Text(entry.name, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        [
          _outcomeText(l10n, entry),
          if (parts.isNotEmpty && entry.outcome.isSuccess) parts.join('  '),
        ].join('\n'),
      ),
      isThreeLine: parts.isNotEmpty && entry.outcome.isSuccess,
      trailing: Text(
        when,
        style: Theme.of(
          context,
        ).textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
      ),
    );
  }
}
