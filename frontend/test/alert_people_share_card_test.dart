import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hazard_app/features/shared/views/widgets/alert_people_share_card.dart';

void main() {
  Future<void> showCard(
    WidgetTester tester, {
    bool busy = false,
    String? groupName = 'Nixon',
    double textScale = 1,
    required List<String> actions,
  }) async {
    await tester.binding.setSurfaceSize(const Size(320, 812));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      ScreenUtilInit(
        designSize: const Size(375, 812),
        builder: (_, __) => MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
            child: Scaffold(
              body: SingleChildScrollView(
                child: AlertPeopleShareCard(
                  groupName: groupName,
                  memberCount: 3,
                  hasPlus: false,
                  isSending: busy,
                  onSend: () => actions.add('send'),
                  onChooseGroup: () => actions.add('choose'),
                  onGetGroup: () => actions.add('get-group'),
                  onSendLink: () => actions.add('link'),
                  onInvite: () => actions.add('invite'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  testWidgets('only deliberate taps send, choose a group, share or invite', (
    tester,
  ) async {
    final actions = <String>[];
    await showCard(tester, actions: actions);
    expect(actions, isEmpty);
    await tester.tap(find.text('Send to Nixon'));
    await tester.tap(find.bySemanticsLabel('Change group'));
    await tester.tap(find.text('Send link'));
    await tester.tap(find.text('Invite'));
    expect(actions, ['send', 'choose', 'link', 'invite']);
  });

  testWidgets('sending disables all share actions until it finishes', (
    tester,
  ) async {
    final actions = <String>[];
    await showCard(tester, busy: true, actions: actions);
    await tester.tap(find.text('Send to Nixon'));
    await tester.tap(find.bySemanticsLabel('Change group'));
    await tester.tap(find.text('Send link'));
    await tester.tap(find.text('Invite'));
    expect(actions, isEmpty);
    await showCard(tester, actions: actions);
    await tester.tap(find.text('Send to Nixon'));
    expect(actions, ['send']);
  });

  testWidgets('no-group action opens the existing setup callback', (
    tester,
  ) async {
    final actions = <String>[];
    await showCard(tester, groupName: null, actions: actions);
    expect(actions, isEmpty);
    await tester.tap(find.text('Send to your group'));
    expect(actions, ['get-group']);
  });

  testWidgets('long group names fit narrow screens with large text', (
    tester,
  ) async {
    await showCard(
      tester,
      groupName: 'Nixon family and neighbours across Western Australia',
      textScale: 2,
      actions: [],
    );
    expect(tester.takeException(), isNull);
    expect(find.text('Send link'), findsOneWidget);
    await showCard(tester, groupName: null, textScale: 2, actions: []);
    expect(tester.takeException(), isNull);
  });
}
