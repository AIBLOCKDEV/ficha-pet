import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:ficha_pet/providers/auth_provider.dart';
import 'package:ficha_pet/providers/pet_provider.dart';
import 'package:ficha_pet/screens/feedback_support_screen.dart';
import 'package:ficha_pet/screens/legal_privacy_screen.dart';
import 'package:ficha_pet/utils/app_config.dart';
import 'package:ficha_pet/utils/app_theme.dart';
import 'package:ficha_pet/widgets/server_config_dialog.dart';

class ProfileScreen extends StatelessWidget {
  final bool? showDevControls;

  const ProfileScreen({super.key, this.showDevControls});

  Future<void> _editProfileDialog(
      BuildContext context, AuthProvider auth) async {
    final user = auth.currentUser;
    if (user == null) return;
    final res = await showDialog<({String name, String phone})>(
      context: context,
      builder: (_) => _EditProfileDialog(
        initialName: user.name,
        initialPhone: user.phone,
      ),
    );
    if (res != null && res.name.trim().isNotEmpty) {
      await auth.updateProfile(
        name: res.name.trim(),
        phone: res.phone.trim(),
      );
    }
  }

  Future<void> _confirmDeleteAccount(
    BuildContext context,
    AuthProvider auth,
  ) async {
    final scheme = Theme.of(context).colorScheme;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Eliminar mi cuenta'),
        content: const Text(
          'Esta acción eliminará permanentemente tu cuenta, tus fichas de mascotas, historial médico, archivos adjuntos y recordatorios tanto del dispositivo como del servidor. No se puede deshacer.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: scheme.error,
              foregroundColor: scheme.onError,
            ),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Eliminar definitivamente'),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;

    try {
      await auth.deleteAccount();
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          content: Text(e.toString().replaceFirst('Bad state: ', '')),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final auth = Provider.of<AuthProvider>(context);
    final petProvider = Provider.of<PetProvider>(context);
    final user = auth.currentUser;
    final isDev = showDevControls ?? AppConfig.devMode;

    if (user == null) return const SizedBox.shrink();

    final initials = user.name.trim().isNotEmpty
        ? user.name
            .trim()
            .split(RegExp(r'\s+'))
            .take(2)
            .map((w) => w[0].toUpperCase())
            .join()
        : 'FP';

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 100),
      children: [
        Container(
          padding: const EdgeInsets.all(22),
          decoration: BoxDecoration(
            color: scheme.primaryContainer.withValues(alpha: 0.6),
            borderRadius: BorderRadius.circular(28),
          ),
          child: Row(
            children: [
              CircleAvatar(
                radius: 34,
                backgroundColor: scheme.primary,
                foregroundColor: scheme.onPrimary,
                child: Text(
                  initials,
                  style: const TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      user.name,
                      style: TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w800,
                        color: scheme.onSurface,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Chip(
                      visualDensity: VisualDensity.compact,
                      avatar: Icon(
                        user.isVet
                            ? Icons.medical_services_rounded
                            : Icons.pets_rounded,
                        size: 15,
                        color: scheme.onSecondaryContainer,
                      ),
                      backgroundColor: scheme.secondaryContainer,
                      label: Text(
                        user.isVet
                            ? 'Veterinario${user.clinicName.isNotEmpty ? " · ${user.clinicName}" : ""}'
                            : 'Dueño de Mascota',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: scheme.onSecondaryContainer,
                        ),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      user.email,
                      style: TextStyle(
                        fontSize: 14,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                    if (user.phone.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        user.phone,
                        style: TextStyle(
                          fontSize: 13,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              IconButton.filledTonal(
                tooltip: 'Editar perfil',
                onPressed: () => _editProfileDialog(context, auth),
                icon: const Icon(Icons.edit_rounded),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(
              child: _buildStatCard(
                scheme,
                icon: Icons.pets_rounded,
                value: '${petProvider.pets.length}',
                label: 'Mis Mascotas',
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _buildStatCard(
                scheme,
                icon: Icons.notifications_active_rounded,
                value: '${petProvider.getReminders().length}',
                label: 'Recordatorios',
              ),
            ),
          ],
        ),
        if (user.isVet) ...[
          const SizedBox(height: 16),
          Card(
            color: scheme.tertiaryContainer.withValues(alpha: 0.55),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        Icons.auto_awesome_rounded,
                        color: scheme.onTertiaryContainer,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          '¿Falta alguna función clínica?',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                            color: scheme.onTertiaryContainer,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Escríbenos qué herramienta o mejora te ayudaría en consulta veterinaria o reporta cualquier detalle.',
                    style: TextStyle(
                      fontSize: 13,
                      color: scheme.onTertiaryContainer,
                    ),
                  ),
                  const SizedBox(height: 12),
                  FilledButton.tonalIcon(
                    onPressed: () {
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => const FeedbackSupportScreen(
                            initialCategory: 'feature_request',
                          ),
                        ),
                      );
                    },
                    icon: const Icon(Icons.rate_review_rounded, size: 18),
                    label: const Text('Sugerir mejora o reportar problema'),
                  ),
                ],
              ),
            ),
          ),
        ],
        const SizedBox(height: 20),
        Text(
          'Diseño Material You',
          style: TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w700,
            color: scheme.onSurface,
          ),
        ),
        const SizedBox(height: 10),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Color Dinámico (Paleta Material 3)',
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    for (var i = 0; i < AppTheme.palettes.length; i++)
                      ChoiceChip(
                        avatar: CircleAvatar(
                          backgroundColor: AppTheme.palettes[i].seedColor,
                          radius: 10,
                        ),
                        label: Text(AppTheme.palettes[i].name),
                        selected: user.themeSeedIndex == i,
                        onSelected: (_) =>
                            auth.updateProfile(themeSeedIndex: i),
                      ),
                  ],
                ),
                const SizedBox(height: 18),
                const Text(
                  'Modo de apariencia',
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 10),
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(
                      value: 'light',
                      icon: Icon(Icons.light_mode_rounded),
                      label: Text('Claro'),
                    ),
                    ButtonSegment(
                      value: 'dark',
                      icon: Icon(Icons.dark_mode_rounded),
                      label: Text('Oscuro'),
                    ),
                    ButtonSegment(
                      value: 'system',
                      icon: Icon(Icons.brightness_auto_rounded),
                      label: Text('Sistema'),
                    ),
                  ],
                  selected: {user.themeMode},
                  onSelectionChanged: (set) =>
                      auth.updateProfile(themeMode: set.first),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 20),
        Text(
          'Cuenta, Respaldo y Privacidad',
          style: TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w700,
            color: scheme.onSurface,
          ),
        ),
        const SizedBox(height: 10),
        Card(
          child: Column(
            children: [
              if (auth.isFirebaseBackend) ...[
                const ListTile(
                  leading: Icon(Icons.cloud_done_rounded),
                  title: Text('Sincronización en la nube'),
                  subtitle: Text('Firebase Cloud activo (us-central1)'),
                ),
                const Divider(height: 1),
              ] else if (isDev) ...[
                ListTile(
                  leading: const Icon(Icons.dns_rounded),
                  title: const Text('Configurar servidor y base de datos'),
                  subtitle: Text(auth.isServerConnected
                      ? 'Sincronización con servidor activa (DEV)'
                      : 'Modo local activo (DEV)'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => openServerConfigDialog(context),
                ),
                const Divider(height: 1),
              ],
              ListTile(
                leading: const Icon(Icons.download_rounded),
                title: const Text('Exportar respaldo JSON de mis mascotas'),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () async {
                  final jsonStr = await petProvider.exportBackupJsonAsync();
                  await Clipboard.setData(ClipboardData(text: jsonStr));
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        behavior: SnackBarBehavior.floating,
                        content:
                            Text('Respaldo JSON copiado al portapapeles'),
                      ),
                    );
                  }
                },
              ),
              const Divider(height: 1),
              ListTile(
                leading: const Icon(Icons.support_agent_rounded),
                title: const Text('Soporte y Sugerencias'),
                subtitle: Text(user.isVet
                    ? 'Proponer funciones clínicas, reportar fallos y ver respuestas'
                    : 'Reportar un inconveniente o enviar sugerencias'),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => FeedbackSupportScreen(
                        initialCategory:
                            user.isVet ? 'feature_request' : 'bug',
                      ),
                    ),
                  );
                },
              ),
              const Divider(height: 1),
              ListTile(
                leading: const Icon(Icons.privacy_tip_outlined),
                title: const Text('Política de Privacidad'),
                subtitle: const Text('Uso de datos, permisos y aviso veterinario'),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => const LegalPrivacyScreen(),
                    ),
                  );
                },
              ),
              const Divider(height: 1),
              ListTile(
                leading: Icon(Icons.logout_rounded, color: scheme.onSurface),
                title: const Text('Cerrar sesión'),
                subtitle: const Text(
                    'Cambiar de usuario o iniciar sesión con otra cuenta'),
                onTap: auth.logout,
              ),
              const Divider(height: 1),
              ListTile(
                leading: Icon(Icons.delete_forever_rounded, color: scheme.error),
                title: Text(
                  'Eliminar mi cuenta',
                  style: TextStyle(
                    color: scheme.error,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                subtitle: const Text(
                    'Borra permanentemente tu cuenta, mascotas y archivos'),
                onTap: () => _confirmDeleteAccount(context, auth),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildStatCard(
    ColorScheme scheme, {
    required IconData icon,
    required String value,
    required String label,
  }) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: scheme.secondaryContainer,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Icon(icon, color: scheme.onSecondaryContainer),
            ),
            const SizedBox(width: 12),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  value,
                  style: TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w800,
                    color: scheme.onSurface,
                  ),
                ),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 12,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _EditProfileDialog extends StatefulWidget {
  final String initialName;
  final String initialPhone;

  const _EditProfileDialog({
    required this.initialName,
    required this.initialPhone,
  });

  @override
  State<_EditProfileDialog> createState() => _EditProfileDialogState();
}

class _EditProfileDialogState extends State<_EditProfileDialog> {
  late final TextEditingController _nameController;
  late final TextEditingController _phoneController;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(text: widget.initialName);
    _phoneController = TextEditingController(text: widget.initialPhone);
  }

  @override
  void dispose() {
    _nameController.dispose();
    _phoneController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Editar Perfil'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _nameController,
            decoration: const InputDecoration(
              labelText: 'Nombre completo',
              prefixIcon: Icon(Icons.badge_rounded),
            ),
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _phoneController,
            decoration: const InputDecoration(
              labelText: 'Teléfono',
              prefixIcon: Icon(Icons.call_rounded),
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(
            context,
            (name: _nameController.text, phone: _phoneController.text),
          ),
          child: const Text('Guardar'),
        ),
      ],
    );
  }
}
