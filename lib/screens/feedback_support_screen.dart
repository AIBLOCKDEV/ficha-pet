import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'package:ficha_pet/models/support_ticket.dart';
import 'package:ficha_pet/providers/auth_provider.dart';
import 'package:ficha_pet/services/api_service.dart';
import 'package:ficha_pet/services/telemetry_service.dart';
import 'package:ficha_pet/utils/date_utils.dart';

class FeedbackSupportScreen extends StatefulWidget {
  final String initialCategory;

  const FeedbackSupportScreen({
    super.key,
    this.initialCategory = 'feature_request',
  });

  @override
  State<FeedbackSupportScreen> createState() => _FeedbackSupportScreenState();
}

class _FeedbackSupportScreenState extends State<FeedbackSupportScreen> {
  final _formKey = GlobalKey<FormState>();
  final _titleController = TextEditingController();
  final _descriptionController = TextEditingController();

  late String _selectedCategory;
  bool _submitting = false;
  bool _loadingHistory = true;
  String? _historyError;
  List<SupportTicket> _tickets = [];

  static const List<(String, String, IconData)> _categories = [
    ('feature_request', 'Nueva función', Icons.auto_awesome_rounded),
    ('clinical_workflow', 'Flujo clínico', Icons.medical_services_rounded),
    ('bug', 'Problema / Bug', Icons.bug_report_rounded),
    ('ux', 'Diseño / UX', Icons.design_services_rounded),
    ('other', 'Otro', Icons.chat_bubble_outline_rounded),
  ];

  @override
  void initState() {
    super.initState();
    _selectedCategory = widget.initialCategory;
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadTickets());
  }

  @override
  void dispose() {
    _titleController.dispose();
    _descriptionController.dispose();
    super.dispose();
  }

  Future<void> _loadTickets() async {
    if (!mounted) return;
    setState(() {
      _loadingHistory = true;
      _historyError = null;
    });
    final auth = Provider.of<AuthProvider>(context, listen: false);
    final res = await auth.apiService.fetchMySupportTicketsRemote();
    if (!mounted) return;
    setState(() {
      _loadingHistory = false;
      if (res.isOk && res.data != null) {
        _tickets = res.data!;
      } else if (res.error == ApiErrorKind.unauthorized) {
        auth.markNeedsReauth();
        _historyError = 'Sesión expirada. Inicia sesión nuevamente.';
      } else if (res.isNetworkError) {
        _historyError =
            'Sin conexión al servidor. Conéctate para consultar o enviar solicitudes.';
      } else {
        _historyError = res.message ?? 'No se pudieron cargar tus solicitudes.';
      }
    });
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate() || _submitting) return;
    setState(() => _submitting = true);

    final auth = Provider.of<AuthProvider>(context, listen: false);
    final res = await auth.apiService.submitSupportTicketRemote(
      category: _selectedCategory,
      title: _titleController.text.trim(),
      description: _descriptionController.text.trim(),
      appVersion: TelemetryService.appVersion,
      platform: TelemetryService.currentPlatformName(),
    );

    if (!mounted) return;
    setState(() => _submitting = false);

    if (res.isOk && res.data != null) {
      setState(() {
        _tickets = [res.data!, ..._tickets];
        _titleController.clear();
        _descriptionController.clear();
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          behavior: SnackBarBehavior.floating,
          content: Text('¡Gracias! Tu solicitud se envió al equipo de Ficha Pet.'),
        ),
      );
      return;
    }

    if (res.error == ApiErrorKind.unauthorized) {
      auth.markNeedsReauth();
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        content: Text(
          res.isNetworkError
              ? 'Necesitas conexión con el servidor para enviar tu sugerencia.'
              : (res.message ?? 'No se pudo enviar la solicitud.'),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final auth = Provider.of<AuthProvider>(context);
    final isVet = auth.currentUser?.isVet ?? false;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Soporte y Mejoras'),
      ),
      body: RefreshIndicator(
        onRefresh: _loadTickets,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Card(
                  color: isVet
                      ? scheme.primaryContainer.withValues(alpha: 0.45)
                      : null,
                  child: Padding(
                    padding: const EdgeInsets.all(18),
                    child: Form(
                      key: _formKey,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            isVet
                                ? '¿Qué función clínica te gustaría agregar o mejorar?'
                                : '¿Necesitas ayuda o tienes una sugerencia?',
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w800,
                              color: scheme.onSurface,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            'Tu opinión llega directo a nuestro equipo para diseñar nuevas herramientas y resolver cualquier inconveniente.',
                            style: TextStyle(
                              fontSize: 13,
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                          const SizedBox(height: 14),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: _categories.map((cat) {
                              return ChoiceChip(
                                avatar: Icon(cat.$3, size: 16),
                                label: Text(cat.$2),
                                selected: _selectedCategory == cat.$1,
                                onSelected: (_) =>
                                    setState(() => _selectedCategory = cat.$1),
                              );
                            }).toList(),
                          ),
                          const SizedBox(height: 14),
                          TextFormField(
                            controller: _titleController,
                            maxLength: 140,
                            buildCounter: (_,
                                    {required currentLength,
                                    required isFocused,
                                    maxLength}) =>
                                null,
                            decoration: const InputDecoration(
                              labelText: 'Resumen corto *',
                              hintText: 'Ej: Calculadora de dosis mg/kg o alerta en ficha',
                            ),
                            validator: (v) {
                              if (v == null || v.trim().length < 3) {
                                return 'Escribe al menos 3 caracteres';
                              }
                              return null;
                            },
                          ),
                          const SizedBox(height: 12),
                          TextFormField(
                            controller: _descriptionController,
                            maxLength: 2000,
                            maxLines: 4,
                            decoration: const InputDecoration(
                              labelText: 'Cuéntanos qué falta o qué ocurrió *',
                              hintText:
                                  'Describe cómo lo usarías en consulta o los pasos del inconveniente.',
                              alignLabelWithHint: true,
                            ),
                            validator: (v) {
                              if (v == null || v.trim().length < 5) {
                                return 'Cuéntanos un poco más de detalle (mínimo 5 caracteres)';
                              }
                              return null;
                            },
                          ),
                          const SizedBox(height: 14),
                          SizedBox(
                            width: double.infinity,
                            child: FilledButton.icon(
                              onPressed: _submitting ? null : _submit,
                              icon: _submitting
                                  ? const SizedBox(
                                      width: 18,
                                      height: 18,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : const Icon(Icons.send_rounded),
                              label: const Text('Enviar al equipo'),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 20),
                Text(
                  'Mis solicitudes',
                  style: TextStyle(
                    fontSize: 19,
                    fontWeight: FontWeight.w800,
                    color: scheme.onSurface,
                  ),
                ),
                const SizedBox(height: 10),
                if (_loadingHistory)
                  const Center(
                    child: Padding(
                      padding: EdgeInsets.all(24),
                      child: CircularProgressIndicator(),
                    ),
                  )
                else if (_historyError != null)
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Text(
                        _historyError!,
                        style: TextStyle(color: scheme.onSurfaceVariant),
                      ),
                    ),
                  )
                else if (_tickets.isEmpty)
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Text(
                        'Aún no has enviado solicitudes o sugerencias.',
                        style: TextStyle(color: scheme.onSurfaceVariant),
                      ),
                    ),
                  )
                else
                  ..._tickets.map((t) => _buildTicketCard(scheme, t)),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTicketCard(ColorScheme scheme, SupportTicket t) {
    final badgeBg = t.isResolved
        ? scheme.primaryContainer
        : (t.status == 'in_review'
            ? scheme.tertiaryContainer
            : scheme.secondaryContainer);
    final badgeFg = t.isResolved
        ? scheme.onPrimaryContainer
        : (t.status == 'in_review'
            ? scheme.onTertiaryContainer
            : scheme.onSecondaryContainer);

    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              t.title,
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w800,
                color: scheme.onSurface,
              ),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: badgeBg,
                    borderRadius: BorderRadius.circular(100),
                  ),
                  child: Text(
                    t.statusLabel,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: badgeFg,
                    ),
                  ),
                ),
                Text(
                  '${t.categoryLabel} · ${formatDateTime(t.createdAt)}',
                  style: TextStyle(
                    fontSize: 12,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              t.description,
              style: TextStyle(color: scheme.onSurface, height: 1.35),
            ),
            if (t.adminReply.isNotEmpty) ...[
              const SizedBox(height: 10),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: scheme.primaryContainer.withValues(alpha: 0.4),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: scheme.primary.withValues(alpha: 0.35),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Respuesta del equipo Ficha Pet',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: scheme.primary,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      t.adminReply,
                      style: TextStyle(color: scheme.onSurface, height: 1.35),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
