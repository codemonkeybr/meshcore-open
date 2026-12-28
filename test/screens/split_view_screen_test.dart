import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:meshcore_open/connector/meshcore_connector.dart';
import 'package:meshcore_open/connector/meshcore_protocol.dart';
import 'package:meshcore_open/l10n/app_localizations.dart';
import 'package:meshcore_open/helpers/split_view_groups.dart';
import 'package:meshcore_open/models/channel.dart';
import 'package:meshcore_open/models/contact.dart';
import 'package:meshcore_open/chats/chats_screen.dart';
import 'package:meshcore_open/screens/channel_chat_screen.dart';
import 'package:meshcore_open/screens/chat_screen.dart';
import 'package:meshcore_open/screens/contacts_screen.dart';
import 'package:meshcore_open/screens/split_view_screen.dart';
import 'package:meshcore_open/screens/telemetry_history_screen.dart';
import 'package:meshcore_open/services/app_debug_log_service.dart';
import 'package:meshcore_open/services/auto_fetch_history_service.dart';
import 'package:meshcore_open/services/ble_debug_log_service.dart';
import 'package:meshcore_open/services/chat_text_scale_service.dart';
import 'package:meshcore_open/services/image_codec_service.dart';
import 'package:meshcore_open/services/map_tile_cache_service.dart';
import 'package:meshcore_open/services/message_filter/message_filter_service.dart';
import 'package:meshcore_open/services/message_retry_service.dart';
import 'package:meshcore_open/services/network_map/network_map_upload_service.dart';
import 'package:meshcore_open/services/path_history_service.dart';
import 'package:meshcore_open/services/received_image_store.dart';
import 'package:meshcore_open/services/repeater_history_fetcher.dart';
import 'package:meshcore_open/services/storage_service.dart';
import 'package:meshcore_open/services/telemetry_history_service.dart';
import 'package:meshcore_open/services/timeout_prediction_service.dart';
import 'package:meshcore_open/services/translation_service.dart';
import 'package:meshcore_open/storage/auto_fetch_store.dart';
import 'package:meshcore_open/storage/telemetry_history_store.dart';
import 'package:meshcore_open/services/app_settings_service.dart';
import 'package:meshcore_open/services/split_view_state.dart';
import 'package:meshcore_open/services/ui_view_state_service.dart';
import 'package:meshcore_open/storage/prefs_manager.dart';
import 'package:shared_preferences/shared_preferences.dart';

Contact _c(String name, int type, int seed) => Contact(
  publicKey: Uint8List.fromList(List<int>.generate(32, (i) => seed + i)),
  name: name,
  type: type,
  pathLength: 0,
  path: Uint8List(0),
  lastSeen: DateTime.now(),
);

class _FakeConnector extends MeshCoreConnector {
  final List<Contact> people;
  final List<Channel> chans;
  final Map<String, int> unread;
  final Map<int, int> channelUnread;
  _FakeConnector(this.people, this.chans, this.unread, this.channelUnread);

  @override
  bool get isConnected => true;

  @override
  bool get hasLoadedChannels => true;

  @override
  bool get hasLoadedContacts => true;

  String radio = 'a0a1a2a3a4a5a6a7';

  @override
  String get storageKeyHex => radio;

  @override
  Future<void> getChannels({int? maxChannels, bool force = false}) async {}

  @override
  Contact? getContactByPubKeyHex(String pubKeyHex) =>
      people.where((c) => c.publicKeyHex == pubKeyHex).firstOrNull;

  @override
  List<Contact> get contacts => people;

  @override
  List<Channel> get channels => chans;

  @override
  int getUnreadCountForContactKey(String key) => unread[key] ?? 0;

  @override
  int getUnreadCountForContact(Contact contact) =>
      unread[contact.publicKeyHex] ?? 0;

  @override
  int getUnreadCountForChannel(Channel channel) =>
      channelUnread[channel.index] ?? 0;

  @override
  int getUnreadCountForChannelIndex(int index) => channelUnread[index] ?? 0;

  @override
  void markChannelRead(int channelIndex) {}

  @override
  void markContactRead(String contactKeyHex) {}
}

Channel _ch(int i, String name) => Channel(
  index: i,
  name: name,
  psk: Uint8List.fromList(List.filled(16, i + 1)),
);

void main() {
  final marta = _c('Marta', advTypeChat, 10);
  final rui = _c('Rui', advTypeChat, 20);
  final repeater = _c('Evergreen Repeater', advTypeRepeater, 30);
  final room = _c('Lounge', advTypeRoom, 40);

  late SplitViewState split;
  late _FakeConnector connector;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    PrefsManager.reset();
    await PrefsManager.initialize();
    split = SplitViewState(open: {SplitSection.channels});
    connector = _FakeConnector(
      [marta, rui, repeater, room],
      [_ch(0, 'Public'), _ch(1, 'hiking')],
      {marta.publicKeyHex: 2, rui.publicKeyHex: 3, room.publicKeyHex: 4},
      {0: 3, 1: 12},
    );
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  void resize(WidgetTester tester, double width) {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = Size(width, 900);
  }

  Future<void> show(
    WidgetTester tester, {
    double width = 900,
    Widget home = const ChatsScreen(),
  }) async {
    resize(tester, width);
    addTearDown(tester.view.reset);
    final storage = StorageService();
    final settings = AppSettingsService();
    await tester.runAsync(() async {
      await settings.loadSettings();
      await settings.setNetworkMapPromptShown(true);
    });
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<MeshCoreConnector>.value(value: connector),
          ChangeNotifierProvider<SplitViewState>.value(value: split),
          ChangeNotifierProvider.value(value: MessageRetryService()),
          ChangeNotifierProvider.value(value: PathHistoryService(storage)),
          ChangeNotifierProvider.value(value: settings),
          ChangeNotifierProvider.value(value: BleDebugLogService()),
          ChangeNotifierProvider.value(value: AppDebugLogService()),
          ChangeNotifierProvider.value(value: ChatTextScaleService()),
          ChangeNotifierProvider.value(value: TranslationService(settings)),
          ChangeNotifierProvider.value(value: UiViewStateService()),
          Provider.value(value: storage),
          ChangeNotifierProvider.value(
            value: MapTileCacheService(appSettingsService: settings),
          ),
          ChangeNotifierProvider.value(
            value: TimeoutPredictionService(storage),
          ),
          ChangeNotifierProvider.value(value: ImageCodecService(settings)),
          ChangeNotifierProvider.value(value: ReceivedImageStore()),
          ChangeNotifierProvider.value(value: MessageFilterService()),
          ChangeNotifierProvider.value(
            value: TelemetryHistoryService(InMemoryTelemetryHistoryStore()),
          ),
          ChangeNotifierProvider.value(
            value: AutoFetchHistoryService(
              store: AutoFetchStore(),
              fetch: (_) async => const HistoryFetchResult(),
              findContact: (_) => null,
            ),
          ),
          ChangeNotifierProvider.value(
            value: NetworkMapUploadService(
              connector: connector,
              settings: settings,
            ),
          ),
        ],
        child: MaterialApp(
          navigatorObservers: [split.routes],
          locale: const Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: home,
        ),
      ),
    );
    await settle(tester);
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 1));
  }

  /// Whether [page] is shown inside the split view rather than over it.
  Finder inPane(Type page) => find.descendant(
    of: find.byType(SplitViewScreen),
    matching: find.byType(page),
  );

  testWidgets('open section lists channels, collapsed ones show totals', (
    tester,
  ) async {
    await show(tester);
    expect(find.text('Public'), findsOneWidget);
    expect(find.text('hiking'), findsOneWidget);
    // Companions collapsed: rows hidden, total unread (2 + 3) on the header.
    expect(find.text('Marta'), findsNothing);
    expect(find.text('5'), findsOneWidget);
    // Rooms collapsed with its own unread, repeaters with a plain count.
    expect(find.text('4'), findsOneWidget);
    expect(find.text('1'), findsOneWidget);
  });

  testWidgets('tapping a header expands it and remembers it', (tester) async {
    await show(tester);
    await tester.tap(find.text('COMPANIONS'));
    await tester.pump();
    expect(find.text('Marta'), findsOneWidget);
    expect(find.text('Rui'), findsOneWidget);
    expect(split.isOpen(SplitSection.companions), isTrue);
  });

  testWidgets('search opens sections with matches only', (tester) async {
    await show(tester);
    await tester.enterText(find.byType(TextField), 'rui');
    await tester.pump();
    expect(find.text('Rui'), findsOneWidget);
    expect(find.text('Public'), findsNothing);
    expect(find.text('Marta'), findsNothing);
    // Sections without a match disappear instead of sitting there empty.
    expect(find.text('CHANNELS'), findsNothing);
    expect(find.text('COMPANIONS'), findsOneWidget);
  });

  testWidgets('shows the empty pane until something is picked', (tester) async {
    await show(tester);
    expect(find.text('Pick something on the left'), findsOneWidget);
  });

  testWidgets('a narrow window keeps the normal Chats screen', (tester) async {
    await show(tester, width: 400);
    expect(find.byType(SplitViewScreen), findsNothing);
    await close(tester);
  });

  testWidgets('a row opens in the pane, and back closes it', (tester) async {
    await show(tester);
    await tester.tap(find.text('hiking'));
    await settle(tester);
    expect(inPane(ChannelChatScreen), findsOneWidget);
    expect(split.selection?.isChannel(1), isTrue);

    // Picking another one replaces it rather than piling up.
    await tester.tap(find.text('COMPANIONS'));
    await settle(tester);
    await tester.tap(find.text('Marta'));
    await settle(tester);
    expect(inPane(ChatScreen), findsOneWidget);
    expect(find.byType(ChannelChatScreen, skipOffstage: false), findsNothing);
    expect(connector.activeContactKey, marta.publicKeyHex);

    await tester.binding.handlePopRoute();
    await settle(tester);
    expect(find.byType(ChatScreen), findsNothing);
    expect(split.selection, isNull);
    expect(connector.activeContactKey, isNull);
    expect(find.text('Pick something on the left'), findsOneWidget);
    await close(tester);
  });

  testWidgets('unfolding moves an open chat and its typed text to the pane', (
    tester,
  ) async {
    await show(tester, width: 400);
    unawaited(
      tester
          .state<NavigatorState>(find.byType(Navigator).first)
          .push(
            MaterialPageRoute<void>(builder: (_) => ChatScreen(contact: marta)),
          ),
    );
    await settle(tester);
    expect(find.byType(ChatScreen), findsOneWidget);
    await tester.enterText(find.byType(TextField).last, 'half a sentence');
    await tester.pump();

    resize(tester, 900);
    await settle(tester);
    expect(inPane(ChatScreen), findsOneWidget);
    expect(find.byType(ChatScreen, skipOffstage: false), findsOneWidget);
    expect(find.text('half a sentence'), findsOneWidget);
    expect(connector.activeContactKey, marta.publicKeyHex);

    // Folding goes back to the list, and unfolding shows the chat again.
    resize(tester, 400);
    await settle(tester);
    expect(find.byType(SplitViewScreen), findsNothing);
    resize(tester, 900);
    await settle(tester);
    expect(inPane(ChatScreen), findsOneWidget);
    await close(tester);
  });

  testWidgets('a chat opened over another page stays over it', (tester) async {
    await show(tester);
    final navigator = tester.state<NavigatorState>(
      find.byType(Navigator).first,
    );
    unawaited(
      navigator.push(
        MaterialPageRoute<void>(builder: (_) => const Text('map')),
      ),
    );
    await settle(tester);
    unawaited(
      navigator.push(
        MaterialPageRoute<void>(builder: (_) => ChatScreen(contact: marta)),
      ),
    );
    await settle(tester);
    expect(find.byType(ChatScreen), findsOneWidget);
    expect(split.selection, isNull);
    await close(tester);
  });

  testWidgets('saved telemetry history opens in the pane without a login', (
    tester,
  ) async {
    await show(tester);
    await tester.tap(find.text('REPEATERS'));
    await settle(tester);
    await tester.longPress(find.text('Evergreen Repeater'));
    await settle(tester);
    final history = find.text('Telemetry history');
    await tester.ensureVisible(history);
    await tester.tap(history);
    await settle(tester);
    expect(inPane(TelemetryHistoryScreen), findsOneWidget);
    await close(tester);
  });

  testWidgets('another radio closes what the pane showed', (tester) async {
    await show(tester);
    await tester.tap(find.text('hiking'));
    await settle(tester);
    connector.radio = 'b0b1b2b3b4b5b6b7';
    connector.notifyListeners();
    await settle(tester);
    expect(find.byType(ChannelChatScreen), findsNothing);
    expect(split.selection, isNull);
    await close(tester);
  });

  testWidgets('the Contacts tab shows the split view, the Contacts page the '
      'full list', (tester) async {
    await show(tester, home: const ContactsScreen(hideBackButton: true));
    expect(find.byType(SplitViewScreen), findsOneWidget);
    await tester.tap(find.byIcon(Icons.more_vert).first);
    await settle(tester);
    await tester.tap(find.text('Contacts'));
    await settle(tester);
    expect(find.byType(SplitViewScreen), findsNothing);
    expect(find.byType(ContactsScreen), findsOneWidget);
    await close(tester);
  });

  testWidgets('fits the narrowest window with large text', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.6;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await show(tester, width: splitViewMinWidth);
    await tester.tap(find.text('hiking'));
    await settle(tester);
    expect(inPane(ChannelChatScreen), findsOneWidget);
    expect(tester.takeException(), isNull);
    await close(tester);
  });

  test('selection and open sections live in the shared state', () {
    split.select(SplitSection.channels, channelIndex: 1);
    expect(split.selection?.isChannel(1), isTrue);
    final first = split.selection!.serial;
    split.select(SplitSection.channels, channelIndex: 1);
    expect(split.selection!.serial, greaterThan(first));
    split.toggle(SplitSection.rooms);
    expect(split.isOpen(SplitSection.rooms), isTrue);
    split.clearSelection();
    expect(split.selection, isNull);
  });
}
