import 'package:flutter_test/flutter_test.dart';

import 'package:home_assist_mobile/core/api_client.dart';
import 'package:home_assist_mobile/core/samsung_tv_service.dart';
import 'package:home_assist_mobile/features/dashboard/home_controller.dart';
import 'package:home_assist_mobile/models/device_models.dart';

class _FakeLocalSamsungTvClient implements LocalSamsungTvClient {
  int commandCalls = 0;

  @override
  Future<List<SamsungTvProbeResult>> scanLan({
    Duration timeout = const Duration(seconds: 2),
  }) async => const [
    SamsungTvProbeResult(
      host: '192.168.1.42',
      name: '32" Smart Monitor M7',
      modelName: 'LS32BM700UPXEN',
      mac: 'AA:BB:CC:DD:EE:FF',
      powerOn: true,
    ),
  ];

  @override
  Future<SamsungTvProbeResult?> probeHost(String host) async =>
      const SamsungTvProbeResult(
        host: '192.168.1.42',
        name: '32" Smart Monitor M7',
        modelName: 'LS32BM700UPXEN',
        mac: 'AA:BB:CC:DD:EE:FF',
        powerOn: true,
      );

  @override
  Future<List<DeviceModel>> loadSavedTvs() async => const [];

  @override
  Future<DeviceModel> pairAndSaveTv({
    required String host,
    String? mac,
    String? name,
  }) async {
    return DeviceModel(
      id: 'phone_samsung_tv:$host',
      provider: 'phone_samsung_tv',
      externalId: host,
      name: name?.isNotEmpty == true ? name! : '32" Smart Monitor M7',
      deviceType: 'tv',
      roomId: null,
      online: true,
      capabilities: const ['power', 'audio_volume', 'media_source'],
      state: const {
        'power': true,
        'volume': 20,
        'muted': false,
        'source': 'Home',
        'available_sources': samsungDefaultSources,
      },
      metadata: {'mac': mac ?? 'AA:BB:CC:DD:EE:FF', 'paired': true},
      updatedAt: DateTime.utc(2026, 12, 10),
    );
  }

  @override
  Future<DeviceModel> executeCommand({
    required DeviceModel device,
    required String capability,
    required String action,
    Map<String, dynamic> params = const {},
  }) async {
    commandCalls++;
    final next = Map<String, dynamic>.from(device.state);
    if (capability == 'media_source' && action == 'select') {
      next['source'] = params['source'];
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
      state: next,
      metadata: device.metadata,
      updatedAt: DateTime.utc(2026, 12, 10),
    );
  }
}

void main() {
  group('Dart Samsung TV LAN helpers', () {
    test('builds valid 102-byte Wake-on-LAN magic packet', () {
      expect(normalizeMacAddress('aa-bb-cc-dd-ee-ff'), 'AA:BB:CC:DD:EE:FF');
      final packet = buildWolMagicPacket('AA:BB:CC:DD:EE:FF');
      expect(packet.length, 102);
      expect(packet.sublist(0, 6), [0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF]);
      expect(packet.sublist(6, 12), [0xAA, 0xBB, 0xCC, 0xDD, 0xEE, 0xFF]);
    });

    test('parses Samsung REST info JSON and unescapes HTML entities', () {
      final info = parseSamsungTvInfoJson('192.168.1.42', {
        'device': {
          'name': '[TV] 32&quot; Smart Monitor M7',
          'modelName': 'LS32BM700UPXEN',
          'wifiMac': 'aa:bb:cc:dd:ee:ff',
          'PowerState': 'on',
          'TokenAuthSupport': 'true',
        },
      });
      expect(info, isNotNull);
      expect(info!.name, '32" Smart Monitor M7');
      expect(info.mac, 'AA:BB:CC:DD:EE:FF');
      expect(info.powerOn, isTrue);
      expect(info.tokenAuthSupport, isTrue);
    });

    test(
      'resolves active Samsung source from visible OTT app and lastSource',
      () {
        expect(
          resolveSamsungActiveSource(
            visibleApp: 'YouTube',
            lastSource: 'HDMI',
            powerOn: true,
          ),
          'YouTube',
        );
        // Left YouTube for HDMI/external input -> no visible OTT app => HDMI
        expect(
          resolveSamsungActiveSource(
            visibleApp: null,
            lastSource: 'YouTube',
            powerOn: true,
          ),
          'HDMI',
        );
        // Explicit Home preserved when no OTT app is visible
        expect(
          resolveSamsungActiveSource(
            visibleApp: null,
            lastSource: 'Home',
            powerOn: true,
          ),
          'Home',
        );
        // Unknown on first load with no visible OTT app => HDMI (not hardcoded Home)
        expect(
          resolveSamsungActiveSource(
            visibleApp: null,
            lastSource: null,
            powerOn: true,
          ),
          'HDMI',
        );
        // Standby preserves lastSource or HDMI
        expect(
          resolveSamsungActiveSource(
            visibleApp: null,
            lastSource: 'Netflix',
            powerOn: false,
          ),
          'Netflix',
        );
      },
    );

    test('builds NATIVE_LAUNCH app payload and validates MAC', () {
      final launch = buildSamsungLaunchAppPayload(samsungTizenApps['YouTube']!);
      expect(launch['params']['data']['action_type'], 'NATIVE_LAUNCH');
      expect(launch['params']['data']['appId'], '111299001912');

      final key = buildSamsungRemoteKeyPayload('KEY_HOME');
      expect(key['params']['DataOfCmd'], 'KEY_HOME');

      expect(() => normalizeMacAddress('not-a-mac'), throwsFormatException);
    });
  });

  group('Hybrid Phone Samsung TV routing', () {
    test(
      'pairs TV directly on phone LAN, hides mock TV, and routes commands locally',
      () async {
        final fakeTv = _FakeLocalSamsungTvClient();
        final api = HomeAssistApiClient(baseUrl: 'http://127.0.0.1:1');
        final controller = HomeController(api, localSamsungTvClient: fakeTv);

        // Seed mock TV
        controller.state = HomeState(
          devices: [
            DeviceModel(
              id: 'mock-tv',
              provider: 'mock',
              externalId: 'samsung-tv-living-01',
              name: 'Samsung Smart TV',
              deviceType: 'tv',
              roomId: 'r1',
              online: true,
              capabilities: const ['power', 'audio_volume', 'media_source'],
              state: const {'power': false, 'volume': 20},
              metadata: const {},
              updatedAt: DateTime.utc(2026, 12, 10),
            ),
          ],
        );

        final tv = await controller.addSamsungTv(host: '192.168.1.42');
        expect(tv.provider, 'phone_samsung_tv');
        expect(tv.metadata['mac'], 'AA:BB:CC:DD:EE:FF');
        expect(controller.state.devices.any((d) => d.id == 'mock-tv'), isFalse);

        final updated = await controller.sendCommand(
          deviceId: tv.id,
          capability: 'media_source',
          action: 'select',
          params: {'source': 'YouTube'},
        );
        expect(fakeTv.commandCalls, 1);
        expect(updated.mediaSource, 'YouTube');

        // Double-tapping power while TV power transition is in cooldown must only execute once
        await controller.sendCommand(
          deviceId: tv.id,
          capability: 'power',
          action: 'turn_off',
        );
        expect(controller.state.powerCooldownDeviceIds, contains(tv.id));
        await controller.sendCommand(
          deviceId: tv.id,
          capability: 'power',
          action: 'turn_on',
        );
        expect(
          fakeTv.commandCalls,
          2,
        ); // 1 YouTube + 1 power (second power tap dropped)
        controller.dispose();
      },
    );
  });
}
