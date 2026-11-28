import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:win32/win32.dart';

/// Windows DPAPI binds persisted download state to the current user.
class ProtectedStorage {
  static const _field = 'hanabi.dpapi.v1';
  static String encode(String plain) => Platform.isWindows
      ? jsonEncode({_field: base64Encode(_transform(utf8.encode(plain), true))})
      : plain;

  static String decode(String content) {
    if (!content.startsWith('{"$_field":')) return content;
    final wrapped = jsonDecode(content) as Map;
    return utf8
        .decode(_transform(base64Decode(wrapped[_field] as String), false));
  }

  static Future<void> migrate(File file) async {
    if (!Platform.isWindows || !await file.exists()) return;
    final prefix = '{"$_field":'.codeUnits;
    final handle = await file.open();
    try {
      final bytes = await handle.read(prefix.length);
      if (String.fromCharCodes(bytes) == '{"$_field":') return;
    } finally {
      await handle.close();
    }
    final content = await file.readAsBytes();
    final temporary = File('${file.path}.protecting');
    try {
      final sealed =
          jsonEncode({_field: base64Encode(_transform(content, true))});
      await temporary.writeAsString(sealed, flush: true);
      await temporary.rename(file.path);
    } finally {
      if (await temporary.exists()) await temporary.delete();
    }
  }

  static Uint8List _transform(Uint8List bytes, bool encrypt) => using((arena) {
        final input = arena<CRYPT_INTEGER_BLOB>();
        final output = arena<CRYPT_INTEGER_BLOB>();
        final buffer = arena<Uint8>(bytes.isEmpty ? 1 : bytes.length);
        buffer.asTypedList(bytes.length).setAll(0, bytes);
        input.ref.cbData = bytes.length;
        input.ref.pbData = buffer;
        final result = encrypt
            ? CryptProtectData(input, null, null, null, 1, output)
            : CryptUnprotectData(input, null, null, null, 1, output);
        if (!result.value) {
          throw StateError(
              'Windows credential protection failed: ${result.error}');
        }
        try {
          return Uint8List.fromList(
              output.ref.pbData.asTypedList(output.ref.cbData));
        } finally {
          LocalFree(HLOCAL(output.ref.pbData.cast()));
        }
      });
}
