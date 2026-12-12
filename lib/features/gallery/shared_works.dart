import 'dart:io';

import 'package:path/path.dart' as p;

import '../../core/store/desktop_output_location.dart';
import '../../core/util/image_ops.dart';
import '../generate/char_position.dart';
import '../generate/models.dart';
import '../import/image_metadata.dart';
import 'models.dart';

/// Same visible image formats as the other launcher's local gallery. Incomplete
/// files, hidden caches and directory links do not become works.
Future<Map<String, (File, String)>> listSharedWorks(Directory root) async {
  final files = <String, (File, String)>{};
  final pending = [root];
  while (pending.isNotEmpty) {
    final directory = pending.removeLast();
    await for (final entry in directory.list(followLinks: false)) {
      if (p.basename(entry.path).startsWith('.')) continue;
      if (entry is Directory) {
        pending.add(entry);
      } else if (entry is File &&
          const {
            '.png',
            '.jpg',
            '.jpeg',
            '.webp',
          }.contains(p.extension(entry.path).toLowerCase())) {
        final stat = await entry.stat();
        if (stat.type == FileSystemEntityType.file) {
          files[outputPathKey(entry.path)] = (entry, sharedFileStamp(stat));
        }
      }
    }
  }
  return files;
}

String sharedFileStamp(FileStat stat) =>
    '${stat.size}/${stat.modified.microsecondsSinceEpoch}';

Future<ResultImage> readSharedWork(File file, String id) async {
  final bytes = await file.readAsBytes();
  final (width, height) = imageSizeOf(bytes) ?? await decodeImageSize(bytes);
  final meta = await extractImageMetadata(bytes);
  final date = p.basename(file.parent.path);
  final time = RegExp(
    r'^(\d\d)-(\d\d)-(\d\d)-(\d+)',
  ).firstMatch(p.basename(file.path));
  final generated = time == null
      ? null
      : DateTime.tryParse('${date}T${time[1]}:${time[2]}:${time[3]}');
  final seed =
      int.tryParse(meta?.seed ?? '') ?? int.tryParse(time?[4] ?? '') ?? 0;
  GenerateState? input;
  if (meta != null && meta.isNovelAI) {
    final base = GenerateState.initial();
    input = base.copyWith(
      prompt: meta.prompt,
      negativePrompt: meta.negativePrompt,
      promptPresetId: 'none',
      characters: [
        for (final (i, actor) in meta.characters.indexed)
          CharacterPrompt(
            id: 'char_${i + 1}',
            name: '角色 ${i + 1}',
            positive: actor.prompt,
            negative: actor.uc ?? '',
            position: positionOfCenter(actor.centerX, actor.centerY),
          ),
      ],
      params: base.params.copyWith(
        model: naiModelFromMetadata(meta.source),
        width: width,
        height: height,
        seed: meta.seed,
        steps: int.tryParse(meta.steps ?? ''),
        cfg: double.tryParse(meta.scale ?? ''),
        cfgRescale: double.tryParse(meta.cfgRescale ?? ''),
        sampler: metadataSamplers[meta.sampler],
        noiseSchedule: meta.noiseSchedule,
        varietyPlus: meta.varietyPlus,
        useCoords: meta.useCoords,
      ),
    );
  }
  return ResultImage(
    id: id,
    width: width,
    height: height,
    seed: seed,
    createdAt: (generated ?? await file.lastModified()).millisecondsSinceEpoch,
    input: input,
  );
}
