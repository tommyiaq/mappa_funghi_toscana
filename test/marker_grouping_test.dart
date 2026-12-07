import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:mappa_funghi_toscana/models/cloud_spot.dart';
import 'package:mappa_funghi_toscana/models/mushroom_species.dart';
import 'package:mappa_funghi_toscana/utils/marker_utils.dart';

MushroomSpecies get _porcini =>
    MushroomSpecies.builtIn.firstWhere((s) => s.id == 'porcini');
MushroomSpecies get _giallarelle =>
    MushroomSpecies.builtIn.firstWhere((s) => s.id == 'giallarelle');

/// A spot that passes both the rain bar and the temperature band, unless
/// told otherwise.
CloudSpot _spot(String station, {double rain = 200, double? temp = 15}) =>
    CloudSpot(
      const LatLng(43.1, 11.2),
      0.4,
      '$station\nQuota: 400.0 m\nCumulato: $rain mm',
      rain,
      index: station,
      avgTemperature: temp,
    );

void main() {
  group('grouping spots into one marker per station', () {
    test('a station where both species qualify yields ONE entry of two', () {
      final grouped = groupSpotsByStation(
        species: [_porcini, _giallarelle],
        spotsBySpecies: {
          'porcini': [_spot('TOS1')],
          'giallarelle': [_spot('TOS1')],
        },
      );
      expect(grouped.keys, ['TOS1']);
      expect(grouped['TOS1'], hasLength(2));
    });

    test('species keep the order they have in the JSON', () {
      final grouped = groupSpotsByStation(
        species: [_porcini, _giallarelle],
        spotsBySpecies: {
          'giallarelle': [_spot('TOS1')],
          'porcini': [_spot('TOS1')],
        },
      );
      // Drawing order is the species list, not the map's insertion order:
      // the first species is the one drawn largest and furthest back.
      expect(grouped['TOS1']!.map((e) => e.key.id), ['porcini', 'giallarelle']);
    });

    test('separate stations stay separate', () {
      final grouped = groupSpotsByStation(
        species: [_porcini, _giallarelle],
        spotsBySpecies: {
          'porcini': [_spot('TOS1')],
          'giallarelle': [_spot('TOS2')],
        },
      );
      expect(grouped.keys.toSet(), {'TOS1', 'TOS2'});
      expect(grouped['TOS1'], hasLength(1));
      expect(grouped['TOS2'], hasLength(1));
    });

    test('a species filtered out by temperature does not join the stack', () {
      final grouped = groupSpotsByStation(
        species: [_porcini, _giallarelle],
        spotsBySpecies: {
          // 4 C is below the porcini floor but inside the giallarelle band
          'porcini': [_spot('TOS1', temp: 4)],
          'giallarelle': [_spot('TOS1', temp: 4)],
        },
      );
      expect(grouped['TOS1']!.map((e) => e.key.id), ['giallarelle']);
    });

    test('a species below its rain bar does not join the stack', () {
      final grouped = groupSpotsByStation(
        species: [_porcini, _giallarelle],
        spotsBySpecies: {
          // 40 mm clears giallarelle's 30 but not porcini's 50
          'porcini': [_spot('TOS1', rain: 40)],
          'giallarelle': [_spot('TOS1', rain: 40)],
        },
      );
      expect(grouped['TOS1']!.map((e) => e.key.id), ['giallarelle']);
    });

    test('an unknown temperature is not a reason to hide a station', () {
      final grouped = groupSpotsByStation(
        species: [_porcini],
        spotsBySpecies: {
          'porcini': [_spot('TOS1', temp: null)],
        },
      );
      expect(grouped['TOS1'], hasLength(1));
    });

    test('a species with no spots contributes nothing and does not throw', () {
      final grouped = groupSpotsByStation(
        species: [_porcini, _giallarelle],
        spotsBySpecies: {'porcini': [_spot('TOS1')]},
      );
      expect(grouped['TOS1'], hasLength(1));
    });

    test('merging reduces the marker count by the overlap', () {
      // The point of the whole thing: 3 porcini + 4 giallarelle over 5
      // stations, 2 shared, must be 5 markers and not 7.
      final grouped = groupSpotsByStation(
        species: [_porcini, _giallarelle],
        spotsBySpecies: {
          'porcini': [_spot('A'), _spot('B'), _spot('C')],
          'giallarelle': [_spot('B'), _spot('C'), _spot('D'), _spot('E')],
        },
      );
      expect(grouped.length, 5);
      expect(grouped['B'], hasLength(2));
      expect(grouped['C'], hasLength(2));
      expect(grouped['A'], hasLength(1));
    });
  });
}
