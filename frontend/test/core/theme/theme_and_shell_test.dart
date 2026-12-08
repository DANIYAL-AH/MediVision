import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:medi_vision/app/app.dart';
import 'package:medi_vision/core/storage/display_settings_storage.dart';
import 'package:medi_vision/core/storage/token_storage.dart';
import 'package:medi_vision/core/theme/display_settings.dart';
import 'package:medi_vision/core/theme/elderly_theme.dart';

class _EmptyTokenStorage implements TokenStorage {
  @override
  Future<String?> readAccessToken() async => null;

  @override
  Future<String?> readRefreshToken() async => null;

  @override
  Future<void> saveTokens({
    required String accessToken,
    required String refreshToken,
  }) async {}

  @override
  Future<void> clearTokens() async {}
}

class _InMemoryDisplaySettingsStorage implements DisplaySettingsStorage {
  DisplaySettings? _settings;

  @override
  Future<DisplaySettings?> read() async => _settings;

  @override
  Future<void> save(DisplaySettings settings) async {
    _settings = settings;
  }

  @override
  Future<void> clear() async {
    _settings = null;
  }

  bool _isPaired = false;

  @override
  Future<bool> readIsPaired() async => _isPaired;

  @override
  Future<void> saveIsPaired(bool isPaired) async {
    _isPaired = isPaired;
  }
}

void main() {
  group('DisplaySettings & Theme', () {
    test('clamps textSize between 100 and 200 percent', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      final notifier = container.read(displaySettingsProvider.notifier);

      expect(container.read(displaySettingsProvider).textSize, 100);
      expect(container.read(displaySettingsProvider).textScaleFactor, 1.0);
      expect(container.read(displaySettingsProvider).timezone, 'Asia/Karachi');

      notifier.setTextSize(250);
      expect(container.read(displaySettingsProvider).textSize, 200);
      expect(container.read(displaySettingsProvider).textScaleFactor, 2.0);

      notifier.setTextSize(50);
      expect(container.read(displaySettingsProvider).textSize, 100);
      expect(container.read(displaySettingsProvider).textScaleFactor, 1.0);
    });

    testWidgets(
      'ElderlyApp renders Elderly home shell, applies high contrast, and scales to 200%',
      (WidgetTester tester) async {
        final container = ProviderContainer(
          overrides: <Override>[
            tokenStorageProvider.overrideWithValue(_EmptyTokenStorage()),
            displaySettingsStorageProvider.overrideWithValue(
              _InMemoryDisplaySettingsStorage(),
            ),
          ],
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const ElderlyApp(),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Elderly'), findsAtLeastNWidgets(1));

        var materialApp = tester.widget<MaterialApp>(find.byType(MaterialApp));
        expect(
          materialApp.theme?.colorScheme.primary,
          ElderlyTheme.normal().colorScheme.primary,
        );

        container.read(displaySettingsProvider.notifier).setHighContrast(true);
        container.read(displaySettingsProvider.notifier).setTextSize(200);
        await tester.pumpAndSettle();

        materialApp = tester.widget<MaterialApp>(find.byType(MaterialApp));
        expect(
          materialApp.theme?.colorScheme.primary,
          ElderlyTheme.highContrast().colorScheme.primary,
        );

        final mediaQueryContext = tester.element(find.text('Elderly').first);
        expect(
          MediaQuery.textScalerOf(mediaQueryContext).scale(14),
          28.0,
        );
      },
    );
  });
}
