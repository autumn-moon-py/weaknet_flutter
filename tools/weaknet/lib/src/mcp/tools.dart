import '../session.dart';

/// 一个 MCP 工具的定义与执行体。
class McpTool {
  McpTool({
    required this.name,
    required this.description,
    required this.inputSchema,
    required this.handler,
  });

  final String name;
  final String description;
  final Map<String, dynamic> inputSchema;
  final Future<Object?> Function(Map<String, dynamic> args, WeakNetSession session)
      handler;

  Map<String, dynamic> toJson() => {
        'name': name,
        'description': description,
        'inputSchema': inputSchema,
      };
}

/// WeakNet 暴露给 AI 的全部工具。
List<McpTool> buildTools() => [
      McpTool(
        name: 'weaknet_status',
        description: '读取弱网模拟器的运行状态：是否运行、是否暂停、当前生效的预设/档位、'
            '延迟与丢包模型、应用过滤模式、实时上下行速率与会话数。'
            '任何操作前后都建议先调用它确认状态。',
        inputSchema: _object(const {}),
        handler: (args, session) => session.status(),
      ),
      McpTool(
        name: 'weaknet_list_presets',
        description: '列出全部内置预设。group=general 为通用弱网场景，'
            'group=monitor 为视频监控 P2P 专项阶梯（按轴递进，用于压测定位）。'
            '返回每项的 id / 编号 code / 名称 / 参数明细。',
        inputSchema: _object({
          'group': _string('可选，general 或 monitor；不传返回全部'),
        }),
        handler: (args, session) =>
            session.presets(group: args['group'] as String?),
      ),
      McpTool(
        name: 'weaknet_ladder_info',
        description: '查看视频监控专项阶梯：当前所在档位、序号、总档数，以及全部档位的'
            '编号、名称、所属轴与预期现象。做阶梯压测前先用它了解档位。',
        inputSchema: _object(const {}),
        handler: (args, session) => session.ladder(),
      ),
      McpTool(
        name: 'weaknet_start',
        description: '启动弱网模拟。可用 code 指定阶梯编号（如 A3）、id 指定预设 id、'
            '或 name 指定预设名/自定义配置名（如「3G」「地铁」）。'
            '若已在运行，会原地重启隧道使新配置生效。'
            '返回 409 表示设备还没授予 VPN 权限，需要在设备上手动点一次「开始」。',
        inputSchema: _object({
          'code': _string('阶梯编号，如 A3 / F2'),
          'id': _string('预设 id'),
          'name': _string('预设名或自定义配置名，如 3G、地铁'),
        }),
        handler: (args, session) => session.start(
          code: args['code'] as String?,
          id: args['id'] as String?,
          name: args['name'] as String?,
        ),
      ),
      McpTool(
        name: 'weaknet_stop',
        description: '停止弱网模拟，恢复真实网络。',
        inputSchema: _object(const {}),
        handler: (args, session) => session.stop(),
      ),
      McpTool(
        name: 'weaknet_pause',
        description: '暂停或继续全部流量。暂停时所有数据包被丢弃，等价于网络完全中断，'
            '用于验证客户端的超时与重连行为。',
        inputSchema: _object({
          'paused': _boolean('true 暂停，false 继续；默认 true'),
        }),
        handler: (args, session) =>
            session.pause(args['paused'] as bool? ?? true),
      ),
      McpTool(
        name: 'weaknet_ladder_next',
        description: '切到阶梯的下一档并使其生效（运行中会重新建立隧道）。'
            '走到末尾会回到第一档。适合逐档推进观察。'
            '若要一次走完一整条轴，请用 weaknet_ladder_sweep，效率更高。',
        inputSchema: _object({
          'currentId': _string('可选，当前档位 id；不传则用当前生效的配置'),
        }),
        handler: (args, session) =>
            session.next(currentId: args['currentId'] as String?),
      ),
      McpTool(
        name: 'weaknet_ladder_select',
        description: '直接切到指定阶梯档位并使其生效（运行中会原地重启隧道）。'
            '例如 code=A3 表示随机丢包 20%。',
        inputSchema: _object(
          {'code': _string('阶梯编号，如 A1 / B2 / G1')},
          required: ['code'],
        ),
        handler: (args, session) => session.goto('${args['code']}'),
      ),
      McpTool(
        name: 'weaknet_set_model',
        description: '设置延迟分布模型与丢包分布模型，在下次建立隧道时生效。'
            'delayModel: uniform（均匀）/ gaussian（高斯）/ longTail（长尾）；'
            'lossModel: random（随机丢包）/ burst（突发丢包，对视频流更致命）。'
            '注意：阶梯档位若自带模型覆盖，会以档位为准。',
        inputSchema: _object({
          'delayModel': _string('uniform / gaussian / longTail'),
          'lossModel': _string('random / burst'),
        }),
        handler: (args, session) => session.setModel(
          delay: args['delayModel'] as String?,
          loss: args['lossModel'] as String?,
        ),
      ),
      McpTool(
        name: 'weaknet_list_apps',
        description: '列出设备上可启动的应用及其包名，并标出当前被限制的应用。'
            '用于查询包名，再配合 weaknet_set_app_filter 只限制目标 App。',
        inputSchema: _object({
          'query': _string('可选，按应用名或包名模糊过滤'),
        }),
        handler: (args, session) =>
            session.apps(query: args['query'] as String?),
      ),
      McpTool(
        name: 'weaknet_set_app_filter',
        description: '设置哪些应用的流量走弱网。mode=all 表示不限应用（全部走弱网），'
            'mode=only 配合 packages 表示只限制这些 App，其余 App 不受影响——'
            '测试被测 App 时推荐用 only，避免干扰设备自身。',
        inputSchema: _object(
          {
            'mode': _string('all 或 only'),
            'packages': _array('mode=only 时的包名列表'),
          },
          required: ['mode'],
        ),
        handler: (args, session) {
          final packages = (args['packages'] as List<dynamic>?)
              ?.map((e) => '$e')
              .toList();
          return session.setApps(
            mode: args['mode'] as String? ?? 'only',
            packages: packages,
          );
        },
      ),
      McpTool(
        name: 'weaknet_sample_stats',
        description: '在一段时间内持续采样实时统计，返回平均值与峰值（上下行速率、'
            'TCP/UDP 会话数）以及窗口内的收发字节增量。用于对当前网络配置做定量评估，'
            '比反复调用 weaknet_status 更准确、更省调用次数。',
        inputSchema: _object(
          {
            'seconds': _number('采样时长（秒）'),
            'intervalMs': _integer('采样间隔（毫秒），默认 1000'),
          },
          required: ['seconds'],
        ),
        handler: (args, session) => session.sample(
          seconds: _double(args['seconds'], 'seconds'),
          intervalMs: _int(args['intervalMs'], 1000),
        ),
      ),
      McpTool(
        name: 'weaknet_ladder_sweep',
        description: '阶梯压测：把某条轴上的所有档位依次切过去，每档稳定一段时间后采样，'
            '返回每档的汇总数据。这是做弱网阶梯定位最省事的方式——'
            '用它替代「循环调用 next + 反复轮询 status」。'
            'axis 取 A~G：A 随机丢包阶梯、B 突发丢包阶梯、C 延迟+抖动阶梯、'
            'D 下行带宽阶梯、E 上行带宽阶梯、F 闪断阶梯、G 极限组合。',
        inputSchema: _object(
          {
            'axis': _string('轴编号 A~G'),
            'dwellSeconds': _number('每档停留采样秒数'),
            'settleSeconds': _number('切换档位后先稳定几秒再采样，默认 3'),
            'intervalMs': _integer('采样间隔（毫秒），默认 1000'),
          },
          required: ['axis', 'dwellSeconds'],
        ),
        handler: (args, session) => session.sweep(
          axis: '${args['axis']}',
          dwellSeconds: _double(args['dwellSeconds'], 'dwellSeconds'),
          settleSeconds: _double(args['settleSeconds'], 'settleSeconds'),
          intervalMs: _int(args['intervalMs'], 1000),
        ),
      ),
    ];

Map<String, dynamic> _object(
  Map<String, dynamic> properties, {
  List<String> required = const [],
}) =>
    {
      'type': 'object',
      'properties': properties,
      if (required.isNotEmpty) 'required': required,
      'additionalProperties': false,
    };

Map<String, dynamic> _string(String description) =>
    {'type': 'string', 'description': description};

Map<String, dynamic> _number(String description) =>
    {'type': 'number', 'description': description, 'minimum': 1};

Map<String, dynamic> _integer(String description) =>
    {'type': 'integer', 'description': description, 'minimum': 100};

Map<String, dynamic> _boolean(String description) =>
    {'type': 'boolean', 'description': description};

Map<String, dynamic> _array(String description) => {
      'type': 'array',
      'description': description,
      'items': {'type': 'string'},
    };

double _double(Object? value, String field) {
  if (value is num) return value.toDouble();
  final parsed = double.tryParse('$value');
  if (parsed == null || parsed <= 0) {
    throw ArgumentError('$field 必须是正数，收到: $value');
  }
  return parsed;
}

int _int(Object? value, int fallback) {
  if (value is num) return value.toInt();
  return int.tryParse('$value') ?? fallback;
}
