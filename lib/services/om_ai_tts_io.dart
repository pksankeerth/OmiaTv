import 'package:flutter/foundation.dart';
import 'package:flutter_tts/flutter_tts.dart';

/// Native IO TTS adapter powered by `flutter_tts` (Android, Windows, macOS,
/// iOS, Linux). Kept out of Web builds via conditional import.
class OmAiTtsAdapter {
  final FlutterTts _tts = FlutterTts();

  Future<void> init({
    required VoidCallback onStart,
    required VoidCallback onComplete,
    required VoidCallback onCancel,
    required ValueChanged<String> onError,
  }) async {
    _tts.setStartHandler(onStart);
    _tts.setCompletionHandler(onComplete);
    _tts.setCancelHandler(onCancel);
    _tts.setErrorHandler((dynamic msg) {
      onError(msg?.toString() ?? 'TTS error');
    });
    await _tts.setLanguage('en-US');
    await _tts.setSpeechRate(0.52);
    await _tts.setVolume(1.0);
    await _tts.setPitch(1.0);
    await _tts.awaitSpeakCompletion(true);
  }

  Future<void> speak(String text) async {
    await _tts.speak(text);
  }

  Future<void> stop() async {
    await _tts.stop();
  }
}
