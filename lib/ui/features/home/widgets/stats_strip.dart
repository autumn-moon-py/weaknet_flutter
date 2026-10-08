import 'package:flutter/material.dart';

import '../../../../core/format.dart';
import '../../../../core/palette.dart';
import '../../../../data/models/traffic_stats.dart';

/// 运行状态与实时速率的一条紧凑面板。
class StatsStrip extends StatelessWidget {
  const StatsStrip({super.key, required this.stats});

  final TrafficStats stats;

  @override
  Widget build(BuildContext context) {
    final running = stats.isRunning;
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 14),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: Palette.card,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: running ? Palette.green : Palette.muted,
                ),
              ),
              const SizedBox(width: 6),
              Text(
                running ? '运行中' : '未运行',
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: Palette.title,
                ),
              ),
              if (stats.isPaused) ...[
                const SizedBox(width: 8),
                const Text(
                  '已暂停',
                  style: TextStyle(fontSize: 12, color: Palette.muted),
                ),
              ],
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: _StatCell(
                  label: '下载',
                  value: formatSpeed(stats.downloadSpeedBps),
                ),
              ),
              Expanded(
                child: _StatCell(
                  label: '上传',
                  value: formatSpeed(stats.uploadSpeedBps),
                ),
              ),
              Expanded(
                child: _StatCell(
                  label: 'TCP/UDP',
                  value:
                      '${stats.activeTcpSessions}/${stats.activeUdpSessions}',
                ),
              ),
              Expanded(
                child: _StatCell(
                  label: '总流量',
                  value: formatBytes(stats.totalBytes),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _StatCell extends StatelessWidget {
  const _StatCell({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: const TextStyle(fontSize: 11, color: Palette.muted)),
        const SizedBox(height: 2),
        Text(
          value,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w600,
            color: Palette.title,
          ),
        ),
      ],
    );
  }
}
