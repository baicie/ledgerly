import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../../data/database.dart';
import '../../data/ledger_repository.dart';
import 'action_plan.dart';

class AiActionPlanStore {
  AiActionPlanStore(
    this._db, {
    String Function()? idGenerator,
    DateTime Function()? clock,
    this.timeToLive = const Duration(minutes: 10),
  })  : _newId = idGenerator ?? (() => const Uuid().v4()),
        _clock = clock ?? DateTime.now;

  final AppDatabase _db;
  final String Function() _newId;
  final DateTime Function() _clock;
  final Duration timeToLive;

  Future<AiActionPlan> createUpdatePlan({
    required String conversationId,
    required String bookId,
    required EditableTransaction target,
    required AiTransactionPatch patch,
  }) {
    if (target.bookId != bookId) {
      throw const AiActionException('交易不属于当前账本。');
    }
    if (patch.isEmpty) {
      throw const AiActionException('修改计划没有可执行字段。');
    }
    return _createPlan(
      conversationId: conversationId,
      bookId: bookId,
      type: AiActionType.updateTransaction,
      summary: _updateSummary(target, patch),
      operations: [
        AiTransactionOperation(
          transactionId: target.id,
          baseVersion: target.version,
          before: AiTransactionSnapshot.fromEditable(target),
          patch: patch,
        ),
      ],
    );
  }

  Future<AiActionPlan> createDeletePlan({
    required String conversationId,
    required String bookId,
    required EditableTransaction target,
  }) {
    if (target.bookId != bookId) {
      throw const AiActionException('交易不属于当前账本。');
    }
    return _createPlan(
      conversationId: conversationId,
      bookId: bookId,
      type: AiActionType.deleteTransaction,
      summary:
          '删除 ${_dateOnly(target.occurredAt)} 的「${_displayText(target.description)}」',
      operations: [
        AiTransactionOperation(
          transactionId: target.id,
          baseVersion: target.version,
          before: AiTransactionSnapshot.fromEditable(target),
          patch: const AiTransactionPatch(),
        ),
      ],
    );
  }

  Future<AiActionPlan> createRestorePlan({
    required String conversationId,
    required String bookId,
    required EditableTransaction target,
    String? scopeId,
  }) {
    if (target.bookId != bookId) {
      throw const AiActionException('交易不属于当前账本。');
    }
    final summary =
        '恢复 ${_dateOnly(target.occurredAt)} 的「${_displayText(target.description)}」';
    return _createPlan(
      conversationId: conversationId,
      bookId: bookId,
      type: AiActionType.restoreTransaction,
      summary: summary,
      operations: const [],
      dataOperations: [
        AiDataOperation(
          entity: AiDataEntity.transaction,
          mutation: AiDataMutation.update,
          targetId: target.id,
          summary: summary,
          before: AiTransactionSnapshot.fromEditable(target).toJson(),
          after: {'restored': true},
        ),
      ],
      scopeId: scopeId,
    );
  }

  Future<AiActionPlan> createBatchCategoryPlan({
    required String conversationId,
    required String bookId,
    required List<EditableTransaction> targets,
    required AiTransactionPatch patch,
    required String categoryName,
  }) {
    if (targets.any((target) => target.bookId != bookId)) {
      throw const AiActionException('交易不属于当前账本。');
    }
    if (!patch.categoryAccountId.isPresent) {
      throw const AiActionException('批量修改缺少目标分类。');
    }
    return _createPlan(
      conversationId: conversationId,
      bookId: bookId,
      type: AiActionType.batchUpdateTransaction,
      summary: '将 ${targets.length} 笔交易的分类改为「$categoryName」',
      operations: [
        for (final target in targets)
          AiTransactionOperation(
            transactionId: target.id,
            baseVersion: target.version,
            before: AiTransactionSnapshot.fromEditable(target),
            patch: patch,
          ),
      ],
    );
  }

  Future<AiActionPlan> createDataPlan({
    required String conversationId,
    required String bookId,
    required AiActionType type,
    required String summary,
    required List<AiDataOperation> operations,
    String? scopeId,
  }) {
    if (operations.isEmpty) {
      throw const AiActionException('修改计划没有可执行操作。');
    }
    if (operations.any((operation) => !operation.isStructurallyValid)) {
      throw const AiActionException('修改计划包含无效操作。');
    }
    return _createPlan(
      conversationId: conversationId,
      bookId: bookId,
      type: type,
      summary: summary,
      operations: const [],
      dataOperations: operations,
      scopeId: scopeId,
    );
  }

  Future<AiActionPlan> createRawPlan({
    required String conversationId,
    required String bookId,
    required AiActionType type,
    required String summary,
    List<AiTransactionOperation> operations = const [],
    List<AiDataOperation> dataOperations = const [],
    String? scopeId,
  }) {
    return _createPlan(
      conversationId: conversationId,
      bookId: bookId,
      type: type,
      summary: summary,
      operations: operations,
      dataOperations: dataOperations,
      scopeId: scopeId,
    );
  }

  Future<AiActionPlan> _createPlan({
    required String conversationId,
    required String bookId,
    required AiActionType type,
    required String summary,
    required List<AiTransactionOperation> operations,
    List<AiDataOperation> dataOperations = const [],
    String? scopeId,
  }) async {
    if (operations.isEmpty && dataOperations.isEmpty) {
      throw const AiActionException('修改计划没有可执行操作。');
    }
    final now = _clock().toUtc();
    final semanticKey = _semanticKey(
      type: type,
      operations: operations,
      dataOperations: dataOperations,
    );
    final recent = await _db.customSelect(
      '''
SELECT * FROM ai_action_plans
WHERE conversation_id = ? AND book_id = ?
ORDER BY created_at DESC
LIMIT 50
''',
      variables: [
        Variable<String>(conversationId),
        Variable<String>(bookId),
      ],
      readsFrom: {},
    ).get();
    for (final row in recent) {
      final existing = _decodePlan(row);
      if (existing == null || existing.type != type) continue;
      if (existing.status != AiActionPlanStatus.awaitingConfirmation &&
          existing.status != AiActionPlanStatus.executing) {
        continue;
      }
      if (existing.status == AiActionPlanStatus.awaitingConfirmation &&
          !existing.expiresAt.isAfter(now)) {
        continue;
      }
      if (_semanticKey(
            type: existing.type,
            operations: existing.operations,
            dataOperations: existing.dataOperations,
          ) ==
          semanticKey) {
        return existing;
      }
    }
    if (scopeId != null) {
      for (final row in recent) {
        final existing = _decodePlan(row);
        if (existing == null ||
            existing.type != type ||
            existing.status != AiActionPlanStatus.applied ||
            existing.scopeId != scopeId) {
          continue;
        }
        if (_semanticKey(
              type: existing.type,
              operations: existing.operations,
              dataOperations: existing.dataOperations,
            ) ==
            semanticKey) {
          return existing;
        }
      }
    }
    final plan = AiActionPlan(
      id: _newId(),
      bookId: bookId,
      conversationId: conversationId,
      type: type,
      summary: summary,
      operations: List.unmodifiable(operations),
      dataOperations: List.unmodifiable(dataOperations),
      scopeId: scopeId,
      status: AiActionPlanStatus.awaitingConfirmation,
      createdAt: now,
      expiresAt: now.add(timeToLive),
    );
    if (AiActionPlan.tryParse(plan.toJson()) == null) {
      throw const AiActionException('修改计划结构无效。');
    }
    await _db.customStatement(
      '''
INSERT INTO ai_action_plans (
  id, conversation_id, book_id, action_type, status, revision, summary, plan_json,
  base_snapshot_json, error_message, execution_id, execution_started_at,
  created_at, expires_at, applied_at
) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, NULL, NULL, NULL, ?, ?, NULL)
''',
      [
        plan.id,
        plan.conversationId,
        plan.bookId,
        plan.type.wireName,
        plan.status.name,
        plan.revision,
        plan.summary,
        jsonEncode(plan.toJson()),
        jsonEncode([
          for (final operation in plan.operations) operation.before.toJson(),
        ]),
        plan.createdAt.millisecondsSinceEpoch,
        plan.expiresAt.millisecondsSinceEpoch,
      ],
    );
    return plan;
  }

  Future<AiActionPlan?> get(String id, {required String bookId}) async {
    final row = await _db.customSelect(
      'SELECT * FROM ai_action_plans WHERE id = ? AND book_id = ?',
      variables: [Variable<String>(id), Variable<String>(bookId)],
      readsFrom: {},
    ).getSingleOrNull();
    if (row == null) return null;
    final decoded = _decodePlan(row);
    if (decoded == null) return null;
    if (decoded.status == AiActionPlanStatus.awaitingConfirmation &&
        !decoded.expiresAt.isAfter(_clock().toUtc())) {
      await markExpired(decoded.id, bookId: bookId);
      return decoded.copyWith(status: AiActionPlanStatus.expired);
    }
    return decoded;
  }

  Future<List<AiActionPlan>> listForConversation(
    String conversationId, {
    required String bookId,
  }) async {
    final rows = await _db.customSelect(
      '''
SELECT * FROM ai_action_plans
WHERE conversation_id = ? AND book_id = ?
ORDER BY created_at DESC
''',
      variables: [
        Variable<String>(conversationId),
        Variable<String>(bookId),
      ],
      readsFrom: {},
    ).get();
    return [
      for (final row in rows)
        if (_decodePlan(row) case final plan?) plan,
    ];
  }

  Future<AiActionPlan?> findAppliedUndo(
    String originalPlanId, {
    required String bookId,
  }) async {
    final rows = await _db.customSelect(
      '''
SELECT * FROM ai_action_plans
WHERE book_id = ? AND status = 'applied'
ORDER BY created_at DESC
LIMIT 20
''',
      variables: [Variable<String>(bookId)],
      readsFrom: {},
    ).get();
    for (final row in rows) {
      final plan = _decodePlan(row);
      if (plan?.scopeId == 'undo:$originalPlanId') return plan;
    }
    return null;
  }

  Future<bool> markExecuting(
    String id, {
    required String bookId,
    required String executionId,
    required int expectedRevision,
  }) async {
    final now = _clock().toUtc().millisecondsSinceEpoch;
    final updated = await _db.customUpdate(
      '''
UPDATE ai_action_plans
SET status = ?, execution_id = ?, execution_started_at = ?
WHERE id = ? AND book_id = ? AND status = ? AND revision = ?
  AND expires_at > ?
''',
      variables: [
        Variable<String>(AiActionPlanStatus.executing.name),
        Variable<String>(executionId),
        Variable<int>(now),
        Variable<String>(id),
        Variable<String>(bookId),
        Variable<String>(AiActionPlanStatus.awaitingConfirmation.name),
        Variable<int>(expectedRevision),
        Variable<int>(now),
      ],
      updates: {},
    );
    return updated == 1;
  }

  Future<bool> markApplied(
    String id, {
    required String bookId,
    String? executionId,
  }) async {
    final updated = await _db.customUpdate(
      '''
UPDATE ai_action_plans
SET status = ?, error_message = NULL, applied_at = ?
WHERE id = ? AND book_id = ? AND status = ?
${executionId == null ? '' : 'AND execution_id = ?'}
''',
      variables: [
        Variable<String>(AiActionPlanStatus.applied.name),
        Variable<int>(_clock().toUtc().millisecondsSinceEpoch),
        Variable<String>(id),
        Variable<String>(bookId),
        Variable<String>(AiActionPlanStatus.executing.name),
        if (executionId != null) Variable<String>(executionId),
      ],
      updates: {},
    );
    return updated == 1;
  }

  Future<void> markStale(
    String id, {
    required String bookId,
    String? executionId,
  }) {
    return _updateStatus(
      id,
      bookId: bookId,
      status: AiActionPlanStatus.stale,
      errorMessage: '数据在预览后发生了变化，请重新生成修改计划。',
      executionId: executionId,
    );
  }

  Future<void> markFailed(
    String id, {
    required String bookId,
    required String message,
    String? executionId,
  }) {
    return _updateStatus(
      id,
      bookId: bookId,
      status: AiActionPlanStatus.failed,
      errorMessage: message,
      executionId: executionId,
    );
  }

  Future<void> markExpired(String id, {required String bookId}) {
    return _updateStatus(
      id,
      bookId: bookId,
      status: AiActionPlanStatus.expired,
      errorMessage: '修改预览已过期，请重新生成。',
    );
  }

  Future<bool> cancel(String id, {required String bookId}) async {
    final updated = await _db.customUpdate(
      '''
UPDATE ai_action_plans
SET status = ?
WHERE id = ? AND book_id = ? AND status = ?
''',
      variables: [
        Variable<String>(AiActionPlanStatus.cancelled.name),
        Variable<String>(id),
        Variable<String>(bookId),
        Variable<String>(AiActionPlanStatus.awaitingConfirmation.name),
      ],
      updates: {},
    );
    return updated == 1;
  }

  Future<int> recoverInterruptedExecutions({
    required String bookId,
    Duration staleAfter = const Duration(minutes: 2),
  }) {
    final cutoff = _clock().toUtc().subtract(staleAfter).millisecondsSinceEpoch;
    return _db.customUpdate(
      '''
UPDATE ai_action_plans
SET status = ?, error_message = ?
WHERE book_id = ? AND status = ?
  AND (execution_started_at IS NULL OR execution_started_at < ?)
''',
      variables: [
        Variable<String>(AiActionPlanStatus.failed.name),
        Variable<String>('上次执行被中断，请重新生成修改计划。'),
        Variable<String>(bookId),
        Variable<String>(AiActionPlanStatus.executing.name),
        Variable<int>(cutoff),
      ],
      updates: {},
    );
  }

  Future<void> deleteForConversation(String conversationId) {
    return _db.customStatement(
      'DELETE FROM ai_action_plans WHERE conversation_id = ?',
      [conversationId],
    );
  }

  Future<void> deleteForBook(String bookId) {
    return _db.customStatement(
      'DELETE FROM ai_action_plans WHERE book_id = ?',
      [bookId],
    );
  }

  Future<int> deleteOldPlans({
    required String bookId,
    Duration retention = const Duration(days: 30),
  }) {
    final cutoff = _clock().toUtc().subtract(retention).millisecondsSinceEpoch;
    return _db.customUpdate(
      'DELETE FROM ai_action_plans WHERE book_id = ? AND created_at < ?',
      variables: [Variable<String>(bookId), Variable<int>(cutoff)],
      updates: {},
    );
  }

  Future<AiActionPlan> removeOperation({
    required String planId,
    required String transactionId,
    required String bookId,
  }) async {
    final plan = await get(planId, bookId: bookId);
    if (plan == null) {
      throw const AiActionException('修改计划不存在，或不属于当前账本。');
    }
    if (plan.type != AiActionType.batchUpdateTransaction) {
      throw const AiActionException('只有批量修改计划可以移除单条目标。');
    }
    if (plan.status != AiActionPlanStatus.awaitingConfirmation) {
      throw const AiActionException('修改计划当前不可编辑。');
    }
    final remaining = [
      for (final operation in plan.operations)
        if (operation.transactionId != transactionId) operation,
    ];
    if (remaining.length == plan.operations.length) {
      throw const AiActionException('目标交易不在当前计划中。');
    }
    if (remaining.isEmpty) {
      throw const AiActionException('批量修改计划至少需要保留一笔交易。');
    }
    final categoryName = remaining.first.patch.categoryName.value ?? '目标分类';
    final type = remaining.length == 1
        ? AiActionType.updateTransaction
        : AiActionType.batchUpdateTransaction;
    final summary = '将 ${remaining.length} 笔交易的分类改为「$categoryName」';
    final updatedPlan = AiActionPlan(
      id: plan.id,
      bookId: plan.bookId,
      conversationId: plan.conversationId,
      type: type,
      summary: summary,
      operations: remaining,
      status: plan.status,
      revision: plan.revision + 1,
      createdAt: plan.createdAt,
      expiresAt: plan.expiresAt,
      errorMessage: plan.errorMessage,
      executionId: plan.executionId,
      executionStartedAt: plan.executionStartedAt,
      appliedAt: plan.appliedAt,
    );
    final updated = await _db.customUpdate(
      '''
UPDATE ai_action_plans
SET action_type = ?, summary = ?, plan_json = ?, base_snapshot_json = ?,
    revision = ?
WHERE id = ? AND book_id = ? AND status = ? AND revision = ?
''',
      variables: [
        Variable<String>(type.wireName),
        Variable<String>(summary),
        Variable<String>(jsonEncode(updatedPlan.toJson())),
        Variable<String>(jsonEncode([
          for (final operation in remaining) operation.before.toJson(),
        ])),
        Variable<int>(updatedPlan.revision),
        Variable<String>(plan.id),
        Variable<String>(bookId),
        Variable<String>(AiActionPlanStatus.awaitingConfirmation.name),
        Variable<int>(plan.revision),
      ],
      updates: {},
    );
    if (updated != 1) {
      throw const AiActionException('修改计划已变化，请刷新后重试。');
    }
    return updatedPlan;
  }

  Future<void> _updateStatus(
    String id, {
    required String bookId,
    required AiActionPlanStatus status,
    String? errorMessage,
    DateTime? appliedAt,
    String? executionId,
  }) async {
    await _db.customUpdate(
      '''
UPDATE ai_action_plans
SET status = ?, error_message = ?, applied_at = ?
WHERE id = ? AND book_id = ?
${executionId == null ? '' : 'AND execution_id = ?'}
''',
      variables: [
        Variable<String>(status.name),
        Variable<String>(errorMessage),
        appliedAt == null
            ? const Variable<int>(null)
            : Variable<int>(appliedAt.millisecondsSinceEpoch),
        Variable<String>(id),
        Variable<String>(bookId),
        if (executionId != null) Variable<String>(executionId),
      ],
      updates: {},
    );
  }

  AiActionPlan? _decodePlan(QueryRow row) {
    try {
      final decoded = jsonDecode(row.read<String>('plan_json'));
      final plan = AiActionPlan.tryParse(decoded);
      if (plan == null) return null;
      final storedType = AiActionType.tryParse(row.read<String>('action_type'));
      if (storedType == null || storedType != plan.type) return null;
      if (plan.operations.length + plan.dataOperations.length > 50) {
        return null;
      }
      return AiActionPlan(
        id: plan.id,
        bookId: plan.bookId,
        conversationId: plan.conversationId,
        type: storedType,
        summary: row.read<String>('summary'),
        operations: plan.operations,
        dataOperations: plan.dataOperations,
        scopeId: plan.scopeId,
        status: AiActionPlanStatus.fromStorage(row.read<String>('status')),
        revision: row.read<int>('revision'),
        createdAt: _fromEpoch(row.read<int>('created_at')),
        expiresAt: _fromEpoch(row.read<int>('expires_at')),
        errorMessage: row.readNullable<String>('error_message'),
        executionId: row.readNullable<String>('execution_id'),
        executionStartedAt: _nullableEpoch(
          row.readNullable<int>('execution_started_at'),
        ),
        appliedAt: _nullableEpoch(row.readNullable<int>('applied_at')),
      );
    } catch (_) {
      return null;
    }
  }

  static DateTime _fromEpoch(int value) =>
      DateTime.fromMillisecondsSinceEpoch(value, isUtc: true);

  static DateTime? _nullableEpoch(int? value) =>
      value == null ? null : _fromEpoch(value);

  static String _updateSummary(
    EditableTransaction target,
    AiTransactionPatch patch,
  ) {
    final fields = <String>[
      if (patch.occurredAt.isPresent) '日期',
      if (patch.amountMinor.isPresent) '金额',
      if (patch.description.isPresent) '描述',
      if (patch.categoryAccountId.isPresent) '分类',
      if (patch.accountId.isPresent) '账户',
      if (patch.toAccountId.isPresent) '转入账户',
    ];
    return '修改 ${_dateOnly(target.occurredAt)} 的'
        '「${_displayText(target.description)}」：${fields.join('、')}';
  }

  static String _dateOnly(DateTime value) {
    final local = value.toLocal();
    return '${local.year.toString().padLeft(4, '0')}-'
        '${local.month.toString().padLeft(2, '0')}-'
        '${local.day.toString().padLeft(2, '0')}';
  }

  static String _displayText(String? value) {
    final text = value?.trim() ?? '';
    return text.isEmpty ? '未填写描述' : text;
  }

  static String _semanticKey({
    required AiActionType type,
    required List<AiTransactionOperation> operations,
    required List<AiDataOperation> dataOperations,
  }) {
    return jsonEncode({
      'type': type.wireName,
      'operations': [
        for (final operation in operations) operation.toJson(),
      ],
      'data_operations': [
        for (final operation in dataOperations)
          if (operation.mutation == AiDataMutation.create)
            (operation.toJson()..remove('target_id'))
          else
            operation.toJson(),
      ],
    });
  }
}
