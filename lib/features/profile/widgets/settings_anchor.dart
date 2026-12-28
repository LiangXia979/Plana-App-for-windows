import 'package:flutter/material.dart';

/// Stable destinations shared by the desktop search index and the settings rows.
enum SettingId {
  streamGen,
  straightAlpha,
  retryOn429,
  promptSections,
  foldLibraryImports,
  foldImageImports,
  foldAfterInspirationSave,
  modules,
  saveFormat,
  saveMeta,
  trashDays,
  collectSaved,
  tempNewCanvas,
  tempExitPolicy,
  tempExitAction,
  tempInitHistory,
  galleryGroupLayout,
  galleryDragFeel,
  language,
  themeMode,
  themeColor,
  textScale,
  pageAlign,
  showAssistant,
  showTools,
  collapsiblePrompts,
  compactSizePresets,
  showQuickInspiration,
  textCategories,
  blockEditorPlace,
  completionPlace,
  studioCompletionPlace,
  studioOpenMode,
  codexHoverPreview,
  inspirationCatBar,
  inspirationTagMatch,
  blocklist,
  workshopAnim,
  compressQuality,
  retryDelay,
  retryCount,
}

/// These short pages build all rows so search can reveal a destination that
/// has never been scrolled into the viewport.
class SettingsList extends StatelessWidget {
  const SettingsList({
    super.key,
    required this.children,
    required this.padding,
  });

  final List<Widget> children;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    padding: padding,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    ),
  );
}

/// The revision lets a second search reveal the same row again, even when
/// its section's nested Navigator is already open.
class SettingsReveal extends InheritedWidget {
  const SettingsReveal({
    super.key,
    required this.target,
    required this.revision,
    required super.child,
  });

  final SettingId? target;
  final int revision;

  @override
  bool updateShouldNotify(SettingsReveal oldWidget) =>
      revision != oldWidget.revision || target != oldWidget.target;
}

class SettingAnchor extends StatefulWidget {
  const SettingAnchor(this.id, {super.key, required this.child});

  final SettingId id;
  final Widget child;

  @override
  State<SettingAnchor> createState() => _SettingAnchorState();
}

class _SettingAnchorState extends State<SettingAnchor>
    with SingleTickerProviderStateMixin {
  late final _flash = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1600),
    value: 1,
  );
  int? _revision;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final request = context
        .dependOnInheritedWidgetOfExactType<SettingsReveal>();
    if (request == null || request.target != widget.id) {
      if (_revision != null) _flash.stop();
      _revision = null;
      return;
    }
    if (_revision == request.revision) return;
    _revision = request.revision;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _revision != request.revision) return;
      Scrollable.ensureVisible(context, alignment: .5);
      _flash.forward(from: 0);
    });
  }

  @override
  void dispose() {
    _flash.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final primary = Theme.of(context).colorScheme.primary;
    return AnimatedBuilder(
      animation: _flash,
      child: widget.child,
      builder: (context, child) {
        final opacity = _revision == null
            ? 0.0
            : 1 - _flash.value * _flash.value;
        return DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: BoxDecoration(
            color: primary.withValues(alpha: .12 * opacity),
            border: BorderDirectional(
              start: BorderSide(
                width: 3,
                color: primary.withValues(alpha: opacity),
              ),
            ),
          ),
          child: child,
        );
      },
    );
  }
}
