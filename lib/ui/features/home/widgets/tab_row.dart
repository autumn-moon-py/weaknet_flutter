import 'package:flutter/material.dart';

import '../../../../core/palette.dart';

/// 「场景预设 / 自定义配置」标签行。
class TabRow extends StatelessWidget {
  const TabRow({
    super.key,
    required this.labels,
    required this.index,
    required this.onChanged,
  });

  final List<String> labels;
  final int index;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
      child: Row(
        children: [
          for (var i = 0; i < labels.length; i++) ...[
            _TabChip(
              text: labels[i],
              selected: index == i,
              onTap: () => onChanged(i),
            ),
            if (i != labels.length - 1) const SizedBox(width: 10),
          ],
        ],
      ),
    );
  }
}

class _TabChip extends StatelessWidget {
  const _TabChip({
    required this.text,
    required this.selected,
    required this.onTap,
  });

  final String text;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          height: 38,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: selected ? Palette.cardSelected : Colors.white,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: selected ? Palette.primary : Palette.divider,
            ),
          ),
          child: Text(
            text,
            style: TextStyle(
              fontSize: 14,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
              color: selected ? Palette.primary : Palette.muted,
            ),
          ),
        ),
      ),
    );
  }
}
