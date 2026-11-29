import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mangabaka_app/features/stacks/stack_models.dart';

StackJson _fixture(String name) {
  final decoded =
      jsonDecode(
            File(
              'test/features/stacks/fixtures/${name}_stack.json',
            ).readAsStringSync(),
          )
          as StackJson;
  return decoded['data'] as StackJson;
}

void main() {
  for (final visibility in ['public', 'unlisted']) {
    test('decodes $visibility detail using public entry discriminators', () {
      final stack = StackDetail.fromJson(
        _fixture('public')..['visibility'] = visibility,
        owned: false,
      );
      expect(stack.summary.visibility.name, visibility);
      expect(stack.summary.canonicalUrl?.path, '/stacks/711-a-fixture-stack');
      expect(stack.revision, isNull);
      expect(stack.entries.map((entry) => entry.rank), [1, 2, 3]);
      expect(stack.entries.map((entry) => entry.id), [101, null, null]);
      expect(stack.entries.map((entry) => entry.available), [
        true,
        false,
        false,
      ]);
      expect(stack.entries.first.series?.title, 'A fixture series');
      expect(
        stack.entries.first.series?.coverUrl,
        startsWith('https://covers.example.test/'),
      );
      expect(stack.entries.first.note, 'An example entry note.');
    });
  }

  test('owner draft retains revisions and editable placeholder identities', () {
    final json = _fixture('owner');
    final detail = StackDetail.fromJson(json, owned: true);
    expect(detail.summary.visibility, StackVisibility.draft);
    expect(detail.revision, 'fixture-revision');
    expect(detail.entries.map((entry) => entry.id), [101, 102, 103]);
    expect(detail.entries.map((entry) => entry.available), [
      true,
      false,
      false,
    ]);
    expect(StackDraft.fromDetail(detail).toJson()['token'], 'fixture-revision');
    json['token'] = '';
    expect(
      () => StackDetail.fromJson(json, owned: true),
      throwsFormatException,
    );
  });

  test('rejects invalid public ranks and untrusted canonical links', () {
    final json = _fixture('public')
      ..['canonical_url'] = 'https://mangabaka.org/stacks/712-another';
    expect(
      StackDetail.fromJson(json, owned: false).summary.canonicalUrl,
      isNull,
    );
    (json['entries'] as List).last['rank'] = 2;
    expect(
      () => StackDetail.fromJson(json, owned: false),
      throwsFormatException,
    );
  });
}
