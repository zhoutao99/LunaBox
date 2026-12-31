import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:lunabox/src/ui/backup/webdav_help_dialog.dart';
import 'package:lunabox/src/ui/theme.dart';

void main() {
  testWidgets('WebDAV help dialog shows the guide and closes cleanly', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        theme: buildPwbTheme(Brightness.dark),
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: ElevatedButton(
                key: const ValueKey<String>('open-webdav-help'),
                onPressed: () => showWebDavHelpDialog(context),
                child: const Text('打开帮助'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.byKey(const ValueKey<String>('open-webdav-help')));
    await tester.pumpAndSettle();

    expect(find.text('帮助'), findsOneWidget);
    expect(find.text('WebDAV 备份教程'), findsOneWidget);
    expect(find.textContaining('jianguoyun.com'), findsOneWidget);
    expect(find.textContaining('LunaBox 支持通过 WebDAV'), findsOneWidget);
    expect(find.textContaining('先选择“切换版本”'), findsOneWidget);
    expect(
      find.ancestor(
        of: find.text('WebDAV 备份教程'),
        matching: find.byType(SelectionArea),
      ),
      findsOneWidget,
    );
    expect(
      find.ancestor(
        of: find.textContaining('jianguoyun.com'),
        matching: find.byType(SelectionArea),
      ),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('webdav-help-close')),
      findsOneWidget,
    );

    // The guide is longer than a phone screen and must remain reachable.
    await tester.dragUntilVisible(
      find.text('自动同步说明'),
      find.byKey(const ValueKey<String>('webdav-help-scroll')),
      const Offset(0, -220),
    );
    await tester.pumpAndSettle();
    expect(find.text('自动同步说明'), findsOneWidget);
    expect(find.textContaining('解锁、回到前台'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey<String>('webdav-help-close')));
    await tester.pumpAndSettle();
    expect(find.text('WebDAV 备份教程'), findsNothing);
  });
}
