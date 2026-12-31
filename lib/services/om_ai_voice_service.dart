import 'package:flutter/foundation.dart';
import 'package:speech_to_text/speech_recognition_error.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;

/// Cross-platform voice recognition controller for OM AI powered by
/// `speech_to_text`. Handles devices without microphones or speech services
/// gracefully without throwing.
class OmAiVoiceService {
  OmAiVoiceService._();
  static final OmAiVoiceService instance = OmAiVoiceService._();

  final stt.SpeechToText _speech = stt.SpeechToText();

  final ValueNotifier<bool> isListening = ValueNotifier<bool>(false);
  final ValueNotifier<double> soundLevel = ValueNotifier<double>(0.0);
  final ValueNotifier<String> liveTranscript = ValueNotifier<String>('');
  final ValueNotifier<String> statusMessage = ValueNotifier<String>('');

  bool _initialized = false;
  bool _available = false;

  bool get isAvailable => _available;

  Future<bool> ensureInitialized() async {
    if (_initialized) return _available;
    _initialized = true;
    try {
      _available = await _speech.initialize(
        onStatus: _handleStatus,
        onError: _handleError,
      );
      statusMessage.value = _available
          ? 'Ready to listen'
          : 'Voice input is unavailable on this device. Use Search instead.';
    } catch (e) {
      debugPrint('OmAiVoiceService init warning: $e');
      _available = false;
      statusMessage.value =
          'Voice input unavailable here. Try Search instead.';
    }
    return _available;
  }

  void _handleStatus(String status) {
    final normalized = status.toLowerCase();
    if (normalized == 'listening') {
      isListening.value = true;
    } else if (normalized == 'notlistening' || normalized == 'done') {
      isListening.value = false;
      soundLevel.value = 0.0;
    }
  }

  void _handleError(SpeechRecognitionError error) {
    isListening.value = false;
    soundLevel.value = 0.0;
    statusMessage.value = error.errorMsg.isNotEmpty
        ? 'Voice: ${error.errorMsg}'
        : 'Could not hear audio. Try again or use Search.';
  }

  Future<void> startListening({
    required ValueChanged<String> onFinalTranscript,
  }) async {
    final ok = await ensureInitialized();
    if (!ok) return;

    liveTranscript.value = '';
    statusMessage.value = 'Listening… speak a channel, sport, or movie';
    isListening.value = true;

    try {
      await _speech.listen(
        onResult: (result) {
          final words = result.recognizedWords.trim();
          liveTranscript.value = words;
          if (result.finalResult && words.isNotEmpty) {
            isListening.value = false;
            soundLevel.value = 0.0;
            onFinalTranscript(words);
          }
        },
        onSoundLevelChange: (double level) {
          final normalized = ((level + 2.0) / 12.0).clamp(0.0, 1.0);
          soundLevel.value = normalized;
        },
        listenOptions: stt.SpeechListenOptions(
          partialResults: true,
          cancelOnError: true,
        ),
      );
    } catch (e) {
      debugPrint('OmAiVoiceService listen warning: $e');
      isListening.value = false;
      soundLevel.value = 0.0;
      statusMessage.value = 'Voice input failed. Please use Search.';
    }
  }

  Future<void> stopListening() async {
    isListening.value = false;
    soundLevel.value = 0.0;
    try {
      await _speech.stop();
    } catch (_) {}
  }
}
