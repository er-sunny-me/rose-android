import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rose_agent/state/agent_controller.dart';
import 'package:rose_agent/ui/widgets/provider_settings_card.dart';

void main() {
  testWidgets(
    'provider card: sirf chuna provider dikhta hai, tap par list khulti hai',
    (tester) async {
      final controller = AgentController();
      tester.view.physicalSize = const Size(800, 4000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: AnimatedBuilder(
                animation: controller,
                builder: (context, _) => Column(
                children: [
                  ProviderSettingsCard(controller: controller),
                  VoiceProviderCard(controller: controller),
                ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      // Band haalat: sirf chuna hua provider (default Mercury) ek
      // row me hai, poori list direct nahi dikhti.
      expect(find.text('Inception Mercury (purana default)'), findsWidgets);
      expect(find.text('Badlo'), findsNWidgets(2));
      for (final label in [
        'Google Gemini',
        'NVIDIA NIM',
        'OpenRouter',
        'Cloudflare Workers AI',
        'Z.ai',
        'Custom provider',
      ]) {
        expect(find.text(label), findsNothing, reason: label);
      }
      // Voice switch: sirf chuna hua (Gemini Live default) ek row
      // me dikhta hai, baaki list tap par khulti hai.
      expect(find.text('Live Voice'), findsOneWidget);
      expect(find.text('Gemini Live'), findsOneWidget);
      expect(find.text('OpenAI Realtime'), findsNothing);
      expect(find.text('Mercury Voice'), findsNothing);
      expect(find.text('Badlo'), findsNWidgets(2));

      // Row par tap: bottom sheet me poori list khulti hai.
      await tester.tap(find.text('Badlo').first);
      await tester.pumpAndSettle();
      for (final label in [
        'Google Gemini',
        'NVIDIA NIM',
        'OpenRouter',
        'Cloudflare Workers AI',
        'Z.ai',
        'Custom provider',
      ]) {
        expect(find.text(label), findsWidgets, reason: label);
      }
      expect(find.textContaining('10,000 Neurons/day'), findsOneWidget);
      expect(find.text('Selected'), findsWidgets);

      // OpenRouter chuno: sheet band, sirf usi ka editor dikhta hai,
      // button labels chhote hain (wrap nahi hote).
      await tester.tap(find.text('OpenRouter').last);
      await tester.pumpAndSettle();
      expect(find.text('OpenRouter settings'), findsOneWidget);
      expect(find.text('OpenRouter API Key'), findsOneWidget);
      expect(find.text('Test'), findsOneWidget);
      expect(find.text('Models'), findsOneWidget);
      expect(find.text('Test connection'), findsNothing);
      expect(find.text('Fetch models'), findsNothing);
      expect(find.text('Cloudflare Workers AI'), findsNothing);

      // Voice row tap: list me teeno provider, testing labels ke saath.
      await tester.tap(find.text('Gemini Live'));
      await tester.pumpAndSettle();
      expect(find.text('Voice provider chuno'), findsOneWidget);
      expect(find.text('OpenAI Realtime'), findsOneWidget);
      expect(find.text('Mercury Voice'), findsOneWidget);
      expect(find.text('Testing phase'), findsNWidgets(2));
      expect(
        find.textContaining('100M free tokens'),
        findsOneWidget,
      );

      // Mercury chuno: sirf Mercury config dikhta hai.
      await tester.tap(find.text('Mercury Voice'));
      await tester.pumpAndSettle();
      expect(controller.settings.voiceProviderId, 'mercury');
      expect(find.text('Mercury Voice'), findsOneWidget);
      expect(find.text('Inception API Key'), findsOneWidget);
      expect(find.text('Mercury Voice model'), findsOneWidget);
      expect(find.textContaining('28 Dec 2026'), findsOneWidget);
      expect(find.text('OpenAI API Key'), findsNothing);

      controller.dispose();
      await tester.pumpWidget(const SizedBox());
    },
  );
}
