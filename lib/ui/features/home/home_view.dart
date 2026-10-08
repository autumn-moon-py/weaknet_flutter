import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/palette.dart';
import '../../../data/models/enums.dart';
import '../../../data/models/network_profile.dart';
import '../../../data/repositories/profile_repository.dart';
import '../../../data/repositories/vpn_repository.dart';
import '../../core/widgets/segmented_row.dart';
import '../app_selector/app_selector_view.dart';
import '../app_selector/app_selector_view_model.dart';
import '../custom_config/custom_config_edit_view.dart';
import '../custom_config/custom_config_edit_view_model.dart';
import '../custom_config/custom_config_view.dart';
import 'home_view_model.dart';
import 'widgets/entry_row.dart';
import 'widgets/preset_card.dart';
import 'widgets/start_button.dart';
import 'widgets/stats_strip.dart';
import 'widgets/tab_row.dart';

/// 主页：通用预设 + 视频监控专项阶梯 + 模型选择 + 应用过滤 + 悬浮窗 + 实时监控。
class HomeView extends StatefulWidget {
  const HomeView({super.key});

  @override
  State<HomeView> createState() => _HomeViewState();
}

class _HomeViewState extends State<HomeView> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed || !mounted) return;
    // 从系统设置授予悬浮窗权限后回来，刷新一下授权状态
    context.read<HomeViewModel>().refreshOverlayPermission();
  }

  @override
  Widget build(BuildContext context) {
    final vm = context.watch<HomeViewModel>();

    if (vm.loading) {
      return const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      );
    }
    if (vm.error != null) {
      return Scaffold(body: Center(child: Text('加载失败: ${vm.error}')));
    }

    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SizedBox(height: 10),
            StatsStrip(stats: vm.stats),
            TabRow(
              labels: const ['场景预设', '自定义配置'],
              index: vm.tab,
              onChanged: vm.selectTab,
            ),
            // 按应用过滤依赖 IP 包的 App 归属，iOS 的 packet tunnel 取不到，按能力隐藏
            if (vm.capabilities.appFilter)
              EntryRow(
                icon: Icons.apps,
                label: '应用过滤',
                valueText: vm.selectedAppCount == 0
                    ? '全部应用'
                    : '已选 ${vm.selectedAppCount} 个应用',
                onTap: () => _openAppSelector(),
              ),
            // 悬浮窗仅平台支持且未授权时出现，授权后即视为开启并隐藏；iOS 无此能力
            if (vm.capabilities.overlay && !vm.overlayPermissionGranted)
              EntryRow(
                icon: Icons.picture_in_picture_alt_outlined,
                label: '悬浮窗',
                valueText: '去授权',
                onTap: () => _requestOverlayPermission(vm),
              ),
            Expanded(
              child: vm.tab == 0
                  ? _PresetTab(vm: vm, onStepLadder: () => _stepLadder(vm))
                  : CustomConfigView(
                      profiles: vm.customProfiles,
                      selectedId: vm.selectedCustomId,
                      onSelect: vm.selectCustom,
                      onCreate: () => _openCustomEdit(),
                      onEdit: (profile) => _openCustomEdit(initial: profile),
                    ),
            ),
          ],
        ),
      ),
      bottomNavigationBar: StartButton(
        running: vm.isRunning,
        busy: vm.busy,
        enabled: vm.canStart,
        onPressed: () => _toggleVpn(vm),
      ),
    );
  }

  void _snack(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _toggleVpn(HomeViewModel vm) async {
    final message = await vm.toggleVpn();
    if (message != null && mounted) _snack(message);
  }

  Future<void> _stepLadder(HomeViewModel vm) async {
    final message = await vm.stepLadder();
    if (message != null && mounted) _snack(message);
  }

  Future<void> _requestOverlayPermission(HomeViewModel vm) async {
    final message = await vm.requestOverlayPermission();
    if (message != null && mounted) _snack(message);
  }

  Future<void> _openAppSelector() async {
    final vpn = context.read<VpnRepository>();
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ChangeNotifierProvider(
          create: (_) => AppSelectorViewModel(vpn: vpn)..load(),
          child: const AppSelectorView(),
        ),
      ),
    );
    if (mounted) {
      await context.read<HomeViewModel>().refreshSelectedApps();
    }
  }

  Future<void> _openCustomEdit({NetworkProfile? initial}) async {
    final profiles = context.read<ProfileRepository>();
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => ChangeNotifierProvider(
          create: (_) => CustomConfigEditViewModel(profiles: profiles),
          child: CustomConfigEditView(initial: initial),
        ),
      ),
    );
    if (changed == true && mounted) {
      context.read<HomeViewModel>().reloadCustomProfiles();
    }
  }
}

class _PresetTab extends StatelessWidget {
  const _PresetTab({required this.vm, required this.onStepLadder});

  final HomeViewModel vm;
  final VoidCallback onStepLadder;

  @override
  Widget build(BuildContext context) {
    final locked = vm.isRunning;
    final axes = _groupByAxis(vm.monitorPresets);
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
      children: [
        SegmentedRow<DelayModel>(
          label: '延迟模型',
          options: [
            for (final m in DelayModel.values)
              SegmentedOption<DelayModel>(m, m.label),
          ],
          selected: vm.delayModel,
          enabled: !locked,
          onChanged: vm.setDelayModel,
        ),
        const SizedBox(height: 12),
        SegmentedRow<LossModel>(
          label: '丢包模型',
          options: [
            for (final m in LossModel.values)
              SegmentedOption<LossModel>(m, m.label),
          ],
          selected: vm.lossModel,
          enabled: !locked,
          onChanged: vm.setLossModel,
        ),
        const SizedBox(height: 20),
        const _SectionLabel('选择弱网场景'),
        const SizedBox(height: 10),
        GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          itemCount: vm.generalPresets.length,
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 2,
            crossAxisSpacing: 10,
            mainAxisSpacing: 10,
            childAspectRatio: 1.95,
          ),
          itemBuilder: (context, index) {
            final preset = vm.generalPresets[index];
            return PresetCard(
              title: preset.name,
              subtitle: preset.description,
              selected: preset.id == vm.selectedPresetId,
              enabled: !locked,
              onTap: () => vm.selectPreset(preset.id),
            );
          },
        ),
        const SizedBox(height: 26),
        _MonitorHeader(
          code: vm.currentLadderCode,
          onStep: onStepLadder,
        ),
        const SizedBox(height: 10),
        for (final axis in axes) ...[
          Padding(
            padding: const EdgeInsets.only(top: 10, bottom: 6),
            child: Text(
              axis.label,
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: Palette.muted,
              ),
            ),
          ),
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: axis.items.length,
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 2,
              crossAxisSpacing: 10,
              mainAxisSpacing: 10,
              childAspectRatio: 1.95,
            ),
            itemBuilder: (context, index) {
              final preset = axis.items[index];
              return PresetCard(
                // 标题只留档位编号，名称与预期现象一并放副标题
                title: preset.code,
                subtitle: '${preset.name} · ${preset.description}',
                selected: preset.id == vm.selectedPresetId,
                enabled: !locked,
                onTap: () => vm.selectPreset(preset.id),
              );
            },
          ),
        ],
      ],
    );
  }

  static List<_Axis> _groupByAxis(List<NetworkProfile> presets) {
    final axes = <_Axis>[];
    for (final preset in presets) {
      if (axes.isEmpty || axes.last.label != preset.axis) {
        axes.add(_Axis(preset.axis, <NetworkProfile>[]));
      }
      axes.last.items.add(preset);
    }
    return axes;
  }
}

class _Axis {
  _Axis(this.label, this.items);

  final String label;
  final List<NetworkProfile> items;
}

/// 专项阶梯的标题行：显示当前档位 + 「下一档」步进按钮。
class _MonitorHeader extends StatelessWidget {
  const _MonitorHeader({required this.code, required this.onStep});

  final String code;
  final VoidCallback onStep;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        const Text(
          '视频监控专项（阶梯）',
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w700,
            color: Palette.title,
          ),
        ),
        if (code.isNotEmpty) ...[
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            decoration: BoxDecoration(
              color: Palette.cardSelected,
              borderRadius: BorderRadius.circular(6),
            ),
            child: Text(
              '当前 $code',
              style: const TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: Palette.primary,
              ),
            ),
          ),
        ],
        const Spacer(),
        TextButton(
          onPressed: onStep,
          style: TextButton.styleFrom(
            visualDensity: VisualDensity.compact,
            padding: const EdgeInsets.symmetric(horizontal: 8),
          ),
          child: const Text('下一档', style: TextStyle(fontSize: 13)),
        ),
      ],
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: const TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w600,
        color: Palette.title,
      ),
    );
  }
}
