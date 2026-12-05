import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';

class MikrotikService {
  MikrotikService({
    required this.host,
    this.port = 8728,
    required this.username,
    required this.password,
    this.defaultProfile = '2GB',
    this.defaultBytesLimit = 2000000000, // 2 جيجا (أساس 1000 ميجا/جيجا)
  });

  final String host;
  final int port;
  final String username;
  final String password;
  final String defaultProfile;
  final int defaultBytesLimit;

  Socket? _socket;
  final List<int> _buffer = [];

  bool get isConnected => _socket != null;

  /// توليد كارت مكون من 7 أرقام فقط بدون باسورد
  String generateSevenDigitCard() {
    final rand = Random.secure();
    final number = 1000000 + rand.nextInt(9000000);
    return number.toString();
  }

  /// الاتصال بالميكروتك والمصادقة (يدعم تحدي MD5 القديم والحديث)
  Future<void> connect({Duration timeout = const Duration(seconds: 6)}) async {
    await disconnect();

    final socket = await Socket.connect(host.trim(), port, timeout: timeout);
    _socket = socket;
    _buffer.clear();

    socket.listen(
      (Uint8List data) => _buffer.addAll(data),
      onError: (_) => _socket = null,
      onDone: () => _socket = null,
      cancelOnError: true,
    );

    final loginResp = await _sendSentence(['/login']);
    final retHex = loginResp
        .firstWhere((line) => line.startsWith('=ret='), orElse: () => '')
        .replaceFirst('=ret=', '')
        .trim();

    if (retHex.isNotEmpty) {
      final challengeBytes = _hexToBytes(retHex);
      final passBytes = utf8.encode(password);
      final md5Input = <int>[0, ...passBytes, ...challengeBytes];
      final digest = md5.convert(md5Input).toString();

      final authResp = await _sendSentence([
        '/login',
        '=name=$username',
        '=response=00$digest',
      ]);
      _ensureNoTrap(authResp);
    } else {
      final authResp = await _sendSentence([
        '/login',
        '=name=$username',
        '=password=$password',
      ]);
      _ensureNoTrap(authResp);
    }
  }

  Future<void> disconnect() async {
    _buffer.clear();
    if (_socket != null) {
      try {
        _socket!.destroy();
      } catch (_) {}
      _socket = null;
    }
  }

  /// إنشاء كارت هوت سبوت جديد (7 أرقام، باسورد فارغ، باقة 2 جيجا افتراضياً)
  Future> createHotspotCard({
    String? cardCode,
    String? profile,
    int? limitBytesTotal,
    String? comment,
  }) async {
    final code = (cardCode == null || cardCode.trim().isEmpty)
        ? generateSevenDigitCard()
        : cardCode.trim();

    final selectedProfile = (profile == null || profile.trim().isEmpty)
        ? defaultProfile
        : profile.trim();

    final bytesLimit = limitBytesTotal ?? defaultBytesLimit;

    final sentence = <String>[
      '/ip/hotspot/user/add',
      '=name=$code',
      '=password=',
      '=profile=$selectedProfile',
      '=limit-bytes-total=$bytesLimit',
      if (comment != null && comment.trim().isNotEmpty) '=comment=${comment.trim()}',
    ];

    final resp = await _sendSentence(sentence);
    _ensureNoTrap(resp);

    return {
      'username': code,
      'password': '',
      'profile': selectedProfile,
      'limit_bytes_total': bytesLimit.toString(),
    };
  }

  /// جلب مستخدمي الهوت سبوت
  Future<List>> getHotspotUsers() async {
    final resp = await _sendSentence(['/ip/hotspot/user/print']);
    _ensureNoTrap(resp);

    final List> users = [];
    Map<String, String>? current;

    for (final word in resp) {
      if (word == '!re') {
        if (current != null) users.add(current);
        current = {};
      } else if (word.startsWith('=') && current != null) {
        final withoutEq = word.substring(1);
        final eqIdx = withoutEq.indexOf('=');
        if (eqIdx > 0) {
          final key = withoutEq.substring(0, eqIdx);
          final val = withoutEq.substring(eqIdx + 1);
          current[key] = val;
        }
      }
    }
    if (current != null) users.add(current);
    return users;
  }

  /// تعطيل أو حذف مستخدم هوت سبوت حسب الـ id أو الاسم
  Future<void> disableUser(String idOrName) async {
    final resp = await _sendSentence([
      '/ip/hotspot/user/set',
      '=.id=$idOrName',
      '=disabled=yes',
    ]);
    _ensureNoTrap(resp);
  }

  Future<void> removeUser(String idOrName) async {
    final resp = await _sendSentence([
      '/ip/hotspot/user/remove',
      '=.id=$idOrName',
    ]);
    _ensureNoTrap(resp);
  }

  Future<List<String>> _sendSentence(List<String> words) async {
    if (_socket == null) {
      throw Exception('غير متصل بسيرفر الميكروتك');
    }

    final payload = <int>[];
    for (final w in words) {
      final bytes = utf8.encode(w);
      payload.addAll(_encodeLength(bytes.length));
      payload.addAll(bytes);
    }
    payload.add(0); // نهاية الجملة

    _buffer.clear();
    _socket!.add(payload);
    await _socket!.flush();

    return _readSentence();
  }

  Future<List<String>> _readSentence({
    Duration timeout = const Duration(seconds: 6),
  }) async {
    final deadline = DateTime.now().add(timeout);
    final List<String> words = [];

    while (DateTime.now().isBefore(deadline)) {
      while (_buffer.isNotEmpty) {
        final decoded = _tryDecodeWord(_buffer);
        if (decoded == null) break;

        final word = decoded.word;
        _buffer.removeRange(0, decoded.consumedBytes);

        if (word.isEmpty) {
          if (words.isNotEmpty) return words;
        } else {
          words.add(word);
          if (word == '!done' || word == '!fatal') {
            // قراءة الكلمة الفارغة الختامية إن وجدت
            if (_buffer.isNotEmpty && _buffer.first == 0) {
              _buffer.removeAt(0);
            }
            return words;
          }
        }
      }
      await Future.delayed(const Duration(milliseconds: 25));
    }

    if (words.isNotEmpty) return words;
    throw Exception('انتهت مهلة الرد من الميكروتك');
  }

  _DecodedWord? _tryDecodeWord(List<int> buf) {
    if (buf.isEmpty) return null;
    int idx = 0;
    int len = 0;

    final first = buf[idx++];
    if ((first & 0x80) == 0) {
      len = first;
    } else if ((first & 0xC0) == 0x80) {
      if (buf.length < idx + 1) return null;
      len = ((first & ~0xC0) << 8) + buf[idx++];
    } else if ((first & 0xE0) == 0xC0) {
      if (buf.length < idx + 2) return null;
      len = ((first & ~0xE0) << 16) + (buf[idx++] << 8) + buf[idx++];
    } else if ((first & 0xF0) == 0xE0) {
      if (buf.length < idx + 3) return null;
      len = ((first & ~0xF0) << 24) +
          (buf[idx++] << 16) +
          (buf[idx++] << 8) +
          buf[idx++];
    } else {
      if (buf.length < idx + 4) return null;
      len = (buf[idx++] << 24) +
          (buf[idx++] << 16) +
          (buf[idx++] << 8) +
          buf[idx++];
    }

    if (buf.length < idx + len) return null;
    final wordBytes = buf.sublist(idx, idx + len);
    return _DecodedWord(utf8.decode(wordBytes, allowMalformed: true), idx + len);
  }

  List<int> _encodeLength(int length) {
    if (length < 0x80) {
      return [length];
    } else if (length < 0x4000) {
      return [((length >> 8) & 0xFF) | 0x80, length & 0xFF];
    } else if (length < 0x200000) {
      return [
        ((length >> 16) & 0xFF) | 0xC0,
        (length >> 8) & 0xFF,
        length & 0xFF,
      ];
    } else if (length < 0x10000000) {
      return [
        ((length >> 24) & 0xFF) | 0xE0,
        (length >> 16) & 0xFF,
        (length >> 8) & 0xFF,
        length & 0xFF,
      ];
    } else {
      return [
        0xF0,
        (length >> 24) & 0xFF,
        (length >> 16) & 0xFF,
        (length >> 8) & 0xFF,
        length & 0xFF,
      ];
    }
  }

  List<int> _hexToBytes(String hex) {
    final clean = hex.replaceAll(RegExp(r'[^0-9a-fA-F]'), '');
    final out = <int>[];
    for (int i = 0; i + 1 < clean.length; i += 2) {
      out.add(int.parse(clean.substring(i, i + 2), radix: 16));
    }
    return out;
  }

  void _ensureNoTrap(List<String> resp) {
    for (final line in resp) {
      if (line.startsWith('=message=')) {
        throw Exception('خطأ من الميكروتك: ${line.replaceFirst('=message=', '')}');
      }
      if (line == '!trap' || line == '!fatal') {
        throw Exception('رفض الميكروتك تنفيذ الأمر');
      }
    }
  }
}

class _DecodedWord {
  _DecodedWord(this.word, this.consumedBytes);
  final String word;
  final int consumedBytes;
}
