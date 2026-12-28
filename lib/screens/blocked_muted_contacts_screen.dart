import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../connector/meshcore_connector.dart';
import '../helpers/block_mute_contact.dart';
import '../l10n/l10n.dart';
import '../services/app_settings_service.dart';
import '../widgets/adaptive_app_bar_title.dart';
import '../widgets/empty_state.dart';
import '../widgets/mesh_ui.dart';

/// Contacts the user blocked. Channel senders hidden by name are rules of the
/// message filter and listed there.
class BlockedContactsScreen extends StatelessWidget {
  const BlockedContactsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final names = _contactNames(context);
    final keys = context.select<AppSettingsService, Set<String>>(
      (s) => s.settings.blockedContacts,
    );
    return _ListPage(
      title: context.l10n.block_settingsTitle,
      emptyTitle: context.l10n.block_settingsEmpty,
      icon: Icons.block,
      rows: [
        for (final key in keys)
          (
            name: names[key] ?? key.substring(0, 10),
            detail: context.l10n.block_settingsKey(key.substring(0, 10)),
            action: context.l10n.block_unblock,
            onAction: () => unblockKey(context, key, names[key]),
          ),
      ],
    );
  }
}

/// Contacts and channel senders the user muted.
class MutedContactsScreen extends StatelessWidget {
  const MutedContactsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final names = _contactNames(context);
    final service = context.watch<AppSettingsService>();
    return _ListPage(
      title: context.l10n.mute_settingsTitle,
      emptyTitle: context.l10n.mute_settingsEmpty,
      icon: Icons.notifications_off_outlined,
      rows: [
        for (final key in service.settings.mutedContacts)
          (
            name: names[key] ?? key.substring(0, 10),
            detail: context.l10n.block_settingsKey(key.substring(0, 10)),
            action: context.l10n.mute_unmute,
            onAction: () => service.setContactMuted(key, false),
          ),
        for (final name in service.settings.mutedNames)
          (
            name: name,
            detail: context.l10n.mute_settingsByName,
            action: context.l10n.mute_unmute,
            onAction: () => service.setNameMuted(name, false),
          ),
      ],
    );
  }
}

Map<String, String> _contactNames(BuildContext context) => {
  for (final c in context.watch<MeshCoreConnector>().allContactsUnfiltered)
    c.publicKeyHex.toLowerCase(): c.name,
};

typedef _Row = ({
  String name,
  String detail,
  String action,
  VoidCallback onAction,
});

class _ListPage extends StatelessWidget {
  final String title;
  final String emptyTitle;
  final IconData icon;
  final List<_Row> rows;

  const _ListPage({
    required this.title,
    required this.emptyTitle,
    required this.icon,
    required this.rows,
  });

  @override
  Widget build(BuildContext context) {
    final sorted = [...rows]
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return Scaffold(
      appBar: AppBar(title: AdaptiveAppBarTitle(title), centerTitle: true),
      body: SafeArea(
        top: false,
        child: sorted.isEmpty
            ? EmptyState(icon: icon, title: emptyTitle)
            : ListView(
                padding: const EdgeInsets.only(top: 8, bottom: 24),
                children: [
                  for (final row in sorted)
                    MeshCard(
                      padding: EdgeInsets.zero,
                      child: ListTile(
                        leading: Icon(icon),
                        title: Text(row.name),
                        subtitle: Text(row.detail),
                        trailing: OutlinedButton(
                          onPressed: row.onAction,
                          child: Text(row.action),
                        ),
                      ),
                    ),
                ],
              ),
      ),
    );
  }
}
