import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/chat_message.dart';

class ChatConversation {
  ChatConversation(this.id, Iterable<ChatMessage> messages)
    : messages = List.unmodifiable(messages);

  final String id;
  final List<ChatMessage> messages;

  String get title =>
      messages.first.text.replaceAll(RegExp(r'\s+'), ' ').trim();
  DateTime get updatedAt => messages.last.time;
}

class ChatHistoryStore {
  ChatHistoryStore(this._accountId, this._client);

  final String _accountId;
  final SupabaseClient _client;
  Future<void>? _legacyImport;

  static List<ChatMessage> _decodeMessages(Object? data) => (data as List)
      .map((item) => ChatMessage.fromJson(item as Map<String, dynamic>))
      .toList();

  Future<void> _importLocalHistory() async {
    final prefs = await SharedPreferences.getInstance();
    final prefix = 'emsi.chat.v1.${Uri.encodeComponent(_accountId)}.';
    for (final key in prefs.getKeys().where((key) => key.startsWith(prefix))) {
      final List<ChatMessage> messages;
      try {
        messages = _decodeMessages(jsonDecode(prefs.getString(key)!));
      } on FormatException {
        continue;
      } on TypeError {
        continue;
      } on ArgumentError {
        continue;
      }
      if (messages.isEmpty) continue;
      await save(ChatConversation(key.substring(prefix.length), messages));
      // Keep the local copy until Supabase acknowledges the import.
      await prefs.remove(key);
    }
  }

  Future<List<ChatConversation>> load() async {
    final importing = _legacyImport ??= _importLocalHistory();
    try {
      await importing;
    } finally {
      if (identical(_legacyImport, importing)) _legacyImport = null;
    }

    const pageSize = 25;
    final history = <ChatConversation>[];
    for (var offset = 0; ; offset += pageSize) {
      final rows = await _client
          .from('chat_conversations')
          .select('conversation_id,messages')
          .eq('user_id', _accountId)
          .isFilter('deleted_at', null)
          .order('updated_at', ascending: false)
          .order('conversation_id', ascending: true)
          .range(offset, offset + pageSize - 1);
      for (final row in rows) {
        final messages = _decodeMessages(row['messages']);
        if (messages.isNotEmpty) {
          history.add(
            ChatConversation(row['conversation_id'] as String, messages),
          );
        }
      }
      if (rows.length < pageSize) return history;
    }
  }

  Future<void> save(ChatConversation conversation) async {
    await _client.rpc<void>(
      'save_chat_conversation',
      params: {
        'p_user_id': _accountId,
        'p_conversation_id': conversation.id,
        'p_messages': conversation.messages
            .map((message) => message.toJson())
            .toList(),
      },
    );
  }

  Future<void> delete(String conversationId) async {
    await _client.rpc<void>(
      'delete_chat_conversation',
      params: {'p_user_id': _accountId, 'p_conversation_id': conversationId},
    );
  }
}
