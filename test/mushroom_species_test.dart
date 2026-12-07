import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mappa_funghi_toscana/models/mushroom_species.dart';

MushroomSpecies get _porcini =>
    MushroomSpecies.builtIn.firstWhere((s) => s.id == 'porcini');

MushroomSpecies _parse(String jsonText, {MushroomSpecies? fallback}) =>
    MushroomSpecies.fromJson(
      json.decode(jsonText) as Map<String, dynamic>,
      fallback: fallback ?? _porcini,
    );

void main() {
  group('parsing one species', () {
    test('reads every field', () {
      final s = _parse('''
        {"id":"ovoli","nome":"Ovoli","attiva":true,"colore":"#FF8800",
         "pioggiaMinimaMm":40,"giorniAttesaMin":9,"giorniAttesaMax":14,
         "tempMinC":14,"tempMaxC":28}
      ''');
      expect(s.id, 'ovoli');
      expect(s.name, 'Ovoli');
      expect(s.color, const Color(0xFFFF8800));
      expect(s.minRainMm, 40);
      expect(s.lagMinDays, 9);
      expect(s.lagMaxDays, 14);
      expect(s.tempMinC, 14);
      expect(s.tempMaxC, 28);
      expect(s.isCoherent, isTrue);
    });

    test('missing fields fall back instead of throwing', () {
      // Half-written entry: only the band is being retuned.
      final s = _parse('{"id":"porcini","tempMinC":12}');
      expect(s.tempMinC, 12, reason: 'the edited field is taken');
      expect(s.lagMinDays, _porcini.lagMinDays, reason: 'the rest is kept');
      expect(s.minRainMm, _porcini.minRainMm);
      expect(s.name, _porcini.name);
    });

    test('ids are normalised so icon lookup is not case-sensitive', () {
      expect(_parse('{"id":"  PORCINI "}').id, 'porcini');
    });

    test('numbers given as strings are still read', () {
      expect(_parse('{"id":"x","nome":"X","tempMinC":"11.5"}').tempMinC, 11.5);
    });

    test('colours accept #RRGGBB and #AARRGGBB, and reject junk', () {
      expect(_parse('{"id":"a","nome":"A","colore":"#102030"}').color,
          const Color(0xFF102030));
      expect(_parse('{"id":"a","nome":"A","colore":"#80102030"}').color,
          const Color(0x80102030));
      expect(_parse('{"id":"a","nome":"A","colore":"rosso"}').color,
          _porcini.color, reason: 'unparseable colour keeps the fallback');
    });
  });

  group('incoherent entries are rejected', () {
    // These would not throw, they would silently show nothing or everything,
    // which is worse. SpeciesService drops them and keeps the built-in list.
    test('a reversed temperature band', () {
      expect(_parse('{"id":"a","nome":"A","tempMinC":20,"tempMaxC":5}')
          .isCoherent, isFalse);
    });

    test('a reversed lag window', () {
      expect(_parse('{"id":"a","nome":"A","giorniAttesaMin":17,'
              '"giorniAttesaMax":12}').isCoherent, isFalse);
    });

    test('a lag of zero days, which would mean rain fruits the same day', () {
      expect(_parse('{"id":"a","nome":"A","giorniAttesaMin":0,'
              '"giorniAttesaMax":5}').isCoherent, isFalse);
    });

    test('an empty name', () {
      expect(_parse('{"id":"a","nome":"  "}').isCoherent, isFalse);
    });

    test('the built-in species are themselves coherent', () {
      for (final s in MushroomSpecies.builtIn) {
        expect(s.isCoherent, isTrue, reason: s.id);
      }
    });
  });

  group('icons', () {
    test('the two shipped species keep a bundled image, for offline use', () {
      for (final s in MushroomSpecies.builtIn) {
        expect(s.iconAsset, isNotNull, reason: s.id);
      }
    });

    test('a species added through the JSON has no bundled image', () {
      // speciesIcon then falls back to a pin in the species colour, unless
      // the JSON supplies a URL.
      expect(_parse('{"id":"ovoli","nome":"Ovoli"}').iconAsset, isNull);
    });

    test('an icon URL is read from the JSON', () {
      final s = _parse('{"id":"ovoli","nome":"Ovoli",'
          '"icona":" https://example.com/ovolo.png "}');
      expect(s.iconUrl, 'https://example.com/ovolo.png');
    });

    test('a species with no icona has an empty url, not a null crash', () {
      expect(_parse('{"id":"ovoli","nome":"Ovoli"}').iconUrl, '');
    });
  });

  group('the December porcini bug', () {
    test('the shipped porcini floor is above winter temperatures', () {
      // At 6 C the map showed 100 stations on 06/12/2026, median incubation
      // temperature 7.5 C. The floor must sit above that.
      expect(_porcini.tempMinC, greaterThanOrEqualTo(10),
          reason: 'porcini must not be predicted at winter temperatures');
    });
  });
}
