@TestOn('browser')
library;

import 'package:flutter_test/flutter_test.dart';

import 'support/indexeddb_noop.dart'
    if (dart.library.js_interop) 'support/indexeddb_browser.dart';

void main() {
  test(
    'preserves migrated data and blocks legacy connections',
    verifyIndexedDbUpgrade,
  );
}
