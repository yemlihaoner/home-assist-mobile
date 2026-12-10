import 'package:flutter/material.dart';

import 'package:home_assist_mobile/models/device_models.dart';

class _HueColorPreset {
  const _HueColorPreset(this.name, this.color, this.x, this.y);

  final String name;
  final Color color;
  final double x;
  final double y;
}

const _hueColorPresets = <_HueColorPreset>[
  _HueColorPreset('Red', Color(0xFFFF4D4F), 0.675, 0.322),
  _HueColorPreset('Orange', Color(0xFFFF9F43), 0.580, 0.390),
  _HueColorPreset('Gold', Color(0xFFFFD166), 0.457, 0.410),
  _HueColorPreset('Green', Color(0xFF2ECC71), 0.215, 0.700),
  _HueColorPreset('Cyan', Color(0xFF00D2D3), 0.165, 0.340),
  _HueColorPreset('Blue', Color(0xFF4F8CFF), 0.150, 0.060),
  _HueColorPreset('Purple', Color(0xFFA55EEA), 0.270, 0.130),
];

class LightDeviceCard extends StatefulWidget {
  const LightDeviceCard({
    super.key,
    required this.device,
    required this.onTogglePower,
    required this.onSetBrightness,
    required this.onSetColorTemp,
    this.onSetColorXy,
  });

  final DeviceModel device;
  final ValueChanged<bool> onTogglePower;
  final ValueChanged<int> onSetBrightness;
  final ValueChanged<int> onSetColorTemp;
  final void Function(double x, double y)? onSetColorXy;

  @override
  State<LightDeviceCard> createState() => _LightDeviceCardState();
}

class _LightDeviceCardState extends State<LightDeviceCard> {
  double? _draggingBrightness;

  String _providerLabel(DeviceModel device) {
    switch (device.provider) {
      case 'phone_ble':
        return device.online ? 'Phone BLE • Live' : 'Phone BLE • Offline';
      case 'hue_ble':
        return 'Hub BLE';
      case 'mock':
        return 'Mock';
      default:
        return device.provider;
    }
  }

  Color _providerBgColor(DeviceModel device) {
    if (device.provider == 'phone_ble') {
      return (device.online ? Colors.greenAccent : Colors.orangeAccent)
          .withValues(alpha: 0.18);
    }
    if (device.provider == 'hue_ble') {
      return const Color(0xFF4F8CFF).withValues(alpha: 0.2);
    }
    return Colors.white12;
  }

  Color _providerTextColor(DeviceModel device) {
    if (device.provider == 'phone_ble') {
      return device.online ? Colors.greenAccent : Colors.orangeAccent;
    }
    if (device.provider == 'hue_ble') {
      return const Color(0xFF8AB4FF);
    }
    return Colors.white60;
  }

  @override
  Widget build(BuildContext context) {
    final device = widget.device;
    final isOn = device.isOn;
    final shownBrightness =
        (_draggingBrightness ?? device.brightness.toDouble()).clamp(0.0, 100.0);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.lightbulb_rounded,
                  color: isOn ? const Color(0xFFFFD166) : Colors.white38,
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
                        isOn
                            ? '${shownBrightness.round()}% • ${device.colorTemp}K'
                            : 'Off',
                        style: Theme.of(
                          context,
                        ).textTheme.bodySmall?.copyWith(color: Colors.white60),
                      ),
                    ],
                  ),
                ),
                Switch(value: isOn, onChanged: widget.onTogglePower),
              ],
            ),
            if (device.capabilities.contains('brightness')) ...[
              const SizedBox(height: 8),
              Row(
                children: [
                  const Icon(Icons.brightness_6_outlined, size: 18),
                  Expanded(
                    child: Slider(
                      value: shownBrightness,
                      min: 0,
                      max: 100,
                      divisions: 20,
                      label: '${shownBrightness.round()}%',
                      onChanged: (v) => setState(() => _draggingBrightness = v),
                      onChangeEnd: (v) {
                        setState(() => _draggingBrightness = null);
                        widget.onSetBrightness(v.round());
                      },
                    ),
                  ),
                ],
              ),
            ],
            if (device.capabilities.contains('color_temp')) ...[
              Wrap(
                spacing: 8,
                children: [
                  ChoiceChip(
                    label: const Text('Warm 2700K'),
                    selected: device.colorTemp <= 2800,
                    onSelected: (_) => widget.onSetColorTemp(2700),
                  ),
                  ChoiceChip(
                    label: const Text('Neutral 4000K'),
                    selected:
                        device.colorTemp > 2800 && device.colorTemp < 5000,
                    onSelected: (_) => widget.onSetColorTemp(4000),
                  ),
                  ChoiceChip(
                    label: const Text('Cool 6000K'),
                    selected: device.colorTemp >= 5000,
                    onSelected: (_) => widget.onSetColorTemp(6000),
                  ),
                ],
              ),
            ],
            if (device.capabilities.contains('color_xy') &&
                widget.onSetColorXy != null) ...[
              const SizedBox(height: 10),
              Wrap(
                spacing: 10,
                runSpacing: 8,
                children: _hueColorPresets
                    .map(
                      (preset) => Tooltip(
                        message: preset.name,
                        child: InkWell(
                          customBorder: const CircleBorder(),
                          onTap: () => widget.onSetColorXy!(preset.x, preset.y),
                          child: Container(
                            width: 28,
                            height: 28,
                            decoration: BoxDecoration(
                              color: preset.color,
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: Colors.white30,
                                width: 1.5,
                              ),
                            ),
                          ),
                        ),
                      ),
                    )
                    .toList(),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
