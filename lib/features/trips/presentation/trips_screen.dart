import 'package:flutter/material.dart';

import '../../../app/app_scope.dart';
import '../../../core/theme/govia_theme.dart';
import '../../../domain/models.dart';
import 'downloaded_trip_screen.dart';

// A user-selected filter takes precedence over this automatic initial view.
TripStatus defaultTripStatus(Map<TripStatus, int> counts) {
  for (final status in [TripStatus.active, TripStatus.planned, TripStatus.completed, TripStatus.archived]) {
    if ((counts[status] ?? 0) > 0) return status;
  }
  return TripStatus.planned;
}

class TripsScreen extends StatefulWidget {
  const TripsScreen({super.key, this.initialStatus});
  final TripStatus? initialStatus;

  @override
  State<TripsScreen> createState() => _TripsScreenState();
}

class _TripsScreenState extends State<TripsScreen> {
  TripStatus? _selected;

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final counts = <TripStatus, int>{
      for (final status in TripStatus.values) status: state.trips.where((trip) => trip.status == status).length,
    };
    final selected = _selected ?? widget.initialStatus ?? defaultTripStatus(counts);
    final historical = selected == TripStatus.completed || selected == TripStatus.archived;
    final trips = state.trips.where((trip) => trip.status == selected).toList(growable: false)
      ..sort((a, b) => historical ? b.endDate.compareTo(a.endDate) : b.startDate.compareTo(a.startDate));

    return Scaffold(
      appBar: AppBar(
        title: const Text('Mine turer'),
        actions: [
          IconButton(tooltip: 'Synkroniser', onPressed: state.refreshCloud, icon: const Icon(Icons.sync_rounded)),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: state.refreshCloud,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(18, 10, 18, 36),
          children: [
            Text(
              state.offline ? 'Offline – viser sist lagrede data' : 'Alle dine turer samlet på ett sted',
              style: TextStyle(color: state.offline ? GoViaColors.orange : GoViaColors.muted),
            ),
          const SizedBox(height: 18),
          if (state.downloadedTrips.isNotEmpty) ...[
            Card(child: ExpansionTile(
              leading: const Icon(Icons.offline_pin),
              title: Text('Nedlastede turer (${state.downloadedTrips.length})'),
              children: [for (final trip in state.downloadedTrips) ListTile(
                title: Text(trip.name), subtitle: Text('${trip.start} → ${trip.end}'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => DownloadedTripScreen(tripId: trip.id, session: state.tripSessionGeneration))),
              )],
            )),
            const SizedBox(height: 12),
          ],
          _StatusSelector(counts: counts, selected: selected, onSelected: (value) => setState(() => _selected = value)),
          const SizedBox(height: 22),
          Row(
            children: [
              Expanded(child: Text(_title(selected), style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w900))),
              Text('${trips.length}', style: const TextStyle(color: GoViaColors.muted, fontWeight: FontWeight.w800)),
            ],
          ),
          const SizedBox(height: 10),
          if (trips.isEmpty)
            _EmptyState(status: selected)
          else
            for (final trip in trips) ...[
              _TripCard(
                trip: trip,
                canDelete: state.canDeleteTrip(trip),
                onDelete: () => _deleteTrip(context, trip),
              ),
              const SizedBox(height: 10),
            ],
          ],
        ),
      ),
    );
  }

  Future<void> _deleteTrip(BuildContext context, Trip trip) async {
    final state = AppScope.of(context);
    final session = state.tripSessionGeneration;
    final owner = state.auth.user?.id;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Slette tur?'),
        content: Text('«${trip.name}» og alle data som tilhører turen slettes permanent.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Avbryt')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: GoViaColors.red, foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Slett tur'),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted || state.auth.user?.id != owner || state.tripSessionGeneration != session) return;
    try {
      await state.deleteOwnTrip(trip);
      if (context.mounted && state.auth.user?.id == owner && state.tripSessionGeneration == session) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Turen er slettet.')));
      }
    } catch (error) {
      if (context.mounted && state.auth.user?.id == owner && state.tripSessionGeneration == session) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Kunne ikke slette turen: $error')));
      }
    }
  }

  String _title(TripStatus status) => switch (status) {
        TripStatus.planned => 'Planlagte turer',
        TripStatus.active => 'Pågående turer',
        TripStatus.completed => 'Fullførte turer',
        TripStatus.archived => 'Arkiverte turer',
      };
}

class _StatusSelector extends StatelessWidget {
  const _StatusSelector({required this.counts, required this.selected, required this.onSelected});
  final Map<TripStatus, int> counts;
  final TripStatus selected;
  final ValueChanged<TripStatus> onSelected;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            _chip(TripStatus.active, 'Aktiv'),
            _chip(TripStatus.planned, 'Planlagt'),
            _chip(TripStatus.completed, 'Fullført'),
            _chip(TripStatus.archived, 'Arkiv'),
          ],
        ),
      );

  Widget _chip(TripStatus status, String label) => Padding(
        padding: const EdgeInsets.only(right: 8),
        child: ChoiceChip(
          selected: selected == status,
          onSelected: (_) => onSelected(status),
          label: Text('$label  ${counts[status] ?? 0}'),
        ),
      );
}

class _TripCard extends StatelessWidget {
  const _TripCard({required this.trip, required this.canDelete, required this.onDelete});
  final Trip trip;
  final bool canDelete;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final distanceMeters = trip.stages.fold<int>(0, (sum, stage) => sum + stage.distanceMeters);
    final durationSeconds = trip.stages.fold<int>(0, (sum, stage) => sum + stage.durationSeconds);
    final transport = trip.stages.isEmpty ? null : trip.stages.first.transport;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () async {
          final state = AppScope.of(context);
          final session = state.tripSessionGeneration;
          await state.selectTrip(trip);
          if (context.mounted && state.tripSessionGeneration == session && state.activeTrip?.id == trip.id) {
            Navigator.pushNamed(context, '/trip', arguments: state.activeTrip);
          }
        },
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  CircleAvatar(
                    backgroundColor: GoViaColors.blue.withValues(alpha: .12),
                    child: Icon(_transportIcon(transport), color: GoViaColors.cyan),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(trip.name, style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 17)),
                        const SizedBox(height: 3),
                        Text('${trip.start} → ${trip.end}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: GoViaColors.muted)),
                      ],
                    ),
                  ),
                  if (trip.offlineReady) const Icon(Icons.offline_pin, color: GoViaColors.green, size: 20),
                  if (canDelete)
                    PopupMenuButton<String>(
                      tooltip: 'Flere valg',
                      onSelected: (value) {
                        if (value == 'delete') onDelete();
                      },
                      itemBuilder: (_) => const [
                        PopupMenuItem(
                          value: 'delete',
                          child: Row(
                            children: [
                              Icon(Icons.delete_outline, color: GoViaColors.red),
                              SizedBox(width: 10),
                              Text('Slett tur'),
                            ],
                          ),
                        ),
                      ],
                    ),
                  const Icon(Icons.chevron_right),
                ],
              ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _Metric(icon: Icons.calendar_today_outlined, label: _date(trip.status == TripStatus.completed || trip.status == TripStatus.archived ? trip.endDate : trip.startDate)),
                  _Metric(icon: Icons.route_outlined, label: distanceMeters > 0 ? '${(distanceMeters / 1000).toStringAsFixed(distanceMeters >= 100000 ? 0 : 1)} km' : '${trip.stages.length} etapper'),
                  if (durationSeconds > 0) _Metric(icon: Icons.schedule_outlined, label: _duration(durationSeconds)),
                  _Metric(icon: Icons.group_outlined, label: '${trip.participants.length} deltakere'),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  static String _date(DateTime value) => '${value.day.toString().padLeft(2, '0')}.${value.month.toString().padLeft(2, '0')}.${value.year}';

  static String _duration(int seconds) {
    final minutes = (seconds / 60).round();
    final hours = minutes ~/ 60;
    final rest = minutes % 60;
    return hours > 0 ? '${hours}t ${rest}m' : '${rest}m';
  }

  static IconData _transportIcon(StageTransport? transport) => switch (transport) {
        StageTransport.motorcycle => Icons.two_wheeler,
        StageTransport.car => Icons.directions_car_outlined,
        StageTransport.cycling => Icons.pedal_bike,
        StageTransport.walking => Icons.directions_walk,
        StageTransport.train => Icons.train_outlined,
        StageTransport.ferry => Icons.directions_boat_outlined,
        null => Icons.route_outlined,
      };
}

class _Metric extends StatelessWidget {
  const _Metric({required this.icon, required this.label});
  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        decoration: BoxDecoration(color: GoViaColors.panel2, borderRadius: BorderRadius.circular(999)),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 15, color: GoViaColors.muted),
            const SizedBox(width: 6),
            Text(label, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
          ],
        ),
      );
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.status});
  final TripStatus status;

  @override
  Widget build(BuildContext context) {
    final text = switch (status) {
      TripStatus.planned => 'Ingen planlagte turer. Opprett en ny tur eller hent en tur via QR-kode.',
      TripStatus.active => 'Ingen tur er aktiv akkurat nå.',
      TripStatus.completed => 'Ingen fullførte turer ennå. En tur vises her når siste etappe er fullført.',
      TripStatus.archived => 'Arkivet er tomt.',
    };
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(color: GoViaColors.panel, borderRadius: BorderRadius.circular(16)),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.route_outlined, color: GoViaColors.muted, size: 30),
          const SizedBox(width: 12),
          Expanded(child: Text(text, style: const TextStyle(color: GoViaColors.muted, height: 1.4))),
        ],
      ),
    );
  }
}
