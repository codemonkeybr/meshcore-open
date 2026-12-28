import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meshcore_open/connector/meshcore_connector.dart';
import 'package:meshcore_open/models/contact.dart';
import 'package:meshcore_open/review_mode/review_frames.dart';
import 'package:meshcore_open/review_mode/review_radio.dart';
import 'package:meshcore_open/services/app_settings_service.dart';
import 'package:meshcore_open/services/message_retry_service.dart';
import 'package:meshcore_open/services/notification_service.dart';
import 'package:meshcore_open/services/path_history_service.dart';
import 'package:meshcore_open/services/storage_service.dart';
import 'package:meshcore_open/storage/prefs_manager.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _slot = 2;
const _notifications = MethodChannel(
  'dexterous.com/flutter/local_notifications',
);

class _NoopNotificationsPlatform extends FlutterLocalNotificationsPlatform {}

Future<void> _waitFor(bool Function() condition) async {
  final end = DateTime.now().add(const Duration(seconds: 25));
  while (!condition()) {
    if (DateTime.now().isAfter(end)) fail('Timed out waiting for condition');
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final shown = <String>[];
  final settings = AppSettingsService();
  late MeshCoreConnector connector;
  var clock = DateTime.now().millisecondsSinceEpoch ~/ 1000;

  Contact sam() => connector.contacts.firstWhere((c) => c.name == 'Sam');
  void direct(String text) => connector.handleFrameForTest(
    ReviewFrames.contactMessage(
      senderPublicKey: sam().publicKey,
      text: text,
      timestampSecs: clock++,
    ),
  );
  void channel(String text, {String sender = 'Sam'}) =>
      connector.handleFrameForTest(
        ReviewFrames.channelMessage(
          channelIndex: _slot,
          sender: sender,
          message: text,
          timestampSecs: clock++,
        ),
      );
  Iterable<String> directTexts() =>
      connector.getMessages(sam()).map((m) => m.text);
  Iterable<String> channelTexts() => connector
      .getChannelMessages(
        connector.channels.firstWhere((c) => c.index == _slot),
      )
      .map((m) => m.text);

  /// Everything heard before [marker], sent last, has been handled by then.
  Future<void> shownUpTo(String marker) =>
      _waitFor(() => shown.any((body) => body.contains(marker)));
  bool notified(String text) => shown.any((body) => body.contains(text));

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    PrefsManager.reset();
    await PrefsManager.initialize();
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    AndroidFlutterLocalNotificationsPlugin.registerWith();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_notifications, (call) async {
      if (call.method == 'show') {
        shown.add('${(call.arguments as Map)['body']}');
        return null;
      }
      return call.method == 'cancel' ? null : true;
    });
    NotificationService().resetForTest();
    await NotificationService().initialize();
    connector = MeshCoreConnector();
    final retryService = MessageRetryService();
    connector.initialize(
      retryService: retryService,
      pathHistoryService: PathHistoryService(StorageService()),
      appSettingsService: settings,
    );
    connector.reviewRadioFactoryForTest = () => ReviewRadio(
      scheduledMessageInterval: const Duration(hours: 1),
      ackDelay: const Duration(milliseconds: 50),
      replyDelay: const Duration(hours: 1),
    );
    await connector.connectReview();
    await _waitFor(
      () => connector.channelMapConfirmed && connector.contacts.isNotEmpty,
    );
    await Future<void>.delayed(const Duration(seconds: 1));
    addTearDown(() async {
      await connector.disconnect();
      connector.dispose();
      retryService.dispose();
      messenger.setMockMethodCallHandler(_notifications, null);
      FlutterLocalNotificationsPlatform.instance = _NoopNotificationsPlatform();
      debugDefaultTargetPlatformOverride = null;
      NotificationService().resetForTest();
    });
  });

  test('a blocked contact\'s direct messages are discarded', () async {
    await settings.setContactBlocked(sam().publicKeyHex.toUpperCase(), true);
    final unread = connector.getUnreadCountForContact(sam());
    direct('while blocked');
    await settings.setContactBlocked(sam().publicKeyHex, false);
    direct('after unblocking');
    await shownUpTo('after unblocking');
    expect(directTexts(), contains('after unblocking'));
    expect(directTexts(), isNot(contains('while blocked')));
    expect(notified('while blocked'), isFalse);
    expect(connector.getUnreadCountForContact(sam()), unread + 1);
  });

  test('a muted contact is stored but silent, in channels too', () async {
    await settings.setContactMuted(sam().publicKeyHex, true);
    direct('muted direct');
    channel('muted channel');
    channel('from Kim', sender: 'Kim');
    await shownUpTo('from Kim');
    await Future<void>.delayed(const Duration(seconds: 1));
    expect(directTexts(), contains('muted direct'));
    expect(channelTexts(), contains('muted channel'));
    expect(notified('muted direct'), isFalse);
    expect(notified('muted channel'), isFalse);
    await settings.setContactMuted(sam().publicKeyHex, false);
  });

  test('a name muted in channels still notifies for direct messages', () async {
    await settings.setNameMuted('Sam', true);
    channel('silent here');
    direct('heard here');
    await shownUpTo('heard here');
    await Future<void>.delayed(const Duration(seconds: 1));
    expect(channelTexts(), contains('silent here'));
    expect(notified('silent here'), isFalse);
    await settings.setNameMuted('Sam', false);
  });
}
