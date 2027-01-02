import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import '../profile_storage.dart';
import 'om_ai_profile_memory.dart';
import 'parental_control_service.dart';
import 'settings_store.dart';

/// Structured tool call returned by Gemini Function Calling for OmiaTV.
class OmAiToolCall {
  final String name;
  final Map<String, dynamic> args;

  const OmAiToolCall({required this.name, required this.args});
}

/// Quick follow-up action chip displayed inside the OM AI conversational
/// reply card.
class OmAiFollowUpChip {
  final String label;
  final OmAiToolCall toolCall;

  const OmAiFollowUpChip({
    required this.label,
    required this.toolCall,
  });
}

/// Result of processing a natural-language user prompt through [OmAiAgentService].
class OmAiAgentResponse {
  final bool missingApiKey;
  final bool isError;
  final bool isConversational;
  final String replyText;
  final String spokenText;
  final OmAiToolCall? toolCall;
  final List<OmAiFollowUpChip> followUpChips;

  const OmAiAgentResponse({
    this.missingApiKey = false,
    this.isError = false,
    this.isConversational = false,
    required this.replyText,
    required this.spokenText,
    this.toolCall,
    this.followUpChips = const [],
  });
}

/// Gemini Function Calling agent for OM AI.
///
/// Connects to `gemini-2.5-flash` (with automatic HTTP 404 fallback to
/// `gemini-2.5-flash-lite` and `/v1beta/models` discovery) using the user's
/// configured Gemini API key (from Settings or `GEMINI_API_KEY` env — never
/// hardcoded) and exposes structured tool handlers:
/// - `navigate_to(screen)`
/// - `search_all_sources(query, category)`
/// - `search_and_open(query, category)`
/// - `manage_provider(action, name, priority)`
/// - `help_with_setting(question, pane)`
class OmAiAgentService {
  OmAiAgentService._();
  static final OmAiAgentService instance = OmAiAgentService._();

  static const String defaultGeminiModel = 'gemini-2.5-flash';
  static const List<String> _fallbackGeminiModels = <String>[
    'gemini-2.5-flash-lite',
  ];
  static const String _geminiV1BetaModelsBase =
      'https://generativelanguage.googleapis.com/v1beta/models';

  static const String _envGeminiKey =
      String.fromEnvironment('GEMINI_API_KEY', defaultValue: '');

  String? _cachedWorkingModel;

  String _snippet(String raw, String apiKey) {
    final cleaned = raw
        .replaceAll(apiKey, '***')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (cleaned.length <= 240) return cleaned;
    return '${cleaned.substring(0, 240)}...';
  }

  Future<String?> _discoverAvailableGeminiModel(String apiKey) async {
    try {
      final listUri = Uri.parse('$_geminiV1BetaModelsBase?key=$apiKey');
      final res = await http.get(listUri).timeout(const Duration(seconds: 8));
      if (res.statusCode != 200) {
        debugPrint(
          '[OmAiAgent] /v1beta/models discovery failed (HTTP ${res.statusCode}): ${_snippet(res.body, apiKey)}',
        );
        return null;
      }
      final decoded = jsonDecode(res.body);
      if (decoded is! Map<String, dynamic>) return null;
      final models = decoded['models'];
      if (models is! List) return null;

      final candidates = <String>[];
      for (final m in models) {
        if (m is! Map) continue;
        final rawName = (m['name'] ?? '').toString().trim();
        final methods = (m['supportedGenerationMethods'] as List?) ?? const [];
        final supportsGenerate = methods
            .any((e) => e.toString().toLowerCase() == 'generatecontent');
        if (!supportsGenerate || rawName.isEmpty) continue;
        final id = rawName.startsWith('models/')
            ? rawName.substring('models/'.length)
            : rawName;
        final lower = id.toLowerCase();
        if (!lower.startsWith('gemini-')) continue;
        if (lower.contains('embedding') ||
            lower.contains('imagen') ||
            lower.contains('veo') ||
            lower.contains('tts') ||
            lower.contains('audio') ||
            lower.contains('transcribe')) {
          continue;
        }
        candidates.add(id);
      }

      if (candidates.isEmpty) return null;
      candidates.sort((a, b) {
        int score(String id) {
          final l = id.toLowerCase();
          if (l.contains('flash-lite')) return 0;
          if (l.contains('flash')) return 1;
          return 2;
        }
        final cmp = score(a).compareTo(score(b));
        if (cmp != 0) return cmp;
        return b.compareTo(a);
      });
      return candidates.first;
    } catch (e) {
      debugPrint('[OmAiAgent] /v1beta/models discovery error: $e');
      return null;
    }
  }

  Future<String> resolveApiKey() async {
    var key =
        FloxProfileStorage.normalizeGeminiCredential(FloxSettingsStore.geminiApiKey);
    if (key.isEmpty) {
      key = await FloxProfileStorage.hydrateGeminiApiKeyFromPrefs();
    }
    if (key.isEmpty && _envGeminiKey.trim().isNotEmpty) {
      key = FloxProfileStorage.normalizeGeminiCredential(_envGeminiKey);
    }
    return key;
  }

  Future<bool> hasApiKey() async {
    return (await resolveApiKey()).isNotEmpty;
  }

  String _timeOfDayGreeting() {
    final hour = DateTime.now().hour;
    if (hour < 12) return 'Good morning';
    if (hour < 17) return 'Good afternoon';
    return 'Good evening';
  }

  Future<OmAiAgentResponse?> _tryBuildConversationalReply(
    String cleanPrompt,
    String profileId,
    OmAiScreenContext screenContext,
  ) async {
    final normalized = cleanPrompt
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9\s]'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();

    const smallTalkExact = <String>{
      'hi',
      'hello',
      'hey',
      'yo',
      'hi om ai',
      'hello om ai',
      'hey om ai',
      'good morning',
      'good afternoon',
      'good evening',
      'how are you',
      'how are you doing',
      'how r u',
      'hi how are you',
      'hi how are you doing',
      'hello how are you',
      'hey how are you',
      'whats up',
      'what is up',
      'what can you do',
      'who are you',
      'help',
    };

    final isSmallTalk = smallTalkExact.contains(normalized) ||
        (normalized.startsWith('hi ') && normalized.contains('how are you')) ||
        (normalized.startsWith('hello ') && normalized.contains('how are you')) ||
        (normalized.startsWith('hey ') && normalized.contains('how are you'));

    if (!isSmallTalk) {
      // 0. Adult / restricted content queries: check active session unlock state.
      final isAdultQuery = RegExp(
        r'\b(adult|xxx|18|nsfw|erotic|mature)\b',
      ).hasMatch(normalized);
      if (isAdultQuery) {
        final cat = (normalized.contains('live') ||
                normalized.contains('channel') ||
                normalized.contains('tv'))
            ? 'live_tv'
            : ((normalized.contains('vod') || normalized.contains('movie'))
                ? 'iptv_vod'
                : 'all');
        if (ParentalControlService.instance.isAdultUnlocked) {
          return OmAiAgentResponse(
            replyText: 'Searching unlocked sources for $cleanPrompt.',
            spokenText: 'Searching unlocked sources for $cleanPrompt.',
            toolCall: OmAiToolCall(
              name: 'search_all_sources',
              args: {'query': cleanPrompt, 'category': cat},
            ),
          );
        }
        const lockedMsg =
            'Viewing Restrictions are locked. Enter your 4-digit PIN to search mature content.';
        return OmAiAgentResponse(
          replyText: lockedMsg,
          spokenText: lockedMsg,
          toolCall: OmAiToolCall(
            name: 'unlock_parental_pin',
            args: {'query': cleanPrompt, 'category': cat},
          ),
        );
      }

      // 1. Live Sports -> SportsHub (Speak & Confirm before navigating), unless
      //    user explicitly asked for a specific channel or "search live tv".
      final specificChannelHints = <String>[
        'star sports',
        'willow',
        'sky sports',
        'espn',
        'fox sports',
        'tsn',
        'bein',
        'dazn',
        'tnt sports',
        'sony ten',
        'search live tv',
      ];
      final mentionsSpecificChannel =
          specificChannelHints.any(normalized.contains);
      if (!mentionsSpecificChannel) {
        const sportMap = <String, String>{
          'cricket': 'Cricket',
          'ipl': 'Cricket',
          'football': 'Football',
          'soccer': 'Football',
          'premier league': 'Football',
          'champions league': 'Football',
          'nfl': 'NFL',
          'nba': 'NBA',
          'mlb': 'MLB',
          'nhl': 'NHL',
          'f1': 'F1',
          'formula 1': 'F1',
          'tennis': 'Tennis',
          'ufc': 'UFC',
          'golf': 'Golf',
          'live sports': 'Sports',
          'sports': 'Sports',
        };
        String? matchedSport;
        for (final entry in sportMap.entries) {
          if (RegExp('\\b${RegExp.escape(entry.key)}\\b')
              .hasMatch(normalized)) {
            matchedSport = entry.value;
            break;
          }
        }
        if (matchedSport != null) {
          final reply =
              'I found live $matchedSport matches and channels — want me to open SportsHub for $matchedSport, or show the Live TV channels here?';
          return OmAiAgentResponse(
            isConversational: true,
            replyText: reply,
            spokenText: reply,
            followUpChips: [
              OmAiFollowUpChip(
                label: 'Open SportsHub',
                toolCall: OmAiToolCall(
                  name: 'navigate_to',
                  args: {'screen': 'sports_hub', 'sport': matchedSport},
                ),
              ),
              OmAiFollowUpChip(
                label: 'Show Live TV Channels',
                toolCall: OmAiToolCall(
                  name: 'search_all_sources',
                  args: {'query': matchedSport, 'category': 'sports'},
                ),
              ),
            ],
          );
        }
      }

      // 2. Settings (general + sub-sections) routing.
      final isSettingsIntent = normalized == 'settings' ||
          normalized.contains('setting') ||
          normalized.contains('preferences') ||
          normalized.contains('primereserve') ||
          normalized.contains('primehub') ||
          normalized.contains('flix neo') ||
          normalized.contains('subtitles') ||
          normalized.contains('backup') ||
          normalized.contains('updates') ||
          normalized.contains('gemini key');
      if (normalized.contains('check for update') ||
          normalized.contains('check update') ||
          normalized.contains('update available') ||
          normalized.contains('app update') ||
          normalized.contains('new version') ||
          normalized.contains('update omiatv')) {
        return const OmAiAgentResponse(
          isConversational: true,
          replyText:
              'I can check for the latest OmiaTV release or open About & Updates in Settings.',
          spokenText:
              'I can check for updates or open About and Updates in Settings.',
          followUpChips: [
            OmAiFollowUpChip(
              label: 'Check for Updates',
              toolCall: OmAiToolCall(
                name: 'check_for_updates',
                args: {},
              ),
            ),
            OmAiFollowUpChip(
              label: 'Open About & Updates',
              toolCall: OmAiToolCall(
                name: 'help_with_setting',
                args: {'pane': 'about', 'question': 'Opening About & Updates.'},
              ),
            ),
          ],
        );
      }

      if (isSettingsIntent) {
        String pane = 'general';
        String sectionLabel = 'Settings';
        if (normalized.contains('gemini') && normalized.contains('key')) {
          pane = 'gemini_key';
          sectionLabel = 'Gemini API Key';
        } else if (normalized.contains('player') ||
            normalized.contains('playback') ||
            normalized.contains('subtitle') ||
            normalized.contains('buffer') ||
            normalized.contains('audio')) {
          pane = 'playback';
          sectionLabel = 'Player & Subtitles Settings';
        } else if (normalized.contains('source') ||
            normalized.contains('provider') ||
            normalized.contains('playlist') ||
            normalized.contains('primereserve') ||
            normalized.contains('primehub') ||
            normalized.contains('flix neo')) {
          pane = 'sources';
          sectionLabel = 'Sources & Providers';
        } else if (normalized.contains('profile') ||
            normalized.contains('pin') ||
            normalized.contains('parental')) {
          pane = 'profiles';
          sectionLabel = 'Profiles & PIN';
        } else if (normalized.contains('backup') ||
            normalized.contains('sync') ||
            normalized.contains('device')) {
          pane = 'devices';
          sectionLabel = 'Backup & Sync';
        } else if (normalized.contains('about') ||
            normalized.contains('update') ||
            normalized.contains('version')) {
          pane = 'about';
          sectionLabel = 'About & Updates';
        }
        final reply = pane == 'general'
            ? 'Ready to open Settings — tap Open Settings or say yes to go there.'
            : 'I can open $sectionLabel in Settings — tap Open $sectionLabel or say yes.';
        return OmAiAgentResponse(
          isConversational: true,
          replyText: reply,
          spokenText: reply,
          followUpChips: [
            OmAiFollowUpChip(
              label: pane == 'general' ? 'Open Settings' : 'Open $sectionLabel',
              toolCall: OmAiToolCall(
                name: 'help_with_setting',
                args: {'pane': pane, 'question': 'Opening $sectionLabel.'},
              ),
            ),
          ],
        );
      }

      return null;
    }

    final profile = FloxProfileStorage.activeProfileNotifier.value;
    final rawName = (profile?.name ?? profileId).trim();
    final name = rawName.isEmpty ? 'there' : rawName;
    final greeting = _timeOfDayGreeting();

    final vibe = await OmAiProfileMemory.instance.getVibeSuggestion(
      profileId: profileId,
      context: screenContext,
    );
    final pivot = await OmAiProfileMemory.instance.getMoodPivotSuggestion(
      profileId: profileId,
      context: screenContext,
    );
    final vibeHint = '${vibe.label} & ${pivot.label}';

    final String reply;
    if (normalized.contains('what can you do') ||
        normalized.contains('who are you') ||
        normalized == 'help') {
      reply =
          '$greeting, $name! I’m OM AI. Ask me to find movies, series, actors, live TV, or sports — or try your $vibeHint picks.';
    } else if (normalized.contains('how are you') ||
        normalized.contains('how r u') ||
        normalized.contains('whats up') ||
        normalized.contains('what is up')) {
      reply =
          '$greeting, $name! Doing great and ready to stream. Want to jump into $vibeHint or pick up where you left off?';
    } else {
      reply =
          '$greeting, $name! Ready whenever you are — shall we check $vibeHint or search something new?';
    }

    final chips = <OmAiFollowUpChip>[
      const OmAiFollowUpChip(
        label: 'Live Cricket',
        toolCall: OmAiToolCall(
          name: 'search_all_sources',
          args: {'query': 'Cricket', 'category': 'sports'},
        ),
      ),
      const OmAiFollowUpChip(
        label: 'Sci-Fi Picks',
        toolCall: OmAiToolCall(
          name: 'search_all_sources',
          args: {'query': 'Sci-Fi', 'category': 'movies', 'genre': 'Sci-Fi'},
        ),
      ),
      const OmAiFollowUpChip(
        label: 'Continue Watching',
        toolCall: OmAiToolCall(
          name: 'navigate_to',
          args: {'screen': 'watchlist'},
        ),
      ),
    ];

    return OmAiAgentResponse(
      isConversational: true,
      replyText: reply,
      spokenText: reply,
      followUpChips: chips,
    );
  }

  Future<OmAiAgentResponse> processQuery({
    required String prompt,
    required OmAiScreenContext screenContext,
    String? routeLabel,
    String? profileId,
  }) async {
    final cleanPrompt = prompt.trim();
    if (cleanPrompt.isEmpty) {
      return const OmAiAgentResponse(
        replyText: 'Say or type a command for Om AI.',
        spokenText: '',
      );
    }

    final activeProfileId =
        (profileId != null && profileId.trim().isNotEmpty)
            ? profileId.trim()
            : FloxProfileStorage.activeProfileId;

    final conversational = await _tryBuildConversationalReply(
      cleanPrompt,
      activeProfileId,
      screenContext,
    );
    if (conversational != null) {
      return conversational;
    }

    final apiKey = await resolveApiKey();
    if (apiKey.isEmpty) {
      return const OmAiAgentResponse(
        missingApiKey: true,
        replyText:
            'No Gemini API key configured. Add your Google AI Studio key in Settings → General → Gemini API Key to unlock Om AI voice & smart actions.',
        spokenText:
            'Please add your Gemini API key in Settings to use Om AI.',
      );
    }

    final profileName =
        (FloxProfileStorage.activeProfileNotifier.value?.name ?? activeProfileId)
            .trim();
    final activeRoute = (routeLabel != null && routeLabel.trim().isNotEmpty)
        ? routeLabel.trim()
        : screenContext.label;
    final iptvNames = FloxSettingsStore.iptvSources
        .map((s) => '${s.name}${s.isPrimary ? " (primary)" : ""}')
        .take(8)
        .join(', ');
    final enabledServices = FloxSettingsStore.connections
        .where((c) => c.isConnected)
        .map((c) => c.name)
        .take(10)
        .join(', ');

    final systemPrompt = '''
You are OM AI, the built-in voice and navigation assistant for OmiaTV.
Active profile: ${profileName.isEmpty ? 'Viewer' : profileName}. Time: ${_timeOfDayGreeting()}.
Parental access: ${ParentalControlService.instance.isAdultUnlocked ? 'UNLOCKED (adult/18+ allowed — search directly)' : 'LOCKED (PIN required in Settings)'}.
Current screen: $activeRoute (${screenContext.wireName}).
Configured IPTV playlists: ${iptvNames.isEmpty ? 'none' : iptvNames}.
Enabled debrid/media services: ${enabledServices.isEmpty ? 'none' : enabledServices}.

Always choose the single best tool call when the user wants to navigate, search/open content, manage/reorder providers or playlists, or get help with a setting.
Use `search_all_sources` whenever the user searches for movies, series, soaps, reality shows, actors, actresses, directors, live TV, IPTV VOD, or add-ons — especially when filters like genre, OTT platform, language, year, or rating are mentioned.
Keep spoken/text responses very concise (under 18 words) and natural.
''';

    final body = <String, dynamic>{
      'systemInstruction': {
        'parts': [
          {'text': systemPrompt},
        ],
      },
      'contents': [
        {
          'role': 'user',
          'parts': [
            {'text': cleanPrompt},
          ],
        },
      ],
      'tools': [
        {
          'functionDeclarations': [
            {
              'name': 'navigate_to',
              'description':
                  'Navigate directly to an OmiaTV screen or hub.',
              'parameters': {
                'type': 'OBJECT',
                'properties': {
                  'screen': {
                    'type': 'STRING',
                    'enum': [
                      'home',
                      'live_tv',
                      'vod',
                      'sports_hub',
                      'search',
                      'settings',
                      'watchlist',
                      'ott_hub',
                      'addons',
                      'iptv_playlists',
                      'catchup',
                      'multiview',
                    ],
                  },
                },
                'required': ['screen'],
              },
            },
            {
              'name': 'search_all_sources',
              'description':
                  'Run a parallel multi-source search across Movies, Series, Soaps, Reality Shows, People (actors/actresses/directors), Live TV, IPTV VOD, and Debrid/Stremio Add-ons with optional filters.',
              'parameters': {
                'type': 'OBJECT',
                'properties': {
                  'query': {
                    'type': 'STRING',
                    'description':
                        'Title, actor, actress, director, genre, or keyword to search.',
                  },
                  'category': {
                    'type': 'STRING',
                    'enum': [
                      'all',
                      'movies',
                      'series',
                      'soap',
                      'shows',
                      'reality',
                      'people',
                      'live_tv',
                      'sports',
                      'iptv_vod',
                      'addons',
                    ],
                  },
                  'genre': {
                    'type': 'STRING',
                    'description': 'Optional genre name (e.g. Thriller, Action, Comedy, Drama, Sci-Fi).',
                  },
                  'ott': {
                    'type': 'STRING',
                    'description': 'Optional streaming service (e.g. Netflix, Prime Video, Hotstar, Max).',
                  },
                  'lang': {
                    'type': 'STRING',
                    'description': 'Optional language (e.g. Hindi, English, Telugu, Tamil, Korean).',
                  },
                  'year': {
                    'type': 'STRING',
                    'description': 'Optional release year (e.g. 2024, 2025, 2026).',
                  },
                  'rating': {
                    'type': 'STRING',
                    'description': 'Optional minimum score (e.g. 7+, 8+, 6+).',
                  },
                },
                'required': ['query'],
              },
            },
            {
              'name': 'search_and_open',
              'description':
                  'Search for movies, series, shows, actors, or live sports/channels and open results.',
              'parameters': {
                'type': 'OBJECT',
                'properties': {
                  'query': {
                    'type': 'STRING',
                    'description':
                        'Title, actor, team, match, or channel name to search.',
                  },
                  'category': {
                    'type': 'STRING',
                    'enum': [
                      'all',
                      'movies',
                      'series',
                      'shows',
                      'actors',
                      'live_sports',
                      'live_tv',
                    ],
                  },
                },
                'required': ['query', 'category'],
              },
            },
            {
              'name': 'manage_provider',
              'description':
                  'Add, remove, list, or reprioritize IPTV playlists or Debrid/media providers.',
              'parameters': {
                'type': 'OBJECT',
                'properties': {
                  'action': {
                    'type': 'STRING',
                    'enum': ['add', 'remove', 'prioritize', 'list'],
                  },
                  'name': {
                    'type': 'STRING',
                    'description':
                        'Provider or playlist name (e.g. Real-Debrid, TorBox, My IPTV).',
                  },
                  'priority': {
                    'type': 'INTEGER',
                    'description':
                        '1-based priority rank (1 = highest/primary).',
                  },
                },
                'required': ['action', 'name'],
              },
            },
            {
              'name': 'help_with_setting',
              'description':
                  'Answer a settings question concisely and jump to the relevant Settings pane.',
              'parameters': {
                'type': 'OBJECT',
                'properties': {
                  'question': {
                    'type': 'STRING',
                    'description': 'Short helpful answer or guidance.',
                  },
                  'pane': {
                    'type': 'STRING',
                    'enum': [
                      'general',
                      'sources',
                      'playback',
                      'network',
                      'devices',
                      'profiles',
                      'about',
                      'gemini_key',
                    ],
                  },
                },
                'required': ['question', 'pane'],
              },
            },
          ],
        },
      ],
      'generationConfig': {
        'temperature': 0.2,
        'maxOutputTokens': 256,
      },
    };

    try {
      final triedModels = <String>{};
      final modelQueue = <String>[
        if (_cachedWorkingModel != null && _cachedWorkingModel!.isNotEmpty)
          _cachedWorkingModel!,
        defaultGeminiModel,
        ..._fallbackGeminiModels,
      ];
      final encodedBody = jsonEncode(body);
      http.Response? res;
      String activeModel = defaultGeminiModel;
      bool discoveryAttempted = false;

      for (int i = 0; i < modelQueue.length; i++) {
        final model = modelQueue[i];
        if (!triedModels.add(model)) continue;
        activeModel = model;
        final uri = Uri.parse(
          '$_geminiV1BetaModelsBase/$model:generateContent?key=$apiKey',
        );
        final attempt = await http
            .post(
              uri,
              headers: const {'Content-Type': 'application/json'},
              body: encodedBody,
            )
            .timeout(const Duration(seconds: 12));
        res = attempt;
        if (attempt.statusCode == 200) {
          _cachedWorkingModel = model;
          break;
        }
        debugPrint(
          '[OmAiAgent] Gemini model "$model" failed (HTTP ${attempt.statusCode}): ${_snippet(attempt.body, apiKey)}',
        );
        if (attempt.statusCode == 404) {
          if (_cachedWorkingModel == model) {
            _cachedWorkingModel = null;
          }
          // If static fallbacks are exhausted, discover an available model via /v1beta/models once.
          final hasMoreStatic = i + 1 < modelQueue.length &&
              modelQueue.skip(i + 1).any((m) => !triedModels.contains(m));
          if (!hasMoreStatic && !discoveryAttempted) {
            discoveryAttempted = true;
            final discovered = await _discoverAvailableGeminiModel(apiKey);
            if (discovered != null && !triedModels.contains(discovered)) {
              modelQueue.add(discovered);
            }
          }
          continue;
        }
        break;
      }

      if (res == null || res.statusCode != 200) {
        final code = res?.statusCode ?? 0;
        if (res != null) {
          debugPrint(
            '[OmAiAgent] Final failure on model "$activeModel" (HTTP $code): ${_snippet(res.body, apiKey)}',
          );
        }
        final msg = code == 400 || code == 401 || code == 403
            ? 'Gemini API key was rejected (HTTP $code). Check your key in Settings.'
            : 'Om AI request failed (HTTP $code). Please try again.';
        return OmAiAgentResponse(
          isError: true,
          replyText: msg,
          spokenText: msg,
        );
      }

      final decoded = jsonDecode(res.body);
      if (decoded is! Map<String, dynamic>) {
        return const OmAiAgentResponse(
          isError: true,
          replyText: 'Unexpected response from Gemini.',
          spokenText: 'Unexpected response from Gemini.',
        );
      }

      final candidates = decoded['candidates'];
      if (candidates is! List || candidates.isEmpty) {
        return const OmAiAgentResponse(
          isError: true,
          replyText: 'No response returned by Gemini.',
          spokenText: 'No response returned by Gemini.',
        );
      }

      final content = (candidates.first as Map)['content'] as Map?;
      final parts = (content?['parts'] as List?) ?? const [];

      OmAiToolCall? toolCall;
      final textBuffer = StringBuffer();

      for (final part in parts) {
        if (part is! Map) continue;
        final fn = part['functionCall'];
        if (fn is Map && toolCall == null) {
          final fnName = (fn['name'] ?? '').toString().trim();
          final rawArgs = fn['args'];
          final fnArgs = rawArgs is Map
              ? Map<String, dynamic>.from(rawArgs)
              : <String, dynamic>{};
          if (fnName.isNotEmpty) {
            toolCall = OmAiToolCall(name: fnName, args: fnArgs);
          }
        }
        final t = part['text'];
        if (t != null && t.toString().trim().isNotEmpty) {
          if (textBuffer.isNotEmpty) textBuffer.write(' ');
          textBuffer.write(t.toString().trim());
        }
      }

      if (toolCall != null) {
        final summary = await _applyProviderMutationIfNeeded(toolCall);
        final spoken = summary ??
            (textBuffer.isNotEmpty
                ? textBuffer.toString()
                : _confirmationForTool(toolCall));
        return OmAiAgentResponse(
          replyText: spoken,
          spokenText: spoken,
          toolCall: toolCall,
        );
      }

      final reply = textBuffer.isNotEmpty
          ? textBuffer.toString()
          : 'Try asking to open Live TV, search a movie, or change a setting.';
      return OmAiAgentResponse(
        replyText: reply,
        spokenText: reply,
      );
    } catch (e) {
      debugPrint('OmAiAgentService error: $e');
      return const OmAiAgentResponse(
        isError: true,
        replyText: 'Could not reach Gemini right now. Check your connection.',
        spokenText: 'Could not reach Gemini right now.',
      );
    }
  }

  /// Applies `manage_provider` mutations directly to [FloxSettingsStore] and
  /// persists via [FloxProfileStorage.saveConnections] when applicable.
  Future<String?> _applyProviderMutationIfNeeded(OmAiToolCall call) async {
    if (call.name != 'manage_provider') return null;
    final action = (call.args['action'] ?? '').toString().toLowerCase().trim();
    final name = (call.args['name'] ?? '').toString().trim();
    final priority = int.tryParse('${call.args['priority'] ?? 1}') ?? 1;

    if (action == 'list') {
      final playlists = FloxSettingsStore.iptvSources.map((e) => e.name).toList();
      final debrid = FloxSettingsStore.connections
          .where((c) => c.isConnected)
          .map((c) => c.name)
          .toList();
      final combined = [...playlists, ...debrid];
      if (combined.isEmpty) {
        return 'No active providers or playlists yet. Opening Sources settings.';
      }
      return 'Active providers: ${combined.take(5).join(', ')}.';
    }

    if (name.isEmpty) return null;
    final lower = name.toLowerCase();

    // Check IPTV playlists first.
    final iptvIdx = FloxSettingsStore.iptvSources.indexWhere(
      (s) => s.name.toLowerCase().contains(lower),
    );
    if (iptvIdx != -1) {
      if (action == 'prioritize') {
        final target = FloxSettingsStore.iptvSources.removeAt(iptvIdx);
        for (int i = 0; i < FloxSettingsStore.iptvSources.length; i++) {
          FloxSettingsStore.iptvSources[i] =
              FloxSettingsStore.iptvSources[i].copyWith(isPrimary: false);
        }
        final insertAt = (priority - 1).clamp(0, FloxSettingsStore.iptvSources.length);
        FloxSettingsStore.iptvSources.insert(
          insertAt,
          target.copyWith(isPrimary: insertAt == 0),
        );
        await FloxProfileStorage.saveConnections();
        return 'Prioritizing ${target.name} playlist.';
      } else if (action == 'remove') {
        final removed = FloxSettingsStore.iptvSources.removeAt(iptvIdx);
        await FloxProfileStorage.saveConnections();
        return 'Removed ${removed.name} playlist.';
      }
    }

    // Check Debrid / Media server connections.
    final connIdx = FloxSettingsStore.connections.indexWhere(
      (c) =>
          c.name.toLowerCase().contains(lower) ||
          c.id.toLowerCase().contains(lower.replaceAll('-', '_')),
    );
    if (connIdx != -1) {
      final conn = FloxSettingsStore.connections[connIdx];
      if (action == 'prioritize') {
        FloxSettingsStore.connections.removeAt(connIdx);
        final insertAt = (priority - 1).clamp(0, FloxSettingsStore.connections.length);
        FloxSettingsStore.connections.insert(insertAt, conn);
        await FloxProfileStorage.saveConnections();
        return 'Prioritizing ${conn.name} sources.';
      } else if (action == 'remove') {
        conn.isConnected = false;
        conn.apiKey = '';
        conn.statusText = 'Not connected';
        await FloxProfileStorage.saveConnections();
        return 'Disabled ${conn.name}.';
      }
    }

    if (action == 'add') {
      return 'Opening Sources settings to add $name.';
    }
    return null;
  }

  String _confirmationForTool(OmAiToolCall call) {
    switch (call.name) {
      case 'navigate_to':
        final screen = (call.args['screen'] ?? 'home').toString().replaceAll('_', ' ');
        return 'Opening $screen.';
      case 'search_all_sources':
        final query = (call.args['query'] ?? '').toString().trim();
        final cat = (call.args['category'] ?? 'all').toString().replaceAll('_', ' ');
        return query.isNotEmpty
            ? 'Searching $cat for $query.'
            : 'Updating search filters.';
      case 'search_and_open':
        final query = (call.args['query'] ?? '').toString().trim();
        final cat = (call.args['category'] ?? 'all').toString().replaceAll('_', ' ');
        if (cat == 'live sports' || cat == 'live tv') {
          return 'Opening $query.';
        }
        return 'Searching $cat for $query.';
      case 'manage_provider':
        final action = (call.args['action'] ?? 'manage').toString();
        final name = (call.args['name'] ?? 'provider').toString();
        return 'Updating $name ($action).';
      case 'help_with_setting':
        final q = (call.args['question'] ?? '').toString().trim();
        return q.isNotEmpty ? q : 'Opening Settings.';
      default:
        return 'Done.';
    }
  }
}
