import 'package:flutter/material.dart';

import 'package:home_assist_mobile/models/device_models.dart';

class TvDeviceCard extends StatefulWidget {
  const TvDeviceCard({
    super.key,
    required this.device,
    required this.onTogglePower,
    required this.onSetVolume,
    required this.onToggleMute,
    required this.onSelectSource,
    this.onAdjustVolume,
    this.onSendKey,
    this.isBusy = false,
    this.isPowerTransitioning = false,
  });

  final DeviceModel device;
  final ValueChanged<bool> onTogglePower;
  final ValueChanged<int> onSetVolume;
  final ValueChanged<bool> onToggleMute;
  final ValueChanged<String> onSelectSource;
  final ValueChanged<int>? onAdjustVolume;
  final ValueChanged<String>? onSendKey;
  final bool isBusy;
  final bool isPowerTransitioning;

  @override
  State<TvDeviceCard> createState() => _TvDeviceCardState();
}

class _TvDeviceCardState extends State<TvDeviceCard> {
  double? _draggingVolume;

  String _providerLabel(DeviceModel device) {
    switch (device.provider) {
      case 'phone_samsung_tv':
        return device.online ? 'Phone LAN • Live' : 'Phone LAN • Standby';
      case 'samsung_tv':
        return device.online ? 'Samsung LAN' : 'Samsung LAN • Standby';
      case 'smartthings':
        return 'SmartThings';
      case 'mock':
        return 'Mock';
      default:
        return device.provider;
    }
  }

  Color _providerBgColor(DeviceModel device) {
    if (device.provider == 'phone_samsung_tv') {
      return (device.online ? Colors.greenAccent : Colors.orangeAccent)
          .withValues(alpha: 0.18);
    }
    if (device.provider == 'samsung_tv') {
      return const Color(0xFF4F8CFF).withValues(alpha: 0.2);
    }
    return Colors.white12;
  }

  Color _providerTextColor(DeviceModel device) {
    if (device.provider == 'phone_samsung_tv') {
      return device.online ? Colors.greenAccent : Colors.orangeAccent;
    }
    if (device.provider == 'samsung_tv') {
      return const Color(0xFF8AB4FF);
    }
    return Colors.white60;
  }

  @override
  Widget build(BuildContext context) {
    final device = widget.device;
    final isOn = device.isOn;
    final shownVolume = (_draggingVolume ?? device.volume.toDouble()).clamp(
      0.0,
      100.0,
    );

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.tv_rounded,
                  color: isOn ? const Color(0xFF4F8CFF) : Colors.white38,
                  size: 28,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              device.name,
                              style: Theme.of(context).textTheme.titleMedium
                                  ?.copyWith(fontWeight: FontWeight.w600),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: _providerBgColor(device),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              _providerLabel(device),
                              style: Theme.of(context).textTheme.labelSmall
                                  ?.copyWith(color: _providerTextColor(device)),
                            ),
                          ),
                        ],
                      ),
                      Text(
                        widget.isPowerTransitioning
                            ? (isOn ? 'Turning on...' : 'Entering standby...')
                            : (isOn
                                  ? '${device.mediaSource} • Vol ${device.isMuted ? "Muted" : shownVolume.round()}'
                                  : 'Standby'),
                        style: Theme.of(
                          context,
                        ).textTheme.bodySmall?.copyWith(color: Colors.white60),
                      ),
                    ],
                  ),
                ),
                if (widget.isBusy || widget.isPowerTransitioning)
                  const Padding(
                    padding: EdgeInsets.only(right: 6),
                    child: SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  ),
                Switch(
                  value: isOn,
                  onChanged: (widget.isBusy || widget.isPowerTransitioning)
                      ? null
                      : widget.onTogglePower,
                ),
              ],
            ),
            if (device.capabilities.contains('audio_volume')) ...[
              const SizedBox(height: 8),
              Row(
                children: [
                  IconButton(
                    tooltip: device.isMuted ? 'Unmute' : 'Mute',
                    icon: Icon(
                      device.isMuted
                          ? Icons.volume_off_rounded
                          : Icons.volume_up_rounded,
                    ),
                    onPressed: () => widget.onToggleMute(!device.isMuted),
                  ),
                  if (widget.onAdjustVolume != null)
                    IconButton(
                      tooltip: 'Volume Down',
                      icon: const Icon(Icons.remove_circle_outline_rounded),
                      onPressed: () => widget.onAdjustVolume!(-2),
                    ),
                  Expanded(
                    child: Slider(
                      value: shownVolume,
                      min: 0,
                      max: 100,
                      divisions: 25,
                      label: '${shownVolume.round()}',
                      onChanged: (v) => setState(() => _draggingVolume = v),
                      onChangeEnd: (v) {
                        setState(() => _draggingVolume = null);
                        widget.onSetVolume(v.round());
                      },
                    ),
                  ),
                  if (widget.onAdjustVolume != null)
                    IconButton(
                      tooltip: 'Volume Up',
                      icon: const Icon(Icons.add_circle_outline_rounded),
                      onPressed: () => widget.onAdjustVolume!(2),
                    ),
                ],
              ),
            ],
            if (device.capabilities.contains('media_source')) ...[
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: device.availableSources
                    .map(
                      (src) => ChoiceChip(
                        label: Text(src),
                        selected: device.mediaSource == src,
                        onSelected: widget.isBusy
                            ? null
                            : (_) => widget.onSelectSource(src),
                      ),
                    )
                    .toList(),
              ),
            ],
            if ((device.provider == 'samsung_tv' ||
                    device.provider == 'phone_samsung_tv') &&
                widget.onSendKey != null) ...[
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  ActionChip(
                    avatar: const Icon(Icons.home_outlined, size: 16),
                    label: const Text('Home'),
                    onPressed: widget.isBusy
                        ? null
                        : () => widget.onSendKey!('KEY_HOME'),
                  ),
                  ActionChip(
                    avatar: const Icon(Icons.arrow_back_rounded, size: 16),
                    label: const Text('Back'),
                    onPressed: widget.isBusy
                        ? null
                        : () => widget.onSendKey!('KEY_RETURN'),
                  ),
                  ActionChip(
                    avatar: const Icon(Icons.input_rounded, size: 16),
                    label: const Text('Source'),
                    onPressed: widget.isBusy
                        ? null
                        : () => widget.onSendKey!('KEY_SOURCE'),
                  ),
                  ActionChip(
                    avatar: const Icon(Icons.play_arrow_rounded, size: 16),
                    label: const Text('Play/Pause'),
                    onPressed: widget.isBusy
                        ? null
                        : () => widget.onSendKey!('KEY_PLAY_BACK'),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}
