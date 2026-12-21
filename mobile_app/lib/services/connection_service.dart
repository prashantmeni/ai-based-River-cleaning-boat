import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:mqtt_client/mqtt_client.dart';
import 'package:mqtt_client/mqtt_server_client.dart';
import 'package:flutter_bluetooth_serial/flutter_bluetooth_serial.dart';
import 'package:permission_handler/permission_handler.dart';

import '../models/telemetry.dart';
import 'app_settings.dart';

enum LinkStatus { idle, connecting, online, offline, error }

/// Telemetry freshness derived from the last message age.
enum Freshness { waiting, live, stale }

/// Diagnostic command codes (shared/protocol/protocol.h).
class DiagCmd {
  static const stop = 1;
  static const forward = 2;
  static const turnLeft = 3;
  static const turnRight = 4;
  static const conveyorOn = 5;
  static const conveyorOff = 6;
  static const autonomousOn = 7;
  static const autonomousOff = 8;
  static const camFlash = 9;
  static const motorLeft = 10;   /* left motor only (diagnostic) */
  static const motorRight = 11;  /* right motor only (diagnostic) */
}

/// Individual connection link statuses for the dashboard.
class LinkState {
  final String name;
  LinkStatus status;
  String? detail;
  DateTime? lastSeen;

  LinkState({required this.name, this.status = LinkStatus.idle, this.detail, this.lastSeen});
}

/// Circular debug/serial log buffer.
class DebugLog {
  static const int _maxLines = 500;
  final List<String> _lines = [];

  void add(String message) {
    final ts = DateTime.now().toString().substring(11, 19);
    _lines.add('[$ts] $message');
    if (_lines.length > _maxLines) _lines.removeRange(0, _lines.length - _maxLines);
  }

  List<String> get lines => _lines.reversed.toList();
  int get count => _lines.length;
}

/// Connection service — supports Bluetooth (ESP32 SPP) with automatic
/// fallback to MQTT/WebSocket when Bluetooth is out of range or fails.
///
/// Transport selection:
/// - If Bluetooth is enabled and device paired: try Bluetooth first
/// - If Bluetooth fails or times out: fall back to MQTT/WebSocket endpoint
/// - Each transport tracked independently for dashboard status display
class ConnectionService extends ChangeNotifier {
  ConnectionService._();
  static final ConnectionService instance = ConnectionService._();

  static const telemetryTopic = 'riverclean/boat/telemetry';
  static const commandTopic = 'riverclean/boat/command';
  static const _liveMs = 3000;

  // Per-link status
  LinkState linkMainInternet = LinkState(name: 'Main → Internet');
  LinkState linkMainCam = LinkState(name: 'Main → CAM (ESP-NOW)');
  LinkState linkMainMqtt = LinkState(name: 'Main → MQTT Broker');
  LinkState linkMainBluetooth = LinkState(name: 'Main → Bluetooth (SPP)');

  // Debug log
  final DebugLog debugLog = DebugLog();
  bool get serialLogEnabled => AppSettings.instance.serialLogEnabled;

  // Current active transport
  LinkStatus status = LinkStatus.idle;
  Telemetry? last;
  DateTime? lastAt;
  String? lastError;
  int telemetryCount = 0;
  int parseErrors = 0;
  String lastCommandSent = '';

  bool flashOn = false; // tracked CAM flash state

  // MQTT / WebSocket
  MqttServerClient? _mqttClient;
  WebSocket? _ws;
  Timer? _retry;
  Timer? _tick;
  bool _want = false;
  bool _updatesAttached = false;
  String _url = '';
  int _retryBackoff = 3;
  final Random _rnd = Random();

  // Bluetooth
  final FlutterBluetoothSerial _bluetooth = FlutterBluetoothSerial.instance;
  BluetoothConnection? _bluetoothConnection;
  StreamSubscription<List<int>>? _bluetoothSubscription;
  BluetoothDevice? _selectedDevice;
  List<BluetoothDiscoveryResult> _discoveredDevices = [];

  // Persistent line accumulator for Bluetooth stream chunking.
  // Holds incomplete UTF-8/JSON fragments across Bluetooth data events.
  String _btLineBuffer = '';
  final Utf8Decoder _btUtf8Decoder = Utf8Decoder();
  static const int _btMaxLineBuffer = 4096;

  String get url => _url.isEmpty ? AppSettings.instance.endpoint : _url;

  /// True when the endpoint is a direct WebSocket (boat gateway) rather
  /// than a cloud MQTT broker.
  static bool transportIsWs(String url) {
    final u = url.trim().toLowerCase();
    if (u.contains('broker.hivemq.com') || u.contains('/mqtt')) return false;
    if (u.startsWith('ws://') || u.startsWith('wss://')) return true;
    return false;
  }

  /// "bluetooth" / "ws" / "mqtt" for the active transport.
  String get transport {
    if (_bluetoothConnection != null && _bluetoothConnection!.isConnected) {
      return 'bluetooth';
    }
    return transportIsWs(url) ? 'ws' : 'mqtt';
  }

  Freshness get freshness {
    if (status != LinkStatus.online) return Freshness.waiting;
    final at = lastAt;
    if (at == null) return Freshness.waiting;
    return DateTime.now().difference(at).inMilliseconds < _liveMs
        ? Freshness.live
        : Freshness.stale;
  }

  Duration get lastAge =>
      lastAt == null ? const Duration(hours: 99) : DateTime.now().difference(lastAt!);

  void _log(String msg) {
    debugLog.add(msg);
    notifyListeners();
  }

  // ========================================================================
  // CONNECTION MANAGEMENT
  // ========================================================================

  Future<void> connect([String? url]) async {
    _url = url ?? AppSettings.instance.endpoint;
    _want = true;
    _retryBackoff = 3;
    _retry?.cancel();

    // Load saved Bluetooth device address
    final s = AppSettings.instance;
    if (s.btDeviceAddress.isNotEmpty) {
      try {
        _selectedDevice = BluetoothDevice(address: s.btDeviceAddress, name: 'Saved Device');
      } catch (e) {
        _log('Failed to load saved Bluetooth device: $e');
      }
    }

    await _tryConnect();
  }

  Future<void> disconnect() async {
    _want = false;
    _retry?.cancel();
    _tick?.cancel();
    _closeAll();
    status = LinkStatus.idle;
    linkMainMqtt.status = LinkStatus.idle;
    linkMainBluetooth.status = LinkStatus.idle;
    notifyListeners();
  }

  Future<void> _tryConnect() async {
    if (!_want) return;

    // Try Bluetooth first if a device is selected
    if (_selectedDevice != null) {
      try {
        final isEnabled = await _bluetooth.isEnabled;
        if (isEnabled == true) {
          await _connectBluetooth(_selectedDevice!);
          if (_bluetoothConnection != null && _bluetoothConnection!.isConnected) {
            status = LinkStatus.online;
            linkMainBluetooth.status = LinkStatus.online;
            lastError = null;
            _retryBackoff = 3;
            _tick ??= Timer.periodic(const Duration(seconds: 1), (_) {
              if (_want) notifyListeners();
            });
            notifyListeners();
            return; // Bluetooth connected, skip MQTT/WS
          }
        } else {
          _log('Bluetooth is not enabled. Falling back to Wi-Fi/MQTT...');
          linkMainBluetooth.status = LinkStatus.offline;
        }
      } catch (e) {
        _log('Bluetooth connect attempt failed: $e. Falling back to Wi-Fi/MQTT...');
        linkMainBluetooth.status = LinkStatus.offline;
      }
    } else {
      _log('No Bluetooth device selected. Pair with "RiverClean-Boat" first, then select it. Falling back to Wi-Fi/MQTT...');
    }

    // Fall back to MQTT/WebSocket
    await _tryConnectMqttWs();
  }

  Future<void> _connectBluetooth(BluetoothDevice device) async {
    try {
      _log('Connecting Bluetooth to ${device.name ?? device.address} (${device.address})...');
      final connection = await BluetoothConnection.toAddress(device.address);
      _bluetoothConnection = connection;
      _btLineBuffer = '';
      _bluetoothSubscription = connection.input!.listen((data) {
        _btLineBuffer += _btUtf8Decoder.convert(data);
        if (_btLineBuffer.length > _btMaxLineBuffer) {
          _log('Bluetooth line buffer exceeded limit, resetting');
          _btLineBuffer = '';
        }
        while (_btLineBuffer.contains('\n')) {
          final idx = _btLineBuffer.indexOf('\n');
          final line = _btLineBuffer.substring(0, idx).trim();
          _btLineBuffer = _btLineBuffer.substring(idx + 1);
          if (line.isNotEmpty) {
            _ingest(line);
          }
        }
      }, onDone: () {
        _log('Bluetooth disconnected');
        _btLineBuffer = '';
        _bluetoothConnection = null;
        _bluetoothSubscription?.cancel();
        _bluetoothSubscription = null;
        if (_want) {
          linkMainBluetooth.status = LinkStatus.offline;
          status = LinkStatus.offline;
          notifyListeners();
          _scheduleRetry();
        }
      }, onError: (e) {
        _log('Bluetooth stream error: $e');
      });
      _log('Bluetooth connected: ${device.name ?? device.address}');
    } on Exception catch (e) {
      _log('Bluetooth connect failed: $e');
      _bluetoothConnection = null;
      linkMainBluetooth.status = LinkStatus.offline;
    }
  }

  Future<void> _tryConnectMqttWs() async {
    final uri = Uri.tryParse(_url);
    if (uri == null || !(uri.isScheme('ws') || uri.isScheme('wss'))) {
      status = LinkStatus.error;
      lastError = 'Invalid endpoint (need ws:// or wss://)';
      notifyListeners();
      return;
    }

    if (transportIsWs(_url)) {
      await _tryConnectWs();
    } else {
      await _tryConnectMqtt(uri);
    }
  }

  Future<void> _tryConnectWs() async {
    try {
      final ws = await WebSocket.connect(_url).timeout(const Duration(seconds: 10));
      if (!_want) {
        try { ws.close(); } on Exception {}
        return;
      }
      _ws = ws;
      ws.listen(
        (data) {
          if (data is String) _ingest(data);
        },
        onDone: _onWsClosed,
        onError: (Object e) {
          lastError = e.toString();
          _log('WS error: $e');
        },
        cancelOnError: false,
      );
      status = LinkStatus.online;
      linkMainMqtt.status = LinkStatus.online;
      lastError = null;
      _retryBackoff = 3;
      _tick ??= Timer.periodic(const Duration(seconds: 1), (_) {
        if (_want) notifyListeners();
      });
      notifyListeners();
    } on Exception catch (e) {
      if (!_want) return;
      status = LinkStatus.error;
      linkMainMqtt.status = LinkStatus.error;
      lastError = e.toString();
      _log('WS connect failed: $e');
      notifyListeners();
      _scheduleRetry();
    }
  }

  void _onWsClosed() {
    if (_ws == null) return;
    _ws = null;
    if (!_want) return;
    status = LinkStatus.offline;
    linkMainMqtt.status = LinkStatus.offline;
    notifyListeners();
    _scheduleRetry();
  }

  Future<void> _tryConnectMqtt(Uri uri) async {
    final port = uri.hasPort ? uri.port : (uri.isScheme('wss') ? 443 : 80);
    final id = 'RiverCleanApp-${DateTime.now().millisecondsSinceEpoch}-${_rnd.nextInt(0xffffff).toRadixString(16)}';

    final client = MqttServerClient.withPort(_url, id, port);
    client.useWebSocket = true;
    client.websocketProtocols = MqttClientConstants.protocolsSingleDefault;
    client.logging(on: false);
    client.keepAlivePeriod = 60;
    client.connectionTimeout = 30000;
    client.onConnected = _onConnected;
    client.onDisconnected = _onDisconnected;
    _updatesAttached = false;
    _attachUpdates(client);

    try {
      await client.connect().timeout(const Duration(seconds: 15));
    } on Exception catch (e) {
      if (!_want) return;
      status = LinkStatus.error;
      linkMainMqtt.status = LinkStatus.error;
      lastError = e.toString();
      _log('MQTT connect failed: $e');
      notifyListeners();
      _scheduleRetry();
      return;
    }
    _mqttClient = client;
    _retryBackoff = 3;
    _tick ??= Timer.periodic(const Duration(seconds: 1), (_) {
      if (_want) notifyListeners();
    });
  }

  void _attachUpdates(MqttServerClient client) {
    if (_updatesAttached) return;
    final stream = client.updates;
    if (stream == null) return;
    stream.listen((List<MqttReceivedMessage<MqttMessage>> messages) {
      for (final m in messages) {
        final payload = m.payload;
        if (payload is MqttPublishMessage) {
          final text = utf8.decode(payload.payload.message, allowMalformed: true);
          if (m.topic == telemetryTopic) {
            _ingestTelemetry(text);
          } else {
            _log('MQTT ${m.topic}: $text');
          }
        }
      }
    }, onError: (e) {
      _log('MQTT stream error: $e');
    });
    _updatesAttached = true;
  }

  void _ingestTelemetry(String text) {
    try {
      final decoded = jsonDecode(text);
      if (decoded is! Map<String, dynamic>) return;
      if (decoded['type'] != 'telemetry') return;
      last = Telemetry.fromJson(decoded);
      lastAt = DateTime.now();
      telemetryCount++;
      linkMainCam.status = LinkStatus.online;
      linkMainCam.lastSeen = lastAt;
      linkMainCam.detail = 'comms_ok=${decoded['comms_ok']}, state=${decoded['state']}';
      linkMainMqtt.status = LinkStatus.online;
      linkMainMqtt.lastSeen = lastAt;
      notifyListeners();
    } on Exception {
      parseErrors++;
    }
  }

  void _ingest(String text) {
    try {
      final decoded = jsonDecode(text);
      if (decoded is! Map<String, dynamic>) return;
      if (decoded['type'] == 'telemetry') {
        _ingestTelemetry(text);
      } else if (decoded['type'] == 'ack') {
        _log('ACK: ${decoded['id']} status=${decoded['status']} cmd=${decoded['cmd']}');
      } else {
        _log('MSG: $text');
      }
    } on Exception {
      parseErrors++;
      /* Non-JSON lines are firmware debug output (e.g.
       * "[MAIN] LINE TEST LEFT: IN_A(GPIO17)=1 ... line OK") sent over
       * Bluetooth/WS — surface them in the app debug log so remote
       * testers can screenshot the diagnostic verdict. */
      if (text.startsWith('[')) _log(text);
    }
  }

  void _onConnected() {
    status = LinkStatus.online;
    linkMainInternet.status = LinkStatus.online;
    linkMainMqtt.status = LinkStatus.online;
    lastError = null;
    _mqttClient?.subscribe(telemetryTopic, MqttQos.atMostOnce);
    _mqttClient?.subscribe(commandTopic, MqttQos.atMostOnce);
    final c = _mqttClient;
    if (c != null) _attachUpdates(c);
    _log('MQTT connected: $url');
    notifyListeners();
  }

  void _onDisconnected() {
    if (!_want) return;
    status = LinkStatus.offline;
    linkMainInternet.status = LinkStatus.offline;
    linkMainMqtt.status = LinkStatus.offline;
    notifyListeners();
    _scheduleRetry();
  }

  void _scheduleRetry() {
    if (!_want) return;
    _retry?.cancel();
    _retry = Timer(Duration(seconds: _retryBackoff), _tryConnect);
    _retryBackoff = (_retryBackoff * 2).clamp(3, 60);
    _log('Reconnecting in $_retryBackoff s...');
  }

  void _closeAll() {
    // Close MQTT
    final c = _mqttClient;
    _mqttClient = null;
    if (c != null) {
      try { c.disconnect(); } on Exception {}
    }
    // Close WebSocket
    final w = _ws;
    _ws = null;
    if (w != null) {
      try { w.close(); } on Exception {}
    }
    // Close Bluetooth
    final bt = _bluetoothConnection;
    _bluetoothConnection = null;
    _bluetoothSubscription?.cancel();
    _bluetoothSubscription = null;
    if (bt != null) {
      try { bt.dispose(); } on Exception {}
    }
  }

  // ========================================================================
  // BLUETOOTH DEVICE DISCOVERY
  // ========================================================================

  Future<List<BluetoothDiscoveryResult>> scanBluetooth() async {
    _discoveredDevices = [];
    notifyListeners();

    try {
      // Request Bluetooth location permission (required on Android 12+)
      final status = await Permission.bluetoothScan.request();
      if (!status.isGranted) {
        final locStatus = await Permission.location.request();
        if (!locStatus.isGranted) {
          _log('Bluetooth location permission denied — cannot scan for devices');
          linkMainBluetooth.status = LinkStatus.offline;
          notifyListeners();
          return _discoveredDevices;
        }
      }

      // Ensure Bluetooth is enabled
      final isEnabled = await _bluetooth.isEnabled;
      if (isEnabled != true) {
        await _bluetooth.requestEnable();
        await Future.delayed(const Duration(seconds: 2));
      }

      // Add already-bonded/paired devices first so user doesn't wait
      final bonded = await _bluetooth.getBondedDevices();
      for (final d in bonded) {
        if (!_discoveredDevices.any((x) => x.device.address == d.address)) {
          _discoveredDevices.add(BluetoothDiscoveryResult(
            device: d,
            rssi: -50,
          ));
        }
      }
      notifyListeners();

      // Scan for unbonded discoverable devices
      await for (final r in _bluetooth.startDiscovery()) {
        final idx = _discoveredDevices.indexWhere((x) => x.device.address == r.device.address);
        if (idx >= 0) {
          _discoveredDevices[idx] = r;
        } else {
          _discoveredDevices.add(r);
        }
        notifyListeners();
      }
    } catch (e) {
      _log('Bluetooth scan error: $e');
    } finally {
      notifyListeners();
    }
    return _discoveredDevices;
  }

  Future<void> selectDevice(BluetoothDevice device) async {
    _selectedDevice = device;
    final s = AppSettings.instance;
    s.btDeviceAddress = device.address;
    await s.save();
    notifyListeners();
    await connect();
  }

  /// Connect directly by MAC address (more reliable than scanning)
  Future<void> connectByMacAddress(String address) async {
    try {
      _selectedDevice = BluetoothDevice(address: address, name: 'Saved Device');
      final s = AppSettings.instance;
      s.btDeviceAddress = address;
      await s.save();
      notifyListeners();

      final isEnabled = await _bluetooth.isEnabled;
      if (isEnabled != true) {
        await _bluetooth.requestEnable();
        await Future.delayed(const Duration(seconds: 2));
      }

      await _connectBluetooth(_selectedDevice!);
      if (_bluetoothConnection != null && _bluetoothConnection!.isConnected) {
        status = LinkStatus.online;
        linkMainBluetooth.status = LinkStatus.online;
        lastError = null;
        _retryBackoff = 3;
        _log('Bluetooth connected via MAC: $address');
      } else {
        _log('Bluetooth connection failed: not connected');
      }
    } on Exception catch (e) {
      _log('Bluetooth connect failed: $e');
      rethrow;
    }
  }

  // ========================================================================
  // COMMAND SENDING
  // ========================================================================

  /// Send a toggle command (continuous until explicit stop). No duration.
  String? sendToggle(int cmd, {int value = 0}) {
    if (!_isConnected) return 'Not connected';
    final v = value.clamp(0, 255).toInt();
    final text = 'CMD:$cmd,$v,0';
    return _sendRaw(text);
  }

  /// Send a bounded command with duration.
  String? sendCommand(int cmd, {int value = 0, int durationMs = 0}) {
    if (!_isConnected) return 'Not connected';
    final v = value.clamp(0, 255).toInt();
    final d = durationMs.clamp(0, 60000).toInt();
    final text = 'CMD:$cmd,$v,$d';
    return _sendRaw(text);
  }

  bool get _isConnected {
    if (_bluetoothConnection != null && _bluetoothConnection!.isConnected) {
      return true;
    }
    if (status == LinkStatus.online) return true;
    return false;
  }

  String? _sendRaw(String text) {
    // Try Bluetooth first
    final bt = _bluetoothConnection;
    if (bt != null && bt.isConnected) {
      try {
        bt.output.add(utf8.encode(text + '\n'));
        bt.output.allSent;
        lastCommandSent = text;
        _log('TX(BT): $text');
        notifyListeners();
        return null;
      } on Exception catch (e) {
        _log('Bluetooth TX failed: $e');
        // Fall through to MQTT
      }
    }

    // Fall back to MQTT/WebSocket
    final c = _mqttClient;
    if (c == null) {
      final w = _ws;
      if (w != null) {
        try {
          w.add(text);
          lastCommandSent = text;
          _log('TX(WS): $text');
          notifyListeners();
          return null;
        } on Exception catch (e) {
          return e.toString();
        }
      }
      return 'Not connected';
    }
    final builder = MqttClientPayloadBuilder()..addString(text);
    try {
      c.publishMessage(commandTopic, MqttQos.atMostOnce, builder.payload!);
      lastCommandSent = text;
      _log('TX(MQTT): $text');
      notifyListeners();
      return null;
    } on Exception catch (e) {
      return e.toString();
    }
  }

  /// Publish a raw string payload to an arbitrary MQTT topic.
  /// Used for Wi-Fi provisioning (riverclean/boat/wifi_config) and other
  /// ad-hoc messages. Returns null on success, or an error string.
  String? publishRaw(String topic, String payload) {
    if (!_isConnected) {
      return 'Not connected';
    }
    final builder = MqttClientPayloadBuilder()..addString(payload);
    try {
      // Try Bluetooth first
      final bt = _bluetoothConnection;
      if (bt != null && bt.isConnected) {
        try {
          bt.output.add(utf8.encode(payload + '\n'));
          bt.output.allSent;
          notifyListeners();
          return null;
        } on Exception catch (e) {
          _log('Bluetooth TX failed: $e');
        }
      }
      // Fall back to MQTT
      final c = _mqttClient;
      if (c == null) return 'Not connected';
      c.publishMessage(topic, MqttQos.atMostOnce, builder.payload!);
      notifyListeners();
      return null;
    } on Exception catch (e) {
      return e.toString();
    }
  }

  /// Toggle CAM flash via DIAG_CMD_CAM_FLASH (cmd 9).
  String? toggleFlash(bool on) {
    flashOn = on;
    final err = sendToggle(DiagCmd.camFlash, value: on ? 1 : 0);
    if (err == null) {
      _log('CAM flash ${on ? 'ON' : 'OFF'}');
    }
    return err;
  }

  /// Test left motor only via DIAG_CMD_MOTOR_LEFT (cmd 10).
  String? testMotorLeft({int pwm = 150, int durationMs = 0}) {
    return sendCommand(DiagCmd.motorLeft, value: pwm, durationMs: durationMs);
  }

  /// Test right motor only via DIAG_CMD_MOTOR_RIGHT (cmd 11).
  String? testMotorRight({int pwm = 150, int durationMs = 0}) {
    return sendCommand(DiagCmd.motorRight, value: pwm, durationMs: durationMs);
  }

  // ========================================================================
  // CAM STREAM DISCOVERY
  // ========================================================================

  Future<String?> discoverCamStreamUrl() async {
    try {
      final interfaces = await NetworkInterface.list();
      for (final iface in interfaces) {
        for (final addr in iface.addresses) {
          if (addr.type == InternetAddressType.IPv4 && !addr.isLoopback) {
            final ip = addr.address;
            final parts = ip.split('.');
            if (parts.length != 4) continue;
            final subnet = '${parts[0]}.${parts[1]}.${parts[2]}.';
            for (int batchStart = 1; batchStart < 255; batchStart += 20) {
              final batchEnd = batchStart + 20 > 255 ? 255 : batchStart + 20;
              final futures = <Future<String?>>[];
              for (int i = batchStart; i < batchEnd; i++) {
                futures.add(_probeStreamPort('$subnet$i'));
              }
              final results = await Future.wait(futures);
              for (final r in results) {
                if (r != null) return r;
              }
            }
          }
        }
      }
    } catch (e) {
      _log('Stream discovery error: $e');
    }
    return null;
  }

  Future<String?> _probeStreamPort(String ip) async {
    try {
      final sock = await Socket.connect(ip, 8080).timeout(const Duration(milliseconds: 300));
      await sock.close();
      return 'http://$ip:8080/stream';
    } on Exception {
      return null;
    }
  }

  @override
  void dispose() {
    disconnect();
    super.dispose();
  }
}
