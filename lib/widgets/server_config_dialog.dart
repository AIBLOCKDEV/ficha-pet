import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:ficha_pet/providers/auth_provider.dart';

class ServerConfigDialog extends StatefulWidget {
  final String initialUrl;

  const ServerConfigDialog({super.key, required this.initialUrl});

  @override
  State<ServerConfigDialog> createState() => _ServerConfigDialogState();
}

class _ServerConfigDialogState extends State<ServerConfigDialog> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialUrl);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Servidor Backend y Base de Datos'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'URL de la API REST para sincronizar usuarios y mascotas en desarrollo:',
            style: TextStyle(fontSize: 13),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _controller,
            decoration: const InputDecoration(
              labelText: 'URL del Servidor API',
              prefixIcon: Icon(Icons.dns_rounded),
              hintText: 'http://192.168.1.X:3000/api',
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
          onPressed: () => Navigator.pop(context, _controller.text),
          child: const Text('Guardar'),
        ),
      ],
    );
  }
}

Future<void> openServerConfigDialog(BuildContext context) async {
  final auth = Provider.of<AuthProvider>(context, listen: false);
  final currentUrl = await auth.currentServerUrl();
  if (!context.mounted) return;

  final updatedUrl = await showDialog<String>(
    context: context,
    builder: (_) => ServerConfigDialog(initialUrl: currentUrl),
  );
  if (updatedUrl == null || !context.mounted) return;

  try {
    await auth.setServerUrl(updatedUrl);
    final connected = await auth.testServerConnection();
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          content: Text(
            connected
                ? 'Conectado correctamente al servidor'
                : 'URL guardada (sin respuesta aún en esa dirección)',
          ),
        ),
      );
    }
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('$e'.replaceFirst('Bad state: ', ''))),
      );
    }
  }
}
