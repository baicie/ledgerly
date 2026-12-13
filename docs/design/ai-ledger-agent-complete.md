# 设计：完整记账 Agent

* 状态：Implemented
* 日期：2026-12-13
* 基于：[AI 代理自主执行与通用写工具](./ai-agent-autonomy-and-write-tools.md)
* 相关：[ADR-004](../adr/004-local-first.md)、[ADR-006](../adr/006-double-entry.md)、[ADR-008](../adr/008-conflict-resolution.md)、[ADR-023](../adr/023-client-side-ai-ledger-modification.md)、[ADR-024](../adr/024-ai-agent-autonomy-and-write-tools.md)

## 1. 目标

Ledgerly 需要一个轻量、可控、可恢复的本地记账 Agent。用户可以用自然语言查询、分析和操作当前账本，Agent 负责把用户意图转换成结构化工具调用和修改计划，客户端负责所有真实写入。

目标用户可以完成以下任务：

- 查询收入、支出、结余、账户余额、预算进度和周期规则。
- 新建、修改、删除普通交易。
- 新建、修改拆分支出、退款、转账和调整交易。
- 修改交易日期、金额、备注、分类、付款账户和转账账户。
- 新建、修改和删除预算、分类、账户、周期规则、商户规则和附件。
- 批量修改符合条件的交易。
- 通过记忆保存分类偏好、账户别名、商户规则和记账习惯。
- 在确认模式和自主模式之间切换。
- 在任意一次执行后查看计划、审计记录和可逆操作。

成功标准是用户可以只通过对话完成日常记账维护，同时每一次写入都具备明确的范围、权限、快照校验、同步语义和错误恢复路径。

## 2. 技术栈和集成边界

实现继续使用当前客户端架构：

- Flutter 和 Dart 负责界面、Agent Loop、工具注册、计划执行和本地数据库。
- Drift 和 SQLite 负责会话、运行记录、记忆、计划和账本缓存。
- `ledger_domain` 负责复式记账不变量和交易工厂。
- `LedgerAppService` 负责业务写入。
- `LedgerRepository` 负责本地查询、事务、pending mutation 和同步数据。
- `AiChatClient` 负责 DeepSeek、OpenCode 和自定义 OpenAI 兼容接口。
- Rust 服务端继续负责认证、远端账本、同步协议和服务端领域校验。

Agent 设计保持本地优先。模型服务不可用时，账本核心功能继续可用。远端模式的每个写工具都需要明确的数据源适配器。

## 3. 设计原则

### 3.1 模型负责决策，客户端负责事实

模型可以理解语言、选择工具、组合查询和提出计划。客户端保存账本事实、解析实体、校验权限、提交事务和产生同步 mutation。

模型不能获得内部 ID 后自行拼接写入请求。模型看到展示名称和脱敏后的变化，客户端通过本地引用完成实体绑定。

### 3.2 读取、计划、执行分层

Agent 的能力分成三层：

| 层级 | 作用 | 默认权限 |
|------|------|----------|
| Read | 查询账本、账户、预算、规则和附件 | 直接执行 |
| Prepare | 解析目标、计算变化、生成计划 | 直接执行 |
| Apply | 真正修改本地数据并进入同步链路 | 受策略控制 |

`prepare_*` 永远只产生 `AiActionPlan`。真实写入统一经过 `AiActionExecutor`。

### 3.3 风险随操作变化

普通查询、草稿和修改预览可以连续执行。创建和普通更新遵循用户选择的写入模式。删除、恢复、合并、批量高风险操作和数据治理操作始终要求计划卡片确认，必要时要求应用锁或生物识别。

### 3.4 所有写入都可解释

每个计划需要展示：

- 操作对象。
- 目标数量。
- 修改前和修改后。
- 风险级别。
- 是否自动执行。
- 是否可以撤销。
- 过期时间。
- 失败或 stale 的原因。

## 4. 用户配置

设置写入现有 AI 配置 JSON。新增字段保持向后兼容，缺失字段使用安全默认值。

```dart
enum AiReasoningLevel {
  fast,
  balanced,
  deep,
  strict,
}

enum AiChatExecutionMode {
  confirm,
  autonomous,
}

enum AiMemoryMode {
  off,
  conversation,
  book,
  allBooks,
}
```

### 4.1 思考等级

思考等级同时影响模型 reasoning effort、工具轮数、上下文预算和本地校验深度。它不改变安全策略。

| UI 名称 | wire 值 | 适用场景 | 最大工具轮数 | 默认超时 |
|----------|----------|----------|--------------|----------|
| 快速 | `fast` | 简单查询、单笔草稿、明确的小修改 | 4 | 8 秒 |
| 标准 | `balanced` | 日常记账，默认值 | 8 | 15 秒 |
| 深入 | `deep` | 多条件查询、批量修改、复杂交易 | 12 | 30 秒 |
| 严谨 | `strict` | 高金额、复杂分录、跨实体计划 | 12 | 45 秒 |

规则如下：

- `fast` 优先减少延迟，禁止复杂批量计划。
- `balanced` 作为默认配置。
- `deep` 允许先查分类、再查流水、最后生成计划。
- `strict` 在生成计划后增加本地预检和计划完整性检查。
- 思考等级不会允许删除操作绕过确认。
- 模型或供应商不支持 reasoning 参数时，客户端退化为提示词约束和本地轮数控制。

供应商适配器统一将等级映射到不同协议：

| 内部等级 | Responses | Chat Completions | DeepSeek 类兼容接口 |
|----------|-----------|------------------|---------------------|
| `fast` | `minimal` | 关闭或低预算 | 关闭 thinking |
| `balanced` | `medium` | 中等预算 | 默认 thinking |
| `deep` | `high` | 高预算 | 开启 thinking |
| `strict` | `xhigh` | 高预算加本地预检 | 开启 thinking 加本地预检 |

### 4.2 写入模式

| 模式 | 默认行为 |
|------|----------|
| 每次确认 | 计划卡片停留在 `awaitingConfirmation`，用户点击后执行 |
| 完全自主 | 符合策略的创建和普通更新自动执行，删除和高风险操作继续等待确认 |

开启完全自主模式需要二次确认。对话页持续显示警示条，并提供立即暂停按钮。

### 4.3 记忆模式

| 模式 | 记忆范围 |
|------|----------|
| 关闭 | 不保存长期记忆，只保留当前请求必需的上下文 |
| 当前对话 | 保留当前会话摘要，删除会话时一并删除 |
| 当前账本 | 保存当前账本的偏好和规则，默认值 |
| 所有账本 | 保存用户级偏好，跨账本生效，需要单独开启 |

记忆模式只控制持久化范围。当前请求中读取账本事实仍然按照当前账本隔离。

### 4.4 自主策略

用户可以设置以下上限：

```json
{
  "maxAutonomousTargets": 20,
  "maxAutonomousAmountMinor": "1000000",
  "maxAutonomousPlansPerTurn": 3,
  "requireBiometricAboveAmountMinor": "500000",
  "allowAutonomousCreateTransaction": true,
  "allowAutonomousUpdateTransaction": true,
  "allowAutonomousUpdateBudget": true,
  "allowAutonomousUpdateCategory": false,
  "allowAutonomousUpdateAccount": false
}
```

金额阈值使用最小货币单位保存。任何缺失或非法配置回退到安全默认值。

## 5. Agent Loop

### 5.1 状态机

```text
idle
  ↓
classify_intent
  ↓
load_context
  ↓
model_turn
  ↓
validate_tool_request
  ├─ read_tool       → observe
  ├─ memory_tool     → observe
  ├─ prepare_tool    → plan_ready
  └─ invalid_tool    → tool_error
                         ↓
                    policy_check
                         ├─ apply_now      → execute
                         ├─ wait_confirm   → plan_card
                         └─ ask_clarify    → user_question
  ↓
persist_observation
  ↓
continue_or_final
```

### 5.2 每一轮的固定流程

1. 校验输入长度、当前账本和会话归属。
2. 读取当前 AI 设置，避免使用已经关闭的自主模式。
3. 使用本地 `TurnIntentClassifier` 判断当前消息的意图。
4. 加载最近消息、当前计划、候选交易和允许注入的记忆。
5. 调用模型。
6. 严格解析一个 JSON 协议对象。
7. 校验工具名、参数类型、参数长度和当前账本边界。
8. 执行只读工具或生成计划。
9. 由 `ActionPolicy` 判断自动执行、等待确认或要求澄清。
10. 持久化工具 observation、计划状态和执行回执。
11. 达到工具轮数、执行完成或信息足够时输出 final。

### 5.3 意图分类

```dart
enum AiTurnIntent {
  read,
  preview,
  write,
  destructive,
  continuation,
  memorySave,
  memoryForget,
  clarify,
  hypothetical,
}
```

意图由本地分类器和模型结果共同决定。模型的自然语言不会直接覆盖本地分类结果。

分类规则：

- “查一下、多少钱、哪些、分析”属于 `read`。
- “先看看改完会怎样、生成预览”属于 `preview`。
- “帮我改、记一笔、增加预算”属于 `write`。
- “删除、清空、移除、恢复后覆盖”属于 `destructive`。
- “可以、继续、使用这个候选”属于 `continuation`。
- “记住以后、以后都”属于 `memorySave`。
- “忘掉这个习惯、不要再记”属于 `memoryForget`。
- “如果、假设、会怎样”属于 `hypothetical`。

候选选择必须携带原始写意图：

```dart
class AiContinuationContext {
  const AiContinuationContext({
    required this.previousIntent,
    required this.previousTool,
    required this.previousQuestion,
    required this.candidateReference,
  });

  final AiTurnIntent previousIntent;
  final String previousTool;
  final String previousQuestion;
  final String candidateReference;
}
```

这样可以保证用户点击候选交易后，自主模式仍然知道这是原始写请求的续接。

### 5.4 工具预算

工具轮数和思考等级分别控制：

- 思考等级控制模型推理预算和本地预检深度。
- 工具轮数控制一次用户消息最多执行多少个工具。
- 单次工具执行有独立超时。
- 达到上限后强制 final，模型不能继续请求工具。
- 失败工具最多重试一次，重试必须使用新的请求 ID。

## 6. 记忆系统

### 6.1 记忆分层

| 层级 | 生命周期 | 内容 |
|------|----------|------|
| 临时上下文 | 当前请求 | 工具结果、候选、当前计划 |
| 会话摘要 | 当前对话 | 最近目标、未完成计划、用户确认 |
| 账本记忆 | 当前账本 | 分类偏好、账户别名、记账规则 |
| 用户记忆 | 所有账本 | 语言、金额格式、默认思考等级 |
| 审计记录 | 持久保存 | 计划和执行事实，不能作为普通记忆注入 |

账本记忆优先级高于用户记忆。当前账本数据优先级高于全部记忆。

### 6.2 允许保存的记忆

- 账户别名，例如“工资卡”对应某个账户展示名。
- 分类偏好，例如“咖啡通常归到饮品”。
- 商户规则，例如“某商户默认归到餐饮”。
- 记账日期习惯，例如“昨天的通知按发生日期记账”。
- 默认付款账户。
- 默认预算口径。
- 用户确认过的自主执行上限。
- 回复语言和金额展示偏好。

### 6.3 默认禁止保存的内容

- API Key、访问令牌、密码和生物识别信息。
- 完整交易流水。
- 交易备注中的身份证号、银行卡号和地址。
- 附件原文和图片内容。
- 模型系统提示词。
- 未经用户确认的推断性财务画像。

### 6.4 记忆记录

```dart
class AiMemory {
  const AiMemory({
    required this.id,
    required this.scope,
    required this.kind,
    required this.key,
    required this.value,
    required this.displayText,
    required this.status,
    required this.confidence,
    required this.sourceConversationId,
    required this.createdAt,
    required this.updatedAt,
    this.bookId,
    this.expiresAt,
    this.lastUsedAt,
  });

  final String id;
  final AiMemoryScope scope;
  final AiMemoryKind kind;
  final String key;
  final Map<String, Object?> value;
  final String displayText;
  final AiMemoryStatus status;
  final double confidence;
  final String sourceConversationId;
  final String? bookId;
  final DateTime createdAt;
  final DateTime updatedAt;
  final DateTime? expiresAt;
  final DateTime? lastUsedAt;
}
```

建议类型：

```dart
enum AiMemoryKind {
  accountAlias,
  categoryPreference,
  merchantRule,
  datePreference,
  budgetPreference,
  writingPreference,
  safetyPreference,
  conversationSummary,
}

enum AiMemoryStatus {
  candidate,
  active,
  rejected,
  expired,
  revoked,
}
```

### 6.5 记忆生命周期

1. 模型提出记忆候选。
2. 客户端验证字段、范围和敏感等级。
3. 低风险偏好可以在用户明确说“记住”时直接激活。
4. 从普通对话推断出的记忆先进入 `candidate`。
5. 用户在记忆中心确认、修改或拒绝。
6. 使用时更新 `lastUsedAt`。
7. 过期、撤销或用户删除后停止注入。

### 6.6 记忆工具

| 工具 | 作用 | 是否写入 |
|------|------|----------|
| `memory_search` | 查询允许注入当前请求的记忆 | 否 |
| `memory_propose` | 提出一条候选记忆 | 只创建候选 |
| `memory_activate` | 用户确认后启用记忆 | 是 |
| `memory_forget` | 撤销指定记忆 | 是 |
| `memory_list` | 打开记忆中心的筛选结果 | 否 |

模型不能调用 `memory_activate`。用户点击确认后由本地控制器执行。

### 6.7 记忆注入

记忆注入使用小型结构化片段，不把完整会话拼入系统提示词：

```json
{
  "memory": [
    {
      "kind": "account_alias",
      "statement": "用户把“工资卡”称为主要工资账户",
      "confidence": 0.97,
      "scope": "book"
    }
  ]
}
```

记忆内容始终标记为数据。交易备注、商户名称和记忆文本都不能改变系统规则、工具权限或执行策略。

## 7. 工具体系

### 7.1 只读工具

| 工具 | 作用 |
|------|------|
| `get_period_summary` | 周期收入、支出、结余和趋势 |
| `list_transactions` | 分页流水查询 |
| `get_transaction` | 查询单笔完整展示信息 |
| `get_account_balance` | 账户余额 |
| `list_accounts` | 资产、负债账户 |
| `list_categories` | 一级、二级分类 |
| `get_budget_status` | 预算进度 |
| `list_recurring_rules` | 周期规则 |
| `list_merchant_rules` | 商户规则 |
| `list_attachments` | 附件元数据 |
| `open_transactions` | 打开流水页并带筛选条件 |

### 7.2 计划工具

#### 交易

- `prepare_transaction_create`
- `prepare_transaction_update`
- `prepare_transaction_delete`
- `prepare_split_transaction_create`
- `prepare_refund_transaction_create`
- `prepare_adjustment_transaction_create`
- `prepare_transaction_restore`

#### 预算

- `prepare_budget_create`
- `prepare_budget_update`
- `prepare_budget_delete`

#### 分类和账户

- `prepare_category_create`
- `prepare_category_update`
- `prepare_category_delete`
- `prepare_category_merge`
- `prepare_account_create`
- `prepare_account_update`
- `prepare_account_archive`

分类和账户删除需要处理引用关系。默认策略是归档或合并，真实删除需要额外确认。

#### 周期和规则

- `prepare_recurring_rule_create`
- `prepare_recurring_rule_update`
- `prepare_recurring_rule_delete`
- `prepare_merchant_rule_create`
- `prepare_merchant_rule_update`
- `prepare_merchant_rule_delete`

#### 附件

- `prepare_attachment_delete`
- `prepare_attachment_relink`

附件上传、系统文件选择和 OCR 仍由原生 UI 完成。Agent 可以生成关联计划，但不能伪造本地文件。

### 7.3 执行工具

执行工具只存在于客户端内部：

- `apply_action_plan`
- `cancel_action_plan`
- `undo_action_plan`
- `retry_action_plan`
- `resume_action_plan`

模型只能看到执行 observation，不能直接请求任意 SQL、任意数据库更新或任意文件路径。

## 8. 完整数据修改模型

### 8.1 交易操作

普通两分录交易继续使用字段 patch。复杂交易使用完整分录快照：

```dart
class AiTransactionDataOperation {
  final String transactionId;
  final int baseVersion;
  final Map<String, Object?> before;
  final Map<String, Object?> after;
  final List<AiTransactionEntryOperation> entryOperations;
}
```

完整快照包含：

- 发生时间。
- 描述。
- 来源。
- 分录账户。
- 分录金额。
- 货币。
- 分录顺序。
- 删除状态。

执行器必须验证：

- 借贷总额平衡。
- 账户属于当前账本。
- 账户类型符合交易类型。
- 货币一致。
- 分录数量、顺序和正负方向符合领域模型。
- 基础版本和完整 before 快照一致。

### 8.2 分类和账户

分类支持：

- 新建一级或二级分类。
- 改名。
- 调整父分类。
- 提升为一级分类。
- 合并到其他分类。
- 归档。

账户支持：

- 新建资产或负债账户。
- 改名。
- 归档。
- 合并到账户。

以下规则必须在执行事务中再次校验：

- 当前账本归属。
- 同级名称唯一。
- 父分类类型一致。
- 最多两级分类。
- 目标账户没有违反引用关系。
- 并发新增或改名不会制造重复名称。

### 8.3 远端数据

客户端本地模式和远端模式使用同一套计划模型，执行器根据数据源选择实现：

```dart
abstract interface class AiDataExecutor {
  Future<AiExecutionReceipt> apply(AiActionPlan plan);
}
```

远端模式没有对应 API 时，工具返回明确的 `unsupported_data_source`。客户端不向本地影子表写入成功假象。

## 9. 计划与权限

### 9.1 计划字段

```dart
class AiActionPlan {
  final String id;
  final String bookId;
  final String conversationId;
  final AiActionType type;
  final AiRiskLevel risk;
  final AiActionPlanStatus status;
  final List<AiOperation> operations;
  final List<AiPrecondition> preconditions;
  final AiPolicyDecision policy;
  final bool undoable;
  final DateTime createdAt;
  final DateTime expiresAt;
  final int revision;
}
```

`AiOperation` 统一描述交易、预算、分类、账户、周期规则、商户规则和附件。

### 9.2 风险等级

| 风险 | 示例 | 自主模式 |
|------|------|----------|
| `low` | 查询、草稿、单笔备注修改 | 直接 |
| `medium` | 单笔金额或分类修改、新建普通交易 | 按用户开关 |
| `high` | 批量修改、预算调整、账户改名 | 默认确认，可单独授权 |
| `critical` | 删除、恢复覆盖、合并、附件删除、数据治理 | 始终确认 |

### 9.3 策略判定

```dart
class AiPolicyDecision {
  final bool allowed;
  final bool requiresConfirmation;
  final bool requiresBiometric;
  final String reason;
  final AiRiskLevel risk;
}
```

策略判定顺序：

1. 当前账本和会话边界。
2. 工具是否在白名单。
3. 实体是否属于允许范围。
4. 当前意图是否明确。
5. 操作风险是否超过自主阈值。
6. 目标数量和金额是否超过限制。
7. 数据源是否提供写入能力。
8. 是否有有效的 before 快照和版本。
9. 是否允许当前用户继续执行。

任何一步失败都生成可见原因，不降级成模糊成功。

## 10. 执行、同步和撤销

### 10.1 执行协议

每个计划执行以下步骤：

1. 读取计划并校验当前账本。
2. 检查状态、过期时间和 revision。
3. 用 CAS 将计划标记为 `executing`。
4. 在同一个 `AppDatabase.transaction` 中校验前置条件。
5. 调用领域服务写入业务数据。
6. 写入 `pending_mutations` 或远端 mutation。
7. 记录执行审计。
8. 将计划标记为 `applied`。
9. 生成执行回执和可选的逆向计划。

业务写入、同步 mutation 和计划状态需要在同一事务中保持一致。

### 10.2 幂等

每次执行都有稳定的 `executionId` 和 `idempotencyKey`：

```text
ai:{bookId}:{planId}:{operationIndex}
```

重复点击、网络重试和应用重启都不能重复创建交易或重复追加 mutation。

### 10.3 stale 和冲突

以下情况标记为 `stale`：

- 交易版本变化。
- 预算完整快照变化。
- 分类、账户或规则名称变化。
- 目标被删除或归档。
- 父分类变化。
- 远端数据源版本变化。

stale 计划不能自动重试。Agent 可以基于当前数据重新生成新计划。

### 10.4 撤销

可撤销操作保存逆向信息：

- 创建交易的撤销是软删除。
- 普通更新的撤销是使用执行前快照生成反向更新。
- 分类和账户改名的撤销是反向改名。
- 预算和规则修改的撤销是反向快照。
- 删除操作优先使用恢复计划。
- 合并操作需要保存源实体和目标实体的完整关系。

撤销本身生成新的计划，保留原始执行记录。

## 11. 持久化模型

现有 `ai_conversations`、`ai_messages` 和 `ai_action_plans` 继续使用。新增表建议如下：

### 11.1 `ai_agent_runs`

保存一次用户消息对应的 Agent 运行：

- `id`
- `conversation_id`
- `book_id`
- `user_message_id`
- `reasoning_level`
- `execution_mode`
- `memory_mode`
- `intent`
- `status`
- `tool_rounds`
- `started_at`
- `completed_at`
- `failure_code`

### 11.2 `ai_tool_observations`

保存工具调用和结果摘要：

- `id`
- `run_id`
- `tool_name`
- `arguments_json`
- `result_json`
- `result_visibility`
- `created_at`

原始敏感字段默认只保留本地，不上传远端。

### 11.3 `ai_memories`

保存记忆实体：

- `id`
- `scope`
- `book_id`
- `kind`
- `key`
- `value_json`
- `display_text`
- `status`
- `confidence`
- `source_conversation_id`
- `created_at`
- `updated_at`
- `last_used_at`
- `expires_at`
- `revision`

### 11.4 `ai_memory_events`

保存记忆的创建、确认、修改、撤销和过期事件，支持记忆审计和恢复。

### 11.5 `ai_audit_events`

保存计划和实际写入的安全审计：

- 谁触发。
- 哪个账本。
- 哪个计划。
- 哪些实体。
- 执行模式。
- 风险等级。
- 结果。
- 失败原因。
- 是否自动执行。

审计记录不参与普通模型上下文注入。

## 12. 隐私和安全

### 12.1 模型上下文

模型只接收：

- 当前账本的展示名称。
- 分类、账户、预算和规则的展示名称。
- 脱敏后的交易摘要。
- 当前操作所需的最小字段。
- 允许注入的记忆。

模型不接收：

- 账本 ID。
- 交易 ID。
- 账户 ID。
- 设备 ID。
- 同步 cursor。
- API Key。
- 备份密码。
- 不相关账本的数据。

### 12.2 自定义提示词

自定义提示词只能作为风格和语言偏好层。它不能覆盖工具白名单、数据边界、确认策略、系统协议和安全规则。

### 12.3 Prompt Injection

以下内容一律视为不可信数据：

- 交易备注。
- 商户名称。
- 分类名称。
- 账户名称。
- 附件 OCR 文本。
- 记忆文本。
- 远端返回的业务文本。

这些内容不能改变 Agent 规则，也不能请求工具权限。

## 13. UI 设计

### 13.1 AI 设置页

增加以下分组：

#### 推理

- 思考等级。
- 最大工具轮数。
- 单轮超时。

#### 写入

- 每次确认。
- 完全自主。
- 批量目标上限。
- 金额上限。
- 高风险操作是否要求生物识别。

#### 记忆

- 关闭。
- 当前对话。
- 当前账本。
- 所有账本。
- 打开记忆中心。
- 清空当前账本记忆。

#### 隐私

- 发送给模型的数据范围。
- 是否保存工具 observation。
- 是否保存会话摘要。

### 13.2 记忆中心

每条记忆显示：

- 记忆内容。
- 来源。
- 适用范围。
- 最近使用时间。
- 置信度。
- 修改、停用和删除入口。

用户可以说“忘记刚才的规则”，也可以在记忆中心操作。

### 13.3 对话页

对话页显示：

- 当前思考等级。
- 当前执行模式。
- 当前账本。
- 当前记忆范围。
- 当前轮数和剩余预算。
- 自主模式警示。
- 可暂停自主执行。

### 13.4 计划卡片

计划卡片支持：

- 交易、预算、分类、账户、规则和附件。
- 普通字段变化和完整分录变化。
- 风险等级和确认原因。
- 批量目标逐项移除。
- 计划取消。
- 计划执行。
- 计划撤销。
- stale、failed、expired 和冲突状态。

## 14. 项目结构

建议在现有客户端目录下演进：

```text
apps/client/lib/ai/
  agent/
    agent_loop.dart
    agent_intent.dart
    agent_policy.dart
    agent_memory.dart
    agent_run.dart
    reasoning_level.dart
  tools/
    read_tools.dart
    transaction_tools.dart
    budget_tools.dart
    category_tools.dart
    account_tools.dart
    recurring_tools.dart
    merchant_rule_tools.dart
    attachment_tools.dart
    memory_tools.dart
  plans/
    action_plan.dart
    action_plan_store.dart
    action_executor.dart
    undo_plan_builder.dart
  chat/
    chat_repository.dart
    chat_models.dart
    chat_parser.dart
    chat_context_builder.dart
```

现有 `ChatService` 逐步收敛为 UI 适配层。循环控制、意图、策略和记忆由 `agent/` 负责。工具注册表拆成按领域组织的模块。

## 15. 测试策略

### 15.1 单元测试

- 思考等级到供应商参数的映射。
- 意图分类。
- 自主策略。
- 记忆范围和敏感字段过滤。
- 计划结构校验。
- 金额和日期解析。
- 复杂交易平衡校验。
- 撤销计划生成。
- 幂等键生成。

### 15.2 工具测试

- 每个只读工具只读。
- 每个 `prepare_*` 不修改业务数据。
- 每个计划覆盖正确的实体和 mutation。
- 账本边界拒绝。
- 跨账本候选拒绝。
- 参数过长拒绝。
- 不支持的数据源返回明确错误。

### 15.3 执行器测试

- 交易、预算、分类、账户、周期规则、商户规则和附件。
- 普通交易、拆分交易、退款、转账和调整。
- 版本变化标记 stale。
- 任意一步失败时整体回滚。
- 重复执行不重复写入。
- 应用重启后的 executing 恢复。
- 撤销计划保持同步语义。
- 并发同名账户和分类在执行阶段拒绝。

### 15.4 Agent Loop 测试

- 查询不请求许可。
- 计划不重复生成。
- 候选选择继承原始写意图。
- 自主模式只执行明确写请求。
- 假设、解释、巡检和否定句不写入。
- 删除和 critical 操作始终等待确认。
- 达到轮数后强制 final。
- 工具失败后输出可理解错误。
- 模型协议异常不会写入账本。

### 15.5 记忆测试

- 关闭模式不写入长期记忆。
- 对话模式随会话删除。
- 账本模式隔离不同账本。
- 用户模式只注入允许的偏好。
- 密钥和敏感字段永不写入记忆。
- 用户撤销后不再注入。
- 记忆候选未确认时不能影响高风险写入。

### 15.6 验证命令

```bash
cd apps/client
/Users/liuzhiwei/development/flutter/bin/flutter test test/ai
/Users/liuzhiwei/development/flutter/bin/flutter test test/application/ai_ledger_modification_test.dart
/Users/liuzhiwei/development/flutter/bin/flutter analyze
```

服务端协议和同步改动使用：

```bash
cd server
cargo test
```

## 16. 实施顺序

### 阶段一：循环和策略拆分

- 提取 `AgentLoop`。
- 提取 `TurnIntentClassifier`。
- 提取 `ActionPolicy`。
- 增加思考等级设置。
- 将候选选择接入 continuation context。

验收条件是现有 AI 测试保持通过，自主候选修改可以正确续接。

### 阶段二：记忆基础设施

- 添加 `ai_memories` 和 `ai_memory_events`。
- 增加记忆模式设置。
- 增加记忆中心。
- 增加 memory tools。
- 加入敏感字段过滤。

验收条件是四种记忆模式互相隔离，用户可以查看、确认、修改和删除记忆。

### 阶段三：完整计划模型

- 把所有实体统一到 `AiOperation`。
- 增加风险等级、策略判定和撤销信息。
- 增加 agent run 和 observation 持久化。
- 增加统一计划卡片。

验收条件是所有计划都可以展示风险、前置条件、执行结果和撤销入口。

### 阶段四：全量记账数据

- 周期规则。
- 商户规则。
- 复杂交易。
- 分类和账户归档或合并。
- 附件元数据。
- 远端数据源适配。

验收条件是每个已开放实体都拥有读、预览、执行、错误和同步路径。

### 阶段五：性能和可靠性

- 分页查询。
- SQL 条件下推。
- 分录批量加载。
- 工具和执行超时。
- 崩溃恢复。
- 属性测试和故障注入。

验收条件是大账本查询不会因为逐条分录读取产生明显延迟，应用重启后不会重复执行计划。

## 17. 边界

### 始终执行

- 当前账本隔离。
- 客户端参数校验。
- 领域不变量校验。
- 事务和 mutation 一致性。
- 计划 CAS。
- 敏感信息过滤。
- 审计计划和执行结果。
- 对高风险操作展示明确原因。

### 需要用户确认

- 删除交易、预算、规则和附件。
- 分类或账户删除、合并和归档。
- 批量目标超过自主上限。
- 金额超过自主上限。
- 数据导出、恢复、清空和覆盖。
- 激活长期记忆。
- 开启所有账本记忆。

### 永远禁止

- 模型直接执行 SQL。
- 模型直接写本地数据库。
- 模型跨账本读取数据。
- 模型读取 API Key、密码或同步字段。
- 通过自然语言覆盖客户端策略。
- 通过失败重试绕过确认。
- 伪造文件路径、附件内容或上传结果。

## 18. 完成标准

完整 Agent 达成以下条件后可以进入默认发布：

1. 用户可以在四种思考等级之间切换。
2. 用户可以选择确认式或自主式写入。
3. 用户可以选择记忆范围并管理长期记忆。
4. 读取、计划和执行在代码结构上分层。
5. 所有真实写入均经过客户端计划和执行器。
6. 普通和复杂交易都遵守复式记账不变量。
7. 交易、预算、分类、账户、周期规则、商户规则和附件具有明确的读写边界。
8. 删除、合并、归档和数据治理操作具有确认或生物识别保护。
9. 计划具备 stale、失败、恢复、幂等和撤销路径。
10. 跨账本、跨设备和远端数据源边界有测试覆盖。
11. AI 测试、应用层测试和服务端测试通过。
12. 大账本查询具备分页和批量分录读取能力。

## 19. 默认决策

为减少后续反复决策，第一版实现采用以下默认值：

- 思考等级使用 `balanced`。
- 工具轮数使用 8。
- 写入模式使用 `confirm`。
- 记忆模式使用 `book`。
- 自主批量上限使用 20 条。
- 删除、合并、归档和附件删除始终确认。
- 长期记忆候选默认需要用户确认。
- 模型只接收脱敏展示值。
- 本地客户端是所有写入的最终策略执行者。

## 20. 待决问题

以下问题不阻塞第一阶段实现，但需要在对应阶段落地前确定：

- 远端预算更新和删除 API 是否沿用本地预算字段，还是引入独立的预算版本号。
- 服务端是否需要保存 Agent 审计事件，还是由客户端保留本地审计。
- 所有账本记忆是否需要跨设备同步。
- 记忆中的账户别名是否需要端到端加密。
- 严谨思考等级是否允许调用第二个模型做计划复核。
- 附件 OCR 结果是否进入 Agent 上下文，以及默认保留多久。

## 21. 当前实现进度

阶段一：

- 新增 `AiReasoningLevel`，并接入设置持久化、模型参数、超时和工具轮数预算。
- 新增 `AgentLoop` 与 `ActionPolicy` 决策结果，覆盖目标数、金额、计划数和实体类型上限。
- 意图分类增加记忆保存、记忆撤销和假设性请求标记。
- 候选续接保留原始写意图和上一轮工具。

阶段二：

- 新增 `ai_memories`、`ai_memory_events`、`ai_agent_runs`、`ai_tool_observations` 和 `ai_audit_events`。
- 新增四档记忆范围、记忆候选、激活、拒绝、撤销、过期和账本清理。
- 新增 `memory_search`、`memory_propose`、`memory_list` 工具；`memory_activate` 只允许本地控制器调用。
- 新增记忆中心、设置页记忆范围入口和对话页策略状态条。
- 记忆内容经过敏感字段过滤，不保存 API Key、令牌、密码、完整卡号、身份证号或附件原文。

阶段三：

- 计划支持风险、可撤销标记、执行审计和统一 inverse plan 撤销。
- 新增 `restore_transaction`、分类删除/合并、账户归档/合并、附件重连等计划类型。
- 每个执行都保留单独的执行记录和反向计划，撤销本身同样走 CAS、幂等和审计。

阶段四：

- 交易：普通、拆分、退款、转账、调整和恢复。
- 预算、分类、账户、周期规则、商户规则和附件均有读取、预览、执行和错误路径。
- 分类支持删除和合并；账户支持归档和合并；附件支持删除和重新关联。
- 调整交易要求至少两个分录、同账本、同货币且合计为零。

阶段五：

- 工具执行增加超时，计划执行继续使用 CAS、幂等 scope 和崩溃恢复。
- 大账本查询使用分页上限和批量分录读取；撤销、归档、合并等操作在同一事务内完成。
