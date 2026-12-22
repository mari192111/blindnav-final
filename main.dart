import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bluetooth_serial_plus/flutter_bluetooth_serial_plus.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:vibration/vibration.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import 'services/navigation_watchdog.dart';
import 'services/vision_service.dart';
import 'services/voice_and_button_service.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const AssistiveNavApp());
}

class AssistiveNavApp extends StatelessWidget {
  const AssistiveNavApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark(useMaterial3: true),
      home: const NavigationHomeScreen(),
    );
  }
}

class NavigationHomeScreen extends StatefulWidget {
  const NavigationHomeScreen({super.key});

  @override
  State<NavigationHomeScreen> createState() => _NavigationHomeScreenState();
}

class _NavigationHomeScreenState extends State<NavigationHomeScreen> {
  final VisionService _visionService = VisionService();
  final FlutterTts _tts = FlutterTts();

  late final NavigationWatchdog _watchdog;
  late final VoiceAndButtonService _voiceButtonService;

  BluetoothConnection? _btConnection;
  StreamSubscription<Uint8List>? _btSubscription;
  Timer? _reconnectTimer;
  String _btBuffer = '';
  bool _isConnectingBt = false;

  int? _latestDistanceCm;
  DateTime _lastProximityAlert = DateTime.fromMillisecondsSinceEpoch(0);

  bool get _isBtConnected =>
      _btConnection != null && _btConnection!.isConnected;

  @override
  void initState() {
    super.initState();
    WakelockPlus.enable();

    _watchdog = NavigationWatchdog(
      onSpeak: _speak,
      onReconnectBluetooth: _connectToBluetoothSensor,
    );

    _voiceButtonService = VoiceAndButtonService(
      tts: _tts,
      onTriggerScan: _scanScene,
      onTriggerDistanceReport: _speakCurrentDistance,
    );

    _bootSystem();
  }

  Future<void> _bootSystem() async {
    await [
      Permission.camera,
      Permission.bluetoothConnect,
      Permission.bluetoothScan,
      Permission.location,
    ].request();

    await _voiceButtonService.initialize();
    _watchdog.start();
    await _visionService.initialize();

    if (mounted) setState(() {});

    await _speak(
      'Navigation assistant ready. Press volume up to scan ahead, or volume down for distance.',
    );

    await _connectToBluetoothSensor();

    // Auto-retry every 5 seconds if the HC module is not connected
    _reconnectTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      if (!_isBtConnected && !_isConnectingBt) {
        _connectToBluetoothSensor(silent: true);
      }
    });
  }

  Future<void> _speak(String message, {bool urgent = false}) async {
    if (urgent) {
      await _tts.stop();
    }
    debugPrint('>>> [TTS] Spoke: $message');
    await _tts.speak(message);
  }

  Future<void> _connectToBluetoothSensor({bool silent = false}) async {
    if (_isConnectingBt || _isBtConnected) return;
    _isConnectingBt = true;

    try {
      final bt = FlutterBluetoothSerial.instance;
      final bool? isEnabled = await bt.isEnabled;
      if (isEnabled != true) {
        await bt.requestEnable();
      }

      try {
        await bt.cancelDiscovery();
      } catch (_) {}

      final List<BluetoothDevice> bonded = await bt.getBondedDevices();
      if (bonded.isEmpty) {
        if (!silent) {
          await _speak('No paired sensor found. Please pair H C 05 in Bluetooth settings.');
        }
        return;
      }

      // Match HC-05, HC-06, or fall back to first bonded device
      final BluetoothDevice target = bonded.firstWhere(
        (d) {
          final name = (d.name ?? '').toUpperCase();
          return name.contains('HC-05') ||
              name.contains('HC-06') ||
              name.contains('HC05') ||
              name.contains('HC06');
        },
        orElse: () => bonded.first,
      );

      debugPrint('>>> [BT] Connecting to ${target.name} (${target.address})...');
      final connection = await BluetoothConnection.toAddress(target.address);

      _btConnection = connection;
      _watchdog.onBluetoothConnected();
      if (mounted) setState(() {});

      await _speak('Sensor connected', urgent: true);

      _btSubscription?.cancel();
      _btSubscription = connection.input?.listen(
        _onBluetoothBytes,
        onDone: () {
          debugPrint('>>> [BT] Stream closed.');
          _btConnection = null;
          if (mounted) setState(() {});
          _watchdog.onBluetoothDisconnected();
        },
        onError: (err) {
          debugPrint('>>> [BT] Stream error: $err');
          _btConnection = null;
          if (mounted) setState(() {});
          _watchdog.onBluetoothDisconnected();
        },
      );
    } catch (e) {
      debugPrint('>>> [BT] Connection failed: $e');
      if (!silent) {
        await _speak('Could not reach sensor, retrying');
      }
    } finally {
      _isConnectingBt = false;
    }
  }

  void _onBluetoothBytes(Uint8List data) {
    final chunk = utf8.decode(data, allowMalformed: true);
    debugPrint('>>> [BT RAW]: $chunk');
    _btBuffer += chunk;

    while (_btBuffer.contains('\n')) {
      final int idx = _btBuffer.indexOf('\n');
      final String line = _btBuffer.substring(0, idx).trim();
      _btBuffer = _btBuffer.substring(idx + 1);

      if (line.startsWith('DIST:')) {
        final int? cm = int.tryParse(line.substring(5).trim());
        if (cm != null && cm > 0 && cm < 400) {
          _watchdog.recordDistance(cm);
          _latestDistanceCm = cm;
          _checkAutomaticProximityWarning(cm);
        }
      }
    }
  }

  Future<void> _checkAutomaticProximityWarning(int cm) async {
    if (cm > 70) return;
    final now = DateTime.now();
    if (now.difference(_lastProximityAlert).inSeconds < 4) return;
    _lastProximityAlert = now;

    if (await Vibration.hasVibrator() == true) {
      Vibration.vibrate(duration: 300);
    }
    await _speak('Obstacle in $cm centimeters, be careful', urgent: true);
  }

  Future<void> _scanScene() async {
    if (!_visionService.isReady || _visionService.isBusy) return;

    if (await Vibration.hasVibrator() == true) {
      Vibration.vibrate(duration: 80);
    }

    final VisionResult? result = await _visionService.analyzeCurrentScene();
    final String announcement =
        _watchdog.buildSpokenAnnouncement(result, _latestDistanceCm);

    await _speak(announcement, urgent: true);
  }

  Future<void> _speakCurrentDistance() async {
    final int? cm = _latestDistanceCm;
    if (cm != null && cm > 0 && cm < 400) {
      await _speak('Distance is $cm centimeters', urgent: true);
    } else {
      await _speak('No close obstacle detected', urgent: true);
    }
  }

  @override
  void dispose() {
    _reconnectTimer?.cancel();
    _btSubscription?.cancel();
    _btConnection?.dispose();
    _watchdog.dispose();
    _visionService.dispose();
    _tts.stop();
    WakelockPlus.disable();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cam = _visionService.controller;

    return Scaffold(
      backgroundColor: Colors.black,
      body: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onDoubleTap: _scanScene,
        onLongPress: _speakCurrentDistance,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (cam != null && cam.value.isInitialized)
              Center(child: CameraPreview(cam))
            else
              const Center(child: CircularProgressIndicator()),
            Positioned(
              left: 0,
              right: 0,
              bottom: 24,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  IconButton.filledTonal(
                    onPressed: () => _voiceButtonService.decreaseVolume(),
                    icon: const Icon(Icons.volume_down, size: 28),
                  ),
                  const SizedBox(width: 24),
                  IconButton.filledTonal(
                    onPressed: () => _connectToBluetoothSensor(),
                    icon: Icon(
                      _isBtConnected
                          ? Icons.bluetooth_connected
                          : Icons.bluetooth_searching,
                      size: 28,
                      color: _isBtConnected ? Colors.greenAccent : Colors.amber,
                    ),
                  ),
                  const SizedBox(width: 24),
                  IconButton.filledTonal(
                    onPressed: () => _voiceButtonService.increaseVolume(),
                    icon: const Icon(Icons.volume_up, size: 28),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}