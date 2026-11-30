import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:speech_to_text/speech_recognition_error.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;

import '../models/chat_message.dart';
import '../services/chat_history_store.dart';
import '../services/ollama_service.dart';
import '../services/rag_service.dart';

const _teal = Color(0xFF0F766E);
const _tealDark = Color(0xFF115E59);
const _tealTint = Color(0xFFE6F2EE);
const _bg = Color(0xFFFCFDFC);
const _side = Color(0xFFF1F5F3);
const _line = Color(0xFFDEE7E2);
const _ink = Color(0xFF182923);
const _muted = Color(0xFF536761);
const _maxWidth = 800.0;
const _historyBreakpoint = 900.0;

class ChatbotPage extends StatefulWidget {
  const ChatbotPage({super.key, this.historyStore});

  final ChatHistoryStore? historyStore;

  @override
  State<ChatbotPage> createState() => _ChatbotPageState();
}

class _ChatbotPageState extends State<ChatbotPage> {
  final RagService _rag = RagService.instance;
  final TextEditingController _input = TextEditingController();
  final ScrollController _scroll = ScrollController();
  final FocusNode _focus = FocusNode();
  final _scaffoldKey = GlobalKey<ScaffoldState>();
  final List<ChatMessage> _messages = [];
  ChatHistoryStore? get _history => widget.historyStore;
  List<ChatConversation>? _historyEntries;
  bool _historyLoadFailed = false;
  String? _conversationId;
  bool _sending = false;
  bool _deletingConversation = false;

  // Photo en attente d'envoi + micro (dictée vocale)
  Uint8List? _pendingImage;
  bool _pickingImage = false;
  final stt.SpeechToText _speech = stt.SpeechToText();
  bool _listening = false;
  bool _micBusy = false;
  int _dictationSession = 0;

  static const _suggestions = <(IconData, String)>[
    (Icons.school_outlined, 'Quelles filières propose l\'EMSI ?'),
    (Icons.psychology_outlined, 'Parle-moi de la filière IIR et ses options'),
    (Icons.location_on_outlined, 'Où se trouvent les campus de Casablanca ?'),
    (Icons.work_outline, 'Quels sont les débouchés en Génie Financier ?'),
    (Icons.photo_camera_outlined, 'Montre-moi la photo de Youssef ETTASSI'),
    (Icons.badge_outlined, 'Donne-moi la photo du directeur'),
  ];

  @override
  void initState() {
    super.initState();
    _rag.init();
    unawaited(_reloadHistory());
  }

  @override
  void dispose() {
    _dictationSession++;
    _speech.statusListener = null;
    _speech.errorListener = null;
    unawaited(_speech.cancel());
    _input.dispose();
    _scroll.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _scrollDown() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scroll.hasClients) return;
      _scroll.animateTo(
        _scroll.position.maxScrollExtent,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOutCubic,
      );
    });
  }

  void _toast(String m) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(m)));
  }

  Future<void> _saveConversation(String id, List<ChatMessage> messages) async {
    final history = _history;
    if (history == null) return;
    try {
      await history.save(ChatConversation(id, messages));
      if (mounted) await _reloadHistory();
    } catch (_) {
      _toast('Impossible de synchroniser cette discussion avec Supabase.');
    }
  }

  Future<void> _reloadHistory() async {
    final history = _history;
    if (history == null) return;
    try {
      final entries = await history.load();
      if (!mounted) return;
      setState(() {
        _historyEntries = entries;
        _historyLoadFailed = false;
      });
    } catch (_) {
      if (mounted) setState(() => _historyLoadFailed = true);
    }
  }

  void _openConversation([ChatConversation? conversation]) {
    if (_sending || _pickingImage || _micBusy) return;
    _dictationSession++;
    if (_listening || _speech.isListening) unawaited(_speech.cancel());
    setState(() {
      _conversationId = conversation?.id;
      _messages
        ..clear()
        ..addAll(conversation?.messages ?? const []);
      _pendingImage = null;
      _listening = false;
      _input.clear();
    });
    if (conversation != null) _scrollDown();
  }

  Future<void> _deleteConversation(ChatConversation entry) async {
    final history = _history;
    if (history == null || _deletingConversation) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Supprimer cette discussion ?'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(entry.title, maxLines: 3, overflow: TextOverflow.ellipsis),
            const SizedBox(height: 8),
            const Text('La discussion sera effacée de ton compte.'),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Annuler'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
            ),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Supprimer'),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;

    setState(() => _deletingConversation = true);
    try {
      await history.delete(entry.id);
      if (!mounted) return;
      if (_conversationId == entry.id) _openConversation();
      await _reloadHistory();
    } catch (_) {
      _toast('Impossible de supprimer cette discussion.');
    } finally {
      if (mounted) setState(() => _deletingConversation = false);
    }
  }

  Future<void> _pickImage() async {
    if (_pickingImage || _sending) return;
    setState(() => _pickingImage = true);
    try {
      final x = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        maxWidth: 1600,
        maxHeight: 1600,
        imageQuality: 90,
      );
      if (x == null) return;
      final bytes = await x.readAsBytes();
      if (!mounted) return;
      setState(() => _pendingImage = bytes);
      _focus.requestFocus();
    } catch (e) {
      _toast('Impossible de charger l\'image : $e');
    } finally {
      if (mounted) setState(() => _pickingImage = false);
    }
  }

  String _micError(String code) => switch (code) {
    'not-allowed' || 'service-not-allowed' || 'error_permission' =>
      kIsWeb
          ? 'Accès au micro bloqué. Autorise le microphone dans les paramètres de ce site, puis réessaie.'
          : 'Accès au micro refusé. Vérifie les autorisations de l’application.',
    'not supported' || 'speech_not_supported' =>
      'La dictée vocale est indisponible sur cet appareil ou navigateur.',
    'audio-capture' || 'error_audio_error' => 'Aucun microphone utilisable.',
    'no-speech' || 'error_no_match' || 'error_speech_timeout' =>
      'Aucune parole reconnue. Réessaie en parlant près du micro.',
    'language-not-supported' ||
    'error_language_not_supported' ||
    'error_language_unavailable' => 'La dictée en français est indisponible.',
    _ => 'La dictée vocale a échoué ($code).',
  };

  Future<void> _toggleMic() async {
    if (_micBusy) return;
    setState(() => _micBusy = true);
    try {
      if (_listening) {
        await _speech.stop();
        if (mounted) setState(() => _listening = false);
        return;
      }
      final session = ++_dictationSession;
      var receivedError = false;
      void onStatus(String status) {
        if (!mounted || session != _dictationSession) return;
        if (status == stt.SpeechToText.listeningStatus) {
          setState(() => _listening = true);
        } else if (status == stt.SpeechToText.doneStatus ||
            status == stt.SpeechToText.notListeningStatus) {
          setState(() => _listening = false);
        }
      }

      void onError(SpeechRecognitionError error) {
        if (!mounted || session != _dictationSession) return;
        receivedError = true;
        setState(() => _listening = false);
        _toast(_micError(error.errorMsg));
      }

      // The plugin keeps a single instance across visits to the chat page.
      final ready = await _speech.initialize(
        onStatus: onStatus,
        onError: onError,
      );
      if (!mounted || session != _dictationSession) return;
      if (!ready) {
        if (!receivedError) {
          _toast(
            kIsWeb
                ? 'Dictée indisponible. Vérifie l’autorisation du micro et ouvre le site via HTTPS ou localhost dans un navigateur compatible.'
                : 'Dictée indisponible. Vérifie les autorisations du micro et de la reconnaissance vocale.',
          );
        }
        return;
      }
      _speech.statusListener = onStatus;
      _speech.errorListener = onError;

      var locale = 'fr-FR';
      if (!kIsWeb) {
        final locales = await _speech.locales();
        for (final l in locales) {
          final language = l.localeId.toLowerCase().split(RegExp('[-_]')).first;
          if (language == 'fr') {
            locale = l.localeId;
            break;
          }
        }
      }
      if (!mounted || session != _dictationSession) return;
      final base = _input.text.trimRight();
      await _speech.listen(
        listenOptions: stt.SpeechListenOptions(
          localeId: locale,
          listenFor: const Duration(seconds: 60),
          pauseFor: const Duration(seconds: 4),
          partialResults: true,
          listenMode: stt.ListenMode.dictation,
        ),
        onResult: (result) {
          if (!mounted || session != _dictationSession) return;
          final words = result.recognizedWords.trim();
          if (words.isEmpty) return;
          final draft = base.isEmpty ? words : '$base $words';
          _input.value = TextEditingValue(
            text: draft,
            selection: TextSelection.collapsed(offset: draft.length),
          );
        },
      );
    } catch (_) {
      if (!mounted) return;
      setState(() => _listening = false);
      _toast('Impossible de démarrer ou d’arrêter la dictée vocale.');
    } finally {
      if (mounted) setState(() => _micBusy = false);
    }
  }

  Future<void> _send([String? preset]) async {
    final typed = (preset ?? _input.text).trim();
    final img = _pendingImage;
    if ((typed.isEmpty && img == null) ||
        _sending ||
        _deletingConversation ||
        _pickingImage ||
        _micBusy ||
        _rag.status != RagStatus.ready) {
      return;
    }
    _dictationSession++;
    if (_listening || _speech.isListening) unawaited(_speech.cancel());
    final text = typed.isEmpty ? 'Décris cette image.' : typed;

    final history = List<ChatMessage>.from(_messages);
    final id = _conversationId ??=
        '${DateTime.now().microsecondsSinceEpoch}-${math.Random().nextInt(1 << 30)}';
    final message = ChatMessage(
      sender: Sender.user,
      text: text,
      attachment: img,
    );
    setState(() {
      _messages.add(message);
      _pendingImage = null;
      _listening = false;
      _sending = true;
      _input.clear();
    });
    final transcript = [...history, message];
    unawaited(_saveConversation(id, transcript));
    _scrollDown();

    ChatMessage reply;
    try {
      final answer = img != null
          ? await _rag.askAboutImage(img, text)
          : await _rag.ask(text, history);
      reply = ChatMessage(
        sender: Sender.bot,
        text: answer.text,
        pages: answer.pages,
        images: answer.images,
      );
    } on OllamaException catch (e) {
      reply = ChatMessage(sender: Sender.bot, text: e.message, isError: true);
    } catch (e) {
      reply = ChatMessage(
        sender: Sender.bot,
        text: 'Une erreur est survenue : $e',
        isError: true,
      );
    }
    unawaited(_saveConversation(id, [...transcript, reply]));
    if (!mounted) return;
    setState(() {
      _messages.add(reply);
      _sending = false;
    });
    _scrollDown();
    _focus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final hasHistory = _history != null;
    final showSidebar =
        hasHistory && MediaQuery.sizeOf(context).width >= _historyBreakpoint;
    final canSwitch =
        !_sending && !_deletingConversation && !_pickingImage && !_micBusy;
    final openDrawer = hasHistory && !showSidebar
        ? () => _scaffoldKey.currentState?.openDrawer()
        : null;
    final chat = ListenableBuilder(
      listenable: _rag,
      builder: (context, _) {
        return Column(
          children: [
            _Header(
              rag: _rag,
              onHistory: openDrawer,
              canClear:
                  !hasHistory &&
                  (_messages.isNotEmpty || _pendingImage != null),
              onClear: canSwitch ? _openConversation : null,
            ),
            Expanded(child: _buildBody()),
            if (_rag.status == RagStatus.ready) _buildInputBar(),
            if (_messages.isNotEmpty && _rag.status == RagStatus.error)
              TextButton.icon(
                onPressed: () => _rag.init(force: true),
                icon: const Icon(Icons.refresh),
                label: const Text('Reconnecter Ollama'),
              ),
          ],
        );
      },
    );
    return Scaffold(
      key: _scaffoldKey,
      backgroundColor: _bg,
      drawer: openDrawer == null
          ? null
          : Drawer(
              width: 300,
              child: _buildHistoryPanel(
                canSwitch: canSwitch,
                closeDrawer: () => _scaffoldKey.currentState?.closeDrawer(),
              ),
            ),
      body: showSidebar
          ? Row(
              children: [
                SizedBox(
                  width: 280,
                  child: _buildHistoryPanel(canSwitch: canSwitch),
                ),
                const VerticalDivider(width: 1, color: _line),
                Expanded(child: chat),
              ],
            )
          : chat,
    );
  }

  Widget _buildHistoryPanel({
    required bool canSwitch,
    VoidCallback? closeDrawer,
  }) {
    final entries = _historyEntries;
    final dates = MaterialLocalizations.of(context);
    void select([ChatConversation? entry]) {
      closeDrawer?.call();
      _openConversation(entry);
    }

    return Material(
      color: _side,
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 18, 14, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Historique des discussions',
                      style: Theme.of(context).textTheme.titleSmall
                          ?.copyWith(color: _ink, fontWeight: FontWeight.w700),
                    ),
                  ),
                  if (closeDrawer != null)
                    IconButton(
                      tooltip: 'Fermer l’historique',
                      onPressed: closeDrawer,
                      icon: const Icon(Icons.close),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: canSwitch ? select : null,
                icon: const Icon(Icons.add),
                label: const Text('Nouvelle conversation'),
                style: OutlinedButton.styleFrom(
                  alignment: Alignment.centerLeft,
                  foregroundColor: _tealDark,
                  backgroundColor: Colors.white,
                  side: const BorderSide(color: _line),
                  minimumSize: const Size(0, 46),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              if (_historyLoadFailed)
                TextButton.icon(
                  onPressed: _reloadHistory,
                  icon: const Icon(Icons.refresh),
                  label: const Text('Recharger l’historique'),
                ),
              if (entries == null && !_historyLoadFailed)
                const Center(child: CircularProgressIndicator())
              else if (entries != null && entries.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(8),
                  child: Text('Aucune discussion enregistrée.'),
                )
              else if (entries != null)
                Expanded(
                  child: ListView.separated(
                    padding: EdgeInsets.zero,
                    itemCount: entries.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 4),
                    itemBuilder: (context, index) {
                      final entry = entries[index];
                      final time = entry.updatedAt.toLocal();
                      return ListTile(
                        dense: true,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                        selectedTileColor: const Color(0xFFDFECE6),
                        selectedColor: _tealDark,
                        leading: const Icon(
                          Icons.chat_bubble_outline,
                          size: 18,
                        ),
                        selected: entry.id == _conversationId,
                        title: Text(
                          entry.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(dates.formatCompactDate(time)),
                        trailing: IconButton(
                          tooltip: 'Supprimer la discussion',
                          icon: const Icon(Icons.delete_outline, size: 19),
                          onPressed: canSwitch
                              ? () => _deleteConversation(entry)
                              : null,
                        ),
                        onTap: canSwitch ? () => select(entry) : null,
                      );
                    },
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildBody() {
    if (_messages.isEmpty) {
      switch (_rag.status) {
        case RagStatus.idle:
        case RagStatus.loading:
          return _LoadingCard(progress: _rag.progress);
        case RagStatus.error:
          return _ErrorCard(
            message: _rag.error ?? 'Erreur inconnue',
            onRetry: () => _rag.init(force: true),
          );
        case RagStatus.ready:
          return _buildWelcome();
      }
    }
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: _maxWidth),
        child: ListView.builder(
          controller: _scroll,
          padding: const EdgeInsets.fromLTRB(20, 32, 20, 16),
          itemCount: _messages.length + (_sending ? 1 : 0),
          itemBuilder: (context, i) {
            if (i == _messages.length) return const _TypingBubble();
            return _MessageBubble(message: _messages[i]);
          },
        ),
      ),
    );
  }

  Widget _buildWelcome() {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 56,
                height: 56,
                decoration: BoxDecoration(
                  color: _tealTint,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: const Icon(Icons.auto_awesome, color: _teal, size: 28),
              ),
              const SizedBox(height: 22),
              const Text(
                'Comment puis-je t’aider ?',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 32,
                  fontWeight: FontWeight.w700,
                  color: _ink,
                  letterSpacing: -1.1,
                ),
              ),
              const SizedBox(height: 8),
              const Text(
                'Pose une question sur l’EMSI ou joins une photo.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 15, height: 1.5, color: _muted),
              ),
              const SizedBox(height: 28),
              LayoutBuilder(
                builder: (context, constraints) {
                  const gap = 10.0;
                  final width = constraints.maxWidth >= 480
                      ? (constraints.maxWidth - gap) / 2
                      : constraints.maxWidth;
                  return Wrap(
                    spacing: gap,
                    runSpacing: gap,
                    children: [
                      for (final s in _suggestions)
                        SizedBox(
                          width: width,
                          child: _SuggestionChip(
                            icon: s.$1,
                            label: s.$2,
                            onTap: () => _send(s.$2),
                          ),
                        ),
                    ],
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildInputBar() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (_pendingImage != null)
          Container(
            color: _bg,
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: _maxWidth),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(14),
                        child: Image.memory(
                          _pendingImage!,
                          height: 84,
                          width: 84,
                          fit: BoxFit.cover,
                        ),
                      ),
                      Positioned(
                        top: -8,
                        right: -8,
                        child: InkWell(
                          onTap: () => setState(() => _pendingImage = null),
                          child: Container(
                            padding: const EdgeInsets.all(3),
                            decoration: const BoxDecoration(
                              color: Color(0xFF334155),
                              shape: BoxShape.circle,
                            ),
                            child: const Icon(
                              Icons.close,
                              size: 14,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        _buildInputPill(),
      ],
    );
  }

  Widget _buildInputPill() {
    final canSend = !_sending && !_deletingConversation;
    return Container(
      color: _bg,
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: _maxWidth),
          child: Container(
            padding: const EdgeInsets.fromLTRB(6, 6, 8, 6),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(22),
              border: Border.all(color: _line),
              boxShadow: [
                BoxShadow(
                  color: _ink.withValues(alpha: 0.06),
                  blurRadius: 18,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: Row(
              children: [
                IconButton(
                  tooltip: 'Envoyer une photo',
                  onPressed: canSend && !_pickingImage ? _pickImage : null,
                  icon: const Icon(
                    Icons.add_photo_alternate_outlined,
                    color: _teal,
                  ),
                ),
                Expanded(
                  child: TextField(
                    controller: _input,
                    focusNode: _focus,
                    enabled: canSend,
                    textInputAction: TextInputAction.send,
                    onSubmitted: (_) => _send(),
                    style: const TextStyle(fontSize: 15.5),
                    decoration: InputDecoration(
                      hintText: _listening
                          ? 'Je t\'écoute…'
                          : _pendingImage != null
                          ? 'Question sur la photo…'
                          : 'Écris ta question…',
                      hintStyle: const TextStyle(color: _muted),
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                      disabledBorder: InputBorder.none,
                      filled: false,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: _listening ? 'Arrêter' : 'Dicter (micro)',
                  onPressed: canSend && !_micBusy ? _toggleMic : null,
                  icon: Icon(
                    _listening
                        ? Icons.stop_circle_rounded
                        : Icons.mic_none_rounded,
                    color: _listening ? Colors.red : _teal,
                  ),
                ),
                const SizedBox(width: 2),
                AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(14),
                    color: canSend ? _teal : _muted,
                  ),
                  child: IconButton(
                    tooltip: 'Envoyer le message',
                    onPressed: canSend && !_pickingImage && !_micBusy
                        ? _send
                        : null,
                    icon: _sending
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Icon(
                            Icons.arrow_upward_rounded,
                            color: Colors.white,
                          ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------- header

class _Header extends StatelessWidget {
  const _Header({
    required this.rag,
    required this.canClear,
    required this.onClear,
    required this.onHistory,
  });

  final RagService rag;
  final bool canClear;
  final VoidCallback? onClear;
  final VoidCallback? onHistory;

  @override
  Widget build(BuildContext context) {
    final ready = rag.status == RagStatus.ready;
    final failed = rag.status == RagStatus.error;
    final statusColor = ready
        ? const Color(0xFF278264)
        : failed
        ? const Color(0xFFF87171)
        : const Color(0xFFFBBF24);
    final statusText = ready
        ? 'En ligne · ${rag.chatModel ?? 'Ollama'}'
              '${rag.lexicalMode ? ' · recherche mots-clés' : ' · recherche sémantique'}'
        : failed
        ? 'Hors ligne'
        : 'Indexation de la brochure…';

    return Container(
      decoration: const BoxDecoration(
        color: _bg,
        border: Border(bottom: BorderSide(color: _line)),
      ),
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 8, 8, 8),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: _maxWidth),
              child: Row(
                children: [
                  if (Navigator.of(context).canPop())
                    IconButton(
                      onPressed: () => Navigator.of(context).maybePop(),
                      icon: const Icon(Icons.arrow_back_rounded, color: _ink),
                    )
                  else
                    const SizedBox(width: 12),
                  if (onHistory != null)
                    IconButton(
                      tooltip: 'Historique des discussions',
                      onPressed: onHistory,
                      icon: const Icon(Icons.menu_rounded, color: _ink),
                    ),
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      color: _tealTint,
                      borderRadius: BorderRadius.circular(11),
                    ),
                    child: const Icon(
                      Icons.auto_awesome,
                      color: _teal,
                      size: 20,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Assistant EMSI',
                          style: TextStyle(
                            color: _ink,
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                            letterSpacing: -0.3,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Row(
                          children: [
                            Container(
                              width: 8,
                              height: 8,
                              decoration: BoxDecoration(
                                color: statusColor,
                                shape: BoxShape.circle,
                              ),
                            ),
                            const SizedBox(width: 6),
                            Flexible(
                              child: Text(
                                statusText,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: _muted,
                                  fontSize: 12.5,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  if (canClear)
                    IconButton(
                      tooltip: 'Nouvelle conversation',
                      onPressed: onClear,
                      icon: const Icon(
                        Icons.add_comment_outlined,
                        color: _teal,
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// --------------------------------------------------------------- bubbles

class _MessageBubble extends StatelessWidget {
  const _MessageBubble({required this.message});
  final ChatMessage message;

  @override
  Widget build(BuildContext context) {
    final isUser = message.sender == Sender.user;
    final maxBubble = math.min(
      MediaQuery.sizeOf(context).width * 0.82,
      isUser ? 560.0 : 700.0,
    );

    final bubble = Container(
      constraints: BoxConstraints(maxWidth: maxBubble),
      padding: isUser || message.isError
          ? const EdgeInsets.symmetric(horizontal: 16, vertical: 12)
          : const EdgeInsets.only(top: 4),
      decoration: BoxDecoration(
        color: isUser
            ? _tealTint
            : message.isError
            ? const Color(0xFFFEF2F2)
            : null,
        border: message.isError
            ? Border.all(color: const Color(0xFFFECACA))
            : null,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (message.attachment != null) ...[
            ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: Image.memory(
                message.attachment!,
                height: 200,
                fit: BoxFit.cover,
              ),
            ),
            const SizedBox(height: 8),
          ],
          SelectableText(
            message.text,
            style: TextStyle(
              fontSize: 15.5,
              height: 1.6,
              color: message.isError ? const Color(0xFF991B1B) : _ink,
            ),
          ),
          if (!isUser && message.images.isNotEmpty) ...[
            const SizedBox(height: 12),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                for (final img in message.images) _PhotoCard(image: img),
              ],
            ),
          ],
          if (!isUser && message.pages.isNotEmpty) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final p in message.pages)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: _teal.withValues(alpha: 0.09),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.description_outlined,
                          size: 12,
                          color: _teal,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          'Brochure p.$p',
                          style: const TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: _teal,
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ],
        ],
      ),
    );

    return Padding(
      padding: const EdgeInsets.only(bottom: 24),
      child: Row(
        mainAxisAlignment: isUser
            ? MainAxisAlignment.end
            : MainAxisAlignment.start,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (!isUser) ...[const _BotAvatar(), const SizedBox(width: 12)],
          Flexible(child: bubble),
        ],
      ),
    );
  }
}

/// Photo extraite de la brochure ; un clic l'ouvre en grand.
class _PhotoCard extends StatelessWidget {
  const _PhotoCard({required this.image});
  final BrochureImage image;

  void _open(BuildContext context) {
    showDialog<void>(
      context: context,
      builder: (_) => Dialog(
        backgroundColor: Colors.white,
        insetPadding: const EdgeInsets.all(20),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(18),
                  child: InteractiveViewer(
                    child: Image.asset(image.asset, fit: BoxFit.cover),
                  ),
                ),
                const SizedBox(height: 14),
                Text(
                  image.name,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF0F172A),
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  image.caption,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 13.5,
                    height: 1.4,
                    color: Color(0xFF64748B),
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Brochure EMSI · page ${image.page}',
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: _teal,
                  ),
                ),
                const SizedBox(height: 8),
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('Fermer'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(18),
      onTap: () => _open(context),
      child: Container(
        width: 150,
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: const Color(0xFFE2E8F0)),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.07),
              blurRadius: 12,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ClipRRect(
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(18),
              ),
              child: Image.asset(
                image.asset,
                width: 150,
                height: 150,
                fit: BoxFit.cover,
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
              child: Text(
                image.name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF0F172A),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _BotAvatar extends StatelessWidget {
  const _BotAvatar();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 32,
      height: 32,
      decoration: BoxDecoration(
        color: _tealTint,
        borderRadius: BorderRadius.circular(10),
      ),
      child: const Icon(Icons.auto_awesome, color: _teal, size: 17),
    );
  }
}

class _TypingBubble extends StatefulWidget {
  const _TypingBubble();

  @override
  State<_TypingBubble> createState() => _TypingBubbleState();
}

class _TypingBubbleState extends State<_TypingBubble>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1200),
  )..repeat();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Row(
        children: [
          const _BotAvatar(),
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
            decoration: BoxDecoration(
              color: Colors.white,
              border: Border.all(color: const Color(0xFFE2E8F0)),
              borderRadius: const BorderRadius.only(
                topLeft: Radius.circular(20),
                topRight: Radius.circular(20),
                bottomRight: Radius.circular(20),
                bottomLeft: Radius.circular(4),
              ),
            ),
            child: AnimatedBuilder(
              animation: _c,
              builder: (context, child) {
                return Row(
                  mainAxisSize: MainAxisSize.min,
                  children: List.generate(3, (i) {
                    final t = (_c.value - i * 0.18) % 1.0;
                    final k = math.sin(t * math.pi);
                    return Container(
                      margin: const EdgeInsets.symmetric(horizontal: 2.5),
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(
                        color: _teal.withValues(alpha: 0.25 + 0.75 * k),
                        shape: BoxShape.circle,
                      ),
                    );
                  }),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

// ------------------------------------------------------- states & chips

class _SuggestionChip extends StatelessWidget {
  const _SuggestionChip({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 52),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: _line),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 19, color: _teal),
              const SizedBox(width: 10),
              Flexible(
                child: Text(
                  label,
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: _ink,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _LoadingCard extends StatelessWidget {
  const _LoadingCard({required this.progress});
  final double progress;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Container(
        margin: const EdgeInsets.all(24),
        padding: const EdgeInsets.all(28),
        constraints: const BoxConstraints(maxWidth: 420),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(24),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.06),
              blurRadius: 30,
              offset: const Offset(0, 10),
            ),
          ],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.menu_book_rounded, size: 38, color: _teal),
            const SizedBox(height: 16),
            const Text(
              'Lecture de la brochure EMSI…',
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 6),
            const Text(
              'Création des embeddings avec Ollama (une seule fois).',
              textAlign: TextAlign.center,
              style: TextStyle(color: Color(0xFF64748B), fontSize: 13.5),
            ),
            const SizedBox(height: 20),
            ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: LinearProgressIndicator(
                value: progress <= 0 ? null : progress,
                minHeight: 8,
                color: _teal,
                backgroundColor: const Color(0xFFE2E8F0),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              '${(progress * 100).round()} %',
              style: const TextStyle(fontWeight: FontWeight.w700, color: _teal),
            ),
          ],
        ),
      ),
    );
  }
}

class _ErrorCard extends StatelessWidget {
  const _ErrorCard({required this.message, required this.onRetry});
  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: SingleChildScrollView(
        child: Container(
          margin: const EdgeInsets.all(24),
          padding: const EdgeInsets.all(28),
          constraints: const BoxConstraints(maxWidth: 480),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(24),
            border: Border.all(color: const Color(0xFFFECACA)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.cloud_off_rounded,
                size: 40,
                color: Color(0xFFDC2626),
              ),
              const SizedBox(height: 14),
              const Text(
                'Problème avec Ollama',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 10),
              SelectableText(
                message,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: Color(0xFF475569),
                  height: 1.5,
                  fontSize: 13.5,
                ),
              ),
              const SizedBox(height: 20),
              FilledButton.icon(
                onPressed: onRetry,
                style: FilledButton.styleFrom(
                  backgroundColor: _teal,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 22,
                    vertical: 14,
                  ),
                ),
                icon: const Icon(Icons.refresh_rounded),
                label: const Text('Réessayer'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
