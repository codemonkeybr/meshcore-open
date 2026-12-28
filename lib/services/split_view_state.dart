import 'package:flutter/widgets.dart';

import '../helpers/split_view_groups.dart';
import '../storage/prefs_manager.dart';

/// What the right pane of the split view shows.
@immutable
class SplitSelection {
  final SplitSection section;
  final int? channelIndex;
  final String? contactKeyHex;

  /// Only for repeaters, after the login dialog succeeded.
  final String? password;
  final bool isAdmin;

  final int initialUnread;

  /// Message to open the conversation at, from a search.
  final String? messageId;

  /// Text already typed in the full-screen copy of the conversation.
  final String draft;

  /// Changes on every selection, so choosing the same row again reopens it.
  final int serial;

  const SplitSelection({
    required this.section,
    this.channelIndex,
    this.contactKeyHex,
    this.password,
    this.isAdmin = false,
    this.initialUnread = 0,
    this.messageId,
    this.draft = '',
    this.serial = 0,
  });

  bool isChannel(int index) =>
      section == SplitSection.channels && channelIndex == index;

  bool isContact(String keyHex) => contactKeyHex == keyHex;
}

/// Selection and open sections of the split view. Lives above the screens, so
/// folding or unfolding the phone keeps both.
class SplitViewState extends ChangeNotifier {
  static const _prefsKey = 'split_view_open_sections';

  final Set<SplitSection> _open;
  SplitSelection? _selection;
  int _serial = 0;

  SplitViewState({Set<SplitSection>? open}) : _open = open ?? _loadOpen();

  static Set<SplitSection> _loadOpen() {
    try {
      final stored = PrefsManager.instance.getStringList(_prefsKey);
      if (stored == null) return {SplitSection.channels};
      return {
        for (final name in stored)
          for (final s in SplitSection.values)
            if (s.name == name) s,
      };
    } catch (_) {
      return {SplitSection.channels};
    }
  }

  /// Give this to the app's navigator, for [isOnSplitView].
  final SplitRouteObserver routes = SplitRouteObserver();

  /// Route of the split view while it is on screen or covered.
  Route<dynamic>? homeRoute;

  /// Whether [route] lies directly on the split view.
  bool isOnSplitView(Route<dynamic> route) {
    final home = homeRoute;
    return home != null && identical(routes.below(route), home);
  }

  SplitSelection? get selection => _selection;

  bool isOpen(SplitSection section) => _open.contains(section);

  void toggle(SplitSection section) {
    if (!_open.remove(section)) _open.add(section);
    notifyListeners();
    try {
      PrefsManager.instance.setStringList(
        _prefsKey,
        _open.map((s) => s.name).toList(),
      );
    } catch (_) {}
  }

  void select(
    SplitSection section, {
    int? channelIndex,
    String? contactKeyHex,
    String? password,
    bool isAdmin = false,
    int initialUnread = 0,
    String? messageId,
    String draft = '',
  }) {
    _selection = SplitSelection(
      section: section,
      channelIndex: channelIndex,
      contactKeyHex: contactKeyHex,
      password: password,
      isAdmin: isAdmin,
      initialUnread: initialUnread,
      messageId: messageId,
      draft: draft,
      serial: ++_serial,
    );
    notifyListeners();
  }

  void clearSelection() {
    if (_selection == null) return;
    _selection = null;
    notifyListeners();
  }
}

/// Knows which route lies under another, which the navigator does not tell.
class SplitRouteObserver extends NavigatorObserver {
  final List<Route<dynamic>> _stack = [];

  Route<dynamic>? below(Route<dynamic> route) {
    final index = _stack.indexOf(route);
    return index > 0 ? _stack[index - 1] : null;
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _stack.add(route);

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _stack.remove(route);

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _stack.remove(route);

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    final index = oldRoute == null ? -1 : _stack.indexOf(oldRoute);
    if (index < 0 || newRoute == null) return;
    _stack[index] = newRoute;
  }
}
