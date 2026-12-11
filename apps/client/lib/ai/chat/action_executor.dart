import '../../application/ledger_app_service.dart';
import '../../data/database.dart';
import '../../data/ledger_repository.dart';
import 'action_plan.dart';
import 'action_plan_store.dart';

class AiActionExecutor {
  AiActionExecutor({
    required AppDatabase database,
    required LedgerRepository ledgerRepository,
    required LedgerAppService ledgerAppService,
    required AiActionPlanStore planStore,
    required this.bookId,
    DateTime Function()? clock,
  })  : _ledger = ledgerRepository,
        _db = database,
        _app = ledgerAppService,
        _plans = planStore,
        _clock = clock ?? DateTime.now;

  final AppDatabase _db;
  final LedgerRepository _ledger;
  final LedgerAppService _app;
  final AiActionPlanStore _plans;
  final String bookId;
  final DateTime Function() _clock;

  Future<void> confirm(String planId) async {
    final plan = await _plans.get(planId, bookId: bookId);
    if (plan == null) {
      throw const AiActionException('修改计划不存在，或不属于当前账本。');
    }
    if (plan.status == AiActionPlanStatus.applied) return;
    if (plan.status == AiActionPlanStatus.executing) {
      final startedAt = plan.executionStartedAt;
      if (startedAt != null &&
          startedAt.isAfter(
            _clock().toUtc().subtract(const Duration(minutes: 2)),
          )) {
        throw const AiActionException('修改计划正在执行，请稍候。');
      }
      await _plans.markFailed(
        plan.id,
        bookId: bookId,
        message: '上次执行被中断，请重新生成修改计划。',
      );
      throw const AiActionException('上次执行被中断，请重新生成修改计划。');
    }
    if (plan.status != AiActionPlanStatus.awaitingConfirmation) {
      throw AiActionException(_statusMessage(plan.status));
    }
    if (!plan.expiresAt.isAfter(_clock().toUtc())) {
      await _plans.markExpired(plan.id, bookId: bookId);
      throw const AiActionException('修改预览已过期，请重新生成。');
    }

    final claimed = await _plans.markExecuting(
      plan.id,
      bookId: bookId,
      executionId: _ledger.newId(),
      expectedRevision: plan.revision,
    );
    if (!claimed) {
      final latest = await _plans.get(planId, bookId: bookId);
      if (latest?.status == AiActionPlanStatus.applied) return;
      throw const AiActionException('修改计划当前不可执行，请刷新后重试。');
    }

    try {
      await _db.transaction(() async {
        switch (plan.type) {
          case AiActionType.deleteTransaction:
            await _executeDelete(plan);
          case AiActionType.updateTransaction:
          case AiActionType.batchUpdateTransaction:
            await _executeUpdates(plan);
        }
        final applied = await _plans.markApplied(plan.id, bookId: bookId);
        if (!applied) {
          throw const AiActionException(
            '修改计划已被删除，账本修改已回滚。',
          );
        }
      });
    } on StaleTransactionException catch (error) {
      await _plans.markStale(plan.id, bookId: bookId);
      throw AiActionException(error.message, stale: true);
    } on AiActionException catch (error) {
      if (error.stale) {
        await _plans.markStale(plan.id, bookId: bookId);
      } else {
        await _plans.markFailed(
          plan.id,
          bookId: bookId,
          message: error.message,
        );
      }
      rethrow;
    } catch (error) {
      await _plans.markFailed(
        plan.id,
        bookId: bookId,
        message: error.toString(),
      );
      throw AiActionException('执行修改失败：$error');
    }
  }

  Future<void> cancel(String planId) async {
    final plan = await _plans.get(planId, bookId: bookId);
    if (plan == null) {
      throw const AiActionException('修改计划不存在，或不属于当前账本。');
    }
    if (plan.status == AiActionPlanStatus.cancelled ||
        plan.status == AiActionPlanStatus.applied) {
      return;
    }
    if (plan.status != AiActionPlanStatus.awaitingConfirmation) {
      throw AiActionException(_statusMessage(plan.status));
    }
    final cancelled = await _plans.cancel(plan.id, bookId: bookId);
    if (!cancelled) {
      final latest = await _plans.get(plan.id, bookId: bookId);
      if (latest?.status == AiActionPlanStatus.cancelled) return;
      throw AiActionException(
        latest == null ? '修改计划不存在。' : _statusMessage(latest.status),
      );
    }
  }

  Future<int> recoverInterrupted() {
    return _plans.recoverInterruptedExecutions(bookId: bookId);
  }

  Future<void> _executeUpdates(AiActionPlan plan) async {
    final updates = <AiResolvedTransactionUpdate>[];
    for (final operation in plan.operations) {
      final current = await _readAndValidateOperation(plan, operation);
      final next = operation.patch.apply(current);
      if (current.kind != next.kind) {
        throw const AiActionException('AI 修改暂不支持改变交易类型。');
      }
      if (next.amountMinor <= BigInt.zero) {
        throw const AiActionException('金额必须大于 0。');
      }
      updates.add(
        AiResolvedTransactionUpdate(current: current, next: next),
      );
    }
    await _app.updateTransactionsFromAi(updates);
  }

  Future<void> _executeDelete(AiActionPlan plan) async {
    final operation = plan.operations.single;
    final current = await _readAndValidateOperation(plan, operation);
    await _app.deleteTransactionFromAi(
      transactionId: current.id,
      baseVersion: current.version,
    );
  }

  Future<EditableTransaction> _readAndValidateOperation(
    AiActionPlan plan,
    AiTransactionOperation operation,
  ) async {
    final current = await _ledger.getEditableTransaction(
      bookId: bookId,
      transactionId: operation.transactionId,
    );
    if (current == null || current.deletedAt != null) {
      throw const AiActionException('交易已经不存在。', stale: true);
    }
    if (!current.isAiEditable ||
        current.kind == TransactionSummaryKind.adjustment ||
        current.entryCount != 2) {
      throw const AiActionException(
        '该交易包含拆分分录，暂不支持 AI 修改。',
        stale: true,
      );
    }
    if (current.bookId != plan.bookId || current.bookId != bookId) {
      throw const AiActionException('交易不属于当前账本。', stale: true);
    }
    if (current.version != operation.baseVersion ||
        !operation.before.matches(current)) {
      throw const AiActionException(
        '交易在预览后发生了变化，请重新生成修改计划。',
        stale: true,
      );
    }
    return current;
  }

  String _statusMessage(AiActionPlanStatus status) {
    return switch (status) {
      AiActionPlanStatus.expired => '修改预览已过期，请重新生成。',
      AiActionPlanStatus.cancelled => '修改计划已取消。',
      AiActionPlanStatus.stale => '交易数据已变化，请重新生成。',
      AiActionPlanStatus.failed => '修改计划执行失败，请重新生成。',
      AiActionPlanStatus.executing => '修改计划正在执行。',
      AiActionPlanStatus.applied => '修改计划已经执行。',
      AiActionPlanStatus.prepared ||
      AiActionPlanStatus.awaitingConfirmation =>
        '修改计划当前不可执行。',
    };
  }
}
