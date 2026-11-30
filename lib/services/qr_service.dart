import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:ficha_pet/models/pet.dart';

class ParsedClinicalQR {
  final int? petId;
  final String shareCode;

  const ParsedClinicalQR({
    this.petId,
    this.shareCode = '',
  });
}

class QRService {
  static String buildQRPayload(Pet pet) {
    final data = {
      'app': 'ficha_pet',
      'v': 2,
      'petId': pet.id,
      'shareCode': pet.shareCode,
    };
    return json.encode(data);
  }

  static ParsedClinicalQR? parseQRPayload(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;

    if (trimmed.startsWith('{')) {
      try {
        final decoded = json.decode(trimmed);
        if (decoded is! Map<String, dynamic>) return null;
        final petId =
            (decoded['petId'] as num?)?.toInt() ?? (decoded['id'] as num?)?.toInt();
        final shareCode =
            decoded['shareCode']?.toString().trim().toUpperCase() ?? '';
        if (petId != null || shareCode.isNotEmpty) {
          return ParsedClinicalQR(petId: petId, shareCode: shareCode);
        }
        return null;
      } catch (_) {
        return null;
      }
    }

    final upper = trimmed.toUpperCase();
    if (RegExp(r'^FP-[A-Z0-9]{6,12}$').hasMatch(upper)) {
      return ParsedClinicalQR(shareCode: upper);
    }
    if (RegExp(r'^[A-Z0-9]{6,12}$').hasMatch(upper)) {
      return ParsedClinicalQR(shareCode: 'FP-$upper');
    }
    return null;
  }

  static Widget generateQRCode(Pet pet, {double size = 210}) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
      ),
      child: QrImageView(
        data: buildQRPayload(pet),
        version: QrVersions.auto,
        size: size,
        backgroundColor: Colors.white,
        eyeStyle: const QrEyeStyle(
          eyeShape: QrEyeShape.square,
          color: Color(0xFF141824),
        ),
        dataModuleStyle: const QrDataModuleStyle(
          dataModuleShape: QrDataModuleShape.square,
          color: Color(0xFF141824),
        ),
      ),
    );
  }
}
