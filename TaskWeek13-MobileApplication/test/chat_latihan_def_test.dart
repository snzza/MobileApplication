// [Materi 10] Test Latihan D (grup), E (gambar), dan F (WebSocket).
// Jalankan: flutter test test/chat_latihan_def_test.dart
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:login_firebase/models/chat.dart';
import 'package:login_firebase/realtime_service.dart';
import 'package:login_firebase/widgets/chat_widgets.dart';

void main() {
  Map<String, dynamic> pesanJson({String body = 'Halo', String? image, bool mine = false}) => {
        'id': 7,
        'conversation_id': 3,
        'sender_id': 2,
        'sender_name': 'Sari Dewi',
        'body': body,
        'image_url': image,
        'created_at': '2026-12-26T10:00:00',
        'is_mine': mine,
      };
  Conversation grup(Map<String, dynamic>? last) =>
      Conversation.fromJson({'id': 3, 'type': 'group', 'title': 'Kelas Mobile', 'last_message': last});

  test('Latihan D: pratinjau grup memuat nama pengirim', () {
    expect(grup(pesanJson()).isGroup, isTrue);
    expect(grup(pesanJson()).lastMessageText, 'Sari Dewi: Halo');
    expect(grup(pesanJson(mine: true)).lastMessageText, 'Halo');
    expect(grup(null).lastMessageText, 'Grup dibuat');
  });

  test('Latihan E: pratinjau pesan gambar', () {
    const url = '/me/chats/3/images/a.jpg';
    expect(ChatMessage.fromJson(pesanJson(body: '', image: url)).previewText, '📷 Foto');
    expect(ChatMessage.fromJson(pesanJson(body: 'Lihat', image: url)).previewText, '📷 Lihat');
    final dihapus = ChatMessage.fromJson(pesanJson(image: url)).asDeleted();
    expect(dihapus.hasImage, isFalse);
    expect(dihapus.previewText, 'Pesan ini telah dihapus');
  });

  test('Latihan E: gambar yang gagal dikirim tetap tersimpan untuk dikirim ulang', () {
    final bytes = base64Decode('iVBORw0KGgo=');
    final p = ChatMessage.pending(conversationId: 3, body: '', clientId: 'c', localImage: bytes);
    expect(p.copyWith(localStatus: MessageStatus.failed).localImage, bytes);
  });

  testWidgets('Latihan D & E: gelembung grup dengan nama pengirim dan gambar', (tester) async {
    // PNG 1x1 piksel
    final png = base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==');
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ListView(children: [
          MessageBubble(message: ChatMessage.fromJson(pesanJson()), senderName: 'Sari Dewi'),
          MessageBubble(
            message: ChatMessage.pending(conversationId: 3, body: '', clientId: 'c', localImage: png),
            status: MessageStatus.sending,
          ),
        ]),
      ),
    ));
    expect(find.text('Sari Dewi'), findsOneWidget);
    expect(find.byType(ChatImage), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('Latihan F: alamat WebSocket dan jeda sambung ulang', () {
    expect('${RealtimeService.socketUri('http://10.0.2.2:5000/api')}', 'ws://10.0.2.2:5000/api/me/ws');
    expect('${RealtimeService.socketUri('https://contoh.id/api')}', 'wss://contoh.id/api/me/ws');
    expect([for (var i = 0; i < 7; i++) RealtimeService.retryDelay(i).inSeconds], [1, 2, 4, 8, 16, 30, 30]);
  });
}
