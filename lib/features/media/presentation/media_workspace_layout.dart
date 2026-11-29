import 'package:flutter/material.dart';

// Keep the existing GoVia theme as the single source of visual styling.
// Use a themed AppBar instead of GoViaScreen's fixed dark AppBar in light mode.
class MediaWorkspaceLayout extends StatelessWidget {
  const MediaWorkspaceLayout({super.key, required this.title, required this.children, this.actions, this.header, this.body});

  final String title;
  final List<Widget> children;
  final List<Widget>? actions;
  final Widget? header, body;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(title), actions: actions),
    body: SafeArea(
      top: false,
      child: Column(children: [
        if (header != null) header!,
        Expanded(child: body ?? ListView(
          padding: const EdgeInsets.fromLTRB(18, 10, 18, 24), children: children,
        )),
      ]),
    ),
  );
}

class MediaWorkspaceNotice extends StatelessWidget {
  const MediaWorkspaceNotice(this.message, {super.key, this.icon = Icons.info_outline});
  final String message;
  final IconData icon;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Icon(icon, size: 20, color: Theme.of(context).colorScheme.primary),
      const SizedBox(width: 10),
      Expanded(child: Text(message, style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant))),
    ]),
  );
}
