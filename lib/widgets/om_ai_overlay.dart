import 'dart:async';
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../flox_version_service.dart';
import '../navigation/tv_back_handler.dart';
import '../profile_storage.dart';
import '../services/flox_nav_shell.dart';
import '../services/om_ai_agent_service.dart';
import '../services/om_ai_global_controller.dart';
import '../services/om_ai_profile_memory.dart';
import '../services/om_ai_voice_service.dart';
import '../services/parental_control_service.dart';
import '../settings_screen.dart';
import '../tv_focus.dart';
import 'om_ai_orb_button.dart';
import 'tv_click_to_edit_field.dart';

/// Opens the sleek glassmorphic **OM AI** conversational overlay passing
/// `currentScreenContext` and `activeProfileId`. Restores D-pad focus cleanly
/// to [returnFocusNode] (or previous primary focus) when closed via Back or
/// selection.
Future<void> showOmAiOverlay({
  required BuildContext context,
  required OmAiScreenContext currentScreenContext,
  String? routeLabel,
  String? activeProfileId,
  FocusNode? returnFocusNode,
  ValueChanged<OmAiDestination>? onNavigate,
  ValueChanged<OmAiAction>? onAction,
  ValueChanged<OmAiToolCall>? onToolCall,
  bool startAtStep2 = false,
}) async {
  if (OmAiGlobalController.instance.isOverlayOpen.value) return;
  OmAiGlobalController.instance.isOverlayOpen.value = true;
  final previousFocus = returnFocusNode ?? FocusManager.instance.primaryFocus;
  final resolvedProfileId =
      (activeProfileId != null && activeProfileId.trim().isNotEmpty)
          ? activeProfileId.trim()
          : FloxProfileStorage.activeProfileId;

  try {
    await showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Close OM AI',
      barrierColor: Colors.black.withValues(alpha: 0.62),
      transitionDuration: const Duration(milliseconds: 190),
      pageBuilder: (dialogCtx, _, _) => _OmAiOverlayPanel(
        screenContext: currentScreenContext,
        routeLabel: routeLabel,
        profileId: resolvedProfileId,
        startAtStep2: startAtStep2 ||
            currentScreenContext != OmAiScreenContext.home,
        onNavigate: onNavigate,
        onAction: onAction,
        onToolCall: onToolCall,
      ),
      transitionBuilder: (_, animation, _, child) {
        final curved = CurvedAnimation(
          parent: animation,
          curve: Curves.easeOutCubic,
        );
        return FadeTransition(
          opacity: curved,
          child: ScaleTransition(
            scale: Tween<double>(begin: 0.96, end: 1.0).animate(curved),
            child: child,
          ),
        );
      },
    );
  } finally {
    OmAiGlobalController.instance.isOverlayOpen.value = false;
  }

  await OmAiVoiceService.instance.stopListening();
  await OmAiVoiceService.instance.stopSpeaking();
  restoreFloxFocusNode(previousFocus);
}

class _OmAiOverlayPanel extends StatefulWidget {
  final OmAiScreenContext screenContext;
  final String? routeLabel;
  final String profileId;
  final bool startAtStep2;
  final ValueChanged<OmAiDestination>? onNavigate;
  final ValueChanged<OmAiAction>? onAction;
  final ValueChanged<OmAiToolCall>? onToolCall;

  const _OmAiOverlayPanel({
    required this.screenContext,
    this.routeLabel,
    required this.profileId,
    required this.startAtStep2,
    this.onNavigate,
    this.onAction,
    this.onToolCall,
  });

  @override
  State<_OmAiOverlayPanel> createState() => _OmAiOverlayPanelState();
}

class _OmAiOverlayPanelState extends State<_OmAiOverlayPanel> {
  final FocusScopeNode _modalFocusScopeNode = FocusScopeNode(
    debugLabel: 'om_ai_modal_scope',
  );
  final FocusNode _voiceBtnFocus = FocusNode(debugLabel: 'om_ai_voice_btn');
  final FocusNode _goBtnFocus = FocusNode(debugLabel: 'om_ai_go_btn');
  final FocusNode _closeBtnFocus = FocusNode(debugLabel: 'om_ai_close_btn');
  final FocusNode _searchFieldFocus = FocusNode(debugLabel: 'om_ai_search_tf');
  final TextEditingController _searchCtrl = TextEditingController();

  late OmAiScreenContext _activeStepContext;
  late bool _showingStep2;
  bool _isClosing = false;
  bool _isThinking = false;
  String _lastPrompt = '';
  OmAiAgentResponse? _agentResponse;

  OmAiVibeSuggestion? _vibe;
  OmAiVibeSuggestion? _pivot;

  @override
  void initState() {
    super.initState();
    _activeStepContext = widget.screenContext;
    _showingStep2 = widget.startAtStep2;
    unawaited(_refreshSuggestions());
    unawaited(OmAiVoiceService.instance.loadPreferences());
    unawaited(OmAiVoiceService.instance.checkAvailability());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _modalFocusScopeNode.requestFocus();
      safeRequestFocus(_voiceBtnFocus, isMounted: () => mounted);
    });
  }

  @override
  void dispose() {
    _modalFocusScopeNode.dispose();
    _voiceBtnFocus.dispose();
    _goBtnFocus.dispose();
    _closeBtnFocus.dispose();
    _searchFieldFocus.dispose();
    _searchCtrl.dispose();
    super.dispose();
  }

  KeyEventResult _handleModalKeyEvent(FocusNode node, KeyEvent event) {
    final key = event.logicalKey;
    if (isTvBackKey(key)) {
      if (event is KeyDownEvent) {
        if (OmAiVoiceService.instance.isListening.value) {
          unawaited(OmAiVoiceService.instance.stopListening());
        } else {
          _close();
        }
      }
      return KeyEventResult.handled;
    }

    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }

    final direction = switch (key) {
      LogicalKeyboardKey.arrowLeft => TraversalDirection.left,
      LogicalKeyboardKey.arrowRight => TraversalDirection.right,
      LogicalKeyboardKey.arrowUp => TraversalDirection.up,
      LogicalKeyboardKey.arrowDown => TraversalDirection.down,
      _ => null,
    };
    if (direction != null) {
      _modalFocusScopeNode.focusInDirection(direction);
      return KeyEventResult.handled;
    }

    return KeyEventResult.ignored;
  }

  Future<void> _refreshSuggestions() async {
    final mem = OmAiProfileMemory.instance;
    final vibe = await mem.getVibeSuggestion(
      profileId: widget.profileId,
      context: _activeStepContext,
    );
    final pivot = await mem.getMoodPivotSuggestion(
      profileId: widget.profileId,
      context: _activeStepContext,
    );
    if (!mounted) return;
    setState(() {
      _vibe = vibe;
      _pivot = pivot;
    });
  }

  void _close() {
    if (_isClosing || !mounted) return;
    _isClosing = true;
    Navigator.of(context).pop();
  }

  void _emitAction(OmAiAction action, {bool record = true}) {
    if (record) {
      unawaited(
        OmAiProfileMemory.instance.recordSignal(
          profileId: widget.profileId,
          liveLanguage: action.kind == OmAiAction.kindLanguage
              ? action.value
              : (action.kind == OmAiAction.kindCategory
                  ? action.secondaryValue
                  : null),
          liveCategory: action.kind == OmAiAction.kindCategory
              ? action.value
              : (action.kind == OmAiAction.kindLanguage
                  ? action.secondaryValue
                  : null),
          sportsLeague:
              action.kind == OmAiAction.kindSport ? action.value : null,
          vodGenre: action.kind == OmAiAction.kindGenre ? action.value : null,
          vodEra: action.kind == OmAiAction.kindEra ? action.value : null,
          query: action.kind == OmAiAction.kindSearch ? action.value : null,
        ),
      );
    }
    _close();
    widget.onAction?.call(action);
  }

  void _handleVoiceTap() {
    final svc = OmAiVoiceService.instance;
    switch (svc.voiceState.value) {
      case VoiceState.listening:
        unawaited(svc.submitActiveListeningNow());
      case VoiceState.speaking:
        unawaited(svc.stopSpeaking());
      case VoiceState.thinking:
        break;
      case VoiceState.idle:
        unawaited(
          svc.startListening(
            onFinalTranscript: (transcript) {
              if (!mounted) return;
              _searchCtrl.text = transcript;
              _routeVoiceOrSearch(transcript);
            },
            onUnavailable: () {
              if (!mounted) return;
              safeRequestFocus(_searchFieldFocus, isMounted: () => mounted);
            },
          ),
        );
    }
  }

  void _routeVoiceOrSearch(String raw) {
    final query = raw.trim();
    if (query.isEmpty) return;
    unawaited(_runGeminiAgent(query));
  }

  Future<void> _executeFollowUpChip(OmAiFollowUpChip chip) async {
    await OmAiVoiceService.instance.stopSpeaking();
    _close();
    if (widget.onToolCall != null &&
        chip.toolCall.name == 'search_all_sources') {
      widget.onToolCall!(chip.toolCall);
      return;
    }
    await OmAiGlobalController.instance.executeToolCall(chip.toolCall);
  }

  Future<void> _runGeminiAgent(String query) async {
    if (!mounted) return;
    final norm = query.toLowerCase().trim();
    const confirmWords = <String>{
      'yes',
      'yeah',
      'yep',
      'sure',
      'ok',
      'okay',
      'open it',
      'go ahead',
      'do it',
    };
    if (confirmWords.contains(norm) &&
        (_agentResponse?.followUpChips.isNotEmpty ?? false)) {
      await _executeFollowUpChip(_agentResponse!.followUpChips.first);
      return;
    }

    _lastPrompt = query;
    OmAiVoiceService.instance.setThinking();
    setState(() {
      _isThinking = true;
      _agentResponse = null;
    });

    final response = await OmAiAgentService.instance.processQuery(
      prompt: query,
      screenContext: _activeStepContext,
      routeLabel: widget.routeLabel,
      profileId: widget.profileId,
    );
    if (!mounted) return;

    if (response.missingApiKey) {
      OmAiVoiceService.instance.setIdle();
      setState(() => _isThinking = false);
      final tool = OmAiToolCall(
        name: 'search_all_sources',
        args: {'query': query, 'category': 'all'},
      );
      _close();
      if (widget.onToolCall != null) {
        widget.onToolCall!(tool);
      } else {
        await OmAiGlobalController.instance.executeToolCall(tool);
      }
      return;
    }

    setState(() {
      _isThinking = false;
      _agentResponse = response;
    });

    if (response.spokenText.isNotEmpty) {
      unawaited(OmAiVoiceService.instance.speak(response.spokenText));
    } else {
      OmAiVoiceService.instance.setIdle();
    }

    final tool = response.toolCall;
    if (tool != null && !response.missingApiKey && !response.isError) {
      if (tool.name == 'unlock_parental_pin') {
        final unlocked = await ParentalControlService.instance
            .promptUnlockViewingRestrictions(
          context,
          reason:
              'Enter 4-digit Viewing Restrictions PIN to search mature content',
        );
        if (!mounted) return;
        if (!unlocked) {
          setState(() {
            _agentResponse = const OmAiAgentResponse(
              replyText: 'Viewing Restrictions remain locked.',
              spokenText: 'Viewing Restrictions remain locked.',
            );
          });
          return;
        }
        final searchTool = OmAiToolCall(
          name: 'search_all_sources',
          args: {
            'query': (tool.args['query'] ?? query).toString(),
            'category': (tool.args['category'] ?? 'all').toString(),
          },
        );
        _close();
        if (widget.onToolCall != null) {
          widget.onToolCall!(searchTool);
          return;
        }
        await OmAiGlobalController.instance.executeToolCall(searchTool);
        return;
      }
      if (tool.name == 'help_with_setting' ||
          (tool.name == 'manage_provider' &&
              (tool.args['action'] ?? '').toString() == 'list')) {
        // Keep overlay open so the user can read the answer & tap Jump to Settings if desired.
        return;
      }
      _close();
      if (widget.onToolCall != null && tool.name == 'search_all_sources') {
        widget.onToolCall!(tool);
        return;
      }
      await OmAiGlobalController.instance.executeToolCall(tool);
    }
  }

  void _navigateFromStep1(OmAiDestination dest) {
    if (dest == OmAiDestination.continueWatching) {
      _close();
      widget.onNavigate?.call(dest);
      return;
    }
    final nextCtx = switch (dest) {
      OmAiDestination.liveTv => OmAiScreenContext.liveTv,
      OmAiDestination.sportsHub => OmAiScreenContext.sportsHub,
      OmAiDestination.vod => OmAiScreenContext.vod,
      OmAiDestination.continueWatching => OmAiScreenContext.home,
    };
    OmAiProfileMemory.instance.pendingOpenContextAfterNavigate = nextCtx;
    _close();
    widget.onNavigate?.call(dest);
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final maxW = (size.width - 40).clamp(320.0, 820.0);
    final maxH = (size.height - 56).clamp(340.0, 640.0);

    return TvBackScope(
      onDismissOverlay: () {
        if (OmAiVoiceService.instance.isListening.value) {
          unawaited(OmAiVoiceService.instance.stopListening());
          return true;
        }
        return false;
      },
      onPop: _close,
      child: Center(
        child: Material(
          color: Colors.transparent,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(22),
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
              child: Container(
                width: maxW,
                constraints: BoxConstraints(maxHeight: maxH),
                padding: const EdgeInsets.fromLTRB(22, 18, 22, 20),
                decoration: BoxDecoration(
                  color: const Color(0xE80A1222),
                  borderRadius: BorderRadius.circular(22),
                  border: Border.all(
                    color: kFloxTvAccent.withValues(alpha: 0.45),
                    width: 1.4,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: kFloxTvAccent.withValues(alpha: 0.18),
                      blurRadius: 34,
                      spreadRadius: 2,
                    ),
                    BoxShadow(
                      color: const Color(0xFF9B5CFF).withValues(alpha: 0.16),
                      blurRadius: 42,
                      spreadRadius: 1,
                    ),
                  ],
                ),
                child: FocusScope(
                  node: _modalFocusScopeNode,
                  autofocus: true,
                  onKeyEvent: _handleModalKeyEvent,
                  child: FocusTraversalGroup(
                    policy: OrderedTraversalPolicy(),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _buildHeader(),
                        ValueListenableBuilder<AppUpdateInfo?>(
                          valueListenable:
                              FloxVersionService.instance.availableUpdateNotifier,
                          builder: (_, update, _) {
                            if (update == null) return const SizedBox.shrink();
                            return Padding(
                              padding: const EdgeInsets.only(top: 12),
                              child: _buildUpdateCard(update),
                            );
                          },
                        ),
                        const SizedBox(height: 12),
                        _buildLiquidGlassVoiceSearchPill(),
                        if (_isThinking || _agentResponse != null) ...[
                          const SizedBox(height: 10),
                          _buildAgentStatusBanner(),
                        ],
                        const SizedBox(height: 14),
                        _buildVibeRow(),
                        const SizedBox(height: 16),
                        Flexible(
                          child: SingleChildScrollView(
                            child: _showingStep2
                                ? _buildStep2Content()
                                : _buildStep1Content(),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHeader() {
    final stepTitle = _showingStep2
        ? 'What do you want to watch? • ${_activeStepContext.label}'
        : 'Where do you want to navigate?';

    return Row(
      children: [
        const OmAiAnimatedOrb(size: 36),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '✦ OM AI  •  ${widget.routeLabel ?? _activeStepContext.wireName}',
                style: const TextStyle(
                  color: kFloxTvAccent,
                  fontSize: 12,
                  fontWeight: FontWeight.w900,
                  letterSpacing: 1.2,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                stepTitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 10),
        FocusTraversalOrder(
          order: const NumericFocusOrder(4),
          child: ValueListenableBuilder<bool>(
            valueListenable: OmAiVoiceService.instance.voiceReplyMuted,
            builder: (_, muted, _) => _OmAiActionPill(
              icon: muted
                  ? Icons.volume_off_rounded
                  : Icons.volume_up_rounded,
              label: muted ? 'Muted' : 'Voice On',
              accent: muted ? const Color(0xFFFFD166) : kFloxTvAccent,
              onTap: () => unawaited(
                OmAiVoiceService.instance.setVoiceReplyMuted(!muted),
              ),
            ),
          ),
        ),
        const SizedBox(width: 8),
        FocusTraversalOrder(
          order: const NumericFocusOrder(5),
          child: _OmAiActionPill(
            focusNode: _closeBtnFocus,
            icon: Icons.close_rounded,
            label: 'Close',
            onTap: _close,
          ),
        ),
      ],
    );
  }

  Widget _buildUpdateCard(AppUpdateInfo update) {
    final rawNotes = update.notes.trim();
    final shortNotes = rawNotes.isNotEmpty
        ? rawNotes
            .replaceAll(RegExp(r'\r\n?'), '\n')
            .split('\n')
            .map((l) => l.replaceFirst(RegExp(r'^[#*\-\s]+'), '').trim())
            .where((l) => l.isNotEmpty)
            .take(2)
            .join(' • ')
        : 'Playback, UI, and stability improvements are ready to install.';

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      decoration: BoxDecoration(
        color: kFloxTvAccent.withValues(alpha: 0.11),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: kFloxTvAccent.withValues(alpha: 0.55),
          width: 1.2,
        ),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: kFloxTvAccent.withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(10),
            ),
            child: const Icon(
              Icons.system_update_rounded,
              color: kFloxTvAccent,
              size: 18,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Update v${update.version} Available',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  shortNotes,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.78),
                    fontSize: 11.5,
                    height: 1.3,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          FocusTraversalOrder(
            order: const NumericFocusOrder(4),
            child: _OmAiActionPill(
              icon: Icons.download_rounded,
              label: 'Install Update',
              accent: kFloxTvAccent,
              onTap: () {
                final hostCtx =
                    FloxNavShell.instance.navigatorKey?.currentContext ??
                        context;
                _close();
                if (hostCtx.mounted) {
                  unawaited(
                    FloxVersionService.instance.showUpdateModal(
                      hostCtx,
                      release: update.release,
                    ),
                  );
                }
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLiquidGlassVoiceSearchPill() {
    return ClipRRect(
      borderRadius: BorderRadius.circular(20),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
        child: Container(
          padding: const EdgeInsets.fromLTRB(14, 14, 14, 12),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                Colors.white.withValues(alpha: 0.11),
                kFloxTvAccent.withValues(alpha: 0.08),
                const Color(0xFF9B5CFF).withValues(alpha: 0.10),
              ],
            ),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: kFloxTvAccent.withValues(alpha: 0.38),
              width: 1.2,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Prominent custom-painted 4-state liquid-glass OmAiVoiceOrb.
              Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    FocusTraversalOrder(
                      order: const NumericFocusOrder(1),
                      child: OmAiVoiceOrb(
                        size: 74,
                        focusNode: _voiceBtnFocus,
                        onTap: _handleVoiceTap,
                      ),
                    ),
                    const SizedBox(height: 6),
                    ValueListenableBuilder<VoiceState>(
                      valueListenable: OmAiVoiceService.instance.voiceState,
                      builder: (_, vState, _) => ValueListenableBuilder<String>(
                        valueListenable:
                            OmAiVoiceService.instance.liveTranscript,
                        builder: (_, words, _) =>
                            ValueListenableBuilder<bool?>(
                          valueListenable:
                              OmAiVoiceService.instance.speechSupported,
                          builder: (_, supported, _) {
                            final String statusText;
                            final Color statusColor;
                            switch (vState) {
                              case VoiceState.listening:
                                statusText = words.isEmpty
                                    ? 'Listening… speak a movie, show, actor, or sport'
                                    : words;
                                statusColor = const Color(0xFF38E8FF);
                              case VoiceState.thinking:
                                statusText = 'Thinking… processing your request';
                                statusColor = const Color(0xFFFFD166);
                              case VoiceState.speaking:
                                statusText =
                                    'Speaking reply… tap the orb to stop';
                                statusColor = const Color(0xFF38E8FF);
                              case VoiceState.idle:
                                statusText = supported == false
                                    ? 'Speech service unavailable on this device — type to search'
                                    : 'Voice search, where the device supports it  •  On TV, just press the mic and say the name.';
                                statusColor =
                                    Colors.white.withValues(alpha: 0.72);
                            }
                            return Text(
                              statusText,
                              textAlign: TextAlign.center,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: statusColor,
                                fontSize: vState == VoiceState.idle ? 11.5 : 12.5,
                                fontWeight: vState == VoiceState.idle
                                    ? FontWeight.w600
                                    : FontWeight.w700,
                              ),
                            );
                          },
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: FocusTraversalOrder(
                      order: const NumericFocusOrder(2),
                      child: TvClickToEditField(
                        controller: _searchCtrl,
                        focusNode: _searchFieldFocus,
                        leftFocusNode: _voiceBtnFocus,
                        rightFocusNode: _goBtnFocus,
                        icon: Icons.search_rounded,
                        hint: 'Movies, series, shows, actors, live TV, sports…',
                        isDense: true,
                        fillColor: Colors.black.withValues(alpha: 0.24),
                        borderRadius: 999,
                        textInputAction: TextInputAction.search,
                        onSubmitted: _routeVoiceOrSearch,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FocusTraversalOrder(
                    order: const NumericFocusOrder(3),
                    child: _OmAiActionPill(
                      focusNode: _goBtnFocus,
                      icon: Icons.arrow_forward_rounded,
                      label: 'Search',
                      accent: kFloxTvAccent,
                      onTap: () => _routeVoiceOrSearch(_searchCtrl.text),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.center,
                children: [
                  FocusTraversalOrder(
                    order: const NumericFocusOrder(4),
                    child: _OmAiActionPill(
                      icon: Icons.sports_cricket_rounded,
                      label: 'Live Cricket',
                      accent: const Color(0xFF14F1D9),
                      onTap: () => _routeVoiceOrSearch('Live Cricket'),
                    ),
                  ),
                  FocusTraversalOrder(
                    order: const NumericFocusOrder(5),
                    child: _OmAiActionPill(
                      icon: Icons.auto_awesome_rounded,
                      label: 'Sci-Fi Picks',
                      accent: kFloxTvAccent,
                      onTap: () => _routeVoiceOrSearch('Sci-Fi Picks'),
                    ),
                  ),
                  FocusTraversalOrder(
                    order: const NumericFocusOrder(6),
                    child: _OmAiActionPill(
                      icon: Icons.settings_rounded,
                      label: 'Settings',
                      accent: const Color(0xFF9B5CFF),
                      onTap: () {
                        _close();
                        unawaited(
                          OmAiGlobalController.instance.executeToolCall(
                            const OmAiToolCall(
                              name: 'navigate_to',
                              args: {'screen': 'settings'},
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ),
              ValueListenableBuilder<AppUpdateInfo?>(
                valueListenable:
                    FloxVersionService.instance.availableUpdateNotifier,
                builder: (_, updateInfo, _) {
                  return ValueListenableBuilder<String>(
                    valueListenable:
                        FloxVersionService.instance.skippedUpdateVersionNotifier,
                    builder: (_, skippedVersion, _) {
                      if (updateInfo == null ||
                          updateInfo.displayVersion.trim() ==
                              skippedVersion.trim()) {
                        return const SizedBox.shrink();
                      }
                      final ver = updateInfo.displayVersion;
                      return Padding(
                        padding: const EdgeInsets.only(top: 10),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 8,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xFF00D4FF)
                                .withValues(alpha: 0.10),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: const Color(0xFF00D4FF)
                                  .withValues(alpha: 0.36),
                            ),
                          ),
                          child: Wrap(
                            spacing: 8,
                            runSpacing: 6,
                            alignment: WrapAlignment.center,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              const Icon(
                                Icons.system_update_rounded,
                                size: 16,
                                color: Color(0xFF38E8FF),
                              ),
                              Text(
                                'Update available: v$ver',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              _OmAiActionPill(
                                icon: Icons.download_rounded,
                                label: 'Update',
                                accent: const Color(0xFF14F1D9),
                                onTap: () {
                                  _close();
                                  unawaited(
                                    OmAiGlobalController.instance
                                        .executeToolCall(
                                      const OmAiToolCall(
                                        name: 'check_for_updates',
                                        args: {},
                                      ),
                                    ),
                                  );
                                },
                              ),
                              _OmAiActionPill(
                                icon: Icons.notifications_off_outlined,
                                label: 'Skip',
                                accent: Colors.white70,
                                onTap: () => unawaited(
                                  FloxVersionService.instance
                                      .skipUpdateVersion(ver),
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildAgentStatusBanner() {
    if (_isThinking) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: kFloxTvAccent.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: kFloxTvAccent.withValues(alpha: 0.4)),
        ),
        child: const Row(
          children: [
            OmAiAnimatedOrb(
              size: 20,
              overrideState: VoiceState.thinking,
            ),
            SizedBox(width: 10),
            Text(
              'Om AI is thinking…',
              style: TextStyle(
                color: Colors.white,
                fontSize: 13,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      );
    }

    final res = _agentResponse;
    if (res == null) return const SizedBox.shrink();

    final accent = res.missingApiKey
        ? const Color(0xFFFFD166)
        : (res.isError ? const Color(0xFFFF5C8A) : kFloxTvAccent);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: accent.withValues(alpha: 0.45)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              if (res.isConversational)
                const OmAiAnimatedOrb(size: 22)
              else
                Icon(
                  res.missingApiKey
                      ? Icons.key_rounded
                      : (res.isError
                          ? Icons.error_outline_rounded
                          : Icons.auto_awesome_rounded),
                  color: accent,
                  size: 18,
                ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  res.replyText,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (res.missingApiKey) ...[
                const SizedBox(width: 8),
                _OmAiActionPill(
                  icon: Icons.settings_rounded,
                  label: 'Add Key',
                  accent: accent,
                  onTap: () async {
                    final navCtx = context;
                    _close();
                    if (navCtx.mounted) {
                      await showFloxGeminiKeyDialog(navCtx);
                    }
                  },
                ),
              ] else if (res.isError) ...[
                if (_lastPrompt.isNotEmpty) ...[
                  const SizedBox(width: 8),
                  _OmAiActionPill(
                    icon: Icons.refresh_rounded,
                    label: 'Retry',
                    accent: accent,
                    onTap: () => unawaited(_runGeminiAgent(_lastPrompt)),
                  ),
                ],
                const SizedBox(width: 6),
                _OmAiActionPill(
                  icon: Icons.search_rounded,
                  label: 'Search',
                  accent: kFloxTvAccent,
                  onTap: () {
                    final q = _searchCtrl.text.trim().isNotEmpty
                        ? _searchCtrl.text.trim()
                        : _lastPrompt;
                    _close();
                    if (q.isNotEmpty) {
                      unawaited(
                        OmAiGlobalController.instance.executeToolCall(
                          OmAiToolCall(
                            name: 'search_all_sources',
                            args: {'query': q, 'category': 'all'},
                          ),
                        ),
                      );
                    }
                  },
                ),
              ] else if (res.toolCall?.name == 'help_with_setting') ...[
                const SizedBox(width: 8),
                _OmAiActionPill(
                  icon: Icons.settings_rounded,
                  label: 'Open Settings',
                  accent: accent,
                  onTap: () {
                    final tool = res.toolCall!;
                    _close();
                    unawaited(
                        OmAiGlobalController.instance.executeToolCall(tool));
                  },
                ),
              ],
            ],
          ),
          if (res.followUpChips.isNotEmpty) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final chip in res.followUpChips)
                  _OmAiActionPill(
                    icon: Icons.bolt_rounded,
                    label: chip.label,
                    accent: kFloxTvAccent,
                    onTap: () => unawaited(_executeFollowUpChip(chip)),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildVibeRow() {
    final vibe = _vibe;
    final pivot = _pivot;
    if (vibe == null && pivot == null) return const SizedBox.shrink();

    return FocusTraversalGroup(
      policy: OrderedTraversalPolicy(),
      child: Wrap(
        spacing: 10,
        runSpacing: 8,
        children: [
          if (vibe != null)
            _OmAiChoiceChip(
              icon: Icons.auto_awesome_rounded,
              label: vibe.label,
              accent: kFloxTvAccent,
              onTap: () => _emitAction(vibe.action),
            ),
          if (pivot != null)
            _OmAiChoiceChip(
              icon: Icons.shuffle_rounded,
              label: pivot.label,
              accent: const Color(0xFFFFD166),
              onTap: () => _emitAction(pivot.action),
            ),
        ],
      ),
    );
  }

  Widget _buildStep1Content() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GridView.count(
          crossAxisCount: MediaQuery.sizeOf(context).width < 580 ? 1 : 2,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          mainAxisSpacing: 12,
          crossAxisSpacing: 12,
          childAspectRatio: MediaQuery.sizeOf(context).width < 580 ? 4.4 : 2.9,
          children: [
            _OmAiDestinationCard(
              icon: Icons.live_tv_rounded,
              title: 'Live TV',
              subtitle: 'Filter by language, category, or Surprise Me',
              accent: kFloxTvAccent,
              onTap: () => _navigateFromStep1(OmAiDestination.liveTv),
            ),
            _OmAiDestinationCard(
              icon: Icons.sports_cricket_rounded,
              title: 'SportsHub',
              subtitle: 'Cricket, Football, NFL / NBA & best streams',
              accent: const Color(0xFFFF5C8A),
              onTap: () => _navigateFromStep1(OmAiDestination.sportsHub),
            ),
            _OmAiDestinationCard(
              icon: Icons.movie_filter_rounded,
              title: 'Movies & Series (VOD)',
              subtitle: 'Genres, 2026 releases, dubs & top rated',
              accent: const Color(0xFF9B5CFF),
              onTap: () => _navigateFromStep1(OmAiDestination.vod),
            ),
            _OmAiDestinationCard(
              icon: Icons.bookmark_added_rounded,
              title: 'Continue Watching / Favorites',
              subtitle: 'Jump right back into your watchlist',
              accent: const Color(0xFFFFD166),
              onTap: () => _navigateFromStep1(OmAiDestination.continueWatching),
            ),
          ],
        ),
        const SizedBox(height: 12),
        _OmAiDestinationCard(
          icon: Icons.settings_rounded,
          title: 'Settings',
          subtitle: 'Player, Sources, Subtitles, Profiles, Backup & Updates',
          accent: const Color(0xFF38BDF8),
          onTap: () {
            _close();
            unawaited(
              OmAiGlobalController.instance.executeToolCall(
                const OmAiToolCall(
                  name: 'navigate_to',
                  args: {'screen': 'settings'},
                ),
              ),
            );
          },
        ),
      ],
    );
  }

  Widget _buildStep2Content() {
    return switch (_activeStepContext) {
      OmAiScreenContext.liveTv => _buildLiveTvStep2(),
      OmAiScreenContext.sportsHub => _buildSportsStep2(),
      OmAiScreenContext.vod => _buildVodStep2(),
      OmAiScreenContext.home => _buildStep1Content(),
    };
  }

  Widget _buildSectionLabel(String text) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Text(
          text,
          style: TextStyle(
            color: Colors.white.withValues(alpha: 0.68),
            fontSize: 11,
            fontWeight: FontWeight.w800,
            letterSpacing: 1.2,
          ),
        ),
      );

  Widget _buildLiveTvStep2() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildSectionLabel('LANGUAGE'),
        FocusTraversalGroup(
          policy: OrderedTraversalPolicy(),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final lang in OmAiProfileMemory.liveLanguages)
                _OmAiChoiceChip(
                  icon: Icons.translate_rounded,
                  label: lang,
                  onTap: () => _emitAction(
                    OmAiAction(kind: OmAiAction.kindLanguage, value: lang),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        _buildSectionLabel('CATEGORY'),
        FocusTraversalGroup(
          policy: OrderedTraversalPolicy(),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final cat in OmAiProfileMemory.liveCategories)
                _OmAiChoiceChip(
                  icon: Icons.category_rounded,
                  label: cat,
                  onTap: () => _emitAction(
                    OmAiAction(kind: OmAiAction.kindCategory, value: cat),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        _buildSectionLabel('QUICK ACTIONS'),
        FocusTraversalGroup(
          policy: OrderedTraversalPolicy(),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _OmAiChoiceChip(
                icon: Icons.play_circle_fill_rounded,
                label: 'Surprise Me (Play Top Match)',
                accent: const Color(0xFFFFD166),
                onTap: () => _emitAction(
                  const OmAiAction(kind: OmAiAction.kindSurpriseMe),
                ),
              ),
              _OmAiChoiceChip(
                icon: Icons.verified_rounded,
                label: 'Verified Only',
                onTap: () => _emitAction(
                  const OmAiAction(kind: OmAiAction.kindToggleVerified),
                  record: false,
                ),
              ),
              _OmAiChoiceChip(
                icon: Icons.dns_rounded,
                label: 'Provider / Playlist',
                onTap: () => _emitAction(
                  const OmAiAction(kind: OmAiAction.kindOpenProvider),
                  record: false,
                ),
              ),
              _OmAiChoiceChip(
                icon: Icons.shield_outlined,
                label: 'Ratings',
                onTap: () => _emitAction(
                  const OmAiAction(kind: OmAiAction.kindOpenRatings),
                  record: false,
                ),
              ),
              _OmAiChoiceChip(
                icon: Icons.format_size_rounded,
                label: 'Text Size',
                onTap: () => _emitAction(
                  const OmAiAction(kind: OmAiAction.kindOpenTextSize),
                  record: false,
                ),
              ),
              _OmAiChoiceChip(
                icon: Icons.restart_alt_rounded,
                label: 'Reset Filters',
                onTap: () => _emitAction(
                  const OmAiAction(kind: OmAiAction.kindResetFilters),
                  record: false,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildSportsStep2() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildSectionLabel('SPORT / LEAGUE'),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final sport in OmAiProfileMemory.sportsLeagues)
              _OmAiChoiceChip(
                icon: Icons.sports_rounded,
                label: sport,
                onTap: () => _emitAction(
                  OmAiAction(kind: OmAiAction.kindSport, value: sport),
                ),
              ),
          ],
        ),
        const SizedBox(height: 14),
        _buildSectionLabel('QUICK ACTIONS'),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            _OmAiChoiceChip(
              icon: Icons.bolt_rounded,
              label: 'Find Best Working Stream',
              accent: const Color(0xFFFFD166),
              onTap: () => _emitAction(
                const OmAiAction(kind: OmAiAction.kindBestStream),
              ),
            ),
            _OmAiChoiceChip(
              icon: Icons.verified_rounded,
              label: 'Verified Only',
              onTap: () => _emitAction(
                const OmAiAction(kind: OmAiAction.kindToggleVerified),
                record: false,
              ),
            ),
            _OmAiChoiceChip(
              icon: Icons.public_rounded,
              label: 'Region',
              onTap: () => _emitAction(
                const OmAiAction(kind: OmAiAction.kindOpenRegion),
                record: false,
              ),
            ),
            _OmAiChoiceChip(
              icon: Icons.restart_alt_rounded,
              label: 'Reset Filters',
              onTap: () => _emitAction(
                const OmAiAction(kind: OmAiAction.kindResetFilters),
                record: false,
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildVodStep2() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildSectionLabel('GENRE'),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final g in OmAiProfileMemory.vodGenres)
              _OmAiChoiceChip(
                icon: Icons.local_movies_rounded,
                label: g,
                onTap: () => _emitAction(
                  OmAiAction(kind: OmAiAction.kindGenre, value: g),
                ),
              ),
          ],
        ),
        const SizedBox(height: 14),
        _buildSectionLabel('ERA / LANGUAGE'),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final era in OmAiProfileMemory.vodEras)
              _OmAiChoiceChip(
                icon: Icons.auto_awesome_rounded,
                label: era,
                accent: const Color(0xFF9B5CFF),
                onTap: () => _emitAction(
                  OmAiAction(kind: OmAiAction.kindEra, value: era),
                ),
              ),
          ],
        ),
        const SizedBox(height: 14),
        _buildSectionLabel('CONTROLS & FILTERS'),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            _OmAiChoiceChip(
              icon: Icons.sort_rounded,
              label: 'Sort',
              onTap: () => _emitAction(
                const OmAiAction(kind: OmAiAction.kindOpenSort),
                record: false,
              ),
            ),
            _OmAiChoiceChip(
              icon: Icons.calendar_today_rounded,
              label: 'Year',
              onTap: () => _emitAction(
                const OmAiAction(kind: OmAiAction.kindOpenYear),
                record: false,
              ),
            ),
            _OmAiChoiceChip(
              icon: Icons.shield_outlined,
              label: 'Ratings',
              onTap: () => _emitAction(
                const OmAiAction(kind: OmAiAction.kindOpenRatings),
                record: false,
              ),
            ),
            _OmAiChoiceChip(
              icon: Icons.explicit_rounded,
              label: 'Adult (18+)',
              onTap: () => _emitAction(
                const OmAiAction(kind: OmAiAction.kindToggleAdult),
                record: false,
              ),
            ),
            _OmAiChoiceChip(
              icon: Icons.visibility_off_outlined,
              label: 'Hidden',
              onTap: () => _emitAction(
                const OmAiAction(kind: OmAiAction.kindToggleHidden),
                record: false,
              ),
            ),
            _OmAiChoiceChip(
              icon: Icons.format_size_rounded,
              label: 'Text Size',
              onTap: () => _emitAction(
                const OmAiAction(kind: OmAiAction.kindOpenTextSize),
                record: false,
              ),
            ),
            _OmAiChoiceChip(
              icon: Icons.restart_alt_rounded,
              label: 'Reset Filters',
              onTap: () => _emitAction(
                const OmAiAction(kind: OmAiAction.kindResetFilters),
                record: false,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _OmAiActionPill extends StatelessWidget {
  final FocusNode? focusNode;
  final IconData icon;
  final String label;
  final Color accent;
  final VoidCallback onTap;

  const _OmAiActionPill({
    this.focusNode,
    required this.icon,
    required this.label,
    this.accent = kFloxTvAccent,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return FloxTvFocusable(
      focusNode: focusNode,
      onTap: onTap,
      borderRadius: BorderRadius.circular(999),
      builder: (_, focused) => AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: focused ? kFloxTvFocusFill : Colors.white.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: focused ? Colors.transparent : accent.withValues(alpha: 0.45),
            width: 1.0,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 15,
              color: focused ? kFloxTvInvertedText : accent,
            ),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(
                color: focused ? kFloxTvInvertedText : Colors.white,
                fontSize: 12,
                fontWeight: FontWeight.w800,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _OmAiChoiceChip extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color accent;
  final VoidCallback onTap;

  const _OmAiChoiceChip({
    required this.icon,
    required this.label,
    this.accent = kFloxTvAccent,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return FloxTvFocusable(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      builder: (_, focused) => AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 9),
        decoration: BoxDecoration(
          color: focused
              ? kFloxTvFocusFill
              : accent.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: focused ? Colors.transparent : accent.withValues(alpha: 0.4),
            width: 1.0,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 15,
              color: focused ? kFloxTvInvertedText : accent,
            ),
            const SizedBox(width: 7),
            Text(
              label,
              style: TextStyle(
                color: focused ? kFloxTvInvertedText : Colors.white,
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _OmAiDestinationCard extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final Color accent;
  final VoidCallback onTap;

  const _OmAiDestinationCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.accent,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return FloxTvFocusable(
      onTap: onTap,
      scaleOnFocus: 1.03,
      borderRadius: BorderRadius.circular(16),
      builder: (_, focused) => AnimatedContainer(
        duration: const Duration(milliseconds: 130),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: focused
              ? kFloxTvFocusFill
              : const Color(0xFF10192D).withValues(alpha: 0.9),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: focused ? Colors.transparent : accent.withValues(alpha: 0.45),
            width: 1.2,
          ),
        ),
        child: Row(
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: focused
                    ? kFloxTvInvertedText.withValues(alpha: 0.14)
                    : accent.withValues(alpha: 0.18),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(
                icon,
                size: 24,
                color: focused ? kFloxTvInvertedText : accent,
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: focused ? kFloxTvInvertedText : Colors.white,
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    subtitle,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: focused
                          ? kFloxTvInvertedText.withValues(alpha: 0.85)
                          : Colors.white.withValues(alpha: 0.68),
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
