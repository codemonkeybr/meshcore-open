import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../chats/conversation.dart';
import '../connector/meshcore_connector.dart';
import '../connector/meshcore_protocol.dart';
import '../helpers/split_view_groups.dart';
import '../l10n/l10n.dart';
import '../models/channel.dart';
import '../models/contact.dart';
import '../review_mode/review_mode_banner.dart';
import '../services/app_settings_service.dart';
import '../services/split_view_state.dart';
import '../theme/mesh_theme.dart';
import '../utils/radio_guard.dart';
import '../widgets/app_bar.dart';
import '../widgets/contact_actions.dart';
import '../widgets/empty_state.dart';
import '../widgets/notification_hint_card.dart';
import '../widgets/repeater_login_dialog.dart';
import '../widgets/room_login_dialog.dart';
import '../widgets/sync_progress_overlay.dart';
import '../widgets/unread_badge.dart';
import 'channel_chat_screen.dart';
import 'chat_screen.dart';
import 'map_screen.dart';
import 'repeater_hub_screen.dart';

/// Layout of the Chats screen on a wide window: an accordion of channels and
/// contacts on the left, the selected conversation or repeater on the right.
class SplitViewScreen extends StatefulWidget {
  /// Overflow menu shown beside the search field.
  final Widget menu;
  final void Function(Channel) onChannelMenu;

  const SplitViewScreen({
    super.key,
    required this.menu,
    required this.onChannelMenu,
  });

  @override
  State<SplitViewScreen> createState() => _SplitViewScreenState();
}

class _SplitViewScreenState extends State<SplitViewScreen> {
  final TextEditingController _search = TextEditingController();
  final GlobalKey<NavigatorState> _paneKey = GlobalKey<NavigatorState>();
  late final SplitViewState _split = context.read<SplitViewState>();
  Route<dynamic>? _route;
  String? _radioKey;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _route = ModalRoute.of(context);
    _split.homeRoute = _route;
  }

  @override
  void dispose() {
    if (identical(_split.homeRoute, _route)) _split.homeRoute = null;
    _search.dispose();
    super.dispose();
  }

  /// Closes the pane when what it shows is gone: another radio was connected,
  /// or the channel or contact was deleted.
  void _closeStalePane(MeshCoreConnector connector) {
    final radioKey = connector.storageKeyHex;
    final otherRadio = _radioKey != null && _radioKey != radioKey;
    _radioKey = radioKey;
    final selection = _split.selection;
    if (selection == null) return;
    final channels = connector.channelsDuringSync;
    final gone = selection.section == SplitSection.channels
        ? channels.isNotEmpty &&
              !channels.any(
                (c) => c.index == selection.channelIndex && !c.isEmpty,
              )
        : connector.getContactByPubKeyHex(selection.contactKeyHex ?? '') ==
                  null &&
              !connector.isLoadingContacts;
    if (!otherRadio && !gone) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _split.selection?.serial == selection.serial) {
        _split.clearSelection();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final connector = context.watch<MeshCoreConnector>();
    _closeStalePane(connector);
    final width = MediaQuery.sizeOf(context).width;
    final sidebarWidth = (width / 3).clamp(240.0, 360.0);
    final scheme = Theme.of(context).colorScheme;

    return PopScope(
      canPop: !connector.isConnected,
      child: Scaffold(
        body: SafeArea(
          child: Row(
            children: [
              SizedBox(
                width: sidebarWidth,
                child: _Sidebar(
                  search: _search,
                  menu: widget.menu,
                  onOpenChannel: _openChannel,
                  onOpenContact: _openContact,
                  onChannelMenu: widget.onChannelMenu,
                  onContactMenu: _showContactMenu,
                ),
              ),
              VerticalDivider(width: 1, color: scheme.outlineVariant),
              Expanded(child: _Pane(navigatorKey: _paneKey)),
            ],
          ),
        ),
      ),
    );
  }

  void _openChannel(Channel channel) {
    final connector = context.read<MeshCoreConnector>();
    HapticFeedback.selectionClick();
    final unread = connector.getUnreadCountForChannelIndex(channel.index);
    connector.markChannelRead(channel.index);
    _split.select(
      SplitSection.channels,
      channelIndex: channel.index,
      initialUnread: unread,
    );
  }

  void _openContact(Contact contact) {
    HapticFeedback.selectionClick();
    final isRepeater = contact.type == advTypeRepeater;
    if (!isRepeater &&
        (contact.type != advTypeRoom ||
            isRadioReadOnly(context.read<MeshCoreConnector>()))) {
      // Offline a room opens on its saved history, without a login.
      _openChat(contact);
      return;
    }
    if (!ensureRadioConnected(context)) return;
    showDialog<void>(
      context: context,
      builder: (_) => isRepeater
          ? RepeaterLoginDialog(
              repeater: contact,
              onLogin: (password, isAdmin) {
                if (!mounted) return;
                _split.select(
                  SplitSection.repeaters,
                  contactKeyHex: contact.publicKeyHex,
                  password: password,
                  isAdmin: isAdmin,
                );
              },
            )
          : RoomLoginDialog(
              room: contact,
              onLogin: (password, isAdmin) {
                if (mounted) _openChat(contact);
              },
            ),
    );
  }

  void _openChat(Contact contact) {
    final connector = context.read<MeshCoreConnector>();
    final unread = connector.getUnreadCountForContactKey(contact.publicKeyHex);
    connector.markContactRead(contact.publicKeyHex);
    _split.select(
      contact.type == advTypeRoom
          ? SplitSection.rooms
          : SplitSection.companions,
      contactKeyHex: contact.publicKeyHex,
      initialUnread: unread,
    );
  }

  /// The pane's context makes pages the actions open stay in the pane.
  void _showContactMenu(Contact contact) => unawaited(
    showContactActionsSheet(
      _paneKey.currentContext ?? context,
      contact,
      // A tap on the row does these.
      omit: {
        ContactActionId.open,
        if (contact.type == advTypeRepeater) ContactActionId.manage,
      },
    ),
  );
}

// ───────────────────────────── left pane ─────────────────────────────

class _Sidebar extends StatefulWidget {
  final TextEditingController search;
  final Widget menu;
  final void Function(Channel) onOpenChannel;
  final void Function(Contact) onOpenContact;
  final void Function(Channel) onChannelMenu;
  final void Function(Contact) onContactMenu;

  const _Sidebar({
    required this.search,
    required this.menu,
    required this.onOpenChannel,
    required this.onOpenContact,
    required this.onChannelMenu,
    required this.onContactMenu,
  });

  @override
  State<_Sidebar> createState() => _SidebarState();
}

class _SidebarState extends State<_Sidebar> {
  @override
  Widget build(BuildContext context) {
    final connector = context.watch<MeshCoreConnector>();
    final settings = context.watch<AppSettingsService>();
    final split = context.watch<SplitViewState>();
    final scheme = Theme.of(context).colorScheme;
    final query = widget.search.text;

    bool blocked(Contact c) => settings.isContactBlocked(c.publicKeyHex);
    bool channelMuted(Channel c) =>
        settings.getChannelNotificationMode(c.muteKey) ==
        ChannelNotificationMode.muted;
    bool muted(Contact c) => settings.isContactMuted(c.publicKeyHex);
    List<Contact> contactsOf(int type) => splitFilterContacts(
      connector.contactsDuringSync,
      type: type,
      query: query,
      isBlocked: blocked,
    );

    final channels = splitFilterChannels(connector.channelsDuringSync, query);
    final companions = contactsOf(advTypeChat);
    final repeaters = contactsOf(advTypeRepeater);
    final rooms = contactsOf(advTypeRoom);

    int contactUnread(Contact c) => connector.getUnreadCountForContact(c);
    final channelsUnread = splitUnreadTotal<Channel>(
      channels,
      unreadOf: connector.getUnreadCountForChannel,
      isMuted: (c) => channelMuted(c),
    );
    final companionsUnread = splitUnreadTotal<Contact>(
      companions,
      unreadOf: contactUnread,
      isMuted: muted,
    );
    final roomsUnread = splitUnreadTotal<Contact>(
      rooms,
      unreadOf: contactUnread,
      isMuted: muted,
    );

    bool open(SplitSection s, int matches) => splitSectionExpanded(
      userOpen: split.isOpen(s),
      query: query,
      matches: matches,
    );

    return Column(
      children: [
        const ReviewModeBanner(),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 8, 0),
          child: Row(
            children: [Expanded(child: AppBarTitle(context.l10n.split_title))],
          ),
        ),
        const SyncProgressAppBarBottom(),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 4, 8),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: widget.search,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    isDense: true,
                    hintText: context.l10n.split_searchHint,
                    prefixIcon: const Icon(Icons.search, size: 20),
                    suffixIcon: query.isEmpty
                        ? null
                        : IconButton(
                            icon: const Icon(Icons.close, size: 18),
                            tooltip: context.l10n.common_clearSearch,
                            onPressed: () => setState(widget.search.clear),
                          ),
                  ),
                ),
              ),
              IconButton(
                tooltip: context.l10n.nav_map,
                icon: const Icon(Icons.map_outlined),
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const MapScreen()),
                ),
              ),
              widget.menu,
            ],
          ),
        ),
        const NotificationHintCard(),
        Divider(height: 1, color: scheme.outlineVariant),
        Expanded(
          child: ListView(
            children: [
              if (query.trim().isEmpty || channels.isNotEmpty) ...[
                _SectionHeader(
                  label: context.l10n.split_sectionChannels,
                  expanded: open(SplitSection.channels, channels.length),
                  unread: channelsUnread,
                  total: channels.length,
                  onTap: () => split.toggle(SplitSection.channels),
                ),
                if (open(SplitSection.channels, channels.length))
                  for (final channel in channels)
                    _Row(
                      selected:
                          split.selection?.isChannel(channel.index) ?? false,
                      leading: const Text('#'),
                      label: channelDisplayName(
                        context.l10n,
                        channel,
                      ).replaceFirst('#', ''),
                      unread: connector.getUnreadCountForChannel(channel),
                      muted: channelMuted(channel),
                      onTap: () => widget.onOpenChannel(channel),
                      onLongPress: () => widget.onChannelMenu(channel),
                    ),
              ],
              if (query.trim().isEmpty || companions.isNotEmpty) ...[
                _SectionHeader(
                  label: context.l10n.split_sectionCompanions,
                  expanded: open(SplitSection.companions, companions.length),
                  unread: companionsUnread,
                  total: companions.length,
                  onTap: () => split.toggle(SplitSection.companions),
                ),
                if (open(SplitSection.companions, companions.length))
                  for (final c in companions) _contactRow(c, split, connector),
              ],
              if (query.trim().isEmpty || repeaters.isNotEmpty) ...[
                _SectionHeader(
                  label: context.l10n.split_sectionRepeaters,
                  expanded: open(SplitSection.repeaters, repeaters.length),
                  unread: 0,
                  total: repeaters.length,
                  onTap: () => split.toggle(SplitSection.repeaters),
                ),
                if (open(SplitSection.repeaters, repeaters.length))
                  for (final c in repeaters) _contactRow(c, split, connector),
              ],
              if (query.trim().isEmpty || rooms.isNotEmpty) ...[
                _SectionHeader(
                  label: context.l10n.split_sectionRooms,
                  expanded: open(SplitSection.rooms, rooms.length),
                  unread: roomsUnread,
                  total: rooms.length,
                  onTap: () => split.toggle(SplitSection.rooms),
                ),
                if (open(SplitSection.rooms, rooms.length))
                  for (final c in rooms) _contactRow(c, split, connector),
              ],
              if (query.trim().isNotEmpty &&
                  channels.isEmpty &&
                  companions.isEmpty &&
                  repeaters.isEmpty &&
                  rooms.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(24),
                  child: Center(child: Text(context.l10n.split_noMatches)),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _contactRow(
    Contact contact,
    SplitViewState split,
    MeshCoreConnector connector,
  ) {
    final settings = context.read<AppSettingsService>();
    final icon = switch (contact.type) {
      advTypeRepeater => Icons.cell_tower,
      advTypeRoom => Icons.meeting_room,
      _ => Icons.person,
    };
    return _Row(
      selected: split.selection?.isContact(contact.publicKeyHex) ?? false,
      leading: Icon(icon, size: 16),
      label: contact.name,
      unread: contact.type == advTypeRepeater
          ? 0
          : connector.getUnreadCountForContact(contact),
      muted: settings.isContactMuted(contact.publicKeyHex),
      onTap: () => widget.onOpenContact(contact),
      onLongPress: () => widget.onContactMenu(contact),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  final String label;
  final bool expanded;
  final int unread;
  final int total;
  final VoidCallback onTap;

  const _SectionHeader({
    required this.label,
    required this.expanded,
    required this.unread,
    required this.total,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surfaceContainerHighest.withValues(alpha: 0.5),
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
          child: Row(
            children: [
              Icon(
                expanded ? Icons.expand_more : Icons.chevron_right,
                size: 18,
                color: scheme.onSurfaceVariant,
              ),
              const SizedBox(width: 4),
              Expanded(
                child: Text(
                  label.toUpperCase(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.8,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
              if (unread > 0)
                UnreadBadge(count: unread)
              else
                Text(
                  '$total',
                  style: MeshTheme.mono(
                    fontSize: 11,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Row extends StatelessWidget {
  final bool selected;
  final Widget leading;
  final String label;
  final int unread;
  final bool muted;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  const _Row({
    required this.selected,
    required this.leading,
    required this.label,
    required this.unread,
    required this.muted,
    required this.onTap,
    this.onLongPress,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: selected ? scheme.primary.withValues(alpha: 0.14) : null,
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        onSecondaryTap: onLongPress,
        child: Container(
          padding: const EdgeInsets.fromLTRB(22, 9, 12, 9),
          decoration: BoxDecoration(
            border: Border(
              left: BorderSide(
                color: selected ? scheme.primary : Colors.transparent,
                width: 3,
              ),
            ),
          ),
          child: Row(
            children: [
              IconTheme(
                data: IconThemeData(color: scheme.onSurfaceVariant),
                child: DefaultTextStyle.merge(
                  style: TextStyle(color: scheme.onSurfaceVariant),
                  child: SizedBox(width: 18, child: Center(child: leading)),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontWeight: unread > 0 || selected
                        ? FontWeight.w700
                        : FontWeight.w400,
                  ),
                ),
              ),
              if (muted)
                Padding(
                  padding: const EdgeInsets.only(left: 4),
                  child: Icon(
                    Icons.notifications_off_outlined,
                    size: 14,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              if (unread > 0)
                Padding(
                  padding: const EdgeInsets.only(left: 6),
                  child: muted
                      ? Text(
                          '$unread',
                          style: MeshTheme.mono(
                            fontSize: 11,
                            color: scheme.onSurfaceVariant,
                          ),
                        )
                      : UnreadBadge(count: unread),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

// ──────────────────────────── right pane ────────────────────────────

/// Shows the selection in a navigator of its own, so anything a screen pushes
/// (path maps, details) stays inside the pane. Going back from the selection
/// closes it.
class _Pane extends StatefulWidget {
  final GlobalKey<NavigatorState> navigatorKey;

  const _Pane({required this.navigatorKey});

  @override
  State<_Pane> createState() => _PaneState();
}

class _PaneState extends State<_Pane> {
  late final SplitViewState _split = context.read<SplitViewState>();
  late final MeshCoreConnector _connector = context.read<MeshCoreConnector>();
  int? _shown;

  @override
  void initState() {
    super.initState();
    _split.addListener(_onSelection);
  }

  @override
  void dispose() {
    _split.removeListener(_onSelection);
    super.dispose();
  }

  void _onSelection() {
    final navigator = widget.navigatorKey.currentState;
    final selection = _split.selection;
    if (navigator == null || selection?.serial == _shown) return;
    if (selection == null) {
      _shown = null;
      navigator.popUntil((route) => route.isFirst);
      return;
    }
    navigator.pushAndRemoveUntil(_routeOf(selection), (r) => r.isFirst);
  }

  Route<void> _routeOf(SplitSelection selection) {
    _shown = selection.serial;
    // Built once: a contact sync must not swap the page while it reloads.
    final page = _content(selection);
    final route = PageRouteBuilder<void>(
      transitionDuration: Duration.zero,
      reverseTransitionDuration: Duration.zero,
      pageBuilder: (_, _, _) => page,
    );
    unawaited(
      route.popped.then((_) {
        // Still something there: the page replaced itself, as a channel chat
        // does after the channel was edited.
        final open = widget.navigatorKey.currentState?.canPop() ?? false;
        if (!mounted || open || _shown != selection.serial) return;
        _shown = null;
        _split.clearSelection();
      }),
    );
    return route;
  }

  @override
  Widget build(BuildContext context) {
    return NavigatorPopHandler(
      onPopWithResult: (_) => widget.navigatorKey.currentState?.maybePop(),
      child: Navigator(
        key: widget.navigatorKey,
        onGenerateInitialRoutes: (_, _) => [
          PageRouteBuilder<void>(pageBuilder: (_, _, _) => const _EmptyPane()),
          if (_split.selection case final selection?) _routeOf(selection),
        ],
      ),
    );
  }

  Widget _content(SplitSelection s) {
    if (s.section == SplitSection.channels) {
      final channel = _connector.channelsDuringSync
          .where((c) => c.index == s.channelIndex)
          .firstOrNull;
      if (channel == null) return const _EmptyPane();
      return ChannelChatScreen(
        channel: channel,
        initialUnreadCount: s.initialUnread,
        initialMessageId: s.messageId,
        initialDraft: s.draft,
      );
    }
    final contact = _connector.getContactByPubKeyHex(s.contactKeyHex ?? '');
    if (contact == null) return const _EmptyPane();
    if (s.password case final password?) {
      return RepeaterHubScreen(
        repeater: contact,
        password: password,
        isAdmin: s.isAdmin,
      );
    }
    return ChatScreen(
      contact: contact,
      initialUnreadCount: s.initialUnread,
      initialMessageId: s.messageId,
      initialDraft: s.draft,
    );
  }
}

class _EmptyPane extends StatelessWidget {
  const _EmptyPane();

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Theme.of(context).scaffoldBackgroundColor,
      child: EmptyState(
        icon: Icons.forum_outlined,
        title: context.l10n.split_emptyTitle,
        subtitle: context.l10n.split_emptyBody,
      ),
    );
  }
}
