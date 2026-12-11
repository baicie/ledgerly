import 'package:flutter/foundation.dart';

import '../ai_models.dart';
import 'chat_models.dart';
import 'chat_repository.dart';
import 'chat_service.dart';

class ChatController extends ChangeNotifier {
  ChatController({
    required ChatRepository chatRepository,
    required ChatService chatService,
    required this.bookId,
    DateTime Function()? clock,
  })  : _chats = chatRepository,
        _service = chatService,
        _clock = clock ?? DateTime.now;

  final ChatRepository _chats;
  final ChatService _service;
  final String bookId;
  final DateTime Function() _clock;

  ChatConversation? _conversation;
  List<ChatConversation> _conversations = const [];
  List<ChatMessage> _messages = const [];
  ChatMessage? _optimisticUserMessage;
  bool _loading = true;
  bool _sending = false;
  String? _error;
  bool _disposed = false;

  ChatConversation? get conversation => _conversation;
  List<ChatConversation> get conversations => _conversations;
  List<ChatMessage> get messages {
    final optimistic = _optimisticUserMessage;
    return optimistic == null ? _messages : [..._messages, optimistic];
  }

  List<ChatMessage> get visibleMessages => [
        for (final message in messages)
          if (message.role == ChatMessageRole.user ||
              message.role == ChatMessageRole.assistant)
            message,
      ];

  bool get loading => _loading;
  bool get sending => _sending;
  String? get error => _error;

  Future<void> initialize({String? preferredConversationId}) async {
    _loading = true;
    _emit();
    try {
      _conversations = await _chats.listConversations(bookId);
      final selectedId = preferredConversationId ??
          (_conversations.isEmpty ? null : _conversations.first.id);
      if (selectedId != null) {
        _conversation = await _chats.conversation(selectedId, bookId: bookId);
        if (_conversation != null) {
          _messages = await _chats.messages(_conversation!.id);
        }
      }
      _error = null;
    } catch (error) {
      _error = error.toString();
    } finally {
      _loading = false;
      _emit();
    }
  }

  void startNewConversation() {
    if (_sending) return;
    _conversation = null;
    _messages = const [];
    _optimisticUserMessage = null;
    _error = null;
    _emit();
  }

  Future<void> selectConversation(String conversationId) async {
    if (_sending || _conversation?.id == conversationId) return;
    _loading = true;
    _error = null;
    _emit();
    try {
      final conversation = await _chats.conversation(
        conversationId,
        bookId: bookId,
      );
      if (conversation == null) {
        throw const ChatException('会话不存在，或不属于当前账本。');
      }
      _conversation = conversation;
      _messages = await _chats.messages(conversation.id);
    } catch (error) {
      _error = error.toString();
    } finally {
      _loading = false;
      _emit();
    }
  }

  Future<ChatTurnResult?> send({
    required String text,
    required AiSettings settings,
    ChatPageContext? pageContext,
  }) async {
    final question = text.trim();
    if (question.isEmpty || _sending) return null;
    _sending = true;
    _error = null;
    _optimisticUserMessage = ChatMessage(
      id: 'optimistic-${_clock().microsecondsSinceEpoch}',
      conversationId: _conversation?.id ?? '',
      role: ChatMessageRole.user,
      content: question,
      createdAt: _clock().toUtc(),
    );
    _emit();
    try {
      final result = await _service.sendMessage(
        bookId: bookId,
        text: question,
        settings: settings,
        conversationId: _conversation?.id,
        pageContext: pageContext,
      );
      _conversation = result.conversation;
      _messages = await _chats.messages(result.conversation.id);
      _optimisticUserMessage = null;
      await _refreshConversationList();
      return result;
    } catch (error) {
      _optimisticUserMessage = null;
      _error = error.toString();
      final conversationId =
          error is ChatException ? error.conversationId : null;
      if (conversationId != null) {
        try {
          _conversation =
              await _chats.conversation(conversationId, bookId: bookId);
          if (_conversation != null) {
            _messages = await _chats.messages(conversationId);
            await _refreshConversationList();
          }
        } catch (_) {}
      }
      return null;
    } finally {
      _sending = false;
      _optimisticUserMessage = null;
      _emit();
    }
  }

  Future<void> deleteCurrentConversation() async {
    final current = _conversation;
    if (current == null || _sending) return;
    await _chats.deleteConversation(conversationId: current.id, bookId: bookId);
    _conversation = null;
    _messages = const [];
    _error = null;
    await _refreshConversationList();
    _emit();
  }

  Future<void> clearAllConversations() async {
    if (_sending) return;
    await _chats.clearBook(bookId);
    _conversation = null;
    _messages = const [];
    _conversations = const [];
    _error = null;
    _emit();
  }

  void clearError() {
    if (_error == null) return;
    _error = null;
    _emit();
  }

  Future<void> _refreshConversationList() async {
    _conversations = await _chats.listConversations(bookId);
  }

  void _emit() {
    if (_disposed) return;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
