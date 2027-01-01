import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:speech_to_text/speech_recognition_error.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;
import 'om_ai_tts_stub.dart' if (dart.library.io) 'om_ai_tts_io.dart';
import 'settings_store.dart';

/// Cross-platform voice recognition (STT) + spoken voice output (TTS)
/// controller for OM AI powered by `speech_to_text` and native `flutter_tts`
/// (with a safe Web stub via conditional import).
class OmAiVoiceService {
  OmAiVoiceService._();
  static final OmAiVoiceService instance = OmAiVoiceService._();

  static const String _greetingPrefKey = 'om_ai_spoken_greeting_v1';

  final stt.SpeechToText _speech = stt.SpeechToText();
  final OmAiTtsAdapter _tts = OmAiTtsAdapter();

  final ValueNotifier<bool> isListening = ValueNotifier<bool>(false);
  final ValueNotifier<bool> isSpeaking = ValueNotifier<bool>(false);
  final ValueNotifier<double> soundLevel = ValueNotifier<double>(0.0);
  final ValueNotifier<String> liveTranscript = ValueNotifier<String>('');
  final ValueNotifier<String> statusMessage = ValueNotifier<String>('');
  final ValueNotifier<bool> spokenGreetingEnabled = ValueNotifier<bool>(true);
  final ValueNotifier<bool?> speechSupported = ValueNotifier<bool?>(null);

  bool _initialized = false;
  bool _available = false;
  bool _ttsInitialized = false;
  bool _greetingLoaded = false;
  bool _homeGreetingSpokenThisSession = false;

  bool get isAvailable => _available;

  Future<void> loadPreferences() async {
    if (_greetingLoaded) return;
    _greetingLoaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final enabled = prefs.getBool(_greetingPrefKey) ?? true;
      spokenGreetingEnabled.value = enabled;
      FloxSettingsStore.omAiSpokenGreeting = enabled;
    } catch (_) {}
  }

  Future<void> setSpokenGreetingEnabled(bool enabled) async {
    spokenGreetingEnabled.value = enabled;
    FloxSettingsStore.omAiSpokenGreeting = enabled;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_greetingPrefKey, enabled);
    } catch (_) {}
    if (!enabled) {
      await stopSpeaking();
    }
  }

  Future<void> ensureTtsInitialized() async {
    if (_ttsInitialized) return;
    _ttsInitialized = true;
    await loadPreferences();
    try {
      await _tts.init(
        onStart: () => isSpeaking.value = true,
        onComplete: () => isSpeaking.value = false,
        onCancel: () => isSpeaking.value = false,
        onError: (String msg) {
          isSpeaking.value = false;
          debugPrint('OmAiVoiceService TTS warning: $msg');
        },
      );
    } catch (e) {
      debugPrint('OmAiVoiceService TTS init warning: $e');
    }
  }

  Future<void> speak(String text, {bool interrupt = true}) async {
    final clean = text.trim();
    if (clean.isEmpty) return;
    await ensureTtsInitialized();
    if (isListening.value) {
      await stopListening();
    }
    if (interrupt) {
      try {
        await _tts.stop();
      } catch (_) {}
    }
    try {
      isSpeaking.value = true;
      await _tts.speak(clean);
    } catch (e) {
      isSpeaking.value = false;
      debugPrint('OmAiVoiceService speak warning: $e');
    }
  }

  Future<void> stopSpeaking() async {
    isSpeaking.value = false;
    try {
      await _tts.stop();
    } catch (_) {}
  }

  /// Plays a brief, interactive spoken welcome greeting on the Home Screen
  /// once per session when the Settings toggle is enabled.
  Future<void> speakHomeWelcomeIfNeeded(String profileName) async {
    await loadPreferences();
    if (!spokenGreetingEnabled.value || _homeGreetingSpokenThisSession) {
      return;
    }
    _homeGreetingSpokenThisSession = true;
    final cleanName = profileName.trim().isEmpty ? 'there' : profileName.trim();
    await speak(
      'Welcome back, $cleanName. Ask Om AI anytime to search, switch channels, or manage sources.',
    );
  }

  void clearStatus() {
    statusMessage.value = '';
    liveTranscript.value = '';
  }

  Future<bool> checkAvailability() => ensureInitialized();

  Future<bool> ensureInitialized() async {
    if (_initialized && _available) return true;
    _initialized = true;
    try {
      final initOk = await _speech.initialize(
        onStatus: _handleStatus,
        onError: _handleError,
      );
      final hasPerm = initOk ? await _speech.hasPermission : false;
      _available = initOk && hasPerm;
      speechSupported.value = _available;
      if (!_available) {
        // Allow retry on next user tap (e.g., after granting mic permission).
        _initialized = false;
      }
      statusMessage.value = _available
          ? 'Ready to listen'
          : 'Voice search unavailable on this device — use text search.';
    } catch (e) {
      debugPrint('OmAiVoiceService init warning: $e');
      _initialized = false;
      _available = false;
      speechSupported.value = false;
      statusMessage.value =
          'Voice search unavailable on this device — use text search.';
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
    VoidCallback? onUnavailable,
  }) async {
    if (isSpeaking.value) {
      await stopSpeaking();
    }
    final ok = await ensureInitialized();
    if (!ok) {
      onUnavailable?.call();
      return;
    }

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
