import 'package:flutter/material.dart';

import '../../../../core/palette.dart';

/// 主页的功能入口行：左图标 + 标题，右侧为文字摘要（带箭头）或自定义控件。
class EntryRow extends StatelessWidget {
  const EntryRow({
    super.key,
    required this.icon,
    required this.label,
    this.valueText,
    this.valueColor,
    this.onTap,
    this.trailing,
    this.margin = const EdgeInsets.fromLTRB(16, 0, 16, 10),
  });

  final IconData icon;
  final String label;
  final String? valueText;
  final Color? valueColor;
  final VoidCallback? onTap;

  /// 传了就替代右侧的「文字 + 箭头」。
  final Widget? trailing;
  final EdgeInsets margin;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: margin,
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            color: Palette.card,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(
            children: [
              Icon(icon, size: 18, color: Palette.primary),
              const SizedBox(width: 8),
              Text(
                label,
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: Palette.title,
                ),
              ),
              const Spacer(),
              if (trailing != null)
                trailing!
              else ...[
                if (valueText != null)
                  Text(
                    valueText!,
                    style: TextStyle(
                      fontSize: 13,
                      color: valueColor ?? Palette.muted,
                    ),
                  ),
                const Icon(Icons.chevron_right,
                    size: 18, color: Palette.muted),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
