import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_demo/main.dart';

void main() {
  testWidgets('HyperBlurApp builds cleanly', (WidgetTester tester) async {
    await tester.pumpWidget(const HyperBlurApp());
    expect(find.text('HYPERBLUR'), findsOneWidget);
  });
}
