import 'package:flutter/material.dart';
import '../../../app/app_scope.dart';
import '../../../core/widgets/govia_widgets.dart';
import '../../../domain/models.dart';

/// A local copy is not a live trip or a grant of server access.
class DownloadedTripScreen extends StatelessWidget {
  const DownloadedTripScreen({super.key, required this.tripId, required this.session});
  final String tripId;
  final int session;

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final trip = state.tripSessionGeneration == session
        ? state.downloadedTrips.where((item) => item.id == tripId).firstOrNull : null;
    final saved = state.tripDownloadedAt(tripId);
    return Scaffold(
      appBar: AppBar(title: Text(trip?.name ?? 'Nedlastet tur')),
      body: trip == null ? const Center(child: Text('Ingen lokal kopi tilgjengelig.')) : ListView(
        padding: const EdgeInsets.all(18),
        children: [
          const Text('Tilgjengelig offline · Skrivebeskyttet'),
          if (saved != null) Text('Sist nedlastet: ${saved.toLocal().toString().substring(0, 16)}'),
          const SizedBox(height: 12),
          Text('${trip.start} → ${trip.end}', style: Theme.of(context).textTheme.titleLarge),
          Text('${trip.startDate.toLocal().toString().substring(0, 10)} – ${trip.endDate.toLocal().toString().substring(0, 10)}'),
          const SizedBox(height: 12),
          TripDownloadActions(tripId: tripId, localView: true),
          const SizedBox(height: 12),
          Text('Etapper (${trip.stages.length})', style: Theme.of(context).textTheme.titleLarge),
          for (final stage in trip.stages) _DownloadedStage(stage: stage),
          const SizedBox(height: 12),
          Text('Deltakere (${trip.participants.length})', style: Theme.of(context).textTheme.titleLarge),
          for (final person in trip.participants) ListTile(title: Text(person.name)),
          const Text('Reisedokument er ikke tilgjengelig i denne versjonen. Kartområder og medier lastes ned separat.'),
        ],
      ),
    );
  }
}

class _DownloadedStage extends StatelessWidget {
  const _DownloadedStage({required this.stage});
  final Stage stage;
  @override
  Widget build(BuildContext context) {
    final route = stage.routeCandidates.where((r) => r.id == stage.officialRouteId).firstOrNull ??
        stage.routeCandidates.where((r) => r.official).firstOrNull ?? stage.routeCandidates.firstOrNull;
    return Card(child: ExpansionTile(
      title: Text('${stage.start} → ${stage.end}'),
      subtitle: Text('Dag ${stage.day} · ${transportLabel(stage.transport)} · ${(stage.distanceMeters / 1000).toStringAsFixed(1)} km'),
      children: [
        if (route != null && route.geometry.isNotEmpty)
          RouteMapCard(points: route.geometry, waypoints: stage.waypoints),
        for (final point in stage.waypoints) ListTile(
          title: Text(point.name), subtitle: Text([point.category, point.note].where((s) => s.isNotEmpty).join(' · '))),
      ],
    ));
  }
}

class TripDownloadActions extends StatelessWidget {
  const TripDownloadActions({super.key, required this.tripId, this.localView = false});
  final String tripId;
  final bool localView;

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final session = state.tripSessionGeneration;
    final saved = state.tripDownloadedAt(tripId);
    Future<void> run(bool remove) async {
      try {
        if (remove) {
          final confirmed = await showDialog<bool>(context: context, builder: (context) => AlertDialog(
            title: const Text('Fjern lokal nedlasting?'),
            content: const Text('Dette sletter bare den lokale kopien, ikke selve turen.'),
            actions: [TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Avbryt')),
              TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('Fjern'))],
          ));
          if (confirmed != true || !context.mounted || session != state.tripSessionGeneration) return;
          await state.removeDownloadedTrip(tripId);
        } else {
          await state.downloadCompleteTrip(tripId);
        }
        if (!context.mounted || session != state.tripSessionGeneration) return;
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(remove ? 'Lokal kopi fjernet.' : 'Turen er tilgjengelig offline.')));
        if (remove && localView) Navigator.pop(context);
      } catch (_) {
        if (!context.mounted || session != state.tripSessionGeneration) return;
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Handlingen feilet. Prøv igjen.')));
      }
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      OutlinedButton.icon(onPressed: state.tripDownloadBusy ? null : () => run(false),
        icon: const Icon(Icons.download_outlined), label: Text(saved == null ? 'Last ned komplett tur' : 'Oppdater nedlastet tur')),
      if (state.tripDownloadBusy) const LinearProgressIndicator(),
      if (saved != null && !localView) TextButton.icon(
        onPressed: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => DownloadedTripScreen(tripId: tripId, session: session))),
        icon: const Icon(Icons.offline_pin), label: const Text('Åpne nedlastet tur')),
      if (saved != null) TextButton(onPressed: state.tripDownloadBusy ? null : () => run(true), child: const Text('Fjern lokal nedlasting')),
      if (!localView) const Text('Lagrer turdata lokalt. Reisedokument, kartområder og medier er ikke inkludert.'),
    ]);
  }
}
