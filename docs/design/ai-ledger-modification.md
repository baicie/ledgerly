# 设计：AI 修改账本数据

* 状态：Implemented
* 日期：2026-12-11
* 适用版本：Ledgerly v0.0.22 之后
* 相关：[ADR-004 Local-first](../adr/004-local-first.md)、[ADR-006 复式记账](../adr/006-double-entry.md)、[ADR-008 冲突处理](../adr/008-conflict-resolution.md)、[ADR-021 客户端 AI 洞察](../adr/021-client-side-ai-insights.md)、[ADR-BE-010 乐观版本控制](../adr/be-010-optimistic-versioning.md)
* 对应决策：[ADR-023](../adr/023-client-side-ai-ledger-modification.md)

## 1. 设计范围

Ledgerly 当前已经具备客户端 AI 对话基础设施：

- `AiChatClient` 通过用户配置的 OpenAI 兼容接口调用模型。
- `ChatService` 负责模型调用、工具调用和会话消息落库。
- `ChatToolRegistry` 负责在本地查询账本、预算、账户和周期规则。
- `ChatRepository` 将 `ai_conversations` 和 `ai_messages` 保存在本地 SQLite。
- `AiTransactionDraft` 可以把自然语言记账结果带入已有 Quick Entry。
- `LedgerAppService` 和 `LedgerRepository` 已经承载交易创建、更新、删除、复式校验、本地事务和 `pending_mutations`。

当前缺少的是“修改已有账本数据”的安全闭环。用户可以请求：

> 把昨天那笔 38 元午餐改成 42 元，分类改成餐饮，账户改成微信。

本设计补充已有交易的自然语言修改能力，并把实现限制在当前 Local-first、BYOK 和现有同步边界内。

## 2. 目标

首期目标如下：

1. 支持自然语言定位当前账本中的一笔或多笔交易。
2. 支持修改交易日期、金额、描述、分类和收付款账户。
3. 支持删除交易，并沿用当前软删除和同步墓碑语义。
4. 支持批量修改交易分类。
5. 所有已有交易写操作先生成本地修改计划，再展示预览。
6. 只有用户明确确认后才执行写入。
7. 执行时重新读取交易，并校验版本与关键原始字段。
8. 修改继续经过现有领域工厂、复式记账校验、本地事务和同步队列。
9. 对话、工具结果和修改计划继续保存在本机，不参与业务同步。
10. 支持重复点击、应用重启、计划过期和并发变化。

## 3. 非目标

首期不实现以下能力：

- 模型直接执行 SQL。
- 模型直接生成并提交 `pending_mutations`。
- 服务端代理模型请求或保存模型 Key。
- 未经确认的自动批量删除。
- 账户、分类、预算和周期规则的结构性管理。
- 家庭成员权限、订阅和认证信息修改。
- 附件文件修改。
- 语音转文字和语音确认。
- 自动撤销已经完成的修改。

## 4. 当前代码基线

| 能力 | 当前代码 | 设计中的处理 |
|---|---|---|
| 模型调用 | `apps/client/lib/ai/chat_client.dart` | 继续复用 |
| 对话编排 | `apps/client/lib/ai/chat/chat_service.dart` | 承载修改计划结果 |
| 工具执行 | `apps/client/lib/ai/chat/chat_tool_registry.dart` | 增加准备修改和删除的只读工具 |
| 协议解析 | `apps/client/lib/ai/chat/chat_parser.dart` | 继续使用 `tool_request` / `final` |
| 会话保存 | `apps/client/lib/ai/chat/chat_repository.dart` | 关联本地操作计划 |
| 新增交易 | `AiTransactionDraft`、`QuickEntrySheet` | 保持现有流程 |
| 修改交易 | `LedgerAppService.updateExpense/updateIncome/updateTransfer` | 增加统一 AI 入口 |
| 删除交易 | `LedgerAppService.deleteTransaction` | 增加版本校验入口 |
| 账本查询 | `LedgerRepository.watchSummariesSync` | 增加可编辑交易读取模型 |
| 本地事实 | Drift `transactions`、`transaction_entries`、`accounts` | 保持唯一业务数据源 |
| 同步 | `pending_mutations`、Push/Pull、Mutation Receipt | 继续复用 |
| 本地数据库 | schema version 13 | 建议升至 14 |

当前代码已经有聊天 UI、会话历史、工具结果来源卡片和新增交易草稿卡片。新功能不应重新设计聊天基础设施，而应增加修改计划模型、计划存储、执行器和对应 UI 卡片。

## 5. 产品流程

### 5.1 单笔修改

用户输入：

> 把昨天 38 元的午餐改成 42 元。

客户端与模型交互：

1. `ChatService` 让模型识别修改意图。
2. 模型请求 `prepare_transaction_update`。
3. `ChatToolRegistry` 在当前账本本地查询候选交易。
4. 客户端使用本地账户表解析分类和账户。
5. 唯一目标生成 `AiActionPlan`。
6. 对话消息展示修改前后差异。
7. 用户点击“确认修改”。
8. `AiActionExecutor` 重新读取目标交易。
9. 校验版本、未删除状态和修改前快照。
10. 调用 `LedgerAppService.updateTransactionFromAi`。
11. 本地事务更新交易头、分录和 `pending_mutations`。
12. 刷新流水、报表和 AI 洞察。

### 5.2 多候选

如果查询找到多条记录：

~~~text
找到 2 笔符合条件的交易，请选择要修改的记录。

2026-12-10  午餐  ¥38.00  支付宝
2026-12-09  午餐  ¥38.00  微信
~~~

客户端进入澄清状态。没有用户选择前，不生成可执行计划。

### 5.3 无候选

~~~text
没有找到符合条件的交易。请补充日期、金额、备注、分类或账户。
~~~

### 5.4 批量修改

用户输入：

> 把本月所有外卖都改成餐饮分类。

客户端先展示目标数量和列表：

~~~text
将 8 笔交易的分类改为「餐饮」

2026-12-01  外卖  ¥32.00
2026-12-03  外卖  ¥45.00
...

[取消] [确认修改]
~~~

用户可以在确认前移除单条记录。批量写入使用一个本地数据库事务，任意一条目标版本不匹配时整批回滚。

### 5.5 删除

删除请求展示日期、描述、金额、分类和账户。确认后执行现有软删除语义，并创建 `delete` mutation。AI 不提供“立即删除”绕过确认的路径。

## 6. 总体架构

~~~text
AiChatPage
    ↓
ChatController
    ↓
ChatService
    ├── AiChatClient
    ├── ChatContextBuilder
    ├── ChatToolRegistry
    └── AiActionPlanStore
            ↓
    AiActionExecutor
            ↓
    LedgerAppService
            ↓
    LedgerRepository
            ↓
    Drift local transaction
    ├── transactions
    ├── transaction_entries
    └── pending_mutations
            ↓
       SyncService
~~~

模型负责理解自然语言、选择工具和生成说明。客户端负责本地事实查询、实体解析、金额转换、预览生成、领域校验、并发校验和执行。

## 7. 数据和权限边界

### 7.1 当前账本

所有工具和计划都必须绑定当前 `selectedBookIdProvider` 的账本 ID。创建计划时保存 `bookId`，确认时再次比较当前账本。

如果用户在计划生成后切换账本，计划不可执行，需要提示重新生成。

### 7.2 模型可见字段

只发送完成问题所需的展示数据：

- 日期和时间。
- 金额和币种。
- 描述的截断文本。
- 分类名称。
- 账户名称。
- 当前页面的周期。
- 查询结果数量和展示候选。

不发送：

- Access Token。
- Refresh Token。
- 设备 ID。
- 账本内部 ID。
- 交易内部 ID。
- 同步游标。
- Mutation payload。
- 数据库 SQL。
- 账户内部 ID。
- 模型 Key。

模型收到的交易候选使用脱敏引用。真实交易 ID只在客户端本地结构化消息和操作计划中保存。

### 7.3 本地执行权限

模型返回的 `selector` 和 `patch` 只能用于创建准备阶段请求。执行器不接受模型直接传入的交易 ID、版本号、mutation ID或分录内容。

## 8. 修改能力模型

### 8.1 操作类型

~~~dart
enum AiActionType {
  updateTransaction,
  deleteTransaction,
  batchUpdateTransaction,
}
~~~

### 8.2 可修改字段

~~~dart
enum AiTransactionField {
  occurredAt,
  amountMinor,
  description,
  categoryAccountId,
  accountId,
  toAccountId,
}
~~~

交易类型首期不可通过 AI 修改。支出、收入和转账继续由当前领域工厂分别构造。

### 8.3 编辑交易读取模型

现有 `TransactionSummary` 适合列表展示，但执行修改需要完整的本地快照。建议新增独立的编辑模型：

~~~dart
class EditableTransaction {
  const EditableTransaction({
    required this.id,
    required this.bookId,
    required this.version,
    required this.occurredAt,
    required this.kind,
    required this.amountMinor,
    required this.description,
    this.categoryAccountId,
    this.accountId,
    this.toAccountId,
    this.deletedAt,
  });

  final String id;
  final String bookId;
  final int version;
  final DateTime occurredAt;
  final TransactionSummaryKind kind;
  final BigInt amountMinor;
  final String? description;
  final String? categoryAccountId;
  final String? accountId;
  final String? toAccountId;
  final DateTime? deletedAt;
}
~~~

这个模型由 `LedgerRepository` 从交易头、分录和账户类型构造，不向 AI 层暴露 Drift 行。

### 8.4 快照和 patch

~~~dart
class AiTransactionSnapshot {
  const AiTransactionSnapshot({
    required this.occurredAt,
    required this.amountMinor,
    required this.description,
    required this.kind,
    this.categoryAccountId,
    this.accountId,
    this.toAccountId,
  });

  final DateTime occurredAt;
  final BigInt amountMinor;
  final String? description;
  final TransactionSummaryKind kind;
  final String? categoryAccountId;
  final String? accountId;
  final String? toAccountId;

  bool matches(EditableTransaction current) {
    return current.occurredAt == occurredAt &&
        current.amountMinor == amountMinor &&
        current.description == description &&
        current.kind == kind &&
        current.categoryAccountId == categoryAccountId &&
        current.accountId == accountId &&
        current.toAccountId == toAccountId;
  }
}

class AiTransactionPatch {
  const AiTransactionPatch({
    this.occurredAt,
    this.amountMinor,
    this.description,
    this.categoryAccountId,
    this.accountId,
    this.toAccountId,
  });

  final DateTime? occurredAt;
  final BigInt? amountMinor;
  final String? description;
  final String? categoryAccountId;
  final String? accountId;
  final String? toAccountId;

  EditableTransaction apply(EditableTransaction current) {
    return EditableTransaction(
      id: current.id,
      bookId: current.bookId,
      version: current.version,
      occurredAt: occurredAt ?? current.occurredAt,
      kind: current.kind,
      amountMinor: amountMinor ?? current.amountMinor,
      description: description ?? current.description,
      categoryAccountId:
          categoryAccountId ?? current.categoryAccountId,
      accountId: accountId ?? current.accountId,
      toAccountId: toAccountId ?? current.toAccountId,
      deletedAt: current.deletedAt,
    );
  }
}
~~~

实际实现时需要明确“清空描述”和“保留描述”的区别，不能只用 nullable 字段表达 patch。建议使用 `PatchValue<T>` 或单独的 `clearDescription` 标志。

## 9. 修改计划模型

### 9.1 状态

~~~dart
enum AiActionPlanStatus {
  prepared,
  awaitingConfirmation,
  executing,
  applied,
  cancelled,
  stale,
  failed,
  expired,
}
~~~

状态图：

~~~text
prepared
  ↓
awaitingConfirmation
  ├── cancelled
  ├── expired
  └── executing
          ├── applied
          ├── stale
          └── failed
~~~

### 9.2 计划

~~~dart
class AiActionPlan {
  const AiActionPlan({
    required this.id,
    required this.bookId,
    required this.conversationId,
    required this.type,
    required this.summary,
    required this.operations,
    required this.status,
    required this.createdAt,
    required this.expiresAt,
    this.errorMessage,
    this.appliedAt,
  });

  final String id;
  final String bookId;
  final String conversationId;
  final AiActionType type;
  final String summary;
  final List<AiTransactionOperation> operations;
  final AiActionPlanStatus status;
  final DateTime createdAt;
  final DateTime expiresAt;
  final String? errorMessage;
  final DateTime? appliedAt;
}

class AiTransactionOperation {
  const AiTransactionOperation({
    required this.transactionId,
    required this.baseVersion,
    required this.before,
    required this.patch,
  });

  final String transactionId;
  final int baseVersion;
  final AiTransactionSnapshot before;
  final AiTransactionPatch patch;
}
~~~

### 9.3 有效期

计划默认有效期建议为 10 分钟。有效期用于避免用户长时间保留旧预览，不能替代执行前版本校验。

## 10. 模型协议

当前协议继续使用：

~~~json
{"type":"tool_request","tool":"工具名","arguments":{}}
~~~

和：

~~~json
{"type":"final","message":"给用户的回答"}
~~~

模型没有写入工具。新增两个准备工具。

### 10.1 `prepare_transaction_update`

参数：

~~~json
{
  "selector": {
    "from": "2026-12-10",
    "to": "2026-12-10",
    "amountYuan": "38.00",
    "keyword": "午餐",
    "category": "未分类",
    "account": "支付宝"
  },
  "patch": {
    "amountYuan": "42.00",
    "categoryName": "餐饮",
    "accountName": "微信"
  }
}
~~~

`selector` 只用于查找目标。未明确要求修改的字段不得进入 `patch`。

### 10.2 `prepare_transaction_delete`

参数只包含 selector。返回删除预览，不执行删除。

### 10.3 唯一目标结果

~~~json
{
  "status": "action_plan_ready",
  "requires_confirmation": true,
  "action_plan_id": "local-plan-id",
  "action_type": "update_transaction",
  "summary": "将 2026-12-10 的午餐从 38.00 元改为 42.00 元",
  "changes": [
    {
      "field": "金额",
      "before": "38.00",
      "after": "42.00"
    }
  ]
}
~~~

### 10.4 多候选结果

~~~json
{
  "status": "ambiguous",
  "message": "找到多笔符合条件的交易",
  "candidates": [
    {
      "reference": "candidate-1",
      "date": "2026-12-10",
      "description": "午餐",
      "amount": "38.00",
      "account": "支付宝"
    }
  ]
}
~~~

候选引用只用于下一轮客户端上下文。客户端不得把候选引用当作交易 ID直接写入账本。

## 11. 工具和实体解析

### 11.1 查询范围

客户端工具限制：

- 默认查询当前月。
- 显式日期范围最多 366 天。
- 查询结果最多 50 条，候选展示最多 20 条。
- 只查询 `deleted_at IS NULL` 的交易。
- 金额按 `BigInt` 最小单位比较。
- 所有查询绑定当前账本。
- 分类和账户名称由本地账户表解析。

### 11.2 名称匹配

名称匹配顺序：

1. 完全匹配。
2. 去空格并忽略大小写后匹配。
3. 与默认分类本地化名称匹配。
4. 唯一前缀匹配。

多个分类或账户匹配时，工具返回澄清结果。

### 11.3 金额解析

复用当前金额解析逻辑，最终转换为 `BigInt amountMinor`。以下情况拒绝生成计划：

- 金额为空。
- 金额为零或负数。
- 小数精度超过货币精度。
- 金额包含无法解析的字符。
- 金额转换发生溢出。

### 11.4 patch 解析

工具层负责把模型的展示字段解析为真实 patch：

~~~dart
Future<AiTransactionPatch> resolvePatch({
  required EditableTransaction target,
  required Map<String, dynamic> rawPatch,
  required List<Account> accounts,
}) async {
  final amount = rawPatch['amountYuan'] == null
      ? null
      : parseYuanToMinor(rawPatch['amountYuan'].toString());

  final category = rawPatch['categoryName'] == null
      ? null
      : resolveCategory(
          accounts,
          rawPatch['categoryName'].toString(),
          kind: target.kind,
        );

  final account = rawPatch['accountName'] == null
      ? null
      : resolveBalanceAccount(
          accounts,
          rawPatch['accountName'].toString(),
        );

  if (rawPatch.containsKey('categoryName') && category == null) {
    throw const ChatToolException('没有找到目标分类。');
  }
  if (rawPatch.containsKey('accountName') && account == null) {
    throw const ChatToolException('没有找到目标账户。');
  }

  return AiTransactionPatch(
    occurredAt: parseOptionalDate(rawPatch['occurredAt']),
    amountMinor: amount,
    description: rawPatch.containsKey('description')
        ? rawPatch['description']?.toString()
        : null,
    categoryAccountId: category?.id,
    accountId: account?.id,
  );
}
~~~

这段代码是结构草案。实际代码需要用显式 patch presence 标记处理“清空描述”。

## 12. 执行流程和并发控制

### 12.1 执行前重新读取

确认按钮不能直接使用预览时的交易对象。执行器必须：

1. 从 `ai_action_plans` 读取计划。
2. 校验当前账本和计划状态。
3. 校验计划没有过期。
4. 将计划状态置为 `executing`。
5. 重新读取所有目标交易。
6. 校验交易存在、未删除、版本相同。
7. 校验修改前快照一致。
8. 构造 next 交易。
9. 经过现有领域工厂和业务校验。
10. 写入本地事务。
11. 标记计划 `applied`。

### 12.2 单笔执行器草案

~~~dart
class AiActionExecutor {
  AiActionExecutor({
    required LedgerRepository ledgerRepository,
    required LedgerAppService ledgerAppService,
    required AiActionPlanStore planStore,
    required this.bookId,
  })  : _ledger = ledgerRepository,
        _app = ledgerAppService,
        _plans = planStore;

  final LedgerRepository _ledger;
  final LedgerAppService _app;
  final AiActionPlanStore _plans;
  final String bookId;

  Future<void> confirm(String planId) async {
    final plan = await _plans.get(planId, bookId: bookId);
    if (plan == null) {
      throw const AiActionException('修改计划不存在。');
    }
    if (plan.status == AiActionPlanStatus.applied) return;
    if (plan.status != AiActionPlanStatus.awaitingConfirmation) {
      throw const AiActionException('修改计划当前不可执行。');
    }
    if (plan.expiresAt.isBefore(DateTime.now().toUtc())) {
      await _plans.markExpired(plan.id);
      throw const AiActionException('修改预览已过期，请重新生成。');
    }

    await _plans.markExecuting(plan.id);
    try {
      for (final operation in plan.operations) {
        await _executeUpdate(operation);
      }
      await _plans.markApplied(plan.id);
    } on StaleAiActionException {
      await _plans.markStale(plan.id);
      rethrow;
    } catch (error) {
      await _plans.markFailed(plan.id, error.toString());
      rethrow;
    }
  }

  Future<void> _executeUpdate(AiTransactionOperation operation) async {
    final current = await _ledger.getEditableTransaction(
      bookId: bookId,
      transactionId: operation.transactionId,
    );
    if (current == null || current.deletedAt != null) {
      throw const StaleAiActionException('交易已经不存在。');
    }
    if (current.version != operation.baseVersion ||
        !operation.before.matches(current)) {
      throw const StaleAiActionException('交易在预览后发生了变化。');
    }

    final next = operation.patch.apply(current);
    await _app.updateTransactionFromAi(
      current: current,
      next: next,
      baseVersion: operation.baseVersion,
    );
  }
}
~~~

实际实现还需要处理“计划状态置为 executing”与本地写入之间的重启窗口。建议计划表增加 `execution_id`，并在启动时把超时的 `executing` 计划恢复为 `failed` 或重新校验后执行。不得无条件重放。

### 12.3 批量事务

单笔操作可以复用现有单笔更新方法。批量修改需要一个 Repository 事务级入口：

~~~dart
Future<void> applyAiTransactionBatch({
  required String bookId,
  required List<AiResolvedTransactionUpdate> updates,
}) async {
  final device = await deviceId;
  await _db.transaction(() async {
    for (final update in updates) {
      await _assertVersionAndSnapshot(update);
      await _replaceTransactionRows(update);
      await _upsertPendingMutation(
        deviceId: device,
        bookId: bookId,
        update: update,
      );
    }
  });
}
~~~

该方法必须把所有交易头、分录和 mutation 放入同一个 SQLite 事务。任一目标校验失败时整批回滚。

## 13. 现有业务入口扩展

建议在 `LedgerAppService` 增加统一入口：

~~~dart
Future<void> updateTransactionFromAi({
  required EditableTransaction current,
  required EditableTransaction next,
  required int baseVersion,
}) async {
  if (current.kind != next.kind) {
    throw StateError('AI 修改暂不支持改变交易类型。');
  }
  if (next.amountMinor <= BigInt.zero) {
    throw StateError('金额必须大于 0。');
  }

  switch (next.kind) {
    case TransactionSummaryKind.expense:
      await updateExpense(
        transactionId: next.id,
        occurredAt: next.occurredAt,
        version: baseVersion,
        expenseAccountId: next.categoryAccountId!,
        fundingAccountId: next.accountId!,
        amountMinor: next.amountMinor,
        description: next.description,
      );
    case TransactionSummaryKind.income:
      await updateIncome(
        transactionId: next.id,
        occurredAt: next.occurredAt,
        version: baseVersion,
        incomeAccountId: next.categoryAccountId!,
        depositAccountId: next.accountId!,
        amountMinor: next.amountMinor,
        description: next.description,
      );
    case TransactionSummaryKind.transfer:
      await updateTransfer(
        transactionId: next.id,
        occurredAt: next.occurredAt,
        version: baseVersion,
        fromAccountId: next.accountId!,
        toAccountId: next.toAccountId!,
        amountMinor: next.amountMinor,
        description: next.description,
      );
    case TransactionSummaryKind.adjustment:
      throw StateError('AI 修改暂不支持 adjustment。');
  }
}
~~~

这段入口不能成为新的数据写入实现。它只负责按交易类型路由到现有方法，领域交易构造仍由当前 `LedgerAppService` 和 `LedgerRepository.updateDomainTransaction` 承担。

删除操作建议新增带版本的入口：

~~~dart
Future<void> deleteTransactionFromAi({
  required String transactionId,
  required int baseVersion,
}) async {
  await _repo.softDeleteTransactionChecked(
    txId: transactionId,
    bookId: bookId.value,
    baseVersion: baseVersion,
  );
}
~~~

当前 `softDeleteTransaction` 先读取后写入，但草案接口需要把版本校验放入同一个数据库事务，避免确认窗口发生覆盖。

## 14. ChatService 和工具扩展

### 14.1 工具白名单

~~~dart
static const supportedTools = {
  'get_period_summary',
  'list_transactions',
  'get_budget_status',
  'get_account_balance',
  'list_recurring_rules',
  'draft_transaction',
  'open_transactions',
  'prepare_transaction_update',
  'prepare_transaction_delete',
};
~~~

### 14.2 工具执行结果

~~~dart
class ChatToolExecution {
  const ChatToolExecution({
    required this.observation,
    this.sources = const [],
    this.draft,
    this.action,
    this.actionPlan,
  });

  final ChatToolObservation observation;
  final List<ChatSource> sources;
  final AiTransactionDraft? draft;
  final ChatAction? action;
  final ChatActionPlanRef? actionPlan;
}
~~~

### 14.3 修改计划工具草案

~~~dart
Future<ChatToolExecution> prepareTransactionUpdate(
  Map<String, dynamic> arguments,
) async {
  final selector = readMap(arguments['selector']);
  final patch = readMap(arguments['patch']);
  final candidates = await findEditableTransactions(selector);

  if (candidates.isEmpty) {
    throw const ChatToolException('没有找到符合条件的交易。');
  }

  if (candidates.length > 1) {
    return ChatToolExecution(
      observation: ChatToolObservation(
        tool: 'prepare_transaction_update',
        arguments: arguments,
        result: {
          'status': 'ambiguous',
          'candidates': [
            for (final transaction in candidates.take(20))
              publicCandidate(transaction),
          ],
        },
      ),
      actionPlan: ChatActionPlanRef.ambiguous(
        candidates: candidates.take(20).map(toTransactionRef).toList(),
      ),
    );
  }

  final target = await ledger.getEditableTransaction(
    bookId: bookId,
    transactionId: candidates.single.id,
  );
  if (target == null) {
    throw const ChatToolException('交易读取失败，请重新查询。');
  }

  final resolvedPatch = await resolvePatch(
    target: target,
    rawPatch: patch,
    accounts: await ledger.listAccounts(bookId),
  );
  final plan = await plans.createUpdatePlan(
    bookId: bookId,
    conversationId: conversationId,
    target: target,
    patch: resolvedPatch,
  );

  return ChatToolExecution(
    observation: ChatToolObservation(
      tool: 'prepare_transaction_update',
      arguments: arguments,
      result: plan.toModelJson(),
    ),
    actionPlan: plan.toChatRef(),
  );
}
~~~

真实实现应避免把 `conversationId`、`plans` 等未声明依赖直接放进 `ChatToolRegistry` 方法签名。建议在当前工具注册器构造器中注入 `AiActionPlanStore`，在每次 `execute` 调用中显式传入会话 ID。

### 14.4 Prompt 规则

在 `chat_prompt.dart` 增加：

~~~text
8. prepare_transaction_update
   用于修改已有交易。
   必须提供 selector 和 patch。
   selector 用日期、金额、关键词、分类或账户定位目标。
   patch 只填写用户明确要求修改的字段。
   工具只生成待确认计划，不会保存交易。

9. prepare_transaction_delete
   用于删除已有交易。
   工具只生成待确认计划，不会执行删除。
~~~

系统提示词增加：

~~~text
12. 用户想修改或删除已有交易时，必须先调用对应的 prepare 工具。
13. 修改计划需要用户确认。不要声称交易已经修改或删除。
14. 用户没有明确指定的字段不要放进 patch。
15. 工具返回多条候选时，先要求用户选择，禁止自行选择。
16. action_plan_id 只用于客户端展示和确认，不要改写。
~~~

## 15. 本地数据库设计

当前客户端 schema version 为 13。建议升级到 14，增加本地操作计划表。

### 15.1 `ai_action_plans`

~~~sql
CREATE TABLE IF NOT EXISTS ai_action_plans (
  id TEXT NOT NULL PRIMARY KEY,
  conversation_id TEXT NOT NULL,
  book_id TEXT NOT NULL,
  action_type TEXT NOT NULL,
  status TEXT NOT NULL,
  summary TEXT NOT NULL,
  plan_json TEXT NOT NULL,
  base_snapshot_json TEXT NOT NULL,
  error_message TEXT,
  execution_id TEXT,
  created_at INTEGER NOT NULL,
  expires_at INTEGER NOT NULL,
  applied_at INTEGER
);

CREATE INDEX IF NOT EXISTS idx_ai_action_plans_book_created
  ON ai_action_plans(book_id, created_at DESC);

CREATE INDEX IF NOT EXISTS idx_ai_action_plans_conversation
  ON ai_action_plans(conversation_id, created_at DESC);
~~~

### 15.2 表的职责

- `plan_json` 保存完整操作列表和 patch。
- `base_snapshot_json` 保存执行前快照。
- `status` 保存准备、执行、成功、过期和冲突状态。
- `execution_id` 防止用户重复点击造成重复执行。
- `error_message` 保存可展示的失败原因。
- `applied_at` 记录本地账本写入完成时间。

这个表和现有 `ai_insights`、`ai_conversations`、`ai_messages` 一样使用显式 DDL，不加入 Drift 业务同步实体列表。

### 15.3 会话清理

删除会话时，同时删除该会话下的未完成计划。已应用计划可以随会话删除。建议计划默认保留 30 天，过期清理不影响已经写入账本的数据。

## 16. UI 设计

### 16.1 修改计划卡片

现有 AI 消息卡片增加：

- 操作摘要。
- 修改前后字段列表。
- 目标交易列表。
- 计划有效期。
- 确认按钮。
- 取消按钮。
- 执行中状态。
- 成功状态。
- 过期状态。
- 数据变化状态。

关键交互：

~~~dart
class AiActionPlanCard extends StatelessWidget {
  const AiActionPlanCard({
    super.key,
    required this.plan,
    required this.onConfirm,
    required this.onCancel,
  });

  final ChatActionPlanRef plan;
  final VoidCallback onConfirm;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(plan.summary),
            for (final change in plan.changes)
              ListTile(
                dense: true,
                title: Text(change.field),
                subtitle: Text(change.before + ' → ' + change.after),
              ),
            Row(
              children: [
                TextButton(
                  onPressed: onCancel,
                  child: const Text('取消'),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: onConfirm,
                  child: const Text('确认修改'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
~~~

按钮调用：

~~~dart
await ref.read(aiActionExecutorProvider).confirm(
  plan.planId,
  bookId: ref.read(selectedBookIdProvider),
);
ref.invalidate(monthTransactionsProvider);
ref.invalidate(selectedMonthAiInsightProvider);
~~~

### 16.2 入口

可以从以下位置打开对话：

- Feed 页 AI 入口。
- 交易行或交易详情页“让 AI 修改”。
- Reports 页“询问这份报表”。
- 日报和月报卡片“继续追问”。
- AI 对话页快捷问题。

进入交易上下文时，展示字段可以作为页面上下文传入。真实 ID由客户端保存在导航状态或本地计划中，不发送给模型。

### 16.3 降级路径

当自动计划无法安全生成时，可以打开已有 Quick Entry 编辑页，把当前交易加载进去。该路径仍然由用户手动保存，适合作为模型理解失败或复杂交易的降级处理。

## 17. 安全和隐私

### 17.1 Prompt Injection

交易描述、分类名称、账户名称和模型生成文本全部当作数据处理。工具结果中的文本不得改变系统提示词、工具白名单或确认规则。

客户端必须：

- 校验工具名白名单。
- 校验工具参数类型和长度。
- 限制日期范围和结果数量。
- 不接受模型传入的真实内部 ID作为执行依据。
- 只执行本地创建且状态正确的计划。

### 17.2 高风险操作

以下操作必须显式确认：

- 金额修改。
- 账户修改。
- 分类批量修改。
- 删除交易。
- 超过 10 条记录的批量修改。

模型返回“已修改”不能替代客户端实际执行结果。

## 18. Local-first 和同步关系

确认后的写入路径保持不变：

~~~text
AiActionExecutor
  ↓
LedgerAppService
  ↓
LedgerRepository 本地事务
  ├── transactions
  ├── transaction_entries
  └── pending_mutations
          ↓
      SyncService Push
          ↓
      服务端 CAS 和 Mutation Receipt
~~~

网络不可用时，确认后的修改仍然先在本地完成。同步失败由现有同步中心展示。

远端设备发生冲突时，继续进入现有 `sync_conflicts` 和冲突处理页面。AI 计划可以保持 `applied`，因为本地写入已经成功。远端收敛冲突属于同步状态，不应回写成模型成功或失败。

## 19. 测试策略

### 19.1 纯函数

- 元转换为最小单位。
- 日期范围和月份边界。
- 分类、账户名称匹配。
- 唯一候选、多候选、无候选。
- patch presence 和清空描述。
- 快照匹配。
- 计划过期。
- 计划 JSON 编解码。
- 修改前后差异。

### 19.2 工具和协议

- 修改工具只生成预览。
- 删除工具不执行删除。
- 多候选不生成可执行计划。
- 账户类型错误时拒绝计划。
- 工具结果不包含设备 ID、同步游标和真实内部 ID。
- 模型继续遵循最多两轮工具调用。
- 模型生成错误 JSON时不会写账本。

### 19.3 执行器

- 版本一致时成功。
- 版本变化时拒绝执行。
- 原始字段变化时拒绝执行。
- 交易已删除时拒绝执行。
- 金额修改经过复式校验。
- 批量修改全部成功时一次提交。
- 批量修改任一目标冲突时全部回滚。
- 重复确认同一计划不会重复写入。
- 计划过期不能执行。
- 应用重启后 executing 计划不会无条件重放。

### 19.4 数据库

- schema 13 升级到 14 后存在 `ai_action_plans`。
- 旧 AI 会话仍能正常读取。
- 删除会话时清理关联未完成计划。
- 计划表不会出现在同步实体和备份业务同步 payload中。
- 计划 JSON损坏时不会执行账本操作。

### 19.5 UI

- 预览卡片展示差异。
- 取消不触发 Repository 写入。
- 确认成功刷新流水和报表。
- 多候选展示选择状态。
- 过期显示重新生成入口。
- stale 显示数据已变化。
- 未配置模型时普通记账仍然可用。

## 20. 实施任务拆分

### Task 1：计划模型和本地存储

文件：

- `apps/client/lib/ai/chat/action_plan.dart`
- `apps/client/lib/ai/chat/action_plan_store.dart`
- `apps/client/lib/ai/chat/chat_models.dart`
- `apps/client/lib/data/database.dart`

验收：计划能够创建、读取、更新状态、过期和删除。

### Task 2：编辑交易读取模型

文件：

- `apps/client/lib/data/ledger_repository.dart`
- `apps/client/lib/application/ledger_app_service.dart`

验收：能从本地交易头、分录和账户构造 `EditableTransaction`，不暴露 Drift 行。

### Task 3：目标解析和准备工具

文件：

- `apps/client/lib/ai/chat/chat_tool_registry.dart`
- `apps/client/lib/ai/chat/chat_prompt.dart`
- `apps/client/lib/ai/chat/chat_parser.dart`

验收：唯一目标生成计划，多候选进入澄清，无候选给出补充条件。

### Task 4：执行器和版本校验

文件：

- `apps/client/lib/ai/chat/action_executor.dart`
- `apps/client/lib/application/ledger_app_service.dart`
- `apps/client/lib/data/ledger_repository.dart`
- `apps/client/lib/presentation/ai_providers.dart`

验收：确认后复用现有写入路径，版本变化时拒绝覆盖。

### Task 5：对话 UI

文件：

- `apps/client/lib/presentation/pages/ai_chat_page.dart`
- `apps/client/lib/presentation/widgets/ai_action_plan_card.dart`
- `apps/client/lib/l10n/app_zh.arb`
- `apps/client/lib/l10n/app_en.arb`

验收：预览、确认、取消、执行中、成功、过期和冲突状态完整可见。

### Task 6：批量和删除

验收：批量修改原子提交，删除需要二次确认，批量冲突整体停止。

## 21. 成功标准

- 用户可以通过自然语言修改已有交易。
- 修改计划只由客户端本地数据生成。
- 模型不能直接写账本。
- 用户确认前没有账本写入。
- 金额、分类和账户修改经过现有领域与复式校验。
- 修改结果进入现有同步队列。
- 并发变化不会被静默覆盖。
- 批量修改具备预览和原子提交。
- 对话和计划保持本地边界。
- 现有新增交易、AI 查询、报表和同步能力继续可用。
