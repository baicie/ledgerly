import 'dart:convert';

import '../ai_models.dart';
import '../chat_client.dart';
import 'action_plan.dart';
import 'chat_context_builder.dart';
import 'chat_models.dart';
import 'chat_parser.dart';
import 'chat_prompt.dart';
import 'chat_repository.dart';
import 'chat_tool_registry.dart';

typedef AiAutoPlanExecutor = Future<AiActionPlan> Function(AiActionPlan plan);

class ChatService {
  ChatService({
    required ChatRepository chatRepository,
    required AiChatClient chatClient,
    required ChatToolRegistry toolRegistry,
    ChatContextBuilder? contextBuilder,
    this.maxToolRounds = 6,
    this.autoExecutePlan,
    DateTime Function()? clock,
  })  : _chats = chatRepository,
        _chatClient = chatClient,
        _tools = toolRegistry,
        _contextBuilder = contextBuilder ?? ChatContextBuilder(),
        _clock = clock ?? DateTime.now;

  final ChatRepository _chats;
  final AiChatClient _chatClient;
  final ChatToolRegistry _tools;
  final ChatContextBuilder _contextBuilder;
  final int maxToolRounds;
  final AiAutoPlanExecutor? autoExecutePlan;
  final DateTime Function() _clock;

  Future<ChatTurnResult> sendMessage({
    required String bookId,
    required String text,
    required AiSettings settings,
    String? conversationId,
    ChatPageContext? pageContext,
  }) async {
    final question = text.trim();
    if (question.isEmpty) {
      throw const ChatException('请输入问题。');
    }
    if (question.length > 4000) {
      throw const ChatException('问题过长，请精简后再发送。');
    }
    if (!settings.isConfigured) {
      throw const ChatException('请先配置模型和 API Key。');
    }
    if (bookId != _tools.bookId) {
      throw const ChatException('账本上下文不匹配，请重新打开对话。');
    }

    var conversation = conversationId == null
        ? null
        : await _chats.conversation(conversationId, bookId: bookId);
    if (conversationId != null && conversation == null) {
      throw const ChatException('会话不存在，或不属于当前账本。');
    }
    conversation ??= await _chats.createConversation(
      bookId: bookId,
      title: _titleFrom(question),
    );

    final history = await _chats.messages(conversation.id);
    final userMessage = await _chats.appendMessage(
      conversationId: conversation.id,
      role: ChatMessageRole.user,
      content: question,
    );
    final resumed = await _resumeExistingPlan(
      conversation: conversation,
      userMessage: userMessage,
      history: history,
      question: question,
      settings: settings,
    );
    if (resumed != null) return resumed;

    final observations = <ChatToolObservation>[];
    final sources = <ChatSource>[];
    final toolNames = <String>[];
    AiTransactionDraft? draft;
    ChatAction? action;
    AiActionPlan? actionPlan;
    final unconfirmedPlanIds = <String>[];
    final ambiguousCandidates = <ChatTransactionRef>[];
    final autoExecuted = <String>[];
    var toolRounds = 0;
    var permissionRetries = 0;
    String? correction;
    var autoPlanReceiptPersisted = false;

    try {
      while (true) {
        final forceFinal = toolRounds >= maxToolRounds;
        final completion = await _chatClient.complete(
          AiChatRequest(
            settings: settings,
            systemPrompt: buildChatSystemPrompt(
              forceFinal: forceFinal,
              autonomous: settings.isAutonomous,
              maxToolRounds: maxToolRounds,
            ),
            userPrompt: _contextBuilder.buildUserPrompt(
              question: question,
              pageContext: pageContext,
              history: history,
              observations: observations,
              forceFinal: forceFinal,
              autonomous: settings.isAutonomous,
              correction: correction,
            ),
          ),
        );
        final response = parseChatProtocol(completion.text);

        if (response is ChatFinalResponse) {
          final answer = response.text.trim();
          if (answer.isEmpty) {
            throw const ChatException('模型没有返回可展示的回答。');
          }
          if (!forceFinal &&
              permissionRetries < 2 &&
              _shouldCorrectPermissionRequest(
                answer,
                toolRounds: toolRounds,
                observations: observations,
                hasDraft: draft != null,
                hasPlan: actionPlan != null,
              )) {
            permissionRetries += 1;
            correction = '用户已经明确要求继续。不要请求许可，也不要重复澄清。'
                '读取和生成预览都无需确认；请立即调用最合适的工具。'
                '若用户说“全部”，查询流水用 allTime=true、limit=50；'
                '多笔交易只改分类时直接调用 prepare_transaction_update。';
            continue;
          }
          correction = null;
          final structured = ChatMessageStructured(
            sources: _dedupeSources(sources),
            draft: draft,
            action: action,
            actionPlanId:
                unconfirmedPlanIds.isEmpty ? null : unconfirmedPlanIds.last,
            actionPlanIds: List.of(unconfirmedPlanIds),
            ambiguousCandidates: _dedupeTransactionRefs(ambiguousCandidates),
            toolNames: toolNames.toSet().toList(growable: false),
            autoExecuted: autoPlanReceiptPersisted ? const [] : autoExecuted,
          );
          final assistantMessage = await _chats.appendMessage(
            conversationId: conversation.id,
            role: ChatMessageRole.assistant,
            content: answer,
            structuredJson: jsonEncode(structured.toJson()),
            model: settings.model,
            promptTokens: completion.promptTokens,
            completionTokens: completion.completionTokens,
          );
          final updatedConversation =
              await _chats.conversation(conversation.id, bookId: bookId) ??
                  ChatConversation(
                    id: conversation.id,
                    bookId: conversation.bookId,
                    title: conversation.title,
                    createdAt: conversation.createdAt,
                    updatedAt: _clock().toUtc(),
                  );
          return ChatTurnResult(
            conversation: updatedConversation,
            userMessage: userMessage,
            assistantMessage: assistantMessage,
          );
        }

        if (forceFinal) {
          throw const ChatException('模型未按要求结束工具调用，请重试。');
        }
        final toolRequest = response as ChatToolRequestResponse;
        toolRounds += 1;
        toolNames.add(toolRequest.tool);
        ChatToolExecution? execution;
        AiActionPlan? newlyPreparedPlan;
        try {
          correction = null;
          execution = await _tools.execute(
            toolRequest.tool,
            toolRequest.arguments,
            conversationId: conversation.id,
            turnId: userMessage.id,
          );
          observations.add(execution.observation);
          sources.addAll(execution.sources);
          draft = execution.draft ?? draft;
          action = execution.action ?? action;
          newlyPreparedPlan = execution.actionPlan;
          if (execution.ambiguousCandidates.isNotEmpty) {
            ambiguousCandidates
              ..clear()
              ..addAll(execution.ambiguousCandidates);
            actionPlan = null;
          } else if (execution.actionPlan != null) {
            ambiguousCandidates.clear();
            actionPlan = execution.actionPlan;
            if (!unconfirmedPlanIds.contains(actionPlan!.id)) {
              unconfirmedPlanIds.add(actionPlan.id);
            }
          }
        } catch (error) {
          final failure = <String, Object?>{
            'error': error is ChatToolException
                ? error.message
                : '本地工具执行失败，请改用其他查询或稍后重试。',
          };
          observations.add(
            ChatToolObservation(
              tool: toolRequest.tool,
              arguments: toolRequest.arguments,
              result: failure,
            ),
          );
        }
        final observation = observations.last;
        await _chats.appendMessage(
          conversationId: conversation.id,
          role: ChatMessageRole.tool,
          content: jsonEncode(observation.result),
          structuredJson: jsonEncode({
            'tool': observation.tool,
            'arguments': observation.arguments,
            'result': observation.result,
          }),
        );

        if (settings.isAutonomous &&
            newlyPreparedPlan != null &&
            autoExecutePlan != null &&
            _allowsAutonomousWrite(
              question,
              newlyPreparedPlan,
              history: history,
            )) {
          final pendingPlan = newlyPreparedPlan;
          try {
            final applied = await autoExecutePlan!(pendingPlan);
            if (applied.status != AiActionPlanStatus.applied) {
              throw const AiActionException(
                '没有确认到计划的完成状态，请查看计划卡片。',
              );
            }
            actionPlan = applied;
            unconfirmedPlanIds.remove(pendingPlan.id);
            final summary = applied.summary;
            autoExecuted.add('已自动执行：$summary');
            final autoObservation = ChatToolObservation(
              tool: 'auto_execute_action_plan',
              arguments: {'action_type': applied.type.wireName},
              result: {
                'status': applied.status.name,
                'summary': summary,
                'target_count': applied.targetCount,
              },
            );
            observations.add(autoObservation);
            toolNames.add(autoObservation.tool);
            await _chats.appendMessage(
              conversationId: conversation.id,
              role: ChatMessageRole.tool,
              content: jsonEncode(autoObservation.result),
              structuredJson: jsonEncode({
                'tool': autoObservation.tool,
                'arguments': autoObservation.arguments,
                'result': autoObservation.result,
              }),
            );
            await _chats.appendMessage(
              conversationId: conversation.id,
              role: ChatMessageRole.assistant,
              content: '已按自主模式执行：$summary',
              structuredJson: jsonEncode(
                ChatMessageStructured(
                  actionPlanId: applied.id,
                  toolNames: const ['auto_execute_action_plan'],
                  autoExecuted: [summary],
                ).toJson(),
              ),
              model: settings.model,
            );
            autoPlanReceiptPersisted = true;
          } catch (error) {
            unconfirmedPlanIds.remove(pendingPlan.id);
            final message = error is AiActionException
                ? error.message
                : '自动执行失败，请查看计划卡片或重新生成。';
            autoExecuted.add(message);
            final autoObservation = ChatToolObservation(
              tool: 'auto_execute_action_plan',
              arguments: {'action_type': pendingPlan.type.wireName},
              result: {'status': 'failed', 'error': message},
            );
            observations.add(autoObservation);
            toolNames.add(autoObservation.tool);
            await _chats.appendMessage(
              conversationId: conversation.id,
              role: ChatMessageRole.tool,
              content: jsonEncode(autoObservation.result),
              structuredJson: jsonEncode({
                'tool': autoObservation.tool,
                'arguments': autoObservation.arguments,
                'result': autoObservation.result,
              }),
            );
            await _chats.appendMessage(
              conversationId: conversation.id,
              role: ChatMessageRole.assistant,
              content: message,
              structuredJson: jsonEncode(
                ChatMessageStructured(
                  actionPlanId: pendingPlan.id,
                  toolNames: const ['auto_execute_action_plan'],
                  autoExecuted: [message],
                ).toJson(),
              ),
              model: settings.model,
            );
            autoPlanReceiptPersisted = true;
          }
        } else if (settings.isAutonomous && newlyPreparedPlan != null) {
          final skipped = ChatToolObservation(
            tool: 'auto_execute_action_plan',
            arguments: {'action_type': newlyPreparedPlan.type.wireName},
            result: {
              'status': 'awaiting_confirmation',
              'reason': '当前用户消息不是明确的写请求，客户端保留计划卡片等待确认。',
            },
          );
          observations.add(skipped);
          toolNames.add(skipped.tool);
          await _chats.appendMessage(
            conversationId: conversation.id,
            role: ChatMessageRole.tool,
            content: jsonEncode(skipped.result),
            structuredJson: jsonEncode({
              'tool': skipped.tool,
              'arguments': skipped.arguments,
              'result': skipped.result,
            }),
          );
        }
      }
    } on ChatException catch (error) {
      throw ChatException(error.message, conversationId: conversation.id);
    } on AiChatException catch (error) {
      throw ChatException(error.message, conversationId: conversation.id);
    } on ChatProtocolException catch (error) {
      throw ChatException(
        '模型返回格式不正确：${error.message}',
        conversationId: conversation.id,
      );
    } catch (error) {
      throw ChatException(
        '对话请求失败：$error',
        conversationId: conversation.id,
      );
    }
  }

  List<ChatSource> _dedupeSources(List<ChatSource> sources) {
    final seen = <String>{};
    return [
      for (final source in sources)
        if (seen.add(
          '${source.tool}|${source.title}|${source.conditions.entries.map((e) => '${e.key}=${e.value}').join('&')}',
        ))
          source,
    ];
  }

  Future<ChatTurnResult?> _resumeExistingPlan({
    required ChatConversation conversation,
    required ChatMessage userMessage,
    required List<ChatMessage> history,
    required String question,
    required AiSettings settings,
  }) async {
    if (!_isAffirmativeReply(question)) return null;
    final store = _tools.planStore;
    if (store == null) return null;
    var previousUserIndex = -1;
    for (var index = history.length - 1; index >= 0; index--) {
      if (history[index].role == ChatMessageRole.user) {
        previousUserIndex = index;
        break;
      }
    }
    if (previousUserIndex < 0) return null;
    ChatMessage? lastAssistant;
    for (var index = history.length - 1; index > previousUserIndex; index--) {
      final message = history[index];
      if (message.role == ChatMessageRole.assistant &&
          (message.structured.actionPlanId != null ||
              message.structured.actionPlanIds.isNotEmpty)) {
        lastAssistant = message;
        break;
      }
    }
    final structured = lastAssistant?.structured;
    final planId = structured?.actionPlanIds.isNotEmpty == true
        ? structured!.actionPlanIds.last
        : structured?.actionPlanId;
    if (planId == null) return null;
    final plan = await store.get(planId, bookId: conversation.bookId);
    if (plan == null) return null;
    final content = switch (plan.status) {
      AiActionPlanStatus.awaitingConfirmation => settings.isAutonomous
          ? '自主执行已暂停，这个计划还没有写入。请在上方计划卡片确认，或重新开启自主模式后再说一次。'
          : '修改计划已经生成。请在上方计划卡片确认执行，不需要再次发送确认。',
      AiActionPlanStatus.applied => '这个修改计划已经执行完成。',
      AiActionPlanStatus.expired => '这个修改计划已经过期，请重新发起修改。',
      AiActionPlanStatus.stale => '账本数据在预览后发生变化，请重新发起修改。',
      AiActionPlanStatus.failed => '上次执行失败，请重新发起修改。',
      AiActionPlanStatus.cancelled => '这个修改计划已经取消。',
      AiActionPlanStatus.executing => '这个修改计划正在执行，请稍候。',
      AiActionPlanStatus.prepared => '这个修改计划还没有准备好，请重新发起修改。',
    };
    final assistant = await _chats.appendMessage(
      conversationId: conversation.id,
      role: ChatMessageRole.assistant,
      content: content,
      structuredJson: jsonEncode(
        ChatMessageStructured(
          actionPlanId: plan.id,
          toolNames: const ['resume_action_plan'],
        ).toJson(),
      ),
      model: settings.model,
    );
    final updatedConversation = await _chats.conversation(conversation.id,
            bookId: conversation.bookId) ??
        ChatConversation(
          id: conversation.id,
          bookId: conversation.bookId,
          title: conversation.title,
          createdAt: conversation.createdAt,
          updatedAt: _clock().toUtc(),
        );
    return ChatTurnResult(
      conversation: updatedConversation,
      userMessage: userMessage,
      assistantMessage: assistant,
    );
  }

  bool _isAffirmativeReply(String value) {
    final normalized =
        value.trim().toLowerCase().replaceAll(RegExp(r'[\s，。！!、,.]+'), '');
    return const {
      '可以',
      '可以执行',
      '好',
      '好的',
      '行',
      '没问题',
      '确认',
      '确认执行',
      '继续',
      '继续吧',
      '是的',
      '对',
      '嗯',
      '执行',
      'ok',
      'okay',
      'yes',
    }.contains(normalized);
  }

  List<ChatTransactionRef> _dedupeTransactionRefs(
    List<ChatTransactionRef> refs,
  ) {
    final seen = <String>{};
    final selected = <ChatTransactionRef>[];
    for (final ref in refs.reversed) {
      final key = ref.reference ?? ref.id;
      if (seen.add(key)) selected.add(ref);
    }
    return selected.reversed.toList(growable: false);
  }

  bool _shouldCorrectPermissionRequest(
    String answer, {
    required int toolRounds,
    required List<ChatToolObservation> observations,
    required bool hasDraft,
    required bool hasPlan,
  }) {
    if (hasDraft || hasPlan) return false;
    final text = answer.toLowerCase();
    if (const [
      '请明确',
      '哪几笔',
      '哪一笔',
      '请选择',
      '候选',
      '无法确定',
    ].any(text.contains)) {
      return false;
    }
    final asksPermission = const [
      '请允许',
      '允许我',
      '是否要我',
      '要不要我',
      '需要我',
      '我先帮你',
      '我先查',
      '我先查询',
      '确认后我',
      'may i',
      'should i',
      'do you want me',
      'would you like me',
      'let me first',
    ].any(text.contains);
    if (!asksPermission) return false;
    if (toolRounds == 0) return true;
    if (observations.isEmpty) return false;
    final lastTool = observations.last.tool;
    return lastTool.startsWith('get_') ||
        lastTool.startsWith('list_') ||
        lastTool == 'open_transactions';
  }

  bool _allowsAutonomousWrite(
    String question,
    AiActionPlan plan, {
    required List<ChatMessage> history,
  }) {
    var text = question.toLowerCase().trim();
    final normalized = text.replaceAll(RegExp(r'[\s，。！!、,.]+'), '');
    final continuation = _isAffirmativeReply(question) ||
        const {'全部', '都改', '全改'}.contains(normalized);
    if (continuation) {
      String? previousUserText;
      for (final message in history.reversed) {
        if (message.role == ChatMessageRole.user) {
          previousUserText = message.content;
          break;
        }
      }
      if (previousUserText != null) {
        text = '${previousUserText.toLowerCase()} $text';
      }
    }
    if (const [
      '如果',
      '假如',
      '假设',
      '若是',
      '会怎样',
      '会怎么样',
      '哪些',
      '哪个',
      '是否',
      '要不要',
      '能不能',
      '可不可以',
      '怎么',
      '如何',
      '分析',
      '建议',
      '解释',
      '说明',
      '介绍',
      '告诉我',
      '限制',
      '规定',
      '要求',
      '为什么',
      '区别',
      '含义',
      '规则',
      '教程',
      '不要',
      '不用',
      '无需',
      '不必',
      '先别',
      '暂时别',
      '暂时不',
      '暂时不要',
      '先不要',
      '先不',
      '暂不',
      '不要保存',
      '不保存',
      '不要执行',
      '不执行',
      '不要写入',
      '不写入',
      '别保存',
      '别执行',
      '别写入',
      '别改',
      '别删',
      '别添加',
      '别记录',
      '看看',
      '看一下',
      '查一下',
      '检查',
      '影响',
      '效果',
      '步骤',
      '注意事项',
      '后果',
      '什么',
      '哪种',
      '比较好',
      "don't",
      'do not',
      'what if',
      'which ',
      'whether',
      'how ',
      'should ',
      'would ',
      'advice',
      'analyze',
      'analyse',
    ].any(text.contains)) {
      return false;
    }
    final writeVerbs =
        r'(改|修改|删除|删掉|移除|新增|添加|创建|新建|建立|设置|调整|增加|提高|调高|记录|记一笔|记下|换成|转为|'
        r'add|create|update|change|set|delete|remove|record|rename|increase)';
    final hasWriteIntent = RegExp('^$writeVerbs').hasMatch(text) ||
        RegExp('^(帮我|请|给我|把|将|直接)').hasMatch(text) &&
            RegExp(writeVerbs).hasMatch(text) ||
        RegExp(r'(我想|我要|需要|帮我|请|给我|把|将|直接).{0,40}' + writeVerbs)
            .hasMatch(text) ||
        text.contains('记一笔') ||
        RegExp(
          r'^(please\s+)?(add|create|update|change|set|delete|remove|record|rename|increase)\b',
        ).hasMatch(text) ||
        RegExp(
          r'(please|can you|could you|i want to|i need to).{0,40}'
          r'(add|create|update|change|set|delete|remove|record|rename|increase)\b',
        ).hasMatch(text) ||
        RegExp(r'(加|增加|提高|调高).{0,8}(预算|额度)').hasMatch(text) ||
        RegExp(r'(预算|额度).{0,8}(加|增加|提高|调高)').hasMatch(text) ||
        const {'全部', '都改', '全改'}.contains(normalized);
    if (!hasWriteIntent) return false;
    final destructive = plan.type == AiActionType.deleteTransaction ||
        plan.type == AiActionType.deleteBudget;
    if (destructive) return false;
    if (plan.type.isBudget && !text.contains('预算')) return false;
    if (plan.type.isCategory && !const ['分类', '种类'].any(text.contains)) {
      return false;
    }
    if (plan.type.isAccount && !const ['账户', '账户名', '卡'].any(text.contains)) {
      return false;
    }
    if (plan.type == AiActionType.createTransaction &&
        !const [
          '记一笔',
          '记下',
          '记录',
          '新增',
          '添加',
          '新建',
          '创建',
          'add',
          'record',
          'create',
        ].any(text.contains)) {
      return false;
    }
    final transactionHints = const [
      '元',
      '¥',
      '记一笔',
      '记下',
      '记录',
      '支出',
      '收入',
      '交易',
      '流水',
      '午餐',
      '晚餐',
      '早餐',
    ].any(text.contains);
    final budgetAction = RegExp(
          r'(改|修改|调整|增加|提高|调高|设置|新增|添加|创建|新建|删除|移除)'
          r'.{0,12}(预算|额度)',
        ).hasMatch(text) ||
        RegExp(
          r'(预算|额度).{0,12}'
          r'(改|修改|调整|增加|提高|调高|设置|删除|移除)',
        ).hasMatch(text);
    if (plan.type == AiActionType.createTransaction &&
        (text.contains('预算') || text.contains('额度'))) {
      return false;
    }
    if (plan.type == AiActionType.createTransaction &&
        (text.contains('分类') || text.contains('账户')) &&
        !transactionHints) {
      return false;
    }
    if ((plan.type == AiActionType.updateTransaction ||
            plan.type == AiActionType.batchUpdateTransaction) &&
        budgetAction) {
      return false;
    }
    if ((plan.type == AiActionType.updateTransaction ||
            plan.type == AiActionType.batchUpdateTransaction) &&
        !const [
          '改',
          '修改',
          '更新',
          '调整',
          '设置',
          '换成',
          'change',
          'update',
          'set',
        ].any(text.contains)) {
      return false;
    }
    if (plan.type == AiActionType.batchUpdateTransaction) {
      return plan.targetCount <= 20;
    }
    return true;
  }

  String _titleFrom(String value) {
    final compact = value.replaceAll(RegExp(r'\s+'), ' ').trim();
    final runes = compact.runes.toList();
    if (runes.length <= 24) return compact;
    return '${String.fromCharCodes(runes.take(24))}…';
  }
}
