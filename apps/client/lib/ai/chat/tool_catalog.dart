/// Canonical local tool catalog and argument validation shared by every wire
/// protocol. The catalog mirrors [ChatToolRegistry.supportedTools] and the
/// registry's local argument constraints. It contains no persistence or UI
/// imports so protocol tests can exercise it in isolation.
library;

class ToolProtocolException implements Exception {
  const ToolProtocolException(this.message, {this.code = 'tool_protocol'});

  final String message;
  final String code;

  @override
  String toString() => message;
}

typedef ToolArgumentValidator = void Function(Map<String, dynamic> arguments);

class ChatToolDefinition {
  const ChatToolDefinition({
    required this.name,
    required this.description,
    required this.parameters,
    required this.readOnly,
    this.extraValidation,
  });

  final String name;
  final String description;

  /// JSON Schema object for the tool arguments. Every tool has an explicit
  /// object schema with `additionalProperties: false`.
  final Map<String, Object?> parameters;
  final bool readOnly;
  final ToolArgumentValidator? extraValidation;

  bool get isMemory => name.startsWith('memory_');

  Map<String, dynamic> validateArguments(Map<String, dynamic> arguments) {
    if (name == 'prepare_split_expense_create' &&
        (arguments.containsKey('amountYuan') ||
            arguments.containsKey('amount'))) {
      throw const ToolProtocolException(
        '拆分支出请为每个分类分别提供金额，不要传总金额。',
        code: 'invalid_arguments',
      );
    }
    final normalized = _normalizeJson(arguments);
    if (normalized is! Map<String, dynamic>) {
      throw const ToolProtocolException(
        '工具参数必须是 JSON 对象。',
        code: 'invalid_arguments',
      );
    }
    rejectForbiddenPermissionFields(normalized);
    _validateSchema(parameters, normalized, 'arguments');
    extraValidation?.call(normalized);
    return normalized;
  }
}

const _forbiddenPermissionKeys = <String>{
  'approved',
  'approve',
  'approval',
  'confirmed',
  'confirm',
  'confirmation',
  'permission',
  'permissions',
  'authorization',
  'authorized',
  'authorize',
  'autoexecute',
  'force',
  'execute',
  'canexecute',
  'allowwrite',
  'writeallowed',
  'isadmin',
  'bypasspolicy',
  'skipconfirmation',
};

void rejectForbiddenPermissionFields(Object? value, {String path = '工具调用'}) {
  if (value is Map) {
    for (final entry in value.entries) {
      final key = entry.key.toString();
      final normalizedKey =
          key.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
      if (_forbiddenPermissionKeys.contains(normalizedKey)) {
        throw ToolProtocolException(
          '$path 不能包含权限或确认字段：$key',
          code: 'forbidden_field',
        );
      }
      rejectForbiddenPermissionFields(entry.value, path: '$path.$key');
    }
  } else if (value is List) {
    for (var index = 0; index < value.length; index++) {
      rejectForbiddenPermissionFields(value[index], path: '$path[$index]');
    }
  }
}

Object? _normalizeJson(Object? value) {
  if (value is Map) {
    final normalized = <String, dynamic>{};
    for (final entry in value.entries) {
      final key = entry.key;
      if (key is! String) {
        throw const ToolProtocolException(
          '工具参数键必须是字符串。',
          code: 'invalid_arguments',
        );
      }
      normalized[key] = _normalizeJson(entry.value);
    }
    return normalized;
  }
  if (value is List) {
    return [for (final item in value) _normalizeJson(item)];
  }
  return value;
}

void _validateSchema(
  Map<String, Object?> schema,
  Object? value,
  String path,
) {
  final oneOf = schema['oneOf'];
  if (oneOf is List && oneOf.isNotEmpty) {
    var matches = 0;
    for (final branch in oneOf) {
      if (branch is! Map) continue;
      try {
        _validateSchema(_asSchema(branch), value, path);
        matches += 1;
      } on ToolProtocolException {
        // Try the next branch.
      }
    }
    if (matches != 1) {
      throw ToolProtocolException(
        '$path 必须是 ${schema['description'] ?? '允许的格式'}。',
        code: 'invalid_arguments',
      );
    }
    return;
  }

  final typeSpec = schema['type'];
  final allowedTypes = switch (typeSpec) {
    String() => [typeSpec],
    List() => [for (final item in typeSpec) item.toString()],
    _ => const <String>[],
  };
  if (allowedTypes.isNotEmpty && !_matchesType(allowedTypes, value)) {
    throw ToolProtocolException(
      '$path 类型不正确，需要 ${allowedTypes.join('/')}。',
      code: 'invalid_arguments',
    );
  }
  if (value == null) return;

  final enumValues = schema['enum'];
  if (enumValues is List && !enumValues.any((item) => item == value)) {
    throw ToolProtocolException(
      '$path 必须是以下值之一：${enumValues.join('、')}。',
      code: 'invalid_arguments',
    );
  }

  if (value is String) {
    final minLength = schema['minLength'];
    if (minLength is int && value.length < minLength) {
      throw ToolProtocolException('$path 不能为空。', code: 'invalid_arguments');
    }
    final maxLength = schema['maxLength'];
    if (maxLength is int && value.length > maxLength) {
      throw ToolProtocolException(
        '$path 不能超过 $maxLength 个字符。',
        code: 'invalid_arguments',
      );
    }
    final pattern = schema['pattern'];
    if (pattern is String && !RegExp(pattern).hasMatch(value)) {
      throw ToolProtocolException(
        '$path 格式不正确。',
        code: 'invalid_arguments',
      );
    }
    return;
  }

  if (value is num) {
    final minimum = schema['minimum'];
    if (minimum is num && value < minimum) {
      throw ToolProtocolException(
        '$path 不能小于 $minimum。',
        code: 'invalid_arguments',
      );
    }
    final maximum = schema['maximum'];
    if (maximum is num && value > maximum) {
      throw ToolProtocolException(
        '$path 不能大于 $maximum。',
        code: 'invalid_arguments',
      );
    }
    return;
  }

  if (value is Map) {
    final rawProperties = schema['properties'];
    final properties = rawProperties is Map
        ? <String, Map<String, Object?>>{
            for (final entry in rawProperties.entries)
              if (entry.value is Map)
                entry.key.toString(): _asSchema(entry.value as Map),
          }
        : const <String, Map<String, Object?>>{};
    final required = schema['required'];
    if (required is List) {
      for (final name in required) {
        if (!value.containsKey(name.toString())) {
          throw ToolProtocolException(
            '$path 缺少必填字段：$name。',
            code: 'invalid_arguments',
          );
        }
      }
    }
    if (schema['additionalProperties'] == false) {
      final unknown = [
        for (final key in value.keys)
          if (!properties.containsKey(key.toString())) key.toString(),
      ];
      if (unknown.isNotEmpty) {
        throw ToolProtocolException(
          '$path 包含不支持的字段：${unknown.join('、')}。',
          code: 'unknown_argument',
        );
      }
    }
    for (final entry in value.entries) {
      final propertySchema = properties[entry.key.toString()];
      if (propertySchema != null) {
        _validateSchema(
          propertySchema,
          entry.value,
          '$path.${entry.key}',
        );
      }
    }
    return;
  }

  if (value is List) {
    final minItems = schema['minItems'];
    if (minItems is int && value.length < minItems) {
      throw ToolProtocolException(
        '$path 至少需要 $minItems 项。',
        code: 'invalid_arguments',
      );
    }
    final maxItems = schema['maxItems'];
    if (maxItems is int && value.length > maxItems) {
      throw ToolProtocolException(
        '$path 最多允许 $maxItems 项。',
        code: 'invalid_arguments',
      );
    }
    final items = schema['items'];
    if (items is Map) {
      final itemSchema = _asSchema(items);
      for (var index = 0; index < value.length; index++) {
        _validateSchema(itemSchema, value[index], '$path[$index]');
      }
    }
  }
}

Map<String, Object?> _asSchema(Map raw) => {
      for (final entry in raw.entries) entry.key.toString(): entry.value,
    };

bool _matchesType(List<String> allowed, Object? value) {
  for (final type in allowed) {
    switch (type) {
      case 'null':
        if (value == null) return true;
      case 'string':
        if (value is String) return true;
      case 'boolean':
        if (value is bool) return true;
      case 'integer':
        if (value is int) return true;
        if (value is num &&
            value.isFinite &&
            value == value.truncateToDouble()) {
          return true;
        }
      case 'number':
        if (value is num) return true;
      case 'array':
        if (value is List) return true;
      case 'object':
        if (value is Map) return true;
    }
  }
  return false;
}

class ChatToolCatalog {
  ChatToolCatalog._();

  static final List<ChatToolDefinition> all =
      List.unmodifiable(_buildDefinitions());

  static final Map<String, ChatToolDefinition> byName = Map.unmodifiable({
    for (final definition in all) definition.name: definition,
  });

  static Set<String> get names => byName.keys.toSet();

  static ChatToolDefinition requireByName(String name) {
    final definition = byName[name];
    if (definition == null) {
      throw ToolProtocolException(
        '未知工具：$name',
        code: 'unknown_tool',
      );
    }
    return definition;
  }

  static Map<String, dynamic> validateArguments(
    String name,
    Map<String, dynamic> arguments,
  ) {
    return requireByName(name).validateArguments(arguments);
  }
}

const _datePattern = r'^\d{4}-\d{2}-\d{2}$';
const _monthPattern = r'^\d{4}-\d{2}$';
const _amountPattern = r'^\d{1,12}(\.\d{1,2})?$';
const _signedAmountPattern = r'^[+-]?\d{1,12}(\.\d{1,2})?$';

const _kindValues = <String>[
  'expense',
  'income',
  'transfer',
  'adjustment',
  '支出',
  '收入',
  '转账',
  '调整',
];
const _expenseIncomeValues = <String>['expense', 'income', '支出', '收入'];
const _accountTypeValues = <String>['asset', 'liability', '资产', '负债'];
const _memoryKindValues = <String>[
  'accountAlias',
  'categoryPreference',
  'merchantRule',
  'datePreference',
  'budgetPreference',
  'writingPreference',
  'safetyPreference',
  'conversationSummary',
];
const _memoryStatusValues = <String>[
  'candidate',
  'active',
  'rejected',
  'expired',
  'revoked',
];
const _memoryScopeValues = <String>['conversation', 'book', 'user'];

Map<String, Object?> _object(
  Map<String, Object?> properties, {
  List<String> required = const [],
  String? description,
}) {
  return {
    'type': 'object',
    if (description != null) 'description': description,
    'properties': properties,
    if (required.isNotEmpty) 'required': required,
    'additionalProperties': false,
  };
}

Map<String, Object?> _string({
  String? description,
  int? minLength,
  int? maxLength,
  String? pattern,
  List<String>? choices,
}) {
  return {
    'type': 'string',
    if (description != null) 'description': description,
    if (minLength != null) 'minLength': minLength,
    if (maxLength != null) 'maxLength': maxLength,
    if (pattern != null) 'pattern': pattern,
    if (choices != null) 'enum': choices,
  };
}

Map<String, Object?> _nullableString({
  String? description,
  int? maxLength,
}) {
  return {
    'type': ['string', 'null'],
    if (description != null) 'description': description,
    if (maxLength != null) 'maxLength': maxLength,
  };
}

Map<String, Object?> _integer({
  String? description,
  required int minimum,
  required int maximum,
}) {
  return {
    'type': 'integer',
    if (description != null) 'description': description,
    'minimum': minimum,
    'maximum': maximum,
  };
}

Map<String, Object?> _number({
  String? description,
  num? minimum,
  num? maximum,
}) {
  return {
    'type': 'number',
    if (description != null) 'description': description,
    if (minimum != null) 'minimum': minimum,
    if (maximum != null) 'maximum': maximum,
  };
}

Map<String, Object?> _boolean(String description) => {
      'type': 'boolean',
      'description': description,
    };

Map<String, Object?> _date(String description) => _string(
      description: description,
      pattern: _datePattern,
    );

Map<String, Object?> _month(String description) => _string(
      description: description,
      pattern: _monthPattern,
    );

Map<String, Object?> _yuan(
  String description, {
  bool signed = false,
}) =>
    _string(
      description: description,
      pattern: signed ? _signedAmountPattern : _amountPattern,
    );

Map<String, Object?> _enum(String description, List<String> values) =>
    _string(description: description, choices: values);

Map<String, Object?> _transactionSelectorSchema({
  bool candidateReference = true,
  String? description,
}) {
  return _object(
    {
      'from': _date('开始日期（YYYY-MM-DD）'),
      'to': _date('结束日期（YYYY-MM-DD）'),
      'allTime': _boolean('是否不限时间，用户说“全部/所有”时设为 true'),
      'amountYuan': _yuan('精确匹配的交易金额（元字符串）'),
      'keyword': _string(description: '按备注、分类、账户或金额模糊匹配关键词', maxLength: 500),
      'category': _string(description: '分类名称或包含关系', maxLength: 500),
      'account': _string(description: '账户名称或包含关系', maxLength: 500),
      'kind': _enum('交易类型', _kindValues),
      if (candidateReference)
        'candidateReference': _string(
          description: '用户从候选中选择的 candidate-xxx 引用',
          maxLength: 500,
        ),
    },
    description: description,
  );
}

Map<String, Object?> _transactionPatchSchema() {
  return _object({
    'occurredAt': _date('新的交易日（YYYY-MM-DD）'),
    'amountYuan': _yuan('新的金额（元字符串，必须大于 0）'),
    'description':
        _nullableString(description: '新的备注，传 null 可清空', maxLength: 120),
    'categoryName': _string(description: '新的分类名称', maxLength: 500),
    'accountName': _string(description: '新的账户名称', maxLength: 500),
    'fromAccountName': _string(description: '转账新的转出账户名称', maxLength: 500),
    'toAccountName': _string(description: '转账新的转入账户名称', maxLength: 500),
  });
}

Map<String, Object?> _filterSchema() {
  return _object({
    'from': _date('开始日期（YYYY-MM-DD）'),
    'to': _date('结束日期（YYYY-MM-DD）'),
    'allTime': _boolean('是否查询全部时间；用户说“全部/所有/都”时设为 true'),
    'category': _string(description: '分类名称或包含关系', maxLength: 500),
    'keyword': _string(description: '按备注、分类、账户或金额模糊匹配关键词', maxLength: 500),
    'kind': _enum('交易类型', _kindValues),
    'minAmountYuan': _yuan('最小金额（元字符串，不能为负）'),
    'maxAmountYuan': _yuan('最大金额（元字符串，不能为负）'),
    'limit': _integer(description: '最多返回条数（1-50）', minimum: 1, maximum: 50),
  });
}

Map<String, Object?> _budgetSelectorSchema() {
  return _object({
    'budgetName': _string(description: '预算名称或名称片段', maxLength: 40),
    'name': _string(description: '预算名称（budgetName 的别名）', maxLength: 40),
    'categoryName': _string(description: '预算关联的支出分类名称', maxLength: 24),
    'allExpenses': _boolean('是否定位“全部支出”总预算'),
  });
}

Map<String, Object?> _categorySelectorSchema() {
  return _object({
    'categoryName': _string(description: '分类名称或名称片段', maxLength: 24),
    'name': _string(description: '分类名称（categoryName 的别名）', maxLength: 24),
    'type': _enum('限定分类类型', _expenseIncomeValues),
  });
}

Map<String, Object?> _accountSelectorSchema() {
  return _object({
    'accountName': _string(description: '账户名称或名称片段', maxLength: 40),
    'name': _string(description: '账户名称（accountName 的别名）', maxLength: 40),
  });
}

Map<String, Object?> _recurringSelectorSchema() {
  return _object({
    'ruleName': _string(description: '周期记账规则名称或名称片段', maxLength: 40),
    'name': _string(description: '周期记账规则名称（ruleName 的别名）', maxLength: 40),
    'recurringRuleName': _string(description: '周期记账规则名称别名', maxLength: 40),
  });
}

Map<String, Object?> _merchantSelectorSchema() {
  return _object({
    'needle': _string(description: '商户规则包含的关键词', maxLength: 500),
    'keyword': _string(description: '商户规则包含的关键词别名', maxLength: 500),
    'ruleName': _string(description: '商户规则名称别名', maxLength: 500),
    'name': _string(description: '商户规则名称别名', maxLength: 500),
  });
}

Map<String, Object?> _needlesSchema() {
  return {
    'description': '商户匹配关键词：字符串数组或逗号/顿号分隔字符串，最多 20 个',
    'oneOf': [
      {
        'type': 'array',
        'minItems': 1,
        'maxItems': 20,
        'items': _string(maxLength: 500, minLength: 1),
      },
      _string(maxLength: 500, minLength: 1),
    ],
  };
}

Map<String, Object?> _splitItemSchema() {
  return _object(
    {
      'categoryName':
          _string(description: '拆分类别名称', maxLength: 24, minLength: 1),
      'amountYuan': _yuan('该分类的金额（元字符串，必须大于 0）'),
    },
    required: const ['categoryName', 'amountYuan'],
  );
}

Map<String, Object?> _adjustmentEntrySchema() {
  return _object(
    {
      'accountName':
          _string(description: '分录账户名称', maxLength: 40, minLength: 1),
      'amountYuan': _yuan('分录金额（元字符串，可带正负号，不能为 0）', signed: true),
    },
    required: const ['accountName', 'amountYuan'],
  );
}

List<ChatToolDefinition> _buildDefinitions() {
  return [
    ChatToolDefinition(
      name: 'get_period_summary',
      description: '返回周期收入、支出、结余、分类汇总和按月趋势。',
      readOnly: true,
      parameters: _object({
        'from': _date('开始日期（YYYY-MM-DD）'),
        'to': _date('结束日期（YYYY-MM-DD）'),
        'category': _string(description: '限定分类名称', maxLength: 500),
        'comparePrevious': _boolean('是否对比上一周期分类变化'),
      }),
      extraValidation: _validateOptionalRange,
    ),
    ChatToolDefinition(
      name: 'list_transactions',
      description: '返回符合条件的本地流水。用户说“全部/所有/都”时传 allTime=true、limit=50。',
      readOnly: true,
      parameters: _filterSchema(),
      extraValidation: _validateFilters,
    ),
    ChatToolDefinition(
      name: 'get_budget_status',
      description: '返回预算名称、分类、额度、已用、剩余和超支状态。',
      readOnly: true,
      parameters: _object({
        'month': _month('预算月份（YYYY-MM），默认本月'),
      }),
      extraValidation: (arguments) => _validateOptionalMonth(
        arguments['month'],
        'month',
      ),
    ),
    ChatToolDefinition(
      name: 'get_account_balance',
      description: '返回资产与负债账户余额。',
      readOnly: true,
      parameters: _object(const {}),
    ),
    ChatToolDefinition(
      name: 'list_recurring_rules',
      description: '返回周期记账规则。',
      readOnly: true,
      parameters: _object(const {}),
    ),
    ChatToolDefinition(
      name: 'list_merchant_rules',
      description: '返回用户自定义的商户自动分类规则。',
      readOnly: true,
      parameters: _object(const {}),
    ),
    ChatToolDefinition(
      name: 'list_attachments',
      description: '返回附件文件名、类型、创建日期和上传状态；不要输出内部 ID。',
      readOnly: true,
      parameters: _object({
        'transactionId': _string(description: '可选交易标识', maxLength: 500),
      }),
    ),
    ChatToolDefinition(
      name: 'list_categories',
      description: '返回当前账本的一级、二级分类及类型。',
      readOnly: true,
      parameters: _object({
        'type': _enum('分类类型', _expenseIncomeValues),
      }),
    ),
    ChatToolDefinition(
      name: 'draft_transaction',
      description: '只生成可进入 Quick Entry 的草稿，不会写入账本。',
      readOnly: false,
      parameters: _object(
        {
          'occurredAt': _date('交易日（YYYY-MM-DD），默认今天'),
          'amount': _yuan('金额（元字符串，必须大于 0）'),
          'description': _string(description: '备注', maxLength: 500),
          'kind': _enum('草稿类型', const ['expense', 'income']),
          'categoryName': _string(description: '分类名称', maxLength: 24),
          'accountName': _string(description: '账户名称', maxLength: 40),
        },
        required: const ['amount'],
      ),
      extraValidation: (arguments) {
        _requirePositiveAmount(arguments['amount'], 'amount');
      },
    ),
    ChatToolDefinition(
      name: 'open_transactions',
      description: '只有用户明确要求打开流水页时才调用；只返回页面筛选条件。',
      readOnly: false,
      parameters: _filterSchema(),
      extraValidation: _validateFilters,
    ),
    ChatToolDefinition(
      name: 'prepare_transaction_create',
      description: '生成待确认（或自主模式自动执行）的新建交易计划。',
      readOnly: false,
      parameters: _object(
        {
          'occurredAt': _date('交易日（YYYY-MM-DD），默认今天'),
          'amountYuan': _yuan('金额（元字符串，必须大于 0）'),
          'description': _string(description: '备注', maxLength: 500),
          'kind': _enum('交易类型（不能是 adjustment）', _kindValues),
          'categoryName': _string(description: '支出/收入分类名称', maxLength: 24),
          'accountName': _string(description: '账户名称', maxLength: 40),
          'fromAccountName': _string(description: '转账转出账户名称', maxLength: 40),
          'toAccountName': _string(description: '转账转入账户名称', maxLength: 40),
        },
        required: const ['amountYuan'],
      ),
      extraValidation: (arguments) {
        _requirePositiveAmount(arguments['amountYuan'], 'amountYuan');
        _validateOptionalRange(arguments);
        final kind = _canonicalKind(arguments['kind']) ?? 'expense';
        if (kind == 'adjustment') {
          throw const ToolProtocolException(
            '不能新建调整交易。',
            code: 'invalid_arguments',
          );
        }
        if (kind == 'transfer') {
          final from = _presentString(arguments['fromAccountName']) ??
              _presentString(arguments['accountName']);
          final to = _presentString(arguments['toAccountName']);
          if (from == null || to == null) {
            throw const ToolProtocolException(
              '转账需要转出账户和转入账户。',
              code: 'invalid_arguments',
            );
          }
          return;
        }
        if (_presentString(arguments['categoryName']) == null ||
            _presentString(arguments['accountName']) == null) {
          throw const ToolProtocolException(
            '新建支出或收入需要分类和账户。',
            code: 'invalid_arguments',
          );
        }
      },
    ),
    ChatToolDefinition(
      name: 'prepare_split_expense_create',
      description: '生成一个原子拆分支出计划，不要传总金额。',
      readOnly: false,
      parameters: _object(
        {
          'occurredAt': _date('交易日（YYYY-MM-DD），默认今天'),
          'description': _string(description: '备注', maxLength: 500),
          'accountName':
              _string(description: '付款账户名称', maxLength: 40, minLength: 1),
          'splits': {
            'type': 'array',
            'description': '至少 2 项的拆分明细，每项包含分类和金额',
            'minItems': 2,
            'items': _splitItemSchema(),
          },
        },
        required: const ['accountName', 'splits'],
      ),
      extraValidation: (arguments) {
        _validateOptionalRange(arguments);
        final splits = arguments['splits'];
        if (splits is! List || splits.length < 2) {
          throw const ToolProtocolException(
            '拆分支出至少需要两个分类分录。',
            code: 'invalid_arguments',
          );
        }
        for (final raw in splits) {
          final split = raw as Map<String, dynamic>;
          _requirePositiveAmount(split['amountYuan'], 'splits.amountYuan');
          _requireNonEmptyString(split['categoryName'], 'splits.categoryName');
        }
      },
    ),
    ChatToolDefinition(
      name: 'prepare_refund_create',
      description: '生成一笔支出退款计划。',
      readOnly: false,
      parameters: _object(
        {
          'occurredAt': _date('交易日（YYYY-MM-DD），默认今天'),
          'amountYuan': _yuan('退款金额（元字符串，必须大于 0）'),
          'description': _string(description: '备注', maxLength: 500),
          'categoryName':
              _string(description: '原支出分类名称', maxLength: 24, minLength: 1),
          'accountName':
              _string(description: '退款到账账户名称', maxLength: 40, minLength: 1),
        },
        required: const ['amountYuan', 'categoryName', 'accountName'],
      ),
      extraValidation: (arguments) {
        _requirePositiveAmount(arguments['amountYuan'], 'amountYuan');
        _validateOptionalRange(arguments);
      },
    ),
    ChatToolDefinition(
      name: 'prepare_transaction_update',
      description:
          '生成待确认（或自主模式自动执行）的已有交易修改计划；多笔交易仅修改分类时生成一个原子批量计划。拆分、退款或调整交易只支持修改日期和备注。',
      readOnly: false,
      parameters: _object(
        {
          'selector': _transactionSelectorSchema(description: '定位目标交易'),
          'patch': _transactionPatchSchema(),
        },
        required: const ['selector', 'patch'],
      ),
      extraValidation: (arguments) {
        _validateOptionalRange(arguments['selector'] as Map<String, dynamic>);
        final selector = arguments['selector'] as Map<String, dynamic>;
        if (selector.containsKey('amountYuan')) {
          _requirePositiveAmount(selector['amountYuan'], 'selector.amountYuan');
        }
        _requireNonEmptyMap(arguments['patch'], 'patch', '没有可执行的修改字段。');
      },
    ),
    ChatToolDefinition(
      name: 'prepare_transaction_delete',
      description: '生成单笔删除计划，支持普通交易和拆分、退款、调整交易。删除始终需要计划卡确认。',
      readOnly: false,
      parameters: _object(
        {
          'selector': _transactionSelectorSchema(description: '定位目标交易'),
        },
        required: const ['selector'],
      ),
      extraValidation: (arguments) {
        final selector = arguments['selector'] as Map<String, dynamic>;
        _validateOptionalRange(selector);
        if (selector.containsKey('amountYuan')) {
          _requirePositiveAmount(selector['amountYuan'], 'selector.amountYuan');
        }
      },
    ),
    ChatToolDefinition(
      name: 'prepare_transaction_restore',
      description: '只匹配已经删除的交易并生成恢复计划。恢复始终需要计划卡确认。',
      readOnly: false,
      parameters: _object(
        {
          'selector': _transactionSelectorSchema(
            candidateReference: false,
            description: '定位已删除交易',
          ),
        },
        required: const ['selector'],
      ),
      extraValidation: (arguments) {
        final selector = arguments['selector'] as Map<String, dynamic>;
        _validateOptionalRange(selector);
        if (selector.containsKey('amountYuan')) {
          _requirePositiveAmount(selector['amountYuan'], 'selector.amountYuan');
        }
      },
    ),
    ChatToolDefinition(
      name: 'prepare_adjustment_transaction_create',
      description: '生成复式调整交易计划，不允许分录合计不为 0。',
      readOnly: false,
      parameters: _object(
        {
          'occurredAt': _date('交易日（YYYY-MM-DD），默认今天'),
          'description': _string(description: '备注', maxLength: 500),
          'entries': {
            'type': 'array',
            'description': '至少 2 项复式分录，每项账户 + 带符号金额，合计必须为 0',
            'minItems': 2,
            'items': _adjustmentEntrySchema(),
          },
        },
        required: const ['entries'],
      ),
      extraValidation: (arguments) {
        _validateOptionalRange(arguments);
        final entries = arguments['entries'];
        if (entries is! List || entries.length < 2) {
          throw const ToolProtocolException(
            '调整交易至少需要两个分录。',
            code: 'invalid_arguments',
          );
        }
        var total = BigInt.zero;
        for (final raw in entries) {
          final entry = raw as Map<String, dynamic>;
          _requireNonEmptyString(entry['accountName'], 'entries.accountName');
          final amount = _parseSignedYuanMinor(
            entry['amountYuan'],
            'entries.amountYuan',
          );
          if (amount == BigInt.zero) {
            throw const ToolProtocolException(
              '调整交易分录金额不能为 0。',
              code: 'invalid_arguments',
            );
          }
          total += amount;
        }
        if (total != BigInt.zero) {
          throw const ToolProtocolException(
            '调整交易不平衡：分录合计必须为 0。',
            code: 'invalid_arguments',
          );
        }
      },
    ),
    ChatToolDefinition(
      name: 'prepare_budget_create',
      description: '生成新增本地预算计划。分类与全部支出必须二选一。',
      readOnly: false,
      parameters: _object(
        {
          'amountYuan': _yuan('预算额度（元字符串，必须大于 0）'),
          'name': _string(description: '预算名称（可选）', maxLength: 40),
          'categoryName':
              _string(description: '支出分类名称，与 allExpenses 二选一', maxLength: 24),
          'allExpenses': _boolean('是否设为全部支出总预算，与 categoryName 二选一'),
        },
        required: const ['amountYuan'],
      ),
      extraValidation: (arguments) {
        _requirePositiveAmount(arguments['amountYuan'], 'amountYuan');
        _validateBudgetCategoryChoice(arguments);
      },
    ),
    ChatToolDefinition(
      name: 'prepare_budget_update',
      description: '生成修改本地预算计划。修改增量时使用 deltaYuan，由客户端计算新总额。',
      readOnly: false,
      parameters: _object(
        {
          'selector': _budgetSelectorSchema(),
          'patch': _object({
            'name': _string(description: '新的预算名称', maxLength: 40),
            'amountYuan': _yuan('新的预算额度（元字符串，必须大于 0）'),
            'deltaYuan': _yuan('预算增量（元字符串，必须大于 0）'),
            'increaseByYuan': _yuan('预算增量别名（元字符串，必须大于 0）'),
            'categoryName': _string(description: '新的支出分类名称', maxLength: 24),
            'allExpenses': _boolean('是否改为全部支出总预算'),
          }),
        },
        required: const ['selector', 'patch'],
      ),
      extraValidation: (arguments) {
        _validateBudgetSelector(arguments['selector'] as Map<String, dynamic>);
        final patch = arguments['patch'] as Map<String, dynamic>;
        _requireNonEmptyMap(patch, 'patch', '预算修改没有可执行字段。');
        final hasAbsolute = patch.containsKey('amountYuan');
        final hasDelta = patch.containsKey('deltaYuan') ||
            patch.containsKey('increaseByYuan');
        if (hasAbsolute && hasDelta) {
          throw const ToolProtocolException(
            '预算额度只能使用绝对值或增量之一。',
            code: 'invalid_arguments',
          );
        }
        if (hasAbsolute) {
          _requirePositiveAmount(patch['amountYuan'], 'patch.amountYuan');
        }
        if (hasDelta) {
          final rawDelta = patch['deltaYuan'] ?? patch['increaseByYuan'];
          _requirePositiveAmount(rawDelta, 'patch.deltaYuan');
        }
        if (patch.containsKey('categoryName') ||
            patch.containsKey('allExpenses')) {
          _validateBudgetCategoryChoice(patch);
        }
      },
    ),
    ChatToolDefinition(
      name: 'prepare_budget_delete',
      description: '生成删除本地预算计划。删除始终需要计划卡确认。',
      readOnly: false,
      parameters: _object(
        {
          'selector': _budgetSelectorSchema(),
        },
        required: const ['selector'],
      ),
      extraValidation: (arguments) {
        _validateBudgetSelector(arguments['selector'] as Map<String, dynamic>);
      },
    ),
    ChatToolDefinition(
      name: 'prepare_category_create',
      description: '生成新建分类计划。',
      readOnly: false,
      parameters: _object(
        {
          'name': _string(description: '新分类名称', maxLength: 24, minLength: 1),
          'type': _enum('分类类型', _expenseIncomeValues),
          'parentCategoryName':
              _string(description: '可选一级父分类名称', maxLength: 24),
        },
        required: const ['name', 'type'],
      ),
    ),
    ChatToolDefinition(
      name: 'prepare_category_update',
      description: '生成分类改名或调整层级计划。',
      readOnly: false,
      parameters: _object(
        {
          'selector': _categorySelectorSchema(),
          'patch': _object({
            'name': _string(description: '新的分类名称', maxLength: 24, minLength: 1),
            'parentCategoryName': _nullableString(
                description: '新父分类名称，null 表示设为一级', maxLength: 24),
            'makeRoot': _boolean('是否设为一级分类'),
          }),
        },
        required: const ['selector', 'patch'],
      ),
      extraValidation: (arguments) {
        _validateCategorySelector(
            arguments['selector'] as Map<String, dynamic>);
        _requireNonEmptyMap(
          arguments['patch'],
          'patch',
          '分类修改没有可执行字段。',
        );
        final patch = arguments['patch'] as Map<String, dynamic>;
        if (patch['parentCategoryName'] is String &&
            (patch['parentCategoryName'] as String).trim().isEmpty) {
          throw const ToolProtocolException(
            '父分类名称不能为空字符串，传 null 表示设为一级。',
            code: 'invalid_arguments',
          );
        }
      },
    ),
    ChatToolDefinition(
      name: 'prepare_category_delete',
      description: '生成删除分类计划；有引用时执行会拒绝。',
      readOnly: false,
      parameters: _object(
        {
          'selector': _categorySelectorSchema(),
        },
        required: const ['selector'],
      ),
      extraValidation: (arguments) {
        _validateCategorySelector(
            arguments['selector'] as Map<String, dynamic>);
      },
    ),
    ChatToolDefinition(
      name: 'prepare_category_merge',
      description: '生成把源分类合并到同类型目标分类的计划。',
      readOnly: false,
      parameters: _object(
        {
          'selector': _categorySelectorSchema(),
          'targetCategoryName':
              _string(description: '目标分类名称', maxLength: 24, minLength: 1),
        },
        required: const ['selector', 'targetCategoryName'],
      ),
      extraValidation: (arguments) {
        _validateCategorySelector(
            arguments['selector'] as Map<String, dynamic>);
      },
    ),
    ChatToolDefinition(
      name: 'prepare_account_create',
      description: '生成新建资产/负债账户计划。',
      readOnly: false,
      parameters: _object(
        {
          'name': _string(description: '账户名称', maxLength: 40, minLength: 1),
          'type': _enum('账户类型', _accountTypeValues),
        },
        required: const ['name', 'type'],
      ),
    ),
    ChatToolDefinition(
      name: 'prepare_account_update',
      description: '生成账户改名计划。',
      readOnly: false,
      parameters: _object(
        {
          'selector': _accountSelectorSchema(),
          'patch': _object(
            {
              'name':
                  _string(description: '新的账户名称', maxLength: 40, minLength: 1),
            },
            required: const ['name'],
          ),
        },
        required: const ['selector', 'patch'],
      ),
      extraValidation: (arguments) {
        _validateAccountSelector(arguments['selector'] as Map<String, dynamic>);
      },
    ),
    ChatToolDefinition(
      name: 'prepare_account_archive',
      description: '生成归档资产或负债账户的计划。',
      readOnly: false,
      parameters: _object(
        {
          'selector': _accountSelectorSchema(),
        },
        required: const ['selector'],
      ),
      extraValidation: (arguments) {
        _validateAccountSelector(arguments['selector'] as Map<String, dynamic>);
      },
    ),
    ChatToolDefinition(
      name: 'prepare_account_merge',
      description: '生成把源账户流水、预算和周期规则迁移到同类型目标账户并归档源账户的计划。',
      readOnly: false,
      parameters: _object(
        {
          'selector': _accountSelectorSchema(),
          'targetAccountName':
              _string(description: '目标账户名称', maxLength: 40, minLength: 1),
        },
        required: const ['selector', 'targetAccountName'],
      ),
      extraValidation: (arguments) {
        _validateAccountSelector(arguments['selector'] as Map<String, dynamic>);
      },
    ),
    ChatToolDefinition(
      name: 'prepare_recurring_rule_create',
      description: '生成新增周期记账规则计划。',
      readOnly: false,
      parameters: _object(
        {
          'name': _string(description: '周期记账名称（可选）', maxLength: 40),
          'amountYuan': _yuan('每期金额（元字符串，必须大于 0）'),
          'kind': _enum('周期记账类型', _expenseIncomeValues),
          'categoryName':
              _string(description: '分类名称', maxLength: 24, minLength: 1),
          'accountName':
              _string(description: '账户名称', maxLength: 40, minLength: 1),
          'dayOfMonth':
              _integer(description: '每月执行日（1-31）', minimum: 1, maximum: 31),
        },
        required: const [
          'amountYuan',
          'categoryName',
          'accountName',
          'dayOfMonth'
        ],
      ),
      extraValidation: (arguments) {
        _requirePositiveAmount(arguments['amountYuan'], 'amountYuan');
        final kind = _canonicalKind(arguments['kind']);
        if (kind != null && kind != 'expense' && kind != 'income') {
          throw const ToolProtocolException(
            '周期记账只支持支出或收入。',
            code: 'invalid_arguments',
          );
        }
      },
    ),
    ChatToolDefinition(
      name: 'prepare_recurring_rule_update',
      description: '生成修改周期记账规则计划；金额增量由客户端计算。',
      readOnly: false,
      parameters: _object(
        {
          'selector': _recurringSelectorSchema(),
          'patch': _object({
            'name': _string(description: '新的规则名称', maxLength: 40, minLength: 1),
            'amountYuan': _yuan('新的每期金额（元字符串，必须大于 0）'),
            'deltaYuan': _yuan('金额增量（元字符串，必须大于 0）'),
            'categoryName':
                _string(description: '新的分类名称', maxLength: 24, minLength: 1),
            'accountName':
                _string(description: '新的账户名称', maxLength: 40, minLength: 1),
            'dayOfMonth':
                _integer(description: '新的每月执行日（1-31）', minimum: 1, maximum: 31),
            'active': _boolean('是否启用'),
          }),
        },
        required: const ['selector', 'patch'],
      ),
      extraValidation: (arguments) {
        _validateRecurringSelector(
            arguments['selector'] as Map<String, dynamic>);
        final patch = arguments['patch'] as Map<String, dynamic>;
        _requireNonEmptyMap(
          patch,
          'patch',
          '周期记账修改没有可执行字段。',
        );
        if (patch.containsKey('amountYuan') && patch.containsKey('deltaYuan')) {
          throw const ToolProtocolException(
            '周期记账金额只能使用绝对值或增量之一。',
            code: 'invalid_arguments',
          );
        }
        if (patch.containsKey('amountYuan')) {
          _requirePositiveAmount(patch['amountYuan'], 'patch.amountYuan');
        }
        if (patch.containsKey('deltaYuan')) {
          _requirePositiveAmount(patch['deltaYuan'], 'patch.deltaYuan');
        }
      },
    ),
    ChatToolDefinition(
      name: 'prepare_recurring_rule_delete',
      description: '删除周期记账规则始终需要计划卡确认。',
      readOnly: false,
      parameters: _object(
        {
          'selector': _recurringSelectorSchema(),
        },
        required: const ['selector'],
      ),
      extraValidation: (arguments) {
        _validateRecurringSelector(
            arguments['selector'] as Map<String, dynamic>);
      },
    ),
    ChatToolDefinition(
      name: 'prepare_merchant_rule_create',
      description: '生成新增商户自动分类规则计划。',
      readOnly: false,
      parameters: _object(
        {
          'needles': _needlesSchema(),
          'categoryName':
              _string(description: '归入的分类名称', maxLength: 24, minLength: 1),
          'type': _enum('分类类型', _expenseIncomeValues),
        },
        required: const ['needles', 'categoryName'],
      ),
      extraValidation: (arguments) {
        _validateNeedles(arguments['needles'], 'needles');
      },
    ),
    ChatToolDefinition(
      name: 'prepare_merchant_rule_update',
      description: '生成修改商户规则计划。',
      readOnly: false,
      parameters: _object(
        {
          'selector': _merchantSelectorSchema(),
          'patch': _object({
            'needles': _needlesSchema(),
            'categoryName':
                _string(description: '新的分类名称', maxLength: 24, minLength: 1),
          }),
        },
        required: const ['selector', 'patch'],
      ),
      extraValidation: (arguments) {
        _validateMerchantSelector(
            arguments['selector'] as Map<String, dynamic>);
        final patch = arguments['patch'] as Map<String, dynamic>;
        _requireNonEmptyMap(
          patch,
          'patch',
          '商户规则修改没有可执行字段。',
        );
        if (patch.containsKey('needles')) {
          _validateNeedles(patch['needles'], 'patch.needles');
        }
      },
    ),
    ChatToolDefinition(
      name: 'prepare_merchant_rule_delete',
      description: '删除商户规则始终需要计划卡确认。',
      readOnly: false,
      parameters: _object(
        {
          'selector': _merchantSelectorSchema(),
        },
        required: const ['selector'],
      ),
      extraValidation: (arguments) {
        _validateMerchantSelector(
            arguments['selector'] as Map<String, dynamic>);
      },
    ),
    ChatToolDefinition(
      name: 'prepare_attachment_delete',
      description: '删除附件始终需要计划卡确认。',
      readOnly: false,
      parameters: _object(
        {
          'fileName':
              _string(description: '要删除的附件文件名', maxLength: 500, minLength: 1),
        },
        required: const ['fileName'],
      ),
    ),
    ChatToolDefinition(
      name: 'prepare_attachment_relink',
      description: '生成附件重新关联计划。',
      readOnly: false,
      parameters: _object(
        {
          'fileName':
              _string(description: '要重新关联的附件文件名', maxLength: 500, minLength: 1),
          'selector': _transactionSelectorSchema(description: '定位目标交易'),
        },
        required: const ['fileName', 'selector'],
      ),
      extraValidation: (arguments) {
        final selector = arguments['selector'] as Map<String, dynamic>;
        _validateOptionalRange(selector);
        if (selector.containsKey('amountYuan')) {
          _requirePositiveAmount(selector['amountYuan'], 'selector.amountYuan');
        }
      },
    ),
    ChatToolDefinition(
      name: 'memory_search',
      description: '返回允许注入当前请求的长期偏好，只包含展示文本。',
      readOnly: true,
      parameters: _object({
        'limit': _integer(description: '最多返回条数', minimum: 1, maximum: 50),
      }),
    ),
    ChatToolDefinition(
      name: 'memory_propose',
      description: '只创建待确认记忆候选，不会立即影响写入策略。',
      readOnly: false,
      parameters: _object(
        {
          'kind': _enum('记忆类型', _memoryKindValues),
          'key': _string(description: '记忆键', maxLength: 500, minLength: 1),
          'displayText':
              _string(description: '展示给用户的内容', maxLength: 500, minLength: 1),
          'value': {
            'type': 'object',
            'description': '结构化记忆值（JSON 对象）',
            'additionalProperties': true,
          },
          'scope': _enum('记忆范围', _memoryScopeValues),
          'confidence':
              _number(description: '置信度（0-1）', minimum: 0, maximum: 1),
        },
        required: const ['kind', 'key', 'displayText', 'value'],
      ),
    ),
    ChatToolDefinition(
      name: 'memory_list',
      description: '返回当前账本可见的记忆摘要。',
      readOnly: true,
      parameters: _object({
        'status': _enum('记忆状态', _memoryStatusValues),
        'limit': _integer(description: '最多返回条数', minimum: 1, maximum: 100),
      }),
    ),
  ];
}

void _validateOptionalRange(Map<String, dynamic> arguments) {
  final from = _parseDateStrict(arguments['from'], 'from');
  final to = _parseDateStrict(arguments['to'], 'to');
  if (from != null && to != null) {
    if (to.isBefore(from)) {
      throw const ToolProtocolException(
        '结束日期不能早于开始日期。',
        code: 'invalid_arguments',
      );
    }
    if (to.difference(from).inDays > 366) {
      throw const ToolProtocolException(
        '单次查询范围不能超过 366 天。',
        code: 'invalid_arguments',
      );
    }
  }
}

void _validateOptionalMonth(Object? raw, String field) {
  if (raw == null) return;
  if (raw is! String || !RegExp(_monthPattern).hasMatch(raw)) {
    throw ToolProtocolException(
      '$field 必须使用 YYYY-MM 格式。',
      code: 'invalid_arguments',
    );
  }
  final month = int.parse(raw.substring(5, 7));
  if (month < 1 || month > 12) {
    throw ToolProtocolException(
      '$field 不合法。',
      code: 'invalid_arguments',
    );
  }
}

DateTime? _parseDateStrict(Object? raw, String field) {
  if (raw == null) return null;
  if (raw is! String || !RegExp(_datePattern).hasMatch(raw)) {
    throw ToolProtocolException(
      '$field 必须使用 YYYY-MM-DD 格式。',
      code: 'invalid_arguments',
    );
  }
  final year = int.parse(raw.substring(0, 4));
  final month = int.parse(raw.substring(5, 7));
  final day = int.parse(raw.substring(8, 10));
  final parsed = DateTime(year, month, day);
  if (parsed.year != year || parsed.month != month || parsed.day != day) {
    throw ToolProtocolException(
      '$field 日期不合法。',
      code: 'invalid_arguments',
    );
  }
  return parsed;
}

void _validateFilters(Map<String, dynamic> arguments) {
  _validateOptionalRange(arguments);
  BigInt? min;
  BigInt? max;
  if (arguments.containsKey('minAmountYuan')) {
    min = _parseYuanMinor(
      arguments['minAmountYuan'],
      'minAmountYuan',
    );
  }
  if (arguments.containsKey('maxAmountYuan')) {
    max = _parseYuanMinor(
      arguments['maxAmountYuan'],
      'maxAmountYuan',
    );
  }
  if (min != null && max != null && min > max) {
    throw const ToolProtocolException(
      '最小金额不能大于最大金额。',
      code: 'invalid_arguments',
    );
  }
}

BigInt _parseYuanMinor(Object? raw, String field) {
  if (raw is! String) {
    throw ToolProtocolException(
      '$field 必须是金额字符串。',
      code: 'invalid_arguments',
    );
  }
  final match = RegExp(r'^(\d{1,12})(?:\.(\d{1,2}))?$').firstMatch(raw.trim());
  if (match == null) {
    throw ToolProtocolException(
      '$field 金额格式不正确。',
      code: 'invalid_arguments',
    );
  }
  final yuan = BigInt.parse(match.group(1)!);
  final cents = (match.group(2) ?? '').padRight(2, '0');
  return yuan * BigInt.from(100) + BigInt.parse(cents);
}

BigInt _parseSignedYuanMinor(Object? raw, String field) {
  if (raw is! String) {
    throw ToolProtocolException(
      '$field 必须是金额字符串。',
      code: 'invalid_arguments',
    );
  }
  final text = raw.trim();
  if (text.startsWith('-')) {
    return -_parseYuanMinor(text.substring(1), field);
  }
  if (text.startsWith('+')) {
    return _parseYuanMinor(text.substring(1), field);
  }
  return _parseYuanMinor(text, field);
}

void _requirePositiveAmount(Object? raw, String field) {
  final value = _parseYuanMinor(raw, field);
  if (value <= BigInt.zero) {
    throw ToolProtocolException(
      '$field 金额必须大于 0。',
      code: 'invalid_arguments',
    );
  }
}

void _requireNonEmptyString(Object? raw, String field) {
  if (raw is! String || raw.trim().isEmpty) {
    throw ToolProtocolException(
      '$field 不能为空。',
      code: 'invalid_arguments',
    );
  }
}

void _requireNonEmptyMap(
  Object? raw,
  String field,
  String message,
) {
  if (raw is! Map || raw.isEmpty) {
    throw ToolProtocolException(message, code: 'invalid_arguments');
  }
}

String? _presentString(Object? raw) {
  if (raw is String && raw.trim().isNotEmpty) return raw.trim();
  return null;
}

String? _canonicalKind(Object? raw) {
  if (raw == null) return null;
  final text = raw.toString().trim().toLowerCase();
  return switch (text) {
    '支出' => 'expense',
    '收入' => 'income',
    '转账' => 'transfer',
    '调整' => 'adjustment',
    _ => text,
  };
}

void _validateBudgetCategoryChoice(Map<String, dynamic> arguments) {
  final hasCategory = _presentString(arguments['categoryName']) != null;
  final allExpenses = arguments['allExpenses'] == true;
  if (hasCategory && allExpenses) {
    throw const ToolProtocolException(
      '不能同时指定分类和全部支出。',
      code: 'invalid_arguments',
    );
  }
  if (!hasCategory && !allExpenses) {
    throw const ToolProtocolException(
      '预算需要指定支出分类或全部支出。',
      code: 'invalid_arguments',
    );
  }
}

void _validateBudgetSelector(Map<String, dynamic> selector) {
  if (selector['allExpenses'] == true ||
      _presentString(selector['budgetName']) != null ||
      _presentString(selector['name']) != null ||
      _presentString(selector['categoryName']) != null) {
    return;
  }
  throw const ToolProtocolException(
    '请指定预算名称或分类。',
    code: 'invalid_arguments',
  );
}

void _validateCategorySelector(Map<String, dynamic> selector) {
  if (_presentString(selector['categoryName']) != null ||
      _presentString(selector['name']) != null) {
    return;
  }
  throw const ToolProtocolException(
    '请指定要操作或查询的分类。',
    code: 'invalid_arguments',
  );
}

void _validateAccountSelector(Map<String, dynamic> selector) {
  if (_presentString(selector['accountName']) != null ||
      _presentString(selector['name']) != null) {
    return;
  }
  throw const ToolProtocolException(
    '请指定要操作的账户。',
    code: 'invalid_arguments',
  );
}

void _validateRecurringSelector(Map<String, dynamic> selector) {
  if (_presentString(selector['ruleName']) != null ||
      _presentString(selector['name']) != null ||
      _presentString(selector['recurringRuleName']) != null) {
    return;
  }
  throw const ToolProtocolException(
    '请指定周期记账规则名称。',
    code: 'invalid_arguments',
  );
}

void _validateMerchantSelector(Map<String, dynamic> selector) {
  if (_presentString(selector['needle']) != null ||
      _presentString(selector['keyword']) != null ||
      _presentString(selector['ruleName']) != null ||
      _presentString(selector['name']) != null) {
    return;
  }
  throw const ToolProtocolException(
    '请指定要操作的商户规则关键词。',
    code: 'invalid_arguments',
  );
}

void _validateNeedles(Object? raw, String field) {
  final List<String> values;
  if (raw is List) {
    values = [
      for (final item in raw)
        if (item is String) item.trim(),
    ];
    if (values.any((item) => item.isEmpty)) {
      throw ToolProtocolException(
        '$field 不能包含空关键词。',
        code: 'invalid_arguments',
      );
    }
  } else if (raw is String) {
    values = [
      for (final item in raw.split(RegExp(r'[,，、;；]')))
        if (item.trim().isNotEmpty) item.trim(),
    ];
  } else {
    throw ToolProtocolException(
      '$field 必须是关键词字符串或数组。',
      code: 'invalid_arguments',
    );
  }
  final unique = <String>{};
  for (final value in values) {
    final key = value
        .toLowerCase()
        .replaceAll(RegExp(r'[\s_\-—·,，。.!！?？:：/\\()（）]'), '');
    if (key.isNotEmpty) unique.add(key);
  }
  if (unique.isEmpty) {
    throw ToolProtocolException(
      '$field 需要至少一个关键词。',
      code: 'invalid_arguments',
    );
  }
  if (unique.length > 20) {
    throw ToolProtocolException(
      '$field 关键词最多 20 个。',
      code: 'invalid_arguments',
    );
  }
}
