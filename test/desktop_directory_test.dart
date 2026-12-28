import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:plana_app/core/platform/desktop_directory.dart';

class _Explorer extends Fake implements Process {
  @override
  Future<int> get exitCode =>
      throw StateError('Must not wait for Explorer exit');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const explorer = MethodChannel('plana/explorer');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late Directory fixture;
  late DesktopDirectoryLauncher launcher;
  final calls =
      <({String executable, List<String> arguments, ProcessStartMode mode})>[];
  setUp(() {
    fixture = Directory.systemTemp.createTempSync('plana_open_folder_');
    calls.clear();
    launcher = DesktopDirectoryLauncher(
      startProcess:
          (executable, arguments, {mode = ProcessStartMode.normal}) async {
            calls.add((
              executable: executable,
              arguments: arguments,
              mode: mode,
            ));
            return _Explorer();
          },
    );
  });
  tearDown(() {
    messenger.setMockMethodCallHandler(explorer, null);
    fixture.deleteSync(recursive: true);
  });

  test(
    'native reveal gets the exact file once, never the JSON or folder',
    () async {
      final file = File(
        p.join(fixture.path, '图库, 空格 #', 'gen1035_1798364183749.png'),
      );
      final requests = <String>[];
      messenger.setMockMethodCallHandler(explorer, (call) async {
        expect(call.method, 'revealFile');
        requests.add(call.arguments as String);
        return true;
      });
      await expectLater(
        launcher.reveal(file, isCurrent: () => true),
        throwsA(isA<FileSystemException>()),
      );
      await file.create(recursive: true);
      await File(p.setExtension(file.path, '.json')).create();
      await launcher.reveal(file, isCurrent: () => false);
      expect(requests, isEmpty);
      await launcher.reveal(file, isCurrent: () => true);
      expect(requests, [file.path]);
      expect(calls, isEmpty);
    },
    skip: !Platform.isWindows,
  );

  test(
    'an unavailable shell falls back once, never after cancellation or removal',
    () async {
      final file = File(p.join(fixture.path, 'gen15_123_2.webp'))..createSync();
      var expired = false;
      var remove = false;
      messenger.setMockMethodCallHandler(explorer, (call) async {
        if (remove) await file.delete();
        expired = true;
        return false;
      });
      await launcher.reveal(file, isCurrent: () => true);
      expect(calls.single.arguments, ['/select,', file.path]);
      expired = false;
      await launcher.reveal(file, isCurrent: () => !expired);
      remove = true;
      await expectLater(
        launcher.reveal(file, isCurrent: () => true),
        throwsA(isA<FileSystemException>()),
      );
      expect(calls, hasLength(1));
    },
    skip: !Platform.isWindows,
  );

  test(
    'creates directory and hands a literal path to detached system Explorer',
    () async {
      final root = Directory(p.join(fixture.path, '作品 空格, & % #', 'output'));
      await launcher.open(root, isCurrent: () => true);
      expect(root.existsSync(), isTrue);
      expect(calls, hasLength(1));
      expect(
        calls.single.executable,
        p.join(Platform.environment['SystemRoot']!, 'explorer.exe'),
      );
      expect(calls.single.arguments, [root.path]);
      expect(calls.single.mode, ProcessStartMode.detached);
    },
    skip: !Platform.isWindows,
  );

  test(
    'file in output path fails without launching or altering the file',
    () async {
      final file = File(p.join(fixture.path, 'output'))
        ..writeAsStringSync('keep');
      for (final path in [file.path, p.join(file.path, 'child')]) {
        await expectLater(
          launcher.open(Directory(path), isCurrent: () => true),
          throwsA(isA<FileSystemException>()),
        );
      }
      expect(file.readAsStringSync(), 'keep');
      expect(calls, isEmpty);
    },
  );

  test(
    'reveal passes one literal file to Explorer and never creates missing paths',
    () async {
      final folder = Directory(p.join(fixture.path, '图库, & # 作品'));
      final file = File(p.join(folder.path, 'gen1_123.png'));
      await expectLater(
        launcher.reveal(file, isCurrent: () => true),
        throwsA(isA<FileSystemException>()),
      );
      expect(folder.existsSync(), isFalse);
      await file.create(recursive: true);
      await launcher.reveal(file, isCurrent: () => false);
      expect(calls, isEmpty);
      await launcher.reveal(file, isCurrent: () => true);
      expect(
        calls.single.executable,
        p.join(Platform.environment['SystemRoot']!, 'explorer.exe'),
      );
      expect(calls.single.arguments, ['/select,', file.path]);
      expect(calls.single.mode, ProcessStartMode.detached);
    },
    skip: !Platform.isWindows,
  );

  test(
    'expired preparation does not create a directory or open Explorer',
    () async {
      final root = Directory(p.join(fixture.path, 'output'));
      await launcher.open(root, isCurrent: () => false);
      expect(root.existsSync(), isFalse);
      expect(calls, isEmpty);
    },
  );

  test('Explorer start failure is propagated for a retry', () async {
    final failing = DesktopDirectoryLauncher(
      startProcess:
          (executable, arguments, {mode = ProcessStartMode.normal}) async {
            throw ProcessException(executable, arguments, 'denied');
          },
    );
    final root = Directory(p.join(fixture.path, 'output'));
    await expectLater(
      failing.open(root, isCurrent: () => true),
      throwsA(isA<ProcessException>()),
    );
    await launcher.open(root, isCurrent: () => true);
    expect(calls, hasLength(1));
  }, skip: !Platform.isWindows);
}
