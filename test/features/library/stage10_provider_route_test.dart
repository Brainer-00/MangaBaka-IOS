import 'dart:async';
import 'dart:convert';
import 'dart:io' show Directory, gzip;

import 'package:drift/native.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mangabaka_app/core/database/database.dart';
import 'package:mangabaka_app/core/di/service_locator.dart';
import 'package:mangabaka_app/core/localization/localization_service.dart';
import 'package:mangabaka_app/core/network/rate_limit_coordinator.dart';
import 'package:mangabaka_app/core/settings/settings_manager.dart';
import 'package:mangabaka_app/core/theme/app_theme.dart';
import 'package:mangabaka_app/core/theme/eirenyu_palette.dart';
import 'package:mangabaka_app/features/library/import/library_transfer_screen.dart';
import 'package:mangabaka_app/features/library/import/import_review_details.dart';
import 'package:mangabaka_app/features/library/services/library_service.dart';
import 'package:mangabaka_app/features/profile/services/profile_auth_service.dart';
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

Future<void> _waitFor(WidgetTester tester, Finder target) async {
  for (var iteration = 0; iteration < 70; iteration++) {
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
  for (var attempt = 0; attempt < 9 && visible.evaluate().isEmpty; attempt++) {
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -240));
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
