/// 处置一份提议的那一排按钮:导入 / 生成 / 撤销。
///
/// 两处用:最后一份提议的气泡里、结果条下面(见 `assistant_page` 的 `_ai`),每一份的
/// 详情弹层底部也有 —— 两处必须是同一排按钮,复制一份迟早漂。
///
/// 宽栏三键同排。窄栏把已导入和撤销放在首行，生成按钮单独放在下一行。
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../l10n/l10n.dart';
import '../../../core/net/anlas_provider.dart';
import '../../../core/platform/desktop.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/ui/ai_automation_notice.dart';
import '../../generate/cost.dart';
import '../../generate/gen_modules.dart';
import '../../generate/generate_state.dart';
import '../../generate/vibe_encoder.dart';
import '../../generate/widgets/generation_cost_pill.dart';
import '../../generate/widgets/common.dart'
    show confirmDialog, dropFocusSoon, hintSnack;
import '../assistant_models.dart';
import '../assistant_state.dart';

class ProposalActions extends ConsumerWidget {
  const ProposalActions({
    super.key,
    required this.msg,
    this.onDone,
    this.dense = false,
  });

  final AssistantMsg msg;

  /// 按完之后要做的事。弹层里传「关掉自己」—— 导入/撤销都会改掉弹层正在显示的
  /// 那份差异,留在原地看着一份已经不成立的对比只会让人怀疑是不是没生效。
  final VoidCallback? onDone;

  /// 包在气泡里的那一排:按钮矮一点、边距收一点,「撤销」不带图标。
  final bool dense;

  /// 还没落到创作页(从没导入过,或者导入后又撤销了)。
  bool get _live => msg.change == null || msg.change!.undone;

  void _import(BuildContext context, WidgetRef ref) {
    final n = ref.read(assistantProvider.notifier);
    if (!n.applyProposal(msg.id)) return;
    final trunc = n.proposalCharTruncation(msg.id);
    if (trunc.dropped > 0) {
      hintSnack(
        context,
        context.l10n.modelCharCapTruncated(trunc.cap, trunc.dropped),
        icon: Icons.info_outline,
      );
    } else {
      hintSnack(context, context.l10n.writtenToCreate, icon: Icons.check);
    }
    onDone?.call();
  }

  Future<void> _undo(BuildContext context, WidgetRef ref) async {
    final n = ref.read(assistantProvider.notifier);
    if (n.undo(msg.id)) {
      onDone?.call();
      return;
    }
    // 不一致 = 用户在导入之后自己又改过。直接恢复会把他那些改动一起吃掉,
    // 所以这里必须拦一下 —— 整套流程里唯一需要确认的地方。
    final ok = await confirmDialog(
      context,
      title: context.l10n.undoImportQ,
      message: context.l10n.undoImportBody,
      confirmLabel: context.l10n.undoAnyway,
    );
    // 对话框一关焦点会还给输入框、把键盘顶出来,而用户点的是卡上的按钮
    dropFocusSoon();
    if (!ok || !context.mounted) return;
    n.undo(msg.id, force: true);
    hintSnack(context, context.l10n.undone, icon: Icons.undo);
    onDone?.call();
  }

  Future<void> _generate(BuildContext context, WidgetRef ref) async {
    if (!await confirmAiAutomation(context) || !context.mounted) return;
    // 走 notifier 那条唯一入口:要不要切去图库、出完的图挂不挂回对话,
    // 都由那边按设置定 —— 这里再判一遍迟早和自动生成那条漂开。
    unawaited(ref.read(assistantProvider.notifier).generateFrom(msg.id));
    onDone?.call();
  }

  /// 这一版要花多少点。与吸底栏那颗按钮同一套算法(含 Vibe 编码费单列),
  /// 免得同一份状态在两处报出两个数。助手不产重绘,所以不走 inpaint 那条公式。
  Widget _costPill(WidgetRef ref) {
    // 面板保持展开时也跟随画布的计价参数，输入提示词无需重算。
    ref.watch(
      generateProvider.select(
        (s) => (s.params, s.vibes, s.charRefs, s.img2img),
      ),
    );
    ref.watch(genModulesProvider);
    final sent = ref.read(assistantProvider.notifier).previewSendState(msg.id);
    if (sent == null) return const SizedBox.shrink();
    final isOpus = ref.watch(generationOpusProvider);
    final v5Charged = ref.watch(v5ChargedProvider);
    final fee = ref.watch(vibeEncodeFeeProvider(vibeEncodeFeeKey(sent))).value;
    return GenerationCostPill(
      model: sent.params.model,
      cost:
          estimateCost(sent, isOpus: isOpus, v5Charged: v5Charged) + (fee ?? 0),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = context.scheme;
    final height = dense ? 36.0 : 40.0;
    final compact = dense && ref.watch(desktopModeProvider);
    final target = compact ? MaterialTapTargetSize.shrinkWrap : null;
    final undoStyle = TextButton.styleFrom(
      minimumSize: Size(0, height),
      tapTargetSize: target,
      padding: dense ? const EdgeInsets.symmetric(horizontal: 10) : null,
      foregroundColor: scheme.onSurfaceVariant,
    );
    final importButton = FilledButton.tonalIcon(
      onPressed: _live ? () => _import(context, ref) : null,
      icon: Icon(_live ? Icons.download : Icons.check, size: 17),
      label: Text(_live ? context.l10n.importLabel : context.l10n.imported),
      style: FilledButton.styleFrom(
        minimumSize: Size(0, height),
        tapTargetSize: target,
        padding: EdgeInsets.symmetric(
          horizontal: compact ? 8 : (dense ? 12 : 14),
        ),
      ),
    );
    final generateButton = FilledButton(
      onPressed: () => _generate(context, ref),
      style: FilledButton.styleFrom(
        minimumSize: Size(0, height),
        tapTargetSize: target,
        padding: EdgeInsets.fromLTRB(compact ? 6 : (dense ? 10 : 12), 0, 8, 0),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.play_arrow, size: 17),
          const SizedBox(width: 4),
          Flexible(child: Text(context.l10n.generate)),
          const SizedBox(width: 7),
          _costPill(ref),
        ],
      ),
    );
    if (_live) {
      return Wrap(
        spacing: 8,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [importButton, generateButton],
      );
    }
    final undoButton = dense
        ? TextButton(
            onPressed: () => _undo(context, ref),
            style: undoStyle,
            child: Text(context.l10n.undo),
          )
        : TextButton.icon(
            onPressed: () => _undo(context, ref),
            style: undoStyle,
            icon: const Icon(Icons.undo, size: 16),
            label: Text(context.l10n.undo),
          );
    return _ImportedActions(
      children: [importButton, generateButton, undoButton],
    );
  }
}

/// Keep Undo beside the imported status when the three buttons need two rows.
/// The cost pill, localized labels and text scaling all affect their widths.
class _ImportedActions extends Wrap {
  const _ImportedActions({required super.children})
    : super(spacing: 8, runSpacing: 8);

  @override
  RenderWrap createRenderObject(BuildContext context) =>
      _RenderImportedActions(textDirection: Directionality.of(context));
}

class _RenderImportedActions extends RenderWrap {
  _RenderImportedActions({required super.textDirection})
    : super(spacing: 8, runSpacing: 8);

  @override
  Size computeDryLayout(BoxConstraints constraints) =>
      _arrange(constraints, ChildLayoutHelper.dryLayoutChild);

  @override
  void performLayout() {
    size = _arrange(constraints, ChildLayoutHelper.layoutChild, position: true);
  }

  Size _arrange(
    BoxConstraints bounds,
    ChildLayouter measure, {
    bool position = false,
  }) {
    final imported = firstChild!;
    final generate = childAfter(imported)!;
    final undo = lastChild!;
    final loose = BoxConstraints(maxWidth: bounds.maxWidth);
    var importedSize = measure(imported, loose);
    final generateSize = measure(generate, loose);
    var undoSize = measure(undo, loose);
    final total =
        importedSize.width + generateSize.width + undoSize.width + spacing * 2;
    final width = bounds.hasBoundedWidth ? bounds.maxWidth : total;
    final fits = total <= width;
    if (!fits && importedSize.width + spacing + undoSize.width > width) {
      // Large accessibility fonts can require a second line inside either label.
      undoSize = measure(
        undo,
        BoxConstraints(maxWidth: math.min(undoSize.width, width * .45)),
      );
      importedSize = measure(
        imported,
        BoxConstraints(maxWidth: math.max(0, width - spacing - undoSize.width)),
      );
    }
    final pairHeight = math.max(importedSize.height, undoSize.height);
    final rowHeight = fits
        ? math.max(pairHeight, generateSize.height)
        : pairHeight;
    if (position) {
      void place(RenderBox child, Size childSize, double start, double top) {
        final data = child.parentData! as WrapParentData;
        data.offset = Offset(
          textDirection == TextDirection.rtl
              ? width - start - childSize.width
              : start,
          top,
        );
      }

      place(imported, importedSize, 0, (rowHeight - importedSize.height) / 2);
      place(
        undo,
        undoSize,
        width - undoSize.width,
        (rowHeight - undoSize.height) / 2,
      );
      place(
        generate,
        generateSize,
        fits ? importedSize.width + spacing : 0,
        fits ? (rowHeight - generateSize.height) / 2 : rowHeight + runSpacing,
      );
    }
    return bounds.constrain(
      Size(
        width,
        fits ? rowHeight : rowHeight + runSpacing + generateSize.height,
      ),
    );
  }
}
