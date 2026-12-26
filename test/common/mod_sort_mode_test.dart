import 'package:fl_clash/common/mod_store.dart';
import 'package:test/test.dart';

void main() {
  group('ModStore.migrateSortMode', () {
    test('stored mode wins over switch and legacy pick', () {
      expect(
        ModStore.migrateSortMode(
          stored: 'name',
          smartSwitch: true,
          legacySortType: 'none',
        ),
        ModSortMode.name,
      );
      expect(
        ModStore.migrateSortMode(
          stored: 'none',
          smartSwitch: false,
          legacySortType: 'delay',
        ),
        ModSortMode.none,
      );
    });

    test('smart switch on migrates to smart whatever the legacy pick', () {
      for (final legacy in ['none', 'name', 'delay', null]) {
        expect(
          ModStore.migrateSortMode(
            stored: null,
            smartSwitch: true,
            legacySortType: legacy,
          ),
          ModSortMode.smart,
        );
      }
    });

    test('smart switch off keeps the legacy default and name picks', () {
      expect(
        ModStore.migrateSortMode(
          stored: null,
          smartSwitch: false,
          legacySortType: 'none',
        ),
        ModSortMode.none,
      );
      expect(
        ModStore.migrateSortMode(
          stored: null,
          smartSwitch: false,
          legacySortType: 'name',
        ),
        ModSortMode.name,
      );
      expect(
        ModStore.migrateSortMode(
          stored: null,
          smartSwitch: false,
          legacySortType: 'delay',
        ),
        ModSortMode.delay,
      );
    });

    test('undecided without stored mode, switch or legacy pick', () {
      expect(
        ModStore.migrateSortMode(
          stored: null,
          smartSwitch: false,
          legacySortType: null,
        ),
        isNull,
      );
    });
  });
}
