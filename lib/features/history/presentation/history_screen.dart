import 'package:flutter/material.dart';
import '../../../domain/models.dart';
import '../../trips/presentation/trips_screen.dart';

/// Legacy route retained for compatibility. There is one trip list.
class HistoryScreen extends StatelessWidget {
  const HistoryScreen({super.key});

  @override
  Widget build(BuildContext context) => const TripsScreen(initialStatus: TripStatus.completed);
}
