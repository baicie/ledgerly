# ADR-024：AI 代理自主执行与通用数据修改工具

* 状态：Accepted
* 日期：2026-12-11
* 相关：[AI 代理自主执行与写工具设计](../design/ai-agent-autonomy-and-write-tools.md)、[ADR-021](./021-client-side-ai-insights.md)、[ADR-023](./023-client-side-ai-ledger-modification.md)、[ADR-004](./004-local-first.md)、[ADR-006](./006-double-entry.md)、[ADR-008](./008-conflict-resolution.md)

## 背景

v0.0.23 已支持 AI 生成交易修改计划，但对话代理仍存在三个问题：

1. 提示词把“生成预览”和“写入账本”混为一谈，模型会在读取流水或生成 `prepare_*` 计划前反复请求许可。
2. 每条用户消息最多两轮工具调用，复杂流程容易在查询后没有余额生成计划。
3. 计划只支持交易更新和删除，无法修改预算、分类、账户，也不能通过计划新建交易。

用户明确要求：

- 读取和预览不要反复询问。
- 提供显式开启的完全自主模式。
- 提供预算、增加预算、分类等更多写工具。

## 决策

### 1. 读取、预览和写入分离

`get_*`、`list_*`、`open_transactions`、`draft_transaction` 和 `prepare_*` 都是本地安全操作：

- 读取工具不修改业务数据。
- `prepare_*` 只生成 `AiActionPlan`，不写账本。
- 调用这些工具前禁止模型询问“是否允许/要不要/可以吗”。
- 用户回复“可以/确认/继续”视为对上一轮待办的授权，客户端可直接续接计划，不再调用模型生成重复计划。

只有产生真实写入的客户端执行阶段才受确认式或自主式策略约束。

### 2. 将工具额度改为每条用户消息六轮

单条用户消息最多执行六轮工具。该额度用于支持“查询分类 → 查询流水 → 生成计划 → 返回结果”等链路。

若模型仍错误地请求许可，客户端最多纠正两次：在下一轮上下文中明确要求直接调用工具。

> 后续修订（2026-12-12）：工具额度已从六轮提升至十二轮，集中定义在
> `apps/client/lib/ai/chat/chat_prompt.dart` 的 `defaultChatToolRounds`，便于后续调整。

### 3. 两种执行模式

新增 `AiChatExecutionMode`：

- `confirm`：默认。计划停留在 `awaitingConfirmation`，由计划卡片确认后执行。
- `autonomous`：显式开启。计划生成后，客户端立即调用现有 `AiActionExecutor` 执行。

自主模式不是“模型直接写库”：

- 模型仍只能调用本地工具生成计划。
- 客户端重新校验账本、实体快照、交易版本、金额和领域约束。
- 执行仍经过计划 CAS、单事务提交、`pending_mutations` 和现有同步链路。
- 执行前重新读取当前设置；用户在请求过程中关闭自主模式后不得继续写入。
- 自动执行成功或失败都会立即持久化一条工具 observation 和一条可见回执，避免模型请求失败后丢失执行记录。
- 自主模式只基于当前用户消息中的明确写意图执行。解释、假设、查询、巡检类文本不会触发自动写入。
- 删除交易/预算始终保留计划卡确认，即使自主模式开启；批量普通修改最多自动执行 20 个目标。

### 4. 通用数据修改计划

不重写既有交易计划，在 `AiActionPlan` 中增加向后兼容的 `dataOperations`：

- `entity`：`transaction`、`budget`、`category`、`account`
- `mutation`：`create`、`update`、`delete`
- `before` / `after`：仅供本地执行和 stale 校验
- `changes`：脱敏后用于模型和 UI 展示

未知 `action_type` 不再回退为交易更新，而是拒绝加载。

### 5. 首批新增工具

- 只读：`list_categories`
- 新建交易：`prepare_transaction_create`
- 预算：`prepare_budget_create`、`prepare_budget_update`、`prepare_budget_delete`
- 分类：`prepare_category_create`、`prepare_category_update`
- 账户：`prepare_account_create`、`prepare_account_update`

首批不支持 AI 删除分类或账户。分类和账户改名会进入现有账户 mutation 同步队列；预算只写本地表。

### 6. 预算远端模式边界

预算页在配置远端 API 时使用服务端预算，不读取本地 `local_budgets`。因此 AI 预算写入工具只在纯本地模式开放；远端模式直接返回明确错误，避免“写入成功但页面看不到”。

## 后果

### 正面

- 日常读取和生成计划不再要求无意义的聊天确认。
- “可以/确认/全部”能稳定续接，不会重复生成计划。
- 自主模式显式、可暂停、可审计，但仍保留客户端业务校验。
- 预算、分类、账户和新建交易复用同一条计划与事务链路。

### 负面与限制

- 自主模式扩大了错误意图的真实写入风险，因此必须显式二次确认开启，并持续显示警示条。
- 预算、分类和账户没有交易版本号，只能使用完整快照校验 stale。
- 分类和账户删除、周期规则编辑等高风险或缺少可靠同步 API 的能力暂不开放。
- 远端预算 update/delete 接口补齐前，AI 不代理远端预算写入。
