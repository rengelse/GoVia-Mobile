import 'package:flutter/material.dart';
import '../../../core/widgets/govia_widgets.dart';
import 'media_workspace_layout.dart';

class MediaTransfersScreen extends StatelessWidget {
  const MediaTransfersScreen({super.key});

  @override
  Widget build(BuildContext context) => const MediaWorkspaceLayout(title: 'Overføringer', children: [
    SectionTitle('Pågående'),
    Card(child: ListTile(leading: Icon(Icons.cloud_upload_outlined), title: Text('Ingen pågående overføringer'))),
    SizedBox(height: 18),
    SectionTitle('Fullført'),
    Card(child: ListTile(leading: Icon(Icons.history), title: Text('Ingen fullførte overføringer'))),
    SizedBox(height: 14),
    MediaWorkspaceNotice('Overføringsmotor og kø kommer i senere versjoner.'),
  ]);
}
