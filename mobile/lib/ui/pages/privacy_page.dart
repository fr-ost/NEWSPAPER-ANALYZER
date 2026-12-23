import 'package:material_ui/material_ui.dart';

import '../widgets/legal_text.dart';

/// The privacy policy, kept in the app.
class PrivacyPage extends StatelessWidget {
  const PrivacyPage({super.key});

  @override
  Widget build(BuildContext context) => const LegalPage('privacy');
}
