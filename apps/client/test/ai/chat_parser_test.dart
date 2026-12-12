import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ledgerly_client/ai/chat/chat_parser.dart';

void main() {
  test('parses fenced tool requests and JSON arguments', () {
    final parsed = parseChatProtocol('''
```json
{
  "type": "tool_request",
  "tool": "list_transactions",
  "arguments": {
    "from": "2026-12-01",
    "to": "2026-12-11",
    "category": "餐饮"
  }
}
```
''');

    expect(parsed, isA<ChatToolRequestResponse>());
    final request = parsed as ChatToolRequestResponse;
    expect(request.tool, 'list_transactions');
    expect(request.arguments['category'], '餐饮');
  });

  test('parses final answers with embedded JSON-looking prose', () {
    final parsed = parseChatProtocol(
      jsonEncode({
        'type': 'final',
        'message': '本月餐饮支出为 38.00 元。',
      }),
    );

    expect(parsed, isA<ChatFinalResponse>());
    expect((parsed as ChatFinalResponse).text, '本月餐饮支出为 38.00 元。');
  });

  test('normalizes the first-phase draft intent into a tool request', () {
    final parsed = parseChatProtocol(
      jsonEncode({
        'intent': 'draft_transaction',
        'occurredAt': '2026-12-10',
        'amount': '38.00',
        'description': '午餐',
        'categoryName': '餐饮',
        'accountName': '支付宝',
      }),
    );

    expect(parsed, isA<ChatToolRequestResponse>());
    final request = parsed as ChatToolRequestResponse;
    expect(request.tool, 'draft_transaction');
    expect(request.arguments['amount'], '38.00');
  });

  test('keeps plain model text as a final response', () {
    final parsed = parseChatProtocol('本月支出为 12.00 元。');

    expect(parsed, isA<ChatFinalResponse>());
    expect((parsed as ChatFinalResponse).text, '本月支出为 12.00 元。');
  });

  test('parses OpenAI-style function_call aliases', () {
    final parsed = parseChatProtocol(
      jsonEncode({
        'type': 'function_call',
        'function': {
          'name': 'list_transactions',
          'arguments': '{"allTime":true,"limit":50}',
        },
      }),
    );

    final request = parsed as ChatToolRequestResponse;
    expect(request.tool, 'list_transactions');
    expect(request.arguments['allTime'], isTrue);
    expect(request.arguments['limit'], 50);
  });

  test('fails closed when a tool-like object has no arguments', () {
    expect(
      () => parseChatProtocol('{"tool":"list_transactions","args":{}}'),
      returnsNormally,
    );
    expect(
      () => parseChatProtocol('{"tool":"list_transactions"}'),
      throwsA(isA<ChatProtocolException>()),
    );
  });
}
