import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:speech_to_text/speech_recognition_error.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;
import 'om_ai_tts_stub.dart'
    if (dart.library.io) 'om_ai_tts_io.dart'
    if (dart.library.js_interop) 'om_ai_tts_web.dart';
import 'settings_store.dart';

/// Explicit 4-state voice interaction state machine for OM AI.
enum VoiceState {
  idle,
  listening,
  thinking,
  speaking,
}

/// Cross-platform voice recognition (STT) + spoken voice output (TTS)
/// controller for OM AI powered by `speech_to_text`, native `flutter_tts`,
/// and Web `window.speechSynthesis` (via conditional import).
class OmAiVoiceService {
  OmAiVoiceService._();
  static final OmAiVoiceService instance = OmAiVoiceService._();

  static const String _greetingPrefKey = 'om_ai_spoken_greeting_v1';
  static const String _mutePrefKey = 'om_ai_voice_reply_muted_v1';

  final stt.SpeechToText _speech = stt.SpeechToText();
  final OmAiTtsAdapter _tts = OmAiTtsAdapter();

  final ValueNotifier<VoiceState> voiceState =
      ValueNotifier<VoiceState>(VoiceState.idle);
  final ValueNotifier<bool> isListening = ValueNotifier<bool>(false);
  final ValueNotifier<bool> isSpeaking = ValueNotifier<bool>(false);
  final ValueNotifier<double> soundLevel = ValueNotifier<double>(0.0);
  final ValueNotifier<String> liveTranscript = ValueNotifier<String>('');
  final ValueNotifier<String> statusMessage = ValueNotifier<String>('');
  final ValueNotifier<bool> spokenGreetingEnabled = ValueNotifier<bool>(true);
  final ValueNotifier<bool> voiceReplyMuted = ValueNotifier<bool>(false);
  final ValueNotifier<bool?> speechSupported = ValueNotifier<bool?>(null);

  bool _initialized = false;
  bool _available = false;
  bool _ttsInitialized = false;
  bool _greetingLoaded = false;
  bool _homeGreetingSpokenThisSession = false;

  Timer? _silenceTimer;
  ValueChanged<String>? _activeOnFinalTranscript;
  bool _finalSubmitted = false;

  bool get isAvailable => _available;

  Future<void> loadPreferences() async {
    if (_greetingLoaded) return;
    _greetingLoaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final enabled = prefs.getBool(_greetingPrefKey) ?? true;
      spokenGreetingEnabled.value = enabled;
      FloxSettingsStore.omAiSpokenGreeting = enabled;
      voiceReplyMuted.value = prefs.getBool(_mutePrefKey) ?? false;
    } catch (_) {}
  }

  Future<void> setVoiceReplyMuted(bool muted) async {
    voiceReplyMuted.value = muted;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_mutePrefKey, muted);
    } catch (_) {}
    if (muted && isSpeaking.value) {
      await stopSpeaking();
    }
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
        onStart: () {
          isSpeaking.value = true;
          voiceState.value = VoiceState.speaking;
        },
        onComplete: () {
          isSpeaking.value = false;
          if (voiceState.value == VoiceState.speaking) {
            voiceState.value = VoiceState.idle;
          }
        },
        onCancel: () {
          isSpeaking.value = false;
          if (voiceState.value == VoiceState.speaking) {
            voiceState.value = VoiceState.idle;
          }
        },
        onError: (String msg) {
          isSpeaking.value = false;
          if (voiceState.value == VoiceState.speaking) {
            voiceState.value = VoiceState.idle;
          }
          debugPrint('OmAiVoiceService TTS warning: $msg');
        },
      );
    } catch (e) {
      debugPrint('OmAiVoiceService TTS init warning: $e');
    }
  }

  void setThinking() {
    _silenceTimer?.cancel();
    isListening.value = false;
    soundLevel.value = 0.0;
    voiceState.value = VoiceState.thinking;
  }

  void setIdle() {
    _silenceTimer?.cancel();
    isListening.value = false;
    isSpeaking.value = false;
    soundLevel.value = 0.0;
    voiceState.value = VoiceState.idle;
  }

  Future<void> speak(String text, {bool interrupt = true}) async {
    final clean = text.trim();
    if (clean.isEmpty) {
      if (voiceState.value == VoiceState.thinking) {
        voiceState.value = VoiceState.idle;
      }
      return;
    }
    await ensureTtsInitialized();
    if (voiceReplyMuted.value) {
      if (voiceState.value == VoiceState.thinking ||
          voiceState.value == VoiceState.speaking) {
        voiceState.value = VoiceState.idle;
      }
      return;
    }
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
      voiceState.value = VoiceState.speaking;
      await _tts.speak(clean);
    } catch (e) {
      isSpeaking.value = false;
      if (voiceState.value == VoiceState.speaking) {
        voiceState.value = VoiceState.idle;
      }
      debugPrint('OmAiVoiceService speak warning: $e');
    }
  }

  Future<void> stopSpeaking() async {
    isSpeaking.value = false;
    if (voiceState.value == VoiceState.speaking) {
      voiceState.value = VoiceState.idle;
    }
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
      voiceState.value = VoiceState.listening;
    } else if (normalized == 'notlistening' || normalized == 'done') {
      isListening.value = false;
      soundLevel.value = 0.0;
      final buffered = liveTranscript.value.trim();
      if (!_finalSubmitted &&
          buffered.isNotEmpty &&
          _activeOnFinalTranscript != null) {
        _submitTranscript(buffered);
      } else if (voiceState.value == VoiceState.listening) {
        voiceState.value = VoiceState.idle;
      }
    }
  }

  void _handleError(SpeechRecognitionError error) {
    _silenceTimer?.cancel();
    isListening.value = false;
    soundLevel.value = 0.0;
    final buffered = liveTranscript.value.trim();
    if (!_finalSubmitted &&
        buffered.isNotEmpty &&
        _activeOnFinalTranscript != null) {
      _submitTranscript(buffered);
      return;
    }
    voiceState.value = VoiceState.idle;
    statusMessage.value = error.errorMsg.isNotEmpty
        ? 'Voice: ${error.errorMsg}'
        : 'Could not hear audio. Try again or use Search.';
  }

  void _submitTranscript(String words) {
    if (_finalSubmitted) return;
    final clean = words.trim();
    _silenceTimer?.cancel();
    isListening.value = false;
    soundLevel.value = 0.0;
    final cb = _activeOnFinalTranscript;
    _activeOnFinalTranscript = null;
    if (clean.isEmpty || cb == null) {
      voiceState.value = VoiceState.idle;
      return;
    }
    _finalSubmitted = true;
    voiceState.value = VoiceState.thinking;
    try {
      _speech.stop();
    } catch (_) {}
    cb(clean);
  }

  /// Stops active listening immediately and submits any captured transcript
  /// (transitioning to [VoiceState.thinking]), or returns to [VoiceState.idle].
  Future<void> submitActiveListeningNow() async {
    _silenceTimer?.cancel();
    final buffered = liveTranscript.value.trim();
    if (!_finalSubmitted &&
        buffered.isNotEmpty &&
        _activeOnFinalTranscript != null) {
      _submitTranscript(buffered);
      return;
    }
    await stopListening();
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
      voiceState.value = VoiceState.idle;
      onUnavailable?.call();
      return;
    }

    _silenceTimer?.cancel();
    _finalSubmitted = false;
    _activeOnFinalTranscript = onFinalTranscript;
    liveTranscript.value = '';
    statusMessage.value = 'Listening… speak a channel, sport, or movie';
    isListening.value = true;
    voiceState.value = VoiceState.listening;

    try {
      await _speech.listen(
        onResult: (result) {
          if (_finalSubmitted) return;
          final words = result.recognizedWords.trim();
          liveTranscript.value = words;
          if (words.isNotEmpty) {
            _silenceTimer?.cancel();
            if (result.finalResult) {
              _submitTranscript(words);
            } else {
              // Auto-submit after ~1.7s of silence (fixes Web infinite listening).
              _silenceTimer = Timer(
                const Duration(milliseconds: 1700),
                () => _submitTranscript(liveTranscript.value),
              );
            }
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
      _silenceTimer?.cancel();
      isListening.value = false;
      soundLevel.value = 0.0;
      voiceState.value = VoiceState.idle;
      statusMessage.value = 'Voice input failed. Please use Search.';
    }
  }

  Future<void> stopListening() async {
    _silenceTimer?.cancel();
    _activeOnFinalTranscript = null;
    isListening.value = false;
    soundLevel.value = 0.0;
    if (voiceState.value == VoiceState.listening) {
      voiceState.value = VoiceState.idle;
    }
    try {
      await _speech.stop();
    } catch (_) {}
  }
}
