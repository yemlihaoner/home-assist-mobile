import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:home_assist_mobile/core/api_client.dart';
import 'package:home_assist_mobile/core/hue_ble_service.dart';
import 'package:home_assist_mobile/core/samsung_tv_service.dart';
import 'package:home_assist_mobile/features/auth/auth_controller.dart';
import 'package:home_assist_mobile/models/device_models.dart';

final localHueBleClientProvider = Provider<LocalHueBleClient>(
  (ref) => FlutterBluePlusHueClient(),
);

final localSamsungTvClientProvider = Provider<LocalSamsungTvClient>(
  (ref) => PhoneSamsungTvClient(),
);

class HomeState {
  const HomeState({
    this.rooms = const [],
    this.devices = const [],
    this.scenes = const [],
    this.selectedRoomId,
    this.isLoading = false,
    this.isDiscovering = false,
    this.wsConnected = false,
    this.busyDeviceIds = const {},
    this.powerCooldownDeviceIds = const {},
    this.error,
  });

  final List<RoomModel> rooms;
  final List<DeviceModel> devices;
  final List<SceneModel> scenes;
  final String? selectedRoomId;
  final bool isLoading;
  final bool isDiscovering;
  final bool wsConnected;
  final Set<String> busyDeviceIds;
  final Set<String> powerCooldownDeviceIds;
  final String? error;

  List<DeviceModel> get visibleDevices {
    if (selectedRoomId == null) return devices;
    return devices.where((d) => d.roomId == selectedRoomId).toList();
  }

  HomeState copyWith({
    List<RoomModel>? rooms,
    List<DeviceModel>? devices,
    List<SceneModel>? scenes,
    String? selectedRoomId,
    bool clearSelectedRoom = false,
    bool? isLoading,
    bool? isDiscovering,
    bool? wsConnected,
    Set<String>? busyDeviceIds,
    Set<String>? powerCooldownDeviceIds,
    String? error,
    bool clearError = false,
  }) {
    return HomeState(
      rooms: rooms ?? this.rooms,
      devices: devices ?? this.devices,
      scenes: scenes ?? this.scenes,
      selectedRoomId: clearSelectedRoom
          ? null
          : (selectedRoomId ?? this.selectedRoomId),
      isLoading: isLoading ?? this.isLoading,
      isDiscovering: isDiscovering ?? this.isDiscovering,
      wsConnected: wsConnected ?? this.wsConnected,
      busyDeviceIds: busyDeviceIds ?? this.busyDeviceIds,
      powerCooldownDeviceIds:
          powerCooldownDeviceIds ?? this.powerCooldownDeviceIds,
      error: clearError ? null : (error ?? this.error),
    );
  }
}

class HomeController extends StateNotifier<HomeState> {
  HomeController(
    this._apiClient, {
    LocalHueBleClient? localHueBleClient,
    LocalSamsungTvClient? localSamsungTvClient,
    this.tvPowerCooldown = const Duration(seconds: 4),
  }) : _localHueBleClient = localHueBleClient ?? const NoopLocalHueBleClient(),
       _localSamsungTvClient =
           localSamsungTvClient ?? const NoopLocalSamsungTvClient(),
       super(const HomeState()) {
    _bleUpdatesSub = _localHueBleClient.deviceUpdates.listen(_handleBleUpdate);
  }

  final HomeAssistApiClient _apiClient;
  final LocalHueBleClient _localHueBleClient;
  final LocalSamsungTvClient _localSamsungTvClient;
  HomeAssistWsConnection? _wsConnection;
  StreamSubscription<HubEvent>? _wsSub;
  StreamSubscription<DeviceModel>? _bleUpdatesSub;
  final Set<String> _watchedBleIds = {};
  final Map<String, Timer> _powerCooldownTimers = {};
  final Duration tvPowerCooldown;

  void _startTvPowerCooldown(DeviceModel device) {
    final deviceId = device.id;
    _powerCooldownTimers[deviceId]?.cancel();
    state = state.copyWith(
      powerCooldownDeviceIds: {...state.powerCooldownDeviceIds, deviceId},
    );
    _powerCooldownTimers[deviceId] = Timer(tvPowerCooldown, () async {
      _powerCooldownTimers.remove(deviceId);
      if (!mounted) return;
      final next = Set<String>.from(state.powerCooldownDeviceIds)
        ..remove(deviceId);
      state = state.copyWith(powerCooldownDeviceIds: next);
      // Re-probe actual TV power state once boot/standby settles
      if (device.provider == 'phone_samsung_tv') {
        try {
          final probe = await _localSamsungTvClient.probeHost(
            device.externalId,
          );
          if (!mounted || probe == null) return;
          final current = state.devices.where((d) => d.id == deviceId).toList();
          if (current.isNotEmpty) {
            final cur = current.first;
            final syncedState = Map<String, dynamic>.from(cur.state)
              ..['power'] = probe.powerOn;
            _upsertDevice(
              DeviceModel(
                id: cur.id,
                provider: cur.provider,
                externalId: cur.externalId,
                name: cur.name,
                deviceType: cur.deviceType,
                roomId: cur.roomId,
                online: true,
                capabilities: cur.capabilities,
                state: syncedState,
                metadata: cur.metadata,
                updatedAt: DateTime.now().toUtc(),
              ),
            );
          }
        } catch (_) {}
      }
    });
  }

  void _handleBleUpdate(DeviceModel updated) {
    if (!mounted) return;
    _upsertDevice(updated);
  }

  Future<void> _syncBleWatchers(List<DeviceModel> phoneBleDevices) async {
    final nextIds = phoneBleDevices.map((d) => d.externalId).toSet();
    final removed = _watchedBleIds.difference(nextIds).toList();
    for (final remoteId in removed) {
      _watchedBleIds.remove(remoteId);
      await _localHueBleClient.stopWatching(remoteId);
    }
    for (final dev in phoneBleDevices) {
      _watchedBleIds.add(dev.externalId);
      await _localHueBleClient.startWatching(dev);
    }
  }

  bool _hasRealDevicesOfType(List<DeviceModel> devices, String deviceType) {
    return devices.any(
      (d) => d.provider != 'mock' && d.deviceType == deviceType,
    );
  }

  List<DeviceModel> _mergeDevices({
    required List<DeviceModel> hubDevices,
    required List<DeviceModel> phoneBleDevices,
    List<DeviceModel> phoneTvDevices = const [],
  }) {
    final all = <DeviceModel>[
      ...phoneBleDevices,
      ...phoneTvDevices,
      ...hubDevices,
    ];
    final hasRealLights = _hasRealDevicesOfType(all, 'light');
    final hasRealTvs = _hasRealDevicesOfType(all, 'tv');

    final filteredHub = hubDevices.where((d) {
      if (d.provider != 'mock') return true;
      if (d.deviceType == 'light' && hasRealLights) return false;
      if (d.deviceType == 'tv' && hasRealTvs) return false;
      return true;
    }).toList();

    return <DeviceModel>[...phoneBleDevices, ...phoneTvDevices, ...filteredHub];
  }

  Future<void> loadAll({
    bool connectWebSocket = true,
    String? accessToken,
  }) async {
    state = state.copyWith(isLoading: true, clearError: true);
    try {
      final results = await Future.wait([
        _apiClient.listRooms(),
        _apiClient.listDevices(),
        _apiClient.listScenes(),
        _localSamsungTvClient.loadSavedTvs(),
        _localHueBleClient.loadSavedDevices(),
      ]);
      final existingPhoneBle = state.devices
          .where((d) => d.provider == 'phone_ble')
          .toList();
      final savedPhoneBle = results[4] as List<DeviceModel>;
      final phoneBle = savedPhoneBle.isNotEmpty
          ? savedPhoneBle
          : existingPhoneBle;
      final hubDevices = results[1] as List<DeviceModel>;
      final phoneTvs = results[3] as List<DeviceModel>;
      state = state.copyWith(
        rooms: results[0] as List<RoomModel>,
        devices: _mergeDevices(
          hubDevices: hubDevices,
          phoneBleDevices: phoneBle,
          phoneTvDevices: phoneTvs,
        ),
        scenes: results[2] as List<SceneModel>,
        isLoading: false,
      );
      if (connectWebSocket) {
        await connectRealtime(accessToken: accessToken);
      }
      if (phoneBle.isNotEmpty) {
        await _syncBleWatchers(phoneBle);
        if (existingPhoneBle.isNotEmpty && savedPhoneBle.isEmpty) {
          await _localHueBleClient.refreshWatchedDevices();
        }
      }
    } catch (e) {
      state = state.copyWith(isLoading: false, error: formatApiError(e));
    }
  }

  Future<int> discoverDevices({String? accessToken}) async {
    if (accessToken != null && accessToken.isNotEmpty) {
      _apiClient.setAccessToken(accessToken);
    }
    state = state.copyWith(isDiscovering: true, clearError: true);

    List<RoomModel> rooms = state.rooms;
    List<DeviceModel> hubDevices = state.devices
        .where(
          (d) => d.provider != 'phone_ble' && d.provider != 'phone_samsung_tv',
        )
        .toList();
    List<DeviceModel> phoneBleDevices = state.devices
        .where((d) => d.provider == 'phone_ble')
        .toList();
    List<DeviceModel> phoneTvDevices = state.devices
        .where((d) => d.provider == 'phone_samsung_tv')
        .toList();
    final errors = <String>[];

    // 1. Hub-side discovery (e.g. Raspberry Pi / macOS local hub BLE + SmartThings + Mock)
    try {
      await _apiClient.discoverDevices();
      final results = await Future.wait([
        _apiClient.listRooms(),
        _apiClient.listDevices(),
      ]);
      rooms = results[0] as List<RoomModel>;
      hubDevices = results[1] as List<DeviceModel>;
    } catch (e) {
      errors.add('Hub scan: ${formatApiError(e)}');
    }

    // 2. Direct Phone-side BLE discovery (works even when backend is in Docker!)
    try {
      phoneBleDevices = await _localHueBleClient.scanAndProbe();
    } catch (e) {
      errors.add('Phone BLE: ${formatApiError(e)}');
    }

    // 3. Refresh saved Phone-Direct Samsung TVs
    try {
      final savedTvs = await _localSamsungTvClient.loadSavedTvs();
      if (savedTvs.isNotEmpty) {
        phoneTvDevices = savedTvs;
      }
    } catch (_) {}

    final merged = _mergeDevices(
      hubDevices: hubDevices,
      phoneBleDevices: phoneBleDevices,
      phoneTvDevices: phoneTvDevices,
    );
    state = state.copyWith(
      rooms: rooms,
      devices: merged,
      isDiscovering: false,
      error: errors.isEmpty ? null : errors.join('\n'),
      clearError: errors.isEmpty,
    );
    await _syncBleWatchers(phoneBleDevices);
    return merged.length;
  }

  Future<List<SamsungTvProbeResult>> scanSamsungTvsOnLan() {
    return _localSamsungTvClient.scanLan();
  }

  Future<SamsungTvProbeResult?> probeSamsungTvHost(String host) {
    return _localSamsungTvClient.probeHost(host);
  }

  Future<void> refreshBleDevices() async {
    if (_watchedBleIds.isNotEmpty) {
      await _localHueBleClient.refreshWatchedDevices();
    }
    try {
      final savedTvs = await _localSamsungTvClient.loadSavedTvs();
      for (final tv in savedTvs) {
        _upsertDevice(tv);
      }
    } catch (_) {}
  }

  Future<void> stopBleStreams() async {
    _watchedBleIds.clear();
    await _localHueBleClient.stopWatchingAll();
  }

  Future<DeviceModel> addSamsungTv({
    required String host,
    String? mac,
    String? name,
    String? roomName,
    String? accessToken,
  }) async {
    if (accessToken != null && accessToken.isNotEmpty) {
      _apiClient.setAccessToken(accessToken);
    }
    state = state.copyWith(clearError: true);
    try {
      // Pair directly from phone on Wi-Fi LAN (works even when backend is in Docker on macOS!)
      final tv = await _localSamsungTvClient.pairAndSaveTv(
        host: host,
        mac: mac,
        name: name,
      );
      _upsertDevice(tv);
      return tv;
    } catch (phoneErr) {
      // Fall back to hub-side pairing (e.g. remote/web client)
      try {
        final tv = await _apiClient.addSamsungTv(
          host: host,
          mac: mac,
          name: name,
          roomName: roomName,
        );
        _upsertDevice(tv);
        return tv;
      } catch (_) {
        state = state.copyWith(error: formatApiError(phoneErr));
        rethrow;
      }
    }
  }

  Future<void> connectRealtime({String? accessToken}) async {
    await disconnectRealtime();
    try {
      final conn = _apiClient.connectEvents(accessToken: accessToken);
      await conn.ready;
      _wsConnection = conn;
      state = state.copyWith(wsConnected: true);
      _wsSub = conn.events.listen(
        _handleEvent,
        onDone: () => state = state.copyWith(wsConnected: false),
        onError: (_) => state = state.copyWith(wsConnected: false),
      );
    } catch (_) {
      state = state.copyWith(wsConnected: false);
    }
  }

  void _handleEvent(HubEvent event) {
    if (event.event == 'device.state_changed') {
      final rawDevice = event.payload['device'];
      if (rawDevice is Map) {
        final updated = DeviceModel.fromJson(
          Map<String, dynamic>.from(rawDevice),
        );
        _upsertDevice(updated);
      }
    } else if (event.event == 'device.discovered') {
      final discovered = DeviceModel.fromJson(event.payload);
      _upsertDevice(discovered);
    }
  }

  void _upsertDevice(DeviceModel device) {
    if (device.provider == 'mock' &&
        _hasRealDevicesOfType(state.devices, device.deviceType)) {
      return;
    }
    final idx = state.devices.indexWhere((d) => d.id == device.id);
    final updatedList = List<DeviceModel>.from(state.devices);
    if (idx >= 0) {
      updatedList[idx] = device;
    } else {
      updatedList.add(device);
    }
    if (device.provider != 'mock') {
      updatedList.removeWhere(
        (d) => d.provider == 'mock' && d.deviceType == device.deviceType,
      );
    }
    state = state.copyWith(devices: updatedList);
  }

  void selectRoom(String? roomId) {
    if (roomId == null) {
      state = state.copyWith(clearSelectedRoom: true);
    } else {
      state = state.copyWith(selectedRoomId: roomId);
    }
  }

  Future<DeviceModel> sendCommand({
    required String deviceId,
    required String capability,
    required String action,
    Map<String, dynamic> params = const {},
  }) async {
    final matching = state.devices.where((d) => d.id == deviceId).toList();
    final targetDevice = matching.isNotEmpty ? matching.first : null;

    // Prevent double-tap races while a command or TV power transition is in progress
    if (targetDevice != null && targetDevice.deviceType == 'tv') {
      if (state.busyDeviceIds.contains(deviceId) ||
          (capability == 'power' &&
              state.powerCooldownDeviceIds.contains(deviceId))) {
        return targetDevice;
      }
    }

    state = state.copyWith(
      clearError: true,
      busyDeviceIds: {...state.busyDeviceIds, deviceId},
    );
    try {
      final localBleMatch = state.devices
          .where((d) => d.id == deviceId && d.provider == 'phone_ble')
          .toList();
      final localTvMatch = state.devices
          .where((d) => d.id == deviceId && d.provider == 'phone_samsung_tv')
          .toList();
      final DeviceModel updated;
      if (localBleMatch.isNotEmpty) {
        updated = await _localHueBleClient.executeCommand(
          device: localBleMatch.first,
          capability: capability,
          action: action,
          params: params,
        );
      } else if (localTvMatch.isNotEmpty) {
        updated = await _localSamsungTvClient.executeCommand(
          device: localTvMatch.first,
          capability: capability,
          action: action,
          params: params,
        );
      } else {
        updated = await _apiClient.sendDeviceCommand(
          deviceId: deviceId,
          capability: capability,
          action: action,
          params: params,
        );
      }
      _upsertDevice(updated);
      if (updated.deviceType == 'tv' && capability == 'power') {
        _startTvPowerCooldown(updated);
      }
      return updated;
    } catch (e) {
      state = state.copyWith(error: formatApiError(e));
      rethrow;
    } finally {
      if (mounted) {
        final nextBusy = Set<String>.from(state.busyDeviceIds)
          ..remove(deviceId);
        state = state.copyWith(busyDeviceIds: nextBusy);
      }
    }
  }

  Future<void> executeScene(String sceneId) async {
    final updatedDevices = await _apiClient.executeScene(sceneId);
    for (final dev in updatedDevices) {
      _upsertDevice(dev);
    }
  }

  Future<void> disconnectRealtime() async {
    await _wsSub?.cancel();
    _wsSub = null;
    await _wsConnection?.close();
    _wsConnection = null;
    if (mounted) {
      state = state.copyWith(wsConnected: false);
    }
  }

  @override
  void dispose() {
    for (final timer in _powerCooldownTimers.values) {
      timer.cancel();
    }
    _powerCooldownTimers.clear();
    _wsSub?.cancel();
    _wsConnection?.close();
    _bleUpdatesSub?.cancel();
    _watchedBleIds.clear();
    _localHueBleClient.stopWatchingAll();
    super.dispose();
  }
}

final homeControllerProvider = StateNotifierProvider<HomeController, HomeState>(
  (ref) {
    return HomeController(
      ref.watch(apiClientProvider),
      localHueBleClient: ref.watch(localHueBleClientProvider),
      localSamsungTvClient: ref.watch(localSamsungTvClientProvider),
    );
  },
);
