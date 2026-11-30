import 'dart:convert';
import 'dart:typed_data';

enum Sender { user, bot }

/// Une photo extraite de la brochure (portrait d'une personne citée).
class BrochureImage {
  BrochureImage({
    required this.id,
    required this.name,
    required this.caption,
    required this.page,
    required this.asset,
  });

  factory BrochureImage.fromJson(Map<String, dynamic> j) => BrochureImage(
    id: j['id'].toString(),
    name: j['name'].toString(),
    caption: j['caption'].toString(),
    page: j['page'] as int,
    asset: j['asset'].toString(),
  );

  final String id;
  final String name;
  final String caption;
  final int page;
  final String asset;

  Map<String, Object> toJson() => {
    'id': id,
    'name': name,
    'caption': caption,
    'page': page,
    'asset': asset,
  };
}

class ChatMessage {
  ChatMessage({
    required this.sender,
    required this.text,
    this.pages = const [],
    this.images = const [],
    this.isError = false,
    this.attachment,
    DateTime? time,
  }) : time = time ?? DateTime.now();

  factory ChatMessage.fromJson(Map<String, dynamic> json) {
    final attachment = json['attachment'] as String?;
    return ChatMessage(
      sender: Sender.values.byName(json['sender'] as String),
      text: json['text'] as String,
      pages: List<int>.from(json['pages'] as List),
      images: (json['images'] as List)
          .map((image) => BrochureImage.fromJson(image as Map<String, dynamic>))
          .toList(),
      isError: json['isError'] as bool,
      attachment: attachment == null ? null : base64Decode(attachment),
      time: DateTime.parse(json['time'] as String),
    );
  }

  Map<String, Object> toJson() => {
    'sender': sender.name,
    'text': text,
    'pages': pages,
    'images': images.map((image) => image.toJson()).toList(),
    'isError': isError,
    if (attachment != null) 'attachment': base64Encode(attachment!),
    'time': time.toUtc().toIso8601String(),
  };

  final Sender sender;
  final String text;

  /// Pages de la brochure utilisées pour répondre (messages du bot).
  final List<int> pages;

  /// Photos de la brochure à afficher avec la réponse.
  final List<BrochureImage> images;
  final bool isError;

  /// Photo envoyée par l'utilisateur (octets de l'image).
  final Uint8List? attachment;
  final DateTime time;
}
