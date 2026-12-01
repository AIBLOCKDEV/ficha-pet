import 'dart:io';

import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:ficha_pet/models/pet.dart';
import 'package:ficha_pet/services/media_storage_service.dart';
import 'package:ficha_pet/utils/date_utils.dart';
import 'package:ficha_pet/utils/pet_labels.dart';
import 'package:ficha_pet/widgets/base64_image.dart' show decodeBase64Image;

/// Limpia emojis/runas fuera de BMP que no tienen glifo en fuentes estándar TTF.
String pdfSafeText(String input) {
  final buffer = StringBuffer();
  for (final rune in input.runes) {
    if (rune <= 0xFFFF) {
      buffer.writeCharCode(rune);
    }
  }
  return buffer.toString().replaceAll(RegExp(r'\s{2,}'), ' ').trim();
}

class PDFService {
  Future<Uint8List?> _loadImageBytes({
    required String localPath,
    required String base64OrDataUri,
    MediaStorageService? media,
  }) async {
    if (localPath.isNotEmpty) {
      final f = File(localPath);
      if (f.existsSync()) {
        return f.readAsBytes();
      }
    }
    if (base64OrDataUri.isNotEmpty) {
      if (media != null && !base64OrDataUri.startsWith('data:')) {
        final f = File(base64OrDataUri);
        if (f.existsSync()) return f.readAsBytes();
      }
      return decodeBase64Image(base64OrDataUri);
    }
    return null;
  }

  Future<pw.ThemeData?> _loadUnicodeTheme() async {
    try {
      final regularData = await rootBundle.load('assets/fonts/Roboto-Regular.ttf');
      final boldData = await rootBundle.load('assets/fonts/Roboto-Bold.ttf');
      return pw.ThemeData.withFont(
        base: pw.Font.ttf(regularData),
        bold: pw.Font.ttf(boldData),
      );
    } catch (_) {
      return null;
    }
  }

  Future<Uint8List> buildPetPdfBytes(
    Pet pet, {
    MediaStorageService? media,
  }) async {
    final unicodeTheme = await _loadUnicodeTheme();
    final pdf = pw.Document(theme: unicodeTheme);

    final petImageBytes = await _loadImageBytes(
      localPath: pet.files.petImageLocalPath,
      base64OrDataUri: pet.files.petImage,
      media: media,
    );
    final vaccineCardBytes = await _loadImageBytes(
      localPath: pet.files.vaccineCardLocalPath,
      base64OrDataUri: pet.files.vaccineCard,
      media: media,
    );

    final pw.MemoryImage? petImage =
        petImageBytes != null ? pw.MemoryImage(petImageBytes) : null;
    final pw.MemoryImage? vaccineCardImage =
        vaccineCardBytes != null ? pw.MemoryImage(vaccineCardBytes) : null;

    final safePetName = pdfSafeText(pet.name);

    pdf.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(32),
        build: (pw.Context context) {
          return [
            pw.Header(
              level: 0,
              child: pw.Text(
                'Ficha Pet - ${safePetName.isNotEmpty ? safePetName : "Mascota"}',
                style: const pw.TextStyle(
                  fontSize: 24,
                  fontWeight: pw.FontWeight.bold,
                ),
              ),
            ),
            pw.SizedBox(height: 20),
            if (petImage != null)
              pw.Center(
                child: pw.ClipOval(
                  child: pw.Image(petImage, width: 150, height: 150),
                ),
              ),
            pw.SizedBox(height: 20),
            pw.Header(level: 1, text: 'Información Básica'),
            _buildInfoRow(
              'Nombre',
              safePetName.isNotEmpty ? safePetName : 'Sin nombre',
            ),
            _buildInfoRow('Código clínico', pdfSafeText(pet.shareCode)),
            _buildInfoRow('Tipo', petTypeLabel(pet.type)),
            _buildInfoRow(
              'Raza',
              pdfSafeText(pet.breed).isNotEmpty
                  ? pdfSafeText(pet.breed)
                  : 'Sin raza',
            ),
            _buildInfoRow('Sexo', petGenderLabel(pet.gender)),
            if (pet.birthday.isNotEmpty)
              _buildInfoRow('Nacimiento', formatDate(pet.birthday)),
            if (pet.weight.isNotEmpty)
              _buildInfoRow('Peso', '${pdfSafeText(pet.weight)} kg'),
            _buildInfoRow('Microchip', petChipLabel(pet.chip)),
            pw.SizedBox(height: 20),
            if (pet.lastVaccineDate.isNotEmpty ||
                pet.nextVaccineDate.isNotEmpty ||
                pet.vaccineType.isNotEmpty ||
                vaccineCardImage != null) ...[
              pw.Header(level: 1, text: 'Vacunación'),
              if (pet.lastVaccineDate.isNotEmpty)
                _buildInfoRow('Última vacuna', formatDate(pet.lastVaccineDate)),
              if (pet.nextVaccineDate.isNotEmpty)
                _buildInfoRow(
                    'Próxima vacuna', formatDate(pet.nextVaccineDate)),
              if (pet.vaccineType.isNotEmpty)
                _buildInfoRow('Tipo de vacuna', pdfSafeText(pet.vaccineType)),
              if (vaccineCardImage != null) ...[
                pw.SizedBox(height: 10),
                pw.Header(level: 2, text: 'Carnet de vacunación'),
                pw.Image(vaccineCardImage, width: 200),
              ],
              pw.SizedBox(height: 20),
            ],
            if (pet.lastDewormingDate.isNotEmpty ||
                pet.nextDewormingDate.isNotEmpty ||
                pet.dewormingProduct.isNotEmpty) ...[
              pw.Header(level: 1, text: 'Desparasitación'),
              if (pet.lastDewormingDate.isNotEmpty)
                _buildInfoRow('Última desparasitación',
                    formatDate(pet.lastDewormingDate)),
              if (pet.nextDewormingDate.isNotEmpty)
                _buildInfoRow('Próxima desparasitación',
                    formatDate(pet.nextDewormingDate)),
              if (pet.dewormingProduct.isNotEmpty)
                _buildInfoRow(
                    'Producto', pdfSafeText(pet.dewormingProduct)),
              pw.SizedBox(height: 20),
            ],
            if (pet.medicalHistory.isNotEmpty) ...[
              pw.Header(level: 1, text: 'Historial Médico'),
              ...pet.medicalHistory.map(
                (entry) => pw.Padding(
                  padding: const pw.EdgeInsets.only(bottom: 8),
                  child: pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      pw.Text(
                        formatDateTime(entry.date),
                        style: const pw.TextStyle(fontSize: 10),
                      ),
                      pw.Text(pdfSafeText(entry.text)),
                    ],
                  ),
                ),
              ),
              pw.SizedBox(height: 20),
            ],
            if (pet.emergencyContact.name.isNotEmpty ||
                pet.emergencyContact.phone.isNotEmpty ||
                pet.emergencyContact.address.isNotEmpty) ...[
              pw.Header(level: 1, text: 'Contacto de Emergencia'),
              if (pet.emergencyContact.name.isNotEmpty)
                _buildInfoRow(
                    'Nombre', pdfSafeText(pet.emergencyContact.name)),
              if (pet.emergencyContact.phone.isNotEmpty)
                _buildInfoRow(
                    'Teléfono', pdfSafeText(pet.emergencyContact.phone)),
              if (pet.emergencyContact.address.isNotEmpty)
                _buildInfoRow(
                    'Dirección', pdfSafeText(pet.emergencyContact.address)),
            ],
          ];
        },
      ),
    );

    return pdf.save();
  }

  Future<void> generatePetPDF(
    Pet pet, {
    MediaStorageService? media,
  }) async {
    final bytes = await buildPetPdfBytes(pet, media: media);
    final safeName = pet.name.isNotEmpty
        ? pet.name.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_')
        : 'mascota';
    await Printing.layoutPdf(
      name: 'ficha_pet_$safeName.pdf',
      onLayout: (PdfPageFormat format) async => bytes,
    );
  }

  pw.Widget _buildInfoRow(String label, String value) {
    return pw.Padding(
      padding: const pw.EdgeInsets.only(bottom: 8),
      child: pw.Row(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.SizedBox(
            width: 120,
            child: pw.Text(
              label,
              style: const pw.TextStyle(fontWeight: pw.FontWeight.bold),
            ),
          ),
          pw.Expanded(child: pw.Text(value)),
        ],
      ),
    );
  }
}
