import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:ficha_pet/providers/auth_provider.dart';
import 'package:ficha_pet/providers/pet_provider.dart';
import 'package:ficha_pet/screens/edit_pet_screen.dart';
import 'package:ficha_pet/screens/notifications_screen.dart';
import 'package:ficha_pet/screens/profile_screen.dart';
import 'package:ficha_pet/screens/qr_scanner_screen.dart';
import 'package:ficha_pet/screens/view_pet_screen.dart';
import 'package:ficha_pet/models/pet.dart';
import 'package:ficha_pet/utils/app_config.dart';
import 'package:ficha_pet/utils/app_theme.dart';
import 'package:ficha_pet/widgets/pet_card.dart';
import 'package:ficha_pet/widgets/pin_observation_dialog.dart';

class DashboardScreen extends StatefulWidget {
  final bool? showDevControls;

  const DashboardScreen({super.key, this.showDevControls});

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> {
  String _query = '';
  String _clinicalFilter = 'all';
  int _selectedTab = 0;

  bool get _isDev => widget.showDevControls ?? AppConfig.devMode;

  void _openPet(int? id) {
    if (id == null) return;
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => ViewPetScreen(petId: id)),
    );
  }

  void _editPet(int? id) {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => EditPetScreen(petId: id)),
    );
  }

  Future<void> _showReauthDialog(
      BuildContext context, AuthProvider auth, PetProvider pets) async {
    final password = await showDialog<String>(
      context: context,
      builder: (_) => const _ReauthDialog(),
    );
    if (password == null || password.isEmpty || !context.mounted) return;
    try {
      await auth.reauthenticate(password);
      await pets.syncNow();
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            behavior: SnackBarBehavior.floating,
            content: Text('Sesión renovada y cambios sincronizados'),
          ),
        );
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            behavior: SnackBarBehavior.floating,
            content: Text(e.toString().replaceFirst('Bad state: ', '')),
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final auth = Provider.of<AuthProvider>(context);
    final user = auth.currentUser;

    return Consumer<PetProvider>(
      builder: (context, provider, child) {
        final unreadCount = provider.unreadPushCount;
        final activeReminders = provider.getReminders();

        if (provider.latestTriggered.isNotEmpty) {
          final latest = provider.latestTriggered.first;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted) return;
            provider.consumeLatestTriggered();
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                behavior: SnackBarBehavior.floating,
                duration: const Duration(seconds: 6),
                backgroundColor: latest.isOverdue
                    ? scheme.errorContainer
                    : scheme.inverseSurface,
                content: Row(
                  children: [
                    Icon(
                      latest.isOverdue
                          ? Icons.notification_important_rounded
                          : Icons.notifications_active_rounded,
                      color: latest.isOverdue
                          ? scheme.onErrorContainer
                          : scheme.onInverseSurface,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            latest.title,
                            style: TextStyle(
                              fontWeight: FontWeight.w800,
                              color: latest.isOverdue
                                  ? scheme.onErrorContainer
                                  : scheme.onInverseSurface,
                            ),
                          ),
                          Text(
                            latest.body,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              color: latest.isOverdue
                                  ? scheme.onErrorContainer
                                  : scheme.onInverseSurface,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                action: SnackBarAction(
                  label: 'Ver',
                  textColor: latest.isOverdue
                      ? scheme.onErrorContainer
                      : scheme.inversePrimary,
                  onPressed: () => _openPet(latest.petId),
                ),
              ),
            );
          });
        }

        return Scaffold(
          appBar: AppBar(
            title: Row(
              children: [
                Container(
                  width: 44,
                  height: 44,
                  padding: const EdgeInsets.all(4),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: scheme.outlineVariant.withValues(alpha: 0.6),
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: scheme.primary.withValues(alpha: 0.08),
                        blurRadius: 8,
                        offset: const Offset(0, 2),
                      ),
                    ],
                  ),
                  child: Image.asset(
                    'assets/images/logo_mark.png',
                    fit: BoxFit.contain,
                    filterQuality: FilterQuality.high,
                    isAntiAlias: true,
                    errorBuilder: (_, __, ___) => Icon(
                      Icons.pets_rounded,
                      size: 24,
                      color: scheme.primary,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Ficha Pet',
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      if (user != null)
                        Text(
                          user.isVet
                              ? 'Veterinario · ${user.name}'
                              : 'Hola, ${user.name}',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
            actions: [
              IconButton(
                tooltip: Theme.of(context).brightness == Brightness.dark
                    ? 'Cambiar a modo claro'
                    : 'Cambiar a modo oscuro',
                icon: Icon(
                  Theme.of(context).brightness == Brightness.dark
                      ? Icons.light_mode_rounded
                      : Icons.dark_mode_rounded,
                ),
                onPressed: () {
                  final nextMode =
                      Theme.of(context).brightness == Brightness.dark
                          ? 'light'
                          : 'dark';
                  auth.updateProfile(themeMode: nextMode);
                },
              ),
              IconButton(
                tooltip: 'Cambiar color Material You',
                icon: const Icon(Icons.palette_rounded),
                onPressed: () {
                  final nextIndex = ((user?.themeSeedIndex ?? 0) + 1) %
                      AppTheme.palettes.length;
                  auth.updateProfile(themeSeedIndex: nextIndex);
                },
              ),
              IconButton(
                tooltip: 'Centro de Notificaciones Push',
                onPressed: () => setState(() => _selectedTab = 1),
                icon: Badge(
                  isLabelVisible:
                      unreadCount > 0 || activeReminders.isNotEmpty,
                  label: Text(
                    '${unreadCount > 0 ? unreadCount : activeReminders.length}',
                  ),
                  child: const Icon(Icons.notifications_rounded),
                ),
              ),
              PopupMenuButton<String>(
                tooltip: 'Opciones y respaldo',
                icon: const Icon(Icons.more_vert_rounded),
                onSelected: (value) => _handleMenuAction(context, value),
                itemBuilder: (context) => [
                  if (_isDev)
                    const PopupMenuItem(
                      value: 'sample',
                      child: ListTile(
                        leading: Icon(Icons.auto_awesome_rounded),
                        title: Text('Cargar mascota de ejemplo (Rocky)'),
                      ),
                    ),
                  const PopupMenuItem(
                    value: 'export',
                    child: ListTile(
                      leading: Icon(Icons.download_rounded),
                      title: Text('Exportar respaldo JSON'),
                    ),
                  ),
                  const PopupMenuItem(
                    value: 'import',
                    child: ListTile(
                      leading: Icon(Icons.upload_rounded),
                      title: Text('Importar respaldo JSON'),
                    ),
                  ),
                  const PopupMenuDivider(),
                  const PopupMenuItem(
                    value: 'logout',
                    child: ListTile(
                      leading: Icon(Icons.logout_rounded),
                      title: Text('Cerrar sesión'),
                    ),
                  ),
                ],
              ),
            ],
          ),
          body: Column(
            children: [
              if (auth.needsReauth)
                MaterialBanner(
                  backgroundColor: scheme.errorContainer,
                  content: Text(
                    'Sesión expirada en el servidor. Tus datos locales están a salvo; reautentica para sincronizar.',
                    style: TextStyle(color: scheme.onErrorContainer),
                  ),
                  actions: [
                    FilledButton(
                      onPressed: () =>
                          _showReauthDialog(context, auth, provider),
                      child: const Text('Reautenticar'),
                    ),
                  ],
                ),
              Expanded(
                child: IndexedStack(
                  index: _selectedTab,
                  children: [
                    _buildPetsTab(context, provider, scheme),
                    const NotificationsScreen(),
                    ProfileScreen(showDevControls: widget.showDevControls),
                  ],
                ),
              ),
            ],
          ),
          floatingActionButton: _selectedTab == 0
              ? (user?.isVet == true
                  ? FloatingActionButton.extended(
                      onPressed: () =>
                          _openVetQRScanner(context, provider),
                      icon: const Icon(Icons.qr_code_scanner_rounded),
                      label: const Text('Escanear QR'),
                    )
                  : FloatingActionButton.extended(
                      onPressed: () => _editPet(null),
                      icon: const Icon(Icons.add_rounded),
                      label: const Text('Agregar Mascota'),
                    ))
              : null,
          bottomNavigationBar: NavigationBar(
            selectedIndex: _selectedTab,
            onDestinationSelected: (idx) =>
                setState(() => _selectedTab = idx),
            destinations: [
              NavigationDestination(
                icon: Icon(user?.isVet == true
                    ? Icons.medical_services_outlined
                    : Icons.pets_outlined),
                selectedIcon: Icon(user?.isVet == true
                    ? Icons.medical_services_rounded
                    : Icons.pets_rounded),
                label: user?.isVet == true
                    ? 'Pacientes (${provider.pets.length})'
                    : 'Mascotas (${provider.pets.length})',
              ),
              NavigationDestination(
                icon: Badge(
                  isLabelVisible:
                      unreadCount > 0 || activeReminders.isNotEmpty,
                  label: Text(
                    '${unreadCount > 0 ? unreadCount : activeReminders.length}',
                  ),
                  child: const Icon(Icons.notifications_outlined),
                ),
                selectedIcon: Badge(
                  isLabelVisible:
                      unreadCount > 0 || activeReminders.isNotEmpty,
                  label: Text(
                    '${unreadCount > 0 ? unreadCount : activeReminders.length}',
                  ),
                  child: const Icon(Icons.notifications_active_rounded),
                ),
                label: 'Alertas Push',
              ),
              const NavigationDestination(
                icon: Icon(Icons.account_circle_outlined),
                selectedIcon: Icon(Icons.account_circle_rounded),
                label: 'Mi Perfil',
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildPetsTab(
    BuildContext context,
    PetProvider provider,
    ColorScheme scheme,
  ) {
    if (provider.isLoading) {
      return const Center(child: CircularProgressIndicator());
    }

    final query = _query.trim().toLowerCase();
    final orderedPets = provider.sortedPets;
    final pets = orderedPets.where((p) {
      if (_clinicalFilter == 'pinned' && !provider.isPetPinnedForUser(p)) {
        return false;
      }
      if (_clinicalFilter == 'alerts') {
        final hasReminder = provider.remindersForPet(p.id).isNotEmpty;
        final hasUnread = provider.unreadMessagesCountForPet(p.id) > 0;
        final hasActiveRx =
            p.prescriptions.any((rx) => rx.items.any((it) => it.isActive));
        if (!hasReminder && !hasUnread && !hasActiveRx) {
          return false;
        }
      }
      if (_clinicalFilter == 'messages' &&
          provider.unreadMessagesCountForPet(p.id) == 0 &&
          provider.messagesForPet(p.id).isEmpty) {
        return false;
      }
      if (query.isEmpty) return true;
      final inBasic = p.name.toLowerCase().contains(query) ||
          p.breed.toLowerCase().contains(query) ||
          p.shareCode.toLowerCase().contains(query) ||
          p.emergencyContact.name.toLowerCase().contains(query) ||
          p.emergencyContact.phone.toLowerCase().contains(query);
      if (inBasic) return true;
      return p.prescriptions.any(
        (rx) =>
            rx.diagnosis.toLowerCase().contains(query) ||
            rx.items.any((it) => it.medicine.toLowerCase().contains(query)),
      );
    }).toList();

    return RefreshIndicator(
      onRefresh: provider.loadPets,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 100),
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Text(
                  provider.isActiveUserVet
                      ? 'Pacientes Vinculados (${provider.pets.length})'
                      : 'Mis Mascotas (${provider.pets.length})',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w800,
                    color: scheme.onSurface,
                  ),
                ),
              ),
              if (provider.totalUnreadMessagesCount > 0)
                Chip(
                  avatar: Icon(
                    Icons.mark_chat_unread_rounded,
                    size: 16,
                    color: scheme.primary,
                  ),
                  label: Text('${provider.totalUnreadMessagesCount} avisos'),
                ),
            ],
          ),
          if (provider.pets.isNotEmpty) ...[
            const SizedBox(height: 12),
            TextField(
              decoration: const InputDecoration(
                hintText: 'Buscar mascota, raza o código',
                prefixIcon: Icon(Icons.search_rounded),
              ),
              onChanged: (v) => setState(() => _query = v),
            ),
            const SizedBox(height: 10),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  FilterChip(
                    label: const Text('Todos'),
                    selected: _clinicalFilter == 'all',
                    onSelected: (_) => setState(() => _clinicalFilter = 'all'),
                  ),
                  const SizedBox(width: 8),
                  FilterChip(
                    label: const Text('En observación'),
                    selected: _clinicalFilter == 'pinned',
                    onSelected: (_) =>
                        setState(() => _clinicalFilter = 'pinned'),
                  ),
                  const SizedBox(width: 8),
                  FilterChip(
                    label: const Text('Con alertas'),
                    selected: _clinicalFilter == 'alerts',
                    onSelected: (_) =>
                        setState(() => _clinicalFilter = 'alerts'),
                  ),
                  const SizedBox(width: 8),
                  FilterChip(
                    label: const Text('Avisos'),
                    selected: _clinicalFilter == 'messages',
                    onSelected: (_) =>
                        setState(() => _clinicalFilter = 'messages'),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 14),
          if (provider.pets.isEmpty)
            _buildEmptyState(provider, scheme)
          else if (pets.isEmpty)
            Padding(
              padding: const EdgeInsets.all(32),
              child: Center(
                child: Text(
                  'No hay mascotas que coincidan con la búsqueda o filtro',
                  style: TextStyle(color: scheme.onSurfaceVariant),
                ),
              ),
            )
          else
            LayoutBuilder(
              builder: (context, constraints) {
                final columns = constraints.maxWidth >= 1100
                    ? 3
                    : constraints.maxWidth >= 700
                        ? 2
                        : 1;
                const spacing = 12.0;
                final itemWidth =
                    (constraints.maxWidth - spacing * (columns - 1)) / columns;
                return Wrap(
                  spacing: spacing,
                  runSpacing: spacing,
                  children: pets
                      .map((pet) => SizedBox(
                            width: itemWidth,
                            child: PetCard(
                              pet: pet,
                              reminders: provider.remindersForPet(pet.id),
                              unreadMessagesCount:
                                  provider.unreadMessagesCountForPet(pet.id),
                              isPinnedOverride:
                                  provider.isPetPinnedForUser(pet),
                              onTap: () => _openPet(pet.id),
                              onEdit: () => _editPet(pet.id),
                              onTogglePin: provider.isActiveUserVet &&
                                      pet.id != null &&
                                      pet.ownerId != provider.activeUserId
                                  ? () => _quickTogglePin(context, provider, pet)
                                  : null,
                            ),
                          ))
                      .toList(),
                );
              },
            ),
        ],
      ),
    );
  }

  Future<void> _handleMenuAction(BuildContext context, String action) async {
    final provider = Provider.of<PetProvider>(context, listen: false);
    final auth = Provider.of<AuthProvider>(context, listen: false);
    switch (action) {
      case 'sample':
        await provider.addSamplePet();
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              behavior: SnackBarBehavior.floating,
              content: Text('Se cargó la mascota de ejemplo "Rocky"'),
            ),
          );
        }
      case 'export':
        final jsonStr = await provider.exportBackupJsonAsync();
        if (!context.mounted) return;
        showDialog(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: const Text('Exportar respaldo JSON'),
            content: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 500, maxHeight: 360),
              child: SingleChildScrollView(
                child: SelectableText(
                  jsonStr,
                  style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
                ),
              ),
            ),
            actions: [
              TextButton.icon(
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: jsonStr));
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                        content: Text('JSON copiado al portapapeles')),
                  );
                },
                icon: const Icon(Icons.copy_rounded, size: 18),
                label: const Text('Copiar JSON'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text('Cerrar'),
              ),
            ],
          ),
        );
      case 'import':
        final rawJson = await showDialog<String>(
          context: context,
          builder: (_) => const _ImportJsonDialog(),
        );
        if (rawJson == null || rawJson.isEmpty || !context.mounted) return;
        try {
          final count = await provider.importBackupJson(rawJson);
          if (context.mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text('Se importaron $count mascota(s)')),
            );
          }
        } catch (e) {
          if (context.mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text('Error al importar JSON: $e')),
            );
          }
        }
      case 'logout':
        await auth.logout();
    }
  }

  Future<void> _quickTogglePin(
    BuildContext context,
    PetProvider provider,
    Pet pet,
  ) async {
    if (pet.id == null) return;
    final messenger = ScaffoldMessenger.of(context);
    try {
      if (pet.isPinned) {
        await provider.toggleVetPin(pet.id!, isPinned: false);
        return;
      }
      final result = await showPinObservationDialog(
        context,
        petName: pet.name,
        isCurrentlyPinned: false,
        initialNote: pet.pinnedNote,
      );
      if (result == null) return;
      await provider.toggleVetPin(
        pet.id!,
        isPinned: result.isPinned,
        pinnedNote: result.note,
      );
    } catch (e) {
      messenger.showSnackBar(
        SnackBar(behavior: SnackBarBehavior.floating, content: Text('$e')),
      );
    }
  }

  Future<void> _openVetQRScanner(
    BuildContext context,
    PetProvider provider,
  ) async {
    final scannedInput = await Navigator.push<String>(
      context,
      MaterialPageRoute(builder: (_) => const QrScannerScreen()),
    );
    if (scannedInput == null || scannedInput.isEmpty || !context.mounted) {
      return;
    }

    try {
      final linkedPet = await provider.linkPetByQR(scannedInput);
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          content: Text(
            'Paciente "${linkedPet.name}" vinculado con sincronización bidireccional',
          ),
        ),
      );
      _openPet(linkedPet.id);
    } catch (e) {
      if (!context.mounted) return;
      final msg = e.toString().replaceFirst('Bad state: ', '');
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          content: Text(msg),
        ),
      );
    }
  }

  Widget _buildEmptyState(PetProvider provider, ColorScheme scheme) {
    if (provider.isActiveUserVet) {
      return Card(
        child: Padding(
          padding: const EdgeInsets.all(36),
          child: Column(
            children: [
              Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: scheme.primaryContainer.withValues(alpha: 0.6),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  Icons.qr_code_scanner_rounded,
                  size: 56,
                  color: scheme.primary,
                ),
              ),
              const SizedBox(height: 18),
              Text(
                'Aún no tienes pacientes vinculados',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                  color: scheme.onSurface,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'Escanea el código QR clínico de una mascota para acceder a su historial y sincronizar cambios automáticamente con su dueño.',
                textAlign: TextAlign.center,
                style: TextStyle(color: scheme.onSurfaceVariant),
              ),
              const SizedBox(height: 22),
              FilledButton.icon(
                onPressed: () => _openVetQRScanner(context, provider),
                icon: const Icon(Icons.qr_code_scanner_rounded),
                label: const Text('Escanear QR / Vincular Paciente'),
              ),
            ],
          ),
        ),
      );
    }

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(36),
        child: Column(
          children: [
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: scheme.primaryContainer.withValues(alpha: 0.6),
                shape: BoxShape.circle,
              ),
              child: Icon(
                Icons.pets_rounded,
                size: 56,
                color: scheme.primary,
              ),
            ),
            const SizedBox(height: 18),
            Text(
              'Aún no tienes mascotas registradas',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w800,
                color: scheme.onSurface,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Agrega la primera ficha de tu perro o gato para gestionar sus vacunas, desparasitaciones e historial médico.',
              textAlign: TextAlign.center,
              style: TextStyle(color: scheme.onSurfaceVariant),
            ),
            const SizedBox(height: 22),
            FilledButton.icon(
              onPressed: () => _editPet(null),
              icon: const Icon(Icons.add_rounded),
              label: const Text('Agregar Mascota'),
            ),
          ],
        ),
      ),
    );
  }
}

class _ImportJsonDialog extends StatefulWidget {
  const _ImportJsonDialog();

  @override
  State<_ImportJsonDialog> createState() => _ImportJsonDialogState();
}

class _ImportJsonDialogState extends State<_ImportJsonDialog> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Importar respaldo JSON'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 500),
        child: TextField(
          controller: _controller,
          minLines: 5,
          maxLines: 12,
          decoration: const InputDecoration(
            hintText:
                'Pega aquí el contenido de Ficha Pet.json o tu respaldo...',
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, _controller.text.trim()),
          child: const Text('Importar'),
        ),
      ],
    );
  }
}

class _ReauthDialog extends StatefulWidget {
  const _ReauthDialog();

  @override
  State<_ReauthDialog> createState() => _ReauthDialogState();
}

class _ReauthDialogState extends State<_ReauthDialog> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Renovar sesión'),
      content: TextField(
        controller: _controller,
        obscureText: true,
        autofocus: true,
        decoration: const InputDecoration(
          labelText: 'Contraseña',
          prefixIcon: Icon(Icons.lock_rounded),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, _controller.text),
          child: const Text('Confirmar'),
        ),
      ],
    );
  }
}
