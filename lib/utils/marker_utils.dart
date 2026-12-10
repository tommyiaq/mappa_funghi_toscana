import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import '../constants/app_constants.dart';
import '../models/cloud_spot.dart';
import '../models/mushroom_species.dart';
import '../services/species_service.dart';
import '../widgets/rainfall_webview.dart';
import 'package:url_launcher/url_launcher.dart';

/// Remote image, else the bundled asset, else a pin in the species colour.
Widget speciesIcon(MushroomSpecies? species, {double size = 30}) {
  final pin = Icon(Icons.location_on,
      color: species?.color ?? Colors.red, size: size);
  if (species == null) return pin;

  final asset = species.iconAsset;
  final bundled =
      asset == null ? pin : Image.asset(asset, width: size, height: size);

  final bytes = SpeciesService.iconBytes[species.id];
  if (bytes != null) {
    return Image.memory(bytes,
        width: size,
        height: size,
        gaplessPlayback: true,
        errorBuilder: (_, __, ___) => bundled);
  }
  return bundled;
}

/// Spots of one species that should actually be drawn. Archivio passes
/// species: null -- there it is a rainfall explorer, not a forecast.
List<CloudSpot> visibleSpots(
  List<CloudSpot> spots, {
  required MushroomSpecies? species,
  required bool isArchivio,
  bool applyTemperatureFilter = false,
}) {
  final threshold = isArchivio ? 20.0 : (species?.minRainMm ?? 50.0);

  bool temperatureAllows(CloudSpot spot) {
    if (!applyTemperatureFilter || species == null) return true;
    final temp = spot.avgTemperature;
    if (temp == null) return true;
    final margin =
        spot.isEstimatedTemperature ? AppConstants.estimatedTempMargin : 0.0;
    return temp >= species.tempMinC - margin &&
        temp <= species.tempMaxC + margin;
  }

  return spots
      .where((spot) =>
          spot.opacity > 0.0 &&
          spot.cumulatedValue > threshold &&
          temperatureAllows(spot))
      .toList();
}

List<Marker> buildMarkers({
  required List<CloudSpot> spots,
  required MushroomSpecies? species,
  required bool isArchivio,
  required BuildContext context,
  bool applyTemperatureFilter = false,
}) {
  final visible = visibleSpots(spots,
      species: species,
      isArchivio: isArchivio,
      applyTemperatureFilter: applyTemperatureFilter);

  return [
    for (final spot in visible)
      Marker(
        point: spot.position,
        width: 25,
        height: 25,
        child: GestureDetector(
          onTap: () => _showStationDialog(context, [
            if (species != null) MapEntry(species, spot) else MapEntry(null, spot)
          ]),
          child: isArchivio ? speciesIcon(null) : speciesIcon(species),
        ),
      ),
  ];
}

/// Spots regrouped by station. Pure, so it can be tested without a map.
Map<String, List<MapEntry<MushroomSpecies, CloudSpot>>> groupSpotsByStation({
  required List<MushroomSpecies> species,
  required Map<String, List<CloudSpot>> spotsBySpecies,
}) {
  final byStation = <String, List<MapEntry<MushroomSpecies, CloudSpot>>>{};
  for (final s in species) {
    final visible = visibleSpots(
      spotsBySpecies[s.id] ?? const [],
      species: s,
      isArchivio: false,
      applyTemperatureFilter: true,
    );
    for (final spot in visible) {
      final key = spot.index?.isNotEmpty == true
          ? spot.index!
          : '${spot.position.latitude},${spot.position.longitude}';
      (byStation[key] ??= []).add(MapEntry(s, spot));
    }
  }
  return byStation;
}

/// The data repo's filename for a combination: ids in file order.
String combinationKey(Iterable<MushroomSpecies> species) =>
    species.map((s) => s.id).join('-');

/// Home's markers: ONE per station, carrying every species that qualifies
/// there. The image is ready-made in the data repo; if it is missing the
/// icons are stacked here instead.
List<Marker> buildCombinedMarkers({
  required List<MushroomSpecies> species,
  required Map<String, List<CloudSpot>> spotsBySpecies,
  required BuildContext context,
}) {
  final byStation = groupSpotsByStation(
      species: species, spotsBySpecies: spotsBySpecies);
  const base = 25.0;

  return [
    for (final entry in byStation.entries)
      () {
        final here = entry.value;
        final composite = _composite(here);
        final width = base * (_aspect(composite ?? Uint8List(0)) ?? 1.0);
        return Marker(
          point: here.first.value.position,
          width: width,
          height: base,
          child: GestureDetector(
            onTap: () => _showStationDialog(
                context, [for (final e in here) MapEntry(e.key, e.value)]),
            // ExcludeSemantics keeps the GestureDetector a leaf, so it is
            // still reported as a button.
            child: ExcludeSemantics(
              child: SizedBox(
                width: width,
                height: base,
                child: composite != null
                    ? Image.memory(composite,
                        fit: BoxFit.contain, gaplessPlayback: true)
                    :
                    Stack(
                      clipBehavior: Clip.none,
                      children: [
                        for (int i = 0; i < here.length; i++)
                          () {
                            // Size is the only cue: a fifth a step hit the
                            // floor by the fourth species.
                            final size = base * (1 - 0.15 * i).clamp(0.5, 1.0);
                            return Positioned(
                              left: (base - size) / 2,
                              bottom: 0,
                              child: speciesIcon(here[i].key, size: size),
                            );
                          }(),
                      ],
                    ),
              ),
            ),
          ),
        );
      }(),
  ];
}

/// The ready-made image for this combination, if it has been fetched.
Uint8List? _composite(List<MapEntry<MushroomSpecies, CloudSpot>> here) =>
    SpeciesService.compositeBytes[
        combinationKey([for (final e in here) e.key])];

/// A PNG's width over its height, read from the header before decoding.
double? _aspect(Uint8List b) {
  if (b.length < 24) return null;
  int be32(int i) => (b[i] << 24) | (b[i + 1] << 16) | (b[i + 2] << 8) | b[i + 3];
  final w = be32(16), h = be32(20);
  return h == 0 ? null : w / h;
}

/// One station's card, listing every species that qualifies there.
void _showStationDialog(
    BuildContext context, List<MapEntry<MushroomSpecies?, CloudSpot>> here) {
  final first = here.first.value;
  showDialog(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(first.info.split('\n').first),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ..._buildStationInfo(first, showCumulato: here.length == 1),
            if (here.length > 1) ...[
              const SizedBox(height: 8),
              for (final e in here) _speciesRow(e.key!, e.value),
            ],
            const SizedBox(height: 12),
            _buildMapButton(first),
            if (first.index != null && first.index!.isNotEmpty) ...[
              const SizedBox(height: 8),
              _buildRainfallButton(context, first),
            ],
          ],
        ),
      ),
    ),
  );
}

Widget _speciesRow(MushroomSpecies species, CloudSpot spot) {
  final temp = spot.avgTemperature;
  return Padding(
    padding: const EdgeInsets.symmetric(vertical: 3),
    child: Row(
      children: [
        speciesIcon(species, size: 20),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            '${species.name}: ${spot.cumulatedValue.toStringAsFixed(1)} mm'
            '${temp == null ? '' : ' · ${temp.toStringAsFixed(1)}°C'}'
            '${spot.isEstimatedTemperature ? ' (stimata)' : ''}',
          ),
        ),
      ],
    ),
  );
}

List<Widget> _buildStationInfo(CloudSpot spot, {bool showCumulato = true}) {
  final infoLines = spot.info.split('\n');
  final List<Widget> widgets = [];
  
  for (int i = 1; i < infoLines.length; i++) {
    final line = infoLines[i];
    if (!showCumulato &&
        (line.contains('Cumulato:') || line.contains('Temp. media'))) {
      continue;
    }
    IconData icon;
    Color color = Colors.grey[700]!;
    
    if (line.contains('Quota:')) {
      icon = Icons.height;
    } else if (line.contains('Cumulato:')) {
      icon = Icons.water_drop;
      color = Colors.blue;
    } else if (line.contains('Temp. media')) {
      icon = Icons.thermostat;
      color = Colors.orange;
    } else {
      icon = Icons.info_outline;
    }
    
    widgets.add(
      Row(
        children: [
          Icon(icon, size: 16, color: color),
          const SizedBox(width: 8),
          Expanded(child: Text(line)),
        ],
      ),
    );
    
    if (i < infoLines.length - 1) {
      widgets.add(const SizedBox(height: 4));
    }
  }
  
  return widgets;
}

Widget _buildMapButton(CloudSpot spot) {
  return GestureDetector(
    onTap: () async {
      final uri = Uri.parse(
          'https://www.google.com/maps/search/?api=1&query=${spot.position.latitude},${spot.position.longitude}');
      if (await canLaunchUrl(uri)) {
        await launchUrl(uri, mode: LaunchMode.externalApplication);
      }
    },
    child: Container(
      padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 12),
      decoration: BoxDecoration(
        color: Colors.blue.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.blue.withValues(alpha: 0.3)),
      ),
      child: const Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.map, size: 16, color: Colors.blue),
          SizedBox(width: 8),
          Text(
            'Apri in Maps',
            style: TextStyle(
              color: Colors.blue,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    ),
  );
}

Widget _buildRainfallButton(BuildContext context, CloudSpot spot) {
  return GestureDetector(
    onTap: () {
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (context) => RainfallWebView(
            url:
                'https://www.sir.toscana.it/monitoraggio/dettaglio.php?id=${spot.index}&title=&type=pluvio_men',
            stationId: spot.index,
          ),
        ),
      );
    },
    child: Container(
      padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 12),
      decoration: BoxDecoration(
        color: Colors.green.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.green.withValues(alpha: 0.3)),
      ),
      child: const Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.show_chart, size: 16, color: Colors.green),
          SizedBox(width: 8),
          Text(
            'Cumulato 30 g',
            style: TextStyle(
              color: Colors.green,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    ),
  );
}
