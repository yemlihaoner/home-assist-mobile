import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:home_assist_mobile/core/api_client.dart';
import 'package:home_assist_mobile/core/token_storage.dart';
import 'package:home_assist_mobile/features/auth/auth_controller.dart';
import 'package:home_assist_mobile/features/dashboard/home_controller.dart';

/// Live cross-repo integration test exercising:
///   Flutter (AuthController + HomeController + Dio + WebSocketChannel)
///     <-> Real running `home-assist-backend` FastAPI Hub
///     <-> Alexa Smart Home v3 directive endpoint triggering live WS push back to Flutter
///
/// Run via: `./scripts/run_cross_repo_tests.sh`
void main() {
  final baseUrl =
      const String.fromEnvironment(
        'HOME_ASSIST_TEST_BASE_URL',
        defaultValue: '',
      ).isNotEmpty
      ? const String.fromEnvironment('HOME_ASSIST_TEST_BASE_URL')
      : (Platform.environment['HOME_ASSIST_TEST_BASE_URL'] ?? '');

  test(
    'Full-stack Flutter <-> FastAPI Backend <-> Alexa live WebSocket integration',
    () async {
      if (baseUrl.isEmpty) {
        fail(
          'HOME_ASSIST_TEST_BASE_URL is not set. Run ./scripts/run_cross_repo_tests.sh',
        );
      }

      final apiClient = HomeAssistApiClient(baseUrl: baseUrl);
      final tokenStorage = InMemoryTokenStorage();
      final authController = AuthController(
        apiClient: apiClient,
        tokenStorage: tokenStorage,
      );
      final homeController = HomeController(apiClient);

      addTearDown(() async {
        await homeController.disconnectRealtime();
        homeController.dispose();
        authController.dispose();
      });

      // 1. Health check against live FastAPI hub
      final health = await apiClient.checkHealth();
      expect(health['status'], 'ok');

      // 2. Register & authenticate via real AuthController
      final uniqueEmail =
          'flutter-e2e-${DateTime.now().microsecondsSinceEpoch}@example.com';
      await authController.register(
        email: uniqueEmail,
        password: 'StrongPassword123!',
        displayName: 'Samsung Phone User',
      );
      expect(authController.state.isAuthenticated, isTrue);
      expect(authController.state.error, isNull);
      expect(await tokenStorage.getAccessToken(), isNotNull);

      final accessToken = authController.state.session!.accessToken;

      // 3. Load rooms, devices & connect real WebSocket stream
      await homeController.loadAll(accessToken: accessToken);
      expect(homeController.state.error, isNull);
      expect(homeController.state.wsConnected, isTrue);
      expect(homeController.state.rooms.length, greaterThanOrEqualTo(2));
      expect(homeController.state.devices.length, 3);

      final hueLight = homeController.state.devices.firstWhere(
        (d) => d.externalId == 'hue-ble-living-01',
      );
      final samsungTv = homeController.state.devices.firstWhere(
        (d) => d.externalId == 'samsung-tv-living-01',
      );

      // 4. Control Hue light from Flutter -> Backend
      final updatedHue = await homeController.sendCommand(
        deviceId: hueLight.id,
        capability: 'brightness',
        action: 'set',
        params: {'level': 55},
      );
      expect(updatedHue.isOn, isTrue);
      expect(updatedHue.brightness, 55);

      // 5. Control Samsung TV from Flutter -> Backend
      final updatedTv = await homeController.sendCommand(
        deviceId: samsungTv.id,
        capability: 'media_source',
        action: 'select',
        params: {'source': 'YouTube'},
      );
      expect(updatedTv.isOn, isTrue);
      expect(updatedTv.mediaSource, 'YouTube');

      // 6. Create & execute a Scene across both devices
      final scene = await apiClient.createScene(
        name: 'Evening Chill ${DateTime.now().millisecondsSinceEpoch}',
        actions: [
          {
            'device_id': hueLight.id,
            'capability': 'color_temp',
            'action': 'set',
            'params': {'kelvin': 2700},
          },
          {
            'device_id': samsungTv.id,
            'capability': 'audio_volume',
            'action': 'set',
            'params': {'volume': 28},
          },
        ],
      );
      await homeController.executeScene(scene.id);
      final afterSceneTv = homeController.state.devices.firstWhere(
        (d) => d.id == samsungTv.id,
      );
      expect(afterSceneTv.volume, 28);

      // 7. Simulate an external Alexa voice directive hitting the backend
      //    and assert Flutter's HomeController receives the live WebSocket update!
      final externalDio = Dio(
        BaseOptions(
          baseUrl: baseUrl,
          headers: {
            'Content-Type': 'application/json',
            'Authorization': 'Bearer $accessToken',
          },
        ),
      );
      final alexaResp = await externalDio.post<Map<String, dynamic>>(
        '/api/v1/alexa/directives',
        data: {
          'directive': {
            'header': {
              'namespace': 'Alexa.BrightnessController',
              'name': 'SetBrightness',
              'payloadVersion': '3',
              'messageId': 'flutter-cross-repo-01',
              'correlationToken': 'corr-1',
            },
            'endpoint': {'endpointId': hueLight.id},
            'payload': {'brightness': 90},
          },
        },
      );
      expect(alexaResp.statusCode, 200);
      expect(alexaResp.data?['event']?['header']?['name'], 'Response');

      // Wait up to 3s for HomeController's WebSocket listener to update state
      final deadline = DateTime.now().add(const Duration(seconds: 3));
      while (DateTime.now().isBefore(deadline)) {
        final liveHue = homeController.state.devices.firstWhere(
          (d) => d.id == hueLight.id,
        );
        if (liveHue.brightness == 90) break;
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }

      final syncedHue = homeController.state.devices.firstWhere(
        (d) => d.id == hueLight.id,
      );
      expect(syncedHue.brightness, 90);
      expect(syncedHue.isOn, isTrue);
    },
    timeout: const Timeout(Duration(seconds: 30)),
  );
}
