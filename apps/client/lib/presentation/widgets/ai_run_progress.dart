import 'package:flutter/material.dart';

import '../../ai/agent/agent_loop.dart';
import '../../l10n/l10n.dart';
import '../design/ledgerly_theme.dart';

/// Compact, public progress for the current run.
///
/// Only client-verifiable steps are shown. Internal run and step identifiers
/// never reach this widget.
class AiRunProgress extends StatelessWidget {
  const AiRunProgress({
    super.key,
    required this.events,
    required this.streamingAnswer,
    required this.sending,
    required this.stopping,
    required this.waitingForConfirmation,
    required this.canContinue,
    required this.onStop,
    required this.onContinue,
  });

  final List<RunEvent> events;
  final String streamingAnswer;
  final bool sending;
  final bool stopping;
  final bool waitingForConfirmation;
  final bool canContinue;
  final VoidCallback onStop;
  final VoidCallback onContinue;

  @override
  Widget build(BuildContext context) {
    final l10n = l10nOf(context);
    final last = events.isEmpty ? null : events.last;
    final completed = <({String label, bool failed})>[];
    final activeTools = <String>[];
    for (final event in events) {
      final tool = event.tool;
      if (tool == null) continue;
      if (event.phase == RunEventPhase.toolStarted) {
        activeTools.add(tool);
      } else if (event.phase == RunEventPhase.toolFinished) {
        final index = activeTools.lastIndexOf(tool);
        if (index >= 0) activeTools.removeAt(index);
        completed.add((
          label: _toolLabel(tool, l10n),
          failed: event.publicMessage?.trim().isNotEmpty == true,
        ));
      }
    }
    final used = last?.used ?? 0;
    final limit = last?.limit ?? 0;
    final phase = last?.phase;
    final title = stopping
        ? l10n.aiRunProgressStopping
        : waitingForConfirmation
            ? l10n.aiRunProgressWaiting
            : sending
                ? l10n.aiRunProgressThinking
                : canContinue || phase == RunEventPhase.paused
                    ? l10n.aiRunProgressPaused
                    : l10n.aiRunProgressFailed;
    final detail = waitingForConfirmation
        ? l10n.aiRunProgressWaitingHint
        : phase == RunEventPhase.failed &&
                last?.publicMessage?.trim().isNotEmpty == true
            ? last!.publicMessage!.trim()
            : null;
    final maxHeight = (MediaQuery.sizeOf(context).height * 0.38)
        .clamp(120.0, 280.0)
        .toDouble();
    return Card(
      key: const Key('ai-run-progress'),
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  if (sending && !stopping)
                    const Padding(
                      padding: EdgeInsets.only(right: 8),
                      child: SizedBox.square(
                        dimension: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    )
                  else
                    Icon(
                      waitingForConfirmation
                          ? Icons.pan_tool_outlined
                          : canContinue
                              ? Icons.pause_circle_outline
                              : Icons.error_outline,
                      size: 17,
                      color: waitingForConfirmation
                          ? LedgerlyColors.warning
                          : LedgerlyColors.muted,
                    ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      title,
                      style: Theme.of(context).textTheme.labelLarge,
                    ),
                  ),
                  if (limit > 0)
                    Text(
                      l10n.aiRunProgressTools(used, limit),
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: LedgerlyColors.muted,
                          ),
                    ),
                ],
              ),
              if (detail != null)
                Padding(
                  padding: const EdgeInsets.only(top: 6, left: 25),
                  child: Text(
                    detail,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              for (final tool in activeTools)
                Padding(
                  padding: const EdgeInsets.only(top: 8, left: 25),
                  child: Row(
                    children: [
                      const Icon(Icons.sync_rounded, size: 15),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          _toolLabel(tool, l10n),
                          style: Theme.of(context).textTheme.bodyMedium,
                        ),
                      ),
                    ],
                  ),
                ),
              if (completed.isNotEmpty)
                Theme(
                  data: Theme.of(context)
                      .copyWith(dividerColor: Colors.transparent),
                  child: ExpansionTile(
                    key: const Key('ai-run-completed-steps'),
                    tilePadding: const EdgeInsets.only(left: 25),
                    childrenPadding: const EdgeInsets.only(left: 46, bottom: 6),
                    dense: true,
                    title: Text(
                      l10n.aiRunProgressCompletedSteps(completed.length),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    children: [
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxHeight: 140),
                        child: SingleChildScrollView(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              for (final entry in completed)
                                Align(
                                  alignment: Alignment.centerLeft,
                                  child: Padding(
                                    padding: const EdgeInsets.only(top: 2),
                                    child: Text(
                                      '${entry.failed ? '✕' : '✓'} '
                                      '${entry.label}',
                                      style: Theme.of(context)
                                          .textTheme
                                          .bodySmall
                                          ?.copyWith(
                                            color: entry.failed
                                                ? Theme.of(context)
                                                    .colorScheme
                                                    .error
                                                : null,
                                          ),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              if (sending && streamingAnswer.trim().isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 8, left: 25),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 120),
                    child: SingleChildScrollView(
                      child: Text(
                        streamingAnswer,
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                    ),
                  ),
                ),
              if (sending || canContinue)
                Align(
                  alignment: Alignment.centerRight,
                  child: sending
                      ? OutlinedButton.icon(
                          key: const Key('ai-run-stop'),
                          onPressed: stopping ? null : onStop,
                          icon:
                              const Icon(Icons.stop_circle_outlined, size: 17),
                          label: Text(l10n.aiRunProgressStop),
                        )
                      : FilledButton.icon(
                          key: const Key('ai-run-continue'),
                          onPressed: onContinue,
                          icon: const Icon(Icons.play_arrow_rounded, size: 17),
                          label: Text(l10n.aiRunProgressContinue),
                        ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  String _toolLabel(String tool, AppLocalizations l10n) {
    if (tool.startsWith('prepare_') || tool == 'draft_transaction') {
      return l10n.aiRunProgressToolPlan;
    }
    if (tool.startsWith('memory_')) return l10n.aiRunProgressToolMemory;
    if (tool.contains('budget')) return l10n.aiRunProgressToolBudget;
    if (tool.contains('categor')) return l10n.aiRunProgressToolCategories;
    if (tool.contains('account') || tool.contains('balance')) {
      return l10n.aiRunProgressToolAccounts;
    }
    if (tool.contains('transaction') || tool.contains('period')) {
      return l10n.aiRunProgressToolTransactions;
    }
    if (tool.startsWith('list_') || tool.startsWith('get_')) {
      return l10n.aiRunProgressToolCheck;
    }
    return l10n.aiRunProgressToolOther;
  }
}
