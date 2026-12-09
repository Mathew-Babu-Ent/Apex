import 'package:flutter/material.dart';
import 'parties_workspace_screen.dart';

/// Dedicated **Payables** page (Supplier Parties, AP 2010 Sub-Ledgers & Aging).
class PayablesScreen extends StatelessWidget {
  final Function(String) onNavigate;

  const PayablesScreen({super.key, required this.onNavigate});

  @override
  Widget build(BuildContext context) {
    return PartiesWorkspaceScreen(
      mode: PartyWorkspaceMode.payables,
      onNavigate: onNavigate,
    );
  }
}
