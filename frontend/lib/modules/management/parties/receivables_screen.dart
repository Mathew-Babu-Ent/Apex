import 'package:flutter/material.dart';
import 'parties_workspace_screen.dart';

/// Dedicated **Receivables** page (Customer Parties, AR 1200 Sub-Ledgers & Aging).
class ReceivablesScreen extends StatelessWidget {
  final Function(String) onNavigate;

  const ReceivablesScreen({super.key, required this.onNavigate});

  @override
  Widget build(BuildContext context) {
    return PartiesWorkspaceScreen(
      mode: PartyWorkspaceMode.receivables,
      onNavigate: onNavigate,
    );
  }
}
