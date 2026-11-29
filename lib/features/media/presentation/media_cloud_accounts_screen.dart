import 'package:flutter/material.dart';
import '../../../core/widgets/govia_widgets.dart';
import 'media_workspace_layout.dart';

class MediaCloudAccountsScreen extends StatelessWidget {
  const MediaCloudAccountsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return MediaWorkspaceLayout(title: 'Skykontoer', children: [
      const SectionTitle('Personlig skylagring'),
      Text('Koble til en personlig skykonto for privat opplasting av bilder og videoer.',
        style: TextStyle(color: colors.onSurfaceVariant)),
      const SizedBox(height: 16),
      const Card(child: Column(children: [
        _ProviderTile('Dropbox'),
        Divider(height: 1, indent: 56),
        _ProviderTile('Google Drive'),
        Divider(height: 1, indent: 56),
        _ProviderTile('OneDrive'),
      ])),
      const SizedBox(height: 16),
      const MediaWorkspaceNotice('Tilkobling av skykontoer kommer i en senere versjon. Ingen konto er tilkoblet i denne arbeidsflaten.'),
      const SizedBox(height: 10),
      const SectionTitle('Privat og sikkert'),
      const MediaWorkspaceNotice('Privat opplasting skal gå direkte til din egen skykonto, uten å bruke GoVias felleslagring.', icon: Icons.shield_outlined),
    ]);
  }
}

class _ProviderTile extends StatelessWidget {
  const _ProviderTile(this.name);
  final String name;

  @override
  Widget build(BuildContext context) => ListTile(
    leading: Icon(Icons.cloud_outlined, color: Theme.of(context).colorScheme.primary),
    title: Text(name),
    subtitle: const Text('Tilkobling ikke tilgjengelig ennå'),
    trailing: const Icon(Icons.lock_outline),
  );
}
