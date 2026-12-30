import 'dart:async';
import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:login_firebase/api/api_config.dart';
import 'package:login_firebase/models/app_notification.dart';
import 'package:login_firebase/models/chat.dart';
import 'package:login_firebase/models/run.dart';
import 'package:login_firebase/models/user_profile.dart';

/// Error dari API, berisi pesan yang siap ditampilkan ke user.
class ApiException implements Exception {
  final String message;
  final int? statusCode;

  /// Error per field dari server (status 422), contoh: {"nim": "NIM sudah terdaftar"}
  final Map<String, String> fieldErrors;

  ApiException(this.message, {this.statusCode, this.fieldErrors = const {}});

  @override
  String toString() => message;
}

/// Semua komunikasi aplikasi dengan backend ada di sini.
/// Halaman (screen) TIDAK memanggil http langsung, cukup memanggil ApiService.
class ApiService {
  ApiService._();

  // ================================================================
  //  BAGIAN 1 — "Mesin" request: header, kirim, baca JSON, cek error
  // ================================================================

  /// Header untuk setiap request.
  /// Firebase ID token dikirim sebagai Bearer token → backend tahu siapa kita.
  static Future<Map<String, String>> _headers() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      throw ApiException('Anda belum login', statusCode: 401);
    }
    // getIdToken() otomatis memperbarui token jika sudah kedaluwarsa (berlaku 1 jam)
    final String? idToken;
    try {
      idToken = await user.getIdToken();
    } on FirebaseAuthException catch (e) {
      // [Latihan 6] Token kedaluwarsa saat offline → Firebase tidak bisa dihubungi
      throw ApiException('Tidak bisa memperbarui sesi login: ${e.message ?? e.code}');
    }
    return {
      'Authorization': 'Bearer $idToken',
      'Content-Type': 'application/json',
      'Accept': 'application/json',
    };
  }

  /// Kirim request lalu kembalikan JSON respons (Map).
  /// Melempar [ApiException] jika gagal.
  static Future<Map<String, dynamic>> _send(
    String method,
    String path, {
    Map<String, dynamic>? body,
  }) async {
    final url = Uri.parse('${ApiConfig.baseUrl}$path');
    final headers = await _headers();
    final encoded = body == null ? null : jsonEncode(body);

    http.Response response;
    try {
      final Future<http.Response> request = switch (method) {
        'GET' => http.get(url, headers: headers),
        'POST' => http.post(url, headers: headers, body: encoded),
        'PUT' => http.put(url, headers: headers, body: encoded),
        'PATCH' => http.patch(url, headers: headers, body: encoded),
        'DELETE' => http.delete(url, headers: headers, body: encoded),
        _ => throw ArgumentError('Method tidak dikenal: $method'),
      };
      response = await request.timeout(ApiConfig.timeout);
    } on TimeoutException {
      throw ApiException('Server tidak merespons. Coba lagi nanti.');
    } on http.ClientException catch (e) {
      // Server mati, IP salah, beda jaringan WiFi, dsb.
      throw ApiException(
        'Tidak bisa terhubung ke server (${ApiConfig.baseUrl}).\n${e.message}',
      );
    }

    return _parse(method, path, response);
  }

  /// Baca JSON respons + cek error (dipakai request biasa & upload gambar).
  static Map<String, dynamic> _parse(String method, String path, http.Response response) {
    debugPrint('[API] $method $path → ${response.statusCode}');

    Map<String, dynamic> json;
    try {
      json = jsonDecode(response.body) as Map<String, dynamic>;
    } on FormatException {
      throw ApiException(
        'Respons server bukan JSON (status ${response.statusCode})',
        statusCode: response.statusCode,
      );
    }

    if (json['success'] != true) {
      final errors = (json['errors'] as Map?)?.map(
            (key, value) => MapEntry(key.toString(), value.toString()),
          ) ??
          {};
      throw ApiException(
        json['message']?.toString() ?? 'Terjadi kesalahan',
        statusCode: response.statusCode,
        fieldErrors: errors,
      );
    }
    return json;
  }

  // ================================================================
  //  BAGIAN 2 — Endpoint: satu fungsi untuk satu endpoint
  // ================================================================

  /// POST /api/me/login — catat login & ambil profil dari MySQL.
  static Future<UserProfile> login() async {
    final json = await _send('POST', '/me/login');
    return UserProfile.fromJson(json['data'] as Map<String, dynamic>);
  }

  /// GET /api/me — profil user yang sedang login.
  static Future<UserProfile> getProfile() async {
    final json = await _send('GET', '/me');
    return UserProfile.fromJson(json['data'] as Map<String, dynamic>);
  }

  /// PUT /api/me — ubah profil.
  static Future<UserProfile> updateProfile({
    required String name,
    required String nim,
    required String prodi,
    int? angkatan,
    String? phone,
  }) async {
    final json = await _send('PUT', '/me', body: {
      'name': name,
      'nim': nim,
      'prodi': prodi,
      'angkatan': angkatan,
      'phone': phone,
    });
    return UserProfile.fromJson(json['data'] as Map<String, dynamic>);
  }

  /// POST /api/me/devices — daftarkan FCM token HP ini.
  static Future<void> registerDevice(String fcmToken) async {
    await _send('POST', '/me/devices', body: {
      'fcm_token': fcmToken,
      'platform': defaultTargetPlatform.name, // "android" / "iOS"
    });
  }

  /// DELETE /api/me/devices/{token} — dipanggil saat logout.
  static Future<void> unregisterDevice(String fcmToken) async {
    await _send('DELETE', '/me/devices/${Uri.encodeComponent(fcmToken)}');
  }

  /// GET /api/me/notifications — kotak masuk.
  static Future<NotificationPage> getNotifications({bool unreadOnly = false}) async {
    final query = unreadOnly ? '?unread=1' : '';
    final json = await _send('GET', '/me/notifications$query');
    final list = (json['data'] as List)
        .map((item) => AppNotification.fromJson(item as Map<String, dynamic>))
        .toList();
    return NotificationPage(items: list, unreadCount: json['unread_count'] as int);
  }

  /// PATCH /api/me/notifications/{id}/read
  static Future<void> markAsRead(int notificationId) async {
    await _send('PATCH', '/me/notifications/$notificationId/read');
  }

  /// PATCH /api/me/notifications/read-all
  static Future<void> markAllAsRead() async {
    await _send('PATCH', '/me/notifications/read-all');
  }

  /// [Latihan B] DELETE /api/me/notifications/{id}
  static Future<void> deleteNotification(int id) async {
    await _send('DELETE', '/me/notifications/$id');
  }

  /// [Latihan C] GET /api/prodi-list — tidak butuh token,
  /// jadi memakai http.get langsung (tanpa header Authorization).
  static Future<List<String>> getProdiList() async {
    final url = Uri.parse('${ApiConfig.baseUrl}/prodi-list');
    final response = await http.get(url).timeout(ApiConfig.timeout);
    final json = jsonDecode(response.body) as Map<String, dynamic>;
    return (json['data'] as List).map((e) => e.toString()).toList();
  }

  // ================================================================
  //  BAGIAN 3 — [Materi 10] Chat
  // ================================================================

  /// GET /api/me/contacts?search= — user yang bisa diajak chat.
  static Future<List<ChatUser>> getContacts({String search = ''}) async {
    final query = search.isEmpty ? '' : '?search=${Uri.encodeQueryComponent(search)}';
    final json = await _send('GET', '/me/contacts$query');
    return (json['data'] as List)
        .map((item) => ChatUser.fromJson(item as Map<String, dynamic>))
        .toList();
  }

  /// GET /api/me/chats — daftar percakapan + total belum dibaca.
  static Future<ChatList> getChats() async {
    final json = await _send('GET', '/me/chats');
    final items = (json['data'] as List)
        .map((item) => Conversation.fromJson(item as Map<String, dynamic>))
        .toList();
    return ChatList(items: items, totalUnread: json['total_unread'] as int? ?? 0);
  }

  /// POST /api/me/chats — buka chat dengan user lain (dibuat jika belum ada).
  static Future<Conversation> openChat(int userId) async {
    final json = await _send('POST', '/me/chats', body: {'user_id': userId});
    return Conversation.fromJson(json['data'] as Map<String, dynamic>);
  }

  /// GET /api/me/chats/{id}/messages
  ///   afterId  → hanya pesan BARU setelah id ini (polling)
  ///   beforeId → pesan LAMA sebelum id ini (scroll ke atas)
  static Future<MessagePage> getMessages(int chatId, {int? afterId, int? beforeId}) async {
    final params = <String>[
      if (afterId != null) 'after_id=$afterId',
      if (beforeId != null) 'before_id=$beforeId',
    ];
    final query = params.isEmpty ? '' : '?${params.join('&')}';
    final json = await _send('GET', '/me/chats/$chatId/messages$query');
    return MessagePage(
      messages: (json['data'] as List)
          .map((item) => ChatMessage.fromJson(item as Map<String, dynamic>))
          .toList(),
      deliveredUpTo: json['delivered_up_to'] as int? ?? 0,
      readUpTo: json['read_up_to'] as int? ?? 0,
      hasMore: json['has_more'] as bool? ?? false,
      peer: json['peer'] == null
          ? null
          : ChatUser.fromJson(json['peer'] as Map<String, dynamic>),
      isGroup: json['type'] == 'group',
      members: ((json['members'] as List?) ?? [])
          .map((item) => ChatUser.fromJson(item as Map<String, dynamic>))
          .toList(),
    );
  }

  /// POST /api/me/chats/{id}/messages — kirim pesan.
  /// clientId yang sama boleh dikirim ulang: server tidak akan membuat pesan dobel.
  static Future<ChatMessage> sendMessage(int chatId, String body, String clientId) async {
    final json = await _send('POST', '/me/chats/$chatId/messages',
        body: {'body': body, 'client_id': clientId});
    return ChatMessage.fromJson(json['data'] as Map<String, dynamic>);
  }

  /// PATCH /api/me/chats/{id}/read — semua pesan di chat ini sudah dibaca.
  static Future<void> markChatRead(int chatId) async {
    await _send('PATCH', '/me/chats/$chatId/read');
  }

  /// [Latihan B] DELETE /api/me/chats/{id}/messages/{message_id}
  /// Mengembalikan pesan versi server (isi "Pesan ini telah dihapus").
  static Future<ChatMessage> deleteMessage(int chatId, int messageId) async {
    final json = await _send('DELETE', '/me/chats/$chatId/messages/$messageId');
    return ChatMessage.fromJson(json['data'] as Map<String, dynamic>);
  }

  /// [Latihan C] POST /api/me/chats/{id}/typing — "saya sedang mengetik".
  static Future<void> sendTyping(int chatId) async {
    await _send('POST', '/me/chats/$chatId/typing');
  }

  /// [Latihan D] POST /api/me/groups — buat grup (kita otomatis menjadi anggota).
  static Future<Conversation> createGroup(String title, List<int> userIds) async {
    final json = await _send('POST', '/me/groups', body: {'title': title, 'user_ids': userIds});
    return Conversation.fromJson(json['data'] as Map<String, dynamic>);
  }

  /// [Latihan E] POST /api/me/chats/{id}/images — kirim gambar (multipart/form-data).
  static Future<ChatMessage> sendImage(
    int chatId,
    Uint8List bytes, {
    required String clientId,
    String caption = '',
  }) async {
    final path = '/me/chats/$chatId/images';
    final request = http.MultipartRequest('POST', Uri.parse('${ApiConfig.baseUrl}$path'))
      ..headers.addAll(await imageHeaders())
      ..fields['client_id'] = clientId
      ..fields['body'] = caption
      ..files.add(http.MultipartFile.fromBytes('image', bytes, filename: 'foto'));
    http.Response response;
    try {
      response = await request
          .send()
          .then(http.Response.fromStream)
          .timeout(const Duration(seconds: 60)); // upload lebih lama dari request biasa
    } on TimeoutException {
      throw ApiException('Server tidak merespons. Coba lagi nanti.');
    } on http.ClientException catch (e) {
      throw ApiException('Gagal mengirim gambar.\n${e.message}');
    }
    final json = _parse('POST', path, response);
    return ChatMessage.fromJson(json['data'] as Map<String, dynamic>);
  }

  /// [Latihan E] Header untuk Image.network: gambar chat hanya bisa dibuka anggota chat.
  static Future<Map<String, String>> imageHeaders() async {
    final headers = await _headers();
    return headers..remove('Content-Type'); // multipart memakai Content-Type sendiri
  }

  // ================================================================
  //  BAGIAN 4 — [Materi 12] Pelacak lari
  // ================================================================

  /// POST /api/me/runs — simpan satu lari (ringkasan + semua titik GPS).
  /// clientId yang sama boleh dikirim ulang: server tidak membuat data dobel.
  static Future<RunSummary> saveRun(NewRun run) => saveRunJson(run.toJson());

  /// Dipakai juga untuk lari tertunda yang disimpan sebagai JSON ([Latihan 6])
  static Future<RunSummary> saveRunJson(Map<String, dynamic> run) async {
    final json = await _send('POST', '/me/runs', body: run);
    return RunSummary.fromJson(json['data'] as Map<String, dynamic>);
  }

  /// GET /api/me/runs — riwayat lari saya + total.
  ///   beforeId → halaman berikutnya (lari yang lebih lama)
  static Future<RunHistoryPage> getRuns({int? beforeId, int limit = 20}) async {
    final query = '?limit=$limit${beforeId != null ? '&before_id=$beforeId' : ''}';
    final json = await _send('GET', '/me/runs$query');
    final records = json['records'] as Map<String, dynamic>?;
    return RunHistoryPage(
      items: (json['data'] as List)
          .map((item) => RunSummary.fromJson(item as Map<String, dynamic>))
          .toList(),
      hasMore: json['has_more'] as bool? ?? false,
      totals: RunTotals.fromJson(json['summary'] as Map<String, dynamic>?),
      fastestRunId: records?['fastest_run_id'] as int?,
      longestRunId: records?['longest_run_id'] as int?,
    );
  }

  /// [Latihan 4] GET /api/me/runs/stats — jarak per minggu, dari yang terlama.
  static Future<List<RunWeek>> getRunStats({int weeks = 4}) async {
    final tz = DateTime.now().timeZoneOffset.inMinutes; // WIB = 420
    final json = await _send('GET', '/me/runs/stats?weeks=$weeks&tz=$tz');
    return (json['data'] as List).map((w) => RunWeek.fromJson(w as Map<String, dynamic>)).toList();
  }

  /// GET /api/me/runs/{id} — detail + jalur lengkap.
  static Future<RunDetail> getRun(int runId) async {
    final json = await _send('GET', '/me/runs/$runId');
    return RunDetail.fromJson(json['data'] as Map<String, dynamic>);
  }

  /// DELETE /api/me/runs/{id}
  static Future<void> deleteRun(int runId) async {
    await _send('DELETE', '/me/runs/$runId');
  }
}
