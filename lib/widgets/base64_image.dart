import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';

Uint8List? decodeBase64Image(String? source) {
  if (source == null || source.isEmpty) return null;
  try {
    final commaIndex = source.indexOf(',');
    final data = source.startsWith('data:') && commaIndex != -1
        ? source.substring(commaIndex + 1)
        : source;
    return base64Decode(data);
  } catch (_) {
    return null;
  }
}

/// Renderiza imágenes desde archivo local (`localPath`) o Base64 con caché en
/// estado, evitando decodificaciones síncronas dentro de `build()`.
class Base64Image extends StatefulWidget {
  final String? source;
  final String? localPath;
  final BoxFit fit;
  final Widget placeholder;
  final double? width;
  final double? height;

  const Base64Image({
    super.key,
    required this.source,
    this.localPath,
    required this.placeholder,
    this.fit = BoxFit.cover,
    this.width,
    this.height,
  });

  @override
  State<Base64Image> createState() => _Base64ImageState();
}

class _Base64ImageState extends State<Base64Image> {
  Uint8List? _cachedBytes;
  File? _cachedFile;

  @override
  void initState() {
    super.initState();
    _resolveSource();
  }

  @override
  void didUpdateWidget(covariant Base64Image oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.localPath != widget.localPath ||
        oldWidget.source != widget.source) {
      _resolveSource();
    }
  }

  void _resolveSource() {
    final lp = widget.localPath?.trim() ?? '';
    if (lp.isNotEmpty) {
      final f = File(lp);
      if (f.existsSync()) {
        _cachedFile = f;
        _cachedBytes = null;
        return;
      }
    }
    _cachedFile = null;
    _cachedBytes = decodeBase64Image(widget.source);
  }

  @override
  Widget build(BuildContext context) {
    if (_cachedFile != null) {
      return Image.file(
        _cachedFile!,
        fit: widget.fit,
        width: widget.width,
        height: widget.height,
        gaplessPlayback: true,
        errorBuilder: (_, __, ___) => widget.placeholder,
      );
    }
    final bytes = _cachedBytes;
    if (bytes == null) return widget.placeholder;
    return Image.memory(
      bytes,
      fit: widget.fit,
      width: widget.width,
      height: widget.height,
      gaplessPlayback: true,
      errorBuilder: (_, __, ___) => widget.placeholder,
    );
  }
}
