class RoomModel {
  const RoomModel({
    required this.id,
    required this.name,
    required this.icon,
    required this.createdAt,
  });

  final String id;
  final String name;
  final String icon;
  final DateTime createdAt;

  factory RoomModel.fromJson(Map<String, dynamic> json) {
    return RoomModel(
      id: json['id'] as String,
      name: json['name'] as String,
      icon: (json['icon'] as String?) ?? 'home',
      createdAt: DateTime.parse(json['created_at'] as String),
    );
  }
}

class DeviceModel {
  const DeviceModel({
    required this.id,
    required this.provider,
    required this.externalId,
    required this.name,
    required this.deviceType,
    required this.roomId,
    required this.online,
    required this.capabilities,
    required this.state,
    required this.metadata,
    required this.updatedAt,
  });

  final String id;
  final String provider;
  final String externalId;
  final String name;
  final String deviceType;
  final String? roomId;
  final bool online;
  final List<String> capabilities;
  final Map<String, dynamic> state;
  final Map<String, dynamic> metadata;
  final DateTime updatedAt;

  bool get isOn => state['power'] == true;
  int get brightness => (state['brightness'] as num?)?.toInt() ?? 0;
  int get colorTemp => (state['color_temp'] as num?)?.toInt() ?? 3000;
  int get volume => (state['volume'] as num?)?.toInt() ?? 0;
  bool get isMuted => state['muted'] == true;
  String get mediaSource => (state['source'] as String?) ?? 'HDMI1';
  List<String> get availableSources {
    final raw = state['available_sources'];
    if (raw is List) {
      return raw.map((e) => e.toString()).toList();
    }
    return const ['HDMI1', 'HDMI2', 'YouTube', 'Netflix'];
  }

  factory DeviceModel.fromJson(Map<String, dynamic> json) {
    return DeviceModel(
      id: json['id'] as String,
      provider: json['provider'] as String,
      externalId: json['external_id'] as String,
      name: json['name'] as String,
      deviceType: json['device_type'] as String,
      roomId: json['room_id'] as String?,
      online: (json['online'] as bool?) ?? true,
      capabilities: ((json['capabilities'] as List?) ?? const [])
          .map((e) => e.toString())
          .toList(),
      state: Map<String, dynamic>.from((json['state'] as Map?) ?? const {}),
      metadata: Map<String, dynamic>.from(
        (json['metadata_json'] as Map?) ?? const {},
      ),
      updatedAt: DateTime.parse(json['updated_at'] as String),
    );
  }
}

class SceneModel {
  const SceneModel({
    required this.id,
    required this.name,
    required this.icon,
    required this.actions,
    required this.createdAt,
  });

  final String id;
  final String name;
  final String icon;
  final List<Map<String, dynamic>> actions;
  final DateTime createdAt;

  factory SceneModel.fromJson(Map<String, dynamic> json) {
    return SceneModel(
      id: json['id'] as String,
      name: json['name'] as String,
      icon: (json['icon'] as String?) ?? 'sparkles',
      actions: ((json['actions'] as List?) ?? const [])
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList(),
      createdAt: DateTime.parse(json['created_at'] as String),
    );
  }
}

class HubEvent {
  const HubEvent({
    required this.event,
    required this.timestamp,
    required this.payload,
  });

  final String event;
  final DateTime timestamp;
  final Map<String, dynamic> payload;

  factory HubEvent.fromJson(Map<String, dynamic> json) {
    return HubEvent(
      event: json['event'] as String,
      timestamp: DateTime.parse(json['timestamp'] as String),
      payload: Map<String, dynamic>.from((json['payload'] as Map?) ?? const {}),
    );
  }
}
