import '../../l10n/l10n.dart';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gal/gal.dart';
import 'package:image/image.dart' as img;

import '../../core/net/anlas_provider.dart';
import '../../core/platform/desktop.dart';
import '../../core/store/atomic_file.dart';
import '../../core/ui/settings_scaffold.dart';
import '../../core/net/backend_client.dart';
import '../../core/net/remote_image.dart';
import '../../core/theme/app_theme.dart';
import '../generate/widgets/common.dart' show hintSnack;
import 'stats_providers.dart';
import 'ledger_page.dart';
import 'gpu_bills_page.dart';
import 'stats_widgets.dart';

/// 钱包二级页(Bot):余额 + 一本流水 + 充值入口。
///
/// 2026-10-18 起服务端把原来的两本账 ——「NAI 账单」(中转按月出账)和
/// 「算力账单」(租卡 / 视频由管理员手动结算)—— 并成了一个钱包:每人一个余额,
/// 消费成功就实时扣、可以扣成负数,充值由管理员登记。所以这页没有账期、
/// 结算日、支付状态,只有余额和流水。
class WalletPage extends ConsumerWidget {
  const WalletPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final account = ref.watch(walletAccountScopeProvider);
    final scope = account.asData?.value;
    if (scope == null) {
      return SettingsScaffold(
        appBar: AppBar(title: Text(l10nNow.desktopWallet)),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            const SettingsPageHeader(),
            if (account.isLoading)
              const Center(child: CircularProgressIndicator())
            else
              StatsCard(
                child: Text(
                  l10nNow.desktopAuthorizeABotAccountToViewYourWallet,
                ),
              ),
          ],
        ),
      );
    }
    final summary = ref.watch(walletSummaryProvider);
    if (summary.asData != null && summary.asData!.value == null) {
      return SettingsScaffold(
        appBar: AppBar(title: Text(l10nNow.desktopBilling)),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            const SettingsPageHeader(),
            Text(l10nNow.desktopThisBackendUsesSeparateNovelAIAndComputeBills),
            ListTile(
              title: Text(l10nNow.desktopNovelAIBill),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const LedgerPage(bot: true, range: 'month'),
                ),
              ),
            ),
            ListTile(
              title: Text(l10nNow.desktopComputeBill),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => const GpuBillsPage()),
              ),
            ),
          ],
        ),
      );
    }
    // 会话或后端改变时销毁旧流水状态，旧分页回包不能混进新账户。
    return _WalletView(key: ValueKey(scope), scope: scope);
  }
}

class _WalletView extends ConsumerStatefulWidget {
  const _WalletView({super.key, required this.scope});
  final BotFinanceScope scope;
  @override
  ConsumerState<_WalletView> createState() => _WalletPageState();
}

class _WalletPageState extends ConsumerState<_WalletView> {
  /// 每页笔数。一张中转图就是一笔,50 笔大约两三屏。
  static const _kPage = 50;

  final _scroll = ScrollController();

  String _kind = 'all';
  List<WalletEntry> _items = const [];

  /// 下一页游标;null = 到底了。
  String? _cursor;

  /// 第一页回来过没有(成功失败都算)—— 分清「还在拉」和「真的没有」。
  bool _loaded = false;
  bool _loading = false;

  /// 上一次请求失败了。续页失败后不再跟着滚动自动重试(滚一下就发一次),
  /// 改由列表尾的按钮手点。
  bool _failed = false;

  /// 发号作废:换筛选 / 下拉刷新时自增,慢一拍回来的旧请求对不上号就整个丢掉,
  /// 不然旧筛选的那一页会混进新列表里。
  int _seq = 0;
  final _seenCursors = <String>{};
  bool _incomplete = false;
  bool _refreshing = false;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    // 放到首帧之后:_load 一上来就 setState
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _load(reset: true);
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_failed && _scroll.position.extentAfter < 400) _load(reset: false);
  }

  /// 拉一页。[reset] = 从第一页重来(进页、换筛选、下拉刷新),否则续下一页。
  Future<void> _load({required bool reset}) async {
    if (!reset && (_loading || _cursor == null)) return;
    final seq = ++_seq;
    // 游标属于产出它的那个筛选:续页用发请求那一刻的快照
    final kind = _kind;
    final cursor = reset ? null : _cursor;
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      final page = await widget.scope.client.walletLedger(
        widget.scope.sessionId,
        limit: _kPage,
        cursor: cursor,
        kind: kind,
      );
      if (!mounted || seq != _seq) return;
      setState(() {
        if (reset) {
          _seenCursors.clear();
          _incomplete = false;
        }
        if (cursor != null) _seenCursors.add(cursor);
        final entries = {
          for (final item in reset ? <WalletEntry>[] : _items) item.id: item,
        };
        for (final item in page.items) {
          entries.putIfAbsent(item.id, () => item);
        }
        _items = entries.values.toList();
        final next = page.nextCursor;
        _incomplete =
            next != null && (page.items.isEmpty || _seenCursors.contains(next));
        _cursor = _incomplete ? null : next;
        _loading = false;
        _loaded = true;
      });
      _fillIfShort();
    } catch (_) {
      if (!mounted || seq != _seq) return;
      setState(() {
        _loading = false;
        _loaded = true;
        _failed = true;
      });
    }
  }

  /// 一页没铺满一屏(平板,或筛出来的笔数少)时滚动监听不会触发,
  /// 每页落地后补判一次,有下一页就接着翻。
  void _fillIfShort() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      if (_scroll.position.extentAfter < 400) _load(reset: false);
    });
  }

  void _setKind(String kind) {
    if (kind == _kind) return;
    setState(() {
      _kind = kind;
      _items = const [];
      _cursor = null;
      _loaded = false;
    });
    _load(reset: true);
  }

  /// 下拉刷新:余额和流水一起重拉。旧列表留到新的一页回来再换,不闪空。
  Future<void> _refresh() async {
    if (_refreshing) return;
    setState(() => _refreshing = true);
    final summary = ref.read(walletSummaryProvider.notifier).refresh();
    await Future.wait([summary, _load(reset: true)]);
    if (mounted) setState(() => _refreshing = false);
  }

  void _showTopUp() {
    if (ref.read(desktopModeProvider)) {
      showDialog<void>(
        context: context,
        builder: (_) => Dialog(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: _TopUpSheet(scope: widget.scope, desktop: true),
          ),
        ),
      );
    } else {
      showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        builder: (_) => _TopUpSheet(scope: widget.scope),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final desktop = ref.watch(desktopModeProvider);
    final summary = ref.watch(walletSummaryProvider);
    final w = summary.asData?.value;
    final cats = [
      for (final c in w?.categories ?? const <WalletCategory>[])
        if (c.amountFen > 0) c,
    ];
    final balance = _BalanceCard(summary: summary, onTopUp: _showTopUp);
    final spending = cats.isEmpty
        ? null
        : _CategoryCard(categories: cats, owing: w!.owing);
    final l = context.l10n;
    return SettingsScaffold(
      appBar: AppBar(
        title: Text(l.desktopWallet),
        actions: [
          if (desktop)
            Tooltip(
              message: l.desktopRefreshWallet,
              child: OutlinedButton.icon(
                onPressed: _refreshing ? null : _refresh,
                icon: _refreshing
                    ? const SizedBox.square(
                        dimension: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.refresh, size: 18),
                label: Text(l.refresh),
              ),
            )
          else
            IconButton(
              tooltip: l.desktopRefreshWallet,
              onPressed: _refreshing ? null : _refresh,
              icon: const Icon(Icons.refresh),
            ),
        ],
      ),
      body: LayoutBuilder(
        builder: (context, box) {
          final scale = (MediaQuery.textScalerOf(context).scale(14) / 14).clamp(
            1.0,
            double.infinity,
          );
          if (desktop &&
              box.maxWidth >= 920 * scale &&
              box.maxHeight >= 400 * scale) {
            return _desktopBody(balance, spending, w, scale);
          }
          return _stackedBody(
            balance,
            spending,
            w,
            table: desktop && box.maxWidth >= 630 * scale,
          );
        },
      ),
    );
  }

  Widget _desktopBody(
    Widget balance,
    Widget? spending,
    WalletSummary? summary,
    double scale,
  ) {
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: 1280 * scale),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 14, 24, 22),
          child: Column(
            children: [
              const SettingsPageHeader(),
              Expanded(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SizedBox(
                      width: 336 * scale,
                      child: ListView(
                        primary: false,
                        children: [
                          balance,
                          if (spending != null) ...[
                            const SizedBox(height: 14),
                            spending,
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: StatsCard(
                        key: const ValueKey('wallet-ledger'),
                        padding: const EdgeInsets.fromLTRB(18, 14, 18, 8),
                        child: Column(
                          children: [
                            _listHeader(context),
                            const _WalletTableRow(),
                            Expanded(
                              child: CustomScrollView(
                                controller: _scroll,
                                slivers: _entries(summary, table: true),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _stackedBody(
    Widget balance,
    Widget? spending,
    WalletSummary? summary, {
    required bool table,
  }) {
    return RefreshIndicator(
      onRefresh: _refresh,
      child: CustomScrollView(
        controller: _scroll,
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(14, 0, 14, 10),
            sliver: SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const SettingsPageHeader(),
                  const SizedBox(height: 8),
                  balance,
                  if (spending != null) ...[
                    const SizedBox(height: 10),
                    spending,
                  ],
                ],
              ),
            ),
          ),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(14, 0, 14, 24),
            sliver: DecoratedSliver(
              decoration: BoxDecoration(
                color: context.scheme.surfaceContainerLow,
                borderRadius: BorderRadius.circular(16),
              ),
              sliver: SliverPadding(
                padding: const EdgeInsets.fromLTRB(14, 12, 14, 6),
                sliver: SliverMainAxisGroup(
                  slivers: [
                    SliverToBoxAdapter(child: _listHeader(context)),
                    if (table)
                      const SliverToBoxAdapter(child: _WalletTableRow()),
                    ..._entries(summary, table: table),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  // 两种布局共用筛选状态、滚动控制器和按需构建的流水行。
  List<Widget> _entries(WalletSummary? summary, {required bool table}) => [
    if (_loaded && _items.isNotEmpty) ...[
      SliverList.builder(
        itemCount: _items.length,
        itemBuilder: (_, i) => table
            ? _WalletTableRow(entry: _items[i])
            : WalletEntryRow(entry: _items[i]),
      ),
      SliverToBoxAdapter(child: _listFooter(context, summary)),
    ] else
      SliverToBoxAdapter(child: _listState(context)),
  ];

  Widget _listHeader(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: OverflowBar(
      alignment: MainAxisAlignment.spaceBetween,
      spacing: 10,
      overflowSpacing: 8,
      children: [
        Text(
          context.l10n.desktopTransactions,
          style: context.texts.titleMedium!.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
        SegmentedButton<String>(
          showSelectedIcon: false,
          style: SegmentedButton.styleFrom(
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            minimumSize: const Size(0, 32),
            padding: const EdgeInsets.symmetric(horizontal: 12),
            textStyle: context.texts.labelMedium,
          ),
          segments: [
            ButtonSegment(value: 'all', label: Text(context.l10n.all)),
            ButtonSegment(
              value: 'charge',
              label: Text(context.l10n.walletCharge),
            ),
            ButtonSegment(
              value: 'credit',
              label: Text(context.l10n.desktopTopUp),
            ),
          ],
          selected: {_kind},
          onSelectionChanged: (selection) => _setKind(selection.single),
        ),
      ],
    ),
  );

  /// 列表还没有行时那一块:骨架 / 拉不到 / 真的没有。
  Widget _listState(BuildContext context) {
    final scheme = context.scheme;
    // 失败后点重试的那一趟也走骨架,别先闪一下「还没有流水」
    if (!_loaded || _loading) {
      // 骨架行与 LedgerRow 等高(图标 30 + 上下各 7),数据到位不跳版
      return Column(
        children: [
          for (var i = 0; i < 4; i++)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 7),
              child: Row(
                children: [
                  SkeletonBox(width: 30, height: 30, radius: 9),
                  SizedBox(width: 10),
                  Expanded(child: SkeletonBox(width: 120, height: 12)),
                ],
              ),
            ),
        ],
      );
    }
    final hint = context.texts.bodySmall!.copyWith(color: scheme.outline);
    if (_failed) {
      return Row(
        children: [
          Expanded(
            child: Text(
              l10nNow.desktopTransactionsAreTemporarilyUnavailable,
              style: hint,
            ),
          ),
          TextButton(
            onPressed: () => _load(reset: true),
            child: Text(l10nNow.retry),
          ),
        ],
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Text(switch (_kind) {
        'charge' => context.l10n.walletNoCharges,
        'credit' => context.l10n.walletNoTopUps,
        _ => context.l10n.walletNoEntries,
      }, style: hint),
    );
  }

  /// 列表尾:加载中转圈;续页失败给重试;还有下一页给个手点入口(列表短到
  /// 滚不动时的退路);到底了说一声,顺带写上流水从哪天开始。
  Widget _listFooter(BuildContext context, WalletSummary? summary) {
    final scheme = context.scheme;
    if (_loading) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 12),
        child: Center(
          child: SizedBox(
            width: 22,
            height: 22,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
        ),
      );
    }
    if (_failed || _cursor != null) {
      return Center(
        child: TextButton(
          // 没有游标还失败了,只能是下拉刷新那一趟没成 —— 那就从第一页重来
          onPressed: () => _load(reset: _cursor == null),
          child: Text(
            _failed
                ? context.l10n.walletLoadRetry
                : context.l10n.desktopLoadMore,
          ),
        ),
      );
    }
    if (_incomplete) {
      return Padding(
        padding: EdgeInsets.symmetric(vertical: 12),
        child: Text(l10nNow.desktopMoreTransactionsCouldNotBeLoadedRefreshTo),
      );
    }
    final from = summary?.startFrom ?? '';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Text(
        from.isEmpty
            ? context.l10n.walletEnd
            : context.l10n.walletEndFrom(from),
        textAlign: TextAlign.center,
        style: context.texts.labelSmall!.copyWith(color: scheme.outline),
      ),
    );
  }
}

/// 余额卡:大号余额 + 充值入口,下接累计扣款 / 充值,有在跑的租卡再补一行。
class _BalanceCard extends StatelessWidget {
  const _BalanceCard({required this.summary, required this.onTopUp});

  final AsyncValue<WalletSummary?> summary;
  final VoidCallback onTopUp;

  @override
  Widget build(BuildContext context) {
    final scheme = context.scheme;
    final w = summary.asData?.value;
    final loading = summary.isLoading && w == null;
    final owing = w?.owing ?? false;
    final big = mono(
      context,
      size: 30,
      weight: FontWeight.w700,
      color: owing ? scheme.error : null,
    );
    final btnStyle = FilledButton.styleFrom(
      visualDensity: VisualDensity.compact,
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      padding: const EdgeInsets.symmetric(horizontal: 14),
    );
    const btnIcon = Icon(Icons.qr_code_2, size: 16);
    final btnLabel = Text(context.l10n.desktopTopUp);

    return StatsCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(
                Icons.account_balance_wallet_outlined,
                size: 15,
                color: scheme.onSurfaceVariant,
              ),
              const SizedBox(width: 6),
              Text(
                l10nNow.desktopBalance,
                style: context.texts.bodyMedium!.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              const Spacer(),
              // 欠着钱时换成实心按钮:这时候充值是这页最要紧的事
              if (owing)
                FilledButton.icon(
                  onPressed: w == null ? null : onTopUp,
                  icon: btnIcon,
                  label: btnLabel,
                  style: btnStyle,
                )
              else
                FilledButton.tonalIcon(
                  onPressed: w == null ? null : onTopUp,
                  icon: btnIcon,
                  label: btnLabel,
                  style: btnStyle,
                ),
            ],
          ),
          const SizedBox(height: 6),
          if (loading)
            SkeletonText(sample: '¥000.00', style: big, width: 112)
          else if (w == null)
            Text(
              l10nNow.desktopBalanceTemporarilyUnavailableRefreshToRetry,
              style: context.texts.bodyMedium!.copyWith(color: scheme.outline),
            )
          else
            Wrap(
              spacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(fmtFen(w.balanceFen, sign: false), style: big),
                if (owing) ...[
                  Text(
                    l10nNow.desktopYourBalanceIsNegativeTopItUpTo,
                    style: context.texts.labelMedium!.copyWith(
                      color: scheme.error,
                    ),
                  ),
                ],
              ],
            ),
          const CardDivider(),
          Row(
            children: [
              Expanded(
                child: StatTile(
                  icon: Icons.remove_circle_outline,
                  label: l10nNow.desktopTotalCharges,
                  value: w == null ? null : fmtFen(w.chargedFen, sign: false),
                  loading: loading,
                ),
              ),
              Expanded(
                child: StatTile(
                  icon: Icons.add_circle_outline,
                  label: l10nNow.desktopTotalTopUps,
                  value: w == null ? null : fmtFen(w.creditedFen, sign: false),
                  loading: loading,
                ),
              ),
            ],
          ),
          // 在跑的租卡关机时才扣,还不在余额里 —— 不提一句,关机那一下余额
          // 突然掉一截,用户会以为扣错了
          if (w != null && w.pendingRentalCount > 0) ...[
            const CardDivider(),
            Row(
              children: [
                Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    color: scheme.primary,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 9),
                Expanded(
                  child: Text(
                    context.l10n.walletRentalPending(
                      w.pendingRentalCount,
                      fmtFen(w.pendingRentalFen, sign: false),
                    ),
                    style: context.texts.bodySmall!.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// 消费构成:扣款按类目汇总,花得多的在前,每类一条占比条;
/// 欠着钱时标题换成「欠费集中在」。
class _CategoryCard extends StatelessWidget {
  const _CategoryCard({required this.categories, required this.owing});

  final List<WalletCategory> categories;
  final bool owing;

  @override
  Widget build(BuildContext context) {
    final scheme = context.scheme;
    final pcts = sharePercents([for (final c in categories) c.amountFen]);
    return StatsCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(
                Icons.pie_chart_outline,
                size: 15,
                color: scheme.onSurfaceVariant,
              ),
              const SizedBox(width: 6),
              Text(
                owing
                    ? context.l10n.walletOwingBreakdown
                    : context.l10n.walletSpending,
                style: context.texts.bodyMedium!.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          for (var i = 0; i < categories.length; i++)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: _CategoryRow(category: categories[i], pct: pcts[i]),
            ),
        ],
      ),
    );
  }
}

/// 一个类目:标题 · 笔数 … 金额 占比,下接占比条。
class _CategoryRow extends StatelessWidget {
  const _CategoryRow({required this.category, required this.pct});

  final WalletCategory category;
  final int pct;

  @override
  Widget build(BuildContext context) {
    final scheme = context.scheme;
    final c = category;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 6,
                children: [
                  Text(
                    c.title.isNotEmpty ? c.title : context.l10n.walletOther,
                    style: context.texts.bodyMedium,
                  ),
                  Text(
                    '${c.count} ${context.l10n.unitTxns}',
                    style: context.texts.labelSmall!.copyWith(
                      color: scheme.outline,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Text(
              fmtFen(c.amountFen, sign: false),
              style: mono(context, size: 13),
            ),
            SizedBox(
              width: MediaQuery.textScalerOf(context).scale(42),
              child: Text(
                '$pct%',
                textAlign: TextAlign.right,
                style: mono(context, size: 12, color: scheme.onSurfaceVariant),
              ),
            ),
          ],
        ),
        const SizedBox(height: 5),
        Container(
          height: 6,
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: scheme.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(3),
          ),
          alignment: Alignment.centerLeft,
          child: FractionallySizedBox(
            // 太小的类目也留一截看得见的条
            widthFactor: (pct < 2 ? 2 : pct) / 100,
            heightFactor: 1,
            child: ColoredBox(
              color: c.kind == 'adjust' ? scheme.error : scheme.primary,
            ),
          ),
        ),
      ],
    );
  }
}

String _entryTitle(BuildContext context, WalletEntry entry) {
  if (entry.title.isNotEmpty) return entry.title;
  return entry.isCredit ? context.l10n.walletCredit : context.l10n.walletCharge;
}

/// 表头和按需加载的明细共用列宽，金额始终右对齐。
class _WalletTableRow extends StatelessWidget {
  const _WalletTableRow({this.entry});
  final WalletEntry? entry;

  @override
  Widget build(BuildContext context) {
    final scheme = context.scheme;
    final l = context.l10n;
    final e = entry;
    final header = e == null;
    final scale = MediaQuery.textScalerOf(context);
    final muted = scheme.onSurfaceVariant;
    final title = e == null ? l.walletItem : _entryTitle(context, e);
    final time = e?.ts.replaceFirst('T', ' ') ?? '';
    final note = e?.note ?? '';
    return Container(
      key: header
          ? const ValueKey('wallet-columns')
          : ValueKey('wallet-entry-${e.id}'),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: header
          ? BoxDecoration(
              color: scheme.surfaceContainer,
              borderRadius: BorderRadius.circular(9),
            )
          : BoxDecoration(
              border: Border(
                bottom: BorderSide(
                  color: scheme.outlineVariant.withValues(alpha: .55),
                ),
              ),
            ),
      child: DefaultTextStyle(
        style: context.texts.labelMedium!.copyWith(color: muted),
        child: Row(
          spacing: 12,
          children: [
            SizedBox(
              width: scale.scale(128),
              child: header
                  ? Text(l.walletTime)
                  : Tooltip(
                      message: time,
                      child: Text(
                        time.isEmpty
                            ? '—'
                            : time.length > 16
                            ? time.substring(0, 16)
                            : time,
                        style: mono(
                          context,
                          size: 13,
                          weight: FontWeight.w400,
                          color: muted,
                        ),
                      ),
                    ),
            ),
            Expanded(
              flex: 4,
              child: header
                  ? Text(title)
                  : Row(
                      children: [
                        Container(
                          width: 28,
                          height: 28,
                          decoration: BoxDecoration(
                            color: e.isCredit
                                ? scheme.primaryContainer
                                : scheme.surfaceContainer,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Icon(
                            WalletEntryRow._iconOf(e.kind),
                            size: 16,
                            color: e.isCredit
                                ? scheme.onPrimaryContainer
                                : muted,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Tooltip(
                            message: title,
                            child: Text(
                              title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: context.texts.bodyMedium,
                            ),
                          ),
                        ),
                      ],
                    ),
            ),
            Expanded(
              flex: 5,
              child: header
                  ? Text(l.walletNote)
                  : Tooltip(
                      message: note,
                      child: Text(
                        note.isEmpty ? '—' : note,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: context.texts.bodySmall!.copyWith(color: muted),
                      ),
                    ),
            ),
            SizedBox(
              width: scale.scale(100),
              child: header
                  ? Text(l.walletAmount, textAlign: TextAlign.end)
                  : FittedBox(
                      alignment: Alignment.centerRight,
                      fit: BoxFit.scaleDown,
                      child: Text(
                        fmtFen(e.amountFen),
                        style: mono(
                          context,
                          size: 14,
                          color: e.isCredit ? scheme.primary : scheme.onSurface,
                        ),
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 一笔钱包流水:图标(按类型)+ 标题 / 时间 · 说明 + 金额。
/// 钱包页和统计里「某一天」的明细共用。
class WalletEntryRow extends StatelessWidget {
  const WalletEntryRow({super.key, required this.entry, this.withDate = true});

  final WalletEntry entry;

  /// 时间带不带日期。同一天的列表里(某日明细)只写时分。
  final bool withDate;

  static IconData _iconOf(String kind) => switch (kind) {
    'nai' => Icons.image_outlined,
    'video' => Icons.movie_outlined,
    'rental' => Icons.developer_board,
    'topup' => Icons.account_balance_wallet_outlined,
    'adjust' => Icons.edit_note,
    _ => Icons.receipt_long_outlined,
  };

  @override
  Widget build(BuildContext context) {
    final scheme = context.scheme;
    final e = entry;
    return LedgerRow(
      icon: _iconOf(e.kind),
      iconColor: e.isCredit ? scheme.tertiary : null,
      title: _entryTitle(context, e),
      sub: [
        withDate ? e.shortTime : e.clock,
        if (e.note.isNotEmpty) e.note,
      ].join(' · '),
      trailing: fmtFen(e.amountFen),
      // 入账用正向色;扣款是常态,用正文色 —— 满屏红字反而看不出哪笔要紧
      trailingColor: e.isCredit ? scheme.tertiary : scheme.onSurface,
    );
  }
}

/// 充值:微信 / 支付宝收款码。转账后由管理员手动入账,App 这边不经手钱。
class _TopUpSheet extends ConsumerStatefulWidget {
  const _TopUpSheet({required this.scope, this.desktop = false});
  final BotFinanceScope scope;
  final bool desktop;

  @override
  ConsumerState<_TopUpSheet> createState() => _TopUpSheetState();
}

class _TopUpSheetState extends ConsumerState<_TopUpSheet> {
  String _type = 'wechat';
  bool _saving = false;

  /// 收款码原图存相册。字节取显示时落下的那份缓存,和屏幕上的是同一张。
  Future<void> _save(String url) async {
    if (_saving) return;
    final type = _type;
    setState(() => _saving = true);
    try {
      if (widget.desktop) {
        final path = await FilePicker.platform.saveFile(
          dialogTitle: '保存收款码',
          fileName: 'plana_payment_qr_$type.png',
          type: FileType.custom,
          allowedExtensions: ['png'],
        );
        if (path == null ||
            !mounted ||
            ref.read(walletAccountScopeProvider).asData?.value !=
                widget.scope) {
          return;
        }
        final bytes = await fetchRemoteImageBytes(url);
        if (!mounted ||
            ref.read(walletAccountScopeProvider).asData?.value !=
                widget.scope) {
          return;
        }
        final decoded = img.decodeImage(bytes);
        if (decoded == null) throw const FormatException('无效的收款码图片');
        await writeBytesAtomic(File(path), img.encodePng(decoded));
        if (mounted) {
          hintSnack(
            context,
            l10nNow.desktopPaymentQRCodeSaved,
            icon: Icons.check_circle_outline,
          );
        }
      } else {
        final ok = await Gal.hasAccess() || await Gal.requestAccess();
        if (!ok) {
          if (mounted) {
            hintSnack(
              context,
              l10nNow.noPhotoPermission,
              icon: Icons.error_outline,
            );
          }
          return;
        }
        final bytes = await fetchRemoteImageBytes(url);
        await Gal.putImageBytes(bytes, name: 'plana_payment_qr_$type');
        if (mounted) {
          hintSnack(
            context,
            l10nNow.savedToPhotos1,
            icon: Icons.check_circle_outline,
          );
        }
      }
    } catch (_) {
      if (mounted) {
        hintSnack(context, l10nNow.saveFailed, icon: Icons.error_outline);
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = context.scheme;
    final scope = ref.watch(walletAccountScopeProvider).asData?.value;
    if (scope != widget.scope) {
      return Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(l10nNow.desktopTheAccountOrBackendHasChangedReopenThe),
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(l10nNow.close),
            ),
          ],
        ),
      );
    }
    final url = widget.scope.client.paymentQrUrl(_type);
    Widget box(Widget child) => Container(
      width: 240,
      height: 240,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(16),
      ),
      child: child,
    );
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(20, widget.desktop ? 12 : 2, 20, 22),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  l10nNow.desktopTopUp,
                  style: context.texts.titleSmall!.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              if (widget.desktop)
                IconButton(
                  tooltip: l10nNow.close,
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close),
                ),
            ],
          ),
          const SizedBox(height: 12),
          SegmentedButton<String>(
            segments: [
              ButtonSegment(
                value: 'wechat',
                label: Text(l10nNow.desktopWeChatPay),
              ),
              ButtonSegment(
                value: 'alipay',
                label: Text(l10nNow.desktopAlipay),
              ),
            ],
            selected: {_type},
            onSelectionChanged: (s) => setState(() => _type = s.first),
            showSelectedIcon: false,
          ),
          const SizedBox(height: 16),
          // 保存按钮跟着码一起出:码加载出来才有,待配置时不出
          Center(
            child: RemoteImage(
              url,
              key: ValueKey(url),
              fit: BoxFit.contain,
              decodeWidth: 240,
              frameBuilder: (context, child, frame, _) => frame == null
                  ? box(
                      const Center(
                        child: SizedBox(
                          width: 22,
                          height: 22,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                      ),
                    )
                  : Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        // 码垫白底:透明底的二维码放在深色主题上扫不出来
                        box(
                          ColoredBox(
                            color: Colors.white,
                            child: Padding(
                              padding: const EdgeInsets.all(12),
                              child: child,
                            ),
                          ),
                        ),
                        const SizedBox(height: 8),
                        TextButton.icon(
                          onPressed: _saving ? null : () => _save(url),
                          icon: const Icon(Icons.download_outlined, size: 18),
                          label: Text(widget.desktop ? '另存收款码' : '保存到相册'),
                        ),
                      ],
                    ),
              errorBuilder: (context, _, _) => box(
                Center(
                  child: Text(
                    l10nNow.desktopPaymentQRCodeNotConfigured,
                    style: context.texts.bodyMedium!.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 10),
          Text(
            l10nNow.desktopScanToTransferThenContactTheAdministratorTo,
            textAlign: TextAlign.center,
            style: context.texts.bodyMedium!.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}
