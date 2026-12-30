// [Materi 10] Test Latihan A (sisa karakter) dan B (hapus pesan).
// Jalankan: flutter test test/chat_latihan_test.dart
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:login_firebase/models/chat.dart';
import 'package:login_firebase/widgets/chat_widgets.dart';

void main() {
  final dikirim = DateTime(2026, 12, 21, 14, 0);
  ChatMessage pesan({int? id = 1, bool mine = true, bool deleted = false}) => ChatMessage(
      id: id, conversationId: 1, senderId: 1, body: 'Halo', createdAt: dikirim, isMine: mine, isDeleted: deleted);

  testWidgets('Latihan A: sisa karakter hanya tampil jika < 100', (tester) async {
    final input = TextEditingController();
    addTearDown(input.dispose);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: TextField(controller: input, maxLength: 2000, buildCounter: buildSisaKarakter)),
    ));
    await tester.enterText(find.byType(TextField), 'a' * 1900); // sisa 100
    await tester.pump();
    expect(find.textContaining('Sisa'), findsNothing);
    await tester.enterText(find.byType(TextField), 'a' * 1901); // sisa 99
    await tester.pump();
    expect(find.text('Sisa 99 karakter'), findsOneWidget);
  });

  test('Latihan B: aturan boleh menghapus pesan', () {
    final tepatSejam = dikirim.add(const Duration(hours: 1));
    expect(pesan().canDelete(tepatSejam), isTrue);
    expect(pesan().canDelete(tepatSejam.add(const Duration(seconds: 1))), isFalse);
    expect(pesan(mine: false).canDelete(dikirim), isFalse);
    expect(pesan(id: null).canDelete(dikirim), isFalse); // belum tersimpan di server
    expect(pesan(deleted: true).canDelete(dikirim), isFalse);
  });

  test('Latihan B: asDeleted mengganti isi pesan', () {
    final d = pesan().asDeleted();
    expect(d.id, 1);
    expect(d.isDeleted, isTrue);
    expect(d.body, 'Pesan ini telah dihapus');
  });

  testWidgets('Latihan B: tekan lama gelembung & tampilan pesan terhapus', (tester) async {
    var ditekan = 0;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ListView(children: [
          MessageBubble(message: pesan(), status: MessageStatus.sent, onLongPress: () => ditekan++),
          MessageBubble(message: pesan(id: 2).asDeleted(), status: MessageStatus.read),
        ]),
      ),
    ));
    await tester.longPress(find.text('14:00').first); // jam ada di dalam gelembung
    expect(ditekan, 1);
    expect(find.byIcon(Icons.block), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
