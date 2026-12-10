import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:home_assist_mobile/core/api_client.dart';
import 'package:home_assist_mobile/models/auth_models.dart';
import 'package:home_assist_mobile/models/device_models.dart';

void main() {
  group('DeviceModel parsing', () {
    test('parses Philips Hue BLE light and Samsung Smart TV payloads', () {
      final light = DeviceModel.fromJson({
        'id': 'dev-1',
        'provider': 'mock',
        'external_id': 'hue-ble-living-01',
        'name': 'Living Room Hue Light',
        'device_type': 'light',
        'room_id': 'room-1',
        'online': true,
        'capabilities': ['power', 'brightness', 'color_temp'],
        'state': {'power': true, 'brightness': 75, 'color_temp': 4000},
        'metadata_json': {'transport': 'bluetooth_le'},
        'updated_at': '2026-12-10T00:00:00Z',
      });

      expect(light.isOn, isTrue);
      expect(light.brightness, 75);
      expect(light.colorTemp, 4000);

      final tv = DeviceModel.fromJson({
        'id': 'dev-2',
        'provider': 'mock',
        'external_id': 'samsung-tv-living-01',
        'name': 'Samsung Smart TV',
        'device_type': 'tv',
        'room_id': 'room-1',
        'online': true,
        'capabilities': ['power', 'audio_volume', 'media_source'],
        'state': {
          'power': true,
          'volume': 32,
          'muted': false,
          'source': 'Netflix',
          'available_sources': ['HDMI1', 'Netflix'],
        },
        'metadata_json': {'transport': 'smartthings_and_wol'},
        'updated_at': '2026-12-10T00:00:00Z',
      });

      expect(tv.isOn, isTrue);
      expect(tv.volume, 32);
      expect(tv.mediaSource, 'Netflix');
      expect(tv.availableSources, contains('Netflix'));
    });

    test('parses PasskeyOptions and PasskeyCredentialModel payloads', () {
      final opts = PasskeyOptions.fromJson({
        'challenge_id': 'chal-1',
        'options': {'challenge': 'abc123', 'rpId': 'localhost'},
      });
      expect(opts.challengeId, 'chal-1');
      expect(opts.options['rpId'], 'localhost');

      final cred = PasskeyCredentialModel.fromJson({
        'id': 'pk-1',
        'credential_id': 'cred-b64',
        'device_name': 'Samsung Galaxy S24',
        'transports': ['internal', 'hybrid'],
        'sign_count': 3,
        'created_at': '2026-12-10T18:00:00Z',
        'last_used_at': '2026-12-10T19:00:00Z',
      });
      expect(cred.deviceName, 'Samsung Galaxy S24');
      expect(cred.transports, containsAll(['internal', 'hybrid']));
      expect(cred.signCount, 3);
      expect(cred.lastUsedAt, isNotNull);
    });
  });

  group('Cross-repo OpenAPI contract sync', () {
    test(
      'mobile endpoint paths exist in home-assist-backend/contracts/openapi.json',
      () {
        final contractFile = File(
          '../home-assist-backend/contracts/openapi.json',
        );
        if (!contractFile.existsSync()) {
          // Standalone CI checkout without sibling backend repo
          return;
        }
        final openapi =
            jsonDecode(contractFile.readAsStringSync()) as Map<String, dynamic>;
        final paths = (openapi['paths'] as Map<String, dynamic>).keys.toSet();

        final expectedEndpoints = [
          HomeAssistEndpoints.health,
          HomeAssistEndpoints.register,
          HomeAssistEndpoints.login,
          HomeAssistEndpoints.refresh,
          HomeAssistEndpoints.me,
          HomeAssistEndpoints.passkeyRegisterOptions,
          HomeAssistEndpoints.passkeyRegisterVerify,
          HomeAssistEndpoints.passkeyLoginOptions,
          HomeAssistEndpoints.passkeyLoginVerify,
          HomeAssistEndpoints.passkeys,
          '/api/v1/auth/passkeys/{passkey_id}',
          HomeAssistEndpoints.rooms,
          HomeAssistEndpoints.devices,
          HomeAssistEndpoints.discoverDevices,
          HomeAssistEndpoints.samsungTv,
          HomeAssistEndpoints.scenes,
          '/api/v1/devices/{device_id}/commands',
          '/api/v1/scenes/{scene_id}/execute',
        ];

        for (final path in expectedEndpoints) {
          expect(
            paths.contains(path),
            isTrue,
            reason: 'Backend OpenAPI contract is missing path $path',
          );
        }
      },
    );
  });
}
