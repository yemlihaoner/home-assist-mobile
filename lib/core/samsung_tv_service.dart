import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'package:home_assist_mobile/models/device_models.dart';

const Map<String, String> samsungTizenApps = {
  'YouTube': '111299001912',
  'Netflix': '3201907018807',
  'Prime Video': '3201910019365',
  'Disney+': '3201901017640',
  'Spotify': '3201606009684',
  'Apple TV': '3201807016597',
};

const Map<String, String> samsungSourceKeys = {
  'HDMI1': 'KEY_HDMI1',
  'HDMI2': 'KEY_HDMI2',
  'HDMI3': 'KEY_HDMI3',
  'HDMI': 'KEY_HDMI',
  'Source': 'KEY_SOURCE',
  'Home': 'KEY_HOME',
};

const List<String> samsungDefaultSources = [
  'HDMI',
  'Source',
  'YouTube',
  'Netflix',
  'Prime Video',
  'Spotify',
  'Home',
];

// --- Pure helpers ---

String unescapeHtmlBasic(String input) {
  return input
      .replaceAll('&quot;', '"')
      .replaceAll('&#34;', '"')
      .replaceAll('&apos;', "'")
      .replaceAll('&#39;', "'")
      .replaceAll('&amp;', '&')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>');
}

String normalizeMacAddress(String mac) {
  final cleaned = mac.replaceAll(RegExp(r'[^0-9A-Fa-f]'), '');
  if (cleaned.length != 12) {
    throw FormatException('Invalid MAC address: $mac');
  }
  final parts = <String>[];
  for (var i = 0; i < 12; i += 2) {
    parts.add(cleaned.substring(i, i + 2).toUpperCase());
  }
  return parts.join(':');
}

List<int> buildWolMagicPacket(String mac) {
  final normalized = normalizeMacAddress(mac);
  final hexParts = normalized.split(':');
  final macBytes = hexParts.map((p) => int.parse(p, radix: 16)).toList();
  final packet = <int>[
    ...List<int>.filled(6, 0xFF),
    for (var i = 0; i < 16; i++) ...macBytes,
  ];
  return packet;
}

Map<String, dynamic> buildSamsungRemoteKeyPayload(String key) {
  return {
    'method': 'ms.remote.control',
    'params': {
      'Cmd': 'Click',
      'DataOfCmd': key,
      'Option': 'false',
      'TypeOfRemote': 'SendRemoteKey',
    },
  };
}

Map<String, dynamic> buildSamsungLaunchAppPayload(String appId) {
  return {
    'method': 'ms.channel.emit',
    'params': {
      'event': 'ed.apps.launch',
      'to': 'host',
      'data': {'appId': appId, 'action_type': 'NATIVE_LAUNCH'},
    },
  };
}

class SamsungTvProbeResult {
  const SamsungTvProbeResult({
    required this.host,
    required this.name,
    this.modelName,
    this.mac,
    this.powerOn = true,
    this.tokenAuthSupport = true,
  });

  final String host;
  final String name;
  final String? modelName;
  final String? mac;
  final bool powerOn;
  final bool tokenAuthSupport;
}

SamsungTvProbeResult? parseSamsungTvInfoJson(
  String host,
  Map<String, dynamic> data,
) {
  final dev = data['device'];
  if (dev is! Map) return null;
  final devMap = Map<String, dynamic>.from(dev);

  final rawName = unescapeHtmlBasic(
    (devMap['name'] ?? data['name'] ?? 'Samsung TV ($host)').toString(),
  ).trim();
  final cleanName = rawName.replaceFirst(RegExp(r'^\[TV\]\s*'), '').trim();

  String? mac;
  final rawMac = (devMap['wifiMac'] ?? devMap['mac'])?.toString().trim();
  if (rawMac != null && rawMac.isNotEmpty) {
    try {
      mac = normalizeMacAddress(rawMac);
    } catch (_) {
      mac = null;
    }
  }

  final powerStateRaw = (devMap['PowerState'] ?? 'on')
      .toString()
      .trim()
      .toLowerCase();
  final powerOn = powerStateRaw != 'standby';

  final tokenRaw = devMap['TokenAuthSupport'];
  final tokenAuthSupport = tokenRaw is bool
      ? tokenRaw
      : (tokenRaw?.toString().toLowerCase() ?? 'true') == 'true';

  return SamsungTvProbeResult(
    host: host,
    name: cleanName.isNotEmpty ? cleanName : 'Samsung TV ($host)',
    modelName: devMap['modelName']?.toString(),
    mac: mac,
    powerOn: powerOn,
    tokenAuthSupport: tokenAuthSupport,
  );
}

class SamsungTvAppsProbeResult {
  const SamsungTvAppsProbeResult({
    required this.installedApps,
    this.visibleApp,
  });

  final List<String> installedApps;
  final String? visibleApp;
}

/// Resolves the TV's active source from live OTT app visibility and persisted [lastSource].
String resolveSamsungActiveSource({
  required String? visibleApp,
  required String? lastSource,
  required bool powerOn,
}) {
  if (!powerOn) {
    return lastSource ?? 'HDMI';
  }
  if (visibleApp != null && visibleApp.isNotEmpty) {
    return visibleApp;
  }
  // No OTT app is visible in foreground: if the user explicitly picked Home or Source
  // keep it; if they were previously in an OTT app (now hidden) or unknown, default to HDMI.
  if (lastSource == 'Home' || lastSource == 'Source' || lastSource == 'HDMI') {
    return lastSource!;
  }
  return 'HDMI';
}

class LocalSamsungTvException implements Exception {
  const LocalSamsungTvException(this.message);
  final String message;

  @override
  String toString() => message;
}

class _StoredSamsungTv {
  const _StoredSamsungTv({
    required this.host,
    required this.name,
    this.mac,
    this.token,
    this.useTls = true,
    this.modelName,
    this.lastSource,
  });

  final String host;
  final String name;
  final String? mac;
  final String? token;
  final bool useTls;
  final String? modelName;
  final String? lastSource;

  Map<String, dynamic> toJson() => {
    'host': host,
    'name': name,
    'mac': mac,
    'token': token,
    'use_tls': useTls,
    'model_name': modelName,
    'last_source': lastSource,
  };

  factory _StoredSamsungTv.fromJson(Map<String, dynamic> json) {
    return _StoredSamsungTv(
      host: json['host'] as String,
      name: (json['name'] as String?) ?? 'Samsung TV',
      mac: json['mac'] as String?,
      token: json['token'] as String?,
      useTls: (json['use_tls'] as bool?) ?? true,
      modelName: json['model_name'] as String?,
      lastSource: json['last_source'] as String?,
    );
  }
}

/// Abstract phone-direct Samsung TV LAN client (mockable in tests).
abstract class LocalSamsungTvClient {
  Future<List<SamsungTvProbeResult>> scanLan({
    Duration timeout = const Duration(seconds: 2),
  });

  Future<SamsungTvProbeResult?> probeHost(String host);

  Future<List<DeviceModel>> loadSavedTvs();

  Future<DeviceModel> pairAndSaveTv({
    required String host,
    String? mac,
    String? name,
  });

  Future<DeviceModel> executeCommand({
    required DeviceModel device,
    required String capability,
    required String action,
    Map<String, dynamic> params = const {},
  });
}

class NoopLocalSamsungTvClient implements LocalSamsungTvClient {
  const NoopLocalSamsungTvClient();

  @override
  Future<List<SamsungTvProbeResult>> scanLan({
    Duration timeout = const Duration(seconds: 2),
  }) async => const [];

  @override
  Future<SamsungTvProbeResult?> probeHost(String host) async => null;

  @override
  Future<List<DeviceModel>> loadSavedTvs() async => const [];

  @override
  Future<DeviceModel> pairAndSaveTv({
    required String host,
    String? mac,
    String? name,
  }) async {
    throw const LocalSamsungTvException(
      'Direct phone Samsung TV LAN is disabled in this environment.',
    );
  }

  @override
  Future<DeviceModel> executeCommand({
    required DeviceModel device,
    required String capability,
    required String action,
    Map<String, dynamic> params = const {},
  }) async {
    throw const LocalSamsungTvException(
      'Direct phone Samsung TV LAN is disabled in this environment.',
    );
  }
}

class PhoneSamsungTvClient implements LocalSamsungTvClient {
  PhoneSamsungTvClient({
    FlutterSecureStorage? storage,
    Dio? dio,
    this.appName = 'HomeAssistPhone',
  }) : _storage = storage ?? const FlutterSecureStorage(),
       _dio =
           dio ??
           Dio(
             BaseOptions(
               connectTimeout: const Duration(seconds: 3),
               receiveTimeout: const Duration(seconds: 3),
             ),
           );

  static const _storageKey = 'home_assist_phone_samsung_tvs';

  final FlutterSecureStorage _storage;
  final Dio _dio;
  final String appName;

  Future<Map<String, _StoredSamsungTv>> _readStored() async {
    try {
      final raw = await _storage.read(key: _storageKey);
      if (raw == null || raw.isEmpty) return {};
      final decoded = jsonDecode(raw) as List<dynamic>;
      final map = <String, _StoredSamsungTv>{};
      for (final item in decoded) {
        if (item is Map) {
          final tv = _StoredSamsungTv.fromJson(Map<String, dynamic>.from(item));
          map[tv.host] = tv;
        }
      }
      return map;
    } catch (_) {
      return {};
    }
  }

  Future<void> _writeStored(Map<String, _StoredSamsungTv> records) async {
    final encoded = jsonEncode(records.values.map((e) => e.toJson()).toList());
    await _storage.write(key: _storageKey, value: encoded);
  }

  DeviceModel _toDeviceModel(
    _StoredSamsungTv rec, {
    SamsungTvProbeResult? probe,
    Map<String, dynamic>? existingState,
    SamsungTvAppsProbeResult? appsProbe,
  }) {
    final installedApps = appsProbe?.installedApps;
    final availableSources = (installedApps != null && installedApps.isNotEmpty)
        ? <String>['HDMI', 'Source', ...installedApps, 'Home']
        : samsungDefaultSources;
    final powerOn =
        probe?.powerOn ??
        (existingState != null ? (existingState['power'] == true) : false);
    final resolvedSource = appsProbe != null
        ? resolveSamsungActiveSource(
            visibleApp: appsProbe.visibleApp,
            lastSource: rec.lastSource,
            powerOn: powerOn,
          )
        : (existingState?['source']?.toString() ?? rec.lastSource ?? 'HDMI');

    final state = existingState != null
        ? Map<String, dynamic>.from(existingState)
        : <String, dynamic>{
            'power': powerOn,
            'volume': 20,
            'muted': false,
            'source': resolvedSource,
            'available_sources': availableSources,
          };
    if (installedApps != null && installedApps.isNotEmpty) {
      state['available_sources'] = availableSources;
    }
    if (appsProbe != null) {
      state['source'] = resolvedSource;
    }
    if (probe != null) {
      state['power'] = probe.powerOn;
    }
    return DeviceModel(
      id: 'phone_samsung_tv:${rec.host}',
      provider: 'phone_samsung_tv',
      externalId: rec.host,
      name: rec.name,
      deviceType: 'tv',
      roomId: null,
      online: probe != null,
      capabilities: const ['power', 'audio_volume', 'media_source'],
      state: state,
      metadata: {
        'transport': 'phone_lan_ws_and_wol',
        'host': rec.host,
        if (rec.mac != null) 'mac': rec.mac,
        if (rec.modelName != null) 'model': rec.modelName,
        'paired': rec.token != null && rec.token!.isNotEmpty,
      },
      updatedAt: DateTime.now().toUtc(),
    );
  }

  Future<SamsungTvAppsProbeResult?> _detectInstalledAppsAndActive(
    String host,
  ) async {
    final installed = <String>[];
    String? visibleApp;
    final checks = samsungTizenApps.entries.map((entry) async {
      try {
        final resp = await _dio.get<dynamic>(
          'http://$host:8001/api/v2/applications/${entry.value}',
          options: Options(
            validateStatus: (status) => status != null && status < 500,
          ),
        );
        if (resp.statusCode == 200) {
          Map<String, dynamic>? body;
          if (resp.data is Map) {
            body = Map<String, dynamic>.from(resp.data as Map);
          } else if (resp.data is String) {
            final decoded = jsonDecode(resp.data as String);
            if (decoded is Map) {
              body = Map<String, dynamic>.from(decoded);
            }
          }
          final isVisible = body?['visible'] == true;
          return (name: entry.key, visible: isVisible);
        }
      } catch (_) {}
      return null;
    });
    final results = await Future.wait(checks);
    for (final item in results) {
      if (item == null) continue;
      installed.add(item.name);
      if (item.visible && visibleApp == null) {
        visibleApp = item.name;
      }
    }
    if (installed.isEmpty) return null;
    return SamsungTvAppsProbeResult(
      installedApps: installed,
      visibleApp: visibleApp,
    );
  }

  Future<bool> _launchAppViaRest(String host, String appId) async {
    try {
      final resp = await _dio.post<dynamic>(
        'http://$host:8001/api/v2/applications/$appId',
        options: Options(
          validateStatus: (status) => status != null && status < 500,
        ),
      );
      return resp.statusCode == 200 || resp.statusCode == 201;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<SamsungTvProbeResult?> probeHost(String host) async {
    final clean = host.trim();
    if (clean.isEmpty) return null;
    try {
      final resp = await _dio.get<dynamic>('http://$clean:8001/api/v2/');
      if (resp.statusCode != 200) return null;
      final data = resp.data;
      if (data is Map) {
        return parseSamsungTvInfoJson(clean, Map<String, dynamic>.from(data));
      }
      if (data is String) {
        final decoded = jsonDecode(data);
        if (decoded is Map) {
          return parseSamsungTvInfoJson(
            clean,
            Map<String, dynamic>.from(decoded),
          );
        }
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<List<SamsungTvProbeResult>> scanLan({
    Duration timeout = const Duration(seconds: 2),
  }) async {
    if (kIsWeb) return const [];

    final candidateIps = <String>{};
    RawDatagramSocket? sock;
    try {
      sock = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
      sock.broadcastEnabled = true;

      const msg =
          'M-SEARCH * HTTP/1.1\r\n'
          'HOST: 239.255.255.250:1900\r\n'
          'MAN: "ssdp:discover"\r\n'
          'MX: 1\r\n'
          'ST: urn:dial-multiscreen-org:service:dial:1\r\n\r\n';
      final bytes = utf8.encode(msg);
      final target = InternetAddress('239.255.255.250');

      final sub = sock.listen((event) {
        if (event != RawSocketEvent.read) return;
        final dg = sock?.receive();
        if (dg == null) return;
        final text = utf8.decode(dg.data, allowMalformed: true);
        final lower = text.toLowerCase();
        if (!lower.contains('samsung') && !lower.contains('tizen')) {
          return;
        }
        var ip = dg.address.address;
        for (final line in text.split('\n')) {
          if (line.toLowerCase().startsWith('location:')) {
            final loc = line.substring('location:'.length).trim();
            final uri = Uri.tryParse(loc);
            if (uri != null && uri.host.isNotEmpty) {
              ip = uri.host;
            }
            break;
          }
        }
        if (ip.isNotEmpty) {
          candidateIps.add(ip);
        }
      });

      sock.send(bytes, target, 1900);
      await Future<void>.delayed(const Duration(milliseconds: 300));
      sock.send(bytes, target, 1900);
      await Future<void>.delayed(timeout);
      await sub.cancel();
    } catch (_) {
      // SSDP multicast might fail if offline; caller can still probe manually
    } finally {
      sock?.close();
    }

    final results = <SamsungTvProbeResult>[];
    for (final ip in candidateIps) {
      final info = await probeHost(ip);
      if (info != null) {
        results.add(info);
      }
    }
    return results;
  }

  Future<void> _sendWol(String mac, {String? host}) async {
    final packet = buildWolMagicPacket(mac);
    final targets = <InternetAddress>[InternetAddress('255.255.255.255')];
    if (host != null && host.isNotEmpty) {
      final parts = host.split('.');
      if (parts.length == 4 && parts.every((p) => int.tryParse(p) != null)) {
        targets.add(InternetAddress('${parts[0]}.${parts[1]}.${parts[2]}.255'));
      }
      final parsedHost = InternetAddress.tryParse(host);
      if (parsedHost != null) {
        targets.add(parsedHost);
      }
    }

    final sock = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
    try {
      sock.broadcastEnabled = true;
      for (var pulse = 0; pulse < 3; pulse++) {
        for (final addr in targets) {
          try {
            sock.send(packet, addr, 9);
          } catch (_) {}
        }
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
    } finally {
      sock.close();
    }
  }

  Future<String?> _sendWsPayloads({
    required String host,
    required List<Map<String, dynamic>> payloads,
    required String? token,
    required bool useTls,
    Duration timeout = const Duration(seconds: 15),
  }) async {
    final nameB64 = base64Encode(utf8.encode(appName));
    final scheme = useTls ? 'wss' : 'ws';
    final port = useTls ? 8002 : 8001;
    final params = <String, String>{
      'name': nameB64,
      if (token != null && token.isNotEmpty) 'token': token,
    };
    final uri = Uri(
      scheme: scheme,
      host: host,
      port: port,
      path: '/api/v2/channels/samsung.remote.control',
      queryParameters: params,
    );

    final httpClient = HttpClient()
      ..connectionTimeout = const Duration(seconds: 6)
      ..badCertificateCallback = (_, __, ___) => true;

    String? issuedToken = token;
    WebSocket? ws;
    try {
      ws = await WebSocket.connect(
        uri.toString(),
        customClient: httpClient,
      ).timeout(const Duration(seconds: 8));

      final firstMsg = await ws.first.timeout(timeout);
      final handshake = jsonDecode(firstMsg.toString()) as Map<String, dynamic>;
      final event = handshake['event']?.toString();
      if (event == 'ms.channel.unauthorized') {
        throw const LocalSamsungTvException(
          'Samsung TV rejected pairing. Select "Allow" on your TV screen and try again.',
        );
      }
      if (event == 'ms.channel.timeOut') {
        throw const LocalSamsungTvException(
          'Samsung TV pairing timed out. Select "Allow" on your TV screen.',
        );
      }
      if (event == 'ms.channel.connect') {
        final data = handshake['data'];
        if (data is Map && data['token'] != null) {
          issuedToken = data['token'].toString();
        }
      }

      for (var i = 0; i < payloads.length; i++) {
        ws.add(jsonEncode(payloads[i]));
        if (i < payloads.length - 1) {
          await Future<void>.delayed(const Duration(milliseconds: 250));
        }
      }
      await Future<void>.delayed(const Duration(milliseconds: 150));
    } finally {
      await ws?.close();
      httpClient.close(force: true);
    }
    return issuedToken;
  }

  @override
  Future<List<DeviceModel>> loadSavedTvs() async {
    final stored = await _readStored();
    final models = <DeviceModel>[];
    for (final rec in stored.values) {
      final probe = await probeHost(rec.host);
      final appsProbe = (probe != null && probe.powerOn)
          ? await _detectInstalledAppsAndActive(rec.host)
          : null;
      models.add(_toDeviceModel(rec, probe: probe, appsProbe: appsProbe));
    }
    return models;
  }

  @override
  Future<DeviceModel> pairAndSaveTv({
    required String host,
    String? mac,
    String? name,
  }) async {
    final cleanHost = host.trim();
    if (cleanHost.isEmpty) {
      throw const LocalSamsungTvException('Enter your Samsung TV IP address.');
    }

    final stored = await _readStored();
    final existing = stored[cleanHost];
    final probe = await probeHost(cleanHost);

    String? resolvedMac;
    if (mac != null && mac.trim().isNotEmpty) {
      resolvedMac = normalizeMacAddress(mac);
    } else {
      resolvedMac = probe?.mac ?? existing?.mac;
    }

    final resolvedName = (name != null && name.trim().isNotEmpty)
        ? name.trim()
        : (probe?.name ?? existing?.name ?? 'Samsung TV ($cleanHost)');
    final useTls = probe?.tokenAuthSupport ?? existing?.useTls ?? true;
    var token = existing?.token;

    if (probe != null && probe.powerOn) {
      token = await _sendWsPayloads(
        host: cleanHost,
        payloads: const [],
        token: token,
        useTls: useTls,
      );
    }

    final appsProbe = (probe != null && probe.powerOn)
        ? await _detectInstalledAppsAndActive(cleanHost)
        : null;

    final saved = _StoredSamsungTv(
      host: cleanHost,
      name: resolvedName,
      mac: resolvedMac,
      token: token,
      useTls: useTls,
      modelName: probe?.modelName ?? existing?.modelName,
      lastSource: appsProbe?.visibleApp ?? existing?.lastSource,
    );
    stored[cleanHost] = saved;
    await _writeStored(stored);

    return _toDeviceModel(saved, probe: probe, appsProbe: appsProbe);
  }

  @override
  Future<DeviceModel> executeCommand({
    required DeviceModel device,
    required String capability,
    required String action,
    Map<String, dynamic> params = const {},
  }) async {
    final host = device.externalId;
    final stored = await _readStored();
    final rec =
        stored[host] ??
        _StoredSamsungTv(
          host: host,
          name: device.name,
          mac: device.metadata['mac']?.toString(),
        );

    final newState = Map<String, dynamic>.from(device.state);
    final payloads = <Map<String, dynamic>>[];
    var sendWolFirst = false;

    if (capability != 'power') {
      // If TV is currently off/standby, wake it first before running app/source/volume commands
      final liveProbe = await probeHost(host);
      final isCurrentlyOff = liveProbe != null
          ? !liveProbe.powerOn
          : !device.isOn;
      if (isCurrentlyOff) {
        if (rec.mac != null && rec.mac!.isNotEmpty) {
          await _sendWol(rec.mac!, host: host);
        }
        // If TV is in network standby (REST responds with powerOn=false), pulse KEY_POWER
        final afterWol = await probeHost(host);
        if (afterWol != null && !afterWol.powerOn) {
          try {
            await _sendWsPayloads(
              host: host,
              payloads: [buildSamsungRemoteKeyPayload('KEY_POWER')],
              token: rec.token,
              useTls: rec.useTls,
            );
          } catch (_) {}
        }
        // Wait briefly for Tizen HTTP/WS services to come online before launching app/key
        final deadline = DateTime.now().add(const Duration(seconds: 6));
        while (DateTime.now().isBefore(deadline)) {
          final check = await probeHost(host);
          if (check != null && check.powerOn) {
            // Give Tizen app launcher a brief moment after PowerState flips to "on"
            await Future<void>.delayed(const Duration(milliseconds: 800));
            break;
          }
          await Future<void>.delayed(const Duration(milliseconds: 500));
        }
        newState['power'] = true;
      }
    }

    if (capability == 'power') {
      if (action == 'turn_on') {
        newState['power'] = true;
        if (rec.mac != null && rec.mac!.isNotEmpty) {
          sendWolFirst = true;
        } else {
          payloads.add(buildSamsungRemoteKeyPayload('KEY_POWER'));
        }
      } else if (action == 'turn_off') {
        newState['power'] = false;
        payloads.add(buildSamsungRemoteKeyPayload('KEY_POWER'));
      } else if (action == 'toggle') {
        final target = !device.isOn;
        newState['power'] = target;
        if (target && rec.mac != null && rec.mac!.isNotEmpty) {
          sendWolFirst = true;
        } else {
          payloads.add(buildSamsungRemoteKeyPayload('KEY_POWER'));
        }
      } else {
        throw LocalSamsungTvException('Unsupported power action: $action');
      }
    } else if (capability == 'audio_volume') {
      if (action == 'set_mute') {
        newState['muted'] = params['muted'] == true;
        payloads.add(buildSamsungRemoteKeyPayload('KEY_MUTE'));
      } else if (action == 'adjust') {
        final delta = (params['delta'] as num).round();
        newState['volume'] = (device.volume + delta).clamp(0, 100);
        if (delta > 0) newState['muted'] = false;
        final steps = delta.abs().clamp(1, 10);
        final key = delta >= 0 ? 'KEY_VOLUP' : 'KEY_VOLDOWN';
        for (var i = 0; i < steps; i++) {
          payloads.add(buildSamsungRemoteKeyPayload(key));
        }
      } else if (action == 'set') {
        final target = (params['volume'] as num).round().clamp(0, 100);
        final diff = target - device.volume;
        newState['volume'] = target;
        if (target > 0) newState['muted'] = false;
        if (diff != 0) {
          final steps = ((diff.abs() ~/ 2).clamp(1, 10));
          final key = diff > 0 ? 'KEY_VOLUP' : 'KEY_VOLDOWN';
          for (var i = 0; i < steps; i++) {
            payloads.add(buildSamsungRemoteKeyPayload(key));
          }
        }
      } else {
        throw LocalSamsungTvException('Unsupported volume action: $action');
      }
    } else if (capability == 'media_source') {
      if (action == 'select') {
        final src = params['source'].toString().trim();
        newState['source'] = src;
        newState['power'] = true;
        if (samsungTizenApps.containsKey(src)) {
          final appId = samsungTizenApps[src]!;
          final launchedViaRest = await _launchAppViaRest(host, appId);
          if (!launchedViaRest) {
            payloads.add(buildSamsungLaunchAppPayload(appId));
          }
        } else if (src == 'HDMI1' ||
            src == 'HDMI2' ||
            src == 'HDMI3' ||
            src == 'HDMI') {
          // Modern Tizen TVs/Smart Monitors ignore discrete KEY_HDMI1/2 over local WS;
          // KEY_HDMI cycles HDMI ports reliably.
          payloads.add(buildSamsungRemoteKeyPayload('KEY_HDMI'));
        } else if (samsungSourceKeys.containsKey(src)) {
          payloads.add(buildSamsungRemoteKeyPayload(samsungSourceKeys[src]!));
        } else {
          throw LocalSamsungTvException('Unsupported Samsung source: $src');
        }
      } else if (action == 'send_key') {
        final key = params['key'].toString().trim().toUpperCase();
        if (!key.startsWith('KEY_')) {
          throw LocalSamsungTvException('Invalid Samsung key: $key');
        }
        payloads.add(buildSamsungRemoteKeyPayload(key));
      } else {
        throw LocalSamsungTvException(
          'Unsupported media_source action: $action',
        );
      }
    } else {
      throw LocalSamsungTvException('Unsupported capability: $capability');
    }

    if (sendWolFirst && rec.mac != null) {
      await _sendWol(rec.mac!, host: host);
      final probe = await probeHost(host);
      if (probe != null && !probe.powerOn) {
        payloads.add(buildSamsungRemoteKeyPayload('KEY_POWER'));
      }
    }

    var currentRec = rec;
    final nextLastSource = (capability == 'media_source' && action == 'select')
        ? newState['source']?.toString()
        : (capability == 'media_source' &&
              action == 'send_key' &&
              params['key']?.toString().toUpperCase() == 'KEY_HOME')
        ? 'Home'
        : rec.lastSource;

    if (payloads.isNotEmpty) {
      final newToken = await _sendWsPayloads(
        host: host,
        payloads: payloads,
        token: rec.token,
        useTls: rec.useTls,
      );
      if ((newToken != null && newToken != rec.token) ||
          nextLastSource != rec.lastSource) {
        currentRec = _StoredSamsungTv(
          host: rec.host,
          name: rec.name,
          mac: rec.mac,
          token: newToken ?? rec.token,
          useTls: rec.useTls,
          modelName: rec.modelName,
          lastSource: nextLastSource,
        );
        stored[host] = currentRec;
        await _writeStored(stored);
      }
    } else if (nextLastSource != rec.lastSource) {
      currentRec = _StoredSamsungTv(
        host: rec.host,
        name: rec.name,
        mac: rec.mac,
        token: rec.token,
        useTls: rec.useTls,
        modelName: rec.modelName,
        lastSource: nextLastSource,
      );
      stored[host] = currentRec;
      await _writeStored(stored);
    }

    return _toDeviceModel(currentRec, existingState: newState);
  }
}
