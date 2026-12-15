import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../l10n/l10n.dart';
import 'ai_models.dart';
import 'chat/stream_decoder.dart';
import 'chat/tool_protocol.dart';

abstract interface class AiChatClient {
  Future<AiChatResult> complete(AiChatRequest request);

  Future<void> ping(AiSettings settings);
}

class OpenAiCompatibleChatClient implements AiChatClient {
  OpenAiCompatibleChatClient({Dio? dio})
      : _dio = dio ??
            Dio(
              BaseOptions(connectTimeout: const Duration(seconds: 15)),
            );

  final Dio _dio;

  @override
  Future<AiChatResult> complete(AiChatRequest request) async {
    final session = request.protocolSession;
    if (session == null) return _completeWithoutSession(request);
    return _completeWithSession(request, session);
  }

  Future<AiChatResult> _completeWithoutSession(AiChatRequest request) async {
    final settings = request.settings;
    final body = _requestBody(request, settings.wireProtocol);
    final requestBytes = _encodedLength(body);
    final cancelToken = CancelToken();
    void onStop() {
      if (!cancelToken.isCancelled) cancelToken.cancel('stopped');
    }

    request.stopSignal?.addListener(onStop);
    try {
      final response = await _dio.post<dynamic>(
        '${settings.normalizedBaseUrl}${_endpoint(settings.wireProtocol)}',
        data: body,
        cancelToken: cancelToken,
        options: _requestOptions(
          headers: _headers(
            settings,
            sessionId: _conversationSessionId(request),
            includeContentType: true,
          ),
          sendTimeout: const Duration(seconds: 20),
          receiveTimeout: request.timeout ?? const Duration(seconds: 45),
        ),
      );
      final data = _jsonMap(response.data) ?? const <String, dynamic>{};
      final result = _parseResponse(data, settings.wireProtocol);
      final text = result.text.trim();
      if (text.trim().isEmpty) {
        throw AiChatException(L10n.current.modelReturnedEmpty);
      }
      return _withRequestBytes(result, requestBytes);
    } on AiChatException {
      rethrow;
    } on DioException catch (error) {
      throw _dioError(error);
    } finally {
      request.stopSignal?.removeListener(onStop);
    }
  }

  Future<AiChatResult> _completeWithSession(
    AiChatRequest request,
    ToolProtocolSession session,
  ) async {
    final settings = request.settings;
    final cancelToken = CancelToken();
    void onStop() {
      if (!cancelToken.isCancelled) cancelToken.cancel('stopped');
    }

    request.stopSignal?.addListener(onStop);
    var totalRequestBytes = 0;
    try {
      while (true) {
        try {
          session.prepareForRequest(settings);
          final protocol = settings.wireProtocol;
          final streaming = request.streaming && !session.streamDisabled;
          var body = session.buildRequestBody(
            request,
            settings,
            streaming: streaming,
          );
          var bodyBytes = _encodedLength(body);
          final maxBytes = request.maxRequestBytes;
          if (maxBytes != null &&
              bodyBytes > maxBytes &&
              session.nativeToolsEnabled) {
            session.compactToolSchemas();
            body = session.buildRequestBody(
              request,
              settings,
              streaming: streaming,
            );
            bodyBytes = _encodedLength(body);
          }
          if (maxBytes != null &&
              bodyBytes > maxBytes &&
              session.nativeToolsEnabled) {
            // Native history cannot be compacted without breaking pairs. Restart
            // once from the already projected prompt instead of replaying a
            // partially retained protocol chain.
            session.restartWithProjectedPrompt();
            body = session.buildRequestBody(
              request,
              settings,
              streaming: streaming,
            );
            bodyBytes = _encodedLength(body);
          }
          if (maxBytes != null && bodyBytes > maxBytes) {
            throw const AiChatException(
              '当前请求超出上下文预算，请缩小范围后重试。',
              code: 'context_budget_exceeded',
            );
          }
          totalRequestBytes += bodyBytes;
          session.recordRequestAttempt();
          final response = await _dio.post<dynamic>(
            '${settings.normalizedBaseUrl}${_endpoint(protocol)}',
            data: body,
            cancelToken: cancelToken,
            options: _requestOptions(
              headers: _headers(
                settings,
                sessionId: _conversationSessionId(request,
                    systemPrompt: body['system'] is String
                        ? body['system'] as String
                        : (body['instructions'] is String
                            ? body['instructions'] as String
                            : null)),
                includeContentType: true,
              ),
              sendTimeout: const Duration(seconds: 20),
              receiveTimeout: request.timeout ?? const Duration(seconds: 45),
              responseType: streaming ? ResponseType.stream : null,
            ),
          );
          final data = response.data;
          AiChatResult result;
          final full = _jsonMap(data);
          if (full != null) {
            result = session.parseResponse(full, settings);
          } else if (streaming && data is ResponseBody) {
            result = await _readStreamingSession(
              body: data,
              session: session,
              settings: settings,
              protocol: protocol,
              request: request,
              bodyJson: body,
              cancelToken: cancelToken,
            );
          } else {
            throw const AiChatException(
              '模型返回了无法识别的响应。',
              code: 'invalid_response',
            );
          }
          if (result.toolCalls.isEmpty && result.text.trim().isEmpty) {
            throw AiChatException(L10n.current.modelReturnedEmpty);
          }
          return _withRequestBytes(result, totalRequestBytes);
        } on ToolProtocolException catch (error) {
          throw AiChatException(error.message, code: error.code);
        } on AiChatException {
          rethrow;
        } on DioException catch (error) {
          if (CancelToken.isCancel(error)) {
            throw const AiChatException('已停止当前任务。', code: 'cancelled');
          }
          final fallback = session.handleCapabilityError(
            statusCode: error.response?.statusCode,
            responseData: await _dioErrorData(error),
            settings: settings,
          );
          if (fallback) continue;
          throw _dioError(error);
        }
      }
    } finally {
      request.stopSignal?.removeListener(onStop);
    }
  }

  Future<AiChatResult> _readStreamingSession({
    required ResponseBody body,
    required ToolProtocolSession session,
    required AiSettings settings,
    required AiWireProtocol protocol,
    required AiChatRequest request,
    required Map<String, dynamic> bodyJson,
    required CancelToken cancelToken,
  }) async {
    final decoder = StreamDecoder();
    final allowDeltas = request.onAnswerDelta != null &&
        session.nativeToolsEnabled &&
        !bodyJson.containsKey('tools');
    final assembler = ProtocolStreamAssembler(
      protocol: protocol,
      onTextDelta: allowDeltas ? request.onAnswerDelta : null,
    );
    final completer = Completer<AiChatResult>();
    StreamSubscription<Uint8List>? subscription;
    Timer? timer;
    var settled = false;

    void settleError(Object error, StackTrace stackTrace) {
      if (settled) return;
      settled = true;
      timer?.cancel();
      final current = subscription;
      subscription = null;
      if (current != null) unawaited(current.cancel());
      if (!completer.isCompleted) {
        completer.completeError(error, stackTrace);
      }
    }

    AiChatResult finishDecoder() {
      for (final event in decoder.close()) {
        assembler.add(event);
      }
      final complete = decoder.completeResponse;
      final data = complete ?? assembler.finish();
      return session.parseResponse(data, settings);
    }

    void settleSuccess() {
      if (settled) return;
      try {
        final result = finishDecoder();
        settled = true;
        timer?.cancel();
        final current = subscription;
        subscription = null;
        if (current != null) unawaited(current.cancel());
        completer.complete(result);
      } catch (error, stackTrace) {
        settleError(error, stackTrace);
      }
    }

    void onData(Uint8List chunk) {
      if (settled) return;
      try {
        for (final event in decoder.add(chunk)) {
          assembler.add(event);
        }
        if (decoder.done) settleSuccess();
      } catch (error, stackTrace) {
        settleError(error, stackTrace);
      }
    }

    void onStop() {
      if (!cancelToken.isCancelled) cancelToken.cancel('stopped');
      if (subscription != null) {
        settleError(
          const AiChatException('已停止当前任务。', code: 'cancelled'),
          StackTrace.current,
        );
      }
    }

    request.stopSignal?.addListener(onStop);
    try {
      if (cancelToken.isCancelled) {
        throw const AiChatException('已停止当前任务。', code: 'cancelled');
      }
      subscription = body.stream.listen(
        onData,
        onError: (Object error, StackTrace stackTrace) =>
            settleError(error, stackTrace),
        onDone: settleSuccess,
        cancelOnError: true,
      );
      timer = Timer(
        request.timeout ?? const Duration(seconds: 45),
        () {
          if (!cancelToken.isCancelled) cancelToken.cancel('timeout');
          settleError(
            AiChatException(L10n.current.modelTimeout, code: 'stream_timeout'),
            StackTrace.current,
          );
        },
      );
      return await completer.future;
    } finally {
      request.stopSignal?.removeListener(onStop);
      timer?.cancel();
      final current = subscription;
      subscription = null;
      await current?.cancel();
    }
  }

  @override
  Future<void> ping(AiSettings settings) async {
    try {
      await _dio.get<dynamic>(
        '${settings.normalizedBaseUrl}/models',
        options: _requestOptions(
          headers: _headers(
            settings,
            sessionId:
                'ledgerly-${fnv1aHex('${settings.provider.name}:${settings.model}:ping')}',
            includeContentType: false,
          ),
          receiveTimeout: const Duration(seconds: 15),
        ),
      );
    } on DioException catch (error) {
      throw AiChatException(
        describeAiError(error),
        statusCode: error.response?.statusCode,
      );
    }
  }
}

AiChatException _dioError(DioException error) {
  if (CancelToken.isCancel(error)) {
    return const AiChatException('已停止当前任务。', code: 'cancelled');
  }
  final code = switch (error.type) {
    DioExceptionType.connectionError => 'connectionError',
    DioExceptionType.connectionTimeout ||
    DioExceptionType.sendTimeout ||
    DioExceptionType.receiveTimeout =>
      'timeout',
    _ => null,
  };
  return AiChatException(
    describeAiError(error),
    statusCode: error.response?.statusCode,
    code: code,
  );
}

AiChatResult _withRequestBytes(AiChatResult result, int requestBytes) {
  return AiChatResult(
    text: result.text,
    promptTokens: result.promptTokens,
    completionTokens: result.completionTokens,
    toolCalls: result.toolCalls,
    requestBytes: requestBytes,
  );
}

int _encodedLength(Object? value) => utf8.encode(jsonEncode(value)).length;

Map<String, dynamic>? _jsonMap(Object? value) {
  if (value is Map) {
    return {
      for (final entry in value.entries) entry.key.toString(): entry.value,
    };
  }
  if (value is String) {
    try {
      final decoded = jsonDecode(value);
      if (decoded is Map) {
        return {
          for (final entry in decoded.entries)
            entry.key.toString(): entry.value,
        };
      }
    } catch (_) {}
  }
  return null;
}

Future<Object?> _dioErrorData(DioException error) async {
  final data = error.response?.data;
  if (data is! ResponseBody) return data;
  final bytes = <int>[];
  try {
    await for (final chunk in data.stream.timeout(const Duration(seconds: 5))) {
      if (bytes.length + chunk.length > 64 * 1024) break;
      bytes.addAll(chunk);
    }
    final text = utf8.decode(bytes, allowMalformed: true).trim();
    if (text.isEmpty) return data;
    return jsonDecode(text);
  } catch (_) {
    return data;
  }
}

const _userAgent = 'ledgerly-client/0.1.0';

String _endpoint(AiWireProtocol protocol) {
  return switch (protocol) {
    AiWireProtocol.chatCompletions => '/chat/completions',
    AiWireProtocol.messages => '/messages',
    AiWireProtocol.responses => '/responses',
  };
}

Map<String, dynamic> _requestBody(
  AiChatRequest request,
  AiWireProtocol protocol,
) {
  final settings = request.settings;
  final reasoning = request.reasoningLevel ??
      (settings.hasExplicitReasoningLevel ? settings.reasoningLevel : null);
  final selectedModel = settings.model.trim().isEmpty
      ? AiSettings.defaultModel
      : settings.model.trim();
  return switch (protocol) {
    AiWireProtocol.chatCompletions => {
        'model': selectedModel,
        'messages': [
          {'role': 'system', 'content': request.systemPrompt},
          {'role': 'user', 'content': request.userPrompt},
        ],
        'stream': false,
        'max_tokens': 800,
        'temperature': 0.3,
        if (settings.usesDeepSeekThinking)
          'thinking': {
            'type':
                reasoning?.deepSeekThinking == true ? 'enabled' : 'disabled',
          }
        else if (reasoning != null && reasoning.chatReasoningEffort != null)
          'reasoning_effort': reasoning.chatReasoningEffort,
      },
    AiWireProtocol.messages => {
        'model': selectedModel,
        'system': request.systemPrompt,
        'messages': [
          {'role': 'user', 'content': request.userPrompt},
        ],
        'max_tokens': 800,
        'temperature': 0.3,
        if (reasoning != null) 'metadata': {'reasoning_level': reasoning.name},
      },
    AiWireProtocol.responses => {
        'model': selectedModel,
        'instructions': request.systemPrompt,
        'input': request.userPrompt,
        'max_output_tokens': 800,
        'temperature': 0.3,
        if (reasoning?.responsesEffort != null)
          'reasoning': {'effort': reasoning!.responsesEffort},
      },
  };
}

Map<String, String> _headers(
  AiSettings settings, {
  required String sessionId,
  required bool includeContentType,
}) {
  return {
    'Authorization': 'Bearer ${settings.apiKey.trim()}',
    if (!kIsWeb) 'User-Agent': _userAgent,
    if (includeContentType) 'Content-Type': 'application/json',
    if (settings.usesOpenCode) 'x-opencode-session': sessionId,
  };
}

String _conversationSessionId(
  AiChatRequest request, {
  String? systemPrompt,
}) {
  final explicit = request.sessionId?.trim();
  if (explicit != null && explicit.isNotEmpty) return explicit;
  final fingerprint = [
    request.settings.provider.name,
    request.settings.model.trim(),
    systemPrompt ?? request.systemPrompt,
    request.userPrompt,
  ].join('\n');
  return 'ledgerly-${fnv1aHex(fingerprint)}';
}

AiChatResult _parseResponse(
  Map<String, dynamic> data,
  AiWireProtocol protocol,
) {
  final usage = data['usage'];
  final promptTokens = usage is Map
      ? _asInt(usage['prompt_tokens'] ?? usage['input_tokens'])
      : null;
  final completionTokens = usage is Map
      ? _asInt(usage['completion_tokens'] ?? usage['output_tokens'])
      : null;
  final text = switch (protocol) {
    AiWireProtocol.chatCompletions => _chatCompletionsText(data),
    AiWireProtocol.messages => _contentText(data['content']),
    AiWireProtocol.responses => _responsesText(data),
  };
  return AiChatResult(
    text: text,
    promptTokens: promptTokens,
    completionTokens: completionTokens,
  );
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

Options _requestOptions({
  required Map<String, String> headers,
  required Duration receiveTimeout,
  Duration? sendTimeout,
  ResponseType? responseType,
}) {
  return Options(
    headers: headers,
    // Dio web forbids sendTimeout unless the request has a body.
    sendTimeout: kIsWeb ? null : sendTimeout,
    receiveTimeout: receiveTimeout,
    responseType: responseType,
  );
}

class AiChatException implements Exception {
  const AiChatException(this.message, {this.statusCode, this.code});

  final String message;
  final int? statusCode;
  final String? code;

  @override
  String toString() => message;
}

String describeAiError(DioException error) {
  final l10n = L10n.current;
  final status = error.response?.statusCode;
  if (status == 401) return l10n.invalidApiKey;
  if (status == 402) return l10n.modelBalanceLow;
  if (status == 429) return l10n.tooManyRequests;
  if (_looksLikeCors(error)) {
    return l10n.corsBlockedOpencode;
  }
  if (error.type == DioExceptionType.connectionError ||
      error.type == DioExceptionType.unknown) {
    return kIsWeb ? l10n.cannotReachModelWeb : l10n.cannotReachModel;
  }
  if (error.type == DioExceptionType.receiveTimeout ||
      error.type == DioExceptionType.sendTimeout ||
      error.type == DioExceptionType.connectionTimeout) {
    return l10n.modelTimeout;
  }
  return status == null
      ? l10n.modelCallFailed
      : l10n.modelCallFailedWithStatus(status);
}

bool _looksLikeCors(DioException error) {
  final text = '${error.message} ${error.error}'.toLowerCase();
  return text.contains('cors') ||
      text.contains('xmlhttprequest') ||
      text.contains('access-control-allow-origin');
}

int? _asInt(Object? value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  return int.tryParse(value?.toString() ?? '');
}

class FakeAiChatClient implements AiChatClient {
  FakeAiChatClient({this.completeHandler, this.pingHandler});

  Future<AiChatResult> Function(AiChatRequest request)? completeHandler;
  Future<void> Function(AiSettings settings)? pingHandler;
  final requests = <AiChatRequest>[];
  var pingCount = 0;

  @override
  Future<AiChatResult> complete(AiChatRequest request) async {
    requests.add(request);
    if (completeHandler != null) return completeHandler!(request);
    return const AiChatResult(
      text:
          '{"headline":"餐饮占比较高","highlights":["午餐支出明显"],"advice":["可考虑减少外卖"]}',
      promptTokens: 12,
      completionTokens: 24,
    );
  }

  @override
  Future<void> ping(AiSettings settings) async {
    pingCount += 1;
    if (pingHandler != null) return pingHandler!(settings);
  }
}
