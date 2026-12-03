import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'package:ficha_pet/models/pet.dart';
import 'package:ficha_pet/providers/pet_provider.dart';
import 'package:ficha_pet/services/pdf_service.dart';
import 'package:ficha_pet/utils/date_utils.dart';

class PrescriptionsWidget extends StatelessWidget {
  final Pet pet;

  const PrescriptionsWidget({super.key, required this.pet});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final provider = Provider.of<PetProvider>(context);
    final isVet = provider.isActiveUserVet;
    final prescriptions = pet.prescriptions;

    return SizedBox(
      width: double.infinity,
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Row(
                      children: [
                        Icon(
                          Icons.medication_liquid_rounded,
                          size: 20,
                          color: scheme.primary,
                        ),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            'Récipes e Indicaciones (${prescriptions.length})',
                            style: TextStyle(
                              fontWeight: FontWeight.w700,
                              color: scheme.onSurface,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (isVet && pet.id != null)
                    FilledButton.tonalIcon(
                      onPressed: () => _openEditor(context, provider),
                      icon: const Icon(Icons.add_rounded, size: 18),
                      label: const Text('Emitir récipe'),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              if (prescriptions.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Text(
                    isVet
                        ? 'Aún no has emitido récipes para este paciente'
                        : 'Sin récipes médicos registrados',
                    style: TextStyle(color: scheme.onSurfaceVariant),
                  ),
                )
              else
                ...prescriptions.map(
                  (rx) => _buildPrescriptionCard(
                    context,
                    scheme,
                    provider,
                    rx,
                    isVet: isVet,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildPrescriptionCard(
    BuildContext context,
    ColorScheme scheme,
    PetProvider provider,
    Prescription rx, {
    required bool isVet,
  }) {
    final vetLine = [
      if (rx.vetName.isNotEmpty) rx.vetName,
      if (rx.clinicName.isNotEmpty) rx.clinicName,
    ].join(' · ');

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest.withValues(alpha: 0.4),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.6)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                rx.diagnosis.isNotEmpty
                    ? rx.diagnosis
                    : 'Indicaciones médicas',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                  color: scheme.onSurface,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                '${vetLine.isNotEmpty ? "$vetLine · " : ""}${formatDateTime(rx.createdAt)}',
                style: TextStyle(
                  fontSize: 12,
                  color: scheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 4,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  OutlinedButton.icon(
                    onPressed: () async {
                      try {
                        await PDFService().exportPrescriptionPdf(pet, rx);
                      } catch (e) {
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              behavior: SnackBarBehavior.floating,
                              content: Text('No se pudo exportar el PDF: $e'),
                            ),
                          );
                        }
                      }
                    },
                    icon: const Icon(Icons.picture_as_pdf_rounded, size: 16),
                    label: const Text('PDF Récipe'),
                  ),
                  if (isVet && pet.id != null) ...[
                    IconButton(
                      tooltip: 'Editar récipe',
                      visualDensity: VisualDensity.compact,
                      icon: const Icon(Icons.edit_outlined, size: 20),
                      onPressed: () =>
                          _openEditor(context, provider, existing: rx),
                    ),
                    IconButton(
                      tooltip: 'Eliminar récipe',
                      visualDensity: VisualDensity.compact,
                      icon: Icon(
                        Icons.delete_outline_rounded,
                        size: 20,
                        color: scheme.error,
                      ),
                      onPressed: () => _confirmDelete(context, provider, rx),
                    ),
                  ],
                ],
              ),
            ],
          ),
          const SizedBox(height: 10),
          ...rx.items.map((item) {
            final cadence = item.intervalHours > 0
                ? 'Cada ${item.intervalHours}h'
                : 'Según indicación';
            final duration = item.durationDays > 0
                ? ' · ${item.durationDays} ${item.durationDays == 1 ? "día" : "días"}'
                : '';

            return Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: scheme.surface,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: item.isActive
                      ? scheme.primary.withValues(alpha: 0.35)
                      : scheme.outlineVariant.withValues(alpha: 0.4),
                ),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          item.medicine,
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            color: item.isActive
                                ? scheme.onSurface
                                : scheme.onSurfaceVariant,
                            decoration: item.isActive
                                ? null
                                : TextDecoration.lineThrough,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${item.dose.isNotEmpty ? "${item.dose} · " : ""}$cadence$duration',
                          style: TextStyle(
                            fontSize: 13,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                        if (item.notes.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 2),
                            child: Text(
                              item.notes,
                              style: TextStyle(
                                fontSize: 12,
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                          ),
                        if (!isVet && item.isActive && item.intervalHours > 0)
                          Padding(
                            padding: const EdgeInsets.only(top: 6),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color: scheme.primaryContainer,
                                borderRadius: BorderRadius.circular(100),
                              ),
                              child: Text(
                                'Alarma activa cada ${item.intervalHours}h',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  color: scheme.onPrimaryContainer,
                                ),
                              ),
                            ),
                          ),
                        if (!item.isActive)
                          Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: Text(
                              'Finalizado',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (isVet && pet.id != null)
                    Switch(
                      value: item.isActive,
                      onChanged: (val) => provider.togglePrescriptionItemActive(
                        petId: pet.id!,
                        prescriptionId: rx.id,
                        itemId: item.id,
                        isActive: val,
                      ),
                    ),
                ],
              ),
            );
          }),
          if (rx.generalNotes.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              'Notas generales: ${rx.generalNotes}',
              style: TextStyle(
                fontSize: 13,
                color: scheme.onSurfaceVariant,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _confirmDelete(
    BuildContext context,
    PetProvider provider,
    Prescription rx,
  ) async {
    if (pet.id == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Eliminar récipe'),
        content: const Text(
          '¿Seguro que deseas eliminar este récipe de la ficha clínica?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Eliminar'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await provider.deletePrescription(
        petId: pet.id!,
        prescriptionId: rx.id,
      );
    }
  }

  Future<void> _openEditor(
    BuildContext context,
    PetProvider provider, {
    Prescription? existing,
  }) async {
    if (pet.id == null) return;
    await showDialog<void>(
      context: context,
      builder: (_) => _PrescriptionEditorDialog(
        petId: pet.id!,
        existing: existing,
        provider: provider,
      ),
    );
  }
}

class _DraftItem {
  String id;
  final TextEditingController medicine;
  final TextEditingController dose;
  final TextEditingController notes;
  final String startAt;
  int intervalHours;
  int durationDays;
  bool isActive;

  _DraftItem({
    required this.id,
    String medicine = '',
    String dose = '',
    String notes = '',
    this.startAt = '',
    this.intervalHours = 8,
    this.durationDays = 7,
    this.isActive = true,
  })  : medicine = TextEditingController(text: medicine),
        dose = TextEditingController(text: dose),
        notes = TextEditingController(text: notes);

  void dispose() {
    medicine.dispose();
    dose.dispose();
    notes.dispose();
  }
}

class _PrescriptionEditorDialog extends StatefulWidget {
  final int petId;
  final Prescription? existing;
  final PetProvider provider;

  const _PrescriptionEditorDialog({
    required this.petId,
    required this.provider,
    this.existing,
  });

  @override
  State<_PrescriptionEditorDialog> createState() =>
      _PrescriptionEditorDialogState();
}

class _PrescriptionEditorDialogState extends State<_PrescriptionEditorDialog> {
  final _diagnosisController = TextEditingController();
  final _notesController = TextEditingController();
  final List<_DraftItem> _items = [];
  bool _saving = false;

  static const _intervals = [0, 4, 6, 8, 12, 24, 48];

  @override
  void initState() {
    super.initState();
    final ex = widget.existing;
    if (ex != null) {
      _diagnosisController.text = ex.diagnosis;
      _notesController.text = ex.generalNotes;
      for (final item in ex.items) {
        _items.add(
          _DraftItem(
            id: item.id,
            medicine: item.medicine,
            dose: item.dose,
            notes: item.notes,
            startAt: item.startAt,
            intervalHours: item.intervalHours,
            durationDays: item.durationDays,
            isActive: item.isActive,
          ),
        );
      }
    }
    if (_items.isEmpty) {
      _items.add(_DraftItem(id: 'rxi_${Pet.generateSecureId()}'));
    }
  }

  @override
  void dispose() {
    _diagnosisController.dispose();
    _notesController.dispose();
    for (final it in _items) {
      it.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    final validItems = <PrescriptionItem>[];
    for (final d in _items) {
      final med = d.medicine.text.trim();
      if (med.isEmpty) continue;
      validItems.add(
        PrescriptionItem(
          id: d.id,
          medicine: med,
          dose: d.dose.text.trim(),
          intervalHours: d.intervalHours,
          durationDays: d.durationDays,
          startAt: d.startAt,
          notes: d.notes.text.trim(),
          isActive: d.isActive,
        ),
      );
    }
    if (validItems.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Agrega al menos un medicamento o cuidado'),
        ),
      );
      return;
    }

    setState(() => _saving = true);
    try {
      await widget.provider.savePrescription(
        petId: widget.petId,
        existing: widget.existing,
        diagnosis: _diagnosisController.text.trim(),
        items: validItems,
        generalNotes: _notesController.text.trim(),
      );
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error al guardar récipe: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.existing != null ? 'Editar récipe' : 'Emitir récipe'),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: _diagnosisController,
                decoration: const InputDecoration(
                  labelText: 'Diagnóstico o motivo',
                ),
              ),
              const SizedBox(height: 12),
              for (var i = 0; i < _items.length; i++) ...[
                Card(
                  key: ValueKey(_items[i].id),
                  margin: const EdgeInsets.only(bottom: 10),
                  child: Padding(
                    padding: const EdgeInsets.all(10),
                    child: Column(
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: _items[i].medicine,
                                decoration: const InputDecoration(
                                  labelText: 'Medicamento o cuidado *',
                                ),
                              ),
                            ),
                            if (_items.length > 1)
                              IconButton(
                                icon: const Icon(Icons.close_rounded),
                                onPressed: () => setState(() {
                                  _items[i].dispose();
                                  _items.removeAt(i);
                                }),
                              ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: _items[i].dose,
                                decoration: const InputDecoration(
                                  labelText: 'Dosis',
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: DropdownButtonFormField<int>(
                                isExpanded: true,
                                initialValue:
                                    _intervals.contains(_items[i].intervalHours)
                                        ? _items[i].intervalHours
                                        : 8,
                                decoration: const InputDecoration(
                                  labelText: 'Frecuencia',
                                ),
                                items: _intervals
                                    .map(
                                      (h) => DropdownMenuItem<int>(
                                        value: h,
                                        child: Text(
                                          h == 0 ? 'Libre' : 'Cada ${h}h',
                                        ),
                                      ),
                                    )
                                    .toList(),
                                onChanged: (val) => setState(() {
                                  _items[i].intervalHours = val ?? 8;
                                }),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            SizedBox(
                              width: 110,
                              child: Builder(
                                builder: (_) {
                                  final durationOpts = {
                                    1,
                                    3,
                                    5,
                                    7,
                                    10,
                                    14,
                                    21,
                                    30,
                                    if (_items[i].durationDays > 0)
                                      _items[i].durationDays,
                                  }.toList()
                                    ..sort();
                                  final currentDur = _items[i].durationDays > 0
                                      ? _items[i].durationDays
                                      : 7;
                                  return DropdownButtonFormField<int>(
                                    isExpanded: true,
                                    initialValue: currentDur,
                                    decoration: const InputDecoration(
                                      labelText: 'Duración',
                                    ),
                                    items: durationOpts
                                        .map(
                                          (d) => DropdownMenuItem<int>(
                                            value: d,
                                            child: Text('$d d'),
                                          ),
                                        )
                                        .toList(),
                                    onChanged: (val) => setState(() {
                                      _items[i].durationDays = val ?? 7;
                                    }),
                                  );
                                },
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: TextField(
                                controller: _items[i].notes,
                                decoration: const InputDecoration(
                                  labelText: 'Instrucción extra',
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ],
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: () => setState(() {
                    _items.add(
                      _DraftItem(id: 'rxi_${Pet.generateSecureId()}'),
                    );
                  }),
                  icon: const Icon(Icons.add_rounded),
                  label: const Text('Agregar otro medicamento / cuidado'),
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _notesController,
                maxLines: 2,
                decoration: const InputDecoration(
                  labelText: 'Indicaciones generales al tutor',
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.pop(context),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: _saving ? null : _save,
          child: _saving
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text('Guardar récipe'),
        ),
      ],
    );
  }
}
