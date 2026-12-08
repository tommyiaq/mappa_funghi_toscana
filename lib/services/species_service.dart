import 'dart:convert';
import 'dart:typed_data';

import '../models/mushroom_species.dart';
import 'data_cache.dart';

/// Loads the species list from the data repo, next to the rainfall and
/// temperature CSVs.
///
/// The point of fetching rather than bundling: adding or retuning a species
/// becomes a push to that repo instead of an app release.
///
/// Every failure path falls back to [MushroomSpecies.builtIn]. A config file
/// that the whole map depends on must never be able to empty the map -- a bad
/// push should leave users with the app as it shipped, not with nothing.
class SpeciesService {
  static const String _url =
      'https://raw.githubusercontent.com/tommyiaq/privacy-policy/main/assets/specie.json';

  static List<MushroomSpecies>? _cache;

  /// Marker images, by species id, already in memory.
  ///
  /// Preloaded once rather than left to Image.network: there are a couple of
  /// hundred markers on screen and each would otherwise hold its own network
  /// image. Caching the bytes also puts the icons back to being free after
  /// the first run, which is how they behaved when they were bundled.
  static final Map<String, Uint8List> iconBytes = {};

  static const String _compositeBase =
      'https://raw.githubusercontent.com/tommyiaq/privacy-policy/main/assets/segnaposti/';

  /// Ready-made marker images, by combination key (ids joined with '-').
  ///
  /// Composed and trimmed in the data repo rather than stacked here: the
  /// icons carry different amounts of transparent margin, so a stack built
  /// at runtime came out a different size for every combination.
  static final Map<String, Uint8List> compositeBytes = {};

  /// Fetches the combinations actually on screen. A miss is not a problem:
  /// the caller stacks the icons itself.
  static Future<void> preloadComposites(Iterable<String> keys) async {
    await Future.wait([
      for (final k in keys.toSet())
        if (!compositeBytes.containsKey(k))
          DataCache.fetch('$_compositeBase$k.png').then((bytes) {
            if (bytes != null && bytes.isNotEmpty) compositeBytes[k] = bytes;
          }).catchError((_) {}),
    ]);
  }

  /// The species to show, remote when usable and built-in otherwise.
  /// Cached for the session: the list changes rarely and every caller needs it.
  static Future<List<MushroomSpecies>> load() async {
    final cached = _cache;
    if (cached != null) return cached;
    final loaded = await _fetch();
    _cache = loaded;
    await _preloadIcons(loaded);
    return loaded;
  }

  /// The species currently shown on the map, in file order.
  static Future<List<MushroomSpecies>> active() async =>
      (await load()).where((s) => s.active).toList();

  /// Fetches each species' icon once, ignoring the ones that fail: a missing
  /// image falls back to the bundled asset or a plain pin, which is never
  /// worth blocking the map for.
  static Future<void> _preloadIcons(List<MushroomSpecies> species) async {
    await Future.wait([
      for (final s in species)
        if (s.iconUrl.isNotEmpty && !iconBytes.containsKey(s.id))
          DataCache.fetch(s.iconUrl).then((bytes) {
            if (bytes != null && bytes.isNotEmpty) iconBytes[s.id] = bytes;
          }).catchError((_) {}),
    ]);
  }

  static Future<List<MushroomSpecies>> _fetch() async {
    try {
      final body = await DataCache.fetchText(_url);
      if (body == null) return MushroomSpecies.builtIn;

      final decoded = json.decode(body);
      if (decoded is! Map<String, dynamic>) return MushroomSpecies.builtIn;
      final raw = decoded['specie'];
      if (raw is! List) return MushroomSpecies.builtIn;

      final byId = {for (final s in MushroomSpecies.builtIn) s.id: s};
      final out = <MushroomSpecies>[];
      for (final entry in raw) {
        if (entry is! Map<String, dynamic>) continue;
        final id = (entry['id'] as String?)?.trim().toLowerCase();
        // A species the binary knows keeps its built-in values for anything
        // the JSON leaves out; a brand new one falls back to the first
        // built-in, which is only a shape to borrow defaults from.
        final fallback = byId[id] ?? MushroomSpecies.builtIn.first;
        final parsed = MushroomSpecies.fromJson(entry, fallback: fallback);
        if (parsed.isCoherent) out.add(parsed);
      }

      // An empty or wholly invalid list is treated as a broken file rather
      // than as "the user wants no mushrooms".
      return out.isEmpty ? MushroomSpecies.builtIn : out;
    } catch (_) {
      return MushroomSpecies.builtIn;
    }
  }

  /// Tests only.
  static void resetCache() {
    _cache = null;
    iconBytes.clear();
  }
}
