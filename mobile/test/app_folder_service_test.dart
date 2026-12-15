import 'package:flutter_test/flutter_test.dart';
import 'package:personal_ai_stock/services/app_folder_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('AppFolderService safe fallback tests', () {
    test('ensureInitialized and getFolderStats handle non-Android test host cleanly', () async {
      final initRes = await AppFolderService.ensureInitialized();
      expect(initRes, isA<Map<String, dynamic>>());

      final stats = await AppFolderService.getFolderStats();
      expect(stats, isA<Map<String, dynamic>>());

      final readRes = await AppFolderService.readJsonData(AppFolderService.folderPast, 'paper_trades_history.json');
      expect(readRes, isNull);
    });
  });
}
