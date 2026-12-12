/// Exact bundled iOS icon colors. Null selects the existing primary icon.
const iosIconVariants = <(int, String?)>[
  (0xFF5BBD74, 'IconEmerald'),
  (0xFFFBD24B, 'IconAmber'),
  (0xFFFB923C, 'IconOrange'),
  (0xFFF43F5E, 'IconRose'),
  (0xFFF472B6, 'IconPink'),
  (0xFFA78BFA, 'IconViolet'),
  (0xFF60A5FA, 'IconBlue'),
  (0xFF22D3EE, 'IconCyan'),
  (0xFF2DD4BF, 'IconTeal'),
  (0xFFA3E635, 'IconLime'),
  (0xFFA82F4F, null),
  (0xFF8B7CF6, 'IconTwilightLavender'),
  (0xFF4CC9FF, 'IconHorizonBlue'),
  (0xFF982B49, 'IconCrimsonLight'),
  (0xFF16713A, 'IconForest'),
  (0xFFE5E5E5, 'IconSilver'),
  (0xFF171717, 'IconGraphite'),
  (0xFFCBA6F7, 'IconMauve'),
  (0xFF8839EF, 'IconCatppuccinViolet'),
  (0xFFBD93F9, 'IconDraculaLavender'),
  (0xFF88C0D0, 'IconNordFrost'),
  (0xFF5E81AC, 'IconNordBlue'),
  (0xFFE11D48, 'IconDeepRose'),
  (0xFFFB7185, 'IconStrawberry'),
  (0xFFF3B375, 'IconTakoPeach'),
  (0xFF66577E, 'IconTakoPlum'),
  (0xFFC2410C, 'IconBurntOrange'),
  (0xFF84CC16, 'IconAppleGreen'),
  (0xFF4D7C0F, 'IconOlive'),
  (0xFF0F766E, 'IconDeepTeal'),
  (0xFF38BDF8, 'IconTidalSky'),
  (0xFF0369A1, 'IconDeepBlue'),
  (0xFF6D28D9, 'IconLavenderViolet'),
];

String? iosIconForColor(int argb) {
  for (final (color, name) in iosIconVariants) {
    if (argb == color) return name;
  }
  return null;
}
