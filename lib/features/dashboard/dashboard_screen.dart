import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:home_assist_mobile/features/auth/auth_controller.dart';
import 'package:home_assist_mobile/features/auth/passkey_management_sheet.dart';
import 'package:home_assist_mobile/features/dashboard/home_controller.dart';
import 'package:home_assist_mobile/features/dashboard/widgets/add_samsung_tv_dialog.dart';
import 'package:home_assist_mobile/features/dashboard/widgets/light_device_card.dart';
import 'package:home_assist_mobile/features/dashboard/widgets/tv_device_card.dart';

class DashboardScreen extends ConsumerStatefulWidget {
  const DashboardScreen({super.key});

  @override
  ConsumerState<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends ConsumerState<DashboardScreen>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    Future.microtask(() {
      final token = ref.read(authControllerProvider).session?.accessToken;
      ref.read(homeControllerProvider.notifier).loadAll(accessToken: token);
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      ref.read(homeControllerProvider.notifier).refreshBleDevices();
    }
  }

  @override
  Widget build(BuildContext context) {
    final home = ref.watch(homeControllerProvider);
    final auth = ref.watch(authControllerProvider);
    final controller = ref.read(homeControllerProvider.notifier);

    Future<void> dispatchCommand({
      required String deviceId,
      required String capability,
      required String action,
      Map<String, dynamic> params = const {},
    }) async {
      try {
        await controller.sendCommand(
          deviceId: deviceId,
          capability: capability,
          action: action,
          params: params,
        );
      } catch (_) {
        // Error message is already surfaced via HomeState.error banner
      }
    }

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Home Assist'),
            Text(
              home.wsConnected ? 'Live sync connected' : 'Offline / polling',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: home.wsConnected
                    ? Colors.greenAccent
                    : Colors.orangeAccent,
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Scan / Discover Devices',
            icon: home.isDiscovering
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.bluetooth_searching_rounded),
            onPressed: home.isDiscovering
                ? null
                : () async {
                    final count = await controller.discoverDevices(
                      accessToken: auth.session?.accessToken,
                    );
                    if (!context.mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text('Discovery complete ($count devices).'),
                      ),
                    );
                  },
          ),
          IconButton(
            tooltip: 'Pair Samsung TV',
            icon: const Icon(Icons.add_to_queue_rounded),
            onPressed: () => showAddSamsungTvSheet(context),
          ),
          IconButton(
            tooltip: 'Passkeys',
            icon: const Icon(Icons.key_rounded),
            onPressed: () => showPasskeyManagementSheet(context),
          ),
          IconButton(
            tooltip: 'Refresh',
            icon: const Icon(Icons.refresh_rounded),
            onPressed: () =>
                controller.loadAll(accessToken: auth.session?.accessToken),
          ),
          IconButton(
            tooltip: 'Sign out',
            icon: const Icon(Icons.logout_rounded),
            onPressed: () async {
              await controller.disconnectRealtime();
              await controller.stopBleStreams();
              await ref.read(authControllerProvider.notifier).logout();
            },
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () =>
            controller.loadAll(accessToken: auth.session?.accessToken),
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (home.error != null) ...[
              Card(
                color: Theme.of(context).colorScheme.errorContainer,
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Text(
                    home.error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.onErrorContainer,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 12),
            ],
            // Room filter strip
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  FilterChip(
                    label: const Text('All Rooms'),
                    selected: home.selectedRoomId == null,
                    onSelected: (_) => controller.selectRoom(null),
                  ),
                  const SizedBox(width: 8),
                  ...home.rooms.map(
                    (room) => Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: FilterChip(
                        label: Text(room.name),
                        selected: home.selectedRoomId == room.id,
                        onSelected: (_) => controller.selectRoom(room.id),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            if (home.scenes.isNotEmpty) ...[
              const SizedBox(height: 16),
              Text(
                'Scenes',
                style: Theme.of(
                  context,
                ).textTheme.titleSmall?.copyWith(color: Colors.white70),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                children: home.scenes
                    .map(
                      (scene) => ActionChip(
                        avatar: const Icon(Icons.auto_awesome, size: 16),
                        label: Text(scene.name),
                        onPressed: () => controller.executeScene(scene.id),
                      ),
                    )
                    .toList(),
              ),
            ],
            const SizedBox(height: 16),
            if (home.isLoading && home.devices.isEmpty)
              const Center(
                child: Padding(
                  padding: EdgeInsets.all(48),
                  child: CircularProgressIndicator(),
                ),
              )
            else if (home.visibleDevices.isEmpty)
              const Center(
                child: Padding(
                  padding: EdgeInsets.all(48),
                  child: Text('No smart devices found yet.'),
                ),
              )
            else
              ...home.visibleDevices.map((device) {
                if (device.deviceType == 'tv') {
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: TvDeviceCard(
                      device: device,
                      isBusy: home.busyDeviceIds.contains(device.id),
                      isPowerTransitioning: home.powerCooldownDeviceIds
                          .contains(device.id),
                      onTogglePower: (on) => dispatchCommand(
                        deviceId: device.id,
                        capability: 'power',
                        action: on ? 'turn_on' : 'turn_off',
                      ),
                      onSetVolume: (vol) => dispatchCommand(
                        deviceId: device.id,
                        capability: 'audio_volume',
                        action: 'set',
                        params: {'volume': vol},
                      ),
                      onAdjustVolume: (delta) => dispatchCommand(
                        deviceId: device.id,
                        capability: 'audio_volume',
                        action: 'adjust',
                        params: {'delta': delta},
                      ),
                      onToggleMute: (muted) => dispatchCommand(
                        deviceId: device.id,
                        capability: 'audio_volume',
                        action: 'set_mute',
                        params: {'muted': muted},
                      ),
                      onSelectSource: (source) => dispatchCommand(
                        deviceId: device.id,
                        capability: 'media_source',
                        action: 'select',
                        params: {'source': source},
                      ),
                      onSendKey: (key) => dispatchCommand(
                        deviceId: device.id,
                        capability: 'media_source',
                        action: 'send_key',
                        params: {'key': key},
                      ),
                    ),
                  );
                }
                return Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: LightDeviceCard(
                    device: device,
                    onTogglePower: (on) => dispatchCommand(
                      deviceId: device.id,
                      capability: 'power',
                      action: on ? 'turn_on' : 'turn_off',
                    ),
                    onSetBrightness: (level) => dispatchCommand(
                      deviceId: device.id,
                      capability: 'brightness',
                      action: 'set',
                      params: {'level': level},
                    ),
                    onSetColorTemp: (kelvin) => dispatchCommand(
                      deviceId: device.id,
                      capability: 'color_temp',
                      action: 'set',
                      params: {'kelvin': kelvin},
                    ),
                    onSetColorXy: (x, y) => dispatchCommand(
                      deviceId: device.id,
                      capability: 'color_xy',
                      action: 'set',
                      params: {'x': x, 'y': y},
                    ),
                  ),
                );
              }),
          ],
        ),
      ),
    );
  }
}
