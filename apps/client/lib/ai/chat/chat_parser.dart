import 'dart:convert';

import '../agent/agent_loop.dart';

sealed class ChatProtocolResponse {
  const ChatProtocolResponse();
}

class ChatFinalResponse extends ChatProtocolResponse {
  const ChatFinalResponse(this.text);

  final String text;
}

class ChatToolRequestResponse extends ChatProtocolResponse {
  const ChatToolRequestResponse({required this.tool, required this.arguments});

  final String tool;
  final Map<String, dynamic> arguments;
}

class ChatProtocolException implements Exception {
  const ChatProtocolException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Adapts the legacy text protocol into the unified [ModelStep] shape.
///
/// Native providers can construct [ModelStep] values directly; the loop only
/// dispatches [ToolBatch] and [FinalAnswer] regardless of protocol.
ModelStep parseChatModelStep(String raw) {
  final response = parseChatProtocol(raw);
  return switch (response) {
    ChatToolRequestResponse(:final tool, :final arguments) => ToolBatch([
        (
          wireId: '',
          name: tool,
          arguments: arguments,
        ),
      ]),
    ChatFinalResponse(:final text) => FinalAnswer(text),
  };
}

ChatProtocolResponse parseChatProtocol(String raw) {
  final text = raw.trim();
  if (text.isEmpty) {
    throw const ChatProtocolException('模型返回了空内容。');
  }

  final decoded = _decodeEmbeddedObject(text);
  if (decoded != null) {
    final response = _parseObject(decoded, fallbackText: text);
    if (response != null) return response;
  }
  return ChatFinalResponse(_stripCodeFence(text).trim());
}

Map<String, dynamic>? _decodeEmbeddedObject(String raw) {
  final unfenced = _stripCodeFence(raw).trim();
  final direct = _tryDecodeObject(unfenced);
  if (direct != null) return direct;

  final start = unfenced.indexOf('{');
  if (start < 0) return null;

  var depth = 0;
  var inString = false;
  var escaped = false;
  for (var index = start; index < unfenced.length; index++) {
    final char = unfenced[index];
    if (inString) {
      if (escaped) {
        escaped = false;
      } else if (char == r'\') {
        escaped = true;
      } else if (char == '"') {
        inString = false;
      }
      continue;
    }
    if (char == '"') {
      inString = true;
    } else if (char == '{') {
      depth += 1;
    } else if (char == '}') {
      depth -= 1;
      if (depth == 0) {
        return _tryDecodeObject(unfenced.substring(start, index + 1));
      }
    }
  }
  return null;
}

Map<String, dynamic>? _tryDecodeObject(String raw) {
  try {
    final decoded = jsonDecode(raw);
    if (decoded is Map<String, dynamic>) return decoded;
    if (decoded is Map) return Map<String, dynamic>.from(decoded);
  } catch (_) {}
  return null;
}

ChatProtocolResponse? _parseObject(
  Map<String, dynamic> object, {
  required String fallbackText,
}) {
  final type = object['type']?.toString().trim().toLowerCase();
  if (type == 'tool_request' || type == 'tool_call') {
    final tool = object['tool']?.toString().trim();
    if (tool == null || tool.isEmpty) {
      throw const ChatProtocolException('工具请求缺少工具名。');
    }
    return ChatToolRequestResponse(
      tool: tool,
      arguments: _decodeArguments(object['arguments']),
    );
  }

  final function =
      _asObject(object['function']) ?? _asObject(object['function_call']);
  if (function != null) {
    final tool = function['name']?.toString().trim();
    if (tool == null || tool.isEmpty) {
      throw const ChatProtocolException('函数调用缺少工具名。');
    }
    return ChatToolRequestResponse(
      tool: tool,
      arguments: _decodeArguments(
        function['arguments'] ?? function['args'],
      ),
    );
  }

  if (type == 'final' ||
      type == 'answer' ||
      type == 'response' ||
      type == 'message') {
    final content = object['message'] ??
        object['content'] ??
        object['text'] ??
        object['answer'];
    if (content == null) {
      throw const ChatProtocolException('最终回答缺少 message 字段。');
    }
    final text = content is String ? content : jsonEncode(content);
    if (text.trim().isEmpty) {
      throw const ChatProtocolException('最终回答为空。');
    }
    return ChatFinalResponse(text.trim());
  }

  final intent = object['intent']?.toString().trim();
  if (intent == 'draft_transaction' || intent == 'create_transaction') {
    return ChatToolRequestResponse(
      tool: 'draft_transaction',
      arguments: {
        if (object['occurredAt'] != null) 'occurredAt': object['occurredAt'],
        if (object['amount'] != null) 'amount': object['amount'],
        if (object['description'] != null) 'description': object['description'],
        if (object['categoryName'] != null)
          'categoryName': object['categoryName'],
        if (object['accountName'] != null) 'accountName': object['accountName'],
        if (object['kind'] != null) 'kind': object['kind'],
      },
    );
  }

  final tool = object['tool']?.toString().trim();
  if (tool != null && tool.isNotEmpty) {
    final rawArguments = object['arguments'] ?? object['args'];
    if (rawArguments == null) {
      throw const ChatProtocolException('工具请求缺少 arguments。');
    }
    return ChatToolRequestResponse(
      tool: tool,
      arguments: _decodeArguments(rawArguments),
    );
  }

  if (type == null && object['message'] is String) {
    final text = object['message'] as String;
    if (text.trim().isNotEmpty) return ChatFinalResponse(text.trim());
  }

  if (type == null && object['content'] is String && object.length == 1) {
    final text = object['content'] as String;
    if (text.trim().isNotEmpty) return ChatFinalResponse(text.trim());
  }

  if (type != null ||
      object.containsKey('function') ||
      object.containsKey('function_call') ||
      object.containsKey('intent') ||
      object.containsKey('tool')) {
    throw const ChatProtocolException('模型返回了无法识别的工具或协议对象。');
  }

  return ChatFinalResponse(fallbackText);
}

Map<String, dynamic>? _asObject(Object? raw) {
  if (raw is Map<String, dynamic>) return raw;
  if (raw is Map) return Map<String, dynamic>.from(raw);
  return null;
}

Map<String, dynamic> _decodeArguments(Object? raw) {
  if (raw == null) return const {};
  if (raw is Map<String, dynamic>) return raw;
  if (raw is Map) return Map<String, dynamic>.from(raw);
  if (raw is String) {
    final decoded = _tryDecodeObject(raw.trim());
    if (decoded != null) return decoded;
  }
  throw const ChatProtocolException('工具参数必须是 JSON 对象。');
}

String _stripCodeFence(String value) {
  final trimmed = value.trim();
  if (!trimmed.startsWith('```')) return trimmed;
  final firstLine = trimmed.indexOf('\n');
  if (firstLine < 0) return trimmed;
  var body = trimmed.substring(firstLine + 1).trim();
  if (body.endsWith('```')) {
    body = body.substring(0, body.length - 3).trim();
  }
  return body;
}
