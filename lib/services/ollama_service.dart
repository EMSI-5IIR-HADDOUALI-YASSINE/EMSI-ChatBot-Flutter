import 'dart:convert';

import 'package:http/http.dart' as http;

import '../config/ollama_config.dart';

class OllamaException implements Exception {
  OllamaException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// Client HTTP minimal pour l'API d'Ollama.
class OllamaService {
  OllamaService({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;

  Uri _uri(String path) => Uri.parse('${OllamaConfig.baseUrl}$path');

  Map<String, dynamic> _decode(http.Response r) {
    if (r.statusCode != 200) {
      var detail = '';
      try {
        detail = (jsonDecode(utf8.decode(r.bodyBytes)) as Map)['error']
                ?.toString() ??
            '';
      } catch (_) {}
      throw OllamaException(
        'Ollama a répondu ${r.statusCode}${detail.isEmpty ? '' : ' : $detail'}',
      );
    }
    return jsonDecode(utf8.decode(r.bodyBytes)) as Map<String, dynamic>;
  }

  Never _unreachable() => throw OllamaException(
        'Impossible de joindre Ollama sur ${OllamaConfig.baseUrl}.\n'
        'Vérifie qu\'Ollama est lancé. En version web, démarre-le avec '
        'OLLAMA_ORIGINS=* (autorise les requêtes du navigateur).',
      );

  /// Noms des modèles installés.
  Future<List<String>> listModels() async {
    try {
      final r = await _client
          .get(_uri('/api/tags'))
          .timeout(const Duration(seconds: 8));
      final data = _decode(r);
      return [
        for (final m in (data['models'] as List? ?? []))
          (m as Map)['name'].toString(),
      ];
    } on OllamaException {
      rethrow;
    } catch (_) {
      _unreachable();
    }
  }

  /// Embeddings d'une liste de textes.
  Future<List<List<double>>> embed(String model, List<String> inputs) async {
    try {
      final r = await _client
          .post(
            _uri('/api/embed'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({'model': model, 'input': inputs}),
          )
          .timeout(const Duration(minutes: 3));
      final data = _decode(r);
      return [
        for (final e in (data['embeddings'] as List))
          [for (final v in (e as List)) (v as num).toDouble()],
      ];
    } on OllamaException {
      rethrow;
    } catch (_) {
      _unreachable();
    }
  }

  /// Question sur une image (modèle vision). [imageBase64] = image encodée.
  Future<String> chatWithImage(
    String model,
    String system,
    String question,
    String imageBase64,
  ) async {
    try {
      final r = await _client
          .post(
            _uri('/api/chat'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'model': model,
              'messages': [
                {'role': 'system', 'content': system},
                {
                  'role': 'user',
                  'content': question,
                  'images': [imageBase64],
                },
              ],
              'stream': false,
              'options': {'temperature': 0.2},
            }),
          )
          .timeout(const Duration(minutes: 6));
      final data = _decode(r);
      return ((data['message'] as Map?)?['content'] ?? '').toString().trim();
    } on OllamaException {
      rethrow;
    } catch (_) {
      _unreachable();
    }
  }

  /// Réponse complète du LLM (sans streaming).
  Future<String> chat(
    String model,
    List<Map<String, String>> messages,
  ) async {
    try {
      final r = await _client
          .post(
            _uri('/api/chat'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'model': model,
              'messages': messages,
              'stream': false,
              'options': {'temperature': 0.2},
            }),
          )
          .timeout(const Duration(minutes: 3));
      final data = _decode(r);
      return ((data['message'] as Map?)?['content'] ?? '').toString().trim();
    } on OllamaException {
      rethrow;
    } catch (_) {
      _unreachable();
    }
  }
}
