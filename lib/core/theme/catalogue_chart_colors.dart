import 'package:flutter/material.dart';

/// Stable categorical colors shared by Publisher, Mix and profile charts.
abstract final class CatalogueChartColors {
  static const unknown = Color(0xFF64748B);

  static const contentRatings = <String, Color>{
    'safe': Color(0xFF22C55E),
    'suggestive': Color(0xFFFACC15),
    'erotica': Color(0xFFF97316),
    'pornographic': Color(0xFFEF4444),
  };

  static const media = <String, Color>{
    'manga': Color(0xFF5360D8),
    'manhua': Color(0xFF13845C),
    'manhwa': Color(0xFFD88A0C),
    'novel': Color(0xFFE55398),
    'oel': Color(0xFF169AB3),
    'other': Color(0xFF9952CF),
  };

  static const publication = <String, Color>{
    'completed': Color(0xFF299465),
    'releasing': Color(0xFF3185D3),
    'upcoming': Color(0xFF9460CE),
    'hiatus': Color(0xFFD98B17),
    'cancelled': Color(0xFFDC4D56),
  };

  static const categorical = <Color>[
    Color(0xFF5360D8),
    Color(0xFF13845C),
    Color(0xFFD88A0C),
    Color(0xFFE55398),
    Color(0xFF169AB3),
    Color(0xFF9952CF),
    Color(0xFFDC4D56),
    Color(0xFF3185D3),
  ];
}
