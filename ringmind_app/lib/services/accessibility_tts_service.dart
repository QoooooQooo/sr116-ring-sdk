import 'package:flutter_tts/flutter_tts.dart';

/// Pure-offline on-device TTS wrapper (iOS AVSpeechSynthesizer / Android TTS)
/// for Elderly / Children / Visually-Impaired Care & Accessibility Mode.
class AccessibilityTtsService {
  final FlutterTts _tts = FlutterTts();
  bool _initialized = false;
  bool enabled = false;

  Future<void> init() async {
    if (_initialized) return;
    try {
      await _tts.setLanguage('zh-CN');
      await _tts.setSpeechRate(0.48);
      await _tts.setVolume(1.0);
      await _tts.setPitch(1.0);
      _initialized = true;
    } catch (_) {
      // Safe no-op in headless unit tests
    }
  }

  Future<void> speak(String text, {bool force = false}) async {
    if (!force && !enabled) return;
    if (text.trim().isEmpty) return;
    await init();
    try {
      await _tts.stop();
      await _tts.speak(text);
    } catch (_) {}
  }

  Future<void> stop() async {
    try {
      await _tts.stop();
    } catch (_) {}
  }
}
