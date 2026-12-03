import 'package:flutter/material.dart';

class PinObservationResult {
  final bool isPinned;
  final String note;

  const PinObservationResult({required this.isPinned, required this.note});
}

/// Diálogo con ciclo de vida propio del TextEditingController para evitar
/// `dispose()` mientras aún corre la animación de cierre del DialogRoute.
Future<PinObservationResult?> showPinObservationDialog(
  BuildContext context, {
  required String petName,
  required bool isCurrentlyPinned,
  required String initialNote,
}) {
  return showDialog<PinObservationResult>(
    context: context,
    builder: (_) => _PinObservationDialog(
      petName: petName,
      isCurrentlyPinned: isCurrentlyPinned,
      initialNote: initialNote,
    ),
  );
}

class _PinObservationDialog extends StatefulWidget {
  final String petName;
  final bool isCurrentlyPinned;
  final String initialNote;

  const _PinObservationDialog({
    required this.petName,
    required this.isCurrentlyPinned,
    required this.initialNote,
  });

  @override
  State<_PinObservationDialog> createState() => _PinObservationDialogState();
}

class _PinObservationDialogState extends State<_PinObservationDialog> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialNote);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final name = widget.petName.isNotEmpty ? widget.petName : 'paciente';
    return AlertDialog(
      title: Text(
        widget.isCurrentlyPinned
            ? 'Paciente en observación'
            : 'Anclar a $name en observación',
      ),
      content: TextField(
        controller: _controller,
        maxLength: 120,
        decoration: const InputDecoration(
          labelText: 'Motivo o nota de observación (opcional)',
          hintText: 'Ej: Post-operatorio 48h, hidratación',
        ),
      ),
      actions: [
        if (widget.isCurrentlyPinned)
          TextButton(
            onPressed: () => Navigator.pop(
              context,
              const PinObservationResult(isPinned: false, note: ''),
            ),
            child: const Text('Quitar anclaje'),
          )
        else
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancelar'),
          ),
        FilledButton(
          onPressed: () => Navigator.pop(
            context,
            PinObservationResult(isPinned: true, note: _controller.text),
          ),
          child: Text(widget.isCurrentlyPinned ? 'Guardar' : 'Anclar'),
        ),
      ],
    );
  }
}
