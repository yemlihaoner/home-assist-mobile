import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:home_assist_mobile/core/api_client.dart';
import 'package:home_assist_mobile/features/auth/auth_controller.dart';
import 'package:home_assist_mobile/models/auth_models.dart';

Future<void> showPasskeyManagementSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => const PasskeyManagementSheet(),
  );
}

class PasskeyManagementSheet extends ConsumerStatefulWidget {
  const PasskeyManagementSheet({super.key});

  @override
  ConsumerState<PasskeyManagementSheet> createState() =>
      _PasskeyManagementSheetState();
}

class _PasskeyManagementSheetState
    extends ConsumerState<PasskeyManagementSheet> {
  final _deviceNameController = TextEditingController();
  List<PasskeyCredentialModel> _passkeys = const [];
  bool _isLoading = true;
  bool _isSubmitting = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadPasskeys();
  }

  @override
  void dispose() {
    _deviceNameController.dispose();
    super.dispose();
  }

  Future<void> _loadPasskeys() async {
    setState(() {
      _isLoading = true;
      _error = null;
    });
    try {
      final items = await ref
          .read(authControllerProvider.notifier)
          .listPasskeys();
      if (!mounted) return;
      setState(() {
        _passkeys = items;
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = formatApiError(e);
        _isLoading = false;
      });
    }
  }

  Future<void> _registerPasskey() async {
    setState(() {
      _isSubmitting = true;
      _error = null;
    });
    try {
      await ref
          .read(authControllerProvider.notifier)
          .registerPasskey(deviceName: _deviceNameController.text.trim());
      _deviceNameController.clear();
      await _loadPasskeys();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Passkey registered on this device.')),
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

  Future<void> _deletePasskey(PasskeyCredentialModel passkey) async {
    setState(() {
      _isSubmitting = true;
      _error = null;
    });
    try {
      await ref.read(authControllerProvider.notifier).deletePasskey(passkey.id);
      await _loadPasskeys();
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
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 20, 20, 20 + bottomInset),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(Icons.fingerprint_rounded, color: Color(0xFF4F8CFF)),
              const SizedBox(width: 10),
              Text(
                'Passkeys (WebAuthn)',
                style: Theme.of(
                  context,
                ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold),
              ),
              const Spacer(),
              IconButton(
                icon: const Icon(Icons.close_rounded),
                onPressed: () => Navigator.of(context).pop(),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            'Register a passkey on this device for passwordless biometric sign-in.',
            style: Theme.of(
              context,
            ).textTheme.bodySmall?.copyWith(color: Colors.white70),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _deviceNameController,
            decoration: const InputDecoration(
              labelText: 'Device Name (optional, e.g. Galaxy S24)',
              prefixIcon: Icon(Icons.devices_rounded),
            ),
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: _isSubmitting ? null : _registerPasskey,
            icon: _isSubmitting
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.add_rounded),
            label: const Text('Add Passkey on This Device'),
          ),
          if (_error != null) ...[
            const SizedBox(height: 12),
            Text(
              _error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ],
          const SizedBox(height: 16),
          Text(
            'Registered Passkeys (${_passkeys.length})',
            style: Theme.of(
              context,
            ).textTheme.titleSmall?.copyWith(color: Colors.white70),
          ),
          const SizedBox(height: 8),
          if (_isLoading)
            const Padding(
              padding: EdgeInsets.all(20),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (_passkeys.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: Text(
                'No passkeys registered yet.',
                style: TextStyle(color: Colors.white54),
              ),
            )
          else
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 240),
              child: ListView.separated(
                shrinkWrap: true,
                itemCount: _passkeys.length,
                separatorBuilder: (_, __) => const Divider(height: 1),
                itemBuilder: (context, index) {
                  final item = _passkeys[index];
                  final label =
                      (item.deviceName != null && item.deviceName!.isNotEmpty)
                      ? item.deviceName!
                      : 'Passkey ${index + 1}';
                  final subtitle = item.transports.isNotEmpty
                      ? '${item.transports.join(', ')} • uses: ${item.signCount}'
                      : 'uses: ${item.signCount}';
                  return ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.key_rounded),
                    title: Text(label),
                    subtitle: Text(subtitle),
                    trailing: IconButton(
                      tooltip: 'Remove passkey',
                      icon: const Icon(Icons.delete_outline_rounded),
                      onPressed: _isSubmitting
                          ? null
                          : () => _deletePasskey(item),
                    ),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }
}
