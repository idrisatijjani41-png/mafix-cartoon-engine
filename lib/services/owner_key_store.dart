import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Keeps the MAFIX Owner Key in Android secure storage.
class OwnerKeyStore {
  static const FlutterSecureStorage _storage = FlutterSecureStorage();
  static const String _keyName = 'mafix_owner_key';

  Future<String?> read() async {
    final value = await _storage.read(key: _keyName);
    final key = value?.trim() ?? '';

    return key.isEmpty ? null : key;
  }

  Future<void> save(String key) async {
    final clean = key.trim();

    if (clean.isEmpty) {
      throw ArgumentError('Owner Key ba zai zama babu komai ba.');
    }

    await _storage.write(key: _keyName, value: clean);
  }

  Future<void> clear() => _storage.delete(key: _keyName);
}
