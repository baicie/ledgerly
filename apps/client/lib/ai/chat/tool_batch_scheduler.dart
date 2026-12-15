import 'dart:async';
import 'dart:convert';

import '../agent/agent_loop.dart';
import 'chat_models.dart';
import 'chat_tool_registry.dart';

/// Maximum number of independent read-only tools dispatched concurrently.
const int maxParallelReadOnlyTools = 3;

/// Reviewed, side-effect-free local queries that may run in parallel.
///
/// Drafts, navigation, candidate authorization, memory, prepare and write
/// tools are intentionally excluded and must always run serially.
const Set<String> parallelReadOnlyToolNames = {
  'get_period_summary',
  'list_transactions',
  'get_budget_status',
  'get_account_balance',
  'list_recurring_rules',
  'list_merchant_rules',
  'list_attachments',
  'list_categories',
};

const Set<String> _readOnlyToolNames = {
  ...parallelReadOnlyToolNames,
  'memory_search',
  'memory_list',
};

enum ToolBatchMode { parallelReadOnly, serial, rejectedMixed }

class ToolBatchPlan {
  const ToolBatchPlan._(this.mode, this.calls);

  factory ToolBatchPlan.of(List<ToolCall> calls) {
    if (calls.isEmpty) {
      return ToolBatchPlan._(ToolBatchMode.rejectedMixed, calls);
    }
    final parallelCount = calls
        .where((call) => parallelReadOnlyToolNames.contains(call.name))
        .length;
    if (parallelCount == calls.length) {
      return ToolBatchPlan._(ToolBatchMode.parallelReadOnly, calls);
    }
    if (parallelCount > 0) {
      return ToolBatchPlan._(ToolBatchMode.rejectedMixed, calls);
    }
    return ToolBatchPlan._(ToolBatchMode.serial, calls);
  }

  final ToolBatchMode mode;
  final List<ToolCall> calls;

  bool get isRejected => mode == ToolBatchMode.rejectedMixed;
}

class ToolFailure {
  const ToolFailure({
    required this.code,
    required this.message,
    this.nextStep,
    this.retryable = false,
  });

  final String code;
  final String message;
  final String? nextStep;
  final bool retryable;

  Map<String, Object?> toResult() {
    return {
      'error': message,
      'error_code': code,
      if (nextStep != null && nextStep!.isNotEmpty) 'next_step': nextStep,
    };
  }

  static ToolFailure classify(Object error) {
    if (error is TimeoutException) {
      return const ToolFailure(
        code: 'tool_timeout',
        message: '本地工具执行超时，请缩小范围或稍后重试。',
        nextStep: '请缩小查询范围后重试，不要重复相同参数。',
        retryable: true,
      );
    }
    if (error is ChatToolException) {
      final combined = '${error.code} ${error.message}'.toLowerCase();
      final retryable = error.retryable || _isTransientMessage(combined);
      final code = error.code != 'tool_error'
          ? error.code
          : _codeForMessage(error.message);
      return ToolFailure(
        code: code,
        message: error.message,
        nextStep: error.nextStep ?? _nextStepFor(code),
        retryable: retryable,
      );
    }
    final text = error.toString();
    final lower = text.toLowerCase();
    if (_isTransientMessage(lower)) {
      return const ToolFailure(
        code: 'tool_busy',
        message: '本地查询暂时不可用，请稍后重试或缩小范围。',
        nextStep: '请稍后重试一次，或缩小查询范围。',
        retryable: true,
      );
    }
    return const ToolFailure(
      code: 'tool_error',
      message: '本地工具执行失败，请改用其他查询或稍后重试。',
      nextStep: '请调整条件或向用户澄清，不要重复相同调用。',
    );
  }

  static bool _isTransientMessage(String lower) {
    const markers = [
      'timeout',
      'timed out',
      '超时',
      'locked',
      'sqlite_busy',
      'busy',
      'temporarily',
      '暂时',
      'try again',
      '稍后重试',
    ];
    return markers.any(lower.contains);
  }

  static String _codeForMessage(String message) {
    if (message.contains('格式') ||
        message.contains('必须') ||
        message.contains('不合法') ||
        message.contains('不能') ||
        message.contains('不支持') ||
        message.contains('缺少') ||
        message.contains('过长') ||
        message.contains('超出')) {
      return 'invalid_arguments';
    }
    if (message.contains('没有找到') ||
        message.contains('不存在') ||
        message.contains('已失效') ||
        message.contains('未找到')) {
      return 'not_found';
    }
    if (message.contains('已存在') ||
        message.contains('重复') ||
        message.contains('一致')) {
      return 'conflict';
    }
    if (message.contains('未配置') ||
        message.contains('尚未配置') ||
        message.contains('未启用') ||
        message.contains('已关闭')) {
      return 'tool_unavailable';
    }
    if (message.contains('超时')) return 'tool_timeout';
    if (message.contains('锁定') ||
        message.contains('繁忙') ||
        message.contains('暂时') ||
        message.toLowerCase().contains('busy')) {
      return 'tool_busy';
    }
    return 'tool_error';
  }

  static String? _nextStepFor(String code) {
    return switch (code) {
      'invalid_arguments' => '请修正参数后重新调用，不要重复相同参数。',
      'not_found' => '请更换筛选条件或先查询可用分类/账户。',
      'conflict' => '请先查询当前状态或向用户澄清。',
      'tool_unavailable' => '请使用其他可用工具或向用户说明。',
      'tool_timeout' || 'tool_busy' => '请缩小查询范围或稍后重试一次。',
      _ => '请调整条件或向用户澄清，不要重复相同调用。',
    };
  }
}

class ToolCallOutcome {
  const ToolCallOutcome({
    required this.call,
    this.execution,
    this.failure,
    this.attempts = 0,
  });

  /// Original call whose wire ID is used to pair the model result.
  final ToolCall call;
  final ChatToolExecution? execution;
  final ToolFailure? failure;
  final int attempts;

  bool get succeeded => execution != null;
  bool get failed => !succeeded;

  ChatToolObservation get observation {
    final result = execution;
    if (result != null) return result.observation;
    return ChatToolObservation(
      tool: call.name,
      arguments: call.arguments,
      result: failure?.toResult() ??
          const {'error': '工具未执行。', 'error_code': 'not_executed'},
    );
  }
}

typedef ToolCallInvoker = Future<ChatToolExecution> Function(ToolCall call);
typedef ToolAttemptCallback = void Function(
  ToolCall call,
  int attempt,
  ToolFailure? failure,
);

class ToolBatchScheduler {
  ToolBatchScheduler({
    this.maxConcurrency = maxParallelReadOnlyTools,
    this.maxRetries = 1,
  });

  final int maxConcurrency;
  final int maxRetries;

  static bool isReadOnlyTool(String name) => _readOnlyToolNames.contains(name);

  static String signatureOf(ToolCall call) =>
      '${call.name}|${jsonEncode(_sortedJson(call.arguments))}';

  static ToolCallOutcome rejectionOutcome(
    ToolCall call, {
    required String code,
    required String message,
    String? nextStep,
  }) {
    return ToolCallOutcome(
      call: call,
      attempts: 0,
      failure: ToolFailure(
        code: code,
        message: message,
        nextStep: nextStep,
      ),
    );
  }

  Future<List<ToolCallOutcome>> executeParallel({
    required List<ToolCall> calls,
    required ToolCallInvoker invoke,
    required bool Function() isStopped,
    required bool Function() tryReserveRetry,
    Duration? timeout,
    ToolAttemptCallback? onAttemptStarted,
    ToolAttemptCallback? onAttemptFinished,
  }) async {
    final outcomes = List<ToolCallOutcome?>.filled(calls.length, null);
    var nextIndex = 0;

    Future<void> worker() async {
      while (true) {
        if (isStopped()) return;
        final index = nextIndex++;
        if (index >= calls.length) return;
        outcomes[index] = await _executeWithRetry(
          calls[index],
          invoke: invoke,
          isStopped: isStopped,
          tryReserveRetry: tryReserveRetry,
          timeout: timeout,
          onAttemptStarted: onAttemptStarted,
          onAttemptFinished: onAttemptFinished,
        );
      }
    }

    final workerCount =
        calls.length < maxConcurrency ? calls.length : maxConcurrency;
    await Future.wait([for (var i = 0; i < workerCount; i++) worker()]);

    return [
      for (var index = 0; index < calls.length; index++)
        outcomes[index] ??
            rejectionOutcome(
              calls[index],
              code: 'cancelled',
              message: '任务已停止，操作未执行。',
              nextStep: '如需继续，请重新发起请求。',
            ),
    ];
  }

  Future<ToolCallOutcome> executeOne({
    required ToolCall call,
    required ToolCallInvoker invoke,
    required bool Function() isStopped,
    required bool Function() tryReserveRetry,
    Duration? timeout,
    ToolAttemptCallback? onAttemptStarted,
    ToolAttemptCallback? onAttemptFinished,
  }) async {
    if (isStopped()) {
      return rejectionOutcome(
        call,
        code: 'cancelled',
        message: '任务已停止，操作未执行。',
        nextStep: '如需继续，请重新发起请求。',
      );
    }
    return _executeWithRetry(
      call,
      invoke: invoke,
      isStopped: isStopped,
      tryReserveRetry: tryReserveRetry,
      timeout: timeout,
      onAttemptStarted: onAttemptStarted,
      onAttemptFinished: onAttemptFinished,
    );
  }

  Future<ToolCallOutcome> _executeWithRetry(
    ToolCall call, {
    required ToolCallInvoker invoke,
    required bool Function() isStopped,
    required bool Function() tryReserveRetry,
    Duration? timeout,
    ToolAttemptCallback? onAttemptStarted,
    ToolAttemptCallback? onAttemptFinished,
  }) async {
    final allowRetry = isReadOnlyTool(call.name);
    ToolFailure? lastFailure;
    for (var attempt = 0;; attempt++) {
      if (attempt > 0) {
        if (isStopped()) {
          return ToolCallOutcome(
            call: call,
            attempts: attempt,
            failure: lastFailure!,
          );
        }
        if (!allowRetry || attempt > maxRetries || !tryReserveRetry()) {
          return ToolCallOutcome(
            call: call,
            attempts: attempt,
            failure: lastFailure!,
          );
        }
      }
      final dispatchCall = attempt == 0 ? call : _retryCall(call, attempt);
      onAttemptStarted?.call(dispatchCall, attempt + 1, null);
      ChatToolExecution? execution;
      ToolFailure? failure;
      try {
        final future = invoke(dispatchCall);
        execution = timeout == null
            ? await future
            : await future.timeout(
                timeout,
                onTimeout: () => throw TimeoutException(
                  '本地工具执行超时',
                  timeout,
                ),
              );
      } catch (error) {
        failure = ToolFailure.classify(error);
      }
      onAttemptFinished?.call(dispatchCall, attempt + 1, failure);
      if (execution != null) {
        return ToolCallOutcome(
          call: call,
          attempts: attempt + 1,
          execution: execution,
        );
      }
      lastFailure = failure ??
          const ToolFailure(
            code: 'tool_error',
            message: '本地工具执行失败，请改用其他查询或稍后重试。',
          );
      if (!allowRetry || !lastFailure.retryable || attempt >= maxRetries) {
        return ToolCallOutcome(
          call: call,
          attempts: attempt + 1,
          failure: lastFailure,
        );
      }
    }
  }

  static ToolCall _retryCall(ToolCall call, int attempt) {
    final base = call.wireId.trim().isEmpty ? call.name : call.wireId.trim();
    return (
      wireId: '$base#retry$attempt',
      name: call.name,
      arguments: call.arguments,
    );
  }

  static Object? _sortedJson(Object? value) {
    if (value is Map) {
      final keys = value.keys.map((key) => key.toString()).toList()..sort();
      return {
        for (final key in keys) key: _sortedJson(value[key]),
      };
    }
    if (value is List) return [for (final item in value) _sortedJson(item)];
    return value;
  }
}
