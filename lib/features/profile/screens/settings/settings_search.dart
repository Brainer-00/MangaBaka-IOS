import 'package:flutter/material.dart';
import 'package:eirenyu/core/di/service_locator.dart';
import 'package:eirenyu/core/localization/localization_service.dart';
import 'package:eirenyu/features/profile/screens/settings/settings_categories.dart';
import 'package:eirenyu/features/profile/services/profile_auth_service.dart';
import 'package:eirenyu/features/profile/widgets/dialogs/content_preferences_dialog.dart';
import 'package:eirenyu/features/profile/widgets/dialogs/general_settings_dialogs.dart';

class SettingsSearchButton extends StatelessWidget {
  const SettingsSearchButton({super.key});

  @override
  Widget build(BuildContext context) {
    final localization = LocalizationService();
    final t = localization.translate;
    return IconButton(
      tooltip: t('settings_search'),
      icon: const Icon(Icons.search),
      onPressed: () => showSearch<void>(
        context: context,
        delegate: _SettingsSearch(localization),
      ),
    );
  }
}

typedef _Result = (
  String title,
  String description,
  String category,
  String aliases,
  void Function(BuildContext) open,
);

class _SettingsSearch extends SearchDelegate<void> {
  _SettingsSearch(this.localization)
    : super(searchFieldLabel: localization.translate('settings_search'));

  final LocalizationService localization;

  List<_Result> get _settings => [
    (
      'app_update',
      'app_update_subtitle',
      'app_update',
      'version build IPA GitHub releases changelog check for updates',
      (context) => SettingsCategories.appUpdate(context, localization),
    ),
    (
      'title_language_priority',
      'title_language_local',
      'general',
      'English native romanized romaji Japanese Korean Chinese',
      GeneralSettingsDialogs.showTitleLanguageSelectionDialog,
    ),
    (
      'start_page',
      'start_page_subtitle',
      'general',
      'home startup',
      GeneralSettingsDialogs.showAppStartPageSelectionDialog,
    ),
    (
      'rating_step',
      'rating_step_subtitle',
      'general',
      'score precision',
      GeneralSettingsDialogs.showRatingSliderStepSelectionDialog,
    ),
    (
      'language',
      'language_subtitle',
      'general',
      'translation',
      GeneralSettingsDialogs.showLanguageSelectionDialog,
    ),
    (
      'content_preferences',
      'content_preferences_subtitle',
      'content',
      'safe suggestive erotica pornographic blur cover eligibility',
      ContentPreferencesDialogs.showContentPreferencesDialog,
    ),
    (
      'appearance',
      'appearance_subtitle',
      'appearance',
      'theme dark light accent color',
      (context) => SettingsCategories.appearance(context, localization),
    ),
    (
      'customizations',
      'customizations_subtitle',
      'customizations',
      'comfortable minimal list cover only compact grid',
      (context) => SettingsCategories.listCustomization(context, localization),
    ),
    if (getIt<ProfileAuthService>().isLoggedIn)
      (
        'account',
        'account_settings_subtitle',
        'account',
        'profile sign out',
        (context) => SettingsCategories.account(
          context,
          localization,
          getIt<ProfileAuthService>(),
        ),
      ),
  ];

  @override
  List<Widget> buildActions(BuildContext context) => [
    if (query.isNotEmpty)
      IconButton(
        tooltip: localization.translate('clear'),
        icon: const Icon(Icons.clear),
        onPressed: () => query = '',
      ),
  ];

  @override
  Widget buildLeading(BuildContext context) =>
      BackButton(onPressed: () => close(context, null));

  @override
  Widget buildResults(BuildContext context) => _list();

  @override
  Widget buildSuggestions(BuildContext context) => _list();

  Widget _list() {
    final t = localization.translate;
    final terms = query.trim().toLowerCase().split(RegExp(r'\s+'));
    final results = _settings.where((item) {
      final text = [
        t(item.$1),
        t(item.$2),
        t(item.$3),
        item.$4,
      ].join(' ').toLowerCase();
      return terms.every(text.contains);
    }).toList();
    if (results.isEmpty) return Center(child: Text(t('no_results')));
    return ListView.builder(
      itemCount: results.length,
      itemBuilder: (context, index) {
        final (title, description, category, _, open) = results[index];
        return ListTile(
          title: Text(t(title)),
          subtitle: Text('${t(category)} · ${t(description)}'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => open(context),
        );
      },
    );
  }
}
