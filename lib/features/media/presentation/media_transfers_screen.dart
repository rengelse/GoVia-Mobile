import 'package:flutter/material.dart';
import '../../../app/app_scope.dart';
import '../../../core/widgets/govia_widgets.dart';
import '../data/media_selection.dart';
import '../data/shared_media_transfers.dart';
import 'media_workspace_layout.dart';

Future<void> confirmMediaCancellation(BuildContext context, SharedMediaTransfers controller, {String? id}) async {
  final confirm = await showDialog<bool>(context: context, builder: (context) => AlertDialog(
    title: Text(id == null ? 'Avbryt alle opplastinger?' : 'Avbryt opplasting?'),
    content: const Text('Uferdige overføringer stoppes og ryddes opp på serveren. Ferdige medier og originalfilene beholdes.'),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Behold')),
      TextButton(onPressed: () => Navigator.pop(context, true), child: Text(id == null ? 'Avbryt alle' : 'Avbryt fil')),
    ],
  ));
  if (confirm != true || !context.mounted || !controller.isCurrent()) return;
  if (id == null) {
    await controller.discardAll();
  } else {
    await controller.discard(id);
  }
}

class SharedTransferTile extends StatelessWidget {
  const SharedTransferTile({super.key, required this.job, this.controller, this.actions = const []});
  final SharedTransfer job;
  final SharedMediaTransfers? controller;
  final List<Widget> actions;
  @override
  Widget build(BuildContext context) {
    final label = job.cancelRequested ? 'Avbryter / opprydding' : switch (job.state) {
      'complete' => 'Fullført', 'cancelled' => 'Avbrutt', 'duplicate' => 'Allerede lastet opp', 'failed' => 'Feilet', 'paused' => 'På pause',
      'sending' => 'Laster opp', 'verifying' => 'Verifiserer', 'preparing' => 'Klargjør', _ => 'Venter',
    };
    final engine = controller;
    return Card(child: Padding(padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      ListTile(contentPadding: EdgeInsets.zero, dense: true,
        leading: Icon(job.mime.startsWith('video/') ? Icons.movie_outlined : Icons.image_outlined),
        title: Text(job.name, maxLines: 2, overflow: TextOverflow.ellipsis),
        subtitle: Text('$label · ${job.tripName}'),
        trailing: job.state == 'complete' || job.state == 'duplicate' ? const Icon(Icons.check_circle_outline) : engine != null && engine.canCancel && !job.terminal && !job.cancelRequested
          ? IconButton(tooltip: 'Avbryt ${job.name}', icon: Icon(Icons.cancel_outlined, color: Theme.of(context).colorScheme.error),
              onPressed: () => confirmMediaCancellation(context, engine, id: job.id)) : null),
      if (!job.terminal && !job.cancelRequested) ...[
        LinearProgressIndicator(value: job.state == 'preparing' || job.state == 'verifying' ? null : job.offset / job.bytes),
        const SizedBox(height: 4),
        Text('${mediaSize(job.offset)} av ${mediaSize(job.bytes)}', style: Theme.of(context).textTheme.bodySmall),
      ],
      if (job.notice != null && job.state != 'duplicate') MediaWorkspaceNotice(job.notice!),
      if (actions.isNotEmpty) Wrap(alignment: WrapAlignment.end, spacing: 8, children: actions),
    ])));
  }
}

/// Shared summary and queue controls for both media workspaces.
class SharedQueueOverview extends StatelessWidget {
  const SharedQueueOverview({super.key, required this.controller});
  final SharedMediaTransfers controller;

  @override
  Widget build(BuildContext context) {
    final summary = controller.summary;
    return Card(child: Padding(padding: const EdgeInsets.all(14), child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SectionTitle('Samlet fremdrift', trailing: Text('${(summary.fraction * 100).round()} %', style: Theme.of(context).textTheme.titleMedium)),
        Text('${summary.completed} av ${summary.total} filer fullført'),
        const SizedBox(height: 8),
        LinearProgressIndicator(value: summary.fraction),
        const SizedBox(height: 6),
        Text('${mediaSize(summary.confirmedBytes)} av ${mediaSize(summary.totalBytes)} bekreftet overført'),
        Wrap(spacing: 12, runSpacing: 4, children: [
          if (summary.running > 0) Text('${summary.running} pågående'),
          if (summary.waiting > 0) Text('${summary.waiting} venter'),
          if (summary.paused > 0) Text('${summary.paused} på pause'),
          if (summary.failed > 0) Text('${summary.failed} feilet'),
          if (summary.cancelled > 0) Text('${summary.cancelled} avbrutt'),
          if (summary.cancelling > 0) Text('${summary.cancelling} avbrytes'),
          if (summary.duplicates > 0) Text('${summary.duplicates} allerede lastet opp'),
        ]),
        if (controller.waitingForNetwork) const MediaWorkspaceNotice('Venter på nettverk. Køen fortsetter automatisk når nettverket er tilgjengelig.'),
        if (controller.queueRunning || controller.waitingForNetwork || controller.recoveryPending || (controller.canCancel && controller.hasCancellableJobs))
          Wrap(spacing: 8, runSpacing: 6, children: [
            if (controller.queueRunning || controller.waitingForNetwork || controller.recoveryPending)
              OutlinedButton.icon(onPressed: controller.pause, icon: const Icon(Icons.pause), label: const Text('Pause')),
            if (controller.canCancel && controller.hasCancellableJobs)
              OutlinedButton.icon(onPressed: () => confirmMediaCancellation(context, controller),
                style: OutlinedButton.styleFrom(foregroundColor: Theme.of(context).colorScheme.error),
                icon: const Icon(Icons.close), label: const Text('Avbryt alle')),
          ]),
        if (controller.canResumeQueue && !controller.waitingForNetwork && !controller.recoveryPending)
          FilledButton.icon(onPressed: controller.resumeQueue, icon: const Icon(Icons.play_arrow), label: Text(controller.hasCancellableJobs ? 'Fortsett køen' : 'Prøv opprydding')),
      ],
    )));
  }
}

class MediaTransfersScreen extends StatefulWidget {
  const MediaTransfersScreen({super.key, this.transfers});
  final SharedMediaTransfers? transfers;

  @override
  State<MediaTransfersScreen> createState() => _MediaTransfersScreenState();
}

class _MediaTransfersScreenState extends State<MediaTransfersScreen> {
  String _historyFilter = 'all';
  @override
  Widget build(BuildContext context) {
    final controller = widget.transfers;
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
      final history = controller.jobs.where((j) => j.terminal && (_historyFilter == 'all' || j.state == _historyFilter)).toList().reversed;
      final active = controller.queueRunning && controller.active?.terminal == false ? controller.active : null;
      return MediaWorkspaceLayout(title: 'Overføringer', children: [
        if (controller.summary.total > 0) SharedQueueOverview(controller: controller),
        const SectionTitle('Pågående'),
        if (controller.message != null) MediaWorkspaceNotice(controller.message!),
        if (!controller.loaded && !controller.busy) OutlinedButton(onPressed: controller.load, child: const Text('Prøv igjen')),
        if (pending.isEmpty) const Card(child: ListTile(leading: Icon(Icons.cloud_upload_outlined), title: Text('Ingen pågående overføringer'))),
        if (active != null) SharedTransferTile(job: active, controller: controller),
        if (pending.any((j) => j.id != active?.id)) const SectionTitle('Venter / krever oppfølging'),
        for (final job in pending.where((j) => j.id != active?.id)) SharedTransferTile(job: job, controller: controller, actions: [
          if (!controller.busy && controller.loaded)
            TextButton(onPressed: () => controller.resume(job.id), child: Text(job.cancelRequested ? 'Prøv opprydding' : 'Fortsett herfra')),
        ]),
        const SizedBox(height: 18), const SectionTitle('Historikk'),
        Wrap(spacing: 6, runSpacing: 4, children: [
          for (final option in const [('all', 'Alle'), ('complete', 'Fullført'), ('cancelled', 'Avbrutt'), ('duplicate', 'Duplikater')])
            ChoiceChip(label: Text(option.$2), selected: _historyFilter == option.$1,
              onSelected: (_) => setState(() => _historyFilter = option.$1)),
        ]),
        if (history.isEmpty) const Card(child: ListTile(leading: Icon(Icons.history), title: Text('Ingen overføringer i utvalget'))),
        for (final job in history) SharedTransferTile(job: job),
        const MediaWorkspaceNotice('GoVia fortsetter og gjenoppretter opplastingen automatisk så langt Android tillater det.'),
      ]);
    });
  }
}
