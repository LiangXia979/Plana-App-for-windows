import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/net/gen_abort.dart';
import '../../../core/ui/timed_notice_dialog.dart';
import '../../../l10n/l10n.dart';
import '../agent_model.dart';
import '../domain/agent_event.dart';
import '../model_catalog.dart';
import '../subscription/agy_account.dart';
import 'catalog_model_picker.dart';
import 'plan_accounts_dialog.dart';

class AgyPanel extends ConsumerStatefulWidget {
  const AgyPanel({super.key});

  @override
  ConsumerState<AgyPanel> createState() => _AgyState();
}

class _AgyState extends ConsumerState<AgyPanel> {
  GenAbort? busy;
  String message = '', usage = '', stage = '';

  @override
  void dispose() {
    busy?.abort();
    super.dispose();
  }

  Future<void> _run(Future<void> Function(GenAbort) action) async {
    if (busy != null) return;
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
        setState(
          () => message = e is AgentFailure
              ? e.message
              : 'Antigravity 连接失败，请检查本机 CLI 和网络。',
        );
      }
    } finally {
      if (mounted) setState(() => busy = null);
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
        usage = '';
      });
    }
  }

  Future<void> _login() async {
    final l = context.l10n;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (_) => TimedNoticeDialog(
        title: agyTitle,
        paragraphs: [l.agyDisclosure, l.agyPrivacy],
        links: {
          l.planTerms: 'https://antigravity.google/terms/',
          l.agyQuota: 'https://antigravity.google/docs/plans/',
        },
        confirmKey: const ValueKey('agy-consent'),
        seconds: ref.read(agyAccountProvider).value?.connected == true ? 0 : 10,
      ),
    );
    if (!mounted || confirmed != true) return;
    await _run((abort) async {
      setState(() {
        stage = l.agyWait;
        usage = '';
      });
      final account = await ref.read(agyAccountProvider.notifier).login(abort);
      if (mounted && !abort.aborted) {
        await ref
            .read(assistantModelPrefProvider.notifier)
            .set(account.key(account.selected.first));
      }
    });
  }

  Future<void> _refresh(GenAbort abort, AgyAccount old) async {
    final catalog = await ref.read(agyClientProvider).catalog(abort: abort);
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
    final snapshot = ref.watch(agyAccountProvider);
    final account = snapshot.value ?? const AgyAccount();
    final connected = account.connected;
    final idle = busy == null && !snapshot.isLoading;
    final selected = account.selectedModels;
    return Card(
      margin: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SubscriptionHeader(
            mark: Image.asset(
              'assets/assistant/providers/gemini.png',
              width: 28,
              height: 28,
            ),
            title: agyTitle,
            badge: l.agyBeta,
            trailing: Tooltip(
              message: account.enabled ? l.disable : l.enable,
              child: Switch(
                key: const ValueKey('agy-enabled'),
                value: account.enabled,
                onChanged: idle && connected
                    ? (v) => _run(
                        (_) => ref.read(agyAccountProvider.notifier).enable(v),
                      )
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
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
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
                              IconButton(
                                key: const ValueKey('agy-logout'),
                                onPressed: idle ? _logout : null,
                                tooltip: l.agySignOut,
                                icon: const Icon(Icons.logout),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Align(
                            alignment: Alignment.centerLeft,
                            child: OutlinedButton.icon(
                              key: const ValueKey('agy-usage'),
                              icon: const Icon(Icons.refresh, size: 16),
                              label: Text(l.planQuotaRefresh),
                              onPressed: !idle || !account.enabled
                                  ? null
                                  : () => _run((abort) async {
                                      setState(() => usage = '');
                                      final result = await ref
                                          .read(agyClientProvider)
                                          .usage(abort: abort);
                                      if (mounted && !abort.aborted) {
                                        setState(() => usage = result);
                                      }
                                    }),
                            ),
                          ),
                          if (usage.isNotEmpty && account.enabled)
                            Padding(
                              padding: const EdgeInsets.only(top: 8),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  SelectableText(usage),
                                  Text(
                                    l.agyCredits,
                                    style: theme.textTheme.bodySmall,
                                  ),
                                ],
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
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
