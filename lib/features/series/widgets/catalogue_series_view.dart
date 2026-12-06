import 'package:flutter/widgets.dart';
import 'package:mangabaka_app/core/di/service_locator.dart';
import 'package:mangabaka_app/core/settings/settings_manager.dart';
import 'package:mangabaka_app/core/utils/content_rating_filter.dart';
import 'package:mangabaka_app/features/series/models/series.dart';
import 'package:mangabaka_app/features/series/services/series_service.dart';

/// Resolves and fences the catalogue data used by a mounted presentation.
class CatalogueSeriesView extends StatefulWidget {
  const CatalogueSeriesView({
    super.key,
    required this.series,
    required this.builder,
  });

  final Series series;
  final Widget Function(BuildContext, Series) builder;

  @override
  State<CatalogueSeriesView> createState() => _CatalogueSeriesViewState();
}

class _CatalogueSeriesViewState extends State<CatalogueSeriesView> {
  late Series _current;
  late Set<String> _allowed;
  VoidCallback? _unwatch;
  final _settings = SettingsManager();

  @override
  void initState() {
    super.initState();
    _allowed = ContentRatingFilter.allowed(_settings.contentPreferences);
    _settings.addListener(_policyChanged);
    _watch();
  }

  @override
  void didUpdateWidget(CatalogueSeriesView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.series.id != widget.series.id) {
      _watch();
    } else if (!identical(oldWidget.series, widget.series)) {
      _current = _current.reconcile(widget.series);
    }
  }

  void _watch() {
    _unwatch?.call();
    _current = widget.series;
    if (!getIt.isRegistered<SeriesService>()) return;
    final service = getIt<SeriesService>();
    final cached = SeriesFetchMixin.cachedFor(service, widget.series.id);
    if (cached != null) _current = widget.series.reconcile(cached);
    _unwatch = SeriesFetchMixin.watch(service, widget.series.id, (current) {
      if (mounted) setState(() => _current = _current.reconcile(current));
    });
  }

  void _policyChanged() {
    final next = ContentRatingFilter.allowed(_settings.contentPreferences);
    if (next.length != _allowed.length || !next.containsAll(_allowed)) {
      setState(() => _allowed = next);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_current.isInactive ||
        (_current.contentRating.isNotEmpty &&
            !_allowed.contains(_current.contentRating))) {
      return const SizedBox.shrink();
    }
    return widget.builder(context, _current);
  }

  @override
  void dispose() {
    _unwatch?.call();
    _settings.removeListener(_policyChanged);
    super.dispose();
  }
}
