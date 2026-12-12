import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ledgerly_client/ai/chat/chat_context_builder.dart';
import 'package:ledgerly_client/ai/chat/chat_models.dart';

void main() {
  test('ambiguous candidate references survive into the next prompt safely',
      () {
    final message = ChatMessage(
      id: 'message-1',
      conversationId: 'conversation-1',
      role: ChatMessageRole.assistant,
      content: '找到 2 笔交易，请选择。',
      structuredJson: jsonEncode(
        ChatMessageStructured(
          ambiguousCandidates: [
            ChatTransactionRef(
              id: 'secret-local-id',
              occurredAt: DateTime.utc(2026, 12, 10, 12),
              kind: 'expense',
              amount: '38.00',
              reference: 'candidate-1',
              description: '午餐',
              categoryName: '餐饮',
              accountName: '现金',
            ),
          ],
        ).toJson(),
      ),
      createdAt: DateTime.utc(2026, 12, 11),
    );

    final prompt = ChatContextBuilder(
      clock: () => DateTime(2026, 12, 11, 10),
    ).buildUserPrompt(
      question: '改第一笔',
      history: [message],
    );

    expect(prompt, contains('candidate-1'));
    expect(prompt, contains('午餐'));
    expect(prompt, isNot(contains('secret-local-id')));
  });

  test('tool context keeps the latest observations instead of the first four',
      () {
    final observations = [
      for (var index = 1; index <= 16; index++)
        ChatToolObservation(
          tool: index == 16 ? 'latest-tool' : 'tool-$index',
          arguments: const {},
          result: {
            'marker': index <= 4
                ? 'DROP-$index'
                : index == 16
                    ? 'KEEP-LATEST'
                    : 'middle-$index',
          },
        ),
    ];

    final prompt = ChatContextBuilder(
      clock: () => DateTime(2026, 12, 11, 10),
    ).buildUserPrompt(
      question: '继续',
      observations: observations,
    );

    expect(prompt, isNot(contains('DROP-1')));
    expect(prompt, isNot(contains('DROP-4')));
    expect(prompt, contains('middle-5'));
    expect(prompt, contains('KEEP-LATEST'));
  });
}
