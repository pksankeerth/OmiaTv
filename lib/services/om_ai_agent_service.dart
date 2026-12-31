import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import '../profile_storage.dart';
import 'om_ai_profile_memory.dart';
import 'settings_store.dart';

/// Structured tool call returned by Gemini Function Calling for OmiaTV.
class OmAiToolCall {
  final String name;
  final Map<String, dynamic> args;

  const OmAiToolCall({required this.name, required this.args});
}

/// Result of processing a natural-language user prompt through [OmAiAgentService].
class OmAiAgentResponse {
  final bool missingApiKey;
  final bool isError;
  final String replyText;
  final String spokenText;
  final OmAiToolCall? toolCall;

  const OmAiAgentResponse({
    this.missingApiKey = false,
    this.isError = false,
    required this.replyText,
    required this.spokenText,
    this.toolCall,
  });
}

/// Gemini Function Calling agent for OM AI.
///
/// Connects to `gemini-2.5-flash` using the user's configured Gemini API key
/// (from Settings or `GEMINI_API_KEY` env — never hardcoded) and exposes 4
/// structured tool handlers:
/// - `navigate_to(screen)`
/// - `search_and_open(query, category)`
/// - `manage_provider(action, name, priority)`
/// - `help_with_setting(question, pane)`
class OmAiAgentService {
  OmAiAgentService._();
  static final OmAiAgentService instance = OmAiAgentService._();

  static const String _envGeminiKey =
      String.fromEnvironment('GEMINI_API_KEY', defaultValue: '');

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

  Future<OmAiAgentResponse> processQuery({
    required String prompt,
    required OmAiScreenContext screenContext,
    String? routeLabel,
  }) async {
    final cleanPrompt = prompt.trim();
    if (cleanPrompt.isEmpty) {
      return const OmAiAgentResponse(
        replyText: 'Say or type a command for Om AI.',
        spokenText: '',
      );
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
Current screen: $activeRoute (${screenContext.wireName}).
Configured IPTV playlists: ${iptvNames.isEmpty ? 'none' : iptvNames}.
Enabled debrid/media services: ${enabledServices.isEmpty ? 'none' : enabledServices}.

Always choose the single best tool call when the user wants to navigate, search/open content, manage/reorder providers or playlists, or get help with a setting.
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
      final uri = Uri.parse(
        'https://generativelanguage.googleapis.com/v1beta/models/gemini-2.5-flash:generateContent?key=$apiKey',
      );
      final res = await http
          .post(
            uri,
            headers: const {'Content-Type': 'application/json'},
            body: jsonEncode(body),
          )
          .timeout(const Duration(seconds: 12));

      if (res.statusCode != 200) {
        final msg = res.statusCode == 400 || res.statusCode == 401 || res.statusCode == 403
            ? 'Gemini API key was rejected (HTTP ${res.statusCode}). Check your key in Settings.'
            : 'Om AI request failed (HTTP ${res.statusCode}). Please try again.';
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
