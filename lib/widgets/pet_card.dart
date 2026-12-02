import 'package:flutter/material.dart';
import 'package:ficha_pet/models/pet.dart';
import 'package:ficha_pet/providers/pet_provider.dart' show Reminder;
import 'package:ficha_pet/utils/pet_labels.dart';
import 'package:ficha_pet/widgets/base64_image.dart';

class PetCard extends StatelessWidget {
  final Pet pet;
  final VoidCallback onTap;
  final VoidCallback onEdit;
  final List<Reminder> reminders;
  final int unreadMessagesCount;
  final bool? isPinnedOverride;
  final VoidCallback? onTogglePin;

  const PetCard({
    super.key,
    required this.pet,
    required this.onTap,
    required this.onEdit,
    this.reminders = const [],
    this.unreadMessagesCount = 0,
    this.isPinnedOverride,
    this.onTogglePin,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final age = petAgeLabel(pet.birthday);
    final isPinned = isPinnedOverride ?? (pet.isPinned || pet.pinnedByVetCount > 0);
    final activeTreatmentCount = pet.prescriptions
        .expand((rx) => rx.items)
        .where((it) => it.isActive)
        .length;
    final hasAnyAlert =
        reminders.isNotEmpty || unreadMessagesCount > 0 || activeTreatmentCount > 0;
    final pinNote = pet.pinnedNote.isNotEmpty
        ? pet.pinnedNote
        : (pet.pinnedNotes.isNotEmpty ? pet.pinnedNotes.first : '');

    return Card(
      shape: isPinned
          ? RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(24),
              side: BorderSide(color: scheme.tertiary, width: 1.6),
            )
          : null,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(24),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(20),
                child: Container(
                  width: 84,
                  height: 84,
                  color: scheme.primaryContainer.withValues(alpha: 0.65),
                  child: Base64Image(
                    source: pet.files.petImage,
                    localPath: pet.files.petImageLocalPath,
                    placeholder: _buildPetIcon(scheme),
                  ),
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            pet.name.isNotEmpty ? pet.name : 'Sin nombre',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 19,
                              fontWeight: FontWeight.w800,
                              color: scheme.onSurface,
                            ),
                          ),
                        ),
                        if (isPinned)
                          Icon(
                            Icons.push_pin_rounded,
                            size: 16,
                            color: scheme.tertiary,
                          ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      pet.breed.isNotEmpty ? pet.breed : 'Sin raza especificada',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        _buildPill(
                          scheme,
                          icon: petTypeIcon(pet.type),
                          text: petTypeLabel(pet.type),
                        ),
                        if (age.isNotEmpty)
                          _buildPill(
                            scheme,
                            icon: Icons.cake_rounded,
                            text: age,
                          ),
                        if (pet.weight.isNotEmpty)
                          _buildPill(
                            scheme,
                            icon: Icons.monitor_weight_rounded,
                            text: '${pet.weight} kg',
                          ),
                        if (isPinned)
                          _buildPill(
                            scheme,
                            icon: Icons.visibility_rounded,
                            text: pinNote.isNotEmpty
                                ? 'En observación · $pinNote'
                                : 'En observación',
                            bg: scheme.tertiaryContainer,
                            fg: scheme.onTertiaryContainer,
                          ),
                        ...reminders.take(2).map((r) {
                          final urgent = r.isOverdue || r.daysLeft <= 2;
                          final label = r.isOverdue
                              ? '${r.type} vencida (${-r.daysLeft}d)'
                              : (r.daysLeft == 0
                                  ? '${r.type} hoy'
                                  : '${r.type} en ${r.daysLeft}d');
                          return _buildPill(
                            scheme,
                            icon: urgent
                                ? Icons.warning_amber_rounded
                                : Icons.notifications_active_rounded,
                            text: label,
                            bg: urgent
                                ? scheme.errorContainer
                                : scheme.primaryContainer,
                            fg: urgent
                                ? scheme.onErrorContainer
                                : scheme.onPrimaryContainer,
                          );
                        }),
                        if (unreadMessagesCount > 0)
                          _buildPill(
                            scheme,
                            icon: Icons.mark_chat_unread_rounded,
                            text: unreadMessagesCount == 1
                                ? '1 aviso nuevo'
                                : '$unreadMessagesCount avisos nuevos',
                            bg: scheme.primaryContainer,
                            fg: scheme.onPrimaryContainer,
                          ),
                        if (activeTreatmentCount > 0)
                          _buildPill(
                            scheme,
                            icon: Icons.medication_rounded,
                            text: activeTreatmentCount == 1
                                ? '1 tratam. activo'
                                : '$activeTreatmentCount tratam. activos',
                            bg: scheme.primaryContainer.withValues(alpha: 0.7),
                            fg: scheme.onPrimaryContainer,
                          ),
                        if (!isPinned && !hasAnyAlert)
                          _buildPill(
                            scheme,
                            icon: Icons.check_circle_outline_rounded,
                            text: 'Al día',
                            bg: scheme.surfaceContainerHighest,
                            fg: scheme.onSurfaceVariant,
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton.filledTonal(
                    onPressed: onEdit,
                    tooltip: 'Editar',
                    icon: const Icon(Icons.edit_rounded, size: 20),
                  ),
                  if (onTogglePin != null)
                    IconButton(
                      onPressed: onTogglePin,
                      tooltip: isPinned
                          ? 'Quitar observación'
                          : 'Anclar en observación',
                      icon: Icon(
                        isPinned
                            ? Icons.push_pin_rounded
                            : Icons.push_pin_outlined,
                        size: 18,
                        color: isPinned
                            ? scheme.tertiary
                            : scheme.onSurfaceVariant,
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildPill(
    ColorScheme scheme, {
    required IconData icon,
    required String text,
    Color? bg,
    Color? fg,
  }) {
    final background = bg ?? scheme.secondaryContainer.withValues(alpha: 0.7);
    final foreground = fg ?? scheme.onSecondaryContainer;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(100),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: foreground),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: foreground,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPetIcon(ColorScheme scheme) {
    return Center(
      child: Icon(
        petTypeIcon(pet.type),
        size: 42,
        color: scheme.onPrimaryContainer,
      ),
    );
  }
}
