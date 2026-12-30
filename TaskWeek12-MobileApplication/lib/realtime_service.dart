import 'dart:async';
import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/widgets.dart';
import 'package:login_firebase/api/api_config.dart';
import 'package:login_firebase/notification_service.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

/// [Latihan F] Koneksi WebSocket ke backend: server memberi tahu SEKETIKA saat ada
/// pesan baru, dibaca, dihapus, atau "sedang mengetik".
///
/// - Tersambung selama user login DAN aplikasi terbuka di layar.
/// - Putus → mencoba lagi otomatis (jeda 1, 2, 4, ... maks. 30 detik).
/// - Event hanya "colekan" (tanpa isi pesan); layar mengambil datanya lewat API.
class RealtimeService with WidgetsBindingObserver {
  RealtimeService._();
  static final RealtimeService _instance = RealtimeService._();

  static final _events = StreamController<Map<String, dynamic>>.broadcast();

  /// Gabungan event WebSocket dan FCM foreground, jadi layar cukup mendengar satu stream.
  static Stream<Map<String, dynamic>> get events => _events.stream;

  static bool get isConnected => _instance._connected;

  WebSocketChannel? _channel;
  Timer? _retryTimer;
  int _attempt = 0;
  bool _connected = false;
  bool _foreground = true;

  /// Nomor sesi koneksi: hasil dari koneksi lama (sudah ditutup) diabaikan.
  int _session = 0;

  /// Dipanggil sekali dari main() setelah Firebase siap.
  static void start() {
    WidgetsBinding.instance.addObserver(_instance);
    NotificationService.onForegroundMessage.listen((m) => _events.add(m.data));
    // Login → sambung, logout/ganti akun → putus lalu sambung sebagai user baru
    FirebaseAuth.instance.authStateChanges().listen((_) => _instance._restart());
  }

  /// http://host:5000/api → ws://host:5000/api/me/ws   (https → wss)
  static Uri socketUri(String baseUrl) =>
      Uri.parse('${baseUrl.replaceFirst(RegExp('^http'), 'ws')}/me/ws');

  /// Jeda sebelum mencoba lagi: 1, 2, 4, 8, 16, 30, 30, ... detik
  static Duration retryDelay(int attempt) =>
      Duration(seconds: attempt >= 5 ? 30 : 1 << attempt);

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && !_foreground) {
      _foreground = true;
      _restart();
    } else if (state == AppLifecycleState.paused) {
      _foreground = false; // di background cukup FCM (hemat baterai)
      _close();
    }
  }

  void _restart() {
    _close();
    _attempt = 0;
    _connect();
  }

  void _close() {
    _session++;
    _connected = false;
    _retryTimer?.cancel();
    _channel?.sink.close();
    _channel = null;
  }

  Future<void> _connect() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null || !_foreground) return;
    final session = _session;
    try {
      final token = await user.getIdToken();
      if (session != _session) return;
      final channel = WebSocketChannel.connect(socketUri(ApiConfig.baseUrl));
      _channel = channel;
      await channel.ready.timeout(ApiConfig.timeout);
      if (session != _session) return;
      channel.sink.add(jsonEncode({'type': 'auth', 'token': token}));
      channel.stream.listen(
        (raw) => _onData(session, raw),
        onError: (Object e) => debugPrint('[WS] Error: $e'),
        onDone: () => _scheduleRetry(session),
      );
    } catch (e) {
      debugPrint('[WS] Gagal tersambung: $e');
      _scheduleRetry(session);
    }
  }

  void _onData(int session, dynamic raw) {
    if (session != _session) return;
    final event = jsonDecode(raw as String) as Map<String, dynamic>;
    if (event['type'] == 'ready') {
      debugPrint('[WS] Tersambung');
      _connected = true;
      _attempt = 0;
    }
    // "ready" ikut disiarkan: layar mengambil yang terlewat selama koneksi putus
    _events.add(event);
  }

  void _scheduleRetry(int session) {
    if (session != _session) return;
    _close();
    final delay = retryDelay(_attempt++);
    debugPrint('[WS] Terputus, coba lagi ${delay.inSeconds} detik');
    _retryTimer = Timer(delay, _connect);
  }
}
