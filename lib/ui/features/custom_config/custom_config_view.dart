import 'package:flutter/material.dart';

import '../../../core/format.dart';
import '../../../core/palette.dart';
import '../../../data/models/network_profile.dart';

/// 自定义配置标签页：新建入口 + 配置列表。纯展示，数据与回调由外部注入。
class CustomConfigView extends StatelessWidget {
  const CustomConfigView({
    super.key,
    required this.profiles,
    required this.selectedId,
    required this.onSelect,
    required this.onCreate,
    required this.onEdit,
  });

  final List<NetworkProfile> profiles;
  final String? selectedId;
  final ValueChanged<String> onSelect;
  final VoidCallback onCreate;
  final ValueChanged<NetworkProfile> onEdit;

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
      children: [
        _CreateButton(onTap: onCreate),
        const SizedBox(height: 10),
        if (profiles.isEmpty)
          const _EmptyHint()
        else
          for (final profile in profiles)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: _ProfileTile(
                profile: profile,
                selected: profile.id == selectedId,
                onTap: () => onSelect(profile.id),
                onEdit: () => onEdit(profile),
              ),
            ),
      ],
    );
  }
}

class _CreateButton extends StatelessWidget {
  const _CreateButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        height: 42,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: Palette.cardSelected,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: Palette.primary),
        ),
        child: const Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.add, size: 18, color: Palette.primary),
            SizedBox(width: 6),
            Text(
              '新建配置',
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: Palette.primary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ProfileTile extends StatelessWidget {
  const _ProfileTile({
    required this.profile,
    required this.selected,
    required this.onTap,
    required this.onEdit,
  });

  final NetworkProfile profile;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback onEdit;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        padding: const EdgeInsets.fromLTRB(14, 12, 6, 12),
        decoration: BoxDecoration(
          color: selected ? Palette.cardSelected : Palette.card,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: selected ? Palette.primary : Colors.transparent,
          ),
        ),
        child: Row(
          children: [
            Icon(
              selected
                  ? Icons.radio_button_checked
                  : Icons.radio_button_unchecked,
              size: 18,
              color: selected ? Palette.primary : Palette.muted,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    profile.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: Palette.title,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    profile.description.isNotEmpty
                        ? profile.description
                        : conditionSummary(profile.condition),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 11.5,
                      height: 1.35,
                      color: Palette.muted,
                    ),
                  ),
                ],
              ),
            ),
            IconButton(
              onPressed: onEdit,
              icon: const Icon(Icons.edit_outlined, size: 18),
              color: Palette.muted,
              tooltip: '编辑',
              visualDensity: VisualDensity.compact,
            ),
          ],
        ),
      ),
    );
  }
}

class _EmptyHint extends StatelessWidget {
  const _EmptyHint();

  @override
  Widget build(BuildContext context) {
    return const Padding(
      padding: EdgeInsets.only(top: 60),
      child: Column(
        children: [
          Icon(Icons.tune, size: 36, color: Palette.muted),
          SizedBox(height: 10),
          Text(
            '还没有自定义配置',
            style: TextStyle(fontSize: 13, color: Palette.muted),
          ),
          SizedBox(height: 4),
          Text(
            '点上方「新建配置」自由组合延迟、丢包、限速等参数',
            style: TextStyle(fontSize: 11.5, color: Palette.muted),
          ),
        ],
      ),
    );
  }
}
