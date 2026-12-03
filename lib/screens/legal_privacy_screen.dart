import 'package:flutter/material.dart';

class LegalPrivacyScreen extends StatelessWidget {
  const LegalPrivacyScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Privacidad y Aviso Legal')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(Icons.privacy_tip_rounded, color: scheme.primary),
                      const SizedBox(width: 10),
                      const Expanded(
                        child: Text(
                          'Política de Privacidad — Ficha Pet',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    '1. Datos recopilados: Ficha Pet almacena los datos de cuenta (nombre, correo electrónico, teléfono opcional y rol) junto con las fichas de tus mascotas (nombre, especie, raza, peso, vacunas, desparasitaciones, historial médico y archivos adjuntos) únicamente para prestar la funcionalidad de la aplicación y sincronizar fichas entre dueños y veterinarios autorizados.\n\n'
                    '2. Permisos del dispositivo:\n'
                    '• Cámara: usada para fotografiar a tu mascota, su carnet de vacunación y escanear códigos QR clínicos.\n'
                    '• Galería / Fotos: usada para adjuntar imágenes o exámenes existentes.\n'
                    '• Notificaciones locales: usadas para recordatorios preventivos y vencidos de vacunas y desparasitaciones.\n\n'
                    '3. Seguridad, nube Firebase y eliminación de cuenta: Ficha Pet utiliza Google Firebase (Firebase Authentication y Cloud Firestore) para sincronizar cuentas y fichas clínicas entre dueños y veterinarios autorizados mediante tránsito cifrado y reglas estrictas de acceso por rol. Las credenciales locales también se resguardan en el almacenamiento seguro del dispositivo. Puedes eliminar permanentemente tu cuenta y todos tus datos asociados en cualquier momento desde Mi Perfil → Eliminar mi cuenta.\n\n'
                    '4. Soporte técnico y mejora continua: si envías sugerencias o reportes desde la aplicación, o ante fallos técnicos capturados para diagnóstico, la información se usa exclusivamente para dar seguimiento y mejorar Ficha Pet. Los análisis y exportaciones futuras para herramientas inteligentes se generan siempre de forma estrictamente anonimizada, sin datos personales ni archivos privados.',
                    style: TextStyle(height: 1.45),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          Card(
            color: scheme.tertiaryContainer.withValues(alpha: 0.45),
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(Icons.medical_information_rounded,
                          color: scheme.onTertiaryContainer),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'Aviso Médico Veterinario',
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w800,
                            color: scheme.onTertiaryContainer,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Text(
                    'Las herramientas de análisis de historial, guía de cuidado, síntomas y alimentos incluidas en Ficha Pet tienen carácter estrictamente orientativo e informativo. No sustituyen el diagnóstico, tratamiento ni criterio clínico de un médico veterinario colegiado. Ante síntomas graves o emergencias, acude de inmediato a una clínica veterinaria.',
                    style: TextStyle(
                      height: 1.45,
                      color: scheme.onTertiaryContainer,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
