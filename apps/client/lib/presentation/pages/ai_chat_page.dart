import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../ai/agent/reasoning_level.dart';
import '../../ai/ai_models.dart';
import '../../ai/chat/action_plan.dart';
import '../../ai/chat/chat_controller.dart';
import '../../ai/chat/chat_models.dart';
import '../../ai/chat/chat_tool_registry.dart';
import '../../l10n/l10n.dart';
import '../ai_providers.dart';
import '../design/ledgerly_theme.dart';
import '../providers.dart' show appLockControllerProvider;
import '../quick_entry.dart';
import '../widgets/ai_action_plan_card.dart';
import '../widgets/ai_run_progress.dart';

class AiChatPage extends ConsumerStatefulWidget {
  const AiChatPage({
    super.key,
    this.launchRequest = const ChatLaunchRequest(),
  });

  final ChatLaunchRequest launchRequest;

  @override
  ConsumerState<AiChatPage> createState() => _AiChatPageState();
}

class _AiChatPageState extends ConsumerState<AiChatPage> {
  final _input = TextEditingController();
  final _focus = FocusNode();
  final _scroll = ScrollController();
  ChatController? _boundController;
  var _savingReasoning = false;

  ChatPageContext get _pageContext => widget.launchRequest.context;
  ChatController get _controller => ref.read(chatControllerProvider);

  @override
  void initState() {
    super.initState();
    _bindController(ref.read(chatControllerProvider));
    _input
      ..text = widget.launchRequest.initialPrompt ?? ''
      ..addListener(_handleInputChange);
  }

  void _bindController(ChatController controller) {
    if (identical(controller, _boundController)) return;
    final previous = _boundController;
    if (previous?.sending == true) previous?.stop();
    previous?.removeListener(_handleControllerChange);
    _boundController = controller;
    controller.addListener(_handleControllerChange);
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await _initializeController(controller);
    });
  }

  Future<void> _initializeController(ChatController controller) async {
    if (!mounted || !identical(controller, _boundController)) return;
    await controller.initialize();
    if (!mounted || !identical(controller, _boundController)) return;
    if (_pageContext.source == ChatEntrySource.reports ||
        _pageContext.source == ChatEntrySource.insight) {
      controller.startNewConversation();
    }
    _scrollToBottom(immediate: true, force: true);
  }

  @override
  void dispose() {
    final controller = _boundController;
    if (controller?.sending == true) controller?.stop();
    _boundController?.removeListener(_handleControllerChange);
    _boundController = null;
    _input
      ..removeListener(_handleInputChange)
      ..dispose();
    _focus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _handleInputChange() {
    if (mounted) setState(() {});
  }

  void _handleControllerChange() {
    if (!mounted) return;
    final controller = _boundController;
    if (controller == null) return;
    _scrollToBottom();
    setState(() {});
  }

  void _scrollToBottom({bool immediate = false, bool force = false}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      final position = _scroll.position;
      if (!force && position.maxScrollExtent - position.pixels > 140) return;
      final target = position.maxScrollExtent;
      if (immediate) {
        _scroll.jumpTo(target);
      } else {
        _scroll.animateTo(
          target,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOut,
        );
      }
    });
  }

  Future<void> _send() async {
    final text = _input.text.trim();
    if (text.isEmpty) return;
    final controller = _controller;
    if (controller.sending) return;
    final settings = ref.read(aiSettingsControllerProvider).settings;
    if (!settings.isConfigured) {
      await _openSettings();
      return;
    }
    _focus.unfocus();
    final result = await controller.send(
      text: text,
      settings: settings,
      pageContext: _pageContext,
    );
    if (!mounted || !identical(controller, _boundController)) return;
    if (result == null) {
      final messages = controller.visibleMessages;
      if (messages.isNotEmpty &&
          messages.last.role == ChatMessageRole.user &&
          messages.last.content == text) {
        _input.clear();
      }
      return;
    }
    _input.clear();
    _scrollToBottom();
  }

  Future<void> _sendPrompt(String prompt) async {
    _input.text = prompt;
    await _send();
  }

  Future<void> _openSettings() {
    return context.push<void>('/settings/ai');
  }

  Future<void> _resume() async {
    final controller = _controller;
    if (!controller.canContinueTask) return;
    final settings = ref.read(aiSettingsControllerProvider).settings;
    await controller.resume(settings: settings, pageContext: _pageContext);
    if (!mounted || !identical(controller, _boundController)) return;
    _scrollToBottom();
  }

  Future<void> _continueAfterPlan(AiActionPlan plan) async {
    if (!mounted) return;
    final controller = _boundController;
    if (controller == null ||
        controller.bookId != plan.bookId ||
        controller.conversation?.id != plan.conversationId ||
        ref.read(appLockControllerProvider).locked) {
      return;
    }
    final settings = ref.read(aiSettingsControllerProvider).settings;
    await controller.continueAfterConfirmation(
      planId: plan.id,
      settings: settings,
      pageContext: _pageContext,
    );
    if (!mounted || !identical(controller, _boundController)) return;
    _scrollToBottom();
  }

  Future<void> _pauseAutonomous() async {
    final controller = ref.read(aiSettingsControllerProvider);
    try {
      await controller.save(
        controller.settings.copyWith(
          chatExecutionMode: AiChatExecutionMode.confirm,
        ),
      );
    } catch (error) {
      if (!mounted) return;
      _showMessage(l10nOf(context).saveFailed('$error'));
    }
  }

  Future<void> _selectReasoningLevel(AiReasoningLevel level) async {
    if (_savingReasoning || _controller.sending) return;
    final controller = ref.read(aiSettingsControllerProvider);
    if (controller.settings.reasoningLevel == level) return;
    setState(() => _savingReasoning = true);
    try {
      await controller.save(
        controller.settings.copyWith(reasoningLevel: level),
      );
    } catch (error) {
      if (!mounted) return;
      _showMessage(l10nOf(context).saveFailed('$error'));
    } finally {
      if (mounted) {
        setState(() => _savingReasoning = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = ref.watch(chatControllerProvider);
    _bindController(controller);
    final settings = ref.watch(aiSettingsControllerProvider).settings;
    final l10n = l10nOf(context);
    final wide = MediaQuery.sizeOf(context).width >= 1000;
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          tooltip: l10n.close,
          onPressed: () {
            if (context.canPop()) {
              context.pop();
            } else {
              context.go('/feed');
            }
          },
          icon: const Icon(Icons.close),
        ),
        title: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(l10n.aiChatTitle,
                maxLines: 1, overflow: TextOverflow.ellipsis),
            if (wide)
              Text(
                l10n.aiChatSubtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall,
              ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: l10n.aiChatOpenSettings,
            onPressed: _openSettings,
            icon: const Icon(Icons.tune_rounded),
          ),
          IconButton(
            tooltip: l10n.aiChatHistory,
            onPressed: () => _showHistory(controller),
            icon: const Icon(Icons.history_rounded),
          ),
          IconButton(
            tooltip: l10n.aiChatNewConversation,
            onPressed: controller.sending
                ? null
                : () {
                    _controller.startNewConversation();
                    _input.clear();
                    _focus.requestFocus();
                  },
            icon: const Icon(Icons.add_comment_outlined),
          ),
          PopupMenuButton<String>(
            tooltip: MaterialLocalizations.of(context).showMenuTooltip,
            onSelected: (value) {
              if (value == 'delete') _confirmDelete(controller);
              if (value == 'clear') _confirmClear(controller);
            },
            itemBuilder: (context) => [
              PopupMenuItem(
                value: 'delete',
                enabled: controller.conversation != null && !controller.sending,
                child: Text(l10n.aiChatDeleteConversation),
              ),
              PopupMenuItem(
                value: 'clear',
                enabled:
                    controller.conversations.isNotEmpty && !controller.sending,
                child: Text(l10n.aiChatClearAll),
              ),
            ],
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: wide
            ? _desktopBody(controller, settings, l10n)
            : _chatPanel(controller, settings, l10n),
      ),
    );
  }

  Widget _desktopBody(
    ChatController controller,
    AiSettings settings,
    AppLocalizations l10n,
  ) {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1160),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: _ContextPanel(
                  pageContext: _pageContext,
                  settings: settings,
                  onOpenSettings: _openSettings,
                  onPrompt: settings.isConfigured
                      ? _sendPrompt
                      : (_) => _openSettings(),
                ),
              ),
              const SizedBox(width: 16),
              SizedBox(
                width: 560,
                child: _chatSurface(
                  child: _chatPanel(controller, settings, l10n),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _chatSurface({required Widget child}) {
    return Material(
      color: LedgerlyColors.surface,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: LedgerlyColors.divider),
      ),
      child: child,
    );
  }

  Widget _chatPanel(
    ChatController controller,
    AiSettings settings,
    AppLocalizations l10n,
  ) {
    final locked = ref.watch(appLockControllerProvider).locked;
    ref.listen(appLockControllerProvider, (previous, next) {
      if (next.locked) _boundController?.pause();
    });
    return Column(
      children: [
        if (!settings.isConfigured)
          _UnconfiguredBanner(
            l10n: l10n,
            onOpenSettings: _openSettings,
          ),
        if (_pageContext.periodLabel != null)
          _ContextStrip(pageContext: _pageContext, l10n: l10n),
        if (settings.isAutonomous)
          _AutonomousBanner(
            l10n: l10n,
            onPause: _pauseAutonomous,
          ),
        _ChatPolicyStrip(
          settings: settings,
          reasoningLevel: controller.sending
              ? (controller.activeReasoningLevel ?? settings.reasoningLevel)
              : settings.reasoningLevel,
          enabled: !controller.sending && !_savingReasoning,
          onSelectReasoning: _selectReasoningLevel,
        ),
        Expanded(
          child: controller.loading && controller.visibleMessages.isEmpty
              ? const Center(child: CircularProgressIndicator())
              : controller.visibleMessages.isEmpty
                  ? _EmptyChat(
                      l10n: l10n,
                      context: _pageContext,
                      configured: settings.isConfigured,
                      onPrompt: settings.isConfigured
                          ? _sendPrompt
                          : (_) => _openSettings(),
                    )
                  : _messageList(controller, l10n),
        ),
        if (controller.showRunProgress)
          AiRunProgress(
            events: controller.runEvents,
            streamingAnswer: controller.streamingAnswer,
            sending: controller.sending,
            stopping: controller.stopping,
            waitingForConfirmation: controller.waitingForConfirmation,
            canContinue: controller.canContinueTask,
            onStop: controller.stop,
            onContinue: _resume,
          ),
        if (controller.error != null)
          _ErrorBanner(
            l10n: l10n,
            error: controller.error!,
            onDismiss: controller.clearError,
          ),
        _composer(controller, settings, l10n, locked),
      ],
    );
  }

  Widget _messageList(ChatController controller, AppLocalizations l10n) {
    final messages = controller.visibleMessages;
    return ListView.builder(
      key: const Key('ai-chat-message-list'),
      controller: _scroll,
      padding: const EdgeInsets.fromLTRB(16, 18, 16, 8),
      itemCount: messages.length,
      itemBuilder: (context, index) {
        final message = messages[index];
        return Padding(
          padding: const EdgeInsets.only(bottom: 18),
          child: message.role == ChatMessageRole.user
              ? _UserBubble(message: message)
              : _AssistantMessage(
                  message: message,
                  l10n: l10n,
                  onOpenDraft: (draft) => _openDraft(draft),
                  onOpenTransactions: _showTransactions,
                  onOpenAction: _showAction,
                  onRegeneratePlan: _prefillRegeneratePlan,
                  onChooseCandidate: _chooseCandidate,
                  onPlanSettled: _continueAfterPlan,
                ),
        );
      },
    );
  }

  Widget _composer(
    ChatController controller,
    AiSettings settings,
    AppLocalizations l10n,
    bool locked,
  ) {
    final blocked = locked ||
        controller.waitingForConfirmation ||
        controller.canContinueTask;
    final canSend = settings.isConfigured &&
        !controller.sending &&
        !blocked &&
        _input.text.trim().isNotEmpty;
    return Container(
      decoration: const BoxDecoration(
        color: LedgerlyColors.surface,
        border: Border(top: BorderSide(color: LedgerlyColors.divider)),
      ),
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: TextField(
                  key: const Key('ai-chat-input'),
                  controller: _input,
                  focusNode: _focus,
                  enabled:
                      settings.isConfigured && !controller.sending && !blocked,
                  minLines: 1,
                  maxLines: 4,
                  maxLength: 4000,
                  decoration: InputDecoration(
                    hintText: settings.isConfigured
                        ? l10n.aiChatInputHint
                        : l10n.aiChatUnconfiguredTitle,
                    counterText: '',
                    isDense: true,
                  ),
                  onSubmitted: (_) {
                    if (canSend) _send();
                  },
                ),
              ),
              const SizedBox(width: 8),
              if (controller.sending)
                IconButton.filled(
                  key: const Key('ai-chat-stop'),
                  tooltip: l10n.aiRunProgressStop,
                  onPressed: controller.stopping ? null : controller.stop,
                  icon: const Icon(Icons.stop_rounded),
                )
              else
                IconButton.filled(
                  key: const Key('ai-chat-send'),
                  tooltip: l10n.aiChatSend,
                  onPressed: canSend ? _send : null,
                  icon: const Icon(Icons.arrow_upward_rounded),
                ),
            ],
          ),
          const SizedBox(height: 5),
          Text(
            l10n.aiChatPrivacy,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: LedgerlyColors.muted,
                  fontSize: 11,
                ),
          ),
        ],
      ),
    );
  }

  Future<void> _openDraft(AiTransactionDraft draft) async {
    await openQuickEntry(context, draft: draft);
  }

  void _prefillRegeneratePlan() {
    _input.text = '请根据最新账本重新生成刚才的修改计划';
    _focus.requestFocus();
  }

  Future<void> _chooseCandidate(ChatTransactionRef candidate) async {
    final reference = candidate.reference;
    final candidateTool = candidate.candidateTool;
    final conversation = _controller.conversation;
    if (reference == null || candidateTool == null || conversation == null) {
      _showMessage(l10nOf(context).aiActionCandidateExpired);
      return;
    }
    try {
      ref.read(chatToolRegistryProvider).authorizeCandidate(
            reference,
            conversationId: conversation.id,
            tool: candidateTool,
          );
    } on ChatToolException catch (error) {
      if (mounted) _showMessage(error.message);
      return;
    }
    await _sendPrompt('使用 $reference 继续刚才的修改请求');
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  Future<void> _showTransactions(List<ChatTransactionRef> transactions) async {
    if (transactions.isEmpty) return;
    final l10n = l10nOf(context);
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) {
        return SizedBox(
          height: MediaQuery.sizeOf(context).height * 0.7,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 12, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        l10n.aiChatTransactionsTitle,
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                    ),
                    IconButton(
                      tooltip: l10n.close,
                      onPressed: () => Navigator.pop(context),
                      icon: const Icon(Icons.close),
                    ),
                  ],
                ),
              ),
              const Divider(),
              Expanded(
                child: ListView.separated(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
                  itemCount: transactions.length,
                  separatorBuilder: (_, index) => const Divider(height: 1),
                  itemBuilder: (context, index) {
                    final tx = transactions[index];
                    final local = tx.occurredAt.toLocal();
                    return ListTile(
                      title: Text(
                        tx.description?.trim().isNotEmpty == true
                            ? tx.description!.trim()
                            : (tx.categoryName ?? l10n.uncategorized),
                      ),
                      subtitle: Text(
                        [
                          l10n.fullDateLabel(
                            local.year,
                            local.month,
                            local.day,
                          ),
                          if (tx.categoryName != null) tx.categoryName!,
                          if (tx.accountName != null) tx.accountName!,
                        ].join(' · '),
                      ),
                      trailing: Text(
                        '¥${tx.amount}',
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Future<void> _showAction(ChatAction action) async {
    final l10n = l10nOf(context);
    await showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      builder: (sheetContext) {
        return Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      l10n.aiChatTransactionsTitle,
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                  IconButton(
                    tooltip: l10n.close,
                    onPressed: () => Navigator.pop(sheetContext),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              for (final entry in action.filters.entries)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Text(
                    '${_conditionLabel(entry.key)}：${entry.value}',
                    style: Theme.of(context).textTheme.bodyLarge,
                  ),
                ),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: () {
                  Navigator.pop(sheetContext);
                  _goToFeed(action);
                },
                child: Text(l10n.aiChatViewTransactions),
              ),
            ],
          ),
        );
      },
    );
  }

  void _goToFeed(ChatAction action) {
    context.go(
      Uri(
        path: '/feed',
        queryParameters: action.filters.isEmpty ? null : action.filters,
      ).toString(),
    );
  }

  Future<void> _showHistory(ChatController controller) async {
    final l10n = l10nOf(context);
    await showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      builder: (sheetContext) {
        return SizedBox(
          height: MediaQuery.sizeOf(context).height * 0.62,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 8, 4),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        l10n.aiChatHistory,
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                    ),
                    IconButton(
                      tooltip: l10n.close,
                      onPressed: () => Navigator.pop(sheetContext),
                      icon: const Icon(Icons.close),
                    ),
                  ],
                ),
              ),
              ListTile(
                leading: const Icon(Icons.add_comment_outlined),
                title: Text(l10n.aiChatNewConversation),
                onTap: () {
                  Navigator.pop(sheetContext);
                  _controller.startNewConversation();
                  _input.clear();
                  _focus.requestFocus();
                },
              ),
              const Divider(),
              Expanded(
                child: controller.conversations.isEmpty
                    ? Center(child: Text(l10n.aiChatNoConversations))
                    : ListView.builder(
                        itemCount: controller.conversations.length,
                        itemBuilder: (context, index) {
                          final conversation = controller.conversations[index];
                          final selected =
                              conversation.id == controller.conversation?.id;
                          return ListTile(
                            selected: selected,
                            leading: Icon(
                              selected
                                  ? Icons.chat_bubble
                                  : Icons.chat_bubble_outline,
                            ),
                            title: Text(
                              conversation.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            subtitle: Text(
                              _shortDateTime(conversation.updatedAt, l10n),
                            ),
                            onTap: () {
                              Navigator.pop(sheetContext);
                              _controller.selectConversation(conversation.id);
                            },
                          );
                        },
                      ),
              ),
            ],
          ),
        );
      },
    );
  }

  Future<void> _confirmDelete(ChatController controller) async {
    final l10n = l10nOf(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.aiChatDeleteConfirmTitle),
        content: Text(l10n.aiChatDeleteConfirmBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(l10n.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(l10n.aiChatDelete),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await controller.deleteCurrentConversation();
    }
  }

  Future<void> _confirmClear(ChatController controller) async {
    final l10n = l10nOf(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.aiChatClearAllConfirmTitle),
        content: Text(l10n.aiChatClearAllConfirmBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(l10n.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(l10n.aiChatDelete),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await controller.clearAllConversations();
    }
  }
}

class _ChatPolicyStrip extends StatelessWidget {
  const _ChatPolicyStrip({
    required this.settings,
    required this.reasoningLevel,
    required this.enabled,
    required this.onSelectReasoning,
  });

  final AiSettings settings;
  final AiReasoningLevel reasoningLevel;
  final bool enabled;
  final ValueChanged<AiReasoningLevel> onSelectReasoning;

  @override
  Widget build(BuildContext context) {
    final l10n = l10nOf(context);
    final theme = Theme.of(context);
    final mode = settings.isAutonomous
        ? l10n.aiChatModeAutonomous
        : l10n.aiChatModeConfirm;
    final memory = _memoryLabel(l10n, settings.memoryMode);
    final separator = _policySeparator(l10n);
    return Container(
      key: const Key('ai-chat-policy-strip'),
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
      decoration: const BoxDecoration(
        color: LedgerlyColors.canvas,
        border: Border(bottom: BorderSide(color: LedgerlyColors.divider)),
      ),
      child: Wrap(
        spacing: 12,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          _ReasoningMenu(
            level: reasoningLevel,
            enabled: enabled,
            onSelected: onSelectReasoning,
          ),
          Text(
            '${l10n.aiChatPolicyWrite}$separator$mode',
            style: theme.textTheme.bodySmall,
          ),
          Text(
            '${l10n.aiChatPolicyMemory}$separator$memory',
            style: theme.textTheme.bodySmall,
          ),
          Text(
            l10n.aiChatPolicyToolBudget(reasoningLevel.maxToolRounds),
            style: theme.textTheme.bodySmall,
          ),
        ],
      ),
    );
  }
}

class _ReasoningMenu extends StatelessWidget {
  const _ReasoningMenu({
    required this.level,
    required this.enabled,
    required this.onSelected,
  });

  final AiReasoningLevel level;
  final bool enabled;
  final ValueChanged<AiReasoningLevel> onSelected;

  @override
  Widget build(BuildContext context) {
    final l10n = l10nOf(context);
    final theme = Theme.of(context);
    final label = _reasoningLabel(l10n, level);
    final budget = l10n.aiChatReasoningBudget(
      level.maxToolRounds,
      level.timeout.inSeconds,
    );
    final width = MediaQuery.sizeOf(context).width;
    final maxWidth = width > 28 ? width - 28 : width;
    final currentText =
        '${l10n.aiChatReasoning}${_policySeparator(l10n)}$label · $budget';
    return PopupMenuButton<AiReasoningLevel>(
      key: const Key('ai-chat-reasoning-menu'),
      tooltip: l10n.aiChatReasoning,
      enabled: enabled,
      onSelected: onSelected,
      itemBuilder: (menuContext) => [
        for (final option in AiReasoningLevel.values)
          PopupMenuItem<AiReasoningLevel>(
            key: Key('ai-chat-reasoning-${option.name}'),
            value: option,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            child: KeyedSubtree(
              key: Key('ai-chat-reasoning-option-${option.name}'),
              child: Semantics(
                selected: option == level,
                button: true,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 260),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        width: 24,
                        child: option == level
                            ? Icon(
                                Icons.check_rounded,
                                key: Key(
                                  'ai-chat-reasoning-selected-${option.name}',
                                ),
                                size: 18,
                                color: theme.colorScheme.primary,
                              )
                            : const SizedBox.shrink(),
                      ),
                      const SizedBox(width: 4),
                      Expanded(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Wrap(
                              spacing: 6,
                              runSpacing: 2,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                Text(
                                  _reasoningLabel(l10n, option),
                                  style: theme.textTheme.labelLarge?.copyWith(
                                    fontWeight: option == level
                                        ? FontWeight.w700
                                        : FontWeight.w500,
                                  ),
                                ),
                                Text(
                                  l10n.aiChatReasoningBudget(
                                    option.maxToolRounds,
                                    option.timeout.inSeconds,
                                  ),
                                  style: theme.textTheme.bodySmall,
                                ),
                              ],
                            ),
                            const SizedBox(height: 2),
                            Text(
                              _reasoningSubtitle(l10n, option),
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: LedgerlyColors.muted,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
      ],
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: KeyedSubtree(
          key: const Key('ai-chat-reasoning-button'),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.psychology_outlined,
                size: 16,
                color: enabled ? LedgerlyColors.brand : LedgerlyColors.muted,
              ),
              const SizedBox(width: 4),
              Flexible(
                child: Text(
                  currentText,
                  key: const Key('ai-chat-reasoning-current'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: enabled ? null : LedgerlyColors.muted,
                  ),
                ),
              ),
              Icon(
                Icons.expand_more,
                size: 16,
                color: enabled
                    ? LedgerlyColors.muted
                    : LedgerlyColors.muted.withValues(alpha: 0.5),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

String _reasoningLabel(AppLocalizations l10n, AiReasoningLevel level) {
  return switch (level) {
    AiReasoningLevel.fast => l10n.aiChatReasoningFast,
    AiReasoningLevel.balanced => l10n.aiChatReasoningBalanced,
    AiReasoningLevel.deep => l10n.aiChatReasoningDeep,
    AiReasoningLevel.strict => l10n.aiChatReasoningStrict,
  };
}

String _reasoningSubtitle(AppLocalizations l10n, AiReasoningLevel level) {
  return switch (level) {
    AiReasoningLevel.fast => l10n.aiChatReasoningFastSubtitle,
    AiReasoningLevel.balanced => l10n.aiChatReasoningBalancedSubtitle,
    AiReasoningLevel.deep => l10n.aiChatReasoningDeepSubtitle,
    AiReasoningLevel.strict => l10n.aiChatReasoningStrictSubtitle,
  };
}

String _policySeparator(AppLocalizations l10n) {
  return l10n.localeName.startsWith('zh') ? '：' : ': ';
}

String _memoryLabel(AppLocalizations l10n, AiMemoryMode mode) {
  return switch (mode) {
    AiMemoryMode.off => l10n.aiChatMemoryOff,
    AiMemoryMode.conversation => l10n.aiChatMemoryConversation,
    AiMemoryMode.book => l10n.aiChatMemoryBook,
    AiMemoryMode.allBooks => l10n.aiChatMemoryAllBooks,
  };
}

class _ContextPanel extends StatelessWidget {
  const _ContextPanel({
    required this.pageContext,
    required this.settings,
    required this.onOpenSettings,
    required this.onPrompt,
  });

  final ChatPageContext pageContext;
  final AiSettings settings;
  final VoidCallback onOpenSettings;
  final ValueChanged<String> onPrompt;

  @override
  Widget build(BuildContext context) {
    final l10n = l10nOf(context);
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(
              color: LedgerlyColors.brand,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(
                  Icons.auto_awesome,
                  color: LedgerlyColors.brandMint,
                  size: 34,
                ),
                const SizedBox(height: 16),
                Text(
                  l10n.aiChatEmptyTitle,
                  style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                        color: Colors.white,
                      ),
                ),
                const SizedBox(height: 8),
                Text(
                  l10n.aiChatSubtitle,
                  style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                        color: Colors.white.withValues(alpha: 0.78),
                      ),
                ),
                const SizedBox(height: 22),
                if (!settings.isConfigured)
                  OutlinedButton.icon(
                    onPressed: onOpenSettings,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.white,
                      side: BorderSide(
                        color: Colors.white.withValues(alpha: 0.45),
                      ),
                    ),
                    icon: const Icon(Icons.key_outlined, size: 18),
                    label: Text(l10n.aiChatOpenSettings),
                  )
                else
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final prompt in _prompts(l10n))
                        ActionChip(
                          label: Text(prompt),
                          backgroundColor: Colors.white.withValues(alpha: 0.1),
                          side: BorderSide(
                            color: Colors.white.withValues(alpha: 0.24),
                          ),
                          labelStyle: const TextStyle(color: Colors.white),
                          onPressed: () => onPrompt(prompt),
                        ),
                    ],
                  ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          if (pageContext.periodLabel != null || pageContext.hasInsight)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(18),
                child: _contextDetails(context, pageContext, l10n),
              ),
            ),
          const SizedBox(height: 14),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(
                    Icons.shield_outlined,
                    color: LedgerlyColors.brand,
                    size: 20,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      l10n.aiChatPrivacy,
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _contextDetails(
    BuildContext buildContext,
    ChatPageContext pageContext,
    AppLocalizations l10n,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          _contextLabel(pageContext.source, l10n),
          style: Theme.of(buildContext).textTheme.titleMedium,
        ),
        const SizedBox(height: 8),
        if (pageContext.periodLabel != null)
          Text(
            pageContext.periodLabel!,
            style: Theme.of(buildContext).textTheme.bodyLarge,
          ),
        if (pageContext.insightHeadline != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              pageContext.insightHeadline!,
              style: Theme.of(buildContext).textTheme.bodyMedium,
            ),
          ),
      ],
    );
  }

  List<String> _prompts(AppLocalizations l10n) {
    if (pageContext.source == ChatEntrySource.reports ||
        pageContext.source == ChatEntrySource.insight) {
      return [
        l10n.aiChatQuickReport,
        l10n.aiChatQuickReportTransactions,
        l10n.aiChatQuickBudget,
        l10n.aiChatQuickDraft,
      ];
    }
    return [
      l10n.aiChatQuickSummary,
      l10n.aiChatQuickTop,
      l10n.aiChatQuickBudget,
      l10n.aiChatQuickDraft,
    ];
  }
}

class _EmptyChat extends StatelessWidget {
  const _EmptyChat({
    required this.l10n,
    required this.context,
    required this.configured,
    required this.onPrompt,
  });

  final AppLocalizations l10n;
  final ChatPageContext context;
  final bool configured;
  final ValueChanged<String> onPrompt;

  @override
  Widget build(BuildContext context) {
    final prompts = this.context.source == ChatEntrySource.reports ||
            this.context.source == ChatEntrySource.insight
        ? [
            l10n.aiChatQuickReport,
            l10n.aiChatQuickReportTransactions,
            l10n.aiChatQuickBudget,
            l10n.aiChatQuickDraft,
          ]
        : [
            l10n.aiChatQuickSummary,
            l10n.aiChatQuickTop,
            l10n.aiChatQuickBudget,
            l10n.aiChatQuickDraft,
          ];
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 48, 24, 24),
      child: Column(
        children: [
          Container(
            width: 64,
            height: 64,
            decoration: const BoxDecoration(
              color: LedgerlyColors.actionSurface,
              shape: BoxShape.circle,
            ),
            child: const Icon(
              Icons.auto_awesome_outlined,
              color: LedgerlyColors.actionStrong,
              size: 30,
            ),
          ),
          const SizedBox(height: 18),
          Text(
            configured ? l10n.aiChatEmptyTitle : l10n.aiChatUnconfiguredTitle,
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 8),
          Text(
            configured ? l10n.aiChatEmptyBody : l10n.aiChatUnconfiguredBody,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodyMedium,
          ),
          const SizedBox(height: 22),
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final prompt in prompts)
                ActionChip(
                  label: Text(prompt),
                  onPressed: () => onPrompt(prompt),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _AutonomousBanner extends StatelessWidget {
  const _AutonomousBanner({required this.l10n, required this.onPause});

  final AppLocalizations l10n;
  final VoidCallback onPause;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      color: colors.errorContainer.withValues(alpha: 0.55),
      padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
      child: Row(
        children: [
          Icon(Icons.bolt_rounded, size: 18, color: colors.onErrorContainer),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              l10n.aiChatAutonomousActive,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: colors.onErrorContainer,
                  ),
            ),
          ),
          TextButton(
            onPressed: onPause,
            child: Text(l10n.aiChatAutonomousPause),
          ),
        ],
      ),
    );
  }
}

class _AutoExecutedPanel extends StatelessWidget {
  const _AutoExecutedPanel({
    required this.l10n,
    required this.summaries,
  });

  final AppLocalizations l10n;
  final List<String> summaries;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: LedgerlyColors.actionSurface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: LedgerlyColors.action),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                Icons.check_circle_outline,
                size: 18,
                color: LedgerlyColors.actionStrong,
              ),
              const SizedBox(width: 8),
              Text(
                l10n.aiChatAutoExecutedTitle,
                style: Theme.of(context).textTheme.titleSmall,
              ),
            ],
          ),
          for (final summary in summaries)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                summary,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
        ],
      ),
    );
  }
}

class _ContextStrip extends StatelessWidget {
  const _ContextStrip({required this.pageContext, required this.l10n});

  final ChatPageContext pageContext;
  final AppLocalizations l10n;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      color: LedgerlyColors.actionSurface,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
      child: Row(
        children: [
          const Icon(
            Icons.analytics_outlined,
            size: 17,
            color: LedgerlyColors.actionStrong,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              '${_contextLabel(pageContext.source, l10n)} · '
              '${pageContext.periodLabel}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        ],
      ),
    );
  }
}

class _UnconfiguredBanner extends StatelessWidget {
  const _UnconfiguredBanner({
    required this.l10n,
    required this.onOpenSettings,
  });

  final AppLocalizations l10n;
  final VoidCallback onOpenSettings;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(16, 10, 8, 10),
      color: LedgerlyColors.actionSurface,
      child: Row(
        children: [
          const Icon(
            Icons.key_outlined,
            size: 18,
            color: LedgerlyColors.actionStrong,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              l10n.aiChatUnconfiguredBody,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
          TextButton(
            onPressed: onOpenSettings,
            child: Text(l10n.aiChatOpenSettings),
          ),
        ],
      ),
    );
  }
}

class _ErrorBanner extends StatelessWidget {
  const _ErrorBanner({
    required this.l10n,
    required this.error,
    required this.onDismiss,
  });

  final AppLocalizations l10n;
  final String error;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      color: const Color(0xFFFFF1EF),
      padding: const EdgeInsets.fromLTRB(16, 8, 6, 8),
      child: Row(
        children: [
          Expanded(
            child: Text(
              l10n.aiChatFailed(error),
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: LedgerlyColors.income,
                  ),
            ),
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            tooltip: l10n.close,
            onPressed: onDismiss,
            icon: const Icon(Icons.close, size: 18),
          ),
        ],
      ),
    );
  }
}

class _UserBubble extends StatelessWidget {
  const _UserBubble({required this.message});

  final ChatMessage message;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.centerRight,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: const BoxDecoration(
            color: LedgerlyColors.brand,
            borderRadius: BorderRadius.only(
              topLeft: Radius.circular(14),
              topRight: Radius.circular(14),
              bottomLeft: Radius.circular(14),
              bottomRight: Radius.circular(4),
            ),
          ),
          child: Text(
            message.content,
            style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                  color: Colors.white,
                ),
          ),
        ),
      ),
    );
  }
}

class _AssistantMessage extends StatelessWidget {
  const _AssistantMessage({
    required this.message,
    required this.l10n,
    required this.onOpenDraft,
    required this.onOpenTransactions,
    required this.onOpenAction,
    required this.onRegeneratePlan,
    required this.onChooseCandidate,
    required this.onPlanSettled,
  });

  final ChatMessage message;
  final AppLocalizations l10n;
  final ValueChanged<AiTransactionDraft> onOpenDraft;
  final ValueChanged<List<ChatTransactionRef>> onOpenTransactions;
  final ValueChanged<ChatAction> onOpenAction;
  final VoidCallback onRegeneratePlan;
  final ValueChanged<ChatTransactionRef> onChooseCandidate;
  final Future<void> Function(AiActionPlan plan) onPlanSettled;

  @override
  Widget build(BuildContext context) {
    final structured = message.structured;
    final actionPlanIds = structured.actionPlanIds.isNotEmpty
        ? structured.actionPlanIds
        : [
            if (structured.actionPlanId != null) structured.actionPlanId!,
          ];
    final visibleSources = [
      for (final source in structured.sources)
        if (!source.tool.startsWith('prepare_')) source,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Container(
              width: 24,
              height: 24,
              decoration: const BoxDecoration(
                color: LedgerlyColors.brand,
                shape: BoxShape.circle,
              ),
              child: const Icon(
                Icons.auto_awesome,
                size: 13,
                color: Colors.white,
              ),
            ),
            const SizedBox(width: 8),
            Text('Ledgerly AI', style: Theme.of(context).textTheme.labelLarge),
          ],
        ),
        const SizedBox(height: 8),
        Padding(
          padding: const EdgeInsets.only(left: 32),
          child: SelectableText(
            message.content,
            style: Theme.of(context).textTheme.bodyLarge,
          ),
        ),
        if (structured.autoExecuted.isNotEmpty &&
            structured.actionPlanId == null)
          Padding(
            padding: const EdgeInsets.only(left: 32, top: 10),
            child: _AutoExecutedPanel(
              l10n: l10n,
              summaries: structured.autoExecuted,
            ),
          ),
        if (structured.draft != null)
          Padding(
            padding: const EdgeInsets.only(left: 32, top: 12),
            child: _DraftCard(
              draft: structured.draft!,
              l10n: l10n,
              onConfirm: () => onOpenDraft(structured.draft!),
            ),
          ),
        if (structured.action != null)
          Padding(
            padding: const EdgeInsets.only(left: 32, top: 12),
            child: OutlinedButton.icon(
              onPressed: () => onOpenAction(structured.action!),
              icon: const Icon(Icons.filter_list, size: 18),
              label: Text(l10n.aiChatViewTransactions),
            ),
          ),
        for (final planId in actionPlanIds)
          Padding(
            padding: const EdgeInsets.only(left: 32, top: 12),
            child: AiActionPlanCard(
              planId: planId,
              onRegenerate: onRegeneratePlan,
              onSettled: onPlanSettled,
            ),
          ),
        if (structured.ambiguousCandidates.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(left: 32, top: 12),
            child: _AmbiguousCandidatesCard(
              candidates: structured.ambiguousCandidates,
              l10n: l10n,
              onOpen: onOpenTransactions,
              onChoose: onChooseCandidate,
            ),
          ),
        if (visibleSources.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(left: 32, top: 12),
            child: _SourcesPanel(
              sources: visibleSources,
              l10n: l10n,
              onOpenTransactions: onOpenTransactions,
            ),
          ),
        if (message.model != null)
          Padding(
            padding: const EdgeInsets.only(left: 32, top: 8),
            child: Text(
              [
                message.model!,
                if (message.promptTokens != null) 'in ${message.promptTokens}',
                if (message.completionTokens != null)
                  'out ${message.completionTokens}',
              ].join(' · '),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
      ],
    );
  }
}

class _AmbiguousCandidatesCard extends StatelessWidget {
  const _AmbiguousCandidatesCard({
    required this.candidates,
    required this.l10n,
    required this.onOpen,
    required this.onChoose,
  });

  final List<ChatTransactionRef> candidates;
  final AppLocalizations l10n;
  final ValueChanged<List<ChatTransactionRef>> onOpen;
  final ValueChanged<ChatTransactionRef> onChoose;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const Key('ai-ambiguous-candidates'),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: LedgerlyColors.actionSurface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: LedgerlyColors.warning),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(
                Icons.help_outline,
                size: 18,
                color: LedgerlyColors.warning,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  l10n.aiActionAmbiguousTitle,
                  style: Theme.of(context).textTheme.titleSmall,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            l10n.aiActionAmbiguousBody,
            style: Theme.of(context).textTheme.bodySmall,
          ),
          for (var index = 0; index < candidates.length; index++)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(
                    child: Text(
                      '${index + 1}. ${_candidateLine(candidates[index])}',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                  if (candidates[index].reference != null)
                    TextButton(
                      key: Key(
                        'ai-choose-candidate-${candidates[index].reference}',
                      ),
                      onPressed: () => onChoose(candidates[index]),
                      child: Text(l10n.aiActionChooseCandidate),
                    ),
                ],
              ),
            ),
          const SizedBox(height: 4),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () => onOpen(candidates),
              icon: const Icon(Icons.list_alt, size: 17),
              label: Text(l10n.aiChatViewTransactions),
            ),
          ),
        ],
      ),
    );
  }

  String _candidateLine(ChatTransactionRef candidate) {
    final local = candidate.occurredAt.toLocal();
    return [
      l10n.fullDateLabel(local.year, local.month, local.day),
      candidate.description?.trim().isNotEmpty == true
          ? candidate.description!.trim()
          : (candidate.categoryName ?? l10n.uncategorized),
      '¥${candidate.amount}',
      if (candidate.accountName != null) candidate.accountName!,
    ].join(' · ');
  }
}

class _DraftCard extends StatelessWidget {
  const _DraftCard({
    required this.draft,
    required this.l10n,
    required this.onConfirm,
  });

  final AiTransactionDraft draft;
  final AppLocalizations l10n;
  final VoidCallback onConfirm;

  @override
  Widget build(BuildContext context) {
    final local = draft.occurredAt.toLocal();
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: LedgerlyColors.actionSurface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: LedgerlyColors.action),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(
                Icons.receipt_long_outlined,
                size: 19,
                color: LedgerlyColors.actionStrong,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  l10n.aiChatDraftTitle,
                  style: Theme.of(context).textTheme.titleSmall,
                ),
              ),
              Text(
                draft.kind == AiDraftKind.income
                    ? l10n.kindIncome
                    : l10n.kindExpense,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            '¥${formatChatAmount(draft.amountMinor)}',
            style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                  color: draft.kind == AiDraftKind.income
                      ? LedgerlyColors.income
                      : LedgerlyColors.expense,
                ),
          ),
          const SizedBox(height: 4),
          Text(
            draft.description,
            style: Theme.of(context).textTheme.bodyLarge,
          ),
          const SizedBox(height: 8),
          Text(
            l10n.fullDateLabel(local.year, local.month, local.day),
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 12,
            runSpacing: 4,
            children: [
              Text(
                '${l10n.aiChatDraftCategory}：'
                '${draft.categoryName ?? l10n.uncategorized}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              Text(
                '${l10n.aiChatDraftAccount}：'
                '${draft.accountName ?? l10n.uncategorized}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
          for (final warning in draft.warnings)
            Padding(
              padding: const EdgeInsets.only(top: 5),
              child: Text(
                warning,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: LedgerlyColors.warning,
                    ),
              ),
            ),
          const SizedBox(height: 10),
          Text(
            l10n.aiChatDraftPending,
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 10),
          FilledButton.icon(
            key: const Key('ai-chat-draft-confirm'),
            onPressed: onConfirm,
            icon: const Icon(Icons.edit_note, size: 18),
            label: Text(l10n.aiChatDraftConfirm),
          ),
        ],
      ),
    );
  }
}

class _SourcesPanel extends StatelessWidget {
  const _SourcesPanel({
    required this.sources,
    required this.l10n,
    required this.onOpenTransactions,
  });

  final List<ChatSource> sources;
  final AppLocalizations l10n;
  final ValueChanged<List<ChatTransactionRef>> onOpenTransactions;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: LedgerlyColors.canvas,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: LedgerlyColors.divider),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                Icons.dataset_outlined,
                size: 17,
                color: LedgerlyColors.brand,
              ),
              const SizedBox(width: 7),
              Text(
                l10n.aiChatSourceTitle,
                style: Theme.of(context).textTheme.labelLarge,
              ),
            ],
          ),
          for (var index = 0; index < sources.length; index++) ...[
            if (index > 0) const Divider(height: 20),
            _SourceRow(
              source: sources[index],
              l10n: l10n,
              onOpenTransactions: onOpenTransactions,
            ),
          ],
        ],
      ),
    );
  }
}

class _SourceRow extends StatelessWidget {
  const _SourceRow({
    required this.source,
    required this.l10n,
    required this.onOpenTransactions,
  });

  final ChatSource source;
  final AppLocalizations l10n;
  final ValueChanged<List<ChatTransactionRef>> onOpenTransactions;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(source.title, style: Theme.of(context).textTheme.titleSmall),
        if (source.conditions.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 5),
            child: Text(
              source.conditions.entries
                  .map(
                      (entry) => '${_conditionLabel(entry.key)} ${entry.value}')
                  .join(' · '),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        if (source.facts.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 5),
            child: Wrap(
              spacing: 12,
              runSpacing: 4,
              children: [
                for (final fact in source.facts)
                  Text(
                    '${fact.label} ${fact.value}',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: LedgerlyColors.ink,
                        ),
                  ),
              ],
            ),
          ),
        if (source.transactions.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: TextButton.icon(
              style: TextButton.styleFrom(
                padding: EdgeInsets.zero,
                minimumSize: const Size(0, 32),
              ),
              onPressed: () => onOpenTransactions(source.transactions),
              icon: const Icon(Icons.list_alt, size: 17),
              label: Text(l10n.aiChatViewTransactions),
            ),
          ),
      ],
    );
  }
}

String _conditionLabel(String key) {
  return switch (key) {
    'from' => '从',
    'to' => '到',
    'category' => '分类',
    'keyword' => '关键词',
    'kind' => '类型',
    'month' => '月份',
    'min' => '最低金额',
    'max' => '最高金额',
    _ => key,
  };
}

String _contextLabel(ChatEntrySource source, AppLocalizations l10n) {
  return switch (source) {
    ChatEntrySource.reports => l10n.aiChatContextReport,
    ChatEntrySource.insight => l10n.aiChatContextInsight,
    ChatEntrySource.feed => l10n.aiChatContextPeriod,
    ChatEntrySource.manual => l10n.aiChatContextPeriod,
  };
}

String _shortDateTime(DateTime value, AppLocalizations l10n) {
  final local = value.toLocal();
  return l10n.fullDateLabel(local.year, local.month, local.day);
}
