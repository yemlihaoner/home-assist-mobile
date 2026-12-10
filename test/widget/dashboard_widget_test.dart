import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:home_assist_mobile/core/app_theme.dart';
import 'package:home_assist_mobile/core/token_storage.dart';
import 'package:home_assist_mobile/features/auth/auth_controller.dart';
import 'package:home_assist_mobile/features/dashboard/widgets/light_device_card.dart';
import 'package:home_assist_mobile/features/dashboard/widgets/tv_device_card.dart';
import 'package:home_assist_mobile/main.dart';
import 'package:home_assist_mobile/models/device_models.dart';

void main() {
  testWidgets('AuthScreen renders sign-in form and Passkey button', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          tokenStorageProvider.overrideWithValue(InMemoryTokenStorage()),
        ],
        child: const HomeAssistApp(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Home Assist'), findsOneWidget);
    expect(find.text('Sign In'), findsOneWidget);
    expect(find.text('Sign in with Passkey'), findsOneWidget);
  });

  testWidgets('LightDeviceCard and TvDeviceCard dispatch user interactions', (
    tester,
  ) async {
    bool? toggledLight;
    String? selectedSource;
    (double, double)? selectedColorXy;
    String? sentRemoteKey;

    final light = DeviceModel(
      id: 'l1',
      provider: 'phone_ble',
      externalId: 'hue-1',
      name: 'Living Room Hue Light',
      deviceType: 'light',
      roomId: 'r1',
      online: true,
      capabilities: const ['power', 'brightness', 'color_temp', 'color_xy'],
      state: const {'power': false, 'brightness': 50, 'color_temp': 3000},
      metadata: const {},
      updatedAt: DateTime.utc(2026, 12, 10),
    );

    final tv = DeviceModel(
      id: 't1',
      provider: 'samsung_tv',
      externalId: '192.168.1.42',
      name: 'Samsung Smart TV',
      deviceType: 'tv',
      roomId: 'r1',
      online: true,
      capabilities: const ['power', 'audio_volume', 'media_source'],
      state: const {
        'power': true,
        'volume': 25,
        'muted': false,
        'source': 'HDMI1',
        'available_sources': ['HDMI1', 'Netflix'],
      },
      metadata: const {},
      updatedAt: DateTime.utc(2026, 12, 10),
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: Scaffold(
          body: ListView(
            children: [
              LightDeviceCard(
                device: light,
                onTogglePower: (v) => toggledLight = v,
                onSetBrightness: (_) {},
                onSetColorTemp: (_) {},
                onSetColorXy: (x, y) => selectedColorXy = (x, y),
              ),
              TvDeviceCard(
                device: tv,
                onTogglePower: (_) {},
                onSetVolume: (_) {},
                onToggleMute: (_) {},
                onSelectSource: (s) => selectedSource = s,
                onSendKey: (k) => sentRemoteKey = k,
              ),
            ],
          ),
        ),
      ),
    );

    expect(find.text('Living Room Hue Light'), findsOneWidget);
    expect(find.text('Phone BLE • Live'), findsOneWidget);
    expect(find.text('Samsung Smart TV'), findsOneWidget);
    expect(find.text('Samsung LAN'), findsOneWidget);

    await tester.tap(find.byType(Switch).first);
    await tester.pump();
    expect(toggledLight, isTrue);

    await tester.tap(find.byTooltip('Red'));
    await tester.pump();
    expect(selectedColorXy, isNotNull);

    await tester.tap(find.text('Netflix'));
    await tester.pump();
    expect(selectedSource, 'Netflix');

    await tester.tap(find.text('Back'));
    await tester.pump();
    expect(sentRemoteKey, 'KEY_RETURN');
  });

  testWidgets('TvDeviceCard disables power switch during power transition', (
    tester,
  ) async {
    var tapped = false;
    final tv = DeviceModel(
      id: 't2',
      provider: 'phone_samsung_tv',
      externalId: '192.168.1.42',
      name: '32" Smart Monitor M7',
      deviceType: 'tv',
      roomId: null,
      online: true,
      capabilities: const ['power', 'audio_volume', 'media_source'],
      state: const {
        'power': true,
        'volume': 20,
        'muted': false,
        'source': 'HDMI',
        'available_sources': ['HDMI', 'YouTube'],
      },
      metadata: const {},
      updatedAt: DateTime.utc(2026, 12, 10),
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: Scaffold(
          body: TvDeviceCard(
            device: tv,
            isPowerTransitioning: true,
            onTogglePower: (_) => tapped = true,
            onSetVolume: (_) {},
            onToggleMute: (_) {},
            onSelectSource: (_) {},
          ),
        ),
      ),
    );

    expect(find.text('Phone LAN • Live'), findsOneWidget);
    expect(find.text('Turning on...'), findsOneWidget);
    await tester.tap(find.byType(Switch));
    await tester.pump();
    expect(tapped, isFalse);
  });
}
