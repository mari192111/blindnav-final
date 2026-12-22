import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter_bluetooth_serial_plus/flutter_bluetooth_serial_plus.dart';

class CaneBluetoothService {
  static const String hc06Address = "00:22:09:01:68:4E";

  BluetoothConnection? _connection;
  StreamSubscription<Uint8List>? _inputSub;
  String _buffer = "";

  Function(int distanceCm)? onDistanceUpdated;

  bool get isConnected => _connection != null && _connection!.isConnected;

  Future<bool> connectToCane() async {
    try {
      await disconnect();
      debugPrint(">>> [Bluetooth] Connecting to HC-06 at $hc06Address...");
      _connection = await BluetoothConnection.toAddress(hc06Address)
          .timeout(const Duration(seconds: 8));
      debugPrint(">>> [Bluetooth] RFCOMM socket open and connected.");

      _buffer = "";
      _inputSub = _connection!.input?.listen(
        _onDataReceived,
        onDone: () {
          debugPrint(">>> [Bluetooth] Stream closed by remote device.");
          _connection = null;
        },
        onError: (err) {
          debugPrint(">>> [Bluetooth] Stream error: $err");
          _connection = null;
        },
      );

      return isConnected;
    } catch (e) {
      debugPrint(">>> [Bluetooth] Connection error: $e");
      _connection = null;
      return false;
    }
  }

  void _onDataReceived(Uint8List data) {
    final String chunk = ascii.decode(data, allowInvalid: true);
    debugPrint(
        ">>> [BT RAW]: ${chunk.replaceAll('\r', '\\r').replaceAll('\n', '\\n')}");
    _buffer += chunk;

    if (_buffer.length > 256) {
      _buffer = _buffer.substring(_buffer.length - 64);
    }

    final parts = _buffer.split(RegExp(r'[\r\n]+'));
    if (parts.length > 1) {
      for (int i = 0; i < parts.length - 1; i++) {
        _parseSegment(parts[i]);
      }
      _buffer = parts.last;
    } else if (_buffer.length >= 6) {
      final match = RegExp(r'DIST:\s*(\d+)').firstMatch(_buffer);
      if (match != null) {
        final int? dist = int.tryParse(match.group(1)!);
        if (dist != null && dist > 0 && dist < 500) {
          onDistanceUpdated?.call(dist);
          _buffer = "";
        }
      }
    }
  }

  void _parseSegment(String line) {
    final trimmed = line.trim();
    if (trimmed.isEmpty) return;

    final match = RegExp(r'(\d+)').firstMatch(trimmed);
    if (match != null) {
      final int? dist = int.tryParse(match.group(1)!);
      if (dist != null && dist > 0 && dist < 500) {
        onDistanceUpdated?.call(dist);
      }
    }
  }

  Future<void> disconnect() async {
    await _inputSub?.cancel();
    _inputSub = null;
    try {
      await _connection?.close();
    } catch (_) {}
    _connection = null;
  }
}