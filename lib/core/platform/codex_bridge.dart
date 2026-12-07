import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image/image.dart' as img;
import '../net/anlas_provider.dart';
import '../net/backend_client.dart' show AgentCharacter;
import '../store/app_stores.dart';
import '../store/atomic_file.dart';
import '../../features/assistant/assistant_models.dart';
import '../../features/assistant/assistant_state.dart' show proposalSendState;
import '../../features/gallery/temporary_gallery_state.dart';
import '../../features/generate/canvas_state.dart';
import '../../features/generate/cost.dart';
import '../../features/generate/generate_state.dart';
import '../../features/generate/generation_controller.dart';
import '../../features/generate/models.dart';
import '../../features/generate/prompt_sections.dart';
import '../../features/generate/style_recipes.dart';
import '../../features/inspiration/external/managed_catalog.dart';
import '../../features/inspiration/external/oc_portrait.dart';
import '../../features/inspiration/external/oc_sources.dart';
import '../../features/inspiration/external/oc_catalog.dart' show ocKey;
import '../../features/inspiration/tag_library.dart';
import '../../features/inspiration/tag_models.dart';

final codexBridgeProvider = FutureProvider<void>((ref) async {
  final root = Directory(
    '${ref.read(appStoresProvider).prefs.supportDirectory.path}/codex-local',
  );
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  if (!ref.mounted) {
    await server.close(force: true);
    return;
  }
  ref.onDispose(() => unawaited(server.close(force: true)));
  final key = newOcId() + newOcId();
  final api = PlanaCommands(ref, root);
  server.listen((r) async {
    final res = r.response;
    res.headers.contentType = ContentType.json;
    try {
      if (r.method != 'POST' ||
          r.uri.path != '/v1' ||
          r.headers.value('origin') != null ||
          r.headers.value('authorization') != 'Bearer $key') {
        res.statusCode = 403;
        return;
      }
      final data = jsonDecode(await utf8.decoder.bind(r).join());
      if (data is! OcRow) throw const FormatException('需要 JSON 对象');
      res.write(jsonEncode(await api.call(data)));
    } catch (e) {
      res.statusCode = 400;
      res.write(jsonEncode({'error': e.toString()}));
    } finally {
      await res.close();
    }
  });
  await writeStringAtomic(
    File('${root.path}/endpoint.json'),
    jsonEncode({'port': server.port, 'key': key, 'pid': pid, 'version': 1}),
  );
});

class _Ticket {
  _Ticket(
    this.state,
    this.canvasId,
    this.form,
    this.formStamp,
    this.writeCanvas,
  );
  final GenerateState state;
  final String canvasId;
  final String? form, formStamp;
  final bool writeCanvas;
  String phase = 'prepared';
  String? job, path, error;
  OcRow get status => {
    'status': phase,
    if (job != null) 'job': job,
    if (path != null) 'image': path,
    if (error != null) 'error': error,
  };
}

String _formStamp(OcRow f) =>
    jsonEncode([f['prompt'], f['negativePrompt'], f['originalImage']]);

class PlanaCommands {
  PlanaCommands(this.ref, this.root);
  final Ref ref;
  final Directory root;
  final tickets = <String, _Ticket>{};
  Future<List<TagEntry>> styles() async => (await ref.read(
    tagLibraryProvider.future,
  )).entries.where((e) => e.category == TagCategory.artist).toList();
  Future<ManagedCatalog> library() =>
      ref.read(ocRepositoryProvider).openManager();
  OcItem item(ManagedCatalog s, String id) =>
      s.items.where((i) => i.form['id'] == id).firstOrNull ??
      (throw const FormatException('形态 ID 不存在'));
  Future<OcRow> call(OcRow input) async {
    final op = input['op'],
        q = (input['query'] as String? ?? '').trim().toLowerCase();
    switch (op) {
      case 'health':
        return {'app': 'Plana', 'pid': pid, 'protocol': 1};
      case 'oc':
        final lib = await library();
        return {
          'total': lib.items.length,
          'items': [
            for (final i in lib.items)
              if ([
                i.character['name'],
                i.form['name'],
                i.character['owner'],
                ...i.character['aliases'] ?? [],
              ].join(' ').toLowerCase().contains(q))
                {
                  'id': i.form['id'],
                  'name': i.form['name'],
                  'owner': i.character['owner'],
                },
          ].take(50).toList(),
        };
      case 'form':
        final i = item(await library(), input['id']);
        return {
          'name': i.character['name'],
          'owner': i.character['owner'],
          'form': i.form['name'],
          'id': i.form['id'],
          'positive': i.form['prompt'],
          'negative': i.form['negativePrompt'],
          'portrait': i.form['originalImage'],
        };
      case 'styles':
        return {
          'items': [
            for (final s in await styles())
              if (s.name.toLowerCase().contains(q))
                {'id': s.id, 'name': s.name, 'preset': s.stylePromptPresetId},
          ],
        };
      case 'canvas':
        final g = ref.read(generateProvider);
        final selected = ref
            .read(creationGalleryFor(ref.read(temporaryCanvasProvider)))
            .selected;
        final file = selected == null
            ? null
            : ref
                  .read(appStoresProvider)
                  .gallery
                  .imageFileForPreview(selected.id);
        return {
          'model': g.params.model,
          'width': g.params.width,
          'height': g.params.height,
          'style': primaryStyle(g.sections)?.name,
          'prompt': g.prompt,
          'negative': g.negativePrompt,
          'preset': g.promptPresetId,
          'characters': [for (final c in g.characters) c.name],
          if (file != null && await file.exists())
            'selectedWorkbenchImage': file.path,
        };
      case 'existing':
        final f = item(await library(), input['formId']).form;
        final bytes = base64Decode(input['imageBase64'] as String);
        final id = newOcId(), preview = File('${root.path}/previews/$id.img');
        if (img.findDecoderForData(bytes) == null) {
          throw const FormatException('不支持的立绘图片格式');
        }
        await writeBytesAtomic(preview, bytes);
        final t =
            _Ticket(GenerateState.initial(), '', f['id'], _formStamp(f), false)
              ..phase = 'preview'
              ..path = preview.path;
        tickets[id] = t;
        return {'id': id, ...t.status};
      case 'prepare':
        return prepare(input);
      case 'submit':
      case 'status':
      case 'apply':
      case 'cancel':
      case 'discard':
        final id = input['id'] as String, t = tickets[id];
        if (t == null) {
          throw const FormatException('准备 ID 不属于当前 Plana 会话，请勿自动重新提交');
        }
        if (op == 'submit' && t.phase == 'prepared') {
          if (t.form == null &&
              ref.read(canvasWorkspaceProvider).activeId != t.canvasId) {
            throw const FormatException('画布已切换，请在目标画布重新准备');
          }
          t.phase = 'running';
          unawaited(_execute(id, t));
        } else if (op == 'cancel' && t.job != null && t.phase == 'running') {
          ref.read(generationProvider.notifier).cancelJob(t.job!);
        } else if (op == 'apply' && t.phase != 'applied') {
          if (t.phase != 'preview' || t.form == null) {
            throw const FormatException('没有可采用的缩略图');
          }
          t.phase = 'applying';
          try {
            final s = await library();
            final f = item(s, t.form!).form;
            if (_formStamp(f) != t.formStamp) {
              throw const FormatException('形态在生成期间已修改，请先核对现有资料');
            }
            final preview = File(t.path!);
            final previous = Map<String, dynamic>.of(f);
            await s.replaceImage(f, await preview.readAsBytes());
            try {
              await ref.read(ocRepositoryProvider).saveManager(s);
            } catch (_) {
              f
                ..clear()
                ..addAll(previous);
              rethrow;
            }
            t.phase = 'applied';
            t.path = f['originalImage'];
            await preview.delete();
          } finally {
            if (t.phase == 'applying') t.phase = 'preview';
          }
        } else if (op == 'discard' &&
            {
              'prepared',
              'preview',
              'done',
              'failed',
              'cancelled',
              'applied',
            }.contains(t.phase)) {
          if (t.phase == 'preview') await File(t.path!).delete();
          tickets.remove(id);
          return {'status': 'discarded'};
        }
        return t.status;
      default:
        throw const FormatException('未知 Plana 操作');
    }
  }

  Future<OcRow> prepare(OcRow v) async {
    final mode = v['mode'];
    if (mode != 'draw' && mode != 'portrait') {
      throw const FormatException('mode 必须是 draw 或 portrait');
    }
    final canvas = ref.read(generateProvider),
        target = ref.read(canvasWorkspaceProvider).activeId;
    final available = await styles();
    TagEntry? style;
    if (v['styleId'] != null) {
      style =
          available.where((s) => s.id == v['styleId']).firstOrNull ??
          (throw const FormatException('未找到指定画风 ID'));
    }
    final scene = (v['prompt'] as String? ?? '').trim();
    String? fid, stamp;
    late final GenerateState state;
    if (mode == 'portrait') {
      fid = v['formId'] as String;
      final f = item(await library(), fid).form;
      stamp = _formStamp(f);
      style ??= available
          .where((e) => e.name == ocThumbnailDefaultStyle)
          .firstOrNull;
      if (style == null) throw const FormatException('请选择可用的立绘画风');
      state = ocPortraitRequest(
        f,
        style,
        scene.isNotEmpty
            ? scene
            : ocAnimal(f)
            ? '1other, solo, animal focus, sitting, head tilt'
            : 'solo, full body, standing, waving, smile',
        v['front'] == true,
        canvas,
      );
    } else {
      if (scene.isEmpty) throw const FormatException('需要画面主体词');
      final cast = <AgentCharacter>[];
      final subjects = (v['characters'] as List? ?? []).cast<OcRow>();
      final lib = subjects.any((c) => c['formId'] != null)
          ? await library()
          : null;
      final sources = <({String id, String? preview})?>[];
      for (final c in subjects) {
        final i = c['formId'] == null ? null : item(lib!, c['formId']);
        final f = i?.form;
        final positive = [
          f?['prompt'],
          c['positive'],
        ].whereType<String>().where((e) => e.isNotEmpty).join(', ');
        if (positive.isEmpty) throw const FormatException('角色需要形态 ID 或正面角色词');
        cast.add(
          AgentCharacter(
            name: f?['name'] ?? c['name'] ?? '角色',
            positive: positive,
            negative: [
              f?['negativePrompt'],
              c['negative'],
            ].whereType<String>().where((e) => e.isNotEmpty).join(', '),
          ),
        );
        sources.add(
          i == null
              ? null
              : (
                  id: 'ext:${lib!.id}:${ocKey(i.character['id'])}:${ocKey(jsonEncode(['form', i.form['id']]))}',
                  preview: i.form['image'] as String?,
                ),
        );
      }
      final recipe = style?.recipe;
      var params = canvas.params.copyWith(
        seed: v['seed']?.toString() ?? '',
        batchCount: 1,
        hires: const HiresConfig(),
      );
      if (recipe != null) {
        final m = recipeModelName(recipe);
        params = withRecipe(
          params.copyWith(
            model: m == nai5FullMediumLabel ? nai5Models.first : m,
            naiEffort: m == nai5FullMediumLabel
                ? NaiEffort.medium
                : NaiEffort.high,
          ),
          recipe,
        );
      }
      if (providerOfModel(params.model) != GenProvider.nai) {
        throw const FormatException('此接口用于 NAI 文生图，请选择 NAI 模型或画风');
      }
      params = params.copyWith(
        width: v['width'] as int?,
        height: v['height'] as int?,
      );
      final base = GenerateState.initial().copyWith(
        params: params,
        promptPresetId: canvas.promptPresetId,
        sections: [?primaryStyle(canvas.sections)],
      );
      state = proposalSendState(
        base,
        DrawProposal(
          positive: scene,
          negative: v['negative'] ?? '',
          characters: cast,
          selectedStyle: style,
        ),
        SectionImport.main,
        newId: newOcId,
        characterSources: sources,
        allowEditNegative: true,
        fixedStyleSubject: true,
      );
    }
    final write = mode == 'draw' && v['writeCanvas'] != false;
    final id = newOcId();
    tickets[id] = _Ticket(state, target, fid, stamp, write);
    final full = composeSections(state);
    return {
      'id': id,
      'status': 'prepared',
      'mode': mode,
      'model': full.params.model,
      'width': full.params.width,
      'height': full.params.height,
      'style': style?.name ?? primaryStyle(state.sections)?.name,
      'preset': state.promptPresetId,
      'positiveBeforePreset': full.prompt,
      'negativeBeforePreset': full.negativePrompt,
      'characters': [
        for (final c in full.characters)
          {'name': c.name, 'positive': c.positive, 'negative': c.negative},
      ],
      'writeCanvas': write,
      'estimatedAnlas': estimateCost(
        full,
        isOpus: ref.read(generationOpusProvider),
        v5Charged: ref.read(v5ChargedProvider),
      ),
    };
  }

  Future<void> _execute(String id, _Ticket t) async {
    try {
      final gen = ref.read(generationProvider.notifier);
      GenOutcome outcome;
      if (t.form != null) {
        final preview = File('${root.path}/previews/$id.png');
        List<int>? image;
        outcome = await gen.generateThumbnail(
          using: t.state,
          onJob: (j) => t.job = j,
          onThumbnail: (v) => image = v,
        );
        if (image != null) {
          await writeBytesAtomic(preview, image!);
          t.path = preview.path;
          t.phase = 'preview';
          return;
        }
      } else {
        if (t.writeCanvas) {
          ref
              .read(canvasWorkspaceProvider.notifier)
              .updatePrompts(t.canvasId, (_) => CanvasPrompts.of(t.state));
        }
        outcome = await gen.generateForCodex(
          using: composeSections(t.state),
          onJob: (j) => t.job = j,
          onStored: (ids) => t.path = ref
              .read(appStoresProvider)
              .gallery
              .imageFileForPreview(ids.first)
              .path,
        );
        if (outcome == GenOutcome.ok && t.path != null) {
          t.phase = 'done';
          return;
        }
      }
      t.phase = outcome == GenOutcome.cancelled ? 'cancelled' : 'failed';
      t.error = ref.read(generationProvider).error ?? outcome.name;
    } catch (e) {
      t.phase = 'failed';
      t.error = e.toString();
    }
  }
}
