import 'package:mangabaka_app/features/series/services/mixins/series_fetch_mixin.dart';
import 'package:mangabaka_app/features/series/services/mixins/series_metadata_mixin.dart';

export 'mixins/series_fetch_mixin.dart' show SeriesFetchMixin;

class SeriesService with SeriesFetchMixin, SeriesMetadataMixin {}
