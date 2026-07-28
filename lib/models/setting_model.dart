enum SettingType {
  text,
  choice,
  toggle,
  readonly,
}

/// Camera setting item returned by firmware (dynamic in the future).
class SettingModel {
  const SettingModel({
    required this.key,
    required this.name,
    required this.value,
    required this.type,
    this.options = const [],
  });

  final String key;
  final String name;
  final dynamic value;
  final SettingType type;
  final List<String> options;

  String get displayValue => value?.toString() ?? '';

  SettingModel copyWith({
    String? key,
    String? name,
    dynamic value,
    SettingType? type,
    List<String>? options,
  }) {
    return SettingModel(
      key: key ?? this.key,
      name: name ?? this.name,
      value: value ?? this.value,
      type: type ?? this.type,
      options: options ?? this.options,
    );
  }
}
