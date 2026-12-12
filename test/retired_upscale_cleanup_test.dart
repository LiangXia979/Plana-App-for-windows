import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plana_app/core/store/app_stores.dart';
import 'package:plana_app/core/store/storage_stats.dart';
import 'package:plana_app/features/profile/storage_page.dart';
import 'package:plana_app/l10n/l10n.dart';

Future<void> _deleteDir(Directory dir) async {
  for (var i = 0; i < 10; i++) {
    try {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
      return;
    } catch (_) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const pathProviderChannel = MethodChannel('plugins.flutter.io/path_provider');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  late Directory root;
  late Directory supDir;
  late Directory tmpDir;
  late Directory docsDir;

  setUp(() {
    root = Directory.systemTemp.createTempSync('plana_retired_upscale_test');
    supDir = Directory('${root.path}/support')..createSync();
    tmpDir = Directory('${root.path}/temp')..createSync();
    docsDir = Directory('${root.path}/docs')..createSync();
    lastStorageReport = null;
    messenger.setMockMethodCallHandler(pathProviderChannel, (call) async {
      return switch (call.method) {
        'getApplicationSupportDirectory' => supDir.path,
        'getTemporaryDirectory' => tmpDir.path,
        'getApplicationDocumentsDirectory' => docsDir.path,
        _ => supDir.path,
      };
    });
  });

  tearDown(() async {
    messenger.setMockMethodCallHandler(pathProviderChannel, null);
    lastStorageReport = null;
    await _deleteDir(root);
  });

  test('clearRetiredUpscaleModels 只清支持目录顶层遗留模型文件，不碰 blobs 与正常文件', () async {
    final legacyFiles = [
      File('${supDir.path}/upscayl-lite-4x.bin'),
      File('${supDir.path}/upscayl-lite-4x.param'),
      File('${supDir.path}/digital-art-4x.bin'),
      File('${supDir.path}/digital-art-4x.param'),
      File('${supDir.path}/digital-art-4x.bin.tmp'),
      File('${supDir.path}/upscayl-lite-4x.param.tmp'),
    ];
    for (final f in legacyFiles) {
      f.writeAsBytesSync([1, 2, 3, 4]);
    }
    final keepSettings = File('${supDir.path}/settings.json')
      ..writeAsStringSync('{}');
    final blobsDir = Directory('${supDir.path}/blobs')..createSync();
    final keepBlob = File('${blobsDir.path}/abcdef.bin')
      ..writeAsBytesSync([9, 8, 7]);

    await clearRetiredUpscaleModels(root: supDir);

    for (final f in legacyFiles) {
      expect(f.existsSync(), isFalse, reason: f.path);
    }
    expect(keepSettings.existsSync(), isTrue);
    expect(keepBlob.existsSync(), isTrue);
  });

  test('旧模型和角色缓存保留，手动清理只处理已识别的模型', () async {
    final modelBin = File('${supDir.path}/digital-art-4x.bin')
      ..writeAsBytesSync([1, 2, 3]);
    final modelParam = File('${supDir.path}/digital-art-4x.param')
      ..writeAsStringSync('param');
    final roleLexicon = File('${supDir.path}/role_tag_mapping.json')
      ..writeAsStringSync('{}');
    final stores = await AppStores.open(rootOverride: supDir);
    final blobHash = await stores.blobs.put(Uint8List.fromList([4, 5, 6]));

    final other = File('${supDir.path}/user-model.bin')
      ..writeAsBytesSync([1, 2]);
    final rep = await scanStorage();
    expect(rep['models']?.bytes, 8);
    expect(roleLexicon.existsSync(), isTrue);
    expect(modelBin.existsSync(), isTrue);
    expect(modelParam.existsSync(), isTrue);
    await clearRetiredUpscaleModels(root: stores.prefs.supportDirectory);
    expect(other.existsSync(), isTrue);
    expect(modelBin.existsSync(), isFalse);
    expect(modelParam.existsSync(), isFalse);
    expect(roleLexicon.existsSync(), isTrue);
    expect(await stores.blobs.get(blobHash), equals([4, 5, 6]));
  });

  test('空目录不包含 models 分类', () async {
    final rep = await scanStorage();
    expect(rep['models'], isNull);
    expect(rep.categories.map((c) => c.key), isNot(contains('models')));
  });

  testWidgets('StoragePage 没有遗留模型时隐藏清理项', (tester) async {
    final stores = await tester.runAsync(
      () => AppStores.open(rootOverride: supDir),
    );
    // Use the completed report as the page's initial snapshot. Directory
    // enumeration on Windows needs the real event loop, outside fake time.
    await tester.runAsync(() => scanStorage());
    await tester.pumpWidget(
      ProviderScope(
        overrides: [appStoresProvider.overrideWithValue(stores!)],
        child: MaterialApp(
          locale: const Locale('zh'),
          supportedLocales: kSupportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: const StoragePage(),
        ),
      ),
    );
    await tester.pump();
    expect(lastStorageReport, isNotNull);
    expect(find.text('缓存文件'), findsOneWidget);
    expect(find.text('Vibe 编码缓存'), findsOneWidget);
    expect(find.text('灵感预览图'), findsOneWidget);
    expect(find.text('图库作品'), findsNWidgets(2));
    expect(find.text('Vibe 库'), findsNWidgets(2));
    expect(find.text('精确参考库'), findsNWidgets(2));
    expect(find.textContaining('超分模型'), findsNothing);
    expect(find.byIcon(Icons.hd_outlined), findsNothing);
  });
}
