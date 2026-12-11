# ADR-023：客户端 AI 生成修改计划并经确认写入账本

* 状态：Accepted
* 日期：2026-12-11
* 相关：[AI 修改账本数据设计](../design/ai-ledger-modification.md)、[ADR-004](./004-local-first.md)、[ADR-006](./006-double-entry.md)、[ADR-008](./008-conflict-resolution.md)、[ADR-021](./021-client-side-ai-insights.md)、[ADR-BE-010](./be-010-optimistic-versioning.md)

## 背景

Ledgerly 已经在客户端实现 BYOK AI 对话、账本查询工具和新增交易草稿。现有对话可以回答账本问题，也可以将自然语言记账请求转换成 Quick Entry 草稿。

已有交易修改的风险高于新增草稿。一个自然语言请求可能同时涉及目标交易定位、金额转换、分类和账户匹配、复式分录重建、并发版本和同步 mutation。模型输出必须经过客户端业务层处理，才能满足 Ledgerly 的数据正确性和 Local-first 约束。

相关约束如下：

1. Drift 本地数据库是客户端 UI 的业务数据源。
2. 交易由交易头和多条分录组成。
3. 同币种交易必须满足复式平衡。
4. 交易更新使用版本号进行乐观并发控制。
5. 本地业务数据和 `pending_mutations` 必须在同一事务中完成。
6. AI Key由用户提供并保存在客户端。
7. AI 洞察、会话和操作计划属于本地数据，不参与业务同步。

## 决策

### 1. AI 只生成修改计划

AI 负责识别意图、提取条件、选择查询工具和生成修改说明。

客户端负责查询当前账本、解析交易和账户、生成真实操作计划、校验金额和领域不变量、校验版本，并在用户确认后执行写入。

模型响应中不提供直接写入工具。

### 2. 写入必须经过预览和确认

所有已有交易的修改和删除都生成 `AiActionPlan`。计划至少保存：

- 当前账本。
- 当前对话。
- 目标交易。
- 目标版本。
- 修改前快照。
- 修改 patch。
- 操作摘要。
- 有效期。
- 执行状态。

只有 `awaitingConfirmation` 状态的计划允许进入执行器。

### 3. 复用现有业务写入路径

AI 执行器通过 `LedgerAppService` 调用已有交易更新和删除能力。需要批量原子提交时，在 `LedgerRepository` 增加事务级入口。AI 层不得直接操作 Drift 表。

### 4. 使用本地实体解析和版本校验

模型只提供自然语言 selector 和 patch。真实账户 ID、分类 ID、交易 ID和版本号由客户端从当前账本本地数据生成。

执行前重新读取目标，校验交易属于当前账本、仍存在、未删除、版本一致且关键原始字段未变化。任何校验失败都将计划标记为 `stale`，由用户重新生成。

### 5. 修改结果进入现有同步协议

确认后的修改先写入本地交易、分录和 `pending_mutations`。远端同步继续沿用 Push/Pull、Mutation Receipt、CAS 和冲突页面。

会话、工具结果和操作计划不进入 Change Log 和业务同步协议。

### 6. 首期只支持交易对象

首期支持修改金额、日期、描述、分类和收付款账户，支持删除交易和批量修改分类。

预算、周期规则、分类名称、账户名称和家庭权限放入后续阶段。

## 方案细节

### 修改流程

~~~text
用户输入自然语言
  ↓
ChatService 请求 prepare_transaction_update
  ↓
ChatToolRegistry 查询本地交易
  ↓
唯一目标 → 生成 AiActionPlan
多目标   → 返回候选并要求选择
无目标   → 要求补充条件
  ↓
AiChatPage 展示修改前后预览
  ↓
用户确认
  ↓
AiActionExecutor 重新读取并校验版本
  ↓
LedgerAppService 构造领域交易
  ↓
LedgerRepository 本地事务写入
  ↓
刷新流水和 AI 洞察
~~~

### 计划状态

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

### 工具白名单

新增：

- `prepare_transaction_update`
- `prepare_transaction_delete`

工具只返回计划或候选列表，不写账本。

### 幂等规则

- 每个计划使用唯一 `actionPlanId`。
- 已进入 `executing` 的计划不能被第二次执行。
- 每个底层 mutation继续使用现有 `mutationId`。
- 重复确认已应用计划时返回已完成结果。
- 网络重试继续使用 Mutation Receipt。

## 数据结构

建议客户端 schema 从 13 升级到 14，增加本地表：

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
~~~

该表和现有 `ai_insights`、`ai_conversations`、`ai_messages` 一样使用显式 DDL，不加入 Drift 业务同步实体列表。

## 关键接口草案

~~~dart
abstract interface class AiActionPlanStore {
  Future<AiActionPlan> createUpdatePlan({
    required String conversationId,
    required String bookId,
    required EditableTransaction target,
    required AiTransactionPatch patch,
  });

  Future<AiActionPlan?> get(String id, {required String bookId});

  Future<void> markExecuting(String id);

  Future<void> markApplied(String id);

  Future<void> markStale(String id);

  Future<void> markFailed(String id, String message);

  Future<void> markExpired(String id);
}
~~~

~~~dart
abstract interface class AiActionExecutor {
  Future<void> confirm(String planId, {required String bookId});

  Future<void> cancel(String planId, {required String bookId});
}
~~~

~~~dart
Future<void> updateTransactionFromAi({
  required EditableTransaction current,
  required EditableTransaction next,
  required int baseVersion,
}) async {
  if (current.kind != next.kind) {
    throw StateError('AI 修改暂不支持改变交易类型。');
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

## 取舍

### 方案 A：模型直接生成写入 mutation

不采用。模型需要理解内部账户 ID、版本号和复式分录结构，错误可能直接进入账本写入路径，也无法可靠处理本地并发变化。

### 方案 B：服务端提供 AI 修改 API

暂不采用。产品支持纯本地模式，AI Key采用 BYOK，客户端已经持有本地账本和完整业务写入能力。服务端代理会引入模型密钥、费用、审计、权限和纯本地模式兼容问题。

### 方案 C：直接打开已有交易编辑页

保留为降级路径。计划无法安全生成时，打开 Quick Entry 并加载当前交易，让用户通过现有编辑流程完成修改。

## 后果

### 正面影响

- 保持 Local-first 数据边界。
- 复用现有复式记账和同步逻辑。
- 模型错误不会绕过业务校验直接写入。
- 计划状态和交易版本能够解释执行结果。
- 纯本地模式可以使用完整修改能力。

### 成本

- 需要新增本地计划表和 schema 迁移。
- 需要为交易目标解析和 patch 编解码增加测试。
- 批量修改需要事务级 Repository API。
- 对话 UI需要处理确认、过期、冲突和执行失败。

## 安全不变量

1. 模型输出永远经过工具白名单解析。
2. 模型输出不能直接成为 Drift SQL、mutation payload或账户 ID。
3. 没有用户确认时，已有交易不会发生写入。
4. 执行前必须重新读取并校验交易版本。
5. 所有交易修改都经过领域工厂和复式校验。
6. 计划和会话数据不进入业务同步协议。
7. API Key、Token和内部同步字段不进入模型请求。

## 迁移和兼容

- 客户端 schema 从 13 升级到 14。
- 老版本客户端继续读取已有交易和现有 AI 会话。
- `pending_mutations` 格式保持兼容。
- 服务端无需新增 AI API。
- 新版本客户端在计划表不存在或迁移失败时，不得进入确认执行流程。

## 验收标准

- 单笔金额、日期、描述、分类和账户修改可以生成预览。
- 多候选交易不会自动选择。
- 用户取消不会产生本地写入。
- 用户确认后写入现有交易和分录。
- 版本变化时计划进入 `stale`，不会覆盖新数据。
- 批量修改全部成功或全部回滚。
- 删除使用现有软删除和同步语义。
- 重复确认不会产生重复 mutation。
- 修改结果继续进入同步队列。
- 会话和计划不会进入业务同步数据。
