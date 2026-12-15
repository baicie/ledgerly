import 'dart:convert';

import '../ai_models.dart';
import 'tool_catalog.dart';

/// Incremental UTF-8/SSE decoder for model streaming responses.
///
/// A complete JSON body (for endpoints or adapters that ignore `stream`) is
/// also accepted and exposed through [completeResponse].
class StreamDecoder {
  StreamDecoder() {
    _sink = const Utf8Decoder(allowMalformed: false)
        .startChunkedConversion(StringConversionSink.fromStringSink(_decoded));
  }

  final StringBuffer _decoded = StringBuffer();
  late final ByteConversionSink _sink;
  final StringBuffer _line = StringBuffer();
  final StringBuffer _data = StringBuffer();
  final StringBuffer _raw = StringBuffer();

  bool _rawMode = false;
  bool _done = false;

  Map<String, dynamic>? completeResponse;
  bool get done => _done;

  List<Map<String, dynamic>> add(List<int> bytes) {
    if (_done || completeResponse != null) return const [];
    _sink.add(bytes);
    return _consume(_takeDecoded());
  }

  List<Map<String, dynamic>> close() {
    _sink.close();
    final events = _consume(_takeDecoded());
    if (_rawMode) {
      final text = _raw.toString().trim();
      if (text.isNotEmpty) {
        final decoded = _decodeJson(text);
        completeResponse = decoded;
      }
      return events;
    }
    if (_line.isNotEmpty) {
      _consumeLine(_line.toString(), events);
      _line.clear();
    }
    _dispatch(events);
    return events;
  }

  String _takeDecoded() {
    final value = _decoded.toString();
    _decoded.clear();
    return value;
  }

  List<Map<String, dynamic>> _consume(String text) {
    final events = <Map<String, dynamic>>[];
    if (text.isEmpty) return events;
    if (!_rawMode) {
      final candidate = '${_line.toString()}$text';
      final first = candidate.trimLeft();
      if (first.startsWith('{') || first.startsWith('[')) {
        _rawMode = true;
        _raw.write(candidate);
        _line.clear();
        return events;
      }
    }
    if (_rawMode) {
      _raw.write(text);
      return events;
    }
    for (var index = 0; index < text.length; index++) {
      final code = text.codeUnitAt(index);
      if (code == 10 || code == 13) {
        if (code == 13 &&
            index + 1 < text.length &&
            text.codeUnitAt(index + 1) == 10) {
          index++;
        }
        _consumeLine(_line.toString(), events);
        _line.clear();
      } else {
        _line.writeCharCode(code);
      }
    }
    return events;
  }

  void _consumeLine(String line, List<Map<String, dynamic>> events) {
    if (_rawMode || _done) return;
    if (line.isEmpty) {
      _dispatch(events);
      return;
    }
    if (line.startsWith(':')) return;
    final colon = line.indexOf(':');
    final field = colon < 0 ? line : line.substring(0, colon);
    if (field != 'data') return;
    var value = colon < 0 ? '' : line.substring(colon + 1);
    if (value.startsWith(' ')) value = value.substring(1);
    if (_data.isNotEmpty) _data.write('\n');
    _data.write(value);
  }

  void _dispatch(List<Map<String, dynamic>> events) {
    if (_data.isEmpty) return;
    final payload = _data.toString();
    _data.clear();
    if (payload.trim() == '[DONE]') {
      _done = true;
      return;
    }
    events.add(_decodeJson(payload));
  }

  Map<String, dynamic> _decodeJson(String raw) {
    final Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } catch (_) {
      throw const ToolProtocolException(
        '流式事件不是有效 JSON。',
        code: 'invalid_stream_event',
      );
    }
    if (decoded is! Map) {
      throw const ToolProtocolException(
        '流式事件必须是 JSON 对象。',
        code: 'invalid_stream_event',
      );
    }
    return {
      for (final entry in decoded.entries) entry.key.toString(): entry.value,
    };
  }
}

/// Builds one complete protocol response from decoded stream events.
///
/// Nothing is returned until the protocol reports an explicit normal end.
/// Truncated streams, output-limit stops, failed events and incomplete JSON
/// arguments all throw instead of handing partial tool calls to the scheduler.
class ProtocolStreamAssembler {
  ProtocolStreamAssembler({
    required this.protocol,
    this.onTextDelta,
  });

  final AiWireProtocol protocol;
  final void Function(String delta)? onTextDelta;

  final StringBuffer _chatText = StringBuffer();
  final StringBuffer _chatReasoning = StringBuffer();
  final Map<int, _CallAccumulator> _chatCalls = {};
  final Map<String, int> _chatCallById = {};
  bool _chatFinished = false;
  bool _chatTruncated = false;
  int? _chatPromptTokens;
  int? _chatCompletionTokens;

  bool _responsesCompleted = false;
  bool _responsesTruncated = false;
  final Map<int, Map<String, dynamic>> _responseItems = {};
  final Map<String, StringBuffer> _responseText = {};
  final Map<String, StringBuffer> _responseArguments = {};
  List<Object?>? _completedOutput;
  int? _responsesPromptTokens;
  int? _responsesCompletionTokens;

  bool _messagesStopped = false;
  bool _messagesTruncated = false;
  final Map<int, Map<String, dynamic>> _messageBlocks = {};
  final Map<int, StringBuffer> _messageJson = {};
  int? _messagesPromptTokens;
  int? _messagesCompletionTokens;

  void add(Map<String, dynamic> event) {
    switch (protocol) {
      case AiWireProtocol.chatCompletions:
        _addChat(event);
      case AiWireProtocol.responses:
        _addResponses(event);
      case AiWireProtocol.messages:
        _addMessages(event);
    }
  }

  Map<String, dynamic> finish() {
    return switch (protocol) {
      AiWireProtocol.chatCompletions => _finishChat(),
      AiWireProtocol.responses => _finishResponses(),
      AiWireProtocol.messages => _finishMessages(),
    };
  }

  void _addChat(Map<String, dynamic> event) {
    final usage = event['usage'];
    if (usage is Map) {
      _chatPromptTokens =
          _asInt(usage['prompt_tokens'] ?? usage['input_tokens']) ??
              _chatPromptTokens;
      _chatCompletionTokens =
          _asInt(usage['completion_tokens'] ?? usage['output_tokens']) ??
              _chatCompletionTokens;
    }
    final choices = event['choices'];
    if (choices is! List || choices.isEmpty || choices.first is! Map) return;
    final choice = _map(choices.first);
    final delta = choice['delta'];
    if (delta is Map) {
      final part = _map(delta);
      final content = part['content'];
      if (content is String && content.isNotEmpty) {
        _chatText.write(content);
        onTextDelta?.call(content);
      }
      final reasoning = part['reasoning_content'];
      if (reasoning is String) _chatReasoning.write(reasoning);
      final calls = part['tool_calls'];
      if (calls is List) {
        for (final rawCall in calls) {
          if (rawCall is! Map) {
            throw const ToolProtocolException(
              '流式工具调用必须是 JSON 对象。',
              code: 'invalid_tool_call',
            );
          }
          _addChatCall(_map(rawCall));
        }
      }
    }
    final finishReason = choice['finish_reason'];
    if (finishReason is String && finishReason.isNotEmpty) {
      _chatFinished = true;
      if (!const {
        'stop',
        'tool_calls',
        'function_call',
        'end_turn',
        'stop_sequence',
        'complete',
        'completed',
      }.contains(finishReason)) {
        _chatTruncated = true;
      }
    }
  }

  void _addChatCall(Map<String, dynamic> raw) {
    final id = raw['id']?.toString();
    var index = _asInt(raw['index']);
    if (index == null && id != null && _chatCallById.containsKey(id)) {
      index = _chatCallById[id];
    }
    final callIndex = index ?? _chatCalls.length;
    final accumulator = _chatCalls.putIfAbsent(callIndex, _CallAccumulator.new);
    if (id != null && id.isNotEmpty) {
      if (accumulator.id.isEmpty) {
        accumulator.id.write(id);
        _chatCallById[id] = callIndex;
      } else if (accumulator.id.toString() != id) {
        throw const ToolProtocolException(
          '流式工具调用 ID 不一致。',
          code: 'invalid_tool_call',
        );
      }
    }
    final function = raw['function'];
    if (function is Map) {
      final map = _map(function);
      final name = map['name'];
      if (name is String) accumulator.name.write(name);
      final arguments = map['arguments'];
      if (arguments is String) {
        accumulator.arguments.write(arguments);
      } else if (arguments is Map) {
        accumulator.arguments
          ..clear()
          ..write(jsonEncode(arguments));
      }
    }
  }

  Map<String, dynamic> _finishChat() {
    if (!_chatFinished || _chatTruncated) {
      throw const ToolProtocolException(
        '流式响应未正常结束，已丢弃未完成的工具调用。',
        code: 'stream_truncated',
      );
    }
    final calls = <Map<String, dynamic>>[];
    final indexes = _chatCalls.keys.toList()..sort();
    for (final index in indexes) {
      final call = _chatCalls[index]!;
      final id = call.id.toString();
      final name = call.name.toString();
      if (id.isEmpty || name.isEmpty) {
        throw const ToolProtocolException(
          '流式工具调用缺少 ID 或工具名。',
          code: 'invalid_tool_call',
        );
      }
      calls.add({
        'id': id,
        'type': 'function',
        'function': {
          'name': name,
          'arguments':
              call.arguments.isEmpty ? '{}' : call.arguments.toString(),
        },
      });
    }
    return {
      'choices': [
        {
          'message': {
            'role': 'assistant',
            'content': _chatText.toString(),
            if (_chatReasoning.isNotEmpty)
              'reasoning_content': _chatReasoning.toString(),
            if (calls.isNotEmpty) 'tool_calls': calls,
          },
        },
      ],
      if (_chatPromptTokens != null || _chatCompletionTokens != null)
        'usage': {
          if (_chatPromptTokens != null) 'prompt_tokens': _chatPromptTokens,
          if (_chatCompletionTokens != null)
            'completion_tokens': _chatCompletionTokens,
        },
    };
  }

  void _addResponses(Map<String, dynamic> event) {
    final type = event['type']?.toString() ?? '';
    if (type == 'error' || type == 'response.failed') {
      final message = _errorMessage(event);
      throw ToolProtocolException(
        message.isEmpty ? '模型流式响应失败。' : message,
        code: 'stream_failed',
      );
    }
    if (type == 'response.output_item.added' ||
        type == 'response.output_item.done') {
      final item = event['item'];
      final index = _asInt(event['output_index']) ?? _responseItems.length;
      if (item is Map) {
        final map = _map(item);
        _responseItems[index] = map;
        if (map['type'] == 'function_call') {
          final key = _responseKey(event, map, index);
          final arguments = map['arguments'];
          if (arguments is String && arguments.isNotEmpty) {
            _responseArguments
                .putIfAbsent(key, StringBuffer.new)
                .write(arguments);
          }
        }
      }
    } else if (type == 'response.output_text.delta') {
      final delta = event['delta'];
      if (delta is String && delta.isNotEmpty) {
        final key = _responseKey(event, const {}, null);
        _responseText.putIfAbsent(key, StringBuffer.new).write(delta);
        onTextDelta?.call(delta);
      }
    } else if (type == 'response.function_call_arguments.delta') {
      final delta = event['delta'];
      if (delta is String) {
        final key = _responseKey(event, const {}, null);
        _responseArguments.putIfAbsent(key, StringBuffer.new).write(delta);
      }
    } else if (type == 'response.function_call_arguments.done') {
      final arguments = event['arguments'];
      if (arguments is String) {
        final key = _responseKey(event, const {}, null);
        _responseArguments[key] = StringBuffer(arguments);
      }
    } else if (type == 'response.completed') {
      _responsesCompleted = true;
      final response = event['response'];
      if (response is Map) {
        final map = _map(response);
        _readResponsesUsage(map);
        if (map['status'] == 'incomplete' ||
            map['incomplete_details'] != null) {
          _responsesTruncated = true;
        }
        final output = map['output'];
        if (output is List) {
          _completedOutput = [for (final item in output) _deepCopy(item)];
        }
      }
      _readResponsesUsage(event);
    } else if (type == 'response.incomplete') {
      _responsesTruncated = true;
    }
  }

  void _readResponsesUsage(Map<String, dynamic> map) {
    final usage = map['usage'];
    if (usage is Map) {
      _responsesPromptTokens = _asInt(
            usage['input_tokens'] ?? usage['prompt_tokens'],
          ) ??
          _responsesPromptTokens;
      _responsesCompletionTokens = _asInt(
            usage['output_tokens'] ?? usage['completion_tokens'],
          ) ??
          _responsesCompletionTokens;
    }
  }

  Map<String, dynamic> _finishResponses() {
    if (!_responsesCompleted || _responsesTruncated) {
      throw const ToolProtocolException(
        '流式响应未正常完成，已丢弃未完成的工具调用。',
        code: 'stream_truncated',
      );
    }
    final output = _completedOutput;
    if (output == null) {
      final items = _responseItems.keys.toList()..sort();
      final built = <Object?>[];
      for (final index in items) {
        final item = _deepCopy(_responseItems[index]!);
        if (item is! Map<String, dynamic>) continue;
        if (item['type'] == 'function_call') {
          final key = _responseKey(const <String, dynamic>{}, item, index);
          final arguments = _responseArguments[key]?.toString();
          if (arguments != null) item['arguments'] = arguments;
        } else if (item['type'] == 'message') {
          final key = _responseKey(const <String, dynamic>{}, item, index);
          final text = _responseText[key]?.toString();
          if (text != null) {
            item['content'] = [
              {'type': 'output_text', 'text': text},
            ];
          }
        }
        built.add(item);
      }
      for (final entry in _responseText.entries) {
        final alreadyBuilt = built.any((item) =>
            item is Map &&
            _responseKey(
                  const <String, dynamic>{},
                  Map<String, dynamic>.from(item),
                  null,
                ) ==
                entry.key);
        if (alreadyBuilt) continue;
        built.add({
          'type': 'message',
          'id': entry.key,
          'role': 'assistant',
          'content': [
            {'type': 'output_text', 'text': entry.value.toString()},
          ],
        });
      }
      return {
        'output': built,
        if (_responsesPromptTokens != null ||
            _responsesCompletionTokens != null)
          'usage': {
            if (_responsesPromptTokens != null)
              'input_tokens': _responsesPromptTokens,
            if (_responsesCompletionTokens != null)
              'output_tokens': _responsesCompletionTokens,
          },
      };
    }
    return {
      'output': output,
      if (_responsesPromptTokens != null || _responsesCompletionTokens != null)
        'usage': {
          if (_responsesPromptTokens != null)
            'input_tokens': _responsesPromptTokens,
          if (_responsesCompletionTokens != null)
            'output_tokens': _responsesCompletionTokens,
        },
    };
  }

  void _addMessages(Map<String, dynamic> event) {
    final type = event['type']?.toString() ?? '';
    if (type == 'error') {
      final message = _errorMessage(event);
      throw ToolProtocolException(
        message.isEmpty ? '模型流式响应失败。' : message,
        code: 'stream_failed',
      );
    }
    if (type == 'message_start') {
      final message = event['message'];
      if (message is Map) {
        _readMessagesUsage(_map(message));
      }
      _readMessagesUsage(event);
    } else if (type == 'content_block_start') {
      final index = _asInt(event['index']) ?? _messageBlocks.length;
      final block = event['content_block'];
      if (block is Map) _messageBlocks[index] = _map(block);
    } else if (type == 'content_block_delta') {
      final index = _asInt(event['index']) ?? 0;
      final delta = event['delta'];
      if (delta is Map) {
        final map = _map(delta);
        final text = map['text'];
        if (map['type'] == 'text_delta' && text is String) {
          final block = _messageBlocks.putIfAbsent(
            index,
            () => {'type': 'text', 'text': ''},
          );
          final existing = block['text']?.toString() ?? '';
          block['text'] = '$existing$text';
          onTextDelta?.call(text);
        }
        final partial = map['partial_json'];
        if (partial is String) {
          _messageJson.putIfAbsent(index, StringBuffer.new).write(partial);
        }
      }
    } else if (type == 'message_delta') {
      _readMessagesUsage(event);
      final delta = event['delta'];
      if (delta is Map && _map(delta)['stop_reason'] == 'max_tokens') {
        _messagesTruncated = true;
      }
    } else if (type == 'message_stop') {
      _messagesStopped = true;
    }
  }

  void _readMessagesUsage(Map<String, dynamic> map) {
    final usage = map['usage'];
    if (usage is Map) {
      _messagesPromptTokens = _asInt(
            usage['input_tokens'] ?? usage['prompt_tokens'],
          ) ??
          _messagesPromptTokens;
      _messagesCompletionTokens = _asInt(
            usage['output_tokens'] ?? usage['completion_tokens'],
          ) ??
          _messagesCompletionTokens;
    }
  }

  Map<String, dynamic> _finishMessages() {
    if (!_messagesStopped || _messagesTruncated) {
      throw const ToolProtocolException(
        '流式响应未正常结束，已丢弃未完成的工具调用。',
        code: 'stream_truncated',
      );
    }
    final indexes = _messageBlocks.keys.toList()..sort();
    final content = <Object?>[];
    for (final index in indexes) {
      final block = _deepCopy(_messageBlocks[index]!);
      if (block is! Map<String, dynamic>) continue;
      if (block['type'] == 'tool_use') {
        final partial = _messageJson[index]?.toString();
        if (partial != null && partial.trim().isNotEmpty) {
          final Object? parsed;
          try {
            parsed = jsonDecode(partial);
          } catch (_) {
            throw const ToolProtocolException(
              '流式工具参数不是完整 JSON。',
              code: 'invalid_arguments',
            );
          }
          if (parsed is! Map) {
            throw const ToolProtocolException(
              '流式工具参数必须是 JSON 对象。',
              code: 'invalid_arguments',
            );
          }
          block['input'] = _map(parsed);
        } else if (block['input'] is! Map) {
          block['input'] = <String, dynamic>{};
        }
      }
      content.add(block);
    }
    return {
      'content': content,
      if (_messagesPromptTokens != null || _messagesCompletionTokens != null)
        'usage': {
          if (_messagesPromptTokens != null)
            'input_tokens': _messagesPromptTokens,
          if (_messagesCompletionTokens != null)
            'output_tokens': _messagesCompletionTokens,
        },
    };
  }

  String _responseKey(
    Map<String, dynamic> event,
    Map<String, dynamic> item,
    int? index,
  ) {
    final id = event['item_id'] ?? item['id'] ?? item['call_id'];
    if (id != null && id.toString().isNotEmpty) return id.toString();
    final eventIndex = event['output_index'] ?? index;
    return eventIndex?.toString() ?? '0';
  }

  String _errorMessage(Map<String, dynamic> event) {
    for (final key in const ['message', 'error', 'detail']) {
      final value = event[key];
      if (value is String && value.trim().isNotEmpty) return value;
      if (value is Map) {
        final nested = _map(value);
        final message = nested['message'] ?? nested['detail'];
        if (message is String && message.trim().isNotEmpty) return message;
      }
    }
    final response = event['response'];
    if (response is Map) {
      final message = _map(response)['error'];
      if (message is String) return message;
      if (message is Map) {
        final nested = _map(message)['message'];
        if (nested is String) return nested;
      }
    }
    return '';
  }
}

class _CallAccumulator {
  final StringBuffer id = StringBuffer();
  final StringBuffer name = StringBuffer();
  final StringBuffer arguments = StringBuffer();
}

Map<String, dynamic> _map(Map raw) => {
      for (final entry in raw.entries) entry.key.toString(): entry.value,
    };

int? _asInt(Object? value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  return int.tryParse(value?.toString() ?? '');
}

Object? _deepCopy(Object? value) {
  if (value == null) return null;
  try {
    return jsonDecode(jsonEncode(value));
  } catch (_) {
    return value;
  }
}
