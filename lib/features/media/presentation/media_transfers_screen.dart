import 'package:flutter/material.dart';
import '../../../app/app_scope.dart';
import '../../../core/widgets/govia_widgets.dart';
import '../data/media_selection.dart';
import '../data/shared_media_transfers.dart';
import 'media_workspace_layout.dart';

class SharedTransferTile extends StatelessWidget {
  const SharedTransferTile({super.key, required this.job, this.actions = const []});
  final SharedTransfer job;
  final List<Widget> actions;
  @override
  Widget build(BuildContext context) {
    final label = switch (job.state) {
      'complete' => 'Fullført', 'cancelled' => 'Avbrutt', 'failed' => 'Feilet', 'paused' => 'På pause',
      'sending' => 'Laster opp', 'verifying' => 'Verifiserer', 'preparing' => 'Klargjør', _ => 'Venter',
    };
    return Card(child: Padding(padding: const EdgeInsets.all(14), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      ListTile(contentPadding: EdgeInsets.zero, leading: Icon(job.mime.startsWith('video/') ? Icons.movie_outlined : Icons.image_outlined),
        title: Text(job.name, maxLines: 2, overflow: TextOverflow.ellipsis),
        subtitle: Text('Felles · ${job.tripName}\n$label'),
        trailing: job.state == 'complete' ? const Icon(Icons.check_circle_outline) : null),
      if (!job.terminal) LinearProgressIndicator(value: job.state == 'preparing' || job.state == 'verifying' ? null : job.offset / job.bytes),
      Text('${mediaSize(job.offset)} av ${mediaSize(job.bytes)}'),
      if (job.notice != null) MediaWorkspaceNotice(job.notice!),
      if (actions.isNotEmpty) Wrap(alignment: WrapAlignment.end, spacing: 8, children: actions),
    ])));
  }
}

class MediaTransfersScreen extends StatelessWidget {
  const MediaTransfersScreen({super.key, this.transfers});
  final SharedMediaTransfers? transfers;

  @override
  Widget build(BuildContext context) {
    final controller = transfers;
    if (controller == null) {
      return const MediaWorkspaceLayout(title: 'Overføringer', children: [
        SectionTitle('Pågående'),
        Card(child: ListTile(leading: Icon(Icons.cloud_upload_outlined), title: Text('Ingen pågående overføringer'))),
        SizedBox(height: 18), SectionTitle('Fullført'),
        Card(child: ListTile(leading: Icon(Icons.history), title: Text('Ingen fullførte overføringer'))),
      ]);
    }
    // Rebuild on auth changes even when the underlying upload route is covered.
    AppScope.of(context);
    return ListenableBuilder(listenable: controller, builder: (context, _) {
      if (!controller.isCurrent()) return const MediaWorkspaceLayout(title: 'Overføringer', children: [MediaWorkspaceNotice('Logg inn og åpne medieopplasting på nytt.')]);
      final pending = controller.jobs.where((j) => !j.terminal).toList();
      final complete = controller.jobs.where((j) => j.terminal).toList().reversed;
      return MediaWorkspaceLayout(title: 'Overføringer', children: [
        const SectionTitle('Pågående'),
        if (controller.message != null) MediaWorkspaceNotice(controller.message!),
        if (!controller.loaded && !controller.busy) OutlinedButton(onPressed: controller.load, child: const Text('Prøv igjen')),
        if (pending.isEmpty) const Card(child: ListTile(leading: Icon(Icons.cloud_upload_outlined), title: Text('Ingen pågående overføringer'))),
        for (final job in pending) SharedTransferTile(job: job, actions: [
          if (controller.busy && controller.active?.id == job.id)
            TextButton(onPressed: controller.pause, child: const Text('Pause')),
          if (!controller.busy && controller.loaded) ...[
            TextButton(onPressed: () => controller.resume(job.id), child: const Text('Fortsett')),
            TextButton(onPressed: () async {
              final confirm = await showDialog<bool>(context: context, builder: (context) => AlertDialog(
                title: const Text('Avbryt overføring?'), content: const Text('En eventuell uferdig serverkopi fjernes. Originalfilen beholdes.'),
                actions: [TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Behold')),
                  TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('Avbryt overføring'))],
              ));
              if (confirm == true && context.mounted && controller.isCurrent()) await controller.discard(job.id);
            }, child: const Text('Avbryt')),
          ],
        ]),
        const SizedBox(height: 18), const SectionTitle('Fullført'),
        if (complete.isEmpty) const Card(child: ListTile(leading: Icon(Icons.history), title: Text('Ingen fullførte overføringer'))),
        for (final job in complete) SharedTransferTile(job: job),
        const MediaWorkspaceNotice('Automatisk bakgrunnsoverføring er ikke aktivert. Fortsett manuelt når appen og kildefilen er tilgjengelig.'),
      ]);
    });
  }
}
