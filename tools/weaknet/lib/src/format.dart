/// 终端输出辅助：按显示宽度对齐的简易表格（中文按 2 列计）。
library;

String table(List<String> headers, List<List<String>> rows) {
  final widths = <int>[
    for (var i = 0; i < headers.length; i++)
      [
        displayWidth(headers[i]),
        for (final row in rows)
          if (i < row.length) displayWidth(row[i]),
      ].reduce((a, b) => a > b ? a : b),
  ];

  final buffer = StringBuffer()
    ..writeln(_line(headers, widths))
    ..writeln(widths.map((w) => '-' * w).join('  '));
  for (final row in rows) {
    buffer.writeln(_line(row, widths));
  }
  return buffer.toString().trimRight();
}

String _line(List<String> cells, List<int> widths) {
  final parts = <String>[];
  for (var i = 0; i < widths.length; i++) {
    final cell = i < cells.length ? cells[i] : '';
    final padding = widths[i] - displayWidth(cell);
    parts.add('$cell${' ' * (padding > 0 ? padding : 0)}');
  }
  return parts.join('  ').trimRight();
}

/// 字符串在等宽终端里的显示宽度。
int displayWidth(String text) =>
    text.runes.fold(0, (total, rune) => total + _runeWidth(rune));

/// 全角字符宽度记 2；这里覆盖常见的中日韩区间即可。
int _runeWidth(int rune) {
  if (rune >= 0x1100 &&
      (rune <= 0x115F ||
          rune == 0x2329 ||
          rune == 0x232A ||
          (rune >= 0x2E80 && rune <= 0xA4CF && rune != 0x303F) ||
          (rune >= 0xAC00 && rune <= 0xD7A3) ||
          (rune >= 0xF900 && rune <= 0xFAFF) ||
          (rune >= 0xFE30 && rune <= 0xFE6F) ||
          (rune >= 0xFF00 && rune <= 0xFF60) ||
          (rune >= 0xFFE0 && rune <= 0xFFE6))) {
    return 2;
  }
  return 1;
}

/// 字节数转可读文本。
String humanBytes(int bytes) {
  const units = ['B', 'KB', 'MB', 'GB'];
  var value = bytes.toDouble();
  var unit = 0;
  while (value >= 1024 && unit < units.length - 1) {
    value /= 1024;
    unit++;
  }
  return unit == 0
      ? '${value.toStringAsFixed(0)}${units[unit]}'
      : '${value.toStringAsFixed(1)}${units[unit]}';
}

/// 速率（B/s）转可读文本。
String humanRate(int bytesPerSecond) => '${humanBytes(bytesPerSecond)}/s';
