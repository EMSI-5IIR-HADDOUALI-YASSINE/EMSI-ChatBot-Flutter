import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:haddouali_app/models/chat_message.dart';
import 'package:haddouali_app/services/rag_service.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late RagService rag;
  final visionRequests = <Map<String, dynamic>>[];

  setUpAll(() async {
    await http.runWithClient(
      () async {
        rag = RagService.instance;
        await rag.init();
      },
      () => MockClient((request) async {
        if (request.url.path == '/api/tags') {
          return http.Response(
            '{"models":[{"name":"llama3.2:latest"},{"name":"llava:latest"}]}',
            200,
          );
        }
        expect(request.url.path, '/api/chat');
        visionRequests.add(jsonDecode(request.body) as Map<String, dynamic>);
        return http.Response(
          '{"message":{"content":"Un logo sur fond clair."}}',
          200,
        );
      }),
    );
    expect(rag.status, RagStatus.ready, reason: rag.error);
  });

  test('matches every catalog image without invoking vision', () async {
    final requestsBefore = visionRequests.length;
    final catalog = jsonDecode(
      await rootBundle.loadString('assets/brochure/images.json'),
    ) as List<dynamic>;
    expect(catalog, hasLength(20));
    for (final item in catalog) {
      final portrait = BrochureImage.fromJson(item as Map<String, dynamic>);
      final bytes = Uint8List.sublistView(
        await rootBundle.load(portrait.asset),
      );
      final answer = await rag.askAboutImage(bytes, 'C’est qui ?');
      expect(answer.images.single.id, portrait.id);
      expect(answer.pages, [portrait.page]);
      expect(answer.text, contains(portrait.caption));
    }
    expect(visionRequests, hasLength(requestsBefore));
  });

  test('matches a resized portrait encoded as PNG', () async {
    final bytes = Uint8List.sublistView(
      await rootBundle.load('assets/brochure/mohammed_el_rhabi.jpg'),
    );
    final codec = await ui.instantiateImageCodec(bytes, targetWidth: 120);
    final frame = await codec.getNextFrame();
    try {
      final png = await frame.image.toByteData(format: ui.ImageByteFormat.png);
      final answer = await rag.askAboutImage(
        Uint8List.sublistView(png!),
        "Who's that?",
      );
      expect(answer.images.single.id, 'mohammed_el_rhabi');
    } finally {
      frame.image.dispose();
      codec.dispose();
    }
  });

  test('matches a slightly cropped portrait from a resized preview', () async {
    final bytes = Uint8List.sublistView(
      await rootBundle.load('assets/brochure/mohammed_el_rhabi.jpg'),
    );
    final codec = await ui.instantiateImageCodec(bytes);
    final frame = await codec.getNextFrame();
    final recorder = ui.PictureRecorder();
    const preview = ui.Rect.fromLTWH(0, 0, 255, 250);
    ui.Canvas(recorder)
      ..clipRRect(ui.RRect.fromRectXY(preview, 14, 14))
      ..drawImageRect(
        frame.image,
        const ui.Rect.fromLTWH(0, 11, 360, 338),
        preview,
        ui.Paint()..filterQuality = ui.FilterQuality.medium,
      );
    final picture = recorder.endRecording();
    try {
      final image = await picture.toImage(255, 250);
      try {
        final png = await image.toByteData(format: ui.ImageByteFormat.png);
        final answer = await rag.askAboutImage(
          Uint8List.sublistView(png!),
          "C'est qui ça ?",
        );
        expect(answer.images.single.id, 'mohammed_el_rhabi');
        expect(answer.pages, [5]);
      } finally {
        image.dispose();
      }
    } finally {
      picture.dispose();
      frame.image.dispose();
      codec.dispose();
    }
  });

  test('sends unmatched images to vision for description', () async {
    final bytes = Uint8List.sublistView(
      await rootBundle.load('assets/images/emsi_login_logo.png'),
    );
    final answer = await rag.askAboutImage(bytes, 'Who is that?');
    expect(answer.images, isEmpty);
    expect(answer.text, contains('aucun portrait'));
    expect(answer.text, contains('Un logo'));
    final request = visionRequests.last;
    expect(request['model'], 'llava:latest');
    final message = (request['messages'] as List).last as Map;
    expect(message['images'], [base64Encode(bytes)]);
    expect(message['content'], contains('aucun nom propre'));
    await rag.askAboutImage(bytes, 'Que dit le texte sur le logo ?');
    expect(
      (visionRequests.last['messages'] as List).last['content'],
      'Que dit le texte sur le logo ?',
    );
  });

  test('looks up the supplied name after a photo', () async {
    final history = [
      ChatMessage(
        sender: Sender.user,
        text: 'Qui est-ce ?',
        attachment: Uint8List(0),
      ),
      ChatMessage(sender: Sender.bot, text: 'Voici une description.'),
    ];
    final answer = await rag.ask('C’est Mélanie Benali.', history);
    expect(answer.images.single.id, 'melanie_benali');
    final unknown = await rag.ask('This is Jane Benali', history);
    expect(unknown.images, isEmpty);
  });

  test('retrieves portrait roles in French and English', () async {
    final roles = {
      'Donne-moi la photo du directeur': [
        'mohammed_el_rhabi',
        'mohamed_tabaa',
        'abdelati_reha',
      ],
      'Photo du directeur R&D à Casablanca': ['mohamed_tabaa'],
      'Photo du directeur général': ['mohammed_el_rhabi'],
      'Show the HR directors’ photos': [
        'houda_benseddik',
        'alami_lachkar',
        'melanie_benali',
      ],
      'Photo of the recruiter': ['rkia_jabri'],
      'Portrait of the CEO': ['karim_amguir'],
    };
    for (final entry in roles.entries) {
      final answer = await rag.ask(entry.key, []);
      expect(answer.images.map((i) => i.id), entry.value, reason: entry.key);
    }
  });
}
