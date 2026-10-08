import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/palette.dart';
import '../../../data/models/app_info.dart';
import 'app_selector_view_model.dart';

/// 应用选择页：多选要走 VPN 的应用，支持搜索与全选。
/// 选择结果在下次启动 VPN 时生效。
class AppSelectorView extends StatelessWidget {
  const AppSelectorView({super.key});

  @override
  Widget build(BuildContext context) {
    final vm = context.watch<AppSelectorViewModel>();

    return Scaffold(
      backgroundColor: Colors.white,
      appBar: AppBar(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        title: const Text(
          '应用选择',
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
        ),
        actions: [
          if (vm.usePerApp && !vm.loading)
            TextButton(
              onPressed: vm.toggleAllFiltered,
              child: Text(vm.allFilteredSelected ? '取消全选' : '全选'),
            ),
        ],
      ),
      body: vm.loading
          ? const Center(child: CircularProgressIndicator())
          : vm.error != null
              ? Center(child: Text('加载失败: ${vm.error}'))
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _ModeRow(vm: vm),
                    if (vm.usePerApp) _SearchField(vm: vm),
                    Expanded(
                      child: vm.usePerApp
                          ? _AppList(vm: vm)
                          : const _AllAppsHint(),
                    ),
                  ],
                ),
    );
  }
}

class _ModeRow extends StatelessWidget {
  const _ModeRow({required this.vm});

  final AppSelectorViewModel vm;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
      child: Row(
        children: [
          const Expanded(
            child: Text(
              '仅限制选中的应用',
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: Palette.title,
              ),
            ),
          ),
          Switch(
            value: vm.usePerApp,
            activeColor: Palette.primary,
            onChanged: (enabled) {
              if (enabled) {
                vm.enablePerApp();
                return;
              }
              if (!vm.hasSelection) {
                vm.disablePerApp(clearSelection: false);
                return;
              }
              // 关闭模式会清空选择，先确认
              showDialog<void>(
                context: context,
                builder: (ctx) => AlertDialog(
                  title: const Text('确认清除'),
                  content: Text('关闭应用选择将清除已选的 ${vm.selectedCount} 个应用，是否继续？'),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(ctx),
                      child: const Text('取消'),
                    ),
                    TextButton(
                      onPressed: () {
                        Navigator.pop(ctx);
                        vm.disablePerApp(clearSelection: true);
                      },
                      child: const Text('清除'),
                    ),
                  ],
                ),
              );
            },
          ),
        ],
      ),
    );
  }
}

class _SearchField extends StatelessWidget {
  const _SearchField({required this.vm});

  final AppSelectorViewModel vm;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      child: TextField(
        onChanged: vm.setQuery,
        decoration: InputDecoration(
          isDense: true,
          hintText: '搜索应用',
          prefixIcon: const Icon(Icons.search, size: 20),
          filled: true,
          fillColor: Palette.card,
          contentPadding: const EdgeInsets.symmetric(vertical: 12),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: BorderSide.none,
          ),
        ),
      ),
    );
  }
}

class _AppList extends StatelessWidget {
  const _AppList({required this.vm});

  final AppSelectorViewModel vm;

  @override
  Widget build(BuildContext context) {
    final apps = vm.filteredApps;
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(8, 0, 8, 16),
      itemCount: apps.length + 1,
      itemBuilder: (context, index) {
        if (index == 0) {
          return Padding(
            padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
            child: Text(
              '已选择 ${vm.selectedCount} 个应用',
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: Palette.primary,
              ),
            ),
          );
        }
        final app = apps[index - 1];
        return _AppRow(
          app: app,
          selected: vm.isSelected(app.packageName),
          onTap: () => vm.toggleApp(app.packageName),
        );
      },
    );
  }
}

class _AppRow extends StatelessWidget {
  const _AppRow({
    required this.app,
    required this.selected,
    required this.onTap,
  });

  final AppInfo app;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
        child: Row(
          children: [
            Checkbox(
              value: selected,
              onChanged: (_) => onTap(),
              activeColor: Palette.primary,
              visualDensity: VisualDensity.compact,
            ),
            const SizedBox(width: 4),
            _AppAvatar(name: app.appName, seed: app.packageName),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    app.appName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w500,
                      color: Palette.title,
                    ),
                  ),
                  const SizedBox(height: 1),
                  Text(
                    app.packageName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 11, color: Palette.muted),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 首字母圆形头像，底色由包名稳定映射得到。
class _AppAvatar extends StatelessWidget {
  const _AppAvatar({required this.name, required this.seed});

  final String name;
  final String seed;

  @override
  Widget build(BuildContext context) {
    final letter = name.runes.isEmpty
        ? '?'
        : String.fromCharCode(name.runes.first).toUpperCase();
    final color = Palette
        .avatarColors[seed.hashCode.abs() % Palette.avatarColors.length];
    return Container(
      width: 36,
      height: 36,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
      child: Text(
        letter,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 15,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

class _AllAppsHint extends StatelessWidget {
  const _AllAppsHint();

  @override
  Widget build(BuildContext context) {
    return const Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '当前模式：全部应用',
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w700,
              color: Palette.title,
            ),
          ),
          SizedBox(height: 4),
          Text(
            '所有应用的网络都将被限制',
            style: TextStyle(fontSize: 13, color: Palette.muted),
          ),
        ],
      ),
    );
  }
}
