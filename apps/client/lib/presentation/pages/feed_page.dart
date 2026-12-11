import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../ai/ai_models.dart';
import '../../ai/chat/chat_models.dart';
import '../../ai/insight_period.dart';
import '../../application/feed_search.dart';
import '../../data/ledger_repository.dart';
import '../../l10n/l10n.dart';
import '../ai_providers.dart';
import '../ai_chat_launcher.dart';
import '../design/ledgerly_theme.dart';
import '../quick_entry.dart';
import '../providers.dart';
import '../widgets/ai_insight_card.dart';
import '../widgets/feed_transaction_list.dart';
import '../widgets/ledgerly_book_switcher.dart';
import '../widgets/ledgerly_finance.dart';
import '../widgets/ledgerly_layout.dart';
import '../widgets/ledgerly_summary_card.dart';
import 'attachments_page.dart';

class FeedPage extends ConsumerStatefulWidget {
  const FeedPage({
    super.key,
    this.initialFrom,
    this.initialTo,
    this.initialCategory,
    this.initialKeyword,
    this.initialKind,
  });

  final String? initialFrom;
  final String? initialTo;
  final String? initialCategory;
  final String? initialKeyword;
  final String? initialKind;

  @override
  ConsumerState<FeedPage> createState() => _FeedPageState();
}

class _FeedPageState extends ConsumerState<FeedPage> {
  late final TextEditingController _searchController;
  var _query = '';
  FeedSourceFilter _sourceFilter = FeedSourceFilter.all;
  String? _filterFrom;
  String? _filterTo;
  String? _filterCategory;
  String? _filterKind;

  @override
  void initState() {
    super.initState();
    _filterFrom = widget.initialFrom;
    _filterTo = widget.initialTo;
    _filterCategory = widget.initialCategory;
    _filterKind = widget.initialKind;
    _query = widget.initialKeyword?.trim() ?? '';
    _searchController = TextEditingController(text: _query);
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant FeedPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    final filterChanged = oldWidget.initialFrom != widget.initialFrom ||
        oldWidget.initialTo != widget.initialTo ||
        oldWidget.initialCategory != widget.initialCategory ||
        oldWidget.initialKind != widget.initialKind;
    final keywordChanged = oldWidget.initialKeyword != widget.initialKeyword;
    if (!filterChanged && !keywordChanged) return;
    setState(() {
      if (filterChanged) {
        _filterFrom = widget.initialFrom;
        _filterTo = widget.initialTo;
        _filterCategory = widget.initialCategory;
        _filterKind = widget.initialKind;
      }
      if (keywordChanged) {
        _query = widget.initialKeyword?.trim() ?? '';
        _searchController.text = _query;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = l10nOf(context);
    final month = ref.watch(selectedMonthProvider);
    final transactions = _hasExternalFilter
        ? ref.watch(transactionListProvider)
        : ref.watch(monthTransactionsProvider);
    final summary = ref.watch(
      filteredMonthlyLedgerSummaryProvider(_sourceFilter),
    );
    final now = DateTime.now();
    final isCurrentMonth = month.year == now.year && month.month == now.month;
    final configured =
        ref.watch(aiSettingsControllerProvider).settings.isConfigured;
    return Scaffold(
      floatingActionButton: FloatingActionButton.small(
        key: const Key('feed-ai-chat-entry'),
        tooltip: l10n.aiChatTitle,
        heroTag: 'feed-ai-chat',
        onPressed: () => _openChat(context, month),
        child: const Icon(Icons.auto_awesome, size: 20),
      ),
      body: SafeArea(
        child: LedgerlyContent(
          bottomPadding: 88,
          slivers: [
            SliverToBoxAdapter(
              child: LedgerlyPageHeader(
                title: l10n.allTransactions,
                subtitleWidget: const LedgerlyBookSwitcher(),
              ),
            ),
            SliverToBoxAdapter(
              child: LedgerlyMonthPicker(
                month: month,
                onPrevious: () => _changeMonth(ref, month, -1),
                onNext: () => _changeMonth(ref, month, 1),
              ),
            ),
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
              sliver: SliverToBoxAdapter(
                child: TextField(
                  key: const Key('feed-search'),
                  controller: _searchController,
                  onChanged: (value) => setState(() => _query = value),
                  decoration: InputDecoration(
                    prefixIcon: const Icon(Icons.search),
                    hintText: l10n.searchTransactionsHint,
                  ),
                ),
              ),
            ),
            if (_hasExternalFilter)
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                sliver: SliverToBoxAdapter(
                  child: _FeedFilterBanner(
                    from: _filterFrom,
                    to: _filterTo,
                    category: _filterCategory,
                    kind: _filterKind,
                    onClear: _clearExternalFilter,
                  ),
                ),
              ),
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
              sliver: SliverToBoxAdapter(
                child: _SourceFilterChips(
                  filter: _sourceFilter,
                  onChanged: (next) => setState(() => _sourceFilter = next),
                ),
              ),
            ),
            summary.when(
              skipLoadingOnReload: true,
              data: (totals) => SliverPadding(
                padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
                sliver: SliverToBoxAdapter(
                  child: LedgerlySummaryCard(
                    title: _summaryTitle(l10n),
                    balanceMinor: totals.balanceMinor,
                    incomeMinor: totals.incomeMinor,
                    expenseMinor: totals.expenseMinor,
                  ),
                ),
              ),
              loading: () => const _FeedLoading(),
              error: (error, _) => _FeedError(error: error),
            ),
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
              sliver: SliverToBoxAdapter(
                child: LedgerlySection(
                  padding: EdgeInsets.zero,
                  child: ListTile(
                    key: const Key('feed-monthly-insight-entry'),
                    dense: true,
                    visualDensity: VisualDensity.compact,
                    leading: const Icon(Icons.auto_awesome_outlined),
                    title: Text(l10n.monthlyInsightEntryTitle),
                    subtitle: Text(l10n.monthlyInsightEntrySubtitle),
                    trailing: const Icon(Icons.chevron_right, size: 20),
                    onTap: () => context.go('/reports'),
                  ),
                ),
              ),
            ),
            transactions.when(
              skipLoadingOnReload: true,
              data: (items) {
                final filtered = filterFeedTransactions(
                  items,
                  _query,
                  l10n,
                  sourceFilter: _sourceFilter,
                ).where(_matchesExternalFilter).toList();
                final searching =
                    _query.trim().isNotEmpty || _hasExternalFilter;
                return FeedTransactionList(
                  transactions: filtered,
                  expandAll: searching,
                  emptyTitle: _emptyTitle(l10n, searching),
                  emptyMessage: _emptyMessage(l10n, searching),
                  dayInsight: (day) => _DayAiInsight(day: day),
                  showDayInsightBadge: (day) => _dayHasReadyInsight(ref, day),
                  orphanTodayInsight:
                      isCurrentMonth && configured && !searching,
                  onOpen: (transaction) =>
                      openQuickEntry(context, transaction: transaction),
                  onDelete: (transaction) =>
                      _deleteTransaction(ref, transaction.id),
                  onAttach: (transaction) => showTransactionAttachmentsSheet(
                    context: context,
                    ref: ref,
                    transaction: transaction,
                  ),
                  onAskAi: (transaction) => _openChat(
                    context,
                    month,
                    initialPrompt: _aiModifyPrompt(l10n, transaction),
                  ),
                );
              },
              loading: () => const _FeedLoading(),
              error: (error, _) => _FeedError(error: error),
            ),
          ],
        ),
      ),
    );
  }

  String _summaryTitle(AppLocalizations l10n) {
    return switch (_sourceFilter) {
      FeedSourceFilter.all => l10n.feedMonthlySummaryAll,
      FeedSourceFilter.autoLedger => l10n.feedMonthlySummaryAuto,
      FeedSourceFilter.manual => l10n.feedMonthlySummaryManual,
    };
  }

  String _emptyTitle(AppLocalizations l10n, bool searching) {
    if (searching) return l10n.noSearchResults;
    return switch (_sourceFilter) {
      FeedSourceFilter.all => l10n.emptyMonthTitle,
      FeedSourceFilter.autoLedger => l10n.feedMonthlySummaryAuto,
      FeedSourceFilter.manual => l10n.feedMonthlySummaryManual,
    };
  }

  String? _emptyMessage(AppLocalizations l10n, bool searching) {
    if (searching) return l10n.noSearchResultsMessage;
    return l10n.emptyMonthMessage;
  }

  void _changeMonth(WidgetRef ref, DateTime month, int offset) {
    ref.read(selectedMonthProvider.notifier).state = DateTime(
      month.year,
      month.month + offset,
    );
  }

  void _openChat(
    BuildContext context,
    DateTime month, {
    String? initialPrompt,
  }) {
    final l10n = l10nOf(context);
    openAiChat(
      context,
      pageContext: ChatPageContext(
        source: ChatEntrySource.feed,
        periodStart: DateTime(month.year, month.month),
        periodEnd: DateTime(month.year, month.month + 1, 0),
        periodLabel: l10n.monthPickerLabel(month.year, month.month),
      ),
      initialPrompt: initialPrompt,
    );
  }

  String _aiModifyPrompt(
    AppLocalizations l10n,
    TransactionSummary transaction,
  ) {
    final local = transaction.occurredAt.toLocal();
    final description = transaction.description?.trim() ?? '';
    return l10n.aiModifyTransactionPrompt(
      l10n.fullDateLabel(local.year, local.month, local.day),
      description.isNotEmpty
          ? (description.length <= 80
              ? description
              : '${description.substring(0, 80)}…')
          : localizedLedgerName(l10n, transaction.categoryName),
      formatDisplayMinor(transaction.amountMinor),
      localizedLedgerName(l10n, transaction.categoryName),
      localizedLedgerName(l10n, transaction.accountName),
    );
  }

  bool get _hasExternalFilter =>
      _filterFrom != null ||
      _filterTo != null ||
      _filterCategory != null ||
      _filterKind != null;

  bool _matchesExternalFilter(TransactionSummary transaction) {
    final local = transaction.occurredAt.toLocal();
    final day = DateTime(local.year, local.month, local.day);
    final from = _parseDate(_filterFrom);
    final to = _parseDate(_filterTo);
    if (from != null && day.isBefore(from)) return false;
    if (to != null && day.isAfter(to)) return false;
    if (_filterCategory != null) {
      final haystack = [
        transaction.categoryName ?? '',
        localizedLedgerName(l10nOf(context), transaction.categoryName),
      ].join(' ').toLowerCase();
      if (!haystack.contains(_filterCategory!.toLowerCase())) return false;
    }
    if (_filterKind != null &&
        transaction.kind.name != _filterKind!.toLowerCase()) {
      return false;
    }
    return true;
  }

  DateTime? _parseDate(String? value) {
    if (value == null || value.isEmpty) return null;
    final parsed = DateTime.tryParse(value);
    if (parsed == null) return null;
    return DateTime(parsed.year, parsed.month, parsed.day);
  }

  void _clearExternalFilter() {
    setState(() {
      _filterFrom = null;
      _filterTo = null;
      _filterCategory = null;
      _filterKind = null;
    });
  }

  Future<void> _deleteTransaction(WidgetRef ref, String id) async {
    await ref.read(ledgerAppServiceProvider).deleteTransaction(id);
    invalidateLedgerViews(ref);
    ref.invalidate(todayAiInsightProvider);
    ref.invalidate(monthDailyAiInsightsProvider);
    ref.invalidate(selectedMonthAiInsightProvider);
  }
}

class _SourceFilterChips extends StatelessWidget {
  const _SourceFilterChips({required this.filter, required this.onChanged});

  final FeedSourceFilter filter;
  final ValueChanged<FeedSourceFilter> onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = l10nOf(context);
    return SegmentedButton<FeedSourceFilter>(
      key: const Key('feed-source-filter'),
      showSelectedIcon: false,
      segments: [
        ButtonSegment(
          value: FeedSourceFilter.all,
          label: Text(l10n.feedSourceFilterAll),
          icon: const Icon(Icons.list_alt_rounded, size: 16),
        ),
        ButtonSegment(
          value: FeedSourceFilter.autoLedger,
          label: Text(l10n.feedSourceFilterAuto),
          icon: const Icon(Icons.bolt_rounded, size: 16),
        ),
        ButtonSegment(
          value: FeedSourceFilter.manual,
          label: Text(l10n.feedSourceFilterManual),
          icon: const Icon(Icons.edit_outlined, size: 16),
        ),
      ],
      selected: {filter},
      onSelectionChanged: (selection) {
        if (selection.isEmpty) return;
        onChanged(selection.first);
      },
    );
  }
}

class _DayAiInsight extends ConsumerWidget {
  const _DayAiInsight({required this.day});

  final DateTime day;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final period = InsightPeriod.daily(day);
    final today = DateUtils.dateOnly(DateTime.now());
    final isToday = DateUtils.isSameDay(day, today);
    final views = ref.watch(monthDailyAiInsightsProvider);
    return views.when(
      skipLoadingOnReload: true,
      data: (items) {
        final view = items[period.key];
        if (view == null) return const SizedBox.shrink();
        if (view.status == AiInsightStatus.unconfigured && !isToday) {
          return const SizedBox.shrink();
        }
        return AiInsightCard(
          view: view,
          embedded: true,
          busy: isInsightGenerating(ref, period),
          onConfigure: () => context.go('/settings/ai'),
          onGenerate:
              view.canGenerate ? () => regenerateAiInsight(ref, period) : null,
          onFollowUp: () => openAiChat(
            context,
            pageContext: insightChatContext(view),
            initialPrompt: l10nOf(context).aiChatQuickReport,
          ),
        );
      },
      loading: () {
        if (!isToday) return const SizedBox.shrink();
        return AiInsightCard(
          view: AiInsightView(
            status: AiInsightStatus.empty,
            kind: InsightKind.daily,
            periodKey: period.key,
            periodLabel: period.label,
          ),
          embedded: true,
          busy: true,
        );
      },
      error: (error, _) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
        child: Text(l10nOf(context).insightLoadFailed('$error')),
      ),
    );
  }
}

bool _dayHasReadyInsight(WidgetRef ref, DateTime day) {
  final views = ref.watch(monthDailyAiInsightsProvider).asData?.value;
  final view = views?[InsightPeriod.daily(day).key];
  return view?.status == AiInsightStatus.ready;
}

class _FeedFilterBanner extends StatelessWidget {
  const _FeedFilterBanner({
    required this.from,
    required this.to,
    required this.category,
    required this.kind,
    required this.onClear,
  });

  final String? from;
  final String? to;
  final String? category;
  final String? kind;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    final l10n = l10nOf(context);
    final values = [
      if (from != null) from!,
      if (to != null) to!,
      if (category != null) category!,
      if (kind != null) kind!,
    ];
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 6, 6, 6),
      decoration: BoxDecoration(
        color: LedgerlyColors.actionSurface,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: LedgerlyColors.action),
      ),
      child: Row(
        children: [
          const Icon(
            Icons.filter_list,
            size: 18,
            color: LedgerlyColors.actionStrong,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              '${l10n.aiChatActiveFilter} · ${values.join(' · ')}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
          TextButton(
            onPressed: onClear,
            child: Text(l10n.aiChatClearFilter),
          ),
        ],
      ),
    );
  }
}

class _FeedError extends StatelessWidget {
  const _FeedError({required this.error});

  final Object error;

  @override
  Widget build(BuildContext context) {
    return SliverToBoxAdapter(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Center(child: Text(l10nOf(context).feedLoadFailed('$error'))),
      ),
    );
  }
}

class _FeedLoading extends StatelessWidget {
  const _FeedLoading();

  @override
  Widget build(BuildContext context) {
    return const SliverToBoxAdapter(
      child: SizedBox(
        height: 220,
        child: Center(child: CircularProgressIndicator()),
      ),
    );
  }
}
