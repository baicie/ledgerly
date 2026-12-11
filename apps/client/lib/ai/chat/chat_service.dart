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

class ChatService {
  ChatService({
    required ChatRepository chatRepository,
    required AiChatClient chatClient,
    required ChatToolRegistry toolRegistry,
    ChatContextBuilder? contextBuilder,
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

    final observations = <ChatToolObservation>[];
    final sources = <ChatSource>[];
    final toolNames = <String>[];
    AiTransactionDraft? draft;
    ChatAction? action;
    AiActionPlan? actionPlan;
    final ambiguousCandidates = <ChatTransactionRef>[];
    var toolRounds = 0;

    try {
      while (true) {
        final forceFinal = toolRounds >= 2;
        final completion = await _chatClient.complete(
          AiChatRequest(
            settings: settings,
            systemPrompt: buildChatSystemPrompt(forceFinal: forceFinal),
            userPrompt: _contextBuilder.buildUserPrompt(
              question: question,
              pageContext: pageContext,
              history: history,
              observations: observations,
              forceFinal: forceFinal,
            ),
          ),
        );
        final response = parseChatProtocol(completion.text);

        if (response is ChatFinalResponse) {
          final answer = response.text.trim();
          if (answer.isEmpty) {
            throw const ChatException('模型没有返回可展示的回答。');
          }
          final structured = ChatMessageStructured(
            sources: _dedupeSources(sources),
            draft: draft,
            action: action,
            actionPlanId: actionPlan?.id,
            ambiguousCandidates: _dedupeTransactionRefs(ambiguousCandidates),
            toolNames: toolNames.toSet().toList(growable: false),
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
        try {
          execution = await _tools.execute(
            toolRequest.tool,
            toolRequest.arguments,
            conversationId: conversation.id,
          );
          observations.add(execution.observation);
          sources.addAll(execution.sources);
          draft = execution.draft ?? draft;
          action = execution.action ?? action;
          actionPlan = execution.actionPlan ?? actionPlan;
          ambiguousCandidates.addAll(execution.ambiguousCandidates);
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

  List<ChatTransactionRef> _dedupeTransactionRefs(
    List<ChatTransactionRef> refs,
  ) {
    final seen = <String>{};
    return [
      for (final ref in refs)
        if (seen.add(ref.id)) ref,
    ];
  }

  String _titleFrom(String value) {
    final compact = value.replaceAll(RegExp(r'\s+'), ' ').trim();
    final runes = compact.runes.toList();
    if (runes.length <= 24) return compact;
    return '${String.fromCharCodes(runes.take(24))}…';
  }
}
