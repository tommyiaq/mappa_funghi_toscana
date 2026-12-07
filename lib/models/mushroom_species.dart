import 'package:flutter/material.dart';

/// One mushroom species, with everything the map needs to draw and filter it.
///
/// These used to be constants spread across five files, which meant adding a
/// species required a code change and a release. They now come from
/// assets/specie.json in the data repo, so adding, retuning or retiring one is
/// a push to that repo and takes effect on the next app start -- the same
/// route the rainfall and temperature CSVs already take.
///
/// The values below are the built-in fallback. They are used whenever the
/// remote file cannot be fetched or cannot be parsed, so a typo in the JSON
/// degrades to "the app behaves as it shipped" instead of an empty map.
@immutable
class MushroomSpecies {
  /// Stable key. Used for icon lookup and as the map key for spots; renaming
  /// [name] does not break anything, renaming this does.
  final String id;

  /// Shown in the selector and the popup.
  final String name;

  /// Hidden from the map and the selector when false. Lets a species be
  /// retired without deleting its tuning.
  final bool active;

  /// Overlay tint, and the colour of the fallback pin when no bundled icon
  /// matches [id].
  final Color color;

  /// Rain over the window must exceed this for the species to be shown.
  final double minRainMm;

  /// Base lag between the rain and the flush, in days, both positive.
  /// Warm weather after the rain shortens it; see AppConstants.
  final int lagMinDays;
  final int lagMaxDays;

  /// Fruiting band, tested against the mean daily mean temperature over the
  /// incubation. Outside it the species is not shown.
  final double tempMinC;
  final double tempMaxC;

  /// Marker image, served from the data repo. Lets a species added through
  /// the JSON arrive with its own icon, with no release. Empty means "use
  /// whatever the binary has for this id, else a plain pin".
  final String iconUrl;

  const MushroomSpecies({
    required this.id,
    required this.name,
    required this.color,
    required this.minRainMm,
    required this.lagMinDays,
    required this.lagMaxDays,
    required this.tempMinC,
    required this.tempMaxC,
    this.iconUrl = '',
    this.active = true,
  });

  /// Bundled marker image for this id, or null. Used when [iconUrl] is empty,
  /// and as the fallback when the remote one cannot be fetched -- so the two
  /// shipped species keep working with no network at all.
  String? get iconAsset => const {
        'porcini': 'assets/porcino.png',
        'giallarelle': 'assets/giallarella.png',
      }[id];

  /// Parses one entry. Every field falls back to [fallback] when missing or
  /// of the wrong type, so a half-written entry still yields a usable species
  /// rather than throwing.
  static MushroomSpecies fromJson(
    Map<String, dynamic> json, {
    required MushroomSpecies fallback,
  }) {
    double num_(String key, double orElse) {
      final v = json[key];
      if (v is num) return v.toDouble();
      if (v is String) return double.tryParse(v) ?? orElse;
      return orElse;
    }

    int int_(String key, int orElse) => num_(key, orElse.toDouble()).round();

    return MushroomSpecies(
      id: (json['id'] as String?)?.trim().toLowerCase() ?? fallback.id,
      name: (json['nome'] as String?)?.trim() ?? fallback.name,
      active: json['attiva'] is bool ? json['attiva'] as bool : fallback.active,
      color: _parseColor(json['colore']) ?? fallback.color,
      minRainMm: num_('pioggiaMinimaMm', fallback.minRainMm),
      lagMinDays: int_('giorniAttesaMin', fallback.lagMinDays),
      lagMaxDays: int_('giorniAttesaMax', fallback.lagMaxDays),
      tempMinC: num_('tempMinC', fallback.tempMinC),
      tempMaxC: num_('tempMaxC', fallback.tempMaxC),
      iconUrl: (json['icona'] as String?)?.trim() ?? '',
    );
  }

  /// "#RRGGBB" or "#AARRGGBB".
  static Color? _parseColor(dynamic raw) {
    if (raw is! String) return null;
    var hex = raw.trim().replaceFirst('#', '');
    if (hex.length == 6) hex = 'FF$hex';
    if (hex.length != 8) return null;
    final value = int.tryParse(hex, radix: 16);
    return value == null ? null : Color(value);
  }

  /// A species is only usable if its window and band make sense. A reversed
  /// or negative range would silently show nothing (or everything), so it is
  /// rejected and the built-in entry is kept instead.
  bool get isCoherent =>
      id.isNotEmpty &&
      name.isNotEmpty &&
      lagMinDays >= 1 &&
      lagMaxDays >= lagMinDays &&
      tempMaxC > tempMinC &&
      minRainMm >= 0;

  /// What ships in the binary, and what is used whenever the remote file is
  /// unusable.
  static const List<MushroomSpecies> builtIn = [
    MushroomSpecies(
      id: 'porcini',
      name: 'Porcini',
      color: Colors.red,
      minRainMm: 50,
      lagMinDays: 12,
      lagMaxDays: 17,
      // Raised from 6: at 6 the map still showed 100 stations in December,
      // at a median incubation temperature of 7.5 C, well below fruiting.
      tempMinC: 10,
      tempMaxC: 26,
    ),
    MushroomSpecies(
      id: 'giallarelle',
      name: 'Giallarelle',
      color: Colors.blue,
      minRainMm: 30,
      lagMinDays: 8,
      lagMaxDays: 12,
      tempMinC: 2,
      tempMaxC: 20,
    ),
  ];
}
