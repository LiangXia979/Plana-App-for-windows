import 'dart:math';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/net/anlas_provider.dart';
import '../../generate/cost.dart';
import '../../generate/generate_state.dart';
import '../../generate/generation_controller.dart';
import '../../generate/models.dart';
import '../../generate/style_recipes.dart';
import '../tag_library.dart';
import '../tag_models.dart';
import 'managed_catalog.dart';

bool ocAnimal(OcRow form) =>
    RegExp(
      r'\b(quadruped|non-humanoid|animal-shaped|animal only|no person)\b',
      caseSensitive: false,
    ).hasMatch(form['prompt']) ||
    form['name'].contains('猫形态');
GenerateState ocPortraitRequest(
  OcRow f,
  TagEntry? style,
  String scene,
  bool front,
  GenerateState canvas,
) {
  final recipe = style?.recipe;
  final requested = recipe == null
      ? canvas.params.model
      : recipeModelName(recipe);
  final model = requested == nai5FullMediumLabel ? nai5Models.first : requested;
  if (providerOfModel(model) != GenProvider.nai) {
    throw const FormatException('OC 立绘需要支持角色栏的 NAI 模型。');
  }
  var params = GenParams(
    model: model,
    naiEffort: requested == nai5FullMediumLabel
        ? NaiEffort.medium
        : recipe == null
        ? canvas.params.naiEffort
        : NaiEffort.high,
  );
  if (recipe != null) params = withRecipe(params, recipe);
  String join(List<String?> parts) => parts
      .whereType<String>()
      .map((s) => s.trim())
      .where((s) => s.isNotEmpty)
      .join(', ');
  final strengthen = front && !ocAnimal(f);
  return GenerateState.initial().copyWith(
    params: params,
    promptPresetId: style?.stylePromptPresetId ?? canvas.promptPresetId,
    prompt: join([
      style?.positive,
      scene,
      'transparent background',
      if (strengthen) ocThumbnailStandingPositive,
    ]),
    negativePrompt: join([
      style?.negative,
      if (strengthen) ocThumbnailStandingNegative,
    ]),
    characters: [
      CharacterPrompt(
        id: f['id'],
        name: f['name'],
        positive: f['prompt'],
        negative: f['negativePrompt'] ?? '',
      ),
    ],
  );
}

class OcPortraitDialog extends ConsumerStatefulWidget {
  const OcPortraitDialog(this.form, {super.key});
  final OcRow form;
  @override
  ConsumerState<OcPortraitDialog> createState() => _PortraitState();
}

class _PortraitState extends ConsumerState<OcPortraitDialog> {
  late final animal = ocAnimal(widget.form);
  late final prefix = animal
      ? '1other, solo, animal focus'
      : 'solo, full body, standing';
  late final scene = TextEditingController(
    text: '$prefix, ${animal ? 'sitting, head tilt' : 'waving, smile'}',
  );
  List<String> get actions =>
      animal ? ocThumbnailAnimalActions : ocThumbnailActions;
  late String action = actions.first;
  void selectAction(String next) {
    setState(() {
      scene.text = scene.text.contains(action)
          ? scene.text.replaceFirst(action, next)
          : [scene.text.trim(), next].where((v) => v.isNotEmpty).join(', ');
      action = next;
    });
  }

  String? chosen, job, error;
  bool front = false, busy = false;
  Uint8List? image;
  @override
  void dispose() {
    scene.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final library = ref.watch(tagLibraryProvider);
    final styles =
        library.value?.entries
            .where((s) => s.category == TagCategory.artist)
            .toList() ??
        [];
    final styleId =
        chosen ??
        styles
            .where((e) => e.name == ocThumbnailDefaultStyle)
            .firstOrNull
            ?.id ??
        styles.firstOrNull?.id ??
        '';
    final style = styles.where((e) => e.id == styleId).firstOrNull;
    final canvas = ref.watch(generateProvider);
    final model = style?.recipe == null
        ? canvas.params.model
        : recipeModelName(style!.recipe!);
    final valid = providerOfModel(model) == GenProvider.nai;
    final request = valid
        ? ocPortraitRequest(widget.form, style, scene.text, front, canvas)
        : null;
    final cost = request == null
        ? null
        : estimateCost(
            request,
            isOpus: ref.watch(generationOpusProvider),
            v5Charged: ref.watch(v5ChargedProvider),
          );
    final balance = ref.watch(anlasProvider).value?.anlas;
    final progress = ref
        .watch(generationProvider)
        .jobs
        .where((j) => j.id == job)
        .firstOrNull;
    return PopScope(
      canPop: !busy,
      child: AlertDialog(
        title: Text('绘制立绘 · ${widget.form['name']}'),
        content: SizedBox(
          width: 490,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                DropdownButtonFormField<String>(
                  initialValue: styleId,
                  decoration: const InputDecoration(labelText: '画师串或混合风格串'),
                  items: [
                    const DropdownMenuItem(value: '', child: Text('不用画风串')),
                    for (final e in styles)
                      DropdownMenuItem(
                        value: e.id,
                        child: Text(e.name, overflow: TextOverflow.ellipsis),
                      ),
                  ],
                  isExpanded: true,
                  onChanged: busy || image != null
                      ? null
                      : (v) => setState(() => chosen = v),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: scene,
                  enabled: !busy && image == null,
                  maxLines: 3,
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(
                    labelText: '场景与动作',
                    border: OutlineInputBorder(),
                  ),
                ),
                DropdownButtonFormField<String>(
                  key: ValueKey(action),
                  initialValue: action,
                  decoration: const InputDecoration(labelText: '动作预设'),
                  isExpanded: true,
                  items: [
                    for (final a in actions)
                      DropdownMenuItem(value: a, child: Text(a)),
                  ],
                  onChanged: busy || image != null
                      ? null
                      : (v) => selectAction(v!),
                ),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    icon: const Icon(Icons.shuffle),
                    label: const Text('随机动作'),
                    onPressed: busy || image != null
                        ? null
                        : () => selectAction(
                            actions.where((v) => v != action).toList()[Random()
                                .nextInt(actions.length - 1)],
                          ),
                  ),
                ),
                if (!animal)
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('加强正面全身构图'),
                    value: front,
                    onChanged: busy || image != null
                        ? null
                        : (v) => setState(() => front = v),
                  ),
                Text(
                  valid
                      ? '$model · 832 × 1216 · 1 张 · 预计 $cost Anlas${balance == null ? '' : ' · 余额 $balance'}'
                      : '请选择支持角色栏的 NAI 画风或模型。',
                ),
                if (busy) ...[
                  const SizedBox(height: 12),
                  LinearProgressIndicator(
                    value:
                        progress != null &&
                            progress.step > 0 &&
                            progress.total > 0
                        ? progress.step / progress.total
                        : null,
                  ),
                  Text(progress?.note ?? '正在绘制…'),
                ],
                if (error != null)
                  Text(
                    error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                if (image != null) Image.memory(image!, height: 210),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: busy
                ? (job == null
                      ? null
                      : () => ref
                            .read(generationProvider.notifier)
                            .cancelJob(job!))
                : () => Navigator.pop(context),
            child: Text(busy ? '停止绘制' : '关闭'),
          ),
          if (image != null)
            TextButton(
              onPressed: () => setState(() => image = null),
              child: const Text('重新调整'),
            ),
          if (image != null)
            FilledButton.icon(
              onPressed: () => Navigator.pop(context, image),
              icon: const Icon(Icons.check),
              label: const Text('使用这张立绘'),
            )
          else
            FilledButton.icon(
              onPressed:
                  busy ||
                      !valid ||
                      scene.text.trim().isEmpty ||
                      library.isLoading
                  ? null
                  : () async {
                      setState(() {
                        busy = true;
                        error = null;
                      });
                      try {
                        final outcome = await ref
                            .read(generationProvider.notifier)
                            .generateThumbnail(
                              using: ocPortraitRequest(
                                widget.form,
                                style,
                                scene.text,
                                front,
                                canvas,
                              ),

                              onJob: (id) {
                                if (mounted) setState(() => job = id);
                              },
                              onThumbnail: (bytes) => image = bytes,
                            );
                        if (mounted && image == null) {
                          error = outcome == GenOutcome.cancelled
                              ? '已停止，原立绘未改变'
                              : ref.read(generationProvider).error ??
                                    ref.read(genNoticeProvider) ??
                                    '未收到图片，请检查生成渠道。';
                        }
                      } catch (e) {
                        error = e.toString();
                      } finally {
                        if (mounted) {
                          setState(() {
                            busy = false;
                            job = null;
                          });
                        }
                      }
                    },
              icon: const Icon(Icons.auto_awesome),
              label: const Text('开始绘制'),
            ),
        ],
      ),
    );
  }
}

// Action lists and framing phrases from Aaalice (AAALICE-LICENSE.txt).
const ocThumbnailDefaultStyle = '混合立绘串1';
const ocThumbnailStandingPositive =
    'standing upright, eye-level view, flat perspective, feet visible';
const ocThumbnailStandingNegative =
    'from above, from below, high angle, low angle, fisheye, foreshortening, '
    'extreme perspective, leaning forward, bent over, out of frame, '
    'cropped legs, cropped feet, upper body, close-up';

const ocThumbnailActions = [
  'waving, smile',
  'hand on own head, smile',
  'beckoning, smile',
  'hand on own chest, smile',
  'hands on hips, smile',
  'hands clasped, head tilt',
  'fist up, smile',
  'double v, smile',
  'hand on own cheek, head tilt',
  'clenched hands, smile',
  'arms behind back, smile',
  'v, smile',
  'hand on hip, head tilt',
  'outstretched arms, smile',
  'finger heart, smile',
  'hand on own chin, head tilt',
  'salute, smile',
  'index finger raised, head tilt',
  'own hands together, smile',
  'arms crossed, smile',
];
const ocThumbnailAnimalActions = [
  'sitting, head tilt',
  'lying down, paws up',
  'stretching, tail up',
  'one paw raised, looking at viewer',
  'crouching, playful',
  'head tilt, paw up',
  'tail wagging, happy',
  'curled tail, head tilt',
  'front paws together, happy',
  'looking up, tail wagging',
  'lying on stomach, front paws together',
  'sitting, paw up',
  'play bow, tail wagging',
  'eyes closed, happy',
  'head tilt, ears perked up',
  'curled up, happy',
  'front paw waving, happy',
  'sitting, curled tail',
  'ears perked up, paw up',
  'head tilt, mouth open',
];
