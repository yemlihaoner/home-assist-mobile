import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:home_assist_mobile/core/api_client.dart';
import 'package:home_assist_mobile/core/samsung_tv_service.dart';
import 'package:home_assist_mobile/features/auth/auth_controller.dart';
import 'package:home_assist_mobile/features/dashboard/home_controller.dart';

Future<void> showAddSamsungTvSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => const _AddSamsungTvSheet(),
  );
}

class _AddSamsungTvSheet extends ConsumerStatefulWidget {
  const _AddSamsungTvSheet();

  @override
  ConsumerState<_AddSamsungTvSheet> createState() => _AddSamsungTvSheetState();
}

class _AddSamsungTvSheetState extends ConsumerState<_AddSamsungTvSheet> {
  final _hostController = TextEditingController();
  final _macController = TextEditingController();
  final _nameController = TextEditingController();
  List<SamsungTvProbeResult> _discovered = const [];
  bool _isScanning = true;
  bool _isDetecting = false;
  bool _isSubmitting = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _scanLan();
  }

  @override
  void dispose() {
    _hostController.dispose();
    _macController.dispose();
    _nameController.dispose();
    super.dispose();
  }

  void _applyProbe(SamsungTvProbeResult info) {
    _hostController.text = info.host;
    _nameController.text = info.name;
    if (info.mac != null && info.mac!.isNotEmpty) {
      _macController.text = info.mac!;
    }
  }

  Future<void> _scanLan() async {
    setState(() {
      _isScanning = true;
      _error = null;
    });
    try {
      final found = await ref
          .read(homeControllerProvider.notifier)
          .scanSamsungTvsOnLan();
      if (!mounted) return;
      setState(() {
        _discovered = found;
        _isScanning = false;
      });
      if (found.length == 1 && _hostController.text.trim().isEmpty) {
        _applyProbe(found.first);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isScanning = false;
        _error = formatApiError(e);
      });
    }
  }

  Future<void> _detectByIp() async {
    final host = _hostController.text.trim();
    if (host.isEmpty) {
      setState(
        () => _error = 'Enter a TV IP address first to detect Name & MAC.',
      );
      return;
    }
    setState(() {
      _isDetecting = true;
      _error = null;
    });
    try {
      final info = await ref
          .read(homeControllerProvider.notifier)
          .probeSamsungTvHost(host);
      if (!mounted) return;
      if (info == null) {
        setState(() {
          _error =
              'No Samsung TV responded at http://$host:8001/api/v2/. '
              'Make sure the TV is powered on and on the same Wi-Fi network.';
        });
      } else {
        _applyProbe(info);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = formatApiError(e));
    } finally {
      if (mounted) {
        setState(() => _isDetecting = false);
      }
    }
  }

  Future<void> _submit() async {
    final host = _hostController.text.trim();
    if (host.isEmpty) {
      setState(() => _error = 'Enter or select your Samsung TV IP address.');
      return;
    }
    setState(() {
      _isSubmitting = true;
      _error = null;
    });
    try {
      final token = ref.read(authControllerProvider).session?.accessToken;
      final tv = await ref
          .read(homeControllerProvider.notifier)
          .addSamsungTv(
            host: host,
            mac: _macController.text.trim(),
            name: _nameController.text.trim(),
            accessToken: token,
          );
      if (!mounted) return;
      Navigator.of(context).pop();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Paired ${tv.name} (${tv.externalId}).')),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = formatApiError(e));
    } finally {
      if (mounted) {
        setState(() => _isSubmitting = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(20, 20, 20, 20 + bottomInset),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(Icons.tv_rounded, color: Color(0xFF4F8CFF)),
              const SizedBox(width: 10),
              Text(
                'Pair Samsung TV (Wi-Fi)',
                style: Theme.of(
                  context,
                ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold),
              ),
              const Spacer(),
              IconButton(
                tooltip: 'Rescan Wi-Fi',
                icon: _isScanning
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.refresh_rounded),
                onPressed: _isScanning ? null : _scanLan,
              ),
              IconButton(
                icon: const Icon(Icons.close_rounded),
                onPressed: () => Navigator.of(context).pop(),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (_isScanning)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 8),
              child: Text(
                'Scanning Wi-Fi for Samsung TVs...',
                style: TextStyle(color: Colors.white70),
              ),
            )
          else if (_discovered.isNotEmpty) ...[
            Text(
              'Found on Your Wi-Fi (${_discovered.length})',
              style: Theme.of(
                context,
              ).textTheme.titleSmall?.copyWith(color: Colors.greenAccent),
            ),
            const SizedBox(height: 6),
            ..._discovered.map(
              (info) => Card(
                margin: const EdgeInsets.only(bottom: 8),
                child: ListTile(
                  leading: const Icon(
                    Icons.tv_rounded,
                    color: Colors.greenAccent,
                  ),
                  title: Text(info.name),
                  subtitle: Text(
                    '${info.host}${info.mac != null ? ' • MAC ${info.mac}' : ''}',
                  ),
                  trailing: const Text('Select'),
                  onTap: () => setState(() => _applyProbe(info)),
                ),
              ),
            ),
            const SizedBox(height: 8),
          ] else
            Text(
              'Enter your Samsung TV IP and tap Detect to auto-fill Name & MAC, then accept "Allow" on the TV screen.',
              style: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(color: Colors.white70),
            ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _hostController,
                  keyboardType: TextInputType.url,
                  decoration: const InputDecoration(
                    labelText: 'TV IP Address (e.g. 192.168.1.42)',
                    prefixIcon: Icon(Icons.wifi_rounded),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton(
                onPressed: _isDetecting ? null : _detectByIp,
                child: _isDetecting
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Text('Detect'),
              ),
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _nameController,
            decoration: const InputDecoration(
              labelText: 'TV Name (auto-filled)',
              prefixIcon: Icon(Icons.label_outline_rounded),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _macController,
            decoration: const InputDecoration(
              labelText: 'MAC Address (auto-filled for Wake-on-LAN)',
              prefixIcon: Icon(Icons.power_settings_new_rounded),
            ),
          ),
          if (_error != null) ...[
            const SizedBox(height: 12),
            Text(
              _error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ],
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: _isSubmitting ? null : _submit,
            icon: _isSubmitting
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.link_rounded),
            label: const Text('Connect & Pair TV'),
          ),
        ],
      ),
    );
  }
}
