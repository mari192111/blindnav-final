import 'package:flutter/services.dart';
import 'package:flutter_tts/flutter_tts.dart';

class VoiceAndButtonService {
  static const MethodChannel _channel = MethodChannel('bto/hardware_buttons');

  final FlutterTts tts;
  double _ttsVolume = 1.0;
  double _speechRate = 0.5;

  final Future<void> Function() onTriggerScan;
  final Future<void> Function() onTriggerDistanceReport;

  VoiceAndButtonService({
    required this.tts,
    required this.onTriggerScan,
    required this.onTriggerDistanceReport,
  });

  double get volume => _ttsVolume;
  double get speechRate => _speechRate;

  Future<void> initialize() async {
    await tts.setVolume(_ttsVolume);
    await tts.setSpeechRate(_speechRate);

    _channel.setMethodCallHandler((MethodCall call) async {
      switch (call.method) {
        case 'volumeUp':
          await onTriggerScan();
          break;
        case 'volumeDown':
          await onTriggerDistanceReport();
          break;
        case 'volumeUpLong':
          await increaseVolume();
          break;
        case 'volumeDownLong':
          await decreaseVolume();
          break;
      }
    });
  }

  Future<void> increaseVolume() async {
    _ttsVolume = (_ttsVolume + 0.2).clamp(0.2, 1.0);
    await tts.setVolume(_ttsVolume);
    final int pct = (_ttsVolume * 100).round();
    await tts.stop();
    await tts.speak("Voice volume $pct percent");
  }

  Future<void> decreaseVolume() async {
    _ttsVolume = (_ttsVolume - 0.2).clamp(0.2, 1.0);
    await tts.setVolume(_ttsVolume);
    final int pct = (_ttsVolume * 100).round();
    await tts.stop();
    await tts.speak("Voice volume $pct percent");
  }

  Future<void> increaseSpeechRate() async {
    _speechRate = (_speechRate + 0.1).clamp(0.3, 0.8);
    await tts.setSpeechRate(_speechRate);
    await tts.stop();
    await tts.speak("Speech speed increased");
  }

  Future<void> decreaseSpeechRate() async {
    _speechRate = (_speechRate - 0.1).clamp(0.3, 0.8);
    await tts.setSpeechRate(_speechRate);
    await tts.stop();
    await tts.speak("Speech speed decreased");
  }
}