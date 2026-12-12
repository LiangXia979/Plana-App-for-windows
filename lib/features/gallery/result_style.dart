import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/store/app_stores.dart';
import '../../l10n/l10n.dart';
import '../generate/widgets/common.dart' show hintSnack;
import '../inspiration/save_style.dart';
import 'models.dart';
import 'result_clipboard.dart';

/// 只读右键选中的那张图。旧图可能已卸载快照，没有快照时仍可手填。
Future<void> saveResultStyle(
  BuildContext context,
  WidgetRef ref,
  ResultImage result, {
  Uint8List? loadedBytes,
}) async {
  final store = ref.read(appStoresProvider).gallery;
  final bytes = loadedBytes ?? result.bytes ?? await store.readImage(result.id);
  if (!context.mounted) return;
  if (bytes == null || bytes.isEmpty) {
    hintSnack(context, context.l10n.noPixelData, icon: Icons.error_outline);
    return;
  }
  final input =
      result.input ??
      (result.hasInput ? await store.readInput(result.id) : null);
  if (!context.mounted) return;
  await showSaveStyle(context, bytes: bytes, input: input);
}

enum _Action { saveStyle, copy }

/// 桌面画布、历史缩略图和看图器共用右键菜单，不改变当前选中项。
class ResultImageMenu extends ConsumerWidget {
  const ResultImageMenu({super.key, required this.result, required this.child});

  final ResultImage result;
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) => GestureDetector(
    behavior: HitTestBehavior.opaque,
    onSecondaryTapUp: (event) async {
      final box =
          Navigator.of(context).overlay!.context.findRenderObject()
              as RenderBox;
      final point = box.globalToLocal(event.globalPosition);
      final action = await showMenu<_Action>(
        context: context,
        position: RelativeRect.fromSize(point & Size.zero, box.size),
        items: [
          PopupMenuItem(
            value: _Action.saveStyle,
            child: Text(context.l10n.saveStyle),
          ),
          PopupMenuItem(
            value: _Action.copy,
            child: Text(context.l10n.desktopCopyImage),
          ),
        ],
      );
      if (!context.mounted || action == null) return;
      switch (action) {
        case _Action.saveStyle:
          await saveResultStyle(context, ref, result);
        case _Action.copy:
          await copyResultToClipboard(context, ref, result);
      }
    },
    child: child,
  );
}
