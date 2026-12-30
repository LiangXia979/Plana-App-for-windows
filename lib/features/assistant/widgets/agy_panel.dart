import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/net/gen_abort.dart';
import '../../../core/ui/timed_notice_dialog.dart';
import '../../../l10n/l10n.dart';
import '../agent_model.dart';
import '../assistant_state.dart';
import '../domain/agent_event.dart';
import '../model_catalog.dart';
import '../subscription/agy_account.dart';
import '../subscription/agy_quota.dart';
import '../subscription/agy_quota_monitor.dart';
import 'catalog_model_picker.dart';
import 'plan_accounts_dialog.dart';
import 'subscription_quota_strip.dart';

class AgyPanel extends ConsumerStatefulWidget {
  const AgyPanel({super.key});

  @override
  ConsumerState<AgyPanel> createState() => _AgyState();
}

class _AgyState extends ConsumerState<AgyPanel> {
  GenAbort? busy;
  bool _saving = false;
  bool _cleaning = false;
  String message = '', stage = '';
  VoidCallback? _panelClosed;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _panelClosed = ref.read(agyQuotaMonitorProvider.notifier).panelOpened();
    });
  }

  @override
  void dispose() {
    _panelClosed?.call();
    busy?.abort();
    super.dispose();
  }

  Future<void> _configure({
    bool? enabled,
    bool? temporary,
    bool? images,
  }) async {
    if (busy != null || _saving) return;
    _saving = true;
    try {
      await ref
          .read(agyAccountProvider.notifier)
          .configure(enabled: enabled, temporary: temporary, images: images);
      if (mounted && message.isNotEmpty) setState(() => message = '');
    } catch (_) {
      if (mounted) setState(() => message = '未能保存 Antigravity 设置，请重试。');
    } finally {
      _saving = false;
    }
  }

  Future<void> _run(Future<void> Function(GenAbort) action) async {
    if (busy != null || _saving) return;
    final token = GenAbort();
    setState(() {
      busy = token;
      message = '';
      stage = '';
    });
    try {
      await action(token);
    } catch (e) {
      if (mounted && !token.aborted) {
        setState(() {
          message = e is AgentFailure
              ? e.message
              : 'Antigravity 连接失败，请检查本机 CLI 和网络。';
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          busy = null;
        });
      }
    }
  }

  Future<void> _cleanup(AgyAccount account) async {
    if (_cleaning || _saving || busy != null) return;
    final l = context.l10n;
    final client = ref.read(agyClientProvider);
    setState(() => _cleaning = true);
    String? result;
    try {
      final count = await client.cleanDeleted(
        accountId: account.id,
        liveChats: () {
          if (!mounted ||
              ref.read(agyAccountProvider).value?.id != account.id) {
            throw StateError('Stale account');
          }
          final current = ref.read(assistantProvider);
          return {
            for (final chat in current.history) chat.id,
            ?current.currentMeta?.id,
          };
        },
        confirm: (count) async {
          if (!mounted) return false;
          final ok = await showDialog<bool>(
            context: context,
            builder: (ctx) => AlertDialog(
              constraints: const BoxConstraints(maxWidth: 520),
              scrollable: true,
              title: Text(l.agyCleanupTitle),
              content: Text(l.agyCleanupBody(count)),
              actions: [
                TextButton(
                  autofocus: true,
                  onPressed: () => Navigator.pop(ctx, false),
                  child: Text(l.cancel),
                ),
                FilledButton(
                  key: const ValueKey('agy-cleanup-confirm'),
                  style: FilledButton.styleFrom(
                    backgroundColor: Theme.of(ctx).colorScheme.error,
                    foregroundColor: Theme.of(ctx).colorScheme.onError,
                  ),
                  onPressed: () => Navigator.pop(ctx, true),
                  child: Text(l.agyCleanupAction),
                ),
              ],
            ),
          );
          return ok == true && mounted;
        },
      );
      if (count != null) {
        result = count == 0 ? l.agyCleanupEmpty : l.agyCleanupDone(count);
      }
    } on AgentFailure catch (error) {
      result = error.message;
    } finally {
      if (mounted) setState(() => _cleaning = false);
    }
    if (mounted && result != null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(result)));
    }
  }

  Future<void> _logout() async {
    final l = context.l10n;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l.agySignOut),
        content: Text(l.agySignOutConfirm),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(l.cancel),
          ),
          FilledButton(
            key: const ValueKey('agy-logout-confirm'),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(l.confirm),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      await _run((_) async {
        await ref.read(agyAccountProvider.notifier).disconnect();
      });
    }
  }

  Future<bool?> _usageNotice() {
    final l = context.l10n;
    final connected = ref.read(agyAccountProvider).value?.connected == true;
    return showDialog<bool>(
      context: context,
      builder: (_) => TimedNoticeDialog(
        title: agyTitle,
        paragraphs: [
          if (connected) l.agyBeforeReconnect,
          l.agyDisclosure,
          l.agyPrivacy,
          l.agyAutoUsage,
        ],
        links: {
          l.planTerms: 'https://antigravity.google/terms/',
          l.agyPolicy:
              'https://policies.google.com/terms/generative-ai/use-policy',
          l.agyQuota: 'https://antigravity.google/docs/plans/',
        },
        confirmKey: const ValueKey('agy-consent'),
        seconds: connected ? 0 : 10,
      ),
    );
  }

  Future<void> _login() async {
    final l = context.l10n;
    final confirmed = await _usageNotice();
    if (!mounted || confirmed != true) return;
    ref.read(agyQuotaMonitorProvider.notifier).cancel();
    await _run((abort) async {
      setState(() => stage = l.agyWait);
      final account = await ref.read(agyAccountProvider.notifier).login(abort);
      if (mounted && !abort.aborted) {
        await ref
            .read(assistantModelPrefProvider.notifier)
            .set(account.key(account.selected.first));
      }
    });
  }

  Future<void> _refresh(GenAbort abort, AgyAccount old) async {
    final catalog = await ref
        .read(agyClientProvider)
        .catalog(accountId: old.id, abort: abort);
    if (!mounted || abort.aborted) return;
    final picked = await showCatalogModelPicker(
      context,
      {
        for (final key in catalog.models.keys)
          key: const CatalogModel(
            EndpointModelKind.chat,
            ModelEvidence.provider,
          ),
      },
      old.selected.intersection(catalog.models.keys.toSet()),
      const {},
      false,
      displayNames: catalog.models,
      allowClassification: false,
    );
    if (picked == null || !mounted) return;
    await ref
        .read(agyAccountProvider.notifier)
        .select(old.id, catalog, picked.selected);
    if (!mounted) return;
    final choice = agyChoiceOf(
      ref.read(assistantModelPrefProvider).value ?? '',
    );
    if (choice?.client == old.id && !picked.selected.contains(choice?.model)) {
      await ref
          .read(assistantModelPrefProvider.notifier)
          .set(old.key(picked.selected.firstOrNull ?? ''));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final theme = Theme.of(context);
    final quota = ref.watch(agyQuotaMonitorProvider);
    final monitor = ref.read(agyQuotaMonitorProvider.notifier);
    final snapshot = ref.watch(agyAccountProvider);
    final account = snapshot.value ?? const AgyAccount();
    final connected = account.connected;
    final idle = busy == null && !_cleaning && !snapshot.isLoading;
    final selected = account.selectedModels;
    final limits = quota.windows ?? const <AgyQuotaWindow>[];
    final multipleGroups =
        limits.map((limit) => limit.group).toSet().length > 1;
    String quotaLabel(AgyQuotaWindow limit) {
      final name = switch (limit.period) {
        AgyQuotaPeriod.fiveHours => l.planQuotaFiveHours,
        AgyQuotaPeriod.daily => l.planQuotaDaily,
        AgyQuotaPeriod.weekly => l.planQuotaWeekly,
        AgyQuotaPeriod.monthly => l.planQuotaMonthly,
      };
      if (!multipleGroups || limit.group.isEmpty) return name;
      final group = limit.group.startsWith('#')
          ? '${l.agyOtherGroup} ${limit.group.substring(1)}'
          : limit.group;
      return '$group · $name';
    }

    return Card(
      margin: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SubscriptionHeader(
            mark: const Icon(Icons.terminal_rounded, size: 28),
            title: agyTitle,
            badge: l.agyBeta,
            trailing: Tooltip(
              message: account.enabled ? l.disable : l.enable,
              child: Switch(
                key: const ValueKey('agy-enabled'),
                value: account.enabled,
                onChanged: idle && connected
                    ? (v) => _configure(enabled: v)
                    : null,
              ),
            ),
          ),
          const Divider(height: 1),
          Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(l.agyAccount, style: theme.textTheme.titleMedium),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        FilledButton.icon(
                          key: const ValueKey('agy-login'),
                          onPressed: idle ? _login : null,
                          icon: Icon(
                            connected ? Icons.login : Icons.person_add_alt,
                            size: 18,
                          ),
                          label: Text(connected ? l.planRelogin : l.agyLogin),
                        ),
                        OutlinedButton.icon(
                          key: const ValueKey('agy-models'),
                          onPressed: idle && connected
                              ? () => _run((abort) => _refresh(abort, account))
                              : null,
                          icon: const Icon(Icons.refresh, size: 18),
                          label: Text(l.catalogRefresh),
                        ),
                        OutlinedButton.icon(
                          onPressed: () => openNoticeLink(
                            context,
                            connected
                                ? 'https://antigravity.google/docs/plans/'
                                : agyInstallUrl,
                          ),
                          icon: const Icon(Icons.open_in_new, size: 16),
                          label: Text(connected ? l.agyQuota : l.agyInstall),
                        ),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                if (!connected)
                  Text(l.agyInfo, style: theme.textTheme.bodyMedium)
                else
                  Material(
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                      side: BorderSide(
                        color: account.enabled
                            ? theme.colorScheme.primary
                            : theme.colorScheme.outlineVariant,
                      ),
                    ),
                    color: account.enabled
                        ? theme.colorScheme.primaryContainer.withValues(
                            alpha: 0.28,
                          )
                        : theme.colorScheme.surface,
                    clipBehavior: Clip.antiAlias,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 6,
                          ),
                          child: Row(
                            children: [
                              Icon(
                                account.enabled
                                    ? Icons.check_circle
                                    : Icons.radio_button_unchecked,
                                color: theme.colorScheme.primary,
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  '${account.tier} · ${l.agyStatus}',
                                  style: theme.textTheme.bodyMedium,
                                ),
                              ),
                              if (MediaQuery.sizeOf(context).width >= 1000)
                                TextButton.icon(
                                  key: const ValueKey('agy-cleanup'),
                                  onPressed: idle
                                      ? () => _cleanup(account)
                                      : null,
                                  icon: const Icon(
                                    Icons.cleaning_services_outlined,
                                    size: 17,
                                  ),
                                  label: Text(
                                    _cleaning ? l.agyCleanupWait : l.agyCleanup,
                                  ),
                                )
                              else
                                IconButton(
                                  key: const ValueKey('agy-cleanup'),
                                  onPressed: idle
                                      ? () => _cleanup(account)
                                      : null,
                                  tooltip: _cleaning
                                      ? l.agyCleanupWait
                                      : l.agyCleanup,
                                  icon: const Icon(
                                    Icons.cleaning_services_outlined,
                                    size: 19,
                                  ),
                                ),
                              IconButton(
                                tooltip: '${l.agyAutoUsage}\n${l.agyCredits}',
                                key: const ValueKey('agy-notice'),
                                onPressed: _usageNotice,
                                icon: Icon(
                                  Icons.info_outline,
                                  size: 17,
                                  color: theme.colorScheme.onSurfaceVariant,
                                ),
                              ),
                              const SizedBox(width: 6),
                              IconButton(
                                key: const ValueKey('agy-logout'),
                                onPressed: idle ? _logout : null,
                                tooltip: l.agySignOut,
                                icon: const Icon(Icons.logout),
                              ),
                            ],
                          ),
                        ),
                        const Divider(height: 1),
                        SubscriptionQuotaStrip(
                          embedded: true,
                          refreshKey: const ValueKey('agy-usage'),
                          onCancel: quota.loading ? monitor.cancel : null,
                          onRefresh: idle && account.enabled
                              ? () => monitor.refresh()
                              : null,
                          message:
                              account.enabled &&
                                  !quota.loading &&
                                  quota.windows?.isEmpty == true
                              ? quota.error ?? l.agyQuotaUnavailable
                              : null,
                          windows: [
                            if (account.enabled)
                              for (final limit in limits)
                                (
                                  name: quotaLabel(limit),
                                  remaining: limit.remaining,
                                  resetsAt: limit.resetsAt,
                                ),
                          ],
                        ),
                      ],
                    ),
                  ),
                if (connected) ...[
                  const SizedBox(height: 10),
                  SwitchListTile(
                    key: const ValueKey('agy-temporary'),
                    title: Text(l.agyTemporary),
                    subtitle: Text(l.agyTemporaryHint),
                    contentPadding: EdgeInsets.zero,
                    value: account.allowTemporary,
                    onChanged: idle && account.enabled
                        ? (value) => _configure(temporary: value)
                        : null,
                  ),
                  SwitchListTile(
                    key: const ValueKey('agy-images'),
                    title: Text(l.agyImages),
                    subtitle: Text(l.agyImagesHint),
                    contentPadding: EdgeInsets.zero,
                    value: account.allowImages,
                    onChanged: idle && account.enabled
                        ? (value) => _configure(images: value)
                        : null,
                  ),
                ],
                if (busy != null) ...[
                  const SizedBox(height: 12),
                  const LinearProgressIndicator(),
                  Row(
                    children: [
                      Expanded(child: Text(stage)),
                      TextButton(onPressed: busy!.abort, child: Text(l.cancel)),
                    ],
                  ),
                ],
                if (message.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: SelectableText(
                      message,
                      style: TextStyle(color: theme.colorScheme.error),
                    ),
                  ),
                const SizedBox(height: 16),
                SubscriptionModels(
                  selected: selected,
                  connected: connected,
                  prefix: 'agy',
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
