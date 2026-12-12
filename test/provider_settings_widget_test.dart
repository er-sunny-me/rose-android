import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rose_agent/state/agent_controller.dart';
import 'package:rose_agent/ui/widgets/provider_settings_card.dart';

void main() {
  testWidgets('provider card: clean list, selected row, custom card',
      (tester) async {
    final controller = AgentController();
    tester.view.physicalSize = const Size(800, 4000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: Column(
            children: [
              ProviderSettingsCard(controller: controller),
              VoiceProviderCard(controller: controller),
            ],
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    // Five presets + Custom + legacy default, one list.
    for (final label in [
      'Inception Mercury (purana default)',
      'Google Gemini',
      'NVIDIA NIM',
      'OpenRouter',
      'Cloudflare Workers AI',
      'Z.ai',
      'Custom provider',
    ]) {
      expect(find.text(label), findsWidgets, reason: label);
    }
    // Free-limit line visible, chosen provider marked.
    expect(find.textContaining('10,000 Neurons/day'), findsOneWidget);
    expect(find.text('Selected'), findsWidgets);
    // Voice: Gemini default + OpenAI Realtime testing label.
    expect(find.text('Gemini Live'), findsOneWidget);
    expect(find.text('OpenAI Realtime'), findsOneWidget);
    expect(find.text('Testing phase'), findsOneWidget);
    controller.dispose();
    await tester.pumpWidget(const SizedBox());
  });
}
