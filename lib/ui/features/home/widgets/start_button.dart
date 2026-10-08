import 'package:flutter/material.dart';

import '../../../../core/palette.dart';

/// 底部开始 / 停止按钮。
class StartButton extends StatelessWidget {
  const StartButton({
    super.key,
    required this.running,
    required this.busy,
    required this.enabled,
    required this.onPressed,
  });

  final bool running;
  final bool busy;
  final bool enabled;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      minimum: const EdgeInsets.fromLTRB(16, 8, 16, 12),
      child: SizedBox(
        height: 52,
        child: FilledButton(
          onPressed: (!enabled || busy) ? null : onPressed,
          style: FilledButton.styleFrom(
            backgroundColor: running ? Palette.red : Palette.primary,
            disabledBackgroundColor: Palette.card,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
            ),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                running ? Icons.stop_rounded : Icons.play_arrow_rounded,
                size: 20,
              ),
              const SizedBox(width: 6),
              Text(
                running ? '停止' : '开始',
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
