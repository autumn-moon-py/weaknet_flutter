import 'enums.dart';
import 'network_condition.dart';

/// 一套完整的网络配置：内置预设（含通用与专项阶梯）或用户自定义配置。
class NetworkProfile {
  const NetworkProfile({
    required this.id,
    required this.name,
    this.description = '',
    this.isPreset = false,
    this.condition = NetworkCondition.none,
    this.group = ProfileGroup.general,
    this.axis = '',
    this.code = '',
    this.delayModel,
    this.lossModel,
  });

  final String id;
  final String name;
  final String description;
  final bool isPreset;
  final NetworkCondition condition;
  final ProfileGroup group;

  /// 阶梯所属的轴标题（如「A. 丢包阶梯（随机）」）；非阶梯项为空。
  final String axis;

  /// 阶梯编号，如 "A1"；非阶梯项为空。
  final String code;

  /// 该配置自带的模型覆盖；null 表示沿用设置里的全局值。
  final DelayModel? delayModel;
  final LossModel? lossModel;

  Map<String, dynamic> toMap() => <String, dynamic>{
        'id': id,
        'name': name,
        'description': description,
        'isPreset': isPreset,
        'group': group.wire,
        'axis': axis,
        'code': code,
        'delayModel': delayModel?.wire,
        'lossModel': lossModel?.wire,
        'condition': condition.toMap(),
      };

  factory NetworkProfile.fromMap(Map<dynamic, dynamic> map) => NetworkProfile(
        id: map['id'] as String,
        name: map['name'] as String,
        description: map['description'] as String? ?? '',
        isPreset: map['isPreset'] as bool? ?? false,
        group: ProfileGroup.fromWire(map['group'] as String?),
        axis: map['axis'] as String? ?? '',
        code: map['code'] as String? ?? '',
        delayModel: map['delayModel'] == null
            ? null
            : DelayModel.fromWire(map['delayModel'] as String?),
        lossModel: map['lossModel'] == null
            ? null
            : LossModel.fromWire(map['lossModel'] as String?),
        condition: NetworkCondition.fromMap(
          (map['condition'] as Map<dynamic, dynamic>?) ?? const {},
        ),
      );

  NetworkProfile copyWith({
    String? name,
    String? description,
    NetworkCondition? condition,
  }) {
    return NetworkProfile(
      id: id,
      name: name ?? this.name,
      description: description ?? this.description,
      isPreset: isPreset,
      condition: condition ?? this.condition,
      group: group,
      axis: axis,
      code: code,
      delayModel: delayModel,
      lossModel: lossModel,
    );
  }
}
