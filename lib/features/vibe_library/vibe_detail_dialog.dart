import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

import '../../l10n/l10n.dart';

class VibeDetailDialog extends StatelessWidget {
  const VibeDetailDialog({
    super.key,
    required this.preview,
    required this.header,
    required this.parameters,
    required this.actions,
  });

  final Widget preview;
  final Widget header;
  final Widget parameters;
  final Widget actions;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final scale = math.max(
      1.0,
      MediaQuery.textScalerOf(context).scale(14) / 14,
    );
    final divider = Divider(
      height: 1,
      thickness: 1,
      color: scheme.outlineVariant,
    );
    final mediaPane = ColoredBox(
      color: Theme.of(context).scaffoldBackgroundColor,
      child: Padding(padding: const EdgeInsets.all(16), child: preview),
    );
    final fields = Padding(
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 18),
      child: parameters,
    );
    return BackdropFilter(
      filter: ImageFilter.blur(sigmaX: 2, sigmaY: 2),
      child: Dialog(
        constraints: const BoxConstraints(maxWidth: 790),
        insetPadding: const EdgeInsets.all(16),
        clipBehavior: Clip.antiAlias,
        backgroundColor: scheme.surfaceContainerLowest,
        surfaceTintColor: Colors.transparent,
        elevation: 16,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(color: scheme.outlineVariant),
        ),
        child: Semantics(
          namesRoute: true,
          label: context.l10n.detailsAndParams,
          child: LayoutBuilder(
            builder: (context, bounds) {
              final twoColumns = bounds.maxWidth >= 660 * scale;
              final scroll = SingleChildScrollView(
                primary: false,
                child: twoColumns
                    ? fields
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          SizedBox(height: 220, child: mediaPane),
                          divider,
                          fields,
                        ],
                      ),
              );
              final info = Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 12, 12, 10),
                    child: header,
                  ),
                  divider,
                  Expanded(child: scroll),
                  divider,
                  ColoredBox(
                    color: scheme.surfaceContainerLow,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 9,
                      ),
                      child: actions,
                    ),
                  ),
                ],
              );
              return SizedBox(
                width: double.infinity,
                height: math.min(
                  bounds.maxHeight,
                  (twoColumns ? 408 : 600) * scale,
                ),
                child: twoColumns
                    ? Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Expanded(flex: 2, child: mediaPane),
                          VerticalDivider(
                            width: 1,
                            thickness: 1,
                            color: scheme.outlineVariant,
                          ),
                          Expanded(flex: 3, child: info),
                        ],
                      )
                    : info,
              );
            },
          ),
        ),
      ),
    );
  }
}
