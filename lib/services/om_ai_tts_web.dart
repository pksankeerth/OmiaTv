import 'dart:async';
import 'dart:js_interop';
import 'package:flutter/foundation.dart';
import 'package:web/web.dart' as web;

/// Web TTS adapter powered by the browser's `window.speechSynthesis` API.
class OmAiTtsAdapter {
  VoidCallback? _onStart;
  VoidCallback? _onComplete;
  VoidCallback? _onCancel;
  ValueChanged<String>? _onError;
  Timer? _watchdogTimer;
  bool _active = false;

  Future<void> init({
    required VoidCallback onStart,
    required VoidCallback onComplete,
    required VoidCallback onCancel,
    required ValueChanged<String> onError,
  }) async {
    _onStart = onStart;
    _onComplete = onComplete;
    _onCancel = onCancel;
    _onError = onError;
  }

  Future<void> speak(String text) async {
    final clean = text.trim();
    if (clean.isEmpty) {
      _onComplete?.call();
      return;
    }
    try {
      final synth = web.window.speechSynthesis;
      synth.cancel();
      _watchdogTimer?.cancel();

      final utterance = web.SpeechSynthesisUtterance(clean)
        ..lang = 'en-US'
        ..rate = 1.0
        ..pitch = 1.0
        ..volume = 1.0;

      _active = true;
      utterance.onstart = ((web.Event _) {
        if (!_active) return;
        _onStart?.call();
      }).toJS;
      utterance.onend = ((web.Event _) {
        if (!_active) return;
        _active = false;
        _watchdogTimer?.cancel();
        _onComplete?.call();
      }).toJS;
      utterance.onerror = ((web.Event _) {
        if (!_active) return;
        _active = false;
        _watchdogTimer?.cancel();
        _onError?.call('Web speechSynthesis error');
      }).toJS;

      _onStart?.call();
      synth.speak(utterance);

      // Safety watchdog in case the browser suppresses `onend` after tab switch.
      final approxMs = (clean.length * 85).clamp(2800, 14000);
      _watchdogTimer = Timer(Duration(milliseconds: approxMs), () {
        if (!_active) return;
        if (!synth.speaking) {
          _active = false;
          _onComplete?.call();
        }
      });
    } catch (e) {
      _active = false;
      _watchdogTimer?.cancel();
      _onError?.call(e.toString());
    }
  }

  Future<void> stop() async {
    _active = false;
    _watchdogTimer?.cancel();
    try {
      web.window.speechSynthesis.cancel();
    } catch (_) {}
    _onCancel?.call();
  }
}
