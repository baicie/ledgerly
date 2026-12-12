import 'package:flutter_test/flutter_test.dart';
import 'package:ledgerly_client/ai/chat/chat_prompt.dart';

void main() {
  test('prompt forbids permission loops and documents batch continuation', () {
    final prompt = buildChatSystemPrompt();

    expect(prompt, contains('禁止询问'));
    expect(prompt, contains('用户单独回复'));
    expect(prompt, contains('allTime=true'));
    expect(prompt, contains('禁止再次调用 prepare'));
    expect(prompt, contains('最多可连续执行 12 轮工具'));
    expect(prompt, contains('prepare_budget_create'));
    expect(prompt, contains('prepare_category_update'));
    expect(prompt, contains('prepare_recurring_rule_create'));
    expect(prompt, contains('prepare_merchant_rule_create'));
    expect(prompt, contains('prepare_attachment_delete'));
    expect(prompt, contains('prepare_split_expense_create'));
    expect(prompt, contains('prepare_refund_create'));
    expect(prompt, contains('使用 candidate-xxx 继续刚才的修改请求'));
  });

  test('autonomous prompt says client applies plans automatically', () {
    final prompt = buildChatSystemPrompt(autonomous: true);

    expect(prompt, contains('完全自主'));
    expect(prompt, contains('自动执行'));
    expect(prompt, isNot(contains('每次确认。')));
  });
}
