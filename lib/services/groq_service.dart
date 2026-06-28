import 'dart:async';
import 'dart:convert';
import 'package:http/http.dart' as http;
import '../config/ai_config.dart';
import '../utils/logger.dart';
import 'key_manager.dart';

enum AssistantState { idle, listening, thinking, speaking }

class GroqService {
  static final GroqService _instance = GroqService._internal();
  factory GroqService() => _instance;
  GroqService._internal();

  final KeyManager _keyManager = KeyManager();

  final StreamController<String> _responseStream = StreamController.broadcast();
  final StreamController<AssistantState> _stateStream = StreamController.broadcast();

  Stream<String> get responseStream => _responseStream.stream;
  Stream<AssistantState> get stateStream => _stateStream.stream;

  AssistantState _state = AssistantState.idle;
  AssistantState get currentState => _state;

  List<Map<String, String>> _conversationHistory = [];

  void _setState(AssistantState state) {
    _state = state;
    _stateStream.add(state);
  }

  // ─── STT ─────────────────────────────────────────────────────────────
  Future<String?> transcribeAudio(String audioPath) async {
    final key = _keyManager.getActiveKey();
    if (key == null) return null;

    _setState(AssistantState.thinking);
    try {
      final uri = Uri.parse('${AiConfig.groqBaseUrl}/audio/transcriptions');
      final request = http.MultipartRequest('POST', uri);
      request.headers['Authorization'] = 'Bearer $key';
      request.fields['model'] = AiConfig.sttModel;
      request.fields['language'] = 'ru';
      request.fields['response_format'] = 'json';
      request.files.add(await http.MultipartFile.fromPath('file', audioPath));

      final streamedResponse = await request.send();
      final response = await http.Response.fromStream(streamedResponse);

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        _keyManager.onRequestSuccess();
        _setState(AssistantState.idle);
        return (data['text'] as String?)?.trim();
      }
      AppLogger.error('STT error: ${response.statusCode}');
      _setState(AssistantState.idle);
      return null;
    } catch (e) {
      AppLogger.error('STT failed', e);
      _setState(AssistantState.idle);
      return null;
    }
  }

  // ─── LLM (DeepSeek через Groq) ──────────────────────────────────────
  Future<bool> init() async {
    final key = _keyManager.getActiveKey();
    if (key == null) return false;
    _conversationHistory = [
      {'role': 'system', 'content': AiConfig.systemPrompt},
    ];
    return true;
  }

  Future<String?> sendMessageStream(String text, {Function(String)? onChunk}) async {
    if (_conversationHistory.isEmpty) {
      final ok = await init();
      if (!ok) return null;
    }

    _setState(AssistantState.thinking);
    _conversationHistory.add({'role': 'user', 'content': text});
    _pruneHistory();

    final buffer = StringBuffer();

    try {
      final key = _keyManager.getActiveKey();
      if (key == null) return null;

      final request = http.Request('POST', Uri.parse('${AiConfig.groqBaseUrl}/chat/completions'));
      request.headers.addAll({
        'Content-Type': 'application/json',
        'Authorization': 'Bearer $key',
        'Accept': 'text/event-stream',
      });
      request.body = jsonEncode({
        'model': AiConfig.llmModel,
        'messages': _conversationHistory,
        'max_tokens': AiConfig.maxTokens,
        'temperature': AiConfig.temperature,
        'stream': true,
      });

      _setState(AssistantState.speaking);
      final streamedResponse = await request.send();

      if (streamedResponse.statusCode == 200) {
        await for (final chunk in streamedResponse.response.stream.transform(utf8.decoder)) {
          for (final line in chunk.split('\n')) {
            if (line.startsWith('data: ')) {
              final data = line.substring(6).trim();
              if (data == '[DONE]') continue;
              try {
                final json = jsonDecode(data);
                final delta = json['choices']?[0]?['delta']?['content'] as String?;
                if (delta != null && delta.isNotEmpty) {
                  buffer.write(delta);
                  _responseStream.add(buffer.toString());
                  onChunk?.call(delta);
                }
              } catch (_) {}
            }
          }
        }
        _keyManager.onRequestSuccess();
      } else if (streamedResponse.statusCode == 429) {
        _keyManager.onRequestFailed(429);
      } else {
        AppLogger.error('Groq error: ${streamedResponse.statusCode}');
      }

      final result = buffer.toString();
      if (result.isNotEmpty) {
        _conversationHistory.add({'role': 'assistant', 'content': result});
      }
      _setState(AssistantState.idle);
      return result.isNotEmpty ? result : null;
    } catch (e) {
      AppLogger.error('Groq stream failed', e);
      _setState(AssistantState.idle);
      return null;
    }
  }

  void _pruneHistory() {
    const maxExchanges = 20;
    if (_conversationHistory.length > maxExchanges + 1) {
      final system = _conversationHistory.firstWhere(
        (m) => m['role'] == 'system',
        orElse: () => const {},
      );
      _conversationHistory = _conversationHistory.sublist(
        _conversationHistory.length - maxExchanges,
      );
      if (_conversationHistory.first['role'] != 'system' && system.isNotEmpty) {
        _conversationHistory.insert(0, system);
      }
    }
  }

  void resetSession() {
    _conversationHistory = [
      {'role': 'system', 'content': AiConfig.systemPrompt},
    ];
  }

  void dispose() {
    _responseStream.close();
    _stateStream.close();
  }
}
