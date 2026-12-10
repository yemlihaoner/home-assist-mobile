import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'package:home_assist_mobile/core/api_client.dart';
import 'package:home_assist_mobile/core/hue_ble_service.dart';
import 'package:home_assist_mobile/features/dashboard/home_controller.dart';
import 'package:home_assist_mobile/models/device_models.dart';

class _FakeLocalHueBleClient implements LocalHueBleClient {
  int commandCalls = 0;
  int refreshCalls = 0;
  final Set<String> watchedIds = {};
  final StreamController<DeviceModel> _controller =
      StreamController<DeviceModel>.broadcast();

  @override
  Stream<DeviceModel> get deviceUpdates => _controller.stream;

  @override
  Future<List<DeviceModel>> loadSavedDevices() async => const [];

  void emitExternalUpdate(DeviceModel updated) {
    _controller.add(updated);
  }

  @override
  Future<List<DeviceModel>> scanAndProbe({
    Duration timeout = const Duration(seconds: 5),
  }) async {
    return [
      DeviceModel(
        id: 'phone_ble:AA:BB:CC:DD:EE:FF',
        provider: 'phone_ble',
        externalId: 'AA:BB:CC:DD:EE:FF',
        name: 'Hue filament bulb',
        deviceType: 'light',
        roomId: null,
        online: true,
        capabilities: const ['power', 'brightness', 'color_temp'],
        state: const {'power': false, 'brightness': 50, 'color_temp': 2700},
        metadata: const {'transport': 'phone_bluetooth_le'},
        updatedAt: DateTime.utc(2026, 12, 10),
      ),
    ];
  }

  @override
  Future<DeviceModel> executeCommand({
    required DeviceModel device,
    required String capability,
    required String action,
    Map<String, dynamic> params = const {},
  }) async {
    commandCalls++;
    final nextState = Map<String, dynamic>.from(device.state);
    if (capability == 'power') {
      nextState['power'] = action == 'turn_on';
    }
    return DeviceModel(
      id: device.id,
      provider: device.provider,
      externalId: device.externalId,
      name: device.name,
      deviceType: device.deviceType,
      roomId: device.roomId,
      online: true,
      capabilities: device.capabilities,
      state: nextState,
      metadata: device.metadata,
      updatedAt: DateTime.utc(2026, 12, 10),
    );
  }

  @override
  Future<void> startWatching(DeviceModel device) async {
    watchedIds.add(device.externalId);
  }

  @override
  Future<void> stopWatching(String remoteId) async {
    watchedIds.remove(remoteId);
  }

  @override
  Future<void> refreshWatchedDevices() async {
    refreshCalls++;
  }

  @override
  Future<void> stopWatchingAll() async {
    watchedIds.clear();
  }

  Future<void> close() => _controller.close();
}

void main() {
  group('Dart Hue BLE binary codecs', () {
    test('round-trips brightness, color temperature mireds, and CIE XY', () {
      expect(percentToHueBrightness(100), [254]);
      expect(percentToHueBrightness(50), [127]);
      expect(hueBrightnessToPercent([254]), 100);
      expect(hueBrightnessToPercent([127]), 50);

      final ctBytes = kelvinToHueMiredBytes(4000);
      expect(ctBytes, [0xFA, 0x00]); // 250 little-endian
      expect(hueMiredBytesToKelvin(ctBytes), 4000);
      expect(hueMiredBytesToKelvin([0xFF, 0xFF]), isNull);

      final xyBytes = xyToHueBytes(0.5, 0.25);
      final xy = hueBytesToXy(xyBytes);
      expect(xy, isNotNull);
      expect(xy!['x'], closeTo(0.5, 0.001));
      expect(xy['y'], closeTo(0.25, 0.001));
      expect(hueBytesToXy([0xFF, 0xFF, 0xFF, 0xFF]), isNull);
    });

    test('recognizes Signify 0xFE0F and Hue Light Control UUIDs', () {
      expect(isHueServiceUuid('0000fe0f-0000-1000-8000-00805f9b34fb'), isTrue);
      expect(isHueServiceUuid('FE0F'), isTrue);
      expect(isHueServiceUuid('932c32bd-0000-47a2-835a-a8d455b859dd'), isTrue);
      expect(isHueServiceUuid('0000180f-0000-1000-8000-00805f9b34fb'), isFalse);
    });

    test(
      'applyHueCharacteristicUpdate patches state and ignores duplicates',
      () {
        final base = DeviceModel(
          id: 'phone_ble:1',
          provider: 'phone_ble',
          externalId: '1',
          name: 'Hue Bulb',
          deviceType: 'light',
          roomId: null,
          online: true,
          capabilities: const ['power', 'brightness', 'color_temp', 'color_xy'],
          state: const {'power': false, 'brightness': 50, 'color_temp': 2700},
          metadata: const {},
          updatedAt: DateTime.utc(2026, 12, 10),
        );

        // Unchanged power=false returns null
        expect(
          applyHueCharacteristicUpdate(base, huePowerCharUuid, [0x00]),
          isNull,
        );

        // External power=true update (e.g. Alexa turned bulb on)
        final on = applyHueCharacteristicUpdate(base, huePowerCharUuid, [0x01]);
        expect(on, isNotNull);
        expect(on!.isOn, isTrue);

        // External brightness update to 80%
        final bright = applyHueCharacteristicUpdate(
          on,
          hueBrightnessCharUuid,
          percentToHueBrightness(80),
        );
        expect(bright, isNotNull);
        expect(bright!.brightness, 80);

        // External color temp update to 4000K
        final ct = applyHueCharacteristicUpdate(
          bright,
          hueColorTempCharUuid,
          kelvinToHueMiredBytes(4000),
        );
        expect(ct, isNotNull);
        expect(ct!.colorTemp, 4000);
      },
    );
  });

  group('Hybrid HomeController routing & live BLE stream', () {
    test(
      'discovers Phone BLE lights, streams external Alexa updates, and cleans up watchers',
      () async {
        final fakeBle = _FakeLocalHueBleClient();
        addTearDown(fakeBle.close);

        // Point API client at unreachable port to prove phone_ble works independently
        final api = HomeAssistApiClient(baseUrl: 'http://127.0.0.1:1');
        final controller = HomeController(api, localHueBleClient: fakeBle);

        final count = await controller.discoverDevices();
        expect(count, 1);
        expect(controller.state.devices.first.provider, 'phone_ble');
        expect(fakeBle.watchedIds, contains('AA:BB:CC:DD:EE:FF'));

        // Direct local command
        final updated = await controller.sendCommand(
          deviceId: 'phone_ble:AA:BB:CC:DD:EE:FF',
          capability: 'power',
          action: 'turn_on',
        );
        expect(fakeBle.commandCalls, 1);
        expect(updated.isOn, isTrue);

        // Simulate external change from Alexa turning the bulb off & brightness to 25%
        final externalChange = applyHueCharacteristicUpdate(
          applyHueCharacteristicUpdate(
            controller.state.devices.first,
            huePowerCharUuid,
            [0x00],
          )!,
          hueBrightnessCharUuid,
          percentToHueBrightness(25),
        )!;
        fakeBle.emitExternalUpdate(externalChange);
        await Future<void>.delayed(Duration.zero);

        expect(controller.state.devices.first.isOn, isFalse);
        expect(controller.state.devices.first.brightness, 25);

        // Foreground resume refresh triggers watched BLE refresh
        await controller.refreshBleDevices();
        expect(fakeBle.refreshCalls, 1);

        // Stopping BLE streams cleans up watchers
        await controller.stopBleStreams();
        expect(fakeBle.watchedIds, isEmpty);
      },
    );

    test(
      'hides mock lights when real BLE lamps are connected while keeping mock TV',
      () async {
        final fakeBle = _FakeLocalHueBleClient();
        addTearDown(fakeBle.close);

        final api = HomeAssistApiClient(baseUrl: 'http://127.0.0.1:1');
        final controller = HomeController(api, localHueBleClient: fakeBle);

        // Seed state with mock light + mock TV (as returned by hub before BLE scan)
        controller.state = HomeState(
          devices: [
            DeviceModel(
              id: 'mock-light-1',
              provider: 'mock',
              externalId: 'hue-ble-living-01',
              name: 'Living Room Hue Light',
              deviceType: 'light',
              roomId: 'r1',
              online: true,
              capabilities: const ['power', 'brightness'],
              state: const {'power': false, 'brightness': 80},
              metadata: const {},
              updatedAt: DateTime.utc(2026, 12, 10),
            ),
            DeviceModel(
              id: 'mock-tv-1',
              provider: 'mock',
              externalId: 'samsung-tv-living-01',
              name: 'Samsung Smart TV',
              deviceType: 'tv',
              roomId: 'r1',
              online: true,
              capabilities: const ['power', 'audio_volume'],
              state: const {'power': false, 'volume': 20},
              metadata: const {},
              updatedAt: DateTime.utc(2026, 12, 10),
            ),
          ],
        );

        // Discovering real Phone BLE lamps replaces mock lights, keeps mock TV
        await controller.discoverDevices();
        expect(
          controller.state.devices.where((d) => d.deviceType == 'light').length,
          1,
        );
        expect(
          controller.state.devices
              .firstWhere((d) => d.deviceType == 'light')
              .provider,
          'phone_ble',
        );
        expect(
          controller.state.devices.any((d) => d.id == 'mock-light-1'),
          isFalse,
        );
        expect(
          controller.state.devices.any((d) => d.id == 'mock-tv-1'),
          isTrue,
        );
      },
    );
  });
}
