import 'package:flutter/material.dart';
import 'package:login_firebase/api/api_service.dart';
import 'package:login_firebase/models/chat.dart';
import 'package:login_firebase/screens/chat_room_screen.dart';
import 'package:login_firebase/widgets/chat_widgets.dart';

/// [Latihan D] Buat grup: isi nama, centang anggota → POST /api/me/groups
class NewGroupScreen extends StatefulWidget {
  const NewGroupScreen({super.key});

  @override
  State<NewGroupScreen> createState() => _NewGroupScreenState();
}

class _NewGroupScreenState extends State<NewGroupScreen> {
  late Future<List<ChatUser>> _future;
  final _title = TextEditingController();
  final Set<int> _selected = {};
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _future = ApiService.getContacts();
  }

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  bool get _canSave => !_saving && _title.text.trim().isNotEmpty && _selected.isNotEmpty;

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      final chat = await ApiService.createGroup(_title.text.trim(), _selected.toList());
      if (!mounted) return;
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(
          builder: (_) => ChatRoomScreen(
            chatId: chat.id,
            title: chat.title,
            avatarSeed: chat.id,
            isGroup: true,
          ),
        ),
      );
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Grup baru')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
            child: TextField(
              controller: _title,
              maxLength: 100,
              textCapitalization: TextCapitalization.words,
              onChanged: (_) => setState(() {}), // tombol Buat aktif/nonaktif
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.group),
                labelText: 'Nama grup',
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
          ),
          if (_saving) const LinearProgressIndicator(),
          Expanded(
            child: FutureBuilder<List<ChatUser>>(
              future: _future,
              builder: (context, snapshot) {
                if (snapshot.connectionState == ConnectionState.waiting) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (snapshot.hasError) return Center(child: Text(snapshot.error.toString()));
                final users = snapshot.data!;
                return ListView.builder(
                  itemCount: users.length,
                  itemBuilder: (_, i) {
                    final u = users[i];
                    return CheckboxListTile(
                      secondary: ChatAvatar(name: u.displayName, seed: u.id),
                      title: Text(u.displayName),
                      subtitle: Text(u.prodi ?? u.email),
                      value: _selected.contains(u.id),
                      onChanged: (checked) => setState(() {
                        checked == true ? _selected.add(u.id) : _selected.remove(u.id);
                      }),
                    );
                  },
                );
              },
            ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: _canSave ? _save : null,
                  child: Text('Buat grup (${_selected.length} anggota dipilih)'),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
