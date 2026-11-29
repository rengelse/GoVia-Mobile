import 'package:flutter/material.dart';
import '../../../app/app_routes.dart';
import '../../../app/app_scope.dart';
import '../../../core/widgets/govia_widgets.dart';
import '../../../domain/models.dart';
import 'media_workspace_layout.dart';

class MediaUploadArgs {
  const MediaUploadArgs({this.tripId, this.stageId});
  final String? tripId;
  final String? stageId;

  factory MediaUploadArgs.forStage(String stageId, List<Trip> trips) {
    final parents = trips.where((trip) => trip.stages.any((stage) => stage.id == stageId)).toList();
    return MediaUploadArgs(tripId: parents.length == 1 ? parents.single.id : null, stageId: stageId);
  }
}

// The route is tied to the account that opened it. No draft is persisted.
class MediaUploadWorkspace extends StatefulWidget {
  const MediaUploadWorkspace({super.key, this.args = const MediaUploadArgs()});
  final MediaUploadArgs args;

  @override
  State<MediaUploadWorkspace> createState() => _MediaUploadWorkspaceState();
}

class _MediaUploadWorkspaceState extends State<MediaUploadWorkspace> {
  String? _owner;
  bool _initialized = false;
  bool _invalidated = false;

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final current = state.auth.user?.id;
    if (!_initialized) {
      _owner = current;
      _initialized = true;
    }
    if (_owner != current || !state.auth.signedIn || current == null) {
      _invalidated = true;
    }
    if (_invalidated) {
      return const MediaWorkspaceLayout(title: 'Last opp medier', children: [
        MediaWorkspaceNotice('Logg inn og åpne medieopplasting på nytt.'),
      ]);
    }
    final owner = _owner!;
    return MediaUploadScreen(
      args: widget.args,
      loadTrips: () => state.loadMediaWorkspaceTrips(owner),
      loadStages: (id) => state.loadMediaWorkspaceStages(owner, id),
    );
  }
}

enum _Destination { privateCloud, shared }

class MediaUploadScreen extends StatefulWidget {
  const MediaUploadScreen({super.key, required this.loadTrips, required this.loadStages, this.args = const MediaUploadArgs()});
  final Future<List<Trip>> Function() loadTrips;
  final Future<List<Stage>> Function(String tripId) loadStages;
  final MediaUploadArgs args;

  @override
  State<MediaUploadScreen> createState() => _MediaUploadScreenState();
}

class _MediaUploadScreenState extends State<MediaUploadScreen> {
  _Destination _destination = _Destination.shared;
  bool _wifiOnly = true;
  List<Trip> _trips = const [];
  List<Stage> _stages = const [];
  String? _tripId;
  String? _stageId;
  bool _loadingTrips = true;
  bool _loadingStages = false;
  bool _tripError = false;
  bool _stageError = false;
  bool _missingContext = false;
  int _tripRequest = 0;
  int _stageRequest = 0;

  @override
  void initState() {
    super.initState();
    _loadTrips();
  }

  Future<void> _loadTrips() async {
    final request = ++_tripRequest;
    ++_stageRequest;
    setState(() {
      _loadingTrips = true;
      _tripError = false;
      _trips = const [];
      _tripId = null;
      _stages = const [];
      _stageId = null;
      _loadingStages = false;
      _stageError = false;
      _missingContext = false;
    });
    try {
      final trips = await widget.loadTrips();
      if (!mounted || request != _tripRequest) return;
      final requested = widget.args.tripId;
      final exists = requested != null && trips.any((trip) => trip.id == requested);
      setState(() {
        _trips = trips;
        _loadingTrips = false;
        _missingContext = !exists && (requested != null || widget.args.stageId != null);
      });
      if (exists) await _selectTrip(requested, initialStage: widget.args.stageId);
    } catch (_) {
      if (!mounted || request != _tripRequest) return;
      setState(() { _loadingTrips = false; _tripError = true; });
    }
  }

  Future<void> _selectTrip(String? id, {String? initialStage}) async {
    final request = ++_stageRequest;
    setState(() {
      _tripId = id;
      _stageId = null;
      _stages = const [];
      _stageError = false;
      _loadingStages = id != null;
      _missingContext = false;
    });
    if (id == null) return;
    try {
      final stages = await widget.loadStages(id);
      if (!mounted || request != _stageRequest || _tripId != id) return;
      setState(() {
        _stages = stages;
        _loadingStages = false;
        _stageId = stages.any((stage) => stage.id == initialStage) ? initialStage : null;
        _missingContext = initialStage != null && _stageId == null;
      });
    } catch (_) {
      if (!mounted || request != _stageRequest || _tripId != id) return;
      setState(() { _loadingStages = false; _stageError = true; });
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return MediaWorkspaceLayout(title: 'Last opp medier', actions: [
      IconButton(tooltip: 'Overføringer', icon: const Icon(Icons.history),
        onPressed: () => Navigator.pushNamed(context, AppRoutes.mediaTransfers)),
    ], children: [
      const SectionTitle('Velg medier'),
      Card(child: Padding(padding: const EdgeInsets.all(14), child: Column(children: [
        Row(children: [
          Expanded(child: _sourceButton(Icons.camera_alt_outlined, 'Kamera')),
          const SizedBox(width: 10),
          Expanded(child: _sourceButton(Icons.photo_library_outlined, 'Galleri')),
        ]),
        const SizedBox(height: 12),
        Row(children: [
          const Expanded(child: Text('0 valgte filer')),
          TextButton(onPressed: null, child: const Text('Fjern alle')),
        ]),
        const MediaWorkspaceNotice('Kamera og galleri aktiveres i neste utviklingsfase.'),
      ]))),
      const SizedBox(height: 18),
      const SectionTitle('Lagringssted'),
      _destinationCard(context, _Destination.privateCloud, Icons.cloud_outlined, 'Privat skylagring', 'Kun tilgjengelig for deg'),
      const SizedBox(height: 10),
      _destinationCard(context, _Destination.shared, Icons.group_outlined, 'Del med tur', 'GoVias felleslagring'),
      const SizedBox(height: 12),
      if (_destination == _Destination.shared) _sharedOptions() else Card(child: Padding(
        padding: const EdgeInsets.all(14), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const ListTile(contentPadding: EdgeInsets.zero, leading: Icon(Icons.cloud_outlined), title: Text('Personlig skykonto'), subtitle: Text('Ingen konto tilgjengelig')),
          const Divider(),
          const ListTile(contentPadding: EdgeInsets.zero, leading: Icon(Icons.folder_outlined), title: Text('Målmappe'), subtitle: Text('Velges etter tilkobling')),
          OutlinedButton.icon(onPressed: () => Navigator.pushNamed(context, AppRoutes.mediaCloudAccounts), icon: const Icon(Icons.settings_outlined), label: const Text('Skykontoer')),
        ]),
      )),
      const SizedBox(height: 12),
      SwitchListTile(contentPadding: EdgeInsets.zero, secondary: Icon(Icons.wifi, color: colors.primary),
        title: const Text('Last kun opp via Wi-Fi'), value: _wifiOnly, onChanged: (value) => setState(() => _wifiOnly = value)),
      const SizedBox(height: 10),
      FilledButton.icon(onPressed: null, icon: const Icon(Icons.upload), label: const Text('Start opplasting')),
      const MediaWorkspaceNotice('Arbeidsflaten er klar for videre utvikling. Opplasting er ikke aktivert i denne versjonen.'),
    ]);
  }

  Widget _sourceButton(IconData icon, String label) => OutlinedButton(
    style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 14),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
    onPressed: null,
    child: Column(mainAxisSize: MainAxisSize.min, children: [Icon(icon, size: 28), const SizedBox(height: 8), Text(label)]),
  );

  Widget _destinationCard(BuildContext context, _Destination value, IconData icon, String title, String subtitle) {
    final colors = Theme.of(context).colorScheme;
    final selected = _destination == value;
    return Card(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: selected ? colors.primary : Theme.of(context).dividerColor)),
      clipBehavior: Clip.antiAlias,
      child: Semantics(selected: selected, child: ListTile(
        key: ValueKey(value.name),
        leading: Icon(icon, color: colors.primary), title: Text(title), subtitle: Text(subtitle),
        trailing: Icon(selected ? Icons.radio_button_checked : Icons.radio_button_off, color: selected ? colors.primary : colors.onSurfaceVariant),
        onTap: () => setState(() => _destination = value),
      )),
    );
  }

  Widget _sharedOptions() => Card(child: Padding(
    padding: const EdgeInsets.all(14), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (_loadingTrips) const LinearProgressIndicator() else if (_tripError) ...[
        const MediaWorkspaceNotice('Kunne ikke hente turer. Kontroller nettverket.'),
        OutlinedButton(onPressed: _loadTrips, child: const Text('Prøv igjen')),
      ] else if (_trips.isEmpty) const MediaWorkspaceNotice('Ingen turer tilgjengelig.') else
        DropdownButtonFormField<String>(
          key: ValueKey('trip-$_tripId-$_tripRequest'),
          initialValue: _tripId, isExpanded: true,
          decoration: const InputDecoration(labelText: 'Tur', prefixIcon: Icon(Icons.route_outlined)),
          hint: const Text('Velg tur'),
          items: [for (final trip in _trips) DropdownMenuItem(value: trip.id, child: Text(trip.name, overflow: TextOverflow.ellipsis))],
          onChanged: _selectTrip,
        ),
      if (_tripId != null) ...[
        const SizedBox(height: 12),
        if (_loadingStages) const LinearProgressIndicator() else if (_stageError) ...[
          const MediaWorkspaceNotice('Kunne ikke hente etapper.'),
          OutlinedButton(onPressed: () => _selectTrip(_tripId), child: const Text('Prøv igjen')),
        ] else DropdownButtonFormField<String>(
          key: ValueKey('stage-$_tripId-$_stageId-$_stageRequest'),
          initialValue: _stageId ?? '', isExpanded: true,
          decoration: const InputDecoration(labelText: 'Etappe (valgfritt)', prefixIcon: Icon(Icons.place_outlined)),
          items: [const DropdownMenuItem(value: '', child: Text('Hele turen')),
            for (final stage in _stages) DropdownMenuItem(value: stage.id, child: Text(stage.name.trim().isEmpty ? 'Etappe ${stage.order + 1}' : stage.name, overflow: TextOverflow.ellipsis))],
          onChanged: (value) => setState(() => _stageId = value == '' ? null : value),
        ),
      ],
      if (_missingContext) const MediaWorkspaceNotice('Turen eller etappen kunne ikke forhåndsvelges. Velg riktig tur og etappe.'),
    ]),
  ));
}
