import 'dart:typed_data';

import '../../core/util/png_meta.dart' show withPngITxt;
import '../../core/util/webp_to_png.dart' show isWebp, withWebpText;
import 'models.dart';
import 'nai_request.dart' show naiModelId;

const kNaiImageModelKey = 'plana:nai-model';

String? naiImageModelName(Object? id) => switch (id) {
  'nai-diffusion-5-full' => 'NovelAI V5 Full',
  'nai-diffusion-5-curated' => 'NovelAI V5 Curated',
  'nai-diffusion-5-full-medium' => 'NovelAI V5 Full Medium',
  _ => null,
};

/// Record the submitted model alongside the provider's original metadata.
Uint8List withPreciseReferenceModel(Uint8List image, GenerateState submitted) {
  if (!isNai5Model(submitted.params.model) ||
      !submitted.usableCharRefs().any((ref) => ref.image != null)) {
    return image;
  }
  final id = naiModelId(
    submitted.params.model,
    effort: submitted.params.naiEffort,
  );
  if (isWebp(image)) return withWebpText(image, kNaiImageModelKey, id);
  try {
    return withPngITxt(image, kNaiImageModelKey, id);
  } on FormatException {
    return image;
  }
}
