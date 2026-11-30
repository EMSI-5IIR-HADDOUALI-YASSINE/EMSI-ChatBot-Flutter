import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:haddouali_app/main.dart';
import 'package:haddouali_app/models/chat_message.dart';
import 'package:haddouali_app/screens/chatbot_page.dart';
import 'package:haddouali_app/screens/login_page.dart';
import 'package:haddouali_app/services/chat_history_store.dart';
import 'package:haddouali_app/services/rag_service.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:speech_to_text/speech_recognition_result.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Sign-in smoke test', () {
    const preferences = MethodChannel('plugins.flutter.io/shared_preferences');
    final messenger = TestWidgetsFlutterBinding.instance.defaultBinaryMessenger;

    setUpAll(() async {
      messenger.setMockMethodCallHandler(preferences, (call) async {
        expect(call.method, 'getAll');
        return <String, Object>{};
      });
      await Supabase.initialize(
        url: 'https://supabase.example.invalid',
        publishableKey: 'test-key',
        httpClient: MockClient((request) async {
          fail('Sign-in smoke test made an unexpected request: ${request.url}');
        }),
        authOptions: const FlutterAuthClientOptions(
          persistSession: false,
          detectSessionInUri: false,
          autoRefreshToken: false,
        ),
      );
    });

    tearDownAll(() async {
      await Supabase.instance.dispose();
      messenger.setMockMethodCallHandler(preferences, null);
    });

    testWidgets('shows sign-in for a visitor without a session', (
      tester,
    ) async {
      await tester.pumpWidget(const MyApp());
      await tester.pump();
      expect(find.byType(LoginPage), findsOneWidget);
      expect(find.byType(TextFormField), findsNWidgets(2));
      expect(find.text('Login'), findsOneWidget);
    });
  });

  group('Chatbot', () {
    const channel = MethodChannel('plugin.csdcorp.com/speech_to_text');
    const codec = StandardMethodCodec();
    final rows = <(String, String), List<dynamic>?>{};
    late SupabaseClient historyClient;
    ChatHistoryStore storeFor(String account) =>
        ChatHistoryStore(account, historyClient);

    setUpAll(() {
      historyClient = SupabaseClient(
        'https://supabase.example.invalid',
        'test-key',
        authOptions: const AuthClientOptions(autoRefreshToken: false),
        httpClient: MockClient((request) async {
          final path = request.url.path;
          if (path.endsWith('/chat_conversations')) {
            final userFilter = request.url.queryParameters['user_id'];
            expect(userFilter, startsWith('eq.'));
            final account = userFilter!.substring(3);
            expect(request.url.queryParameters['deleted_at'], 'is.null');
            return http.Response(
              jsonEncode([
                for (final row in rows.entries)
                  if (row.key.$1 == account && row.value != null)
                    {'conversation_id': row.key.$2, 'messages': row.value},
              ]),
              200,
              headers: {'content-type': 'application/json'},
              request: request,
            );
          }
          final params = jsonDecode(request.body) as Map<String, dynamic>;
          final account = params['p_user_id'] as String;
          final key = (account, params['p_conversation_id'] as String);
          if (path.endsWith('/save_chat_conversation')) {
            if (!rows.containsKey(key) || rows[key] != null) {
              rows[key] = params['p_messages'] as List;
            }
          } else {
            expect(path, endsWith('/delete_chat_conversation'));
            rows[key] = null;
          }
          return http.Response('', 204, request: request);
        }),
      );
    });
    tearDownAll(() => historyClient.dispose());

    setUp(rows.clear);

    setUpAll(() async {
      await http.runWithClient(
        () => RagService.instance.init(),
        () => MockClient((request) async {
          expect(request.url.path, '/api/tags');
          return http.Response('{"models":[{"name":"llama3.2:latest"}]}', 200);
        }),
      );
      expect(RagService.instance.status, RagStatus.ready);
    });

    test('preserves uploaded photo bytes across a history reload', () async {
      final photo = Uint8List.fromList([1, 2, 3, 4]);
      const key = 'emsi.chat.v1.photo-account.with-photo';
      SharedPreferences.setMockInitialValues({
        key: jsonEncode([
          ChatMessage(
            sender: Sender.user,
            text: 'Qui est-ce ?',
            attachment: photo,
          ).toJson(),
        ]),
      });
      final conversations = await storeFor('photo-account').load();
      expect(conversations.single.messages.single.attachment, photo);
      expect((await SharedPreferences.getInstance()).containsKey(key), isFalse);
      expect((await storeFor('photo-account').load()).single.id, 'with-photo');
    });

    test('a late reply cannot restore a deleted conversation', () async {
      SharedPreferences.setMockInitialValues({});
      final store = storeFor('deleting-account');
      final other = storeFor('another-deleting-account');
      final message = ChatMessage(sender: Sender.user, text: 'Bonjour');
      final conversation = ChatConversation('shared-id', [message]);
      await store.save(conversation);
      await other.save(conversation);
      final deletion = store.delete(conversation.id);
      await store.save(
        ChatConversation(conversation.id, [
          message,
          ChatMessage(sender: Sender.bot, text: 'Bienvenue'),
        ]),
      );
      await deletion;
      expect(await store.load(), isEmpty);
      expect((await other.load()).single.id, conversation.id);
    });

    testWidgets(
      'reopens and deletes a saved conversation for the same account',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        const question = 'Donne-moi la photo du directeur';
        await tester.pumpWidget(
          MaterialApp(
            home: ChatbotPage(historyStore: storeFor('history-account')),
          ),
        );
        await tester.enterText(find.byType(TextField), question);
        await tester.testTextInput.receiveAction(TextInputAction.send);
        await tester.pumpAndSettle();
        expect(find.textContaining('Mohammed EL RHABI'), findsWidgets);

        await tester.tap(find.byTooltip('Historique des discussions'));
        await tester.pumpAndSettle();
        expect(find.byType(Drawer), findsOneWidget);
        await tester.tap(find.text('Nouvelle conversation'));
        await tester.pumpAndSettle();
        expect(find.textContaining('Mohammed EL RHABI'), findsNothing);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();

        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(1200, 800);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        await tester.pumpWidget(
          MaterialApp(
            home: ChatbotPage(historyStore: storeFor('history-account')),
          ),
        );
        await tester.pumpAndSettle();
        final historyItem = find.widgetWithText(ListTile, question);
        expect(tester.getCenter(historyItem).dx, lessThan(280));
        expect(tester.getCenter(find.byType(TextField)).dx, greaterThan(280));
        await tester.tap(historyItem);
        await tester.pumpAndSettle();
        expect(find.textContaining('Mohammed EL RHABI'), findsWidgets);
        expect(find.text('Brochure p.5'), findsOneWidget);
        final chat = find.byWidgetPredicate(
          (widget) => widget is ListView && widget.controller != null,
        );
        final sentMessage = find.descendant(
          of: chat,
          matching: find.text(question),
        );
        await tester.scrollUntilVisible(
          sentMessage,
          -250,
          scrollable: find
              .descendant(
                of: chat,
                matching: find.byWidgetPredicate(
                  (widget) =>
                      widget is Scrollable &&
                      widget.axisDirection == AxisDirection.down,
                ),
              )
              .first,
        );
        expect(sentMessage, findsOneWidget);

        await tester.tap(find.byTooltip('Supprimer la discussion'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Annuler'));
        await tester.pumpAndSettle();
        expect(historyItem, findsOneWidget);

        await tester.tap(find.byTooltip('Supprimer la discussion'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Supprimer'));
        await tester.pumpAndSettle();
        expect(historyItem, findsNothing);
        expect(sentMessage, findsNothing);
        expect(await storeFor('history-account').load(), isEmpty);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        tester.view.physicalSize = const Size(390, 800);
        await tester.pumpWidget(
          MaterialApp(
            home: ChatbotPage(historyStore: storeFor('different-account')),
          ),
        );
        await tester.tap(find.byTooltip('Historique des discussions'));
        await tester.pumpAndSettle();
        expect(find.text('Aucune discussion enregistrée.'), findsOneWidget);
      },
    );

    testWidgets('shows partial French text and explains a denied mic', (
      tester,
    ) async {
      final messenger = tester.binding.defaultBinaryMessenger;
      Map<dynamic, dynamic>? listenOptions;
      messenger.setMockMethodCallHandler(channel, (call) async {
        switch (call.method) {
          case 'initialize':
            return true;
          case 'locales':
            return ['en_US:English', 'fr_CA:French'];
          case 'listen':
            listenOptions = call.arguments as Map;
            return true;
          case 'cancel':
            return null;
          default:
            fail('Unexpected speech method: ${call.method}');
        }
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

      Future<void> speechEvent(String method, String payload) async {
        await messenger.handlePlatformMessage(
          channel.name,
          codec.encodeMethodCall(MethodCall(method, payload)),
          null,
        );
        await tester.pump();
      }

      await tester.pumpWidget(const MaterialApp(home: ChatbotPage()));
      await tester.pump();
      await tester.enterText(find.byType(TextField), 'Bonjour');
      await tester.tap(find.byTooltip('Dicter (micro)'));
      await tester.pump();
      expect(listenOptions?['localeId'], 'fr_CA');
      expect(listenOptions?['partialResults'], isTrue);

      await speechEvent('notifyStatus', 'listening');
      final mic = tester.widget<Icon>(find.byIcon(Icons.stop_circle_rounded));
      expect(mic.color, Colors.red);

      final partial = SpeechRecognitionResult.init([
        SpeechRecognitionWords('photo du directeur', null, 0.8),
      ], ResultType.partial);
      await speechEvent('textRecognition', jsonEncode(partial.toJson()));
      final input = tester.widget<TextField>(find.byType(TextField));
      expect(input.controller!.text, 'Bonjour photo du directeur');

      await speechEvent(
        'notifyError',
        '{"errorMsg":"not-allowed","permanent":true}',
      );
      expect(find.textContaining('Accès au micro refusé'), findsOneWidget);
      expect(find.byTooltip('Dicter (micro)'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    });
  });
}
