import 'package:flutter/foundation.dart';

/// Web / non-IO no-op TTS adapter so `flutter_tts_web.dart` (which has
/// JS-interop cast issues under strict dart2js) is never imported on Web.
class OmAiTtsAdapter {
  Future<void> init({
    required VoidCallback onStart,
    required VoidCallback onComplete,
    required VoidCallback onCancel,
    required ValueChanged<String> onError,
  }) async {}

  Future<void> speak(String text) async {
    onNoop();
  }

  Future<void> stop() async {}

  void onNoop() {}
}
