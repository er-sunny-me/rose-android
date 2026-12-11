import 'package:flutter_test/flutter_test.dart';
import 'package:rose_agent/services/offline_hinglish.dart';

void main() {
  final now = DateTime(2026, 12, 11, 9, 0); // Friday morning

  OfflineCommand parse(String s) => OfflineHinglishParser.parse(s, now: now);

  group('torch', () {
    test('roman on/off', () {
      expect(parse('torch jalao').intent, OfflineIntent.torch);
      expect(parse('torch jalao').toolArgs['enabled'], isTrue);
      expect(parse('flashlight band karo').toolArgs['enabled'], isFalse);
      expect(parse('torch off karo').toolName, 'set_flashlight');
    });

    test('devanagari', () {
      final cmd = parse('टॉर्च जलाओ');
      expect(cmd.intent, OfflineIntent.torch);
      expect(cmd.toolArgs['enabled'], isTrue);
      expect(parse('टॉर्च बंद करो').toolArgs['enabled'], isFalse);
    });
  });

  group('alarm', () {
    test('subah digit time', () {
      final cmd = parse('subah 7 baje ka alarm lagao');
      expect(cmd.intent, OfflineIntent.alarm);
      expect(cmd.toolName, 'set_alarm');
      expect(cmd.slots['hour'], 7);
      expect(cmd.slots['minute'], 0);
    });

    test('hindi number word + shaam', () {
      final cmd = parse('shaam saat baje alarm lagao');
      expect(cmd.slots['hour'], 19);
    });

    test('colon time and saadhe', () {
      expect(parse('alarm 7:30').slots['minute'], 30);
      final half = parse('saadhe saat baje ka alarm lagao');
      expect(half.slots['hour'], 7);
      expect(half.slots['minute'], 30);
    });

    test('devanagari alarm', () {
      final cmd = parse('सुबह सात बजे अलार्म लगाओ');
      expect(cmd.intent, OfflineIntent.alarm);
      expect(cmd.slots['hour'], 7);
    });

    test('missing time asks instead of guessing', () {
      final cmd = parse('alarm lagao');
      expect(cmd.intent, OfflineIntent.alarm);
      expect(cmd.toolName, isNull);
      expect(cmd.spokenHint, contains('kitne baje'));
    });
  });

  group('timer', () {
    test('minutes digit and word', () {
      expect(parse('5 minute ka timer lagao').slots['seconds'], 300);
      expect(parse('paanch minute ka timer').slots['seconds'], 300);
      expect(parse('timer 30 second').slots['seconds'], 30);
    });

    test('aadha ghanta', () {
      expect(parse('aadha ghanta ka timer lagao').slots['seconds'], 1800);
    });
  });

  group('open app', () {
    test('known apps roman + devanagari', () {
      expect(parse('WhatsApp kholo').slots['app'], 'WhatsApp');
      expect(parse('youtube khol do').slots['app'], 'YouTube');
      expect(parse('व्हाट्सएप खोलो').slots['app'], 'WhatsApp');
      expect(parse('play store kholo').slots['app'], 'Play Store');
    });

    test('unknown app passes through', () {
      final cmd = parse('calculator kholo');
      expect(cmd.intent, OfflineIntent.openApp);
      expect(cmd.toolName, 'open_app');
    });
  });

  group('call is confirm-tier', () {
    test('contact extraction + confirmation flag', () {
      final cmd = parse('Rahul ko call karo');
      expect(cmd.intent, OfflineIntent.call);
      expect(cmd.toolName, 'make_call');
      expect(cmd.slots['contact'], 'Rahul');
      expect(cmd.needsConfirmation, isTrue);
    });

    test('devanagari contact', () {
      final cmd = parse('राहुल को कॉल करो');
      expect(cmd.intent, OfflineIntent.call);
      expect(cmd.slots['contact'], 'राहुल');
    });
  });

  group('reminder', () {
    test('kal with time', () {
      final cmd = parse('kal 10 baje yaad dilana meeting hai');
      expect(cmd.intent, OfflineIntent.reminder);
      expect(cmd.toolName, 'create_reminder_or_cron');
      expect(cmd.toolArgs['scheduleValue'], '2026-12-12 10:00');
      expect(cmd.slots['title'], 'Meeting');
    });

    test('relative minutes', () {
      final cmd = parse('10 minute baad yaad dilana paani peena hai');
      expect(cmd.toolArgs['scheduleValue'], '10m');
      expect(cmd.slots['title'], 'Paani peena');
    });
  });

  group('direct answers', () {
    test('battery / time / date / brief / help', () {
      expect(parse('battery kitni hai').intent, OfflineIntent.battery);
      expect(parse('बैटरी कितनी है').intent, OfflineIntent.battery);
      expect(parse('time kya hua hai').intent, OfflineIntent.time);
      expect(parse('kitne baje hain').intent, OfflineIntent.time);
      expect(parse('aaj kaun sa din hai').intent, OfflineIntent.date);
      expect(parse('morning brief sunao').intent, OfflineIntent.morningBrief);
      expect(parse('kya kya kar sakti ho').intent, OfflineIntent.help);
      expect(parse('madad karo').intent, OfflineIntent.help);
    });

    test('time and date text', () {
      expect(OfflineHinglishParser.timeText(now), contains('9'));
      expect(OfflineHinglishParser.dateText(now), contains('Shukravaar'));
    });
  });

  group('volume / brightness / settings', () {
    test('volume directions and percent', () {
      expect(parse('volume badhao').slots['direction'], 'up');
      expect(parse('awaaz kam karo').slots['direction'], 'down');
      expect(parse('volume mute karo').slots['direction'], 'mute');
      expect(parse('volume 50 percent').slots['percent'], 50);
      expect(parse('awaaz pachaas percent karo').slots['percent'], 50);
    });

    test('brightness', () {
      expect(parse('brightness badhao').slots['percent'], 80);
      expect(parse('brightness kam karo').slots['percent'], 25);
      expect(parse('brightness 40 percent').slots['percent'], 40);
    });

    test('wifi/bluetooth open settings, never silent toggle', () {
      final wifi = parse('wifi on karo');
      expect(wifi.intent, OfflineIntent.openSettings);
      expect(wifi.toolName, 'open_system_settings');
      expect(wifi.slots['section'], 'wifi');
      expect(parse('bluetooth settings kholo').slots['section'], 'bluetooth');
    });
  });

  group('unknown fallback', () {
    test('unrelated command gets hinglish fallback with examples', () {
      final cmd = parse('mujhe ek kahani sunao');
      expect(cmd.intent, OfflineIntent.unknown);
      expect(cmd.spokenHint, contains('torch jalao'));
    });

    test('empty input', () {
      expect(parse('   ').intent, OfflineIntent.unknown);
    });
  });
}
