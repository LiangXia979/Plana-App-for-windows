part of 'drive_vault_dialog.dart';

class _VaultField extends StatefulWidget {
  const _VaultField({
    super.key,
    required this.controller,
    required this.label,
    required this.enabled,
    required this.onChanged,
    this.hint,
    this.badge,
  });
  final TextEditingController controller;
  final String label;
  final String? hint, badge;
  final bool enabled;
  final ValueChanged<String> onChanged;

  @override
  State<_VaultField> createState() => _VaultFieldState();
}

class _VaultFieldState extends State<_VaultField> {
  bool _visible = false;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), c = theme.colorScheme, l = context.l10n;
    final shape = OutlineInputBorder(
      borderRadius: BorderRadius.circular(10),
      borderSide: BorderSide(color: c.outlineVariant),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: ExcludeSemantics(
                child: Text(
                  widget.label,
                  style: theme.textTheme.labelLarge?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
            if (widget.badge != null)
              DecoratedBox(
                decoration: BoxDecoration(
                  color: c.primary.withValues(alpha: .09),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 7,
                    vertical: 1,
                  ),
                  child: Text(widget.badge!, style: theme.textTheme.labelSmall),
                ),
              ),
          ],
        ),
        const SizedBox(height: 5),
        Semantics(
          label: widget.label,
          child: TextField(
            controller: widget.controller,
            enabled: widget.enabled,
            obscureText: !_visible,
            autocorrect: false,
            enableSuggestions: false,
            enableIMEPersonalizedLearning: false,
            onChanged: widget.onChanged,
            decoration: InputDecoration(
              hintText: widget.hint,
              hintStyle: theme.textTheme.bodySmall?.copyWith(
                color: c.onSurfaceVariant,
              ),
              filled: true,
              fillColor: c.surfaceContainerLowest,
              isDense: true,
              border: shape,
              enabledBorder: shape,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 12,
                vertical: 12,
              ),
              suffixIcon: TextButton(
                onPressed: widget.enabled
                    ? () => setState(() => _visible = !_visible)
                    : null,
                child: Text(_visible ? l.hide : l.show),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _VaultSection extends StatelessWidget {
  const _VaultSection({
    required this.number,
    required this.title,
    required this.children,
  });
  final int number;
  final String title;
  final List<Widget> children;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), c = theme.colorScheme;
    return BackupPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              CircleAvatar(
                radius: 11,
                backgroundColor: c.primaryContainer,
                foregroundColor: c.onPrimaryContainer,
                child: Text(
                  '$number',
                  style: theme.textTheme.labelMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  title,
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          for (final child in children) ...[const SizedBox(height: 10), child],
        ],
      ),
    );
  }
}

class _RecoveryFileTile extends StatelessWidget {
  const _RecoveryFileTile({required this.name, required this.onTap});
  final String? name;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), c = theme.colorScheme, l = context.l10n;
    return CustomPaint(
      foregroundPainter: DashedBorderPainter(c.primary.withValues(alpha: .55)),
      child: Material(
        color: c.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(14),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(
              children: [
                Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    color: c.primary.withValues(alpha: .08),
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: Icon(
                    name == null
                        ? Icons.folder_open_outlined
                        : Icons.description_outlined,
                    color: c.primary,
                    size: 19,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        name ?? l.vaultChooseFile,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        l.vaultRecoveryFileHint,
                        style: theme.textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 6),
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: c.primary.withValues(alpha: .08),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 4,
                    ),
                    child: Text(
                      l.desktopBrowse,
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: c.primary,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
