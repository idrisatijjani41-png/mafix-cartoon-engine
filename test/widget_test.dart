import 'package:flutter_test/flutter_test.dart';
import 'package:mafix_ai/main.dart';

void main() {
testWidgets('MAFIX AI application starts successfully', (
WidgetTester tester,
) async {
await tester.pumpWidget(const MafixApp());

expect(find.byType(MafixApp), findsOneWidget);

});
}
