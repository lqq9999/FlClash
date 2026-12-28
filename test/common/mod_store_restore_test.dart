import 'package:fl_clash/common/mod_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await ModStore.ensureLoaded();
  });

  group('ModStore.importEntries auto-backup pick', () {
    test('current daily survives a backup with auto backup off', () async {
      await ModStore.setWebDavAutoBackupDays(1);
      await ModStore.importEntries({
        'mod_webdav_auto_days': 0,
        'mod_animation_speed': 2,
      });
      expect(ModStore.webDavAutoBackupDays, 1);
      expect(ModStore.animationSpeed, 2);
    });

    test('current off survives a backup with auto backup daily', () async {
      await ModStore.setWebDavAutoBackupDays(0);
      await ModStore.importEntries({'mod_webdav_auto_days': 1});
      expect(ModStore.webDavAutoBackupDays, 0);
    });

    test('current weekly survives a backup with auto backup daily', () async {
      await ModStore.setWebDavAutoBackupDays(7);
      await ModStore.importEntries({'mod_webdav_auto_days': 1});
      expect(ModStore.webDavAutoBackupDays, 7);
    });

    test('current last-backup time survives a different backup time', () async {
      await ModStore.setWebDavLastBackupAt(1111111111111);
      await ModStore.importEntries({
        'mod_webdav_last_backup_at': 2222222222222,
        'mod_animation_speed': 3,
      });
      expect(ModStore.webDavLastBackupAt, 1111111111111);
      expect(ModStore.animationSpeed, 3);
    });

    test('export leaves auto-backup state out of the backup', () async {
      await ModStore.setWebDavAutoBackupDays(1);
      await ModStore.setWebDavLastBackupAt(1111111111111);
      final entries = ModStore.exportEntries();
      expect(entries.containsKey('mod_webdav_auto_days'), isFalse);
      expect(entries.containsKey('mod_webdav_last_backup_at'), isFalse);
      expect(entries.containsKey('mod_animation_speed'), isTrue);
    });
  });
}
