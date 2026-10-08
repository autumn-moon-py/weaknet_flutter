import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../../core/palette.dart';
import '../../../data/models/enums.dart';
import '../../../data/models/network_condition.dart';
import '../../../data/models/network_profile.dart';
import '../../core/widgets/segmented_row.dart';
import 'custom_config_edit_view_model.dart';

/// 自定义配置编辑页：全参数表单。返回 true 表示数据已变更。
class CustomConfigEditView extends StatefulWidget {
  const CustomConfigEditView({super.key, this.initial});

  final NetworkProfile? initial;

  @override
  State<CustomConfigEditView> createState() => _CustomConfigEditViewState();
}

class _CustomConfigEditViewState extends State<CustomConfigEditView> {
  final _formKey = GlobalKey<FormState>();

  late final TextEditingController _name;
  late final TextEditingController _desc;
  late final TextEditingController _delay;
  late final TextEditingController _jitter;
  late final TextEditingController _loss;
  late final TextEditingController _duplicate;
  late final TextEditingController _reorder;
  late final TextEditingController _tamper;
  late final TextEditingController _upload;
  late final TextEditingController _download;
  late final TextEditingController _disconnectInterval;
  late final TextEditingController _disconnectDuration;
  late final TextEditingController _hijackIp;

  late bool _disconnectEnabled;
  late DnsFaultType _dnsFault;

  bool get _isEditing => widget.initial != null;

  @override
  void initState() {
    super.initState();
    final c = widget.initial?.condition ?? NetworkCondition.none;
    _name = TextEditingController(text: widget.initial?.name ?? '');
    _desc = TextEditingController(text: widget.initial?.description ?? '');
    _delay = TextEditingController(text: _text(c.delayMs));
    _jitter = TextEditingController(text: _text(c.jitterMs));
    _loss = TextEditingController(text: _text(c.packetLossPercent));
    _duplicate = TextEditingController(text: _text(c.duplicatePercent));
    _reorder = TextEditingController(text: _text(c.reorderBufferSize));
    _tamper = TextEditingController(text: _text(c.tamperPercent));
    _upload = TextEditingController(text: _text(c.uploadSpeedKbps));
    _download = TextEditingController(text: _text(c.downloadSpeedKbps));
    _disconnectInterval =
        TextEditingController(text: _text(c.disconnectIntervalMs));
    _disconnectDuration =
        TextEditingController(text: _text(c.disconnectDurationMs));
    _hijackIp = TextEditingController(text: c.dnsHijackIp);
    _disconnectEnabled = c.disconnectEnabled;
    _dnsFault = c.dnsFaultType;
  }

  @override
  void dispose() {
    for (final c in [
      _name,
      _desc,
      _delay,
      _jitter,
      _loss,
      _duplicate,
      _reorder,
      _tamper,
      _upload,
      _download,
      _disconnectInterval,
      _disconnectDuration,
      _hijackIp,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  static String _text(int value) => value == 0 ? '' : '$value';

  int _int(TextEditingController c) => int.tryParse(c.text.trim()) ?? 0;

  String? _validateNumber(String? value, int min, int max) {
    final text = value?.trim() ?? '';
    if (text.isEmpty) return null; // 留空按 0 处理
    final n = int.tryParse(text);
    if (n == null) return '请输入数字';
    if (n < min || n > max) return '范围 $min~$max';
    return null;
  }

  String? _validateHijackIp(String? value) {
    if (_dnsFault != DnsFaultType.hijack) return null;
    final text = value?.trim() ?? '';
    final ok = RegExp(r'^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$')
        .firstMatch(text);
    if (ok == null) return '请输入合法 IPv4';
    for (var i = 1; i <= 4; i++) {
      final part = int.parse(ok.group(i)!);
      if (part > 255) return '每段需在 0~255';
    }
    return null;
  }

  Future<void> _save() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;

    final condition = NetworkCondition(
      delayMs: _int(_delay),
      jitterMs: _int(_jitter),
      packetLossPercent: _int(_loss),
      uploadSpeedKbps: _int(_upload),
      downloadSpeedKbps: _int(_download),
      duplicatePercent: _int(_duplicate),
      reorderBufferSize: _int(_reorder),
      tamperPercent: _int(_tamper),
      disconnectEnabled: _disconnectEnabled,
      disconnectIntervalMs: _int(_disconnectInterval) == 0
          ? 30000
          : _int(_disconnectInterval),
      disconnectDurationMs: _int(_disconnectDuration) == 0
          ? 2000
          : _int(_disconnectDuration),
      dnsFaultType: _dnsFault,
      dnsHijackIp: _hijackIp.text.trim().isEmpty
          ? '1.2.3.4'
          : _hijackIp.text.trim(),
    );

    final initial = widget.initial;
    final profile = initial == null
        ? NetworkProfile(
            id: 'custom_${DateTime.now().microsecondsSinceEpoch}',
            name: _name.text.trim(),
            description: _desc.text.trim(),
            condition: condition,
          )
        : initial.copyWith(
            name: _name.text.trim(),
            description: _desc.text.trim(),
            condition: condition,
          );

    if (!mounted) return;
    await context.read<CustomConfigEditViewModel>().save(profile);
    if (mounted) Navigator.pop(context, true);
  }

  Future<void> _delete() async {
    final initial = widget.initial;
    if (initial == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('删除配置'),
        content: Text('确定删除「${initial.name}」？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await context.read<CustomConfigEditViewModel>().delete(initial.id);
    if (mounted) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    final saving = context.watch<CustomConfigEditViewModel>().saving;

    return Scaffold(
      backgroundColor: Colors.white,
      appBar: AppBar(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        title: Text(
          _isEditing ? '编辑配置' : '新建配置',
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
        ),
        actions: [
          if (_isEditing)
            IconButton(
              onPressed: saving ? null : _delete,
              icon: const Icon(Icons.delete_outline, color: Palette.red),
              tooltip: '删除',
            ),
          TextButton(
            onPressed: saving ? null : _save,
            child: const Text(
              '保存',
              style: TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          children: [
            TextFormField(
              controller: _name,
              decoration: const InputDecoration(
                labelText: '配置名称',
                hintText: '例如：弱网压测',
              ),
              validator: (v) =>
                  (v == null || v.trim().isEmpty) ? '请填写配置名称' : null,
            ),
            const SizedBox(height: 8),
            TextFormField(
              controller: _desc,
              decoration: const InputDecoration(labelText: '描述（可选）'),
            ),
            const _Section('延迟'),
            _NumField(controller: _delay, label: '延迟', suffix: 'ms'),
            _NumField(controller: _jitter, label: '抖动', suffix: 'ms'),
            const _Section('丢包与损坏'),
            _NumField(
              controller: _loss,
              label: '丢包率',
              suffix: '%',
              validator: (v) => _validateNumber(v, 0, 100),
            ),
            _NumField(
              controller: _duplicate,
              label: '数据重复',
              suffix: '%',
              validator: (v) => _validateNumber(v, 0, 100),
            ),
            _NumField(
              controller: _reorder,
              label: '乱序强度',
              suffix: '0~20',
              validator: (v) => _validateNumber(v, 0, 20),
            ),
            _NumField(
              controller: _tamper,
              label: '数据篡改',
              suffix: '%',
              validator: (v) => _validateNumber(v, 0, 100),
            ),
            const _Section('限速（0 表示不限）'),
            _NumField(controller: _upload, label: '上传', suffix: 'kbps'),
            _NumField(controller: _download, label: '下载', suffix: 'kbps'),
            const _Section('网络闪断'),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('启用闪断', style: TextStyle(fontSize: 14)),
              value: _disconnectEnabled,
              activeColor: Palette.primary,
              onChanged: (v) => setState(() => _disconnectEnabled = v),
            ),
            _NumField(
              controller: _disconnectInterval,
              label: '闪断周期',
              suffix: 'ms',
              enabled: _disconnectEnabled,
            ),
            _NumField(
              controller: _disconnectDuration,
              label: '断开时长',
              suffix: 'ms',
              enabled: _disconnectEnabled,
              helper: '需小于闪断周期',
            ),
            const _Section('DNS 故障'),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: SegmentedRow<DnsFaultType>(
                label: '故障类型',
                labelWidth: 84,
                options: [
                  for (final t in DnsFaultType.values)
                    SegmentedOption<DnsFaultType>(t, t.label),
                ],
                selected: _dnsFault,
                onChanged: (v) => setState(() => _dnsFault = v),
              ),
            ),
            _NumField(
              controller: _hijackIp,
              label: '劫持目标 IP',
              enabled: _dnsFault == DnsFaultType.hijack,
              keyboardType: TextInputType.text,
              digitsOnly: false,
              validator: _validateHijackIp,
            ),
          ],
        ),
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section(this.title);

  final String title;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(0, 20, 0, 6),
      child: Text(
        title,
        style: const TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w700,
          color: Palette.title,
        ),
      ),
    );
  }
}

class _NumField extends StatelessWidget {
  const _NumField({
    required this.controller,
    required this.label,
    this.suffix,
    this.enabled = true,
    this.helper,
    this.validator,
    this.keyboardType = TextInputType.number,
    this.digitsOnly = true,
  });

  final TextEditingController controller;
  final String label;
  final String? suffix;
  final bool enabled;
  final String? helper;
  final String? Function(String?)? validator;
  final TextInputType keyboardType;
  final bool digitsOnly;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: TextFormField(
        controller: controller,
        enabled: enabled,
        keyboardType: keyboardType,
        inputFormatters:
            digitsOnly ? [FilteringTextInputFormatter.digitsOnly] : null,
        decoration: InputDecoration(
          labelText: label,
          suffixText: suffix,
          helperText: helper,
          isDense: true,
        ),
        validator: validator,
      ),
    );
  }
}
