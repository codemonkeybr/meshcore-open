import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:meshcore_open/storage/telemetry_history_store.dart';
import 'package:meshcore_open/storage/telemetry_history_store_factory_io.dart';

void main() {
  group('FileTelemetryHistoryStore', () {
    late Directory dir;
    late FileTelemetryHistoryStore store;

    setUp(() {
      dir = Directory.systemTemp.createTempSync('telemetry_history_test');
      store = FileTelemetryHistoryStore(rootOverride: dir);
    });

    tearDown(() {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });

    test('a missing history reads as empty', () async {
      expect(await store.readLines('1122334455'), isEmpty);
    });

    test('appends lines in order and reads them back', () async {
      await store.appendLine('1122334455', '{"a":1}');
      await store.appendLine('1122334455', '{"a":2}');
      expect(await store.readLines('1122334455'), ['{"a":1}', '{"a":2}']);
    });

    test('keeps each node separate', () async {
      await store.appendLine('1122334455', 'one');
      await store.appendLine('9999999999', 'two');
      expect(await store.readLines('1122334455'), ['one']);
      expect(await store.readLines('9999999999'), ['two']);
    });

    test(
      'replaceLines swaps the whole history and leaves no temp file',
      () async {
        await store.appendLine('1122334455', 'old');
        await store.replaceLines('1122334455', ['new1', 'new2']);
        expect(await store.readLines('1122334455'), ['new1', 'new2']);
        final leftovers = dir
            .listSync(recursive: true)
            .where((e) => e.path.endsWith('.tmp'));
        expect(leftovers, isEmpty);
      },
    );

    test('delete removes the history and is safe to repeat', () async {
      await store.appendLine('1122334455', 'x');
      await store.delete('1122334455');
      await store.delete('1122334455');
      expect(await store.readLines('1122334455'), isEmpty);
    });

    test(
      'keys that are not hex are refused and never touch the disk',
      () async {
        await store.appendLine('../evil', 'x');
        await store.appendLine('../../x', 'x');
        expect(await store.readLines('../evil'), isEmpty);
        expect(dir.listSync(recursive: true).whereType<File>(), isEmpty);
      },
    );

    group('merging the older per-radio histories', () {
      void write(String device, String node, List<String> lines) {
        final folder = Directory('${dir.path}/telemetry_history/$device')
          ..createSync(recursive: true);
        File(
          '${folder.path}/$node.jsonl',
        ).writeAsStringSync('${lines.join('\n')}\n');
      }

      test('combines every radio into one history sorted by time', () async {
        write('aaaaaaaaaa', '1122334455', [
          '{"k":"r","t":100}',
          '{"k":"r","t":300}',
        ]);
        write('bbbbbbbbbb', '1122334455', [
          '{"k":"r","t":200}',
          '{"k":"r","t":400}',
        ]);
        write('bbbbbbbbbb', '9999999999', ['{"k":"s","t":50}']);

        expect(await store.readLines('1122334455'), [
          '{"k":"r","t":100}',
          '{"k":"r","t":200}',
          '{"k":"r","t":300}',
          '{"k":"r","t":400}',
        ]);
        expect(await store.readLines('9999999999'), ['{"k":"s","t":50}']);
      });

      test('drops a reading both radios saved', () async {
        write('aaaaaaaaaa', '1122334455', ['{"k":"r","t":100}']);
        write('bbbbbbbbbb', '1122334455', [
          '{"k":"r","t":100}',
          '{"k":"r","t":200}',
        ]);
        expect(await store.readLines('1122334455'), [
          '{"k":"r","t":100}',
          '{"k":"r","t":200}',
        ]);
      });

      test('removes the per-radio folders once merged', () async {
        write('aaaaaaaaaa', '1122334455', ['{"k":"r","t":100}']);
        await store.readLines('1122334455');
        final folders = Directory(
          '${dir.path}/telemetry_history',
        ).listSync().whereType<Directory>();
        expect(folders, isEmpty);
      });

      test('keeps the shared history and appends after it', () async {
        write('aaaaaaaaaa', '1122334455', ['{"k":"r","t":100}']);
        await store.appendLine('1122334455', '{"k":"r","t":500}');
        expect(await store.readLines('1122334455'), [
          '{"k":"r","t":100}',
          '{"k":"r","t":500}',
        ]);
      });

      test('a second start finds nothing left to merge', () async {
        write('aaaaaaaaaa', '1122334455', ['{"k":"r","t":100}']);
        await store.readLines('1122334455');
        final again = FileTelemetryHistoryStore(rootOverride: dir);
        expect(await again.readLines('1122334455'), ['{"k":"r","t":100}']);
      });
    });
  });

  group('InMemoryTelemetryHistoryStore', () {
    test('behaves like the file store', () async {
      final store = InMemoryTelemetryHistoryStore();
      await store.appendLine('b', '1');
      await store.appendLine('b', '2');
      expect(await store.readLines('b'), ['1', '2']);
      await store.replaceLines('b', ['3']);
      expect(await store.readLines('b'), ['3']);
      await store.delete('b');
      expect(await store.readLines('b'), isEmpty);
    });
  });

  test('isValidHistoryKey accepts only short hex', () {
    expect(isValidHistoryKey('aabbccddee'), isTrue);
    expect(isValidHistoryKey(''), isFalse);
    expect(isValidHistoryKey('../x'), isFalse);
    expect(isValidHistoryKey('zz'), isFalse);
  });
}
