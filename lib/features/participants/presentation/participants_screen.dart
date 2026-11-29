import 'package:flutter/material.dart';
import '../../../app/app_routes.dart';
import '../../../app/app_scope.dart';
import '../../../core/widgets/screen_scaffold.dart';

class ParticipantsScreen extends StatelessWidget {
  const ParticipantsScreen({super.key, this.tripId});
  final String? tripId;

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final trip = tripId == null ? state.activeTrip : state.tripById(tripId);
    if (trip == null) {
      return const GoViaScreen(title: 'Deltakere', child: Text('Turen er ikke tilgjengelig.'));
    }
    return GoViaScreen(
      title: 'Deltakere',
      subtitle: trip.name,
      actions: [
        if (!trip.localOnly)
          IconButton(
            tooltip: 'Tur-chat',
            icon: const Icon(Icons.chat_bubble_outline),
            onPressed: () async {
              final session = state.tripSessionGeneration;
              if (state.activeTrip?.id != trip.id) await state.selectTrip(trip);
              if (context.mounted && state.tripSessionGeneration == session && state.activeTrip?.id == trip.id) {
                Navigator.pushNamed(context, AppRoutes.chat);
              }
            },
          ),
      ],
      child: Column(
        children: [
          if (trip.participants.isEmpty) const Text('Ingen deltakere er registrert.'),
          for (final p in trip.participants)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Card(
                child: ListTile(
                  leading: CircleAvatar(
                    foregroundImage: p.avatarUrl?.isNotEmpty == true ? NetworkImage(p.avatarUrl!) : null,
                    child: Text(p.name.isEmpty ? '?' : p.name.characters.first),
                  ),
                  title: Text(p.name.isEmpty ? 'Deltaker' : p.name, style: const TextStyle(fontWeight: FontWeight.w800)),
                  subtitle: Text(p.role == 'owner' ? 'Tureier' : 'Deltaker'),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
