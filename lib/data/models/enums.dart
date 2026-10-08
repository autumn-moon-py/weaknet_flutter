/// 引擎侧枚举的领域表示。[wire] 是与原生传递的字符串（与 Kotlin enum 名一致）。
library;

enum DelayModel {
  uniform('UNIFORM', '均匀'),
  gaussian('GAUSSIAN', '高斯'),
  longTail('LONG_TAIL', '长尾');

  const DelayModel(this.wire, this.label);

  final String wire;
  final String label;

  static DelayModel fromWire(String? wire) => DelayModel.values.firstWhere(
        (e) => e.wire == wire,
        orElse: () => DelayModel.uniform,
      );
}

enum LossModel {
  random('RANDOM', '随机'),
  burst('BURST', '突发');

  const LossModel(this.wire, this.label);

  final String wire;
  final String label;

  static LossModel fromWire(String? wire) => LossModel.values.firstWhere(
        (e) => e.wire == wire,
        orElse: () => LossModel.random,
      );
}

enum DnsFaultType {
  none('NONE', '正常'),
  timeout('TIMEOUT', '超时'),
  failure('FAILURE', '失败'),
  hijack('HIJACK', '劫持');

  const DnsFaultType(this.wire, this.label);

  final String wire;
  final String label;

  static DnsFaultType fromWire(String? wire) => DnsFaultType.values.firstWhere(
        (e) => e.wire == wire,
        orElse: () => DnsFaultType.none,
      );
}

/// 预设分组：通用场景 / 视频监控专项阶梯。
enum ProfileGroup {
  general('general'),
  monitor('monitor');

  const ProfileGroup(this.wire);

  final String wire;

  static ProfileGroup fromWire(String? wire) =>
      ProfileGroup.values.firstWhere(
        (e) => e.wire == wire,
        orElse: () => ProfileGroup.general,
      );
}
