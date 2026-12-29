import 'dart:async';
import 'dart:math';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:login_firebase/api/api_service.dart';
import 'package:login_firebase/models/chat.dart';
import 'package:login_firebase/realtime_service.dart';
import 'package:login_firebase/utils/chat_format.dart';
import 'package:login_firebase/widgets/chat_background.dart';
import 'package:login_firebase/widgets/chat_widgets.dart';
import 'package:url_launcher/url_launcher.dart';

/// [Materi 10] Ruang chat (seperti layar percakapan WhatsApp).
///
/// Pesan baru didapat dengan DUA cara:
///   1. EVENT   — WebSocket ([Latihan F]) atau FCM "mencolek" aplikasi → ambil pesan baru
///   2. POLLING — cadangan: GET .../messages?after_id=... setiap 5 detik,
///                atau 30 detik jika WebSocket tersambung
class ChatRoomScreen extends StatefulWidget {
  final int chatId;
  final String title;
  final int avatarSeed;
  final bool isGroup; // [Latihan D]

  const ChatRoomScreen({
    super.key,
    required this.chatId,
    required this.title,
    this.avatarSeed = 0,
    this.isGroup = false,
  });

  /// Chat yang sedang dibuka di layar. NotificationService memakai ini
  /// agar TIDAK memunculkan notifikasi untuk chat yang sedang dilihat.
  static int? activeChatId;

  @override
  State<ChatRoomScreen> createState() => _ChatRoomScreenState();
}

class _ChatRoomScreenState extends State<ChatRoomScreen> with WidgetsBindingObserver {
  static const _pollInterval = Duration(seconds: 5);

  final _input = TextEditingController();
  final _scroll = ScrollController();
  final _random = Random();

  /// Urut dari yang LAMA ke yang BARU
  final List<ChatMessage> _messages = [];
  int _deliveredUpTo = 0;
  int _readUpTo = 0;
  bool _hasMore = false;

  /// Lawan bicara: nama, HP, status online (dari server, diperbarui setiap polling)
  ChatUser? _peer;

  /// [Latihan D] Anggota grup (kosong untuk chat private)
  List<ChatUser> _members = [];

  bool _loading = true;
  String? _error;
  bool _fetching = false;
  bool _fetchAgain = false; // ada event masuk saat sedang mengambil data
  bool _loadingOlder = false;

  Timer? _pollTimer;
  StreamSubscription? _pushSub;

  // [Latihan C] "sedang mengetik..."
  static const _typingSendGap = Duration(seconds: 2); // kirim status mengetik maks. 1x / 2 detik
  static const _typingShowFor = Duration(seconds: 3); // teks hilang 3 detik setelah colekan terakhir
  DateTime? _lastTypingSent;
  String? _typingName; // nama yang sedang mengetik, null = tidak ada
  Timer? _peerTypingTimer;

  @override
  void initState() {
    super.initState();
    ChatRoomScreen.activeChatId = widget.chatId;
    WidgetsBinding.instance.addObserver(this);
    _scroll.addListener(_onScroll);
    _pushSub = RealtimeService.events.listen((data) {
      // ready = WebSocket baru tersambung, presence = ada yang baru online
      final umum = data['type'] == 'ready' || data['type'] == 'presence';
      // chat_id berupa teks (FCM) atau angka (WebSocket) → samakan jadi teks
      if (!umum && '${data['chat_id']}' != '${widget.chatId}') return;
      switch (data['type']) {
        case 'typing': // [Latihan C]
          _showPeerTyping('${data['user_name'] ?? widget.title}');
        case 'chat_deleted': // [Latihan B]
          _applyDeleted(int.tryParse('${data['message_id']}'));
        default: // chat, chat_read, chat_delivered, ready, presence
          _fetchNew();
      }
    });
    _loadInitial();
  }

  @override
  void dispose() {
    if (ChatRoomScreen.activeChatId == widget.chatId) ChatRoomScreen.activeChatId = null;
    WidgetsBinding.instance.removeObserver(this);
    _pollTimer?.cancel();
    _pushSub?.cancel();
    _peerTypingTimer?.cancel();
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  /// Hentikan polling saat aplikasi ke background (hemat baterai & kuota),
  /// lanjutkan lagi saat aplikasi dibuka kembali.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      ChatRoomScreen.activeChatId = widget.chatId;
      _fetchNew();
      _startPolling();
    } else if (state == AppLifecycleState.paused) {
      ChatRoomScreen.activeChatId = null; // di background → notifikasi boleh muncul
      _pollTimer?.cancel();
    }
  }

  void _startPolling() {
    _pollTimer?.cancel();
    _pollTimer = Timer.periodic(_pollInterval, (t) {
      // [Latihan F] WebSocket tersambung → cukup 1 dari 6 kali (30 detik)
      if (!RealtimeService.isConnected || t.tick % 6 == 0) _fetchNew();
    });
  }

  // ------------------------------------------------------------ DATA

  /// Pertama kali dibuka: ambil 30 pesan terbaru.
  Future<void> _loadInitial() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await _waitForLogin();
      final page = await ApiService.getMessages(widget.chatId);
      if (!mounted) return;
      setState(() {
        _messages
          ..clear()
          ..addAll(page.messages);
        _deliveredUpTo = page.deliveredUpTo;
        _readUpTo = page.readUpTo;
        _hasMore = page.hasMore;
        _peer = page.peer ?? _peer;
        _members = page.members;
        _loading = false;
      });
      _markRead();
      _startPolling();
    } on ApiException catch (e) {
      if (mounted) {
        setState(() {
          _error = e.message;
          _loading = false;
        });
      }
    }
  }

  /// Dibuka dari notifikasi saat aplikasi MATI → sesi login mungkin belum siap.
  Future<void> _waitForLogin() async {
    if (FirebaseAuth.instance.currentUser != null) return;
    await FirebaseAuth.instance
        .authStateChanges()
        .firstWhere((user) => user != null)
        .timeout(const Duration(seconds: 5), onTimeout: () => null);
  }

  /// ID pesan terakhir yang sudah ada di server (pesan "sedang dikirim" belum punya id).
  int get _lastServerId {
    for (final m in _messages.reversed) {
      if (m.id != null) return m.id!;
    }
    return 0;
  }

  /// Ambil pesan BARU saja (setelah id terakhir) + perbarui status centang.
  Future<void> _fetchNew() async {
    if (_loading || !mounted) return;
    if (_fetching) {
      _fetchAgain = true; // jangan sampai event ini terlewat
      return;
    }
    _fetching = true;
    try {
      final page = await ApiService.getMessages(widget.chatId, afterId: _lastServerId);
      if (!mounted) return;
      var adaPesanMasuk = false;
      setState(() {
        for (final m in page.messages) {
          if (_mergeFromServer(m) && !m.isMine) adaPesanMasuk = true;
        }
        if (adaPesanMasuk) _typingName = null; // [Latihan C] pesannya sudah terkirim
        _deliveredUpTo = page.deliveredUpTo;
        _readUpTo = page.readUpTo;
        _peer = page.peer ?? _peer; // status Online ikut diperbarui
        _members = page.members;
      });
      if (adaPesanMasuk) _markRead();
    } on ApiException catch (e) {
      debugPrint('[CHAT] Gagal mengambil pesan baru: $e');
    } finally {
      _fetching = false;
    }
    if (_fetchAgain) {
      _fetchAgain = false;
      await _fetchNew();
    }
  }

  /// Masukkan pesan dari server ke daftar. Jika pesan itu adalah pesan kita
  /// yang masih "sedang dikirim" (client_id sama), GANTI — jangan dobel.
  /// Mengembalikan true jika pesan benar-benar baru.
  bool _mergeFromServer(ChatMessage m) {
    if (_messages.any((x) => x.id == m.id)) return false;
    final i = _messages.indexWhere((x) => x.id == null && x.clientId != null && x.clientId == m.clientId);
    if (i >= 0) {
      _messages[i] = m;
      return false;
    }
    _messages.add(m);
    return true;
  }

  /// Scroll ke atas → muat pesan yang lebih lama.
  void _onScroll() {
    // ListView dibalik (reverse), jadi "atas" = maxScrollExtent
    if (_scroll.position.pixels > _scroll.position.maxScrollExtent - 200) _loadOlder();
  }

  Future<void> _loadOlder() async {
    if (!_hasMore || _loadingOlder || _messages.isEmpty || _messages.first.id == null) return;
    setState(() => _loadingOlder = true);
    try {
      final page = await ApiService.getMessages(widget.chatId, beforeId: _messages.first.id);
      if (!mounted) return;
      setState(() {
        _messages.insertAll(0, page.messages);
        _hasMore = page.hasMore;
      });
    } on ApiException catch (e) {
      debugPrint('[CHAT] Gagal memuat pesan lama: $e');
    } finally {
      if (mounted) setState(() => _loadingOlder = false);
    }
  }

  Future<void> _markRead() async {
    try {
      await ApiService.markChatRead(widget.chatId);
    } on ApiException catch (e) {
      debugPrint('[CHAT] Gagal menandai dibaca: $e');
    }
  }

  // ------------------------------------------------------------ KIRIM

  String _newClientId() =>
      '${DateTime.now().microsecondsSinceEpoch}-${_random.nextInt(1 << 32)}';

  Future<void> _send() async {
    final text = _input.text.trim();
    if (text.isEmpty) return;
    _input.clear();

    // 1. Tampilkan dulu (status 🕓) — tidak perlu menunggu server
    final pending = ChatMessage.pending(
      conversationId: widget.chatId,
      body: text,
      clientId: _newClientId(),
    );
    setState(() => _messages.add(pending));
    _scrollToBottom();
    await _deliver(pending);
  }

  /// 2. Kirim ke server. Berhasil → ganti dengan versi server. Gagal → status ⚠️.
  Future<void> _deliver(ChatMessage pending) async {
    try {
      final image = pending.localImage;
      final saved = image == null
          ? await ApiService.sendMessage(widget.chatId, pending.body, pending.clientId!)
          : await ApiService.sendImage(widget.chatId, image, // [Latihan E]
              clientId: pending.clientId!, caption: pending.body);
      if (!mounted) return;
      setState(() {
        final i = _messages.indexWhere((m) => m.clientId == pending.clientId && m.id == null);
        if (i >= 0) {
          _messages[i] = saved;
        } else {
          _mergeFromServer(saved); // sudah keburu masuk lewat polling
        }
      });
    } on ApiException catch (e) {
      debugPrint('[CHAT] Gagal mengirim: $e');
      if (!mounted) return;
      setState(() {
        final i = _messages.indexWhere((m) => m.clientId == pending.clientId && m.id == null);
        if (i >= 0) _messages[i] = pending.copyWith(localStatus: MessageStatus.failed);
      });
    }
  }

  // ------------------------------------------------------------ [Latihan E] GAMBAR

  /// Pilih sumber → pilih foto → pratinjau + keterangan → kirim.
  Future<void> _pickImage() async {
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: const Text('Galeri'),
              onTap: () => Navigator.pop(ctx, ImageSource.gallery),
            ),
            ListTile(
              leading: const Icon(Icons.photo_camera_outlined),
              title: const Text('Kamera'),
              onTap: () => Navigator.pop(ctx, ImageSource.camera),
            ),
          ],
        ),
      ),
    );
    if (source == null) return;

    final Uint8List bytes;
    try {
      // Diperkecil dulu di HP → upload cepat & hemat kuota
      final file = await ImagePicker().pickImage(source: source, maxWidth: 1280, maxHeight: 1280, imageQuality: 80);
      if (file == null) return; // batal memilih
      bytes = await file.readAsBytes();
    } catch (e) {
      debugPrint('[CHAT] Gagal mengambil gambar: $e');
      _snack('Tidak bisa mengambil gambar');
      return;
    }
    if (!mounted) return;

    var caption = '';
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Kirim foto?'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 260),
                child: Image.memory(bytes, fit: BoxFit.contain),
              ),
              TextField(
                maxLength: 2000,
                buildCounter: buildSisaKarakter,
                onChanged: (text) => caption = text,
                decoration: const InputDecoration(hintText: 'Tambah keterangan (opsional)'),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Batal')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Kirim')),
        ],
      ),
    );
    if (yes != true || !mounted) return;

    final pending = ChatMessage.pending(
      conversationId: widget.chatId,
      body: caption.trim(),
      clientId: _newClientId(),
      localImage: bytes,
    );
    setState(() => _messages.add(pending));
    _scrollToBottom();
    await _deliver(pending);
  }

  /// Kirim ulang pesan gagal dengan client_id YANG SAMA → server tidak membuat dobel.
  void _retry(ChatMessage failed) {
    final again = failed.copyWith(localStatus: MessageStatus.sending);
    setState(() {
      final i = _messages.indexOf(failed);
      if (i >= 0) _messages[i] = again;
    });
    _deliver(again);
  }

  // ------------------------------------------------------------ [Latihan B] HAPUS PESAN

  /// Tekan lama gelembung → dialog konfirmasi → DELETE ke server.
  Future<void> _confirmDelete(ChatMessage m) async {
    if (!m.canDelete(DateTime.now())) {
      _snack('Pesan hanya bisa dihapus maksimal 1 jam setelah dikirim');
      return;
    }
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Hapus pesan?'),
        content: const Text('Pesan akan diganti menjadi "Pesan ini telah dihapus" untuk semua anggota chat.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Batal')),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Hapus', style: TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );
    if (yes != true) return;
    try {
      final deleted = await ApiService.deleteMessage(widget.chatId, m.id!);
      if (!mounted) return;
      setState(() {
        final i = _messages.indexWhere((x) => x.id == deleted.id);
        if (i >= 0) _messages[i] = deleted;
      });
    } on ApiException catch (e) {
      _snack(e.message);
    }
  }

  /// Push chat_deleted dari server: lawan bicara menghapus pesannya.
  void _applyDeleted(int? messageId) {
    if (messageId == null || !mounted) return;
    setState(() {
      final i = _messages.indexWhere((x) => x.id == messageId);
      if (i >= 0) _messages[i] = _messages[i].asDeleted();
    });
  }

  // ------------------------------------------------------------ [Latihan C] MENGETIK

  /// Dipanggil setiap isi kolom pesan berubah. Supaya tidak membanjiri server,
  /// status mengetik dikirim paling sering 1x per [_typingSendGap].
  void _onTextChanged(String text) {
    if (text.trim().isEmpty) return;
    final now = DateTime.now();
    if (_lastTypingSent != null && now.difference(_lastTypingSent!) < _typingSendGap) return;
    _lastTypingSent = now;
    ApiService.sendTyping(widget.chatId).catchError((Object e) {
      debugPrint('[CHAT] Gagal mengirim status mengetik: $e');
    });
  }

  /// Push "typing" dari lawan bicara → tampilkan teks, sembunyikan lagi setelah 3 detik.
  void _showPeerTyping(String name) {
    if (!mounted) return;
    setState(() => _typingName = name);
    _peerTypingTimer?.cancel();
    _peerTypingTimer = Timer(_typingShowFor, () {
      if (mounted) setState(() => _typingName = null);
    });
  }

  // ------------------------------------------------------------ KONTAK

  /// Buka aplikasi Telepon dengan nomor lawan bicara (tidak langsung menelepon).
  Future<void> _call() async {
    final phone = _peer?.phone;
    if (phone == null || phone.isEmpty) {
      _snack('Nomor HP ${widget.title} belum diisi di profilnya');
      return;
    }
    final ok = await launchUrl(Uri(scheme: 'tel', path: phone));
    if (!ok) _snack('Tidak bisa membuka aplikasi Telepon');
  }

  void _snack(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  /// Lembar info kontak (menu ⋮ → Info kontak)
  void _showContact() {
    final p = _peer;
    showModalBottomSheet(
      context: context,
      showDragHandle: true,
      builder: (_) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ChatAvatar(name: widget.title, seed: widget.avatarSeed, radius: 40, isGroup: widget.isGroup),
            const SizedBox(height: 8),
            Text(widget.title, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w600)),
            if (widget.isGroup)
              Text('${_members.length} anggota', style: const TextStyle(color: Colors.black54))
            else if (_statusText != null)
              Text(_statusText!, style: const TextStyle(color: Colors.black54)),
            const SizedBox(height: 8),
            // [Latihan D] daftar anggota grup
            if (widget.isGroup)
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (final m in _members)
                      ListTile(
                        leading: ChatAvatar(name: m.displayName, seed: m.id, radius: 18),
                        title: Text(m.displayName),
                        subtitle: Text(m.isOnline ? 'Online' : m.email),
                      ),
                  ],
                ),
              ),
            if (p != null) ...[
              ListTile(leading: const Icon(Icons.email_outlined), title: Text(p.email)),
              if (p.nim != null) ListTile(leading: const Icon(Icons.badge_outlined), title: Text(p.nim!)),
              if (p.prodi != null) ListTile(leading: const Icon(Icons.school_outlined), title: Text(p.prodi!)),
              ListTile(
                leading: const Icon(Icons.phone_outlined),
                title: Text(p.phone ?? 'Nomor HP belum diisi'),
                onTap: p.phone == null ? null : _call,
              ),
            ],
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  /// Grup: nama anggota. Private: "Online" / "terakhir dilihat ..." / null
  String? get _statusText {
    if (widget.isGroup) {
      return _members.isEmpty ? null : _members.map((m) => m.displayName).join(', ');
    }
    if (_peer == null) return null;
    return formatStatusOnline(isOnline: _peer!.isOnline, lastSeenAt: _peer!.lastSeenAt);
  }

  void _scrollToBottom() {
    if (_scroll.hasClients) {
      _scroll.animateTo(0, duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
    }
  }

  // ------------------------------------------------------------ TAMPILAN

  @override
  Widget build(BuildContext context) {
    // [Latihan C] "sedang mengetik..." menggantikan status Online
    // (di grup disebut siapa yang mengetik)
    final status = _typingName == null
        ? _statusText
        : widget.isGroup
            ? '$_typingName sedang mengetik...'
            : 'sedang mengetik...';
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        // Ketuk nama → info kontak (seperti WhatsApp)
        title: InkWell(
          onTap: _showContact,
          child: Row(
            children: [
              ChatAvatar(name: widget.title, seed: widget.avatarSeed, radius: 18, isGroup: widget.isGroup),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(widget.title, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 18)),
                    if (status != null)
                      Text(status,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 13, color: Colors.white70)),
                  ],
                ),
              ),
            ],
          ),
        ),
        actions: [
          if (!widget.isGroup) IconButton(tooltip: 'Telepon', icon: const Icon(Icons.call), onPressed: _call),
          PopupMenuButton<String>(
            onSelected: (value) => value == 'info' ? _showContact() : _loadInitial(),
            itemBuilder: (_) => [
              PopupMenuItem(value: 'info', child: Text(widget.isGroup ? 'Info grup' : 'Info kontak')),
              const PopupMenuItem(value: 'reload', child: Text('Muat ulang')),
            ],
          ),
        ],
      ),
      body: ChatBackground(
        child: Column(
          children: [
            Expanded(child: _buildMessages()),
            _buildInput(),
          ],
        ),
      ),
    );
  }

  Widget _buildMessages() {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(_error!, textAlign: TextAlign.center),
              const SizedBox(height: 12),
              ElevatedButton(onPressed: _loadInitial, child: const Text('Coba lagi')),
            ],
          ),
        ),
      );
    }
    if (_messages.isEmpty) {
      return const Center(
        child: Text('Belum ada pesan.\nSapa duluan! 👋', textAlign: TextAlign.center),
      );
    }

    // Susun baris: pemisah tanggal + gelembung, lalu dibalik
    // (ListView reverse: true → pesan terbaru menempel di bawah, seperti WhatsApp)
    final rows = <Widget>[];
    for (var i = 0; i < _messages.length; i++) {
      final m = _messages[i];
      final hariBaru = i == 0 || !hariSama(_messages[i - 1].createdAt, m.createdAt);
      if (hariBaru) rows.add(DateChip(date: m.createdAt));
      // Awal rangkaian: pengirim berbeda dari pesan sebelumnya
      final awal = hariBaru ||
          _messages[i - 1].isMine != m.isMine ||
          (!m.isMine && _messages[i - 1].senderId != m.senderId);
      rows.add(MessageBubble(
        message: m,
        status: m.isMine ? m.statusWith(deliveredUpTo: _deliveredUpTo, readUpTo: _readUpTo) : null,
        onRetry: () => _retry(m),
        onLongPress: m.canDelete(DateTime.now()) ? () => _confirmDelete(m) : null, // [Latihan B]
        // Ekor hanya di pesan pertama dari rangkaian pengirim yang sama
        showTail: awal,
        senderName: widget.isGroup && !m.isMine && awal ? m.senderName ?? 'Anggota' : null, // [Latihan D]
      ));
    }
    if (_loadingOlder) {
      rows.insert(0, const Padding(
        padding: EdgeInsets.all(8),
        child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
      ));
    }
    final reversed = rows.reversed.toList();

    return ListView.builder(
      controller: _scroll,
      reverse: true,
      padding: const EdgeInsets.symmetric(vertical: 8),
      itemCount: reversed.length,
      itemBuilder: (_, i) => reversed[i],
    );
  }

  Widget _buildInput() {
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(6, 4, 6, 6),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(
              child: Container(
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(24),
                  boxShadow: const [BoxShadow(color: Colors.black12, blurRadius: 1, offset: Offset(0, 1))],
                ),
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: TextField(
                  controller: _input,
                  textAlignVertical: TextAlignVertical.center,
                  minLines: 1,
                  maxLines: 5,
                  maxLength: 2000,
                  textCapitalization: TextCapitalization.sentences,
                  onChanged: _onTextChanged, // [Latihan C]
                  decoration: InputDecoration(
                    hintText: 'Ketik pesan',
                    border: InputBorder.none,
                    suffixIcon: IconButton(
                      tooltip: 'Kirim foto', // [Latihan E]
                      icon: const Icon(Icons.photo_camera_outlined, color: Colors.black54),
                      onPressed: _pickImage,
                    ),
                  ),
                  // [Latihan A] sisa karakter tampil hanya jika tinggal < 100
                  buildCounter: buildSisaKarakter,
                ),
              ),
            ),
            const SizedBox(width: 6),
            SizedBox(
              width: 48,
              height: 48,
              child: FloatingActionButton(
                heroTag: 'send',
                shape: const CircleBorder(),
                backgroundColor: ChatColors.primary,
                foregroundColor: Colors.white,
                elevation: 1,
                onPressed: _send,
                child: const Icon(Icons.send),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
