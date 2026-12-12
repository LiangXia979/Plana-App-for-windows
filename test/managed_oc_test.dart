import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:plana_app/features/inspiration/external/managed_catalog.dart';
import 'package:plana_app/features/inspiration/external/oc_portrait.dart';
import 'package:plana_app/features/inspiration/external/oc_sources.dart';
import 'package:plana_app/features/generate/models.dart';
import 'package:plana_app/features/inspiration/tag_models.dart';
import 'aaalice_oc_test.dart' show frame;

void main() {
  test(
    'migrated library works offline, edits keep picker and AI IDs, archive includes original and crop',
    () async {
      final dir = await Directory.systemTemp.createTemp('plana_oc_test');
      addTearDown(() => dir.delete(recursive: true));
      final repo = OcRepository(
        Directory('${dir.path}/repo'),
        readSecret: (_) async => null,
        saveSecret: (_, _) async {},
        deleteSecret: (_) async {},
      );
      addTearDown(repo.close);
      final hive = File('${dir.path}/settings.hive'),
          image = File('${dir.path}/portrait.png');
      final bytes = img.encodePng(img.Image(width: 80, height: 120));
      await image.writeAsBytes(bytes);
      await hive.writeAsBytes([
        ...frame('tag_library_categories_data', [
          {'id': rootCategory, 'name': 'OC 角色库'},
          {'id': 'summer', 'parentId': rootCategory, 'name': '夏日'},
        ]),
        ...frame('tag_library_entries_data', [
          for (final id in ['cat', 'cat2'])
            {
              'id': id,
              'name': id,
              'categoryId': 'summer',
              'tags': ['OC', 'Cat', '归属：me', '标签：夏日'],
              'thumbnail': image.path,
              'content': 'red eyes, negative(hat)',
              'isFavorite': true,
              'thumbnailScale': 1.5,
              'thumbnailOffsetX': .5,
              'thumbnailOffsetY': -.5,
            },
        ]),
      ]);
      final before = await repo.connect(hive.uri);
      final ids = (await repo.character(
        before,
        before.catalog.characters.single,
      )).map((x) => x.id).toList();
      final s = await repo.openManager();
      expect(s.categoryName('summer'), '夏日');
      expect(s.items.length, 2);
      await hive.delete();
      await image.delete();
      final f = s.items.first.form;
      expect(f['negativePrompt'], 'hat');
      expect(f['prompt'], 'red eyes');
      expect(f['isFavorite'], true);
      expect(await File(f['originalImage']).readAsBytes(), bytes);
      expect(f['image'], isNot(f['originalImage']));
      expect(img.decodeImage(await File(f['image']).readAsBytes())!.width, 53);
      f['prompt'] = 'green eyes';
      await repo.saveManager(s);
      final src = (await repo.sources()).single;
      expect(src.managed, true);
      expect(src.id, before.id);
      final entries = await repo.character(src, src.catalog.characters.single);
      expect(entries.map((x) => x.id), ids);
      expect(entries.first.positive, 'green eyes');
      expect((await repo.referenceEntries(src)).first.negative, 'hat');
      expect(
        (await repo.openManager()).items.first.form['prompt'],
        'green eyes',
      );
      final zip = File('${dir.path}/test.zip');
      await s.exportPackage(zip);
      final imported = await ManagedCatalog.open(
        File('${dir.path}/restored/source.json'),
        'restore',
      );
      expect(await imported.importPackage(zip), 2);
      expect(await imported.importPackage(zip), 2);
      expect(imported.items.length, 2);
      final restored = imported.items.first.form;
      expect(await File(restored['originalImage']).readAsBytes(), bytes);
      expect(restored['originalImage'], isNot(f['originalImage']));
      imported.resetCrop(restored);
      expect(restored['originalImage'], restored['image']);
      await imported.replaceImage(restored, null);
      expect(restored['image'], null);
      expect(File(f['image']).existsSync(), true);
      imported.deleteForm(imported.items.first);
      expect(imported.items.length, 1);
    },
  );
  test(
    'thumbnail uses one style, separate character fields and a clean single portrait request',
    () {
      final canvas = GenerateState.initial().copyWith(
        prompt: 'old scene',
        negativePrompt: 'old negative',
        params: const GenParams(
          model: 'NAI 5.0 Full',
          width: 1216,
          height: 832,
          seed: '111',
          batchCount: 4,
        ),
      );
      final f = {
        'name': 'illustration-name',
        'id': 'char',
        'prompt': 'white hair',
        'negativePrompt': 'hat',
      };
      const style = TagEntry(
        id: 'art',
        category: TagCategory.artist,
        name: 'style',
        positive: 'artist:test',
        negative: 'style neg',
      );
      final req = ocPortraitRequest(f, style, 'waving', true, canvas);
      expect(req.params.width, 832);
      expect(req.params.height, 1216);
      expect(req.params.batchCount, 1);
      expect(req.params.seed, isEmpty);
      expect(req.prompt.split('artist:test').length, 2);
      expect(req.prompt, contains('transparent background'));
      expect(req.prompt, isNot(contains('illustration-name')));
      expect(req.characters.single.positive, 'white hair');
      expect(req.characters.single.negative, 'hat');
      expect(req.negativePrompt, contains('style neg'));
      expect(canvas.prompt, 'old scene');
      expect(req.vibes, isEmpty);
      f['prompt'] = 'no person, animal only';
      expect(ocAnimal(f), true);
      expect(
        ocPortraitRequest(f, style, 'sitting', true, canvas).prompt,
        isNot(contains('standing upright')),
      );
    },
  );
}
