import 'package:flutter/material.dart';
import 'package:mangabaka_app/core/database/database.dart'
    show LibraryCacheLease;
import 'package:mangabaka_app/features/profile/services/profile_auth_service.dart';

typedef TransferIdentity = ({LibraryCacheLease? lease, int session, int grant});

TransferIdentity transferIdentity(ProfileAuthService auth) => (
  lease: auth.libraryLease,
  session: auth.sessionGeneration,
  grant: auth.libraryAuthorizationGeneration,
);

/// One asynchronous action belongs to the route and grant that started it.
class TransferOrigin {
  TransferOrigin(this.auth, this.context)
    : identity = transferIdentity(auth),
      route = ModalRoute.of(context);

  final ProfileAuthService auth;
  final BuildContext context;
  final TransferIdentity identity;
  final ModalRoute<dynamic>? route;

  bool get authorized =>
      context.mounted &&
      identity == transferIdentity(auth) &&
      auth.canReadLibrary;

  bool get current => authorized && route?.isCurrent == true;

  bool get writable => current && auth.canWriteLibrary;
}
