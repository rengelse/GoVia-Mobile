import 'package:flutter/material.dart';
import '../../participants/presentation/participants_screen.dart';

/// Compatibility route while live position sharing is not available.
class GroupLiveScreen extends StatelessWidget {
  const GroupLiveScreen({super.key, this.tripId});
  final String? tripId;

  @override
  Widget build(BuildContext context) => ParticipantsScreen(tripId: tripId);
}
