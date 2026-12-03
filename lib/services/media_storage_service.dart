import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;
import 'package:path_provider/path_provider.dart';

enum MediaKind { avatar, document, exam }

class MediaStorageService {
  static const int maxBytes = 600 * 1024;
  static final Random _random = Random.secure();

  final Future<Directory> Function()? _baseDirProvider;

  MediaStorageService({Future<Directory> Function()? baseDirProvider})
      : _baseDirProvider = baseDirProvider;

  bool get _isFlutterTest =>
      !kIsWeb && Platform.environment.containsKey('FLUTTER_TEST');

  Future<Directory> _resolveBaseDir() async {
    if (_baseDirProvider != null) {
      return _baseDirProvider();
    }
    try {
      return await getApplicationSupportDirectory();
    } on MissingPluginException {
      return Directory.systemTemp.createTempSync('ficha_pet_test_');
    }
  }

  Future<Directory> _userMediaDir(String userId) async {
    final safeUser = userId.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
    final base = await _resolveBaseDir();
    final dir = Directory('${base.path}/ficha_pet/media/$safeUser');
    if (!dir.existsSync()) {
      dir.createSync(recursive: true);
    }
    return dir;
  }

  Future<String> saveCompressedImage({
    required String userId,
    required Uint8List bytes,
    required MediaKind kind,
  }) async {
    final decoded = img.decodeImage(bytes);
    if (decoded == null) {
      throw const FormatException('Formato de imagen no válido');
    }

    final maxDim = kind == MediaKind.avatar ? 900 : 1200;
    img.Image resized = decoded;
    if (decoded.width > maxDim || decoded.height > maxDim) {
      resized = decoded.width >= decoded.height
          ? img.copyResize(decoded, width: maxDim)
          : img.copyResize(decoded, height: maxDim);
    }

    Uint8List encoded = Uint8List.fromList(img.encodeJpg(resized, quality: 70));
    var quality = 60;
    while (encoded.length > maxBytes && quality >= 30) {
      encoded = Uint8List.fromList(img.encodeJpg(resized, quality: quality));
      quality -= 10;
    }

    if (encoded.length > maxBytes) {
      final smaller = img.copyResize(
        resized,
        width: (resized.width * 0.7).round(),
      );
      encoded = Uint8List.fromList(img.encodeJpg(smaller, quality: 55));
    }

    if (encoded.length > maxBytes) {
      throw StateError('La imagen excede el límite máximo permitido (600 KB)');
    }

    final dir = await _userMediaDir(userId);
    final fileName =
        '${DateTime.now().millisecondsSinceEpoch}_${_random.nextInt(1 << 30)}.jpg';
    final file = File('${dir.path}/$fileName');
    if (_isFlutterTest) {
      file.writeAsBytesSync(encoded, flush: true);
    } else {
      await file.writeAsBytes(encoded, flush: true);
    }
    return file.path;
  }

  Future<String?> materializeFromDataUri({
    required String userId,
    required String dataUri,
  }) async {
    if (dataUri.isEmpty) return null;
    try {
      final commaIndex = dataUri.indexOf(',');
      final raw = dataUri.startsWith('data:') && commaIndex != -1
          ? dataUri.substring(commaIndex + 1)
          : dataUri;
      final bytes = base64Decode(raw);
      return await saveCompressedImage(
        userId: userId,
        bytes: bytes,
        kind: MediaKind.document,
      );
    } catch (_) {
      return null;
    }
  }

  Future<String> toDataUri(String pathOrDataUri) async {
    if (pathOrDataUri.isEmpty) return '';
    if (pathOrDataUri.startsWith('data:')) return pathOrDataUri;
    final file = File(pathOrDataUri);
    if (!file.existsSync()) return '';
    final bytes =
        _isFlutterTest ? file.readAsBytesSync() : await file.readAsBytes();
    return 'data:image/jpeg;base64,${base64Encode(bytes)}';
  }

  Future<void> deleteUserMedia(String userId) async {
    final safeUser = userId.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
    final base = await _resolveBaseDir();
    final dir = Directory('${base.path}/ficha_pet/media/$safeUser');
    if (dir.existsSync()) {
      if (_isFlutterTest) {
        dir.deleteSync(recursive: true);
      } else {
        await dir.delete(recursive: true);
      }
    }
  }
}
