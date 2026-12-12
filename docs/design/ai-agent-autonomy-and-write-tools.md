# 设计：AI 代理自主执行与通用写工具

* 状态：Implemented
* 日期：2026-12-11
* 对应决策：[ADR-024](../adr/024-ai-agent-autonomy-and-write-tools.md)
* 相关：[ADR-021](../adr/021-client-side-ai-insights.md)、[ADR-023](../adr/023-client-side-ai-ledger-modification.md)

## 1. 目标

本设计解决 Agent 对话中的三个具体问题：

1. 模型把“查询/预览”误认为“写入”，反复请求许可。
2. 用户明确说“可以/全部”后，模型仍重复提问或无法形成批量计划。
3. 原有写入计划只覆盖交易，无法处理预算、分类、账户等常用数据。

同时提供显式开启的完全自主模式。

## 2. Agent 决策循环

每条用户消息最多执行十二轮工具（`defaultChatToolRounds`）：

```text
用户消息
  ↓
检查是否在确认已有计划 → 是：本地直接回复，不再调用模型
  ↓
模型请求工具
  ↓
客户端校验工具名与参数
  ↓
执行本地只读工具或生成计划
  ↓
自主模式：自动执行本次新生成计划
  ↓
把工具结果/执行回执交回模型
  ↓
final
```

约束：

- 读取、草稿和 `prepare_*` 前不得请求许可。
- 模型 final 若仍出现“请允许我先查询”等许可请求，客户端最多纠正两次。
- 工具额度用完时强制 final。
- `action_plan_ready` 后不得重复调用 `prepare_*`。
- 相同用户输入下，如果上一轮 assistant 已带 `actionPlanId`，用户回复肯定词时直接返回计划状态，不再请求模型。
- 意图由 `TurnIntentClassifier` 显式分类为 `read/preview/write/destructive/continuation`；
  自主执行由 `ActionPolicy` 决定，不再在 `ChatService` 内堆叠字符串判断。
- 候选交易选择文本“使用 candidate-xxx 继续刚才的修改请求”会继承原始写意图，
  因此在自主模式下仍可直接执行生成的非删除计划。
- `list_transactions` 的日期、关键词和 limit 下推到 SQL；无分类/类型/金额后置筛选时
  只加载 limit 条交易及其分录。`watchSummariesSync` 也改为一次批量读取分录，避免 N+1。

## 3. 执行模式

```dart
enum AiChatExecutionMode {
  confirm,
  autonomous,
}
```

持久化在现有 AI 配置 JSON 的 `chatExecutionMode` 字段。缺失或非法值回退 `confirm`。

### confirm

- 计划状态为 `awaitingConfirmation`。
- UI 展示确认、取消和过期状态。
- 用户点击计划卡片后执行。

### autonomous

- 计划生成后立即调用 `AiActionExecutor.confirm`。
- 执行前后仍保留：
  - 账本归属校验
  - 风险实体白名单
  - 交易版本/before 快照校验
  - 计划 revision CAS
  - 单事务提交
  - 失败回滚
- 执行前重新读取设置；若已关闭自主模式，则停止写入并保留计划。
- 只有当前用户消息本身是明确写请求才自动执行；解释、假设、查询和巡检类文本只生成或展示计划。
- 删除交易/预算始终走计划卡确认；批量普通修改最多自动执行 20 个目标。
- 成功与失败都持久化：
  - tool observation
  - assistant 回执
  - 计划卡片状态
- `draft_transaction` 是 Quick Entry 预填工具，即使自主模式也只生成草稿；需要直接记账时使用 `prepare_transaction_create` 计划。

## 4. 提示词协议

系统提示词新增高优先级规则：

1. `get_*`、`list_*`、`draft_transaction` 和 `prepare_*` 是安全操作，无需许可。
2. “可以/确认/继续”视为上一轮待办授权。
3. “全部/所有/都”：
   - 流水查询使用 `allTime=true`、`limit=50`
   - 多笔交易仅改分类时直接生成一个批量计划
   - 不支持的批量字段只说明一次限制
4. 只有参数缺失、工具返回 ambiguous 或操作本身不明确时才允许 final 提问。
5. 自主模式只有收到 `auto_execute_action_plan` 的 `applied` observation 后才能声称写入成功。

工具目录同时说明每个 `prepare_*` 只生成计划，不直接写库。

## 5. 通用计划模型

```dart
class AiDataOperation {
  final AiDataEntity entity;
  final AiDataMutation mutation;
  final String summary;
  final String? targetId;
  final Map<String, Object?> before;
  final Map<String, Object?> after;
}
```

计划 JSON 新增 `data_operations`。旧计划只包含 `operations`，仍可读取。

模型可看到的内容只包括：

- 实体、动作、摘要
- 脱敏后的 before/after 展示值

模型看不到：

- 分类账户 ID
- 余额账户 ID
- 交易 ID
- 账本 ID
- 同步字段

## 6. 首批工具

### 只读

| 工具 | 作用 |
|------|------|
| `list_categories` | 返回当前账本一级、二级收支分类 |
| `list_transactions` | 新增 `allTime`，支持“全部”语义 |
| `get_budget_status` | 增加预算分类名称 |
| `list_merchant_rules` | 返回用户自定义商户规则 |
| `list_attachments` | 返回附件元数据 |

### 交易

| 工具 | 作用 |
|------|------|
| `prepare_transaction_create` | 生成新建支出、收入或转账计划 |
| `prepare_split_expense_create` | 生成原子拆分支出计划 |
| `prepare_refund_create` | 生成退款计划 |
| `prepare_transaction_update` | 生成单笔或分类批量修改计划 |
| `prepare_transaction_delete` | 生成单笔软删除计划 |

### 预算

| 工具 | 作用 |
|------|------|
| `prepare_budget_create` | 新增分类预算或总预算 |
| `prepare_budget_update` | 修改预算名称、额度或分类 |
| `prepare_budget_delete` | 删除本地预算 |

预算工具只在纯本地模式开放。远端预算模式返回明确错误。

### 分类

| 工具 | 作用 |
|------|------|
| `prepare_category_create` | 新建一级或二级分类 |
| `prepare_category_update` | 分类改名、调整父分类或提升为一级 |

分类写入复用 `LedgerAppService.createCategory/updateCategory`，并写入 `pending_mutations`。

### 账户

| 工具 | 作用 |
|------|------|
| `prepare_account_create` | 新建资产或负债账户 |
| `prepare_account_update` | 修改账户名称 |

分类和账户删除暂不开放。

### 周期记账

| 工具 | 作用 |
|------|------|
| `prepare_recurring_rule_create` | 新增每月固定日期规则 |
| `prepare_recurring_rule_update` | 修改名称、金额、分类、账户、日期或启停 |
| `prepare_recurring_rule_delete` | 删除规则；始终由计划卡片确认 |

### 商户规则

| 工具 | 作用 |
|------|------|
| `prepare_merchant_rule_create` | 新增关键词到分类的自动记账规则 |
| `prepare_merchant_rule_update` | 修改关键词或目标分类 |
| `prepare_merchant_rule_delete` | 删除规则；始终由计划卡片确认 |

### 附件

| 工具 | 作用 |
|------|------|
| `prepare_attachment_delete` | 删除附件元数据和本地字节；始终由计划卡片确认 |

附件上传仍需系统文件选择器，不在聊天工具中伪造文件内容。

### 删除边界

- 交易删除支持普通交易和包含拆分/退款/调整分录的复杂交易。
- 账户和分类删除仍受服务端同步协议限制：当前 `account` mutation 只接受
  `create/update`，客户端不会生成服务端必定拒绝的删除计划。
- 远端预算模式仍不开放 AI 写入，因为远端预算 API 只提供创建和列表。

## 7. 执行器

执行器按计划类型分支：

```text
update/delete/batch transaction
create transaction
create/update/delete budget
create/update category
create/update account
create/update/delete recurring rule
create/update/delete merchant rule
delete attachment
```

### 交易更新

继续校验：

- 交易属于当前账本
- 未删除
- 两分录规范结构
- baseVersion 未变化
- before 快照一致
- 复式校验通过

### 交易新建

- 复用 `LedgerAppService.createExpense/createIncome/createTransfer`
- 使用计划 ID 作为稳定 `clientEventId`
- 继续写入本地事务和 `pending_mutations`

### 预算

- 金额必须大于 0
- 同一分类不允许出现重复预算
- 更新/删除比较完整 before 快照
- 只写 `local_budgets`
- 不进入同步 mutation

### 分类

- 分类类型只能为 `expense` / `income`
- 最多两级
- 父分类必须同类型且无父级
- 同级名称唯一
- 已有子分类的一级分类不能改为二级
- 通过现有账户 mutation 同步

### 账户

- 只能创建资产/负债账户
- 只能修改名称
- 通过现有账户 mutation 同步

## 8. 事务与状态

每个计划执行：

1. 校验过期、状态和 revision。
2. `markExecuting` 原子 claim，记录 execution ID。
3. 在 `AppDatabase.transaction` 中执行业务写入。
4. `markApplied` 校验 execution ID。
5. `markApplied` 影响 0 行时抛出并回滚整个事务。

失败时：

- stale → `stale`
- 领域校验/执行错误 → `failed`
- 中断执行不重放

## 9. UI

### 设置

新增“对话写入权限”：

- 每次确认（默认）
- 完全自主（二次确认 + 红色警示）

### 对话

- 自主模式持续显示警示条。
- 提供“暂停自动执行”立即切回确认式。
- 自动执行回执显示“已自动执行”。

### 计划卡片

- 支持预算、分类、账户和新建交易的通用数据操作渲染。
- 显示实体、动作、字段变化。
- 自主执行后显示已完成。
- stale/failed/expired 显示重新生成入口。

## 10. 验证

- 模型许可循环纠正
- “可以”续接已有计划且不重复生成
- 候选选择后的自主续接与写意图继承
- 十二轮工具上限
- 自主交易更新、新建交易计划；草稿始终需要确认
- 预算 create/update/delete 与 stale
- 分类 create/update 和账户 mutation
- 账户 create/rename
- 并发同名账户 create/rename 在执行阶段拒绝
- 周期规则、商户规则和附件写入
- 复杂交易删除，以及仅修改日期/备注
- 拆分支出与退款新建
- `list_transactions` 分页与批量分录读取
- 新建交易计划
- 数据计划 UI 卡片
- 远端预算拒绝
- 设置二次确认与暂停
