import 'package:flutter_test/flutter_test.dart';
import 'package:drift/native.dart';
import 'package:eirenyu/core/database/database.dart';
import 'package:eirenyu/features/profile/services/profile_auth_service.dart';

/// For presentation tests that supply tracking streams without a database.
late LibraryCacheLease testLibraryLease;

Future<void> prepareWidgetLibraryIdentity() async {
  final db = AppDatabase.forTesting(NativeDatabase.memory());
  try {
    testLibraryLease = await db.ownedLibraryDao.activate(
      VerifiedLibraryOwner.fromVerifiedAccountId('widget-fixture'),
    );
  } finally {
    await db.close();
  }
}

mixin WidgetLibraryIdentity implements ProfileAuthService {
  @override
  bool get isAuthorizing => false;

  @override
  bool get canReadProfile => false;

  @override
  bool get canWriteProfile => false;

  @override
  int get profileAuthorizationGeneration => 0;

  @override
  Future<void> upgradeProfilePermissions() async {
    throw UnimplementedError('This fixture does not grant profile permissions');
  }

  @override
  LibraryCacheLease? get libraryLease => isLoggedIn ? testLibraryLease : null;

  @override
  int get sessionGeneration => isLoggedIn ? 1 : 0;

  @override
  bool get canReadStacks => false;

  @override
  bool get canWriteStacks => false;

  @override
  bool get canReadLibrary => isLoggedIn;

  @override
  bool get canWriteLibrary => isLoggedIn;

  @override
  int get stackAuthorizationGeneration => 0;

  @override
  int get libraryAuthorizationGeneration => sessionGeneration;

  @override
  Future<void> upgradeStackPermissions() async {
    throw UnimplementedError('This fixture does not grant Stack permissions');
  }
}

class SignedInWidgetAuth extends Fake with WidgetLibraryIdentity {
  @override
  bool get isLoggedIn => true;
  @override
  void addListener(void Function() listener) {}
  @override
  void removeListener(void Function() listener) {}
}
