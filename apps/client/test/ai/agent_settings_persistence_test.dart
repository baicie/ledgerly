import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledgerly_client/ai/agent/reasoning_level.dart';
import 'package:ledgerly_client/ai/ai_models.dart';
import 'package:ledgerly_client/ai/ai_settings_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('reasoning, memory and policy settings round-trip safely', () async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    final store = PlatformAiSettingsStore(
      secureStorage: const FlutterSecureStorage(),
      preferences: SharedPreferences.getInstance(),
    );

    await store.write(
      const AiSettings(
        apiKey: 'sk-test',
        baseUrl: 'https://api.deepseek.com',
        model: 'deepseek-v4-flash',
        autoGenerate: true,
        reasoningLevel: AiReasoningLevel.deep,
        memoryMode: AiMemoryMode.allBooks,
        policy: AiAutonomousPolicy(
          maxTargets: 8,
          maxAmountMinor: '250000',
          maxPlansPerTurn: 2,
          requireBiometricAboveMinor: '200000',
          allowUpdateCategory: true,
        ),
      ),
    );

    final restored = await store.read();
    expect(restored.reasoningLevel, AiReasoningLevel.deep);
    expect(restored.effectiveMaxToolRounds, 12);
    expect(restored.memoryMode, AiMemoryMode.allBooks);
    expect(restored.policy.maxTargets, 8);
    expect(restored.policy.maxAmountMinor, '250000');
    expect(restored.policy.safeMaxPlansPerTurn, 2);
    expect(restored.policy.allowUpdateCategory, isTrue);
    expect(restored.policy.allowUpdateAccount, isFalse);
  });
}
