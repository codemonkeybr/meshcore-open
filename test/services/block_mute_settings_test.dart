import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:meshcore_open/models/app_settings.dart';
import 'package:meshcore_open/services/app_settings_service.dart';
import 'package:meshcore_open/services/message_filter/message_filter_service.dart';
import 'package:meshcore_open/storage/prefs_manager.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({
      'app_settings': jsonEncode({
        'blocked_contacts': ['AABB'],
        'blocked_names': ['Bruno'],
        'muted_names': ['Ana'],
      }),
    });
    PrefsManager.reset();
    await PrefsManager.initialize();
  });

  test('settings round-trip', () {
    final restored = AppSettings.fromJson(
      AppSettings(
        blockedContacts: {'aa'},
        mutedContacts: {'bb'},
        mutedNames: {'Bruno', 'bruno'},
      ).toJson(),
    );
    expect(restored.blockedContacts, {'aa'});
    expect(restored.mutedContacts, {'bb'});
    expect(restored.mutedNames, {'Bruno', 'bruno'});
  });

  test('names blocked by older builds are handed over once', () async {
    final settings = AppSettingsService();
    await settings.loadSettings();
    expect(await settings.takeLegacyBlockedNames(), ['Bruno']);
    expect(await settings.takeLegacyBlockedNames(), isEmpty);
    expect(settings.isContactBlocked('aabb'), isTrue);
    expect(settings.isNameMuted('Ana'), isTrue);
  });

  test('blockSender keeps one rule and unblockSender removes it', () async {
    final filter = MessageFilterService();
    addTearDown(filter.dispose);
    await filter.blockSender('Bruno');
    await filter.updateRule(filter.rules.single.copyWith(enabled: false));
    await filter.blockSender('Bruno');
    expect(filter.rules.single.enabled, isTrue);
    expect(
      filter.senderRuleVerdict(channelId: 'c', sender: 'Bruno'),
      isNotNull,
    );
    await filter.unblockSender('Bruno');
    expect(filter.rules, isEmpty);
  });
}
