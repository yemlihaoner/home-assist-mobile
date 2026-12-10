import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:permission_handler/permission_handler.dart';

import 'package:home_assist_mobile/models/device_models.dart';

// Philips Hue Bluetooth LE (Signify) UUIDs
const String hueAdvertisingServiceUuid = '0000fe0f-0000-1000-8000-00805f9b34fb';
const String hueAdvertisingServiceShort = 'fe0f';
const String hueLightControlServiceUuid =
    '932c32bd-0000-47a2-835a-a8d455b859dd';
const String huePowerCharUuid = '932c32bd-0002-47a2-835a-a8d455b859dd';
const String hueBrightnessCharUuid = '932c32bd-0003-47a2-835a-a8d455b859dd';
const String hueColorTempCharUuid = '932c32bd-0004-47a2-835a-a8d455b859dd';
const String hueColorXyCharUuid = '932c32bd-0005-47a2-835a-a8d455b859dd';
const String hueNameCharUuid = '97fe6561-0003-4f62-86e9-b71ee2da3d22';
const String deviceModelCharUuid = '00002a24-0000-1000-8000-00805f9b34fb';
const int signifyManufacturerId = 0x010B;

const List<String> hueNotifiableCharUuids = <String>[
  huePowerCharUuid,
  hueBrightnessCharUuid,
  hueColorTempCharUuid,
  hueColorXyCharUuid,
];

// --- Pure Hue BLE binary codecs ---

List<int> percentToHueBrightness(int percent) {
  final clamped = percent.clamp(0, 100);
  final raw = (clamped / 100.0 * 254.0).round().clamp(1, 254);
  return <int>[raw];
}

int hueBrightnessToPercent(List<int> raw) {
  if (raw.isEmpty || raw[0] <= 0) return 0;
  return (raw[0] / 254.0 * 100.0).round().clamp(1, 100);
}

List<int> kelvinToHueMiredBytes(int kelvin) {
  final clampedK = kelvin.clamp(2000, 6500);
  final mired = (1000000 / clampedK).round().clamp(153, 500);
  final data = ByteData(2)..setUint16(0, mired, Endian.little);
  return data.buffer.asUint8List();
}

int? hueMiredBytesToKelvin(List<int> raw) {
  if (raw.length < 2) return null;
  final data = ByteData.sublistView(Uint8List.fromList(raw));
  final mired = data.getUint16(0, Endian.little);
  if (mired == 0 || mired == 0xFFFF) return null;
  return (1000000 / mired).round().clamp(2000, 6500);
}

List<int> xyToHueBytes(double x, double y) {
  final xi = (x.clamp(0.0, 1.0) * 0xFFFF).round();
  final yi = (y.clamp(0.0, 1.0) * 0xFFFF).round();
  final data = ByteData(4)
    ..setUint16(0, xi, Endian.little)
    ..setUint16(2, yi, Endian.little);
  return data.buffer.asUint8List();
}

Map<String, double>? hueBytesToXy(List<int> raw) {
  if (raw.length < 4) return null;
  final data = ByteData.sublistView(Uint8List.fromList(raw));
  final xi = data.getUint16(0, Endian.little);
  final yi = data.getUint16(2, Endian.little);
  if (xi == 0xFFFF && yi == 0xFFFF) return null;
  return {
    'x': double.parse((xi / 0xFFFF).toStringAsFixed(4)),
    'y': double.parse((yi / 0xFFFF).toStringAsFixed(4)),
  };
}

bool isHueServiceUuid(String uuid) {
  final lower = uuid.toLowerCase();
  return lower == hueAdvertisingServiceUuid ||
      lower == hueAdvertisingServiceShort ||
      lower == hueLightControlServiceUuid;
}

/// Applies a single GATT characteristic notification/read payload to [current].
/// Returns a new [DeviceModel] if the state changed, or `null` if unchanged.
DeviceModel? applyHueCharacteristicUpdate(
  DeviceModel current,
  String charUuid,
  List<int> rawBytes,
) {
  if (rawBytes.isEmpty) return null;
  final lower = charUuid.toLowerCase();
  final nextState = Map<String, dynamic>.from(current.state);
  var changed = false;

  if (lower == huePowerCharUuid) {
    final nextPower = rawBytes[0] != 0;
    if (nextState['power'] != nextPower) {
      nextState['power'] = nextPower;
      changed = true;
    }
  } else if (lower == hueBrightnessCharUuid) {
    final nextBrightness = hueBrightnessToPercent(rawBytes);
    if (nextState['brightness'] != nextBrightness) {
      nextState['brightness'] = nextBrightness;
      changed = true;
    }
  } else if (lower == hueColorTempCharUuid) {
    final nextKelvin = hueMiredBytesToKelvin(rawBytes);
    if (nextKelvin != null && nextState['color_temp'] != nextKelvin) {
      nextState['color_temp'] = nextKelvin;
      changed = true;
    }
  } else if (lower == hueColorXyCharUuid) {
    final nextXy = hueBytesToXy(rawBytes);
    if (nextXy != null) {
      final prev = nextState['color_xy'];
      final same =
          prev is Map && prev['x'] == nextXy['x'] && prev['y'] == nextXy['y'];
      if (!same) {
        nextState['color_xy'] = nextXy;
        changed = true;
      }
    }
  }

  if (!changed) return null;
  return DeviceModel(
    id: current.id,
    provider: current.provider,
    externalId: current.externalId,
    name: current.name,
    deviceType: current.deviceType,
    roomId: current.roomId,
    online: true,
    capabilities: current.capabilities,
    state: nextState,
    metadata: current.metadata,
    updatedAt: DateTime.now().toUtc(),
  );
}

class LocalBleException implements Exception {
  const LocalBleException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// Abstract phone-direct Hue BLE client (mockable in tests).
abstract class LocalHueBleClient {
  /// Broadcast stream of real-time state & online updates for watched BLE bulbs
  /// (e.g., when changed externally by Alexa, the Hue app, or a wall switch).
  Stream<DeviceModel> get deviceUpdates;

  /// Loads previously discovered/paired Phone BLE lights on app startup
  /// and reconnects to fetch live state when Bluetooth is available.
  Future<List<DeviceModel>> loadSavedDevices();

  Future<List<DeviceModel>> scanAndProbe({
    Duration timeout = const Duration(seconds: 5),
  });

  Future<DeviceModel> executeCommand({
    required DeviceModel device,
    required String capability,
    required String action,
    Map<String, dynamic> params = const {},
  });

  /// Starts streaming live GATT notifications + fallback state sync for [device].
  Future<void> startWatching(DeviceModel device);

  /// Stops streaming updates for the BLE device identified by [remoteId].
  Future<void> stopWatching(String remoteId);

  /// Forces an immediate GATT state read for all currently watched bulbs
  /// (e.g., when the app returns to foreground).
  Future<void> refreshWatchedDevices();

  /// Stops all active BLE notification streams and timers.
  Future<void> stopWatchingAll();
}

class NoopLocalHueBleClient implements LocalHueBleClient {
  const NoopLocalHueBleClient();

  @override
  Stream<DeviceModel> get deviceUpdates => const Stream<DeviceModel>.empty();

  @override
  Future<List<DeviceModel>> loadSavedDevices() async => const [];

  @override
  Future<List<DeviceModel>> scanAndProbe({
    Duration timeout = const Duration(seconds: 5),
  }) async => const [];

  @override
  Future<DeviceModel> executeCommand({
    required DeviceModel device,
    required String capability,
    required String action,
    Map<String, dynamic> params = const {},
  }) async {
    throw const LocalBleException('Phone BLE is disabled in this environment.');
  }

  @override
  Future<void> startWatching(DeviceModel device) async {}

  @override
  Future<void> stopWatching(String remoteId) async {}

  @override
  Future<void> refreshWatchedDevices() async {}

  @override
  Future<void> stopWatchingAll() async {}
}

class _WatchedBleBulb {
  _WatchedBleBulb({required this.bleDevice, required this.latestModel});

  final BluetoothDevice bleDevice;
  DeviceModel latestModel;
  StreamSubscription<BluetoothConnectionState>? connectionSub;
  final List<StreamSubscription<List<int>>> charSubs = [];
  Timer? fallbackPollTimer;
  bool isRefreshing = false;

  Future<void> cancelSubscriptions() async {
    fallbackPollTimer?.cancel();
    fallbackPollTimer = null;
    await connectionSub?.cancel();
    connectionSub = null;
    for (final sub in charSubs) {
      await sub.cancel();
    }
    charSubs.clear();
  }
}

class FlutterBluePlusHueClient implements LocalHueBleClient {
  FlutterBluePlusHueClient({
    this.fallbackPollInterval = const Duration(seconds: 8),
    FlutterSecureStorage? storage,
  }) : _storage = storage ?? const FlutterSecureStorage();

  static const _storageKey = 'home_assist_phone_hue_ble_devices';

  final Duration fallbackPollInterval;
  final FlutterSecureStorage _storage;
  final Map<String, BluetoothDevice> _devicesByRemoteId = {};
  final Map<String, _WatchedBleBulb> _watchers = {};
  final Set<String> _busyCommands = {};
  final StreamController<DeviceModel> _updatesController =
      StreamController<DeviceModel>.broadcast();

  Future<List<Map<String, dynamic>>> _readSavedMetadata() async {
    try {
      final raw = await _storage.read(key: _storageKey);
      if (raw == null || raw.isEmpty) return const [];
      final decoded = jsonDecode(raw) as List<dynamic>;
      return decoded
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
    } catch (_) {
      return const [];
    }
  }

  Future<void> _saveDevicesMetadata(List<DeviceModel> devices) async {
    if (devices.isEmpty) return;
    try {
      final existing = await _readSavedMetadata();
      final byId = <String, Map<String, dynamic>>{
        for (final item in existing)
          if (item['external_id'] is String)
            item['external_id'] as String: item,
      };
      for (final d in devices) {
        byId[d.externalId] = {
          'external_id': d.externalId,
          'name': d.name,
          'capabilities': d.capabilities,
          'state': d.state,
          'metadata': d.metadata,
        };
      }
      await _storage.write(
        key: _storageKey,
        value: jsonEncode(byId.values.toList()),
      );
    } catch (_) {}
  }

  @override
  Future<List<DeviceModel>> loadSavedDevices() async {
    final saved = await _readSavedMetadata();

    var bleReady = false;
    try {
      await _ensureReady();
      bleReady = true;
    } catch (_) {
      bleReady = false;
    }

    if (saved.isEmpty) {
      if (!bleReady || !Platform.isAndroid) return const [];
      // First open before scanning: auto-load already-bonded Android Hue bulbs
      try {
        final bonded = await FlutterBluePlus.bondedDevices;
        final models = <DeviceModel>[];
        for (final dev in bonded) {
          final lowerName = dev.platformName.toLowerCase();
          if (lowerName.contains('hue') || lowerName.contains('philips')) {
            models.add(
              await _probeDevice(dev, advertisedName: dev.platformName),
            );
          }
        }
        if (models.isNotEmpty) {
          unawaited(_saveDevicesMetadata(models));
        }
        return models;
      } catch (_) {
        return const [];
      }
    }

    final models = <DeviceModel>[];
    for (final item in saved) {
      final remoteId = item['external_id']?.toString();
      if (remoteId == null || remoteId.isEmpty) continue;
      final fallbackName = item['name']?.toString() ?? 'Philips Hue';
      final fallbackCaps =
          ((item['capabilities'] as List?) ??
                  const ['power', 'brightness', 'color_temp', 'color_xy'])
              .map((e) => e.toString())
              .toList();
      final fallbackState = item['state'] is Map
          ? Map<String, dynamic>.from(item['state'] as Map)
          : <String, dynamic>{
              'power': false,
              'brightness': 100,
              'color_temp': 3000,
            };
      final fallbackMeta = item['metadata'] is Map
          ? Map<String, dynamic>.from(item['metadata'] as Map)
          : <String, dynamic>{'transport': 'phone_bluetooth_le'};

      if (!bleReady) {
        models.add(
          DeviceModel(
            id: 'phone_ble:$remoteId',
            provider: 'phone_ble',
            externalId: remoteId,
            name: fallbackName,
            deviceType: 'light',
            roomId: null,
            online: false,
            capabilities: fallbackCaps,
            state: fallbackState,
            metadata: fallbackMeta,
            updatedAt: DateTime.now().toUtc(),
          ),
        );
        continue;
      }

      final bleDevice =
          _devicesByRemoteId[remoteId] ?? BluetoothDevice.fromId(remoteId);
      _devicesByRemoteId[remoteId] = bleDevice;

      final probed = await _probeDevice(
        bleDevice,
        advertisedName: fallbackName,
      );
      models.add(probed);
    }

    if (models.isNotEmpty) {
      unawaited(_saveDevicesMetadata(models));
    }
    return models;
  }

  @override
  Stream<DeviceModel> get deviceUpdates => _updatesController.stream;

  void _configurePerDeviceQueue() {
    try {
      FlutterBluePlus.setOperationQueueMode(OperationQueueMode.perDevice);
    } catch (_) {
      // Ignore if BLE operations already started under default queue mode
    }
  }

  Future<void> _ensureReady() async {
    if (kIsWeb) {
      throw const LocalBleException(
        'Direct phone BLE is not supported on Web.',
      );
    }
    _configurePerDeviceQueue();

    if (Platform.isAndroid) {
      final statuses = await [
        Permission.bluetoothScan,
        Permission.bluetoothConnect,
      ].request();
      final scanGranted =
          statuses[Permission.bluetoothScan]?.isGranted ?? false;
      final connectGranted =
          statuses[Permission.bluetoothConnect]?.isGranted ?? false;
      if (!scanGranted || !connectGranted) {
        throw const LocalBleException(
          'Bluetooth permissions are required to scan and control nearby Hue lights.',
        );
      }
    }

    final supported = await FlutterBluePlus.isSupported;
    if (!supported) {
      throw const LocalBleException(
        'Bluetooth LE is not supported on this device.',
      );
    }

    final adapterState = await FlutterBluePlus.adapterState
        .where((s) => s != BluetoothAdapterState.unknown)
        .first
        .timeout(
          const Duration(seconds: 3),
          onTimeout: () => FlutterBluePlus.adapterStateNow,
        );
    if (adapterState != BluetoothAdapterState.on) {
      throw const LocalBleException(
        'Bluetooth is off. Turn on Bluetooth on your phone to discover Hue lights.',
      );
    }
  }

  bool _matchesHueScan(ScanResult result) {
    final adv = result.advertisementData;
    if (adv.serviceUuids.any((g) => isHueServiceUuid(g.str128))) {
      return true;
    }
    if (adv.serviceUuids.any((g) => isHueServiceUuid(g.str))) {
      return true;
    }
    if (adv.manufacturerData.containsKey(signifyManufacturerId)) {
      return true;
    }
    return false;
  }

  Map<String, BluetoothCharacteristic> _indexCharacteristics(
    List<BluetoothService> services,
  ) {
    final map = <String, BluetoothCharacteristic>{};
    for (final service in services) {
      for (final char in service.characteristics) {
        map[char.uuid.str128.toLowerCase()] = char;
      }
    }
    return map;
  }

  Future<DeviceModel> _probeDevice(
    BluetoothDevice bleDevice, {
    String? advertisedName,
    int? rssi,
  }) async {
    final remoteId = bleDevice.remoteId.str;
    _devicesByRemoteId[remoteId] = bleDevice;

    var name = (advertisedName != null && advertisedName.isNotEmpty)
        ? advertisedName
        : (bleDevice.platformName.isNotEmpty
              ? bleDevice.platformName
              : 'Philips Hue (${remoteId.length > 5 ? remoteId.substring(remoteId.length - 5) : remoteId})');

    var capabilities = <String>[
      'power',
      'brightness',
      'color_temp',
      'color_xy',
    ];
    final state = <String, dynamic>{
      'power': false,
      'brightness': 100,
      'color_temp': 3000,
    };
    final metadata = <String, dynamic>{
      'transport': 'phone_bluetooth_le',
      'address': remoteId,
      'paired': false,
      if (rssi != null) 'rssi': rssi,
    };

    try {
      if (!bleDevice.isConnected) {
        await bleDevice.connect(
          license: License.nonprofit,
          timeout: const Duration(seconds: 8),
        );
      }
      final services = await bleDevice.discoverServices();
      final chars = _indexCharacteristics(services);

      final detected = <String>[];
      if (chars.containsKey(huePowerCharUuid)) detected.add('power');
      if (chars.containsKey(hueBrightnessCharUuid)) detected.add('brightness');
      if (chars.containsKey(hueColorTempCharUuid)) detected.add('color_temp');
      if (chars.containsKey(hueColorXyCharUuid)) detected.add('color_xy');
      if (detected.isNotEmpty) {
        capabilities = detected;
      }

      if (chars.containsKey(huePowerCharUuid)) {
        final rawPower = await chars[huePowerCharUuid]!.read();
        state['power'] = rawPower.isNotEmpty && rawPower[0] != 0;
        metadata['paired'] = true;
      }
      if (chars.containsKey(hueBrightnessCharUuid)) {
        final rawBri = await chars[hueBrightnessCharUuid]!.read();
        state['brightness'] = hueBrightnessToPercent(rawBri);
      }
      if (chars.containsKey(hueColorTempCharUuid)) {
        final rawCt = await chars[hueColorTempCharUuid]!.read();
        final kelvin = hueMiredBytesToKelvin(rawCt);
        if (kelvin != null) {
          state['color_temp'] = kelvin;
        }
      }
      if (chars.containsKey(hueColorXyCharUuid)) {
        final rawXy = await chars[hueColorXyCharUuid]!.read();
        final xy = hueBytesToXy(rawXy);
        if (xy != null) {
          state['color_xy'] = xy;
        }
      }
      if (chars.containsKey(hueNameCharUuid)) {
        try {
          final rawName = await chars[hueNameCharUuid]!.read();
          final decoded = utf8
              .decode(rawName, allowMalformed: true)
              .replaceAll('\x00', '')
              .trim();
          if (decoded.isNotEmpty) {
            name = decoded;
          }
        } catch (_) {}
      }
      if (chars.containsKey(deviceModelCharUuid)) {
        try {
          final rawModel = await chars[deviceModelCharUuid]!.read();
          final model = utf8
              .decode(rawModel, allowMalformed: true)
              .replaceAll('\x00', '')
              .trim();
          if (model.isNotEmpty) {
            metadata['model'] = model;
          }
        } catch (_) {}
      }
    } catch (e) {
      metadata['probe_note'] = e.toString();
    }

    return DeviceModel(
      id: 'phone_ble:$remoteId',
      provider: 'phone_ble',
      externalId: remoteId,
      name: name,
      deviceType: 'light',
      roomId: null,
      online: true,
      capabilities: capabilities,
      state: state,
      metadata: metadata,
      updatedAt: DateTime.now().toUtc(),
    );
  }

  @override
  Future<List<DeviceModel>> scanAndProbe({
    Duration timeout = const Duration(seconds: 5),
  }) async {
    await _ensureReady();

    final found =
        <String, ({BluetoothDevice device, String? name, int? rssi})>{};

    final sub = FlutterBluePlus.scanResults.listen((results) {
      for (final r in results) {
        if (_matchesHueScan(r)) {
          final id = r.device.remoteId.str;
          final advName = r.advertisementData.advName;
          found[id] = (
            device: r.device,
            name: advName.isNotEmpty ? advName : r.device.platformName,
            rssi: r.rssi,
          );
        }
      }
    });

    try {
      await FlutterBluePlus.startScan(timeout: timeout);
      await FlutterBluePlus.isScanning
          .where((scanning) => !scanning)
          .first
          .timeout(
            timeout + const Duration(seconds: 2),
            onTimeout: () => false,
          );
    } finally {
      await sub.cancel();
      if (FlutterBluePlus.isScanningNow) {
        await FlutterBluePlus.stopScan();
      }
    }

    // Also include already-bonded Hue devices on Android even if not advertising
    if (Platform.isAndroid) {
      try {
        final bonded = await FlutterBluePlus.bondedDevices;
        for (final dev in bonded) {
          final lowerName = dev.platformName.toLowerCase();
          if ((lowerName.contains('hue') || lowerName.contains('philips')) &&
              !found.containsKey(dev.remoteId.str)) {
            found[dev.remoteId.str] = (
              device: dev,
              name: dev.platformName,
              rssi: null,
            );
          }
        }
      } catch (_) {}
    }

    final models = <DeviceModel>[];
    for (final entry in found.values) {
      models.add(
        await _probeDevice(
          entry.device,
          advertisedName: entry.name,
          rssi: entry.rssi,
        ),
      );
    }
    if (models.isNotEmpty) {
      await _saveDevicesMetadata(models);
    }
    return models;
  }

  void _emitIfWatcherActive(String remoteId, DeviceModel updated) {
    final watcher = _watchers[remoteId];
    if (watcher == null) return;
    watcher.latestModel = updated;
    if (!_updatesController.isClosed) {
      _updatesController.add(updated);
    }
  }

  Future<void> _attachGattNotifications(_WatchedBleBulb watcher) async {
    final bleDevice = watcher.bleDevice;
    final remoteId = bleDevice.remoteId.str;

    for (final sub in watcher.charSubs) {
      await sub.cancel();
    }
    watcher.charSubs.clear();

    if (!bleDevice.isConnected) return;

    final services = bleDevice.servicesList.isNotEmpty
        ? bleDevice.servicesList
        : await bleDevice.discoverServices();
    final chars = _indexCharacteristics(services);

    for (final uuid in hueNotifiableCharUuids) {
      final char = chars[uuid];
      if (char == null) continue;
      if (!char.properties.notify && !char.properties.indicate) continue;

      final sub = char.onValueReceived.listen((rawBytes) {
        final current = _watchers[remoteId]?.latestModel;
        if (current == null) return;
        final updated = applyHueCharacteristicUpdate(current, uuid, rawBytes);
        if (updated != null) {
          _emitIfWatcherActive(remoteId, updated);
        }
      });
      watcher.charSubs.add(sub);

      try {
        if (!char.isNotifying) {
          await char.setNotifyValue(true);
        }
      } catch (_) {
        // Fallback poll timer still keeps this characteristic synced
      }
    }
  }

  Future<void> _pollBulbState(_WatchedBleBulb watcher) async {
    final remoteId = watcher.bleDevice.remoteId.str;
    if (watcher.isRefreshing || _busyCommands.contains(remoteId)) return;
    if (!watcher.bleDevice.isConnected) return;

    watcher.isRefreshing = true;
    try {
      final services = watcher.bleDevice.servicesList.isNotEmpty
          ? watcher.bleDevice.servicesList
          : await watcher.bleDevice.discoverServices();
      final chars = _indexCharacteristics(services);

      var current = watcher.latestModel;
      var anyChanged = false;
      for (final uuid in hueNotifiableCharUuids) {
        final char = chars[uuid];
        if (char == null || !char.properties.read) continue;
        try {
          final rawBytes = await char.read(timeout: 5);
          final next = applyHueCharacteristicUpdate(current, uuid, rawBytes);
          if (next != null) {
            current = next;
            anyChanged = true;
          }
        } catch (_) {
          // Skip individual characteristic read errors
        }
      }
      if (anyChanged) {
        _emitIfWatcherActive(remoteId, current);
      }
    } catch (_) {
      // Connection may have dropped mid-poll; connectionState listener handles offline state
    } finally {
      watcher.isRefreshing = false;
    }
  }

  @override
  Future<void> startWatching(DeviceModel device) async {
    final remoteId = device.externalId;
    final existing = _watchers[remoteId];
    if (existing != null) {
      existing.latestModel = device;
      if (existing.bleDevice.isConnected && existing.charSubs.isEmpty) {
        await _attachGattNotifications(existing);
      }
      return;
    }

    final bleDevice =
        _devicesByRemoteId[remoteId] ?? BluetoothDevice.fromId(remoteId);
    _devicesByRemoteId[remoteId] = bleDevice;

    final watcher = _WatchedBleBulb(bleDevice: bleDevice, latestModel: device);
    _watchers[remoteId] = watcher;

    watcher.connectionSub = bleDevice.connectionState.listen((connState) async {
      final active = _watchers[remoteId];
      if (active == null) return;
      final isOnline = connState == BluetoothConnectionState.connected;
      if (active.latestModel.online != isOnline) {
        final updated = DeviceModel(
          id: active.latestModel.id,
          provider: active.latestModel.provider,
          externalId: active.latestModel.externalId,
          name: active.latestModel.name,
          deviceType: active.latestModel.deviceType,
          roomId: active.latestModel.roomId,
          online: isOnline,
          capabilities: active.latestModel.capabilities,
          state: active.latestModel.state,
          metadata: active.latestModel.metadata,
          updatedAt: DateTime.now().toUtc(),
        );
        _emitIfWatcherActive(remoteId, updated);
      }
      if (isOnline) {
        try {
          await _attachGattNotifications(active);
          await _pollBulbState(active);
        } catch (_) {}
      }
    });

    if (bleDevice.isConnected) {
      try {
        await _attachGattNotifications(watcher);
      } catch (_) {}
    }

    watcher.fallbackPollTimer = Timer.periodic(
      fallbackPollInterval,
      (_) => _pollBulbState(watcher),
    );
  }

  @override
  Future<void> stopWatching(String remoteId) async {
    final watcher = _watchers.remove(remoteId);
    if (watcher != null) {
      await watcher.cancelSubscriptions();
    }
  }

  @override
  Future<void> refreshWatchedDevices() async {
    final activeWatchers = List<_WatchedBleBulb>.from(_watchers.values);
    for (final watcher in activeWatchers) {
      if (!watcher.bleDevice.isConnected) {
        try {
          await watcher.bleDevice.connect(
            license: License.nonprofit,
            timeout: const Duration(seconds: 6),
          );
        } catch (_) {
          continue;
        }
      }
      await _pollBulbState(watcher);
    }
  }

  @override
  Future<void> stopWatchingAll() async {
    final activeWatchers = List<_WatchedBleBulb>.from(_watchers.values);
    _watchers.clear();
    for (final watcher in activeWatchers) {
      await watcher.cancelSubscriptions();
    }
  }

  @override
  Future<DeviceModel> executeCommand({
    required DeviceModel device,
    required String capability,
    required String action,
    Map<String, dynamic> params = const {},
  }) async {
    await _ensureReady();

    final newState = Map<String, dynamic>.from(device.state);
    final writes = <(String, List<int>)>[];

    if (capability == 'power') {
      if (action == 'turn_on') {
        newState['power'] = true;
        writes.add((huePowerCharUuid, const [0x01]));
      } else if (action == 'turn_off') {
        newState['power'] = false;
        writes.add((huePowerCharUuid, const [0x00]));
      } else if (action == 'toggle') {
        final target = !device.isOn;
        newState['power'] = target;
        writes.add((huePowerCharUuid, [target ? 0x01 : 0x00]));
      } else {
        throw LocalBleException('Unsupported power action: $action');
      }
    } else if (capability == 'brightness') {
      int level;
      if (action == 'set') {
        level = (params['level'] as num).round().clamp(0, 100);
      } else if (action == 'adjust') {
        final delta = (params['delta'] as num).round();
        level = (device.brightness + delta).clamp(0, 100);
      } else {
        throw LocalBleException('Unsupported brightness action: $action');
      }
      newState['brightness'] = level;
      if (level == 0) {
        newState['power'] = false;
        writes.add((huePowerCharUuid, const [0x00]));
      } else {
        newState['power'] = true;
        writes.add((huePowerCharUuid, const [0x01]));
        writes.add((hueBrightnessCharUuid, percentToHueBrightness(level)));
      }
    } else if (capability == 'color_temp') {
      if (action != 'set') {
        throw LocalBleException('Unsupported color_temp action: $action');
      }
      final kelvin = (params['kelvin'] as num).round().clamp(2000, 6500);
      newState['color_temp'] = kelvin;
      newState['power'] = true;
      writes.add((huePowerCharUuid, const [0x01]));
      writes.add((hueColorTempCharUuid, kelvinToHueMiredBytes(kelvin)));
    } else if (capability == 'color_xy') {
      if (action != 'set') {
        throw LocalBleException('Unsupported color_xy action: $action');
      }
      final x = (params['x'] as num).toDouble().clamp(0.0, 1.0);
      final y = (params['y'] as num).toDouble().clamp(0.0, 1.0);
      newState['color_xy'] = {
        'x': double.parse(x.toStringAsFixed(4)),
        'y': double.parse(y.toStringAsFixed(4)),
      };
      newState['power'] = true;
      writes.add((huePowerCharUuid, const [0x01]));
      writes.add((hueColorXyCharUuid, xyToHueBytes(x, y)));
    } else {
      throw LocalBleException('Unsupported Phone BLE capability: $capability');
    }

    final remoteId = device.externalId;
    final bleDevice =
        _devicesByRemoteId[remoteId] ?? BluetoothDevice.fromId(remoteId);
    _devicesByRemoteId[remoteId] = bleDevice;

    Future<void> performWrites() async {
      if (!bleDevice.isConnected) {
        await bleDevice.connect(
          license: License.nonprofit,
          timeout: const Duration(seconds: 10),
        );
      }
      final services = bleDevice.servicesList.isNotEmpty
          ? bleDevice.servicesList
          : await bleDevice.discoverServices();
      final chars = _indexCharacteristics(services);
      for (final (charUuid, payload) in writes) {
        final char = chars[charUuid];
        if (char == null) {
          throw LocalBleException(
            'Hue light does not expose characteristic $charUuid.',
          );
        }
        await char.write(payload, withoutResponse: false);
      }
    }

    _busyCommands.add(remoteId);
    try {
      try {
        await performWrites();
      } catch (firstErr) {
        // On Android, Hue bulbs require Bluetooth bonding before GATT writes succeed.
        if (Platform.isAndroid) {
          try {
            await bleDevice.createBond();
            await performWrites();
          } catch (bondErr) {
            throw LocalBleException(
              'Phone BLE write failed for ${device.name}: $bondErr. '
              'Put the Hue bulb in Bluetooth pairing mode (Hue app or power cycle) and pair it in Android Bluetooth settings.',
            );
          }
        } else {
          throw LocalBleException(
            'Phone BLE write failed for ${device.name}: $firstErr',
          );
        }
      }
    } finally {
      _busyCommands.remove(remoteId);
    }

    final updated = DeviceModel(
      id: device.id,
      provider: device.provider,
      externalId: device.externalId,
      name: device.name,
      deviceType: device.deviceType,
      roomId: device.roomId,
      online: true,
      capabilities: device.capabilities,
      state: newState,
      metadata: device.metadata,
      updatedAt: DateTime.now().toUtc(),
    );

    final watcher = _watchers[remoteId];
    if (watcher != null) {
      watcher.latestModel = updated;
    } else {
      unawaited(startWatching(updated));
    }

    return updated;
  }
}
