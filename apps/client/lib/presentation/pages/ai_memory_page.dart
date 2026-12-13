import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../ai/agent/agent_memory.dart';
import '../../l10n/l10n.dart';
import '../ai_providers.dart';
import '../design/ledgerly_theme.dart';
import '../providers.dart';
import '../widgets/ledgerly_layout.dart';

class AiMemoryPage extends ConsumerStatefulWidget {
  const AiMemoryPage({super.key});

  @override
  ConsumerState<AiMemoryPage> createState() => _AiMemoryPageState();
}

class _AiMemoryPageState extends ConsumerState<AiMemoryPage> {
  AiMemoryStatus? _status;
  var _busy = false;

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
      ref.invalidate(aiMemoriesProvider);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('$error')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = l10nOf(context);
    final async = ref.watch(aiMemoriesProvider);
    return Scaffold(
      appBar: AppBar(
        title: const Text('记忆中心'),
        actions: [
          IconButton(
            key: const Key('ai-memory-clear-book'),
            tooltip: '清空当前账本记忆',
            onPressed: _busy ? null : () => _confirmClear(),
            icon: const Icon(Icons.delete_sweep_outlined),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: LedgerlyContent(
          slivers: [
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
              sliver: SliverToBoxAdapter(
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'AI 只注入允许的偏好，不保存完整流水、密钥或附件原文。',
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                    ),
                    const SizedBox(width: 12),
                    DropdownButton<AiMemoryStatus?>(
                      key: const Key('ai-memory-status-filter'),
                      value: _status,
                      onChanged: (value) => setState(() => _status = value),
                      items: [
                        const DropdownMenuItem<AiMemoryStatus?>(
                          value: null,
                          child: Text('全部'),
                        ),
                        for (final status in AiMemoryStatus.values)
                          DropdownMenuItem<AiMemoryStatus?>(
                            value: status,
                            child: Text(_statusLabel(status)),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            async.when(
              loading: () => const SliverFillRemaining(
                child: Center(child: CircularProgressIndicator()),
              ),
              error: (error, _) => SliverFillRemaining(
                child: Center(child: Text('$error')),
              ),
              data: (all) {
                final memories = [
                  for (final memory in all)
                    if (_status == null || memory.status == _status) memory,
                ];
                if (memories.isEmpty) {
                  return SliverFillRemaining(
                    child: Center(
                      child: Text(
                        '还没有长期记忆。可以在对话中说“记住以后…”。',
                        style: Theme.of(context).textTheme.bodyLarge,
                      ),
                    ),
                  );
                }
                return SliverPadding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
                  sliver: SliverList.separated(
                    itemCount: memories.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 8),
                    itemBuilder: (context, index) => _memoryCard(
                      context,
                      memories[index],
                      l10n,
                    ),
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _memoryCard(
    BuildContext context,
    AiMemory memory,
    AppLocalizations l10n,
  ) {
    final color = switch (memory.status) {
      AiMemoryStatus.active => LedgerlyColors.brand,
      AiMemoryStatus.candidate => LedgerlyColors.warning,
      AiMemoryStatus.rejected ||
      AiMemoryStatus.expired ||
      AiMemoryStatus.revoked =>
        Theme.of(context).disabledColor,
    };
    return Card(
      key: Key('ai-memory-${memory.id}'),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(_memoryIcon(memory.kind), color: color),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    memory.displayText,
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ),
                _pill(
                  context,
                  _statusLabel(memory.status),
                  color,
                ),
              ],
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 12,
              runSpacing: 4,
              children: [
                Text(
                  '范围：${_scopeLabel(memory.scope)}',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                Text(
                  '类型：${_kindLabel(memory.kind)}',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                Text(
                  '置信度：${(memory.confidence * 100).round()}%',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                if (memory.lastUsedAt != null)
                  Text(
                    '最近使用：${_dateLabel(memory.lastUsedAt!)}',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [
                if (memory.status == AiMemoryStatus.candidate)
                  FilledButton.tonalIcon(
                    key: Key('ai-memory-activate-${memory.id}'),
                    onPressed: _busy
                        ? null
                        : () => _run(
                              () => ref
                                  .read(aiMemoryStoreProvider)
                                  .activate(memory.id),
                            ),
                    icon: const Icon(Icons.check, size: 16),
                    label: const Text('确认启用'),
                  ),
                if (memory.status == AiMemoryStatus.candidate)
                  OutlinedButton(
                    key: Key('ai-memory-reject-${memory.id}'),
                    onPressed: _busy
                        ? null
                        : () => _run(
                              () => ref
                                  .read(aiMemoryStoreProvider)
                                  .reject(memory.id),
                            ),
                    child: const Text('拒绝'),
                  ),
                if (memory.status == AiMemoryStatus.active)
                  OutlinedButton(
                    key: Key('ai-memory-revoke-${memory.id}'),
                    onPressed: _busy
                        ? null
                        : () => _run(
                              () => ref
                                  .read(aiMemoryStoreProvider)
                                  .revoke(memory.id),
                            ),
                    child: const Text('停用'),
                  ),
                if (memory.status == AiMemoryStatus.candidate ||
                    memory.status == AiMemoryStatus.active)
                  OutlinedButton(
                    key: Key('ai-memory-edit-${memory.id}'),
                    onPressed: _busy ? null : () => _editMemory(memory),
                    child: const Text('编辑'),
                  ),
                if (memory.status != AiMemoryStatus.revoked)
                  TextButton(
                    key: Key('ai-memory-delete-${memory.id}'),
                    onPressed: _busy ? null : () => _confirmRevoke(memory),
                    child: Text(l10n.delete),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _pill(BuildContext context, String text, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(
        text,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(color: color),
      ),
    );
  }

  Future<void> _confirmClear() async {
    final bookId = ref.read(selectedBookIdProvider);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('清空当前账本记忆？'),
        content: const Text('只会删除当前账本的偏好和对话记忆，不影响流水、预算和同步数据。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(l10nOf(context).cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(l10nOf(context).confirm),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await _run(
      () => ref.read(aiMemoryStoreProvider).clearBook(bookId),
    );
  }

  Future<void> _confirmRevoke(AiMemory memory) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('删除这条记忆？'),
        content: Text(memory.displayText),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(l10nOf(context).cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(l10nOf(context).delete),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await _run(
      () => ref.read(aiMemoryStoreProvider).revoke(memory.id),
    );
  }

  Future<void> _editMemory(AiMemory memory) async {
    final controller = TextEditingController(text: memory.displayText);
    final text = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('编辑记忆'),
        content: TextField(
          key: const Key('ai-memory-edit-text'),
          controller: controller,
          autofocus: true,
          minLines: 1,
          maxLines: 4,
          decoration: const InputDecoration(
            labelText: '记忆内容',
            helperText: '不包含密钥、完整卡号、身份证号或附件原文。',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(l10nOf(context).cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text.trim()),
            child: Text(l10nOf(context).save),
          ),
        ],
      ),
    );
    controller.dispose();
    if (text == null || text.isEmpty || text == memory.displayText) return;
    await _run(
      () => ref.read(aiMemoryStoreProvider).update(
            id: memory.id,
            key: memory.key,
            value: memory.value,
            displayText: text,
          ),
    );
  }

  static String _scopeLabel(AiMemoryScope scope) => switch (scope) {
        AiMemoryScope.conversation => '当前对话',
        AiMemoryScope.book => '当前账本',
        AiMemoryScope.user => '所有账本',
      };

  static String _kindLabel(AiMemoryKind kind) => switch (kind) {
        AiMemoryKind.accountAlias => '账户别名',
        AiMemoryKind.categoryPreference => '分类偏好',
        AiMemoryKind.merchantRule => '商户规则',
        AiMemoryKind.datePreference => '日期习惯',
        AiMemoryKind.budgetPreference => '预算口径',
        AiMemoryKind.writingPreference => '语言与格式',
        AiMemoryKind.safetyPreference => '安全偏好',
        AiMemoryKind.conversationSummary => '会话摘要',
      };

  static String _statusLabel(AiMemoryStatus status) => switch (status) {
        AiMemoryStatus.candidate => '待确认',
        AiMemoryStatus.active => '已启用',
        AiMemoryStatus.rejected => '已拒绝',
        AiMemoryStatus.expired => '已过期',
        AiMemoryStatus.revoked => '已撤销',
      };

  static String _dateLabel(DateTime value) {
    final local = value.toLocal();
    return '${local.year}-${local.month.toString().padLeft(2, '0')}-'
        '${local.day.toString().padLeft(2, '0')}';
  }
}

IconData _memoryIcon(AiMemoryKind kind) => switch (kind) {
      AiMemoryKind.accountAlias => Icons.account_balance_wallet_outlined,
      AiMemoryKind.categoryPreference => Icons.category_outlined,
      AiMemoryKind.merchantRule => Icons.storefront_outlined,
      AiMemoryKind.datePreference => Icons.event_outlined,
      AiMemoryKind.budgetPreference => Icons.flag_outlined,
      AiMemoryKind.writingPreference => Icons.translate_rounded,
      AiMemoryKind.safetyPreference => Icons.shield_outlined,
      AiMemoryKind.conversationSummary => Icons.chat_outlined,
    };
