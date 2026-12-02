import 'dart:convert';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:plana_app/core/platform/desktop.dart';
import 'package:plana_app/core/store/app_stores.dart';
import 'package:plana_app/core/util/webp_to_png.dart';
import 'package:plana_app/features/gallery/phone_image_date.dart';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import 'package:plana_app/core/util/png_meta.dart';
import 'package:plana_app/features/gallery/save_pipeline.dart';
import 'package:plana_app/features/gallery/save_settings.dart';
import 'package:plana_app/features/gallery/zip_pipeline.dart';
import 'package:plana_app/features/import/image_metadata.dart';
import 'package:plana_app/features/tools/metadata_draft.dart';
import 'package:plana_app/features/tools/metadata_export_templates.dart';
import 'package:plana_app/features/tools/metadata_processing.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'desktop exports use the active named template after inspecting other images and restarting',
    () async {
      var stores = AppStores.ephemeral();
      ProviderContainer session() => ProviderContainer(
        overrides: [
          appStoresProvider.overrideWithValue(stores),
          desktopModeProvider.overrideWithValue(true),
        ],
      );
      await stores.prefs.write(
        key: 'save_settings',
        value: '{"meta":"custom","customPrompt":"legacy"}',
      );
      final first = session();
      final png = img.encodePng(img.Image(width: 24, height: 16));
      final template = await writeImageMetadataPng(
        png,
        source: 'Template model',
        comment: {
          'prompt': 'template',
          'uc': 'before',
          'steps': 28,
          'extra': 'from toolbox',
          'v4_prompt': {
            'caption': {'base_caption': 'template', 'char_captions': []},
          },
        },
      );
      final edits = first.read(metadataDraftProvider.notifier);
      edits.readImage(await extractImageMetadata(template), null);
      edits.editFields({
        'prompt': '',
        'uc': 'negative only',
        'seed': '987',
        'steps': '19',
      });
      final templates = first.read(metadataExportTemplatesProvider.notifier);
      expect(
        first
            .read(metadataExportTemplatesProvider)
            .active
            .draft
            .fields['prompt'],
        'legacy',
      );
      templates.add('Signature', first.read(metadataDraftProvider));
      templates.add('Blank', MetadataDraft(fields: MetadataDraft.defaults));
      templates.select(1);
      edits.readImage(null, null);
      edits.editFields({'prompt': 'another image', 'steps': '-'});
      await stores.flushForExit();
      first.dispose();
      stores = await AppStores.open(
        rootOverride: stores.desktopOutput.root.parent,
      );
      final cold = session();
      addTearDown(cold.dispose);
      expect(
        cold.read(metadataExportTemplatesProvider).active.name,
        'Signature',
      );
      expect(
        cold.read(metadataDraftProvider).fields['prompt'],
        'another image',
      );
      final settings = await cold.read(saveSettingsProvider.future);
      final target = await writeImageMetadataPng(
        png,
        comment: {'prompt': 'private target', 'target_only': true},
      );
      for (final format in [SaveFormat.png, SaveFormat.webp]) {
        final result = await processForSave(
          target,
          settings.copyWith(format: format),
        );
        final meta = (await extractImageMetadata(result))!;
        final comment = metadataComment(meta);
        expect(meta.prompt, isEmpty);
        expect(meta.negativePrompt, 'negative only');
        expect(meta.steps, '19');
        expect(meta.seed, '987');
        expect(comment['extra'], 'from toolbox');
        expect(comment['v4_prompt']['caption']['base_caption'], isEmpty);
        expect((meta.raw as Map)['Source'], 'Template model');
        expect(comment.containsKey('target_only'), isFalse);
      }
    },
  );

  test(
    'upgrade preserves the old export fields even if a new image is opened before the templates',
    () async {
      final stores = AppStores.ephemeral();
      await stores.prefs.write(
        key: 'desktop_single_metadata',
        value: jsonEncode({
          'imagePath': 'old.png',
          'outputDirectory': 'old-folder',
          'source': 'Old model',
          'fields': {'prompt': 'original settings', 'extra': 73},
        }),
      );
      final c = ProviderContainer(
        overrides: [appStoresProvider.overrideWithValue(stores)],
      );
      addTearDown(c.dispose);
      c.read(metadataDraftProvider.notifier).readImage(null, 'new.png');
      c.read(metadataDraftProvider.notifier).editFields({
        'prompt': 'temporary edit',
      });
      final migrated = c.read(metadataExportTemplatesProvider).active.draft;
      expect(migrated.fields['prompt'], 'original settings');
      expect(migrated.fields['extra'], 73);
      expect(migrated.source, 'Old model');
      expect(migrated.imagePath, isNull);
      expect(migrated.outputDirectory, isEmpty);
      await stores.flushForExit();
    },
  );

  test(
    'legacy WebP retention migrates once while an explicit JPG choice wins',
    () async {
      final stores = AppStores.ephemeral();
      final c = ProviderContainer(
        overrides: [appStoresProvider.overrideWithValue(stores)],
      );
      addTearDown(c.dispose);
      await stores.prefs.write(key: 'gen_settings', value: '{"keepWebp":true}');
      expect(
        (await c.read(saveSettingsProvider.future)).format,
        SaveFormat.webp,
      );
      await c
          .read(saveSettingsProvider.notifier)
          .patch(
            (old) =>
                old.copyWith(format: SaveFormat.png, meta: SaveMeta.custom),
          );
      c.invalidate(saveSettingsProvider);
      expect(
        (await c.read(saveSettingsProvider.future)).format,
        SaveFormat.png,
      );
      await stores.prefs.write(
        key: 'save_settings',
        value: '{"format":"jpg","quality":0.6}',
      );
      c.invalidate(saveSettingsProvider);
      expect((await c.read(saveSettingsProvider.future)).quality, .6);
      expect(c.read(saveSettingsProvider).requireValue.format, SaveFormat.jpg);
    },
  );

  test(
    'WebP saves carry the selected metadata and round trip through image import',
    () async {
      final rgba = Uint8List(192 * 192 * 4);
      for (var i = 3; i < rgba.length; i += 4) {
        rgba[i] = 255;
      }
      final png = withPngITxt(
        await encodePngFromRgba(rgba, 192, 192),
        'Comment',
        jsonEncode({
          'prompt': '猫, original',
          'width': 192,
          'height': 192,
          'steps': 28,
          'seed': 123,
        }),
      );
      final src = withPngITxt(png, 'plana:sections', '分区内容');
      const settings = SaveSettings(format: SaveFormat.webp);
      final result = await processForSave(src, settings);
      expect(isWebp(result), isTrue);
      expect(readWebpText(result)['plana:sections'], '分区内容');
      expect((await extractImageMetadata(result))?.prompt, '猫, original');
      expect(await processForSave(result, settings), same(result));
      final dated = withPhoneCaptureDate(
        result,
        1700000000000,
        SaveFormat.webp,
      );
      expect(readWebpText(dated)['plana:sections'], '分区内容');
      final clean = await processForSave(
        result,
        settings.copyWith(meta: SaveMeta.clean),
      );
      expect(isWebp(clean), isTrue);
      expect(readWebpText(clean), isEmpty);
      expect(await extractImageMetadata(clean), isNull);
      final custom = await processForSave(
        result,
        settings.copyWith(meta: SaveMeta.custom, customPrompt: 'only this'),
      );
      expect(isWebp(custom), isTrue);
      expect((await extractImageMetadata(custom))?.prompt, 'only this');
    },
  );

  test('保存设置 json 回环 + 脏数据回退', () {
    const s = SaveSettings(
      meta: SaveMeta.custom,
      format: SaveFormat.jpg,
      quality: 0.5,
      customPrompt: '1girl',
    );
    expect(SaveSettings.fromJson(s.toJson()), s);
    expect(SaveSettings.fromJson({}), const SaveSettings());
    expect(SaveSettings.fromJson({'meta': 'nope', 'quality': 99}).quality, 1.0);
    expect(SaveSettings.fromJson({'meta': 'nope'}).meta, SaveMeta.original);
  });

  test('保存管线:PNG 原样直出;JPG 重编码为无 alpha 的 JPEG', () async {
    final rgba = Uint8List(64 * 64 * 4);
    for (var i = 0; i < rgba.length; i += 4) {
      rgba[i] = 200;
      rgba[i + 1] = 120;
      rgba[i + 2] = 40;
      rgba[i + 3] = 255;
    }
    final png = await encodePngFromRgba(rgba, 64, 64);

    final original = await processForSave(png, const SaveSettings());
    expect(identical(original, png), isTrue); // 原始 = 零拷贝直出

    final jpg = await processForSave(
      png,
      const SaveSettings(format: SaveFormat.jpg, quality: 0.8),
    );
    final decoded = img.decodeJpg(jpg);
    expect(decoded, isNotNull);
    expect(decoded!.width, 64);
    final pngFromJpg = await processForSave(jpg, const SaveSettings());
    expect(img.decodePng(pngFromJpg)?.width, 64);
  });

  test('保存管线:PNG+覆写可被读取端解析,PNG+清除读不出', () async {
    final rgba = Uint8List(160 * 160 * 4);
    for (var i = 3; i < rgba.length; i += 4) {
      rgba[i] = 255;
    }
    final png = await encodePngFromRgba(rgba, 160, 160);

    final custom = await processForSave(
      png,
      const SaveSettings(meta: SaveMeta.custom, customPrompt: 'plana, smile'),
    );
    final meta = await extractImageMetadata(custom);
    expect(meta?.prompt, 'plana, smile');

    final clean = await processForSave(
      custom,
      const SaveSettings(meta: SaveMeta.clean),
    );
    expect(await extractImageMetadata(clean), isNull);
  });

  // 一批 N 张共用一个 seed,多选打包时名字必然撞 —— zip 允许重名条目,
  // 解出来却是互相覆盖,少的那几张用户根本发现不了。
  group('打包 ZIP 的包内文件名', () {
    test('与保存/分享同款,重名依次补 _2 _3', () {
      final used = <String>{};
      expect(zipEntryName(123, 'png', used), 'plana_123.png');
      expect(zipEntryName(123, 'png', used), 'plana_123_2.png');
      expect(zipEntryName(123, 'png', used), 'plana_123_3.png');
      expect(zipEntryName(456, 'png', used), 'plana_456.png');
    });

    test('跟着保存格式走', () {
      expect(zipEntryName(7, 'jpg', <String>{}), 'plana_7.jpg');
    });

    test('换了扩展名不算重名', () {
      final used = <String>{};
      expect(zipEntryName(7, 'png', used), 'plana_7.png');
      expect(zipEntryName(7, 'jpg', used), 'plana_7.jpg');
    });
  });

  // 包名由用户在打包弹层里改,直接落到文件系统上 —— 带非法字符会让整次导出
  // 失败,而空名字得在按钮上就拦住。
  group('打包 ZIP 的包名清洗', () {
    test('剔除文件系统非法字符', () {
      expect(sanitizeZipName('a/b\\c:d*e?f"g<h>i|j'), 'abcdefghij');
    });

    test('压缩空白并去两端', () {
      expect(sanitizeZipName('  plana   精选  '), 'plana 精选');
    });

    test('自己打了 .zip 不会变成 .zip.zip', () {
      expect(sanitizeZipName('plana.ZIP'), 'plana');
      expect(sanitizeZipName('plana.zip'), 'plana');
      expect(sanitizeZipName('plana.zip.zip'), 'plana.zip');
    });

    test('去掉首尾的点', () {
      expect(sanitizeZipName('.plana.'), 'plana');
      expect(sanitizeZipName('plana-2026.'), 'plana-2026');
    });

    test('全非法/全空白 → 空串(调用方据此禁用打包)', () {
      expect(sanitizeZipName('///'), '');
      expect(sanitizeZipName('   '), '');
      expect(sanitizeZipName('.zip'), '');
    });

    test('中文与常规字符原样保留', () {
      expect(sanitizeZipName('plana 精选-2026_v2'), 'plana 精选-2026_v2');
    });
  });
}
