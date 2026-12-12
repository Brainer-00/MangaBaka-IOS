import 'dart:async';
import 'dart:convert';
import 'dart:io' show Directory, File, gzip;

import 'package:drift/native.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:eirenyu/core/database/database.dart';
import 'package:eirenyu/core/di/service_locator.dart';
import 'package:eirenyu/core/localization/localization_service.dart';
import 'package:eirenyu/core/network/rate_limit_coordinator.dart';
import 'package:eirenyu/core/settings/settings_manager.dart';
import 'package:eirenyu/core/theme/app_theme.dart';
import 'package:eirenyu/core/theme/eirenyu_palette.dart';
import 'package:eirenyu/features/library/import/library_transfer_screen.dart';
import 'package:eirenyu/features/library/import/import_review_details.dart';
import 'package:eirenyu/features/library/models/library_changes_page.dart';
import 'package:eirenyu/features/library/models/library_entry.dart';
import 'package:eirenyu/features/library/services/library_service.dart';
import 'package:eirenyu/features/profile/services/profile_auth_service.dart';
import 'package:eirenyu/features/series/models/series.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/review_capture.dart';

class _FixtureAuth extends ProfileAuthService {
  _FixtureAuth(this.libraryLease);

  @override
  final LibraryCacheLease libraryLease;

  @override
  bool get isLoggedIn => true;
  @override
  bool get canReadLibrary => true;
  @override
  bool get canWriteLibrary => true;
  @override
  Future<String> getValidAccessToken() async => 'fixture-token';
}

final class _PickedFile extends PlatformFile {
  _PickedFile(this.name, List<int> data) : bytes = Uint8List.fromList(data);

  @override
  final String name;
  final Uint8List bytes;

  @override
  Uri get uri => Uri.file(name);
  @override
  Never get xFile => throw UnimplementedError('Fixture uses the byte reader');
  @override
  int lengthSync() => bytes.length;
  @override
  Future<int> length() async => bytes.length;
  @override
  Future<Uint8List> readAsBytes() async => bytes;
  @override
  Stream<Uint8List> readAsByteStream() => Stream.value(bytes);
}

class _Picker extends FilePickerPlatform {
  _Picker(this.file);
  final _PickedFile file;
  final selection = Completer<PlatformFile?>();
  int attempts = 0;

  @override
  Future<PlatformFile?> pickFile({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    int compressionQuality = 0,
    AndroidOptions androidOptions = const AndroidOptions(),
    DarwinOptions darwinOptions = const DarwinOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async {
    expect(type, FileType.custom);
    expect(allowedExtensions, contains(file.extension));
    return attempts++ == 0 ? null : selection.future;
  }
}

class _ExportPicker extends FilePickerPlatform {
  final files = <({String name, String mime, Uint8List bytes})>[];

  @override
  Future<Uri?> saveFile({
    required String fileName,
    required Uint8List bytes,
    required String mimeType,
    String? dialogTitle,
    String? initialDirectory,
    Function(FilePickerStatus)? onFileSaving,
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async {
    files.add((name: fileName, mime: mimeType, bytes: bytes));
    return files.length == 1 ? null : Uri.file(fileName);
  }
}

Future<void> _waitFor(WidgetTester tester, Finder target) async {
  // Database I/O and the export encoder run outside the fake frame clock.
  final elapsed = Stopwatch()..start();
  while (elapsed.elapsed < const Duration(seconds: 15)) {
    await tester.pump(const Duration(milliseconds: 25));
    if (target.evaluate().isNotEmpty) return;
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 15)),
    );
  }
  expect(target, findsWidgets);
}

Future<void> _reveal(WidgetTester tester, Finder target) async {
  final visible = target.hitTestable();
  final vertical = find
      .byWidgetPredicate(
        (widget) =>
            widget is Scrollable && widget.axisDirection == AxisDirection.down,
      )
      .hitTestable();
  for (var attempt = 0; attempt < 9 && visible.evaluate().isEmpty; attempt++) {
    await tester.drag(vertical.first, const Offset(0, -240));
    await tester.pumpAndSettle();
  }
  expect(visible, findsOneWidget);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const directories = MethodChannel('plugins.flutter.io/path_provider');
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await SettingsManager().init();
    await LocalizationService().init();
    await loadReviewFonts();
  });

  for (final portable in [false, true]) {
    testWidgets(
      'Export verifies scope, privacy, Save and Share for ${portable ? 'JSON' : 'XML'}',
      (tester) async {
        final database = AppDatabase.forTesting(NativeDatabase.memory());
        final lease = (await tester.runAsync(() async {
          final owner = VerifiedLibraryOwner.fromVerifiedAccountId(
            'export-fixture',
          );
          final dao = database.ownedLibraryDao;
          final lease = await dao.activate(owner);
          final checkpoint = (await dao.readState(owner))!;
          await dao.applyFeedPage(
            lease,
            checkpoint,
            LibraryChangesPage.decode(
              '{"status":200,"pagination":{"cursor":"test-complete","more":false,"limit":100},"data":[]}',
              ownerId: owner.id,
            ),
            beforeCommit: () {},
          );
          await dao.upsertEntries(lease, [
            for (var i = 1; i <= 3; i++)
              LibraryEntry(
                id: '${100 + i}',
                state: i == 3 ? 'completed' : 'reading',
                isPrivate: i == 2,
                listIds: [i == 3 ? 12 : 11],
                progressChapter: 3.5,
                progressVolume: 2,
                numberOfRereads: 2,
                rating: 86,
                priority: 30,
                startDate: '2024-04-10',
                note: 'Test & fixture',
                readLink: 'https://example.test/read/$i',
                series: Series.fromJson({
                  'id': i,
                  'title': 'Export fixture $i & more',
                  'state': 'active',
                  'content_rating': 'safe',
                  'source': {
                    'my_anime_list': {'id': 1000 + i},
                  },
                }),
              ),
          ]);
          return lease;
        }))!;
        final auth = _FixtureAuth(lease);
        final service = LibraryService(
          auth: auth,
          database: database,
          rateLimitCoordinator: RateLimitCoordinator(),
          httpClient: MockClient((request) async {
            expect(request.method, 'GET');
            expect(request.url.path, '/v2/my/library/lists');
            return http.Response(
              jsonEncode({
                'status': 200,
                'pagination': {'count': 2, 'next': null},
                'data': [
                  {
                    'id': 11,
                    'name': 'Reading list fixture',
                    'is_private': false,
                    'series_count': 2,
                    'created_at': null,
                  },
                  {
                    'id': 12,
                    'name': 'Private list fixture',
                    'is_private': true,
                    'series_count': 1,
                    'created_at': null,
                  },
                ],
              }),
              200,
            );
          }),
        );
        final picker = _ExportPicker();
        final previous = FilePickerPlatform.instance;
        FilePickerPlatform.instance = picker;
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(
          directories,
          (_) async => Directory.systemTemp.path,
        );
        const shareChannel = MethodChannel('dev.fluttercommunity.plus/share');
        final shares = <MethodCall>[];
        messenger.setMockMethodCallHandler(shareChannel, (call) async {
          shares.add(call);
          return '';
        });
        getIt.registerSingleton<ProfileAuthService>(auth);
        getIt.registerSingleton<LibraryService>(service);
        addTearDown(() async {
          FilePickerPlatform.instance = previous;
          messenger.setMockMethodCallHandler(directories, null);
          messenger.setMockMethodCallHandler(shareChannel, null);
          await resetServiceLocator();
          auth.dispose();
          await database.close();
        });
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.build(
              showTooltips: true,
              palette: EirenYuPalette.light,
            ),
            builder: (_, child) =>
                RepaintBoundary(key: reviewCaptureKey, child: child),
            home: const LibraryTransferScreen(),
          ),
        );
        Future<void> tap(Finder finder) async {
          await _reveal(tester, finder);
          await tester.tap(finder.hitTestable());
          await tester.pumpAndSettle();
        }

        await tap(find.text('Export'));
        await tap(
          find.text(portable ? 'Portable JSON' : 'Export MyAnimeList XML'),
        );
        final t = LocalizationService().translate;
        final save = find.text(t('transfer_save_file'));
        Future<void> review() async {
          expect(await tester.runAsync(service.isLibraryIncomplete), isFalse);
          final prepare = find.widgetWithText(
            FilledButton,
            t('transfer_prepare'),
          );
          await _reveal(tester, prepare);
          final action =
              tester.widget<FilledButton>(prepare.hitTestable()).onPressed
                  as Future<void> Function();
          // Run the visible button's production callback outside the fake
          // clock and await its Drift transaction and encoding isolate.
          await tester.runAsync(
            () => action().timeout(const Duration(seconds: 15)),
          );
          await tester.pumpAndSettle();
          expect(find.text(t('transfer_export_unavailable')), findsNothing);
          await _reveal(tester, save);
        }

        await review();
        await tap(save);
        expect(find.text('Export canceled.'), findsOneWidget);
        final defaultExport = utf8.decode(picker.files.first.bytes);
        expect(defaultExport, contains('Export fixture 1'));
        expect(defaultExport, isNot(contains('Export fixture 2')));
        expect(defaultExport, contains('Export fixture 3'));
        expect(defaultExport, isNot(contains('https://example.test/read/')));

        final scope = find.widgetWithText(ListTile, t('transfer_export_list'));
        tester
            .state<ScrollableState>(find.byType(Scrollable).first)
            .position
            .jumpTo(0);
        await tester.pumpAndSettle();
        await tap(scope);
        final destination = find.widgetWithText(
          SimpleDialogOption,
          'Reading list fixture',
        );
        await _waitFor(tester, destination);
        await tap(destination);
        await tap(find.widgetWithText(FilterChip, t('reading')));
        await tap(
          find.widgetWithText(SwitchListTile, t('transfer_include_private')),
        );
        if (portable) {
          await tap(
            find.widgetWithText(
              SwitchListTile,
              t('transfer_include_memberships'),
            ),
          );
          await tap(
            find.widgetWithText(
              SwitchListTile,
              t('transfer_include_read_links'),
            ),
          );
        }
        await review();
        await captureReviewWidget(
          tester,
          'stage11-export-reviewed-${portable ? 'json' : 'xml'}',
        );
        await tap(save);
        final file = picker.files.last;
        expect(
          file.name,
          portable ? 'EirenYu-Library.json' : 'EirenYu-MyAnimeList.xml',
        );
        expect(file.mime, portable ? 'application/json' : 'application/xml');
        final output = utf8.decode(file.bytes);
        expect(output, contains('Export fixture 2'));
        expect(output, isNot(contains('Export fixture 3')));
        if (portable) {
          final rows = (jsonDecode(output) as List).cast<Map>();
          expect(
            rows.map((row) => row['mangabaka_id']),
            unorderedEquals([1, 2]),
          );
          final private = rows.singleWhere((row) => row['mangabaka_id'] == 2);
          expect(private['is_private'], isTrue);
          expect(private['source_lists'], ['Reading list fixture']);
          expect(private['read_link'], 'https://example.test/read/2');
          expect(private['progress_chapter'], 3.5);
        } else {
          expect(output, contains('<manga_mangadb_id>1002</manga_mangadb_id>'));
          expect(output, contains('<my_read_chapters>3</my_read_chapters>'));
          expect(output, contains('&amp; more'));
          expect(output, isNot(contains('Test &amp; fixture')));
        }
        expect(find.text('Export delivered'), findsOneWidget);
        await tap(find.text(t('transfer_share_file')));
        await _waitFor(tester, find.text('Export canceled.'));
        final share = shares.single;
        expect(share.method, 'share');
        final arguments = share.arguments as Map;
        expect(arguments['mimeTypes'], [file.mime]);
        expect(arguments['originWidth'], greaterThan(0));
        final path = (arguments['paths'] as List).single as String;
        expect(path, endsWith(file.name));
        final shared = File(path);
        expect(await tester.runAsync(shared.readAsBytes), file.bytes);
        await tester.runAsync(shared.delete);
        // Settle the hosted-mark cache's scheduled cleanup in fake time.
        await tester.pump(const Duration(seconds: 11));
      },
    );
  }

  const mangaXml = '''
<myanimelist><manga><manga_mangadb_id>42</manga_mangadb_id>
<manga_title>Fixture title</manga_title><my_status>Reading</my_status>
<my_read_chapters>6</my_read_chapters></manga></myanimelist>
''';
  final mihonTitle = utf8.encode('Fixture title');
  for (final (label, filename, file, state, path) in [
    (
      'MyAnimeList',
      'mylist.xml.gz',
      gzip.encode(utf8.encode(mangaXml)),
      'reading',
      '/v1/source/my-anime-list/42',
    ),
    (
      'MangaUpdates',
      'list_id0_fixture.json',
      utf8.encode('[{"id":"ab123","title":"Fixture title"}]'),
      'reading',
      '/v1/source/manga-updates/ab123',
    ),
    (
      'ComicK',
      'mylist.csv',
      utf8.encode('Title,AniList ID,Status\nFixture title,42,Reading'),
      'reading',
      '/v1/source/anilist/42',
    ),
    (
      'Universal CSV / JSON',
      'mapped.json.gz',
      gzip.encode(
        utf8.encode(
          '[{"title":"Fixture title","status":"reading","mangabaka_id":17,'
          '"progress_chapter":6,"progress_volume":2,"rating":86,'
          '"number_of_rereads":1,"start_date":"2025-04-10","finish_date":"2025-06-01",'
          '"note":"A synthetic note","read_link":"https://example.test/reader",'
          '"priority":30,"is_private":false}]',
        ),
      ),
      'considering',
      '/v2/series/batch',
    ),
    (
      'Plain-text titles',
      'mylist.txt',
      utf8.encode('Fixture title'),
      'plan_to_read',
      '/v2/series/match',
    ),
    (
      'Kitsu',
      'converted.xml',
      utf8.encode(mangaXml),
      'reading',
      '/v2/series/match',
    ),
    (
      'Anime-Planet',
      'converted.xml',
      utf8.encode(mangaXml),
      'reading',
      '/v2/series/match',
    ),
    (
      'Mihon and compatible forks',
      'backup.tachibk',
      gzip.encode([
        10,
        mihonTitle.length + 2,
        26,
        mihonTitle.length,
        ...mihonTitle,
      ]),
      'plan_to_read',
      '/v2/series/match',
    ),
  ]) {
    testWidgets('$label hub route picks, reviews and confirms one import', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(393, 852);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final database = AppDatabase.forTesting(NativeDatabase.memory());
      final auth = _FixtureAuth(
        await tester.runAsync(
              () => database.ownedLibraryDao.activate(
                VerifiedLibraryOwner.fromVerifiedAccountId('route-fixture'),
              ),
            ) ??
            (throw StateError('Fixture owner unavailable')),
      );
      final picker = _Picker(_PickedFile(filename, file));
      final previousPicker = FilePickerPlatform.instance;
      FilePickerPlatform.instance = picker;
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        directories,
        (_) async => Directory.systemTemp.path,
      );
      var written = false;
      var writes = 0;
      final mappedFields = label == 'Universal CSV / JSON';
      final reads = <String>[];
      final entry = {
        'id': 100,
        'series_id': 17,
        'user_id': 'route-fixture',
        'state': state,
        'is_private': true,
        'Entries': [],
      };
      final catalogue = {
        'id': 17,
        'state': 'active',
        'title': 'Fixture title',
        'content_rating': 'safe',
      };
      http.Response response(Object data) =>
          http.Response(jsonEncode({'status': 200, 'data': data}), 200);
      final client = MockClient((request) async {
        final requestedPath = request.url.path;
        if (requestedPath == path) {
          reads.add(requestedPath);
          return response(
            path.contains('/source/')
                ? {
                    'series': [catalogue],
                  }
                : [catalogue],
          );
        }
        if (requestedPath == '/v2/my/library/lists' && mappedFields) {
          return http.Response(
            jsonEncode({
              'status': 200,
              'pagination': {'count': 1, 'next': null},
              'data': [
                {
                  'id': 11,
                  'name': 'Public fixture list',
                  'is_private': false,
                  'series_count': 0,
                  'created_at': null,
                },
              ],
            }),
            200,
          );
        }
        expect(requestedPath, '/v1/my/library/batch');
        if (request.method == 'POST') {
          expect(request.url.queryParameters['insert_only'], 'true');
          final payload = (jsonDecode(request.body) as List).single as Map;
          expect(payload['series_id'], 17);
          expect(payload['state'], state);
          expect(payload['is_private'], true);
          if (mappedFields) {
            expect(payload, {
              'series_id': 17,
              'state': 'considering',
              'progress_volume': 2,
              'rating': 86,
              'start_date': '2025-04-10',
              'priority': 30,
              'note': 'A synthetic note',
              'read_link': 'https://example.test/reader',
              'is_private': true,
            });
            entry.addAll(payload.cast<String, Object>());
          }
          written = true;
          writes++;
          return response([
            {'series_id': 17, 'action': 'created'},
          ]);
        }
        return response([if (written) entry]);
      });
      final service = LibraryService(
        auth: auth,
        database: database,
        httpClient: client,
        rateLimitCoordinator: RateLimitCoordinator(),
      );
      getIt.registerSingleton<ProfileAuthService>(auth);
      getIt.registerSingleton<LibraryService>(service);
      addTearDown(() async {
        FilePickerPlatform.instance = previousPicker;
        messenger.setMockMethodCallHandler(directories, null);
        await resetServiceLocator();
        auth.dispose();
        await database.close();
      });

      try {
        await http.runWithClient(() async {
          await tester.pumpWidget(
            MaterialApp(
              theme: AppTheme.build(
                showTooltips: true,
                palette: EirenYuPalette.dark,
              ),
              builder: (_, navigator) =>
                  RepaintBoundary(key: reviewCaptureKey, child: navigator),
              home: const LibraryTransferScreen(),
            ),
          );
          final route = find.text(label);
          await _reveal(tester, route);
          if (label == 'Anime-Planet') {
            expect(
              find.byWidgetPredicate(
                (widget) =>
                    widget is Image &&
                    widget.image is AssetImage &&
                    (widget.image as AssetImage).assetName ==
                        'assets/icons/transfer_anime_planet.png',
              ),
              findsOneWidget,
            );
            await captureReviewWidget(tester, 'transfer-anime-planet-mark');
          }
          await tester.tap(route);
          await tester.pumpAndSettle();

          final open = find.text('Open file');
          await tester.ensureVisible(open);
          await tester.tap(open);
          await tester.pump();
          expect(picker.attempts, 1);
          expect(writes, 0);
          expect(find.text(filename), findsNothing);
          await tester.tap(open);
          await tester.tap(open);
          expect(picker.attempts, 2);
          picker.selection.complete(picker.file);
          await tester.pump();
          if (label == 'Universal CSV / JSON') {
            final map = find.text('Review mapped entries');
            await _waitFor(tester, find.text('1 source row'));
            await _reveal(tester, map);
            await tester.tap(map);
            await tester.pump();
          }
          final ready = label == 'Plain-text titles'
              ? find.text('Fixture title')
              : find.text(filename);
          await _waitFor(tester, ready);
          await tester.pumpAndSettle();
          final capture = label.toLowerCase().replaceAll(
            RegExp(r'[^a-z]+'),
            '-',
          );
          await captureReviewWidget(tester, 'stage10-provider-$capture-source');
          final match = find.text('MATCH TITLES');
          await _reveal(tester, match);
          await tester.tap(match);
          final add = find.text('ADD 1 TO LIBRARY');
          await _waitFor(tester, add);
          expect(writes, 0);
          expect(reads, [path]);
          await tester.pumpAndSettle();
          if (mappedFields || label == 'Plain-text titles') {
            await tester.tap(find.text('Import options'));
            await tester.pumpAndSettle();
            if (mappedFields) {
              Future<void> toggle(Finder target) async {
                await tester.ensureVisible(target);
                await tester.tap(target);
                await tester.pumpAndSettle();
              }

              Finder option(String label) =>
                  find.widgetWithText(CheckboxListTile, label);
              final notes = option('Notes');
              final links = option('Reading link');
              expect(tester.widget<CheckboxListTile>(notes).value, false);
              expect(tester.widget<CheckboxListTile>(links).value, false);
              await captureReviewWidget(tester, 'stage10-r1-import-options');
              await toggle(find.byType(DropdownButtonFormField<String>));
              await tester.tap(find.text('Considering').last);
              await tester.pumpAndSettle();
              await toggle(
                find.widgetWithText(
                  SwitchListTile,
                  'Use statuses from the file',
                ),
              );
              await toggle(option('Chapters'));
              await toggle(option('Rereads'));
              await toggle(option('Finish date'));
              await toggle(
                find.widgetWithText(
                  SwitchListTile,
                  'Make all imported entries private',
                ),
              );
              await toggle(notes);
              await toggle(links);
              await captureReviewWidget(
                tester,
                'stage10-r1-import-options-fields',
              );
            } else {
              expect(find.byType(CheckboxListTile), findsNothing);
              expect(
                find.text('Make all imported entries private'),
                findsNothing,
              );
            }
            await tester.tap(find.widgetWithText(FilledButton, 'Apply'));
            await tester.pumpAndSettle();
            await captureReviewWidget(tester, 'stage10-r1-$capture-review');
            if (mappedFields) {
              Future<void> togglePublicList() async {
                await tester.tap(find.text('Destination lists'));
                final choice = find.text('Public fixture list');
                await _waitFor(tester, choice);
                await tester.pumpAndSettle();
                await tester.tap(choice);
                await tester.tap(find.text('Done'));
                await tester.pumpAndSettle();
              }

              await togglePublicList();
              await tester.tap(add);
              await tester.pumpAndSettle();
              expect(
                find.textContaining('Some selected entries are private'),
                findsOneWidget,
              );
              expect(writes, 0);
              await tester.pump(const Duration(seconds: 5));
              await tester.pumpAndSettle();
              await togglePublicList();
            }
          }
          await tester.tap(add);
          await tester.pumpAndSettle();
          await tester.tap(
            find.widgetWithText(FilledButton, 'Import selected titles'),
          );
          final report = find.text('Import complete');
          await _waitFor(tester, report);
          await tester.pumpAndSettle();
          expect(writes, 1);
          expect(report, findsOneWidget);
          expect(
            find.widgetWithText(ListTile, 'Entries added'),
            findsOneWidget,
          );
          await captureReviewWidget(tester, 'stage10-provider-$capture-result');
          await tester.pumpWidget(const SizedBox.shrink());
          // Allow the hosted provider marks' fixture cache cleanup to finish.
          await tester.pump(const Duration(seconds: 11));
        }, () => client);
      } finally {
        service.dispose();
      }
    });
  }

  for (final created in [0, 2]) {
    testWidgets(
      'Result separates confirmed writes from uncertain outcomes ($created)',
      (tester) async {
        tester.view.physicalSize = const Size(360, 700);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final result = ImportResultDialog(
          report: (
            created: created,
            existing: 1,
            skipped: 0,
            unresolved: 3,
            failed: 0,
            uncertain: 1,
          ),
          unconfirmedMemberships: 0,
          createdLists: const ['Fixture list'],
        );
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.build(
              showTooltips: true,
              palette: EirenYuPalette.dark,
            ),
            builder: (_, child) =>
                RepaintBoundary(key: reviewCaptureKey, child: child),
            home: Scaffold(body: result),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.text(
            created == 0 ? 'Import needs review' : 'Some entries imported',
          ),
          findsOneWidget,
        );
        expect(find.text('Needs confirmation'), findsOneWidget);
        expect(
          find.text('Private lists created: Fixture list'),
          findsOneWidget,
        );
        expect(
          find.text(
            'Check your Library before retrying any unconfirmed entries.',
          ),
          findsOneWidget,
        );
        expect(find.text('Return to review'), findsOneWidget);
        await captureReviewWidget(tester, 'stage10-r1-result-$created');
      },
    );
  }
}
