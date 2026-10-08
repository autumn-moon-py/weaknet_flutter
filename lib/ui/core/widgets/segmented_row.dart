import 'package:flutter/material.dart';

import '../../../core/palette.dart';

class SegmentedOption<T> {
  const SegmentedOption(this.value, this.label);

  final T value;
  final String label;
}

/// 左侧标签 + 右侧分段选择（延迟模型 / 丢包模型 / DNS 故障类型等）。
class SegmentedRow<T> extends StatelessWidget {
  const SegmentedRow({
    super.key,
    required this.label,
    required this.options,
    required this.selected,
    required this.onChanged,
    this.enabled = true,
    this.labelWidth = 72,
  });

  final String label;
  final List<SegmentedOption<T>> options;
  final T selected;
  final ValueChanged<T> onChanged;
  final bool enabled;
  final double labelWidth;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        SizedBox(
          width: labelWidth,
          child: Text(
            label,
            style: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: Palette.title,
            ),
          ),
        ),
        Expanded(
          child: Row(
            children: [
              for (final option in options) ...[
                Expanded(
                  child: _Segment(
                    text: option.label,
                    selected: option.value == selected,
                    enabled: enabled,
                    onTap: () => onChanged(option.value),
                  ),
                ),
                if (option != options.last) const SizedBox(width: 8),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _Segment extends StatelessWidget {
  const _Segment({
    required this.text,
    required this.selected,
    required this.enabled,
    required this.onTap,
  });

  final String text;
  final bool selected;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Opacity(
      opacity: enabled ? 1 : 0.5,
      child: GestureDetector(
        onTap: enabled ? onTap : null,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          height: 36,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: selected ? Palette.cardSelected : Palette.card,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Text(
            text,
            style: TextStyle(
              fontSize: 13,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
              color: selected ? Palette.primary : Palette.muted,
            ),
          ),
        ),
      ),
    );
  }
}
