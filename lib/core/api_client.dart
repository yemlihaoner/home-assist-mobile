import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import 'package:home_assist_mobile/models/auth_models.dart';
import 'package:home_assist_mobile/models/device_models.dart';

String formatApiError(Object error) {
  if (error is DioException) {
    final data = error.response?.data;
    if (data is Map && data['detail'] != null) {
      return data['detail'].toString();
    }
    if (error.message != null && error.message!.isNotEmpty) {
      return error.message!;
    }
  }
  return error.toString();
}

class HomeAssistEndpoints {
  static const health = '/health';
  static const register = '/api/v1/auth/register';
  static const login = '/api/v1/auth/login';
  static const refresh = '/api/v1/auth/refresh';
  static const me = '/api/v1/auth/me';
  static const passkeyRegisterOptions =
      '/api/v1/auth/passkeys/register/options';
  static const passkeyRegisterVerify = '/api/v1/auth/passkeys/register/verify';
  static const passkeyLoginOptions = '/api/v1/auth/passkeys/login/options';
  static const passkeyLoginVerify = '/api/v1/auth/passkeys/login/verify';
  static const passkeys = '/api/v1/auth/passkeys';
  static const rooms = '/api/v1/rooms';
  static const devices = '/api/v1/devices';
  static const discoverDevices = '/api/v1/devices/discover';
  static const samsungTv = '/api/v1/devices/samsung-tv';
  static const scenes = '/api/v1/scenes';
  static const eventsWs = '/ws/v1/events';

  static String passkeyById(String passkeyId) =>
      '/api/v1/auth/passkeys/$passkeyId';
  static String deviceCommands(String deviceId) =>
      '/api/v1/devices/$deviceId/commands';
  static String executeScene(String sceneId) =>
      '/api/v1/scenes/$sceneId/execute';
}

class HomeAssistApiClient {
  HomeAssistApiClient({required String baseUrl, Dio? dio})
    : _baseUrl = _normalizeBaseUrl(baseUrl),
      _dio =
          dio ??
          Dio(
            BaseOptions(
              baseUrl: _normalizeBaseUrl(baseUrl),
              connectTimeout: const Duration(seconds: 5),
              receiveTimeout: const Duration(seconds: 10),
              headers: {'Content-Type': 'application/json'},
            ),
          );

  String _baseUrl;
  final Dio _dio;
  String? _accessToken;

  String get baseUrl => _baseUrl;

  static String _normalizeBaseUrl(String url) =>
      url.trim().replaceAll(RegExp(r'/+$'), '');

  void setBaseUrl(String baseUrl) {
    _baseUrl = _normalizeBaseUrl(baseUrl);
    _dio.options.baseUrl = _baseUrl;
  }

  void setAccessToken(String? token) {
    _accessToken = token;
    if (token == null || token.isEmpty) {
      _dio.options.headers.remove('Authorization');
    } else {
      _dio.options.headers['Authorization'] = 'Bearer $token';
    }
  }

  Future<Map<String, dynamic>> checkHealth() async {
    final resp = await _dio.get<Map<String, dynamic>>(
      HomeAssistEndpoints.health,
    );
    return resp.data ?? const {};
  }

  Future<AuthSession> register({
    required String email,
    required String password,
    required String displayName,
  }) async {
    final resp = await _dio.post<Map<String, dynamic>>(
      HomeAssistEndpoints.register,
      data: {'email': email, 'password': password, 'display_name': displayName},
    );
    final session = AuthSession.fromJson(resp.data!);
    setAccessToken(session.accessToken);
    return session;
  }

  Future<AuthSession> login({
    required String email,
    required String password,
  }) async {
    final resp = await _dio.post<Map<String, dynamic>>(
      HomeAssistEndpoints.login,
      data: {'email': email, 'password': password},
    );
    final session = AuthSession.fromJson(resp.data!);
    setAccessToken(session.accessToken);
    return session;
  }

  Future<AuthSession> refresh(String refreshToken) async {
    final resp = await _dio.post<Map<String, dynamic>>(
      HomeAssistEndpoints.refresh,
      data: {'refresh_token': refreshToken},
    );
    final session = AuthSession.fromJson(resp.data!);
    setAccessToken(session.accessToken);
    return session;
  }

  Future<UserModel> me() async {
    final resp = await _dio.get<Map<String, dynamic>>(HomeAssistEndpoints.me);
    return UserModel.fromJson(resp.data!);
  }

  Future<PasskeyOptions> getPasskeyRegisterOptions() async {
    final resp = await _dio.post<Map<String, dynamic>>(
      HomeAssistEndpoints.passkeyRegisterOptions,
    );
    return PasskeyOptions.fromJson(resp.data!);
  }

  Future<PasskeyCredentialModel> verifyPasskeyRegister({
    required String challengeId,
    required Map<String, dynamic> credential,
    String? deviceName,
    List<String> transports = const [],
  }) async {
    final resp = await _dio.post<Map<String, dynamic>>(
      HomeAssistEndpoints.passkeyRegisterVerify,
      data: {
        'challenge_id': challengeId,
        'credential': credential,
        if (deviceName != null && deviceName.trim().isNotEmpty)
          'device_name': deviceName.trim(),
        if (transports.isNotEmpty) 'transports': transports,
      },
    );
    return PasskeyCredentialModel.fromJson(resp.data!);
  }

  Future<PasskeyOptions> getPasskeyLoginOptions({String? email}) async {
    final trimmed = email?.trim();
    final resp = await _dio.post<Map<String, dynamic>>(
      HomeAssistEndpoints.passkeyLoginOptions,
      data: (trimmed != null && trimmed.isNotEmpty) ? {'email': trimmed} : {},
    );
    return PasskeyOptions.fromJson(resp.data!);
  }

  Future<AuthSession> verifyPasskeyLogin({
    required String challengeId,
    required Map<String, dynamic> credential,
  }) async {
    final resp = await _dio.post<Map<String, dynamic>>(
      HomeAssistEndpoints.passkeyLoginVerify,
      data: {'challenge_id': challengeId, 'credential': credential},
    );
    final session = AuthSession.fromJson(resp.data!);
    setAccessToken(session.accessToken);
    return session;
  }

  Future<List<PasskeyCredentialModel>> listPasskeys() async {
    final resp = await _dio.get<List<dynamic>>(HomeAssistEndpoints.passkeys);
    return (resp.data ?? const [])
        .map(
          (e) => PasskeyCredentialModel.fromJson(
            Map<String, dynamic>.from(e as Map),
          ),
        )
        .toList();
  }

  Future<void> deletePasskey(String passkeyId) async {
    await _dio.delete<void>(HomeAssistEndpoints.passkeyById(passkeyId));
  }

  Future<List<RoomModel>> listRooms() async {
    final resp = await _dio.get<List<dynamic>>(HomeAssistEndpoints.rooms);
    return (resp.data ?? const [])
        .map((e) => RoomModel.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
  }

  Future<List<DeviceModel>> listDevices({String? roomId}) async {
    final resp = await _dio.get<List<dynamic>>(
      HomeAssistEndpoints.devices,
      queryParameters: roomId != null ? {'room_id': roomId} : null,
    );
    return (resp.data ?? const [])
        .map((e) => DeviceModel.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
  }

  Future<List<DeviceModel>> discoverDevices() async {
    final resp = await _dio.post<List<dynamic>>(
      HomeAssistEndpoints.discoverDevices,
    );
    return (resp.data ?? const [])
        .map((e) => DeviceModel.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
  }

  Future<DeviceModel> addSamsungTv({
    required String host,
    String? mac,
    String? name,
    String? roomName,
  }) async {
    final resp = await _dio.post<Map<String, dynamic>>(
      HomeAssistEndpoints.samsungTv,
      data: {
        'host': host.trim(),
        if (mac != null && mac.trim().isNotEmpty) 'mac': mac.trim(),
        if (name != null && name.trim().isNotEmpty) 'name': name.trim(),
        if (roomName != null && roomName.trim().isNotEmpty)
          'room_name': roomName.trim(),
      },
    );
    return DeviceModel.fromJson(resp.data!);
  }

  Future<DeviceModel> sendDeviceCommand({
    required String deviceId,
    required String capability,
    required String action,
    Map<String, dynamic> params = const {},
  }) async {
    final resp = await _dio.post<Map<String, dynamic>>(
      HomeAssistEndpoints.deviceCommands(deviceId),
      data: {'capability': capability, 'action': action, 'params': params},
    );
    return DeviceModel.fromJson(
      Map<String, dynamic>.from(resp.data!['device'] as Map),
    );
  }

  Future<List<SceneModel>> listScenes() async {
    final resp = await _dio.get<List<dynamic>>(HomeAssistEndpoints.scenes);
    return (resp.data ?? const [])
        .map((e) => SceneModel.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
  }

  Future<SceneModel> createScene({
    required String name,
    required List<Map<String, dynamic>> actions,
    String icon = 'sparkles',
  }) async {
    final resp = await _dio.post<Map<String, dynamic>>(
      HomeAssistEndpoints.scenes,
      data: {'name': name, 'icon': icon, 'actions': actions},
    );
    return SceneModel.fromJson(resp.data!);
  }

  Future<List<DeviceModel>> executeScene(String sceneId) async {
    final resp = await _dio.post<Map<String, dynamic>>(
      HomeAssistEndpoints.executeScene(sceneId),
    );
    final raw = (resp.data?['updated_devices'] as List?) ?? const [];
    return raw
        .map((e) => DeviceModel.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
  }

  /// Opens an authenticated real-time WebSocket stream to `/ws/v1/events`.
  HomeAssistWsConnection connectEvents({String? accessToken}) {
    final token = accessToken ?? _accessToken;
    if (token == null || token.isEmpty) {
      throw StateError(
        'Access token is required to connect to WebSocket events.',
      );
    }
    final wsBase = _baseUrl.startsWith('https://')
        ? _baseUrl.replaceFirst('https://', 'wss://')
        : _baseUrl.replaceFirst('http://', 'ws://');
    final uri = Uri.parse(
      '$wsBase${HomeAssistEndpoints.eventsWs}?token=${Uri.encodeQueryComponent(token)}',
    );
    final channel = WebSocketChannel.connect(uri);
    return HomeAssistWsConnection(channel);
  }
}

class HomeAssistWsConnection {
  HomeAssistWsConnection(this._channel) {
    _events = _channel.stream.map((raw) {
      final decoded = jsonDecode(raw.toString()) as Map<String, dynamic>;
      return HubEvent.fromJson(decoded);
    }).asBroadcastStream();
  }

  final WebSocketChannel _channel;
  late final Stream<HubEvent> _events;

  Future<void> get ready => _channel.ready;
  Stream<HubEvent> get events => _events;

  Future<void> close() => _channel.sink.close();
}
