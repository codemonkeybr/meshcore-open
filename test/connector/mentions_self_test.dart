import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meshcore_open/connector/meshcore_connector.dart';
import 'package:meshcore_open/models/channel_message.dart';
import 'package:meshcore_open/review_mode/review_frames.dart';
import 'package:meshcore_open/review_mode/review_radio.dart';
import 'package:meshcore_open/services/app_settings_service.dart';
import 'package:meshcore_open/services/message_retry_service.dart';
import 'package:meshcore_open/services/path_history_service.dart';
import 'package:meshcore_open/services/storage_service.dart';
import 'package:meshcore_open/storage/prefs_manager.dart';
import 'package:meshcore_open/theme/mesh_theme.dart';
import 'package:meshcore_open/widgets/message_bubble_frame.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _slot = 2;

Future<void> _waitFor(bool Function() condition) async {
  final end = DateTime.now().add(const Duration(seconds: 25));
  while (!condition()) {
    if (DateTime.now().isAfter(end)) fail('Timed out waiting for condition');
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('received mentions of the user are recognised', () async {
    SharedPreferences.setMockInitialValues({});
    PrefsManager.reset();
    await PrefsManager.initialize();
    final connector = MeshCoreConnector();
    final retryService = MessageRetryService();
    connector.initialize(
      retryService: retryService,
      pathHistoryService: PathHistoryService(StorageService()),
      appSettingsService: AppSettingsService(),
    );
    connector.reviewRadioFactoryForTest = () => ReviewRadio(
      scheduledMessageInterval: const Duration(hours: 1),
      ackDelay: const Duration(milliseconds: 50),
      replyDelay: const Duration(hours: 1),
    );
    addTearDown(() async {
      await connector.disconnect();
      connector.dispose();
      retryService.dispose();
    });
    await connector.connectReview();
    await _waitFor(
      () => connector.channelMapConfirmed && connector.selfName != null,
    );
    final me = connector.selfName!;
    List<ChannelMessage> messages() => connector.getChannelMessages(
      connector.channels.firstWhere((c) => c.index == _slot),
    );
    var clock = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    Future<ChannelMessage> receive(String text, String ending) async {
      connector.handleFrameForTest(
        ReviewFrames.channelMessage(
          channelIndex: _slot,
          sender: 'Kim',
          message: text,
          timestampSecs: clock++,
        ),
      );
      await _waitFor(() => messages().any((m) => m.text.endsWith(ending)));
      return messages().firstWhere((m) => m.text.endsWith(ending));
    }

    final middle = await receive('thanks @[$me] for one', 'for one');
    expect(connector.mentionsSelf(middle), isTrue);
    final leading = await receive('@[$me] number two', 'number two');
    expect(connector.mentionsSelf(leading), isTrue);

    await connector.sendChannelMessage(
      connector.channels.firstWhere((c) => c.index == _slot),
      'my own @[$me]',
    );
    final own = messages().lastWhere((m) => m.isOutgoing);
    expect(own.text, 'my own @[$me]');
    expect(connector.mentionsSelf(own), isFalse);
    final reply = await receive('@[$me] a reply', 'a reply');
    expect(connector.mentionsSelf(reply), isTrue);

    final other = await receive('@[Someone Else] number three', 'number three');
    expect(connector.mentionsSelf(other), isFalse);
    final plain = await receive('nobody in four', 'in four');
    expect(connector.mentionsSelf(plain), isFalse);
  });

  testWidgets('only the border of a mention changes', (tester) async {
    Future<BoxDecoration> decoration({required bool isMention}) async {
      await tester.pumpWidget(
        MaterialApp(
          home: MessageBubbleFrame(
            isOutgoing: false,
            maxWidth: 400,
            isMention: isMention,
            child: const Text('hi'),
          ),
        ),
      );
      return tester
          .widgetList<Container>(
            find.descendant(
              of: find.byType(MessageBubbleFrame),
              matching: find.byType(Container),
            ),
          )
          .map((c) => c.decoration)
          .whereType<BoxDecoration>()
          .first;
    }

    final normal = await decoration(isMention: false);
    final mention = await decoration(isMention: true);
    expect(mention.border, Border.all(color: MeshPalette.warn, width: 2));
    expect(mention.border, isNot(normal.border));
    expect(mention.color, normal.color);
  });
}
