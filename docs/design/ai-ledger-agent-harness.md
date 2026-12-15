# Ledgerly 记账 Agent 执行循环增强设计

本设计以 v0.0.26 客户端为基线，补充[完整记账 Agent 规格](./ai-ledger-agent-complete.md)的第 4、5、9 至 13 节。T1 至 T10 已在客户端实现，验证范围见[本地验收记录](#本地验收记录)。

## 共同约定

**用户目标**　发出一次请求后，能看到助手在查什么、是否写入、还需谁确认，随时可停止。模型可以据实修正下一步。任何中断、重发或降级都不能导致重复记账。

**验收主线**　对测试账本说“把本月外卖里分类错误的改成餐饮，再告诉我餐饮预算还剩多少”。预置三笔外卖，其中一笔已属餐饮，另两笔共 45 元。餐饮预算 500 元，修改前已用 100 元，含已属餐饮的一笔。

1. 并行查分类和本月流水，确认查询范围完整。只对两笔生成一个计划。现有选择器若不能精确表达这两笔，先缩小范围或请求用户选择，禁止改成匹配全部外卖。验收夹具要让两笔可用同一选择器精确命中。
2. 默认显示“2 笔待确认”，不得把变更后的余额当成事实。用户确认后接续原任务，重新读取预算工具，报告“已修改 2 笔，剩余 355 元”。拒绝后不再尝试修改，当前余额为 400 元。数字以工具回执为准。
3. 在明确授权且符合现有策略的自主模式下，无需等待的步骤连续运行。若修改后、回答前中断，恢复只补查预算，最终仅一份写入回执。另一账本始终不变。

**实现边界**　Flutter / Dart，Riverpod 管理状态，Dio 访问用户配置的模型，Drift 保存在设备。`apps/client/lib/ai/chat/chat_service.dart` 负责调度，`AgentLoop` 管理额度、停止信号与进度事件。39 个工具共用注册表，支持原生调用及文本 JSON 协议。保持现有洞察请求、默认每次确认和当前账本隔离。此次不增加服务器 API、远端工具、后台常驻执行或新依赖。模型没有确认、授权或执行 SQL 的工具。

**执行顺序**　从 T1 开始，每次交付一个可独立测试的改动。T2 → T3 → T4 → T5 构成协议路径，T2 → T6 → T7 构成安全恢复路径，T8、T9 汇合后做 T10。路径内的文件名相对 `apps/client/lib/`，测试相对 `apps/client/test/ai/`。沿用现有 Dart 风格、不可变值、具名参数和本地化资源。保留用户工作区改动，只格式化实际改动的文件。

**统一接口**　以下为建议的内部类型，执行者可以沿用等价现有类型。服务负责调度，协议适配器只转换数据，控制器只订阅事件和发命令。工具的本地调用键与供应商的调用 ID 分开保存。

```dart
sealed class ModelStep {}
final class ToolBatch extends ModelStep {
  ToolBatch(this.calls);
  final List<ToolCall> calls;
}
final class FinalAnswer extends ModelStep {
  FinalAnswer(this.text);
  final String text;
}
typedef ToolCall = ({String wireId, String name, Map<String, dynamic> arguments});
typedef RunEvent = ({String runId, int sequence, String phase, String? tool,
  int used, int limit, String? publicMessage});
```

**统一验证**　在仓库根目录进入客户端。每项先跑对应失败用例，改完后跑该文件和受影响的已有测试。新增测试文件名由各节指定。不要使用真实账本、密钥或实际付费模型做自动化测试。

```sh
cd apps/client
flutter test --no-pub --concurrency=1 --reporter expanded test/ai/agent_harness_flow_test.dart
flutter test --no-pub --concurrency=1 --reporter expanded test/ai
flutter analyze --no-pub --no-fatal-infos
flutter test --no-pub --concurrency=1 --reporter expanded
flutter build web --release --no-pub
git diff --check
```

## T1 在聊天页切换档位

涉及 `presentation/pages/ai_chat_page.dart`、`presentation/ai_providers.dart`、`ai/ai_settings_store.dart`、`ai/chat/chat_controller.dart`，扩展 `ai_chat_page_test.dart`。

| 选择 | 每次用户请求最多调用工具 | 单次模型或读工具超时 | 本地行为 |
|---|---:|---:|---|
| 快速 | 4 | 8 秒 | 禁止复杂批量计划 |
| 标准（默认） | 8 | 15 秒 | 日常流程 |
| 深入 | 12 | 30 秒 | 可分步核对 |
| 严谨 | 12 | 45 秒 | 增加 T6 的只读预检 |

将现有状态栏中的“思考”换成可点的菜单，展示选中态、轮数、超时和简短说明。保存复用 `AiSettingsController.save`，失败保留原值并提示。发送时锁定本次档位，执行中禁止切档。恢复沿用原档位和剩余预算，随时允许收紧写入权限。

当前工具注册表监听整份设置，页面又持有初始化时的控制器。缩小订阅到真正依赖的字段，并确保页面监听、发送与界面渲染始终引用同一个当前控制器。切换账本须脱离旧控制器，切换档位不能清空对话、输入草稿或候选选择。

**验收**　标准切严谨后下一次模拟请求收到 strict、12 轮和 45 秒。重开仍选中，保存失败仍可发送，输入框和历史保留。窄屏、英文、执行中禁用均有组件测试。此项不改写入策略。

## T2 统一循环与进度事件

涉及 `ai/agent/agent_loop.dart`、`ai/chat/chat_service.dart`、`ai/chat/chat_controller.dart`、`ai/chat/chat_parser.dart`，新增 `agent_loop_events_test.dart`。

将原有文本的 `tool_request` 转为单项 ToolBatch，`final` 转为 FinalAnswer。沿用 `sendMessage` 返回值，增加可选的本次运行事件接收器与停止信号。先接通原协议，后续协议只提供 ModelStep。每次请求只有一个循环所有者，不并行启动第二个模型决策。

```text
开始 → 读取上下文 → 请求模型 → 校验完整返回
  ├─ 调用工具 → 预留预算 → 执行 → 收集结果 → 再次请求模型
  │                       └─ 有计划 → 预检和策略 → 已执行 / 等待用户 / 拒绝
  └─ 最终回答 → 对照计划实际状态 → 保存一次 → 结束
停止 / 断线 → 禁止派发新步骤 → 核对已开始的写入 → 保存可恢复进度
```

事件包括 `started`、`deciding`、`toolStarted`、`toolFinished`、`preflight`、`awaitingConfirmation`、`applied`、`replanning`、`answerDelta`、`stopping`、`paused`、`failed`、`completed`。序号按运行递增。旧运行、重复序号和终态后的迟到事件均忽略。进度只呈现客户端可验证的动作和结果，不展示或存储模型内部推理。

每次实际派发的工具占一格，包括失败和重试。用完额度只允许一次禁用工具的最终请求，再请求工具则以明确错误结束。原有许可纠错最多两次。模型请求总数也要有界，建议上限为工具预算加四次，含纠错、协议降级和最终请求。任何拒绝分支都必须消耗预算或结束。

**验收**　模拟两轮工具后回答，逐步断言在最终 Future 完成前已收到事件。用尽额度、空回复、非法协议、重复请求均能终止。兼容 `chat_service_test.dart` 的旧调用方。

## T3 原生工具调用和兼容路径

涉及 `ai/ai_models.dart`、`ai/chat_client.dart`、`ai/chat/chat_prompt.dart`、新增 `ai/chat/tool_protocol.dart`，新增 `tool_protocol_test.dart`。依赖 T2。

从注册表建立名称、用途、参数 schema、是否只读和参数校验的一致目录。用集合相等测试对齐 `ChatToolRegistry.supportedTools`。日期、金额字符串、嵌套 selector/patch、拆分数组均需覆盖。按当前可用功能过滤目录，关闭记忆时不提供记忆工具。原生模式删除提示词中重复的长工具列表及“只能输出 JSON”的约束，旧模式保留。洞察和连接测试默认不携带工具。

| 已有协议 | 提取请求与回送结果 |
|---|---|
| Chat Completions | 读取 assistant 的 `tool_calls`，解析每个 function.arguments，保留原消息并按 `tool_call_id` 回送 tool 消息。DeepSeek 思考模式在同一协议上下文中保留所需的 `reasoning_content`。[DeepSeek 文档](https://api-docs.deepseek.com/guides/thinking_mode/) |
| Responses | 从 output 识别 `function_call`，保留所需输出项和推理项，按 `call_id` 回送 `function_call_output`，不能用 item.id 代替。[OpenAI 文档](https://developers.openai.com/api/docs/guides/function-calling) |
| Messages | 保留 assistant 的 `tool_use` 块，下一条 user 消息先按 `tool_use_id` 返回全部 `tool_result` 块，错误显式标记。[Anthropic 文档](https://platform.claude.com/docs/en/agents-and-tools/tool-use/handle-tool-calls) |

仅在内存保留本轮供应商所需的私有协议字段。原生响应有调用时，伴随文字不得当成最终成功。按协议解析，不能从原生自由文本、工具结果或备注中提取指令。拒绝缺少 ID、同一响应内重复 ID、未知工具、非对象参数和额外权限字段。参数始终经过本地校验。

明确返回“不支持 tools、流式或推理参数”时，仅移除不支持的能力并在剩余预算内重试一次，按端点、模型、协议在本次运行缓存。工具不支持时重建文本协议上下文。认证、额度、超时、未知 400、服务错误不触发盲目回退。已执行工具只重用结果。没有结果的写入先核对本地状态。

**验收**　每个协议用 Dio 拦截器模拟“无文本的两个调用 → 两份匹配结果 → 答案”。验证能力回退、401 不重试、无效 JSON 零执行、无重复回填、私有字段只在协议内存中。回归 `ai_client_settings_test.dart`。

## T4 安全并行和重新规划

涉及 `ai/agent/agent_loop.dart`、`ai/chat/chat_service.dart`、`ai/chat/chat_tool_registry.dart`、`ai/chat/chat_prompt.dart`，新增 `agent_batch_test.dart`。依赖 T3。

只允许互相独立且经审查无副作用的查询并行，例如 `list_categories` 和 `list_transactions`。现有 `execute` 每次会调用可写的 `seedIfEmpty`，应把初始化放到并行区之前串行执行一次。草稿、导航、候选授权、记忆、prepare 和写入始终串行。混合批次拒绝整个批次，逐个返回拆分请求的原因，让模型先读后准备，不执行其中的写入。

建议并发上限 3。派发前一次性检查剩余格数，超限整组拒绝并提示缩小范围。结果按请求顺序回填，单项失败保留其他成功结果。遇到取消立即停止排队，已返回的迟到数据不得触发新写入。

只读瞬时错误最多重试一次，用新调用 ID，仍扣预算。可纠正错误返回稳定错误码、可公开原因和可选动作。模型可变更筛选条件再查。连续提交相同失败参数时结束或澄清。目标不明确时等待候选选择。写入结果未知、策略拒绝或用户取消时禁止换工具绕过。查询上限 50 条不能证明完整，涉及“全部”且截断时禁止声称全量完成。

**验收**　用 Completer 证明两个读操作能同时开始、逆序返回后仍正确配对。混合批次、余量 1 却请求 2 项、单项超时和重复失败分别验证执行次数。模拟查询失败后更换条件成功，保留首个错误记录。

## T5 流式响应和请求取消

涉及 `ai/chat_client.dart`、`ai/chat/tool_protocol.dart`、`ai/chat/chat_service.dart`、新增 `ai/chat/stream_decoder.dart`，新增 `agent_stream_test.dart`。依赖 T3，和 T4 共用一次调度入口。

保留非流式 `complete`。支持流式的端点用 Dio 字节流增量解码 UTF-8 和 SSE，按完整事件解 JSON，支持跨块汉字、空行、注释、多个 data 行和同一块多事件。按调用索引和 ID 拼接参数。分别识别 Chat Completions 的 finish_reason、Responses 的 response.completed 和 Messages 的 message_stop。只有协议明确正常结束且整批参数校验通过，才交给 T4 一次。

决策阶段即时发本地状态事件。只在明确的最终文本通道发送 `answerDelta`，可能夹带工具调用的正文先缓冲，旧 JSON 协议要完整解析后展示。写入结果以本地回执卡呈现，模型声称成功但没有回执时用本地状态纠正。流式不可用时仍显示每个工具的起止。禁用原始响应日志。

停止信号传给 Dio CancelToken 和调度器。流被截断、编码错误、输出上限截断或取消时，丢弃未完成参数，禁止从半段 JSON 恢复写入。普通 Future.timeout 不会取消底层工作，已派发的本地变更必须走 T7 对账。

**验收**　用分片字节夹具验证拆开的汉字、交错的两个函数、异常断流、取消后迟到的结束符。最终文本只保存一次，截断的 prepare 调用次数为零。Web 端若只能收完整响应，应验证事件进度仍实时可见。

## T6 严谨预检与快速档限制

涉及 `ai/chat/action_executor.dart`、`ai/chat/chat_service.dart`、`ai/chat/action_plan_store.dart`、`ai/chat/turn_intent.dart`，新增 `strict_preflight_test.dart`。依赖 T2。

在工具产生计划之后、发布可确认卡片或调用自主执行回调之前消费 `runsPlanPreflight`。抽出与执行器共享的只读校验。禁止通过实际写入再回滚模拟预检，附件、同步和外部规则可能有事务外副作用。

1. 按当前账本和会话重新读取计划，对比状态、revision、有效期、目标唯一性、操作类型和完整字段。核对交易版本与快照、账户和分类归属及归档状态、预算与规则引用、拆分总额和复式平衡。金额用原有最小单位，校验更新前后的金额和批量总额，不能把未知金额当作零放行。
2. 严谨档额外检查失败返回 `preflight_failed`、可公开原因和是否需要重新查询。按 revision 条件标记过时或无效，不能覆盖另一个执行者的 applied。移除旧可执行卡片，不发布虚假的 ready，不自动改选目标。
3. 快速档用 `allowsComplexBatch` 禁止多目标批量、跨实体合并和复杂调整，提示切换或缩小范围。单笔普通交易继续工作。禁止拆成多次写入绕过。
4. 所有档位都要通过 ActionPolicy。删除、恢复、合并、归档和高风险操作必须经卡片确认，不能从聊天“继续”获得权限。要求身份验证的计划在确认入口检查验证结果，失败或不可用不得执行。不得借用预算权限执行商户或周期规则写入。实际落库前仍重读权限、用 CAS 认领并在事务中复核快照。

**验收**　用真实内存数据库和模拟模型，令注册表在 prepare 返回前软删除目标。下一轮模型收到脱敏预检失败，自主执行回调为 0。补测预检通过后又发生修改、快速批量拦截、档位与确认模式组合、身份验证取消。回归 `action_executor_test.dart` 和 `turn_intent_test.dart`。

## T7 可停止、恢复和写入对账

依赖 T2 和 T6。分两次交付。T7a 涉及 `data/database.dart`、`ai/agent/agent_run.dart`、`ai/chat/chat_repository.dart`、`ai/chat/action_plan_store.dart` 和新增 `agent_checkpoint_test.dart`。T7b 涉及 `ai/chat/chat_service.dart`、`ai/chat/chat_controller.dart`、`ai/chat/action_executor.dart`、`presentation/ai_providers.dart` 和新增 `agent_resume_test.dart`。

**T7a 保存进度**　现有 `ai_agent_runs` 保存轮数和状态，`ai_tool_observations` 保存工具结果。建议在 Drift v16 基础上做增量迁移。给运行增加 revision、下一序号、剩余请求与自主计划预算、暂停原因和版本化的脱敏任务摘要。给步骤记录增加可空的本地步骤键、顺序、状态和计划引用。新步骤键在 run 内唯一，旧行可读，未关联旧任务禁止自动续跑。建库和升级都要覆盖。删除会话或清空账本时同时清理运行与观察记录，单独保留合规所需的最小审计。

沿用原 userMessageId 作为一次请求的作用域。派发前在一个事务中预留额度并登记步骤。计划生成时持久绑定本地步骤与计划，重放使用原绑定。相同请求的语义重复还要按操作类型、规范化目标与变更内容去重。不同用户消息可以有意再次记相同的一笔。不能仅用模型调用 ID 或“最近 50 条”查重。恢复时计划表的提交状态优先于观察记录。

**T7b 运行控制**　一个会话最多一个活跃运行。用状态和 revision 做条件更新，只有认领成功者可以继续。停止、等待确认、失败和已完成是不同状态。停止关闭新调度，撤销尚未发送的请求；已进入写事务时显示“正在核对写入结果”，等待事务完成或恢复后核对，禁止承诺已经撤销。

| 恢复时观察到的状态 | 下一步 |
|---|---|
| 只读查询未完成 | 在原预算内重查，过期结果不作当前事实 |
| 等待确认或等待选择 | 恢复原卡片，候选缓存丢失时重新查询，重新选择 |
| 计划已 applied，但缺回执 | 从计划补回执，跳过该写入，继续剩余查询 |
| 计划 executing 或结果未知 | 先走执行器中断恢复并核对，未查明之前阻止重新写入 |
| 已拒绝、过期或 stale | 说明原因，禁止复用授权，必要时生成全新的待确认预览 |
| 用户停止、断网或进程重启 | 显示“继续任务”，仅经用户操作才恢复，已完成的任务无继续按钮 |

确认卡执行成功后，唤醒同一会话中等待该计划的后续步骤。恢复从原问题、已核对结果和未完成事项重建模型输入，无需保存私有推理。旧回调不得推进新运行。切账本、锁定、权限或记忆范围收紧时重验或暂停。严禁因恢复扩大原始授权、重置预算或复制用户消息。

**验收**　覆盖 v16 升级和新建库、删除隔离、重启后恢复、双击继续、确认后续查、刚提交即断线、并发停止与写入、两条相同新请求。每个故障点核对交易数、计划状态、待同步变更与回执数量。

## T8 有界上下文和用量

涉及 `ai/chat/chat_context_builder.dart`、`ai/chat/chat_service.dart`、`ai/chat/chat_tool_registry.dart`、`ai/agent/agent_run.dart`，新增 `agent_context_budget_test.dart`。依赖 T3 和 T7a。

按最终序列化请求的 UTF-8 字节估算大小，另外记录供应商返回的实际输入和输出 token。建议动态历史和工具结果共享一份预算，按快速到严谨依次为 12 / 24 / 40 / 48 KiB。系统指令、工具 schema、当前问题与输出预留也要计入总窗口。字节上限只限制体积，不能当成精确 token 数。每轮汇总 usage，缺失时标为未知，不用末次调用代表全程。

压缩顺序为先去重，再将旧查询归纳成工具名、筛选范围、命中数、已验证合计和截断标记，再缩短早期对话。保留当前原问题、用户选择、未决事项、已执行回执、最新错误及必要调用与结果配对。用确定性的本地摘要，不额外请求模型。摘要中的金额只取自工具，旧摘要不能作为新授权。无法完整保留协议必需字段时结束该协议链，使用脱敏事实重建新请求。仍超限则请求缩小范围。

所有发往模型的数据统一走公开字段白名单，包括历史工具消息、回退路径和恢复摘要，移除数据库 ID、文件路径、令牌和私有协议字段。关闭记忆时搜索、列表、提议和历史注入都要受限。会话记忆不能串会话，切换账本必须清空运行时上下文。日志只记录计数、耗时和稳定错误码。

**验收**　构造 100 条历史消息和 12 个大结果，测量压缩前后字节、保留事实、截断标记与配对完整性。把敏感哨兵放在旧工具消息、记忆、附件和错误里，检查三种协议和回退的实际请求体。验证重复压缩稳定，缺失用量不伪造为零。

## T9 聊天页执行体验

涉及 `presentation/pages/ai_chat_page.dart`、`presentation/widgets/ai_action_plan_card.dart`、`ai/chat/chat_controller.dart`、新增进度组件及 `ai_chat_page_test.dart`。依赖 T1、T5、T7b。文案沿用项目中英文本地化流程。

```text
思考  严谨 ▾       写入  每次确认       工具  3 / 12
✓ 查询分类与本月流水                      2 项
✓ 核对修改范围                            2 笔
○ 等待确认                                尚未写入
  [查看计划]   [确认修改]   [取消计划]
确认后将重新查询餐饮预算
```

显示真实动作，工具名映射为用户能理解的短语。运行时发送按钮切为“停止”，停止后显示“继续任务”。“暂停自主执行”只收紧写权限，“停止”中止整个运行，“撤销”沿用已有计划能力。确认按钮只放在现有计划卡内。等待确认或候选选择时保留操作入口，避免重复发消息。失败显示已完成部分和下一步。折叠完成步骤，用户上滑查看历史时不强制滚到底部。

**验收**　用可控事件流逐帧检查读工具并行、等待、回执、停止和继续。验证未确认不显示已写入，收紧权限后后续步骤停止自动执行。小屏不溢出，读屏可识别按钮，离开页面后无迟到 setState。

## T10 交付验收

新增 `agent_harness_flow_test.dart` 串起共同约定的主线。用真实 Drift 内存库、工具注册表与执行器，模型边界使用协议夹具。分别跑默认确认、自主、拒绝、停止、恢复和能力回退。记录工具调用数、模型请求数、最大请求体积、写入和待同步数量。再执行共同约定中的全量检查。对比同一夹具改造前后的输入体积，实际模型未测时不宣称节省比例。

按任务逐步启用。原生协议异常时可切回文本协议，并行异常时可收敛到单路调度。两条路径共用预检、权限和恢复检查。保留已迁移的数据，禁止用删除本地数据库回退。

## 本地验收记录

2026-12-15 在客户端使用 Drift 内存账本和模拟模型响应验证。[端到端测试](../../apps/client/test/ai/agent_harness_flow_test.dart)覆盖确认、自主执行、拒绝、停止后恢复、手动和自主写入后中断，以及工具能力回退，共 7 个场景。

| 场景 | 实测结果 |
|---|---|
| 确认前 | 只选中需修改的两笔，没有新增待同步记录，餐饮预算剩余 400 元 |
| 确认或授权自主执行 | 修改两笔共 45 元，预算剩余 355 元，写入回执 1 份，新增 2 条待同步更新 |
| 取消 | 仅续查，预算剩余 400 元，未写入 |
| 写入后、回答前中断 | 重新打开后只补查预算，未重复提交，另一账本保持不变 |

确认主线实际发出 4 次模型请求，调用 4 个工具，最大请求体为 44,960 字节。测试先模拟默认账本的预置交易已完成同步，以区分新产生的更新和未同步的创建记录。

用[上下文测试](../../apps/client/test/ai/agent_context_budget_test.dart)的 100 条历史消息和 12 份工具结果，对比 `8fd46c2` 与本次实现。下表统计 Chat Completions 的 `messages` 和启用时的 `tools` 序列化为 UTF-8 JSON 后的字节数，包含系统指令。两次输入使用相同的当前问题、时钟和历史数据。

| 档位 | 改造前（字节） | 改造后（字节） |
|---|---:|---:|
| 快速 | 151,265 | 51,412 |
| 标准 | 151,269 | 64,604 |
| 深入 | 151,266 | 78,387 |
| 严谨 | 151,268 | 91,251 |

客户端全量测试报告 774 项通过。首次运行时本机同步服务不可用，同步用例提前返回。启动隔离的内存服务后，设置 `REQUIRE_LIVE_SYNC=true` 单独重跑 `test/live_sync_test.dart`，推送和拉取通过。静态分析无错误或警告，保留 83 条信息提示。Web 发布构建和 Wasm 预检查通过。未使用真实账本或付费模型做验收，未测量实际模型的 token 消耗、费用和回答质量。

## 交给 dsh 的单项任务模板

后续维护可在仓库根目录使用以下模板，将 T1 替换为已满足依赖的单个编号。每次只提供共同约定、本节目标和必要的测试结果。指派前确认允许所选模型服务处理任务所需的仓库片段。

```sh
dsh --profile headless '请实现 docs/design/ai-ledger-agent-harness.md 的 T1。先只读取共同约定和 T1，按需查看对应源文件及测试。保留现有工作区改动，不读取密钥、真实账本或生产配置，不调用真实模型参与测试，不提交、不推送、不发版。先写能复现缺口的测试，再实现并执行针对性验证。只报告改动文件、测试计数、失败原因及未完成项，不回贴完整代码或日志。完成本项后停止。'
```

T7a 和 T7b 分开指派，T10 单独做全量验证。审阅者按验收条件核对差异与测试结果，仅把未满足的具体条件交回处理。用量分别查看设计与验收端、实现端的实际记录，另计重复加载上下文和返工。
