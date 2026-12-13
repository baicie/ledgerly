import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../ai/agent/reasoning_level.dart';
import '../../ai/ai_models.dart';
import '../../l10n/l10n.dart';
import '../ai_providers.dart';
import '../design/ledgerly_theme.dart';
import '../widgets/ledgerly_layout.dart';

class AiSettingsPage extends ConsumerStatefulWidget {
  const AiSettingsPage({super.key});

  @override
  ConsumerState<AiSettingsPage> createState() => _AiSettingsPageState();
}

class _AiSettingsPageState extends ConsumerState<AiSettingsPage> {
  final _keyController = TextEditingController();
  final _baseUrlController = TextEditingController();
  final _modelController = TextEditingController();
  final _customPromptController = TextEditingController();
  final _maxTargetsController = TextEditingController();
  final _maxAmountController = TextEditingController();
  final _maxPlansController = TextEditingController();
  final _biometricAmountController = TextEditingController();
  var _provider = AiProviderKind.deepseek;
  var _promptPreset = AiPromptPreset.balanced;
  var _autoGenerate = true;
  var _chatExecutionMode = AiChatExecutionMode.confirm;
  var _memoryMode = AiMemoryMode.book;
  var _reasoningLevel = AiReasoningLevel.balanced;
  var _policy = const AiAutonomousPolicy();
  var _obscureKey = true;
  var _saving = false;
  var _testing = false;
  var _loaded = false;
  String? _message;
  bool? _messageError;

  @override
  void dispose() {
    _keyController.dispose();
    _baseUrlController.dispose();
    _modelController.dispose();
    _customPromptController.dispose();
    _maxTargetsController.dispose();
    _maxAmountController.dispose();
    _maxPlansController.dispose();
    _biometricAmountController.dispose();
    super.dispose();
  }

  void _hydrate(AiSettings settings) {
    if (_loaded) return;
    _keyController.text = settings.apiKey;
    _baseUrlController.text = settings.baseUrl;
    _modelController.text = settings.model;
    _customPromptController.text = settings.customSystemPrompt;
    _provider = settings.provider;
    _promptPreset = settings.promptPreset;
    _autoGenerate = settings.autoGenerate;
    _chatExecutionMode = settings.chatExecutionMode;
    _memoryMode = settings.memoryMode;
    _reasoningLevel = settings.reasoningLevel;
    _policy = settings.policy;
    _maxTargetsController.text = '${_policy.safeMaxTargets}';
    _maxAmountController.text = _yuanText(_policy.maxAmount);
    _maxPlansController.text = '${_policy.safeMaxPlansPerTurn}';
    _biometricAmountController.text = _yuanText(_policy.biometricAmount);
    _loaded = true;
  }

  AiSettings _draft() {
    return AiSettings(
      apiKey: _keyController.text,
      baseUrl: _baseUrlController.text,
      model: _modelController.text,
      autoGenerate: _autoGenerate,
      provider: _provider,
      promptPreset: _promptPreset,
      customSystemPrompt: _customPromptController.text,
      chatExecutionMode: _chatExecutionMode,
      memoryMode: _memoryMode,
      reasoningLevel: _reasoningLevel,
      policy: _policy.copyWith(
        maxTargets: _positiveInt(_maxTargetsController.text) ??
            AiAutonomousPolicy.defaultMaxTargets,
        maxAmountMinor: _minorText(
          _maxAmountController.text,
          AiAutonomousPolicy.defaultMaxAmountMinor,
        ),
        maxPlansPerTurn: _positiveInt(_maxPlansController.text) ??
            AiAutonomousPolicy.defaultMaxPlansPerTurn,
        requireBiometricAboveMinor: _minorText(
          _biometricAmountController.text,
          AiAutonomousPolicy.defaultRequireBiometricAboveMinor,
        ),
      ),
    );
  }

  void _selectProvider(AiProviderKind? value) {
    if (value == null) return;
    final next = _draft().withProvider(value);
    setState(() {
      _provider = next.provider;
      _baseUrlController.text = next.baseUrl;
      _modelController.text = next.model;
    });
  }

  Future<void> _selectChatExecutionMode(
    AiChatExecutionMode? value,
  ) async {
    if (value == null || value == _chatExecutionMode) return;
    if (value == AiChatExecutionMode.autonomous) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(l10nOf(context).aiChatModeEnableTitle),
          content: Text(l10nOf(context).aiChatModeEnableBody),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(l10nOf(context).cancel),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(l10nOf(context).confirm),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
    }
    setState(() => _chatExecutionMode = value);
  }

  Future<void> _save() async {
    final urlError = AiSettings.validateBaseUrl(
      _baseUrlController.text,
      provider: _provider,
    );
    if (urlError != null) {
      setState(() {
        _message = urlError;
        _messageError = true;
      });
      return;
    }
    setState(() {
      _saving = true;
      _message = null;
    });
    try {
      await ref.read(aiSettingsControllerProvider).save(_draft());
      if (!mounted) return;
      setState(() {
        _saving = false;
        _message = l10nOf(context).aiSavedLocally;
        _messageError = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _message = l10nOf(context).saveFailed('$error');
        _messageError = true;
      });
    }
  }

  Future<void> _test() async {
    final urlError = AiSettings.validateBaseUrl(
      _baseUrlController.text,
      provider: _provider,
    );
    if (urlError != null) {
      setState(() {
        _message = urlError;
        _messageError = true;
      });
      return;
    }
    if (_keyController.text.trim().isEmpty) {
      setState(() {
        _message = l10nOf(context).enterApiKeyFirst;
        _messageError = true;
      });
      return;
    }
    setState(() {
      _testing = true;
      _message = null;
    });
    try {
      await ref.read(aiChatClientProvider).ping(_draft());
      if (!mounted) return;
      setState(() {
        _testing = false;
        _message = l10nOf(context).connectionSuccess;
        _messageError = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _testing = false;
        _message = error.toString();
        _messageError = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = ref.watch(aiSettingsControllerProvider);
    if (controller.loaded) {
      _hydrate(controller.settings);
    }
    final presets = _provider.presetModels;
    final usingCustomModel = !presets.contains(_modelController.text);

    return Scaffold(
      appBar: AppBar(title: Text(l10nOf(context).aiSettingsTitle)),
      body: SafeArea(
        top: false,
        child: LedgerlyContent(
          slivers: [
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
              sliver: SliverToBoxAdapter(
                child: LedgerlySection(
                  title: l10nOf(context).modelService,
                  child: Column(
                    children: [
                      DropdownButtonFormField<AiProviderKind>(
                        key: Key('ai-settings-provider-${_provider.name}'),
                        initialValue: _provider,
                        decoration: InputDecoration(
                            labelText: l10nOf(context).provider),
                        items: [
                          for (final kind in AiProviderKind.values)
                            DropdownMenuItem(
                              value: kind,
                              child: Text(kind.label),
                            ),
                        ],
                        onChanged: _selectProvider,
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        key: const Key('ai-settings-api-key'),
                        controller: _keyController,
                        obscureText: _obscureKey,
                        decoration: InputDecoration(
                          labelText: 'API Key',
                          hintText: 'sk-...',
                          suffixIcon: IconButton(
                            tooltip: _obscureKey
                                ? l10nOf(context).show
                                : l10nOf(context).hide,
                            onPressed: () =>
                                setState(() => _obscureKey = !_obscureKey),
                            icon: Icon(
                              _obscureKey
                                  ? Icons.visibility_outlined
                                  : Icons.visibility_off_outlined,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        key: const Key('ai-settings-base-url'),
                        controller: _baseUrlController,
                        keyboardType: TextInputType.url,
                        decoration: InputDecoration(
                          labelText: 'Base URL',
                          hintText: _provider.defaultBaseUrl.isEmpty
                              ? 'https://api.example.com/v1'
                              : _provider.defaultBaseUrl,
                        ),
                      ),
                      const SizedBox(height: 12),
                      DropdownButtonFormField<String>(
                        key: Key(
                          'ai-settings-model-preset-${_provider.name}-${_modelController.text}',
                        ),
                        initialValue:
                            usingCustomModel ? 'custom' : _modelController.text,
                        decoration:
                            InputDecoration(labelText: l10nOf(context).model),
                        items: [
                          for (final model in presets)
                            DropdownMenuItem(value: model, child: Text(model)),
                          DropdownMenuItem(
                            value: 'custom',
                            child: Text(l10nOf(context).custom),
                          ),
                        ],
                        onChanged: (value) {
                          if (value == null) return;
                          setState(() {
                            if (value == 'custom') {
                              if (presets.contains(_modelController.text)) {
                                _modelController.text = '';
                              }
                            } else {
                              _modelController.text = value;
                            }
                          });
                        },
                      ),
                      if (usingCustomModel) ...[
                        const SizedBox(height: 12),
                        TextField(
                          key: const Key('ai-settings-model-custom'),
                          controller: _modelController,
                          decoration: InputDecoration(
                            labelText: l10nOf(context).customModelId,
                            hintText: AiSettings.defaultModel,
                          ),
                        ),
                      ],
                      const SizedBox(height: 12),
                      DropdownButtonFormField<AiPromptPreset>(
                        key: Key(
                          'ai-settings-prompt-preset-${_promptPreset.name}',
                        ),
                        initialValue: _promptPreset,
                        decoration: InputDecoration(
                          labelText: l10nOf(context).aiPromptPreset,
                        ),
                        items: [
                          for (final preset in AiPromptPreset.values)
                            DropdownMenuItem(
                              value: preset,
                              child: Text(preset.label),
                            ),
                        ],
                        onChanged: (value) {
                          if (value == null) return;
                          setState(() => _promptPreset = value);
                        },
                      ),
                      const SizedBox(height: 8),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          _promptPreset.subtitle,
                          style: Theme.of(context).textTheme.bodyMedium,
                        ),
                      ),
                      if (_promptPreset == AiPromptPreset.custom) ...[
                        const SizedBox(height: 12),
                        TextField(
                          key: const Key('ai-settings-custom-prompt'),
                          controller: _customPromptController,
                          minLines: 4,
                          maxLines: 8,
                          decoration: InputDecoration(
                            labelText: l10nOf(context).aiCustomSystemPrompt,
                            hintText: l10nOf(context).aiCustomSystemPromptHint,
                            alignLabelWithHint: true,
                          ),
                        ),
                      ],
                      const SizedBox(height: 16),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          '思考等级',
                          style: Theme.of(context).textTheme.labelLarge,
                        ),
                      ),
                      const SizedBox(height: 8),
                      DropdownButtonFormField<AiReasoningLevel>(
                        key: Key(
                          'ai-settings-reasoning-${_reasoningLevel.name}',
                        ),
                        initialValue: _reasoningLevel,
                        decoration: const InputDecoration(
                          prefixIcon: Icon(Icons.psychology_outlined),
                        ),
                        items: [
                          for (final level in AiReasoningLevel.values)
                            DropdownMenuItem(
                              value: level,
                              child: Text(
                                '${level.label} · ${level.maxToolRounds} 轮工具',
                              ),
                            ),
                        ],
                        onChanged: (value) {
                          if (value == null) return;
                          setState(() => _reasoningLevel = value);
                        },
                      ),
                      const SizedBox(height: 8),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          _reasoningLevel.subtitle,
                          style: Theme.of(context).textTheme.bodyMedium,
                        ),
                      ),
                      const SizedBox(height: 16),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          l10nOf(context).aiChatModeTitle,
                          style: Theme.of(context).textTheme.labelLarge,
                        ),
                      ),
                      const SizedBox(height: 8),
                      DropdownButtonFormField<AiChatExecutionMode>(
                        key: Key(
                          'ai-settings-chat-mode-${_chatExecutionMode.name}',
                        ),
                        initialValue: _chatExecutionMode,
                        decoration: InputDecoration(
                          prefixIcon: Icon(
                            _chatExecutionMode == AiChatExecutionMode.autonomous
                                ? Icons.bolt_rounded
                                : Icons.verified_user_outlined,
                          ),
                        ),
                        items: [
                          for (final mode in AiChatExecutionMode.values)
                            DropdownMenuItem(
                              value: mode,
                              child: Text(mode.label),
                            ),
                        ],
                        onChanged: _selectChatExecutionMode,
                      ),
                      const SizedBox(height: 8),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          _chatExecutionMode.subtitle,
                          style: Theme.of(context).textTheme.bodyMedium,
                        ),
                      ),
                      if (_chatExecutionMode ==
                          AiChatExecutionMode.autonomous) ...[
                        const SizedBox(height: 10),
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: Theme.of(context)
                                .colorScheme
                                .errorContainer
                                .withValues(alpha: 0.55),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            l10nOf(context).aiChatModeWarning,
                            style:
                                Theme.of(context).textTheme.bodySmall?.copyWith(
                                      color: Theme.of(context)
                                          .colorScheme
                                          .onErrorContainer,
                                    ),
                          ),
                        ),
                      ],
                      if (_chatExecutionMode ==
                          AiChatExecutionMode.autonomous) ...[
                        const SizedBox(height: 10),
                        Text(
                          '自主执行上限',
                          style: Theme.of(context).textTheme.labelLarge,
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Expanded(
                              child: TextField(
                                key: const Key(
                                  'ai-settings-max-autonomous-targets',
                                ),
                                controller: _maxTargetsController,
                                keyboardType: TextInputType.number,
                                decoration: const InputDecoration(
                                  labelText: '最多目标数',
                                ),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: TextField(
                                key: const Key(
                                  'ai-settings-max-autonomous-amount',
                                ),
                                controller: _maxAmountController,
                                keyboardType:
                                    const TextInputType.numberWithOptions(
                                  decimal: true,
                                ),
                                decoration: const InputDecoration(
                                  labelText: '金额上限',
                                  suffixText: '元',
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: TextField(
                                key: const Key(
                                  'ai-settings-max-autonomous-plans',
                                ),
                                controller: _maxPlansController,
                                keyboardType: TextInputType.number,
                                decoration: const InputDecoration(
                                  labelText: '每轮计划数',
                                ),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: TextField(
                                key: const Key(
                                  'ai-settings-biometric-amount',
                                ),
                                controller: _biometricAmountController,
                                keyboardType:
                                    const TextInputType.numberWithOptions(
                                  decimal: true,
                                ),
                                decoration: const InputDecoration(
                                  labelText: '生物识别阈值',
                                  suffixText: '元',
                                ),
                              ),
                            ),
                          ],
                        ),
                        SwitchListTile(
                          key: const Key(
                            'ai-settings-autonomous-category',
                          ),
                          contentPadding: EdgeInsets.zero,
                          title: const Text('允许自主修改分类'),
                          value: _policy.allowUpdateCategory,
                          onChanged: (value) => setState(
                            () => _policy = _policy.copyWith(
                              allowUpdateCategory: value,
                            ),
                          ),
                        ),
                        SwitchListTile(
                          key: const Key(
                            'ai-settings-autonomous-account',
                          ),
                          contentPadding: EdgeInsets.zero,
                          title: const Text('允许自主修改账户'),
                          value: _policy.allowUpdateAccount,
                          onChanged: (value) => setState(
                            () => _policy = _policy.copyWith(
                              allowUpdateAccount: value,
                            ),
                          ),
                        ),
                      ],
                      const SizedBox(height: 16),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          '记忆范围',
                          style: Theme.of(context).textTheme.labelLarge,
                        ),
                      ),
                      const SizedBox(height: 8),
                      DropdownButtonFormField<AiMemoryMode>(
                        key: Key(
                          'ai-settings-memory-mode-${_memoryMode.name}',
                        ),
                        initialValue: _memoryMode,
                        decoration: const InputDecoration(
                          prefixIcon: Icon(Icons.memory_outlined),
                        ),
                        items: [
                          for (final mode in AiMemoryMode.values)
                            DropdownMenuItem(
                              value: mode,
                              child: Text(mode.label),
                            ),
                        ],
                        onChanged: (value) {
                          if (value == null) return;
                          setState(() => _memoryMode = value);
                        },
                      ),
                      const SizedBox(height: 8),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          _memoryMode.subtitle,
                          style: Theme.of(context).textTheme.bodyMedium,
                        ),
                      ),
                      const SizedBox(height: 8),
                      OutlinedButton.icon(
                        key: const Key('ai-settings-open-memory-center'),
                        onPressed: () => context.push<void>(
                          '/settings/ai/memory',
                        ),
                        icon: const Icon(Icons.manage_history_rounded),
                        label: const Text('打开记忆中心'),
                      ),
                      SwitchListTile(
                        key: const Key('ai-settings-auto-generate'),
                        contentPadding: EdgeInsets.zero,
                        title: Text(l10nOf(context).autoGenerateInsights),
                        subtitle:
                            Text(l10nOf(context).autoGenerateInsightsSubtitle),
                        value: _autoGenerate,
                        onChanged: (value) =>
                            setState(() => _autoGenerate = value),
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton(
                              key: const Key('ai-settings-test'),
                              onPressed: _testing || _saving ? null : _test,
                              child: Text(
                                _testing
                                    ? l10nOf(context).testingConnection
                                    : l10nOf(context).testConnection,
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: FilledButton(
                              key: const Key('ai-settings-save'),
                              onPressed: _saving || _testing ? null : _save,
                              child: Text(
                                _saving
                                    ? l10nOf(context).savingEllipsis
                                    : l10nOf(context).save,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
              sliver: SliverToBoxAdapter(
                child: LedgerlySection(
                  title: l10nOf(context).capabilitiesAndUsage,
                  child: Text(
                    _capabilityCopy(),
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                ),
              ),
            ),
            if (_message != null)
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 24),
                sliver: SliverToBoxAdapter(
                  child: Text(
                    _message!,
                    key: const Key('ai-settings-message'),
                    style: TextStyle(
                      color: _messageError == true
                          ? Theme.of(context).colorScheme.error
                          : LedgerlyColors.brand,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  String _capabilityCopy() {
    final l10n = L10n.current;
    final opencode =
        _provider == AiProviderKind.opencode ? l10n.aiCapabilityOpencode : '';
    return '${l10n.aiCapabilityProtocol}$opencode\n'
        '${l10n.aiCapabilityUsage(_provider.usageHint)}\n'
        '${l10n.aiChatPrivacy}';
  }
}

int? _positiveInt(String raw) {
  final value = int.tryParse(raw.trim());
  return value == null || value <= 0 ? null : value;
}

String _yuanText(BigInt minor) {
  final yuan = minor ~/ BigInt.from(100);
  final cents = (minor % BigInt.from(100)).toString().padLeft(2, '0');
  return '$yuan.$cents';
}

String _minorText(String raw, String fallback) {
  final value = double.tryParse(raw.trim().replaceAll(',', ''));
  if (value == null || value <= 0 || !value.isFinite) return fallback;
  final minor = BigInt.from((value * 100).round());
  return minor <= BigInt.zero ? fallback : minor.toString();
}
