import 'dart:convert';

import '../ai_models.dart';
import 'tool_catalog.dart';

export 'tool_catalog.dart'
    show
        ChatToolCatalog,
        ChatToolDefinition,
        ToolProtocolException,
        rejectForbiddenPermissionFields;

typedef ToolCall = ({
  String wireId,
  String name,
  Map<String, dynamic> arguments,
});

class ToolResult {
  const ToolResult({
    required this.wireId,
    required this.result,
    this.isError = false,
  });

  final String wireId;
  final Object? result;
  final bool isError;
}

class ToolCapabilityCache {
  final Set<String> _disabled = <String>{};

  bool isDisabled({
    required String endpoint,
    required String model,
    required AiWireProtocol protocol,
    required String capability,
  }) {
    return _disabled.contains(_key(endpoint, model, protocol, capability));
  }

  bool markDisabled({
    required String endpoint,
    required String model,
    required AiWireProtocol protocol,
    required String capability,
  }) {
    return _disabled.add(_key(endpoint, model, protocol, capability));
  }

  void clear() => _disabled.clear();

  String _key(
    String endpoint,
    String model,
    AiWireProtocol protocol,
    String capability,
  ) {
    return '$endpoint|$model|${protocol.name}|$capability';
  }
}

class ToolCapability {
  ToolCapability._();

  static const tools = 'tools';
  static const stream = 'stream';
  static const reasoning = 'reasoning';
}

/// Returns the catalog entries currently available to the model. Memory tools
/// are removed when memory is off or no memory store is configured.
List<ChatToolDefinition> availableChatTools({
  AiMemoryMode memoryMode = AiMemoryMode.book,
  bool memoryStoreAvailable = true,
  Set<String>? enabledTools,
}) {
  final memoryEnabled = memoryStoreAvailable && memoryMode != AiMemoryMode.off;
  return [
    for (final definition in ChatToolCatalog.all)
      if ((memoryEnabled || !definition.isMemory) &&
          (enabledTools == null || enabledTools.contains(definition.name)))
        definition,
  ];
}

class ToolProtocolSession {
  ToolProtocolSession({
    List<ChatToolDefinition>? tools,
    this.legacySystemPrompt,
    bool nativeToolsEnabled = true,
    ToolCapabilityCache? capabilityCache,
    this.canRetryRequest,
    this.onRequestAttempt,
  })  : tools = List.unmodifiable(tools ?? ChatToolCatalog.all),
        capabilityCache = capabilityCache ?? ToolCapabilityCache(),
        _nativeToolsEnabled = nativeToolsEnabled {
    _toolByName = {
      for (final definition in this.tools) definition.name: definition,
    };
  }

  factory ToolProtocolSession.forSettings({
    required AiSettings settings,
    required String legacySystemPrompt,
    bool memoryStoreAvailable = true,
    Set<String>? enabledTools,
    ToolCapabilityCache? capabilityCache,
    bool Function()? canRetryRequest,
    void Function()? onRequestAttempt,
  }) {
    return ToolProtocolSession(
      tools: availableChatTools(
        memoryMode: settings.memoryMode,
        memoryStoreAvailable: memoryStoreAvailable,
        enabledTools: enabledTools,
      ),
      legacySystemPrompt: legacySystemPrompt,
      capabilityCache: capabilityCache,
      canRetryRequest: canRetryRequest,
      onRequestAttempt: onRequestAttempt,
    );
  }

  final List<ChatToolDefinition> tools;
  final String? legacySystemPrompt;
  final ToolCapabilityCache capabilityCache;

  /// Optional gate used before an automatic capability-fallback retry. A
  /// caller can return false when the run's model-request budget is exhausted.
  final bool Function()? canRetryRequest;

  /// Invoked once for every HTTP model request attempt, including an internal
  /// capability-fallback retry, so the caller can account for request budget.
  final void Function()? onRequestAttempt;

  late final Map<String, ChatToolDefinition> _toolByName;

  AiWireProtocol? _protocol;
  bool _nativeToolsEnabled;
  bool _toolsEnabled = true;
  bool _compactSchemas = false;
  bool _streamDisabled = false;
  bool _reasoningDisabled = false;
  String? _initialUserPrompt;
  String? _nativeSystemPrompt;
  final List<_ProtocolTurn> _turns = [];
  int _requestAttempts = 0;

  bool get nativeToolsEnabled => _nativeToolsEnabled;
  bool get toolsEnabled => _toolsEnabled;
  bool get streamDisabled => _streamDisabled;
  bool get compactSchemas => _compactSchemas;
  bool get reasoningDisabled => _reasoningDisabled;
  bool get hasPendingToolResults => _turns.any((turn) => turn.calls.any(
        (call) => !turn.results.containsKey(call.wireId),
      ));
  AiWireProtocol? get lockedProtocol => _protocol;
  int get requestAttempts => _requestAttempts;

  /// Keeps the native conversation context but omits tool definitions for the
  /// single final request allowed after the tool budget is exhausted.
  void disableToolsForFinalRequest() {
    _toolsEnabled = false;
  }

  /// Keeps every tool name and argument shape but drops descriptive text.
  /// Callers use this before reserving context space for large catalogs.
  void compactToolSchemas() {
    _compactSchemas = true;
  }

  void prepareForRequest(AiSettings settings) {
    final protocol = settings.wireProtocol;
    if (_protocol == null) {
      _protocol = protocol;
    } else if (_protocol != protocol) {
      throw const ToolProtocolException(
        '单轮协议会话不能切换协议。',
        code: 'invalid_protocol',
      );
    }
    final endpoint = settings.normalizedBaseUrl;
    final model = _selectedModel(settings);
    if (_nativeToolsEnabled &&
        capabilityCache.isDisabled(
          endpoint: endpoint,
          model: model,
          protocol: protocol,
          capability: ToolCapability.tools,
        )) {
      _fallbackToLegacy();
    }
    if (capabilityCache.isDisabled(
      endpoint: endpoint,
      model: model,
      protocol: protocol,
      capability: ToolCapability.stream,
    )) {
      _streamDisabled = true;
    }
    if (capabilityCache.isDisabled(
      endpoint: endpoint,
      model: model,
      protocol: protocol,
      capability: ToolCapability.reasoning,
    )) {
      _reasoningDisabled = true;
    }
  }

  void recordRequestAttempt() {
    _requestAttempts += 1;
    onRequestAttempt?.call();
  }

  Map<String, dynamic> buildRequestBody(
    AiChatRequest request,
    AiSettings settings, {
    bool streaming = false,
  }) {
    if (_protocol == null) {
      _protocol = settings.wireProtocol;
    } else if (_protocol != settings.wireProtocol) {
      throw const ToolProtocolException(
        '单轮协议会话不能切换协议。',
        code: 'invalid_protocol',
      );
    }
    final protocol = _protocol!;
    if (!_nativeToolsEnabled) {
      return _buildLegacyBody(
        request,
        settings,
        protocol,
        streaming: streaming,
      );
    }
    if (_initialUserPrompt == null) {
      _initialUserPrompt = request.userPrompt;
      _nativeSystemPrompt = request.systemPrompt;
    }
    _requireAllResults();
    final systemPrompt = _nativeSystemPrompt ?? request.systemPrompt;
    final userPrompt = _initialUserPrompt!;
    final reasoning = _reasoningDisabled
        ? null
        : (request.reasoningLevel ??
            (settings.hasExplicitReasoningLevel
                ? settings.reasoningLevel
                : null));
    final model = _selectedModel(settings);
    final includeTools = _toolsEnabled && tools.isNotEmpty;
    return switch (protocol) {
      AiWireProtocol.chatCompletions => {
          'model': model,
          'messages': _chatMessages(
            systemPrompt,
            userPrompt,
          ),
          if (!_streamDisabled) 'stream': streaming,
          'max_tokens': 800,
          'temperature': 0.3,
          if (!_reasoningDisabled)
            if (settings.usesDeepSeekThinking)
              'thinking': {
                'type': reasoning?.deepSeekThinking == true
                    ? 'enabled'
                    : 'disabled',
              }
            else if (reasoning != null && reasoning.chatReasoningEffort != null)
              'reasoning_effort': reasoning.chatReasoningEffort,
          if (includeTools)
            'tools': [
              for (final definition in tools)
                _chatCompletionsTool(
                  definition,
                  compact: _compactSchemas,
                ),
            ],
        },
      AiWireProtocol.messages => {
          'model': model,
          'system': systemPrompt,
          'messages': _messagesMessages(userPrompt),
          'max_tokens': 800,
          'temperature': 0.3,
          if (!_reasoningDisabled && reasoning != null)
            'metadata': {'reasoning_level': reasoning.name},
          if (includeTools)
            'tools': [
              for (final definition in tools)
                _messagesTool(definition, compact: _compactSchemas),
            ],
        },
      AiWireProtocol.responses => {
          'model': model,
          'instructions': systemPrompt,
          'input': _responsesInput(userPrompt),
          'max_output_tokens': 800,
          'temperature': 0.3,
          if (!_reasoningDisabled && reasoning?.responsesEffort != null)
            'reasoning': {'effort': reasoning!.responsesEffort},
          if (includeTools)
            'tools': [
              for (final definition in tools)
                _responsesTool(definition, compact: _compactSchemas),
            ],
        },
    };
  }

  Map<String, dynamic> _buildLegacyBody(
    AiChatRequest request,
    AiSettings settings,
    AiWireProtocol protocol, {
    bool streaming = false,
  }) {
    final systemPrompt = legacySystemPrompt ?? request.systemPrompt;
    final userPrompt = request.userPrompt;
    final reasoning = _reasoningDisabled
        ? null
        : (request.reasoningLevel ??
            (settings.hasExplicitReasoningLevel
                ? settings.reasoningLevel
                : null));
    final model = _selectedModel(settings);
    return switch (protocol) {
      AiWireProtocol.chatCompletions => {
          'model': model,
          'messages': [
            {'role': 'system', 'content': systemPrompt},
            {'role': 'user', 'content': userPrompt},
          ],
          if (!_streamDisabled) 'stream': streaming,
          'max_tokens': 800,
          'temperature': 0.3,
          if (!_reasoningDisabled)
            if (settings.usesDeepSeekThinking)
              'thinking': {
                'type': reasoning?.deepSeekThinking == true
                    ? 'enabled'
                    : 'disabled',
              }
            else if (reasoning != null && reasoning.chatReasoningEffort != null)
              'reasoning_effort': reasoning.chatReasoningEffort,
        },
      AiWireProtocol.messages => {
          'model': model,
          'system': systemPrompt,
          'messages': [
            {'role': 'user', 'content': userPrompt},
          ],
          'max_tokens': 800,
          'temperature': 0.3,
          if (!_reasoningDisabled && reasoning != null)
            'metadata': {'reasoning_level': reasoning.name},
        },
      AiWireProtocol.responses => {
          'model': model,
          'instructions': systemPrompt,
          'input': userPrompt,
          'max_output_tokens': 800,
          'temperature': 0.3,
          if (!_reasoningDisabled && reasoning?.responsesEffort != null)
            'reasoning': {'effort': reasoning!.responsesEffort},
        },
    };
  }

  List<Map<String, dynamic>> _chatMessages(
    String systemPrompt,
    String userPrompt,
  ) {
    final messages = <Map<String, dynamic>>[
      {'role': 'system', 'content': systemPrompt},
      {'role': 'user', 'content': userPrompt},
    ];
    for (final turn in _turns) {
      messages.add({
        'role': 'assistant',
        'content': turn.chatContent,
        'tool_calls': [
          for (final call in turn.calls)
            {
              'id': call.wireId,
              'type': 'function',
              'function': {
                'name': call.name,
                'arguments': jsonEncode(call.arguments),
              },
            },
        ],
        if (!_reasoningDisabled && turn.chatReasoningContent != null)
          'reasoning_content': turn.chatReasoningContent,
      });
      for (final call in turn.calls) {
        final result = turn.results[call.wireId]!;
        messages.add({
          'role': 'tool',
          'tool_call_id': call.wireId,
          'content': _encodeToolResult(result),
        });
      }
    }
    return messages;
  }

  List<Map<String, dynamic>> _messagesMessages(String userPrompt) {
    final messages = <Map<String, dynamic>>[
      {'role': 'user', 'content': userPrompt},
    ];
    for (final turn in _turns) {
      messages.add({
        'role': 'assistant',
        'content': _deepCopyJson(turn.messagesContent),
      });
      messages.add({
        'role': 'user',
        'content': [
          for (final call in turn.calls)
            {
              'type': 'tool_result',
              'tool_use_id': call.wireId,
              'content': _encodeToolResult(turn.results[call.wireId]!),
              if (turn.results[call.wireId]!.isError) 'is_error': true,
            },
        ],
      });
    }
    return messages;
  }

  List<Object?> _responsesInput(String userPrompt) {
    final input = <Object?>[
      {'role': 'user', 'content': userPrompt},
    ];
    for (final turn in _turns) {
      input.addAll(
        (turn.responsesOutput ?? const []).map((item) => _deepCopyJson(item)),
      );
      for (final call in turn.calls) {
        input.add({
          'type': 'function_call_output',
          'call_id': call.wireId,
          'output': _encodeToolResult(turn.results[call.wireId]!),
        });
      }
    }
    return input;
  }

  void addToolResults(Iterable<ToolResult> results) {
    for (final result in results) {
      if (result.wireId.trim().isEmpty) {
        throw const ToolProtocolException(
          '工具结果缺少调用 ID。',
          code: 'invalid_tool_result',
        );
      }
      var matched = false;
      for (final turn in _turns.reversed) {
        for (final call in turn.calls) {
          if (call.wireId != result.wireId) continue;
          matched = true;
          if (!turn.results.containsKey(result.wireId)) {
            turn.results[result.wireId] = result;
          }
          break;
        }
        if (matched) break;
      }
      if (!matched) {
        throw ToolProtocolException(
          '工具结果引用了未知的调用 ID：${result.wireId}',
          code: 'invalid_tool_result',
        );
      }
    }
  }

  void _requireAllResults() {
    for (final turn in _turns) {
      for (final call in turn.calls) {
        if (!turn.results.containsKey(call.wireId)) {
          throw ToolProtocolException(
            '工具调用 ${call.wireId} 的结果尚未回填。',
            code: 'missing_tool_result',
          );
        }
      }
    }
  }

  AiChatResult parseResponse(
    Map<String, dynamic> data,
    AiSettings settings,
  ) {
    final protocol = _protocol ?? settings.wireProtocol;
    if (_protocol != null && _protocol != settings.wireProtocol) {
      throw const ToolProtocolException(
        '单轮协议会话不能切换协议。',
        code: 'invalid_protocol',
      );
    }
    final usage = data['usage'];
    final promptTokens = usage is Map
        ? _asInt(usage['prompt_tokens'] ?? usage['input_tokens'])
        : null;
    final completionTokens = usage is Map
        ? _asInt(usage['completion_tokens'] ?? usage['output_tokens'])
        : null;

    if (!_nativeToolsEnabled) {
      final text = _legacyText(data, protocol);
      return AiChatResult(
        text: text,
        promptTokens: promptTokens,
        completionTokens: completionTokens,
      );
    }

    switch (protocol) {
      case AiWireProtocol.chatCompletions:
        return _parseChatCompletions(data, promptTokens, completionTokens);
      case AiWireProtocol.responses:
        return _parseResponses(data, promptTokens, completionTokens);
      case AiWireProtocol.messages:
        return _parseMessages(data, promptTokens, completionTokens);
    }
  }

  AiChatResult _parseChatCompletions(
    Map<String, dynamic> data,
    int? promptTokens,
    int? completionTokens,
  ) {
    final choices = data['choices'];
    Map<String, dynamic>? message;
    if (choices is List && choices.isNotEmpty && choices.first is Map) {
      final rawMessage = (choices.first as Map)['message'];
      if (rawMessage is Map) message = _stringKeyedMap(rawMessage);
    }
    final calls = <ToolCall>[];
    if (message != null && message['tool_calls'] != null) {
      final rawCalls = message['tool_calls'];
      if (rawCalls is! List) {
        throw const ToolProtocolException(
          'tool_calls 必须是数组。',
          code: 'invalid_tool_call',
        );
      }
      final seen = <String>{};
      for (final rawCall in rawCalls) {
        if (rawCall is! Map) {
          throw const ToolProtocolException(
            '工具调用项必须是 JSON 对象。',
            code: 'invalid_tool_call',
          );
        }
        final call = _stringKeyedMap(rawCall);
        rejectForbiddenPermissionFields(call, path: 'tool_call');
        final id = _requireId(call['id'], 'tool_calls[].id');
        if (!seen.add(id)) {
          throw ToolProtocolException(
            '同一响应内存在重复的工具调用 ID：$id',
            code: 'duplicate_tool_call_id',
          );
        }
        final type = call['type'];
        if (type != null && type != 'function') {
          throw ToolProtocolException(
            '不支持的工具调用类型：$type',
            code: 'invalid_tool_call',
          );
        }
        final function = call['function'];
        if (function is! Map) {
          throw const ToolProtocolException(
            '工具调用缺少 function 对象。',
            code: 'invalid_tool_call',
          );
        }
        final functionMap = _stringKeyedMap(function);
        rejectForbiddenPermissionFields(functionMap,
            path: 'tool_call.function');
        final name = _requireName(functionMap['name']);
        final arguments = _parseArgumentsString(
          functionMap['arguments'],
          'tool_calls[].function.arguments',
        );
        final definition = _requireTool(name);
        final validated = definition.validateArguments(arguments);
        calls.add((wireId: id, name: name, arguments: validated));
      }
    }
    final text = message?['content']?.toString() ?? '';
    final reasoningContent = message?['reasoning_content'];
    if (calls.isNotEmpty) {
      _ensureToolsAllowed();
      final turn = _ProtocolTurn(
        calls: calls,
        chatContent: message?['content'],
        chatReasoningContent:
            reasoningContent is String ? reasoningContent : null,
      );
      _turns.add(turn);
    }
    return AiChatResult(
      text: text,
      promptTokens: promptTokens,
      completionTokens: completionTokens,
      toolCalls: List.unmodifiable(calls),
    );
  }

  AiChatResult _parseResponses(
    Map<String, dynamic> data,
    int? promptTokens,
    int? completionTokens,
  ) {
    final rawOutput = data['output'];
    final output = rawOutput is List ? rawOutput : const <Object?>[];
    final calls = <ToolCall>[];
    final rawItems = <Object?>[];
    final seen = <String>{};
    for (final rawItem in output) {
      if (rawItem is! Map) {
        throw const ToolProtocolException(
          'Responses output 项必须是 JSON 对象。',
          code: 'invalid_tool_call',
        );
      }
      final item = _stringKeyedMap(rawItem);
      if (item['type'] == 'function_call') {
        rejectForbiddenPermissionFields(item, path: 'output[].function_call');
        final callId = _requireId(item['call_id'], 'function_call.call_id');
        if (!seen.add(callId)) {
          throw ToolProtocolException(
            '同一响应内存在重复的工具调用 ID：$callId',
            code: 'duplicate_tool_call_id',
          );
        }
        final name = _requireName(item['name']);
        final arguments = _parseArgumentsString(
          item['arguments'],
          'function_call.arguments',
        );
        final definition = _requireTool(name);
        final validated = definition.validateArguments(arguments);
        calls.add((wireId: callId, name: name, arguments: validated));
      }
      rawItems.add(_deepCopyJson(rawItem));
    }
    final text = _legacyText(data, AiWireProtocol.responses);
    if (calls.isNotEmpty) {
      _ensureToolsAllowed();
      _turns.add(
        _ProtocolTurn(
          calls: calls,
          responsesOutput: rawItems,
        ),
      );
    }
    return AiChatResult(
      text: text,
      promptTokens: promptTokens,
      completionTokens: completionTokens,
      toolCalls: List.unmodifiable(calls),
    );
  }

  AiChatResult _parseMessages(
    Map<String, dynamic> data,
    int? promptTokens,
    int? completionTokens,
  ) {
    final content = data['content'];
    final calls = <ToolCall>[];
    final seen = <String>{};
    if (content is List) {
      for (final rawBlock in content) {
        if (rawBlock is! Map) continue;
        final block = _stringKeyedMap(rawBlock);
        if (block['type'] != 'tool_use') continue;
        rejectForbiddenPermissionFields(block, path: 'content[].tool_use');
        final id = _requireId(block['id'], 'tool_use.id');
        if (!seen.add(id)) {
          throw ToolProtocolException(
            '同一响应内存在重复的工具调用 ID：$id',
            code: 'duplicate_tool_call_id',
          );
        }
        final name = _requireName(block['name']);
        final input = block['input'];
        if (input is! Map) {
          throw const ToolProtocolException(
            'tool_use.input 必须是 JSON 对象。',
            code: 'invalid_arguments',
          );
        }
        final arguments = _stringKeyedMap(input);
        final definition = _requireTool(name);
        final validated = definition.validateArguments(arguments);
        calls.add((wireId: id, name: name, arguments: validated));
      }
    }
    final text = _contentText(content);
    if (calls.isNotEmpty) {
      _ensureToolsAllowed();
      _turns.add(
        _ProtocolTurn(
          calls: calls,
          messagesContent:
              content is List ? _deepCopyJson(content) : const <Object?>[],
        ),
      );
    }
    return AiChatResult(
      text: text,
      promptTokens: promptTokens,
      completionTokens: completionTokens,
      toolCalls: List.unmodifiable(calls),
    );
  }

  void _ensureToolsAllowed() {
    if (!_toolsEnabled) {
      throw const ToolProtocolException(
        '工具调用已禁用，最终请求不允许继续请求工具。',
        code: 'tools_disabled',
      );
    }
  }

  String _requireId(Object? raw, String field) {
    if (raw is! String || raw.trim().isEmpty) {
      throw ToolProtocolException(
        '$field 缺少有效的调用 ID。',
        code: 'missing_tool_call_id',
      );
    }
    return raw.trim();
  }

  String _requireName(Object? raw) {
    if (raw is! String || raw.trim().isEmpty) {
      throw const ToolProtocolException(
        '工具调用缺少工具名。',
        code: 'invalid_tool_call',
      );
    }
    return raw.trim();
  }

  Map<String, dynamic> _parseArgumentsString(Object? raw, String field) {
    if (raw is! String) {
      throw ToolProtocolException(
        '$field 必须是 JSON 对象字符串。',
        code: 'invalid_arguments',
      );
    }
    final Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } catch (_) {
      throw ToolProtocolException(
        '$field 不是有效 JSON。',
        code: 'invalid_arguments',
      );
    }
    if (decoded is! Map) {
      throw ToolProtocolException(
        '$field 必须是 JSON 对象。',
        code: 'invalid_arguments',
      );
    }
    return _stringKeyedMap(decoded);
  }

  ChatToolDefinition _requireTool(String name) {
    final definition = _toolByName[name];
    if (definition == null) {
      throw ToolProtocolException(
        '模型请求了未提供的工具：$name',
        code: 'unknown_tool',
      );
    }
    return definition;
  }

  /// Returns true when this error explicitly says one of tools, streaming or
  /// reasoning parameters is unsupported and a fallback retry is warranted.
  bool handleCapabilityError({
    required int? statusCode,
    required Object? responseData,
    required AiSettings settings,
  }) {
    if (statusCode != 400 && statusCode != 422) return false;
    final message = _errorMessage(responseData).toLowerCase();
    if (message.isEmpty) return false;
    final protocol = _protocol ?? settings.wireProtocol;
    final capabilities = <String>{};
    if (_mentionsUnsupported(message, const [
      'tools',
      'tool_choice',
      'tool choice',
      'functions',
      'function calling',
      'function_call',
      '工具',
      '函数调用',
    ])) {
      capabilities.add(ToolCapability.tools);
    }
    if (_mentionsUnsupported(message, const ['stream', 'streaming', '流式'])) {
      capabilities.add(ToolCapability.stream);
    }
    if (_mentionsUnsupported(message, const [
      'reasoning_effort',
      'reasoning',
      'thinking',
      'reasoning_content',
      '推理',
      '思考',
    ])) {
      capabilities.add(ToolCapability.reasoning);
    }
    if (capabilities.isEmpty) return false;
    final endpoint = settings.normalizedBaseUrl;
    final model = _selectedModel(settings);
    final newly = <String>[];
    for (final capability in capabilities) {
      if (!capabilityCache.isDisabled(
        endpoint: endpoint,
        model: model,
        protocol: protocol,
        capability: capability,
      )) {
        newly.add(capability);
      }
    }
    if (newly.isEmpty) return false;
    if (canRetryRequest != null && !canRetryRequest!()) return false;
    for (final capability in newly) {
      capabilityCache.markDisabled(
        endpoint: endpoint,
        model: model,
        protocol: protocol,
        capability: capability,
      );
      switch (capability) {
        case ToolCapability.tools:
          _fallbackToLegacy();
        case ToolCapability.stream:
          _streamDisabled = true;
        case ToolCapability.reasoning:
          _reasoningDisabled = true;
      }
    }
    return true;
  }

  void _fallbackToLegacy() {
    _nativeToolsEnabled = false;
    _initialUserPrompt = null;
    _nativeSystemPrompt = null;
    _turns.clear();
  }

  /// Drops the native protocol chain and rebuilds one redacted legacy prompt.
  ///
  /// Callers only use this when the serialized native request exceeds the
  /// context window. Whole turns are dropped together so no half pair remains.
  void restartWithProjectedPrompt() {
    _fallbackToLegacy();
  }

  /// Public tool schema currently included in the request, used to reserve
  /// space before the final body is serialized.
  String? activeToolSchemaJson(AiSettings settings) {
    if (!_nativeToolsEnabled || !_toolsEnabled) return null;
    final protocol = _protocol ?? settings.wireProtocol;
    return jsonEncode([
      for (final definition in tools)
        switch (protocol) {
          AiWireProtocol.chatCompletions =>
            _chatCompletionsTool(definition, compact: _compactSchemas),
          AiWireProtocol.messages =>
            _messagesTool(definition, compact: _compactSchemas),
          AiWireProtocol.responses =>
            _responsesTool(definition, compact: _compactSchemas),
        },
    ]);
  }

  bool _mentionsUnsupported(String message, List<String> subjects) {
    if (!subjects.any(message.contains)) return false;
    const markers = <String>[
      'not support',
      "doesn't support",
      'does not support',
      'unsupported',
      'not allowed',
      'not permitted',
      'unknown parameter',
      'unknown field',
      'unrecognized',
      'unexpected parameter',
      'not available',
      '不支持',
      '未支持',
      '不可用',
      '未知参数',
      '不识别',
    ];
    return markers.any(message.contains);
  }

  String _errorMessage(Object? data) {
    if (data is String) return data;
    if (data is Map) {
      final map = _stringKeyedMap(data);
      for (final key in const ['error', 'message', 'detail', 'error_message']) {
        final value = map[key];
        if (value is String && value.trim().isNotEmpty) return value;
        if (value is Map) {
          final nested = _stringKeyedMap(value);
          final message = nested['message'] ?? nested['detail'];
          if (message is String && message.trim().isNotEmpty) return message;
        }
      }
      try {
        return jsonEncode(data);
      } catch (_) {
        return data.toString();
      }
    }
    return data?.toString() ?? '';
  }
}

class _ProtocolTurn {
  _ProtocolTurn({
    required this.calls,
    this.chatContent,
    this.chatReasoningContent,
    this.responsesOutput,
    this.messagesContent,
  });

  final List<ToolCall> calls;
  final Object? chatContent;
  final String? chatReasoningContent;
  final List<Object?>? responsesOutput;
  final Object? messagesContent;
  final Map<String, ToolResult> results = <String, ToolResult>{};
}

String _selectedModel(AiSettings settings) {
  final model = settings.model.trim();
  return model.isEmpty ? AiSettings.defaultModel : model;
}

Map<String, Object?> _chatCompletionsTool(
  ChatToolDefinition definition, {
  bool compact = false,
}) {
  return {
    'type': 'function',
    'function': {
      'name': definition.name,
      if (!compact) 'description': definition.description,
      'parameters': _toolParameters(definition, compact: compact),
    },
  };
}

Map<String, Object?> _responsesTool(
  ChatToolDefinition definition, {
  bool compact = false,
}) {
  return {
    'type': 'function',
    'name': definition.name,
    if (!compact) 'description': definition.description,
    'parameters': _toolParameters(definition, compact: compact),
  };
}

Map<String, Object?> _messagesTool(
  ChatToolDefinition definition, {
  bool compact = false,
}) {
  return {
    'name': definition.name,
    if (!compact) 'description': definition.description,
    'input_schema': _toolParameters(definition, compact: compact),
  };
}

Object? _toolParameters(
  ChatToolDefinition definition, {
  required bool compact,
}) {
  final copied = _deepCopyJson(definition.parameters);
  return compact ? _stripSchemaDescriptions(copied) : copied;
}

Object? _stripSchemaDescriptions(Object? value) {
  if (value is Map) {
    return {
      for (final entry in value.entries)
        if (!const {
          'description',
          'title',
          'default',
          'examples',
          'additionalProperties',
          'format',
          'pattern',
          'minLength',
          'maxLength',
          'minimum',
          'maximum',
          'exclusiveMinimum',
          'exclusiveMaximum',
          'minItems',
          'maxItems',
          'uniqueItems',
        }.contains(entry.key.toString()))
          entry.key.toString(): _stripSchemaDescriptions(entry.value),
    };
  }
  if (value is List) {
    return [for (final item in value) _stripSchemaDescriptions(item)];
  }
  return value;
}

String _encodeToolResult(ToolResult result) {
  final value = result.result;
  if (value is String) return value;
  return jsonEncode(value);
}

String _legacyText(Map<String, dynamic> data, AiWireProtocol protocol) {
  return switch (protocol) {
    AiWireProtocol.chatCompletions => _chatCompletionsText(data),
    AiWireProtocol.messages => _contentText(data['content']),
    AiWireProtocol.responses => _responsesText(data),
  };
}

String _chatCompletionsText(Map<String, dynamic> data) {
  final choices = data['choices'];
  if (choices is! List || choices.isEmpty || choices.first is! Map) return '';
  final message = Map<String, dynamic>.from(choices.first as Map)['message'];
  if (message is! Map) return '';
  return message['content']?.toString() ?? '';
}

String _responsesText(Map<String, dynamic> data) {
  final outputText = data['output_text'];
  if (outputText is String && outputText.trim().isNotEmpty) return outputText;
  final output = data['output'];
  if (output is! List) return '';
  return output
      .whereType<Map>()
      .expand((item) =>
          item['content'] is List ? item['content'] as List : const [])
      .whereType<Map>()
      .map((part) => part['text']?.toString() ?? '')
      .join();
}

String _contentText(Object? content) {
  if (content is String) return content;
  if (content is! List) return '';
  return content
      .whereType<Map>()
      .map((part) => part['text']?.toString() ?? '')
      .join();
}

Map<String, dynamic> _stringKeyedMap(Map raw) {
  return {
    for (final entry in raw.entries) entry.key.toString(): entry.value,
  };
}

int? _asInt(Object? value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  return int.tryParse(value?.toString() ?? '');
}

Object? _deepCopyJson(Object? value) {
  if (value == null) return null;
  try {
    return jsonDecode(jsonEncode(value));
  } catch (_) {
    return value;
  }
}
