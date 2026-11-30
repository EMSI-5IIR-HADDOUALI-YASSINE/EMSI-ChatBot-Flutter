import 'package:flutter/foundation.dart';

/// Configuration d'Ollama.
///
/// - Web / Windows / macOS / Linux / iOS simulator : http://localhost:11434
/// - Émulateur Android : http://10.0.2.2:11434 (alias de la machine hôte)
/// - Téléphone réel : lancer avec --dart-define=OLLAMA_URL=http://IP_DU_PC:11434
class OllamaConfig {
  static const String _override = String.fromEnvironment('OLLAMA_URL');

  static String get baseUrl {
    if (_override.isNotEmpty) return _override;
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      return 'http://10.0.2.2:11434';
    }
    return 'http://localhost:11434';
  }

  /// Modèles préférés (le premier installé est utilisé automatiquement).
  static const List<String> preferredChatModels = [
    'llama3.2',
    'llama3.1',
    'qwen2.5',
    'mistral',
    'gemma2',
    'gemma3',
    'phi3',
  ];

  /// Modèles « vision » (capables de lire une image envoyée par l'utilisateur).
  /// Installation : ollama pull llava   (ou llama3.2-vision)
  static const List<String> preferredVisionModels = [
    'llama3.2-vision',
    'llava',
    'qwen2.5vl',
    'minicpm-v',
    'moondream',
    'bakllava',
    'gemma3',
  ];

  static const List<String> preferredEmbedModels = [
    'bge-m3',
    'nomic-embed-text',
    'mxbai-embed-large',
    'all-minilm',
  ];

  /// Fichier de données généré à partir de la brochure PDF.
  static const String chunksAsset = 'assets/data/emsi_chunks.json';

  /// Catalogue des photos extraites de la brochure (nom, légende, page).
  static const String imagesAsset = 'assets/brochure/images.json';

  /// Nombre de passages envoyés au LLM comme contexte.
  static const int topK = 5;
}
