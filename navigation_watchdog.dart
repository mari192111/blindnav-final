import 'dart:async';
import 'package:battery_plus/battery_plus.dart';
import 'package:flutter/foundation.dart';
import 'vision_service.dart';

class _DistanceSample {
  final int cm;
  final DateTime timestamp;
  _DistanceSample(this.cm, this.timestamp);
}

class NavigationWatchdog {
  final Future<void> Function(String text, {bool urgent}) onSpeak;
  final Future<void> Function()? onReconnectBluetooth;

  final Battery _battery = Battery();
  Timer? _batteryTimer;
  bool _lowBatteryWarned = false;
  bool _btDisconnectedNotified = false;

  final List<_DistanceSample> _samples = [];
  static const int _windowSize = 5;

  NavigationWatchdog({
    required this.onSpeak,
    this.onReconnectBluetooth,
  });

  void start() {
    _checkBattery();
    _batteryTimer = Timer.periodic(
      const Duration(minutes: 2),
      (_) => _checkBattery(),
    );
  }

  Future<void> _checkBattery() async {
    try {
      final int level = await _battery.batteryLevel;
      final BatteryState state = await _battery.batteryState;

      if (state == BatteryState.charging || state == BatteryState.full) {
        _lowBatteryWarned = false;
        return;
      }

      if (level < 15 && !_lowBatteryWarned) {
        _lowBatteryWarned = true;
        await onSpeak(
          "Warning, phone battery is at $level percent. Please charge soon.",
          urgent: true,
        );
      }
    } catch (e) {
      debugPrint(">>> [Watchdog] Battery check error: $e");
    }
  }

  void recordDistance(int cm) {
    if (cm <= 0 || cm >= 400) return;
    final now = DateTime.now();
    _samples.add(_DistanceSample(cm, now));
    if (_samples.length > _windowSize) {
      _samples.removeAt(0);
    }
  }

  bool get isApproachingRapidly {
    if (_samples.length < 3) return false;
    final first = _samples.first;
    final last = _samples.last;
    final double dtSeconds =
        last.timestamp.difference(first.timestamp).inMilliseconds / 1000.0;
    if (dtSeconds <= 0.1 || dtSeconds > 2.0) return false;

    final int dropCm = first.cm - last.cm;
    final double speedCmPerSec = dropCm / dtSeconds;
    return dropCm >= 50 && speedCmPerSec >= 80.0;
  }

  void onBluetoothConnected() {
    _btDisconnectedNotified = false;
  }

  Future<void> onBluetoothDisconnected() async {
    if (_btDisconnectedNotified) return;
    _btDisconnectedNotified = true;
    await onSpeak("Sensor disconnected, reconnecting", urgent: true);
    if (onReconnectBluetooth != null) {
      await onReconnectBluetooth!();
    }
  }

  String buildSpokenAnnouncement(VisionResult? vision, int? currentDistanceCm) {
    final bool validDist = currentDistanceCm != null &&
        currentDistanceCm > 0 &&
        currentDistanceCm < 400;
    final bool approaching = isApproachingRapidly;

    if (vision != null && vision.label != null) {
      final String obj = _capitalize(vision.label!);
      final String dir = vision.direction;

      if (approaching &&
          (vision.label == 'person' ||
              vision.label == 'vehicle' ||
              vision.label == 'motorcycle')) {
        return validDist
            ? "$obj approaching $dir, $currentDistanceCm centimeters"
            : "$obj approaching $dir";
      }

      return validDist
          ? "$obj $dir in $currentDistanceCm centimeters"
          : "$obj $dir";
    }

    if (validDist) {
      return approaching
          ? "Object approaching ahead in $currentDistanceCm centimeters, be careful"
          : "Obstacle in $currentDistanceCm centimeters, be careful";
    }

    return "No object recognized";
  }

  String _capitalize(String s) =>
      s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

  void dispose() {
    _batteryTimer?.cancel();
  }
}