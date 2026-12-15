import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../ai/agent/agent_policy.dart';
import '../../ai/chat/action_plan.dart';
import '../../ai/chat/turn_intent.dart';
import '../../l10n/l10n.dart';
import '../ai_providers.dart';
import '../design/ledgerly_theme.dart';
import '../providers.dart';

class AiActionPlanCard extends ConsumerStatefulWidget {
  const AiActionPlanCard({
    super.key,
    required this.planId,
    this.onRegenerate,
    this.onSettled,
  });

  final String planId;
  final VoidCallback? onRegenerate;

  /// Called after a confirmation or cancellation is persisted. The page
  /// decides whether a waiting run may continue in the current session.
  final Future<void> Function(AiActionPlan plan)? onSettled;

  @override
  ConsumerState<AiActionPlanCard> createState() => _AiActionPlanCardState();
}

class _AiActionPlanCardState extends ConsumerState<AiActionPlanCard> {
  var _busy = false;

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(aiActionPlanProvider(widget.planId));
    return async.when(
      loading: () => const Card(
        child: Padding(
          padding: EdgeInsets.all(16),
          child: LinearProgressIndicator(minHeight: 2),
        ),
      ),
      error: (error, _) => _messageCard(
        context,
        error.toString(),
        color: Theme.of(context).colorScheme.error,
      ),
      data: (plan) {
        if (plan == null) {
          return _messageCard(
            context,
            L10n.current.aiActionPlanMissing,
            color: Theme.of(context).colorScheme.error,
          );
        }
        return _planCard(context, plan);
      },
    );
  }

  Widget _planCard(BuildContext context, AiActionPlan plan) {
    final l10n = l10nOf(context);
    final terminal = plan.status != AiActionPlanStatus.awaitingConfirmation;
    final statusColor = switch (plan.status) {
      AiActionPlanStatus.applied => Colors.green.shade700,
      AiActionPlanStatus.failed ||
      AiActionPlanStatus.stale ||
      AiActionPlanStatus.expired =>
        Theme.of(context).colorScheme.error,
      _ => LedgerlyColors.warning,
    };
    return Card(
      key: Key('ai-action-plan-${plan.id}'),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(
                  _planIcon(plan.type),
                  color: statusColor,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    l10n.aiActionPlanTitle,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                _statusChip(context, plan.status, statusColor),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              plan.summary,
              style: Theme.of(context).textTheme.bodyLarge,
            ),
            const SizedBox(height: 6),
            Text(
              '风险：${_riskLabel(plan.risk)} · '
              '${plan.undoable ? '可撤销' : '删除后不可自动撤销'}',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: plan.risk == AiRiskLevel.critical
                        ? Theme.of(context).colorScheme.error
                        : LedgerlyColors.muted,
                  ),
            ),
            const SizedBox(height: 8),
            for (var index = 0; index < plan.operations.length; index++) ...[
              if (index > 0) const Divider(height: 20),
              _operation(context, plan, plan.operations[index], index),
            ],
            for (var index = 0;
                index < plan.dataOperations.length;
                index++) ...[
              if (plan.operations.isNotEmpty || index > 0)
                const Divider(height: 20),
              _dataOperation(
                context,
                plan,
                plan.dataOperations[index],
                plan.operations.length + index,
              ),
            ],
            if (plan.errorMessage != null &&
                plan.errorMessage!.trim().isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                plan.errorMessage!,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.error,
                    ),
              ),
            ],
            const SizedBox(height: 10),
            Text(
              plan.status == AiActionPlanStatus.awaitingConfirmation
                  ? l10n.aiActionPlanExpiresAt(
                      l10n.fullDateLabel(
                        plan.expiresAt.toLocal().year,
                        plan.expiresAt.toLocal().month,
                        plan.expiresAt.toLocal().day,
                      ),
                      _timeLabel(plan.expiresAt.toLocal()),
                    )
                  : l10n.aiActionPlanLocalOnly,
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            if (!terminal)
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      key: Key('ai-action-plan-cancel-${plan.id}'),
                      onPressed: _busy ? null : () => _cancel(plan),
                      child: Text(l10n.cancel),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    flex: 2,
                    child: FilledButton.icon(
                      key: Key('ai-action-plan-confirm-${plan.id}'),
                      onPressed: _busy ? null : () => _confirm(plan),
                      icon: _busy
                          ? const SizedBox.square(
                              dimension: 16,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Icon(Icons.check_rounded, size: 18),
                      label: Text(
                        _busy
                            ? l10n.aiActionPlanExecuting
                            : _confirmLabel(plan, l10n),
                      ),
                    ),
                  ),
                ],
              )
            else if (plan.status == AiActionPlanStatus.applied && plan.undoable)
              OutlinedButton.icon(
                key: Key('ai-action-plan-undo-${plan.id}'),
                onPressed: _busy ? null : () => _undo(plan),
                icon: const Icon(Icons.undo_rounded, size: 18),
                label: const Text('撤销这次执行'),
              )
            else if (widget.onRegenerate != null &&
                plan.status != AiActionPlanStatus.applied)
              OutlinedButton.icon(
                onPressed: widget.onRegenerate,
                icon: const Icon(Icons.refresh, size: 18),
                label: Text(l10n.aiActionPlanRegenerate),
              ),
          ],
        ),
      ),
    );
  }

  Widget _operation(
    BuildContext context,
    AiActionPlan plan,
    AiTransactionOperation operation,
    int index,
  ) {
    final l10n = l10nOf(context);
    final local = operation.before.occurredAt.toLocal();
    final title = [
      l10n.fullDateLabel(local.year, local.month, local.day),
      if (operation.before.description?.trim().isNotEmpty == true)
        operation.before.description!.trim()
      else
        localizedLedgerName(l10n, operation.before.categoryName),
      formatPlanAmount(operation.before.amountMinor),
    ].join(' · ');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          l10n.aiActionPlanTarget(index + 1, plan.targetCount, title),
          style: Theme.of(context).textTheme.titleSmall,
        ),
        if (plan.type == AiActionType.deleteTransaction)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              l10n.aiActionPlanDeleteHint,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        for (final change in operation.changes)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              '${_fieldLabel(change.field, l10n)}：'
              '${_changeValue(change.field, change.before, l10n)} → '
              '${_changeValue(change.field, change.after, l10n)}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        if (plan.type == AiActionType.batchUpdateTransaction &&
            plan.status == AiActionPlanStatus.awaitingConfirmation &&
            plan.targetCount > 1)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              key: Key(
                'ai-action-plan-remove-${plan.id}-${operation.transactionId}',
              ),
              onPressed: _busy ? null : () => _removeOperation(plan, operation),
              icon: const Icon(Icons.remove_circle_outline, size: 17),
              label: Text(l10n.aiActionPlanRemoveTarget),
            ),
          ),
      ],
    );
  }

  Widget _statusChip(
    BuildContext context,
    AiActionPlanStatus status,
    Color color,
  ) {
    final l10n = l10nOf(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(
        _statusLabel(status, l10n),
        style: Theme.of(context).textTheme.labelSmall?.copyWith(color: color),
      ),
    );
  }

  Widget _dataOperation(
    BuildContext context,
    AiActionPlan plan,
    AiDataOperation operation,
    int index,
  ) {
    final l10n = l10nOf(context);
    final entityLabel = switch (operation.entity) {
      AiDataEntity.budget => l10n.aiActionEntityBudget,
      AiDataEntity.category => l10n.aiActionEntityCategory,
      AiDataEntity.account => l10n.aiActionEntityAccount,
      AiDataEntity.transaction => l10n.aiActionEntityTransaction,
      AiDataEntity.recurringRule => l10n.aiActionEntityRecurringRule,
      AiDataEntity.merchantRule => l10n.aiActionEntityMerchantRule,
      AiDataEntity.attachment => l10n.aiActionEntityAttachment,
    };
    final mutationLabel = switch (operation.mutation) {
      AiDataMutation.create => l10n.aiActionMutationCreate,
      AiDataMutation.update => l10n.aiActionMutationUpdate,
      AiDataMutation.delete => l10n.aiActionMutationDelete,
      AiDataMutation.archive => '归档',
      AiDataMutation.merge => '合并',
    };
    final title = '$entityLabel · $mutationLabel · ${operation.summary}';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          l10n.aiActionPlanTarget(index + 1, plan.targetCount, title),
          style: Theme.of(context).textTheme.titleSmall,
        ),
        for (final change in operation.changes)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              _dataChangeLabel(change, operation.mutation, l10n),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        if (operation.mutation == AiDataMutation.delete &&
            operation.entity == AiDataEntity.budget)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              l10n.aiActionPlanBudgetDeleteHint,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        if (operation.entity == AiDataEntity.category)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              l10n.aiActionPlanCategoryHint,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        if (operation.entity == AiDataEntity.account)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              l10n.aiActionPlanAccountHint,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
      ],
    );
  }

  String _dataChangeLabel(
    AiDataChange change,
    AiDataMutation mutation,
    AppLocalizations l10n,
  ) {
    final label = switch (change.field) {
      'name' => l10n.aiActionDataFieldName,
      'amount_minor' => l10n.aiActionDataFieldAmount,
      'category_name' => l10n.aiActionDataFieldCategory,
      'parent_name' => l10n.aiActionDataFieldParent,
      'type' => l10n.aiActionDataFieldType,
      'account_name' => l10n.aiActionDataFieldAccount,
      'to_account_name' => l10n.aiActionDataFieldToAccount,
      'description' => l10n.aiActionDataFieldDescription,
      'occurred_at' => l10n.aiActionDataFieldDate,
      'day_of_month' => l10n.aiActionDataFieldDayOfMonth,
      'active' => l10n.aiActionDataFieldActive,
      'needles' => l10n.aiActionDataFieldNeedles,
      'file_name' => l10n.aiActionDataFieldFileName,
      'created_at' => l10n.aiActionDataFieldCreatedAt,
      _ => change.field,
    };
    if (mutation == AiDataMutation.create) {
      return '$label：${change.after}';
    }
    if (mutation == AiDataMutation.delete ||
        mutation == AiDataMutation.archive) {
      return '$label：${change.before}';
    }
    return '$label：${change.before} → ${change.after}';
  }

  Widget _messageCard(
    BuildContext context,
    String message, {
    required Color color,
  }) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Text(message, style: TextStyle(color: color)),
      ),
    );
  }

  Future<void> _confirm(AiActionPlan plan) async {
    if (_busy) return;
    final l10n = L10n.current;
    setState(() => _busy = true);
    var applied = false;
    try {
      if (ref.read(appLockControllerProvider).locked) {
        _showMessage(l10n.aiActionPlanLocked);
        return;
      }
      if (plan.targetCount > 10) {
        final confirmed = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text(l10n.aiActionPlanLargeBatchTitle),
            content: Text(l10n.aiActionPlanLargeBatchBody(plan.targetCount)),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: Text(l10n.cancel),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: Text(l10n.confirm),
              ),
            ],
          ),
        );
        if (confirmed != true) return;
        if (!mounted) return;
      }
      final limits = policyLimitsFromSettings(
        ref.read(aiSettingsControllerProvider).settings.policy,
      );
      if (planRequiresBiometricConfirmation(plan, limits)) {
        final biometric = ref.read(biometricAuthProvider);
        var verified = false;
        try {
          verified = await biometric.isAvailable() &&
              await biometric.authenticate(
                reason: l10n.aiActionPlanBiometricReason,
              );
        } catch (_) {
          verified = false;
        }
        if (!verified) {
          if (mounted) {
            _showMessage(l10n.aiActionPlanBiometricBlocked);
          }
          return;
        }
      }
      if (!mounted) return;
      if (ref.read(appLockControllerProvider).locked) {
        _showMessage(l10n.aiActionPlanLocked);
        return;
      }
      if (plan.id != widget.planId ||
          ref.read(selectedBookIdProvider) != plan.bookId) {
        return;
      }
      await ref.read(aiActionExecutorProvider).confirm(plan.id);
      if (!mounted) return;
      applied = true;
      invalidateLedgerViews(ref);
      ref.invalidate(reportSummaryProvider);
      ref.invalidate(reportTrendProvider);
      ref.invalidate(reportBudgetProvider);
      ref.invalidate(todayAiInsightProvider);
      ref.invalidate(monthDailyAiInsightsProvider);
      ref.invalidate(selectedMonthAiInsightProvider);
    } catch (error) {
      if (mounted) _showMessage(error.toString());
    } finally {
      if (mounted) {
        ref.invalidate(aiActionPlanProvider(plan.id));
        setState(() => _busy = false);
      }
    }
    if (applied) await _settle(plan);
  }

  Future<void> _cancel(AiActionPlan plan) async {
    if (_busy) return;
    setState(() => _busy = true);
    var cancelled = false;
    try {
      await ref.read(aiActionExecutorProvider).cancel(plan.id);
      if (!mounted) return;
      cancelled = true;
    } catch (error) {
      if (mounted) _showMessage(error.toString());
    } finally {
      if (mounted) {
        ref.invalidate(aiActionPlanProvider(plan.id));
        setState(() => _busy = false);
      }
    }
    if (cancelled) await _settle(plan);
  }

  Future<void> _settle(AiActionPlan plan) async {
    if (!mounted) return;
    final settled = widget.onSettled;
    if (settled == null) return;
    try {
      await settled(plan);
    } catch (error) {
      if (mounted) _showMessage(error.toString());
    }
  }

  void _showMessage(String message) {
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  Future<void> _undo(AiActionPlan plan) async {
    if (ref.read(appLockControllerProvider).locked) {
      _showMessage(l10nOf(context).aiActionPlanLocked);
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('撤销这次执行？'),
        content: Text(plan.summary),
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
    setState(() => _busy = true);
    try {
      await ref.read(aiActionExecutorProvider).undo(plan.id);
      if (!mounted) return;
      invalidateLedgerViews(ref);
      ref.invalidate(reportSummaryProvider);
      ref.invalidate(reportTrendProvider);
      ref.invalidate(reportBudgetProvider);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(error.toString())),
        );
      }
    } finally {
      ref.invalidate(aiActionPlanProvider(plan.id));
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _removeOperation(
    AiActionPlan plan,
    AiTransactionOperation operation,
  ) async {
    if (ref.read(appLockControllerProvider).locked) {
      _showMessage(l10nOf(context).aiActionPlanLocked);
      return;
    }
    setState(() => _busy = true);
    try {
      await ref.read(aiActionPlanStoreProvider).removeOperation(
            planId: plan.id,
            transactionId: operation.transactionId,
            bookId: plan.bookId,
          );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(error.toString())),
        );
      }
    } finally {
      ref.invalidate(aiActionPlanProvider(plan.id));
      if (mounted) setState(() => _busy = false);
    }
  }

  String _confirmLabel(AiActionPlan plan, AppLocalizations l10n) {
    return switch (plan.type) {
      AiActionType.deleteTransaction ||
      AiActionType.deleteCategory ||
      AiActionType.mergeCategory ||
      AiActionType.archiveAccount ||
      AiActionType.mergeAccount ||
      AiActionType.deleteBudget ||
      AiActionType.deleteRecurringRule ||
      AiActionType.deleteMerchantRule ||
      AiActionType.deleteAttachment =>
        l10n.aiActionPlanConfirmDelete,
      AiActionType.batchUpdateTransaction =>
        l10n.aiActionPlanConfirmBatch(plan.targetCount),
      AiActionType.createTransaction ||
      AiActionType.createBudget ||
      AiActionType.createCategory ||
      AiActionType.createAccount ||
      AiActionType.createRecurringRule ||
      AiActionType.createMerchantRule =>
        l10n.aiActionPlanConfirmCreate,
      AiActionType.updateTransaction ||
      AiActionType.restoreTransaction ||
      AiActionType.updateBudget ||
      AiActionType.updateCategory ||
      AiActionType.updateAccount ||
      AiActionType.updateRecurringRule ||
      AiActionType.updateMerchantRule ||
      AiActionType.relinkAttachment =>
        l10n.aiActionPlanConfirmUpdate,
    };
  }

  IconData _planIcon(AiActionType type) {
    if (type.isDestructive) {
      return Icons.delete_outline;
    }
    if (type == AiActionType.restoreTransaction) {
      return Icons.restore_rounded;
    }
    if (type == AiActionType.relinkAttachment) {
      return Icons.link_rounded;
    }
    if (type == AiActionType.createBudget ||
        type == AiActionType.updateBudget) {
      return Icons.flag_outlined;
    }
    if (type == AiActionType.createCategory ||
        type == AiActionType.updateCategory) {
      return Icons.account_tree_outlined;
    }
    if (type == AiActionType.createAccount ||
        type == AiActionType.updateAccount) {
      return Icons.account_balance_wallet_outlined;
    }
    if (type.isRecurringRule) {
      return Icons.repeat_rounded;
    }
    if (type.isMerchantRule) {
      return Icons.storefront_outlined;
    }
    if (type == AiActionType.deleteAttachment) {
      return Icons.attach_file_outlined;
    }
    return type == AiActionType.createTransaction
        ? Icons.add_card_outlined
        : Icons.edit_note;
  }

  String _riskLabel(AiRiskLevel risk) => switch (risk) {
        AiRiskLevel.low => '低',
        AiRiskLevel.medium => '中',
        AiRiskLevel.high => '高',
        AiRiskLevel.critical => '关键',
      };

  String _statusLabel(
    AiActionPlanStatus status,
    AppLocalizations l10n,
  ) {
    return switch (status) {
      AiActionPlanStatus.prepared => l10n.aiActionStatusPrepared,
      AiActionPlanStatus.awaitingConfirmation =>
        l10n.aiActionStatusAwaitingConfirmation,
      AiActionPlanStatus.executing => l10n.aiActionStatusExecuting,
      AiActionPlanStatus.applied => l10n.aiActionStatusApplied,
      AiActionPlanStatus.cancelled => l10n.aiActionStatusCancelled,
      AiActionPlanStatus.stale => l10n.aiActionStatusStale,
      AiActionPlanStatus.failed => l10n.aiActionStatusFailed,
      AiActionPlanStatus.expired => l10n.aiActionStatusExpired,
    };
  }

  String _fieldLabel(AiTransactionField field, AppLocalizations l10n) {
    return switch (field) {
      AiTransactionField.occurredAt => l10n.date,
      AiTransactionField.amount => l10n.aiActionFieldAmount,
      AiTransactionField.description => l10n.aiActionFieldDescription,
      AiTransactionField.category => l10n.category,
      AiTransactionField.account => l10n.account,
      AiTransactionField.toAccount => l10n.aiActionFieldToAccount,
    };
  }

  String _changeValue(
    AiTransactionField field,
    String value,
    AppLocalizations l10n,
  ) {
    if (value == '（空）') return value;
    if (field != AiTransactionField.category &&
        field != AiTransactionField.account &&
        field != AiTransactionField.toAccount) {
      return value;
    }
    return value
        .split(' -> ')
        .map((part) => localizedLedgerName(l10n, part))
        .join(' → ');
  }
}

String formatPlanAmount(BigInt minor) {
  final sign = minor.isNegative ? '-' : '';
  final absolute = minor.abs();
  final yuan = absolute ~/ BigInt.from(100);
  final cents = (absolute % BigInt.from(100)).toString().padLeft(2, '0');
  return '$sign$yuan.$cents';
}

String _timeLabel(DateTime value) {
  return '${value.hour.toString().padLeft(2, '0')}:'
      '${value.minute.toString().padLeft(2, '0')}';
}
