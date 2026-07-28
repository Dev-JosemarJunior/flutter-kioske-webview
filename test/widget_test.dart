import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';

import 'package:kiosk_webview/main.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    dotenv.testLoad(fileInput: '''
PORTAL_BASE_URL=https://portal-diario.gruposolucaoecia.com.br
PORTAL_TV_PATH=/tv
LOGIN_HINT=robertomello@gscia.com.br
''');
  });

  testWidgets('KioskApp builds', (WidgetTester tester) async {
    await tester.pumpWidget(const KioskApp());
    expect(find.byType(KioskApp), findsOneWidget);
  });
}
