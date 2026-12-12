import 'package:get_it/get_it.dart';
import 'package:eirenyu/features/collections/services/collection_service.dart';
import 'package:eirenyu/core/database/database.dart';
import 'package:eirenyu/features/series/services/series_search_service.dart';
import 'package:eirenyu/features/series/services/series_service.dart';
import 'package:eirenyu/features/series/services/metadata_service.dart';
import 'package:eirenyu/features/library/services/library_service.dart';
import 'package:eirenyu/features/profile/services/profile_auth_service.dart';
import 'package:eirenyu/features/profile/services/snapshot_service.dart';
import 'package:eirenyu/core/logging/logging_service.dart';
import 'package:eirenyu/core/network/backend_health_service.dart';
import 'package:eirenyu/features/stacks/stack_controller.dart';
import 'package:eirenyu/features/stacks/stack_service.dart';

import 'package:eirenyu/features/news/services/news_service.dart';
import 'package:eirenyu/features/publisher/services/publisher_search_service.dart';
import 'package:eirenyu/features/publisher/services/publisher_discovery_service.dart';
import 'package:eirenyu/features/browse/services/mix_service.dart';
import 'package:eirenyu/features/browse/services/book_lookup_service.dart';
import 'package:eirenyu/features/updates/services/update_service.dart';

final getIt = GetIt.instance;

void setupServiceLocator() {
  getIt.registerSingleton<LoggingService>(LoggingService());

  getIt.registerSingleton<BackendHealthService>(
    BackendHealthService(observeLifecycle: true),
    dispose: (service) => service.dispose(),
  );

  getIt.registerSingleton<AppDatabase>(
    AppDatabase(),
    dispose: (database) => database.close(),
  );

  getIt.registerSingleton<ProfileAuthService>(
    ProfileAuthService(library: getIt<AppDatabase>().ownedLibraryDao),
  );

  getIt.registerSingleton<MetadataService>(MetadataService());

  getIt.registerSingleton<SnapshotService>(
    SnapshotService(
      auth: getIt<ProfileAuthService>(),
      database: getIt<AppDatabase>(),
    ),
  );

  getIt.registerLazySingleton<SeriesService>(() => SeriesService());
  getIt.registerLazySingleton<SeriesSearchService>(() => SeriesSearchService());

  getIt.registerSingleton<LibraryService>(
    LibraryService(auth: getIt<ProfileAuthService>(), observeLifecycle: true),
    dispose: (service) => service.dispose(),
  );
  getIt.registerLazySingleton<StackController>(
    () => StackController(StackService(getIt<ProfileAuthService>())),
    dispose: (controller) => controller.dispose(),
  );

  getIt.registerLazySingleton<NewsService>(() => NewsService());
  getIt.registerLazySingleton<PublisherDiscoveryService>(
    PublisherDiscoveryService.new,
  );
  getIt.registerLazySingleton<PublisherSearchService>(
    () => PublisherSearchService(),
  );
  getIt.registerLazySingleton<CollectionService>(() => CollectionService());
  getIt.registerLazySingleton<MixService>(() => MixService());
  getIt.registerLazySingleton<BookLookupService>(() => BookLookupService());

  getIt.registerLazySingleton<UpdateService>(
    UpdateService.new,
    dispose: (service) => service.dispose(),
  );
}

Future<void> resetServiceLocator() async {
  await getIt.reset();
}
