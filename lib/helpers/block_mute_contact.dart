import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../connector/meshcore_connector.dart';
import '../l10n/l10n.dart';
import '../models/contact.dart';
import '../services/app_settings_service.dart';
import '../services/message_filter/message_filter_service.dart';
import 'snack_bar_builder.dart';

/// Asks first, then blocks [contact]: their direct messages are discarded by
/// public key, and a message filter rule on their name hides their channel
/// messages, which carry no key.
Future<void> confirmBlockContact(BuildContext context, Contact contact) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      scrollable: true,
      title: Text(dialogContext.l10n.block_confirmTitle(contact.name)),
      content: Text(dialogContext.l10n.block_confirmBody(contact.name)),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogContext, false),
          child: Text(dialogContext.l10n.common_cancel),
        ),
        TextButton(
          onPressed: () => Navigator.pop(dialogContext, true),
          child: Text(
            dialogContext.l10n.block_block,
            style: TextStyle(color: Theme.of(dialogContext).colorScheme.error),
          ),
        ),
      ],
    ),
  );
  if (confirmed != true || !context.mounted) return;
  final filter = context.read<MessageFilterService>();
  await context.read<AppSettingsService>().setContactBlocked(
    contact.publicKeyHex,
    true,
  );
  await filter.blockSender(contact.name);
  if (!context.mounted) return;
  showDismissibleSnackBar(
    context,
    content: Text(context.l10n.block_snackBlocked(contact.name)),
  );
}

Future<void> unblockContact(BuildContext context, Contact contact) =>
    unblockKey(context, contact.publicKeyHex, contact.name);

/// Unblocks a contact that may no longer be saved, [name] being null then.
Future<void> unblockKey(
  BuildContext context,
  String publicKeyHex,
  String? name,
) async {
  final filter = context.read<MessageFilterService>();
  await context.read<AppSettingsService>().setContactBlocked(
    publicKeyHex,
    false,
  );
  if (name != null) await filter.unblockSender(name);
  if (!context.mounted) return;
  showDismissibleSnackBar(
    context,
    content: Text(
      context.l10n.block_snackUnblocked(name ?? publicKeyHex.substring(0, 10)),
    ),
  );
}

Future<void> setContactMuted(
  BuildContext context,
  Contact contact,
  bool muted,
) async {
  await context.read<AppSettingsService>().setContactMuted(
    contact.publicKeyHex,
    muted,
  );
  if (context.mounted) _showMuted(context, contact.name, muted);
}

/// Mutes a channel sender by name. Unmuting also unmutes the contacts with
/// that name, which would keep the sender muted otherwise.
Future<void> setSenderMuted(
  BuildContext context,
  String senderName,
  bool muted,
) async {
  final settings = context.read<AppSettingsService>();
  final contacts = context.read<MeshCoreConnector>().contactsNamed(senderName);
  await settings.setNameMuted(senderName, muted);
  if (!muted) {
    for (final contact in contacts) {
      await settings.setContactMuted(contact.publicKeyHex, false);
    }
  }
  if (context.mounted) _showMuted(context, senderName, muted);
}

void _showMuted(BuildContext context, String name, bool muted) =>
    showDismissibleSnackBar(
      context,
      content: Text(
        muted
            ? context.l10n.mute_snackMuted(name)
            : context.l10n.mute_snackUnmuted(name),
      ),
    );
