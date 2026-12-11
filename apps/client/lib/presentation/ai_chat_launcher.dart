import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../ai/ai_models.dart';
import '../ai/chat/chat_models.dart';
import '../ai/insight_period.dart';

Future<void> openAiChat(
  BuildContext context, {
  ChatPageContext pageContext = const ChatPageContext(),
  String? initialPrompt,
}) {
  return context.push<void>(
    '/ai/chat',
    extra: ChatLaunchRequest(
      context: pageContext,
      initialPrompt: initialPrompt,
    ),
  );
}

ChatPageContext reportChatContext({
  required DateTime month,
  required String periodLabel,
}) {
  return ChatPageContext(
    source: ChatEntrySource.reports,
    periodStart: DateTime(month.year, month.month),
    periodEnd: DateTime(month.year, month.month + 1, 0),
    periodLabel: periodLabel,
  );
}

ChatPageContext reportRangeChatContext({
  required DateTime start,
  required DateTime inclusiveEnd,
  required String periodLabel,
}) {
  return ChatPageContext(
    source: ChatEntrySource.reports,
    periodStart: start,
    periodEnd: inclusiveEnd,
    periodLabel: periodLabel,
  );
}

ChatPageContext insightChatContext(AiInsightView view) {
  final period = _periodFor(view);
  final inclusiveEnd = period == null
      ? null
      : DateTime(
          period.end.toLocal().year,
          period.end.toLocal().month,
          period.end.toLocal().day - 1,
        );
  return ChatPageContext(
    source: ChatEntrySource.insight,
    periodStart: period?.start,
    periodEnd: inclusiveEnd,
    periodLabel: view.periodLabel,
    insightKind: view.kind.name,
    insightHeadline: view.headline,
    insightHighlights: view.highlights,
    insightAdvice: view.advice,
  );
}

InsightPeriod? _periodFor(AiInsightView view) {
  final key = view.periodKey;
  if (key == null || key.isEmpty) return null;
  if (view.kind == InsightKind.daily) {
    final date = DateTime.tryParse(key);
    return date == null ? null : InsightPeriod.daily(date);
  }
  final parts = key.split('-');
  if (parts.length < 2) return null;
  final year = int.tryParse(parts[0]);
  final month = int.tryParse(parts[1]);
  if (year == null || month == null) return null;
  return InsightPeriod.monthOf(DateTime(year, month));
}
