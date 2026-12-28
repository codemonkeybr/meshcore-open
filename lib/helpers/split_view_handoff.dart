import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../services/split_view_state.dart';
import 'split_view_groups.dart';

/// True when the app shows the two-pane layout: the window is wide enough and
/// a [SplitViewState] is available.
bool usesSplitView(BuildContext context) =>
    MediaQuery.sizeOf(context).width >= splitViewMinWidth &&
    context.read<SplitViewState?>() != null;

/// Moves a full-screen conversation into the right pane when it lies directly
/// on the split view: it was just opened there, or the phone was unfolded with
/// the chat open. Call from the conversation's build.
///
/// A chat opened over another page (the map, settings) stays where it is, and
/// so does one covered by a sheet or dialog until that closes. [draft] is read
/// at the last moment, so nothing typed is lost.
void handOffToSplitView(
  BuildContext context, {
  required SplitSection section,
  int? channelIndex,
  String? contactKeyHex,
  int initialUnread = 0,
  String? messageId,
  required String Function() draft,
}) {
  if (!usesSplitView(context)) return;
  if (!(ModalRoute.of(context)?.isCurrent ?? false)) return;
  // The split view may register itself later in this frame.
  WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!context.mounted || !usesSplitView(context)) return;
    final split = context.read<SplitViewState>();
    final route = ModalRoute.of(context);
    if (route == null || !route.isCurrent || !split.isOnSplitView(route)) {
      return;
    }
    split.select(
      section,
      channelIndex: channelIndex,
      contactKeyHex: contactKeyHex,
      initialUnread: initialUnread,
      messageId: messageId,
      draft: draft(),
    );
    Navigator.of(context).pop();
  });
}
