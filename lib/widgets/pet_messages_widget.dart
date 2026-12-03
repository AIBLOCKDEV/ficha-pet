import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'package:ficha_pet/models/pet.dart';
import 'package:ficha_pet/providers/pet_provider.dart';
import 'package:ficha_pet/utils/date_utils.dart';

class PetMessagesWidget extends StatefulWidget {
  final Pet pet;

  const PetMessagesWidget({super.key, required this.pet});

  @override
  State<PetMessagesWidget> createState() => _PetMessagesWidgetState();
}

class _PetMessagesWidgetState extends State<PetMessagesWidget> {
  final _messageController = TextEditingController();
  bool _sending = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final p = Provider.of<PetProvider>(context, listen: false);
      final id = widget.pet.id;
      if (id != null && p.unreadMessagesCountForPet(id) > 0) {
        p.markPetMessagesRead(id);
      }
    });
  }

  @override
  void dispose() {
    _messageController.dispose();
    super.dispose();
  }

  Future<void> _send(PetProvider provider) async {
    final petId = widget.pet.id;
    final body = _messageController.text.trim();
    if (petId == null || body.isEmpty || _sending) return;

    setState(() => _sending = true);
    try {
      await provider.sendPetMessage(petId: petId, body: body);
      if (mounted) _messageController.clear();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            behavior: SnackBarBehavior.floating,
            content: Text('$e'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final provider = Provider.of<PetProvider>(context);
    final petId = widget.pet.id;
    final messages = provider.messagesForPet(petId);
    final unread = provider.unreadMessagesCountForPet(petId);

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
                  Icon(
                    Icons.notifications_active_outlined,
                    size: 20,
                    color: scheme.primary,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Avisos Clínicos',
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        color: scheme.onSurface,
                      ),
                    ),
                  ),
                  if (unread > 0 && petId != null)
                    TextButton(
                      onPressed: () => provider.markPetMessagesRead(petId),
                      child: Text('Marcar leídos ($unread)'),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              if (messages.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Text(
                    'Sin avisos registrados. Comunícate directo sobre indicaciones o síntomas.',
                    style: TextStyle(color: scheme.onSurfaceVariant),
                  ),
                )
              else
                ...messages.map((msg) {
                  final isVetMsg = msg.senderRole == 'vet';
                  final isMine = msg.senderId == provider.activeUserId;
                  return Container(
                    margin: const EdgeInsets.only(bottom: 10),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: isVetMsg
                          ? scheme.primaryContainer.withValues(alpha: 0.4)
                          : scheme.secondaryContainer.withValues(alpha: 0.45),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: isVetMsg
                            ? scheme.primary.withValues(alpha: 0.35)
                            : scheme.outlineVariant.withValues(alpha: 0.5),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Row(
                                children: [
                                  Flexible(
                                    child: Text(
                                      '${msg.senderName.isNotEmpty ? msg.senderName : (isVetMsg ? "Veterinario" : "Tutor")}${isMine ? " (Tú)" : ""}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w700,
                                        color: scheme.onSurface,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 6,
                                      vertical: 1,
                                    ),
                                    decoration: BoxDecoration(
                                      color: scheme.surface,
                                      borderRadius: BorderRadius.circular(100),
                                    ),
                                    child: Text(
                                      isVetMsg ? 'Veterinario' : 'Dueño',
                                      style: TextStyle(
                                        fontSize: 10,
                                        fontWeight: FontWeight.w600,
                                        color: scheme.onSurfaceVariant,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              formatDateTime(msg.createdAt),
                              style: TextStyle(
                                fontSize: 11,
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(
                          msg.body,
                          style: TextStyle(
                            color: scheme.onSurface,
                            height: 1.35,
                          ),
                        ),
                      ],
                    ),
                  );
                }),
              const SizedBox(height: 8),
              if (!provider.isActiveUserVet && widget.pet.linkedVetIds.isEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(
                    'Comparte el QR clínico con tu veterinario para activar avisos directos.',
                    style: TextStyle(
                      fontSize: 12,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _messageController,
                      maxLength: 500,
                      buildCounter: (_,
                              {required currentLength,
                              required isFocused,
                              maxLength}) =>
                          null,
                      decoration: const InputDecoration(
                        hintText: 'Escribe un aviso corto...',
                      ),
                      onSubmitted: (_) => _send(provider),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton.filled(
                    tooltip: 'Enviar aviso',
                    onPressed: _sending ? null : () => _send(provider),
                    icon: _sending
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.send_rounded),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
